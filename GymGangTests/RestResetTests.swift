import SwiftData
import XCTest
@testable import GymGang

/// 以前设过的休息换成推荐值：只换一次，不动历史、超级组和循环训练，出问题能恢复
@MainActor
final class RestResetTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private var saved: [String: Any?] = [:]
    private var oldBackups: Set<URL> = []
    private static let suite = "rest-reset-tests"
    /// 换之前和换的时间
    private let before = Date(timeIntervalSince1970: 1_750_000_000), now = Date(timeIntervalSince1970: 1_760_000_000)

    override func setUp() async throws {
        // 判断「休息多久」的代码直接读系统的设置
        for key in [Pref.defaultRest, RestReset.accountKey, RestReset.phoneKey] {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults().removePersistentDomain(forName: Self.suite)
        defaults = try XCTUnwrap(UserDefaults(suiteName: Self.suite))
        oldBackups = Set(BackupStore.list().map(\.url))
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
    }

    override func tearDown() async throws {
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        UserDefaults().removePersistentDomain(forName: Self.suite)
        for item in newBackups { try? BackupStore.delete(item) }
    }

    private var newBackups: [BackupStore.Item] { BackupStore.list().filter { !oldBackups.contains($0.url) } }
    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }

    @discardableResult
    private func routine(_ name: String, _ items: [(key: String, rest: Int, superset: String)]) throws -> Routine {
        let routine = Routine(name: name)
        context.insert(routine)
        for (i, row) in items.enumerated() {
            let item = RoutineItem(order: i, exercise: try exercise(row.key), restSeconds: row.rest)
            item.supersetID = row.superset
            context.insert(item)
            item.routine = routine
        }
        return routine
    }
    @discardableResult
    private func program(_ source: String, _ days: [[PlannedExercise]], done: Int = 0, isActive: Bool = true) -> Program {
        let program = Program(name: "计划", startDate: before, weeks: 1)
        (program.sourceKey, program.isActive) = (source, isActive)
        context.insert(program)
        for (i, items) in days.enumerated() {
            let day = ProgramDay(order: i, week: 1, title: "第 \(i + 1) 天", date: before, items: items)
            if i < done { day.status = .done }
            context.insert(day)
            day.program = program
        }
        return program
    }
    private func workout(_ rests: [(key: String, rest: Int, superset: String)], at date: Date, isFinished: Bool = true) throws -> Workout {
        let workout = Workout(name: "训练", startedAt: date)
        workout.endedAt = isFinished ? date.addingTimeInterval(3600) : nil
        context.insert(workout)
        for (i, row) in rests.enumerated() {
            let entry = WorkoutEntry(order: i, exercise: try exercise(row.key), restSeconds: row.rest)
            entry.supersetID = row.superset
            context.insert(entry)
            entry.workout = workout
            let set = SetEntry(order: 0, weightKg: 60, reps: 8)
            set.isCompleted = true
            context.insert(set)
            set.entry = entry
        }
        return workout
    }
    private func rests(_ routine: Routine) -> [Int] { routine.sortedItems.map(\.restSeconds) }
    private func rests(_ program: Program) -> [[Int]] { program.sortedDays.map { $0.items.map(\.restSeconds) } }

    // MARK: - 换

    func testOldSettingsTemplatesAndPlansBecomeTheRecommendation() async throws {
        defaults.set(90, forKey: Pref.defaultRest)
        let squat = try exercise("squat"), curl = try exercise("barbell_curl")
        (squat.defaultRest, squat.note, squat.isFavorite, curl.defaultRest) = (240, "脚尖外八", true, 30)
        let old = try routine("旧模板", [("squat", 90, ""), ("db_bench", 60, ""), ("lateral_raise", 90, ""), ("treadmill_run", 90, "")])
        old.sortedItems[3].sets = 1
        let active = program("", [[.init("squat", 3, 5, rest: 90)], [.init("bench_press", 3, 5, rest: 300), .init("plank", 3, 0, rest: 90)]], done: 1)
        let paused = program("", [[.init("deadlift", 3, 5, rest: 90)]], isActive: false)
        let done = active.sortedDays[0]
        done.workoutID = UUID()

        let ran = await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertTrue(ran)
        XCTAssertEqual(defaults.integer(forKey: Pref.defaultRest), 0, "按动作推荐")
        XCTAssertEqual([squat, curl].map(\.defaultRest), [0, 0])
        XCTAssertEqual([squat, curl].map { $0.effectiveRest(defaults) }, [180, 60])
        XCTAssertEqual(rests(old), [180, 120, 60, 0])
        XCTAssertEqual(rests(active), [[180], [180, 45]], "练完的日子也换，下一周期会照抄")
        XCTAssertEqual(rests(paused), [[180]], "以后可能重新启用")
        // 别的都没动
        XCTAssertEqual([squat.note, "\(squat.isFavorite)"], ["脚尖外八", "true"])
        XCTAssertEqual(old.sortedItems.map(\.sets), [3, 3, 3, 1])
        XCTAssertEqual(active.sortedDays.map(\.status), [.done, .pending])
        XCTAssertNotNil(done.workoutID)
        XCTAssertEqual(active.sortedDays[1].items.map(\.reps), [5, 0])
        XCTAssertFalse(context.hasChanges, "已经存好")
    }

    func testSecondLaunchKeepsWhatTheUserSetsLater() async throws {
        defaults.set(90, forKey: Pref.defaultRest)
        let old = try routine("旧模板", [("squat", 90, "")]), active = program("", [[.init("squat", 3, 5, rest: 90)]])
        await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertEqual(rests(old), [180])

        // 之后手动设的
        defaults.set(75, forKey: Pref.defaultRest)
        try exercise("db_bench").defaultRest = 100
        old.sortedItems[0].restSeconds = 240
        active.sortedDays[0].items = [.init("squat", 3, 5, rest: 210)]
        try context.save()
        for _ in 0..<2 {
            let ran = await RestReset.run(in: context, defaults: defaults, now: now.addingTimeInterval(86400))
            XCTAssertFalse(ran)
        }
        XCTAssertEqual(defaults.integer(forKey: Pref.defaultRest), 75)
        XCTAssertEqual(try exercise("db_bench").defaultRest, 100)
        XCTAssertEqual(rests(old), [240])
        XCTAssertEqual(rests(active), [[210]])
        XCTAssertEqual(newBackups.count, 1)
    }

    func testNothingToChangeMakesNoBackup() async throws {
        let ran = await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertTrue(ran)
        XCTAssertEqual(newBackups, [])
        // 新装的手机以后设的也不会被换掉
        try exercise("squat").defaultRest = 200
        await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertEqual(try exercise("squat").defaultRest, 200)
    }

    // MARK: - 不换

    func testSupersetsCircuitsAndDeliberateRestStay() async throws {
        let superset = try routine("超级组", [("bench_press", 90, ""), ("barbell_curl", 30, "A"), ("triceps_pushdown", 30, "A"), ("lateral_raise", 90, "")])
        let circuit = try routine("循环", [("goblet_squat", 20, ""), ("push_up", 20, ""), ("seated_row", 75, ""), ("squat", 90, "")])
        // 只有一个动作歇得短不算循环
        let single = try routine("普通", [("squat", 90, ""), ("plank", 30, ""), ("barbell_curl", 90, ""), ("pull_up", 0, "")])
        var intervals = PlannedExercise("treadmill_run", sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 60), count: 5), rest: 60)
        intervals.note = "快跑"
        let active = program("", [[intervals, .init("treadmill_run", sets: [PlannedSet(reps: 0, durationSeconds: 1200)], rest: 90)]])
        let mine = Exercise(name: "我的动作", muscle: .chest, equipment: .barbell)
        context.insert(mine)
        mine.defaultRest = 100
        XCTAssertNil(mine.recommendedRest)
        let custom = Routine(name: "自建")
        context.insert(custom)
        let item = RoutineItem(order: 0, exercise: mine, restSeconds: 110)
        context.insert(item)
        item.routine = custom

        await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertEqual(rests(superset), [180, 30, 30, 60])
        XCTAssertEqual(rests(circuit), [20, 20, 75, 180], "歇完一轮的 75 秒也属于循环")
        XCTAssertEqual(rests(single), [180, 45, 60, 0], "故意不休息的照旧")
        XCTAssertEqual(rests(active), [[60, 0]], "间歇跑照旧，一直跑到底的不用休息")
        XCTAssertEqual([mine.defaultRest, rests(custom)[0]], [100, 110], "没有推荐值可换")
    }

    /// 从内置计划启用的：循环计划一点不变，力量周期的三大项按当天的强度
    func testEnabledLibraryPlans() async throws {
        func enable(_ key: String) throws -> Program {
            let t = try XCTUnwrap(ProgramLibrary.template(key))
            return ProgramService.activate(t.draft, start: before, weekdays: PlanSchedule.defaultWeekdays(t.days.count), autoPostpone: false, in: context)
        }
        let circuit = try enable("cut_circuit_3"), arms = try enable("focus_arms"), cardio = try enable("cut_strength_cardio_4")
        let cycle = ProgramService.activate(PlanDraft(sourceKey: StrengthCycle.key, name: "x", summary: "", weeks: 9, base: [], progression: .strengthCycle(.init(squat: 100, bench: 80, deadlift: 120))),
                                            start: before, weekdays: [2, 4, 6], autoPostpone: false, in: context)
        let (oldCircuit, oldCycle) = (rests(circuit), rests(cycle))
        await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertEqual(rests(circuit), oldCircuit)
        XCTAssertEqual(rests(arms)[0], [150, 60, 90, 90, 60], "只有超级组照旧")
        XCTAssertEqual(rests(arms)[2], [60, 60, 45, 45, 60])
        XCTAssertEqual(rests(cardio)[0], [180, 150, 120, 90, 0])
        XCTAssertEqual(rests(cardio)[2], [30, 30, 30, 60, 45, 0])
        XCTAssertEqual(rests(cycle)[0], [180, 120, 90, 120, 45])
        XCTAssertEqual(rests(cycle).suffix(3), [[240], [240], [240]], "测试周")
        XCTAssertEqual(rests(cycle).map { $0[0] }, oldCycle.map { $0[0] })
    }

    func testHistoryStaysAndIsNotCopiedForward() async throws {
        defaults.set(90, forKey: Pref.defaultRest)
        let rows = [("squat", 90, ""), ("barbell_curl", 90, "A"), ("triceps_pushdown", 90, "A"), ("db_bench", 90, "")]
        let old = try workout(rows, at: before)
        await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertEqual(old.sortedEntries.map(\.restSeconds), [90, 90, 90, 90], "历史记录不改")

        // 照着旧训练再练、存成模板：用推荐值；之后练的照原样
        UserDefaults.standard.set(defaults.double(forKey: RestReset.phoneKey), forKey: RestReset.phoneKey)
        try exercise("db_bench").defaultRest = 100
        XCTAssertEqual(HistoryActions.planned(from: old).map(\.restSeconds), [180, 90, 90, 100])
        XCTAssertEqual(rests(HistoryActions.saveRoutine(from: old, name: "旧", in: context)), [180, 90, 90, 100])
        XCTAssertEqual(rests(try WorkoutService.saveAsRoutine(old, name: "旧", in: context)), [180, 90, 90, 100])
        let new = try workout(rows, at: now.addingTimeInterval(60))
        XCTAssertEqual(HistoryActions.planned(from: new).map(\.restSeconds), [90, 90, 90, 90])
        XCTAssertEqual(rests(HistoryActions.saveRoutine(from: new, name: "新", in: context)), [90, 90, 90, 90])
    }

    func testWaitsForTheWorkoutInProgress() async throws {
        defaults.set(90, forKey: Pref.defaultRest)
        let old = try routine("旧模板", [("squat", 90, "")]), running = try workout([("squat", 90, "")], at: before, isFinished: false)
        try context.save()
        let early = await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertFalse(early)
        XCTAssertEqual([rests(old)[0], running.sortedEntries[0].restSeconds, defaults.integer(forKey: Pref.defaultRest)], [90, 90, 90])
        running.endedAt = now
        try context.save()
        let later = await RestReset.run(in: context, defaults: defaults, now: now)
        XCTAssertTrue(later)
        XCTAssertEqual([rests(old)[0], running.sortedEntries[0].restSeconds, defaults.integer(forKey: Pref.defaultRest)], [180, 90, 0])
    }

    // MARK: - 恢复

    /// 用「数据备份」页的「替换」恢复旧值；再把替换前的备份合并回来，之后练的也不会丢
    func testOldValuesCanBeRestored() async throws {
        defaults.set(90, forKey: Pref.defaultRest)
        try exercise("squat").defaultRest = 240
        try routine("旧模板", [("squat", 100, ""), ("barbell_curl", 50, "")])
        program("", [[.init("bench_press", 3, 5, rest: 110)]])
        await RestReset.run(in: context, defaults: defaults, now: now)
        let backup = try XCTUnwrap(newBackups.first)
        _ = try workout([("squat", 180, "")], at: now.addingTimeInterval(60))
        try context.save()
        let later = try BackupService.makeFile(from: ModelContext(container), includesImages: false)

        let file = try BackupFile.decode(Data(contentsOf: backup.url))
        _ = try BackupService.restore(file, mode: .replace, in: ModelContext(container))
        BackupPreferences.restore(file.preferences, overwrite: true, to: defaults)
        _ = try BackupService.restore(later, mode: .merge, in: ModelContext(container))
        let fresh = ModelContext(container)
        XCTAssertEqual(defaults.integer(forKey: Pref.defaultRest), 90)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Exercise>()).first { $0.seedKey == "squat" }?.defaultRest, 240)
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Routine>()).map(rests), [[100, 50]])
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Program>()).map(rests), [[[110]]])
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<Workout>()), 1)
        // 恢复后不会又被换掉
        let again = await RestReset.run(in: fresh, defaults: defaults, now: now)
        XCTAssertFalse(again)
    }
}
