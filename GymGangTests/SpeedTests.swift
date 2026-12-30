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

    private func show(_ view: some View) async throws {
        // 模拟器刚开机时，测试跑起来了 App 的窗口可能还没接上
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        try await wait("App 的窗口") { scene() != nil }
        window = UIWindow(windowScene: try XCTUnwrap(scene()))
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
        try await show(RoutineEditorView(routine: routine))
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
        try await show(Home(routine: makeRoutine()))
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

    /// 推进来的一页：第一帧只有标题，马上能滑进来；内容随后就到，标题不变
    func testPushedPageShowsItsTitleFirst() async throws {
        try await show(NavigationStack { List { Text("一") }.navigationTitle("设置").navigationBarTitleDisplayMode(.inline).pushed("设置") })
        func title() -> String? { all(UINavigationBar.self, in: window).first?.topItem?.title }
        XCTAssertEqual(title(), "设置")
        XCTAssertTrue(all(UICollectionView.self, in: window).isEmpty)
        try await wait("内容") { !all(UICollectionView.self, in: window).isEmpty }
        XCTAssertEqual(title(), "设置")
    }

    /// 以按钮为主的页面，按钮一碰就有按下的样子。有输入框的页面不能这样：手指从输入框上开始滑会滚不动
    func testButtonsReactAtOnceOnlyWhereNothingIsTyped() async throws {
        try await show(ScrollView { Text("一").answersTouchesAtOnce() })
        XCTAssertEqual(all(UIScrollView.self, in: window).map(\.delaysContentTouches), [false])
        try await show(RoutineEditorView(routine: makeRoutine()))
        try await wait("输入框排好") { all(UITextField.self, in: window).count >= 10 }
        XCTAssertTrue(all(UIScrollView.self, in: window).allSatisfy(\.delaysContentTouches))
    }

    // MARK: 从弹窗里开练

    @Observable
    final class Box {
        var isShown = true
        var request: StartRequest?
        var busy = 0
    }
    /// 和训练首页一样：弹窗里直接开练，其余的由首页打开
    private struct Home: View {
        @Bindable var box: Box
        let session: Session
        @Environment(\.modelContext) private var context
        var body: some View {
            Color.clear
                .sheet(isPresented: $box.isShown, onDismiss: { session.sheetClosed(in: context) }) {
                    Text("模板").startsTrainingOverSheet($box.request) { _ in box.busy += 1 }
                }
                .showsWorkout(session)
        }
    }
    private func showHome() async throws -> (Box, Session, UIViewController) {
        let box = Box(), session = Session()
        session.askPermission = {}
        try await show(Home(box: box, session: session).environment(session))
        return (box, session, try XCTUnwrap(window.rootViewController))
    }
    private func workouts() throws -> [Workout] { try context.fetch(FetchDescriptor<Workout>()) }
    /// 弹窗和训练页都开好了
    private func isSettled(_ top: UIViewController?) -> Bool { top.map { !$0.isBeingPresented && !$0.isBeingDismissed } == true }

    /// 不最小化，直接在弹窗上面的训练页里放弃：两层一起收走，记录删掉，下次能照常开始
    func testDiscardRightOverTheSheet() async throws {
        let (box, session, root) = try await showHome()
        try await wait("弹窗打开") { isSettled(root.presentedViewController) }
        box.request = .routine(makeRoutine())
        try await wait("训练页盖在弹窗上面") { isSettled(root.presentedViewController?.presentedViewController) }
        session.discard(try XCTUnwrap(session.presented))
        try await wait("都收走了") { root.presentedViewController == nil }
        try await wait("删掉了") { try! workouts().isEmpty }
        XCTAssertFalse(box.isShown)
        XCTAssertFalse(session.isOverSheet)
        XCTAssertNil(FinishFlow.shared.discarding)

        box.isShown = true
        try await wait("又打开弹窗") { isSettled(root.presentedViewController) }
        box.request = .free
        try await wait("又开始了") { isSettled(root.presentedViewController?.presentedViewController) }
        XCTAssertEqual(box.busy, 0)
        XCTAssertEqual(try workouts().count, 1)
    }

    /// 放弃以后还在收，就又开了一场：刚放弃的不会被打开，也不会被当成练完存下来；收完只剩新的一场
    func testStartAgainWhileStillClosing() async throws {
        let (box, session, root) = try await showHome()
        try await wait("弹窗打开") { isSettled(root.presentedViewController) }
        box.request = .routine(makeRoutine())
        try await wait("训练页盖在弹窗上面") { isSettled(root.presentedViewController?.presentedViewController) }
        let first = try XCTUnwrap(session.presented), id = first.id
        first.sortedEntries[0].sortedSets[0].isCompleted = true
        session.discard(first)
        XCTAssertNil(context.activeWorkout, "锁屏、手表和首页都看不到它了")
        WorkoutService.finish(first, in: context)
        XCTAssertNil(first.endedAt, "手表或语音晚到的「结束」不算")
        FinishFlow.shared.begin(first, at: Date())
        XCTAssertNil(FinishFlow.shared.draft)

        try await wait("正在收") { root.presentedViewController?.isBeingDismissed != false }
        session.start(.free, in: context)
        let second = try XCTUnwrap(session.presented)
        XCTAssertNotEqual(second.id, id)
        try await wait("只剩新的一场") { try! workouts().map(\.id) == [second.id] }
        try await wait("由首页打开新的一场") { isSettled(root.presentedViewController) && root.presentedViewController?.presentedViewController == nil }
        XCTAssertTrue(session.presented === second)
        XCTAssertFalse(box.isShown)
        XCTAssertFalse(session.isOverSheet)
    }

    /// 已经在练了，首页那句「开始训练」的语音才听懂：不会再开一场
    func testLateStartOpensTheRunningOne() throws {
        let session = Session(), running = WorkoutService.start(routine: makeRoutine(), in: context)
        session.presented = running
        session.start(.free, in: context)
        XCTAssertTrue(session.presented === running)
        session.presented = nil
        session.start(.free, in: context)
        XCTAssertTrue(session.presented === running, "最小化着就打开它")
        XCTAssertEqual(try workouts().count, 1)
    }

    // MARK: 点赞

    /// 由测试决定什么时候回音。放在主线程上，几下才会照点的先后排队
    @MainActor private final class Server {
        var sent: [Int] = [], shown: [Int] = [], failures = 0
        private var waiting: [CheckedContinuation<Int, Error>] = []
        func tap(_ value: Int, on taps: LatestWins<Int>) -> Task<Void, Never> {
            Task {
                await taps.run("a", fallback: 0) {
                    self.sent.append(value)
                    return try await withCheckedThrowingContinuation { self.waiting.append($0) }
                } show: { self.shown.append($0) } failed: { _ in self.failures += 1 }
            }
        }
        func reply() { waiting.removeFirst().resume(returning: sent.last!) }
        func fail() { waiting.removeFirst().resume(throwing: URLError(.timedOut)) }
    }

    /// 连着点几下赞：先点的回音晚到，也不会把后点的盖掉；没点到最后的那几下不用传
    func testLastTapWins() async throws {
        let taps = LatestWins<Int>(), server = Server()
        var all = [server.tap(1, on: taps)]
        try await wait("第一下传出去") { server.sent == [1] }
        all += [server.tap(2, on: taps), server.tap(3, on: taps)]
        try await wait("都排上了") { taps.clock == 3 }
        server.reply()
        try await wait("只传最后一下") { server.sent == [1, 3] }
        XCTAssertEqual(server.shown, [], "第一下的回音不显示")
        server.reply()
        for task in all { await task.value }
        XCTAssertEqual(server.shown, [3])
        XCTAssertEqual(server.failures, 0)
    }

    func testFailedTapGoesBack() async throws {
        let taps = LatestWins<Int>(), server = Server()
        let first = server.tap(1, on: taps)
        try await wait("第一下传出去") { server.sent == [1] }
        let second = server.tap(4, on: taps)
        try await wait("第二下排上") { taps.clock == 2 }
        server.reply()
        try await wait("第二下传出去") { server.sent == [1, 4] }
        server.fail()
        await first.value
        await second.value
        XCTAssertEqual(server.shown, [1], "后一下没传成，退回前一下传成的样子")
        XCTAssertEqual(server.failures, 1)
        let third = server.tap(5, on: taps)
        try await wait("第三下传出去") { server.sent.count == 3 }
        server.fail()
        await third.value
        XCTAssertEqual(server.shown, [1, 0], "只点一下又没传成，退回点之前")
    }

    /// 换了账号：上一个账号排着的赞不能用新账号传，晚到的结果和失败也不显示
    func testTapsEndWithTheAccount() async throws {
        for fails in [false, true] {
            let taps = LatestWins<Int>(), server = Server()
            let first = server.tap(1, on: taps)
            try await wait("第一下传出去") { server.sent == [1] }
            let second = server.tap(2, on: taps)
            try await wait("第二下排上") { taps.clock == 2 }
            taps.close()
            if fails { server.fail() } else { server.reply() }
            await first.value
            await second.value
            XCTAssertEqual(server.sent, [1])
            XCTAssertEqual(server.shown, [])
            XCTAssertEqual(server.failures, 0)
        }
    }

    /// 刷新开始以后点的赞，不能被刷新读到的旧内容盖掉
    func testRefreshReadBeforeTheTapIsStale() async throws {
        let taps = LatestWins<Int>(), server = Server()
        let start = taps.clock
        XCTAssertFalse(taps.isStale("a", since: start))
        let tap = server.tap(1, on: taps)
        try await wait("传出去") { server.sent == [1] }
        XCTAssertTrue(taps.isStale("a", since: start))
        XCTAssertTrue(taps.isStale("a", since: taps.clock), "还没传完")
        XCTAssertFalse(taps.isStale("b", since: start), "别的动态照常更新")
        let middle = taps.clock
        server.reply()
        await tap.value
        XCTAssertTrue(taps.isStale("a", since: middle), "读的时候还没传完")
        XCTAssertFalse(taps.isStale("a", since: taps.clock), "传完以后再读的是新的")
    }
}
