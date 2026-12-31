import SwiftData
import XCTest
@testable import GymGang

/// 语音记组：一句话 → 重量、次数、组数
final class SpokenSetParserTests: XCTestCase {
    private typealias Context = SpokenSetParser.Context

    /// 默认场景：杠铃动作，计划 80×8，刚做完 80×10
    private func bench(_ unit: WeightUnit = .kg) -> Context {
        Context(unit: unit, barKg: unit == .lb ? WeightUnit.lb.toKg(45) : 20,
                planned: SetValues(weightKg: unit == .lb ? WeightUnit.lb.toKg(185) : 80, reps: 8), last: SetValues(weightKg: unit == .lb ? WeightUnit.lb.toKg(185) : 80, reps: 10))
    }

    /// 「80×8 80×8」，重量用当前单位；拿不准的末尾加「?」
    private func text(_ said: String, _ context: Context) -> String {
        guard let result = SpokenSetParser.parse(said, in: context) else { return "nil" }
        return result.sets.map { set in
            switch context.mode {
            case .duration: "\(set.durationSeconds)s" + (set.weightKg > 0 ? "+\(context.unit.number(set.weightKg))" : "")
            case .cardio: "\(set.durationSeconds)s/\(Int(set.distanceMeters.rounded()))m"
            default: "\(context.unit.number(set.weightKg))×\(set.reps)"
            }
        }.joined(separator: " ") + (result.isUnsure ? "?" : "")
    }

    private func check(_ cases: [(String, String)], _ context: Context, line: UInt = #line) {
        for (said, expected) in cases { XCTAssertEqual(text(said, context), expected, "「\(said)」", line: line) }
    }

    func testChinese() {
        check([
            ("80公斤8个", "80×8"), ("80公斤做了8个", "80×8"), ("80 公斤，8 次", "80×8"), ("八十公斤八个", "80×8"), ("八十二点五公斤六个", "82.5×6"),
            ("82点5公斤6个", "82.5×6"), ("我刚才做了8个80公斤的", "80×8"), ("80 8", "80×8"), ("80乘8", "80×8"), ("80公斤8", "80×8"), ("80做了8", "80×8"),
            ("一百公斤五个", "100×5"), ("一百零五公斤三个", "105×3"), ("一百二十公斤两个", "120×2"), ("一百一五个", "110×5"), ("七十七公斤半十个", "77.5×10"), ("160斤8个", "80×8"),
            ("185磅5个", "83.91×5"), ("做了6个", "80×6"), ("6个", "80×6"), ("6", "80×6"), ("80公斤10下", "80×10"), ("这组80公斤8个", "80×8"), ("第三组80公斤8个", "80×8"), ("推了80公斤8个", "80×8"), ("八十五公斤，做了五个", "85×5"),
            ("80kg*8", "80×8"), ("80kg 8个", "80×8"), ("80的8个", "80×8"), ("用80做了8个", "80×8"), ("杠铃 80 公斤 8 个", "80×8"), ("80。8个。", "80×8"), ("八零八个", "80×8"),
        ], bench())
    }

    func testSeveralSets() {
        check([
            ("四组都是60公斤10个", "60×10 60×10 60×10 60×10"), ("60公斤10个做了3组", "60×10 60×10 60×10"), ("三组八个", "80×8 80×8 80×8"), ("3组，每组8个，75公斤", "75×8 75×8 75×8"),
            ("80公斤10个、8个、6个", "80×10 80×8 80×6"), ("三组60公斤，10、10、8", "60×10 60×10 60×8"), ("60公斤 10 10 8", "60×10 60×10 60×8"),
            ("第一组80公斤8个，第二组85公斤6个", "80×8 85×6"), ("80公斤8个，然后85公斤6个", "80×8 85×6"), ("80 8 85 6", "80×8 85×6"),
            ("两组80公斤8个，一组85公斤6个", "80×8 80×8 85×6"), ("70公斤10个3组，80公斤8个2组", "70×10 70×10 70×10 80×8 80×8"), ("8个80公斤，6个85公斤", "80×8 85×6"),
            ("做完三组", "80×8 80×8 80×8"), ("80公斤8个3组", "80×8 80×8 80×8"), ("3组80公斤8个", "80×8 80×8 80×8"), ("3组10个80公斤", "80×10 80×10 80×10"),
            ("80公斤，8个，两组", "80×8 80×8"), ("重量80，次数8，组数3", "80×8 80×8 80×8"), ("做了3组，每组10个", "80×10 80×10 80×10"), ("80公斤做3组", "80×8 80×8 80×8?"),
            ("10个80，8个85，6个90", "80×10 85×8 90×6"), ("一共做了三组，80公斤8个，80公斤7个，80公斤6个", "80×8 80×7 80×6"),
        ], bench())
    }

    /// 实际重量：杠重和两边的片都要算进去
    func testActualWeight() {
        check([
            ("每边20公斤8个", "60×8"), ("每边 20 做了 8 个", "60×8"), ("两边各25，8个", "70×8"), ("一边20加10，8个", "80×8"), ("每边一片20一片10，8个", "80×8"), ("每边两片20，8个", "100×8"), ("每边21，8个", "62×8?"),
            ("8个，每边30", "80×8"), ("空杆10个", "20×10?"), ("热身空杆10个", "20×10"),
        ], bench())
        // 单侧动作的「每边 8 个」说的是次数
        check([("每边8个", "80×8"), ("80公斤每边8个", "80×8"), ("80公斤，每边8", "80×8")], bench())
        check([("185 pounds, 8 each side", "185×8"), ("8 reps each side", "185×8")], bench(.lb))
        var dumbbell = Context(isHandheld: true, planned: SetValues(weightKg: 20, reps: 10))
        check([("每边22.5，8个", "22.5×8"), ("两个20公斤的哑铃做了12个", "20×12"), ("22公斤半8个", "22.5×8"), ("15 12", "15×12"), ("12", "20×12")], dumbbell)
        dumbbell.isHandheld = false
        check([("每边20，10个", "40×10?")], dumbbell)
    }

    func testRelativeAndRepeat() {
        check([
            ("再来一组", "80×10"), ("再来两组", "80×10 80×10"), ("跟刚才一样", "80×10"), ("一样的重量6个", "80×6"), ("和上一组一样", "80×10"), ("做完了", "80×8"), ("加5公斤6个", "85×6"),
            ("加了2.5公斤，8个", "82.5×8"), ("减10公斤12个", "70×12"), ("降到60公斤12个", "60×12"), ("加到90，5个", "90×5"), ("再来一组85公斤6个", "85×6"),
        ], bench())
    }

