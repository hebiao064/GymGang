import SwiftUI
import XCTest
@testable import GymGang

/// 动作库里会动的格子：看得见才动，停了不费电，颜色跟着外观走
@MainActor
final class LibraryMotionTests: XCTestCase {
    private var window: UIWindow!
    private let size = CGSize(width: 106, height: 88)
    private let day = MotionColors(accent: SIMD4(0.04, 0.45, 0.82, 1), look: .day), night = MotionColors(accent: SIMD4(0.35, 0.73, 0.98, 1), look: .night)

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    // MARK: 零件

    private func show(_ controller: UIViewController) async throws {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        try await wait("App 的窗口") { scene() != nil }
        window = UIWindow(windowScene: try XCTUnwrap(scene()))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }
    private func wait(_ what: String, line: UInt = #line, until isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isTrue(), what, line: line)
    }
    private func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }
    private func cover(_ subject: MotionSubject, _ colors: MotionColors) throws -> UIImage {
        let renderer = try XCTUnwrap(subject.renderer(.tile, isSmall: true)), m = renderer.motion
        return UIImage(cgImage: try XCTUnwrap(renderer.image(width: 212, height: 176, time: m.time(ofKey: m.cover), yaw: m.yaw, pitch: m.pitch, colors: colors)), scale: 2, orientation: .up)
    }
    /// 滚动区最上面放一格
    private func makeTile(_ key: String = "bench_press", stage: MotionStage) async throws -> (MotionTileView, UIScrollView, UIViewController) {
        let subject = try XCTUnwrap(MotionSubject(key: key)), tile = MotionTileView(stage: stage), scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 400)), controller = UIViewController()
        tile.frame = CGRect(origin: CGPoint(x: 10, y: 10), size: size)
        tile.set(subject, cover: try cover(subject, day), colors: day, size: size, scale: 2, isOn: true)
        scroll.contentSize = CGSize(width: 300, height: 4000)
        scroll.addSubview(tile)
        controller.view.addSubview(scroll)
        try await show(controller)
        return (tile, scroll, controller)
    }
    /// 接下来换了新的一帧
    private func waitForNewFrame(_ tile: MotionTileView, _ what: String, line: UInt = #line) async throws {
        let old = tile.surface
        try await wait(what, line: line) { tile.surface != nil && tile.surface !== old }
    }
    /// 四角之外最蓝的那种颜色，看主要肌群用的是哪一套
    private func accent(_ surface: MotionSurface) -> SIMD3<Int> {
        surface.surface.lock(options: .readOnly, seed: nil)
        defer { surface.surface.unlock(options: .readOnly, seed: nil) }
        let bytes = surface.surface.baseAddress.assumingMemoryBound(to: UInt8.self), row = surface.surface.bytesPerRow
        var best = SIMD3(0, 0, 0)
        for y in 0..<surface.surface.height { for x in 0..<surface.surface.width {
            let p = bytes + y * row + x * 4, color = SIMD3(Int(p[2]), Int(p[1]), Int(p[0]))
            if color.z - color.x > best.z - best.x { best = color }
        } }
        return best
    }

    // MARK: 接得上

    /// 封面图和动画在封面姿势画出来的一样，开始动的那一下才不会跳
    func testAnimationStartsFromTheCover() async throws {
        for key in ["bench_press", "squat", "pull_up", "treadmill_run", "calf_raise"] {
            let subject = try XCTUnwrap(MotionSubject(key: key))
            let renderer = try XCTUnwrap(subject.renderer(.tile, isSmall: true)), beat = MotionBeat(renderer.motion, key: key), press = MotionPress()
            XCTAssertEqual(beat.time, beat.cover)
            let target = try XCTUnwrap(MotionSurface(renderer.resources.device, width: 212, height: 176))
            press.draw([.init(renderer: renderer, time: beat.time, colors: day, target: target)])
            try await wait("画好") { press.result != nil }
            XCTAssertEqual(press.result, [true])
            let image = try XCTUnwrap(cover(subject, day).cgImage), still = try XCTUnwrap(image.dataProvider?.data as Data?)
            target.surface.lock(options: .readOnly, seed: nil)
            defer { target.surface.unlock(options: .readOnly, seed: nil) }
            let moving = target.surface.baseAddress.assumingMemoryBound(to: UInt8.self)
            var worst = 0
            for y in 0..<176 { for x in 0..<212 * 4 { worst = max(worst, abs(Int(moving[y * target.surface.bytesPerRow + x]) - Int(still[y * image.bytesPerRow + x]))) } }
            XCTAssertLessThanOrEqual(worst, 2, key)
        }
    }

    /// 一轮从封面开始、回到封面，中间不倒退；停一小下再来
    func testBeatGoesAroundAndRests() throws {
        for item in ExerciseCatalog.items {
            guard let motion = MotionLibrary.motion(for: item.key) else { continue }
            var beat = MotionBeat(motion, key: item.key)
            XCTAssertTrue(0.15...1 ~= beat.wait, item.key)
            beat.advance(beat.wait, mayStart: false)
            XCTAssertFalse(beat.isMoving, "没轮到就等着")
            beat.advance(0, mayStart: true)
            XCTAssertTrue(beat.isMoving)
            var walked: Float = 0, last = beat.time, biggest: Float = 0
            while beat.isMoving {
                beat.advance(1 / 30, mayStart: true)
                var step = beat.time - last
                if step < -motion.duration / 2 { step += motion.duration }
                XCTAssertGreaterThan(step, -0.001, item.key)
                (walked, last, biggest) = (walked + step, beat.time, max(biggest, step))
            }
            XCTAssertEqual(walked, beat.length, accuracy: 0.01, item.key)
            XCTAssertLessThan(biggest, 1 / 30 + 0.002, "\(item.key) 没有突然加快")
            XCTAssertEqual(beat.time, beat.cover)
            XCTAssertTrue(0.6...1.5 ~= beat.wait, item.key)
        }
        let first = ExerciseCatalog.items.prefix(12).compactMap { item in MotionLibrary.motion(for: item.key).map { MotionBeat($0, key: item.key).wait } }
        XCTAssertGreaterThan(zip(first, first.dropFirst()).filter { abs($0 - $1) > 0.03 }.count, 7, "相邻的格子不一起动")
    }

    // MARK: 看不见就停

    func testStopsOffScreenUnderSheetsAndInBackground() async throws {
        let stage = MotionStage(), (tile, scroll, controller) = try await makeTile(stage: stage)
        XCTAssertNotNil(tile.layer.contents, "没动之前先有静图")
        try await waitForNewFrame(tile, "动起来")

        scroll.contentOffset.y = 2000
        try await wait("滑出屏幕") { tile.surface == nil }
        XCTAssertNotNil(tile.layer.contents, "换回封面图")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(tile.surface)
        scroll.contentOffset.y = 0
        try await waitForNewFrame(tile, "滑回来接着动")

        let sheet = UIViewController()
        sheet.modalPresentationStyle = .pageSheet
        controller.present(sheet, animated: false)
        try await wait("弹窗盖住") { !stage.isRunning }
        let frozen = tile.surface
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(tile.surface === frozen)
        sheet.dismiss(animated: false)
        try await wait("弹窗收起") { stage.isRunning }
        try await waitForNewFrame(tile, "接着动")

        stage.isInFront = false
        XCTAssertFalse(stage.isRunning, "App 不在前台")
        stage.isInFront = true
        XCTAssertTrue(stage.isRunning)

        tile.removeFromSuperview()
        XCTAssertFalse(stage.isRunning, "离开这一页")
        XCTAssertNil(tile.surface)
    }

    /// 搜索时下面的列表还在，但不动
    func testStopsWhenTurnedOff() async throws {
        let stage = MotionStage(), (tile, _, _) = try await makeTile(stage: stage)
        try await waitForNewFrame(tile, "动起来")
        tile.set(try XCTUnwrap(tile.subject), cover: nil, colors: day, size: size, scale: 2, isOn: false)
        XCTAssertFalse(stage.isRunning)
        XCTAssertNotNil(tile.layer.contents)
    }

    /// 快速滑动时停住，停下来接着动
    func testHoldsStillWhileScrollingFast() async throws {
        let stage = MotionStage(), (tile, scroll, _) = try await makeTile(stage: stage)
        tile.frame.size.height = 4000   // 一直在屏幕上
        try await waitForNewFrame(tile, "动起来")
        let link = Scroller(scroll, speed: 1500)
        try await Task.sleep(for: .milliseconds(200))
        let held = tile.surface
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(tile.surface === held)
        link.stop()
        try await waitForNewFrame(tile, "停下来接着动")
    }
    private final class Scroller: NSObject {
        private let scroll: UIScrollView, speed: CGFloat
        private var link: CADisplayLink?, last: CFTimeInterval?
        init(_ scroll: UIScrollView, speed: CGFloat) {
            (self.scroll, self.speed) = (scroll, speed)
            super.init()
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
        @objc private func tick(_ link: CADisplayLink) {
            scroll.contentOffset.y += speed * (link.timestamp - (last ?? link.timestamp))
            last = link.timestamp
        }
        func stop() { link?.invalidate() }
    }

    // MARK: 设置

    func testStaysStillWhenMotionIsReduced() async throws {
        let subject = try XCTUnwrap(MotionSubject(key: "squat")), figure = ExerciseFigure(subject, width: size.width, height: size.height, moves: true)
        try await show(UIHostingController(rootView: figure.environment(\._accessibilityReduceMotion, true)))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(all(MotionTileView.self, in: window).isEmpty)
        try await show(UIHostingController(rootView: figure.environment(\._accessibilityReduceMotion, false)))
        try await wait("会动的格子") { !all(MotionTileView.self, in: window).isEmpty }
    }

    /// 别处的小图不动
    func testOtherFiguresDoNotMove() async throws {
        let subject = try XCTUnwrap(MotionSubject(key: "squat"))
        try await show(UIHostingController(rootView: ExerciseFigure(subject, width: size.width, height: size.height).environment(\._accessibilityReduceMotion, false)))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(all(MotionTileView.self, in: window).isEmpty)
    }

    func testHotOrLowPowerMovesLess() async throws {
        let normal = MotionBudget(isLowPower: false, heat: .nominal), low = MotionBudget(isLowPower: true, heat: .fair), hot = MotionBudget(isLowPower: false, heat: .serious)
        XCTAssertEqual(normal.fps, 30)
        XCTAssertTrue(low.fps < normal.fps && low.limit < 8)
        XCTAssertTrue(hot.fps < low.fps && hot.limit <= low.limit)
        XCTAssertEqual(MotionBudget(isLowPower: false, heat: .critical).fps, 0)

        let stage = MotionStage(), (tile, _, _) = try await makeTile(stage: stage)
        stage.use(normal)
        try await waitForNewFrame(tile, "动起来")
        stage.use(MotionBudget(isLowPower: false, heat: .critical))
        XCTAssertFalse(stage.isRunning, "太热就全停")
        stage.use(normal)
        XCTAssertTrue(stage.isRunning)
    }

    // MARK: 颜色

    /// 动着的时候切外观，画面跟着换；停着的格子回到新颜色的封面，不留旧颜色
    func testRecolorsWhenAppearanceChanges() async throws {
        let subject = try XCTUnwrap(MotionSubject(key: "squat"))
        try await show(UIHostingController(rootView: ExerciseFigure(subject, width: size.width, height: size.height, moves: true).environment(\._accessibilityReduceMotion, false)))
        try await wait("格子") { !all(MotionTileView.self, in: window).isEmpty }
        let tile = try XCTUnwrap(all(MotionTileView.self, in: window).first)
        for (style, name) in [(UIUserInterfaceStyle.light, "日间"), (.dark, "夜间"), (.light, "换回日间")] {
            window.overrideUserInterfaceStyle = style
            let old = tile.shown?.colors
            try await wait(name) { tile.surface != nil && (name == "日间" || tile.shown?.colors != old) }
            let green = accent(try XCTUnwrap(tile.surface)).y
            XCTAssertTrue(style == .dark ? green > 150 : green < 140, "\(name)的蓝：\(green)")
        }
    }

    func testStoppedTileDropsOldColors() async throws {
        let stage = MotionStage(), (tile, _, _) = try await makeTile(stage: stage), subject = try XCTUnwrap(tile.subject)
        try await waitForNewFrame(tile, "动起来")
        stage.isInFront = false
        let dark = try cover(subject, night)
        tile.set(subject, cover: dark, colors: night, size: size, scale: 2, isOn: true)
        XCTAssertNil(tile.surface)
        XCTAssertTrue(tile.layer.contents as AnyObject === dark.cgImage)
        tile.set(subject, cover: nil, colors: day, size: size, scale: 2, isOn: true)
        XCTAssertNil(tile.layer.contents, "新颜色的还没画好，也不留旧的")
    }
}
