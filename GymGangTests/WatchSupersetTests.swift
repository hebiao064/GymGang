import SwiftData
import XCTest
@testable import GymGang

/// 在手表上换动作以后「轮着做」：什么时候问、轮到谁、和手机怎么对上
@MainActor
final class WatchSupersetTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private let suite = "WatchSupersetTests"
    private var context: ModelContext { container.mainContext }
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws {
        VoiceLogger.shared.choose(nil)
        VoiceLogger.shared.unpairedAt = .distantPast
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func entry(_ id: String, sets: Int, warmups: Int = 0, rest: Int = 60, superset: String = "") -> WatchEntry {
        let kinds = Array(repeating: "warmup", count: warmups) + Array(repeating: "normal", count: sets)
        return WatchEntry(id: id, key: id, name: id, mode: "weightReps", rest: rest, superset: superset,
                          sets: kinds.enumerated().map { WatchSet(id: "\(id)\($0 + 1)", values: WatchValues(kind: $1, weightKg: 50, reps: 10)) })
    }
    private func workout(_ entries: [WatchEntry], done: [String] = []) -> WatchWorkout {
        var w = WatchWorkout(name: "x", startedAt: now, entries: entries)
        for (i, id) in done.enumerated() { _ = w.setDone(true, forSet: id, at: now.addingTimeInterval(Double(i + 1) * 60)) }
        return w
    }

    // MARK: - 什么时候问

    func testAsksOnlyRightAfterSwitching() {
        let three = [entry("a", sets: 4), entry("b", sets: 3), entry("c", sets: 1)]
        func asks(_ done: [String], _ change: (inout WatchWorkout) -> Void = { _ in }) -> String? {
            var w = workout(three, done: done)
            change(&w)
            return w.partner(declinedAt: .distantPast).map { "\($0.last.id)-\($0.partner.id)" }
        }
        XCTAssertNil(asks([]))
        XCTAssertNil(asks(["a1", "a2"]), "一直做同一个")
        XCTAssertEqual(asks(["a1", "a2", "b1"]), "b-a")
        XCTAssertNil(asks(["a1", "b1", "b2"]), "没理它，继续做新的")
        XCTAssertEqual(asks(["a1", "b1", "b2", "a2"]), "a-b", "又换回来，再问一次")
        XCTAssertNil(asks(["a1", "c1"]), "刚做的已经做完了")
        XCTAssertNil(asks(["c1", "a1"]), "换过来之前的已经做完了")
        XCTAssertNil(asks(["a1", "b1"]) { $0.entries[0].isSkipped = true }, "自己点了跳过的")
        XCTAssertNil(asks(["a1", "b1"]) { $0.group(["a", "c"], as: "s") }, "已经在轮的")
        XCTAssertEqual(asks(["a1", "b1"]) { $0.entries[0].superset = "s" }, "b-a", "计划里只剩一个动作的不算一组")
    }

    /// 0.9.15 起就是这样：手表上换动作做完一组，手机的休息页也会问
    func testPhoneAsksWhenTheSetsWereDoneOnTheWatch() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 3, "lateral_raise": 3])
        let timer = RestTimer(defaults: defaults)
        XCTAssertNil(TrainingFlow.partner(in: phone))
        try finish(0, 0, of: phone, on: mirror, at: Date().addingTimeInterval(-1), timer: timer)
        XCTAssertNil(TrainingFlow.partner(in: phone))
        try finish(1, 0, of: phone, on: mirror, at: Date(), timer: timer)
        XCTAssertEqual(TrainingFlow.partner(in: phone)?.exercise?.refKey, "bench_press")
        XCTAssertNotNil(timer.current, "手机正停在休息页")
        XCTAssertEqual(mirror.snapshot(of: phone).partner(declinedAt: .distantPast)?.partner.key, "bench_press", "两边问的是同一个")
        timer.stop()
    }

    // MARK: - 轮到谁、什么时候休息

    /// 一个做了两组、一个才做一组时组成的：照样一个一组，不会连着做同一个来追平
    func testAlternatesWhenPairedMidway() {
        var w = workout([entry("a", sets: 4, rest: 150), entry("x", sets: 1), entry("b", sets: 4, rest: 60)], done: ["a1", "a2", "b1"])
        w.group(["a", "b"], as: "s")
        XCTAssertEqual(w.entries.map(\.id), ["a", "b", "x"], "排到一起")
        XCTAssertEqual(w.supersets, ["s"])
        XCTAssertEqual(w.entries.map(\.rest), [150, 150, 60])
        var order: [String] = [], current = w.lastDoneEntry, time = 600.0
        while let target = w.next(after: current), let set = target.set, order.count < 20 {
            _ = w.setDone(true, forSet: set, at: now.addingTimeInterval(time))
            order.append(set + (w.restSeconds(afterSet: set) == nil ? "" : " 休息"))
            (current, time) = (target.entry, time + 60)
        }
        XCTAssertEqual(order, ["a3", "b2 休息", "a4", "b3 休息", "b4 休息", "x1"])
    }

    func testThirdJoinsAndUngroup() {
        var w = workout([entry("a", sets: 3), entry("b", sets: 3), entry("c", sets: 3, rest: 90), entry("d", sets: 3)], done: ["a1", "b1"])
        w.group(["a", "b"], as: "one")
        w.group(["a", "b", "d"], as: "two")
        XCTAssertEqual(w.entries.map(\.id), ["a", "b", "d", "c"])
        XCTAssertEqual(w.supersets, ["two"])
        // 从三个里拿走两个，剩下的一个不再算一组
        w.group(["b", "c"], as: "three")
        w.group(["b", "d"], as: "four")
        XCTAssertEqual(w.entries.filter { !$0.superset.isEmpty }.map(\.id), ["b", "d"])
        w.group(["b"], as: "five")
        XCTAssertEqual(w.supersets, ["four"], "不足两个时什么都不变")
        w.leave("d")
        XCTAssertTrue(w.entries.allSatisfy(\.superset.isEmpty), "两个的整组拆开")
        w.leave("d")
        XCTAssertEqual(w.entries.map(\.rest), [60, 60, 60, 90], "休息都回到各自原来的")
        XCTAssertTrue(w.entries.allSatisfy { $0.ownRest == nil })
    }

    /// 有的模板只在一组里最后一个动作上写休息：拿走的正好是它，剩下的也还有休息
    func testLeavingTheOneThatHoldsTheRest() {
        var w = workout([entry("a", sets: 3, rest: 0), entry("b", sets: 3, rest: 0), entry("c", sets: 3, rest: 90)])
        for i in w.entries.indices { w.entries[i].superset = "s" }
        w.leave("c")
        XCTAssertEqual(w.entries.map(\.rest), [90, 90, 90])
        XCTAssertEqual(w.supersets, ["s"])
    }

    /// 三个轮着做的只移出一个，剩下两个挨在一起照旧轮；正在填的数字和做过的组都不动
    func testLeavingOneOfThree() {
        var w = workout([entry("a", sets: 3, rest: 120), entry("b", sets: 3), entry("c", sets: 3, rest: 180)], done: ["a1", "b1", "c1"])
        w.group(["a", "b"], as: "one")
        w.group(["a", "b", "c"], as: "two")
        XCTAssertEqual(w.entries.map(\.rest), [180, 180, 180])
        w.entries[1].sets[1].values.weightKg = 33
        w.leave("b")
        XCTAssertEqual(w.entries.map(\.id), ["a", "c", "b"], "剩下的挨在一起")
        XCTAssertEqual(w.supersets, ["two"])
        XCTAssertEqual(w.entries.map(\.rest), [180, 180, 60], "移出来的回到自己原来的休息")
        XCTAssertEqual(w.set("b2")?.values.weightKg, 33)
        XCTAssertEqual(w.doneSets.count, 3)
        XCTAssertEqual(w.next(after: "c")?.entry, "a")
        w.leave("a")
        XCTAssertEqual(w.entries.map(\.rest), [120, 180, 60])
        // 计划里就是超级组的没有记过；没写休息的用动作自己的
        var plan = workout([entry("a", sets: 2, rest: 0, superset: "p"), entry("b", sets: 2, rest: 90, superset: "p")])
        plan.leave("a") { $0 == "a" ? 150 : 1 }
        XCTAssertEqual(plan.entries.map(\.rest), [150, 90])
    }

    /// 刚说了不轮着做，这次休息就不再问；再换一次动作才问
    func testDoesNotAskAgainInTheSameRest() {
        var w = workout([entry("a", sets: 4), entry("b", sets: 4)], done: ["a1", "b1"])
        let declined = now.addingTimeInterval(130)
        XCTAssertNotNil(w.partner(declinedAt: now))
        XCTAssertNil(w.partner(declinedAt: declined))
        _ = w.setDone(true, forSet: "a2", at: now.addingTimeInterval(200))
        XCTAssertEqual(w.partner(declinedAt: declined)?.partner.id, "b")
    }

    /// 热身不占一轮：先把热身轮完，再从最后做完的正式组往后轮
    func testWarmupsComeFirstWithoutBreakingTheRound() {
        var w = workout([entry("a", sets: 3, warmups: 1, superset: "s"), entry("b", sets: 3, warmups: 2, superset: "s")])
        var order: [String] = [], current: String?
        while let target = w.next(after: current), let set = target.set, order.count < 20 {
            _ = w.setDone(true, forSet: set, at: now.addingTimeInterval(Double(order.count)))
            order.append(set)
            current = target.entry
        }
        XCTAssertEqual(order, ["a1", "b1", "b2", "a2", "b3", "a3", "b4", "a4", "b5"])
    }

    // MARK: - 和手机对上

    private func phoneWorkout(_ sets: KeyValuePairs<String, Int>) throws -> (Workout, LiveWorkoutMirror) {
        let keys = context.exercisesByKey(), workout = WorkoutService.start(routine: nil, in: context)
        for (key, count) in sets { WorkoutService.add(try XCTUnwrap(keys[key]), to: workout, sets: count, in: context) }
        for set in workout.sortedEntries.flatMap(\.sortedSets) { set.reps = 10 }
        try context.save()
        return (workout, LiveWorkoutMirror(defaults: defaults))
    }
    /// 在手表上做完一组，送到手机
    private func finish(_ entry: Int, _ set: Int, of workout: Workout, on mirror: LiveWorkoutMirror, at date: Date, timer: RestTimer? = nil) throws {
        let item = mirror.snapshot(of: workout).entries[entry]
        var new = item.sets[set]
        (new.isDone, new.doneAt, new.changedAt) = (true, date, date)
        mirror.apply(WatchEdit(workoutID: workout.id, at: date, action: .update(new, exercise: item.key)), to: workout, in: context, timer: timer)
    }
    private func pairing(_ w: WatchWorkout, _ ids: [Int], as id: String, next: Int?, at date: Date = Date()) -> WatchEdit {
        WatchEdit(workoutID: w.id, at: date, action: .group(.init(id: id, members: ids.map { .init(entry: w.entries[$0].id, exercise: w.entries[$0].key) }, next: next.map { w.entries[$0].id })))
    }

    func testPairedOnTheWatchShowsOnThePhone() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 3, "plank": 1, "lateral_raise": 3])
        let timer = RestTimer(defaults: defaults)
        for (entry, rest) in zip(phone.sortedEntries, [150, 45, 60]) { entry.restSeconds = rest }
        try finish(0, 0, of: phone, on: mirror, at: Date().addingTimeInterval(-1), timer: timer)
        try finish(2, 0, of: phone, on: mirror, at: Date(), timer: timer)
        var watch = mirror.snapshot(of: phone)
        let rests = [0, 2, 1].map { phone.sortedEntries[$0].restSeconds }
        XCTAssertEqual(Set(rests).count, 3, "三个动作休息不一样，才看得出还原")
        let edit = pairing(watch, [0, 2], as: "from-watch", next: 0)
        watch.apply(edit)
        mirror.apply(edit, to: phone, in: context, timer: timer)
        XCTAssertEqual(phone.sortedEntries.map(\.supersetID), ["from-watch", "from-watch", ""])
        XCTAssertEqual(mirror.snapshot(of: phone), watch, "手机回传的和手表上的一样，手表不会跳")
        XCTAssertEqual(mirror.next(in: phone), watch.entries[0].id)
        XCTAssertEqual(watch.next(after: watch.lastDoneEntry)?.entry, watch.entries[0].id)
        XCTAssertNotNil(timer.current, "这一轮刚做完，接着休息")
        XCTAssertEqual(timer.title, phone.sortedEntries[0].title, "锁屏上写的接下来也跟着换")
        XCTAssertNil(TrainingFlow.partner(in: phone), "组成以后不再问")

        // 重复送到也还是一组
        mirror.apply(edit, to: phone, in: context, timer: timer)
        XCTAssertEqual(mirror.snapshot(of: phone), watch)

        let undo = WatchEdit(workoutID: phone.id, at: Date(), action: .leave(.init(id: "from-watch", entry: watch.entries[0].id, next: watch.entries[1].id)))
        watch.apply(undo)
        mirror.apply(undo, to: phone, in: context, timer: timer)
        XCTAssertTrue(phone.sortedEntries.allSatisfy(\.supersetID.isEmpty))
        XCTAssertEqual(mirror.snapshot(of: phone), watch)
        XCTAssertEqual(mirror.next(in: phone), watch.entries[1].id, "拆开以后接着做刚换过来的")
        XCTAssertNil(TrainingFlow.partner(in: phone), "手表上刚说了不轮着做，手机这次休息也不再问")
        XCTAssertEqual(phone.sortedEntries.map(\.restSeconds), rests, "休息回到各自原来的")
        // 晚到的拆开，不会拆掉后来新组的
        WorkoutService.group(Array(phone.sortedEntries.prefix(2)), in: phone, as: "newer")
        mirror.apply(undo, to: phone, in: context, timer: timer)
        XCTAssertEqual(phone.sortedEntries.map(\.supersetID), ["newer", "newer", ""])
        timer.stop()
    }

    func testPairedOnThePhoneShowsOnTheWatch() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 3, "lateral_raise": 3])
        try finish(0, 0, of: phone, on: mirror, at: Date().addingTimeInterval(-61))
        try finish(1, 0, of: phone, on: mirror, at: Date().addingTimeInterval(-1))
        WorkoutService.group(phone.sortedEntries, in: phone)
        let watch = mirror.snapshot(of: phone)
        XCTAssertEqual(watch.supersets.count, 1)
        XCTAssertNil(watch.partner(declinedAt: .distantPast))
        XCTAssertEqual(mirror.next(in: phone), watch.entries[0].id)
        WorkoutService.ungroup(phone.sortedEntries[0].supersetID, in: phone)
        XCTAssertTrue(mirror.snapshot(of: phone).supersets.isEmpty)
    }

    /// 断开时在手表上组成、做了两组、又拆开重组：连上后手机和手表一致，一个不多一个不少
    func testOfflineEditsCatchUp() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 4, "lateral_raise": 4, "plank": 2])
        let start = Date().addingTimeInterval(-900)
        try finish(0, 0, of: phone, on: mirror, at: start)
        let stale = mirror.snapshot(of: phone)
        var watch = stale, edits: [WatchEdit] = []
        func send(_ action: WatchEdit.Action, _ seconds: Double) {
            let edit = WatchEdit(workoutID: phone.id, at: start.addingTimeInterval(seconds), action: action)
            watch.apply(edit)
            edits.append(edit)
        }
        func done(_ entry: Int, _ set: Int, _ seconds: Double) {
            var new = watch.entries[entry].sets[set]
            (new.isDone, new.doneAt, new.changedAt) = (true, start.addingTimeInterval(seconds), start.addingTimeInterval(seconds))
            send(.update(new, exercise: watch.entries[entry].key), seconds)
        }
        func pair(_ id: String, _ seconds: Double) { send(pairing(watch, [0, 1], as: id, next: 0).action, seconds) }
        done(1, 0, 60)
        pair("first", 70)
        done(0, 1, 130)
        send(.leave(.init(id: "first", entry: watch.entries[1].id)), 140)
        pair("second", 150)
        done(1, 1, 200)

        // 连上之前手机先推来一次旧状态：重放以后组还在
        var rebased = stale
        for edit in edits { rebased.apply(edit) }
        XCTAssertEqual(rebased, watch)

        let focus = mirror.next(in: phone)
        XCTAssertNotNil(focus)
        for edit in edits + edits where mirror.markApplied(edit.id) { mirror.apply(edit, to: phone, in: context) }
        XCTAssertEqual(mirror.snapshot(of: phone), watch)
        XCTAssertEqual(phone.sortedEntries.map(\.supersetID), ["second", "second", ""])
        XCTAssertEqual(phone.completedSets.count, 4)
        XCTAssertEqual(mirror.next(in: phone), watch.next(after: watch.lastDoneEntry)?.entry, "晚到的不会把手机带到别的动作")
        XCTAssertTrue(edits.allSatisfy { mirror.applied.contains($0.id) }, "都确认了，手表才会清掉")
    }

    /// 断开时手机上动了同样的动作：不会出现半个组
    func testGroupingWhatThePhoneRemoved() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 3, "lateral_raise": 3, "plank": 2])
        let watch = mirror.snapshot(of: phone), all = phone.sortedEntries
        WorkoutService.group([all[0], all[2]], in: phone)
        mirror.apply(pairing(watch, [0, 1], as: "w", next: 0), to: phone, in: context)
        XCTAssertEqual(all.map(\.supersetID), ["w", "w", ""], "以后到的为准，落单的不再算一组")
        WorkoutService.ungroup("w", in: phone)
        WorkoutService.remove(all[1], from: phone, in: context)
        mirror.apply(pairing(watch, [0, 1], as: "w2", next: 0), to: phone, in: context)
        XCTAssertEqual(phone.sortedEntries.map(\.supersetID), ["", ""])
    }

    /// 手机上先结束了，手表断开时做的那组和组成的超级组都要补回去
    func testLateGroupAfterPhoneFinished() throws {
        let (phone, mirror) = try phoneWorkout(["bench_press": 3, "lateral_raise": 3])
        try finish(0, 0, of: phone, on: mirror, at: Date().addingTimeInterval(-300))
        let watch = mirror.snapshot(of: phone)
        WorkoutService.finish(phone, in: context)
        XCTAssertEqual(phone.sortedEntries.count, 1)
        var late = watch.entries[1].sets[0]
        (late.isDone, late.doneAt, late.changedAt) = (true, Date(), Date())
        mirror.apply(WatchEdit(workoutID: phone.id, at: Date(), action: .update(late, exercise: watch.entries[1].key)), to: phone, in: context)
        mirror.apply(pairing(watch, [0, 1], as: "w", next: 0), to: phone, in: context)
        XCTAssertEqual(phone.sortedEntries.map(\.supersetID), ["w", "w"])
        XCTAssertEqual(phone.completedSets.count, 2)
    }

    // MARK: - 新旧版本

    /// 0.9.15 及以前两边认识的样子，照当时的代码写
    private enum Old {
        struct Live: Codable { var sentAt: Date; var workout: WatchWorkout?; var applied: [UUID] = [] }
        enum Action: Codable { case update(WatchSet, exercise: String), add(WatchSet, entry: String), remove(set: String), finish(WatchEdit.Finish) }
        struct Edit: Codable { var id: UUID; var workoutID: UUID; var at: Date; var action: Action }
    }

    func testOldAndNewVersionsTogether() throws {
        let w = workout([entry("a", sets: 2), entry("b", sets: 2)], done: ["a1", "b1"])
        // 新手机 → 旧手表：多出来的两项它不看，别的照读
        let new = WatchLive(sentAt: now, workout: w, applied: [UUID()], canGroup: true, next: "a")
        let read = try XCTUnwrap(WatchWire.unpack(Old.Live.self, from: WatchWire.pack(new)))
        XCTAssertEqual(read.workout, w)
        XCTAssertEqual(read.applied, new.applied)
        // 旧手机 → 新手表：没说认识，手表就不问
        let old = try XCTUnwrap(WatchWire.unpack(WatchLive.self, from: WatchWire.pack(Old.Live(sentAt: now, workout: w))))
        XCTAssertNil(old.canGroup)
        XCTAssertNil(old.next)
        XCTAssertEqual(old.workout, w)
        // 平常的修改，旧手机照样读得懂；带上组超级组的，整批都读不了，所以才要先看 canGroup
        var set = w.entries[0].sets[1]
        set.isDone = true
        let plain = WatchEdit(workoutID: w.id, at: now, action: .update(set, exercise: "a"))
        XCTAssertEqual(WatchWire.unpack([Old.Edit].self, from: WatchWire.pack([plain]))?.count, 1)
        XCTAssertNil(WatchWire.unpack([Old.Edit].self, from: WatchWire.pack([plain, pairing(w, [0, 1], as: "s", next: 0)])))
        let both = [plain, pairing(w, [0, 1], as: "s", next: 0)]
        XCTAssertEqual(WatchWire.unpack([WatchEdit].self, from: WatchWire.pack(both)), both)
        XCTAssertEqual(WatchWire.version, 1, "含义没变，不用升")
    }

    // MARK: - 只用手表练

    func testWatchOnlyWorkoutKeepsTheSuperset() throws {
        var w = workout([entry("bench_press", sets: 3), entry("plank", sets: 1), entry("lateral_raise", sets: 3), entry("face_pull", sets: 2)],
                        done: ["bench_press1", "lateral_raise1"])
        w.group(["bench_press", "lateral_raise"], as: "s")
        _ = w.setDone(true, forSet: "bench_press2", at: now.addingTimeInterval(300))
        w.endedAt = now.addingTimeInterval(400)
        // 手表先存成文件再送，中间过一遍编码
        let sent = try XCTUnwrap(WatchWire.unpack(WatchWorkout.self, from: WatchWire.pack(w.pruned)))
        let saved = try XCTUnwrap(WatchImport.save(sent, in: context))
        XCTAssertEqual(saved.sortedEntries.compactMap { $0.exercise?.refKey }, ["bench_press", "lateral_raise"])
        XCTAssertEqual(SupersetRule.valid(saved.sortedEntries.map(\.supersetID)), ["s"], "历史里按它连在一起")
        XCTAssertEqual(MomentCard(saved, until: now.addingTimeInterval(400)).exercises?.map(\.superset), [1, 1], "朋友圈里也是同一组")

        // 只有一个做过的，不留下半个组
        var half = workout([entry("bench_press", sets: 3), entry("lateral_raise", sets: 3)], done: ["bench_press1"])
        half.group(["bench_press", "lateral_raise"], as: "s")
        let alone = try XCTUnwrap(WatchImport.save(half.pruned, in: context))
        XCTAssertEqual(alone.sortedEntries.map(\.supersetID), [""])
    }
}