    func testEnglish() {
        check([
            ("185 pounds for 8", "185×8"), ("185 for 5", "185×5"), ("two twenty five for five", "225×5"), ("one eighty-five for eight reps", "185×8"), ("8 reps at 185", "185×8"), ("8 at 185", "185×8"),
            ("3 sets of 8 at 185", "185×8 185×8 185×8"), ("3x8 at 185", "185×8 185×8 185×8"), ("185 x 8", "185×8"), ("185x8", "185×8"), ("5x5", "185×5 185×5 185×5 185×5 185×5"),
            ("45 each side for 8", "135×8"), ("45 and 25 on each side, 5 reps", "185×5"), ("two plates for 5", "225×5"), ("one plate for ten", "135×10"), ("same again", "185×10"), ("one more set", "185×10"),
            ("add 10 pounds, 6 reps", "195×6"), ("a hundred and thirty five for ten", "135×10"), ("80 kilos for 8", "176.37×8"), ("done", "185×8"), ("just the bar for 15 warm up", "45×15"),
            ("185 for 8, then 195 for 6", "185×8 195×6"),
        ], bench(.lb))
        // 听写真实写出来的样子
        check([
            ("Three sets of 10 at 1:85", "185×10 185×10 185×10"), ("Three sets of 10 at 1:35", "135×10 135×10 135×10"), ("5 x 5 at 2:25", "225×5 225×5 225×5 225×5 225×5"), ("Eight wraps", "185×8"),
            ("45 and 25 on each side five wraps", "185×5"), ("62 1/2 kg for eight", "137.79×8"), ("182½ for 6", "182.5×6"), ("Add 10 pounds six wraps", "195×6"), ("185 for eight", "185×8"),
            ("I did eight reps at 200", "200×8"), ("Three sets of eight 185", "185×8 185×8 185×8"), ("Warm up just the bar for 15", "45×15"), ("Two plates for five", "225×5"),
        ], bench(.lb))
    }

    func testOtherModes() {
        var pullUp = Context(mode: .bodyweight, planned: SetValues(reps: 8))
        check([("10个", "0×10"), ("自重12个", "0×12"), ("加10公斤6个", "10×6"), ("负重15公斤5个", "15×5"), ("3组10个", "0×10 0×10 0×10"), ("3x10", "0×10 0×10 0×10"), ("12", "0×12")], pullUp)
        pullUp.mode = .duration
        pullUp.planned = SetValues(durationSeconds: 60)
        check([("90秒", "90s"), ("一分半", "90s"), ("1:30", "90s"), ("1分30秒", "90s"), ("两分钟", "120s"), ("45", "45s"), ("60秒负重10公斤", "60s+10"), ("3组45秒", "45s 45s 45s"), ("再来一组", "60s")], pullUp)
        check([("跑了5公里30分钟", "1800s/5000m"), ("20分钟", "1200s/0m")], Context(mode: .cardio))
    }

    func testEffortAndKind() throws {
        func parse(_ said: String) throws -> SpokenSetParser.Result { try XCTUnwrap(SpokenSetParser.parse(said, in: bench()), said) }
        XCTAssertEqual(try parse("80公斤8个，RPE 9").sets.first?.rpe, 9)
        XCTAssertEqual(try parse("80公斤8个，还能做2个").sets, [SetValues(weightKg: 80, reps: 8, rpe: 8)])
        XCTAssertEqual(try parse("80公斤八个还能做两个").sets, [SetValues(weightKg: 80, reps: 8, rpe: 8)])
        XCTAssertEqual(try parse("80 for 8 reps rir 2").sets, [SetValues(weightKg: 80, reps: 8, rpe: 8)])
        XCTAssertEqual(try parse("80 for 8 with 1 in reserve").sets, [SetValues(weightKg: 80, reps: 8, rpe: 9)])
        XCTAssertEqual(try parse("热身40公斤10个").kind, .warmup)
        XCTAssertEqual(try parse("80公斤6个力竭").kind, .failure)
        XCTAssertNil(try parse("80公斤8个").kind)
    }

    /// 可能听错的要标出来，好换一种听写结果
    func testMarksUnsure() {
        check([("18公斤8个", "18×8?"), ("180公斤8个", "180×8?"), ("85公斤", "85×8?"), ("80公斤88个", "80×88?"), ("90公斤8个", "90×8"), ("60公斤12个", "60×12")], bench())
        // 没有参考时不乱怀疑
        check([("18公斤8个", "18×8"), ("180公斤3个", "180×3")], Context())
    }

    /// 语音识别真实写出来的样子
    func testMisheardWords() {
        check([
            ("没编20公斤做了八个", "60×8"), ("没编20+10 12个", "80×12"), ("没变30，8个", "80×8"), ("重量没变，8个", "80×8"), ("三足八个", "80×8 80×8 80×8"), ("80公斤八哥", "80×8"),
            ("每边一篇20一篇10做了8个", "80×8"), ("+5公斤六个", "85×6"), ("80公斤10个八个六个", "80×10 80×8 80×6"), ("四组都是60公斤10个", "60×10 60×10 60×10 60×10"), ("空感10个热身", "20×10"),
        ], bench())
    }

    func testIgnoresOtherTalk() {
        for said in ["", "今天天气不错", "嗯", "公斤", "what time is it", "热身", "组"] { XCTAssertNil(SpokenSetParser.parse(said, in: bench()), said) }
        XCTAssertNil(SpokenSetParser.parse("再来一组", in: Context()), "没有参考就没法重复")
    }
}

/// 一段一段变化的识别文字
final class TranscriptTests: XCTestCase {
    private func text(_ updates: [String]) -> String {
        var transcript = Transcript()
        updates.forEach { transcript.update($0) }
        return transcript.text
    }

    func testKeepsEarlierWords() {
        XCTAssertEqual(text(["八十", "80公斤", "80公斤8", "80公斤8个"]), "80公斤8个")
        XCTAssertEqual(text(["80公斤", "8", "8个"]), "80公斤，8个", "停顿后从头给出新的一段")
        XCTAssertEqual(text(["80公斤", "8个", "80公斤8个"]), "80公斤8个", "最后的完整结果不能重复算")
        XCTAssertEqual(text(["185 pounds", "for", "for 8"]), "185 pounds，for 8")
        XCTAssertEqual(text(["80公斤8个", ""]), "80公斤8个")
    }
}

/// 从听到写进训练的全过程，用假的麦克风
@MainActor
final class VoiceLoggerTests: XCTestCase {
    private final class FakeSpeech: SpeechSource {
        var onEvent: (@MainActor (SpeechEvent) -> Void)?
        func hear(_ text: String) { onEvent?(.text(text)) }
        var results: [String] = []
        var error: VoiceError?
        var starts = 0
        var isOpen = false
        var whileStarting: (() -> Void)?
        func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {
            if let error { throw error }
            starts += 1
            whileStarting?()
            isOpen = true
            self.onEvent = onEvent
        }
        func finish() async -> [String] { results }
        func close(_ tone: CuePlayer.Tone?) { onEvent = nil; isOpen = false }
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var speech: FakeSpeech!
    private var timer: RestTimer!
    private var logger: VoiceLogger!
    private var savedUnit: Any?

    override func setUp() async throws {
        savedUnit = UserDefaults.standard.object(forKey: Pref.unit)
        UserDefaults.standard.set(WeightUnit.kg.rawValue, forKey: Pref.unit)
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        speech = FakeSpeech()
        timer = RestTimer(defaults: UserDefaults(suiteName: "voice-tests")!)
        logger = VoiceLogger(source: speech, timer: timer)
        logger.undoSeconds = 60   // 新开的模拟器上，系统第一次开锁屏卡片要等很久，提示不能先消失
        logger.activate(container)
        logger.assistant = nil
        logger.pauses = (complete: 0.05, phrase: 0.1, partial: 0.3, silence: 0.3, longest: 5)
    }

    override func tearDown() async throws {
        logger.cancel()
        timer.stop()
        VoiceLogger.shared.activate(container)
        UserDefaults.standard.set(savedUnit, forKey: Pref.unit)
        UserDefaults(suiteName: "voice-tests")?.removePersistentDomain(forName: "voice-tests")
    }

    /// 每个动作 3 组，重量 60×10
    private func workout(_ keys: String...) throws -> Workout {
        let workout = Workout(name: "测试")
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: 3, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        try context.save()
        return workout
    }

