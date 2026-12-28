import SwiftData
import XCTest
@testable import GymGang

/// 模板里每一组各写各的重量和次数：60×10、70×8、80×5。存取、开始训练、分享、备份、同步都不能压成一个数
@MainActor
final class SetTableTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = try Self.makeContainer() }
    private static func makeContainer(_ url: URL? = nil) throws -> ModelContainer {
        let config = url.map { ModelConfiguration(schema: AppSchema.schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: AppSchema.schema, configurations: config)
        try Seed.run(container.mainContext)
        return container
    }
    private let pyramid = [PlannedSet(reps: 8, weightKg: 40, kind: .warmup), PlannedSet(reps: 10, weightKg: 60), PlannedSet(reps: 8, weightKg: 70), PlannedSet(reps: 5, weightKg: 80)]
    @discardableResult
    private func makeRoutine(_ name: String = "推日", in context: ModelContext? = nil) -> Routine {
        RoutineService.create(name: name, items: [
            PlannedExercise("bench_press", sets: pyramid, rest: 150, note: "右肩有伤"),
            PlannedExercise("plank", sets: [PlannedSet(reps: 0, durationSeconds: 60), PlannedSet(reps: 0, durationSeconds: 45)], rest: 60),
            PlannedExercise("treadmill_run", sets: [PlannedSet(reps: 0, durationSeconds: 600, distanceMeters: 1500), PlannedSet(reps: 0, durationSeconds: 300, distanceMeters: 1000)]),
            PlannedExercise("squat", 4, 8),
        ], in: context ?? self.context)
    }
    private func text(_ sets: [PlannedSet]) -> String { sets.map { "\($0.kind == .warmup ? "热" : "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ") }
    private let expected = "热40×8 60×10 70×8 80×5"

    // MARK: 存取和升级

    func testSurvivesReopening() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/t.store")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        do { let c = try Self.makeContainer(url); makeRoutine(in: c.mainContext); try c.mainContext.save() }
        let items = try XCTUnwrap(ModelContext(Self.makeContainer(url)).fetch(FetchDescriptor<Routine>()).first).sortedItems
        XCTAssertEqual(text(items[0].planned.sets), expected)
        XCTAssertEqual(items[1].planned.sets.map(\.durationSeconds), [60, 45])
        XCTAssertEqual(items[2].planned.sets.map(\.distanceMeters), [1500, 1000])
        // 旧版 App 只认这几个数，按第一个正式组写
        XCTAssertEqual([items[0].sets, items[0].warmupSets, items[0].reps, Int(items[0].weightKg)], [3, 1, 10, 60])
    }

    /// 0.8.0 存的模板没有每组的数，打开后数值不变；文件夹去掉了，里面的模板都在，顺序不变
    func testOldTemplatesKeepTheirNumbers() throws {
        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"])
        for (i, folder) in ["", "减脂期", "减脂期", "", "力量"].enumerated() {
            let routine = Routine(name: "模板 \(i)"), item = RoutineItem(order: 0, exercise: bench)
            (routine.folder, routine.order) = (folder, i)
            (item.sets, item.warmupSets, item.reps, item.weightKg, item.restSeconds) = (4, 2, 8, 62.5, 120)
            context.insert(routine)
            context.insert(item)
            item.routine = routine
        }
        try context.save()
        let all = try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))
        XCTAssertEqual(all.map(\.name), (0..<5).map { "模板 \($0)" })
        for routine in all {
            XCTAssertTrue(routine.sortedItems[0].setsData.isEmpty)
            XCTAssertEqual(routine.sortedItems[0].planned.summary(mode: .weightReps, unit: .kg, rest: true), "热身 2 组 + 4 组 × 8 次 · 62.5 kg · 休息 2 分钟")
            XCTAssertNil(routine.sortedItems[0].planned.setsText(mode: .weightReps, unit: .kg), "每组都一样，不用一组一组写")
        }
        // 复制、开始训练也不变
        let workout = WorkoutService.start(routine: all[1], in: context)
        XCTAssertEqual(workout.sortedEntries[0].sortedSets.map(\.reps), Array(repeating: 8, count: 6))
        XCTAssertEqual(workout.sortedEntries[0].sortedSets.filter { $0.kind != .warmup }.map(\.weightKg), [62.5, 62.5, 62.5, 62.5])
    }

    /// 旧版 App 改过组数后，每组的数对不上了，按旧版写的来，不能崩
    func testMismatchedDataFallsBack() throws {
        let item = makeRoutine().sortedItems[0]
        (item.sets, item.reps) = (5, 6)
        XCTAssertNil(item.each)
        XCTAssertEqual(text(item.planned.sets), "热0×6 60×6 60×6 60×6 60×6 60×6")
        // 组数没变，只改了第一组的重量，也是旧版写的
        let other = makeRoutine().sortedItems[0]
        other.weightKg = 65
        XCTAssertEqual(text(other.planned.sets), "热0×10 65×10 65×10 65×10")
        item.setsData = Data("坏的".utf8)
        XCTAssertEqual(item.planned.sets.count, 6)
    }

    // MARK: 改

    func testEditing() {
        var plan = PlannedExercise("bench_press", sets: pyramid)
        plan.workSets += 1
        XCTAssertEqual(text(plan.sets), "\(expected) 80×5", "加一组照抄上一组")
        plan.removeSet(at: 2)
        XCTAssertEqual(text(plan.sets), "热40×8 60×10 80×5 80×5", "只删这一组")
        plan.matchSets(to: 1)
        XCTAssertEqual(text(plan.sets), "热40×8 60×10 60×10 60×10", "热身组不跟着变")
        for _ in 0..<5 { plan.removeSet(at: plan.sets.count - 1) }
        XCTAssertEqual(text(plan.sets), "热40×8 60×10", "正式组至少留一组")
        plan.removeSet(at: 0)
        XCTAssertEqual(text(plan.sets), "60×10")
    }

    /// 连续改几组：重量 → 次数 → 下一组的重量，最后一格之后收起键盘
    func testNextCell() {
        let plan = PlannedExercise("bench_press", sets: Array(pyramid.prefix(2)))
        var cell: SetCell? = SetCell(item: "a", set: 0, field: .weight), path: [String] = []
        while let c = cell { path.append("\(c.set)\(c.field)"); cell = c.next(in: plan, .weightReps) }
        XCTAssertEqual(path, ["0weight", "0count", "1weight", "1count"])
        XCTAssertEqual(SetCell(item: "a", set: 0, field: .distance).next(in: plan, .cardio)?.set, 1)
    }

    func testWritesEverySet() {
        XCTAssertEqual(PlannedExercise("bench_press", sets: Array(pyramid.dropFirst())).setsText(mode: .weightReps, unit: .kg), "60×10 · 70×8 · 80×5 kg")
        XCTAssertEqual(PlannedExercise("bench_press", sets: pyramid).setsText(mode: .weightReps, unit: .kg), "热身 40×8，60×10 · 70×8 · 80×5 kg")
        XCTAssertEqual(PlannedExercise("bench_press", sets: [45.0, 135].map { PlannedSet(reps: 5, weightKg: WeightUnit.lb.toKg($0)) }).setsText(mode: .weightReps, unit: .lb), "45×5 · 135×5 lb")
        XCTAssertEqual(PlannedExercise("plank", sets: [60, 45].map { PlannedSet(reps: 0, durationSeconds: $0) }).setsText(mode: .duration, unit: .kg), "1 分钟 · 45 秒")
        XCTAssertEqual(PlannedExercise("pull_up", sets: [10, 8].map { PlannedSet(reps: $0) }).setsText(mode: .bodyweight, unit: .kg), "10 · 8 次")
        XCTAssertNil(PlannedExercise("squat", 4, 8).setsText(mode: .weightReps, unit: .kg))
    }

    /// 换动作时组数和次数留着，重量不能带到别的动作上
    func testReplacingAnExercise() throws {
        let routine = makeRoutine(), item = routine.sortedItems[0], fly = try XCTUnwrap(context.exercisesByKey()["db_fly"])
        RoutineService.replace(item, with: fly)
        XCTAssertEqual(item.exercise?.seedKey, "db_fly")
        XCTAssertEqual(text(item.planned.sets), "热0×8 0×10 0×8 0×5")
    }

    // MARK: 带到底

    func testStartsWithEachSetsOwnNumbers() throws {
        let workout = WorkoutService.start(routine: makeRoutine(), in: context), entries = workout.sortedEntries
        XCTAssertEqual(entries[0].sortedSets.map { "\(SetValues.number($0.weightKg))×\($0.reps)" }, ["40×8", "60×10", "70×8", "80×5"])
        XCTAssertEqual(entries[0].sortedSets.map(\.kind), [.warmup, .normal, .normal, .normal])
        XCTAssertEqual(entries[1].sortedSets.map(\.durationSeconds), [60, 45])
        XCTAssertEqual(entries[2].sortedSets.map(\.distanceMeters), [1500, 1000])
        // 每组要挂的片跟着变
        XCTAssertEqual(entries[0].sortedSets.dropFirst().map { PlateCalculator.solve(target: $0.weightKg, bar: 20, plates: PlateCalculator.kgPlates)?.perSide }, [[20], [25], [25, 5]])
    }

    func testDuplicateAndExport() throws {
        let routine = makeRoutine()
        RoutineService.duplicate(routine, in: context)
        let templates = try RoutineTransfer.decode(RoutineTransfer.encode([RoutineTransfer.template(routine)]))
        RoutineTransfer.insert(templates, in: context)
        let all = try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))
        XCTAssertEqual(all.count, 3)
        for routine in all { XCTAssertEqual(text(routine.sortedItems[0].planned.sets), expected, routine.name) }
        XCTAssertTrue(RoutineTransfer.text(routine, unit: .kg).contains("60×10 · 70×8 · 80×5 kg"))
    }

    func testBackupKeepsEverySet() throws {
        makeRoutine()
        let file = try BackupFile.decode(BackupService.makeFile(from: ModelContext(container), includesImages: true).encoded()), other = try Self.makeContainer()
        try BackupService.restore(file, mode: .replace, in: ModelContext(other))
        XCTAssertEqual(text(try XCTUnwrap(ModelContext(other).fetch(FetchDescriptor<Routine>()).first).sortedItems[0].planned.sets), expected)
        // 0.8.0 的备份没有每组的数，还是原来那样
        var old = file
        for i in old.routines[0].items.indices { old.routines[0].items[i].each = nil }
        let again = try Self.makeContainer()
        try BackupService.restore(BackupFile.decode(old.encoded()), mode: .replace, in: ModelContext(again))
        XCTAssertEqual(text(try XCTUnwrap(ModelContext(again).fetch(FetchDescriptor<Routine>()).first).sortedItems[0].planned.sets), "热0×10 60×10 60×10 60×10")
    }

    /// 朋友看得到每一组；自己照着练时次数和时长一组一组带过来，重量按自己的填；备注不分享
    func testSharingKeepsEverySet() throws {
        let content = SharedRoutine.Content(makeRoutine()), data = try JSONEncoder().encode(content)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("右肩"))
        let shared = SharedRoutine(routineID: "11111111-2222-4333-8444-555555555555", owner: MomentPerson(id: "a", name: "阿棠", relation: .friend), at: 1, content: try JSONDecoder().decode(SharedRoutine.Content.self, from: data))
        XCTAssertEqual(text(shared.content.items[0].allSets), expected)
        XCTAssertNotNil(shared.content.items[0].each)
        XCTAssertNil(shared.content.items[3].each, "每组都一样的不用多传")
        // 0.8.0 只看这几个数，也说得通
        XCTAssertEqual([shared.content.items[0].sets, shared.content.items[0].warmupSets, shared.content.items[0].reps], [3, 1, 10])
        XCTAssertEqual(shared.content.items[0].weightsKg, [60, 70, 80])

        let friend = try Self.makeContainer(), lines = SharedRoutineLibrary.lines(shared, in: friend.mainContext)
        XCTAssertEqual(text(lines[0].shown.sets), expected)
        let saved = SharedRoutineLibrary.save(shared, in: friend.mainContext).sortedItems
        XCTAssertEqual(text(saved[0].planned.sets), "热0×8 0×10 0×8 0×5")
        XCTAssertEqual(saved[1].planned.sets.map(\.durationSeconds), [60, 45])
        XCTAssertEqual(saved[2].planned.sets.map(\.distanceMeters), [1500, 1000])
    }

    // MARK: 训练中用语音

    /// 改一组、加一组，别的组不动
    func testVoiceKeepsOtherSets() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "set-table-tests")), timer = RestTimer(defaults: defaults)
        defer { timer.stop(); defaults.removePersistentDomain(forName: "set-table-tests") }
        for (said, expected) in [("62.5公斤8个", "✓62.5×8 70×8 80×5"), ("70公斤", "✓70×10 70×8 80×5"), ("8个", "✓60×8 70×8 80×5"), ("60公斤10个，70公斤9个", "✓60×10 ✓70×9 80×5")] {
            let routine = RoutineService.create(name: said, items: [PlannedExercise("bench_press", sets: Array(pyramid.dropFirst()))], in: context)
            let workout = WorkoutService.start(routine: routine, in: context), entry = workout.sortedEntries[0]
            let result = try XCTUnwrap(SpokenSetParser.parse(said, in: SpokenSetWriter.context(for: entry)), said)
            _ = SpokenSetWriter.write(result, to: entry, in: context, timer: timer)
            func state() -> String { entry.sortedSets.map { "\($0.isCompleted ? "✓" : "")\(SetValues.number($0.weightKg))×\($0.reps)" }.joined(separator: " ") }
            XCTAssertEqual(state(), expected, said)
            WorkoutService.addSet(to: entry, in: context)
            XCTAssertEqual(state(), "\(expected) 80×5", "加的那组照抄最后一组")
            XCTAssertEqual(routine.sortedItems[0].planned.setsText(mode: .weightReps, unit: .kg), "60×10 · 70×8 · 80×5 kg", "模板不变")
            context.delete(workout)
        }
    }
}
