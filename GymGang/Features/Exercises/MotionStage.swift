import IOSurface
import Metal
import QuartzCore
import SwiftUI

// 动作库里会动的格子。每格只是一个普通图层，贴着封面图；MotionStage 每一拍把看得见的格子一起画完，再换上新的一帧。
// 不给每格放一个 MTKView：十几个各画各的，滚动时会卡，也费电。也不预先画好一轮的小帧：一个动作就要 15 MB。

extension EnvironmentValues {
    /// 这一块的动作图能不能动。被别的内容盖住、但还留在页面里时关掉
    @Entry var figuresMove = true
}
extension View {
    /// 说话时对话框盖着下半页，也停
    func figuresMove(_ isOn: Bool = true) -> some View { modifier(FiguresMove(isOn: isOn)) }
}
/// 单独一层：说话时文字一直在变，不能带着整页重算
private struct FiguresMove: ViewModifier {
    let isOn: Bool
    func body(content: Content) -> some View { content.environment(\.figuresMove, isOn && VoiceLogger.shared.isQuiet) }
}

/// 手机热了或开了省电时，画得慢一点，同时动的少一点
struct MotionBudget: Equatable {
    var fps = 30
    /// 同时最多动几格，其余的等前面的做完再动
    var limit = Int.max

    init(isLowPower: Bool, heat: ProcessInfo.ThermalState) {
        switch heat {
        case .critical: (fps, limit) = (0, 0)
        case .serious: (fps, limit) = (15, 3)
        default: if isLowPower { (fps, limit) = (20, 4) }
        }
    }
    static var now: MotionBudget { MotionBudget(isLowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, heat: ProcessInfo.processInfo.thermalState) }
}

/// 一格的节奏：等一下，从封面姿势开始做一轮，回到封面停一小下，再来
struct MotionBeat {
    /// 封面姿势在动作里的时刻，一轮里动作走多少秒
    let cover: Float, length: Float
    private let duration: Float
    /// 跑步这类连续动作在封面姿势时正动着，起步和停下要缓一缓；别的动作在封面姿势本来就是停的
    private let ramp: Float
    private let seed: UInt64
    private var round: UInt64 = 0
    private(set) var isMoving = false
    /// 还要停几秒，停够了还没轮到就是负的
    private(set) var wait: Double = 0
    private var elapsed: Double = 0

    init(_ motion: Motion, key: String) {
        (cover, duration) = (motion.time(ofKey: motion.cover), motion.duration)
        // 一步就跑完一轮，多跑几步再停
        length = motion.smooth && duration > 0 ? duration * max(1, (4 / duration).rounded(.up)) : duration
        ramp = motion.smooth ? min(0.4, length / 4) : 0
        // 每个动作固定不同，相邻的格子就不会一起动
        seed = key.utf8.reduce(0xcbf29ce484222325) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        wait = 0.15 + spread * 0.85
    }

    /// 0...1，每一轮不一样
    private var spread: Double {
        var x = seed &+ round &* 0x9E3779B97F4A7C15
        x = (x ^ (x >> 30)) &* 0xBF58476D1CE4E5B9
        x = (x ^ (x >> 27)) &* 0x94D049BB133111EB
        return Double((x ^ (x >> 31)) >> 11) / Double(1 << 53)
    }

    /// mayStart 为假时停在封面等着
    mutating func advance(_ seconds: Double, mayStart: Bool) {
        guard isMoving else {
            wait -= seconds
            if wait <= 0, mayStart { (isMoving, elapsed) = (true, 0) }
            return
        }
        elapsed += seconds
        guard elapsed >= Double(length + ramp) else { return }
        round += 1
        (isMoving, wait) = (false, 0.6 + spread * 0.9)
    }

    /// 现在该画动作的哪一刻
    var time: Float {
        guard isMoving, duration > 0 else { return cover }
        let t = Float(elapsed), end = length + ramp
        let gone = ramp == 0 ? t : t < ramp ? t * t / (2 * ramp) : t > length ? length - (end - t) * (end - t) / (2 * ramp) : t - ramp / 2
        return (cover + gone).truncatingRemainder(dividingBy: duration)
    }
}

/// 一格画好的一帧，图层直接拿去显示，不用拷贝
final class MotionSurface: @unchecked Sendable {
    let surface: IOSurface, texture: MTLTexture
    /// 图层换下来的时刻
    fileprivate var freed: CFTimeInterval = 0

    init?(_ device: MTLDevice, width: Int, height: Int) {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: kCVPixelFormatType_32BGRA]) else { return nil }
        // 写明颜色空间，和封面图的颜色才一样
        if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() { IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, space) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: MotionResources.color, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d, iosurface: unsafeBitCast(surface, to: IOSurfaceRef.self), plane: 0) else { return nil }
        (self.surface, self.texture) = (surface, texture)
    }
}

