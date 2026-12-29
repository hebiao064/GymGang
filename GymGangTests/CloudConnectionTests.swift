import SwiftData
import XCTest
@testable import GymGang

/// 真的走一遍网络（对面是本机的假服务器）：说完话请求发得出去、断线换条新的再来、失败留下原因
@MainActor
final class CloudConnectionTests: XCTestCase {
    private final class Speech: SpeechSource {
        var onEvent: (@MainActor (SpeechEvent) -> Void)?
        var results: [String] = []
        func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws { self.onEvent = onEvent }
        func finish() async -> [String] { results }
        func close(_ tone: CuePlayer.Tone?) { onEvent = nil }
        func hear(_ text: String) { results = [text]; onEvent?(.text(text)) }
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var speech: Speech!
    private var timer: RestTimer!
    private var logger: VoiceLogger!
    private var server: FakeServer!
    private var saved: [String: Any?] = [:]
    private static let keys = [Pref.unit, Pref.voiceProvider, Pref.voiceProblem, Pref.voiceFailure, Pref.voiceModel + "gpt", Pref.voiceConsent + "gpt", Pref.voiceHomeConsent + "gpt", "voiceRelay"]

    override func setUp() async throws {
        for key in Self.keys { saved[key] = UserDefaults.standard.object(forKey: key); UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(WeightUnit.kg.rawValue, forKey: Pref.unit)
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        speech = Speech()
        timer = RestTimer(defaults: UserDefaults(suiteName: "connection-tests")!)
        logger = VoiceLogger(source: speech, timer: timer)
        logger.activate(container)
        logger.assistant = nil
        logger.pauses = (complete: 0.05, phrase: 0.1, partial: 0.3, silence: 0.3, longest: 5)
    }

    override func tearDown() async throws {
        logger.dismiss()
        timer.stop()
        server?.stop()
        CloudLine.patience = (silence: 8, total: 10)
        VoiceLogger.shared.activate(container)
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        UserDefaults(suiteName: "connection-tests")?.removePersistentDomain(forName: "connection-tests")
    }

    /// 选好 GPT，请求发到假服务器
    private func use(_ server: FakeServer) {
        self.server = server
        CloudLine.renew()
        UserDefaults.standard.set(server.address, forKey: "voiceRelay")
        VoiceProvider.gpt.hasConsent = true
        VoiceProvider.gpt.sendsHome = true
        VoiceProvider.current = .gpt
    }
    private func workout() throws -> Workout {
        let workout = Workout(name: "推日")
        context.insert(workout)
        let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["bench_press"]), to: workout, sets: 3, in: context)
        for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        try context.save()
        return workout
    }
    private func waitUntil(_ seconds: Double = 5, _ condition: () -> Bool) async {
        for _ in 0..<Int(seconds * 100) where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }
    private var isWaiting: Bool { switch logger.phase { case .starting, .listening, .working: true; default: false } }

    /// 主人遇到的那次：说完不碰屏幕，停顿够了自动结束。以前请求和计时在同一个任务里，一发出去就被自己取消，写成「没连上」
    func testPausingSendsTheRequest() async throws {
        let entry = try workout().sortedEntries[0]
        use(try FakeServer(.reply(200, FakeServer.rest(75))))
        try await logger.record()
        speech.hear("组间就给我七十五秒吧")
        await waitUntil { !isWaiting }
        XCTAssertEqual(server.asked.count, 1)
        guard case .logged(let note) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertNil(note.warning)
        XCTAssertEqual(entry.restSeconds, 75)
        XCTAssertNil(UserDefaults.standard.string(forKey: Pref.voiceProblem))
    }

    /// 自己点「说完了」
    func testTappingDoneSendsTheRequest() async throws {
        let entry = try workout().sortedEntries[0]
        use(try FakeServer(.reply(200, FakeServer.rest(75))))
        logger.pauses.phrase = 5
        try await logger.record()
        speech.hear("组间就给我七十五秒吧")
        await logger.finish()
        XCTAssertEqual(server.asked.count, 1)
        XCTAssertEqual(entry.restSeconds, 75, "\(logger.phase)")
    }

    private func check() async -> CloudError? {
        do { try await CloudAPI.current()?.check() } catch { return error as? CloudError }
        return nil
    }

