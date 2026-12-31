import SwiftData
import XCTest
@testable import GymGang

/// 原话里有没有「做完了」的意思
final class SpokenDoneTests: XCTestCase {
    func testSaysDone() {
        for said in [
            "35磅10个，做完了", "35磅10个做完了", "做了10个", "完成", "搞定", "打卡", "刚才35磅10个", "我刚刚35磅10个", "记一组35磅10个", "记一下，35磅10个", "帮我记35磅10个", "这组做完", "刚做10个", "做10个了",
            "坐完了", "做玩了", "35磅10个完成", "三组10个都做完了", "推了10个", "35磅推起来了10个", "已经做了10个", "太重了只做了6个", "这组完了", "35磅10个，完了", "打勾", "平板支撑撑了60秒", "跑了五公里",
            "没做完，做了8个", "想做10个，做了8个", "想做10个只做了8个", "比刚才重一点，做了8个", "比刚才多做了两个", "我觉得做完了", "很快做了10个", "别忘了记一组35磅10个", "没休息就做了10个",
            "done", "I did 10 reps", "35 pounds 10 reps done", "just did 35 for 10", "finished 10 reps at 35", "log 35 pounds 10 reps", "log a set of 10", "got 10", "set complete", "that was 35 for 10",
            "didn't finish, got 8", "didn't get 10 got 8", "I’m done, 35 pounds 10 reps", "wanted 10, got 8", "went up to 35, got 8", "let me log 35 pounds 10 reps",
        ] { XCTAssertTrue(SpokenDone.says(said), said) }
    }

    /// 容易误判的：还没做、准备做、只是在说这组怎么做
    func testSaysNotDone() {
        for said in [
            "35磅10个", "60公斤", "10个", "做10个", "还没做完", "没做完", "准备做10个", "准备做了", "下一组35磅", "接下来35磅10个", "要做10个", "我想做10个", "打算做10个35磅", "还没做完10个", "先别记", "还没开始",
            "等我做完", "马上做完了", "快做完了", "还差两个做完", "下一组完成10个", "做完再说", "做完这组休息两分钟", "跟刚才一样", "刚才那个重量，10个", "还是刚才的重量", "比刚才重一点，8个", "再来一组", "3组10个35磅",
            "深蹲35磅10个", "这组只做10个", "开始35磅10个", "目标10个", "争取做完10个", "想把这组做完", "记得35磅", "换成60公斤，8个", "加了5公斤，8个", "休息完了，35磅10个", "做完了吗", "做完了没", "不要打勾", "35磅10个，先别打勾",
            "35 pounds 10 reps", "60 kilos", "do 10", "not done yet", "haven't finished", "I haven't done it yet", "didn't finish", "next set 35 pounds", "going to do 10", "about to hit 10", "let me do 10", "want to get 10",
            "same again", "one more set", "same as I just did", "almost done", "when I'm done", "got it, 35 pounds 10 reps", "I've got 35 on the bar", "got 35 pounds loaded", "don't log it", "35 pounds for 10",
        ] { XCTAssertFalse(SpokenDone.says(said), said) }
    }

    func testSaysNotYet() {
        for said in ["还没做完", "没做完", "先别记", "还没做完10个", "not done yet", "I haven’t done it yet", "don't log it"] { XCTAssertTrue(SpokenDone.saysNotYet(said), said) }
        for said in ["35磅10个", "还没做，35磅10个", "没做完，做了8个", "准备做10个", "完成", "没练过这个", "还没做完，换成俯卧撑", "还没做完，再休息一会"] { XCTAssertFalse(SpokenDone.saysNotYet(said), said) }
    }