/// 在后台把一拍要画的格子一次画完
final class MotionPress: @unchecked Sendable {
    struct Job { let renderer: MotionRenderer, time: Float, colors: MotionColors, target: MotionSurface }
    let queue = DispatchQueue(label: "motion-stage", qos: .userInitiated)
    private var buffers: [SIMD2<Int>: (color: MTLTexture, depth: MTLTexture)] = [:]
    private let lock = NSLock(), gate: MotionGate
    private var state: Bool? = true
    /// 上一拍画好了没有；还在画时为空
    private(set) var result: Bool? {
        get { lock.withLock { state } }
        set { lock.withLock { state = newValue } }
    }

    @MainActor init(gate: MotionGate? = nil) { self.gate = gate ?? .shared }

    func draw(_ jobs: [Job]) {
        result = nil
        queue.async { [self] in
            guard gate.isOpen, let resources = MotionResources.shared, let commands = resources.queue.makeCommandBuffer() else { return result = false }
            for job in jobs {
                let size = SIMD2(job.target.texture.width, job.target.texture.height)
                guard let buffer = buffers[size] ?? makeBuffer(size, resources.device) else { continue }
                buffers[size] = buffer
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = buffer.color
                pass.colorAttachments[0].resolveTexture = job.target.texture
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .multisampleResolve
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                pass.depthAttachment.texture = buffer.depth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.storeAction = .dontCare
                pass.depthAttachment.clearDepth = 1
                guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { continue }
                let motion = job.renderer.motion
                job.renderer.encode(encoder, time: job.time, yaw: motion.yaw, pitch: motion.pitch, aspect: Float(size.x) / Float(size.y), colors: job.colors)
                encoder.endEncoding()
            }
            commands.addCompletedHandler { [self] in result = $0.status == .completed }
            commands.commit()
        }
    }

    /// 大小一样的格子轮流用同一份
    private func makeBuffer(_ size: SIMD2<Int>, _ device: MTLDevice) -> (color: MTLTexture, depth: MTLTexture)? {
        func texture(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
            d.usage = .renderTarget
            #if targetEnvironment(simulator)
            d.storageMode = .private
            #else
            d.storageMode = .memoryless
            #endif
            d.sampleCount = MotionResources.samples
            d.textureType = .type2DMultisample
            return device.makeTexture(descriptor: d)
        }
        guard let color = texture(MotionResources.color), let depth = texture(MotionResources.depth) else { return nil }
        return (color, depth)
    }
}

/// 让看得见的格子动起来。滑得快、滑出屏幕、换标签、被弹窗盖住、App 不在前台时都不画
@MainActor
final class MotionStage: NSObject {
    static let shared = MotionStage()

    private let tiles = NSHashTable<MotionTileView>.weakObjects()
    private let press = MotionPress()
    /// 正在画的这一拍。turn 是画的时候格子从头来过几次
    private var pending: [(tile: MotionTileView, turn: Int, frame: MotionTileView.Frame, surface: MotionSurface)] = []
    private var spare: [MotionSurface] = []
    private let renderers = NSCache<NSString, MotionRenderer>()
    private var link: CADisplayLink?
    private var observer: CFRunLoopObserver?
    private var last: CFTimeInterval?
    /// 没画成，歇到这时再试
    private var restsUntil: CFTimeInterval = 0
    /// 每个滚动区上一拍滚到哪、是不是滑得很快
    private var scrolls: [ObjectIdentifier: (y: CGFloat, isFast: Bool)] = [:]

    private(set) var budget = MotionBudget.now
    /// App 在前台
    var isInFront = UIApplication.shared.applicationState != .background { didSet { update() } }
    var isRunning: Bool { link != nil }

