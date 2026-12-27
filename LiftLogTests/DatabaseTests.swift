import SwiftData
import XCTest
@testable import LiftLog

/// 后台统计和主线程删除同时发生时不能崩溃
@MainActor
final class DatabaseTests: XCTestCase {
    private func makeContainer(inMemory: Bool) throws -> (ModelContainer, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = inMemory
            ? ModelConfiguration(schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: AppSchema.schema, url: folder.appendingPathComponent("t.store"), cloudKitDatabase: .none)
        return (try ModelContainer(for: AppSchema.schema, configurations: config), folder)
    }

    private func addWorkouts(_ count: Int, exercise: Exercise, in context: ModelContext) throws -> [Workout] {
        let list = (0..<count).map { n in
            let workout = Workout(name: "训练", startedAt: Date().addingTimeInterval(Double(-n) * 86400 - 7200))
            context.insert(workout)
            for i in 0..<5 {
                let entry = WorkoutEntry(order: i, exercise: exercise)
                context.insert(entry)
                entry.workout = workout
                for j in 0..<5 {
                    let set = SetEntry(order: j, weightKg: 60, reps: 8)
                    set.isCompleted = true
                    context.insert(set)
                    set.entry = entry
                }
            }
            workout.endedAt = workout.startedAt.addingTimeInterval(3600)
            return workout
        }
        try context.save()
        return list
    }

    private func hammer(inMemory: Bool) async throws {
        let (container, folder) = try makeContainer(inMemory: inMemory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = container.mainContext
        let exercise = Exercise(name: "卧推", muscle: .chest, equipment: .barbell)
        context.insert(exercise)
        for round in 0..<25 {
            let workouts = try addWorkouts(6, exercise: exercise, in: context)
            let id = exercise.id
            async let a = StatsData.load(container)
            async let b = HistoryLoader.sessions(container)
            async let c = ExerciseStore.background(context) { ExerciseStore.sessions(exerciseID: id, in: $0).count }
            WidgetBridge.refresh(in: context)
            // 每轮错开一点，让删除落在读取的不同阶段
            try await Task.sleep(for: .milliseconds(round % 12))
            for workout in workouts {
                context.delete(workout)
                try context.save()
                await Task.yield()
            }
            _ = await (a, b, c)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 0)
    }

    func testReadWhileDeletingOnDisk() async throws { try await hammer(inMemory: false) }
    func testReadWhileDeletingInMemory() async throws { try await hammer(inMemory: true) }
}
