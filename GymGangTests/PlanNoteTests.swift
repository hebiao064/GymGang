import SwiftData
import XCTest
@testable import GymGang

/// 动作备注去掉以后：官方计划自带的说明照样显示，用户以前写的不显示、也不丢
@MainActor
final class PlanNoteTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let mine = "右肩有伤", official = "1RM 的 75%"

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
    }

    private func makeRoutine() -> Routine {
        RoutineService.create(name: "推日", items: [PlannedExercise("bench_press", 3, 8, note: mine), PlannedExercise("squat", 3, 5, note: official)], in: context)
    }

    /// 所有官方计划写的说明都认得，中英文都一样
    func testKnowsOfficialNotes() {
        for language in AppLanguage.allCases {
            let notes = AppLanguage.$scoped.withValue(language) {
                let cycle = (1...StrengthCycle.weeks).flatMap { StrengthCycle.days(week: $0, maxes: .init(squat: 100, bench: 80, deadlift: 120)) }
                let built = PlanRequest.Goal.allCases.flatMap { PlanBuilder.build(PlanRequest(goal: $0, daysPerWeek: 4, minutes: 90)) }
                return Set((cycle + built).flatMap(\.items).map(\.note)).subtracting([""])
            }
            XCTAssertGreaterThan(notes.count, 6, "\(language)")
            for note in notes { XCTAssertEqual(PlanNote.official(note), note) }
        }
        for note in ["", mine, "75%", "1RM 的 75%，我只做 2 组", "先做 2 组轻重量热身。", "My shoulder hurts", "80% of 1RM today"] { XCTAssertEqual(PlanNote.official(note), "", note) }
    }

    /// 练的时候只带官方说明；模板里存着的一个字都没少
    func testWorkoutsCarryOnlyOfficialNotes() throws {
        let routine = makeRoutine()
        XCTAssertEqual(WorkoutService.start(routine: routine, in: context).sortedEntries.map(\.note), ["", official])
        XCTAssertEqual(WorkoutService.start(name: "计划", planned: routine.sortedItems.map(\.planned), in: context).sortedEntries.map(\.note), ["", official])
        XCTAssertEqual(routine.sortedItems.map(\.note), [mine, official])
        // 改组数、换动作以后也还在
        let item = routine.sortedItems[0]
        var plan = item.planned
        plan.workSets = 5
        item.take(plan)
        XCTAssertEqual([item.note, "\(item.sets)"], [mine, "5"])
    }

    /// 备份、导出再导入都带着；发出去的文字里没有用户写的
    func testStillStoredAndBackedUp() throws {
        let routine = makeRoutine()
        try XCTUnwrap(context.exercisesByKey()["bench_press"]).note = "座椅 4 档"
        try context.save()
        let file = try BackupService.makeFile(from: context, includesImages: false)
        XCTAssertEqual(file.routines.flatMap(\.items).map(\.note), [mine, official])
        XCTAssertTrue(file.exercises.contains { $0.note == "座椅 4 档" })
        XCTAssertEqual(RoutineTransfer.template(routine).items.map(\.note), [mine, official])
        let text = RoutineTransfer.text(routine, unit: .kg)
        XCTAssertFalse(text.contains(mine))
        XCTAssertTrue(text.contains("（\(official)）"))
    }

    /// 手表上也一样
    func testWatchGetsOnlyOfficialNotes() throws {
        _ = makeRoutine()
        try XCTUnwrap(context.exercisesByKey()["bench_press"]).note = "座椅 4 档"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "plan-note-tests"))
        defer { defaults.removePersistentDomain(forName: "plan-note-tests") }
        let library = WatchLibraryBuilder.make(in: context, defaults: defaults)
        XCTAssertEqual(library.routines.flatMap(\.items).map(\.note), ["", official])
        XCTAssertEqual(library.exercise("bench_press")?.note, "")
        // 以前开始的、已经带着备注的训练
        let workout = WorkoutService.start(routine: nil, in: context), entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["squat"]), to: workout, in: context)
        entry.note = mine
        XCTAssertEqual(LiveWorkoutMirror(defaults: defaults).snapshot(of: workout).entries.map(\.note), [""])
        XCTAssertEqual(entry.note, mine)
    }
}