    override init() {
        super.init()
        renderers.countLimit = 40
        let center = NotificationCenter.default
        for (name, isInFront) in [(UIApplication.willResignActiveNotification, false), (UIApplication.didEnterBackgroundNotification, false), (UIApplication.didBecomeActiveNotification, true)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.isInFront = isInFront } }
        }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.use(.now) } }
        }
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.spare = []
                self?.renderers.removeAllObjects()
            }
        }
    }

    func use(_ budget: MotionBudget) {
        self.budget = budget
        setRate()
        update()
    }

    fileprivate func add(_ tile: MotionTileView) {
        tiles.add(tile)
        update()
    }
    fileprivate func remove(_ tile: MotionTileView) {
        tiles.remove(tile)
        update()
    }

    // MARK: 开和停

    /// 有格子要动就开始，没有就停
    fileprivate func update() {
        let wanting = isInFront && budget.fps > 0 ? tiles.allObjects.filter(\.isOn) : []
        let runs = wanting.contains { !$0.isCovered }
        if runs, link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            self.link = link
            setRate()
            link.add(to: .main, forMode: .common)
        } else if !runs {
            link?.invalidate()
            (link, last, scrolls) = (nil, nil, [:])
            (pending, spare) = ([], [])
            if wanting.isEmpty { renderers.removeAllObjects() }   // 离开了，内存都还回去
        }
        watch(!runs && !wanting.isEmpty)
    }

    private func setRate() {
        let fps = Float(max(budget.fps, 1))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, fps), maximum: fps, preferred: fps)
    }

    /// 弹窗收起来没有通知。被盖住时借主线程忙完一轮的时候看一眼，界面不动就不会醒
    private func watch(_ isOn: Bool) {
        if isOn, observer == nil {
            observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, _ in MainActor.assumeIsolated { self?.update() } }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        } else if !isOn, let old = observer {
            CFRunLoopObserverInvalidate(old)
            observer = nil
        }
    }

    // MARK: 一拍

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp, seconds = min(max(now - (last ?? now), 0), 0.1)
        last = now
        present(now)

        let open = tiles.allObjects.filter { $0.isOn && !$0.isCovered }
        guard !open.isEmpty else { return update() }
        let scrolling = Set(Set(open.compactMap(\.scroll)).filter { isFast($0, seconds) })
        var ready: [MotionTileView] = []
        for tile in open {
            if !tile.isOnScreen { if tile.renderer != nil { tile.reset() } } else if tile.hasPicture, tile.scroll.map(scrolling.contains) != true, prepare(tile) { ready.append(tile) }
        }

        // 等得最久的先动
        var moving = ready.filter { $0.beat?.isMoving == true }.count
        for tile in budget.limit < ready.count ? ready.sorted(by: { ($0.beat?.wait ?? 0) < ($1.beat?.wait ?? 0) }) : ready {
            let wasMoving = tile.beat?.isMoving == true
            tile.beat?.advance(seconds, mayStart: moving < budget.limit)
            if !wasMoving, tile.beat?.isMoving == true { moving += 1 }
        }
        guard pending.isEmpty, press.result != nil, now >= restsUntil else { return }   // 上一拍还没画完就跳过，不排队
        var jobs: [MotionPress.Job] = []
        for tile in ready {
            guard let renderer = tile.renderer, let frame = tile.wanted, frame != tile.shown, let surface = surface(tile.pixels, now, renderer.resources.device) else { continue }
            jobs.append(.init(renderer: renderer, time: frame.time, colors: frame.colors, target: surface))
            pending.append((tile, tile.turn, frame, surface))
        }
        guard !jobs.isEmpty else { return }
        press.draw(jobs)
    }

    /// 上一拍画好的，这一拍换上去
    private func present(_ now: CFTimeInterval) {
        guard !pending.isEmpty, let isDone = press.result else { return }
        if !isDone { restsUntil = now + 1 }
        for (tile, turn, frame, surface) in pending {
            // 画的时候格子滑走了、换了动作，就不要了
            let unused = isDone && tile.turn == turn && tile.isOnScreen ? tile.show(surface, frame) : surface
            if let unused { give(unused, now) }
        }
        pending = []
    }

    private func isFast(_ scroll: UIScrollView, _ seconds: Double) -> Bool {
        let id = ObjectIdentifier(scroll), y = scroll.contentOffset.y
        guard let old = scrolls[id], seconds > 0 else {
            scrolls[id] = (y, false)
            return false
        }
        // 停下来要比慢下来更慢才算，免得一会儿动一会儿停
        let isFast = abs(y - old.y) / seconds > (old.isFast ? 150 : 600)
        scrolls[id] = (y, isFast)
        return isFast
    }

    /// 示范在后台准备，几毫秒；没好之前还是封面图
    private func prepare(_ tile: MotionTileView) -> Bool {
        guard let subject = tile.subject else { return false }
        if tile.renderer != nil { return true }
        let isSmall = tile.isSmall, key = "\(subject.hashValue)-\(isSmall)"
        if let renderer = renderers.object(forKey: key as NSString) {
            tile.start(renderer)
            return true
        }
        guard !tile.isLoading, CACurrentMediaTime() >= restsUntil else { return false }
        tile.isLoading = true
        press.queue.async { [weak self, weak tile] in
            let renderer = subject.renderer(.tile, isSmall: isSmall)
            DispatchQueue.main.async {
                if let renderer { self?.renderers.setObject(renderer, forKey: key as NSString) } else { self?.restsUntil = CACurrentMediaTime() + 1 }
                tile?.isLoading = false
                if let renderer, tile?.subject == subject { tile?.start(renderer) }
            }
        }
        return false
    }

    // MARK: 画布，换下来的接着用

    private func surface(_ size: SIMD2<Int>, _ now: CFTimeInterval, _ device: MTLDevice) -> MotionSurface? {
        // 刚换下来的，屏幕可能还在用
        if let i = spare.firstIndex(where: { $0.texture.width == size.x && $0.texture.height == size.y && now - $0.freed > 0.06 && !$0.surface.isInUse }) { return spare.remove(at: i) }
        return MotionSurface(device, width: size.x, height: size.y)
    }
    fileprivate func give(_ surface: MotionSurface, _ now: CFTimeInterval = CACurrentMediaTime()) {
        guard isRunning, spare.count < 32 else { return }
        surface.freed = now
        spare.append(surface)
    }
}