    /// 上一次的连接已经断了：GET 系统会自己重来，POST 不会，所以以前测试能通过、说话却没连上
    func testStaleConnectionTriesAgain() async throws {
        let entry = try workout().sortedEntries[0]
        use(try FakeServer(.reply(200, FakeServer.rest(75)), .drop, .reply(200, FakeServer.rest(90))))
        await logger.submit("组间就给我七十五秒吧")
        XCTAssertEqual(entry.restSeconds, 75)
        let count = logger.logCount
        await logger.submit("组间就给我九十秒吧")
        XCTAssertEqual(entry.restSeconds, 90, "\(logger.phase)")
        XCTAssertEqual(logger.logCount, count + 1)
        XCTAssertEqual(server.asked.count, 3)
        XCTAssertNotEqual(server.asked[1].connection, server.asked[2].connection, "换了条新的连接")
        XCTAssertNil(CloudFailure.last, "重试成功就不算没连上")
    }

    /// 答到一半断开：再问一次，只记一次
    func testHalfAnswerIsNotLoggedTwice() async throws {
        let entry = try workout().sortedEntries[0]
        let reply = FakeServer.gpt(#"{"do":"log","exercise":"","to":"","day":"","sets":[{"weight":20,"unit":"kg","perSide":true,"reps":8,"seconds":-1,"meters":-1}],"number":-1,"note":""}"#)
        use(try FakeServer(.half(reply), .reply(200, reply)))
        await logger.submit("每边20做了8个")
        XCTAssertEqual(server.asked.count, 2)
        XCTAssertEqual(entry.sortedSets.map(\.isCompleted), [true, false, false])
        XCTAssertEqual(entry.sortedSets.map(\.reps), [8, 10, 10])
    }

    /// 两次都断：只再试一次，由本机判断，留下具体原因
    func testGivesUpAfterOneRetry() async throws {
        _ = try workout()
        use(try FakeServer(.drop))
        await logger.submit("每边20做了8个")
        XCTAssertEqual(server.asked.count, 2)
        guard case .logged(let note) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(note.warning, "没连上 GPT，这次由本机判断")
        let failure = try XCTUnwrap(CloudFailure.last)
        XCTAssertEqual([failure.reason.rawValue, failure.provider, "\(failure.attempt)", "\(failure.code ?? 0)"], ["offline", "gpt", "2", "-1005"])
        XCTAssertNil(failure.status)
        XCTAssertTrue(failure.detail.contains("网络错误 -1005") && failure.detail.contains("试了 2 次"), failure.detail)
        let kept = String(decoding: try XCTUnwrap(UserDefaults.standard.data(forKey: Pref.voiceFailure)), as: UTF8.self)
        XCTAssertFalse(kept.contains("每边") || kept.contains("relay"), "不记原话和 key")
        // 之后测试通过：原因留着，但不再当成现在的问题
        VoiceProvider.current = .gpt   // 在设置里再点一次 GPT，不算连上了
        XCTAssertEqual(CloudFailure.last?.isOver, false)
        server.then(.reply(200, FakeServer.rest(75)))
        let problem = await check()
        XCTAssertNil(problem)
        var past = failure
        past.isOver = true
        XCTAssertEqual(CloudFailure.last, past)
    }

    /// 测试走的是真正说话的那条路，没余额、key 不对、型号用不了、答不出来都看得出来
    func testCheckFindsRealProblems() async throws {
        use(try FakeServer(.reply(200, FakeServer.rest(75))))
        let ok = await check()
        XCTAssertNil(ok)
        XCTAssertEqual(server.seen.map(\.method), ["POST"])
        XCTAssertEqual(server.seen.map(\.path), ["/gpt/responses"])
        XCTAssertLessThan(CloudAPI.trial.system.count + CloudAPI.trial.user.count, 400, "短，花不到一美分")
        for (move, reason, status) in [
            (FakeServer.Move.reply(401, #"{"error":{"code":"invalid_api_key"}}"#), CloudError.badKey, 401),
            (.reply(429, #"{"error":{"code":"insufficient_quota","message":"You exceeded your current quota, please check your plan and billing details."}}"#), .noCredit, 429),
            (.reply(429, #"{"error":{"code":"rate_limit_exceeded"}}"#), .busy, 429), (.reply(503, "{}"), .busy, 503), (.reply(404, #"{"error":{"code":"model_not_found"}}"#), .noModel, 404),
            (.reply(200, #"{"status":"incomplete","output":[]}"#), .badAnswer, 200), (.reply(200, FakeServer.gpt("不是 JSON")), .badAnswer, 200),
        ] {
            let before = server.asked.count
            server.then(move)
            let got = await check()
            XCTAssertEqual(got, reason)
            XCTAssertEqual(CloudFailure.last?.reason, reason)
            XCTAssertEqual(CloudFailure.last?.status, status)
            XCTAssertEqual(CloudFailure.last?.attempt, 1)
            XCTAssertEqual(server.asked.count, before + 1, "对方回了话就不重试")
        }
    }

    /// 太慢：说太久没回答，不再等第二遍
    func testSlowAnswer() async throws {
        CloudLine.patience = (silence: 0.5, total: 0.7)
        _ = try workout()
        use(try FakeServer(.hang))
        let start = Date()
        await logger.submit("每边20做了8个")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(server.asked.count, 1)
        XCTAssertEqual(CloudFailure.last?.reason, .slow)
        XCTAssertEqual(CloudFailure.last?.code, URLError.timedOut.rawValue)
        // 慢一点但来得及的，照常用
        CloudLine.patience = (silence: 8, total: 10)
        server.then(.slow(0.6, FakeServer.rest(75)))
        let problem = await check()
        XCTAssertNil(problem)
    }

    /// 自己不要了的请求，不是没连上：不提示，也不留原因
    func testCancelledIsNotOffline() async throws {
        use(try FakeServer(.hang))
        let api = try XCTUnwrap(CloudAPI.current())
        let task = Task { () -> Error? in do { try await api.check(); return nil } catch { return error } }
        await waitUntil { !server.asked.isEmpty }
        task.cancel()
        let error = await task.value
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertNil(CloudFailure.last)
        // 说到一半点了取消：回来得再晚也不出声
        _ = try workout()
        server.then(.slow(0.3, FakeServer.rest(75)))
        try await logger.record()
        speech.hear("组间就给我七十五秒吧")
        let asked = server.asked.count
        await waitUntil { server.asked.count > asked }
        logger.cancel()
        try await Task.sleep(for: .seconds(0.6))
        guard case .idle = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertNil(UserDefaults.standard.string(forKey: Pref.voiceProblem))
        XCTAssertNil(CloudFailure.last)
    }

    /// 点话筒时先接通，说完用的是同一条连接；一直接不通就换一条
    func testWarmsUpWhileListening() async throws {
        let entry = try workout().sortedEntries[0]
        use(try FakeServer(.reply(200, FakeServer.rest(75)), .reply(200, FakeServer.rest(90))))
        logger.pauses = (complete: 0.05, phrase: 0.4, partial: 0.4, silence: 2, longest: 5)
        try await logger.record()
        await waitUntil { !server.seen.isEmpty }
        speech.hear("组间就给我七十五秒吧")
        await waitUntil { !isWaiting }
        XCTAssertEqual(server.seen.map(\.method), ["GET", "POST"])
        XCTAssertEqual(server.seen[0].connection, server.seen[1].connection)
        XCTAssertEqual(entry.restSeconds, 75)

        server.stop()
        use(try FakeServer(.reply(200, FakeServer.rest(90)), warm: [.hang]))
        try await logger.record()
        await waitUntil { !server.seen.isEmpty }
        try await Task.sleep(for: .seconds(1.6))
        speech.hear("组间就给我九十秒吧")
        await waitUntil { !isWaiting }
        XCTAssertEqual(entry.restSeconds, 90, "\(logger.phase)")
        XCTAssertNotEqual(server.seen[0].connection, server.asked.first?.connection)
    }

    /// 训练中、没在训练时、新建模板，三条路都照同一个设置走
    func testAllThreeUseTheSameProvider() async throws {
        VoiceProvider.gpt.model = VoiceProvider.gpt.models[1]
        let id = VoiceProvider.gpt.models[1].id
        logger.home = { _ in }
        use(try FakeServer(.reply(200, FakeServer.homeAnswer)))
        await logger.submit("叽里咕噜那个什么训练来一下")
        XCTAssertEqual(server.asked.count, 1, "没在训练时：\(logger.phase)")
        await logger.submit("新建推日模板，深蹲 4 组，叽里咕噜 3 组")
        XCTAssertEqual(server.asked.count, 2, "新建模板：\(logger.phase)")
        logger.dismiss()
        _ = try workout()
        await logger.submit("组间就给我七十五秒吧")
        XCTAssertEqual(server.asked.count, 3, "训练中：\(logger.phase)")
        XCTAssertTrue(server.asked.allSatisfy { $0.path == "/gpt/responses" && $0.body.contains("\"model\":\"\(id)\"") })
    }

    /// 第一次在训练外用，会先问能不能发：不能让人以为没连上
    func testConsentDoesNotSoundOffline() async throws {
        use(try FakeServer(.reply(200, FakeServer.homeAnswer)))
        UserDefaults.standard.removeObject(forKey: Pref.voiceHomeConsent + "gpt")
        logger.home = { _ in }
        await logger.submit("叽里咕噜那个什么训练来一下")
        guard case .question(let question) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertTrue(question.contains("GPT 已经接好了"), question)
        XCTAssertFalse(question.contains("没连上") || question.contains("没听懂，"), question)
        XCTAssertTrue(server.seen.isEmpty, "没同意就什么都不发")
        await logger.allowHome(true)
        XCTAssertEqual(server.asked.count, 1)
    }
}
