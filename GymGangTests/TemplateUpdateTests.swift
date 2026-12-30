import SwiftData
import XCTest
@testable import GymGang

/// 练完后问要不要更新模板：哪些算改动、怎么写回去、什么时候问
@MainActor
final class TemplateUpdateTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var unit: String?
    /// 每做一组往后走一分钟
    private var clock = Date()

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
        unit = UserDefaults.standard.string(forKey: Pref.unit)
        UserDefaults.standard.set("kg", forKey: Pref.unit)
        clock = Date().addingTimeInterval(-7200)
    }
    override func tearDown() async throws {
        UserDefaults.standard.set(unit, forKey: Pref.unit)
        TemplateAsk.shared.drop()
    }

    // MARK: 帮手

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }
    private func plan(_ key: String, _ weights: [Double], reps: Int = 8, warmups: Int = 0, rest: Int = 90, superset: String = "") -> PlannedExercise {
        PlannedExercise(key, sets: Array(repeating: PlannedSet(reps: 5, kind: .warmup), count: warmups) + weights.map { PlannedSet(reps: reps, weightKg: $0) }, rest: rest, supersetID: superset)
    }
    /// 杠铃卧推 60×4，上斜哑铃卧推 24×3，侧平举 8×3
    private func chestDay() -> Routine {
        RoutineService.create(name: "练胸日", items: [plan("bench_press", [60, 60, 60, 60]), plan("incline_db_bench", [24, 24, 24]), plan("lateral_raise", [8, 8, 8])], in: context)
    }
    private func start(_ routine: Routine) -> Workout {
        let workout = WorkoutService.start(routine: routine, in: context)
        workout.startedAt = clock
        return workout
    }
    private func entry(_ key: String, _ workout: Workout, _ n: Int = 0) throws -> WorkoutEntry {
        let same = workout.sortedEntries.filter { $0.exercise?.refKey == key }
        return try XCTUnwrap(n < same.count ? same[n] : nil, key)
    }
    private func finish(_ sets: [SetEntry]) {
        for set in sets where !set.isCompleted {
            clock += 60
            (set.isCompleted, set.completedAt) = (true, clock)
        }
    }
    private func doAll(_ workout: Workout) { workout.sortedEntries.forEach { finish($0.sortedSets) } }
    /// 结束训练，取下练完时的样子
    private func end(_ workout: Workout) -> TemplateFacts? {
        TemplateAsk.shared.drop()
        WorkoutService.finish(workout, in: context, at: clock.addingTimeInterval(30))
        return TemplateAsk.shared.pending
    }
    private func diff(_ workout: Workout, _ routine: Routine) throws -> TemplateDiff { TemplateDiff(try XCTUnwrap(end(workout)), routine, in: context) }
    /// 「杠铃卧推 组数 4→5 组」
    private func text(_ changes: [TemplateDiff.Change]) -> [String] {
        changes.map { [$0.title, $0.detail, $0.old.isEmpty ? $0.new : "\($0.old)→\($0.new)"].filter { !$0.isEmpty }.joined(separator: " ") }
    }
    private func text(_ plan: PlannedExercise) -> String {
        plan.exerciseKey + " " + plan.sets.map { "\($0.kind == .warmup ? "热" : "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ")
    }
    private func text(_ rows: [TemplateDiff.Row]) -> [String] { rows.map { text($0.plan) } }
    private func text(_ routine: Routine) -> [String] { routine.sortedItems.map { text($0.planned) } }
    private func ids(_ diff: TemplateDiff, _ kinds: TemplateDiff.Change.Kind...) -> Set<String> { Set(diff.changes.filter { kinds.contains($0.kind) }.map(\.id)) }
    private func ask() -> TemplateAsk { TemplateAsk(file: "test-template-\(UUID().uuidString).json") }

    // MARK: 不算改动的

    func testNothingChangedIsSilent() throws {
        let routine = chestDay(), workout = start(routine)
        XCTAssertEqual(workout.routineID, routine.id)
        doAll(workout)
        // 只是次数不同
        try entry("bench_press", workout).sortedSets[3].reps = 5
        let facts = try XCTUnwrap(end(workout))
        XCTAssertEqual(TemplateDiff(facts, routine, in: context).changes, [])
        let ask = ask()
        ask.finished(facts)
        XCTAssertFalse(ask.ask(in: context))
        XCTAssertNil(ask.asking)
        XCTAssertNil(ask.pending, "问过一次，不管有没有出现")
    }

    func testFreeAndPlannedWorkoutsNeverAsk() throws {
        let bench = try exercise("bench_press")
        let free = WorkoutService.start(with: bench, in: context)
        doAll(free)
        XCTAssertNil(free.routineID)
        XCTAssertNil(end(free))
        let planned = WorkoutService.start(name: "推", planned: [plan("bench_press", [60])], in: context)
        WorkoutService.addSet(to: planned.sortedEntries[0], in: context)
        doAll(planned)
        XCTAssertNil(end(planned))
        // 升级以前的训练没有记模板
        let old = Workout(name: "练胸日", startedAt: clock)
        context.insert(old)
        WorkoutService.add(bench, to: old, in: context)
        doAll(old)
        XCTAssertNil(end(old))
    }

    /// 没做完、跳过的不是改动，不能提议删掉
    func testUnfinishedIsNotAChange() throws {
        let routine = chestDay(), workout = start(routine)
        finish(Array(try entry("bench_press", workout).sortedSets.prefix(2)))
        // 加了一组又没做，还加了一个动作也没做
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        WorkoutService.add(try exercise("triceps_pushdown"), to: workout, in: context)
        XCTAssertEqual(try diff(workout, routine).changes, [])
        // 一组都没做
        let empty = start(routine)
        WorkoutService.remove(try entry("lateral_raise", empty), from: empty, in: context)
        XCTAssertNil(end(empty))
    }

    // MARK: 新动作、组数、重量

    func testAddedSetsAndWeight() throws {
        let routine = chestDay(), workout = start(routine)
        let bench = try entry("bench_press", workout), incline = try entry("incline_db_bench", workout)
        WorkoutService.addSet(to: bench, in: context)
        TrainingFlow.setWeight(26, of: incline.sortedSets[0])
        doAll(workout)
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 3, in: context)
        cable.sortedSets.forEach { ($0.weightKg, $0.reps) = (25, 12) }
        cable.restSeconds = 60
        finish(cable.sortedSets)
        let diff = try diff(workout, routine)
        let names = try ["triceps_pushdown", "bench_press", "incline_db_bench"].map { try exercise($0).displayName }
        XCTAssertEqual(text(diff.changes), ["\(names[0]) 新加的动作 3 组", "\(names[1]) 组数 4→5 组", "\(names[2]) 重量 24→26 kg"])

        // 不选重量那条
        XCTAssertEqual(text(diff.applying(ids(diff, .added, .sets))), ["bench_press 60×8 60×8 60×8 60×8 60×8", "incline_db_bench 24×8 24×8 24×8", "lateral_raise 8×8 8×8 8×8", "triceps_pushdown 25×12 25×12 25×12"])
        XCTAssertEqual(diff.applying(ids(diff, .added)).last?.plan.restSeconds, 60, "休息时长跟着这次")
        XCTAssertEqual(text(diff.applying([])), text(routine), "一条不选就是原样")
        XCTAssertEqual(text(diff.applying(ids(diff, .weight)))[1], "incline_db_bench 26×8 26×8 26×8", "次数不变")
    }

    /// 更新以后下次开始，用的是新的重量和组数，手表上也一样
    func testNextWorkoutUsesTheUpdate() throws {
        let routine = chestDay(), workout = start(routine)
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        TrainingFlow.setWeight(26, of: try entry("incline_db_bench", workout).sortedSets[0])
        TrainingFlow.setWeight(10, of: try entry("lateral_raise", workout).sortedSets[0])
        doAll(workout)
        let ask = ask()
        ask.finished(try XCTUnwrap(end(workout)))
        XCTAssertTrue(ask.ask(in: context))
        // 侧平举的重量不更新
        let raise = try XCTUnwrap(ask.asking?.diff.changes.first { $0.title == (try? exercise("lateral_raise"))?.displayName })
        ask.toggle(raise.id)
        ask.update(in: context)
        XCTAssertEqual(ask.notice?.text, "模板已更新 2 处")
        XCTAssertEqual(text(routine), ["bench_press 60×8 60×8 60×8 60×8 60×8", "incline_db_bench 26×8 26×8 26×8", "lateral_raise 8×8 8×8 8×8"])

        let next = start(routine)
        XCTAssertEqual(next.sortedEntries.map { $0.sortedSets.map(\.weightKg) }, [[60, 60, 60, 60, 60], [26, 26, 26], [8, 8, 8]], "模板写明的重量优先，没更新的不会变成上次的 10")
        let library = WatchLibraryBuilder.make(in: context)
        XCTAssertEqual(WatchWorkout(plan: library.routines.first { $0.id == routine.id }, library: library).entries.map { $0.sets.map(\.values.weightKg) }, next.sortedEntries.map { $0.sortedSets.map(\.weightKg) })
        doAll(next)
        XCTAssertEqual(try diff(next, routine).changes.map(\.kind), [], "照新模板练完，就不再问")
    }

    func testReducedSetsAndFewerDone() throws {
        let routine = chestDay(), workout = start(routine), bench = try entry("bench_press", workout)
        WorkoutService.removeLastSet(from: bench, in: context)
        // 自己减了一组，剩下三组只做了两组：模板改成 3，不是 2
        finish(Array(bench.sortedSets.prefix(2)))
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try exercise("bench_press").displayName) 组数 4→3 组"])
        XCTAssertEqual(text(diff.applying(ids(diff, .sets)))[0], "bench_press 60×8 60×8 60×8")
    }

    func testWarmupsAreCountedOnTheirOwn() throws {
        let routine = RoutineService.create(name: "腿日", items: [plan("squat", [100, 100, 100], warmups: 1)], in: context), workout = start(routine), squat = try entry("squat", workout)
        WorkoutService.insertWarmups([PlannedSet(reps: 5, weightKg: 40, kind: .warmup), PlannedSet(reps: 3, weightKg: 70, kind: .warmup)], into: squat, in: context)
        finish(squat.sortedSets)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try exercise("squat").displayName) 热身组 1→2 组"])
        XCTAssertEqual(text(diff.applying(ids(diff, .warmups))), ["squat 热0×5 热0×3 100×8 100×8 100×8"], "热身组没写重量的，照正式重量推算")
    }

    func testWeightsPerSet() throws {
        let sets = [PlannedSet(reps: 10, weightKg: 60), PlannedSet(reps: 8, weightKg: 70), PlannedSet(reps: 5, weightKg: 80)]
        let routine = RoutineService.create(name: "推日", items: [PlannedExercise("bench_press", sets: sets), plan("incline_db_bench", [0, 0, 0]), plan("lateral_raise", [8, 8, 8])], in: context), workout = start(routine)
        let bench = try entry("bench_press", workout), raise = try entry("lateral_raise", workout)
        bench.sortedSets[1].weightKg = 72.5
        finish(bench.sortedSets)
        // 模板没写重量的每次都沿用上次，不问
        try entry("incline_db_bench", workout).sortedSets.forEach { $0.weightKg = 30 }
        finish(try entry("incline_db_bench", workout).sortedSets)
        // 第一组改了，第三组没做：跟着模板里一样重、最后做完的那组
        raise.sortedSets.forEach { $0.weightKg = 9 }
        finish(Array(raise.sortedSets.prefix(2)))
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try exercise("bench_press").displayName) 第 2 组的重量 70→72.5 kg", "\(try exercise("lateral_raise").displayName) 重量 8→9 kg"])
        XCTAssertEqual(text(diff.applying(ids(diff, .weight))), ["bench_press 60×10 72.5×8 80×5", "incline_db_bench 0×8 0×8 0×8", "lateral_raise 9×8 9×8 9×8"])
    }

    func testDifferentWeightsShowAsARange() throws {
        let routine = chestDay(), workout = start(routine), bench = try entry("bench_press", workout)
        for (set, kg) in zip(bench.sortedSets, [60, 62.5, 65, 65]) { set.weightKg = kg }
        finish(bench.sortedSets)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try exercise("bench_press").displayName) 第 2、3、4 组的重量 60→62.5–65 kg"])
        XCTAssertEqual(text(diff.applying(ids(diff, .weight)))[0], "bench_press 60×8 62.5×8 65×8 65×8")
    }

    /// 加的那组比别的重，一起带过去；重量那条没选，就还是模板的
    func testExtraSetKeepsItsWeight() throws {
        let routine = chestDay(), workout = start(routine), bench = try entry("bench_press", workout)
        WorkoutService.addSet(to: bench, in: context)
        bench.sortedSets[4].weightKg = 70
        finish(bench.sortedSets)
        var diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.map(\.kind), [.sets])
        XCTAssertEqual(text(diff.applying(ids(diff, .sets)))[0], "bench_press 60×8 60×8 60×8 60×8 70×8")

        let next = start(routine), again = try entry("bench_press", next)
        WorkoutService.addSet(to: again, in: context)
        again.sortedSets.forEach { $0.weightKg = 65 }
        finish(again.sortedSets)
        diff = try self.diff(next, routine)
        XCTAssertEqual(diff.changes.map(\.kind), [.sets, .weight])
        XCTAssertEqual(text(diff.applying(ids(diff, .sets)))[0], "bench_press 60×8 60×8 60×8 60×8 60×8")
        XCTAssertEqual(text(diff.applying(ids(diff, .sets, .weight)))[0], "bench_press 65×8 65×8 65×8 65×8 65×8")
    }

    /// kg 和 lb 换算带来的零头不算
    func testUnitConversionIsNotAChange() throws {
        let routine = chestDay()
        UserDefaults.standard.set("lb", forKey: Pref.unit)
        let pounds = start(routine)
        XCTAssertEqual(WeightUnit.lb.number(pounds.sortedEntries[0].sortedSets[0].weightKg), "135")
        doAll(pounds)
        XCTAssertEqual(try diff(pounds, routine).changes, [])

        // 真的加了重量才算
        let heavier = start(routine)
        TrainingFlow.setWeight(WeightUnit.lb.toKg(145), of: heavier.sortedEntries[0].sortedSets[0])
        doAll(heavier)
        XCTAssertEqual(text(try diff(heavier, routine).changes), ["\(try exercise("bench_press").displayName) 重量 135→145 lb"])

        // 练到一半从公斤换成磅
        UserDefaults.standard.set("kg", forKey: Pref.unit)
        let switched = start(routine)
        finish(Array(switched.sortedEntries[0].sortedSets.prefix(2)))
        UserDefaults.standard.set("lb", forKey: Pref.unit)
        TrainingFlow.convertPending(in: switched, from: .kg, to: .lb)
        doAll(switched)
        XCTAssertEqual(try diff(switched, routine).changes, [])
        let bench = try exercise("bench_press")
        XCTAssertFalse(TemplateDiff.isSame(80, as: 82.5, bench, units: ["kg", "kg"]), "用公斤的人少了 2.5 kg 是真的改了")
    }

    // MARK: 换掉、删掉

    func testSwappedExercise() throws {
        let routine = chestDay(), workout = start(routine)
        let new = WorkoutService.replace(try entry("bench_press", workout), with: try exercise("db_bench"), in: workout, context: context)
        new.sortedSets.forEach { $0.weightKg = 28 }
        new.restSeconds = 100
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try exercise("bench_press").displayName) 换成 \(try exercise("db_bench").displayName) 换了动作 4 组"])
        let rows = diff.applying(ids(diff, .swapped))
        XCTAssertEqual(text(rows)[0], "db_bench 28×8 28×8 28×8 28×8", "还在原来的位置，组数和次数留着")
        XCTAssertEqual(rows[0].plan.restSeconds, 100)
        XCTAssertEqual(rows.count, 3)
        let ask = ask()
        ask.finished(diff.facts)
        XCTAssertTrue(ask.ask(in: context))
        ask.update(in: context)
        XCTAssertEqual(routine.sortedItems.map { $0.exercise?.refKey }, ["db_bench", "incline_db_bench", "lateral_raise"])
    }

    /// 做了两组才换：还是换掉，不是新加一个再减组
    func testSwappedHalfway() throws {
        let routine = chestDay(), workout = start(routine), bench = try entry("bench_press", workout)
        finish(Array(bench.sortedSets.prefix(2)))
        WorkoutService.replace(bench, with: try exercise("db_bench"), in: workout, context: context)
        doAll(workout)
        XCTAssertEqual(try diff(workout, routine).changes.map(\.kind), [.swapped])

        // 换来的一组没做，就当没换
        let half = start(routine), again = try entry("bench_press", half)
        finish(Array(again.sortedSets.prefix(2)))
        WorkoutService.replace(again, with: try exercise("db_bench"), in: half, context: context)
        XCTAssertEqual(try diff(half, routine).changes, [])
        // 换走又换回来
        let back = start(routine), first = try entry("bench_press", back)
        finish(Array(first.sortedSets.prefix(2)))
        let other = WorkoutService.replace(first, with: try exercise("db_bench"), in: back, context: context)
        WorkoutService.replace(other, with: try exercise("bench_press"), in: back, context: context)
        back.sortedEntries.flatMap(\.sortedSets).filter { $0.weightKg == 0 }.forEach { $0.weightKg = 60 }
        doAll(back)
        XCTAssertEqual(try diff(back, routine).changes, [])
        // 换错了，撤销：换来的没了，原来的又回来
        let undone = start(routine), wrong = WorkoutService.replace(try entry("bench_press", undone), with: try exercise("db_bench"), in: undone, context: context)
        WorkoutService.remove(wrong, from: undone, in: context)
        WorkoutService.add(try exercise("bench_press"), to: undone, sets: 4, in: context).sortedSets.forEach { $0.weightKg = 60 }
        doAll(undone)
        XCTAssertEqual(try diff(undone, routine).changes, [])
        // 都做完了再「换」，是接着练另一个
        let done = start(routine), full = try entry("bench_press", done)
        finish(full.sortedSets)
        WorkoutService.replace(full, with: try exercise("db_bench"), in: done, context: context)
        doAll(done)
        XCTAssertEqual(try diff(done, routine).changes.map(\.kind), [.added])
    }

    func testRemovedExercise() throws {
        let routine = chestDay(), workout = start(routine)
        WorkoutService.remove(try entry("lateral_raise", workout), from: workout, in: context)
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["去掉 \(try exercise("lateral_raise").displayName) 这次删掉了"])
        XCTAssertEqual(diff.applying(ids(diff, .removed)).map(\.plan.exerciseKey), ["bench_press", "incline_db_bench"])
        // 删了又加回来的不算
        let back = start(routine)
        WorkoutService.remove(try entry("lateral_raise", back), from: back, in: context)
        let again = WorkoutService.add(try exercise("lateral_raise"), to: back, sets: 3, in: context)
        again.sortedSets.forEach { $0.weightKg = 8 }
        doAll(back)
        XCTAssertEqual(try self.diff(back, routine).changes, [])
    }

    /// 全删了只练别的：不勾新加的，就不能更新成空模板
    func testNeverLeavesAnEmptyTemplate() throws {
        let routine = RoutineService.create(name: "练胸日", items: [plan("bench_press", [60, 60])], in: context), workout = start(routine)
        WorkoutService.remove(try entry("bench_press", workout), from: workout, in: context)
        WorkoutService.add(try exercise("db_bench"), to: workout, in: context)
        doAll(workout)
        let ask = ask()
        ask.finished(try XCTUnwrap(end(workout)))
        XCTAssertTrue(ask.ask(in: context))
        XCTAssertEqual(ask.asking?.isReady, true)
        ask.toggle(try XCTUnwrap(ask.asking?.diff.changes.first { $0.kind == .added }).id)
        XCTAssertEqual(ask.asking?.isReady, false)
        ask.update(in: context)
        XCTAssertNotNil(ask.asking, "按不动")
        XCTAssertEqual(text(routine), ["bench_press 60×8 60×8"])
    }

    // MARK: 位置和超级组

    /// 卧推做完、上斜之前加的，就放在这两个中间
    func testNewExerciseGoesWhereItWasDone() throws {
        let routine = chestDay(), workout = start(routine)
        finish(try entry("bench_press", workout).sortedSets)
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 2, in: context)
        cable.sortedSets.forEach { $0.weightKg = 20 }
        finish(cable.sortedSets)
        doAll(workout)
        var diff = try diff(workout, routine)
        XCTAssertEqual(diff.applying(ids(diff, .added)).map(\.plan.exerciseKey), ["bench_press", "triceps_pushdown", "incline_db_bench", "lateral_raise"])
        // 一开始就先练它
        let first = start(routine), curl = WorkoutService.add(try exercise("barbell_curl"), to: first, sets: 2, in: context)
        finish(curl.sortedSets)
        doAll(first)
        diff = try self.diff(first, routine)
        XCTAssertEqual(diff.applying(ids(diff, .added)).first?.plan.exerciseKey, "barbell_curl")
    }

    func testSupersetsComeAlong() throws {
        let routine = chestDay(), workout = start(routine)
        let raise = try entry("lateral_raise", workout), cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 3, in: context)
        cable.sortedSets.forEach { $0.weightKg = 20 }
        WorkoutService.group([raise, cable], in: workout)
        doAll(workout)
        let diff = try diff(workout, routine), rows = diff.applying(ids(diff, .added))
        XCTAssertEqual(rows.map(\.plan.exerciseKey), ["bench_press", "incline_db_bench", "lateral_raise", "triceps_pushdown"])
        XCTAssertFalse(rows[2].plan.supersetID.isEmpty)
        XCTAssertEqual(rows[2].plan.supersetID, rows[3].plan.supersetID)
        XCTAssertEqual(rows[3].plan.restSeconds, cable.restSeconds)
        XCTAssertEqual(diff.applying([]).map(\.plan.supersetID), ["", "", ""])
    }

    /// 两个新动作轮着做，只留一个就不再是超级组
    func testNoSupersetOfOne() throws {
        let routine = chestDay(), workout = start(routine)
        doAll(workout)
        let one = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 3, in: context), two = WorkoutService.add(try exercise("barbell_curl"), to: workout, sets: 3, in: context)
        WorkoutService.group([one, two], in: workout)
        doAll(workout)
        let diff = try diff(workout, routine), both = diff.applying(ids(diff, .added))
        XCTAssertEqual(both.map(\.plan.exerciseKey).suffix(2), ["triceps_pushdown", "barbell_curl"])
        XCTAssertEqual(Set(both.suffix(2).map(\.plan.supersetID)).count, 1)
        XCTAssertFalse(both[3].plan.supersetID.isEmpty)
        let single = diff.applying([try XCTUnwrap(diff.changes.first).id])
        XCTAssertEqual(single.map(\.plan.supersetID), ["", "", "", ""])
    }

    /// 模板里原来的超级组：删掉一个，另一个不再成组；新动作不插到中间
    func testTemplateSupersetsStayWhole() throws {
        let routine = RoutineService.create(name: "练胸日", items: [plan("bench_press", [60, 60], superset: "s"), plan("lateral_raise", [8, 8], superset: "s"), plan("squat", [100])], in: context)
        let workout = start(routine)
        finish(Array(try entry("bench_press", workout).sortedSets.prefix(1)))
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 1, in: context)
        cable.sortedSets[0].weightKg = 20
        finish(cable.sortedSets)
        doAll(workout)
        var diff = try diff(workout, routine)
        let rows = diff.applying(ids(diff, .added))
        XCTAssertEqual(rows.map(\.plan.exerciseKey), ["bench_press", "lateral_raise", "triceps_pushdown", "squat"])
        XCTAssertEqual(rows.map(\.plan.supersetID), ["s", "s", "", ""])

        let next = start(routine)
        WorkoutService.remove(try entry("lateral_raise", next), from: next, in: context)
        doAll(next)
        diff = try self.diff(next, routine)
        XCTAssertEqual(diff.applying(ids(diff, .removed)).map(\.plan.supersetID), ["", ""])
    }

    /// 从训练存成的模板都没写重量，每次沿用上次。新加的也一样，不会只有它一个写死
    func testFollowsTemplatesWithoutWeights() throws {
        let routine = RoutineService.create(name: "推日", items: [plan("bench_press", [0, 0])], in: context), workout = start(routine)
        try entry("bench_press", workout).sortedSets.forEach { $0.weightKg = 60 }
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 2, in: context)
        cable.sortedSets.forEach { $0.weightKg = 25 }
        doAll(workout)
        let ask = ask()
        ask.finished(try XCTUnwrap(end(workout)))
        XCTAssertTrue(ask.ask(in: context))
        ask.update(in: context)
        XCTAssertEqual(routine.sortedItems[1].planned.sets.map(\.weightKg), [0, 0])
        XCTAssertEqual(start(routine).sortedEntries[1].sortedSets.map(\.weightKg), [25, 25], "下次还是带出 25")
    }

    // MARK: 轮着做的

    /// 「杠铃卧推1 侧平举1 深蹲」：同一个数字的是一组
    private func shape(_ rows: [(key: String, superset: String)]) -> String {
        var seen: [String] = []
        return rows.map { row in
            guard !row.superset.isEmpty else { return row.key }
            if !seen.contains(row.superset) { seen.append(row.superset) }
            return row.key + "\(seen.firstIndex(of: row.superset)! + 1)"
        }.joined(separator: " ")
    }
    private func shape(_ rows: [TemplateDiff.Row]) -> String { shape(rows.map { ($0.plan.exerciseKey, $0.plan.supersetID) }) }
    private func shape(_ routine: Routine) -> String { shape(routine.sortedItems.map { ($0.exercise?.refKey ?? "", $0.supersetID) }) }
    private func shape(_ workout: Workout) -> String { shape(workout.sortedEntries.map { ($0.exercise?.refKey ?? "", $0.supersetID) }) }
    private func names(_ keys: String..., by separator: String = " + ") throws -> String { try keys.map { try exercise($0).displayName }.joined(separator: separator) }
    /// 四个动作，编号一样的是一组
    private func fourMoves(_ supersets: [String] = ["", "", "", ""], rests: [Int] = [120, 90, 60, 180]) -> Routine {
        RoutineService.create(name: "四个", items: zip(["bench_press", "incline_db_bench", "lateral_raise", "squat"], zip(supersets, rests)).map { plan($0, [50, 50], rest: $1.1, superset: $1.0) }, in: context)
    }
    /// 一人一组轮着做完
    private func alternate(_ entries: [WorkoutEntry]) { for i in 0..<(entries.map { $0.sortedSets.count }.max() ?? 0) { for e in entries where i < e.sortedSets.count { finish([e.sortedSets[i]]) } } }

    /// 主人碰到的：模板里本来就有的两个，练的时候组成一组。只有这一处不同也要问，存进去再开练真的是超级组
    func testGroupedWhileTraining() throws {
        let routine = fourMoves(), workout = start(routine), bench = try entry("bench_press", workout), raise = try entry("lateral_raise", workout)
        finish([bench.sortedSets[0]])
        WorkoutService.group([bench, raise], in: workout)
        alternate([raise, bench])
        doAll(workout)
        let ask = ask()
        ask.finished(try XCTUnwrap(end(workout)))
        XCTAssertTrue(ask.ask(in: context))
        let diff = try XCTUnwrap(ask.asking?.diff)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "lateral_raise")) 组成超级组"])
        XCTAssertEqual(ask.asking?.picked.count, 1, "默认勾上")
        XCTAssertEqual(shape(diff.applying([])), "bench_press incline_db_bench lateral_raise squat", "没勾就不动")
        ask.update(in: context)
        XCTAssertEqual(ask.notice?.text, "模板已更新 1 处")
        XCTAssertEqual(shape(routine), "bench_press1 lateral_raise1 incline_db_bench squat")
        XCTAssertEqual(routine.sortedItems.map(\.restSeconds), [120, 120, 90, 180], "组里统一用长的，别的不动")
        XCTAssertEqual(text(routine).sorted(), text(fourMoves()).sorted(), "组数和重量不动")

        // 用新模板再练：做完一个轮到另一个，练完一样就不问
        let next = start(routine)
        XCTAssertEqual(shape(next), "bench_press1 lateral_raise1 incline_db_bench squat")
        let first = try entry("bench_press", next)
        XCTAssertNil(WorkoutService.restAfter(first.sortedSets[0]), "一轮没做完不休息")
        finish([first.sortedSets[0]])
        XCTAssertEqual(TrainingFlow.next(in: next)?.entry.exercise?.refKey, "lateral_raise")
        doAll(next)
        XCTAssertEqual(try self.diff(next, routine).changes, [])
        // 撤销就回到原来的顺序
        ask.undo()
        XCTAssertEqual(shape(routine), "bench_press incline_db_bench lateral_raise squat")
        XCTAssertEqual(routine.sortedItems.map(\.restSeconds), [120, 90, 60, 180])
    }

    /// 先做的是后面那个，就排到它那里，先做的在前
    func testGroupGoesWhereItStarted() throws {
        let routine = fourMoves(), workout = start(routine), bench = try entry("bench_press", workout), raise = try entry("lateral_raise", workout)
        finish([raise.sortedSets[0]])
        WorkoutService.group([bench, raise], in: workout)
        alternate([bench, raise])
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("lateral_raise", "bench_press")) 组成超级组"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "incline_db_bench lateral_raise1 bench_press1 squat")
    }

    /// 组成了，但另一个一组都没做，或者只做了热身：没有真的轮起来
    func testGroupedButNeverAlternated() throws {
        let routine = fourMoves(), workout = start(routine), bench = try entry("bench_press", workout), raise = try entry("lateral_raise", workout)
        WorkoutService.group([bench, raise], in: workout)
        finish(bench.sortedSets)
        XCTAssertEqual(try diff(workout, routine).changes, [])

        let warm = RoutineService.create(name: "有热身", items: [plan("bench_press", [50]), plan("squat", [100], warmups: 1)], in: context), second = start(warm)
        WorkoutService.group(second.sortedEntries, in: second)
        finish(try entry("bench_press", second).sortedSets + [try entry("squat", second).sortedSets[0]])
        XCTAssertEqual(try diff(second, warm).changes, [])

        // 三个里有一个没做，做了的两个照样算
        let third = start(routine), three = try ["bench_press", "incline_db_bench", "lateral_raise"].map { try entry($0, third) }
        WorkoutService.group(three, in: third)
        alternate(Array(three.prefix(2)))
        let diff = try diff(third, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "incline_db_bench")) 组成超级组"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press1 incline_db_bench1 lateral_raise squat")
    }

    func testThreeWayGroup() throws {
        let routine = fourMoves(), workout = start(routine), three = try ["bench_press", "lateral_raise", "squat"].map { try entry($0, workout) }
        WorkoutService.group(three, in: workout)
        alternate(three)
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "lateral_raise", "squat")) 组成超级组"], "三个都写出来")
        let rows = diff.applying(ids(diff, .superset))
        XCTAssertEqual(shape(rows), "bench_press1 lateral_raise1 squat1 incline_db_bench")
        XCTAssertEqual(rows.map(\.plan.restSeconds), [180, 180, 180, 90])
    }

    /// 模板里本来是超级组：没动过的不问；拆开的、加进一个的、拿出一个的都认得
    func testTemplateGroupChanged() throws {
        let pair = ["s", "s", "", ""], same = start(fourMoves(pair))
        doAll(same)
        XCTAssertEqual(try diff(same, fourMoves(pair)).changes, [])

        // 拆开。以前组成时记不得各自休息多久，照模板里写的
        var routine = fourMoves(pair, rests: [0, 90, 60, 180]), workout = start(routine)
        WorkoutService.ungroup("s", in: workout)
        doAll(workout)
        var diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "incline_db_bench")) 不再是超级组"])
        var rows = diff.applying(ids(diff, .superset))
        XCTAssertEqual(shape(rows), "bench_press incline_db_bench lateral_raise squat")
        XCTAssertEqual(rows.map(\.plan.restSeconds), [try exercise("bench_press").effectiveRest(), 90, 60, 180], "没写休息的用推荐值")
        // 拆开了，但有一个没做，说不准
        workout = start(routine)
        WorkoutService.ungroup("s", in: workout)
        finish(try entry("bench_press", workout).sortedSets)
        XCTAssertEqual(try self.diff(workout, routine).changes, [])

        // 加进一个
        routine = fourMoves(pair)
        workout = start(routine)
        let three = try ["bench_press", "incline_db_bench", "squat"].map { try entry($0, workout) }
        WorkoutService.group(three, in: workout)
        alternate(three)
        doAll(workout)
        diff = try self.diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "incline_db_bench", "squat")) 把\(try names("squat"))加进超级组"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press1 incline_db_bench1 squat1 lateral_raise")

        // 三个里拿出一个，剩下的两个照旧，休息也还在
        routine = fourMoves(["s", "s", "s", ""], rests: [0, 0, 90, 180])
        workout = start(routine)
        WorkoutService.leaveSuperset(try entry("lateral_raise", workout), in: workout)
        XCTAssertEqual(try ["bench_press", "incline_db_bench"].map { try entry($0, workout).restSeconds }, [90, 90])
        doAll(workout)
        diff = try self.diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("lateral_raise")) 不再和\(try names("bench_press", "incline_db_bench", by: "、"))轮着做"])
        rows = diff.applying(ids(diff, .superset))
        XCTAssertEqual(shape(rows), "bench_press1 incline_db_bench1 lateral_raise squat")
        XCTAssertEqual(rows.map(\.plan.restSeconds), [90, 90, 90, 180])
        // 拿出中间那个，剩下的两个还挨着
        workout = start(routine)
        WorkoutService.leaveSuperset(try entry("incline_db_bench", workout), in: workout)
        doAll(workout)
        diff = try self.diff(workout, routine)
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press1 lateral_raise1 incline_db_bench squat")

        // 换了伴
        routine = fourMoves(pair)
        workout = start(routine)
        let (bench, squat) = (try entry("bench_press", workout), try entry("squat", workout))
        WorkoutService.leaveSuperset(try entry("incline_db_bench", workout), in: workout)
        WorkoutService.group([bench, squat], in: workout)
        alternate([bench, squat])
        doAll(workout)
        diff = try self.diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "squat")) 组成超级组，\(try names("incline_db_bench"))不再轮着做"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press1 squat1 incline_db_bench lateral_raise")
    }

    /// 三个里跳过一个没做：模板不动。拿出一个以后，没做的还跟着原来的伴
    func testSkippedMembersStay() throws {
        let routine = fourMoves(["s", "s", "s", ""])
        var workout = start(routine)
        alternate(Array(workout.sortedEntries.prefix(2)))
        XCTAssertEqual(try diff(workout, routine).changes, [])

        workout = start(routine)
        WorkoutService.leaveSuperset(try entry("bench_press", workout), in: workout)
        finish(try entry("bench_press", workout).sortedSets + entry("incline_db_bench", workout).sortedSets)
        let diff = try diff(workout, routine)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press")) 不再和\(try names("incline_db_bench", "lateral_raise", by: "、"))轮着做"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press incline_db_bench1 lateral_raise1 squat")
    }

    /// 和换掉的、新加的、删掉的、组数一起出现，挑哪几处都不乱
    func testGroupsWithOtherChanges() throws {
        let routine = fourMoves(), workout = start(routine)
        let press = WorkoutService.replace(try entry("bench_press", workout), with: try exercise("db_bench"), in: workout, context: context), raise = try entry("lateral_raise", workout)
        WorkoutService.group([press, raise], in: workout)
        WorkoutService.addSet(to: raise, in: context)
        alternate([press, raise])
        // 新加的加进这一组，另一个新加的自己做
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 2, in: context)
        WorkoutService.group([press, raise, cable], in: workout)
        finish(cable.sortedSets)
        WorkoutService.remove(try entry("squat", workout), from: workout, in: context)
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.map(\.kind).filter { $0 != .weight }, [.added, .swapped, .removed, .superset, .sets])
        XCTAssertEqual(diff.changes.first { $0.kind == .superset }?.title, try names("db_bench", "lateral_raise", "triceps_pushdown"))
        XCTAssertEqual(diff.changes.first { $0.kind == .added }?.detail, "新加的动作", "超级组另有一行，不说两遍")
        func shape(_ kinds: TemplateDiff.Change.Kind...) -> String { self.shape(diff.applying(Set(diff.changes.filter { kinds.contains($0.kind) }.map(\.id)))) }
        XCTAssertEqual(shape(.added, .swapped, .removed, .superset, .sets), "db_bench1 lateral_raise1 triceps_pushdown1 incline_db_bench")
        XCTAssertEqual(shape(.superset), "bench_press1 lateral_raise1 incline_db_bench squat", "没加、没换，原来的两个轮着做")
        XCTAssertEqual(shape(.swapped), "db_bench incline_db_bench lateral_raise squat")
        XCTAssertEqual(shape(.added), "bench_press incline_db_bench lateral_raise triceps_pushdown squat", "没勾超级组，新加的自己做")
        XCTAssertEqual(shape(.removed), "bench_press incline_db_bench lateral_raise")
        XCTAssertEqual(shape(.sets, .superset), "bench_press1 lateral_raise1 incline_db_bench squat")
        XCTAssertEqual(diff.applying(ids(diff, .sets, .superset))[1].plan.sets.count, 3)
    }

    /// 新加的和模板里的一个轮着做：写在新加的那一行，不另列一行
    func testNewExerciseSaysWhoItAlternatesWith() throws {
        let routine = fourMoves(), workout = start(routine), bench = try entry("bench_press", workout), cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 2, in: context)
        WorkoutService.group([bench, cable], in: workout)
        alternate([bench, cable])
        doAll(workout)
        let diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.map(\.detail), ["新加的动作，和\(try names("bench_press"))轮着做"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .added))), "bench_press1 triceps_pushdown1 incline_db_bench lateral_raise squat")
    }

    /// 练的时候在别处把模板改了：改成一样的就不问，自己没动过的不提
    func testGroupsComparedWithTheTemplateAsItIsNow() throws {
        let routine = fourMoves(), workout = start(routine)
        doAll(workout)
        RoutineService.apply(["x", "x", "", ""], to: routine)
        XCTAssertEqual(try diff(workout, routine).changes, [], "不是练的时候拆的")

        let same = fourMoves(), second = start(same)
        WorkoutService.group(Array(second.sortedEntries.prefix(2)), in: second)
        doAll(second)
        RoutineService.apply(["x", "x", "", ""], to: same)
        XCTAssertEqual(try diff(second, same).changes, [])
    }

    /// 手表上组的、手表上结束的，手机下次打开也问
    func testGroupedOnTheWatch() throws {
        let routine = fourMoves(), library = WatchLibraryBuilder.make(in: context)
        var record = WatchWorkout(plan: library.routines.first { $0.id == routine.id }, library: library, at: clock)
        for i in [0, 2] { record.entries[i].superset = "手表" }
        for i in [0, 2, 1] { for set in record.entries[i].sets { clock += 60; _ = record.setDone(true, forSet: set.id, at: clock) } }
        record.endedAt = clock
        TemplateAsk.shared.drop()
        _ = try XCTUnwrap(WatchImport.save(JSONDecoder().decode(WatchWorkout.self, from: JSONEncoder().encode(record.pruned)), in: context))
        let diff = TemplateDiff(try XCTUnwrap(TemplateAsk.shared.pending), routine, in: context)
        XCTAssertEqual(text(diff.changes), ["\(try names("bench_press", "lateral_raise")) 组成超级组"])
        XCTAssertEqual(shape(diff.applying(ids(diff, .superset))), "bench_press1 lateral_raise1 incline_db_bench squat")
    }

    /// 升级以前练完、还没问的那一次，存着的样子也读得出来
    func testReadsFactsSavedBefore() throws {
        let routine = fourMoves(), workout = start(routine)
        doAll(workout)
        var facts = try XCTUnwrap(end(workout))
        facts.idle = nil
        for i in facts.entries.indices { facts.entries[i].beganSuperset = nil }
        let old = try JSONEncoder().encode(facts)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("idle"))
        XCTAssertEqual(TemplateDiff(try JSONDecoder().decode(TemplateFacts.self, from: old), routine, in: context).changes, [])
    }

    // MARK: 和现在的模板比

    /// 练的时候在别处把模板改成一样的了，就没有这一条；没选的部分不盖掉
    func testComparesWithTheTemplateAsItIsNow() throws {
        let routine = chestDay(), workout = start(routine)
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        TrainingFlow.setWeight(26, of: try entry("incline_db_bench", workout).sortedSets[0])
        doAll(workout)
        let items = routine.sortedItems
        items[0].take(plan("bench_press", [60, 60, 60, 60, 60], reps: 6, rest: 200))
        items[2].take(plan("lateral_raise", [12, 12, 12], reps: 20))
        let diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.filter { $0.kind != .weight }, [], "模板已经是 5 组")
        let incline = try XCTUnwrap(diff.changes.first { $0.title == (try? exercise("incline_db_bench"))?.displayName })
        XCTAssertEqual(text(diff.applying([incline.id])), ["bench_press 60×6 60×6 60×6 60×6 60×6", "incline_db_bench 26×8 26×8 26×8", "lateral_raise 12×20 12×20 12×20"])
        XCTAssertEqual(diff.applying([incline.id])[0].plan.restSeconds, 200)
    }

    func testExerciseMissingFromTheTemplateIsLeftAlone() throws {
        let routine = chestDay(), workout = start(routine)
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        let cable = WorkoutService.add(try exercise("triceps_pushdown"), to: workout, sets: 2, in: context)
        doAll(workout)
        XCTAssertEqual(cable.sortedSets.count, 2)
        // 练的时候在别处删了卧推，又自己加了绳索下压
        RoutineService.remove(routine.sortedItems[0], from: routine, in: context)
        RoutineService.add(try exercise("triceps_pushdown"), plan("triceps_pushdown", [30]), to: routine, in: context)
        XCTAssertEqual(try diff(workout, routine).changes, [])
    }

    /// 动作已经从动作库里没了的那一项，更新时不会跟着丢
    func testItemsWithoutAnExerciseAreKept() throws {
        let routine = chestDay(), workout = start(routine)
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        doAll(workout)
        let ask = ask()
        ask.finished(try XCTUnwrap(end(workout)))
        routine.sortedItems[2].exercise = nil
        XCTAssertTrue(ask.ask(in: context))
        ask.update(in: context)
        XCTAssertEqual(routine.sortedItems.count, 3)
        XCTAssertEqual(routine.sortedItems[2].planned.sets.count, 3)
        XCTAssertEqual(routine.sortedItems[0].sets, 5)
    }

    // MARK: 什么时候问

    private func changed(_ routine: Routine) throws -> TemplateFacts {
        let workout = start(routine)
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        doAll(workout)
        return try XCTUnwrap(end(workout))
    }

    func testAsksOnceEvenAfterReopening() throws {
        let file = "test-template-\(UUID().uuidString).json", facts = try changed(chestDay())
        TemplateAsk(file: file).finished(facts)
        // 在手表上结束的，手机下次打开
        let opened = TemplateAsk(file: file)
        XCTAssertEqual(opened.pending, facts)
        XCTAssertTrue(opened.ask(in: context))
        // 这一页开着时退出了 App
        let again = TemplateAsk(file: file)
        XCTAssertNil(again.pending)
        XCTAssertFalse(again.ask(in: context))
        XCTAssertFalse(AccountFiles.exists(file))
    }

    func testStopsAskingWhenItIsTooLate() throws {
        let routine = chestDay(), facts = try changed(routine)
        func asks(_ facts: TemplateFacts, now: Date? = nil) -> Bool {
            let ask = ask()
            ask.finished(facts)
            return ask.ask(in: context, now: now ?? facts.endedAt.addingTimeInterval(60))
        }
        XCTAssertTrue(asks(facts))
        XCTAssertTrue(asks(facts, now: facts.endedAt.addingTimeInterval(86000)))
        XCTAssertFalse(asks(facts, now: facts.endedAt.addingTimeInterval(86401)), "过了一天")
        // 从「健康」读来的散步不算下一次训练
        let walk = Workout(name: "散步", startedAt: facts.endedAt.addingTimeInterval(600))
        (walk.source, walk.endedAt) = ("health", walk.startedAt.addingTimeInterval(600))
        context.insert(walk)
        XCTAssertTrue(asks(facts))
        let next = Workout(name: "自由训练", startedAt: facts.endedAt.addingTimeInterval(700))
        context.insert(next)
        XCTAssertFalse(asks(facts), "已经又练了一次")
        context.delete(next)
        try context.save()
        XCTAssertTrue(asks(facts))
        RoutineService.delete(routine, in: context)
        XCTAssertFalse(asks(facts), "模板已经删掉")
    }

    func testDeletedWorkoutAndNextStartDropIt() throws {
        let routine = chestDay(), facts = try changed(routine)
        XCTAssertNotNil(TemplateAsk.shared.pending)
        // 开始下一次训练，上一次的就不再问
        _ = WorkoutService.start(routine: nil, in: context)
        XCTAssertNil(TemplateAsk.shared.pending)
        for workout in try context.fetch(FetchDescriptor<Workout>()) { context.delete(workout) }
        try context.save()
        let ask = ask()
        ask.finished(facts)
        XCTAssertFalse(ask.ask(in: context), "那次训练已经删掉")
    }

    func testDeclineLeavesTheTemplate() throws {
        let routine = chestDay(), before = text(routine), ask = ask()
        ask.finished(try changed(routine))
        XCTAssertTrue(ask.ask(in: context))
        ask.decline()
        XCTAssertNil(ask.asking)
        XCTAssertNil(ask.notice)
        XCTAssertEqual(text(routine), before)
    }

    func testUndo() throws {
        let routine = chestDay(), before = routine.sortedItems.map(\.planned), ask = ask()
        func update() throws {
            let workout = start(routine)
            WorkoutService.replace(try entry("bench_press", workout), with: try exercise("db_bench"), in: workout, context: context)
            WorkoutService.remove(try entry("lateral_raise", workout), from: workout, in: context)
            WorkoutService.add(try exercise("triceps_pushdown"), to: workout, in: context)
            doAll(workout)
            ask.finished(try XCTUnwrap(end(workout)))
            XCTAssertTrue(ask.ask(in: context))
            ask.update(in: context)
        }
        try update()
        XCTAssertEqual(ask.notice?.canUndo, true)
        XCTAssertEqual(routine.sortedItems.count, 3)
        ask.undo()
        XCTAssertTrue(routine.sortedItems.map(\.planned).isSame(as: before))
        XCTAssertEqual(ask.notice?.canUndo, false)
        // 更新以后又手动改过，撤销不能把它冲掉
        try update()
        routine.sortedItems[0].take(plan("db_bench", [40]))
        let edited = text(routine)
        ask.undo()
        XCTAssertEqual(text(routine), edited)
        XCTAssertEqual(ask.notice?.text, "模板后来又改过，没有撤销")
    }

    func testUnderstandsAnswers() {
        for text in ["更新", "更新吧", "好的", "可以", "嗯，更新模板", "全部更新", "update", "Yes", "update it", "yes, update the template"] { XCTAssertEqual(TemplateAsk.understand(text), true, text) }
        for text in ["不改", "这次不改", "不用了", "不要更新", "先不改了", "算了", "no", "No thanks", "don't update", "not this time", "skip"] { XCTAssertEqual(TemplateAsk.understand(text), false, text) }
        for text in ["今天练什么", "卧推 60 公斤", "", "what's next"] { XCTAssertNil(TemplateAsk.understand(text), text) }
    }

    // MARK: 手表、备份和同步

    /// 只用手表练的：加了一组、改了重量、跳过一个动作、加了一个动作
    func testWatchWorkout() throws {
        let routine = chestDay()
        let library = WatchLibraryBuilder.make(in: context)
        var record = WatchWorkout(plan: library.routines.first { $0.id == routine.id }, library: library, at: clock)
        XCTAssertEqual(record.routineID, routine.id)
        XCTAssertEqual(record.entries[0].began, SetCount(work: 4))
        record.entries[0].sets.append(try XCTUnwrap(record.newSet(for: record.entries[0].id)))
        for i in record.entries[1].sets.indices { record.entries[1].sets[i].values.weightKg = 26 }
        record.entries[2].isSkipped = true
        _ = record.add(try XCTUnwrap(library.exercise("triceps_pushdown")))
        for i in [0, 1, 3] { for set in record.entries[i].sets { clock += 60; _ = record.setDone(true, forSet: set.id, at: clock) } }
        // 上斜最后一组没做
        _ = record.setDone(false, forSet: record.entries[1].sets[2].id, at: clock)
        record.endedAt = clock
        // 手表先去掉没做的组，再发过来
        let sent = try JSONDecoder().decode(WatchWorkout.self, from: JSONEncoder().encode(record.pruned))
        TemplateAsk.shared.drop()
        let workout = try XCTUnwrap(WatchImport.save(sent, in: context))
        XCTAssertEqual(workout.routineID, routine.id)
        let diff = TemplateDiff(try XCTUnwrap(TemplateAsk.shared.pending), routine, in: context)
        XCTAssertEqual(diff.changes.map(\.kind), [.added, .sets, .weight], "没做完的、跳过的都不算")
        XCTAssertEqual(text(diff.applying(Set(diff.changes.map(\.id)))).prefix(3), ["bench_press 60×8 60×8 60×8 60×8 60×8", "incline_db_bench 26×8 26×8 26×8", "triceps_pushdown 0×10 0×10 0×10"])
    }

    /// 旧版手表发来的没有这几项
    func testOldWatchRecordsStillRead() throws {
        var record = WatchWorkout(name: "练胸日", startedAt: clock, entries: [WatchEntry(key: "bench_press", name: "杠铃卧推", mode: "weightReps", rest: 90, sets: [WatchSet(values: .init(weightKg: 60, reps: 8), isDone: true, doneAt: clock)])])
        record.endedAt = clock
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(record), encoding: .utf8))
        XCTAssertFalse(json.contains("routineID") || json.contains("began"), "没有就不写，旧版也认得")
        TemplateAsk.shared.drop()
        let workout = try XCTUnwrap(WatchImport.save(JSONDecoder().decode(WatchWorkout.self, from: Data(json.utf8)), in: context))
        XCTAssertNil(workout.routineID)
        XCTAssertNil(TemplateAsk.shared.pending)
        let library = WatchLibraryBuilder.make(in: context)
        XCTAssertNil(WatchWorkout(plan: nil, library: library).routineID)
        XCTAssertNil(WatchWorkout(plan: WatchPlan(id: UUID(), name: "推", date: clock, items: []), library: library).routineID, "计划的训练日不是模板")
    }

    func testBackupAndSyncCarryTheTemplate() throws {
        let routine = chestDay(), workout = start(routine)
        doAll(workout)
        _ = end(workout)
        let row = BackupFile.WorkoutRow(workout, entries: [])
        XCTAssertEqual(row.routineID, routine.id)
        // 没有模板的和以前写出来一模一样，已经同步过的不会全部重传
        workout.routineID = nil
        let old = try JSONEncoder().encode(BackupFile.WorkoutRow(workout, entries: []))
        XCTAssertFalse(try XCTUnwrap(String(data: old, encoding: .utf8)).contains("routineID"))
        XCTAssertNil(try JSONDecoder().decode(BackupFile.WorkoutRow.self, from: old).routineID)

        // 同步到另一台手机
        for (id, expected) in [(UUID(), row.routineID), (UUID(), nil)] {
            var copy = row
            (copy.id, copy.routineID) = (id, expected)
            let record = SyncCoding.record(.workout, id.uuidString, copy), writer = SyncWriter(context, keys: [record.key], photoHashes: [:])
            XCTAssertNotNil(writer.apply(record.key, body: record.body, images: [:], keepsLocal: false))
            XCTAssertEqual(try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first?.routineID, expected)
        }
    }

    /// 换了手机接着练的，不记得开始时的样子，就当模板没变过
    func testWithoutTheStartRecord() throws {
        let routine = chestDay(), workout = start(routine)
        UserDefaults.standard.removeObject(forKey: "template.start")
        WorkoutService.addSet(to: try entry("bench_press", workout), in: context)
        doAll(workout)
        XCTAssertEqual(try diff(workout, routine).changes.map(\.kind), [.sets])
    }
}
