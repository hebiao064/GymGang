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

    /// 「80×8 80×8」，重量用当前单位；要再确认的末尾加「?」
    private func text(_ said: String, _ context: Context) -> String {
        guard let result = SpokenSetParser.parse(said, in: context) else { return "nil" }
        return result.sets.map { set in
            switch context.mode {
            case .duration: "\(set.durationSeconds)s" + (set.weightKg > 0 ? "+\(context.unit.number(set.weightKg))" : "")
            case .cardio: "\(set.durationSeconds)s/\(Int(set.distanceMeters.rounded()))m"
            default: "\(context.unit.number(set.weightKg))×\(set.reps)"
            }
        }.joined(separator: " ") + (result.needsCheck ? "?" : "")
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

    /// 可能听错的先问一下，不直接记
    func testAsksWhenUnsure() {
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
        logger.activate(container)
        logger.pauses = (complete: 0.05, partial: 0.3, silence: 0.3, longest: 5)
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
        XCTAssertEqual(note.sets, "80 kg × 8")
        logger.undo()
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"])
        XCTAssertNil(timer.current, "撤销时休息一起取消")
    }

    func testSeveralSetsAddMissingOnes() throws {
        let workout = try workout("bench_press")
        let entry = workout.sortedEntries[0]
        guard case .logged = try logger.log("四组都是65公斤8个") else { return XCTFail() }
        XCTAssertEqual(text(entry), Array(repeating: "✓65×8", count: 4))
        logger.undo()
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"], "加出来的组也要撤掉")
        _ = try logger.log("62.5公斤6个")
        _ = try logger.log("跟刚才一样")
        XCTAssertEqual(text(entry), ["✓62.5×6", "✓62.5×6", "62.5×10"])
    }

    func testAsksBeforeLoggingOddWeight() async throws {
        let entry = try workout("bench_press").sortedEntries[0]
        try await logger.record()
        speech.results = ["160公斤8个"]
        speech.hear("160公斤8个")
        await waitUntil { if case .check = logger.phase { true } else { false } }
        XCTAssertEqual(text(entry), ["60×10", "60×10", "60×10"], "确认前不能写进去")
        logger.confirm()
        XCTAssertEqual(text(entry)[0], "✓160×8")
        guard case .check = try logger.log("18公斤8个") else { return XCTFail("Siri 也要先问") }
        XCTAssertEqual(logger.logCount, 1)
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
        XCTAssertEqual(text(entry)[0], "✓60×8")
    }

    func testFindsExercise() throws {
        let workout = try workout("bench_press", "squat", "pull_up")
        let (bench, squat, pullUp) = (workout.sortedEntries[0], workout.sortedEntries[1], workout.sortedEntries[2])
        _ = try logger.log("深蹲70公斤5个")
        XCTAssertEqual(text(squat)[0], "✓70×5")
        XCTAssertTrue(SpokenSetWriter.current(in: workout) === squat, "接着做深蹲")
        _ = try logger.log("6个")
        XCTAssertEqual(text(squat)[1], "✓70×6")
        _ = try logger.log("bench press 62.5 for 9")
        XCTAssertEqual(text(bench)[0], "✓62.5×9")
        bench.sortedSets.forEach { $0.isCompleted = true }
        squat.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertTrue(SpokenSetWriter.current(in: workout) === pullUp, "做完的动作往后找")
    }

    func testSupersetTakesTurns() throws {
        let workout = try workout("bench_press", "squat")
        let entries = workout.sortedEntries
        WorkoutService.group(entries, in: workout)
        for reps in 1...4 { _ = try logger.log("\(reps + 4)个") }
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
        // 以后接大模型：猜出来的也要先确认
        logger.fallback = { _, _ in .init(sets: [SetValues(weightKg: 60, reps: 8)]) }
        try await logger.record()
        speech.hear("今天天气不错")
        await logger.finish()
        guard case .check = logger.phase else { return XCTFail("\(logger.phase)") }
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
}
