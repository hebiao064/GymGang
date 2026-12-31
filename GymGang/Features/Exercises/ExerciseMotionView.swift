import Metal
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
    /// 已经加载的那份，没加载过就为空
    static var current: MotionResources? { loaded.withLock { $0 } }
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

struct MotionCanvas: UIViewRepresentable {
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

    func makeUIView(context: Context) -> MotionCanvasView { MotionCanvasView() }
    func updateUIView(_ view: MotionCanvasView, context: Context) { view.show(self) }
    static func dismantleUIView(_ view: MotionCanvasView, coordinator: ()) { view.stop() }
}

/// 一块自己管画面的图层。不用 MTKView：它给每块画布各留一份多重采样的颜色和深度，详情页那么大就要三十多 MB；这里和动作库的格子共用，真机上不占内存
final class MotionCanvasView: UIView, UIGestureRecognizerDelegate {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private var canvas: MotionCanvas?
    private var link: CADisplayLink?
    /// 现在放到动作的哪一刻，上一帧是什么时候画的，一共放了多久
    private var elapsed: Double?, lastFrame: CFTimeInterval?, played = 0.0
    /// 换了示范以后，画出来过没有
    private var hasFrame = false
    /// 停着的时候没画成，等着再画一次
    private(set) var retry: Task<Void, Never>?
    /// 画在后台：开始画要先等系统腾出一张画布，被别的页盖过、刚露出来时会等满一秒，主线程等就整个 App 卡住
    private let press = DispatchQueue(label: "motion-canvas", qos: .userInteractive)
    /// 正在画；这时又要画，等画完再画最新的样子
    private var isDrawing = false, isStale = false

    init() {
        super.init(frame: .zero)
        _ = MotionStage.shared   // 退到后台、内存紧张时由它放掉共用的贴图
        isOpaque = false
        backgroundColor = .clear
        metal.pixelFormat = MotionResources.color
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan)), double = UITapGestureRecognizer(target: self, action: #selector(doubleTap)), tap = UITapGestureRecognizer(target: self, action: #selector(tap))
        pan.delegate = self
        double.numberOfTapsRequired = 2
        tap.require(toFail: double)
        [pan, double, tap].forEach(addGestureRecognizer)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ canvas: MotionCanvas) {
        if self.canvas?.renderer !== canvas.renderer { (elapsed, lastFrame, played, hasFrame) = (nil, nil, 0, false) }
        self.canvas = canvas
        metal.device = canvas.renderer.resources.device
        if canvas.loops != nil { metal.maximumDrawableCount = 2 }   // 30 帧用两张就够
        update()
    }

    /// 播放时由屏幕刷新驱动，暂停时只在有变化时重画
    private func update() {
        if canvas?.isPlaying == true, window != nil {
            guard link == nil else { return }
            let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
            let fps: Float = canvas?.loops != nil || MotionBudget.now.fps < 30 ? 30 : 60
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: fps, preferred: fps)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            stop()
            setNeedsLayout()
        }
    }
    func stop() {
        link?.invalidate()
        (link, lastFrame) = (nil, nil)
    }
    /// 屏幕刷新会一直抓着它的目标，隔一层，画布才放得掉
    private final class Ticker: NSObject {
        weak var view: MotionCanvasView?
        init(_ view: MotionCanvasView) { self.view = view }
        @MainActor @objc func tick(_ link: CADisplayLink) { if let view { view.draw() } else { link.invalidate() } }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        contentScaleFactor = window?.screen.scale ?? contentScaleFactor
        if window == nil {
            retry?.cancel()
            retry = nil
        }
        update()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: (bounds.width * contentScaleFactor).rounded(), height: (bounds.height * contentScaleFactor).rounded())
        if metal.drawableSize != size { metal.drawableSize = size }
        if link == nil { draw() }
    }

    private func draw() {
        guard let canvas, window != nil, metal.drawableSize.width >= 1, metal.drawableSize.height >= 1 else { return }
        guard !isDrawing else { return isStale = true }
        // 退到后台时系统会换着外观各画一遍，那时不能用 GPU，回来再画
        guard MotionGate.shared.isOpen else { return again() }
        let motion = canvas.renderer.motion
        // 从封面姿势开始，和列表缩略图对得上
        var time = elapsed ?? Double(motion.time(ofKey: motion.cover))
        if canvas.isPlaying {
            let now = CACurrentMediaTime()
            // 切回前台等长时间没画时不跳帧
            let step = min(now - (lastFrame ?? now), 0.1)
            time += step
            played += step
            lastFrame = now
            if let loops = canvas.loops, played >= Double(motion.duration) * Double(loops) {
                time = Double(motion.time(ofKey: motion.cover))
                DispatchQueue.main.async(execute: canvas.onEnd)
            }
        }
        time = motion.duration > 0 ? time.truncatingRemainder(dividingBy: Double(motion.duration)) : 0
        elapsed = time
        isDrawing = true
        let done = { @Sendable [weak self] isDone in DispatchQueue.main.async { self?.drew(isDone, canvas) } }
        press.async { [metal, gate = MotionGate.shared] in
            let resources = canvas.renderer.resources
            guard let drawable = metal.nextDrawable(), let target = resources.target(drawable.texture), let commands = resources.queue.makeCommandBuffer() else { return done(false) }
            // 没画成的不往屏幕上放
            guard canvas.renderer.draw(commands, to: target, time: Float(time), yaw: motion.yaw + canvas.turn.yaw, pitch: min(80, max(-10, motion.pitch + canvas.turn.pitch)), colors: canvas.colors) else { return done(false) }
            commands.present(drawable)
            commands.addCompletedHandler { done($0.status == .completed) }
            if !gate.commit(commands) { done(false) }
        }
    }

    private func drew(_ isDone: Bool, _ drawn: MotionCanvas) {
        let wasStale = isStale
        (isDrawing, isStale) = (false, false)
        if drawn.renderer === canvas?.renderer {
            if isDone, !hasFrame {
                hasFrame = true
                drawn.onFrame()
            }
            if !isDone { again() }
        }
        // 停着的时候没有下一帧来补
        if wasStale, link == nil { draw() }
    }

    /// 停着的时候没有下一帧来补：隔一会儿、或者回到前台时再画。已经在等的不再排，离开屏幕就不等了
    private func again() {
        guard link == nil, window != nil, retry == nil else { return }
        retry = Task { [weak self] in
            await MotionGate.shared.rest(.seconds(1))
            guard !Task.isCancelled, let self else { return }
            retry = nil
            setNeedsLayout()
        }
    }

    @objc private func tap() { canvas?.onTap() }
    @objc private func doubleTap() { canvas?.onDoubleTap() }
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        canvas?.onDrag(d)
    }

    /// 竖着滑留给页面滚动
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: self)
        return abs(v.x) > abs(v.y)
    }
    /// iOS 26 在页面任何位置右滑都能返回，在示范上滑动时优先转动人物；屏幕边缘的返回手势不受影响
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        g is UIPanGestureRecognizer && other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer) && !(other.view is UIScrollView)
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