    private func text(_ entry: WorkoutEntry) -> [String] {
        entry.sortedSets.map { "\($0.isCompleted ? "✓" : "")\(SetValues.number($0.weightKg))×\($0.reps)" }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testListensLogsAndUndoes() async throws {
        let workout = try workout("bench_press")
        let entry = workout.sortedEntries[0]
        try await logger.record()
        speech.results = ["每边30公斤做了8个"]
        speech.hear("每边30公斤做了8个")
        await waitUntil { logger.logCount == 1 }
        // 20 公斤的杆加两边各 30；后面同重量的组跟着换
        XCTAssertEqual(text(entry), ["✓80×8", "80×10", "80×10"])
        XCTAssertNotNil(timer.current, "记下后开始休息")
        guard case .logged(let note) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(note.detail, "80 kg × 8")
        logger.undo()
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
        XCTAssertNil(timer.current, "撤销时休息一起取消")
    }

    func testSeveralSetsAddMissingOnes() async throws {
        let workout = try workout("bench_press")
        let entry = workout.sortedEntries[0]
        _ = try await logger.handle("四组都是65公斤8个")
        XCTAssertEqual(text(entry), Array(repeating: "✓65×8", count: 4))
        logger.undo()
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"], "加出来的组也要撤掉")
        _ = try await logger.handle("62.5公斤6个")
        _ = try await logger.handle("跟刚才一样")
        XCTAssertEqual(text(entry), ["✓62.5×6", "✓62.5×6", "62.5×10"])
    }

    /// 「加一点」和点一下加减号一样，按这个动作的刻度，只改重量、不记成绩
    func testABitMoreUsesTheStep() async throws {
        let workout = try workout("bench_press", "seated_row"), bench = workout.sortedEntries[0], row = workout.sortedEntries[1]
        for (said, kg) in [("加一点", "65"), ("再加一点重量吧。", "70"), ("重一点", "75"), ("减一点", "70"), ("下一组轻一点", "65"), ("add a little weight", "70"), ("Go lighter.", "65")] {
            let note = try await logger.handle(said)
            XCTAssertEqual(text(bench), Array(repeating: "\(kg)×10", count: 3), said)
            XCTAssertEqual(note.detail, "第 1 组改成 \(kg) kg")
        }
        logger.undo()
        XCTAssertEqual(text(bench), ["70×10", "70×10", "70×10"])
        // 后来自己又改过，撤销不能盖掉
        _ = try await logger.handle("加一点")
        bench.sortedSets.forEach { $0.weightKg = 100 }
        logger.undo()
        XCTAssertEqual(text(bench), ["100×10", "100×10", "100×10"])
        // 换个动作，刻度也换
        logger.choose(row)
        _ = try await logger.handle("加一点")
        XCTAssertEqual(text(row), ["62.5×10", "62.5×10", "62.5×10"])
    }

    /// 「加一点，8 个」是做完了一组，比刚才重一格
    func testABitMoreWithReps() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        _ = try await logger.handle("60公斤10个")
        _ = try await logger.handle("加一点，做了8个")
        XCTAssertEqual(text(entry), ["✓60×10", "✓65×8", "65×10"])
        _ = try await logger.handle("比刚才轻，减了一点，6个")
        XCTAssertEqual(text(entry).last, "✓60×6")
        // 说了多重就听说的；休息加一点不是加重量
        let interpreter = VoiceInterpreter(workout: entry.workout, current: entry, context: context)
        for said in ["80公斤8个，加一点", "休息加一点", "加一点", "加5公斤8个", "以后卧推加一点"] { XCTAssertEqual(interpreter.spelledOut(said), said) }
        XCTAssertEqual(interpreter.spelledOut("add a bit, 8 reps"), "加 5 kg , 8 reps")
    }

    /// 相信用户说的：数字少见也照填，不反问。没说做完，所以不打勾
    func testFillsOddWeightRightAway() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        try await logger.record()
        speech.results = ["160公斤8个"]
        speech.hear("160公斤8个")
        await waitUntil { logger.logCount == 1 }
        XCTAssertEqual(text(entry), ["160×8", "160×10", "160×10"])
        XCTAssertNil(timer.current, "没做完就不休息")
        guard case .logged = logger.phase else { return XCTFail("\(logger.phase)") }
        logger.undo()
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
    }

