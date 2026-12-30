import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

@MainActor
final class ExercisesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(n) * 86400) }
    private func set(_ kg: Double, _ reps: Int, _ kind: SetKind = .normal) -> LoggedSet { LoggedSet(kind: kind, weightKg: kg, loadKg: kg, reps: reps) }

    // MARK: 搜索

    func testSearchByInitialsPinyinAndName() {
        XCTAssertTrue(ExerciseSearch.matches("杠铃卧推", word: "wt"))
        XCTAssertTrue(ExerciseSearch.matches("杠铃卧推", word: "wotui"))
        XCTAssertTrue(ExerciseSearch.matches("杠铃卧推", word: "卧推"))
        XCTAssertTrue(ExerciseSearch.matches("T 杠划船", word: "t杠"))
        XCTAssertFalse(ExerciseSearch.matches("杠铃卧推", word: "sd"))
        XCTAssertFalse(ExerciseSearch.matches("杠铃卧推", word: "otui"), "全拼要从字的开头匹配")
        XCTAssertTrue(ExerciseSearch.matches("弹力带弯举", word: "tld"), "多音字")
    }

    func testSearchUsesMuscleAndEquipment() {
        let e = Exercise(name: "飞鸟", muscle: .chest, equipment: .dumbbell)
        e.subMuscle = .upperChest
        for query in ["哑铃", "胸", "上胸", "哑铃 胸", "yl", " FN "] { XCTAssertTrue(ExerciseSearch.matches(e, query), query) }
        XCTAssertFalse(ExerciseSearch.matches(e, "哑铃 背"))
        XCTAssertTrue(ExerciseSearch.matches(e, "   "))
    }

    // MARK: 动作库

    /// 打开就是全部动作，按器械分段，每段按清单顺序，一个不多一个不少
    func testLibraryOpensToEveryExercise() throws {
        try Seed.run(context)
        let all = try context.fetch(FetchDescriptor<Exercise>()), filter = LibraryFilter(), sections = filter.browse(all, uses: [:])
        XCTAssertEqual(filter.place, .all)
        XCTAssertNil(filter.equipment)
        XCTAssertEqual(all.count, ExerciseCatalog.items.count)
        XCTAssertEqual(sections.flatMap(\.items).map(\.seedKey).sorted(), ExerciseCatalog.items.map(\.key).sorted())
        XCTAssertEqual(sections.map(\.id), Equipment.allCases.map(\.rawValue))
        XCTAssertEqual(sections.first?.items.first?.seedKey, "bench_press")
    }

    /// 部位、细分和器械一起选；搜索不管部位，但保留器械
    func testLibraryFilter() throws {
        try Seed.run(context)
        let all = try context.fetch(FetchDescriptor<Exercise>())
        func keys(_ sections: [LibraryFilter.Section]) -> Set<String> { Set(sections.flatMap(\.items).map(\.seedKey)) }
        func expected(_ isIn: (ExerciseCatalog.Item) -> Bool) -> Set<String> { Set(ExerciseCatalog.items.filter(isIn).map(\.key)) }

        var filter = LibraryFilter(place: .muscle(.back, nil))
        XCTAssertEqual(keys(filter.browse(all, uses: [:])), expected { $0.muscle == .back })
        filter.place = .muscle(.back, .lats)
        XCTAssertEqual(keys(filter.browse(all, uses: [:])), expected { $0.sub == .lats })
        filter.equipment = .dumbbell
        XCTAssertEqual(keys(filter.browse(all, uses: [:])), expected { $0.sub == .lats && $0.equipment == .dumbbell })
        filter.place = .muscle(.chest, nil)
        XCTAssertEqual(filter.equipment, .dumbbell, "换部位时器械还在")
        XCTAssertEqual(filter.browse(all, uses: [:]).map(\.id), ["dumbbell"])

        XCTAssertFalse(filter.isSearching)
        filter.search = "  "
        XCTAssertFalse(filter.isSearching, "只有空格不算搜索")
        filter.search = "划船"
        XCTAssertTrue(filter.isSearching)
        XCTAssertEqual(keys(filter.found(all)), expected { $0.name.contains("划船") && $0.equipment == .dumbbell })
        filter.equipment = nil
        XCTAssertEqual(keys(filter.found(all)), expected { $0.name.contains("划船") })
    }

    /// 收藏只有收藏的；常用按最近 90 天练的次数排，没练的不出现
    func testLibraryFavoritesAndRecent() throws {
        try Seed.run(context)
        let all = try context.fetch(FetchDescriptor<Exercise>())
        try XCTUnwrap(all.first { $0.seedKey == "squat" }).isFavorite = true
        XCTAssertEqual(LibraryFilter(place: .favorites).browse(all, uses: [:]).flatMap(\.items).map(\.seedKey), ["squat"])

        func use(_ count: Int) -> ExerciseUse { var use = ExerciseUse(); use.count = count; return use }
        let uses = ["squat": use(3), "bench_press": use(3), "deadlift": use(9), "plank": use(0)]
        let recent = LibraryFilter(place: .recent)
        XCTAssertEqual(recent.browse(all, uses: uses).flatMap(\.items).map(\.seedKey), ["deadlift", "bench_press", "squat"], "次数一样的按清单顺序")
        XCTAssertTrue(recent.browse(all, uses: [:]).isEmpty)
    }

    func testFrequentRowsLeadIntoEveryOtherExercise() throws {
        try Seed.run(context)
        let all = try context.fetch(FetchDescriptor<Exercise>())
        var uses = [String: ExerciseUse]()
        for (i, seed) in ExerciseCatalog.items.prefix(10).enumerated() {
            uses[seed.key] = ExerciseUse(count: i + 1)
        }
        let sections = LibraryFilter().browse(all, uses: uses)
        XCTAssertEqual(sections.first?.id, "recent")
        XCTAssertEqual(sections.first?.items.map(\.seedKey), ExerciseCatalog.items.prefix(10).reversed().prefix(5).map(\.key))
        XCTAssertEqual(sections.flatMap(\.items).map(\.id).sorted(), all.map(\.id).sorted())
        let barbell = LibraryFilter(equipment: .barbell).browse(all, uses: uses)
        XCTAssertEqual(barbell.flatMap(\.items).map(\.id).sorted(), all.filter { $0.equipment == .barbell }.map(\.id).sorted())
        XCTAssertEqual(LibraryFilter(place: .recent).browse(all, uses: uses).first?.items.count, 10)
    }

    func testTrendCountsSessionsNotExercisesAndIgnoresWarmups() throws {
        let sessions = (0..<12).map { n in
            HistorySession(name: "推日", start: day(n), lifts: [
                HistoryLift(key: "bench", name: "卧推", muscle: .chest, sets: [.init(weightKg: Double(n + 55), reps: 8)]),
                HistoryLift(key: "bench", name: "卧推", muscle: .chest, sets: [.init(weightKg: 50, reps: 10)]),
                HistoryLift(key: "warm", name: "热身", muscle: .chest, sets: [.init(weightKg: 120, reps: 3, isWarmup: true)]),
            ])
        }
        let uses = ExerciseUse.load(sessions.reversed(), now: day(12))
        XCTAssertEqual(uses["bench"]?.count, 12)
        XCTAssertEqual(uses["bench"]?.trend, (59...66).map(Double.init))
        XCTAssertEqual(uses["bench"]?.last.weightKg, 66)
        XCTAssertNil(uses["warm"])
    }

    func testOldResultRemainsAvailableOutsideTheRankingWindow() {
        let use = ExerciseUse.load([HistorySession(name: "", start: day(0), lifts: [
            HistoryLift(key: "bench", name: "卧推", muscle: .chest, sets: [.init(weightKg: 75, reps: 8)]),
        ])], now: day(400))["bench"]
        XCTAssertEqual(use?.count, 0)
        XCTAssertEqual(use?.bestKg, 0)
        XCTAssertEqual(use?.last.reps, 8)
        XCTAssertEqual(use?.trend, [75])
    }

    func testTrendForRepsTimeAndAssistance() {
        let lifts = [
            HistoryLift(key: "pull", name: "引体", muscle: .back, mode: .bodyweight, sets: [.init(reps: 12), .init(reps: 5)]),
            HistoryLift(key: "hold", name: "平板支撑", muscle: .core, mode: .duration, sets: [.init(seconds: 20), .init(seconds: 40)]),
            HistoryLift(key: "assist", name: "辅助", muscle: .back, mode: .assisted, sets: [.init(weightKg: 10, reps: 8), .init(weightKg: 15, reps: 9)]),
        ]
        let uses = ExerciseUse.load([HistorySession(name: "", start: day(1), lifts: lifts)], now: day(2))
        XCTAssertEqual(uses["pull"]?.trend, [12])
        XCTAssertEqual(uses["hold"]?.trend, [40])
        XCTAssertEqual(uses["assist"]?.trend, [-10])
        XCTAssertEqual(uses["assist"]?.last.weightKg, 10)
    }

    // MARK: 讲解

    func testEveryBuiltInExerciseHasGuide() {
        let keys = Set(ExerciseCatalog.items.map(\.key))
        XCTAssertEqual(Set(ExerciseGuide.all.keys), keys)
        for (key, guide) in ExerciseGuide.all {
            XCTAssertGreaterThanOrEqual(guide.steps.count, 3, key)
            XCTAssertGreaterThanOrEqual(guide.mistakes.count, 2, key)
        }
    }

    // MARK: 图表

    func testMetricsIgnoreWarmup() {
        let s = ExerciseSession(date: day(0), sets: [set(200, 10, .warmup), set(100, 1), set(90, 10)])
        XCTAssertEqual(ProgressMetric.oneRepMax.value(s) ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(ProgressMetric.maxWeight.value(s), 100)
        XCTAssertEqual(ProgressMetric.volume.value(s), 1000)
        XCTAssertEqual(ProgressMetric.totalReps.value(s), 11)
    }

    func testMetricsWithoutDataAreNil() {
        let bodyweight = ExerciseSession(date: day(0), sets: [set(0, 12)])
        XCTAssertNil(ProgressMetric.oneRepMax.value(bodyweight))
        XCTAssertNil(ProgressMetric.volume.value(bodyweight))
        XCTAssertEqual(ProgressMetric.maxReps.value(bodyweight), 12)
        XCTAssertNil(ProgressMetric.speed.value(bodyweight))
        let warmupOnly = ExerciseSession(date: day(0), sets: [set(20, 10, .warmup)])
        for metric in ProgressMetric.allCases { XCTAssertNil(metric.value(warmupOnly), metric.title) }
    }

    func testCardioMetrics() {
        let s = ExerciseSession(date: day(0), sets: [LoggedSet(seconds: 1800, meters: 5000), LoggedSet(seconds: 600)])
        XCTAssertEqual(ProgressMetric.distance.text(ProgressMetric.distance.value(s) ?? 0, .kg), "5 km")
        XCTAssertEqual(ProgressMetric.speed.text(ProgressMetric.speed.value(s) ?? 0, .kg), "10 km/h")
        XCTAssertEqual(ProgressMetric.totalTime.value(s), 2400)
    }

    func testAssistWeightPrefersSmaller() {
        let sessions = [30.0, 10, 0, 20].enumerated().map { i, kg in ExerciseSession(date: day(i), sets: [LoggedSet(weightKg: kg, loadKg: 70 - kg, reps: 8)]) }
        let best = ExerciseProgress.best(sessions, metric: .assistWeight)
        XCTAssertEqual(best?.value, 0)
        XCTAssertEqual(best?.date, day(2))
    }

    func testBestKeepsEarliestRecord() {
        let sessions = [ExerciseSession(date: day(2), sets: [set(100, 5)]), ExerciseSession(date: day(1), sets: [set(100, 5)])]
        XCTAssertEqual(ExerciseProgress.best(sessions, metric: .maxWeight)?.date, day(1))
    }

    func testPointsFilterRangeAndSort() {
        let sessions = [ExerciseSession(date: day(9), sets: [set(80, 5)]), ExerciseSession(date: day(5), sets: [set(70, 5)]), ExerciseSession(date: day(1), sets: [set(60, 5)])]
        XCTAssertEqual(ExerciseProgress.points(sessions, metric: .maxWeight, since: day(3)).map(\.value), [70, 80])
    }

    func testRepMaxesUseAtLeastThatManyReps() {
        let sessions = [
            ExerciseSession(date: day(0), sets: [set(100, 3), set(80, 8), set(140, 5, .warmup)]),
            ExerciseSession(date: day(1), sets: [set(90, 5)]),
        ]
        let maxes = ExerciseProgress.repMaxes(sessions)
        XCTAssertEqual(maxes.map(\.reps), Array(1...8))
        XCTAssertEqual(maxes.map(\.weightKg), [100, 100, 100, 90, 90, 80, 80, 80])
        XCTAssertEqual(maxes[3].actualReps, 5)
        XCTAssertEqual(ExerciseProgress.grouped(maxes).map(\.label), ["1–3RM", "4–5RM", "6–8RM"])
        XCTAssertTrue(ExerciseProgress.repMaxes([]).isEmpty)
    }

    /// 范围从当天零点算起，时分秒不影响结果
    func testRangeIncludesWholeFirstDay() throws {
        let calendar = Calendar.training
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 20)))
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 7)))
        let dayBefore = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 23)))
        let sessions = [ExerciseSession(date: morning, sets: [set(60, 5)]), ExerciseSession(date: dayBefore, sets: [set(50, 5)])]
        XCTAssertEqual(ExerciseProgress.points(sessions, metric: .maxWeight, since: ProgressRange.month.start(now: now)).map(\.value), [60])
        XCTAssertEqual(ProgressRange.all.start(now: now), .distantPast)
    }

    func testTicksHaveUniqueLabels() {
        let first = day(0)
        XCTAssertEqual(ExerciseProgress.ticks(from: first, to: first), [first])
        for days in [1, 2, 30, 400, 3000] {
            let last = day(days)
            let labels = ExerciseProgress.ticks(from: first, to: last).map { ExerciseProgress.dayLabel($0, span: last.timeIntervalSince(first)) }
            XCTAssertEqual(Set(labels).count, labels.count)
            XCTAssertLessThanOrEqual(labels.count, 4)
        }
    }

    func testChartTitleAndSetText() {
        XCTAssertEqual(ProgressMetric.oneRepMax.chartTitle(.kg), "估算 1RM 趋势（kg）")
        XCTAssertEqual(ProgressMetric.totalReps.chartTitle(.lb), "总次数趋势（次）")
        XCTAssertEqual(ExerciseProgress.text(set(60, 8), mode: .weightReps, unit: .kg), "60 kg × 8")
        XCTAssertEqual(ExerciseProgress.text(set(0, 8), mode: .bodyweight, unit: .kg), "8 次")
        XCTAssertEqual(ExerciseProgress.text(set(10, 8), mode: .bodyweight, unit: .kg), "+10 kg × 8")
        XCTAssertEqual(ExerciseProgress.text(LoggedSet(seconds: 90), mode: .duration, unit: .kg), "1:30")
        XCTAssertEqual(ExerciseProgress.text(LoggedSet(seconds: 1800, meters: 5200), mode: .cardio, unit: .kg), "5.2 km · 30:00")
    }

    // MARK: 数据库

    private func addWorkout(_ exercise: Exercise, at date: Date, finished: Bool = true, entries: Int = 1) {
        let workout = Workout(name: "推日", startedAt: date)
        workout.endedAt = finished ? date.addingTimeInterval(3600) : nil
        context.insert(workout)
        for i in 0..<entries {
            let entry = WorkoutEntry(order: i, exercise: exercise)
            context.insert(entry)
            entry.workout = workout
            for n in 0..<2 {
                let s = SetEntry(order: n, weightKg: 60 + Double(i * 10), reps: 8)
                s.isCompleted = true
                context.insert(s)
                s.entry = entry
            }
        }
    }

    func testSessionsMergeAndSkipUnfinished() throws {
        let bench = Exercise(name: "卧推", muscle: .chest, equipment: .barbell)
        let row = Exercise(name: "划船", muscle: .back, equipment: .barbell)
        context.insert(bench)
        context.insert(row)
        addWorkout(bench, at: day(1), entries: 2)
        addWorkout(bench, at: day(3))
        addWorkout(bench, at: day(4), finished: false)
        addWorkout(row, at: day(5))
        try context.save()
        let sessions = ExerciseStore.sessions(exerciseID: bench.id, in: context)
        XCTAssertEqual(sessions.map(\.date), [day(3), day(1)])
        XCTAssertEqual(sessions.last?.sets.map(\.weightKg), [60, 60, 70, 70])
        XCTAssertEqual(ExerciseStore.workout(id: sessions[0].id, in: context)?.startedAt, day(3))
        // 90 天内；同一次训练里出现两次只算一次
        XCTAssertEqual(ExerciseStore.recentUsage(now: day(6), in: context), [bench.id: 2, row.id: 1])
        XCTAssertTrue(ExerciseStore.recentUsage(now: day(200), in: context).isEmpty)
    }

    /// 没有体重数据时，负重 10 kg 的引体不能当成 10 kg 去估算 1RM
    func testBodyweightWithoutBodyWeightIsNotEstimated() throws {
        let pullUp = Exercise(name: "引体", muscle: .back, equipment: .bodyweight)
        pullUp.mode = .bodyweight
        context.insert(pullUp)
        for (n, body) in [0.0, 70].enumerated() {
            let workout = Workout(name: "拉日", startedAt: day(n))
            workout.endedAt = day(n).addingTimeInterval(3600)
            workout.bodyWeightKg = body
            context.insert(workout)
            let entry = WorkoutEntry(order: 0, exercise: pullUp)
            context.insert(entry)
            entry.workout = workout
            let s = SetEntry(order: 0, weightKg: 10, reps: 6)
            s.isCompleted = true
            context.insert(s)
            s.entry = entry
        }
        try context.save()
        let sessions = ExerciseStore.sessions(exerciseID: pullUp.id, in: context)
        XCTAssertEqual(sessions.map(\.date), [day(1), day(0)])
        // (70 + 10) × (1 + 6 / 30) = 96
        XCTAssertEqual(try XCTUnwrap(ProgressMetric.oneRepMax.value(sessions[0])), 96, accuracy: 0.001)
        XCTAssertNil(ProgressMetric.oneRepMax.value(sessions[1]))
        XCTAssertEqual(ProgressMetric.addedWeight.value(sessions[1]), 10)
        XCTAssertEqual(ProgressMetric.maxReps.value(sessions[1]), 6)
        XCTAssertTrue(ExerciseProgress.repMaxes([sessions[1]]).isEmpty)
        XCTAssertEqual(ExerciseProgress.repMaxes(sessions).map(\.weightKg), Array(repeating: 80, count: 6))
    }

    func testDraftRoundTrip() {
        let e = Exercise(name: "旧", muscle: .chest, equipment: .barbell)
        e.subMuscle = .upperChest
        var draft = ExerciseDraft(e)
        XCTAssertEqual(draft, ExerciseDraft(e))
        draft.name = "  新动作 "
        draft.muscle = .back
        draft.secondary = [.back, .biceps]
        draft.mode = .bodyweight
        draft.defaultRest = 120
        draft.apply(to: e)
        XCTAssertEqual(e.name, "新动作")
        XCTAssertEqual(e.muscle, .back)
        XCTAssertNil(e.subMuscle, "细分不属于新的肌群")
        XCTAssertEqual(e.secondary, [.biceps], "辅助肌群不含主要肌群")
        XCTAssertEqual(e.mode, .bodyweight)
        XCTAssertEqual(e.defaultRest, 120)
        XCTAssertTrue(e.isCustom)
    }

    // MARK: 肌群图

    func testFigureCoversEveryMuscle() {
        let drawn = Set(BodyFigure.parts.compactMap(\.muscle))
        XCTAssertEqual(drawn, Set(Muscle.allCases).subtracting([.fullBody, .cardio]))
        XCTAssertEqual(Set(BodyFigure.parts.compactMap(\.sub)), Set(SubMuscle.allCases))
        for part in BodyFigure.parts {
            let box = part.path.boundingBoxOfPath
            XCTAssertEqual(box.midX, 0, accuracy: 0.001, "左右对称")
            XCTAssertTrue(BodyFigure.silhouette(part.side).boundingRect.insetBy(dx: -0.5, dy: -0.5).contains(box))
        }
    }

    func testShading() {
        let bench = MuscleShading(primary: [.chest], secondary: [.triceps], focus: .upperChest)
        XCTAssertEqual(bench.value(muscle: .chest, sub: .upperChest), 1)
        XCTAssertLessThan(bench.value(muscle: .chest, sub: .midLowerChest), 0.5)
        XCTAssertEqual(bench.value(muscle: .triceps, sub: nil), 0.4)
        XCTAssertEqual(bench.value(muscle: .back, sub: .lats), 0)
        XCTAssertEqual(bench.value(muscle: nil, sub: nil), 0)
        let full = MuscleShading(primary: [.fullBody], secondary: [.legs])
        XCTAssertGreaterThan(full.value(muscle: .biceps, sub: nil), 0)
        XCTAssertGreaterThan(full.value(muscle: .legs, sub: .quads), full.value(muscle: .biceps, sub: nil))
        let cardio = MuscleShading(primary: [.cardio])
        XCTAssertGreaterThan(cardio.value(muscle: .legs, sub: .quads), 0)
        XCTAssertEqual(cardio.value(muscle: .biceps, sub: nil), 0)
        XCTAssertEqual(MuscleShading(intensity: [.chest: 3, .back: .nan]).value(muscle: .chest, sub: nil), 1)
        XCTAssertEqual(MuscleShading(intensity: [.back: .nan]).value(muscle: .back, sub: nil), 0)
    }

    func testImageCompression() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 1500), format: format).pngData { $0.fill(CGRect(x: 0, y: 0, width: 1500, height: 1500)) }
        let image = try XCTUnwrap(ExerciseImage.compressed(big).flatMap(UIImage.init(data:)))
        XCTAssertEqual(image.size.width, 1000, accuracy: 1)
        XCTAssertEqual(image.size.height, 500, accuracy: 1)
        XCTAssertNil(ExerciseImage.compressed(Data("不是图片".utf8)))
    }
}
