import SwiftData
import XCTest
@testable import GymGang

extension Calendar {
    /// 前后第 n 天的零点
    func day(_ date: Date, offset: Int) -> Date { startOfDay(for: self.date(byAdding: .day, value: offset, to: date)!) }
}

@MainActor
final class GymGangTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    func testOneRepMax() {
        XCTAssertEqual(Stats.oneRepMax(weightKg: 100, reps: 1), 100)
        XCTAssertEqual(Stats.oneRepMax(weightKg: 90, reps: 10), 120, accuracy: 0.001)
        XCTAssertEqual(Stats.oneRepMax(weightKg: 90, reps: 0), 0)
    }

    func testVolumeExcludesWarmup() {
        XCTAssertEqual(Stats.volume([.init(weightKg: 20, reps: 10, isWarmup: true), .init(weightKg: 60, reps: 8)]), 480)
    }

    func testWeeklyFillsGapsAndIgnoresOld() {
        let now = Date()
        let points = Stats.weekly([(now, 100), (now.addingTimeInterval(-14 * 86400), 50), (now.addingTimeInterval(-400 * 86400), 9)], count: 4, now: now)
        XCTAssertEqual(points.map(\.volumeKg), [0, 50, 0, 100])
    }

    func testUnitParsing() throws {
        XCTAssertEqual(WeightUnit.kg.parse("62,5"), 62.5)
        XCTAssertEqual(WeightUnit.kg.parse(""), 0)
        XCTAssertNil(WeightUnit.kg.parse("abc"))
        XCTAssertNil(WeightUnit.kg.parse("-5"))
        XCTAssertEqual(WeightUnit.lb.number(try XCTUnwrap(WeightUnit.lb.parse("135"))), "135")
        XCTAssertEqual([75, 60, WeightUnit.lb.toKg(137.5), WeightUnit.lb.toKg(2.5)].map(WeightUnit.lb.load), ["165", "132", "137.5", "2.5"])
        XCTAssertEqual([75.25, 62.5].map(WeightUnit.kg.load), ["75.25", "62.5"])
    }

    func testSeedIsIdempotent() throws {
        try Seed.run(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Exercise>()), ExerciseCatalog.items.count)
        XCTAssertEqual(Set(ExerciseCatalog.items.map(\.key)).count, ExerciseCatalog.items.count)
    }

    func testWorkoutFlowPrunesAndPrefills() throws {
        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"])
        let row = try XCTUnwrap(context.exercisesByKey()["barbell_row"])
        let routine = Routine(name: "测试")
        context.insert(routine)
        for (i, e) in [bench, row].enumerated() {
            let item = RoutineItem(order: i, exercise: e, sets: 4, reps: 8)
            context.insert(item)
            item.routine = routine
        }
        let first = WorkoutService.start(routine: routine, in: context)
        XCTAssertEqual(first.sortedEntries.count, 2)

        let benchEntry = try XCTUnwrap(first.sortedEntries.first)
        for set in benchEntry.sortedSets.prefix(2) {
            set.weightKg = 80
            set.isCompleted = true
        }
        WorkoutService.finish(first, in: context)
        XCTAssertEqual(first.sortedEntries.count, 1)
        XCTAssertEqual(first.completedSets.count, 2)
        XCTAssertEqual(first.volumeKg, 80 * 8 * 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetEntry>()), 2)

        let second = WorkoutService.start(routine: routine, in: context)
        XCTAssertEqual(second.sortedEntries.first?.sortedSets.map(\.weightKg), [80, 80, 80, 80])
    }

    func testLoadUsesBodyWeight() throws {
        let w = Workout(name: "x")
        w.bodyWeightKg = 70
        context.insert(w)
        for (key, weight, expected) in [("pull_up", 10.0, 80.0), ("assisted_pull_up", 30.0, 40.0), ("bench_press", 60.0, 60.0)] {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key]), to: w, sets: 1, in: context)
            let set = try XCTUnwrap(entry.sortedSets.first)
            set.weightKg = weight
            XCTAssertEqual(set.loadKg, expected, key)
        }
    }

    func testJinUnit() {
        XCTAssertEqual(WeightUnit.jin.text(50), "100 斤")
        XCTAssertEqual(WeightUnit.jin.parse("120"), 60)
    }
}
