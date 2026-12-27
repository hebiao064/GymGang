import SwiftData
import XCTest
@testable import GymGang

final class StatsFormulaTests: XCTestCase {
    func testOneRepMaxFormulas() {
        XCTAssertEqual(OneRepMaxFormula.epley.oneRepMax(weightKg: 100, reps: 10), 133.333, accuracy: 0.001)
        XCTAssertEqual(OneRepMaxFormula.brzycki.oneRepMax(weightKg: 100, reps: 10), 133.333, accuracy: 0.001)
        XCTAssertEqual(OneRepMaxFormula.lombardi.oneRepMax(weightKg: 100, reps: 10), 125.893, accuracy: 0.001)
        for f in OneRepMaxFormula.allCases {
            XCTAssertEqual(f.oneRepMax(weightKg: 100, reps: 1), 100)
            XCTAssertEqual(f.oneRepMax(weightKg: 100, reps: 0), 0)
            XCTAssertEqual(f.oneRepMax(weightKg: 100, reps: 37), 0)
            XCTAssertEqual(f.oneRepMax(weightKg: 0, reps: 5), 0)
        }
    }

    func testOneRepMaxTableIsConsistent() {
        for formula in [nil, .epley, .brzycki, .lombardi] as [OneRepMaxFormula?] {
            let e = OneRepMaxEstimate(weightKg: 80, reps: 6, formula: formula)
            // 反推回输入的次数，应得到输入的重量
            XCTAssertEqual(e.weight(forReps: 6), 80, accuracy: 0.001)
            XCTAssertEqual(e.weight(forReps: 1), e.oneRepMax, accuracy: 0.001)
            XCTAssertEqual(e.reps(atPercent: 100), 1)
        }
        XCTAssertEqual(OneRepMaxEstimate(weightKg: 100, reps: 1, formula: .epley).reps(atPercent: 80), 7)
        XCTAssertEqual(OneRepMaxEstimate(weightKg: 100, reps: 1, formula: .lombardi).reps(atPercent: 50), 30)
    }

    func testDots() {
        // 期望值由 OpenPowerlifting 公布的系数独立算出
        XCTAssertEqual(Dots.score(totalKg: 600, bodyWeightKg: 75, gender: .male), 430.4532, accuracy: 0.001)
        XCTAssertEqual(Dots.score(totalKg: 700, bodyWeightKg: 100, gender: .male), 430.8610, accuracy: 0.001)
        XCTAssertEqual(Dots.score(totalKg: 350, bodyWeightKg: 60, gender: .female), 387.9910, accuracy: 0.001)
        XCTAssertEqual(Dots.score(totalKg: 0, bodyWeightKg: 80, gender: .male), 0)
        XCTAssertEqual(Dots.score(totalKg: 500, bodyWeightKg: 0, gender: .male), 0)
    }

    func testDotsClampsBodyWeight() {
        XCTAssertEqual(Dots.coefficient(bodyWeightKg: 30, gender: .male), Dots.coefficient(bodyWeightKg: 40, gender: .male))
        XCTAssertEqual(Dots.coefficient(bodyWeightKg: 260, gender: .male), Dots.coefficient(bodyWeightKg: 210, gender: .male))
        XCTAssertEqual(Dots.coefficient(bodyWeightKg: 180, gender: .female), Dots.coefficient(bodyWeightKg: 150, gender: .female))
    }

    func testFormat() {
        XCTAssertEqual(StatsFormat.compact(12345), "12,345")
        XCTAssertEqual(StatsFormat.compact(1_234_567), "123.5 万")
        XCTAssertEqual(StatsFormat.compact(250_000_000), "2.5 亿")
        XCTAssertEqual(StatsFormat.duration(45 * 60), "45 分钟")
        XCTAssertEqual(StatsFormat.duration(2 * 3600), "2 小时")
        XCTAssertEqual(StatsFormat.duration(3600 + 300), "1 小时 5 分")
        XCTAssertEqual(StatsFormat.change(0.123), "+12%")
        XCTAssertEqual(StatsFormat.change(-0.5), "-50%")
        XCTAssertEqual(StatsFormat.change(12), "+12 倍")
        XCTAssertEqual(StatsFormat.distance(5250), "5.25 公里")
        XCTAssertEqual(StatsFormat.distance(400), "400 米")
    }
}

