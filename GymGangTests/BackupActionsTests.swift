import SwiftData
import XCTest
@testable import GymGang

/// 从界面发起的完整流程：后台恢复之后，界面用的上下文要能看到新数据
@MainActor
final class BackupActionsTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func addWorkout(_ name: String, exercise: Exercise) throws {
        let w = Workout(name: name)
        w.endedAt = w.startedAt
        context.insert(w)
        let entry = WorkoutEntry(order: 0, exercise: exercise)
        context.insert(entry)
        entry.workout = w
        try context.save()
    }

    func testReplaceSavesSafetyCopyAndRefreshesMainContext() async throws {
        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"])
        try addWorkout("旧训练", exercise: bench)
        var file = try BackupService.makeFile(from: ModelContext(container), includesImages: true)
        file.workouts[0].id = UUID()
        file.workouts[0].name = "备份里的训练"
        let index = try XCTUnwrap(file.exercises.firstIndex { $0.seedKey == "bench_press" })
        file.exercises[index].note = "备份里的备注"

        let before = Set(BackupStore.list().map(\.url))
        defer { BackupStore.list().filter { !before.contains($0.url) }.forEach { try? BackupStore.delete($0) } }
        let generation = RestoreReset.shared.generation
        _ = try await BackupActions.restore(file, mode: .replace, in: context)

        XCTAssertEqual(bench.note, "备份里的备注")
        XCTAssertEqual(bench.finishedEntries.compactMap { $0.workout?.name }, ["备份里的训练"])
        XCTAssertGreaterThan(RestoreReset.shared.generation, generation)
        let copy = try XCTUnwrap(BackupStore.list().first { !before.contains($0.url) })
        XCTAssertEqual(try BackupFile.decode(Data(contentsOf: copy.url)).workouts.map(\.name), ["旧训练"])
    }

    func testReplaceDuringWorkoutChangesNothing() async throws {
        let file = try BackupService.makeFile(from: ModelContext(container), includesImages: true)
        context.insert(Workout(name: "进行中"))
        try context.save()
        let before = BackupStore.list()
        do {
            _ = try await BackupActions.restore(file, mode: .replace, in: context)
            XCTFail("应该拒绝")
        } catch {}
        XCTAssertEqual(context.activeWorkout?.name, "进行中")
        XCTAssertEqual(BackupStore.list(), before)
    }

    func testCSVFlow() async throws {
        let text = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n2024-01-02 08:00:00,Push,30m,Bench Press (Barbell),1,100,5\n"
        let preview = try await BackupActions.previewCSV(Data(text.utf8), assuming: .kg, in: context)
        XCTAssertEqual(preview.new.count, 1)
        let created = try await BackupActions.importCSV(preview, in: context)
        XCTAssertEqual(created, 0)
        XCTAssertEqual(context.exercisesByKey()["bench_press"]?.finishedEntries.count, 1)
        let url = try await BackupActions.exportCSV(unit: .kg, in: context)
        XCTAssertEqual(try WorkoutCSV.parse(Data(contentsOf: url)).workouts.map(\.name), ["Push"])
    }
}
