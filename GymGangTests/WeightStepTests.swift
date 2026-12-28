import SwiftData
import XCTest
@testable import GymGang

/// 加减重量一下变多少：各种器材的默认值、按动作记住、磅和公斤分开
@MainActor
final class WeightStepTests: XCTestCase {
    private static let suite = "weight-step-tests"
    private let defaults = UserDefaults(suiteName: suite)!
    private var container: ModelContainer!
    private var exercises: [String: Exercise] = [:]

    override func setUp() async throws {
        defaults.removePersistentDomain(forName: Self.suite)
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(container.mainContext)
        exercises = container.mainContext.exercisesByKey()
    }
    override func tearDown() async throws { defaults.removePersistentDomain(forName: Self.suite) }

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(exercises[key], key) }

    // MARK: 默认值

    func testPresets() throws {
        let table: [(String, Double, Double)] = [
            // 两边加片
            ("bench_press", 10, 5), ("squat", 10, 5), ("deadlift", 10, 5), ("hip_thrust", 10, 5), ("barbell_row", 10, 5), ("close_grip_bench", 10, 5),
            ("smith_squat", 10, 5), ("smith_bench", 10, 5), ("leg_press", 10, 5), ("hammer_chest_press", 10, 5), ("hammer_shoulder_press", 10, 5),
            // 肩和手臂的杠铃动作用得轻
            ("ohp", 5, 2.5), ("push_press", 5, 2.5), ("barbell_curl", 5, 2.5), ("ez_curl", 5, 2.5), ("skull_crusher", 5, 2.5), ("wrist_curl", 5, 2.5), ("smith_shoulder_press", 5, 2.5),
            // 只挂一头
            ("t_bar_row", 5, 2.5),
            ("lat_pulldown", 5, 2.5), ("cable_curl", 5, 2.5), ("db_bench", 5, 2.5), ("lateral_raise", 5, 2.5), ("band_curl", 5, 2.5), ("pull_up", 5, 2.5),
            // 插片器械
            ("leg_extension", 10, 5), ("chest_press_machine", 10, 5), ("assisted_pull_up", 10, 5), ("lateral_raise_machine", 5, 2.5), ("curl_machine", 5, 2.5),
            ("kettlebell_swing", 5, 4),
        ]
        for (key, lb, kg) in table {
            let exercise = try exercise(key)
            XCTAssertEqual(exercise.step(.lb, defaults), lb, key)
            XCTAssertEqual(exercise.step(.kg, defaults), kg, key)
            XCTAssertEqual(exercise.step(.jin, defaults), kg * 2, key)
        }
    }

    /// 自己建的动作按所选器材
    func testCustomExerciseFollowsItsEquipment() {
        func step(_ equipment: Equipment, _ muscle: Muscle = .chest) -> Double { Exercise(name: "自建", muscle: muscle, equipment: equipment).step(.lb, defaults) }
        XCTAssertEqual(step(.barbell), 10)
        XCTAssertEqual(step(.barbell, .shoulders), 5)
        XCTAssertEqual(step(.plateLoaded), 10)
        XCTAssertEqual(step(.cable), 5)
        XCTAssertEqual(step(.other), 5)
        for equipment in Equipment.allCases { for muscle in Muscle.allCases { XCTAssertGreaterThan(step(equipment, muscle), 0) } }
    }

    // MARK: 用户选的

    func testRemembersEachExercise() throws {
        let bench = try exercise("bench_press"), row = try exercise("seated_row"), mine = Exercise(name: "自建", muscle: .back, equipment: .cable)
        WeightStep.choose(20, for: bench, unit: .lb, in: defaults)
        WeightStep.choose(7.5, for: mine, unit: .lb, in: defaults)
        XCTAssertEqual(bench.step(.lb, defaults), 20)
        XCTAssertEqual(mine.step(.lb, defaults), 7.5)
        XCTAssertEqual(row.step(.lb, defaults), 5, "别的动作不变")
        WeightStep.choose(nil, for: bench, unit: .lb, in: defaults)
        XCTAssertEqual(bench.step(.lb, defaults), 10, "恢复默认")
        XCTAssertEqual(mine.step(.lb, defaults), 7.5)
    }

    /// 自己选了和默认一样的数也要存下来：以后改了默认值，还是用户选的那个
    func testChoiceOutlivesNewPresets() throws {
        let bench = try exercise("bench_press")
        WeightStep.choose(10, for: bench, unit: .lb, in: defaults)
        XCTAssertEqual(defaults.string(forKey: WeightStep.key(isPounds: true)), "bench_press:10.0")
        // 换了器材，默认值就变了
        bench.equipment = .cable
        XCTAssertEqual(bench.presetStep(.lb), 5)
        XCTAssertEqual(bench.step(.lb, defaults), 10)
    }

    /// 选 10 lb 不会让公斤变成 4.54
    func testUnitsAreSeparate() throws {
        let row = try exercise("seated_row")
        WeightStep.choose(10, for: row, unit: .lb, in: defaults)
        XCTAssertEqual(row.step(.kg, defaults), 2.5)
        WeightStep.choose(1.25, for: row, unit: .kg, in: defaults)
        XCTAssertEqual(row.step(.lb, defaults), 10)
        XCTAssertEqual(row.step(.kg, defaults), 1.25)
        XCTAssertEqual(row.step(.jin, defaults), 2.5, "1 公斤就是 2 斤")
        WeightStep.choose(3, for: row, unit: .jin, in: defaults)
        XCTAssertEqual(row.step(.kg, defaults), 1.5)
        for unit in WeightUnit.allCases {
            for exercise in exercises.values {
                let preset = exercise.presetStep(unit), options = WeightStep.options(unit, including: preset)
                XCTAssertEqual(options.count, 7)
                XCTAssertTrue(options.contains(preset), exercise.name)
                XCTAssertEqual(options, options.sorted())
                for step in options { XCTAssertEqual(step * 4, (step * 4).rounded(), "\(step) \(unit)") }
            }
        }
    }

    func testCustomStep() {
        XCTAssertEqual(WeightStep.parse("7.5"), 7.5)
        XCTAssertEqual(WeightStep.parse("7,5"), 7.5, "有的地区用逗号")
        XCTAssertEqual(WeightStep.parse(" 15 "), 15)
        for text in ["", "0", "0.01", "-5", "abc", "9999"] { XCTAssertNil(WeightStep.parse(text), text) }
        XCTAssertEqual(WeightStep.read("bench_press:10,坏的,squat:x,row:0,ohp:2.5"), ["bench_press": 10, "ohp": 2.5])
    }

    /// 模板和计划里键盘上的加减，和训练中一样
    func testTemplatesUseTheSameStep() throws {
        let bench = try exercise("bench_press"), key = WeightStep.key(isPounds: true), saved = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(SetKeyboard.step(.weight, .weightReps, .lb, bench), 10)
        XCTAssertEqual(SetKeyboard.step(.weight, .weightReps, .lb, try exercise("lat_pulldown")), 5)
        XCTAssertEqual(SetKeyboard.step(.weight, .weightReps, .lb, nil), 5)
        WeightStep.choose(20, for: bench, unit: .lb)
        XCTAssertEqual(SetKeyboard.step(.weight, .weightReps, .lb, bench), 20)
        XCTAssertEqual(SetKeyboard.step(.count, .weightReps, .lb, bench), 1, "次数还是一下 1 个")
    }

    // MARK: 加减

    func testNudge() throws {
        let bench = try exercise("bench_press"), row = try exercise("seated_row"), lb = WeightUnit.lb
        func nudge(_ value: Double, _ up: Bool, _ exercise: Exercise, _ step: Double) -> Double { (lb.fromKg(TrainingFlow.nudged(lb.toKg(value), up: up, exercise, unit: .lb, step: step)) * 1000).rounded() / 1000 }
        XCTAssertEqual(nudge(72.5, true, row, 10), 82.5)
        XCTAssertEqual(nudge(72.5, false, row, 10), 62.5)
        XCTAssertEqual(nudge(5, false, row, 10), 0, "不减到负数")
        XCTAssertEqual(nudge(0, false, row, 10), 0)
        XCTAssertEqual(nudge(100, true, row, 7.5), 107.5)
        XCTAssertEqual(nudge(0, true, bench, 10), 45, "从空杆开始")
        XCTAssertEqual(nudge(45, true, bench, 10), 55)
        XCTAssertEqual(nudge(50, false, bench, 10), 45, "不比空杆轻")
        // 连着加很多下也不会多出零头
        var kg = lb.toKg(45)
        for _ in 0..<100 { kg = TrainingFlow.nudged(kg, up: true, row, unit: .lb, step: 2.5) }
        XCTAssertEqual(lb.number(kg), "295")
    }
}
