import SwiftData
import XCTest
@testable import GymGang

/// 由 Claude 或 GPT 听懂时：发什么、怎么核对回答、改计划先确认、连不上怎么办
@MainActor
final class CloudVoiceTests: XCTestCase {
    private final class FakeCloud: CloudVoice {
        var provider = VoiceProvider.claude
        var replies: [Result<String, CloudError>] = []
        var prompts: [CloudPrompt] = []
        /// 答案只写用到的字段
        func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] {
            prompts.append(prompt)
            let text = try replies.removeFirst().get()
            let short = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [[String: Any]]
            let full = short.map { action in
                var action = action.merging(["exercise": "", "to": "", "day": "", "sets": [], "number": -1, "note": ""]) { a, _ in a }
                action["sets"] = (action["sets"] as! [[String: Any]]).map { $0.merging(["weight": -1, "unit": "none", "perSide": false, "reps": -1, "seconds": -1, "meters": -1]) { a, _ in a } }
                return action
            }
            return try JSONDecoder().decode(CloudAnswer.self, from: JSONSerialization.data(withJSONObject: ["actions": full])).actions
        }
    }
    private final class Silent: SpeechSource {
        func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {}
        func finish() async -> [String] { [] }
        func close(_ tone: CuePlayer.Tone?) {}
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var timer: RestTimer!
    private var logger: VoiceLogger!
    private var cloud: FakeCloud!
    private var saved: [String: Any?] = [:]
    private static let keys = [Pref.unit, Pref.voiceProvider, Pref.voiceProblem, Pref.voiceModel + "claude", Pref.voiceModel + "gpt", Pref.voiceConsent + "claude", Pref.voiceConsent + "gpt"]

    override func setUp() async throws {
        for key in Self.keys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(WeightUnit.kg.rawValue, forKey: Pref.unit)
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        timer = RestTimer(defaults: UserDefaults(suiteName: "cloud-voice-tests")!)
        logger = VoiceLogger(source: Silent(), timer: timer)
        logger.undoSeconds = 60   // 新开的模拟器上，系统第一次开锁屏卡片要等很久，提示不能先消失
        logger.activate(container)
        logger.assistant = nil
        cloud = FakeCloud()
        logger.cloud = { [cloud] in cloud }
    }

    override func tearDown() async throws {
        logger.dismiss()
        timer.stop()
        VoiceLogger.shared.activate(container)
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        UserDefaults(suiteName: "cloud-voice-tests")?.removePersistentDomain(forName: "cloud-voice-tests")
    }

    private func workout(_ keys: String...) throws -> Workout {
        let workout = Workout(name: "推日")
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: 3, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        try context.save()
        return workout
    }
    private func state(_ workout: Workout) -> [String] {
        workout.sortedEntries.map { e in "\(e.exerciseName) \(e.restSeconds) " + e.sortedSets.map { "\($0.isCompleted ? "✓" : "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ") }
    }
    /// 每周两天：明天和三天后，共三周
    private func program(from today: Date = Date()) throws -> Program {
        let program = Program(name: "两分化", startDate: today, weeks: 3)
        context.insert(program)
        for week in 0..<3 {
            for (i, (title, offset, items)) in [("推日", 1, [PlannedExercise("bench_press", 4, 8), PlannedExercise("db_fly", 3, 12)]), ("腿日", 3, [PlannedExercise("squat", 5, 5)])].enumerated() {
                let day = ProgramDay(order: week * 2 + i, week: week + 1, title: title, date: Calendar.training.day(today, offset: week * 7 + offset), items: items)
                context.insert(day)
                day.program = program
            }
        }
        try context.save()
        return program
    }
    private func plan(_ program: Program) -> [String] {
        program.sortedDays.map { day in "\(day.title) " + day.items.map { "\($0.exerciseKey) \($0.workSets)×\($0.reps)" + ($0.weightKg > 0 ? "@\(SetValues.number($0.weightKg))" : "") }.joined(separator: " ") }
    }
    private func weekday(_ offset: Int) -> String { CloudPrompt.weekday(Calendar.training.day(Date(), offset: offset)) }

    private func say(_ text: String, _ reply: String) async throws -> String {
        cloud.replies.append(.success(reply))
        return try await logger.handle(text).text
    }
    private func failure(_ body: () async throws -> Void) async -> String {
        do { try await body(); return "没有报错" } catch let error as VoiceQuestion { return "问：" + error.text } catch { return (error as? VoiceError)?.message ?? "\(error)" }
    }

    /// 「完成」「下一个动作」不用问云端；云端把「这个动作做完了」当成结束训练时也不照做
    func testCloudCannotFinishByMistake() async throws {
        logger.undoSeconds = 0.05
        let workout = try workout("bench_press")
        for _ in 0..<3 { _ = try await logger.handle("完成") }
        XCTAssertTrue(TrainingFlow.isAllDone(workout))
        _ = try await logger.handle("下一个动作")
        _ = try await logger.handle("完成")
        XCTAssertEqual(workout.completedSets.count, 3)
        let finish = #"[{"do":"finish","exercise":"","to":"","day":"","sets":[],"number":-1,"note":""}]"#
        _ = try await say("卧推这个动作我练完了", finish)
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertNil(workout.endedAt)
        _ = try await say("今天就到这里吧", finish)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertNotNil(workout.endedAt)
    }

    // MARK: - 设置

    func testDefaultsToOnDevice() {
        XCTAssertEqual(VoiceProvider.current, .onDevice)
        XCTAssertNil(CloudAPI.current())
        XCTAssertEqual(VoiceProvider.claude.model?.id, "claude-sonnet-5-6")
        XCTAssertEqual(VoiceProvider.gpt.model?.id, "gpt-6.1-terra")
        // 自己选过的照旧
        VoiceProvider.gpt.model = VoiceProvider.gpt.models.first { $0.id == "gpt-6.2-sol" }
        XCTAssertEqual(VoiceProvider.gpt.model?.id, "gpt-6.2-sol")
        VoiceProvider.claude.model = VoiceProvider.claude.models.last
        XCTAssertEqual(VoiceProvider.claude.model, VoiceProvider.claude.models.last)
        UserDefaults.standard.set("下架的型号", forKey: Pref.voiceModel + "claude")
        XCTAssertEqual(VoiceProvider.claude.model?.id, "claude-sonnet-5-6")
        let ids = VoiceProvider.allCases.flatMap(\.models).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    /// 选了、同意了、填了 key，三样都有才会发出去
    func testNeedsConsentAndKey() throws {
        let key = KeychainItem(service: "voice-key", account: "gpt"), old = key.read()
        defer { if let old { _ = key.write(old) } else { key.delete() } }
        key.delete()
        VoiceProvider.current = .gpt
        XCTAssertNil(CloudAPI.current())
        XCTAssertTrue(key.write("sk-test"))
        XCTAssertNil(CloudAPI.current(), "还没同意")
        VoiceProvider.gpt.hasConsent = true
        XCTAssertEqual(CloudAPI.current()?.key, "sk-test")
        key.delete()
        XCTAssertNil(CloudAPI.current())
        XCTAssertNil(key.read())
    }

    /// key、同意和选择都不能跟着备份走
    func testSettingsStayOnThisPhone() {
        for key in Self.keys.dropFirst() {
            XCTAssertFalse(BackupPreferences.isIncluded(key), key)
        }
    }

    // MARK: - 请求和回答

    func testRequestBodies() throws {
        let workout = try workout("bench_press")
        workout.bodyWeightKg = 71.3
        workout.note = "左肩有点疼"
        _ = try program()
        let prompt = CloudPrompt("以后\"周一\"卧推\n改成 5 组", interpreter: VoiceInterpreter(workout: workout, current: workout.sortedEntries[0], context: context), program: ProgramService.active(in: context), rest: nil, unit: .kg)
        for provider in [VoiceProvider.claude, .gpt] {
            let body = CloudAPI(provider: provider, model: try XCTUnwrap(provider.model), key: "sk-secret").body(prompt)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any], provider.title)
            XCTAssertEqual(json["model"] as? String, provider.model?.id)
            XCTAssertFalse(body.contains("sk-secret"), "key 只放在请求头里")
            if provider == .gpt {
                XCTAssertEqual(json["store"] as? Bool, false)
                XCTAssertEqual((json["reasoning"] as? [String: Any])?["effort"] as? String, "low", "思考强度")
            }
            for hidden in ["71.3", "左肩"] { XCTAssertFalse(body.contains(hidden), "不该发送：\(hidden)") }
        }
        XCTAssertTrue(prompt.user.contains("1. 杠铃卧推：3 组，计划 60×10"), prompt.user)
        XCTAssertTrue(prompt.user.contains("\(weekday(1)) 推日：杠铃卧推 4 组 8 次"), prompt.user)
        XCTAssertEqual(prompt.user.components(separatedBy: "推日：").count, 2, "每周一样的只写一次")
    }

    func testReadsReplies() {
        func text(_ json: String, _ provider: VoiceProvider) -> String? { CloudAPI.text(Data(json.utf8), provider) }
        XCTAssertEqual(text(#"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"{}"}]}"#, .claude), "{}")
        for reason in ["max_tokens", "refusal", "schema_enforcement_failed"] { XCTAssertNil(text(#"{"stop_reason":"\#(reason)","content":[{"type":"text","text":"{}"}]}"#, .claude), reason) }
        XCTAssertEqual(text(#"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"{}"}]}]}"#, .gpt), "{}")
        XCTAssertNil(text(#"{"status":"incomplete","output":[]}"#, .gpt))
        XCTAssertEqual(CloudAPI.problem(401, Data()), .badKey)
        XCTAssertEqual(CloudAPI.problem(400, Data("Your credit balance is too low".utf8)), .noCredit)
        XCTAssertEqual(CloudAPI.problem(429, Data("insufficient_quota".utf8)), .noCredit)
        XCTAssertEqual(CloudAPI.problem(429, Data()), .busy)
        XCTAssertEqual(CloudAPI.problem(404, Data()), .noModel)
    }

    // MARK: - 今天的训练

    func testSeveralActionsUndoTogether() async throws {
        let workout = try workout("bench_press", "squat"), before = state(workout)
        let text = try await say("卧推每边20做了8个，休息改两分钟，深蹲不做了", """
            [{"do":"log","sets":[{"weight":20,"perSide":true,"reps":8}]},{"do":"setRest","number":120},{"do":"remove","exercise":"杠铃深蹲"}]
            """)
        XCTAssertEqual(state(workout), ["杠铃卧推 120 ✓60×8 60×10 60×10"], text)
        logger.undo()
        XCTAssertEqual(state(workout), before)
        XCTAssertEqual(cloud.prompts.count, 1)
    }

    /// 一句话记了一组又改了休息，撤销后回到说之前的那次休息；中途失败也一样
    func testUndoResumesEarlierRest() async throws {
        let workout = try workout("bench_press"), before = state(workout)
        timer.start(300)
        let rest = try XCTUnwrap(timer.current)
        _ = try await say("做了8个，休息改两分钟", #"[{"do":"log","sets":[{"reps":8}]},{"do":"setRest","number":120}]"#)
        XCTAssertNotEqual(timer.current, rest)
        logger.undo()
        XCTAssertEqual(state(workout), before)
        XCTAssertEqual(timer.current, rest)

        cloud.replies = [.success(#"[{"do":"log","sets":[{"reps":8}]},{"do":"remove","exercise":"杠铃深蹲"}]"#)]
        _ = await failure { _ = try await logger.handle("做了8个，深蹲不做了") }
        XCTAssertEqual(state(workout), before)
        XCTAssertEqual(timer.current, rest, "没做成的一句话不能把休息弄没")
    }

    /// 记完一组接着换掉或删掉这个动作：组是重建的，重量和打勾也要回到说之前
    func testUndoLogThenSwapOrRemove() async throws {
        let workout = try workout("bench_press"), before = state(workout)
        for second in [#"{"do":"replace","exercise":"杠铃卧推","to":"俯卧撑"}"#, #"{"do":"remove","exercise":"杠铃卧推"}"#] {
            _ = try await say("80公斤做了8个，后面不推了", #"[{"do":"log","sets":[{"weight":80,"reps":8}]},"# + second + "]")
            XCTAssertNotEqual(state(workout), before, second)
            logger.undo()
            XCTAssertEqual(state(workout), before, second)
            XCTAssertTrue(logger.isQuiet, "没有后来改过的，不用提示")
        }
    }

    /// 同一句里先改成绩、加组、改休息或换动作，再把它换掉或删掉：每一步都要撤得回来
    func testUndoEditThenSwapOrRemove() async throws {
        let workout = try workout("bench_press", "db_fly"), bench = "杠铃卧推"
        func supersets() -> [String] { workout.sortedEntries.map(\.supersetID) }
        func action(_ kind: String, _ exercise: String = "", _ more: String = "") -> String { #"{"do":"\#(kind)","exercise":"\#(exercise)"\#(more)}"# }
        let correct = action("correct", "", #","sets":[{"reps":6}]"#), addSets = action("addSets", bench, #","number":2"#), rest = action("setRest", bench, #","number":45"#)
        let remove = action("remove", bench), swap = action("replace", bench, #","to":"俯卧撑""#)
        let common = [
            [addSets, remove], [addSets, swap], [rest, remove], [rest, swap], [swap, action("replace", "俯卧撑", #","to":"绳索夹胸""#)], [swap, action("remove", "俯卧撑")], [remove, action("remove", "哑铃飞鸟")],
            [action("add", "杠铃深蹲", #","number":2"#), action("replace", "杠铃深蹲", #","to":"倒蹬""#)],
        ]
        func check(_ sentences: [[String]], line: UInt = #line) async throws {
            let before = state(workout), groups = supersets()
            for sentence in sentences {
                let reply = "[" + sentence.joined(separator: ",") + "]"
                _ = try await say("改几处", reply)
                XCTAssertNotEqual(state(workout), before, reply, line: line)
                logger.undo()
                XCTAssertEqual(state(workout), before, reply, line: line)
                XCTAssertEqual(supersets(), groups, reply, line: line)
                XCTAssertTrue(logger.isQuiet, "后来没有改过，不用提示：\(reply)", line: line)
                // 最后一件做不了，前面的也不留
                cloud.replies = [.success("[" + (sentence + [action("remove", "传统硬拉")]).joined(separator: ",") + "]")]
                _ = await failure { _ = try await logger.handle("改几处") }
                XCTAssertEqual(state(workout), before, "整句没做成：\(reply)", line: line)
                XCTAssertEqual(supersets(), groups, reply, line: line)
                logger.dismiss()
            }
        }
        // 一组都没做，动作会整个重建；做过一组，换动作时原来的还留着
        try await check(common)
        _ = try await logger.handle("80公斤8个")
        try await check(common + [[correct, remove], [correct, swap], [correct, addSets, rest, swap, remove]])
        WorkoutService.group(workout.sortedEntries, in: workout)
        try await check(common + [[correct, remove]])
    }

    /// 一件做不了，前面的也不留
    func testAllOrNothingAndFollowUp() async throws {
        let workout = try workout("bench_press"), before = state(workout)
        cloud.replies = [.success(#"[{"do":"log","sets":[{"reps":8}]},{"do":"replace","exercise":"杠铃卧推","to":""}]"#)]
        let asked = await failure { _ = try await logger.handle("做了8个，然后换个动作") }
        XCTAssertTrue(asked.hasPrefix("问："), asked)
        XCTAssertEqual(state(workout), before)
        guard case .question = logger.phase else { return XCTFail("\(logger.phase)") }

        // 接着说的话要连上一句一起发过去；就算像一组成绩也不直接记
        _ = try await say("60公斤8个", #"[{"do":"replace","exercise":"杠铃卧推","to":"俯卧撑"}]"#)
        XCTAssertTrue(cloud.prompts[1].user.contains("做了8个，然后换个动作"), cloud.prompts[1].user)
        XCTAssertEqual(workout.sortedEntries.map(\.exerciseName), ["俯卧撑"])
        // 之后就不带了
        _ = try await say("再来一组俯卧撑吧", #"[{"do":"addSets","number":1}]"#)
        XCTAssertFalse(cloud.prompts[2].user.contains("你问了"))
    }

    func testChecksAnswers() async throws {
        let workout = try workout("bench_press"), before = state(workout)
        for (reply, expected) in [
            ("[]", "没有改动：「随便」"), (#"[{"do":"ask","note":"哪个动作？"}]"#, "问：哪个动作？"),
            (#"[{"do":"log","sets":[{"weight":5000,"reps":8}]}]"#, "问：数字好像不对，再说一次？"), (#"[{"do":"log","sets":[]}]"#, "问：这组做了多少？"),
            (#"[{"do":"remove","exercise":"杠铃深蹲"}]"#, "问：这次训练里没有杠铃深蹲，你说的是哪个动作？"), (#"[{"do":"setRest","number":-1}]"#, "问：每组休息多久？"),
            (#"[{"do":"correct","sets":[{"reps":8}]}]"#, VoiceError.nothingDone.message), (#"[{"do":"undo"}]"#, VoiceError.nothingToUndo.message),
            (#"[{"do":"plan.remove","day":"周一","exercise":"杠铃卧推"}]"#, "没有启用中的计划"),
        ] {
            cloud.replies = [.success(reply)]
            let got = await failure { _ = try await logger.handle("随便") }
            XCTAssertEqual(got, expected, reply)
            XCTAssertEqual(state(workout), before, reply)
            logger.dismiss()
        }
    }

    /// 纠错时点了名，但这场没练这个动作：问清楚，不能去改刚做完的那一组
    func testCorrectingAnExerciseNotInThisWorkout() async throws {
        let workout = try workout("bench_press", "db_fly")
        for (i, set) in workout.sortedEntries.flatMap(\.sortedSets).enumerated() where i != 2 { (set.isCompleted, set.completedAt) = (true, Date(timeIntervalSinceNow: Double(i) - 60)) }
        try context.save()
        let before = state(workout)
        cloud.replies = [.success(#"[{"do":"correct","exercise":"杠铃深蹲","sets":[{"weight":100,"unit":"kg","reps":5}]}]"#)]
        let got = await failure { _ = try await logger.handle("刚才深蹲其实是 100 公斤 5 个") }
        XCTAssertEqual(got, "问：这次训练里没有杠铃深蹲，你说的是哪个动作？")
        XCTAssertEqual(state(workout), before)
        logger.dismiss()
        // 点名练过的，改它最近做完的一组；没点名的，改整场最近做完的一组
        _ = try await say("刚才卧推其实是 100 公斤 5 个", #"[{"do":"correct","exercise":"杠铃卧推","sets":[{"weight":100,"unit":"kg","reps":5}]}]"#)
        XCTAssertEqual(workout.sortedEntries[0].sortedSets.map(\.reps), [10, 5, 10])
        _ = try await say("刚才那组其实是 6 个", #"[{"do":"correct","sets":[{"reps":6}]}]"#)
        XCTAssertEqual(workout.sortedEntries[1].sortedSets.map(\.reps), [10, 10, 6])
    }

    /// 有氧没说几组就是一次；计时的和力量的照旧
    func testCardioIsOneSetUnlessSaid() async throws {
        func added(_ said: String, _ reply: String) async throws -> [String] {
            let workout = try workout("bench_press")
            defer { context.delete(workout) }
            _ = try await say(said, reply)
            return try XCTUnwrap(workout.sortedEntries.last).sortedSets.map { "\($0.durationSeconds)秒 \($0.reps)" }
        }
        let run = try await added("加个跑步，20 分钟", #"[{"do":"add","exercise":"跑步机跑步","sets":[{"seconds":1200}]}]"#)
        XCTAssertEqual(run, ["1200秒 0"])
        let plain = try await added("加个跑步", #"[{"do":"add","exercise":"跑步机跑步"}]"#)
        XCTAssertEqual(plain.count, 1)
        let intervals = try await added("加个跑步，3 组，每组 5 分钟", #"[{"do":"add","exercise":"跑步机跑步","sets":[{"seconds":300}],"number":3}]"#)
        XCTAssertEqual(intervals, Array(repeating: "300秒 0", count: 3))
        let plank = try await added("加个平板支撑，一分钟", #"[{"do":"add","exercise":"平板支撑","sets":[{"seconds":60}]}]"#)
        XCTAssertEqual(plank, Array(repeating: "60秒 0", count: 3))
        let squat = try await added("加个深蹲", #"[{"do":"add","exercise":"杠铃深蹲"}]"#)
        XCTAssertEqual(squat.count, 3)
    }

    /// 删掉或换掉动作后换了单位再撤销：没做的组换成杠上装得出来的重量，和别的没做的组一样；做完的不动
    func testUndoAfterSwitchingUnits() async throws {
        for (said, reply) in [("卧推不做了", #"[{"do":"remove","exercise":"杠铃卧推"}]"#), ("卧推换成俯卧撑", #"[{"do":"replace","exercise":"杠铃卧推","to":"俯卧撑"}]"#)] {
            UserDefaults.standard.set(WeightUnit.kg.rawValue, forKey: Pref.unit)
            let workout = try workout("bench_press", "squat")
            workout.sortedEntries[0].sortedSets[0].isCompleted = true
            _ = try await say(said, reply)
            UserDefaults.standard.set(WeightUnit.lb.rawValue, forKey: Pref.unit)
            TrainingFlow.convertPending(in: workout, from: .kg, to: .lb)
            logger.undo()
            func pounds(_ i: Int) -> [Double] { workout.sortedEntries[i].sortedSets.map { (WeightUnit.lb.fromKg($0.weightKg) * 100).rounded() / 100 } }
            XCTAssertEqual(pounds(0), [132.28, 135, 135], said)
            XCTAssertEqual(pounds(1), [135, 135, 135], said)
            context.delete(workout)
        }
    }

    /// 「再加一组」做完了才撤销：那组留着，要说清楚；只做了一部分的撤掉没做的
    func testUndoAddedSetsAlreadyDone() async throws {
        let workout = try workout("bench_press"), add = #"[{"do":"addSets","exercise":"杠铃卧推","number":2}]"#
        func sets() -> [SetEntry] { workout.sortedEntries[0].sortedSets }
        func finish(_ range: Range<Int>) { for set in sets()[range] { (set.isCompleted, set.completedAt) = (true, Date()) } }
        _ = try await say("卧推再加两组", add)
        logger.undo()
        XCTAssertEqual(sets().count, 3)
        XCTAssertTrue(logger.isQuiet, "都撤掉了，不用多说")

        _ = try await say("卧推再加两组", add)
        finish(0..<4)
        logger.undo()
        XCTAssertEqual(sets().count, 4)
        XCTAssertFalse(logger.isQuiet, "有一组做完了，留着没动，要告诉用户")
        logger.dismiss()

        _ = try await say("卧推再加两组", add)
        finish(0..<6)
        logger.undo()
        XCTAssertEqual(sets().count, 6)
        XCTAssertFalse(logger.isQuiet)
    }

    /// 重量没说时用前一组的，磅和每边都由 App 换算
    func testFillsInValues() async throws {
        let workout = try workout("bench_press")
        _ = try await say("一百三十五磅八个，接着又做了六个", #"[{"do":"log","sets":[{"weight":135,"unit":"lb","reps":8},{"reps":6}],"number":8}]"#)
        let sets = workout.sortedEntries[0].sortedSets
        XCTAssertEqual(sets[0].weightKg, 61.23, accuracy: 0.05)
        XCTAssertEqual(sets[1].weightKg, sets[0].weightKg, accuracy: 0.01)
        XCTAssertEqual(sets.map(\.reps), [8, 6, 10])
        XCTAssertEqual(sets[0].rpe, 8)
    }

    /// 简单的一句不用联网
    func testPlainSetsStayOnPhone() async throws {
        let workout = try workout("bench_press")
        _ = try await logger.handle("62.5公斤8个")
        _ = try await logger.handle("撤销")
        _ = try await logger.handle("8个")
        XCTAssertEqual(cloud.prompts.count, 0)
        XCTAssertEqual(state(workout), ["杠铃卧推 \(workout.sortedEntries[0].restSeconds) ✓60×8 60×10 60×10"])
        // 有别的内容就要问
        for text in ["老王62.5公斤做了8个", "每边20做了8个", "以后62.5公斤8个", "不是8个"] {
            cloud.replies = [.success("[]")]
            _ = await failure { _ = try await logger.handle(text) }
        }
        XCTAssertEqual(cloud.prompts.count, 4)
    }

    func testFallsBackToPhone() async throws {
        let workout = try workout("bench_press")
        cloud.replies = [.failure(.offline)]
        let note = try await logger.handle("每边20做了8个")
        XCTAssertEqual(note.warning, "没连上 Claude，这次由本机判断")
        XCTAssertEqual(state(workout)[0].split(separator: " ")[2], "✓60×8")
        XCTAssertEqual(UserDefaults.standard.string(forKey: Pref.voiceProblem), "没连上 Claude")

        cloud.replies = [.failure(.badKey)]
        let plan = await failure { _ = try await logger.handle("以后周一卧推改成5组") }
        XCTAssertEqual(plan, "Claude 的 key 不能用，本机没听懂")

        // 回答问题时断网：本机不知道问了什么，不能当成新的成绩
        let before = state(workout)
        cloud.replies = [.success(#"[{"do":"ask","note":"哪个动作？"}]"#), .failure(.slow)]
        _ = await failure { _ = try await logger.handle("记一组飞鸟") }
        let answer = await failure { _ = try await logger.handle("20公斤10个") }
        XCTAssertEqual(answer, "Claude 太久没回答，请把整句话再说一次")
        XCTAssertEqual(state(workout), before)

        _ = try await say("再来一组", #"[{"do":"addSets"}]"#)
        XCTAssertNil(UserDefaults.standard.string(forKey: Pref.voiceProblem), "连上后就不再提示")
    }

    /// 没用云端时，说计划的话不能当成今天的成绩
    func testPhoneNeverLogsPlans() async throws {
        let workout = try workout("bench_press"), before = state(workout)
        logger.cloud = { nil }
        for text in ["以后周一卧推改成5组8个", "计划里卧推改成80公斤5个", "from now on bench 5 sets of 5", "change push day bench to 5 sets of 8"] {
            let got = await failure { _ = try await logger.handle(text) }
            XCTAssertEqual(got, VoiceError.needsCloud.message, text)
        }
        XCTAssertEqual(state(workout), before)
    }

    // MARK: - 长期计划

    func testPlanWaitsForConfirmation() async throws {
        let workout = try workout("bench_press"), program = try program(), before = plan(program)
        let reply = #"[{"do":"plan.set","day":"\#(weekday(1))","exercise":"杠铃卧推","number":5},{"do":"plan.replace","day":"\#(weekday(1))","exercise":"哑铃飞鸟","to":"绳索夹胸"}]"#
        cloud.replies = [.success(reply)]
        let said = await failure { _ = try await logger.handle("以后推日卧推改五组，飞鸟换成绳索夹胸") }
        XCTAssertTrue(said.hasPrefix("要改长期计划，请打开 App 确认。"), said)
        guard case .confirm(let change) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(change.count, 3)
        XCTAssertEqual(change.rows.count, 2)
        XCTAssertEqual(change.rows[0].before, "杠铃卧推 4 组 × 8 次")
        XCTAssertEqual(change.rows[0].after, "杠铃卧推 5 组 × 8 次")
        XCTAssertEqual(plan(program), before, "确认前不能动")

        _ = try? await logger.handle("撤销")
        XCTAssertEqual(plan(program), before)
        XCTAssertNil(logger.change)
        guard case .idle = logger.phase else { return XCTFail("\(logger.phase)") }

        cloud.replies = [.success(reply)]
        _ = await failure { _ = try await logger.handle("以后推日卧推改五组，飞鸟换成绳索夹胸") }
        // 说「可以」也行，不用再问模型
        _ = try await logger.handle("可以")
        XCTAssertEqual(cloud.prompts.count, 2)
        let changed = plan(program)
        XCTAssertEqual(changed.filter { $0.hasPrefix("推日 bench_press 5×8 ") && !$0.contains("db_fly") }.count, 3, "\(changed)")
        XCTAssertEqual(changed.filter { $0.hasPrefix("腿日") }, before.filter { $0.hasPrefix("腿日") })
        XCTAssertEqual(state(workout).count, 1, "今天的训练不变")
        logger.undo()
        XCTAssertEqual(plan(program), before)
    }

    /// 一句话里既有今天的，又有以后的
    func testTodayAndPlanTogether() async throws {
        let workout = try workout("bench_press"), program = try program(), before = (state(workout), plan(program))
        let reply = #"[{"do":"log","sets":[{"reps":8}]},{"do":"plan.remove","day":"全部","exercise":"哑铃飞鸟"}]"#
        cloud.replies = [.success(reply)]
        _ = await failure { _ = try await logger.handle("做了8个，以后都不做飞鸟了") }
        XCTAssertTrue(state(workout)[0].contains("✓60×8"))
        logger.decline()
        XCTAssertTrue(state(workout)[0].contains("✓60×8"), "不改计划，今天的留着")
        XCTAssertEqual(plan(program), before.1)
        logger.undo()
        XCTAssertEqual(state(workout), before.0)

        cloud.replies = [.success(reply)]
        _ = await failure { _ = try await logger.handle("做了8个，以后都不做飞鸟了") }
        logger.confirm()
        XCTAssertFalse(plan(program).contains { $0.contains("db_fly") })
        logger.undo()
        XCTAssertEqual(state(workout), before.0)
        XCTAssertEqual(plan(program), before.1)
    }

    /// 等确认时计划在别处改过，就不能再写
    func testPlanChangedMeanwhile() async throws {
        _ = try workout("bench_press")
        let program = try program()
        cloud.replies = [.success(#"[{"do":"plan.set","day":"全部","exercise":"杠铃深蹲","sets":[{"weight":100}]}]"#)]
        _ = await failure { _ = try await logger.handle("深蹲以后都用100公斤") }
        let leg = try XCTUnwrap(program.sortedDays.first { $0.title == "腿日" })
        leg.items = [PlannedExercise("squat", 3, 3)]
        let before = plan(program)
        logger.confirm()
        XCTAssertEqual(plan(program), before)
        guard case .failed = logger.phase else { return XCTFail("\(logger.phase)") }
    }

    func testPlanAlreadyLikeThat() async throws {
        _ = try workout("bench_press")
        let before = plan(try program())
        cloud.replies = [.success(#"[{"do":"plan.set","day":"全部","exercise":"杠铃卧推","number":4}]"#)]
        let got = await failure { _ = try await logger.handle("以后卧推都做4组") }
        XCTAssertEqual(got, "计划本来就是这样，没有改动")
        XCTAssertEqual(plan(try XCTUnwrap(ProgramService.active(in: context))), before)
    }

    /// 正在练的这次、已经练完的，都不改
    func testPlanLeavesPastAndRunningDays() throws {
        let workout = try workout("bench_press"), program = try program(), days = program.sortedDays
        (days[0].statusRaw, workout.programDayID) = (ProgramDay.Status.done.rawValue, days[2].id)
        var editor = editor(program, workout)
        try editor.apply(command(.planAdd, day: weekday(1), exercise: "俯卧撑", sets: [.init(reps: 15)], number: 3))
        let undo = try XCTUnwrap(editor.change).apply(in: context)
        XCTAssertEqual(days.filter { $0.items.contains { $0.exerciseKey == "push_up" } }.map(\.week), [3])
        XCTAssertEqual(undo?(), true)
        XCTAssertFalse(days.contains { $0.items.contains { $0.exerciseKey == "push_up" } })
    }

    /// 说「周一加上划船」没说几组：力量动作 5 组，说了就照说的，有氧不套
    func testPlanAddDefaultsToFiveSets() throws {
        let workout = try workout("bench_press"), program = try program()
        func added(_ exercise: String, _ sets: [CloudCommand.Row] = [], number: Double = -1) throws -> [PlannedSet] {
            var editor = editor(program, workout)
            try editor.apply(command(.planAdd, day: weekday(1), exercise: exercise, sets: sets, number: number))
            let undo = try XCTUnwrap(XCTUnwrap(editor.change).apply(in: context))
            defer { XCTAssertTrue(undo()) }
            return try XCTUnwrap(program.sortedDays.first { $0.title == "推日" }?.items.last).sets
        }
        XCTAssertEqual(try added("俯卧撑"), Array(repeating: PlannedSet(reps: 10), count: 5))
        XCTAssertEqual(try added("俯卧撑", [.init(reps: 15)]), Array(repeating: PlannedSet(reps: 15), count: 5))
        XCTAssertEqual(try added("俯卧撑", [.init(reps: 15)], number: 3), Array(repeating: PlannedSet(reps: 15), count: 3))
        XCTAssertEqual(try added("跑步机跑步").count, 1)
    }

    func testMovesDays() throws {
        let workout = try workout("bench_press"), program = Program(name: "p", startDate: Date(), weeks: 2)
        context.insert(program)
        // 2026-12-30 是周三
        let wednesday = try XCTUnwrap(Calendar.training.date(from: DateComponents(year: 2026, month: 12, day: 30)))
        for (i, offset) in [2, 5, 9, 12].enumerated() {   // 周五、周一、周五、周一
            let day = ProgramDay(order: i, week: 1, title: i % 2 == 0 ? "腿日" : "推日", date: Calendar.training.day(wednesday, offset: offset), items: [PlannedExercise("squat", 5, 5)])
            context.insert(day)
            day.program = program
        }
        func move(_ from: String, _ to: String) throws -> PlanChange? {
            var editor = PlanEditor(program, resolver: resolver(workout), today: wednesday)
            try editor.apply(command(.planMoveDay, to: to, day: from))
            return editor.change
        }
        func offsets() -> [Int] { program.sortedDays.map { Calendar.training.dateComponents([.day], from: wednesday, to: $0.date).day! } }
        let saturday = try XCTUnwrap(move("周五", "周六"))
        let undo = saturday.apply(in: context)
        XCTAssertEqual(offsets(), [3, 5, 10, 12])
        XCTAssertEqual(saturday.warnings, [])
        XCTAssertEqual(undo?(), true)
        XCTAssertEqual(offsets(), [2, 5, 9, 12])
        // 这周二已经过去，只能从下周开始；和别的训练撞在一天要提醒
        let tuesday = try XCTUnwrap(move("周五", "周二"))
        XCTAssertEqual(tuesday.count, 1)
        XCTAssertEqual(tuesday.warnings.count, 1)
        XCTAssertEqual(try move("周五", "周一")?.warnings.count, 2)
        XCTAssertThrowsError(try move("周四", "周五"))
        XCTAssertThrowsError(try move("周五", "周五"))
    }

    /// 一句话里对调、倒三步、连着往后挪：先挪原来就在那天的。提醒按全部挪完的样子写
    func testSwapsDays() throws {
        let workout = try workout("bench_press")
        // 2026-12-30 是周三。下周一开始，每个训练日各两周
        let wednesday = try XCTUnwrap(Calendar.training.date(from: DateComponents(year: 2026, month: 12, day: 30)))
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        func result(_ plan: [String: String], _ moves: (String, String)...) throws -> (days: [String: String], warnings: [String]) {
            let program = Program(name: "p", startDate: wednesday, weeks: 2)
            context.insert(program)
            defer { context.delete(program) }
            for week in 0..<2 {
                for (i, name) in names.enumerated() {
                    guard let title = plan[name] else { continue }
                    let day = ProgramDay(order: week * 7 + i, week: week + 1, title: title, date: Calendar.training.day(wednesday, offset: 5 + week * 7 + i), items: [PlannedExercise("squat", 5, 5)])
                    context.insert(day)
                    day.program = program
                }
            }
            var editor = PlanEditor(program, resolver: resolver(workout), today: wednesday)
            for (from, to) in moves { try editor.apply(command(.planMoveDay, to: to, day: from)) }
            let change = try XCTUnwrap(editor.change)
            XCTAssertNotNil(change.apply(in: context))
            var days: [String: String] = [:]
            for day in program.sortedDays.sorted(by: { ($0.date, $0.title) < ($1.date, $1.title) }) {
                let offset = try XCTUnwrap(Calendar.training.dateComponents([.day], from: wednesday, to: day.date).day) - 5
                XCTAssertEqual(offset / 7, day.week - 1, "不能挪到别的周去")
                if day.week == 1 { days[names[offset % 7], default: ""] += day.title }
            }
            return (days, change.warnings)
        }
        // 对调
        var got = try result(["周二": "A", "周四": "B"], ("周二", "周四"), ("周四", "周二"))
        XCTAssertEqual(got.days, ["周二": "B", "周四": "A"])
        XCTAssertEqual(got.warnings, [], "最后没有撞在一天的，不用提醒")
        // 三个轮换
        got = try result(["周一": "A", "周三": "B", "周五": "C"], ("周一", "周三"), ("周三", "周五"), ("周五", "周一"))
        XCTAssertEqual(got.days, ["周一": "C", "周三": "A", "周五": "B"])
        XCTAssertEqual(got.warnings, [])
        // 借一天空的，倒三步
        got = try result(["周二": "A", "周四": "B"], ("周二", "周三"), ("周四", "周二"), ("周三", "周四"))
        XCTAssertEqual(got.days, ["周二": "B", "周四": "A"])
        XCTAssertEqual(got.warnings, [])
        // 连着往后挪
        got = try result(["周二": "A", "周三": "B"], ("周二", "周三"), ("周三", "周四"))
        XCTAssertEqual(got.days, ["周三": "A", "周四": "B"])
        XCTAssertEqual(got.warnings, [])
        // 真的撞在一天：说的是那一天
        got = try result(["周二": "A", "周三": "B", "周四": "C"], ("周二", "周四"), ("周四", "周三"))
        XCTAssertEqual(got.days, ["周三": "BC", "周四": "A"])
        XCTAssertEqual(got.warnings.count, 1)
        XCTAssertTrue(got.warnings[0].contains("周三"), got.warnings[0])
        got = try result(["周二": "A", "周四": "B"], ("周二", "周六"), ("周四", "周六"))
        XCTAssertEqual(got.days, ["周六": "AB"])
        XCTAssertEqual(got.warnings.count, 1)
        XCTAssertTrue(got.warnings[0].contains("周六"), got.warnings[0])
    }

    /// 计划里已经有的动作说「加一组」：在原来的组数上加，别的不变
    func testPlanAddsSetsToExisting() throws {
        let workout = try workout("bench_press"), program = try program(), push = program.sortedDays.filter { $0.title == "推日" }
        // 有热身、每组次数不同、每周组数也不同
        var item = try XCTUnwrap(push[0].items.first)
        item.sets = [PlannedSet(reps: 5, kind: .warmup), PlannedSet(reps: 8, weightKg: 80), PlannedSet(reps: 6, weightKg: 85)]
        item.restSeconds = 200
        push[0].items[0] = item
        func add(_ number: Double, _ sets: [CloudCommand.Row] = []) throws -> PlanChange {
            var editor = editor(program, workout)
            try editor.apply(command(.planAdd, day: weekday(1), exercise: "杠铃卧推", sets: sets, number: number))
            return try XCTUnwrap(editor.change)
        }
        func after(_ change: PlanChange) throws -> [[PlannedExercise]] {
            let undo = try XCTUnwrap(change.apply(in: context)), items = push.map(\.items)
            XCTAssertTrue(undo())
            return items
        }
        let others = push.map { $0.items[1] }
        let one = try add(1), changed = try after(one)
        XCTAssertEqual(changed[0][0].sets, item.sets + [item.sets[2]])
        XCTAssertEqual(changed[0][0].restSeconds, 200)
        XCTAssertEqual(changed[1][0].sets, Array(repeating: push[1].items[0].sets[0], count: 5))
        XCTAssertEqual(changed.map { $0[1] }, others, "别的动作不变")
        XCTAssertEqual(one.count, 3)
        XCTAssertEqual(one.rows.map(\.day).map { $0.components(separatedBy: " · ").last }, ["第 1 周", "第 2–3 周"], "每周安排不一样，分开写清楚")
        XCTAssertEqual(one.rows.map(\.before), ["杠铃卧推 热身 1 组 + 2 组 · 80×8 · 85×6 kg", "杠铃卧推 4 组 × 8 次"])
        XCTAssertEqual(one.rows.map(\.after), ["杠铃卧推 热身 1 组 + 3 组 · 80×8 · 85×6 · 85×6 kg", "杠铃卧推 5 组 × 8 次"])
        XCTAssertEqual(one.warnings.count, 1, "每周组数不同要说明")
        // 模型常把计划里现在的重量和次数也填上，那不算要改
        XCTAssertEqual(try after(add(1, [.init(weight: 80, unit: "kg", reps: 8)])), changed)
        // 真的说了别的重量，只用在新加的组上
        let light = try after(add(2, [.init(weight: 60, unit: "kg", reps: 12)]))
        XCTAssertEqual(light[0][0].sets, item.sets + Array(repeating: PlannedSet(reps: 12, weightKg: 60), count: 2))
        XCTAssertThrowsError(try add(19), "加完超过 20 组，多半是听错了")
    }

    /// 「加一组 10 个的」就是 10 个，哪怕别的周正好也是 10 个；模型自己填上的不算
    func testPlanAddUsesWhatWasSaid() async throws {
        _ = try workout("bench_press")
        let program = try program(), push = program.sortedDays.filter { $0.title == "推日" }
        for (day, (weight, reps)) in zip(push, [(60.0, 8), (62.5, 9), (65.0, 10)]) { day.items[0].sets = Array(repeating: PlannedSet(reps: reps, weightKg: weight), count: 2) }
        try context.save()
        /// 每周新加的那一组
        func added(_ said: String, _ row: String) async throws -> [String] {
            cloud.replies = [.success(#"[{"do":"plan.add","day":"\#(weekday(1))","exercise":"杠铃卧推","number":1,"sets":[\#(row)]}]"#)]
            _ = await failure { _ = try await logger.handle(said) }
            logger.confirm()
            let result = push.map { day in "\(day.items[0].workSets):" + (day.items[0].sets.last.map { "\(SetValues.number($0.weightKg))×\($0.reps)" } ?? "") }
            logger.undo()
            return result
        }
        for (said, row, expected) in [
            ("以后卧推加一组", "", ["3:60×8", "3:62.5×9", "3:65×10"]),
            ("以后卧推加一组", #"{"weight":60,"unit":"kg","reps":8}"#, ["3:60×8", "3:62.5×9", "3:65×10"]),
            ("以后卧推加一组，做到8组", #"{"weight":60,"unit":"kg","reps":8}"#, ["3:60×8", "3:62.5×9", "3:65×10"]),
            ("以后卧推加一组10个的", #"{"reps":10}"#, ["3:60×10", "3:62.5×10", "3:65×10"]),
            ("以后卧推加一组十个的", #"{"weight":60,"unit":"kg","reps":10}"#, ["3:60×10", "3:62.5×10", "3:65×10"]),
            ("以后卧推加一组八个的", #"{"reps":8}"#, ["3:60×8", "3:62.5×8", "3:65×8"]),
            ("以后卧推加一组60公斤15个", #"{"weight":60,"unit":"kg","reps":15}"#, ["3:60×15", "3:60×15", "3:60×15"]),
            ("from now on add a set of bench at 65 kilos for eight", #"{"weight":65,"unit":"kg","reps":8}"#, ["3:65×8", "3:65×8", "3:65×8"]),
        ] {
            let got = try await added(said, row)
            XCTAssertEqual(got, expected, "\(said) \(row)")
        }
    }

    /// 模型把「加一组」写成改后的总数、把看到的第一周的数也填上时，不能把别的周、别的组抹平（issue #11）
    func testPlanSetNeverFlattens() async throws {
        _ = try workout("bench_press")
        let program = try program(), push = program.sortedDays.filter { $0.title == "推日" }
        for (day, (weight, reps)) in zip(push, [(70.0, 6), (72.5, 5), (75.0, 4)]) {
            day.items[0].sets = [PlannedSet(reps: 5, weightKg: 40, kind: .warmup), PlannedSet(reps: reps + 2, weightKg: weight - 10)] + Array(repeating: PlannedSet(reps: reps, weightKg: weight), count: 3)
        }
        try context.save()
        func result(_ said: String, _ actions: String...) async throws -> (bench: [String], fly: [String], rows: Int) {
            cloud.replies = [.success("[\(actions.joined(separator: ","))]")]
            _ = await failure { _ = try await logger.handle(said) }
            guard case .confirm(let change) = logger.phase else { XCTFail("\(said) \(logger.phase)"); return ([], [], 0) }
            logger.confirm()
            func text(_ i: Int) -> [String] { push.map { $0.items[i].sets.map { "\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ") } }
            let result = (text(0), text(1), change.rows.count)
            logger.undo()
            return result
        }
        func set(_ exercise: String, _ number: Int, _ row: String = "") -> String { #"{"do":"plan.set","day":"\#(weekday(1))","exercise":"\#(exercise)","number":\#(number),"sets":[\#(row)]}"# }
        let weeks = ["40×5 60×8 70×6 70×6 70×6", "40×5 62.5×7 72.5×5 72.5×5 72.5×5", "40×5 65×6 75×4 75×4 75×4"], seen = #"{"weight":70,"unit":"kg","reps":6}"#
        let oneMore = ["\(weeks[0]) 70×6", "\(weeks[1]) 72.5×5", "\(weeks[2]) 75×4"]

        var got = try await result("以后推日卧推加一组", set("杠铃卧推", 5, seen))
        XCTAssertEqual(got.bench, oneMore)
        XCTAssertEqual(got.rows, 3, "每周各写一行")
        got = try await result("以后推日卧推多做两组", set("杠铃卧推", 6, seen))
        XCTAssertEqual(got.bench[2], "\(weeks[2]) 75×4 75×4")
        got = try await result("以后推日卧推加一组60公斤12个", set("杠铃卧推", 5, #"{"weight":60,"unit":"kg","reps":12}"#))
        XCTAssertEqual(got.bench, weeks.map { "\($0) 60×12" }, "说了的数只用在新加的组上")
        got = try await result("以后推日卧推改成5组", set("杠铃卧推", 5, seen))
        XCTAssertEqual(got.bench, oneMore, "只说了几组，重量和次数不动")
        got = try await result("以后推日卧推都做10个", set("杠铃卧推", 4, #"{"weight":70,"unit":"kg","reps":10}"#))
        XCTAssertEqual(got.bench, ["40×5 60×10 70×10 70×10 70×10", "40×5 62.5×10 72.5×10 72.5×10 72.5×10", "40×5 65×10 75×10 75×10 75×10"], "只改次数，每组的重量留着")
        got = try await result("以后推日卧推改成70公斤", set("杠铃卧推", -1, seen))
        XCTAssertEqual(got.bench, ["40×5 70×8 70×6 70×6 70×6", "40×5 70×7 70×5 70×5 70×5", "40×5 70×6 70×4 70×4 70×4"])

        // 说给卧推的数，不能用到飞鸟上；模型常把两边写成一样
        let both = #"{"weight":30,"unit":"kg","reps":12}"#, fly = Array(repeating: "0×12 0×12 0×12 0×12", count: 3)
        for said in ["以后推日卧推改成30公斤10个，哑铃飞鸟加一组", "以后推日哑铃飞鸟加一组，卧推改成30公斤10个"] {
            let row = both.replacingOccurrences(of: "12", with: "10")
            got = try await result(said, set("杠铃卧推", -1, row), set("哑铃飞鸟", 4, row))
            XCTAssertEqual(got.bench, Array(repeating: "40×5 30×10 30×10 30×10 30×10", count: 3), said)
            XCTAssertEqual(got.fly, fly, said)
        }
        got = try await result("以后推日卧推加一组，飞鸟也加一组", set("杠铃卧推", 5, seen), set("哑铃飞鸟", 4, seen))
        XCTAssertEqual(got.bench, oneMore)
        XCTAssertEqual(got.fly, fly)
    }

    /// 一句话里说到的数：是哪种单位，在「加几组」前面还是后面
    func testNumbersInAPlanSentence() {
        func said(_ text: String) -> SpokenSetParser.SaidNumbers { SpokenSetParser.saidNumbers(text) }
        XCTAssertEqual(said("以后周三卧推加一组"), .init(extraSets: 1))
        XCTAssertEqual(said("卧推再加两组10个的"), .init(added: [.init(value: 10, unit: .reps)], extraSets: 2))
        XCTAssertEqual(said("卧推70公斤8个，加一组"), .init(all: [.init(value: 70, unit: .weight), .init(value: 8, unit: .reps)], extraSets: 1))
        XCTAssertNil(said("卧推改成5组").extraSets)
        XCTAssertNil(said("卧推加到5组").extraSets)
        XCTAssertNil(said("卧推加5公斤").extraSets)
        XCTAssertEqual(said("add two sets of bench at 60 kg").extraSets, 2)
    }

    /// 先挪走再改：说的还是原来那一天的训练
    func testEditsDayAfterMovingIt() throws {
        // 2026-12-30 是周三
        let wednesday = try XCTUnwrap(Calendar.training.date(from: DateComponents(year: 2026, month: 12, day: 30)))
        let workout = try workout("bench_press"), program = try program(from: wednesday), days = program.sortedDays
        let (push, leg, free) = ("周四", "周六", "周五")
        func change(_ commands: CloudCommand...) throws -> PlanChange {
            var editor = PlanEditor(program, resolver: resolver(workout), today: wednesday)
            for command in commands { try editor.apply(command) }
            return try XCTUnwrap(editor.change)
        }
        func result(_ change: PlanChange) throws -> [String] {
            let undo = try XCTUnwrap(change.apply(in: context)), result = plan(program), dates = days.map { CloudPrompt.weekday($0.date) }
            XCTAssertTrue(undo())
            return zip(dates, result).map { "\($0) \($1)" }
        }
        let move = command(.planMoveDay, to: free, day: push)
        for edit in [command(.planSet, day: push, exercise: "杠铃卧推", number: 5), command(.planAdd, day: push, exercise: "杠铃卧推", number: 1), command(.planSet, day: free, exercise: "杠铃卧推", number: 5)] {
            let both = try change(move, edit)
            XCTAssertEqual(try result(both), Array(repeating: ["\(free) 推日 bench_press 5×8 db_fly 3×12", "\(leg) 腿日 squat 5×5"], count: 3).flatMap { $0 })
            XCTAssertEqual(both.rows.last?.day, "\(WeekdayText.short(6)) · 推日", "让用户看清改的是挪走的那次")
        }
        let added = try result(change(move, command(.planAdd, day: push, exercise: "俯卧撑", sets: [.init(reps: 15)], number: 3)))
        XCTAssertEqual(added[0], "\(free) 推日 bench_press 4×8 db_fly 3×12 push_up 3×15")
        let removed = try result(change(move, command(.planRemove, day: push, exercise: "哑铃飞鸟")))
        XCTAssertEqual(removed[0], "\(free) 推日 bench_press 4×8")

        // 别的训练挪了过来：说的动作在哪次里，就改哪次
        let back = command(.planMoveDay, to: push, day: leg)
        let squat = try result(change(move, back, command(.planSet, day: push, exercise: "杠铃深蹲", number: 3)))
        XCTAssertEqual(Array(squat.prefix(2)), ["\(free) 推日 bench_press 4×8 db_fly 3×12", "\(push) 腿日 squat 3×5"])
        let bench = try result(change(move, back, command(.planSet, day: push, exercise: "杠铃卧推", number: 5)))
        XCTAssertEqual(Array(bench.prefix(2)), ["\(free) 推日 bench_press 5×8 db_fly 3×12", "\(push) 腿日 squat 5×5"])
        let onLeg = try result(change(move, back, command(.planAdd, day: push, exercise: "俯卧撑", sets: [.init(reps: 15)], number: 3)))
        XCTAssertEqual(Array(onLeg.prefix(2)), ["\(free) 推日 bench_press 4×8 db_fly 3×12", "\(push) 腿日 squat 5×5 push_up 3×15"], "新加的动作按说话的顺序，加到现在那天")
        let more = try result(change(move, back, command(.planAdd, day: push, exercise: "杠铃卧推", number: 1)))
        XCTAssertEqual(Array(more.prefix(2)), ["\(free) 推日 bench_press 5×8 db_fly 3×12", "\(push) 腿日 squat 5×5"], "动作在挪走的那次里，就加到那次")
    }

    /// 这周的来不及挪，接着改「周五」时，留下的和挪走的都要改
    func testEditsDayMovedFromNextWeek() throws {
        let workout = try workout("bench_press"), program = Program(name: "p", startDate: Date(), weeks: 2)
        context.insert(program)
        // 2026-12-30 是周三
        let wednesday = try XCTUnwrap(Calendar.training.date(from: DateComponents(year: 2026, month: 12, day: 30)))
        for (i, offset) in [2, 9].enumerated() {
            let day = ProgramDay(order: i, week: i + 1, title: "腿日", date: Calendar.training.day(wednesday, offset: offset), items: [PlannedExercise("squat", 5, 5)])
            context.insert(day)
            day.program = program
        }
        var editor = PlanEditor(program, resolver: resolver(workout), today: wednesday)
        try editor.apply(command(.planMoveDay, to: "周二", day: "周五"))
        try editor.apply(command(.planSet, day: "周五", exercise: "杠铃深蹲", number: 3))
        _ = try XCTUnwrap(editor.change).apply(in: context)
        XCTAssertEqual(program.sortedDays.map { "\(CloudPrompt.weekday($0.date)) \($0.items[0].workSets)" }, ["周五 3", "周二 3"])
    }

    func testPlanAsksWhenUnclear() throws {
        let workout = try workout("bench_press"), program = try program()
        for bad in [
            command(.planAdd, day: "全部", exercise: "俯卧撑"), command(.planSet, day: weekday(1), exercise: "杠铃卧推"), command(.planReplace, to: "哑铃飞鸟", day: weekday(1), exercise: "杠铃卧推"),
            command(.planRemove, day: weekday(3), exercise: "杠铃深蹲"), command(.planRemove, day: weekday(1), exercise: "杠铃深蹲"), command(.planSet, day: weekday(2), exercise: "杠铃卧推", number: 5),
            command(.planSet, day: "明天", exercise: "杠铃卧推", number: 5), command(.planSet, day: weekday(1), exercise: "杠铃卧推", number: 99),
        ] {
            var editor = editor(program, workout)
            XCTAssertThrowsError(try editor.apply(bad), "\(bad)")
            XCTAssertNil(editor.change)
        }
    }

    private func resolver(_ workout: Workout) -> CloudResolver { CloudResolver(interpreter: VoiceInterpreter(workout: workout, current: workout.sortedEntries.first, context: context), unit: .kg) }
    private func editor(_ program: Program, _ workout: Workout) -> PlanEditor { PlanEditor(program, resolver: resolver(workout)) }
    private func command(_ kind: CloudCommand.Kind, to: String = "", day: String = "", exercise: String = "", sets: [CloudCommand.Row] = [], number: Double = -1) -> CloudCommand {
        CloudCommand(kind: kind, exercise: exercise, to: to, day: day, sets: sets, number: number)
    }
}
