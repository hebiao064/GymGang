import SwiftData
import XCTest
@testable import GymGang

/// 自由训练和模板里新加的力量动作默认五组、页面上加减组、做完最后一个动作不自动结束
@MainActor
final class FreeWorkoutTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let timer = RestTimer(defaults: UserDefaults(suiteName: "free-workout-tests")!)

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }
    override func tearDown() async throws {
        timer.stop()
        SetStopwatch.shared.cancel()
        VoiceLogger.shared.choose(nil)
        UserDefaults(suiteName: "free-workout-tests")?.removePersistentDomain(forName: "free-workout-tests")
    }

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }
    private func text(_ entry: WorkoutEntry) -> [String] { entry.sortedSets.map { "\($0.isCompleted ? "✓" : "")\(SetValues.number($0.weightKg))×\($0.reps)" } }
    private func complete(_ sets: [SetEntry]) { for set in sets { WorkoutService.setCompleted(set, true, timer: timer) } }

    /// 以前练过一次
    private func past(_ key: String, _ sets: [(Double, Int)]) throws {
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-86400))
        context.insert(workout)
        let entry = WorkoutService.add(try exercise(key), to: workout, sets: sets.count, in: context)
        for (set, (kg, reps)) in zip(entry.sortedSets, sets) { (set.weightKg, set.reps, set.isCompleted, set.completedAt) = (kg, reps, true, workout.startedAt) }
        WorkoutService.finish(workout, in: context, at: workout.startedAt.addingTimeInterval(3600))
    }

    // MARK: 默认五组

    func testStrengthDefaultsToFiveSets() throws {
        let workout = WorkoutService.start(routine: nil, in: context)
        for key in ["bench_press", "pull_up"] {
            let entry = WorkoutService.add(try exercise(key), to: workout, in: context)
            XCTAssertEqual(entry.sortedSets.map(\.reps), [10, 10, 10, 10, 10], key)
        }
        let assisted = try XCTUnwrap(try context.fetch(FetchDescriptor<Exercise>()).first { $0.mode == .assisted })
        XCTAssertEqual(WorkoutService.add(assisted, to: workout, in: context).sortedSets.count, 5)
    }

    func testFiveSetsFollowLastTime() throws {
        try past("bench_press", [(60, 10), (65, 8), (70, 6)])
        try past("squat", [(80, 8), (90, 7), (100, 6), (100, 5), (100, 4), (60, 20)])
        let workout = WorkoutService.start(routine: nil, in: context)
        XCTAssertEqual(text(WorkoutService.add(try exercise("bench_press"), to: workout, in: context)), ["60×10", "65×8", "70×6", "70×6", "70×6"], "上次只有 3 组，多出来的照最后一组")
        XCTAssertEqual(text(WorkoutService.add(try exercise("squat"), to: workout, in: context)), ["80×8", "90×7", "100×6", "100×5", "100×4"])
    }

    /// 有氧和计时的动作保持原来的组数
    func testCardioAndTimedStayTheSame() throws {
        let free = WorkoutService.start(routine: nil, in: context)
        for key in ["treadmill_run", "plank"] { XCTAssertEqual(WorkoutService.add(try exercise(key), to: free, in: context).sortedSets.count, 3, key) }
    }

    /// 模板和计划写了几组就是几组，在里面加动作也还是 3 组
    func testRoutinesAndPlansKeepTheirSets() throws {
        let routine = Routine(name: "拉日")
        context.insert(routine)
        let item = RoutineItem(order: 0, exercise: try exercise("pull_up"), sets: 4, reps: 8)
        context.insert(item)
        item.routine = routine
        let fromRoutine = WorkoutService.start(routine: routine, in: context)
        XCTAssertEqual(fromRoutine.sortedEntries[0].sortedSets.map(\.reps), [8, 8, 8, 8])
        XCTAssertEqual(WorkoutService.add(try exercise("bench_press"), to: fromRoutine, in: context).sortedSets.count, 3)
        // 每组不同的重量和次数照样带出来
        let sets = [PlannedSet(reps: 10, weightKg: 60), PlannedSet(reps: 8, weightKg: 70), PlannedSet(reps: 5, weightKg: 80)]
        let planned = WorkoutService.start(name: "推日", planned: [PlannedExercise("bench_press", sets: sets)], in: context)
        XCTAssertEqual(text(planned.sortedEntries[0]), ["60×10", "70×8", "80×5"])
        XCTAssertEqual(WorkoutService.add(try exercise("squat"), to: planned, in: context).sortedSets.count, 3)
    }

    // MARK: 往模板和计划日里加动作

    /// 力量动作和自由训练里加的一模一样：5 组，每组照上次同一组；没练过的重量空着
    func testTemplatesAlsoDefaultToFiveSets() throws {
        try past("bench_press", [(60, 10), (65, 8), (70, 6)])
        try past("squat", [(80, 8), (90, 7), (100, 6), (100, 5), (100, 4), (60, 20)])
        let assisted = try XCTUnwrap(try context.fetch(FetchDescriptor<Exercise>()).first { $0.mode == .assisted })
        let free = WorkoutService.start(routine: nil, in: context)
        func text(_ plan: PlannedExercise) -> [String] { plan.sets.map { "\(SetValues.number($0.weightKg))×\($0.reps)" } }
        for exercise in try ["bench_press", "squat", "barbell_row", "pull_up"].map(exercise) + [assisted] {
            let plan = PlannedExercise(default: exercise)
            XCTAssertEqual(text(plan), self.text(WorkoutService.add(exercise, to: free, in: context)), exercise.name)
            XCTAssertEqual(plan.sets.count, WorkoutService.strengthSets, exercise.name)
        }
        XCTAssertEqual(text(PlannedExercise(default: try exercise("bench_press"))), ["60×10", "65×8", "70×6", "70×6", "70×6"])
        XCTAssertEqual(text(PlannedExercise(default: try exercise("barbell_row"))), Array(repeating: "0×10", count: 5))
        // 存进模板再开始，还是这样
        let routine = Routine(name: "推日")
        context.insert(routine)
        RoutineService.add(try exercise("bench_press"), PlannedExercise(default: try exercise("bench_press")), to: routine, in: context)
        XCTAssertEqual(self.text(WorkoutService.start(routine: routine, in: context).sortedEntries[0]), ["60×10", "65×8", "70×6", "70×6", "70×6"])
    }

    /// 有氧和计时的不套 5 组
    func testTemplatesKeepCardioAndTimed() throws {
        try past("plank", [(0, 0), (0, 0)])
        let run = PlannedExercise(default: try exercise("treadmill_run")), plank = PlannedExercise(default: try exercise("plank"))
        XCTAssertEqual(run.sets, [PlannedSet(reps: 0, durationSeconds: 1200)])
        XCTAssertEqual(plank.sets, Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3))
    }

    /// 换动作时组数留着，不变成 5 组
    func testReplacingKeepsSetCount() throws {
        try past("db_bench", [(30, 12), (32.5, 9)])
        let (bench, dumbbell, plank) = (try exercise("bench_press"), try exercise("db_bench"), try exercise("plank"))
        let plan = PlannedExercise("bench_press", sets: [PlannedSet(reps: 8, weightKg: 60), PlannedSet(reps: 6, weightKg: 70)])
        XCTAssertEqual(plan.replacing(bench, with: dumbbell).sets.map(\.reps), [8, 6])
        XCTAssertEqual(plan.replacing(bench, with: plank).sets, Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 2))
        let timed = PlannedExercise("plank", sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3))
        XCTAssertEqual(timed.replacing(plank, with: dumbbell).sets, [PlannedSet(reps: 12, weightKg: 30), PlannedSet(reps: 9, weightKg: 32.5), PlannedSet(reps: 9, weightKg: 32.5)])
    }

    /// 改了名字还是自由训练；模板碰巧叫「自由训练」也还是模板；没记过的看名字
    func testKnowsWhichWorkoutsAreFree() throws {
        let free = WorkoutService.start(routine: nil, in: context)
        XCTAssertTrue(free.isFree)
        free.name = "随便练练"
        XCTAssertTrue(free.isFree)
        let routine = Routine(name: trKey("自由训练"))
        context.insert(routine)
        XCTAssertFalse(WorkoutService.start(routine: routine, in: context).isFree)
        XCTAssertFalse(WorkoutService.start(name: "推日", planned: [], in: context).isFree)
        XCTAssertTrue(Workout(name: trKey("自由训练")).isFree)
        XCTAssertFalse(Workout(name: "推日").isFree)
        let day = Workout(name: trKey("自由训练"))
        day.programDayID = UUID()
        XCTAssertFalse(day.isFree)
        // 说「练卧推」也是自由训练
        let bench = WorkoutService.start(with: try exercise("bench_press"), in: context)
        XCTAssertTrue(bench.isFree)
        XCTAssertEqual(bench.sortedEntries.map(\.sortedSets.count), [5])
        XCTAssertEqual(bench.sortedEntries[0].restSeconds, 180)
    }

    /// 只做了 3 组就去做别的，再结束：记录、统计、朋友圈里都只有 3 组
    func testOnlyFinishedSetsCount() throws {
        let workout = WorkoutService.start(routine: nil, in: context)
        workout.startedAt = Date().addingTimeInterval(-1800)
        let bench = WorkoutService.add(try exercise("bench_press"), to: workout, in: context), squat = WorkoutService.add(try exercise("squat"), to: workout, in: context)
        WorkoutService.add(try exercise("barbell_row"), to: workout, in: context)
        for set in bench.sortedSets + squat.sortedSets { set.weightKg = 60 }
        complete(Array(bench.sortedSets.prefix(3)))
        complete(Array(squat.sortedSets.prefix(1)))
        XCTAssertEqual(MomentCard(workout, until: Date()).sets, 4)
        XCTAssertEqual(MomentCard(workout, until: Date()).volumeKg, 2400)
        WorkoutService.finish(workout, in: context)
        XCTAssertEqual(workout.sortedEntries.map { text($0) }, [["✓60×10", "✓60×10", "✓60×10"], ["✓60×10"]], "没做的组和没做的动作都不留")
        XCTAssertEqual(MomentCard(workout, until: Date()).sets, 4)
        XCTAssertEqual(try StatsData.load(context).workouts.map(\.sets).reduce(0, +), 4)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SetEntry>()).count, 4)
        XCTAssertEqual(HistoryActions.planned(from: workout).map(\.sets.count), [3, 1])
    }

    // MARK: 加减组

    func testAddAndRemoveSets() throws {
        let workout = WorkoutService.start(routine: nil, in: context), entry = WorkoutService.add(try exercise("bench_press"), to: workout, in: context)
        for (set, kg) in zip(entry.sortedSets, [60.0, 60, 65, 65, 70]) { set.weightKg = kg }
        entry.sortedSets[4].reps = 6
        WorkoutService.addSet(to: entry, in: context)
        XCTAssertEqual(text(entry), ["60×10", "60×10", "65×10", "65×10", "70×6", "70×6"], "照抄最后一组")
        complete(Array(entry.sortedSets.prefix(4)))
        WorkoutService.removeLastSet(from: entry, in: context)
        WorkoutService.removeLastSet(from: entry, in: context)
        XCTAssertEqual(text(entry), ["✓60×10", "✓60×10", "✓65×10", "✓65×10"])
        XCTAssertNil(TrainingFlow.removable(entry), "做完的不能减")
        WorkoutService.removeLastSet(from: entry, in: context)
        XCTAssertEqual(entry.sortedSets.count, 4)
        XCTAssertTrue(TrainingFlow.isAllDone(workout))
        WorkoutService.addSet(to: entry, in: context)
        XCTAssertEqual(text(entry).last, "65×10")
        XCTAssertFalse(TrainingFlow.isAllDone(workout))
    }

    func testRemovingKeepsOneSet() throws {
        let workout = WorkoutService.start(routine: nil, in: context), entry = WorkoutService.add(try exercise("bench_press"), to: workout, sets: 2, in: context)
        WorkoutService.insertWarmups([PlannedSet(reps: 10, weightKg: 20, kind: .warmup)], into: entry, in: context)
        WorkoutService.removeLastSet(from: entry, in: context)
        XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup, .normal], "从后面减起")
        for _ in 0..<3 { WorkoutService.removeLastSet(from: entry, in: context) }
        XCTAssertEqual(entry.sortedSets.map(\.kind), [.warmup], "热身也算一组，至少留一组")
        XCTAssertNil(TrainingFlow.removable(entry))
        // 中间那组没做、后面的做完了：减的是没做的那组
        let squat = WorkoutService.add(try exercise("squat"), to: workout, sets: 3, in: context), kept = [squat.sortedSets[0], squat.sortedSets[2]]
        complete(kept)
        WorkoutService.removeLastSet(from: squat, in: context)
        XCTAssertTrue(zip(squat.sortedSets, kept).allSatisfy { $0 === $1 })
        XCTAssertEqual(squat.sortedSets.count, 2)
    }

    func testRunningSetIsNotRemoved() throws {
        let workout = WorkoutService.start(routine: nil, in: context), plank = WorkoutService.add(try exercise("plank"), to: workout, sets: 2, in: context)
        complete([plank.sortedSets[0]])
        SetStopwatch.shared.start(plank.sortedSets[1], target: 0) { _, _ in }
        XCTAssertNil(TrainingFlow.removable(plank), "正在计时的这组不能减掉")
        SetStopwatch.shared.cancel()
        XCTAssertTrue(TrainingFlow.removable(plank) === plank.sortedSets[1])
    }

    // MARK: 做完最后一组

    /// 不休息、不结束；加了动作直接接着练，之前的都还在
    func testLastSetLeavesTheWorkoutOpen() throws {
        for workout in [WorkoutService.start(routine: nil, in: context), WorkoutService.start(name: "推日", planned: [], in: context)] {
            let bench = WorkoutService.add(try exercise("bench_press"), to: workout, in: context), started = workout.startedAt
            for set in bench.sortedSets { set.weightKg = 60 }
            complete(Array(bench.sortedSets.dropLast()))
            XCTAssertNotNil(timer.current)
            XCTAssertFalse(TrainingFlow.isAllDone(workout))
            XCTAssertEqual(TrainingFlow.status(workout)?.exercise, bench.title)
            complete([bench.sortedSets.last!])
            XCTAssertNil(timer.current, "没有下一组，不用休息")
            XCTAssertNil(workout.endedAt)
            XCTAssertFalse(FinishFlow.shared.isFinishing(workout))
            XCTAssertTrue(TrainingFlow.isAllDone(workout))
            XCTAssertEqual(TrainingFlow.status(workout)?.exercise, "都做完了", "锁屏上也说做完了")
            let done = text(bench), squat = WorkoutService.add(try exercise("squat"), to: workout, in: context)
            XCTAssertTrue(TrainingFlow.next(in: workout)?.entry === squat)
            XCTAssertTrue(TrainingFlow.next(in: workout)?.set === squat.sortedSets[0])
            XCTAssertEqual(text(bench), done)
            XCTAssertEqual(workout.startedAt, started)
        }
        XCTAssertNil(TrainingFlow.status(WorkoutService.start(routine: nil, in: context)), "还没有动作时不说做完了")
    }
}
