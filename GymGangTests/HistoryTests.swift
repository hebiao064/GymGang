import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class HistoryTests: XCTestCase {
    private let cal = Calendar.training
    private var container: ModelContainer!

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 18) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func lift(_ key: String, _ sets: [(Double, Int)], muscle: Muscle = .chest, secondary: [Muscle] = [], mode: TrackingMode = .weightReps) -> HistoryLift {
        HistoryLift(key: key, name: key, muscle: muscle, secondary: secondary, mode: mode, sets: sets.map { HistorySet(weightKg: $0.0, loadKg: $0.0, reps: $0.1) })
    }
    private func session(_ start: Date, minutes: Double = 60, order: Int = 0, _ lifts: [HistoryLift] = []) -> HistorySession {
        HistorySession(name: "训练", start: start, duration: minutes * 60, dayOrder: order, lifts: lifts)
    }

    // MARK: 日历

    /// 英文的推日、拉日、推举日头一个字母都是 P，格子里要分得出来；中文还是一个字
    func testCalendarMarks() {
        for (name, wide, tight) in [("推日", "推", "推"), ("拉日 2", "拉", "拉"), ("腿日", "腿", "腿"),
                                    ("Push day", "Push", "Ps"), ("Pull day", "Pull", "Pl"), ("Press day", "Press", "Pr"),
                                    ("Leg day", "Leg", "Lg"), ("Legs", "Legs", "Lg"), ("Squat day", "Squat", "Sq"), ("Bench day", "Bench", "Bn"),
                                    ("Deadlift day", "Dead", "Dl"), ("Upper A", "Upper", "Up"), ("Lower B", "Lower", "Lw"), ("Workout", "Work", "Wr"), ("Arms", "Arms", "Ar"), ("5x5", "5x5", "5x"),
                                    ("A", "A", "A"), ("💪 day", "💪", "💪"), ("", "", "")] {
            XCTAssertEqual(HistoryText.mark(name), wide, name)
            XCTAssertEqual(HistoryText.mark(name, isTight: true), tight, name)
            // 月历的格子里能写 36 宽，朋友那一周的格子能写 17 宽
            func width(_ text: String, _ size: CGFloat) -> CGFloat { (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)]).width }
            XCTAssertLessThanOrEqual(width(wide, 10), 36, name)
            XCTAssertLessThanOrEqual(width(tight, 11), 17, name)
        }
    }

    func testGridCoversWholeWeeks() {
        let june = HistoryMath.grid(for: date(2023, 6, 15))
        XCTAssertEqual(june.count, 35)
        XCTAssertEqual(june.first, cal.startOfDay(for: date(2023, 5, 29)))
        XCTAssertEqual(june.last, cal.startOfDay(for: date(2023, 7, 2)))
        // 2021 年 2 月正好从周一开始、四周整
        XCTAssertEqual(HistoryMath.grid(for: date(2021, 2, 10)).count, 28)
    }

    func testGridAlignsToDayStartWhenMidnightIsSkipped() throws {
        // 圣地亚哥 2024-09-08 的零点被夏令时跳过，那天从 1 点开始
        var santiago = Calendar.training
        santiago.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Santiago"))
        let month = try XCTUnwrap(santiago.date(from: DateComponents(year: 2024, month: 9, day: 15)))
        let days = HistoryMath.grid(for: month, calendar: santiago)
        XCTAssertEqual(days.count, 42)
        XCTAssertEqual(days, days.map { santiago.startOfDay(for: $0) })
    }

    func testByDayUsesManualOrderThenTime() {
        let a = session(date(2026, 3, 1, 8)), b = session(date(2026, 3, 1, 20)), c = session(date(2026, 3, 1, 12), order: -1)
        XCTAssertEqual(HistoryMath.byDay([b, a, c])[cal.startOfDay(for: a.start)]?.map(\.id), [c.id, a.id, b.id])
    }

    func testDayOrdersStayBeforeNewWorkouts() {
        XCTAssertEqual(HistoryMath.dayOrders(count: 3), [-3, -2, -1])
        XCTAssertEqual(HistoryMath.dayOrders(count: 0), [])
    }

    func testPeriodComparesSameLengthForCurrentMonth() {
        let current = HistoryPeriod(.month, containing: date(2026, 3, 1), now: date(2026, 3, 10))
        XCTAssertTrue(current.isSamePeriod)
        XCTAssertEqual(current.previous.start, cal.startOfDay(for: date(2026, 2, 1)))
        XCTAssertEqual(current.previous.end, cal.startOfDay(for: date(2026, 2, 11)))
        // 上个月更短时不能越过月底
        let end = HistoryPeriod(.month, containing: date(2026, 3, 1), now: date(2026, 3, 31))
        XCTAssertEqual(end.previous.end, end.interval.start)
        let past = HistoryPeriod(.month, containing: date(2026, 1, 5), now: date(2026, 3, 10))
        XCTAssertFalse(past.isSamePeriod)
        XCTAssertEqual(past.previous.end, past.interval.start)
        XCTAssertFalse(past.interval.has(past.interval.end))
    }

    func testTotals() {
        let t = HistoryTotals([
            session(date(2026, 3, 1, 8), minutes: 30, [lift("a", [(50, 10)])]),
            session(date(2026, 3, 1, 20), minutes: 60, [lift("a", [(60, 5), (60, 5)])]),
        ])
        XCTAssertEqual(t.sessions, 2)
        XCTAssertEqual(t.days, 1)
        XCTAssertEqual(t.duration, 5400)
        XCTAssertEqual(t.volumeKg, 1100)
        XCTAssertEqual(t.sets, 3)
    }

    func testSupersetGrouping() {
        let items = [("a", ""), ("b", "x"), ("c", ""), ("d", "x"), ("e", "")]
        XCTAssertEqual(HistoryMath.grouped(items) { $0.1 }.map { $0.map(\.0) }, [["a"], ["b", "d"], ["c"], ["e"]])
    }

    func testSearch() {
        let s = HistorySession(name: "Push 推日", start: Date(), lifts: [lift("杠铃卧推", [(60, 8)])])
        let text = HistoryMath.searchText(s)
        XCTAssertTrue(HistoryMath.matches(text, query: ""))
        XCTAssertTrue(HistoryMath.matches(text, query: "push"))
        XCTAssertTrue(HistoryMath.matches(text, query: " 推日 卧推 "))
        XCTAssertFalse(HistoryMath.matches(text, query: "推日 深蹲"))
    }

    // MARK: 纪录

    func testRecordsNeedEarlierBaseline() {
        let first = session(date(2026, 1, 1), [lift("bench", [(80, 5)])])
        XCTAssertTrue(HistoryMath.records([first]) { _ in true }.isEmpty)

        let second = session(date(2026, 1, 8), [lift("bench", [(85, 5), (82, 5)])])
        let records = HistoryMath.records([second, first]) { $0.id == second.id }
        XCTAssertEqual(Set(records.map(\.kind)), [.weight, .oneRepMax])
        let weight = records.first { $0.kind == .weight }
        XCTAssertEqual(weight?.score, 85)
        XCTAssertEqual(weight?.previous, 80)
    }

    func testRecordsKeepBestAndIgnoreWarmup() {
        var warm = lift("bench", [(200, 1)])
        warm.sets[0].isWarmup = true
        let list = [
            session(date(2026, 1, 1), [lift("bench", [(80, 5)])]),
            session(date(2026, 2, 1), [lift("bench", [(90, 5)])]),
            session(date(2026, 2, 8), [warm, lift("bench", [(88, 5)])]),
        ]
        let records = HistoryMath.records(list) { $0.start >= date(2026, 2, 1, 0) }.filter { $0.kind == .weight }
        XCTAssertEqual(records.map(\.score), [90])
        XCTAssertEqual(records.first?.previous, 80)
    }

    func testRecordKindsByMode() {
        func kinds(_ mode: TrackingMode, _ old: HistorySet, _ new: HistorySet) -> Set<HistoryRecordKind> {
            func s(_ day: Int, _ set: HistorySet) -> HistorySession {
                session(date(2026, 1, day), [HistoryLift(key: "x", name: "x", mode: mode, sets: [set])])
            }
            let new = s(2, new)
            return Set(HistoryMath.records([s(1, old), new]) { $0.id == new.id }.map(\.kind))
        }
        // 只是体重变重不算纪录
        XCTAssertEqual(kinds(.bodyweight, .init(loadKg: 70, reps: 10), .init(loadKg: 75, reps: 10)), [])
        XCTAssertEqual(kinds(.bodyweight, .init(reps: 10), .init(reps: 12)), [.reps])
        XCTAssertEqual(kinds(.assisted, .init(weightKg: 30, reps: 8), .init(weightKg: 20, reps: 8)), [.assist])
        XCTAssertEqual(kinds(.assisted, .init(weightKg: 20, reps: 8), .init(weightKg: 30, reps: 8)), [])
        XCTAssertEqual(kinds(.duration, .init(seconds: 60), .init(seconds: 90)), [.duration])
        XCTAssertEqual(kinds(.cardio, .init(seconds: 1800, meters: 5000), .init(seconds: 1700, meters: 5200)), [.distance])
        // 从不填重量的动作比次数
        XCTAssertEqual(kinds(.weightReps, .init(reps: 15), .init(reps: 20)), [.reps])
        XCTAssertEqual(kinds(.weightReps, .init(weightKg: 40, loadKg: 40, reps: 5), .init(weightKg: 20, loadKg: 20, reps: 6)), [])
        // 一直徒手的动作第一次加重
        XCTAssertEqual(kinds(.bodyweight, .init(reps: 10), .init(weightKg: 5, reps: 8)), [.addedWeight])
        // 辅助减到 0
        XCTAssertEqual(kinds(.assisted, .init(weightKg: 10, reps: 8), .init(reps: 8)), [.assist])
        // 没填内容的组不能当起点
        XCTAssertEqual(kinds(.cardio, .init(), .init(seconds: 600, meters: 2000)), [])
    }

    /// 训练完成页和详情页用的是两套实现，同样的数据要得出同样的纪录
    func testRecordsMatchWorkoutSummary() {
        let cases: [(TrackingMode, [SetValues], [SetValues])] = [
            (.weightReps, [.init(weightKg: 60, reps: 8)], [.init(weightKg: 62.5, reps: 5), .init(weightKg: 60, reps: 10)]),
            (.weightReps, [.init(reps: 15)], [.init(weightKg: 10, reps: 12)]),
            (.weightReps, [.init(reps: 15)], [.init(reps: 20)]),
            (.bodyweight, [.init(reps: 10)], [.init(weightKg: 5, reps: 12)]),
            (.assisted, [.init(weightKg: 20, reps: 8)], [.init(weightKg: 15, reps: 6)]),
            (.duration, [.init(durationSeconds: 60)], [.init(weightKg: 10, durationSeconds: 45)]),
            (.cardio, [.init(durationSeconds: 1200)], [.init(durationSeconds: 1500, distanceMeters: 4000)]),
        ]
        for (mode, old, new) in cases {
            func s(_ day: Int, _ values: [SetValues]) -> HistorySession {
                session(date(2026, 1, day), [HistoryLift(key: "x", name: "x", mode: mode, sets: values.map {
                    HistorySet(weightKg: $0.weightKg, loadKg: $0.weightKg, reps: $0.reps, seconds: $0.durationSeconds, meters: $0.distanceMeters)
                })])
            }
            let now = s(2, new)
            let mine = HistoryMath.records([s(1, old), now]) { $0.id == now.id }
            let summary = WorkoutPR.detect(mode: mode, current: new, history: old)
            XCTAssertEqual(Set(mine.map(\.kind.title)), Set(summary.map(\.title)), "\(mode)")
            XCTAssertFalse(summary.isEmpty, "\(mode)")
        }
    }

    func testMuscleSets() {
        var chest = lift("bench", [(60, 8), (60, 8), (20, 10)], secondary: [.triceps])
        chest.sets[2].isWarmup = true
        let run = lift("run", [(0, 0)], muscle: .cardio, mode: .cardio)
        XCTAssertEqual(HistoryMath.muscleSets([chest, run]), [.chest: 2])
        XCTAssertEqual(HistoryMath.muscleSets([chest, run], assist: 0.5), [.chest: 2, .triceps: 1])
        XCTAssertEqual(HistoryMath.intensity([.chest: 4, .triceps: 2]), [.chest: 1, .triceps: 0.5])
        XCTAssertEqual(HistoryMath.intensity([:]), [:])
    }

    // MARK: 文字

    func testTexts() {
        XCTAssertEqual(HistoryText.compact(10337), "10337")
        XCTAssertEqual(HistoryText.compact(123_456), "12.3万")
        XCTAssertEqual(HistoryText.compact(12_000, from: 10_000), "1.2万")
        XCTAssertEqual(HistoryText.compact(230_000_000), "2.3亿")
        XCTAssertEqual(HistoryText.hours(45 * 60), "45 分钟")
        XCTAssertEqual(HistoryText.hours(3600), "1 小时")
        XCTAssertEqual(HistoryText.hours(3900), "1 小时 5 分")
        XCTAssertEqual(HistoryText.distance(800), "800 m")
        XCTAssertEqual(HistoryText.distance(5200), "5.2 km")
        XCTAssertEqual(HistoryText.time(date(2026, 1, 1, 18)), "18:00")
        XCTAssertEqual(HistoryText.dayOfMonth(date(2026, 1, 1)), "1日 周四")
        XCTAssertEqual(HistoryText.month(date(2026, 1, 1)), "2026年1月")
    }

    func testDelta() {
        XCTAssertNil(HistoryText.delta(5, 0, percent: false))
        XCTAssertEqual(HistoryText.delta(5, 3, percent: false), "+2")
        XCTAssertEqual(HistoryText.delta(3, 5, percent: false), "−2")
        XCTAssertEqual(HistoryText.delta(5, 5, percent: false), "持平")
        XCTAssertEqual(HistoryText.delta(112, 100, percent: true), "+12%")
        XCTAssertEqual(HistoryText.delta(50, 100, percent: true), "−50%")
        XCTAssertEqual(HistoryText.delta(100_000, 1, percent: true), "+999% 以上")
    }

    func testSetText() {
        XCTAssertEqual(HistoryText.set(.init(weightKg: 62.5, reps: 8), mode: .weightReps, unit: .kg), "62.5 kg × 8")
        XCTAssertEqual(HistoryText.set(.init(reps: 8), mode: .bodyweight, unit: .kg), "自重 × 8")
        XCTAssertEqual(HistoryText.set(.init(weightKg: 10, reps: 8), mode: .bodyweight, unit: .jin), "自重 + 20 斤 × 8")
        XCTAssertEqual(HistoryText.set(.init(weightKg: 30, reps: 8), mode: .assisted, unit: .kg), "辅助 30 kg × 8")
        XCTAssertEqual(HistoryText.set(.init(seconds: 90), mode: .duration, unit: .kg), "1:30")
        XCTAssertEqual(HistoryText.set(.init(seconds: 1800, meters: 5200), incline: 3, mode: .cardio, unit: .kg), "30:00 · 5.2 km · 坡度 3")
    }

    // MARK: 报告

    func testMonthReport() {
        let run = HistoryLift(key: "run", name: "跑步", muscle: .cardio, mode: .cardio, sets: [.init(seconds: 1800, meters: 5000)])
        let list = [
            session(date(2026, 1, 20), [lift("bench", [(80, 5)])]),
            session(date(2026, 2, 2), [lift("bench", [(82.5, 5), (82.5, 5)]), lift("row", [(60, 8)], muscle: .back)]),
            session(date(2026, 2, 28), [lift("bench", [(85, 5)]), run]),
            // 之后月份的成绩不能混进来
            session(date(2026, 3, 5), [lift("bench", [(120, 5)])]),
        ]
        let r = ReportMath.month(date(2026, 2, 14), sessions: list, now: date(2026, 4, 1))
        XCTAssertEqual(r.totals.sessions, 2)
        XCTAssertEqual(r.previous.sessions, 1)
        XCTAssertEqual(r.lifts.first?.key, "bench")
        XCTAssertEqual(r.lifts.first?.sessions, 2)
        XCTAssertEqual(r.lifts.first?.sets, 3)
        XCTAssertEqual(r.muscles, [.chest: 3, .back: 1])
        XCTAssertEqual(r.records.first { $0.kind == .weight }?.score, 85)
        XCTAssertEqual(r.records.first { $0.kind == .weight }?.previous, 80)
        XCTAssertEqual(r.cardio, ReportCardio(sessions: 1, seconds: 1800, meters: 5000))
        // 2026 年 2 月 1 日是周日，第一周只有一天
        XCTAssertEqual(r.weeks.map(\.label), ["2/1", "2/2", "2/9", "2/16", "2/23"])
        XCTAssertEqual(r.weeks.map(\.totals.sessions), [0, 1, 0, 0, 1])
        XCTAssertEqual(r.weeks.first?.title, "2/1")
        XCTAssertEqual(r.weeks.last?.title, "2/23 – 2/28")
    }

    func testEmptyReports() {
        XCTAssertEqual(ReportMath.month(Date(), sessions: []).totals, HistoryTotals())
        let y = ReportMath.year(Date(), sessions: [])
        XCTAssertNil(y.bestMonth)
        XCTAssertNil(y.favoriteWeekday)
        XCTAssertEqual(y.months.count, 12)
        XCTAssertTrue(y.progress.isEmpty)
    }

    func testYearReport() {
        let list = [
            session(date(2025, 12, 30), [lift("bench", [(70, 5)])]),
            session(date(2026, 1, 5, 19), minutes: 45, [lift("bench", [(80, 1)]), lift("row", [(60, 1)])]),
            session(date(2026, 1, 12, 19), minutes: 100, [lift("bench", [(90, 1)]), lift("row", [(62, 1)])]),
            session(date(2026, 1, 19, 8), [lift("bench", [(85, 1)])]),
            session(date(2026, 6, 1, 19), [lift("bench", [(100, 10)])]),
        ]
        let y = ReportMath.year(date(2026, 5, 1), sessions: list, now: date(2027, 2, 1))
        XCTAssertEqual(y.year, 2026)
        XCTAssertEqual(y.totals.sessions, 4)
        XCTAssertEqual(y.previous.sessions, 1)
        XCTAssertEqual(y.bestMonth, 5)
        XCTAssertEqual(y.months[0].totals.sessions, 3)
        XCTAssertEqual(y.streakWeeks, 3)
        XCTAssertEqual(y.liftCount, 2)
        XCTAssertEqual(y.minutes[cal.startOfDay(for: date(2026, 1, 12))], 100)
        XCTAssertEqual(y.favoriteWeekday, 2)
        XCTAssertEqual(y.favoriteTime, "晚上")
        XCTAssertEqual(y.progress.map(\.key), ["bench", "row"])
        XCTAssertEqual(y.progress.first?.first, 80)
        XCTAssertEqual(y.progress.first?.points.count, 4)
        XCTAssertEqual(y.recordCount, 4)
        XCTAssertFalse(y.summaryLines(unit: .kg).isEmpty)
    }

    func testStreakAcrossYearAndHeatLevels() {
        XCTAssertEqual(ReportMath.streakWeeks([]), 0)
        XCTAssertEqual(ReportMath.streakWeeks([date(2025, 12, 24), date(2025, 12, 31), date(2026, 1, 7), date(2026, 1, 28)]), 3)
        XCTAssertEqual([0, 10, 30, 60, 90, 300].map(ReportMath.heatLevel), [0, 1, 2, 3, 4, 4])
    }

    // MARK: 数据操作

    private func makeContext() throws -> ModelContext {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(container.mainContext)
        return container.mainContext
    }

    private func finished(_ context: ModelContext, day: ProgramDay? = nil) throws -> Workout {
        let w = WorkoutService.start(name: "推日", planned: [.init("bench_press", sets: [.init(reps: 5, weightKg: 20, kind: .warmup), .init(reps: 8, weightKg: 60), .init(reps: 8, weightKg: 65), .init(reps: 6, weightKg: 70)])], programDay: day, in: context)
        w.sortedEntries.flatMap(\.sortedSets).forEach { $0.isCompleted = true }
        WorkoutService.finish(w, in: context)
        return w
    }

    func testDeleteRestoresProgramDay() throws {
        let context = try makeContext()
        let day = ProgramDay(order: 0, week: 1, title: "推", date: Date(), items: [])
        context.insert(day)
        let first = try finished(context, day: day)
        let second = try finished(context, day: day)
        XCTAssertEqual(day.status, .done)

        HistoryActions.delete([second], in: context)
        XCTAssertEqual(day.status, .done)
        XCTAssertEqual(day.workoutID, first.id)

        HistoryActions.delete([first], in: context)
        XCTAssertEqual(day.status, .pending)
        XCTAssertNil(day.workoutID)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEntry>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SetEntry>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Exercise>()), ExerciseCatalog.items.count)
    }

    func testDeletingOldWorkoutDoesNotPostponePlan() throws {
        let context = try makeContext()
        let today = cal.startOfDay(for: Date())
        let past = try XCTUnwrap(cal.date(byAdding: .day, value: -20, to: today)), next = try XCTUnwrap(cal.date(byAdding: .day, value: 2, to: today))
        let day = ProgramDay(order: 0, week: 1, title: "推", date: past, items: [])
        context.insert(day)
        let w = try finished(context, day: day)
        day.date = past
        HistoryActions.delete([w], in: context)
        XCTAssertEqual(day.status, .pending)
        XCTAssertEqual(day.date, today)
        XCTAssertEqual(PlanSchedule.postponed([day.date, next], today: Date()), [today, next])
    }

    func testDeleteKeepsSkippedDay() throws {
        let context = try makeContext()
        let day = ProgramDay(order: 0, week: 1, title: "推", date: Date(), items: [])
        context.insert(day)
        let w = try finished(context, day: day)
        // 在计划页恢复为未练、再跳过
        day.workoutID = nil
        day.status = .skipped
        HistoryActions.delete([w], in: context)
        XCTAssertEqual(day.status, .skipped)
    }

    func testReorderSameDay() throws {
        let context = try makeContext()
        let a = try finished(context), b = try finished(context)
        XCTAssertEqual(Set(HistoryActions.workouts([a.id, b.id], in: context).map(\.id)), [a.id, b.id])
        HistoryActions.reorder([b.id: -2, a.id: -1], in: context)
        let day = HistoryMath.byDay([HistorySession(a), HistorySession(b)]).values.first
        XCTAssertEqual(day?.map(\.id), [b.id, a.id])
    }

    func testRepeatAndSaveAsRoutine() throws {
        let context = try makeContext()
        let w = try finished(context)
        let planned = HistoryActions.planned(from: w)
        XCTAssertEqual(planned.count, 1)
        XCTAssertEqual(planned.first?.exerciseKey, "bench_press")
        XCTAssertEqual(planned.first?.sets.map(\.weightKg), [20, 60, 65, 70])
        XCTAssertEqual(planned.first?.sets.first?.kind, .warmup)

        let routine = HistoryActions.saveRoutine(from: w, name: "  ", in: context)
        XCTAssertEqual(routine.name, "推日")
        let item = try XCTUnwrap(routine.sortedItems.first)
        XCTAssertEqual(item.sets, 3)
        XCTAssertEqual(item.warmupSets, 1)
        XCTAssertEqual(item.reps, 8)
        XCTAssertEqual(item.each?.map(\.kind), [.warmup, .normal, .normal, .normal])
        XCTAssertEqual(item.each?.map(\.weightKg), [0, 0, 0, 0], "重量留空，开始时沿用上次同一组的")
    }

    func testBackfill() throws {
        let context = try makeContext()
        let start = date(2026, 1, 5)
        let empty = HistoryActions.backfill(name: "", start: start, minutes: 45, in: context)
        XCTAssertEqual(empty.name, "补录训练")
        XCTAssertEqual(empty.duration, 2700)
        HistoryActions.finishBackfill(empty, in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Workout>()), 0)

        let kept = HistoryActions.backfill(name: "推日", start: start, minutes: 45, in: context)
        WorkoutService.add(try XCTUnwrap(context.exercisesByKey()["bench_press"]), to: kept, sets: 2, in: context)
        HistoryActions.finishBackfill(kept, in: context)
        XCTAssertEqual(kept.completedSets.count, 2)

        // 补录的日期早于第一次记体重时，用最近一次的
        context.insert(BodyMetric(date: date(2026, 3, 1), kind: .weight, value: 70))
        XCTAssertEqual(HistoryActions.backfill(name: "", start: start, minutes: 45, in: context).bodyWeightKg, 70)
    }

    func testLoaderReadsFinishedWorkouts() async throws {
        let context = try makeContext()
        let w = try finished(context)
        _ = WorkoutService.start(name: "进行中", planned: [], in: context)
        let all = await HistoryLoader.sessions(context.container)
        XCTAssertEqual(all.map(\.id), [w.id])
        XCTAssertEqual(all.first?.volumeKg, w.volumeKg)
        XCTAssertEqual(all.first?.lifts.first?.sets.first?.ref, w.sortedEntries.first?.sortedSets.first?.persistentModelID)

        let near = await HistoryLoader.sessions(context.container, in: DateInterval(start: w.startedAt, duration: 60))
        XCTAssertEqual(near, all)
        let far = await HistoryLoader.sessions(context.container, in: DateInterval(start: w.startedAt.addingTimeInterval(60), duration: 60))
        XCTAssertTrue(far.isEmpty)
        XCTAssertEqual(all, [HistorySession(w)])

        let bench = try XCTUnwrap(context.exercisesByKey()["bench_press"])
        let past = await HistoryLoader.past(context.container, exerciseIDs: [bench.id], until: Date())
        XCTAssertEqual(past, all)
        let row = try XCTUnwrap(context.exercisesByKey()["barbell_row"])
        let none = await HistoryLoader.past(context.container, exerciseIDs: [row.id], until: Date())
        XCTAssertTrue(none.isEmpty)
    }
}
