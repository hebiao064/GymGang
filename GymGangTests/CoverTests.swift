import Metal
import SwiftUI
import simd
import os
import XCTest
@testable import GymGang

/// 人偶图任何时候都不空着：打包的封面齐全、没过期，画不成的会再画
@MainActor
final class CoverTests: XCTestCase {
    private var window: UIWindow!
    private var covers: MotionCovers { get throws { try XCTUnwrap(MotionCovers.shared, "covers.pack 不在 App 里，或者读不出来") } }
    private let howTo = "改了动作或人偶的颜色，请运行 Tools/Motion/covers.sh 重新生成封面"

    override func tearDown() async throws {
        MotionGate.shared.set(true)
        window?.isHidden = true
        window = nil
    }

    // MARK: 零件

    private func show(_ view: some View) async throws {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        try await wait("App 的窗口") { scene() != nil }
        window = UIWindow(windowScene: try XCTUnwrap(scene()))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
    }
    private func wait(_ what: String, line: UInt = #line, until isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(isTrue(), what, line: line)
    }
    private func subject(_ key: String) throws -> MotionSubject { try XCTUnwrap(MotionSubject(key: key)) }
    private func colors(_ look: MotionColors.Look) -> MotionColors {
        var environment = EnvironmentValues()
        environment.colorScheme = look == .night ? .dark : .light
        return MotionColors(environment)
    }
    /// 缩到 75×58，每个颜色分量一个数
    private func small(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 75 * 58 * 4)
        let context = CGContext(data: &pixels, width: 75, height: 58, bitsPerComponent: 8, bytesPerRow: 300, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: 75, height: 58))
        return pixels
    }
    private func difference(_ a: CGImage, _ b: CGImage) -> Double {
        let (a, b) = (small(a), small(b))
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count)
    }
    /// 窗口里现在看得见的东西有多少种亮度；空白的只有一种
    private func isBlank() -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        return Set(small(image.cgImage!)).count < 12
    }

    // MARK: 封面没过期

    func testEveryExerciseHasCovers() throws {
        let covers = try covers
        XCTAssertEqual(Set(covers.covers.keys), Set(ExerciseCatalog.items.map(\.key)), howTo)
        for (made, look) in zip(covers.colors, MotionCovers.looks) {
            let now = colors(look)
            XCTAssertLessThan(simd_distance(made.accent, now.accent), 0.003, howTo)
            XCTAssertEqual([made.skin, made.shorts, made.shadow] + made.tints, [now.skin, now.shorts, now.shadow] + now.tints, howTo)
            XCTAssertEqual(made.rim, now.rim, howTo)
        }
        XCTAssertNil(covers.image("not_a_key", .day, .still, width: 60, height: 60), "自己建的动作没有封面")
    }

    /// 姿势、器械、肌肉、机位、取景都和现在的动作一样
    func testCoversAreUpToDate() throws {
        let covers = try covers
        for item in ExerciseCatalog.items {
            let cover = try XCTUnwrap(covers.covers[item.key], item.key), subject = try subject(item.key)
            for framing in MotionRenderer.Framing.allCases {
                let renderer = try XCTUnwrap(subject.renderer(framing)), view = renderer.view(yaw: renderer.motion.yaw, pitch: renderer.motion.pitch), made = cover.views[framing.rawValue]
                XCTAssertLessThan(simd_distance(view.center, made.center), 0.002, "\(item.key)：\(howTo)")
                for aspect: Float in [0.8, 1, 1.29, 2] { XCTAssertEqual(view.distance(aspect), made.distance(aspect), accuracy: 0.01, "\(item.key)：\(howTo)") }
                guard framing == .still else { continue }
                let now = renderer.fingerprint
                for i in 0..<4 { XCTAssertEqual(now[i], cover.fingerprint[i], accuracy: max(0.002, abs(now[i]) * 0.0005), "\(item.key)：\(howTo)") }
            }
        }
    }

    /// 真的画一遍比一比：换上去的时候看不出来。身体模型、着色器改了也会在这里发现
    func testCoversMatchWhatIsDrawn() throws {
        let covers = try covers
        // 动作库的格子小，缩得多，边缘差得多一点。静图的中位数现在是 0.46，都是压成 64 色差出来的；阴影淡一点点就会到 0.52
        for (framing, width, height, most, middle) in [(MotionRenderer.Framing.still, 300, 232, 2.0, 0.50), (.tile, 212, 176, 3.0, 0.8)] {
            var all: [Double] = []
            for (i, item) in ExerciseCatalog.items.enumerated() {
                let look = MotionCovers.looks[i % 2], renderer = try XCTUnwrap(try subject(item.key).renderer(framing)), m = renderer.motion
                let live = try XCTUnwrap(renderer.image(width: width, height: height, time: m.time(ofKey: m.cover), yaw: m.yaw, pitch: m.pitch, colors: colors(look)))
                let apart = difference(live, try XCTUnwrap(covers.image(item.key, look, framing, width: width, height: height)))
                XCTAssertLessThan(apart, most, "\(item.key) \(framing)：\(howTo)")
                all.append(apart)
            }
            XCTAssertLessThan(all.sorted()[all.count / 2], middle, howTo)
        }
    }

    // MARK: 不空着

    /// 一张都画不了时，第一眼就有图：静的、会动的、大画布都是
    func testPicturesShowAtOnceWithoutGPU() async throws {
        MotionGate.shared.set(false)
        let subject = try subject("squat")
        for (name, view) in [("静图", AnyView(ExerciseFigure(subject, width: 300, height: 232))), ("会动的格子", AnyView(ExerciseFigure(subject, width: 300, height: 232, moves: true).environment(\._accessibilityReduceMotion, false))),
                             ("缩略图", AnyView(ExerciseThumb(exercise: exercise("squat"), size: 300))), ("训练页背景", AnyView(MotionLoop(subject: subject).frame(width: 300, height: 300))), ("详情页", AnyView(ExerciseMotionView(subject: subject, name: "").frame(height: 300)))] {
            for style in [UIUserInterfaceStyle.dark, .light] {
                try await show(view)
                window.overrideUserInterfaceStyle = style
                XCTAssertFalse(isBlank(), name)
            }
        }
    }
    private func exercise(_ key: String) -> Exercise {
        let item = ExerciseCatalog.items.first { $0.key == key }!, exercise = Exercise(name: item.name, muscle: item.muscle, equipment: item.equipment)
        exercise.seedKey = key
        return exercise
    }

    /// 在后台时要的图，那时不画，回到前台自己补上
    func testDrawsAfterComingBack() async throws {
        MotionGate.shared.set(false)
        let subject = try subject("deadlift"), size = CGSize(width: 61, height: 47)
        func key() -> String { MotionThumbs.key(subject, size: size, scale: window.traitCollection.displayScale, colors: colors(window.traitCollection.userInterfaceStyle == .dark ? .night : .day)) }
        try await show(ExerciseFigure(subject, width: size.width, height: size.height))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(MotionThumbs.cached(key()))
        MotionGate.shared.set(true)
        try await wait("补画") { MotionThumbs.cached(key()) != nil }
    }

    // MARK: 没画成的不拿出来，后台不碰 GPU

    /// 显存不够、画到一半失败时，不能把上一个动作的旧画面当成画好的
    func testFailedDrawingIsNeverShown() async throws {
        let renderer = try XCTUnwrap(try subject("squat").renderer(.tile, isSmall: true)), m = renderer.motion, press = MotionPress(), size = CGSize(width: 318, height: 264)
        func image() -> CGImage? { renderer.image(width: Int(size.width), height: Int(size.height), time: 0, yaw: m.yaw, pitch: m.pitch, colors: colors(.day)) }
        let target = try XCTUnwrap(MotionSurface(renderer.resources.device, width: 318, height: 264))
        renderer.resources.trim()
        renderer.resources.missing = .map
        defer { renderer.resources.missing = [] }
        XCTAssertNil(image())
        press.draw([.init(renderer: renderer, time: 0, colors: colors(.day), target: target)])
        try await wait("有结果") { press.result != nil }
        XCTAssertEqual(press.result, [false])
        renderer.resources.missing = []
        XCTAssertNotNil(image(), "有显存了照样画")
    }

    /// 器械没分到显存时，不能只画个人就交出去，更不能存成封面；有了显存再画，器械要在
    func testGearIsNeverLeftOut() async throws {
        let resources = try XCTUnwrap(MotionResources.shared), gear = try subject("machine_row"), size = CGSize(width: 106, height: 88), key = "gear-\(UUID())"
        func image() async -> UIImage? { await MotionThumbs.image(gear, key: key, size: size, scale: 3, colors: colors(.day), keepsTrying: false) }
        resources.missing = .buffer
        defer { resources.missing = [] }
        XCTAssertNil(gear.renderer(.tile, isSmall: true))
        let first = await image()
        XCTAssertNil(first)
        XCTAssertNil(MotionThumbs.cached(key), "缺器械的图存进去了")
        XCTAssertNotNil(try subject("push_up").renderer(.tile, isSmall: true), "徒手动作本来就没有器械")
        resources.missing = []
        let second = await image()
        let made = try XCTUnwrap(second?.cgImage), cover = try XCTUnwrap(try covers.image("machine_row", .day, .still, width: made.width, height: made.height))
        XCTAssertLessThan(difference(made, cover), 3)
    }

    /// 停着的详情没有下一帧来补：画不成时隔一会儿自己再画，只排一次，离开屏幕就不等了
    func testPausedPictureComesBack() async throws {
        let renderer = try XCTUnwrap(try subject("squat").renderer()), resources = renderer.resources, view = MotionCanvasView()
        var frames = 0
        let canvas = MotionCanvas(renderer: renderer, colors: colors(.day), isPlaying: false, turn: .init(), onDrag: { _ in }, onTap: {}, onDoubleTap: {}, onFrame: { frames += 1 })
        resources.missing = .target
        defer { resources.missing = [] }
        try await show(Color.clear)
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        window.addSubview(view)
        view.show(canvas)
        view.layoutIfNeeded()
        try await wait("没画成，打算再画") { view.retry != nil }
        let first = view.retry
        view.show(canvas)
        view.layoutIfNeeded()
        XCTAssertEqual(view.retry, first, "重复排了")
        view.removeFromSuperview()
        XCTAssertNil(view.retry, "离开屏幕了还在等")
        window.addSubview(view)
        view.layoutIfNeeded()
        XCTAssertEqual(frames, 0)
        resources.missing = []
        try await wait("自己补上") { frames == 1 }

        // 停着的时候退到后台，回来也要补
        MotionGate.shared.set(false)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(1300))
        XCTAssertNotNil(view.retry, "在后台就一直等着")
        MotionGate.shared.set(true)
        try await wait("回来再画") { view.retry == nil }
    }

    /// 系统腾出一张画布可能要等整整一秒，在主线程上等整个 App 就卡住了。看是谁去等的，不看等了多久，机器快慢都一样
    func testMainThreadNeverWaitsForCanvas() async throws {
        let renderer = try XCTUnwrap(try subject("squat").renderer()), view = MotionCanvasView(), selector = #selector(CAMetalLayer.nextDrawable)
        let method = try XCTUnwrap(class_getInstanceMethod(CAMetalLayer.self, selector)), original = method_getImplementation(method)
        let asked = OSAllocatedUnfairLock(initialState: (main: 0, background: 0))
        let spy: @convention(block) (AnyObject) -> AnyObject? = { layer in
            let isMain = Thread.isMainThread
            asked.withLock { if isMain { $0.main += 1 } else { $0.background += 1 } }
            return unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector) -> AnyObject?).self)(layer, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(spy))
        defer { method_setImplementation(method, original) }
        try await show(Color.clear)
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        window.addSubview(view)
        view.show(MotionCanvas(renderer: renderer, colors: colors(.day), isPlaying: true, turn: .init(), onDrag: { _ in }, onTap: {}, onDoubleTap: {}, loops: 3))
        view.layoutIfNeeded()
        try await wait("动起来") { asked.withLock { $0.background } > 3 }
        view.stop()
        XCTAssertEqual(asked.withLock { $0.main }, 0)
    }

    /// 命令都写好了，交出去之前刚好退到后台：不交
    func testNothingIsSentAfterLeaving() throws {
        let renderer = try XCTUnwrap(try subject("squat").renderer(.tile, isSmall: true)), m = renderer.motion, gate = gate()
        var sent: [MTLCommandBuffer] = []
        func image(leaves: Bool) -> CGImage? {
            renderer.image(width: 318, height: 264, time: 0, yaw: m.yaw, pitch: m.pitch, colors: colors(.day)) { commands in
                sent.append(commands)
                if leaves { gate.set(false) }
                return gate.commit(commands)
            }
        }
        XCTAssertNotNil(image(leaves: false))
        XCTAssertNil(image(leaves: true))
        XCTAssertEqual(sent.map(\.status), [.completed, .notEnqueued])
        gate.set(true)
        XCTAssertNotNil(image(leaves: false), "回到前台接着画")
    }

    // MARK: 再试

    /// 数一数画了几次
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func next() -> Int { lock.withLock { value += 1; return value } }
    }
    private let queue = DispatchQueue(label: "test")
    private func gate(_ isOpen: Bool = true) -> MotionGate { MotionGate(isOpen: isOpen, pauses: [.milliseconds(10), .milliseconds(20), .milliseconds(30)]) }

    func testFailsOnceThenWorks() async {
        let counter = Counter(), result = await gate().draw(on: queue) { counter.next() == 1 ? nil : "图" }
        XCTAssertEqual(result, "图")
        XCTAssertEqual(counter.count, 2)
    }

    func testWaitsForTheForeground() async throws {
        let gate = gate(false), counter = Counter(), drawing = Task { await gate.draw(on: queue) { counter.next() } }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(counter.count, 0, "在后台一次都不碰 GPU")
        gate.set(true)
        let result = await drawing.value
        XCTAssertEqual(result, 1)
    }

    /// 一直画不成：试几次就歇着，不会没完没了；下次回到前台再试
    func testGivesUpUntilTheNextVisit() async throws {
        let gate = gate(), counter = Counter(), drawing = Task { await gate.draw(on: queue) { counter.next() < 6 ? nil : "图" } }
        try await wait("试四次") { counter.count == 4 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(counter.count, 4)
        gate.set(false)
        gate.set(true)
        let result = await drawing.value
        XCTAssertEqual(result, "图")
        XCTAssertEqual(counter.count, 6)
    }

    /// 滑走了就不画；再滑回来是新的一次，照样画得出来
    func testCancelledThenShownAgain() async throws {
        let gate = gate(false), counter = Counter(), first = Task { await gate.draw(on: queue) { counter.next() } }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        let nothing = await first.value
        XCTAssertNil(nothing)
        let again = Task { await gate.draw(on: queue) { counter.next() } }
        gate.set(true)
        let result = await again.value
        XCTAssertEqual(result, 1)
    }

    /// 导出图片不能一直等
    func testExportGivesUpSoon() async {
        let counter = Counter(), result: String? = await gate().draw(on: queue, keepsTrying: false) { _ = counter.next(); return nil }
        XCTAssertNil(result)
        XCTAssertEqual(counter.count, 2)
    }
}
