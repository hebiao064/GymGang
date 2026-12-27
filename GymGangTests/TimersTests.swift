import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class TimersTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "TimersTests"

    override func setUp() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        Calendar.training.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: - 间歇计时

    func testPhasesSkipRestAfterLastRound() {
        let plan = IntervalPlan(name: "x", prepare: 10, work: 20, rest: 10, rounds: 8)
        XCTAssertEqual(plan.phases.count, 1 + 8 + 7)
        XCTAssertEqual(plan.totalSeconds, 10 + 160 + 70)
        XCTAssertEqual(plan.phases.last?.kind, .work)
    }

    func testPhasesUseSetRestBetweenSets() {
        let plan = IntervalPlan(name: "x", prepare: 0, work: 30, rest: 15, rounds: 2, sets: 2, setRest: 60)
        XCTAssertEqual(plan.phases.map(\.kind), [.work, .rest, .work, .setRest, .work, .rest, .work])
        XCTAssertEqual(plan.phases.map(\.start), [0, 30, 45, 75, 135, 165, 180])
        var noSetRest = plan
        noSetRest.setRest = 0
        XCTAssertEqual(noSetRest.phases[3].kind, .rest)
        XCTAssertEqual(noSetRest.phases[3].seconds, 15)
    }

    func testEmomHasNoRestPhases() {
        let emom = IntervalPlan(name: "EMOM", prepare: 0, work: 60, rest: 0, rounds: 10)
        XCTAssertEqual(emom.phases.count, 10)
        XCTAssertEqual(emom.totalSeconds, 600)
    }

    func testPositionFromElapsedTime() {
        let phases = IntervalPlan(name: "x", prepare: 10, work: 20, rest: 10, rounds: 2).phases
        XCTAssertEqual(IntervalMath.position(in: phases, elapsed: -5)?.index, 0)
        XCTAssertEqual(IntervalMath.position(in: phases, elapsed: 9.99)?.phase.kind, .prepare)
        XCTAssertEqual(IntervalMath.position(in: phases, elapsed: 10)?.phase.kind, .work)
        // 后台待了很久再回来，直接落到正确的阶段
        let late = IntervalMath.position(in: phases, elapsed: 42.5)
        XCTAssertEqual(late?.phase.round, 2)
        XCTAssertEqual(late?.secondsLeft, 18)
        XCTAssertEqual(late?.progress ?? 0, 0.125, accuracy: 0.001)
        XCTAssertNil(IntervalMath.position(in: phases, elapsed: 60))
    }

    func testCuesOnlyAtBoundariesAndLastThreeSeconds() {
        let phases = IntervalPlan(name: "x", prepare: 10, work: 20, rest: 10, rounds: 2).phases
        let at = { IntervalMath.position(in: phases, elapsed: $0)! }
        XCTAssertEqual(IntervalMath.cue(from: nil, to: at(0)), .phase)
        XCTAssertNil(IntervalMath.cue(from: at(4), to: at(5)))
        XCTAssertEqual(IntervalMath.cue(from: at(6), to: at(7)), .tick)
        XCTAssertNil(IntervalMath.cue(from: at(7), to: at(7.2)))
        XCTAssertEqual(IntervalMath.cue(from: at(9), to: at(10)), .phase)
        XCTAssertNil(IntervalMath.cue(from: at(2), to: at(45)), "从后台回来落在阶段中间不补响")
    }

    func testSkipAndEarlyFinish() {
        let engine = IntervalEngine(plan: IntervalPlan(name: "x", prepare: 10, work: 20, rest: 10, rounds: 3))
        engine.restart()
        engine.skip()                                       // 跳过准备
        XCTAssertEqual(engine.position?.phase.kind, .work)
        XCTAssertEqual(engine.elapsed(), 10, accuracy: 0.5)
        engine.pause()
        engine.skip()                                       // 暂停时跳过第 1 轮
        XCTAssertEqual(engine.position?.phase.kind, .rest)
        engine.finishNow()
        XCTAssertEqual(engine.state, .finished)
        XCTAssertNil(engine.position)
        XCTAssertEqual(engine.completedRounds, 0, "跳过的不算完成")
        XCTAssertEqual(engine.totalRounds, 3)
        engine.tearDown()
    }

    func testBackgroundRemindersKeepFinish() {
        let plan = IntervalPlan(name: "x", prepare: 10, work: 20, rest: 10, rounds: 2)   // 切换点 10、30、40，60 秒结束
        let all = IntervalMath.reminders(for: plan, after: 5, limit: 40)
        XCTAssertEqual(all.map(\.at), [10, 30, 40, 60])
        XCTAssertEqual(all.map(\.title), ["运动", "休息", "运动", "训练完成"])
        XCTAssertEqual(all[2].body, "第 2/2 轮，20 秒")
        XCTAssertEqual(IntervalMath.reminders(for: plan, after: 30, limit: 40).map(\.at), [40, 60], "刚切换过的不再提醒")
        XCTAssertEqual(IntervalMath.reminders(for: plan, after: 60, limit: 40), [])
        // 阶段太多放不下时，最后一条仍是完成
        let long = IntervalMath.reminders(for: IntervalPlan(name: "长", prepare: 0, work: 30, rest: 15, rounds: 99), after: 0, limit: 40)
        XCTAssertEqual(long.count, 40)
        XCTAssertEqual(long.last, .init(at: 99 * 30 + 98 * 15, title: "训练完成", body: "长"))
    }

    func testFullRunCountsOnlyUnskippedRounds() {
        let engine = IntervalEngine(plan: IntervalPlan(name: "x", prepare: 0, work: 20, rest: 10, rounds: 2))
        engine.restart()
        engine.pause()
        (0..<3).forEach { _ in engine.skip() }              // 运动、休息、运动全部跳过
        XCTAssertEqual(engine.state, .finished)
        XCTAssertEqual(engine.completedRounds, 0)
        XCTAssertEqual(engine.activeSeconds, 0, accuracy: 0.5, "跳过的时间不算实际用时")
        engine.restart()
        XCTAssertEqual(engine.state, .running)
        XCTAssertEqual(engine.position?.index, 0)
        engine.tearDown()
    }

    func testPlanStoreKeepsUnreadableData() {
        let store = IntervalPlanStore(defaults: defaults)
        XCTAssertEqual(store.load(), [])
        let plan = IntervalPlan(name: "我的方案", work: 45)
        store.save([plan])
        XCTAssertEqual(store.load(), [plan])
        let broken = Data("oops".utf8)
        defaults.set(broken, forKey: IntervalPlanStore.key)
        XCTAssertEqual(store.load(), [])
        store.save([plan])
        XCTAssertEqual(defaults.data(forKey: IntervalPlanStore.key + ".unreadable"), broken)
    }

    // MARK: - 休息计时

    func testRestCues() {
        let now = Date()
        let rest = RestTimer.Rest(start: now, end: now.addingTimeInterval(90))
        XCTAssertEqual(RestTimer.cues(for: rest, now: now), [.ten, .three, .two, .one, .finish])
        XCTAssertEqual(RestTimer.cues(for: rest, now: now.addingTimeInterval(87.5)), [.two, .one, .finish])
        XCTAssertEqual(RestTimer.cues(for: .init(start: now, end: now.addingTimeInterval(15)), now: now), [.three, .two, .one, .finish])
        XCTAssertEqual(RestTimer.cues(for: .init(start: now, end: now.addingTimeInterval(90), isCountUp: true), now: now), [.three, .two, .one, .finish])
        XCTAssertEqual(RestTimer.cues(for: .init(start: now, end: now.addingTimeInterval(90), isCountUp: true, alerts: false), now: now), [])
    }

    func testRestSurvivesRelaunch() {
        let first = RestTimer(defaults: defaults)
        first.start(90, title: "卧推")
        first.adjust(30)
        XCTAssertEqual(first.total, 120, accuracy: 0.01)

        let second = RestTimer(defaults: defaults)
        XCTAssertEqual(second.title, "卧推")
        XCTAssertEqual(second.current, first.current)
        second.stop()
        XCTAssertNil(second.endDate)
        XCTAssertNil(RestTimer(defaults: defaults).endDate)
        first.stop()
    }

    func testExpiredRestIsNotRestored() throws {
        let old = RestTimer.Rest(start: Date().addingTimeInterval(-300), end: Date().addingTimeInterval(-200))
        defaults.set(try JSONEncoder().encode(old), forKey: RestTimer.storageKey)
        XCTAssertNil(RestTimer(defaults: defaults).endDate)
        XCTAssertNil(defaults.data(forKey: RestTimer.storageKey))
        XCTAssertTrue(RestTimer.isAlive(.init(start: old.start, end: old.end, isCountUp: true), now: Date()))
    }

    func testCountUpUsesAlertAndKeepsRunning() {
        defaults.set(true, forKey: Pref.restCountUp)
        defaults.set(60, forKey: Pref.countUpAlert)
        let timer = RestTimer(defaults: defaults)
        timer.start(90)
        XCTAssertTrue(timer.isCountUp)
        XCTAssertEqual(timer.total, 60, accuracy: 0.01)
        XCTAssertEqual(timer.displaySeconds(at: timer.startDate!.addingTimeInterval(75)), 75, accuracy: 0.01)
        timer.adjust(-300)
        XCTAssertNotNil(timer.endDate, "正计时减时间不会结束休息")
        timer.stop()
    }

    func testCountdownAdjustBelowZeroStops() {
        let timer = RestTimer(defaults: defaults)
        timer.start(0)
        XCTAssertNil(timer.endDate)
        timer.start(10)
        timer.adjust(-15)
        XCTAssertNil(timer.endDate)
    }

    func testSpokenDuration() {
        XCTAssertEqual(spokenDuration(45), " 45 秒")
        XCTAssertEqual(spokenDuration(120), " 2 分钟")
        XCTAssertEqual(spokenDuration(90), " 1 分 30 秒")
    }

    func testToneIsValidWav() throws {
        let data = CuePlayer.wav([(880, 0.1)], sampleRate: 8000)
        XCTAssertEqual(data.count, 44 + 800 * 2)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
    }

    // MARK: - 小组件快照

    func testSnapshotDecodesOldAndDamagedData() throws {
        let old = #"{"days":[{"date":0,"volumeKg":100,"title":"推日","minutes":50}],"todayPlan":"拉日","kcalEaten":900,"updatedAt":1000}"#
        let s = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        XCTAssertEqual(s.days.count, 1)
        XCTAssertEqual(s.todayPlan, "拉日")
        XCTAssertEqual(s.dietDate, s.updatedAt)
        XCTAssertEqual(s.plans, [])
        XCTAssertEqual(s.unit, "kg")
        let odd = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(#"{"days":"?","kcalEaten":5}"#.utf8))
        XCTAssertEqual(odd.days, [])
        XCTAssertEqual(odd.kcalEaten, 5)
    }

    func testSnapshotRoundTrip() throws {
        var s = WidgetSnapshot()
        s.days = [.init(date: Date(), volumeKg: 1234.56, title: "腿日", minutes: 61)]
        s.plans = [.init(date: Date(), title: "推日", items: [.init(name: "卧推", sets: 4)], isDone: true)]
        s.fastingStart = Date()
        s.fastingTargetHours = 16
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(s)), s)
    }

    func testMonthCellsCoverFourToSixRows() {
        let monday = Calendar.training
        XCTAssertEqual(WidgetSnapshot.monthCells(containing: date(2027, 2, 10), calendar: monday).count, 28)
        XCTAssertEqual(WidgetSnapshot.monthCells(containing: date(2026, 12, 25), calendar: monday).count, 35)
        XCTAssertEqual(WidgetSnapshot.monthCells(containing: date(2026, 8, 1), calendar: monday).count, 42)
        var sunday = monday
        sunday.firstWeekday = 1
        let cells = WidgetSnapshot.monthCells(containing: date(2027, 2, 10), calendar: sunday)
        XCTAssertNil(cells[0])
        XCTAssertEqual(cells[1].map { sunday.component(.day, from: $0) }, 1)
        XCTAssertEqual(WeekdayText.letters(firstWeekday: 2).joined(), "一二三四五六日")
        XCTAssertEqual(WeekdayText.letters(firstWeekday: 7).joined(), "六日一二三四五")
    }

    func testSnapshotSummaryAndDayRollover() {
        let c = Calendar.training, now = date(2026, 12, 25)
        var s = WidgetSnapshot()
        s.days = [
            .init(date: date(2026, 11, 30, 0), volumeKg: 1, title: "", minutes: 1),
            .init(date: date(2026, 12, 1, 0), volumeKg: 100, title: "", minutes: 40),
            .init(date: date(2026, 12, 21, 0), volumeKg: 200, title: "", minutes: 50),
        ]
        XCTAssertEqual(s.summary(.month, containing: now, calendar: c), .init(count: 2, volumeKg: 300, minutes: 90))
        XCTAssertEqual(s.summary(.weekOfYear, containing: now, calendar: c), .init(count: 1, volumeKg: 200, minutes: 50))
        s.dietDate = date(2026, 12, 24, 0)
        s.kcalEaten = 1800
        s.kcalGoal = 2000
        XCTAssertEqual(s.diet(on: date(2026, 12, 24), calendar: c).kcalEaten, 1800)
        XCTAssertEqual(s.diet(on: now, calendar: c).kcalEaten, 0)
        XCTAssertEqual(s.diet(on: now, calendar: c).kcalGoal, 2000)
    }

    func testCompactNumbers() {
        XCTAssertEqual(WidgetSnapshot.compact(0), "0")
        XCTAssertEqual(WidgetSnapshot.compact(9999), "9,999")
        XCTAssertEqual(WidgetSnapshot.compact(9999.6), "1万")
        XCTAssertEqual(WidgetSnapshot.compact(123_456), "12.3万")
        XCTAssertEqual(WidgetSnapshot.compact(250_000_000), "2.5亿")
        XCTAssertEqual(WidgetSnapshot.compact(.nan), "0")
    }

    func testBridgeCollectsOnlyRelevantData() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        try Seed.run(context)
        let now = date(2026, 12, 25)

        for (name, start) in [("推日", now.addingTimeInterval(-3 * 86400)), ("有氧", now.addingTimeInterval(-3 * 86400 + 7200)), ("太早", now.addingTimeInterval(-200 * 86400))] {
            let w = Workout(name: name, startedAt: start)
            w.endedAt = start.addingTimeInterval(1800)
            context.insert(w)
        }
        context.insert(Workout(name: "进行中", startedAt: now))

        let program = Program(name: "计划", startDate: now, weeks: 1)
        context.insert(program)
        for (offset, title) in [(0, "拉日"), (2, "腿日"), (40, "太远")] {
            let day = ProgramDay(order: offset, week: 1, title: title, date: now.addingTimeInterval(Double(offset) * 86400), items: [PlannedExercise("bench_press", 4, 8), PlannedExercise("不存在", 1, 1)])
            context.insert(day)
            day.program = program
        }
        let food = FoodLog(date: now, meal: "lunch", name: "米饭")
        (food.kcal, food.protein) = (300, 6)
        context.insert(food)
        let yesterday = FoodLog(date: now.addingTimeInterval(-86400), meal: "lunch", name: "米饭")
        yesterday.kcal = 999
        context.insert(yesterday)
        context.insert(FastingSession(startedAt: now.addingTimeInterval(-3600), targetHours: 16))
        try context.save()
        defaults.set(2200.0, forKey: Pref.kcalGoal)

        let s = WidgetBridge.makeSnapshot(in: context, now: now, defaults: defaults)
        XCTAssertEqual(s.days.count, 1, "同一天两次合并，太早和未结束的不算")
        XCTAssertEqual(s.days.first?.title, "推日\(WidgetSnapshot.titleSeparator)有氧")
        XCTAssertEqual(s.days.first?.minutes, 60)
        XCTAssertEqual(s.plans.map(\.title), ["拉日", "腿日"])
        XCTAssertEqual(s.plans.first?.items, [.init(name: "杠铃卧推", sets: 4)])
        XCTAssertEqual(s.todayPlan, "拉日")
        XCTAssertEqual(s.kcalEaten, 300)
        XCTAssertEqual(s.kcalGoal, 2200)
        XCTAssertEqual(s.waterGoalMl, 2000)
        XCTAssertEqual(s.fastingEnd, now.addingTimeInterval(15 * 3600))
    }

    func testRecordIntervalAsWorkout() throws {
        let container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let engine = IntervalEngine(plan: .builtIn[0])
        engine.restart()
        engine.finishNow()
        let workout = engine.record(in: container.mainContext)
        XCTAssertEqual(workout.name, "Tabata")
        XCTAssertNotNil(workout.endedAt)
        XCTAssertTrue(workout.sortedEntries.isEmpty)
        XCTAssertTrue(workout.note.contains("完成 0/8 轮"))
        engine.tearDown()
    }
}
