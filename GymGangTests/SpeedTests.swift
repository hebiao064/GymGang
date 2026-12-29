import SwiftData
import SwiftUI
import XCTest
@testable import GymGang

/// 点了马上有反应。只查做法，不掐表：电脑忙闲不同，掐表会时好时坏
@MainActor
final class SpeedTests: XCTestCase {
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

    private func show(_ view: some View) throws {
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: view.environment(Session()).environment(RestTimer.shared).modelContainer(container))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }
    private func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }
    private func wait(_ what: String, line: UInt = #line, until isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isTrue(), what, line: line)
    }
    private func makeRoutine() -> Routine {
        let keys = ["bench_press", "squat", "deadlift", "overhead_press", "barbell_row", "pull_up", "leg_press", "plank"]
        return RoutineService.create(name: "推日", items: keys.map { PlannedExercise($0, sets: (0..<5).map { PlannedSet(reps: 8 + $0, weightKg: 40 + Double($0) * 5) }, rest: 120) }, in: context)
    }

    /// 编辑模板：第一帧不排每组的输入框，它们最费时间；下一帧就都有
    func testEditorFirstFrameLeavesOutFields() async throws {
        let routine = makeRoutine()
        try show(RoutineEditorView(routine: routine))
        XCTAssertLessThan(all(UITextField.self, in: window).count, 3, "名称和说明")
        try await wait("五组，每组重量和次数") { all(UITextField.self, in: window).count >= 10 }
    }

    /// 预览里点「编辑」：还是同一个弹窗，不关掉再开
    func testEditStaysInTheSameSheet() async throws {
        struct Home: View {
            let routine: Routine
            @State var shown = true
            var body: some View { Color.clear.sheet(isPresented: $shown) { RoutineSheet(routine: routine, onBusy: { _ in }, onEdit: {}) } }
        }
        try show(Home(routine: makeRoutine()))
        let root = try XCTUnwrap(window.rootViewController)
        try await wait("弹窗打开") { root.presentedViewController.map { !$0.isBeingPresented } == true }
        let sheet = try XCTUnwrap(root.presentedViewController)
        func editButton() -> UIBarButtonItem? {
            all(UINavigationBar.self, in: sheet.view).flatMap { $0.items ?? [] }.flatMap(\.trailingItemGroups).flatMap(\.barButtonItems).first { $0.title == tr("编辑") }
        }
        try await wait("预览排好") { editButton() != nil }
        let edit = try XCTUnwrap(editButton())
        UIApplication.shared.sendAction(try XCTUnwrap(edit.action), to: edit.target, from: edit, for: nil)
        try await wait("换成编辑页") {
            XCTAssertTrue(root.presentedViewController === sheet && !sheet.isBeingDismissed)
            return all(UITextField.self, in: sheet.view).count >= 10
        }
    }

    /// 以按钮为主的页面，按钮一碰就有按下的样子。有输入框的页面不能这样：手指从输入框上开始滑会滚不动
    func testButtonsReactAtOnceOnlyWhereNothingIsTyped() async throws {
        try show(ScrollView { Text("一").answersTouchesAtOnce() })
        XCTAssertEqual(all(UIScrollView.self, in: window).map(\.delaysContentTouches), [false])
        try show(RoutineEditorView(routine: makeRoutine()))
        try await wait("输入框排好") { all(UITextField.self, in: window).count >= 10 }
        XCTAssertTrue(all(UIScrollView.self, in: window).allSatisfy(\.delaysContentTouches))
    }

    /// 连着点几下赞：先点的回音晚到，也不会把后点的盖掉；没点到最后的那几下不用传
    func testLastTapWins() async {
        let taps = LatestWins<Int>()
        var sent: [Int] = [], shown: [Int] = [], failures = 0
        func tap(_ value: Int, fails: Bool = false) -> Task<Void, Never> {
            Task {
                await taps.run("a", fallback: 0) {
                    sent.append(value)
                    try await Task.sleep(for: .milliseconds(value == 1 ? 60 : 1))
                    if fails { throw URLError(.timedOut) }
                    return value
                } show: { shown.append($0) } failed: { _ in failures += 1 }
            }
        }
        var all = [tap(1)]
        while sent.isEmpty { await Task.yield() }
        all += [tap(2), tap(3)]
        for task in all { await task.value }
        XCTAssertEqual(sent, [1, 3])
        XCTAssertEqual(shown, [3])

        (sent, shown) = ([], [])
        all = [tap(1)]
        while sent.isEmpty { await Task.yield() }
        all.append(tap(4, fails: true))
        for task in all { await task.value }
        XCTAssertEqual(shown, [1], "后一下没传成，退回前一下传成的样子")
        XCTAssertEqual(failures, 1)
        await tap(5, fails: true).value
        XCTAssertEqual(shown, [1, 0], "只点一下又没传成，退回点之前")
    }
}
