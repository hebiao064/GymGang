import SwiftData
import XCTest
@testable import GymGang

/// 不按顺序练：随时换动作、两个动作轮着做；以及动作库和朋友页的统计
@MainActor
final class OrderTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
        VoiceLogger.shared.choose(nil)
    }
    override func tearDown() async throws { VoiceLogger.shared.choose(nil) }

    private func workout(_ keys: String..., sets: Int = 3) throws -> Workout {
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3000))
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: sets, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        return workout
    }
    /// 做完现在这一组，返回接下来轮到的动作
    private func finishSet(_ workout: Workout) throws -> WorkoutEntry? {
        let step = try XCTUnwrap(TrainingFlow.next(in: workout))
        (step.set.isCompleted, step.set.completedAt) = (true, Date())
        return TrainingFlow.next(in: workout)?.entry
    }

    /// 卧推做了一组，直接换到三头：选了谁就是谁，做完一组接着还是它，卧推留着没做完
    func testSwitchingStaysUntilChangedAgain() throws {
        let workout = try workout("bench_press", "triceps_pushdown"), entries = workout.sortedEntries
        XCTAssertTrue(try finishSet(workout) === entries[0])
        VoiceLogger.shared.choose(entries[1])
        XCTAssertTrue(TrainingFlow.next(in: workout)?.entry === entries[1])
        XCTAssertTrue(try finishSet(workout) === entries[1])
        VoiceLogger.shared.choose(entries[0])
        XCTAssertTrue(TrainingFlow.next(in: workout)?.entry === entries[0])
        XCTAssertEqual(TrainingFlow.next(in: workout).map { TrainingFlow.index($0.set, in: $0.entry) }, 2, "接着做第 2 组，不从头来")
    }

    /// 练到一半才说轮着做，两边组数不一样也是一个一组
    func testAlternatingFromTheMiddle() throws {
        let workout = try workout("bench_press", "squat", "triceps_pushdown"), entries = workout.sortedEntries, (bench, squat, triceps) = (entries[0], entries[1], entries[2])
        _ = try finishSet(workout)
        _ = try finishSet(workout)
        VoiceLogger.shared.choose(triceps)
        _ = try finishSet(workout)
        WorkoutService.group([bench, triceps], in: workout)
        XCTAssertEqual(bench.supersetID, triceps.supersetID)
        XCTAssertEqual(workout.sortedEntries.map(\.title), [bench, triceps, squat].map(\.title), "轮着做的排在一起")
        // 卧推做过 2 组，三头 1 组：卧推 → 三头 → 三头剩下的 → 才到深蹲
        VoiceLogger.shared.choose(bench)
        XCTAssertTrue(try finishSet(workout) === triceps)
        XCTAssertTrue(try finishSet(workout) === triceps, "卧推做完了，三头接着做完")
        XCTAssertTrue(try finishSet(workout) === squat)
    }

    /// 休息到一半换动作，锁屏上写的「接下来」跟着换，时间不变
    func testRestKeepsTimeWhenSwitching() {
        let timer = RestTimer()
        timer.start(90, title: "杠铃卧推", next: "第 2 组，共 3 组")
        let end = timer.current?.end
        timer.retitle("绳索下压", next: "第 1 组，共 3 组")
        XCTAssertEqual(timer.current?.title, "绳索下压")
        XCTAssertEqual(timer.current?.end, end)
        timer.stop()
        timer.retitle("杠铃深蹲", next: nil)
        XCTAssertNil(timer.current, "没在休息时不会冒出来")
    }

    /// 动作库：次数只算 90 天，最好成绩算一年，走势从旧到新，不算热身
    func testExerciseUse() {
        let now = Date()
        func session(_ days: Double, _ kg: Double, warmup: Double = 0) -> HistorySession {
            var sets = [HistorySet(weightKg: kg, reps: 8), HistorySet(weightKg: kg, reps: 10)]
            if warmup > 0 { sets.insert(HistorySet(weightKg: warmup, reps: 5, isWarmup: true), at: 0) }
            return HistorySession(name: "推日", start: now.addingTimeInterval(-days * 86400), lifts: [HistoryLift(key: "bench_press", name: "杠铃卧推", muscle: .chest, sets: sets)])
        }
        let use = ExerciseUse.load([session(1, 72.5, warmup: 200), session(10, 75), session(200, 90)], now: now)["bench_press"]
        XCTAssertEqual(use?.count, 2)
        XCTAssertEqual(use?.bestKg, 90)
        XCTAssertEqual(use?.trend, [90, 75, 72.5])
        XCTAssertEqual(use?.last.weightKg, 72.5)
        XCTAssertEqual(use?.last.reps, 10)
    }

    /// 每个内置计划都有封面人偶
    func testEveryPlanHasACover() {
        for category in PlanTemplate.Category.allCases { for group in ProgramLibrary.templates(in: category) { for plan in group.items { XCTAssertNotNil(plan.cover, plan.name) } } }
    }
}