    /// 一句话里有几组成绩时，各看各的那一段
    func testEachPart() {
        func each(_ said: String, _ starts: Int?...) -> [Bool] { SpokenDone.each(SpokenDone.clauses(said), starts: starts) }
        XCTAssertEqual(SpokenDone.clauses("62.5公斤8个，做完了下一组70公斤. Then 8 reps"), ["62.5公斤8个", "做完了", "下一组70公斤", "Then 8 reps"])
        XCTAssertEqual(each("35磅10个，做完了，深蹲40公斤8个", 0, 2), [true, false])
        XCTAssertEqual(each("做完了，35磅10个，深蹲40公斤8个", 1, 2), [true, false])
        XCTAssertEqual(each("卧推做完了，深蹲35磅10个", 0, 1), [true, false])
        XCTAssertEqual(each("卧推60公斤10个，深蹲40公斤8个，都做完了", 0, 1), [true, true])
        XCTAssertEqual(each("做完了，下一组35磅10个", 1), [false])
        XCTAssertEqual(each("bench 35 pounds 10 reps done, squat 40 for 8", 0, 1), [true, false])
        XCTAssertEqual(each("第一组60公斤10个第二组60公斤8个做完了", 0, nil), [true, true], "分不开时看整句")
    }
}

/// 点话筒说的（App 里和锁屏上是同一条路）：只说重量和次数只填好，说了做完才打勾、开始休息
@MainActor
final class VoiceFillTests: XCTestCase {
    private final class Speech: SpeechSource {
        var onEvent: (@MainActor (SpeechEvent) -> Void)?
        var results: [String] = []
        func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws { self.onEvent = onEvent }
        func finish() async -> [String] { results }
        func close(_ tone: CuePlayer.Tone?) { onEvent = nil }
    }
    private final class FakeCloud: CloudVoice {
        var provider = VoiceProvider.gpt
        var replies: [String] = []
        var asked = 0
        func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] {
            asked += 1
            guard !replies.isEmpty else { throw CloudError.offline }
            let short = try JSONSerialization.jsonObject(with: Data(replies.removeFirst().utf8)) as! [[String: Any]]
            let full = short.map { action in
                var action = action.merging(["exercise": "", "to": "", "day": "", "sets": [], "number": -1, "note": ""]) { a, _ in a }
                action["sets"] = (action["sets"] as! [[String: Any]]).map { $0.merging(["weight": -1, "unit": "none", "perSide": false, "reps": -1, "seconds": -1, "meters": -1]) { a, _ in a } }
                return action
            }
            return try JSONDecoder().decode(CloudAnswer.self, from: JSONSerialization.data(withJSONObject: ["actions": full])).actions
        }
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var speech: Speech!
    private var timer: RestTimer!
    private var logger: VoiceLogger!
    private var cloud: FakeCloud!
    private var saved: [String: Any?] = [:]

    override func setUp() async throws {
        for key in [Pref.unit, Pref.voiceProblem] { saved[key] = UserDefaults.standard.object(forKey: key) }
        UserDefaults.standard.set(WeightUnit.kg.rawValue, forKey: Pref.unit)
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        speech = Speech()
        timer = RestTimer(defaults: UserDefaults(suiteName: "voice-fill-tests")!)
        logger = VoiceLogger(source: speech, timer: timer)
        logger.undoSeconds = 60   // 新开的模拟器上，系统第一次开锁屏卡片要等很久，提示不能先消失
        logger.activate(container)
        logger.assistant = nil
        logger.pauses = (complete: 0.05, phrase: 0.1, partial: 0.3, silence: 0.3, longest: 5)
        cloud = FakeCloud()
        logger.cloud = { nil }
    }
    override func tearDown() async throws {
        logger.dismiss()
        timer.stop()
        VoiceLogger.shared.activate(container)
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        UserDefaults(suiteName: "voice-fill-tests")?.removePersistentDomain(forName: "voice-fill-tests")
    }

