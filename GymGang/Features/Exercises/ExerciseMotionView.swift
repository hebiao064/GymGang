import MetalKit
import os
import SwiftUI

extension MotionResources {
    /// 第一次用到时加载，约几十毫秒，要在后台取。没加载成就为空，下次再试；设备不支持 Metal 时一直为空
    static var shared: MotionResources? {
        loaded.withLock {
            if $0 == nil { $0 = load() }
            return $0
        }
    }
    private static let loaded = OSAllocatedUnfairLock<MotionResources?>(initialState: nil)
    private static func load() -> MotionResources? {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary(),
              let url = Bundle.main.url(forResource: "body", withExtension: "mesh"), let data = try? Data(contentsOf: url) else { return nil }
        return MotionResources(device: device, library: library, mesh: data)
    }
    fileprivate static let queue = DispatchQueue(label: "motion-load", qos: .userInitiated)
}

extension MotionColors {
    init(_ environment: EnvironmentValues) {
        let c = Color.brand.resolve(in: environment)
        self.init(accent: SIMD4(c.red, c.green, c.blue, 1), look: environment.colorScheme == .dark ? .night : Sharing.isOn ? .paper : .day)
    }
}

/// 画示范需要的动作信息。从 Exercise 里拷出来，后台线程才能用
struct MotionSubject: Hashable, Sendable {
    let key: String, muscle: Muscle, focus: SubMuscle?, secondary: [Muscle]

    /// 没有示范的动作（自定义动作）返回空
    init?(_ exercise: Exercise) {
        guard !exercise.seedKey.isEmpty, MotionLibrary.hasMotion(exercise.seedKey) else { return nil }
        (key, muscle, focus, secondary) = (exercise.seedKey, exercise.muscle, exercise.subMuscle, exercise.secondary)
    }

    /// 朋友圈的卡片只带动作编号
    init?(key: String) {
        guard let item = PlanMath.catalog[key], MotionLibrary.hasMotion(key) else { return nil }
        (self.key, muscle, focus, secondary) = (key, item.muscle, item.sub, item.secondary)
    }

    func renderer(_ framing: MotionRenderer.Framing = .page, isSmall: Bool = false) -> MotionRenderer? {
        guard let resources = MotionResources.shared, let motion = MotionLibrary.motion(for: key) else { return nil }
        return MotionRenderer(motion, resources: resources, framing: framing, isSmall: isSmall) { $0.highlight(muscle, focus: focus, secondary: secondary) }
    }
    /// 宽不到 400 像素的格子用简化的身体
    static func isSmall(_ width: Int) -> Bool { width < 400 }
}

/// 大画布。第一帧真的画出来以前放打包的封面，姿势和大小都对得上，换的时候看不出来
private struct MotionScreen: View {
    let subject: MotionSubject
    let isPlaying: Bool
    var turn = ExerciseMotionView.Turn()
    var loops: Int?
    var onDrag: (CGPoint) -> Void = { _ in }, onTap: () -> Void = {}, onDoubleTap: () -> Void = {}, onEnd: () -> Void = {}
    @Environment(\.self) private var environment
    @State private var loaded: (subject: MotionSubject, renderer: MotionRenderer)?
    /// 已经画出过一帧的
    @State private var live: ObjectIdentifier?

    var body: some View {
        let colors = MotionColors(environment), isLive = loaded.map { $0.subject == subject && live == ObjectIdentifier($0.renderer) } == true
        ZStack {
            GeometryReader { space in
                if !isLive, let cover = MotionThumbs.cover(subject, size: space.size, scale: environment.displayScale, look: colors.look, framing: .page) { Image(uiImage: cover).resizable() }
            }
            if let loaded {
                MotionCanvas(renderer: loaded.renderer, colors: colors, isPlaying: isPlaying, turn: turn, onDrag: onDrag, onTap: onTap, onDoubleTap: onDoubleTap, loops: loops, onEnd: onEnd) { live = ObjectIdentifier(loaded.renderer) }
                    .opacity(isLive ? 1 : 0)
            }
        }
        // 一帧换过去，不淡入淡出：两张叠着会变淡
        .transaction { $0.animation = nil }
        .task(id: subject) {
            guard loaded?.subject != subject, let renderer = await MotionGate.shared.draw(on: MotionResources.queue, { [subject] in subject.renderer() }) else { return }
            loaded = (subject, renderer)
        }
    }
}

