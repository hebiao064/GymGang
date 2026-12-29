import SwiftData
import XCTest
@testable import GymGang

/// 训练中换组类型：只换类型，总组数、重量、次数都不动；换完以后各处都按热身组的规矩算
@MainActor
final class SetKindTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let timer = RestTimer(defaults: UserDefaults(suiteName: "set-kind-tests")!)
    private var unit: String?

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
        unit = UserDefaults.standard.string(forKey: Pref.unit)
        UserDefaults.standard.set("kg", forKey: Pref.unit)
    }
    override func tearDown() async throws {
        timer.stop()
        VoiceLogger.shared.choose(nil)
        TemplateAsk.shared.drop()
        UserDefaults.standard.set(unit, forKey: Pref.unit)
        UserDefaults(suiteName: "set-kind-tests")?.removePersistentDomain(forName: "set-kind-tests")
    }

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }
    /// 「✓热40×10 60×8」
    private func text(_ entry: WorkoutEntry) -> String {
        entry.sortedSets.map { "\($0.isCompleted ? "✓" : "")\($0.kind.badge ?? "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ")
    }
    private func free(_ key: String = "bench_press", _ weights: [Double] = [60, 60, 60, 60, 60]) throws -> (Workout, WorkoutEntry) {
        let workout = WorkoutService.start(routine: nil, in: context), entry = WorkoutService.add(try exercise(key), to: workout, sets: weights.count, in: context)
        for (set, kg) in zip(entry.sortedSets, weights) { (set.weightKg, set.reps) = (kg, 10) }
        return (workout, entry)
    }
    private func finish(_ workout: Workout, daysAgo: Double = 0) {
        workout.sortedEntries.flatMap(\.sortedSets).forEach { ($0.isCompleted, $0.completedAt) = (true, Date()) }
        WorkoutService.finish(workout, in: context)
        workout.startedAt -= daysAgo * 86400
    }

    // MARK: 总组数

    /// 主人要的：加减的是总组数，换成热身总数不变，标题、小块、加减组是同一个数
    func testWarmupsCountInTheTotal() throws {
        let (workout, entry) = try free()
        for set in entry.sortedSets.prefix(2) { set.kind = .warmup }
        XCTAssertEqual(text(entry), "热60×10 热60×10 60×10 60×10 60×10", "只换类型，重量和次数不动")
        XCTAssertEqual(TrainingFlow.total(entry), "共 5 组")
        XCTAssertEqual(entry.sortedSets.map { TrainingFlow.title($0, in: entry) }, ["第 1 组", "第 2 组", "第 3 组", "第 4 组", "第 5 组"])
        XCTAssertEqual(TrainingFlow.next(in: workout).map(TrainingFlow.position), "第 1 组，共 5 组 · 热身组", "锁屏上看得出是热身")
        WorkoutService.addSet(to: entry, in: context)
        XCTAssertEqual(TrainingFlow.total(entry), "共 6 组")
        for _ in 0..<9 { WorkoutService.removeLastSet(from: entry, in: context) }
        XCTAssertEqual(text(entry), "热60×10", "热身也算一组，减到最后剩一组")
        XCTAssertNil(TrainingFlow.removable(entry))
    }

    /// 做完的不减，热身没做的可以减
    func testRemovesUnfinishedWarmup() throws {
        let (_, entry) = try free("bench_press", [60, 60, 60])
        entry.sortedSets[0].isCompleted = true
        entry.sortedSets[2].isCompleted = true
        entry.sortedSets[1].kind = .warmup
        XCTAssertTrue(TrainingFlow.removable(entry) === entry.sortedSets[1])
    }

    // MARK: 换了以后怎么算

    /// 上次的数据：热身组不比，第一个正式组和上次第一个正式组比，夹在中间的热身也不错位
    func testComparesWorkingSetsOnly() throws {
        let (_, entry) = try free()
        let sets = entry.sortedSets
        func at() -> [Int?] { sets.map { TrainingFlow.workIndex($0, in: entry) } }
        XCTAssertEqual(at(), [0, 1, 2, 3, 4])
        sets[0].kind = .warmup
        XCTAssertEqual(at(), [nil, 0, 1, 2, 3])
        sets[2].kind = .warmup
        sets[3].kind = .drop
        XCTAssertEqual(at(), [nil, 0, nil, 1, 2])
    }

    /// 热身的重量改了，正式组不跟着变
    func testWarmupWeightStaysOnItsOwn() throws {
        let (_, entry) = try free()
        entry.sortedSets[0].kind = .warmup
        TrainingFlow.setWeight(40, of: entry.sortedSets[0])
        XCTAssertEqual(text(entry), "热40×10 60×10 60×10 60×10 60×10")
        entry.sortedSets[1].kind = .warmup
        TrainingFlow.setWeight(50, of: entry.sortedSets[1])
        TrainingFlow.setWeight(65, of: entry.sortedSets[2])
        XCTAssertEqual(text(entry), "热40×10 热50×10 65×10 65×10 65×10")
    }

    /// 总重量、新纪录、下次的预填、朋友圈的柱子，都不把热身算成正式组
    func testNumbersLeaveWarmupsOut() throws {
        let (old, before) = try free("bench_press", [60, 60, 60])
        XCTAssertEqual(before.sortedSets.count, 3)
        finish(old, daysAgo: 2)

        let (workout, entry) = try free("bench_press", [100, 50, 62.5, 40, 62.5])
        for i in [0, 1, 3] { entry.sortedSets[i].kind = .warmup }
        finish(workout)
        XCTAssertEqual(text(entry), "✓热100×10 ✓热50×10 ✓62.5×10 ✓热40×10 ✓62.5×10", "中间夹着热身，顺序不变")
        XCTAssertEqual(Stats.volume(workout.completedSets.map(\.record)), 1250)
        let records = WorkoutPR.detect(mode: .weightReps, current: entry.sortedSets.map(\.values), history: before.sortedSets.map(\.values))
        XCTAssertEqual(records.first { $0.kind == .weight }?.value, 62.5, "热身做了 100 kg 也不算新纪录")
        XCTAssertEqual(WorkoutService.lastSets(try exercise("bench_press")).map(\.weightKg), [62.5, 62.5])
        let (_, next) = try free("squat", [80]), again = WorkoutService.add(try exercise("bench_press"), to: try XCTUnwrap(next.workout), sets: 5, in: context)
        XCTAssertEqual(text(again), "62.5×10 62.5×10 62.5×10 62.5×10 62.5×10")

        let card = MomentCard(workout, until: Date()), list = try XCTUnwrap(card.listed)
        XCTAssertEqual(list.moves.map(\.warmupSets), [3])
        XCTAssertEqual(list.moves.map(\.sets), [2])
        XCTAssertEqual(card.exercises?.first?.sets.map(\.isWarmup), [true, true, false, true, false], "明细里照练的顺序")
        let bars = SetBars.levels(try XCTUnwrap(card.exercises))[0]
        XCTAssertEqual(bars.count, 5)
        XCTAssertEqual(bars[0], 100, "热身的柱子排在前面")
        XCTAssertEqual(bars[3], bars[4])
    }

    /// 做完的组换类型：还是做完的，时间也不变
    func testFinishedSetCanChange() throws {
        let (workout, entry) = try free("bench_press", [60, 60])
        WorkoutService.setCompleted(entry.sortedSets[0], true, timer: timer)
        let at = entry.sortedSets[0].completedAt
        entry.sortedSets[0].kind = .warmup
        XCTAssertEqual(text(entry), "✓热60×10 60×10")
        XCTAssertEqual(entry.sortedSets[0].completedAt, at)
        XCTAssertTrue(TrainingFlow.next(in: workout)?.set === entry.sortedSets[1])
    }

    // MARK: 模板

    /// 模板里热身都在前：夹在中间的排到前面，一组不少
    func testSavesEverySetAsTemplate() throws {
        let (workout, entry) = try free("bench_press", [60, 40, 60, 50, 60])
        for i in [1, 3] { entry.sortedSets[i].kind = .warmup }
        entry.sortedSets[4].kind = .failure
        for (i, set) in entry.sortedSets.enumerated() { set.reps = i + 1 }
        let item = try XCTUnwrap(WorkoutService.saveAsRoutine(workout, name: "推日", in: context).sortedItems.first)
        XCTAssertEqual([item.warmupSets, item.sets], [2, 3])
        XCTAssertEqual(item.planned.sets.map(\.reps), [2, 4, 1, 3, 5])
        XCTAssertEqual(item.planned.sets.map(\.kind), [.warmup, .warmup, .normal, .normal, .normal])
    }

    private func diff(_ workout: Workout, _ routine: Routine) throws -> TemplateDiff {
        TemplateAsk.shared.drop()
        WorkoutService.finish(workout, in: context)
        return TemplateDiff(try XCTUnwrap(TemplateAsk.shared.pending), routine, in: context)
    }
    private func start(_ sets: [PlannedSet]) throws -> (Workout, Routine, [SetEntry]) {
        let routine = RoutineService.create(name: "推日", items: [PlannedExercise("bench_press", sets: sets)], in: context), workout = WorkoutService.start(routine: routine, in: context)
        return (workout, routine, workout.sortedEntries[0].sortedSets)
    }
    private func text(_ plan: PlannedExercise) -> String { plan.sets.map { "\($0.kind.badge ?? "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ") }

    /// 模板 5 组，把前两组改成热身：问的是「热身 2 组、正式 3 组」，都选上还是 5 组
    func testTemplateAsksForBoth() throws {
        let (workout, routine, sets) = try start(Array(repeating: PlannedSet(reps: 8, weightKg: 60), count: 5))
        for (set, kg) in zip(sets, [30.0, 45]) { (set.kind, set.weightKg) = (.warmup, kg) }
        sets.forEach { $0.isCompleted = true }
        let diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.map(\.kind), [.sets, .warmups], "\(diff.changes)")
        XCTAssertEqual(diff.applying(Set(diff.changes.map(\.id))).map { text($0.plan) }, ["热0×8 热0×8 60×8 60×8 60×8"])
    }

    /// 改成热身却没做，不能说「少了一组」：那样更新完模板就凭空少一组
    func testUndoneRetagIsNotALoss() throws {
        let plan = Array(repeating: PlannedSet(reps: 8, weightKg: 60), count: 4)
        var (workout, routine, sets) = try start(plan)
        sets[3].kind = .warmup
        sets.prefix(3).forEach { $0.isCompleted = true }
        XCTAssertEqual(try diff(workout, routine).changes, [])
        // 反过来：模板里的热身改成正式，也没做
        (workout, routine, sets) = try start([PlannedSet(reps: 8, kind: .warmup), PlannedSet(reps: 8, kind: .warmup)] + plan)
        sets[1].kind = .normal
        for i in [0, 2, 3, 4, 5] { sets[i].isCompleted = true }
        XCTAssertEqual(try diff(workout, routine).changes, [])
        // 递减、力竭在模板里都是正式组
        (workout, routine, sets) = try start(plan)
        (sets[2].kind, sets[3].kind) = (.drop, .failure)
        sets.forEach { $0.isCompleted = true }
        XCTAssertEqual(try diff(workout, routine).changes, [])
    }

    // MARK: 换动作、加热身

    /// 换成别的动作：组数、顺序、类型都留着，热身重量按新动作推算
    func testReplacingKeepsWarmups() throws {
        let (old, _) = try free("squat", [100, 100, 100])
        finish(old, daysAgo: 1)
        let (workout, entry) = try free()
        for i in [0, 2] { entry.sortedSets[i].kind = .warmup }
        let new = WorkoutService.replace(entry, with: try exercise("squat"), in: workout, context: context)
        XCTAssertEqual(text(new), "热40×10 100×10 热80×10 100×10 100×10")
    }

    func testAddsWarmupsBeforeWorkingSets() throws {
        let (_, entry) = try free("bench_press", [60, 60, 60])
        entry.sortedSets[0].isCompleted = true
        let added = WorkoutService.addWarmups(2, to: entry, in: context)
        XCTAssertEqual(text(entry), "✓60×10 热25×10 热47.5×10 60×10 60×10")
        XCTAssertEqual(entry.sortedSets.map(\.order), Array(0..<5))
        XCTAssertTrue(zip(added, entry.sortedSets[1...]).allSatisfy { $0 === $1 })
    }

    // MARK: 手表

    /// 在手表上只换类型，手机这边跟着换，别的组不动
    func testWatchChangesOnlyTheKind() throws {
        let sets = (0..<3).map { _ in WatchSet(values: WatchValues(weightKg: 60, reps: 10)) }
        var workout = WatchWorkout(name: "x", startedAt: Date(), entries: [WatchEntry(key: "bench_press", name: "杠铃卧推", mode: "weightReps", rest: 60, sets: sets)])
        var values = sets[0].values
        values.kind = "warmup"
        let changed = workout.setValues(values, forSet: sets[0].id, at: Date())
        XCTAssertEqual(changed.map(\.id), [sets[0].id])
        XCTAssertEqual(workout.entries[0].sets.map(\.values.kind), ["warmup", "normal", "normal"])
        XCTAssertEqual(values.setValues, SetValues(weightKg: 60, reps: 10, kind: .warmup))
    }
}

/// 只说这组是什么类型的话
final class SpokenKindTests: XCTestCase {
    private func check(_ said: String, _ kind: SetKind, _ which: SpokenKind.Which, line: UInt = #line) {
        guard let read = SpokenKind.read(said) else { return XCTFail("没听懂：\(said)", line: line) }
        XCTAssertEqual(read.kind, kind, said, line: line)
        XCTAssertEqual(read.which, which, said, line: line)
    }

    func testThisSet() {
        for said in ["这组是热身", "这组是热身组", "这一组是热身。", "热身", "热身组", "改成热身", "改成热身组", "把这组改成热身组", "这组算热身", "这组当热身做", "这组先热身", "下一组是热身", "现在这组是热身", "帮我把这组标记成热身组吧", "这组是热声",
                     "this is a warm-up", "this is a warm up set", "warm-up set", "make this a warmup set", "mark this set as warm-up", "this set is a warm up", "change it to a warm-up set"] { check(said, .warmup, .now) }
        for said in ["这组是递减组", "改成递减", "this is a drop set"] { check(said, .drop, .now) }
        for said in ["这组是力竭组", "改成力竭组", "make it a failure set"] { check(said, .failure, .now) }
        for said in ["这组是正式组", "改回正式组", "这组不是热身", "不算热身", "正式组", "this is a working set", "this isn't a warm-up", "this is not a warm-up set"] { check(said, .normal, .now) }
    }

    func testOtherSets() {
        for said in ["上一组是热身", "刚才那组是热身", "上组算热身", "刚做完的那组是热身组", "the last set was a warm-up", "that was a warm-up", "that was a warm up set"] { check(said, .warmup, .last) }
        for said in ["第一组是热身", "第1组改成热身", "第 1 组是热身组", "the first set is a warm-up", "set 1 is a warm-up"] { check(said, .warmup, .numbers([1])) }
        for said in ["前两组是热身", "前2组都改成热身", "第一组和第二组是热身", "第一、二组是热身", "the first two sets are warm-ups", "sets 1 and 2 are warm-ups"] { check(said, .warmup, .numbers([1, 2])) }
        check("第四组改成递减", .drop, .numbers([4]))
    }

    /// 说了重量、次数，或者还有别的意思，都不归这里管
    func testLeavesOthersAlone() {
        for said in ["热身40公斤10个", "热身做完了", "开始热身", "热身之后再做卧推", "卧推热身", "热身两组", "这组力竭了", "做到力竭", "上次热身多重", "这组是", "休息", "不是", "不是正式组", "warm up with 40 kilos", "drop the weight", "this set is heavy", "普通", "drop"] {
            XCTAssertNil(SpokenKind.read(said), said)
        }
    }

    func testAdds() {
        for (said, count) in [("加一组热身", 1), ("加热身组", 1), ("加热身", 1), ("再加两组热身", 2), ("给我加两组热身组吧", 2), ("加个热身", 1), ("加 3 组热身", 3), ("add a warm-up set", 1), ("add two warm-up sets", 2), ("please add a warmup", 1)] {
            XCTAssertEqual(SpokenKind.added(said), count, said)
        }
        for said in ["加一组", "加一组热身动作", "热身加 5 公斤", "加一组60公斤", "加五十组热身", "add a set"] { XCTAssertNil(SpokenKind.added(said), said) }
    }
}
