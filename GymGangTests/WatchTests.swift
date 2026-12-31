import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class WatchTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private let suite = "WatchTests"
    private var context: ModelContext { container.mainContext }
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    private func entry(_ id: String, sets: Int, warmups: Int = 0, rest: Int = 60, superset: String = "", mode: WatchMode = .weightReps, weight: Double = 50) -> WatchEntry {
        let kinds = Array(repeating: "warmup", count: warmups) + Array(repeating: "normal", count: sets)
        return WatchEntry(id: id, key: id, name: id, mode: mode.rawValue, rest: rest, superset: superset,
                          sets: kinds.enumerated().map { WatchSet(id: "\(id)\($0 + 1)", values: WatchValues(kind: $1, weightKg: weight, reps: 10)) })
    }

    /// 一路做到底，返回每组的 id
    private func playThrough(_ workout: WatchWorkout) -> [String] {
        var w = workout, order: [String] = [], current: String?
        while let target = w.next(after: current), let set = target.set, order.count < 50 {
            order.append(set)
            _ = w.setDone(true, forSet: set, at: now.addingTimeInterval(Double(order.count)))
            current = target.entry
        }
        return order
    }

    // MARK: - 训练顺序和休息

    func testPlainOrderAndRest() {
        var w = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 2, rest: 90), entry("b", sets: 1)])
        XCTAssertEqual(playThrough(w), ["a1", "a2", "b1"])
        _ = w.setDone(true, forSet: "a1", at: now)
        XCTAssertEqual(w.restSeconds(afterSet: "a1"), 90)
        _ = w.setDone(true, forSet: "a2", at: now)
        _ = w.setDone(true, forSet: "b1", at: now)
        XCTAssertNil(w.restSeconds(afterSet: "b1"), "全部做完后不再休息")
        XCTAssertNil(w.next(after: "b"))
    }

    /// 手表上的自由训练：力量动作 5 组，不够的照上次最后一组；模板里加的和有氧不变
    func testFreeWorkoutAddsFiveSets() {
        func exercise(_ mode: WatchMode, _ reps: [Int]) -> WatchExercise {
            var e = WatchExercise(key: "x", name: "x", mode: mode.rawValue, muscle: "", rest: 60)
            e.last = reps.map { WatchValues(weightKg: 60, reps: $0) }
            return e
        }
        func added(_ workout: WatchWorkout, _ exercise: WatchExercise) -> [Int] {
            var w = workout
            let id = w.add(exercise)
            return w.entry(id)?.sets.map(\.values.reps) ?? []
        }
        let free = WatchWorkout(name: trKey("自由训练"), startedAt: now), routine = WatchWorkout(name: "推日", startedAt: now)
        XCTAssertEqual(added(free, exercise(.weightReps, [])), [10, 10, 10, 10, 10])
        XCTAssertEqual(added(free, exercise(.weightReps, [8, 7, 6])), [8, 7, 6, 6, 6])
        XCTAssertEqual(added(routine, exercise(.weightReps, [8, 7, 6])), [8, 7, 6])
        XCTAssertEqual(added(free, exercise(.cardio, [])).count, 1)
        XCTAssertEqual(added(free, exercise(.duration, [])).count, 3)
    }

    func testSupersetAlternatesAndRestsAfterRound() {
        var w = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 3, warmups: 1, rest: 60, superset: "s"), entry("b", sets: 2, rest: 120, superset: "s"), entry("c", sets: 1)])
        XCTAssertEqual(playThrough(w), ["a1", "a2", "b1", "a3", "b2", "a4", "c1"])
        XCTAssertEqual(w.supersets, ["s"])
        _ = w.setDone(true, forSet: "a1", at: now)
        XCTAssertEqual(w.restSeconds(afterSet: "a1"), 120, "热身组不等别的动作的正式组")
        _ = w.setDone(true, forSet: "a2", at: now)
        XCTAssertNil(w.restSeconds(afterSet: "a2"))
        _ = w.setDone(true, forSet: "b1", at: now)
        XCTAssertEqual(w.restSeconds(afterSet: "b1"), 120)
    }

    func testSkippedEntriesAreJumpedOverAndMissedOnesComeBack() {
        var w = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 1), entry("b", sets: 1), entry("c", sets: 1)])
        w.entries[1].isSkipped = true
        XCTAssertEqual(playThrough(w), ["a1", "c1"])
        XCTAssertEqual(w.next(after: "c")?.set, "c1")
        _ = w.setDone(true, forSet: "c1", at: now)
        XCTAssertEqual(w.next(after: "c")?.set, "a1", "从中间开始练，最后回头补前面的")
        _ = w.setDone(true, forSet: "a1", at: now)
        XCTAssertNil(w.next(after: "a"))
        XCTAssertFalse(w.hasPending)
    }

    func testChangingWeightCarriesToFollowingEqualSets() {
        var w = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 4, warmups: 1)])
        w.entries[0].sets[4].values.weightKg = 70
        var v = w.entries[0].sets[1].values
        v.weightKg = 55
        let changed = w.setValues(v, forSet: "a2", at: now)
        XCTAssertEqual(changed.map(\.id), ["a2", "a3", "a4"])
        XCTAssertEqual(w.entries[0].sets.map(\.values.weightKg), [50, 55, 55, 55, 70])
        v.reps = 5
        XCTAssertEqual(w.setValues(v, forSet: "a2", at: now).map(\.id), ["a2"], "次数只改当前组")
        XCTAssertTrue(w.setValues(v, forSet: "a2", at: now).isEmpty)

        // 改已经做完的组：勾还在，不影响后面的
        _ = w.setDone(true, forSet: "a2", at: now)
        XCTAssertEqual(w.lastDone?.id, "a2")
        v.weightKg = 60
        XCTAssertEqual(w.setValues(v, forSet: "a2", at: now).map(\.id), ["a2"])
        XCTAssertEqual(w.set("a2")?.isDone, true)
        XCTAssertEqual(w.entries[0].sets.map(\.values.weightKg), [50, 60, 55, 55, 70])
    }

    func testVolumeAndPrune() {
        var w = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 1, warmups: 1), entry("b", sets: 2, mode: .bodyweight, weight: 10), entry("c", sets: 1, mode: .assisted, weight: 30), entry("d", sets: 1)])
        w.bodyWeightKg = 70
        for id in ["a1", "a2", "b1", "c1"] { _ = w.setDone(true, forSet: id, at: now) }
        XCTAssertEqual(w.volumeKg, 500 + 800 + 400)
        XCTAssertEqual(w.pruned.entries.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(w.pruned.entries.map(\.sets.count), [2, 1, 1])
    }

    // MARK: - 冲突

    func testNewerChangeWinsPerSet() {
        let base = WatchWorkout(name: "x", startedAt: now, entries: [entry("a", sets: 2)])
        var phone = base
        _ = phone.setDone(true, forSet: "a1", at: now.addingTimeInterval(20), now: now.addingTimeInterval(20))
        var older = base.entries[0].sets[0]
        older.values.reps = 3
        older.isDone = true
        older.doneAt = now.addingTimeInterval(10)
        phone.apply(WatchEdit(workoutID: base.id, at: now, action: .update(older, exercise: "a")))
        XCTAssertEqual(phone.set("a1")?.values.reps, 10)
        older.doneAt = now.addingTimeInterval(30)
        phone.apply(WatchEdit(workoutID: base.id, at: now, action: .update(older, exercise: "a")))
        XCTAssertEqual(phone.set("a1")?.values.reps, 3)
        XCTAssertFalse(phone.set("a2")?.isDone ?? true)
        phone.apply(WatchEdit(workoutID: UUID(), at: now, action: .remove(set: "a1")))
        XCTAssertNotNil(phone.set("a1"), "别的训练的修改不生效")
    }

    func testMirrorAppliesWatchEditsToDatabase() throws {
        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"])
        let workout = WorkoutService.start(routine: nil, in: context)
        let entry = WorkoutService.add(bench, to: workout, sets: 2, in: context)
        let mirror = LiveWorkoutMirror(defaults: defaults)
        let shot = mirror.snapshot(of: workout)
        XCTAssertTrue(shot.isFromPhone)
        XCTAssertEqual(Set(shot.allSets.map(\.id)).count, 2)
        XCTAssertEqual(mirror.snapshot(of: workout), shot, "没有改动时快照不变")
        XCTAssertEqual(LiveWorkoutMirror(defaults: defaults).snapshot(of: workout).allSets.map(\.id), shot.allSets.map(\.id), "重启后标识不变")

        // 手表打勾
        var set = shot.entries[0].sets[0]
        set.values.weightKg = 80
        set.isDone = true
        set.doneAt = Date()
        let edit = WatchEdit(workoutID: workout.id, at: Date(), action: .update(set, exercise: "bench_press"))
        XCTAssertTrue(mirror.markApplied(edit.id))
        XCTAssertFalse(mirror.markApplied(edit.id))
        mirror.apply(edit, to: workout, in: context)
        XCTAssertEqual(entry.sortedSets[0].weightKg, 80)
        XCTAssertTrue(entry.sortedSets[0].isCompleted)

        // 手机之后改过，手表更早的修改不能盖掉它
        entry.sortedSets[0].reps = 6
        var stale = set
        stale.values.reps = 12
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(stale, exercise: "bench_press")), to: workout, in: context)
        XCTAssertEqual(entry.sortedSets[0].reps, 6)

        // 在手表上改做完的组：数值跟着变，勾和做完的时间不动
        var fixed = try XCTUnwrap(mirror.snapshot(of: workout).set(set.id))
        fixed.values.reps = 9
        fixed.changedAt = Date().addingTimeInterval(1)
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(fixed, exercise: "bench_press")), to: workout, in: context)
        XCTAssertEqual(entry.sortedSets[0].reps, 9)
        XCTAssertTrue(entry.sortedSets[0].isCompleted)
        XCTAssertEqual(entry.sortedSets[0].completedAt, set.doneAt)

        // 加组后手机快照沿用手表给的 id，再删掉
        let added = WatchSet(id: "from-watch", values: WatchValues(weightKg: 60, reps: 12))
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .add(added, entry: shot.entries[0].id)), to: workout, in: context)
        XCTAssertEqual(mirror.snapshot(of: workout).allSets.map(\.id).last, "from-watch")
        XCTAssertEqual(entry.sortedSets.last?.reps, 12)
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .remove(set: "from-watch")), to: workout, in: context)
        XCTAssertEqual(entry.sortedSets.count, 2)
    }

    func testLateOfflineCheckIsRestoredAfterPhoneFinished() throws {
        let key = "bench_press"
        let workout = WorkoutService.start(routine: nil, in: context)
        let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key]), to: workout, sets: 2, in: context)
        let mirror = LiveWorkoutMirror(defaults: defaults)
        var late = mirror.snapshot(of: workout).entries[0].sets[1]
        entry.sortedSets[0].isCompleted = true
        WorkoutService.finish(workout, in: context)
        XCTAssertEqual(workout.completedSets.count, 1)
        late.isDone = true
        late.doneAt = Date()
        late.values.reps = 9
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(late, exercise: key)), to: workout, in: context)
        XCTAssertEqual(workout.completedSets.count, 2)
        XCTAssertEqual(workout.sortedEntries.first?.sortedSets.last?.reps, 9)

        // 手表上又改回未完成、改次数、重新打勾：只更新补回的那一组，不会再多出一组
        var undone = late
        undone.isDone = false
        undone.doneAt = nil
        undone.changedAt = Date()
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(undone, exercise: key)), to: workout, in: context)
        XCTAssertEqual(workout.completedSets.count, 2, "已结束的训练不把成绩改回未完成")
        late.values.reps = 11
        late.doneAt = Date()
        late.changedAt = Date()
        mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(late, exercise: key)), to: workout, in: context)
        XCTAssertEqual(workout.completedSets.count, 2)
        XCTAssertEqual(workout.sortedEntries.first?.sortedSets.last?.reps, 11)
    }

    /// 手表离线时打了勾，手机还没收到就把动作换掉了。打勾先到、换完练着时到、结束后才到，都不能丢
    func testLateCheckSurvivesReplacingTheExercise() throws {
        for arrival in ["换之前", "换之后", "结束后"] {
            let mirror = WatchBridge.shared.mirror, byKey = context.exercisesByKey(), key = "bench_press"
            let bench = try XCTUnwrap(byKey[key]), row = try XCTUnwrap(byKey["barbell_row"])
            let workout = WorkoutService.start(routine: nil, in: context)
            let entry = WorkoutService.add(bench, to: workout, sets: 3, in: context)
            // 手表上的那份：第一组打勾，第二组只改了次数
            var watch = mirror.snapshot(of: workout)
            let ids = watch.allSets.map(\.id)
            _ = watch.setDone(true, forSet: ids[0], at: Date())
            let done = try XCTUnwrap(watch.set(ids[0]))
            var open = try XCTUnwrap(watch.set(ids[1]))
            (open.values.reps, open.changedAt) = (7, Date())
            let edits = [done, open].map { WatchEdit(workoutID: workout.id, at: Date(), action: .update($0, exercise: key)) }
            func deliver() { for edit in edits where mirror.markApplied(edit.id) { mirror.apply(edit, to: workout, in: context) } }

            if arrival == "换之前" { deliver() }
            let new = WorkoutService.replace(entry, with: row, in: workout, context: context)
            try context.save()
            if arrival == "换之后" {
                deliver()
                XCTAssertEqual(mirror.snapshot(of: workout).set(ids[0])?.isDone, true, "手表上也要还在")
                XCTAssertEqual(workout.sortedEntries.map { $0.exercise?.refKey }, [key, "barbell_row"], "补回来的排在换成的动作前面")
                XCTAssertEqual(workout.sortedEntries[0].sortedSets.map(\.isCompleted), [true], "没打勾的不补")
            }
            try XCTUnwrap(new.sortedSets.first).isCompleted = true
            WorkoutService.finish(workout, in: context)
            if arrival == "结束后" { deliver() }
            // 再送一次，还有换了编号重发的，都只算一次
            deliver()
            mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(done, exercise: key)), to: workout, in: context)
            try context.save()

            let saved = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Workout>()).first { $0.id == workout.id })
            let sets = Dictionary(uniqueKeysWithValues: saved.sortedEntries.map { ($0.exercise?.refKey ?? "", $0.sortedSets.map(\.isCompleted)) })
            XCTAssertEqual(sets, [key: [true], "barbell_row": [true]], arrival)
        }
    }

    /// 换动作后补回来的一组，手表上又取消了打勾：和没打过勾一样，不留下。自己删掉的组和动作不会被晚到的打勾带回来
    func testDeletedSetsStayDeleted() throws {
        let mirror = WatchBridge.shared.mirror, byKey = context.exercisesByKey(), key = "bench_press"
        let bench = try XCTUnwrap(byKey[key]), squat = try XCTUnwrap(byKey["squat"])
        let workout = WorkoutService.start(routine: nil, in: context)
        let entry = WorkoutService.add(bench, to: workout, sets: 3, in: context), other = WorkoutService.add(squat, to: workout, sets: 2, in: context)
        var watch = mirror.snapshot(of: workout)
        let ids = watch.allSets.map(\.id)
        for id in ids { _ = watch.setDone(true, forSet: id, at: Date()) }
        func deliver(_ id: String) throws { mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(try XCTUnwrap(watch.set(id)), exercise: key)), to: workout, in: context) }

        WorkoutService.remove(entry.sortedSets[2], from: entry, in: context)
        WorkoutService.remove(other, from: workout, in: context)
        try context.save()
        try deliver(ids[2])
        try deliver(ids[3])
        XCTAssertEqual(workout.sortedEntries.map { $0.sortedSets.map(\.isCompleted) }, [[false, false]])

        WorkoutService.replace(entry, with: try XCTUnwrap(byKey["barbell_row"]), in: workout, context: context)
        try context.save()
        try deliver(ids[2])
        XCTAssertEqual(workout.completedSets.count, 0)
        try deliver(ids[0])
        XCTAssertEqual(workout.completedSets.count, 1)
        _ = watch.setDone(false, forSet: ids[0], at: Date())
        try deliver(ids[0])
        XCTAssertEqual(workout.sortedEntries.map { $0.exercise?.refKey }, ["barbell_row"])
    }

    func testRemembersAppliedEditsOfAWholeOfflineWorkout() {
        let mirror = LiveWorkoutMirror(defaults: defaults)
        let ids = (0..<150).map { _ in UUID() }
        ids.forEach { _ = mirror.markApplied($0) }
        XCTAssertEqual(mirror.applied, ids, "漏掉的修改手表会一直当作没送达")
        XCTAssertEqual(LiveWorkoutMirror(defaults: defaults).applied, ids)
    }

    // MARK: - 收发

    func testImportWritesOnceAndMarksPlanDone() throws {
        let program = Program(name: "计划", startDate: now, weeks: 1)
        context.insert(program)
        let day = ProgramDay(order: 0, week: 1, title: "推", date: now, items: [])
        context.insert(day)
        day.program = program

        var record = WatchWorkout(name: "推", startedAt: now, entries: [entry("bench_press", sets: 2, superset: "s"), entry("squat", sets: 1, superset: "s"), entry("不存在", sets: 1)])
        record.endedAt = now.addingTimeInterval(1800)
        record.dayID = day.id
        record.heartRate = 121.6
        record.healthKitID = record.id.uuidString
        for id in ["bench_press1", "不存在1"] { _ = record.setDone(true, forSet: id, at: now) }
        let data = try XCTUnwrap(WatchWire.pack(record))
        let received = try XCTUnwrap(WatchWire.unpack(WatchWorkout.self, from: data))
        XCTAssertEqual(received, record)

        let workout = try XCTUnwrap(WatchImport.save(received, in: context))
        XCTAssertNil(try WatchImport.save(received, in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 1)
        XCTAssertEqual(workout.source, "watch")
        XCTAssertEqual(workout.healthKitID, record.id.uuidString)
        XCTAssertEqual(workout.averageHeartRate, 122)
        XCTAssertEqual(workout.duration, 1800)
        XCTAssertEqual(workout.sortedEntries.map(\.title), ["杠铃卧推", "不存在"])
        XCTAssertEqual(workout.sortedEntries.map(\.supersetID), ["", ""], "只剩一个动作时不再是超级组")
        XCTAssertEqual(workout.completedSets.count, 2)
        XCTAssertEqual(day.status, .done)
        XCTAssertEqual(day.workoutID, record.id)
    }

    func testImportFallsBackToWatchBodyWeight() throws {
        var record = WatchWorkout(name: "引体", startedAt: now, entries: [entry("pull_up", sets: 1, mode: .bodyweight, weight: 10)])
        record.endedAt = now.addingTimeInterval(600)
        record.bodyWeightKg = 70
        _ = record.setDone(true, forSet: "pull_up1", at: now)
        let workout = try XCTUnwrap(WatchImport.save(record, in: context))
        XCTAssertEqual(workout.bodyWeightKg, 70, "手机上没有这天之前的体重时用手表记下的")
        XCTAssertEqual(workout.volumeKg, 800)
    }

    func testLibraryCarriesPlansAndLastResults() throws {
        let byKey = context.exercisesByKey()
        let bench = try XCTUnwrap(byKey["bench_press"])
        let routine = Routine(name: "推日")
        context.insert(routine)
        let item = RoutineItem(order: 0, exercise: bench, sets: 3, reps: 8)
        item.warmupSets = 1
        context.insert(item)
        item.routine = routine
        let past = WorkoutService.start(routine: nil, in: context)
        let entry = WorkoutService.add(bench, to: past, sets: 2, in: context)
        for (i, set) in entry.sortedSets.enumerated() {
            set.weightKg = 80 + Double(i) * 5
            set.isCompleted = true
        }
        WorkoutService.finish(past, in: context)
        let program = ProgramService.activate(PlanDraft(name: "计划", summary: "", weeks: 1, base: [PlanDay(title: "推", items: [PlannedExercise("bench_press", 2, 5)])]),
                                              start: Date(), weekdays: Set(1...7), autoPostpone: true, in: context)

        defaults.set("0.5,25", forKey: PlateRack.key(isPounds: false))
        WeightStep.choose(1.25, for: try XCTUnwrap(context.exercisesByKey()["lat_pulldown"]), unit: .kg, in: defaults)
        let library = WatchLibraryBuilder.make(in: context, defaults: defaults)
        // 手表画杠铃片要用
        XCTAssertNotNil(library.exercise("bench_press")?.bar)
        XCTAssertNil(library.exercise("db_fly")?.bar)
        XCTAssertEqual(library.missingPlates, "0.5,25")
        // 表冠一格和手机上点一下一样大
        XCTAssertEqual(library.exercise("bench_press")?.step, 5)
        XCTAssertEqual(library.exercise("lat_pulldown")?.step, 1.25, "用户自己选过的")
        XCTAssertNil(library.exercise("db_fly")?.step, "通用的不用带")
        XCTAssertEqual(library.routines.map(\.name), ["推日"])
        XCTAssertEqual(library.exercise("bench_press")?.last.map(\.weightKg), [80, 85])
        XCTAssertEqual(library.recentKeys, ["bench_press"])
        XCTAssertEqual(library.trained.count, 1)
        let today = try XCTUnwrap(library.todayPlans(at: Date()).first)
        XCTAssertEqual(today.id, program.sortedDays.first?.id)
        XCTAssertTrue(library.todayPlans(at: Date(), finished: [today.id]).isEmpty)
        XCTAssertEqual(library.todayPlans(at: Date().addingTimeInterval(86400)).map(\.id), [today.id], "手机还没顺延时，错过的算今天的")

        // 手表上开始时：热身组取上次第一个正式组的一半，正式组用上次同一组的重量，与手机上开始时相同
        let workout = WatchWorkout(plan: library.routines[0], library: library)
        XCTAssertEqual(workout.allSets.map(\.values.weightKg), [40, 80, 85, 85])
        let onPhone = WorkoutService.start(routine: routine, in: context)
        XCTAssertEqual(onPhone.sortedEntries.flatMap(\.sortedSets).map(\.weightKg), workout.allSets.map(\.values.weightKg))
        XCTAssertNil(workout.dayID)
        XCTAssertEqual(WatchWorkout(plan: today, library: library).dayID, today.id)
    }

    /// 上次用公斤、这次用磅：手表上开始的和手机上开始的带出一样的重量
    func testSwitchingUnitFillsTheSameWeightAsThePhone() throws {
        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"]), old = UserDefaults.standard.string(forKey: Pref.unit)
        defer { UserDefaults.standard.set(old, forKey: Pref.unit) }
        UserDefaults.standard.set("kg", forKey: Pref.unit)
        let past = WorkoutService.start(routine: nil, in: context)
        for set in WorkoutService.add(bench, to: past, sets: 2, in: context).sortedSets { (set.weightKg, set.isCompleted) = (60, true) }
        WorkoutService.finish(past, in: context)
        let routine = Routine(name: "推日")
        context.insert(routine)
        let item = RoutineItem(order: 0, exercise: bench, sets: 3, reps: 8)
        context.insert(item)
        item.routine = routine

        UserDefaults.standard.set("lb", forKey: Pref.unit)
        defaults.set("lb", forKey: Pref.unit)
        let library = WatchLibraryBuilder.make(in: context, defaults: defaults)
        let pounds = WatchWorkout(plan: library.routines[0], library: library).allSets.map { ($0.values.weightKg * 2.2046226218).rounded() }
        XCTAssertEqual(pounds, [135, 135, 135])
        let onPhone = WorkoutService.start(routine: routine, in: context).sortedEntries.flatMap(\.sortedSets)
        XCTAssertEqual(pounds, onPhone.map { ($0.weightKg * 2.2046226218).rounded() })
    }

    func testLibraryStaysUnderLimit() throws {
        let library = WatchLibraryBuilder.make(in: context, defaults: defaults)
        XCTAssertLessThan(try XCTUnwrap(library.packed()).count, 20_000, "全部内置动作")

        var big = WatchLibrary()
        big.exercises = (0..<600).map { WatchExercise(key: UUID().uuidString, name: "动作\($0)", mode: "weightReps", muscle: "胸", rest: 90) }
        big.routines = (0..<200).map { n in
            WatchPlan(id: UUID(), name: "模板\(n)", items: (0..<8).map { WatchPlan.Item(key: big.exercises[($0 * 7 + n) % 600].key, sets: [WatchValues(weightKg: Double.random(in: 1...200))], rest: 90) })
        }
        let data = try XCTUnwrap(big.packed(limit: 20_000))
        XCTAssertLessThanOrEqual(data.count, 20_000)
        let kept = try XCTUnwrap(WatchWire.unpack(WatchLibrary.self, from: data))
        XCTAssertFalse(kept.routines.isEmpty)
        XCTAssertEqual(kept.routines.first, big.routines.first)
        XCTAssertTrue(kept.routines.flatMap(\.items).allSatisfy { kept.exercise($0.key) != nil }, "留下的模板引用的动作都在")
    }

    func testRejectsNewerVersionAndGarbage() {
        XCTAssertTrue(WatchWire.isReadable([WatchWire.Key.version: WatchWire.version]))
        XCTAssertFalse(WatchWire.isReadable([WatchWire.Key.version: WatchWire.version + 1]))
        XCTAssertNil(WatchWire.unpack(WatchWorkout.self, from: Data([1, 2, 3])))
        XCTAssertNil(WatchWire.unpack(WatchWorkout.self, from: nil))
    }

    // MARK: - 间歇计时

    func testIntervalPhasesMatchPhone() {
        for plan in IntervalPlan.builtIn + [IntervalPlan(name: "x", prepare: 0, work: 30, rest: 15, rounds: 2, sets: 3, setRest: 0)] {
            let mine = WatchInterval(plan).phases
            XCTAssertEqual(mine.map(\.start), plan.phases.map(\.start), plan.name)
            XCTAssertEqual(mine.map(\.title), plan.phases.map(\.title), plan.name)
            XCTAssertEqual(mine.last?.end, plan.totalSeconds, plan.name)
        }
    }

    func testIntervalPauseSkipAndRecord() {
        var run = WatchIntervalRun(plan: WatchInterval(id: "t", name: "Tabata"), at: now)
        XCTAssertEqual(run.position(at: now.addingTimeInterval(12))?.phase.kind, .work)
        run.pause(at: now.addingTimeInterval(12))
        XCTAssertEqual(run.position(at: now.addingTimeInterval(500))?.remaining, 18)
        run.resume(at: now.addingTimeInterval(500))
        XCTAssertEqual(run.position(at: now.addingTimeInterval(518))?.phase.kind, .rest)
        run.skip(at: now.addingTimeInterval(518))
        let p = run.position(at: now.addingTimeInterval(518))
        XCTAssertEqual(p?.phase.kind, .work)
        XCTAssertEqual(p?.phase.round, 2)
        run.skip(at: now.addingTimeInterval(518))
        // 10 准备 + 20 运动，跳过的休息和第二轮不算
        let record = run.record(at: now.addingTimeInterval(518))
        XCTAssertEqual(record.endedAt?.timeIntervalSince(now), 30)
        XCTAssertTrue(record.note.contains("完成 1/8 轮"))
        XCTAssertNil(run.position(at: now.addingTimeInterval(5000)))
        XCTAssertEqual(run.completedRounds(at: now.addingTimeInterval(5000)), 7)
    }

    // MARK: - 表盘

    func testGlanceWeekMergesUnsyncedAndRollsOver() throws {
        let calendar = WatchWire.calendar
        let monday = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: now)?.start)
        let day = { (n: Int) in calendar.date(byAdding: .day, value: n, to: monday)! }
        var record = WatchWorkout(name: "x", startedAt: day(2).addingTimeInterval(3600))
        record.endedAt = record.startedAt.addingTimeInterval(1800)
        var sameDay = record
        sameDay.startedAt = day(0).addingTimeInterval(7200)
        sameDay.endedAt = sameDay.startedAt.addingTimeInterval(600)
        let glance = WatchGlance(trained: [WatchDay(date: day(-1), minutes: 99), WatchDay(date: day(0), minutes: 45)], unsynced: [record, sameDay])
        let week = glance.week(at: day(3).addingTimeInterval(100))
        XCTAssertEqual(week.days, [true, false, true, false, false, false, false])
        XCTAssertEqual(week.today, 3)
        XCTAssertEqual(week.minutes, 85)
        XCTAssertEqual(week.timeText, "1 小时 25 分")
        XCTAssertEqual(glance.week(at: day(7)).count, 0, "下周一清零")
    }
}
