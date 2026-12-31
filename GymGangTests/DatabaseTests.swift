import SwiftData
import XCTest
@testable import GymGang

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

    /// 后台正在读时，主线程记一组、改重量、加一组、开始和结束训练：不等它，也不崩溃
    private func train(inMemory: Bool) async throws {
        let (container, folder) = try makeContainer(inMemory: inMemory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = container.mainContext, exercise = Exercise(name: "卧推", muscle: .chest, equipment: .barbell)
        context.insert(exercise)
        _ = try addWorkouts(40, exercise: exercise, in: context)
        let id = exercise.id
        for round in 0..<12 {
            async let a = StatsData.load(container)
            async let b = HistoryLoader.sessions(container)
            async let c = ExerciseStore.background(context) { ExerciseStore.sessions(exerciseID: id, in: $0).count }
            async let d = Task.detached {
                var hashes: [String: String] = [:]
                return try Database.read(container) { try SyncSnapshot($0, optional: [], preferences: [:], photoHashes: &hashes).records.count }
            }.value
            let workout = Workout(name: "训练")
            context.insert(workout)
            for i in 0..<4 {
                let entry = WorkoutEntry(order: i, exercise: exercise)
                context.insert(entry)
                entry.workout = workout
                try context.save()
                for j in 0..<4 {
                    let set = SetEntry(order: j, weightKg: 60, reps: 8)
                    context.insert(set)
                    set.entry = entry
                    set.weightKg += 2.5
                    try context.save()
                    (set.isCompleted, set.completedAt) = (true, Date())
                    try context.save()
                    // 每轮错开一点，让保存落在读取的不同阶段
                    try await Task.sleep(for: .milliseconds(round % 5))
                }
            }
            workout.endedAt = Date()
            try context.save()
            _ = try await (a, b, c, d)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetEntry>()), 40 * 25 + 12 * 16)
    }
    func testReadWhileTrainingOnDisk() async throws { try await train(inMemory: false) }
    func testReadWhileTrainingInMemory() async throws { try await train(inMemory: true) }

    /// 后台正读到一半时保存。后台一直读到保存完才放手，最多占 limit 秒。返回保存完的时候后台已经放手了没有
    private func saveDuringRead(limit: Double, _ change: (ModelContext, SetEntry) -> Void) async throws -> Bool {
        final class Flag: @unchecked Sendable { let lock = NSLock(); private var on = false; var isOn: Bool { get { lock.withLock { on } } set { lock.withLock { on = newValue } } } }
        let (container, folder) = try makeContainer(inMemory: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        Database.activate()
        let context = container.mainContext, exercise = Exercise(name: "卧推", muscle: .chest, equipment: .barbell)
        context.insert(exercise)
        let set = try XCTUnwrap(addWorkouts(1, exercise: exercise, in: context).first?.completedSets.first)
        let started = DispatchSemaphore(value: 0), finished = Flag(), saved = DispatchSemaphore(value: 0)
        let reading = Task.detached {
            Database.read(container) { _ in
                started.signal()
                _ = saved.wait(timeout: .now() + limit)
                finished.isOn = true
            }
        }
        // 从后台开始读到保存完，主线程不能让出去：一让出去，前面的测试留下的数据库可能正好自动保存，
        // 里面有删除，就替这里等到了后台读完
        func save() throws -> Bool {
            XCTAssertEqual(started.wait(timeout: .now() + 30), .success, "后台没开始读")
            change(context, set)
            try context.save()
            return finished.isOn
        }
        let result = Result { try save() }
        saved.signal()
        await reading.value
        return try result.get()
    }

    /// 点「完成」时后台可能正在同步、读几年的历史，不能等它读完
    func testLoggingDoesNotWaitForBackgroundReads() async throws {
        let isDone = try await saveDuringRead(limit: 10) { $1.isCompleted.toggle() }
        XCTAssertFalse(isDone, "保存一组等到了后台读完")
    }
    /// 有删除时一定要等，不然后台读到删掉的会崩溃
    func testDeletingWaitsForBackgroundReads() async throws {
        let isDone = try await saveDuringRead(limit: 0.5) { $0.delete($1) }
        XCTAssertTrue(isDone, "后台还在读就删掉了")
    }

    func testReadWhileDeletingOnDisk() async throws { try await hammer(inMemory: false) }
    func testReadWhileDeletingInMemory() async throws { try await hammer(inMemory: true) }
}
