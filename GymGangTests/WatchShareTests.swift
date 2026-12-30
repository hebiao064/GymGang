import SwiftData
import XCTest
@testable import GymGang

/// 手表上的「结束并分享」：只有点了才发，同一次训练只发一次
@MainActor
final class WatchShareTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var flow: FinishFlow { .shared }
    private var posts: WorkoutPosts { flow.posts }
    private var outbox: MomentOutbox { flow.outbox }
    private var real: (MomentOutbox, WorkoutPosts, () -> Bool, () -> Bool, ((Workout) -> Bool)?)!
    private let start = Date().addingTimeInterval(-3000), me = WatchShare(scope: "public", account: WatchShare.digest("me"))

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
        real = (flow.outbox, flow.posts, flow.isSignedIn, flow.isInFront, flow.show)
        flow.draft = nil
        flow.outbox = MomentOutbox(file: "test-outbox-\(UUID().uuidString).json")
        flow.outbox.userID = { "me" }
        flow.outbox.api = { nil }
        flow.posts = WorkoutPosts(file: "test-posts-\(UUID().uuidString).json")
        signIn("me")
        flow.isInFront = { false }
        flow.show = nil
    }
    override func tearDown() async throws {
        flow.draft = nil
        flow.outbox.clear()
        (flow.outbox, flow.posts, flow.isSignedIn, flow.isInFront, flow.show) = real
    }

    /// 空的是没登录
    private func signIn(_ user: String?) {
        flow.posts.account = { user.map { .signedIn(WatchShare.digest($0)) } ?? .signedOut }
        flow.isSignedIn = { user != nil }
    }

    /// 只用手表练的一次：两组做了，一组没做
    private func record(_ share: WatchShare?) -> WatchWorkout {
        var record = WatchWorkout(name: "推日", startedAt: start)
        record.endedAt = start.addingTimeInterval(2400)
        let sets = (0..<3).map { WatchSet(id: "\($0)", values: WatchValues(weightKg: 60, reps: 8), isDone: $0 < 2, doneAt: $0 < 2 ? start.addingTimeInterval(60) : nil) }
        record.entries = [WatchEntry(key: "bench_press", name: "杠铃卧推", mode: "weightReps", rest: 90, note: "肩膀有点紧", sets: sets)]
        (record.bodyWeightKg, record.heartRate, record.calories, record.note, record.share) = (71.3, 137, 288, "膝盖疼，少做一组", share)
        return record
    }
    /// 手机上正在练、手表跟着练的一次
    private func phoneWorkout(done: Int = 2) throws -> Workout {
        let workout = Workout(name: "推日", startedAt: start)
        context.insert(workout)
        let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["bench_press"]), to: workout, sets: 3, in: context)
        for (i, set) in entry.sortedSets.enumerated() { (set.weightKg, set.reps, set.isCompleted) = (60, 8, i < done) }
        try context.save()
        return workout
    }
    private func finishEdit(_ workout: Workout, _ share: WatchShare?) -> WatchEdit {
        WatchEdit(workoutID: workout.id, at: Date(), action: .finish(.init(endedAt: start.addingTimeInterval(2400), calories: 288, heartRate: 137, share: share)))
    }
    private func settle() async { for _ in 0..<20 { await Task.yield(); try? await Task.sleep(for: .milliseconds(5)) } }

    // MARK: 点了才发

    func testFinishOnWatchNeverPosts() async throws {
        let bridge = WatchBridge()
        bridge.receive(record(nil), in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 1)
        let workout = try phoneWorkout()
        bridge.apply(finishEdit(workout, nil), in: context)
        await settle()
        XCTAssertNotNil(workout.endedAt)
        XCTAssertEqual(outbox.items, [])
        XCTAssertEqual(posts.waiting, [])
        // 之后登录、重启、回到前台都不会补发
        posts.send(in: context)
        XCTAssertEqual(outbox.items, [])
    }

    func testShareFromAWatchOnlyWorkoutPostsOnce() throws {
        for scope in [MomentScope.everyone, .friends] {
            var record = record(WatchShare(scope: scope.rawValue, account: me.account))
            record.id = UUID()
            let before = outbox.items.count, bridge = WatchBridge()
            for _ in 0..<3 { bridge.receive(record, in: context) }
            // 手机没来得及确认就退出了，手表再发一遍
            WatchBridge().receive(record, in: context)
            XCTAssertEqual(outbox.items.count, before + 1)
            let item = try XCTUnwrap(outbox.items.last)
            XCTAssertEqual(item.scope, scope, "发到手表上写的那里")
            XCTAssertEqual(item.at, record.endedAt, "时间按结束的时间")
            XCTAssertEqual(item.card?.sets, 2)
            XCTAssertTrue(posts.hasPosted(record.id))
        }
    }

    func testShareWhileFollowingThePhonePostsOnce() async throws {
        let bridge = WatchBridge(), workout = try phoneWorkout(), edit = finishEdit(workout, me)
        for _ in 0..<3 { bridge.apply(edit, in: context) }
        await settle()
        bridge.apply(finishEdit(workout, me), in: context)
        await settle()
        XCTAssertNotNil(workout.endedAt)
        XCTAssertEqual(outbox.items.map(\.id), [workout.id])
        XCTAssertEqual(outbox.items.first?.at, workout.endedAt)
        XCTAssertNil(flow.draft, "已经选过了，手机上不用再问")
    }

    // MARK: 手机先处理了

    func testPhoneDecisionWins() async throws {
        for ending in [FinishFlow.Ending.save, .share] {
            let workout = try phoneWorkout(), before = outbox.items.count
            flow.begin(workout, at: Date())
            flow.complete(workout, in: context, ending)
            let sent = outbox.items.count
            XCTAssertEqual(sent, before + (ending == .share ? 1 : 0))
            WatchBridge().apply(finishEdit(workout, me), in: context)
            await settle()
            posts.send(in: context)
            XCTAssertEqual(outbox.items.count, sent, "手机上已经选过，晚到的不算")
            XCTAssertEqual(posts.waiting, [])
        }
    }

    /// 总结页开着、什么都没点：照手表上点的发。写了一半的留给手机
    func testOpenSummaryFollowsTheWatchUnlessWriting() async throws {
        for text in ["", "写了一半"] {
            let workout = try phoneWorkout(), before = outbox.items.count
            flow.begin(workout, at: Date())
            flow.draft?.text = text
            WatchBridge().apply(finishEdit(workout, WatchShare(scope: "friends", account: me.account)), in: context)
            await settle()
            if text.isEmpty {
                XCTAssertNil(flow.draft)
                XCTAssertNotNil(workout.endedAt)
                XCTAssertEqual(outbox.items.last?.scope, .friends)
                XCTAssertEqual(outbox.items.count, before + 1)
            } else {
                XCTAssertEqual(flow.draft?.text, text)
                XCTAssertEqual(outbox.items.count, before)
                flow.draft = nil
            }
            XCTAssertEqual(posts.waiting, [])
        }
    }

    /// 锁屏上结束的，总结页正开着：手表上点了分享就照发，不留着重复的一页
    func testShareAfterFinishingElsewhere() async throws {
        let workout = try phoneWorkout()
        WorkoutService.finish(workout, in: context, at: start.addingTimeInterval(2400))
        flow.finishedElsewhere(workout)
        XCTAssertTrue(flow.isFinishing(workout))
        WatchBridge().apply(finishEdit(workout, me), in: context)
        XCTAssertNil(flow.draft)
        XCTAssertEqual(outbox.items.map(\.id), [workout.id])
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.count, 1)
    }

    /// 手机上一组都没记到，训练还开着：这次分享作废，以后也不会自己发出去
    func testShareWithNothingDoneIsDropped() async throws {
        let workout = try phoneWorkout(done: 0)
        WatchBridge().apply(finishEdit(workout, me), in: context)
        await settle()
        XCTAssertNil(workout.endedAt)
        XCTAssertEqual(posts.waiting, [])
    }

    // MARK: 账号

    func testSignedOutOrSwitchedAccountDoesNotPost() async throws {
        for user in [nil, "someone else"] as [String?] {
            signIn(user)
            WatchBridge().receive(record(me), in: context)
            let workout = try phoneWorkout()
            WatchBridge().apply(finishEdit(workout, me), in: context)
            await settle()
            XCTAssertNotNil(workout.endedAt, "训练照存")
            XCTAssertEqual(outbox.items, [])
            // 换回来也不补发
            signIn("me")
            posts.send(in: context)
            XCTAssertEqual(outbox.items, [])
        }
    }

    /// 被手表在后台唤醒，还不知道登录没有：先记着，重启后读出来再发
    func testWaitsUntilTheAccountIsKnown() throws {
        let file = "test-posts-\(UUID().uuidString).json", record = record(me)
        flow.posts = WorkoutPosts(file: file)
        flow.posts.account = { .unknown }
        WatchBridge().receive(record, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 1, "训练先存好")
        XCTAssertEqual(outbox.items, [])
        flow.posts = WorkoutPosts(file: file)
        XCTAssertTrue(flow.posts.isWaiting(record.id))
        signIn("me")
        for _ in 0..<2 { flow.posts.send(in: context) }
        XCTAssertEqual(outbox.items.map(\.id), [record.id])
        XCTAssertTrue(WorkoutPosts(file: file).isSettled(record.id))
        XCTAssertFalse(WorkoutPosts(file: file).isWaiting(record.id))
        AccountFiles.delete(file)
    }

    func testDeletedWorkoutIsNotPosted() throws {
        posts.account = { .unknown }
        let record = record(me)
        WatchBridge().receive(record, in: context)
        try context.delete(model: Workout.self)
        try context.save()
        signIn("me")
        posts.send(in: context)
        XCTAssertEqual(outbox.items, [])
        XCTAssertEqual(posts.waiting, [])
    }

    // MARK: 内容

    /// 和手机上点「结束并分享」发的一样，不带备注、体重、心率
    func testCardMatchesThePhoneAndLeaksNothing() async throws {
        WatchBridge().receive(record(me), in: context)
        let item = try XCTUnwrap(outbox.items.first), text = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        for secret in ["膝盖", "肩膀"] { XCTAssertFalse(text.contains(secret), secret) }
        // 只看整个的数：时间和编号里碰巧会有一样的几位
        for secret in ["71.3", "137", "288"] { XCTAssertNil(text.range(of: "[:\\[,]\(secret)[,}\\]]", options: .regularExpression), secret) }
        XCTAssertEqual(item.text, "")

        let workout = try phoneWorkout()
        workout.note = "膝盖疼"
        flow.begin(workout, at: start.addingTimeInterval(2400))
        flow.complete(workout, in: context, .share)
        XCTAssertEqual(outbox.items.last?.card, item.card)
    }

    // MARK: 消息

    /// 没有这几个字段的旧消息照样读得出来，读出来就是不分享
    func testOldMessagesMeanNoShare() throws {
        func stripped<T: Codable>(_ value: T) throws -> T {
            let text = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
            XCTAssertFalse(text.contains("\"share\""), "空的不写进去，旧版也认得")
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        }
        XCTAssertNil(try stripped(WatchLibrary()).share)
        XCTAssertNil(try stripped(record(nil)).share)
        XCTAssertEqual(try stripped(WatchEdit(workoutID: UUID(), at: start, action: .finish(.init(endedAt: start)))).isFinish, true)
        let kept = WatchWire.unpack(WatchWorkout.self, from: WatchWire.pack(record(me)))
        XCTAssertEqual(kept?.pruned.share, me)
    }

    /// 换账号时手表分得出，但看不到是谁
    func testAccountIsOnlyADigest() {
        XCTAssertNotEqual(WatchShare.digest("a"), WatchShare.digest("b"))
        XCTAssertFalse(WatchShare.digest("me@example.com").contains("me"))
        XCTAssertEqual(WatchShare.digest("me").count, 16)
    }

    // MARK: 从训练记录里补发

    func testComposingFromHistoryRemembersIt() throws {
        let workout = try phoneWorkout()
        workout.endedAt = start.addingTimeInterval(2400)
        XCTAssertFalse(posts.hasPosted(workout.id))
        let compose = MomentCompose(workout)
        XCTAssertEqual(compose.card, MomentCard(workout, until: Date()))
        XCTAssertEqual(compose.workoutID, workout.id)
        XCTAssertNotEqual(compose.id, workout.id, "删掉过的编号服务器不再收，补发用新的")
        XCTAssertEqual(outbox.items, [], "打开了还没点发表")
        posts.posted(workout.id)
        XCTAssertTrue(posts.hasPosted(workout.id))
        signIn("someone else")
        XCTAssertFalse(posts.hasPosted(workout.id), "别的账号没发过")
    }
}
