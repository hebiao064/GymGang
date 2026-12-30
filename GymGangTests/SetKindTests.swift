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
        XCTAssertEqual(TrainingFlow.total(entry), "热身 2 组，正式 3 组")
        XCTAssertEqual(entry.sortedSets.map { TrainingFlow.title($0, in: entry) }, ["热身第 1 组", "热身第 2 组", "第 1 组", "第 2 组", "第 3 组"])
        XCTAssertEqual(TrainingFlow.next(in: workout).map(TrainingFlow.position), "热身第 1 组，共 2 组", "锁屏上看得出是热身")
        WorkoutService.addSet(to: entry, in: context)
        XCTAssertEqual(TrainingFlow.total(entry), "热身 2 组，正式 4 组")
        for _ in 0..<9 { WorkoutService.removeLastSet(from: entry, in: context) }
        XCTAssertEqual(text(entry), "热60×10", "热身也算一组，减到最后剩一组")
        XCTAssertEqual(TrainingFlow.total(entry), "热身 1 组")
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
        XCTAssertEqual(text(entry), "✓60×10 热30×8 热50×5 60×10 60×10")
        XCTAssertEqual(entry.sortedSets.map(\.order), Array(0..<5))
        XCTAssertTrue(zip(added, entry.sortedSets[1...]).allSatisfy { $0 === $1 })
    }

    /// 主人的例子：五组正式组，一组没做就加两次热身。正式组还是五组，热身先加的先做，一组比一组重
    func testAddsTwoWarmupsBeforeTheFirstSet() throws {
        let (old, _) = try free("bench_press", [95, 97.5, 100, 102.5, 105])
        finish(old, daysAgo: 1)
        let (workout, entry) = try free("bench_press", [100, 100, 100, 100, 100]), work = entry.sortedSets
        // 正在填的数字
        TrainingFlow.setWeight(110, of: work[0])
        work[0].reps = 7
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热55×8 110×7 110×10 110×10 110×10 110×10")
        XCTAssertEqual(TrainingFlow.next(in: workout).map(TrainingFlow.position), "热身第 1 组，共 1 组", "马上就做它")
        XCTAssertEqual(TrainingFlow.total(entry), "热身 1 组，正式 5 组")
        let first = entry.sortedSets[0]
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热55×8 热90×5 110×7 110×10 110×10 110×10 110×10")
        XCTAssertTrue(entry.sortedSets[0] === first)
        XCTAssertEqual(TrainingFlow.next(in: workout).map(TrainingFlow.position), "热身第 1 组，共 2 组")
        XCTAssertEqual(entry.sortedSets.map { $0.kind.mark(TrainingFlow.index($0, in: entry)) }, ["热", "热", "1", "2", "3", "4", "5"])
        // 正式组还是对着上次的第 1～5 组
        XCTAssertEqual(work.map { TrainingFlow.workIndex($0, in: entry) }, [0, 1, 2, 3, 4])
        XCTAssertEqual(WorkoutService.lastSets(entry.exercise).map(\.weightKg), [95, 97.5, 100, 102.5, 105])
        // 改热身的重量，正式组不跟着变
        TrainingFlow.setWeight(50, of: first)
        XCTAssertEqual(text(entry), "热50×8 热90×5 110×7 110×10 110×10 110×10 110×10")

        // 做完：每组热身和正式组一样休息，热身不算总重量和新纪录
        for i in 0..<6 {
            XCTAssertTrue(TrainingFlow.next(in: workout)?.set === entry.sortedSets[i])
            WorkoutService.setCompleted(entry.sortedSets[i], true, timer: timer)
            XCTAssertEqual(WorkoutService.restAfter(entry.sortedSets[i]), entry.restSeconds)
        }
        entry.sortedSets[0].weightKg = 300
        finish(workout)
        XCTAssertEqual(Stats.volume(workout.completedSets.map(\.record)), 110 * 47)
        let records = WorkoutPR.detect(mode: .weightReps, current: entry.sortedSets.map(\.values), history: old.completedSets.map(\.values))
        XCTAssertEqual(records.first { $0.kind == .weight }?.value, 110)
        XCTAssertEqual(WorkoutService.lastSets(entry.exercise).map(\.weightKg), [110, 110, 110, 110, 110])
        XCTAssertEqual(MomentCard(workout, until: Date()).listed?.moves.map(\.warmupSets), [2])
    }

    /// 做完一组正式组才想起来：做完的不动，热身插在第 2 组，正式组还是对着上次的第 2 组
    func testAddsAWarmupHalfway() throws {
        let (workout, entry) = try free("bench_press", [60, 60, 60, 60, 60]), work = entry.sortedSets
        WorkoutService.setCompleted(work[0], true, timer: timer)
        let at = work[0].completedAt
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "✓60×10 热30×8 60×10 60×10 60×10 60×10")
        XCTAssertTrue(entry.sortedSets[0] === work[0])
        XCTAssertEqual(work[0].completedAt, at)
        XCTAssertEqual(TrainingFlow.next(in: workout).map(TrainingFlow.position), "热身第 1 组，共 1 组")
        XCTAssertEqual(entry.sortedSets.map { TrainingFlow.title($0, in: entry) }, ["第 1 组", "热身第 1 组", "第 2 组", "第 3 组", "第 4 组", "第 5 组"])
        XCTAssertEqual(work.map { TrainingFlow.workIndex($0, in: entry) }, [0, 1, 2, 3, 4])
        // 热身做完再加一组：接在做完的后面，比它重一档
        WorkoutService.setCompleted(entry.sortedSets[1], true, timer: timer)
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "✓60×10 ✓热30×8 热50×5 60×10 60×10 60×10 60×10")
    }

    /// 超级组里加：热身先做完，再接着轮，两个动作还是第 1 组对第 1 组
    func testAddsWarmupsInASuperset() throws {
        func walk(_ workout: Workout, _ steps: Int) throws -> [String] {
            try (0..<steps).map { _ in
                let step = try XCTUnwrap(TrainingFlow.next(in: workout)), name = step.entry === workout.sortedEntries[0] ? "A" : "B"
                (step.set.isCompleted, step.set.completedAt) = (true, Date())
                let rests = WorkoutService.restAfter(step.set) != nil
                return "\(name)\(TrainingFlow.workIndex(step.set, in: step.entry).map { "\($0 + 1)" } ?? "热")\(rests ? "·" : "")"
            }
        }
        func start() throws -> Workout {
            let (workout, _) = try free("bench_press", [60, 60, 60])
            WorkoutService.add(try exercise("squat"), to: workout, sets: 3, in: context)
            WorkoutService.group(workout.sortedEntries, in: workout)
            return workout
        }
        var workout = try start()
        WorkoutService.addWarmups(to: workout.sortedEntries[0], in: context)
        WorkoutService.addWarmups(to: workout.sortedEntries[0], in: context)
        XCTAssertEqual(try walk(workout, 8), ["A热·", "A热·", "A1", "B1·", "A2", "B2·", "A3", "B3"])

        workout = try start()
        XCTAssertEqual(try walk(workout, 2), ["A1", "B1·"])
        WorkoutService.addWarmups(to: workout.sortedEntries[0], in: context)
        XCTAssertEqual(try walk(workout, 5), ["A热·", "A2", "B2·", "A3", "B3"])

        // 轮到第二个动作时给它加
        workout = try start()
        XCTAssertEqual(try walk(workout, 3), ["A1", "B1·", "A2"])
        WorkoutService.addWarmups(to: workout.sortedEntries[1], in: context)
        XCTAssertEqual(try walk(workout, 4), ["B热·", "B2·", "A3", "B3"])

        // 两个都有热身：热身也一个一组
        workout = try start()
        for entry in workout.sortedEntries { WorkoutService.addWarmups(2, to: entry, in: context) }
        XCTAssertEqual(try walk(workout, 6), ["A热", "B热·", "A热", "B热·", "A1", "B1·"])
    }

    /// 上次做过热身就照上次的，多出来的再推算；上次的热身比这次正式组还重就不用
    func testWarmupsFollowLastTime() throws {
        let (old, before) = try free("bench_press", [30, 60, 60])
        before.sortedSets[0].kind = .warmup
        before.sortedSets[0].reps = 12
        finish(old, daysAgo: 1)
        var (_, entry) = try free("bench_press", [100, 100])
        WorkoutService.addWarmups(2, to: entry, in: context)
        XCTAssertEqual(text(entry), "热30×12 热50×8 100×10 100×10")
        (_, entry) = try free("bench_press", [30, 30])
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热20×8 30×10 30×10")
    }

    /// 推算不出来就空着，不抄正式组的
    func testUnknownWarmupStaysEmpty() throws {
        var (_, entry) = try free("bench_press", [0, 0])
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热0×8 0×10 0×10")
        (_, entry) = try free("bench_press", [20, 20])
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热0×8 20×10 20×10", "空杆就是正式组，没有更轻的")
        (_, entry) = try free("pull_up", [10, 10])
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热0×0 10×10 10×10")
        // 前一组是整组改成热身、重量没动的，不拿它往上推
        (_, entry) = try free("bench_press", [100, 100, 100])
        entry.sortedSets[0].kind = .warmup
        WorkoutService.addWarmups(to: entry, in: context)
        XCTAssertEqual(text(entry), "热100×10 热50×8 100×10 100×10")
    }

    /// 主人的例子：75 公斤正式，先 40×8 再 60×5，往后不超过九成；都是好挂的重量，一组比一组重
    func testNextWarmupClimbs() {
        func next(_ before: [Double], _ work: Double, step: Double = 5, min: Double = 20) -> String? { WarmupPlan.next(after: before.map { SetValues(weightKg: $0, reps: 5, kind: .warmup) }, workKg: work, stepKg: step, minKg: min).map { "\(SetValues.number($0.weightKg))×\($0.reps)" } }
        XCTAssertEqual(next([], 75), "40×8")
        XCTAssertEqual(next([40], 75), "60×5")
        XCTAssertEqual(next([40, 60], 75), "65×3")
        XCTAssertEqual(next([40, 60, 65], 75), "67.5×3", "大档用完了，细一档")
        XCTAssertEqual(next([40, 60, 65, 67.5], 75), "67.5×5", "到九成就停")
        XCTAssertEqual(next([50], 100), "80×5", "自己改过重量的，接着它往上")
        XCTAssertEqual(next([97.5], 100), "90×3", "填得比九成还重，下一组也不跟着超")
        XCTAssertEqual(next([], 22.5, step: 2.5, min: 0), "12.5×8")
        XCTAssertEqual(next([12.5], 22.5, step: 2.5, min: 0), "17.5×5")
        XCTAssertEqual(next([], 25), "20×8", "不低于空杠")
        XCTAssertNil(next([], 0))
        XCTAssertNil(next([], 20))
        // 从多重开始都一样：每加一组都更重，不超过九成，也不低于空杠
        for work in stride(from: 25.0, through: 200, by: 2.5) {
            var before: [SetValues] = []
            while let new = WarmupPlan.next(after: before, workKg: work, minKg: 20), new.weightKg > before.last?.weightKg ?? 0 {
                XCTAssertTrue(new.weightKg >= 20 && (new.weightKg <= work * 0.9 + 0.01 || before.isEmpty && new.weightKg == 20), "\(work) \(new.weightKg)")
                before.append(new)
            }
            XCTAssertGreaterThan(before.count, 0, "\(work)")
        }
    }

    /// 磅的也凑成好挂的：165 磅先 85 再 135
    func testWarmupsInPounds() throws {
        UserDefaults.standard.set("lb", forKey: Pref.unit)
        let lb = WeightUnit.lb.toKg, (_, entry) = try free("bench_press", [lb(165), lb(165)])
        WorkoutService.addWarmups(3, to: entry, in: context)
        XCTAssertEqual(entry.sortedSets.map { WeightUnit.lb.number($0.weightKg) }, ["85", "135", "145", "165", "165"])
    }

    /// 菜单里写着的，就是加进去的
    func testPreviewMatches() throws {
        let (_, entry) = try free("bench_press", [75, 75])
        for expected in ["40×8", "60×5", "65×3"] {
            let shown = WorkoutService.nextWarmup(for: entry, last: [])
            XCTAssertEqual(shown.text(.weightReps, unit: .kg), expected)
            XCTAssertEqual(WorkoutService.addWarmups(to: entry, in: context).map(\.values), [shown])
        }
    }

    /// 递减、力竭也占一个号；历史和训练中写的一样
    func testMarks() {
        let kinds: [SetKind] = [.warmup, .warmup, .normal, .drop, .warmup, .failure]
        XCTAssertEqual(kinds.indices.map { kinds[$0].mark(SetKind.number($0, in: kinds)) }, ["热", "热", "1", "2减", "热", "3竭"])
        XCTAssertEqual(kinds.indices.map { kinds[$0].spoken(SetKind.number($0, in: kinds)) }, ["热身第 1 组", "热身第 2 组", "第 1 组", "第 2 组，递减组", "热身第 3 组", "第 3 组，力竭组"])
    }

    /// 休息时加热身：倒计时不停，锁屏上写的接下来跟着换
    func testAddingWhileRestingKeepsTheClock() throws {
        let (workout, entry) = try free("bench_press", [60, 60, 60])
        WorkoutService.setCompleted(entry.sortedSets[0], true, timer: timer)
        let end = try XCTUnwrap(timer.current?.end)
        WorkoutService.addWarmups(to: entry, in: context)
        let step = try XCTUnwrap(TrainingFlow.next(in: workout))
        timer.retitle(step.entry.title, next: TrainingFlow.position(step))
        XCTAssertEqual(timer.current?.end, end)
        XCTAssertEqual(timer.current?.next, "热身第 1 组，共 1 组")
    }

    /// 按模版练，加了两组热身：只问热身，正式组的组数和重量不变
    func testTemplateAsksOnlyForWarmups() throws {
        let (workout, routine, sets) = try start([60, 62.5, 65, 67.5, 70].map { PlannedSet(reps: 8, weightKg: $0) })
        WorkoutService.addWarmups(to: workout.sortedEntries[0], in: context)
        sets[0].isCompleted = true
        WorkoutService.addWarmups(to: workout.sortedEntries[0], in: context)
        workout.sortedEntries[0].sortedSets.forEach { $0.isCompleted = true }
        let diff = try diff(workout, routine)
        XCTAssertEqual(diff.changes.map(\.kind), [.warmups], "\(diff.changes)")
        XCTAssertEqual(diff.applying(Set(diff.changes.map(\.id))).map { $0.plan.sets.filter { $0.kind != .warmup }.map(\.weightKg) }, [[60, 62.5, 65, 67.5, 70]])
        XCTAssertEqual(diff.applying(Set(diff.changes.map(\.id))).map { $0.plan.sets.count }, [7])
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
            XCTAssertEqual(SpokenKind.added(said)?.count, count, said)
            XCTAssertEqual(SpokenKind.added(said)?.rest, "", said)
        }
        for said in ["加一组热身 40 公斤 10 个", "加一组热身组，40公斤10个", "加一组40公斤10个的热身", "再加两组热身，每组40公斤10个", "add a warm-up set 40 kilos 10 reps", "add a warm-up set, 40 kg for 10 reps"] {
            XCTAssertEqual(SpokenKind.added(said).map { SpokenSetParser.isOneSet($0.rest) }, true, said)
        }
        for said in ["加一组热身动作", "加 5 公斤热身", "加一组热身，然后深蹲 60 公斤 8 个"] { XCTAssertFalse(SpokenKind.added(said).map { $0.rest.isEmpty || SpokenSetParser.isOneSet($0.rest) } ?? false, said) }
        for said in ["热身加 5 公斤", "加一组60公斤", "加五十组热身", "add a set"] { XCTAssertNil(SpokenKind.added(said)?.count, said) }
    }
}