final class StatsReportTests: XCTestCase {
    private let cal = Calendar.training
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 18) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private let bench = StatsData.ExerciseInfo(name: "卧推", muscle: .chest, secondary: [.triceps, .shoulders])
    private let pushdown = StatsData.ExerciseInfo(name: "下压", muscle: .triceps)
    private let run = StatsData.ExerciseInfo(name: "跑步", muscle: .cardio, secondary: [.legs], mode: .cardio)

    /// 每天一场 1 小时的训练
    private func makeData(_ days: [(Date, [StatsData.Entry])]) -> StatsData {
        var data = StatsData()
        data.exercises = ["bench": bench, "pushdown": pushdown, "run": run]
        for (i, (start, entries)) in days.enumerated() {
            var row = StatsData.WorkoutRow(start: start, end: start.addingTimeInterval(3600))
            for var e in entries {
                e.workout = i
                row.sets += e.sets
                row.volumeKg += e.volumeKg
                data.entries.append(e)
            }
            data.workouts.append(row)
        }
        return data
    }

    // MARK: 区间

    func testFourWeeksPeriod() {
        let p = StatsPeriod(.weeks4, now: date(2026, 3, 20), firstWorkout: nil)
        XCTAssertEqual(p.start, date(2026, 2, 21, 0))
        XCTAssertEqual(p.end, date(2026, 3, 21, 0))
        XCTAssertEqual(p.previous, DateInterval(start: date(2026, 1, 24, 0), end: date(2026, 2, 21, 0)))
        XCTAssertEqual(p.bucket, .week)
        XCTAssertEqual(p.buckets().map(\.start), [21, 28].map { date(2026, 2, $0, 0) } + [7, 14].map { date(2026, 3, $0, 0) })
        XCTAssertTrue(p.contains(date(2026, 3, 20, 23)))
        XCTAssertFalse(p.contains(date(2026, 2, 20, 23)))
    }

    func testBucketsCoverPeriodWithoutGaps() {
        let now = date(2026, 12, 25)
        for range in StatsRange.allCases {
            for first in [date(2026, 12, 24), date(2026, 10, 3), date(2025, 6, 1), date(2019, 2, 14)] {
                let p = StatsPeriod(range, now: now, firstWorkout: first, from: date(2026, 1, 5), to: date(2026, 4, 9))
                let b = p.buckets()
                XCTAssertEqual(b.first?.start, p.start)
                XCTAssertEqual(b.last?.end, p.end)
                for (x, y) in zip(b, b.dropFirst()) { XCTAssertEqual(x.end, y.start) }
                XCTAssertLessThanOrEqual(b.count, 48)
                if range == .all { XCTAssertLessThanOrEqual(p.start, first) }
            }
        }
    }

    func testYearUsesCalendarMonths() {
        let p = StatsPeriod(.year1, now: date(2026, 12, 25), firstWorkout: nil)
        XCTAssertEqual(p.bucket, .month)
        XCTAssertEqual(p.buckets().count, 12)
        XCTAssertEqual(p.start, date(2026, 1, 1, 0))
        XCTAssertEqual(p.previous, DateInterval(start: date(2025, 1, 1, 0), end: date(2025, 12, 26, 0)))
    }

    func testAllAlignsToWholeWeeks() {
        let p = StatsPeriod(.all, now: date(2026, 3, 20), firstWorkout: date(2026, 2, 1))
        XCTAssertNil(p.previous)
        XCTAssertEqual(p.bucket, .week)
        XCTAssertTrue(p.buckets().allSatisfy { cal.dateComponents([.day], from: $0.start, to: $0.end).day == 7 })
    }

    func testCustomIsInclusiveAndTolerantOfOrder() {
        let p = StatsPeriod(.custom, now: date(2026, 3, 20), firstWorkout: nil, from: date(2026, 3, 10), to: date(2026, 3, 1))
        XCTAssertEqual(p.start, date(2026, 3, 1, 0))
        XCTAssertEqual(p.end, date(2026, 3, 11, 0))
        XCTAssertEqual(p.previous?.start, date(2026, 2, 19, 0))
        XCTAssertEqual(p.bucket, .day)
    }

    // MARK: 汇总

    func testTotalsBucketsAndChange() throws {
        let data = makeData([
            (date(2026, 2, 10), [.init(workout: 0, exercise: "bench", sets: 2, volumeKg: 1000)]),
            (date(2026, 2, 21, 0), [.init(workout: 0, exercise: "bench", sets: 4, volumeKg: 1500)]),
            (date(2026, 3, 20), [.init(workout: 0, exercise: "bench", sets: 4, volumeKg: 1500)]),
        ])
        let r = StatsReport(data, period: StatsPeriod(.weeks4, now: date(2026, 3, 20, 20), firstWorkout: data.workouts.first?.start))
        XCTAssertEqual(r.totals, .init(workouts: 2, sets: 8, volumeKg: 3000, seconds: 7200))
        XCTAssertEqual(r.previous?.workouts, 1)
        XCTAssertEqual(try XCTUnwrap(r.change(\.volumeKg)), 2, accuracy: 0.001)
        XCTAssertEqual(r.buckets.map(\.totals.workouts), [1, 0, 0, 1])
        XCTAssertEqual(r.weeks, 4)
    }

    func testMuscleSetsCountSecondaryAsHalf() throws {
        let data = makeData([(date(2026, 3, 1), [
            .init(workout: 0, exercise: "bench", sets: 4),
            .init(workout: 0, exercise: "pushdown", sets: 3),
            .init(workout: 0, exercise: "run", sets: 1, cardioSeconds: 1800, cardioMeters: 5000),
        ])])
        let r = StatsReport(data, period: StatsPeriod(.all, now: date(2026, 3, 1, 20), firstWorkout: data.workouts[0].start))
        let sets = Dictionary(uniqueKeysWithValues: r.muscles.map { ($0.muscle, $0.sets) })
        XCTAssertEqual(sets, [.chest: 4, .triceps: 5, .shoulders: 2])
        XCTAssertEqual(r.muscles.first?.muscle, .triceps)
        XCTAssertEqual(r.muscles.first?.contributions.map(\.name), ["下压", "卧推"])
        XCTAssertEqual(r.muscles.first?.contributions.map(\.isPrimary), [true, false])
        XCTAssertEqual(r.cardio, .init(sessions: 1, seconds: 1800, meters: 5000))
        XCTAssertNil(r.change(\.volumeKg))
    }

    /// 刚开始用的人，不该用没训练的那几周摊薄每周组数
    func testWeeklyAverageStartsFromFirstWorkout() {
        let data = makeData([(date(2026, 3, 7), [.init(workout: 0, exercise: "bench", sets: 10)]), (date(2026, 3, 20), [.init(workout: 0, exercise: "bench", sets: 10)])])
        let r = StatsReport(data, period: StatsPeriod(.weeks4, now: date(2026, 3, 20, 20), firstWorkout: data.workouts[0].start))
        XCTAssertEqual(r.weeks, 2)
        XCTAssertEqual(r.muscles.first { $0.muscle == .chest }?.weekly, 10)
    }

    func testRanking() throws {
        let data = makeData([
            (date(2026, 3, 1), [.init(workout: 0, exercise: "bench", sets: 3, volumeKg: 500, bestOneRepMax: 100), .init(workout: 0, exercise: "pushdown", sets: 3, volumeKg: 900, bestOneRepMax: 40)]),
            // 同一次训练重复的动作只算一次
            (date(2026, 3, 5), [.init(workout: 0, exercise: "bench", sets: 3, volumeKg: 500, bestOneRepMax: 110), .init(workout: 0, exercise: "bench", sets: 1, volumeKg: 100, bestOneRepMax: 90)]),
        ])
        let r = StatsReport(data, period: StatsPeriod(.weeks4, now: date(2026, 3, 6), firstWorkout: data.workouts[0].start))
        XCTAssertEqual(r.ranked(by: .volume).map(\.id), ["bench", "pushdown"])
        XCTAssertEqual(r.ranked(by: .sessions).map(\.sessions), [2, 1])
        let gain = r.ranked(by: .gain)
        XCTAssertEqual(gain.map(\.id), ["bench"])
        XCTAssertEqual(gain.first?.gainKg, 10)
        XCTAssertEqual(try XCTUnwrap(gain.first?.gainRatio), 0.1, accuracy: 0.0001)
    }

    /// 单位换算的微小误差不算进步
    func testRankingIgnoresTinyGain() {
        let data = makeData([
            (date(2026, 3, 1), [.init(workout: 0, exercise: "bench", sets: 1, bestOneRepMax: 100)]),
            (date(2026, 3, 3), [.init(workout: 0, exercise: "bench", sets: 1, bestOneRepMax: 100.001)]),
        ])
        let r = StatsReport(data, period: StatsPeriod(.weeks4, now: date(2026, 3, 6), firstWorkout: data.workouts[0].start))
        XCTAssertTrue(r.ranked(by: .gain).isEmpty)
    }

    func testEmptyData() {
        let r = StatsReport(StatsData(), period: StatsPeriod(.all, firstWorkout: nil))
        XCTAssertEqual(r.totals, .init())
        XCTAssertTrue(r.muscles.isEmpty)
        XCTAssertTrue(MuscleRecovery.all(StatsData()).allSatisfy { $0.progress == 1 && $0.lastTrained == nil })
    }

    func testKeyLiftTrendFallsBackToReps() {
        let data = makeData([
            (date(2026, 3, 1), [.init(workout: 0, exercise: "bench", bestReps: 8)]),
            (date(2026, 3, 3), [.init(workout: 0, exercise: "bench", bestReps: 10), .init(workout: 0, exercise: "bench", bestReps: 12)]),
        ])
        let reps = KeyLiftTrend(entries: data.entries, mode: .bodyweight, data: data)
        XCTAssertEqual(reps.metric, .reps)
        XCTAssertEqual(reps.points.map(\.value), [8, 12])
        XCTAssertEqual(reps.change, 4)
        XCTAssertNil(KeyLiftTrend(entries: [], mode: .weightReps, data: data).current)
    }

    // MARK: 恢复

    func testRecovery() throws {
        XCTAssertEqual(MuscleRecovery.hoursNeeded(sets: 6), 48)
        XCTAssertEqual(MuscleRecovery.hoursNeeded(sets: 40), 96)
        let start = date(2026, 3, 1, 10)
        let data = makeData([(start, [.init(workout: 0, exercise: "bench", sets: 6)])])
        // 训练 11 点结束，24 小时后：胸需要 48 小时，三头 3 组需要 36 小时
        let items = MuscleRecovery.all(data, now: date(2026, 3, 2, 11))
        let byMuscle = Dictionary(uniqueKeysWithValues: items.map { ($0.muscle, $0) })
        XCTAssertEqual(try XCTUnwrap(byMuscle[.chest]?.progress), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(byMuscle[.triceps]?.progress), 24.0 / 36, accuracy: 0.001)
        XCTAssertEqual(byMuscle[.chest]?.readyAt, date(2026, 3, 3, 11))
        XCTAssertEqual(byMuscle[.legs]?.progress, 1)
        XCTAssertEqual(items.first?.muscle, .chest)
        XCTAssertTrue(MuscleRecovery.all(data, now: date(2026, 3, 4, 11)).allSatisfy { $0.progress == 1 })
    }

    /// 大量训练后又做了几组，恢复进度以较慢的一次为准
    func testRecoveryUsesSlowestSession() throws {
        let data = makeData([
            (date(2026, 3, 1, 10), [.init(workout: 0, exercise: "bench", sets: 18)]),
            (date(2026, 3, 2, 10), [.init(workout: 0, exercise: "bench", sets: 1)]),
        ])
        let chest = try XCTUnwrap(MuscleRecovery.all(data, now: date(2026, 3, 3, 15)).first { $0.muscle == .chest })
        XCTAssertEqual(chest.progress, 52.0 / 96, accuracy: 0.001)
        XCTAssertEqual(chest.lastSets, 1)
        XCTAssertEqual(chest.lastTrained, date(2026, 3, 2, 10))
    }
}

