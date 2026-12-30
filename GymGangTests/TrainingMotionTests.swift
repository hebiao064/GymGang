import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 训练页上会动的数字，和按完「完成」的那一下
@MainActor
final class TrainingMotionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var window: UIWindow!

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(UUID().uuidString, schema: AppSchema.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        try Seed.run(context)
    }
    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func show(_ view: some View) async throws {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        for _ in 0..<500 where scene() == nil { try await Task.sleep(for: .milliseconds(20)) }
        window = UIWindow(windowScene: try XCTUnwrap(scene()))
        window.rootViewController = UIHostingController(rootView: view.environment(Session()).environment(RestTimer.shared).modelContainer(container))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }
    private func fields(_ view: UIView) -> [UITextField] { (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(fields) }

    /// 会滚的数字盖在输入框上面，输入框里的数要一直跟着：读屏和直接输入都用它。连着点也是最后的数
    func testRollingNumberKeepsTheFieldInStep() async throws {
        let workout = WorkoutService.start(with: try XCTUnwrap(context.exercisesByKey()["bench_press"]), in: context)
        let entry = try XCTUnwrap(workout.sortedEntries.first), set = entry.sortedSets[0]
        set.weightKg = 60
        struct Page: View {
            let set: SetEntry, entry: WorkoutEntry
            @State var types = false
            @State var picks = false
            var body: some View {
                SetPage(set: set, entry: entry, isFixing: false, isShort: false, width: 440, room: 700, previous: nil, superset: [], rested: Rested(), nextWarmup: { SetValues() }, typesWeight: $types, picksStep: $picks) { _ in } onSettings: {} onDemo: {} onPlates: {} onDelete: {} onUncheck: {} onUnit: {} onSets: { _ in } onKind: { _ in } onWarmup: {}
            }
        }
        try await show(Page(set: set, entry: entry))
        func texts() -> [String] { fields(window).compactMap(\.text) }
        for _ in 0..<250 where !texts().contains("60") { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(texts().contains("60"), "\(texts())")
        for kg in stride(from: 62.5, through: 100, by: 2.5) {
            TrainingFlow.setWeight(kg, of: set)
            await Task.yield()
        }
        set.reps = 12
        for _ in 0..<250 where !(texts().contains("100") && texts().contains("12")) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(texts().contains("100") && texts().contains("12"), "\(texts())")
        // 一帧里连改很多次，中间不停
        for kg in stride(from: 97.5, through: 45, by: -2.5) { TrainingFlow.setWeight(kg, of: set) }
        for reps in 3...9 { set.reps = reps }
        for _ in 0..<250 where !(texts().contains("45") && texts().contains("9")) { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(texts().contains("45") && texts().contains("9"), "\(texts())")
        context.delete(workout)
    }

    /// 只有刚按完「完成」才演，隔一会儿再打开训练页不演
    func testOnlyAFreshSetIsJustDone() {
        let set = SetEntry(order: 0, weightKg: 60, reps: 8)
        XCTAssertFalse(TrainingFlow.isJustDone(nil))
        XCTAssertFalse(TrainingFlow.isJustDone(set))
        set.completedAt = Date()
        XCTAssertTrue(TrainingFlow.isJustDone(set))
        set.completedAt = Date().addingTimeInterval(-30)
        XCTAssertFalse(TrainingFlow.isJustDone(set))
    }

    /// 连着变时动画要短：0.3 秒以内的第二下算「快」
    func testPace() async throws {
        let pace = Pace()
        XCTAssertFalse(pace.isQuick())
        XCTAssertTrue(pace.isQuick())
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(pace.isQuick())
    }
}
