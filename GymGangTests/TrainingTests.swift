import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class TrainingTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }

    /// 建一次已完成的训练：每个动作若干组（重量, 次数）
    @discardableResult
    private func finished(_ name: String, daysAgo: Double, _ items: [(String, [(Double, Int)])]) throws -> Workout {
        let workout = Workout(name: name, startedAt: Date().addingTimeInterval(-daysAgo * 86400))
        context.insert(workout)
        for (key, sets) in items {
            let entry = WorkoutService.add(try exercise(key), to: workout, sets: sets.count, in: context)
            for (set, value) in zip(entry.sortedSets, sets) {
                set.weightKg = value.0
                set.reps = value.1
                set.isCompleted = true
                set.completedAt = workout.startedAt.addingTimeInterval(600)
            }
        }
        WorkoutService.finish(workout, in: context, at: workout.startedAt.addingTimeInterval(3600))
        return workout
    }

    // MARK: - 纯计算

    func testWarmupPlan() {
        let sets = WarmupPlan.sets(workKg: 100, minKg: 20)
        XCTAssertEqual(sets.map(\.weightKg), [40, 60, 80])
        XCTAssertEqual(sets.map(\.reps), [10, 6, 3])
        XCTAssertTrue(sets.allSatisfy { $0.kind == .warmup })
        // 不低于空杠，且逐档递增
        XCTAssertEqual(WarmupPlan.sets(workKg: 40, minKg: 20).map(\.weightKg), [20, 25, 32.5])
        // 与正式重量一样或更重的档位不要
        XCTAssertEqual(WarmupPlan.sets(workKg: 20, minKg: 20), [])
        XCTAssertEqual(WarmupPlan.sets(workKg: 2.5).map(\.weightKg), [])
        XCTAssertEqual(WarmupPlan.sets(workKg: 0), [])

        // 计划里没写重量的热身组：一组取一半，三组 40/60/80%，不低于空杠也不高于正式重量
        XCTAssertEqual(WarmupPlan.weight(workKg: 100, index: 0, count: 1), 50)
        XCTAssertEqual((0..<3).map { WarmupPlan.weight(workKg: 100, index: $0, count: 3) }, [40, 60, 80])
        XCTAssertEqual(WarmupPlan.weight(workKg: 30, index: 0, count: 2, minKg: 20), 20)
        XCTAssertEqual(WarmupPlan.weight(workKg: 15, index: 0, count: 1, minKg: 20), 15)
        XCTAssertEqual(WarmupPlan.weight(workKg: 0, index: 0, count: 1, minKg: 20), 0)
    }

    func testPlateCalculator() {
        XCTAssertEqual(PlateCalculator.solve(target: 100, bar: 20, plates: PlateCalculator.kgPlates), .init(perSide: [25, 15], total: 100))
        XCTAssertEqual(PlateCalculator.solve(target: 62.5, bar: 20, plates: PlateCalculator.kgPlates), .init(perSide: [20, 1.25], total: 62.5))
        XCTAssertEqual(PlateCalculator.solve(target: 20, bar: 20, plates: PlateCalculator.kgPlates), .init(perSide: [], total: 20))
        XCTAssertNil(PlateCalculator.solve(target: 15, bar: 20, plates: PlateCalculator.kgPlates))
        XCTAssertNil(PlateCalculator.solve(target: .infinity, bar: 20, plates: PlateCalculator.kgPlates))
        // 从大到小硬凑会得到 20 + 剩 10，应当改用两片 15
        XCTAssertEqual(PlateCalculator.solve(target: 80, bar: 20, plates: [20, 15]), .init(perSide: [15, 15], total: 80))
        // 凑不出来时取不超过目标的最大值
        XCTAssertEqual(PlateCalculator.solve(target: 63, bar: 20, plates: [20, 10, 5]), .init(perSide: [20], total: 60))
        XCTAssertEqual(PlateCalculator.solve(target: 63, bar: 20, plates: []), .init(perSide: [], total: 20))
        // 磅换算成 kg 存储后有误差，仍要得到整数结果
        let target = WeightUnit.lb.fromKg(WeightUnit.lb.toKg(225))
        XCTAssertEqual(PlateCalculator.solve(target: target, bar: 45, plates: PlateCalculator.lbPlates), .init(perSide: [45, 45], total: 225))
    }

    func testSupersetRules() {
        XCTAssertFalse(SupersetRule.roundFinished(current: .init(done: 2, total: 3), others: [.init(done: 1, total: 3)]))
        XCTAssertTrue(SupersetRule.roundFinished(current: .init(done: 2, total: 3), others: [.init(done: 2, total: 3)]))
        XCTAssertTrue(SupersetRule.roundFinished(current: .init(done: 3, total: 4), others: [.init(done: 2, total: 2)]))
        XCTAssertEqual(SupersetRule.valid(["", "", "x", "x", "y", "z", "z"]), ["x", "z"])
        XCTAssertEqual(SupersetRule.gathered(["", "g", "a", "g", ""], group: "g"), [0, 1, 3, 2, 4])
        XCTAssertEqual(SupersetRule.gathered(["a", "b"], group: "g"), [0, 1])
    }

    func testPersonalRecords() {
        let past = [SetValues(weightKg: 80, reps: 8), SetValues(weightKg: 100, reps: 1, kind: .warmup)]
        let better = WorkoutPR.detect(mode: .weightReps, current: [SetValues(weightKg: 85, reps: 8)], history: past)
        XCTAssertEqual(better.map(\.kind), [.weight, .oneRepMax])
        XCTAssertEqual(better.first?.previous, 80)
        // 同重量多做几次只刷新 1RM；持平不算；第一次练不算
        XCTAssertEqual(WorkoutPR.detect(mode: .weightReps, current: [SetValues(weightKg: 80, reps: 10)], history: past).map(\.kind), [.oneRepMax])
        XCTAssertEqual(WorkoutPR.detect(mode: .weightReps, current: [SetValues(weightKg: 80, reps: 8)], history: past), [])
        XCTAssertEqual(WorkoutPR.detect(mode: .weightReps, current: [SetValues(weightKg: 80, reps: 8)], history: []), [])
        // 辅助重量越小越好
        XCTAssertEqual(WorkoutPR.detect(mode: .assisted, current: [SetValues(weightKg: 20, reps: 8)], history: [SetValues(weightKg: 30, reps: 8)]).map(\.kind), [.assist])
        XCTAssertEqual(WorkoutPR.detect(mode: .assisted, current: [SetValues(weightKg: 40, reps: 8)], history: [SetValues(weightKg: 30, reps: 8)]), [])
        XCTAssertEqual(WorkoutPR.detect(mode: .bodyweight, current: [SetValues(reps: 12)], history: [SetValues(reps: 10)]).map(\.kind), [.reps])
        XCTAssertEqual(WorkoutPR.detect(mode: .weightReps, current: [SetValues(reps: 12)], history: [SetValues(reps: 10)]).map(\.kind), [.reps])
        XCTAssertEqual(WorkoutPR.detect(mode: .duration, current: [SetValues(durationSeconds: 90)], history: [SetValues(durationSeconds: 60)]).map(\.kind), [.duration])
        XCTAssertEqual(WorkoutPR.detect(mode: .cardio, current: [SetValues(durationSeconds: 1500, distanceMeters: 5000)], history: [SetValues(durationSeconds: 1800, distanceMeters: 4000)]).map(\.kind), [.distance])
    }

    func testSetText() {
        XCTAssertEqual(SetValues(weightKg: 62.5, reps: 8).text(.weightReps, unit: .kg), "62.5×8")
        XCTAssertEqual(SetValues(reps: 8).text(.bodyweight, unit: .kg), "8 次")
        XCTAssertEqual(SetValues(weightKg: 10, reps: 8).text(.bodyweight, unit: .jin), "+20×8")
        XCTAssertEqual(SetValues(durationSeconds: 75).text(.duration, unit: .kg), "1:15")
        XCTAssertEqual(SetValues(durationSeconds: 1800, distanceMeters: 5250, incline: 2).text(.cardio, unit: .kg), "30:00 · 5.25 km · 坡度 2")
        XCTAssertEqual(SetValues().text(.cardio, unit: .kg), "—")
        XCTAssertFalse(SetValues(weightKg: 60).isFilled(.weightReps))
        XCTAssertTrue(SetValues(distanceMeters: 100).isFilled(.cardio))
    }

    // MARK: - 训练流程

    func testRestWaitsForSupersetRound() throws {
        let workout = Workout(name: "x")
        context.insert(workout)
        let a = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 2, in: context)
        let middle = WorkoutService.add(try exercise("squat"), to: workout, sets: 1, in: context)
        let b = WorkoutService.add(try exercise("barbell_row"), to: workout, sets: 2, in: context)
        a.restSeconds = 60
        b.restSeconds = 120
        WorkoutService.group([a, b], in: workout)
        XCTAssertEqual(workout.sortedEntries.map(\.title), [a, b, middle].map(\.title))
        XCTAssertEqual(a.restSeconds, 120)

        func finish(_ set: SetEntry) -> Int? {
            set.isCompleted = true
            return WorkoutService.restAfter(set)
        }
        XCTAssertNil(finish(a.sortedSets[0]))
        XCTAssertEqual(finish(b.sortedSets[0]), 120)
        XCTAssertNil(finish(a.sortedSets[1]))
        XCTAssertEqual(finish(b.sortedSets[1]), 120)
        // 整个训练的最后一组做完不再休息
        XCTAssertNil(finish(middle.sortedSets[0]))

        // 组里只剩一个动作时自动拆开
        WorkoutService.remove(b, from: workout, in: context)
        XCTAssertEqual(a.supersetID, "")
    }

    func testReplaceKeepsCompletedSets() throws {
        try finished("旧", daysAgo: 3, [("db_bench", [(30, 10), (32.5, 8)])])
        let workout = Workout(name: "x")
        context.insert(workout)
        let bench = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 3, in: context)
        let squat = WorkoutService.add(try exercise("squat"), to: workout, in: context)
        bench.sortedSets[0].isCompleted = true

        let new = WorkoutService.replace(bench, with: try exercise("db_bench"), in: workout, context: context)
        XCTAssertEqual(workout.sortedEntries.map(\.title), [bench.title, new.title, squat.title])
        XCTAssertEqual(bench.sortedSets.count, 1)
        XCTAssertEqual(new.sortedSets.map(\.weightKg), [30, 32.5])

        // 一组都没做时直接换掉
        let leg = WorkoutService.replace(squat, with: try exercise("leg_press"), in: workout, context: context)
        XCTAssertEqual(workout.sortedEntries.map(\.title), [bench.title, new.title, leg.title])
        XCTAssertEqual(leg.sortedSets.count, 3)
        XCTAssertEqual(workout.sortedEntries.map(\.order), [0, 1, 2])
    }

    func testReplacementsPreferSameSubMuscle() throws {
        let bench = try exercise("bench_press")
        let all = try context.fetch(FetchDescriptor<Exercise>())
        let used = try exercise("db_bench")
        let result = WorkoutService.replacements(for: bench, in: all, excluding: [used])
        XCTAssertFalse(result.isEmpty)
        XCTAssertTrue(result.allSatisfy { $0.muscle == .chest && $0 !== bench && $0 !== used })
        let firstOther = try XCTUnwrap(result.firstIndex { $0.subMuscle != bench.subMuscle })
        XCTAssertTrue(result[firstOther...].allSatisfy { $0.subMuscle != bench.subMuscle })
    }

    func testInsertWarmupsReplacesPendingOnes() throws {
        let workout = Workout(name: "x")
        context.insert(workout)
        let entry = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 2, in: context)
        entry.sortedSets.forEach { $0.weightKg = 100 }
        WorkoutService.insertWarmups(WarmupPlan.sets(workKg: 100), into: entry, in: context)
        XCTAssertEqual(entry.sortedSets.map(\.weightKg), [40, 60, 80, 100, 100])
        entry.sortedSets[0].isCompleted = true
        WorkoutService.insertWarmups(WarmupPlan.sets(workKg: 50), into: entry, in: context)
        XCTAssertEqual(entry.sortedSets.map(\.weightKg), [40, 20, 30, 40, 100, 100])
        XCTAssertEqual(entry.sortedSets.map(\.order), Array(0..<6))
    }

    func testSaveAsRoutineFollowsLatestWeight() throws {
        let workout = Workout(name: "x")
        context.insert(workout)
        let entry = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 3, in: context)
        entry.sortedSets.forEach { $0.weightKg = 100; $0.reps = 5 }
        WorkoutService.insertWarmups(WarmupPlan.sets(workKg: 100), into: entry, in: context)
        let routine = try WorkoutService.saveAsRoutine(workout, name: "力量", in: context)
        let item = try XCTUnwrap(routine.sortedItems.first)
        XCTAssertEqual([item.sets, item.warmupSets, item.reps], [3, 3, 5])
        XCTAssertEqual(item.weightKg, 0)

        // 从模板开始时，正式组沿用上次重量，热身组按它推算
        entry.sortedSets.forEach { $0.isCompleted = true }
        WorkoutService.finish(workout, in: context)
        let next = WorkoutService.start(routine: routine, in: context)
        XCTAssertEqual(next.sortedEntries.first?.sortedSets.map(\.weightKg), [40, 60, 80, 100, 100, 100])
        XCTAssertEqual(next.sortedEntries.first?.sortedSets.map(\.kind), [.warmup, .warmup, .warmup, .normal, .normal, .normal])
    }

    func testUncheckStopsOnlyItsOwnRest() throws {
        let suite = "TrainingTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let timer = RestTimer(defaults: defaults)
        let workout = Workout(name: "x")
        context.insert(workout)
        let entry = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 3, in: context)
        entry.restSeconds = 90
        let sets = entry.sortedSets

        WorkoutService.setCompleted(sets[0], true, timer: timer)
        XCTAssertNotNil(timer.endDate)
        WorkoutService.setCompleted(sets[0], false, timer: timer)
        XCTAssertNil(timer.endDate)
        XCTAssertNil(sets[0].completedAt)

        // 取消很早以前的一组，不影响正在进行的休息
        sets[0].isCompleted = true
        sets[0].completedAt = Date().addingTimeInterval(-300)
        WorkoutService.setCompleted(sets[1], true, timer: timer)
        WorkoutService.setCompleted(sets[0], false, timer: timer)
        XCTAssertNotNil(timer.endDate)
        timer.stop()
    }

    func testSummaryComparesWithLastSameName() async throws {
        try finished("推日", daysAgo: 10, [("bench_press", [(60, 8)])])
        try finished("推日", daysAgo: 5, [("bench_press", [(70, 8)])])
        try finished("腿日", daysAgo: 2, [("squat", [(100, 5)])])
        let now = try finished("推日", daysAgo: 0.1, [("bench_press", [(75, 8), (75, 8)])])
        let totals = WorkoutSummary.Totals(now)
        XCTAssertEqual(totals.volumeKg, 1200)
        XCTAssertEqual(totals.sets, 2)
        let summary = await WorkoutSummary.load(workoutID: now.id, container: container)
        XCTAssertEqual(summary.last?.totals.volumeKg, 560)
        XCTAssertEqual(summary.records.map(\.pr.kind), [.weight, .oneRepMax])
        XCTAssertEqual(summary.records.first?.pr.previous, 70)
    }

    func testLastSetsFindsOldHistory() throws {
        try finished("推日", daysAgo: 100, [("bench_press", [(50, 8)])])
        try finished("推日", daysAgo: 90, [("bench_press", [(60, 8), (62.5, 6)])])
        for i in 0..<31 { try finished("腿日", daysAgo: Double(40 - i), [("squat", [(100 + Double(i), 5)])]) }
        XCTAssertEqual(WorkoutService.lastSets(try exercise("bench_press")).map(\.weightKg), [60, 62.5])
        XCTAssertEqual(WorkoutService.lastSets(try exercise("squat")).map(\.weightKg), [130])
        XCTAssertEqual(WorkoutService.lastSets(try exercise("leg_press")).count, 0)
    }

    // MARK: - 编辑历史

    func testDraftDoesNotTouchWorkoutUntilApplied() throws {
        let workout = try finished("推日", daysAgo: 1, [("bench_press", [(60, 8), (60, 7)]), ("squat", [(100, 5)])])
        var draft = WorkoutDraft(workout)
        let original = draft
        XCTAssertNil(draft.problem)
        let bench = draft.entries[0]
        draft.name = "胸"
        draft[entry: bench.id, set: bench.sets[0].id].weightKg = 65
        draft.removeSet(bench.sets[1].id, from: bench.id)
        draft.addSet(to: bench.id)
        draft.entries.removeAll { $0.title == "杠铃深蹲" || $0.exercise?.seedKey == "squat" }
        draft.add(try exercise("db_bench"), last: [])
        draft.moveStart(to: draft.startedAt.addingTimeInterval(-86400))
        XCTAssertNotEqual(draft, original)
        // 应用之前原数据不变
        XCTAssertEqual(workout.name, "推日")
        XCTAssertEqual(workout.volumeKg, 60 * 15 + 500)
        XCTAssertFalse(context.hasChanges)

        draft.apply(to: workout, in: context)
        try context.save()
        XCTAssertEqual(workout.name, "胸")
        XCTAssertEqual(workout.sortedEntries.map { $0.exercise?.seedKey }, ["bench_press", "db_bench"])
        XCTAssertEqual(workout.sortedEntries[0].sortedSets.map(\.weightKg), [65, 65])
        XCTAssertEqual(workout.duration, 3600, accuracy: 0.01)
        XCTAssertEqual(workout.completedSets.count, 3)
        XCTAssertTrue(workout.completedSets.allSatisfy { ($0.completedAt ?? .distantPast) >= workout.startedAt && ($0.completedAt ?? .distantFuture) <= workout.endedAt! })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetEntry>()), 3)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEntry>()), 2)
    }

    /// 部分组落在新时间段之外时，全部一起平移，先后顺序不能乱
    func testDraftKeepsSetOrderWhenShifted() throws {
        let workout = try finished("推日", daysAgo: 1, [("bench_press", [(60, 8), (60, 8), (60, 8)])])
        let start = workout.startedAt
        for (set, minutes) in zip(workout.sortedEntries[0].sortedSets, [5.0, 12, 50]) { set.completedAt = start.addingTimeInterval(minutes * 60) }
        try context.save()
        func minutes() -> [Double] { workout.sortedEntries[0].sortedSets.map { (($0.completedAt ?? .distantPast).timeIntervalSince(start) / 60).rounded() } }

        var draft = WorkoutDraft(workout)
        draft.moveStart(to: start.addingTimeInterval(600))
        draft.apply(to: workout, in: context)
        XCTAssertEqual(minutes(), [15, 22, 60])

        // 只是把开始时间改早、所有组仍在范围内时，完成时间不动
        draft = WorkoutDraft(workout)
        draft.startedAt = start
        draft.apply(to: workout, in: context)
        XCTAssertEqual(minutes(), [15, 22, 60])
    }

    /// 编辑页开着的时候，手表上没送到的组正好补进来：保存后还在，自己删掉的照删
    func testDraftKeepsSetsThatArrivedWhileEditing() throws {
        let workout = try finished("推日", daysAgo: 1, [("bench_press", [(60, 8), (60, 7)]), ("squat", [(100, 5), (100, 4)]), ("deadlift", [(120, 3)])])
        let mirror = LiveWorkoutMirror(defaults: UserDefaults(suiteName: "draft-late-sets")!)
        defer { UserDefaults().removePersistentDomain(forName: "draft-late-sets") }
        func arrive(_ reps: Int, _ key: String) {
            let set = WatchSet(id: "\(key)-\(reps)", values: WatchValues(weightKg: 50, reps: reps), isDone: true, doneAt: workout.endedAt)
            mirror.apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(set, exercise: key)), to: workout, in: context)
        }
        func result() throws -> [String] {
            try context.save()
            let saved = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<Workout>()).first { $0.id == workout.id })
            XCTAssertEqual(saved.sortedEntries.map(\.order), Array(0..<saved.sortedEntries.count))
            for e in saved.sortedEntries { XCTAssertEqual(e.sortedSets.map(\.order), Array(0..<e.sortedSets.count)) }
            for set in saved.completedSets { XCTAssertTrue((saved.startedAt...saved.endedAt!).contains(set.completedAt!), "完成时间要落在这次训练里") }
            return saved.sortedEntries.map { e in "\(e.exercise?.refKey ?? "") " + e.sortedSets.map { "\($0.reps)" }.joined(separator: " ") }
        }
        var draft = WorkoutDraft(workout)
        let opened = draft
        arrive(9, "bench_press")
        arrive(12, "leg_curl")
        XCTAssertEqual(draft, opened, "没有改动，退出时不用问")
        // 删掉卧推第二组和整个硬拉，再把训练挪早一天
        draft.removeSet(draft.entries[0].sets[1].id, from: draft.entries[0].id)
        draft.entries.removeAll { $0.source?.exercise?.refKey == "deadlift" }
        draft.moveStart(to: draft.startedAt.addingTimeInterval(-86400))
        draft.apply(to: workout, in: context)
        XCTAssertEqual(try result(), ["bench_press 8 9", "squat 5 4", "leg_curl 12"])

        // 删掉的动作里正好补进一组：只留补进来的
        draft = WorkoutDraft(workout)
        draft.entries.removeAll { $0.source?.exercise?.refKey == "squat" }
        arrive(6, "squat")
        draft.apply(to: workout, in: context)
        XCTAssertEqual(try result(), ["bench_press 8 9", "leg_curl 12", "squat 6"])

        // 再打开一次，补进来的也能删
        draft = WorkoutDraft(workout)
        draft.entries.removeLast(2)
        draft.removeSet(draft.entries[0].sets[1].id, from: draft.entries[0].id)
        draft.apply(to: workout, in: context)
        XCTAssertEqual(try result(), ["bench_press 8"])
    }

    func testDraftAddDropsOldRPE() throws {
        let workout = try finished("推日", daysAgo: 1, [("bench_press", [(60, 8)])])
        var draft = WorkoutDraft(workout)
        draft.add(try exercise("squat"), last: [SetValues(weightKg: 100, reps: 5, rpe: 9)])
        XCTAssertEqual(draft.entries.last?.sets.first?.values, SetValues(weightKg: 100, reps: 5))
    }

    func testDraftValidation() throws {
        let workout = try finished("推日", daysAgo: 1, [("bench_press", [(60, 8)])])
        var draft = WorkoutDraft(workout)
        let id = draft.entries[0].id
        draft[entry: id, set: draft.entries[0].sets[0].id].reps = 0
        XCTAssertNotNil(draft.problem)
        draft = WorkoutDraft(workout)
        draft.endedAt = draft.startedAt
        XCTAssertNotNil(draft.problem)
        draft = WorkoutDraft(workout)
        draft.moveStart(to: Date().addingTimeInterval(-600))
        XCTAssertNotNil(draft.problem, "结束时间不能在将来")
        draft = WorkoutDraft(workout)
        draft.entries = []
        XCTAssertNotNil(draft.problem)
        // 已删除的行再写入时忽略
        draft[entry: id, set: UUID()] = SetValues(reps: 5)
        XCTAssertEqual(draft.entries.count, 0)
    }
}