    /// 每个动作 3 组，重量 60×10
    private func workout(_ keys: String...) throws -> Workout {
        for old in try context.fetch(FetchDescriptor<Workout>()) { context.delete(old) }
        let workout = Workout(name: "测试")
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: 3, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        try context.save()
        return workout
    }
    private func text(_ entry: WorkoutEntry) -> [String] { entry.sortedSets.map { "\($0.isCompleted ? "✓" : "")\(SetValues.number($0.weightKg))×\($0.reps)" } }
    private var answer: String? { switch logger.phase { case .logged(let note), .answer(let note): note.answer; default: nil } }
    private let untouched = ["60×10", "60×10", "60×10"]

    /// 主人说的那句：说完停一下，自己结束，不碰屏幕
    func testNumbersOnlyFill() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        UserDefaults.standard.set(WeightUnit.lb.rawValue, forKey: Pref.unit)
        try await logger.record()
        speech.results = ["35磅10个"]
        speech.onEvent?(.text("35磅10个"))
        for _ in 0..<300 where logger.logCount == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(entry.sortedSets[0].weightKg, WeightUnit.lb.toKg(35), accuracy: 0.001)
        XCTAssertFalse(entry.sortedSets.contains(where: \.isCompleted))
        XCTAssertNil(timer.current)
        XCTAssertEqual(answer, "第 1 组改成 35 lb × 10")
        logger.undo()
        XCTAssertEqual(text(entry), untouched, "回到原来的重量和次数")
    }

    /// 锁屏上「撤销」出现在「确定」的位置：连点两下，第二下不算；过一会儿再点才撤销
    func testLockScreenDoubleTapKeepsTheSet() async throws {
        let entry = try workout("bench_press").sortedEntries[0], press = try XCTUnwrap(VoiceCommand.handler)
        try await logger.record()
        speech.results = ["做了8个"]
        speech.onEvent?(.text("做了8个"))
        try await press(.finish)
        try await press(.undo)
        XCTAssertEqual(text(entry)[0], "✓60×8", "第二下不能把刚记的撤掉")
        try await Task.sleep(for: .milliseconds(900))
        try await press(.undo)
        XCTAssertEqual(text(entry), untouched)
    }

    func testFillsWithoutTicking() async throws {
        for (said, expected) in [
            ("65公斤8个", ["65×8", "65×10", "65×10"]), ("65公斤", ["65×10", "65×10", "65×10"]), ("8个", ["60×8", "60×10", "60×10"]), ("做8个", ["60×8", "60×10", "60×10"]), ("准备做8个", ["60×8", "60×10", "60×10"]),
            ("我要做65公斤8个", ["65×8", "65×10", "65×10"]), ("下一组65公斤", ["65×10", "65×10", "65×10"]), ("接下来65公斤8个", ["65×8", "65×10", "65×10"]), ("还没做，65公斤8个", ["65×8", "65×10", "65×10"]),
            ("每边20，8个", ["60×8", "60×10", "60×10"]), ("3组8个65公斤", ["65×8", "65×8", "65×8"]),
            ("65 kilos 8 reps", ["65×8", "65×10", "65×10"]), ("8 reps", ["60×8", "60×10", "60×10"]), ("next set 65 kilos", ["65×10", "65×10", "65×10"]), ("going to do 8 reps", ["60×8", "60×10", "60×10"]), ("3 sets of 8 at 65", ["65×8", "65×8", "65×8"]),
        ] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit(said)
            XCTAssertEqual(text(entry), expected, said)
            XCTAssertNil(timer.current, said)
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
        }
    }

    func testDoneTicksAndRests() async throws {
        for (said, expected) in [
            ("65公斤8个，做完了", "✓65×8"), ("65公斤8个做完了", "✓65×8"), ("做了8个", "✓60×8"), ("完成", "✓60×10"), ("搞定", "✓60×10"), ("打卡", "✓60×10"), ("做完了", "✓60×10"), ("刚才65公斤8个", "✓65×8"), ("记一组65公斤8个", "✓65×8"),
            ("没做完，做了8个", "✓60×8"), ("每边20做了8个", "✓60×8"), ("65公斤做完了", "✓65×10"),
            ("65 kilos 8 reps, done", "✓65×8"), ("did 8 reps", "✓60×8"), ("done", "✓60×10"), ("just did 65 kilos for 8", "✓65×8"), ("log 65 kilos 8 reps", "✓65×8"),
        ] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit(said)
            XCTAssertEqual(text(entry)[0], expected, said)
            XCTAssertEqual(entry.sortedSets.filter(\.isCompleted).count, 1, said)
            XCTAssertNotNil(timer.current, said)
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
            XCTAssertNil(timer.current, said)
        }
    }

    /// 「热身 40 公斤 10 个」不用等云端；没说做完只填好，总组数不变
    func testWarmupNumbers() async throws {
        logger.cloud = { [cloud] in cloud }
        for (said, expected, reply) in [
            ("热身40公斤10个", "40×10", "热身第 1 组改成 40 kg × 10"), ("这组是热身，40公斤12个", "40×12", "热身第 1 组改成 40 kg × 12"), ("warm up 40 kilos 10 reps", "40×10", "热身第 1 组改成 40 kg × 10"),
            ("热身40公斤10个做完了", "✓40×10", "热身第 1 组，记了 40 kg × 10"), ("热身做完了", "✓60×10", "热身第 1 组，记了 60 kg × 10"), ("这组热身做完了", "✓60×10", "热身第 1 组，记了 60 kg × 10"),
        ] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit(said)
            XCTAssertEqual(text(entry), [expected, "60×10", "60×10"], said)
            XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal, .normal], said)
            XCTAssertEqual(answer, reply, said)
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
            XCTAssertEqual(entry.sortedSets.map(\.kind), [.normal, .normal, .normal], said)
            timer.stop()
        }
        XCTAssertEqual(cloud.asked, 0)
    }

    /// 「这组是热身」只换类型，不打勾，不改重量
    func testChangesTheKind() async throws {
        logger.cloud = { [cloud] in cloud }
        for (said, kinds, reply) in [
            ("这组是热身", [SetKind.warmup, .normal, .normal], "第 1 组改成热身组"), ("前两组是热身", [.warmup, .warmup, .normal], "第 1、2 组改成热身组"), ("第三组改成递减", [.normal, .normal, .drop], "第 3 组改成递减组"),
            ("this is a warm-up set", [.warmup, .normal, .normal], "第 1 组改成热身组"),
        ] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit(said)
            XCTAssertEqual(entry.sortedSets.map(\.kind), kinds, said)
            XCTAssertEqual(text(entry), untouched, said)
            XCTAssertEqual(answer, "杠铃卧推 · " + reply, said)
            XCTAssertNil(timer.current)
            logger.undo()
            XCTAssertEqual(entry.sortedSets.map(\.kind), [.normal, .normal, .normal], said)
        }
        // 有了热身，「第二组」数的还是正式组；说不是热身，指的是热身那组
        let mixed = try workout("bench_press").sortedEntries[0]
        await logger.submit("第一组是热身")
        await logger.submit("第二组改成递减")
        XCTAssertEqual(mixed.sortedSets.map(\.kind), [.warmup, .normal, .drop])
        await logger.submit("第一组不是热身")
        XCTAssertEqual(mixed.sortedSets.map(\.kind), [.normal, .normal, .drop])
        // 刚做完的那组
        let entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("完成")
        await logger.submit("刚才那组是热身")
        XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal, .normal])
        XCTAssertEqual(text(entry), ["✓60×10", "60×10", "60×10"])
        XCTAssertNotNil(timer.current, "还在休息")
        await logger.submit("这组不是热身")
        XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal, .normal], "说的是接下来那组")
        XCTAssertEqual(cloud.asked, 0)
    }

    /// 「加一组热身」加在正式组前面，不是加一组正式的
    func testAddsWarmups() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("加一组热身")
        XCTAssertEqual(text(entry), ["30×8", "60×10", "60×10", "60×10"])
        XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal, .normal, .normal])
        logger.undo()
        XCTAssertEqual(text(entry), untouched)
        // 说了重量、次数就照说的；没说到的和点按钮一样推算，不抄正式组的
        for (said, first) in [("加一组热身 40 公斤 10 个", "40×10"), ("加一组 40 公斤 12 个的热身", "40×12"), ("加一组热身，35 公斤", "35×8"), ("加一组热身 15 个", "30×15"), ("add a warm-up set, 40 kilos 12 reps", "40×12")] {
            await logger.submit(said)
            XCTAssertEqual(text(entry), [first, "60×10", "60×10", "60×10"], said)
            XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal, .normal, .normal], said)
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
        }
    }

    func testNotYetChangesNothing() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        logger.cloud = { [cloud] in cloud }
        for said in ["还没做完", "先别记", "not done yet"] {
            await logger.submit(said)
            XCTAssertEqual(text(entry), untouched, said)
            guard case .failed(.nothingAsked) = logger.phase else { return XCTFail("\(said) \(logger.phase)") }
        }
        XCTAssertEqual(cloud.asked, 0)
    }

    /// 填好之后说「做完了」，按屏幕上的数字记；休息时再填，休息照样走
    func testFillThenDone() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("65公斤8个")
        await logger.submit("做完了")
        XCTAssertEqual(text(entry), ["✓65×8", "65×10", "65×10"])
        let rest = try XCTUnwrap(timer.current)
        await logger.submit("70公斤6个")
        XCTAssertEqual(text(entry), ["✓65×8", "70×6", "70×10"])
        XCTAssertEqual(answer, "第 2 组改成 70 kg × 6")
        XCTAssertEqual(timer.current, rest)
        logger.undo()
        XCTAssertEqual(text(entry), ["✓65×8", "65×10", "65×10"])
        XCTAssertEqual(timer.current, rest)
    }

    /// 说了动作名：填那个动作下一个没做的组，并换到它；不在训练里就加进来，也不算完成
    func testNamedExercise() async throws {
        var workout = try workout("bench_press", "squat"), (bench, squat) = (workout.sortedEntries[0], workout.sortedEntries[1])
        await logger.submit("深蹲100公斤5个")
        XCTAssertEqual(text(squat), ["100×5", "100×10", "100×10"])
        XCTAssertEqual(text(bench), untouched)
        XCTAssertTrue(logger.current(in: workout) === squat)
        XCTAssertEqual(answer, "\(squat.title)第 1 组改成 100 kg × 5")
        logger.undo()
        XCTAssertEqual(text(squat), untouched)
        XCTAssertTrue(logger.current(in: workout) === bench, "撤销后回到原来的动作")
        await logger.submit("深蹲3组5个100公斤")
        XCTAssertEqual(text(squat), ["100×5", "100×5", "100×5"])
        await logger.submit("squat 90 kilos 6 reps")
        XCTAssertEqual(text(squat), ["90×6", "90×5", "90×5"], "后面同重量的组跟着换，和手动改一样")

        for (said, count) in [("硬拉100公斤5个", nil), ("硬拉3组5个100公斤", 3), ("deadlift 100 kilos 5 reps", nil)] as [(String, Int?)] {
            workout = try self.workout("bench_press")
            bench = workout.sortedEntries[0]
            await logger.submit(said)
            let new = try XCTUnwrap(workout.sortedEntries.first { $0 !== bench }, said)
            XCTAssertEqual(Set(text(new)), ["100×5"], said)
            if let count { XCTAssertEqual(text(new).count, count, said) } else { XCTAssertGreaterThan(text(new).count, 1, said) }
            XCTAssertTrue(logger.current(in: workout) === new, said)
            XCTAssertNil(timer.current, said)
            logger.undo()
            XCTAssertEqual(workout.sortedEntries.count, 1, said)
            squat = bench
        }
        await logger.submit("硬拉做了5个100公斤")
        XCTAssertEqual(workout.sortedEntries.last.map { text($0)[0] }, "✓100×5")
    }

    /// 拿不准是不是做完了：只填好
    func testAgainOnlyFills() async throws {
        for said in ["再来一组", "跟刚才一样", "same again", "one more set"] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit("65公斤8个，做完了")
            timer.stop()
            logger.cloud = { [cloud] in cloud }
            await logger.submit(said)
            XCTAssertEqual(text(entry), ["✓65×8", "65×8", "65×10"], said)
            XCTAssertNil(timer.current, said)
            logger.cloud = { nil }
        }
        XCTAssertEqual(cloud.asked, 0)
        let entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("再来一组，做完了")
        XCTAssertEqual(text(entry)[0], "✓60×10")
    }

    /// 都做完了再说数字，就加一组填好；撤销时去掉
    func testAddsSetWhenAllDone() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        entry.sortedSets.forEach { ($0.isCompleted, $0.completedAt) = (true, Date()) }
        await logger.submit("65公斤8个")
        XCTAssertEqual(text(entry), ["✓60×10", "✓60×10", "✓60×10", "65×8"])
        XCTAssertEqual(answer, "加了第 4 组，65 kg × 8")
        logger.undo()
        XCTAssertEqual(text(entry), ["✓60×10", "✓60×10", "✓60×10"])
    }

    /// 刚填好就说不对，改的是填的那组；刚记完说不对，改的是记的那组
    func testCorrects() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("65公斤8个，做完了")
        await logger.submit("不对，应该是75")
        XCTAssertEqual(text(entry), ["✓75×8", "65×10", "65×10"])
        await logger.submit("80公斤6个")
        logger.cloud = { [cloud] in cloud }
        await logger.submit("不对，应该是70")
        XCTAssertEqual(text(entry), ["✓75×8", "70×6", "70×10"])
        XCTAssertEqual(cloud.asked, 0)
        cloud.replies = [#"[{"do":"correct","sets":[{"weight":72.5}]}]"#]
        await logger.submit("不对不对我说的是七十二点五公斤那么重")
        XCTAssertEqual(text(entry), ["✓75×8", "72.5×6", "72.5×10"])
        cloud.replies = [#"[{"do":"correct","sets":[{"reps":9}]}]"#]
        await logger.submit("上一组不对，应该是9个")
        XCTAssertEqual(text(entry), ["✓75×9", "72.5×6", "72.5×10"], "明说了上一组")
    }

    /// 「做完了，下一组 70 公斤」：前一件记上，后一件只填
    func testDoneThenNext() async throws {
        for (said, first) in [("做完了，下一组70公斤", "✓60×10"), ("65公斤8个做完了，下一组70公斤", "✓65×8"), ("done, next set 70 kilos", "✓60×10")] {
            let entry = try workout("bench_press").sortedEntries[0]
            await logger.submit(said)
            XCTAssertEqual(text(entry), [first, "70×10", "70×10"], said)
            XCTAssertNotNil(timer.current, said)
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
        }
    }

    /// 后来自己改过、做完了的，撤销填数时不动
    func testUndoKeepsLaterChanges() async throws {
        var entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("65公斤8个")
        entry.sortedSets[0].reps = 12
        logger.undo()
        XCTAssertEqual(text(entry), ["60×12", "60×10", "60×10"], "次数是后来改的，重量还能退")
        entry = try workout("bench_press").sortedEntries[0]
        await logger.submit("65公斤8个")
        WorkoutService.setCompleted(entry.sortedSets[0], true, timer: timer)
        logger.undo()
        XCTAssertEqual(text(entry)[0], "✓65×8", "已经做完了，成绩留着")
    }

    /// 由 GPT 来听，结果一样。简单的不用问它
    func testCloudFollowsTheSameRule() async throws {
        logger.cloud = { [cloud] in cloud }
        for said in ["65公斤8个", "65公斤8个，做完了", "准备做8个", "做了8个", "完成", "下一组65公斤", "记一组65公斤8个", "65 kilos 8 reps, done"] {
            _ = try workout("bench_press")
            await logger.submit(said)
            XCTAssertNotNil(answer, said)
        }
        XCTAssertEqual(cloud.asked, 0)
        for (said, reply, expected) in [
            ("每边20，8个", #"[{"do":"log","sets":[{"weight":20,"unit":"kg","perSide":true,"reps":8}]}]"#, ["60×8", "60×10", "60×10"]),
            ("每边20做了8个", #"[{"do":"log","sets":[{"weight":20,"unit":"kg","perSide":true,"reps":8}]}]"#, ["✓60×8", "60×10", "60×10"]),
            ("四组都是65公斤8个", #"[{"do":"log","sets":[{"weight":65,"reps":8},{"weight":65,"reps":8},{"weight":65,"reps":8},{"weight":65,"reps":8}]}]"#, ["65×8", "65×8", "65×8", "65×8"]),
            ("65公斤8个，休息改成两分钟", #"[{"do":"log","sets":[{"weight":65,"reps":8}]},{"do":"setRest","number":120}]"#, ["65×8", "65×10", "65×10"]),
            ("65公斤8个做完了，休息改成两分钟", #"[{"do":"log","sets":[{"weight":65,"reps":8}]},{"do":"setRest","number":120}]"#, ["✓65×8", "65×10", "65×10"]),
        ] {
            let entry = try workout("bench_press").sortedEntries[0]
            cloud.replies = [reply]
            await logger.submit(said)
            XCTAssertEqual(text(entry), expected, said)
            if said.contains("休息") { XCTAssertEqual(entry.restSeconds, 120) }
            logger.undo()
            XCTAssertEqual(text(entry), untouched, said)
        }
    }

    /// 一句话说好几件事，逐件判断；说了要几组却没说要加，就填那几组
    func testCloudJudgesEachPart() async throws {
        logger.cloud = { [cloud] in cloud }
        var workout = try workout("bench_press", "squat"), (bench, squat) = (workout.sortedEntries[0], workout.sortedEntries[1])
        cloud.replies = [#"[{"do":"log","exercise":"杠铃卧推","sets":[{}]},{"do":"log","exercise":"杠铃深蹲","sets":[{"weight":100,"reps":5}]}]"#]
        await logger.submit("卧推做完了，深蹲100公斤5个")
        XCTAssertEqual(text(bench)[0], "✓60×10")
        XCTAssertEqual(text(squat), ["100×5", "100×10", "100×10"])

        workout = try self.workout("bench_press", "squat")
        (bench, squat) = (workout.sortedEntries[0], workout.sortedEntries[1])
        cloud.replies = [#"[{"do":"log","exercise":"杠铃卧推","sets":[{"weight":65,"reps":8}]},{"do":"log","exercise":"杠铃深蹲","sets":[{"weight":100,"reps":5}]}]"#]
        await logger.submit("bench 65 kilos 8 reps, squat 100 kilos 5 reps done")
        XCTAssertEqual(text(bench)[0], "65×8")
        XCTAssertEqual(text(squat)[0], "✓100×5")

        cloud.replies = [#"[{"do":"add","exercise":"杠铃卧推","number":2,"sets":[{"weight":70,"reps":6}]}]"#]
        await logger.submit("卧推2组6个70公斤")
        XCTAssertEqual(text(bench), ["70×6", "70×6", "70×10"])
    }

    /// Siri 的「用 GymGang 记一组」明说了要记
    func testSiriStillLogs() async throws {
        for said in ["65公斤8个", "65 kilos 8 reps"] {
            let entry = try workout("bench_press").sortedEntries[0]
            let note = try await logger.handle(said)
            XCTAssertEqual(text(entry), ["✓65×8", "65×10", "65×10"], said)
            XCTAssertEqual(note.answer, "第 1 组，记了 65 kg × 8")
            XCTAssertNotNil(timer.current)
            timer.stop()
        }
    }
}