/// 会动的动作示范。点按暂停，左右拖动转角度，双击转回默认角度
struct ExerciseMotionView: View {
    let subject: MotionSubject
    let name: String
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// nil 表示用户没点过，按系统的「减弱动态效果」决定
    @State private var chosen: Bool?
    @State private var isVisible = false
    @State private var turn = Turn()
    @State private var isClose: Bool

    init(subject: MotionSubject, name: String) {
        (self.subject, self.name) = (subject, name)
        _isClose = State(initialValue: MotionLibrary.motion(for: subject.key)?.close != nil)
    }

    struct Turn: Equatable { var yaw: Float = 0, pitch: Float = 0 }

    private var isPlaying: Bool { chosen ?? !reduceMotion }

    var body: some View {
        ZStack {
            MotionScreen(subject: subject, isPlaying: isPlaying && isVisible && scenePhase == .active, turn: turn,
                         onDrag: { turn.yaw -= Float($0.x) * 0.6; turn.pitch += Float($0.y) * 0.3 }, onTap: { chosen = !isPlaying }, onDoubleTap: { turn = Turn() })
                // 只拍局部时身体会伸出画面，边上淡出
                .mask { if isClose { EdgeFade() } else { Rectangle() } }
            if !isPlaying {
                Image(systemName: "play.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .padding(16)
                    .background(.black.opacity(0.45), in: .circle)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "rotate.3d")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .allowsHitTesting(false)
        }
        .onScrollVisibilityChange(threshold: 0.05) { isVisible = $0 }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .task(id: subject) { isClose = MotionLibrary.motion(for: subject.key)?.close != nil }
        .accessibilityElement()
        .accessibilityLabel(tr("\(name)动作示范"))
        .accessibilityValue(isPlaying ? tr("播放中") : tr("已暂停"))
        .accessibilityHint(tr("点两下播放或暂停，上下轻扫转动角度"))
        .accessibilityAddTraits([.isImage, .isButton])
        .accessibilityAction { chosen = !isPlaying }
        .accessibilityAdjustableAction { turn.yaw += $0 == .increment ? 45 : -45 }
    }
}

/// 训练页背景里的示范：放三遍就停在封面姿势，不一直费电。换动作会重新放
struct MotionLoop: View {
    let subject: MotionSubject
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 放完三遍的是哪个动作
    @State private var ended: MotionSubject?

    var body: some View {
        MotionScreen(subject: subject, isPlaying: ended != subject && !reduceMotion && scenePhase == .active, loops: 3, onEnd: { ended = subject })
            .onChange(of: subject) { ended = nil }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct EdgeFade: View {
    private let stops: [Gradient.Stop] = [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)]
    var body: some View {
        LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing).mask { LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom) }
    }
}

