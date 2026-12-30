import SwiftData
import XCTest
@testable import GymGang

/// 在手表上开始的训练：手机上出现同一场，断开再连上不丢、不重复，结束后只留一场
@MainActor
final class WatchStartTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var bridge: WatchBridge!
    private let suite = "WatchStartTests"
    private var context: ModelContext { container.mainContext }
    private var flow: FinishFlow { .shared }
    private var real: (MomentOutbox, WorkoutPosts, () -> Bool, () -> Bool, ((Workout) -> Bool)?)!
    private let began = Date().addingTimeInterval(-1200)

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        bridge = WatchBridge()
        real = (flow.outbox, flow.posts, flow.isSignedIn, flow.isInFront, flow.show)
        flow.draft = nil
        flow.outbox = MomentOutbox(file: "test-outbox-\(UUID().uuidString).json")
        flow.outbox.userID = { "me" }
        flow.outbox.api = { nil }
        flow.posts = WorkoutPosts(file: "test-posts-\(UUID().uuidString).json")
        flow.posts.account = { .signedIn(WatchShare.digest("me")) }
        flow.isSignedIn = { true }
        flow.isInFront = { false }
        flow.show = nil
    }
    override func tearDown() async throws {
        flow.draft = nil
        flow.outbox.clear()
        (flow.outbox, flow.posts, flow.isSignedIn, flow.isInFront, flow.show) = real
        VoiceLogger.shared.choose(nil)
        VoiceLogger.shared.unpairedAt = .distantPast
        UserDefaults().removePersistentDomain(forName: suite)
    }

    // MARK: - 手表上的一场

    /// 卧推 1 组热身 3 组正式、侧平举 3 组、平板支撑 1 组
    private func onWatch(done: Int = 0) -> WatchWorkout {
        func entry(_ key: String, _ name: String, _ mode: String, rest: Int, _ sets: [WatchValues]) -> WatchEntry { WatchEntry(key: key, name: name, mode: mode, rest: rest, sets: sets.map { WatchSet(values: $0) }) }
        var w = WatchWorkout(name: "自由训练", startedAt: began, entries: [
            entry("bench_press", "杠铃卧推", "weightReps", rest: 150, [WatchValues(kind: "warmup", weightKg: 30, reps: 10)] + Array(repeating: WatchValues(weightKg: 60, reps: 8), count: 3)),
            entry("lateral_raise", "哑铃侧平举", "weightReps", rest: 60, Array(repeating: WatchValues(weightKg: 8, reps: 15), count: 3)),
            entry("plank", "平板支撑", "duration", rest: 45, [WatchValues(seconds: 60)]),
        ])
        for (i, set) in w.allSets.prefix(done).enumerated() { tick(&w, set.id, at: began.addingTimeInterval(Double(i + 1) * 60)) }
        return w
    }
    private func tick(_ w: inout WatchWorkout, _ id: String, at date: Date = Date()) { _ = w.setDone(true, forSet: id, at: date, now: date) }
    private func all() throws -> [Workout] { try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.source == "watch" || $0.endedAt == nil || $0.name == "自由训练" })) }
    private func phone(_ w: WatchWorkout) throws -> Workout { try XCTUnwrap(all().first { $0.id == w.id }) }
    /// 数值、勾、编号、分组，按顺序写出来
    private func text(_ w: WatchWorkout) -> [String] { w.entries.map { e in "\(e.id) \(e.key) \(e.superset) \(e.rest) " + e.sets.map { "\($0.id):\($0.values.kind) \($0.values.weightKg)x\($0.values.reps)/\($0.values.seconds)\($0.isDone ? "✓\(Int(($0.doneAt ?? .distantPast).timeIntervalSince1970))" : "")" }.joined(separator: " ") } }
    private func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), what)
    }

    // MARK: - 手机收下

    func testShowsUpOnThePhone() throws {
        var w = onWatch(done: 2)
        w.group([w.entries[0].id, w.entries[2].id], as: "pair")
        let start = WatchStart(workout: w, next: w.entries[2].id)
        bridge.begin(start, in: context)
        let workout = try phone(w), live = bridge.mirror.snapshot(of: workout)
        XCTAssertNil(workout.endedAt)
        XCTAssertTrue(context.activeWorkout === workout)
        XCTAssertEqual(workout.source, "app", "结束以前还不知道由谁写进健康")
        XCTAssertTrue(workout.isFree)
        XCTAssertEqual(workout.startedAt, began)
        XCTAssertEqual(text(live), text(w), "编号、次序、热身、做过的时间都一样")
        XCTAssertEqual(live.entries.map(\.ownRest), w.entries.map(\.ownRest), "拆开时还知道各自原来休息多久")
        XCTAssertTrue(start.isCovered(by: live), "手表据此改成跟着手机练")
        XCTAssertEqual(bridge.mirror.next(in: workout), w.entries[2].id, "接下来做的也一样，热身做完了还没轮到")
        // 又发来一遍，还是这一场
        bridge.begin(start, in: context)
        XCTAssertEqual(try all().count, 1)
        XCTAssertEqual(text(bridge.mirror.snapshot(of: workout)), text(w))
    }

    func testEmptyFreeWorkoutThenAddExercise() throws {
        var w = WatchWorkout(name: "自由训练", startedAt: began)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        XCTAssertTrue(workout.sortedEntries.isEmpty)
        let entry = onWatch().entries[1], add = WatchEdit(workoutID: w.id, at: Date(), action: .addEntry(entry))
        for _ in 0..<2 { bridge.apply(add, in: context) }
        w.apply(add)
        w.apply(add)
        XCTAssertEqual(w.entries.count, 1)
        XCTAssertEqual(text(bridge.mirror.snapshot(of: workout)), text(w))
        tick(&w, w.entries[0].sets[0].id)
        bridge.apply(WatchEdit(workoutID: w.id, at: Date(), action: .update(w.entries[0].sets[0], exercise: "lateral_raise")), in: context)
        XCTAssertEqual(text(bridge.mirror.snapshot(of: workout)), text(w), "刚加的动作马上就能记")
    }

    /// 收下以后，两边改什么都对得上
    func testBothSidesKeepUp() throws {
        var w = onWatch(done: 1)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        func send(_ action: WatchEdit.Action) {
            let edit = WatchEdit(workoutID: w.id, at: Date(), action: action)
            w.apply(edit)
            bridge.apply(edit, in: context)
        }
        var set = w.entries[0].sets[1]
        (set.values.weightKg, set.changedAt) = (62.5, Date())
        send(.update(set, exercise: "bench_press"))
        (set.isDone, set.doneAt, set.changedAt) = (true, Date(), Date())
        send(.update(set, exercise: "bench_press"))
        send(.add(WatchSet(values: WatchValues(weightKg: 8, reps: 12)), entry: w.entries[1].id))
        send(.remove(set: w.entries[1].sets[0].id))
        send(.group(.init(id: "s", members: [0, 1].map { .init(entry: w.entries[$0].id, exercise: w.entries[$0].key) }, next: w.entries[1].id)))
        XCTAssertEqual(text(bridge.mirror.snapshot(of: workout)), text(w))
        send(.leave(.init(id: "s", entry: w.entries[0].id, next: w.entries[0].id)))
        XCTAssertEqual(text(bridge.mirror.snapshot(of: workout)), text(w))
        XCTAssertEqual(workout.sortedEntries.map(\.restSeconds), [150, 60, 45])
        send(.choose(entry: w.entries[2].id))
        XCTAssertEqual(bridge.mirror.next(in: workout), w.entries[2].id, "手表上换了动作，手机也换过去")
        // 手机上改的，手表收到的快照里有
        let raise = workout.sortedEntries[1], first = raise.sortedSets[0]
        (first.reps, first.kind) = (20, .warmup)
        WorkoutService.addSet(to: raise, in: context)
        let live = bridge.mirror.snapshot(of: workout)
        XCTAssertEqual(live.entries[1].sets.map(\.values.reps), [20, 15, 12, 12])
        XCTAssertEqual(live.entries[1].sets[0].id, w.entries[1].sets[0].id)
        XCTAssertTrue(live.entries[1].sets[0].values.isWarmup)
    }

    // MARK: - 手表没收到回话，又练了一阵

    func testCatchesUpAfterReconnecting() throws {
        var w = onWatch(done: 1)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        // 断开以后，手机上改了卧推第 2 组，还加了一组侧平举
        let changed = workout.sortedEntries[0].sortedSets[2]
        _ = bridge.mirror.snapshot(of: workout)
        changed.weightKg = 70
        WorkoutService.addSet(to: workout.sortedEntries[1], in: context)
        // 手表上接着做：两组打勾、减一组、加一组、加一个动作、组成超级组
        let gone = w.entries[1].sets[2].id
        tick(&w, w.entries[0].sets[1].id)
        tick(&w, w.entries[1].sets[0].id)
        w.entries[1].sets.removeLast()
        w.entries[0].sets.append(try XCTUnwrap(w.newSet(for: w.entries[0].id)))
        w.entries.append(WatchEntry(key: "squat", name: "深蹲", mode: "weightReps", rest: 180, sets: [WatchSet(values: WatchValues(weightKg: 80, reps: 5))]))
        w.group([w.entries[0].id, w.entries[1].id], as: "s")
        let start = WatchStart(workout: w, removed: [gone], next: w.entries[0].id)
        XCTAssertFalse(start.isCovered(by: bridge.mirror.snapshot(of: workout)), "手机那份还缺，手表要再发一遍")
        for _ in 0..<2 { bridge.begin(start, in: context) }

        XCTAssertEqual(try all().count, 1)
        let live = bridge.mirror.snapshot(of: workout)
        XCTAssertTrue(start.isCovered(by: live))
        XCTAssertEqual(live.entries.map(\.key), ["bench_press", "lateral_raise", "plank", "squat"])
        XCTAssertEqual(live.entries[0].sets.map(\.id), w.entries[0].sets.map(\.id))
        XCTAssertEqual(live.entries[0].sets[2].values.weightKg, 70, "手机上改得更晚的留着")
        XCTAssertEqual(live.entries[1].sets.count, 3, "减掉一组，手机上自己加的一组还在")
        XCTAssertNil(live.set(gone))
        XCTAssertEqual(live.doneSets.map(\.id), w.doneSets.map(\.id))
        XCTAssertEqual(live.supersets, ["s"])
        XCTAssertEqual(live.entries.map(\.ownRest), [150, 60, nil, nil])
    }

    func testCoveredOnlyWhenNothingIsMissing() {
        let w = onWatch(done: 2)
        XCTAssertTrue(WatchStart(workout: w).isCovered(by: w))
        var other = w
        other.id = UUID()
        XCTAssertFalse(WatchStart(workout: w).isCovered(by: other))
        other = w
        other.entries[0].sets.removeLast()
        XCTAssertFalse(WatchStart(workout: w).isCovered(by: other), "少一组")
        other = w
        other.entries[0].sets[3].values.weightKg = 99
        XCTAssertFalse(WatchStart(workout: w).isCovered(by: other), "数不一样，又看不出谁新")
        other.entries[0].sets[3].changedAt = Date()
        XCTAssertTrue(WatchStart(workout: w).isCovered(by: other), "手机上刚改的")
        other = w
        for i in 0...1 { other.entries[i].superset = "s" }
        XCTAssertFalse(WatchStart(workout: w).isCovered(by: other), "手机上还轮着做")
        XCTAssertFalse(WatchStart(workout: w, removed: [w.entries[0].sets[0].id]).isCovered(by: w), "减掉的还在")
        // 计划里的超级组，另一个动作手表上没有：手机上不算超级组，也算收全了
        var alone = w
        alone.entries[1].superset = "s"
        XCTAssertTrue(WatchStart(workout: alone).isCovered(by: w))
        alone.entries[2].superset = "s"
        XCTAssertFalse(WatchStart(workout: alone).isCovered(by: w))
    }

    // MARK: - 手机上有另一场

    func testDoesNotReplaceAnUnfinishedWorkout() throws {
        let old = WorkoutService.start(with: try XCTUnwrap(context.exercisesByKey()["squat"]), in: context)
        old.sortedEntries[0].sortedSets[0].isCompleted = true
        let w = onWatch(done: 1)
        bridge.begin(WatchStart(workout: w), in: context)
        XCTAssertEqual(try all().map(\.id), [old.id], "不能悄悄另开一场")
        // 手机上那场还没结束，什么都不变；结束了就收下，不用等手表再发
        bridge.takeWaiting(in: context)
        XCTAssertEqual(try all().count, 1)
        WorkoutService.finish(old, in: context)
        bridge.takeWaiting(in: context)
        XCTAssertEqual(context.activeWorkout?.id, w.id)
        XCTAssertEqual(try all().count, 2)
        bridge.takeWaiting(in: context)
        XCTAssertEqual(try all().count, 2)
    }

    /// 等着的那场在手表上放弃了或者练完了，就不再收
    func testWaitingWorkoutIsGone() throws {
        let old = WorkoutService.start(with: try XCTUnwrap(context.exercisesByKey()["squat"]), in: context)
        old.sortedEntries[0].sortedSets[0].isCompleted = true
        var w = onWatch(done: 1)
        bridge.begin(WatchStart(workout: w), in: context)
        bridge.apply(WatchEdit(workoutID: w.id, at: Date(), action: .discard), in: context)
        w.id = UUID()
        bridge.begin(WatchStart(workout: w), in: context)
        w.endedAt = Date()
        bridge.receive(w.pruned, in: context)
        WorkoutService.finish(old, in: context)
        bridge.takeWaiting(in: context)
        XCTAssertNil(context.activeWorkout)
        XCTAssertEqual(try all().filter { $0.id == w.id }.count, 1)
    }

    /// 上一场停在总结页，没写要发的话：和在手机上开始下一场一样，只保存。写了的不动它
    func testPreviousWorkoutStillOnTheSummary() throws {
        let old = WorkoutService.start(with: try XCTUnwrap(context.exercisesByKey()["squat"]), in: context)
        old.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(old, at: Date())
        flow.draft?.text = "今天状态不错"
        let w = onWatch(done: 1)
        bridge.begin(WatchStart(workout: w), in: context)
        XCTAssertEqual(try all().count, 1)
        flow.draft?.text = ""
        // 正看着总结页，还没选要不要分享：等他选完
        flow.isInFront = { true }
        bridge.begin(WatchStart(workout: w), in: context)
        bridge.takeWaiting(in: context)
        XCTAssertTrue(flow.isFinishing(old), "不能把正看着的总结页关掉")
        XCTAssertEqual(try all().count, 1)
        flow.isInFront = { false }
        bridge.begin(WatchStart(workout: w), in: context)
        XCTAssertNotNil(old.endedAt)
        XCTAssertTrue(flow.outbox.items.isEmpty, "没点分享就不发")
        XCTAssertEqual(context.activeWorkout?.id, w.id)
    }

    // MARK: - 结束

    /// 手机收下过，后来一直没连上，在手表上练完了：还是那一场，补上后面做的
    func testFinishedOnTheWatchWhileApart() async throws {
        var w = onWatch(done: 2)
        bridge.begin(WatchStart(workout: w), in: context)
        for set in w.allSets where !set.isDone { tick(&w, set.id, at: Date()) }
        w.entries[1].sets.removeLast()
        (w.endedAt, w.healthKitID, w.calories, w.heartRate) = (Date(), w.id.uuidString, 210, 121)
        w.share = WatchShare(scope: "public", account: WatchShare.digest("me"))
        for _ in 0..<2 { bridge.receive(w.pruned, in: context) }
        let workout = try phone(w)
        try await wait("没有结束") { workout.endedAt != nil && self.flow.outbox.items.count == 1 }
        XCTAssertEqual(try all().count, 1)
        XCTAssertNil(context.activeWorkout)
        XCTAssertEqual(Set(workout.completedSets.compactMap(\.completedAt).map { Int($0.timeIntervalSince1970) }), Set(w.doneSets.compactMap(\.doneAt).map { Int($0.timeIntervalSince1970) }))
        XCTAssertEqual(workout.completedSets.count, w.doneSets.count)
        XCTAssertEqual([workout.source, workout.healthKitID], ["watch", w.id.uuidString], "手表写进健康了，手机不再写")
        XCTAssertEqual([workout.calories, workout.averageHeartRate], [210, 121])
        // 晚到的「开始」不会再开一场
        bridge.begin(WatchStart(workout: w), in: context)
        XCTAssertEqual(try all().count, 1)
        XCTAssertEqual(flow.outbox.items.count, 1, "只发一次")
    }

    /// 手机上先结束了，手表没连上、还在练：后面做的补进同一场
    func testFinishedOnThePhoneWhileApart() async throws {
        var w = onWatch(done: 2)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        WorkoutService.finish(workout, in: context)
        XCTAssertEqual(workout.completedSets.count, 2)
        bridge.begin(WatchStart(workout: w), in: context)
        XCTAssertNil(context.activeWorkout, "结束了的不会又变成没练完")
        tick(&w, w.entries[1].sets[0].id)
        w.endedAt = Date()
        bridge.receive(w.pruned, in: context)
        XCTAssertEqual(try all().count, 1)
        XCTAssertEqual(workout.completedSets.count, 3)
        XCTAssertEqual(workout.sortedEntries.map { $0.exercise?.refKey }, ["bench_press", "lateral_raise"])
    }

    /// 一直连着，在手表上点结束
    func testFinishedOnTheWatch() async throws {
        let w = onWatch(done: 3)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w), finish = WatchEdit(workoutID: w.id, at: Date(), action: .finish(.init(endedAt: Date(), calories: 100, heartRate: 120, healthKitID: w.id.uuidString)))
        bridge.apply(finish, in: context)
        bridge.apply(finish, in: context)
        try await wait("没有结束") { workout.endedAt != nil }
        XCTAssertEqual(workout.completedSets.count, 3)
        XCTAssertEqual(workout.source, "watch")
        XCTAssertEqual(try all().count, 1)
    }

    func testDiscardedOnTheWatch() throws {
        let w = onWatch()
        bridge.begin(WatchStart(workout: w), in: context)
        bridge.apply(WatchEdit(workoutID: w.id, at: Date(), action: .discard), in: context)
        XCTAssertTrue(try all().isEmpty)
        XCTAssertNil(flow.discarding)
        // 已经结束的不会被晚到的放弃删掉
        let done = onWatch(done: 1)
        bridge.begin(WatchStart(workout: done), in: context)
        WorkoutService.finish(try phone(done), in: context)
        bridge.apply(WatchEdit(workoutID: done.id, at: Date(), action: .discard), in: context)
        XCTAssertEqual(try all().count, 1)
    }

    /// 从模板开始的，练完照样能问要不要更新模板
    func testStartedFromATemplate() throws {
        let routine = RoutineService.create(name: "推日", items: ["bench_press", "lateral_raise"].map { PlannedExercise($0, sets: Array(repeating: PlannedSet(reps: 8), count: 3), rest: 90) }, in: context)
        let library = WatchLibraryBuilder.make(in: context), plan = try XCTUnwrap(library.routines.first { $0.id == routine.id })
        var w = WatchWorkout(plan: plan, library: library, at: began)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        XCTAssertEqual(workout.routineID, routine.id)
        XCTAssertFalse(workout.isFree)
        w.entries[0].sets.append(try XCTUnwrap(w.newSet(for: w.entries[0].id)))
        for set in w.allSets { tick(&w, set.id) }
        bridge.begin(WatchStart(workout: w), in: context)
        let facts = try XCTUnwrap(TemplateFacts(workout, at: Date(), in: context))
        XCTAssertEqual(facts.entries.map(\.began?.work), [3, 3])
        XCTAssertEqual(facts.entries.map(\.ended.work), [4, 3])
    }

    // MARK: - 休息

    func testRestFollowsTheWatch() throws {
        let mirror = LiveWorkoutMirror(defaults: defaults), timer = RestTimer(defaults: defaults)
        var w = onWatch(done: 1)
        // 传过来时正在休息
        let rest = WatchRest(start: Date().addingTimeInterval(-10), end: Date().addingTimeInterval(80))
        let workout = try mirror.start(WatchStart(workout: w, next: w.entries[0].id, rest: rest), in: context, timer: timer)
        XCTAssertEqual(timer.current?.start, rest.start)
        XCTAssertEqual(timer.current?.end, rest.end)
        XCTAssertEqual(timer.current?.isOnWatch, true, "到点由手表提醒")
        XCTAssertEqual(timer.title, workout.sortedEntries[0].title)
        func send(_ action: WatchEdit.Action, at date: Date = Date()) { mirror.apply(WatchEdit(workoutID: w.id, at: date, action: action), to: workout, in: context, timer: timer) }
        send(.rest(WatchRest(start: rest.start, end: rest.end.addingTimeInterval(15))))
        XCTAssertEqual(timer.current?.end, rest.end.addingTimeInterval(15))
        send(.rest(nil))
        XCTAssertNil(timer.current)
        // 做完一组：从做完的那一刻算起，两边的倒计时才对得上
        let doneAt = Date().addingTimeInterval(-2)
        tick(&w, w.entries[0].sets[1].id, at: doneAt)
        send(.update(w.entries[0].sets[1], exercise: "bench_press"), at: doneAt)
        XCTAssertEqual(timer.current?.start, doneAt)
        XCTAssertEqual(timer.current?.end, doneAt.addingTimeInterval(150))
        XCTAssertEqual(timer.current?.isOnWatch, true)
        // 晚到的「跳过」说的是上一次休息
        send(.rest(nil), at: doneAt.addingTimeInterval(-30))
        XCTAssertNotNil(timer.current)
        // 休息的时候换了动作，锁屏上写的也换
        send(.choose(entry: w.entries[1].id))
        XCTAssertEqual(timer.title, workout.sortedEntries[1].title)
        timer.stop()
    }

    // MARK: - 新旧版本

    func testOldVersions() throws {
        // 旧版手机不说 canStart，手表就照旧自己记着
        let old = try JSONDecoder().decode(WatchLive.self, from: Data(#"{"sentAt":0,"applied":[],"canGroup":true}"#.utf8))
        XCTAssertNil(old.canStart)
        XCTAssertNil(old.rest)
        // 收发一遍都不变
        let w = onWatch(done: 1), start = WatchStart(workout: w, removed: ["x"], next: "y", rest: WatchRest(start: began, end: Date()))
        XCTAssertEqual(WatchWire.unpack(WatchStart.self, from: WatchWire.pack(start)), start)
        let actions: [WatchEdit.Action] = [.addEntry(w.entries[0]), .choose(entry: "a"), .rest(nil), .rest(WatchRest(start: began, end: Date())), .discard]
        let edits = actions.map { WatchEdit(workoutID: w.id, at: Date(), action: $0) }
        XCTAssertEqual(WatchWire.unpack([WatchEdit].self, from: WatchWire.pack(edits)), edits)
        XCTAssertEqual(edits.map(\.isEnding), [false, false, false, false, true])
    }

    /// 旧版手表练完整个送过来，和以前一样
    func testOldWatchStillSendsFinishedWorkouts() throws {
        var w = onWatch(done: 3)
        w.endedAt = Date()
        bridge.receive(w.pruned, in: context)
        XCTAssertEqual(try all().count, 1)
        XCTAssertEqual(try phone(w).completedSets.count, 3)
        XCTAssertEqual(try phone(w).source, "watch")
    }

    // MARK: - 只更新了手机，手表还没跟上

    /// 这时系统说手表没装 App，什么都推不过去，手表只听得到答复
    private func ask(_ key: String? = nil, _ value: Data? = nil, version: Int = WatchWire.version) async -> [String: Any] {
        var message: [String: Any] = [WatchWire.Key.version: version]
        if let key { message[key] = value }
        return await withCheckedContinuation { done in bridge.answer(message) { done.resume(returning: $0) } }
    }
    private func live(_ reply: [String: Any]) throws -> WatchLive { try XCTUnwrap(WatchWire.unpack(WatchLive.self, from: reply[WatchWire.Key.live])) }

    /// 手表上开始、做一组、手机上改、在手表上结束，每次答复都是手机上最新的样子
    func testAnswersCarryEverythingWhenThePhoneCannotPush() async throws {
        bridge.container = container
        XCTAssertFalse(bridge.isWatchReady)
        let w = onWatch(done: 1)
        var reply = await ask(WatchWire.Key.started, WatchWire.pack(WatchStart(workout: w)))
        XCTAssertEqual(text(try XCTUnwrap(live(reply).workout)), text(w))
        XCTAssertEqual(try live(reply).canStart, true)
        XCTAssertEqual(try live(reply).mustAsk, true)
        XCTAssertNotNil(WatchWire.unpack(WatchLibrary.self, from: reply[WatchWire.Key.library]), "资料也一起带上")
        // 手机上打了勾、改了重量，手表来问就知道
        let workout = try phone(w), set = workout.sortedEntries[0].sortedSets[1]
        (set.weightKg, set.isCompleted, set.completedAt) = (65, true, Date())
        reply = await ask()
        let seen = try XCTUnwrap(live(reply).workout?.set(w.entries[0].sets[1].id))
        XCTAssertEqual([seen.isDone ? 1 : 0, seen.values.weightKg], [1, 65])
        // 没有变化时答复也不变，手表不用重画
        let before = try live(reply).sentAt
        reply = await ask()
        XCTAssertEqual(try live(reply).sentAt, before)
        // 点了结束：等手机收完尾再答，不然手表上又会冒出这一场
        let finish = WatchEdit(workoutID: w.id, at: Date(), action: .finish(.init(endedAt: Date(), calories: 90, heartRate: 110)))
        reply = await ask(WatchWire.Key.edits, WatchWire.pack([finish]))
        XCTAssertNil(try live(reply).workout)
        XCTAssertTrue(try live(reply).applied.contains(finish.id))
        XCTAssertNotNil(workout.endedAt)
        XCTAssertEqual(try all().count, 1)
    }

    /// 旧版手表练完整个送来：答复里有回执，手表才会清掉自己那份。再送一次也不会多出一场
    func testReceiptsArriveWhenThePhoneCannotPush() async throws {
        bridge.container = container
        var w = onWatch(done: 3)
        w.endedAt = Date()
        for _ in 0..<2 {
            let reply = await ask(WatchWire.Key.workout, WatchWire.pack(w.pruned))
            XCTAssertEqual((reply[WatchWire.Key.received] as? [String])?.contains(w.id.uuidString), true)
            XCTAssertNil(try live(reply).workout)
        }
        XCTAssertEqual(try all().count, 1)
        // 看不懂的消息不确认
        let reply = await ask(WatchWire.Key.workout, WatchWire.pack(w.pruned), version: WatchWire.version + 1)
        XCTAssertTrue(reply.isEmpty)
    }

    // MARK: - 放弃了还能找回

    /// 手表上放弃的，手机上那份也留 7 天；找回来和当时一样，只有一场
    func testDiscardedWorkoutsCanBeRestored() async throws {
        let file = "test-trash-\(UUID().uuidString).json", old = flow.trash
        defer { flow.trash = old; AccountFiles.delete(file) }
        flow.trash = DiscardedWorkouts(file: file)
        // 一组都没做的不留
        let empty = onWatch()
        bridge.begin(WatchStart(workout: empty), in: context)
        bridge.apply(WatchEdit(workoutID: empty.id, at: Date(), action: .discard), in: context)
        XCTAssertTrue(flow.trash.items().isEmpty)

        let w = onWatch(done: 3)
        bridge.begin(WatchStart(workout: w), in: context)
        let workout = try phone(w)
        (workout.note, workout.feeling) = ("肩有点紧", 4)
        bridge.apply(WatchEdit(workoutID: w.id, at: Date(), action: .discard), in: context)
        XCTAssertTrue(try all().isEmpty)
        // 退出再打开也还在，过了 7 天就没有了
        flow.trash = DiscardedWorkouts(file: file)
        let item = try XCTUnwrap(flow.trash.items().first)
        XCTAssertEqual(flow.trash.items().count, 1)
        XCTAssertEqual(flow.trash.items(at: Date().addingTimeInterval(6.9 * 86400)).count, 1)
        XCTAssertTrue(flow.trash.items(at: Date().addingTimeInterval(7.1 * 86400)).isEmpty)

        XCTAssertTrue(flow.trash.restore(item, in: context))
        let back = try phone(w)
        XCTAssertEqual(text(bridge.mirror.snapshot(of: back)).map { $0.split(separator: " ").dropFirst().map { $0.split(separator: ":").last.map(String.init) ?? "" } }, text(w.pruned).map { $0.split(separator: " ").dropFirst().map { $0.split(separator: ":").last.map(String.init) ?? "" } })
        XCTAssertEqual([back.startedAt, back.endedAt], [w.startedAt, w.lastDoneAt])
        XCTAssertEqual(back.note, "肩有点紧")
        XCTAssertEqual(back.feeling, 4)
        XCTAssertEqual(back.source, "app")
        XCTAssertTrue(flow.trash.items().isEmpty)
        XCTAssertTrue(DiscardedWorkouts(file: file).items().isEmpty, "文件里也没有了")
    }

    /// 手表上放弃又找回来：练完的那份先到，晚到的「放弃」不会删掉它；手机上留的那份也不用了
    func testRestoredOnTheWatch() async throws {
        let file = "test-trash-\(UUID().uuidString).json", old = flow.trash
        defer { flow.trash = old; AccountFiles.delete(file) }
        flow.trash = DiscardedWorkouts(file: file)
        var w = onWatch(done: 2)
        let discard = WatchEdit(workoutID: w.id, at: Date(), action: .discard)
        bridge.begin(WatchStart(workout: w), in: context)
        bridge.apply(discard, in: context)
        XCTAssertEqual(flow.trash.items().count, 1)
        w.endedAt = w.lastDoneAt
        bridge.receive(w.pruned, in: context)
        bridge.apply(discard, in: context)
        XCTAssertEqual(try all().count, 1)
        XCTAssertEqual(try phone(w).completedSets.count, 2)
        XCTAssertTrue(flow.trash.items().isEmpty)
        // 手机上那场还没收完尾，晚到的「放弃」也不算
        var next = onWatch(done: 2)
        bridge.begin(WatchStart(workout: next), in: context)
        next.endedAt = next.lastDoneAt
        bridge.receive(next.pruned, in: context)
        bridge.apply(WatchEdit(workoutID: next.id, at: Date(), action: .discard), in: context)
        let kept = try phone(next)
        try await wait("没有结束") { kept.endedAt != nil }
        XCTAssertEqual(try all().count, 2)
    }
}