/// 一格。平时贴着封面图，动起来以后贴画好的一帧
final class MotionTileView: UIView {
    struct Frame: Equatable { var time: Float, colors: MotionColors }

    private let stage: MotionStage
    private(set) var subject: MotionSubject?
    private var cover: CGImage?
    private var colors: MotionColors?
    /// 大小，按像素
    private(set) var pixels = SIMD2(0, 0)
    fileprivate var isSmall: Bool { MotionSubject.isSmall(pixels.x) }
    fileprivate(set) var isOn = false
    fileprivate(set) var renderer: MotionRenderer?
    fileprivate var beat: MotionBeat?
    fileprivate var isLoading = false
    fileprivate private(set) var turn = 0
    /// 现在贴着的一帧；贴封面图时为空
    private(set) var surface: MotionSurface?
    private(set) var shown: Frame?
    private(set) weak var scroll: UIScrollView?
    private weak var page: UIViewController?

    init(stage: MotionStage? = nil) {
        self.stage = stage ?? .shared
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        layer.contentsGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { fatalError() }

    /// cover 是同一个取景的封面图，还没画好时为空
    func set(_ subject: MotionSubject, cover: UIImage?, colors: MotionColors, size: CGSize, scale: CGFloat, isOn: Bool) {
        let isNew = subject != self.subject, isRecolored = colors != self.colors
        (self.subject, self.cover, self.colors) = (subject, cover?.cgImage, colors)
        pixels = SIMD2(Int(size.width * scale), Int(size.height * scale))
        layer.contentsScale = scale
        // 正动着时换了颜色，下一拍就画成新的；停着的没人重画，直接回到封面
        let isLive = isOn && stage.isRunning && window != nil && !isCovered
        if isNew || isRecolored && !isLive { reset() } else if surface == nil, cover != nil || !isRecolored { layer.contents = self.cover }
        if isOn != self.isOn {
            self.isOn = isOn
            if window != nil { stage.update() }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            stage.remove(self)
            return reset()
        }
        scroll = sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
        page = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        stage.add(self)
    }

    /// 上面有弹窗。搜索框打开时系统也算弹出一页，它不挡格子
    fileprivate var isCovered: Bool {
        var top = page?.presentedViewController
        while let search = top as? UISearchController { top = search.presentedViewController }
        return top != nil
    }
    fileprivate var isOnScreen: Bool {
        guard window != nil else { return false }
        return scroll.map { $0.bounds.intersects(convert(bounds, to: $0)) } ?? true
    }
    fileprivate var hasPicture: Bool { layer.contents != nil }
    fileprivate var wanted: Frame? { colors.flatMap { colors in beat.map { Frame(time: $0.time, colors: colors) } } }

    fileprivate func start(_ renderer: MotionRenderer) {
        self.renderer = renderer
        guard let subject, let colors else { return }
        let beat = MotionBeat(renderer.motion, key: subject.key)
        self.beat = beat
        // 封面图就是封面姿势这一帧，不用再画
        if surface == nil { shown = Frame(time: beat.time, colors: colors) }
    }

    /// 换上新的一帧，还回换下来的
    fileprivate func show(_ surface: MotionSurface, _ frame: Frame) -> MotionSurface? {
        let old = self.surface
        (self.surface, shown) = (surface, frame)
        layer.contents = surface.surface
        return old
    }

    /// 回到封面图，下次从头来
    fileprivate func reset() {
        (renderer, beat, shown) = (nil, nil, nil)
        turn += 1
        if let old = surface { stage.give(old) }
        surface = nil
        layer.contents = cover
    }
}

/// 放进 SwiftUI 页面里的一格
struct MotionTile: UIViewRepresentable {
    let subject: MotionSubject, cover: UIImage?, colors: MotionColors, size: CGSize
    @Environment(\.displayScale) private var scale
    @Environment(\.figuresMove) private var figuresMove

    func makeUIView(context: Context) -> MotionTileView { MotionTileView() }
    func updateUIView(_ view: MotionTileView, context: Context) { view.set(subject, cover: cover, colors: colors, size: size, scale: scale, isOn: figuresMove) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MotionTileView, context: Context) -> CGSize? { size }
}