private struct MotionCanvas: UIViewRepresentable {
    let renderer: MotionRenderer
    let colors: MotionColors
    let isPlaying: Bool
    /// 传值而不是 Binding：暂停时要靠它变化来触发重画
    let turn: ExerciseMotionView.Turn
    let onDrag: (CGPoint) -> Void, onTap: () -> Void, onDoubleTap: () -> Void
    /// 放几遍后停下；nil 一直放
    var loops: Int?
    var onEnd: () -> Void = {}
    /// 换了示范以后，第一帧画出来了
    var onFrame: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.resources.device)
        view.colorPixelFormat = MotionResources.color
        view.depthStencilPixelFormat = MotionResources.depth
        view.sampleCount = MotionResources.samples
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.delegate = context.coordinator
        if loops != nil { view.preferredFramesPerSecond = 30 }
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
        pan.delegate = context.coordinator
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap))
        double.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: double)
        [pan, double, tap].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        if context.coordinator.parent?.renderer !== renderer { context.coordinator.restart() }
        context.coordinator.parent = self
        // 播放时由屏幕刷新驱动，暂停时只在有变化时重画
        view.enableSetNeedsDisplay = !isPlaying
        view.isPaused = !isPlaying
        if !isPlaying { context.coordinator.stop(); view.setNeedsDisplay() }
    }

    final class Coordinator: NSObject, MTKViewDelegate, UIGestureRecognizerDelegate {
        var parent: MotionCanvas?
        private var elapsed: Double?
        private var lastFrame: CFTimeInterval?

        private var played = 0.0
        private var hasFrame = false

        func stop() { lastFrame = nil }
        func restart() { (elapsed, lastFrame, played, hasFrame) = (nil, nil, 0, false) }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            // 退到后台时系统会换着外观各画一遍，那时不能用 GPU，回来后页面会再叫它画
            guard MainActor.assumeIsolated({ MotionGate.shared.isOpen }), let parent, view.drawableSize.width > 0, view.drawableSize.height > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let commands = parent.renderer.resources.queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            let motion = parent.renderer.motion
            // 从封面姿势开始，和列表缩略图对得上
            var time = elapsed ?? Double(motion.time(ofKey: motion.cover))
            if parent.isPlaying {
                let now = CACurrentMediaTime()
                // 切回前台等长时间没画时不跳帧
                let step = min(now - (lastFrame ?? now), 0.1)
                time += step
                played += step
                lastFrame = now
                if let loops = parent.loops, played >= Double(motion.duration) * Double(loops) {
                    time = Double(motion.time(ofKey: motion.cover))
                    DispatchQueue.main.async(execute: parent.onEnd)
                }
            }
            time = motion.duration > 0 ? time.truncatingRemainder(dividingBy: Double(motion.duration)) : 0
            elapsed = time
            parent.renderer.encode(encoder, time: Float(time), yaw: motion.yaw + parent.turn.yaw, pitch: min(80, max(-10, motion.pitch + parent.turn.pitch)),
                                   aspect: Float(view.drawableSize.width / view.drawableSize.height), colors: parent.colors)
            encoder.endEncoding()
            commands.present(drawable)
            commands.addCompletedHandler { [weak self, weak view] done in
                let isDone = done.status == .completed
                DispatchQueue.main.async { self?.drew(isDone, parent, view) }
            }
            commands.commit()
        }

        private func drew(_ isDone: Bool, _ drawn: MotionCanvas, _ view: MTKView?) {
            guard drawn.renderer === parent?.renderer else { return }
            if isDone, !hasFrame {
                hasFrame = true
                drawn.onFrame()
            }
            // 停着的时候没有下一帧来补，隔一会儿自己再画
            if !isDone, !drawn.isPlaying { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak view] in view?.setNeedsDisplay() } }
        }

        @objc func tap() { parent?.onTap() }
        @objc func doubleTap() { parent?.onDoubleTap() }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            let d = g.translation(in: g.view)
            g.setTranslation(.zero, in: g.view)
            parent?.onDrag(d)
        }

        /// 竖着滑留给页面滚动
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }
        /// iOS 26 在页面任何位置右滑都能返回，在示范上滑动时优先转动人物；屏幕边缘的返回手势不受影响
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            g is UIPanGestureRecognizer && other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
        }
    }
}

/// 训练中查看动作：示范加步骤
struct ExerciseMotionSheet: View {
    let exercise: Exercise
    let subject: MotionSubject
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ExerciseMotionView(subject: subject, name: exercise.displayName).frame(height: 300).card()
                    if let guide = ExerciseGuide.guide(for: exercise.seedKey) { ExerciseStepsCard(steps: guide.steps) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .pageBackground()
            .navigationTitle(exercise.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}