@MainActor
final class StatsDataTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func addWorkout(_ start: Date, finished: Bool = true, bodyWeight: Double = 0, _ key: String, _ sets: [SetEntry]) throws {
        let w = Workout(name: "x", startedAt: start)
        w.endedAt = finished ? start.addingTimeInterval(1800) : nil
        w.bodyWeightKg = bodyWeight
        context.insert(w)
        let entry = WorkoutEntry(order: 0, exercise: try XCTUnwrap(context.exercisesByKey()[key]))
        context.insert(entry)
        entry.workout = w
        for s in sets {
            context.insert(s)
            s.entry = entry
        }
    }
    private func set(_ kg: Double, _ reps: Int, kind: SetKind = .normal, done: Bool = true) -> SetEntry {
        let s = SetEntry(order: 0, weightKg: kg, reps: reps, kind: kind)
        s.isCompleted = done
        return s
    }

    func testLoad() async throws {
        let now = Date()
        try addWorkout(now, "bench_press", [set(20, 10, kind: .warmup), set(100, 5), set(110, 1), set(200, 5, done: false)])
        try addWorkout(now.addingTimeInterval(-86400), bodyWeight: 70, "pull_up", [set(10, 6)])
        try addWorkout(now, finished: false, "squat", [set(100, 5)])
        let run = set(0, 0)
        run.durationSeconds = 1200
        run.distanceMeters = 3000
        try addWorkout(now.addingTimeInterval(-2 * 86400), "treadmill_run", [run])
        try context.save()

        let loaded = await StatsData.load(container)
        let data = try XCTUnwrap(loaded)
        XCTAssertEqual(data.workouts.count, 3)
        XCTAssertEqual(data.workouts.map(\.volumeKg), [0, 480, 610])
        XCTAssertEqual(data.workouts.map(\.sets), [1, 1, 2])
        XCTAssertEqual(data.entries.map(\.workout), [0, 1, 2])
        XCTAssertEqual(data.entries[0].cardioMeters, 3000)
        XCTAssertEqual(data.entries[0].cardioSeconds, 1200)
        XCTAssertEqual(data.best(seedKeys: BigThree.bench.seedKeys, \.topWeightKg), 110)
        XCTAssertEqual(data.best(seedKeys: BigThree.bench.seedKeys, \.bestOneRepMax), 100 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(data.best(seedKeys: BigThree.squat.seedKeys, \.topWeightKg), 0)
    }

    /// 第一次引体向上没有体重记录，之后填了体重，不能算成 1RM 大幅进步
    func testUnknownBodyWeightHasNoOneRepMax() async throws {
        let now = Date()
        try addWorkout(now.addingTimeInterval(-2 * 86400), "pull_up", [set(10, 6)])
        try addWorkout(now.addingTimeInterval(-86400), bodyWeight: 70, "pull_up", [set(10, 6)])
        try context.save()

        let loaded = await StatsData.load(container)
        let data = try XCTUnwrap(loaded)
        XCTAssertEqual(data.entries[0].bestOneRepMax, 0)
        XCTAssertEqual(data.entries[0].bestReps, 6)
        XCTAssertEqual(data.entries[1].bestOneRepMax, 96, accuracy: 0.001)
        let report = StatsReport(data, period: StatsPeriod(.weeks4, firstWorkout: data.workouts.first?.start))
        XCTAssertTrue(report.ranked(by: .gain).isEmpty)
    }

    func testKeyLifts() throws {
        KeyLifts.addBigThree(in: context)
        KeyLifts.addBigThree(in: context)
        XCTAssertEqual(KeyLifts.all(in: context).map(\.seedKey), ["squat", "bench_press", "deadlift"])
        KeyLifts.reorder(KeyLifts.all(in: context).reversed(), in: context)
        XCTAssertEqual(KeyLifts.all(in: context).map(\.seedKey), ["deadlift", "bench_press", "squat"])
        KeyLifts.remove(try XCTUnwrap(context.exercisesByKey()["bench_press"]), in: context)
        KeyLifts.add([try XCTUnwrap(context.exercisesByKey()["pull_up"])], in: context)
        XCTAssertEqual(KeyLifts.all(in: context).map(\.seedKey), ["deadlift", "squat", "pull_up"])
    }

    func testBigThreeKeysExistInCatalog() {
        let keys = Set(ExerciseCatalog.items.map(\.key))
        for lift in BigThree.allCases {
            XCTAssertTrue(lift.seedKeys.isSubset(of: keys))
            XCTAssertTrue(lift.seedKeys.contains(lift.defaultKey))
        }
    }
}
