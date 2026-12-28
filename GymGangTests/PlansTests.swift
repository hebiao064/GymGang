import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class PlansTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let cal = Calendar.training

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }

    // MARK: 内置计划

    func testLibraryIsValid() {
        let all = ProgramLibrary.all
        XCTAssertGreaterThanOrEqual(all.count, 18)
        XCTAssertEqual(Set(all.map(\.key)).count, all.count)
        for t in all {
            XCTAssertFalse(t.days.isEmpty, t.key)
            XCTAssertFalse(t.notes.isEmpty, t.key)
            for day in t.days {
                XCTAssertGreaterThanOrEqual(day.items.count, 3, "\(t.key) \(day.title)")
                XCTAssertLessThanOrEqual(day.workSets, PlanBuilder.maxDailySets, "\(t.key) \(day.title)")
                XCTAssertEqual(Set(day.items.map(\.exerciseKey)).count, day.items.count, "\(t.key) \(day.title) 有重复动作")
                for item in day.items { XCTAssertNotNil(PlanMath.catalog[item.exerciseKey], "\(t.key) \(item.exerciseKey)") }
                // 超级组必须相邻且至少两个动作
                let ids = day.items.map(\.supersetID)
                XCTAssertEqual(Supersets.normalized(ids), ids, "\(t.key) \(day.title)")
            }
        }
        for c in PlanTemplate.Category.allCases { XCTAssertFalse(ProgramLibrary.templates(in: c).isEmpty, c.title) }
    }

    func testParse() throws {
        let day = try XCTUnwrap(ProgramLibrary.parse("推: bench_press 4x8/150, plank 3x45s/60, incline_walk 1x20m/0*A").first)
        XCTAssertEqual(day.title, "推")
        XCTAssertEqual(day.items.map(\.workSets), [4, 3, 1])
        XCTAssertEqual(day.items.map(\.restSeconds), [150, 60, 0])
        XCTAssertEqual(day.items.map(\.durationSeconds), [0, 45, 1200])
        XCTAssertEqual(day.items.last?.supersetID, "A")
    }

    func testDraftProgression() {
        var draft = PlanDraft(name: "x", summary: "", weeks: 8, base: ProgramLibrary.parse("推: bench_press 4x8, plank 3x45s"), progression: .addReps, deloadEvery: 4)
        XCTAssertEqual((1...5).map { draft.days(week: $0)[0].items[0].reps }, [8, 9, 10, 8, 8])
        XCTAssertEqual(draft.days(week: 4)[0].items[0].workSets, 3)
        XCTAssertEqual(draft.days(week: 2)[0].items[1].reps, 0)
        draft.progression = .addLoad
        XCTAssertEqual((1...3).map { draft.days(week: $0)[0].items[0].reps }, [8, 7, 6])
        draft.progression = .steady
        XCTAssertEqual(draft.days(week: 3), draft.base)
    }

    // MARK: 力量周期

    func testStrengthCycle() throws {
        let maxes = StrengthCycle.Maxes(squat: 140, bench: 100, deadlift: 180)
        let first = StrengthCycle.days(week: 1, maxes: maxes)
        XCTAssertEqual(first.count, 3)
        let squat = first[0].items[0]
        XCTAssertEqual(squat.exerciseKey, "squat")
        XCTAssertEqual(squat.weightKg, 97.5) // 140 × 70% = 98，取到 2.5 的倍数
        XCTAssertEqual(squat.warmupSets, 2)
        for week in 1...9 {
            for day in StrengthCycle.days(week: week, maxes: maxes) {
                for set in day.items[0].sets { XCTAssertEqual(set.weightKg.truncatingRemainder(dividingBy: 2.5), 0) }
            }
        }
        let test = StrengthCycle.days(week: 9, maxes: maxes)
        XCTAssertEqual(test.map { $0.items[0].exerciseKey }, ["squat", "bench_press", "deadlift"])
        XCTAssertEqual(test[1].items[0].sets.map(\.weightKg), [50, 70, 85, 95, 100, 102.5])
        XCTAssertEqual(StrengthCycle.days(week: 1, maxes: .init())[0].items[0].weightKg, 0)
        XCTAssertLessThan(StrengthCycle.heavy(week: 4).percent, StrengthCycle.heavy(week: 3).percent)
    }

    func testStrengthCycleForLightLifter() {
        let maxes = StrengthCycle.Maxes(squat: 40, bench: 40, deadlift: 40)
        // 40 × 40% = 16、40 × 55% = 22，都不低于 20 kg 空杠；第 1 周正式组 40 × 70% = 28，取到 27.5
        XCTAssertEqual(StrengthCycle.days(week: 1, maxes: maxes)[0].items[0].sets.prefix(3).map(\.weightKg), [20, 22.5, 27.5])
        // 40 × 102.5% = 41 会取回 40，测试的最后一次至少多一档
        XCTAssertEqual(StrengthCycle.days(week: 9, maxes: maxes)[1].items[0].sets.map(\.weightKg), [20, 27.5, 35, 37.5, 40, 42.5])
        XCTAssertEqual(StrengthCycle.days(week: 9, maxes: .init())[1].items[0].sets.map(\.weightKg), [0, 0, 0, 0, 0, 0])
        // 磅制空杠是 45 lb
        let step = StrengthCycle.step(for: .lb)
        XCTAssertEqual(WeightUnit.lb.fromKg(StrengthCycle.warmup(WeightUnit.lb.toKg(90), 0.4, work: WeightUnit.lb.toKg(65), step: step)), 45, accuracy: 0.001)
    }

    func testWavePlanDeloadsAfterEachRound() throws {
        let draft = try XCTUnwrap(ProgramLibrary.template("strength_wave_4")).draft
        XCTAssertEqual((1...draft.weeks).filter { draft.isDeload(week: $0) }, [4, 8])
        XCTAssertEqual([1, 2, 3, 5, 6, 7].map { draft.days(week: $0)[0].items[0].reps }, [5, 4, 3, 5, 4, 3])
    }

    // MARK: 日期

    func testScheduleDates() {
        // 2026-01-01 是周四
        let dates = PlanSchedule.dates(from: date(2026, 1, 1), weekdays: [2, 4, 6], count: 4)
        XCTAssertEqual(dates, [date(2026, 1, 2), date(2026, 1, 5), date(2026, 1, 7), date(2026, 1, 9)])
        XCTAssertEqual(PlanSchedule.dates(from: date(2026, 1, 1), weekdays: [5], count: 1), [date(2026, 1, 1)])
        XCTAssertTrue(PlanSchedule.dates(from: date(2026, 1, 1), weekdays: [], count: 3).isEmpty)
        for n in 1...7 { XCTAssertEqual(PlanSchedule.defaultWeekdays(n).count, n) }
    }

    func testPostpone() {
        let pending = [date(2026, 1, 5), date(2026, 1, 7), date(2026, 1, 9)]
        XCTAssertEqual(PlanSchedule.postponed(pending, today: date(2026, 1, 8)), [date(2026, 1, 8), date(2026, 1, 10), date(2026, 1, 12)])
        XCTAssertEqual(PlanSchedule.postponed(pending, today: date(2026, 1, 5)), pending)
        XCTAssertEqual(PlanSchedule.postponed(pending, today: date(2026, 1, 1)), pending)
        XCTAssertEqual(PlanSchedule.postponed([], today: date(2026, 1, 1)), [])
    }

    // MARK: 加重

    func testIncreaseRounding() {
        XCTAssertEqual(PlanLoad.increased(100, by: 0.05), 105)
        XCTAssertEqual(PlanLoad.increased(100, by: 0.025), 102.5)
        XCTAssertEqual(PlanLoad.increased(60, by: 0.025), 62.5)
        XCTAssertEqual(PlanLoad.increased(10, by: 0.05), 10.5)
        XCTAssertEqual(PlanLoad.increased(0, by: 0.05), 0)
        XCTAssertEqual(PlanLoad.increased(80, by: 0), 80)
        XCTAssertLessThan(PlanLoad.increased(30, by: 0.05, assisted: true), 30)
    }

    func testNextCycleOnlyWritesFirstOccurrence() {
        let days: [[PlannedExercise]] = [[.init("bench_press", 3, 8)], [.init("bench_press", 3, 8), .init("squat", sets: [PlannedSet(reps: 5, weightKg: 100)])]]
        let next = PlanLoad.nextCycle(days, increase: 0.05, lastWeight: { $0 == "bench_press" ? 80 : 0 }, isAssisted: { _ in false })
        XCTAssertEqual(next[0][0].weightKg, 85) // 84 向上取到 2.5 的倍数
        XCTAssertEqual(next[1][0].weightKg, 0)
        XCTAssertEqual(next[1][1].weightKg, 105)
    }

    func testNextCycleFollowsActualWeight() {
        // 上一轮生成时写了 85，后来实际练到 100：以 100 为准，不能退回去
        let days: [[PlannedExercise]] = [[.init("bench_press", sets: [PlannedSet(reps: 8, weightKg: 40, kind: .warmup), PlannedSet(reps: 8, weightKg: 85)])], [.init("bench_press", 1, 8)]]
        let next = PlanLoad.nextCycle(days, increase: 0.025, lastWeight: { _ in 100 }, isAssisted: { _ in false })
        XCTAssertEqual(next[0][0].sets.map(\.weightKg), [0, 102.5])
        XCTAssertEqual(next[1][0].weightKg, 0)
        XCTAssertEqual(PlanLoad.nextCycle(days, increase: 0, lastWeight: { _ in 100 }, isAssisted: { _ in false })[0][0].weightKg, 100)
        // 没有训练记录时按写明的重量加
        XCTAssertEqual(PlanLoad.nextCycle(days, increase: 0.05, lastWeight: { _ in 0 }, isAssisted: { _ in false })[0][0].weightKg, 90) // 89.25
        // 逐周写明重量的保持自己的安排
        let own: [[PlannedExercise]] = [60, 80].map { [.init("squat", sets: [PlannedSet(reps: 5, weightKg: $0)])] }
        XCTAssertEqual(PlanLoad.nextCycle(own, increase: 0.05, lastWeight: { _ in 80 }, isAssisted: { _ in false }).map { $0[0].weightKg }, [65, 85]) // 63、84
    }

    // MARK: 智能定制

    func testBuilderSummaryUsesRealDuration() {
        let r = PlanRequest(daysPerWeek: 3, minutes: 90)
        let days = PlanBuilder.build(r)
        let minutes = days.map { PlanMath.minutes($0.items) }
        XCTAssertTrue(PlanBuilder.draft(r, days: days).summary.contains("\(minutes.max()!) 分钟"))
    }

    func testReplaceExercise() {
        let bench = PlannedExercise("bench_press", sets: Array(repeating: PlannedSet(reps: 8, weightKg: 60), count: 4), rest: 150, note: "热身")
        let same = bench.replaced(by: PlannedExercise("db_bench", 3, 10), from: .weightReps, to: .weightReps)
        XCTAssertEqual([same.workSets, same.reps, same.restSeconds], [4, 8, 150])
        XCTAssertEqual(same.weightKg, 0)
        let plank = PlannedExercise("plank", sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3), rest: 60)
        let timed = bench.replaced(by: plank, from: .weightReps, to: .duration)
        XCTAssertEqual([timed.workSets, timed.reps, timed.durationSeconds, timed.restSeconds], [4, 0, 45, 60])
        // 20 分钟有氧换成平板支撑，不能变成平板支撑 20 分钟；有氧之间互换则保留时长
        let walk = PlannedExercise("incline_walk", sets: [PlannedSet(reps: 0, durationSeconds: 720)], rest: 0)
        XCTAssertEqual(walk.replaced(by: plank, from: .cardio, to: .duration).sets, plank.sets)
        let bike = PlannedExercise("stationary_bike", sets: [PlannedSet(reps: 0, durationSeconds: 1200)], rest: 0)
        XCTAssertEqual(walk.replaced(by: bike, from: .cardio, to: .cardio).durationSeconds, 720)
    }

    func testBuilderConstraints() {
        for goal in PlanRequest.Goal.allCases {
            for experience in PlanRequest.Experience.allCases {
                for days in 2...6 {
                    for minutes in [30, 60, 90] {
                        for equipment in [PlanRequest.gym, PlanRequest.home, [.bodyweight]] {
                            for seed in [0, 5] {
                                var r = PlanRequest(goal: goal, experience: experience, daysPerWeek: days, minutes: minutes)
                                r.equipment = equipment
                                r.hasBar = equipment == PlanRequest.gym
                                r.seed = seed
                                check(r)
                            }
                        }
                    }
                }
            }
        }
    }

    private func check(_ r: PlanRequest) {
        let plan = PlanBuilder.build(r)
        let label = "\(r.goal) \(r.experience) \(r.daysPerWeek) 天 \(r.minutes) 分 \(r.equipment.count) 种器材"
        XCTAssertEqual(plan.count, r.daysPerWeek, label)
        var weekly: [Muscle: Int] = [:]
        for day in plan {
            XCTAssertLessThanOrEqual(day.workSets, PlanBuilder.maxDailySets, label)
            XCTAssertEqual(Set(day.items.map(\.exerciseKey)).count, day.items.count, label)
            for item in day.items { XCTAssertTrue(PlanBuilder.isAllowed(item.exerciseKey, r), "\(label) \(item.exerciseKey)") }
            for (m, n) in PlanMath.primarySets(day.items) { weekly[m, default: 0] += n }
        }
        for m in [Muscle.chest, .back, .legs, .shoulders] {
            let sets = weekly[m] ?? 0
            XCTAssertLessThanOrEqual(sets, 22, "\(label) \(m.title)")
            if r.equipment == PlanRequest.gym, r.minutes >= 60, r.daysPerWeek >= 3 { XCTAssertGreaterThanOrEqual(sets, 6, "\(label) \(m.title)") }
        }
    }

    func testBuilderRespectsExclusionsAndSeed() {
        var r = PlanRequest(experience: .intermediate, daysPerWeek: 4)
        r.excludedMuscles = [.legs, .glutes]
        r.excludedKeys = ["bench_press"]
        let plan = PlanBuilder.build(r)
        let keys = plan.flatMap(\.items).map(\.exerciseKey)
        XCTAssertEqual(plan.count, 4)
        XCTAssertFalse(keys.contains("bench_press"))
        XCTAssertFalse(keys.contains { [.legs, .glutes].contains(PlanMath.catalog[$0]?.muscle) })
        XCTAssertEqual(keys, PlanBuilder.build(r).flatMap(\.items).map(\.exerciseKey))
        r.seed = 1
        XCTAssertNotEqual(keys, PlanBuilder.build(r).flatMap(\.items).map(\.exerciseKey))

        r.excludedMuscles = [.legs, .glutes, .chest, .back, .shoulders]
        XCTAssertTrue(PlanBuilder.build(r).isEmpty)
        XCTAssertFalse(PlanBuilder.warnings(r, days: []).isEmpty)
    }

    func testBuilderPoolUsesCatalogKeys() {
        for (muscle, patterns) in PlanBuilder.pool {
            for key in patterns.flatMap(\.keys) { XCTAssertEqual(PlanMath.catalog[key]?.muscle, muscle, key) }
        }
        for key in PlanBuilder.needsBar.union(PlanBuilder.hard) { XCTAssertNotNil(PlanMath.catalog[key], key) }
        let r = PlanRequest()
        let options = PlanBuilder.alternatives(to: "bench_press", request: r, excluding: ["db_bench"])
        XCTAssertFalse(options.isEmpty)
        XCTAssertFalse(options.contains("bench_press") || options.contains("db_bench"))
    }

    // MARK: 动作编辑与超级组

    func testPlannedExerciseEditing() {
        var item = PlannedExercise("bench_press", 3, 8)
        item.weightKg = 60
        item.warmupSets = 2
        XCTAssertEqual(item.sets.map(\.kind), [.warmup, .warmup, .normal, .normal, .normal])
        XCTAssertEqual(item.sets.map(\.weightKg), [0, 0, 60, 60, 60]) // 热身不写重量，开始时按正式组推算
        item.workSets = 5
        XCTAssertEqual(item.workSets, 5)
        item.workSets = 0
        XCTAssertEqual(item.workSets, 1)
        item.warmupSets = 0
        XCTAssertEqual(item.sets.count, 1)
        XCTAssertEqual(item.summary(mode: .weightReps, unit: .kg), "1 组 × 8 次 · 60 kg")
        // 没写重量的组沿用上次，不是 0 公斤
        item.sets = [PlannedSet(reps: 8), PlannedSet(reps: 8, weightKg: 60)]
        XCTAssertEqual(item.summary(mode: .weightReps, unit: .kg), "2 组 × 8 次 · 部分组 60 kg")
        XCTAssertEqual(item.summary(mode: .bodyweight, unit: .kg), "2 组 × 8 次 · 部分组 负重 60 kg")
        item.sets.append(PlannedSet(reps: 8, weightKg: 70))
        XCTAssertEqual(item.summary(mode: .weightReps, unit: .kg), "3 组 × 8 次 · 部分组 60–70 kg")
    }

    func testSupersets() {
        XCTAssertEqual(Supersets.normalized(["a", "", "a", "b", "b"]), ["", "", "", "b", "b"])
        let split = Supersets.normalized(["a", "a", "", "a", "a"])
        XCTAssertEqual(Array(split.prefix(3)), ["a", "a", ""])
        XCTAssertEqual(split[3], split[4])
        XCTAssertNotEqual(split[3], "a")
        let linked = Supersets.linked(["", "", "b", "b"], at: 1)
        XCTAssertEqual(linked, ["", "b", "b", "b"])
        XCTAssertEqual(Supersets.unlinked(["a", "a"], at: 0), ["", ""])
        XCTAssertEqual(Supersets.linked(["a"], at: 0), ["a"])
    }

    func testRecentRoutineOrder() {
        XCTAssertEqual(RoutineService.recent(["推", "拉", "腿"], usedNames: ["腿", "自由训练", "推", "腿"]), [2, 0, 1])
    }

    // MARK: 启用计划

    private func activate(_ key: String = "ppl_3", start: Date, weeks: Int = 2) throws -> Program {
        var draft = try XCTUnwrap(ProgramLibrary.template(key)).draft
        draft.weeks = weeks
        return ProgramService.activate(draft, start: start, weekdays: [2, 4, 6], autoPostpone: true, in: context)
    }

    func testActivateKeepsOneActiveProgram() throws {
        let first = try activate(start: date(2026, 1, 5))
        let second = try activate("upper_lower_4", start: date(2026, 1, 5))
        XCTAssertFalse(first.isActive)
        XCTAssertTrue(second.isActive)
        XCTAssertTrue(ProgramService.active(in: context) === second)
        XCTAssertEqual(second.sortedDays.count, 8)
        XCTAssertEqual(second.sortedDays.map(\.week), [1, 1, 1, 1, 2, 2, 2, 2])
        XCTAssertEqual(second.sortedDays.map(\.date), PlanSchedule.dates(from: date(2026, 1, 5), weekdays: [2, 4, 6], count: 8))
    }

    func testSyncPostponesAndRespectsSwitch() throws {
        let program = try activate(start: date(2026, 1, 5))
        ProgramService.setStatus(.skipped, for: program.sortedDays[0], in: context)
        ProgramService.sync(in: context, today: date(2026, 1, 9))
        XCTAssertEqual(program.sortedDays[0].date, date(2026, 1, 5))
        XCTAssertEqual(program.sortedDays[1].date, date(2026, 1, 9))
        XCTAssertEqual(program.sortedDays[2].date, date(2026, 1, 11))
        program.autoPostpone = false
        ProgramService.sync(in: context, today: date(2026, 2, 1))
        XCTAssertEqual(program.sortedDays[1].date, date(2026, 1, 9))
    }

    func testFinishMarksDayDoneAndNextCycleAddsWeight() throws {
        let today = cal.startOfDay(for: Date())
        let program = try activate(start: today, weeks: 1)
        let day = program.sortedDays[2]
        let workout = WorkoutService.start(name: day.title, planned: day.items, programDay: day, in: context)
        let set = try XCTUnwrap(workout.sortedEntries.first?.sortedSets.first)
        set.weightKg = 100
        set.isCompleted = true
        WorkoutService.finish(workout, in: context)
        XCTAssertEqual(day.status, .done)
        ProgramService.sync(in: context)
        XCTAssertEqual(day.date, cal.startOfDay(for: workout.startedAt))
        XCTAssertEqual(program.progress.done, 1)

        for other in program.sortedDays.prefix(2) { ProgramService.setStatus(.skipped, for: other, in: context) }
        XCTAssertTrue(program.progress.isFinished)
        let next = ProgramService.startNextCycle(of: program, start: today, weekdays: [2, 4, 6], increase: 0.05, unit: .kg, in: context)
        XCTAssertEqual(next.cycle, 2)
        XCTAssertFalse(program.isActive)
        XCTAssertEqual(next.progress.pending, 3)
        XCTAssertEqual(next.sortedDays[2].items.first?.exerciseKey, "squat")
        XCTAssertEqual(next.sortedDays[2].items.first?.weightKg, 105)
    }

    func testMoveWithFollowing() throws {
        let program = try activate(start: date(2026, 1, 5))
        let days = program.sortedDays
        ProgramService.move(days[1], to: date(2026, 1, 9), withFollowing: true, in: context)
        XCTAssertEqual(days.prefix(3).map(\.date), [date(2026, 1, 5), date(2026, 1, 9), date(2026, 1, 11)])
        ProgramService.move(days[0], to: date(2026, 1, 6), withFollowing: false, in: context)
        XCTAssertEqual(days[1].date, date(2026, 1, 9))
    }

    // MARK: 模板

    private func makeRoutine() -> Routine {
        var row = PlannedExercise("barbell_row", 4, 8, rest: 120, note: "收肩胛")
        row.supersetID = "s"
        row.weightKg = 60
        row.warmupSets = 1
        return RoutineService.create(name: "拉日", items: [row, PlannedExercise("face_pull", sets: [PlannedSet(reps: 15)], supersetID: "s"), PlannedExercise("plank", sets: [PlannedSet(reps: 0, durationSeconds: 45)])], in: context)
    }

    func testRoutineExportImportRoundTrip() throws {
        let routine = makeRoutine()
        let data = RoutineTransfer.encode([RoutineTransfer.template(routine)])
        XCTAssertEqual(try JSONDecoder().decode(RoutineTransfer.File.self, from: data).format, "gymgang.routines")
        let templates = try RoutineTransfer.decode(data)
        XCTAssertEqual(templates, [RoutineTransfer.template(routine)])
        XCTAssertEqual(RoutineTransfer.insert(templates, in: context), [])
        let all = try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))
        XCTAssertEqual(all.map(\.name), ["拉日", "拉日 2"])
        let copy = try XCTUnwrap(all.last)
        XCTAssertEqual(copy.sortedItems.compactMap { $0.exercise?.seedKey }, ["barbell_row", "face_pull", "plank"])
        XCTAssertEqual(copy.sortedItems[0].weightKg, 60)
        XCTAssertEqual(copy.sortedItems[0].warmupSets, 1)
        XCTAssertEqual(copy.sortedItems[2].durationSeconds, 45)
        let text = RoutineTransfer.text(routine, unit: .kg)
        XCTAssertTrue(text.contains("1. 杠铃划船  热身 1 组 + 4 组 × 8 次 · 60 kg\n"), text)
        XCTAssertFalse(text.contains("收肩胛"), "用户自己写的备注不发出去")
    }

    func testImportCreatesMissingExerciseAndClamps() throws {
        let json = """
        {"format":"liftlog.routines","version":1,"routines":[{"name":" ","folder":"","note":"","items":[
        {"key":"","name":"我的独门动作","muscle":"back","equipment":"cable","mode":"weightReps","sets":999,"warmupSets":-3,"reps":-1,"weightKg":-5,"durationSeconds":0,"distanceMeters":0,"restSeconds":99999,"note":"","superset":""}]}]}
        """
        let templates = try RoutineTransfer.decode(Data(json.utf8))
        XCTAssertEqual(templates[0].name, "导入的模板")
        XCTAssertEqual(RoutineTransfer.insert(templates, in: context), ["我的独门动作"])
        let item = try XCTUnwrap(try context.fetch(FetchDescriptor<Routine>()).first?.sortedItems.first)
        XCTAssertEqual([item.sets, item.warmupSets, item.reps, item.restSeconds], [20, 0, 0, 3600])
        XCTAssertEqual(item.weightKg, 0)
        XCTAssertEqual(item.exercise?.muscle, .back)
    }

    func testImportRejectsBadFiles() {
        func error(_ text: String) -> RoutineTransfer.ImportError? {
            do { _ = try RoutineTransfer.decode(Data(text.utf8)); return nil } catch { return error as? RoutineTransfer.ImportError }
        }
        XCTAssertEqual(error("不是 JSON"), .notRoutineFile)
        XCTAssertEqual(error("{\"format\":\"other\",\"version\":1}"), .notRoutineFile)
        XCTAssertEqual(error("{\"format\":\"gymgang.routines\",\"version\":9,\"routines\":[]}"), .newerVersion)
        XCTAssertEqual(error("{\"format\":\"gymgang.routines\",\"version\":1,\"routines\":[]}"), .empty)
    }

    func testDuplicateAndRemove() throws {
        let routine = makeRoutine()
        RoutineService.create(name: "腿日", in: context)
        RoutineService.duplicate(routine, in: context)
        let all = try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))
        XCTAssertEqual(all.map(\.name), ["拉日", "拉日 副本", "腿日"])
        XCTAssertEqual(all[1].sortedItems.count, 3)
        // 去掉超级组中的一个，另一个不再是超级组
        RoutineService.remove(routine.sortedItems[0], from: routine, in: context)
        XCTAssertEqual(routine.sortedItems.map(\.supersetID), ["", ""])
        XCTAssertEqual(all[1].sortedItems.count, 3)
    }

    func testMuscleSetsAndMinutes() {
        let sets = PlanMath.muscleSets([MuscleShare(muscle: .chest, secondary: [.triceps], sets: 4), MuscleShare(muscle: .triceps, secondary: [], sets: 3)])
        XCTAssertEqual(sets[.chest], 4)
        XCTAssertEqual(sets[.triceps], 5)
        XCTAssertEqual(PlanMath.ranked(sets).map(\.muscle), [.triceps, .chest])
        XCTAssertEqual(PlanMath.intensity(sets)[.triceps], 1)
        XCTAssertEqual(PlanMath.minutes([]), 0)
        XCTAssertEqual(PlanMath.minutes([.init("bench_press", 3, 10, rest: 90)]), 8)
    }
}