    /// 几秒后不再问，但还能说「撤销」
    func testUndoWindowCloses() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        logger.undoSeconds = 0.05
        _ = try await logger.handle("60公斤8个")
        await waitUntil { if case .idle = logger.phase { true } else { false } }
        guard case .idle = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(text(entry)[0], "✓60×8")
        let undone = try await logger.handle("撤销")
        XCTAssertEqual(undone.text, "已撤销")
        XCTAssertEqual(text(entry)[0], "60×10")
    }

    /// 结束训练会删掉没做的组，过了撤销时间才真的结束
    func testFinishWaitsForUndo() async throws {
        let workout = try workout("bench_press")
        logger.undoSeconds = 0.3
        _ = try await logger.handle("60公斤8个")
        let note = try await logger.handle("结束训练")
        XCTAssertEqual(note.text, "测试 · 结束训练，保存已完成的 1 组")
        XCTAssertNil(workout.endedAt)
        logger.undo()
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertNil(workout.endedAt, "撤销后接着练")
        XCTAssertNotNil(timer.current, "休息也没停")
        XCTAssertEqual(text(workout.sortedEntries[0]), ["✓60×8", "60×10", "60×10"])

        _ = try await logger.handle("结束训练")
        _ = try await logger.handle("6个")
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertNil(workout.endedAt, "又说了一组，说明还没结束")

        // 训练页开着时换成总结页，还能回来接着练
        let flow = FinishFlow.shared
        defer { flow.draft = nil }
        logger.openWorkout = workout
        _ = try await logger.handle("结束训练")
        await waitUntil { flow.isFinishing(workout) }
        XCTAssertTrue(flow.isFinishing(workout))
        XCTAssertNil(workout.endedAt)
        XCTAssertNil(timer.current)
        do {
            _ = try await logger.handle("8个")
            XCTFail("看总结时不能再记")
        } catch { XCTAssertEqual(error as? VoiceError, .noWorkout) }
        flow.resume(workout)
        logger.openWorkout = nil
        _ = try await logger.handle("结束训练")
        await waitUntil { workout.endedAt != nil }
        XCTAssertNotNil(workout.endedAt)
        XCTAssertEqual(text(workout.sortedEntries[0]), ["✓60×8", "✓60×6"])
    }

    /// 换掉、删掉的动作要能原样回来
    func testUndoRestoresExercise() async throws {
        let workout = try workout("bench_press", "squat", "db_fly")
        let squat = workout.sortedEntries[1]
        (squat.note, squat.restSeconds) = ("膝盖", 150)
        (squat.supersetID, workout.sortedEntries[2].supersetID) = ("a", "a")
        _ = try await say("深蹲100公斤5个")
        func state() -> [String] { workout.sortedEntries.map { "\($0.exerciseName) \($0.note) \($0.restSeconds) \($0.supersetID) \(text($0))" } }
        let before = state()
        for (said, intent) in [
            ("深蹲不做了", VoiceIntent(kind: .removeExercise, exercise: "深蹲")), ("深蹲换成倒蹬", .init(kind: .replaceExercise, exercise: "深蹲", newExercise: "倒蹬")), ("卧推换成俯卧撑", .init(kind: .replaceExercise, exercise: "卧推", newExercise: "俯卧撑")),
            ("卧推不做了", .init(kind: .removeExercise, exercise: "卧推")), ("飞鸟不做了", .init(kind: .removeExercise, exercise: "飞鸟")),
        ] {
            _ = try await say(said, intent)
            XCTAssertNotEqual(state(), before, said)
            logger.undo()
            XCTAssertEqual(state(), before, "撤销「\(said)」")
            XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEntry>()).count, 3, "不能留下没用的记录")
        }
        XCTAssertNotNil(workout.sortedEntries[1].sortedSets[0].completedAt)
    }

    func testUndoRestoresRest() async throws {
        let bench = try workout("bench_press").sortedEntries[0], seconds = bench.restSeconds
        _ = try await say("60公斤8个")
        let rest = try XCTUnwrap(timer.current)
        for (said, intent) in [("多休息30秒", VoiceIntent(kind: .extendRest)), ("不歇了", .init(kind: .skipRest)), ("休息改成两分钟", .init(kind: .setRest))] {
            _ = try await say(said, intent)
            XCTAssertNotEqual(timer.current, rest, said)
            logger.undo()
            XCTAssertEqual(timer.current, rest, said)
            XCTAssertEqual(bench.restSeconds, seconds)
        }
    }

    /// 说之前正在休息：撤销后接着走那一次，不是没有休息
    func testUndoResumesEarlierRest() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        timer.start(300, title: "说之前")
        let rest = try XCTUnwrap(timer.current)
        _ = try await say("80公斤8个")
        XCTAssertNotEqual(timer.current, rest, "记下后换成这一组的休息")
        logger.undo()
        XCTAssertEqual(timer.current, rest, "结束的时刻不变，就是按真实时间接着走")

        // 连说两次再撤销，回到第一次说完的休息
        _ = try await say("80公斤8个")
        let first = try XCTUnwrap(timer.current)
        _ = try await say("85公斤6个")
        _ = try await say("撤销")
        XCTAssertEqual(timer.current, first)
        XCTAssertEqual(text(entry), ["✓80×8", "80×10", "80×10"])

        // 休息被这句话停掉的也一样：全部做完后不再休息
        _ = try await say("80公斤8个两组")
        XCTAssertNil(timer.current)
        logger.undo()
        XCTAssertEqual(timer.current, first)
    }

    /// 撤销时，原来的休息已经走完：不再开始，也不再响
    func testUndoSkipsRestThatRanOut() async throws {
        _ = try workout("bench_press")
        timer.start(1)
        _ = try await say("80公斤8个")
        XCTAssertNotNil(timer.current)
        try await Task.sleep(for: .seconds(1.2))
        logger.undo()
        XCTAssertNil(timer.current)
    }

    /// 后来又做完一组，或者自己跳过了休息：撤销不能动后来的
    func testUndoLeavesLaterRest() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        timer.start(300)
        _ = try await say("80公斤8个")
        try await Task.sleep(for: .seconds(1.1))
        WorkoutService.setCompleted(entry.sortedSets[1], true, timer: timer)
        let later = try XCTUnwrap(timer.current)
        _ = try await say("撤销")
        XCTAssertEqual(timer.current, later, "现在的休息是后来那组的")

        _ = try await say("80公斤8个")
        timer.stop()
        _ = try await say("撤销")
        XCTAssertNil(timer.current, "自己跳过的不再回来")

        // 休息时间改了，后来又做完一组：只改回设置，不碰正在走的休息
        let seconds = entry.restSeconds
        _ = try await say("休息改成两分钟", .init(kind: .setRest))
        WorkoutService.setCompleted(entry.sortedSets[0], true, timer: timer)
        let now = try XCTUnwrap(timer.current)
        _ = try await say("撤销")
        XCTAssertEqual(entry.restSeconds, seconds)
        XCTAssertEqual(timer.current, now)
    }

    /// issue #2：语音记第一组，手动做完第二组，再撤销，第二组的成绩不能变
    func testUndoKeepsSetsDoneLater() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        logger.undoSeconds = 0.05
        /// 语音记 80×8，动一下第二组，再撤销
        func undone(_ change: (SetEntry) -> Void, line: UInt = #line) async throws -> [String] {
            for (set, values) in zip(entry.sortedSets, Array(repeating: SetValues(weightKg: 60, reps: 10), count: 3)) { (set.values, set.isCompleted, set.completedAt) = (values, false, nil) }
            _ = try await say("80公斤8个")
            await waitUntil { logger.isQuiet }
            XCTAssertEqual(text(entry), ["✓80×8", "80×10", "80×10"], line: line)
            change(entry.sortedSets[1])
            notice = try await say("撤销")
            return text(entry)
        }
        var notice: String?
        let kept = "已撤销，后来做完或改过的没有动"
        func complete(_ set: SetEntry) { WorkoutService.setCompleted(set, true, timer: timer) }
        let untouched = try await undone { _ in }
        XCTAssertEqual(untouched, ["60×10", "60×10", "60×10"], "没动过的预填组恢复原值")
        XCTAssertEqual(notice, "已撤销")
        let justDone = try await undone { complete($0) }
        XCTAssertEqual(justDone, ["60×10", "✓80×10", "60×10"], "只打勾")
        XCTAssertEqual(notice, kept, "留下了什么要说一声")
        let reps = try await undone { $0.reps = 6; complete($0) }
        XCTAssertEqual(reps, ["60×10", "✓80×6", "60×10"], "只改次数")
        let weight = try await undone { TrainingFlow.setWeight(85, of: $0); complete($0) }
        XCTAssertEqual(weight, ["60×10", "✓85×10", "85×10"], "只改重量；第三组是后来跟着 85 的")
        let pending = try await undone { TrainingFlow.setWeight(85, of: $0) }
        XCTAssertEqual(pending, ["60×10", "85×10", "85×10"], "还没做，但重量是后来自己定的")
        let planned = try await undone { $0.reps = 6 }
        XCTAssertEqual(planned, ["60×10", "60×6", "60×10"], "重量没动过就恢复，次数是后来改的")

        let both = try await undone { TrainingFlow.setWeight(85, of: $0); $0.reps = 6; complete($0) }
        XCTAssertEqual(both, ["60×10", "✓85×6", "85×10"])
        WorkoutService.finish(workout, in: context)
        let saved = try ModelContext(container).fetch(FetchDescriptor<Workout>()).flatMap(\.completedSets)
        XCTAssertEqual(saved.map { "\(SetValues.number($0.weightKg))×\($0.reps)" }, ["85×6"], "历史里也是后来的成绩")
    }

    /// 语音记的那一组后来自己改过：整组留着，并说明没有撤销
    func testUndoKeepsLoggedSetChangedLater() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        _ = try await say("80公斤8个")
        let rest = try XCTUnwrap(timer.current)
        entry.sortedSets[0].reps = 9
        logger.undo()
        XCTAssertEqual(text(entry), ["✓80×9", "80×10", "80×10"])
        guard case .failed(let error) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(error.message, "这一组后来改过，没有撤销")
        XCTAssertEqual(timer.current, rest, "没撤销就接着休息")

        // 一次记两组，只改了后一组：前一组照样撤销，休息是后一组的
        _ = try await say("80公斤8个两组")
        entry.sortedSets[2].reps = 5
        logger.undo()
        XCTAssertEqual(text(entry), ["✓80×9", "80×10", "✓80×5"])
        guard case .answer(let note) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(note.text, "已撤销，后来做完或改过的没有动")

        // 改刚才那组也一样
        _ = try await say("上一组其实只做了6个")
        XCTAssertEqual(text(entry)[2], "✓80×6")
        entry.sortedSets[2].weightKg = 85
        logger.undo()
        XCTAssertEqual(text(entry)[2], "✓85×6")
    }

    /// 记完换了公斤和磅：没做的组只是换算过，不是用户改的，撤销照样回到原来的重量
    func testUndoAfterSwitchingUnit() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        var unit = WeightUnit.kg
        func turn(_ new: WeightUnit) {
            UserDefaults.standard.set(new.rawValue, forKey: Pref.unit)
            TrainingFlow.convertPending(in: workout, from: unit, to: new)
            unit = new
        }
        func weights() -> [String] { entry.sortedSets.map { unit.number($0.weightKg) } }
        _ = try await say("80公斤8个")
        turn(.lb)
        XCTAssertEqual(weights().dropFirst(), ["175", "175"])
        var notice = try await say("撤销")
        XCTAssertEqual(weights(), ["135", "135", "135"], "60 公斤在磅片下就是 135 磅")
        XCTAssertEqual(notice, "已撤销")
        turn(.kg)
        XCTAssertEqual(weights(), ["60", "60", "60"])

        // 换过去又换回来
        _ = try await say("80公斤8个")
        turn(.lb)
        turn(.kg)
        notice = try await say("撤销")
        XCTAssertEqual(weights(), ["60", "60", "60"])
        XCTAssertEqual(notice, "已撤销")

        // 用磅的人换成公斤；重量没变的一句也一样
        turn(.lb)
        for said in ["185磅8个", "8个"] {
            _ = try await say(said)
            turn(.kg)
            notice = try await say("撤销")
            XCTAssertEqual(weights(), ["60", "60", "60"], said)
            XCTAssertEqual(notice, "已撤销", said)
            turn(.lb)
        }

        // 换完单位又自己改了重量，还是算后来改的
        _ = try await say("185磅8个")
        turn(.kg)
        TrainingFlow.setWeight(70, of: entry.sortedSets[1])
        notice = try await say("撤销")
        XCTAssertEqual(weights(), ["60", "70", "70"])
        XCTAssertEqual(notice, "已撤销，后来做完或改过的没有动")
    }

    /// 上一场已经存好，在新的一场里说「撤销」不能改到它
    func testUndoLeavesFinishedWorkout() async throws {
        for (said, intent) in [("上一组其实只做了6个", nil), ("休息改成两分钟", VoiceIntent(kind: .setRest)), ("85公斤5个", nil)] as [(String, VoiceIntent?)] {
            let old = try workout("bench_press"), entry = old.sortedEntries[0]
            _ = try await say("80公斤8个")
            _ = try await say(said, intent)
            WorkoutService.finish(old, in: context)
            let saved = text(entry), rest = entry.restSeconds, new = try workout("squat")
            do { _ = try await logger.handle("撤销"); XCTFail("不能撤销：\(said)") } catch { XCTAssertEqual(error as? VoiceError, .nothingToUndo, said) }
            XCTAssertEqual(text(entry), saved, said)
            XCTAssertEqual(entry.restSeconds, rest, said)
            context.delete(new)
        }
    }

    /// 新加的动作后来又做了一组：第一组撤销，后来的留着
    func testUndoNewExerciseKeepsLaterSets() async throws {
        let workout = try workout("bench_press")
        _ = try await say("哑铃飞鸟20公斤12个")
        let fly = workout.sortedEntries[1]
        WorkoutService.setCompleted(fly.sortedSets[1], true, timer: timer)
        let notice = try await say("撤销")
        XCTAssertEqual(notice, "已撤销，后来做完或改过的没有动")
        XCTAssertEqual(text(fly), ["0×10", "✓20×10", "0×10"])
    }

    /// 手表做完的第二组也一样
    func testUndoKeepsSetsDoneOnWatch() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        let mirror = LiveWorkoutMirror(defaults: UserDefaults(suiteName: "voice-tests")!)
        _ = try await say("80公斤8个")
        var set = mirror.snapshot(of: workout).entries[0].sets[1]
        (set.values.reps, set.isDone, set.doneAt) = (7, true, Date())
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(set, exercise: "bench_press")), to: workout, in: context, timer: timer)
        XCTAssertEqual(text(entry), ["✓80×8", "✓80×7", "80×10"])
        _ = try await say("撤销")
        XCTAssertEqual(text(entry), ["60×10", "✓80×7", "60×10"])
    }

    /// 语音连说几次：只撤最后一句，前面的成绩和它带动的重量都不变
    func testUndoAfterSeveralSentences() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        _ = try await say("80公斤8个")
        _ = try await say("85公斤6个")
        XCTAssertEqual(text(entry), ["✓80×8", "✓85×6", "85×10"])
        _ = try await say("撤销")
        XCTAssertEqual(text(entry), ["✓80×8", "80×10", "80×10"])
        do { _ = try await logger.handle("撤销"); XCTFail("只能撤一句") } catch { XCTAssertEqual(error as? VoiceError, .nothingToUndo) }
        XCTAssertEqual(text(entry), ["✓80×8", "80×10", "80×10"])
    }

    /// 新动作已经做了几组，再说「撤销」不能把成绩一起删掉
    func testUndoKeepsFinishedSets() async throws {
        let workout = try workout("bench_press")
        _ = try await say("加深蹲")
        workout.sortedEntries[1].sortedSets[0].isCompleted = true
        do { _ = try await logger.handle("撤销"); XCTFail("不能撤销") } catch { XCTAssertEqual(error as? VoiceError, .cannotUndo) }
        XCTAssertEqual(names(workout), ["杠铃卧推", "杠铃深蹲"])
    }

    /// 动作不在训练里或有不认识的词时，再让大模型判断是做完了还是想安排
    func testSecondOpinion() async throws {
        let workout = try workout("bench_press")
        _ = try await say("提踵20公斤4组15个", .init(kind: .addExercise, exercise: "提踵"))
        XCTAssertEqual(workout.sortedEntries.count, 2)
        XCTAssertFalse(workout.sortedEntries[1].sortedSets.contains(where: \.isCompleted), "模型说是想加，就不算做完")
        logger.undo()
        let odd = try await say("60公斤推了8个差点没起来", .init(kind: .finishWorkout))
        XCTAssertEqual(odd, "杠铃卧推 · 60 kg × 8", "有重量有次数，不会是结束训练")
    }

    /// Siri 走的指令
    func testSiriIntent() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        VoiceLogger.shared.activate(container)
        var intent = LogSetIntent()
        intent.phrase = "62.5公斤9个"
        _ = try await intent.perform()
        XCTAssertEqual(text(entry)[0], "✓62.5×9")
        VoiceLogger.shared.undo()
        XCTAssertEqual(text(entry)[0], "60×10")
        do {
            intent.phrase = "今天天气不错"
            _ = try await intent.perform()
            XCTFail("听不懂时要追问")
        } catch {}
        RestTimer.shared.stop()
    }

    /// 识别给出几种写法时，用说得通的那种
    func testPicksReasonableAlternative() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        try await logger.record()
        speech.results = ["16公斤8个", "60公斤8个"]
        speech.hear("16公斤8个")
        await logger.finish()
        XCTAssertEqual(text(entry)[0], "60×8")
        try await logger.record()
        speech.results = ["16公斤做了8个", "60公斤做了8个"]
        speech.hear("16公斤做了8个")
        await logger.finish()
        XCTAssertEqual(text(entry)[0], "✓60×8")
    }

    func testFindsExercise() async throws {
        let workout = try workout("bench_press", "squat", "pull_up")
        let (bench, squat, pullUp) = (workout.sortedEntries[0], workout.sortedEntries[1], workout.sortedEntries[2])
        _ = try await logger.handle("深蹲70公斤5个")
        XCTAssertEqual(text(squat)[0], "✓70×5")
        XCTAssertTrue(SpokenSetWriter.current(in: workout) === squat, "接着做深蹲")
        _ = try await logger.handle("6个")
        XCTAssertEqual(text(squat)[1], "✓70×6")
        _ = try await logger.handle("bench press 62.5 for 9")
        XCTAssertEqual(text(bench)[0], "✓62.5×9")
        bench.sortedSets.forEach { $0.isCompleted = true }
        squat.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertTrue(SpokenSetWriter.current(in: workout) === pullUp, "做完的动作往后找")
    }

    func testSupersetTakesTurns() async throws {
        let workout = try workout("bench_press", "squat")
        let entries = workout.sortedEntries
        WorkoutService.group(entries, in: workout)
        for reps in 1...4 { _ = try await logger.handle("\(reps + 4)个") }
        XCTAssertEqual(text(entries[0]).prefix(2), ["✓60×5", "✓60×7"])
        XCTAssertEqual(text(entries[1]).prefix(2), ["✓60×6", "✓60×8"])
    }

    func testExplainsFailures() async throws {
        func failure(_ expected: VoiceError, line: UInt = #line) {
            guard case .failed(let error) = logger.phase else { return XCTFail("\(logger.phase)", line: line) }
            XCTAssertEqual(error, expected, line: line)
        }
        try? await logger.record()
        failure(.noWorkout)
        let entry = try workout("bench_press").sortedEntries[0]
        speech.error = .denied
        try? await logger.record()
        failure(.denied)
        speech.error = nil
        try await logger.record()
        await waitUntil { if case .failed = logger.phase { true } else { false } }
        failure(.silence)
        try await logger.record()
        speech.onEvent?(.stopped(.unavailable))
        failure(.unavailable)
        try await logger.record()
        speech.results = ["今天天气不错"]
        speech.hear("今天天气不错")
        await logger.finish()
        failure(.notUnderstood("今天天气不错"))
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
    }

    /// 取消后，迟到的识别结果不能再写进去
    func testCancelIgnoresLateWords() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        try await logger.record()
        let late = speech.onEvent
        speech.results = ["80公斤8个"]
        logger.cancel()
        late?(.text("80公斤8个"))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
        XCTAssertEqual(logger.logCount, 0)
        // 麦克风刚要打开时取消，不能留着继续录
        speech.whileStarting = { [logger] in logger?.cancel() }
        try await logger.record()
        XCTAssertFalse(speech.isOpen)
        guard case .idle = logger.phase else { return XCTFail("\(logger.phase)") }
        speech.whileStarting = nil
        // 来电等打断
        try await logger.record()
        speech.onEvent?(.stopped(nil))
        guard case .idle = logger.phase else { return XCTFail("\(logger.phase)") }
    }

    // MARK: - 记成绩以外的事

    private final class FakeAssistant: VoiceAssistant {
        var intent: VoiceIntent?
        var asked: [String] = []
        func prepare() {}
        func intent(of text: String) async -> VoiceIntent? { asked.append(text); return intent }
    }

    /// 说一句话，返回做了什么；没听懂是 nil
    private func say(_ text: String, _ intent: VoiceIntent? = nil) async throws -> String? {
        let assistant = FakeAssistant()
        assistant.intent = intent
        logger.assistant = assistant
        do { return try await logger.handle(text).text } catch VoiceError.notUnderstood { return nil }
    }

    private func names(_ workout: Workout) -> [String] { workout.sortedEntries.map(\.exerciseName) }

    func testAddsExercise() async throws {
        let workout = try workout("bench_press")
        for (said, name, sets) in [
            ("加一个动作，深蹲", "杠铃深蹲", ["0×10", "0×10", "0×10"]), ("帮我加个高位下拉，4组12个", "高位下拉", ["0×12", "0×12", "0×12", "0×12"]), ("加硬拉100公斤5个", "传统硬拉", ["100×5", "100×5", "100×5"]),
            ("add lat pulldown", "高位下拉", ["0×10", "0×10", "0×10"]), ("add push ups, 3 sets of 15", "俯卧撑", ["0×15", "0×15", "0×15"]), ("加身蹲", "杠铃深蹲", ["0×10", "0×10", "0×10"]),
            ("加上斜哑铃卧推", "上斜哑铃卧推", ["0×10", "0×10", "0×10"]),
        ] {
            let said = said, result = try await say(said)
            XCTAssertEqual(names(workout), ["杠铃卧推", name], "\(said) → \(result ?? "nil")")
            XCTAssertEqual(workout.sortedEntries.last.map(text), sets, said)
            logger.undo()
            XCTAssertEqual(names(workout), ["杠铃卧推"], "撤销「\(said)」")
        }
        XCTAssertEqual(text(workout.sortedEntries[0]), ["60×10", "60×10", "60×10"], "不影响正在做的动作")
        let partial = try await say("add dips, 3 sets of 8")
        XCTAssertEqual(partial, "双杠臂屈伸（胸） · 加进训练，3 组 8 次")
        logger.undo()
        for (said, name) in [("加腿举", "倒蹬"), ("加个龙门架夹胸", "绳索夹胸"), ("加引体", "引体向上"), ("加卷腹", "卷腹"), ("加个哑铃弯举", "哑铃交替弯举"), ("再来个腿弯举吧", "俯卧腿弯举"), ("add cable curls", "绳索弯举"), ("我想练侧平举", "哑铃侧平举"), ("顺便练下小腿，加站姿提踵3组20个", "站姿提踵")] {
            let result = try await say(said)
            XCTAssertEqual(result?.hasPrefix(name + " · 加进训练"), true, "\(said) → \(result ?? "nil")")
            logger.undo()
        }
        let planned = try await say("加高位下拉，4组12个")
        XCTAssertEqual(planned, "高位下拉 · 加进训练，4 组 12 次", "没说重量就不提重量")
    }

    /// 训练里没有的动作不能记到正在做的动作上
    func testLogsNewExercise() async throws {
        let workout = try workout("bench_press")
        let result = try await say("哑铃飞鸟20公斤12个")
        XCTAssertEqual(result, "哑铃飞鸟 · 新加这个动作，记下 20 kg × 12")
        XCTAssertEqual(names(workout), ["杠铃卧推", "哑铃飞鸟"])
        XCTAssertEqual(text(workout.sortedEntries[1]).first, "✓20×12")
        logger.undo()
        XCTAssertEqual(names(workout), ["杠铃卧推"])
        XCTAssertEqual(text(workout.sortedEntries[0]), ["60×10", "60×10", "60×10"])
    }

    /// 听懂了成绩就记，并说清楚记到了哪个动作；想安排却没听懂的，不能当成做完了
    func testUnknownWords() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        for said in ["zottman thing 20 kg 12 reps", "蝎子摆尾20公斤12个"] {
            let result = try await say(said)
            XCTAssertEqual(result, "杠铃卧推 · 20 kg × 12", said)
            logger.undo()
        }
        for said in ["加蝎子摆尾，3组12个", "add zottman thing, 3 sets of 12", "接下来做100公斤5个", "换一个", "删掉一组", "give me another minute", "再休息一会儿", "休息改成90秒", "每组之间休息两分钟", "两组之间休息90秒", "再等一分钟", "scratch that last one", "that last one", "tack on another set of zottman things"] {
            let result = try await say(said)
            XCTAssertNil(result, said)
        }
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
        XCTAssertEqual(names(workout), ["杠铃卧推"])
        for (said, expected) in [("我刚才推了60公斤8个", "60 kg × 8"), ("换成65公斤，8个", "65 kg × 8"), ("65公斤8个，休息两分钟", "65 kg × 8"), ("I just did 65 for 8", "65 kg × 8"), ("加了5公斤，6个", "70 kg × 6"), ("推了七个，比上次少一个", "70 kg × 7"), ("这组轻一点，50公斤15个", "50 kg × 15"), ("okay that was 70 kg for 6 reps", "70 kg × 6")] {
            let result = try await say(said)
            XCTAssertEqual(result, "杠铃卧推 · " + expected, said)
        }
    }

    /// 名字相近、同音的动作不能认错
    func testTellsSimilarNamesApart() async throws {
        let workout = try workout("bench_press", "leg_press", "db_shoulder_press", "incline_db_bench")
        for (said, expected) in [("哑铃推举20公斤8个", "坐姿哑铃推举 · 20 kg × 8"), ("肩推20公斤8个", "坐姿哑铃推举 · 20 kg × 8"), ("腿举100公斤8个", "倒蹬 · 100 kg × 8"), ("上斜卧推20公斤8个", "上斜哑铃卧推 · 20 kg × 8"), ("我推60公斤8个", "杠铃卧推 · 60 kg × 8")] {
            let result = try await say(said)
            XCTAssertEqual(result, expected, said)
            logger.undo()
        }
        for (said, intent, expected) in [
            ("哑铃推举不想做了", VoiceIntent(kind: .removeExercise, exercise: "哑铃推举"), "坐姿哑铃推举 · 已从这次训练里删掉"),
            ("用哑铃卧推代替杠铃卧推", .init(kind: .replaceExercise, exercise: "哑铃卧推", newExercise: "杠铃卧推"), "杠铃卧推 · 换成 哑铃卧推"),
            ("哑铃卧推不做了", .init(kind: .removeExercise, exercise: "哑铃卧推"), nil),
            ("可以了，开始下一组", .init(kind: .addSets), "休息 · 结束休息"), ("再给我一分钟", .init(kind: .setRest), "休息 · 多休息 1 分钟"),
            ("刚才多记了一组，去掉", .init(kind: .removeExercise), "已撤销"),
            ("swap out the leg press for hack squats", .init(kind: .replaceExercise, exercise: "腿举", newExercise: "哈克深蹲"), "倒蹬 · 换成 哈克深蹲"), ("不想推了，换硬拉", .init(kind: .replaceExercise, exercise: "硬拉", newExercise: "划船"), "杠铃卧推 · 换成 传统硬拉"),
        ] as [(String, VoiceIntent, String?)] {
            if expected == "已撤销" { _ = try await say("60公斤8个") }
            let result = try await say(said, intent)
            XCTAssertEqual(result, expected, said)
            logger.undo()
        }
        XCTAssertEqual(names(workout), ["杠铃卧推", "倒蹬", "坐姿哑铃推举", "上斜哑铃卧推"])
    }

    /// 空的自由训练也能直接开口
    func testStartsFromEmptyWorkout() async throws {
        let workout = try workout()
        do { _ = try await logger.handle("80公斤8个"); XCTFail("不知道是哪个动作") } catch { XCTAssertEqual(error as? VoiceError, .noExercise) }
        _ = try await say("加深蹲")
        _ = try await say("100公斤5个")
        XCTAssertEqual(workout.sortedEntries.first.map(text), ["✓100×5", "100×10", "100×10"])
    }

    /// 自由训练里说「加深蹲」和手动加一样是 5 组；说了几组就是几组
    func testFreeWorkoutAddsFiveSets() async throws {
        let workout = WorkoutService.start(routine: nil, in: context)
        for (said, count) in [("加深蹲", 5), ("加硬拉，8个", 5), ("加高位下拉，4组12个", 4)] {
            _ = try await say(said)
            XCTAssertEqual(workout.sortedEntries.last?.sortedSets.count, count, said)
        }
    }

    /// 「完成」「下一个动作」走到最后一组：和手动做完一样停着，不多记，也不结束
    func testLastSetByVoiceDoesNotFinish() async throws {
        logger.undoSeconds = 0.05
        let workout = try workout("bench_press", "squat"), (bench, squat) = (workout.sortedEntries[0], workout.sortedEntries[1])
        for said in ["完成", "这组做完了", "done"] { _ = try await say(said) }
        XCTAssertEqual(text(bench), ["✓60×10", "✓60×10", "✓60×10"])
        _ = try await say("完成")
        XCTAssertEqual(text(squat), ["✓60×10", "60×10", "60×10"], "接着是深蹲")
        // 还有动作没做完：换过去，成绩不动
        let moved = try await say("下一个动作", .init(kind: .finishWorkout)), none = "后面没有动作了。可以说「加深蹲」，或者说「结束训练」"
        XCTAssertEqual(moved, none, "卧推已经做完了")
        _ = try await say("完成")
        _ = try await say("做完了")
        XCTAssertNil(timer.current)
        let before = workout.sortedEntries.map { text($0) }
        for (said, intent) in [("完成", VoiceIntent(kind: .finishWorkout)), ("做完了", .init(kind: .finishWorkout)), ("都做完了", .init(kind: .finishWorkout)), ("done", .init(kind: .finishWorkout)), ("下一个动作", .init(kind: .finishWorkout)), ("next exercise", .init(kind: .finishWorkout)), ("这个动作练完了", .init(kind: .finishWorkout))] {
            let result = try await say(said, intent)
            XCTAssertEqual(result, none, said)
        }
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertNil(workout.endedAt)
        XCTAssertEqual(workout.sortedEntries.map { text($0) }, before)
        // 说动作名就接着练；说结束训练才结束
        _ = try await say("加硬拉")
        _ = try await say("完成")
        XCTAssertEqual(text(workout.sortedEntries[2]).filter { $0.hasPrefix("✓") }.count, 1)
        _ = try await say("练完了", .init(kind: .finishWorkout))
        await waitUntil { workout.endedAt != nil }
        XCTAssertNotNil(workout.endedAt)
    }

    /// 换动作时休息不断，锁屏上写的接下来跟着换
    func testNextExerciseWhileResting() async throws {
        let workout = try workout("bench_press", "squat", "deadlift")
        _ = try await say("60公斤8个")
        let rest = try XCTUnwrap(timer.current)
        let moved = try await say("下一个动作")
        XCTAssertEqual(moved, "杠铃深蹲 · 接下来做这个")
        XCTAssertTrue(logger.current(in: workout) === workout.sortedEntries[1])
        XCTAssertEqual(timer.current?.start, rest.start)
        XCTAssertEqual(timer.current?.title, "杠铃深蹲")
        XCTAssertEqual(timer.current?.next, "第 1 组，共 3 组")
        _ = try await say("100公斤5个")
        XCTAssertEqual(text(workout.sortedEntries[1])[0], "✓100×5")
        XCTAssertEqual(text(workout.sortedEntries[0]), ["✓60×8", "60×10", "60×10"], "没做完的留着")
    }

    func testStartsNextExercise() async throws {
        let workout = try workout("bench_press")
        _ = try await say("62公斤8个")
        _ = try await say("接下来做深蹲")
        _ = try await say("100公斤5个")
        XCTAssertEqual(text(workout.sortedEntries[1]).first, "✓100×5", "说了接下来做，就记到新动作上")
        _ = try await say("加硬拉")
        _ = try await say("6个")
        XCTAssertEqual(text(workout.sortedEntries[1])[1], "✓100×6", "只说加，还是接着做原来的")
    }

    func testMoreSetsAndCorrection() async throws {
        let workout = try workout("bench_press"), entry = workout.sortedEntries[0]
        _ = try await say("卧推再加一组")
        XCTAssertEqual(text(entry), Array(repeating: "60×10", count: 4), "只是加一组，没有做完")
        logger.undo()
        XCTAssertEqual(text(entry).count, 3)
        for said in ["卧推多做一组", "two more sets of bench press"] {
            _ = try await say(said)
            XCTAssertFalse(entry.sortedSets.contains(where: \.isCompleted), said)
            logger.undo()
        }
        _ = try await say("60公斤10个")
        _ = try await say("上一组其实只做了6个")
        XCTAssertEqual(text(entry), ["✓60×6", "60×10", "60×10"], "改刚才那组，不是又做一组")
        logger.undo()
        XCTAssertEqual(text(entry), ["✓60×10", "60×10", "60×10"])
    }

    func testAssistantChoosesAction() async throws {
        let workout = try workout("bench_press", "db_fly")
        let bench = workout.sortedEntries[0]
        _ = try await say("60公斤8个")
        let rest = try XCTUnwrap(timer.current)
        _ = try await say("多休息30秒", .init(kind: .extendRest))
        XCTAssertEqual(try XCTUnwrap(timer.current).end.timeIntervalSince(rest.end), 30, accuracy: 0.1)
        _ = try await say("give me another minute", .init(kind: .skipRest))
        XCTAssertEqual(try XCTUnwrap(timer.current).end.timeIntervalSince(rest.end), 90, accuracy: 0.1, "说了时间就不会是跳过")
        _ = try await say("休息改成两分钟", .init(kind: .setRest))
        XCTAssertEqual(bench.restSeconds, 120)
        _ = try await say("rest should be 2 and a half minutes", .init(kind: .setRest))
        XCTAssertEqual(bench.restSeconds, 150)
        _ = try await say("bump my rest up to three minutes", .init(kind: .extendRest))
        XCTAssertEqual(bench.restSeconds, 180)
        _ = try await say("休息改成两分钟", .init(kind: .setRest))
        XCTAssertEqual(try XCTUnwrap(timer.current).total, 120, accuracy: 0.1)
        let before = try XCTUnwrap(timer.current).end
        _ = try await say("hold on, I'm still tired", .init(kind: .skipRest))
        XCTAssertEqual(try XCTUnwrap(timer.current).end.timeIntervalSince(before), 30, accuracy: 0.1, "还累就不会是跳过")
        _ = try await say("可以了开始吧", .init(kind: .skipRest))
        XCTAssertNil(timer.current)
        XCTAssertEqual(text(bench), ["✓60×8", "60×10", "60×10"], "这些话都不能记成一组")

        let replace = try await say("把飞鸟换成俯卧撑", .init(kind: .replaceExercise, exercise: "飞鸟", newExercise: "俯卧撑"))
        XCTAssertEqual(replace, "哑铃飞鸟 · 换成 俯卧撑")
        XCTAssertEqual(names(workout), ["杠铃卧推", "俯卧撑"])
        _ = try await say("俯卧撑不想做了", .init(kind: .removeExercise, exercise: "俯卧撑"))
        XCTAssertEqual(names(workout), ["杠铃卧推"])
        logger.undoSeconds = 0.05
        _ = try await say("今天就练到这", .init(kind: .finishWorkout))
        await waitUntil { workout.endedAt != nil }
        XCTAssertNotNil(workout.endedAt)
    }

    /// 模型说错时，App 不能照做
    func testRejectsAssistantMistakes() async throws {
        let workout = try workout("bench_press")
        for (said, intent) in [
            ("我饿了", VoiceIntent(kind: .logSets)), ("腿举不练了", .init(kind: .removeExercise, exercise: "腿举")), ("放首歌", .init(kind: .unknown)), ("加个那什么", .init(kind: .addExercise, exercise: "深蹲")), ("换一个", .init(kind: .replaceExercise, newExercise: "深蹲")),
            ("不做腿举了", .init(kind: .removeExercise, exercise: "腿举")), ("休息改一下", .init(kind: .setRest)), ("休息改成三小时", .init(kind: .setRest)), ("加卧推", .init(kind: .addExercise, exercise: "卧推")),
        ] {
            let result = try await say(said, intent)
            XCTAssertNil(result, said)
        }
        XCTAssertEqual(names(workout), ["杠铃卧推"])
        XCTAssertEqual(text(workout.sortedEntries[0]), ["60×10", "60×10", "60×10"])
    }

    func testAnswersHistory() async throws {
        let old = try workout("bench_press")
        for (set, reps) in zip(old.sortedEntries[0].sortedSets, [8, 8, 6]) { (set.weightKg, set.reps, set.isCompleted, set.completedAt) = (reps == 6 ? 85 : 80, reps, true, Date()) }
        old.startedAt = Date().addingTimeInterval(-3 * 86400)
        WorkoutService.finish(old, in: context, at: old.startedAt.addingTimeInterval(3600))
        let entry = try workout("bench_press").sortedEntries[0]
        let last = try await say("我上次卧推推了多重", .init(kind: .askHistory, exercise: "卧推"))
        XCTAssertEqual(last, "杠铃卧推 · 上次 80 kg × 8, 80 kg × 8, 85 kg × 6")
        let best = try await say("卧推最好成绩是多少", .init(kind: .askHistory, exercise: "卧推"))
        XCTAssertEqual(best, "杠铃卧推 · 最好 85 kg × 6")
        XCTAssertFalse(entry.sortedSets.contains(where: \.isCompleted))
    }

    /// 设置和提示里写的例子，没有大模型的手机也要听得懂
    func testShownExamplesWork() async throws {
        for (said, expected) in [
            ("每边20，10个", "杠铃卧推 · 60 kg × 10"), ("45 each side for 8", "杠铃卧推 · 110 kg × 8"), ("加深蹲，4组8个", "杠铃深蹲 · 加进训练，4 组 8 次"), ("add squats, 4 sets of 8", "杠铃深蹲 · 加进训练，4 组 8 次"),
            ("卧推再加一组", "杠铃卧推 · 再加 1 组"), ("add one more set", "杠铃卧推 · 再加 1 组"), ("上次深蹲做了多少", "杠铃深蹲 · 还没有记录"), ("what did I squat last time", "杠铃深蹲 · 还没有记录"),
        ] {
            _ = try workout("bench_press")
            let result = try await say(said)
            XCTAssertEqual(result, expected, said)
            for old in try context.fetch(FetchDescriptor<Workout>()) { context.delete(old) }
            try context.save()
        }
    }

    /// 记成绩的话不用等模型
    func testCommonPhrasesSkipAssistant() async throws {
        _ = try workout("bench_press")
        let assistant = FakeAssistant()
        logger.assistant = assistant
        for said in ["60公斤8个", "每边20，8个", "再来一组", "跳过休息", "加深蹲", "all done, end workout", "结束训练"] { _ = try await logger.handle(said) }
        XCTAssertEqual(assistant.asked, [])
    }
}
