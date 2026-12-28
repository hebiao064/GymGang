import SwiftData
import XCTest
@testable import GymGang

/// 一次一组的训练流程：第几组、加减重量、换单位、结束和接着练
@MainActor
final class FlowTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var flow: FinishFlow { .shared }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, isStoredInMemoryOnly: true))
        try Seed.run(context)
        flow.draft = nil
    }
    override func tearDown() async throws { flow.draft = nil }

    private func workout(_ keys: String..., sets: Int = 3) throws -> Workout {
        let workout = Workout(name: "推日", startedAt: Date().addingTimeInterval(-3000))
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: sets, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        return workout
    }

    // MARK: 片和加减

    func testPlatesAreThePairsGymsUse() {
        XCTAssertEqual(PlateRack.plates(isPounds: true, missing: "1.25,35"), [45, 25, 20, 15, 10, 5, 2.5])
        func side(_ total: Double, _ bar: Double, _ pounds: Bool) -> [Double]? { PlateCalculator.solve(target: total, bar: bar, plates: PlateRack.plates(isPounds: pounds, missing: PlateRack.usuallyMissing(isPounds: pounds)))?.perSide }
        XCTAssertEqual(side(135, 45, true), [45])
        XCTAssertEqual(side(225, 45, true), [45, 45])
        XCTAssertEqual(side(185, 45, true), [45, 25])
        XCTAssertEqual(side(60, 20, false), [20])
        XCTAssertEqual(side(100, 20, false), [20, 20])
        XCTAssertEqual(PlateRack.toggled(45, in: "35"), "35,45")
        XCTAssertEqual(PlateRack.toggled(35, in: "35"), "")
    }

    /// 20 kg 的片就是 45 lb 的片
    func testSwitchingUnitsSwapsWholePlates() {
        for (lb, kg) in [(45.0, 20.0), (135, 60), (225, 100), (315, 140)] {
            XCTAssertEqual(LoadStep.converted(lb, toPounds: false, isBarbell: true), kg)
            XCTAssertEqual(LoadStep.converted(kg, toPounds: true, isBarbell: true), lb)
        }
        XCTAssertEqual(LoadStep.converted(20, toPounds: true, isBarbell: false), 45)
        XCTAssertEqual(LoadStep.converted(50, toPounds: false, isBarbell: false), 22.5)
        XCTAssertEqual(LoadStep.converted(0, toPounds: true, isBarbell: true), 0)
    }

    func testStepsAreFivePoundsOrTwoAndAHalfKilos() {
        XCTAssertEqual(LoadStep.size(isPounds: true), 5)
        XCTAssertEqual(LoadStep.size(isPounds: false), 2.5)
        XCTAssertEqual(LoadStep.moved(135, up: true, step: 5), 140)
        XCTAssertEqual(LoadStep.moved(135, up: false, step: 5), 130)
        XCTAssertEqual(LoadStep.moved(132.28, up: true, step: 5), 135, "先到整档")
        XCTAssertEqual(LoadStep.moved(132.28, up: false, step: 5), 130)
        XCTAssertEqual(LoadStep.moved(45, up: false, step: 5, floor: 45), 45, "不会比空杆轻")
        XCTAssertEqual(LoadStep.moved(2.5, up: false, step: 5), 0)
    }

    // MARK: 第几组

    func testSaysWhichSet() throws {
        let workout = try workout("bench_press", "squat"), bench = workout.sortedEntries[0], squat = workout.sortedEntries[1]
        WorkoutService.insertWarmups([PlannedSet(reps: 10, weightKg: 20), PlannedSet(reps: 5, weightKg: 40)], into: bench, in: context)
        func now() -> String { TrainingFlow.next(in: workout).map(TrainingFlow.position) ?? "做完了" }
        XCTAssertEqual(now(), "热身 1，共 2 组热身")
        bench.sortedSets.prefix(2).forEach { $0.isCompleted = true }
        XCTAssertEqual(now(), "第 1 组，共 3 组", "热身不算在里面")
        bench.sortedSets[2].isCompleted = true
        XCTAssertEqual(now(), "第 2 组，共 3 组")
        XCTAssertTrue(TrainingFlow.following(bench, in: workout) === squat)
        bench.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertTrue(TrainingFlow.next(in: workout)?.entry === squat)
        XCTAssertNil(TrainingFlow.following(squat, in: workout))
        squat.sortedSets.forEach { $0.isCompleted = true }
        XCTAssertEqual(now(), "做完了")
    }

    func testChangingWeightCarriesForward() throws {
        let entry = try workout("bench_press", sets: 4).sortedEntries[0], sets = entry.sortedSets
        sets[0].isCompleted = true
        sets[3].weightKg = 70
        TrainingFlow.setWeight(62.5, of: sets[1])
        XCTAssertEqual(sets.map(\.weightKg), [60, 62.5, 62.5, 70], "只带动后面同样重量的")
        TrainingFlow.setWeight(55, of: sets[0])
        XCTAssertEqual(sets.map(\.weightKg), [55, 62.5, 62.5, 70], "改做完的组不影响别的")
    }

    func testPendingSetsFollowTheUnit() throws {
        let workout = try workout("bench_press"), sets = workout.sortedEntries[0].sortedSets
        sets[0].isCompleted = true
        TrainingFlow.convertPending(in: workout, from: .kg, to: .lb)
        XCTAssertEqual(sets[0].weightKg, 60)
        XCTAssertEqual(WeightUnit.lb.fromKg(sets[1].weightKg), 135, accuracy: 0.01)
        TrainingFlow.convertPending(in: workout, from: .lb, to: .kg)
        XCTAssertEqual(sets[1].weightKg, 60, accuracy: 0.001)
    }

    // MARK: 结束和接着练

    func testResumeKeepsTraining() throws {
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: Date())
        XCTAssertTrue(flow.isFinishing(workout))
        XCTAssertNil(workout.endedAt, "看总结时还没有真的结束")
        flow.draft?.text = "状态不错"
        flow.resume(workout)
        XCTAssertNil(flow.draft)
        XCTAssertNil(workout.endedAt)
        XCTAssertEqual(workout.note, "状态不错")
    }

    func testCompleteFinishes() throws {
        let workout = try workout("bench_press"), end = Date().addingTimeInterval(-60)
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        flow.begin(workout, at: end)
        flow.draft?.scope = nil
        flow.complete(workout, in: context)
        XCTAssertEqual(try XCTUnwrap(workout.endedAt).timeIntervalSince(end), 0, accuracy: 1)
        XCTAssertNil(flow.draft)
    }

    /// 离开不到十分钟回到总结页，过了就算完成
    func testLeavingFinishesAfterTenMinutes() throws {
        let workout = try workout("bench_press")
        workout.sortedEntries[0].sortedSets[0].isCompleted = true
        try context.save()
        flow.begin(workout, at: Date())
        flow.draft?.scope = nil
        flow.suspend()
        XCTAssertTrue(flow.restore(in: context, now: Date().addingTimeInterval(300)) === workout)
        XCTAssertNil(workout.endedAt)
        // 回来看着就不催；再离开重新算十分钟
        XCTAssertTrue(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)) === workout)
        flow.suspend()
        XCTAssertNil(flow.restore(in: context, now: Date().addingTimeInterval(FinishFlow.grace + 5)))
        XCTAssertNotNil(workout.endedAt)
        XCTAssertNil(flow.draft)
    }

    // MARK: 没在训练时说话

    func testVoiceWithoutWorkout() throws {
        let past = try workout("bench_press")
        past.sortedEntries[0].sortedSets.forEach { ($0.isCompleted, $0.completedAt) = (true, past.startedAt) }
        WorkoutService.finish(past, in: context, at: Date().addingTimeInterval(-600))
        let routine = Routine(name: "拉日")
        context.insert(routine)
        let item = RoutineItem(order: 0, exercise: try XCTUnwrap(context.exercisesByKey()["pull_up"]))
        item.routine = routine
        context.insert(item)
        try context.save()
        func heard(_ text: String) -> String {
            switch VoiceHome.understand(text, VoiceInterpreter(workout: nil, current: nil, context: context)) {
            case .start(.free): "自由"
            case .start(.routine(let routine)): "模板 \(routine.name)"
            case .start(.day(let day)): "计划 \(day.title)"
            case .start(.planned(_, let items)): "动作 \(items.map(\.exerciseKey).joined(separator: ","))"
            case .open(let tab): "打开 \(tab)"
            case .answer(let note): "回答 \(note.text.contains("60") ? "60" : note.text)"
            case nil: "没听懂"
            }
        }
        for (said, expected) in [
            ("自由训练", "自由"), ("开始训练", "自由"), ("start an empty workout", "自由"), ("开始拉日", "模板 拉日"), ("拉日", "模板 拉日"), ("练卧推", "动作 bench_press"),
            ("上次卧推多少", "回答 60"), ("what did I bench press last time", "回答 60"), ("打开朋友圈", "打开 moments"), ("看看记录", "打开 history"), ("open library", "打开 library"), ("今天天气不错", "没听懂"),
        ] { XCTAssertEqual(heard(said), expected, said) }
        // 「以后」说的是长期计划，不能当成现在开始练
        for said in ["以后卧推都做6组", "每周一练深蹲", "do six sets of bench from now on"] { XCTAssertTrue(VoiceHome.isAboutLater(said), said) }
        XCTAssertFalse(VoiceHome.isAboutLater("练卧推"))
    }
}
