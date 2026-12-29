import CoreGraphics
import Metal
import simd

/// 所有示范共用的 GPU 资源：着色器、人体模型、画的过程中要用的贴图
final class MotionResources: @unchecked Sendable {
    /// 一段网格：索引从第几个开始、有几个
    typealias Part = Range<Int>
    /// 画到哪里。color、depth 只在画的过程中用，见 targets(_:_:)
    struct Target { let color: MTLTexture, depth: MTLTexture, output: MTLTexture }
    /// 一种精细度要的管线和深度图大小
    struct Quality { let main: MTLRenderPipelineState, ground: MTLRenderPipelineState, mapSize: Int, level: Int, shadowLevel: Int }

    let device: MTLDevice, queue: MTLCommandQueue
    let vertices: MTLBuffer, indices: MTLBuffer
    let body: MotionBody
    let page: Quality, small: Quality
    let shadow: MTLRenderPipelineState
    let depthOn: MTLDepthStencilState, depthTest: MTLDepthStencilState
    static let samples = 4
    static let color = MTLPixelFormat.bgra8Unorm, depth = MTLPixelFormat.depth32Float

    private let lock = NSLock()
    private var maps: [Int: MTLTexture] = [:], buffers: [SIMD2<Int>: (color: MTLTexture, depth: MTLTexture)] = [:]

    init?(device: MTLDevice, library: MTLLibrary, mesh data: Data) {
        guard let queue = device.makeCommandQueue(), var body = MotionBody(data),
              let vertices = device.makeBuffer(bytes: body.mesh.vertices, length: body.mesh.vertices.count * MemoryLayout<MotionVertex>.stride),
              let indices = device.makeBuffer(bytes: body.mesh.indices, length: body.mesh.indices.count * 2) else { return nil }
        body.mesh = MotionMesh()   // 已经交给 GPU 了
        (self.device, self.queue, self.vertices, self.indices, self.body) = (device, queue, vertices, indices, body)

        let layout = MTLVertexDescriptor()
        let formats: [(MTLVertexFormat, Int)] = [(.short3Normalized, 0), (.char3Normalized, 6), (.ucharNormalized, 9), (.uchar4, 10), (.uchar4Normalized, 14), (.uchar2, 18), (.uchar2Normalized, 20), (.ucharNormalized, 22)]
        for (i, f) in formats.enumerated() {
            layout.attributes[i].format = f.0
            layout.attributes[i].offset = f.1
            layout.attributes[i].bufferIndex = 0
        }
        layout.layouts[0].stride = MemoryLayout<MotionVertex>.stride
        func pipeline(_ vertex: String, _ fragment: String?, isSmall: Bool = false, blends: Bool = false) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor(), constants = MTLFunctionConstantValues()
            constants.setConstantValue([isSmall], type: .bool, index: 0)
            if vertex != "groundVertex" { d.vertexDescriptor = layout }
            do {
                d.vertexFunction = library.makeFunction(name: vertex)
                if let fragment {
                    d.fragmentFunction = try library.makeFunction(name: fragment, constantValues: constants)
                    d.colorAttachments[0].pixelFormat = Self.color
                    d.depthAttachmentPixelFormat = Self.depth
                    d.rasterSampleCount = Self.samples
                    d.colorAttachments[0].isBlendingEnabled = blends
                    d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                } else { d.depthAttachmentPixelFormat = .depth16Unorm }
                return try device.makeRenderPipelineState(descriptor: d)
            } catch {
                assertionFailure("动作示范的着色器建不起来：\(error)")
                return nil
            }
        }
        func depth(writes: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = .less
            d.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: d)
        }
        func quality(isSmall: Bool) -> Quality? {
            guard let main = pipeline("motionVertex", "motionFragment", isSmall: isSmall), let ground = pipeline("groundVertex", "groundFragment", isSmall: isSmall, blends: true) else { return nil }
            return Quality(main: main, ground: ground, mapSize: isSmall ? 384 : 1024, level: isSmall ? 1 : 0, shadowLevel: isSmall ? 2 : 1)
        }
        guard let page = quality(isSmall: false), let small = quality(isSmall: true), let shadow = pipeline("shadowVertex", nil), let on = depth(writes: true), let test = depth(writes: false) else { return nil }
        (self.page, self.small, self.shadow, depthOn, depthTest) = (page, small, shadow, on, test)
    }

    /// 测试用：当成显存不够，这几种建不出来
    struct Scarce: OptionSet { let rawValue: UInt8; static let map = Scarce(rawValue: 1), target = Scarce(rawValue: 2), buffer = Scarce(rawValue: 4) }
    var missing: Scarce = []

    func buffer(_ bytes: UnsafeRawPointer, _ length: Int) -> MTLBuffer? { missing.contains(.buffer) ? nil : device.makeBuffer(bytes: bytes, length: length) }

    /// 从光那边看的深度图。一格画完才画下一格，大家轮流用同一张
    func map(_ size: Int) -> MTLTexture? {
        lock.withLock {
            if missing.contains(.map) { return nil }
            if let map = maps[size] { return map }
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth16Unorm, width: size, height: size, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            maps[size] = device.makeTexture(descriptor: d)
            return maps[size]
        }
    }

    /// 画一帧时临时用的颜色和深度，大小一样的轮流用同一份。真机上不占内存，模拟器没有这种贴图
    func target(_ output: MTLTexture) -> Target? {
        let size = SIMD2(output.width, output.height)
        func texture(_ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
            d.usage = .renderTarget
            #if targetEnvironment(simulator)
            d.storageMode = .private
            #else
            d.storageMode = device.supportsFamily(.apple2) ? .memoryless : .private
            #endif
            d.sampleCount = Self.samples
            d.textureType = .type2DMultisample
            return device.makeTexture(descriptor: d)
        }
        return lock.withLock {
            if missing.contains(.target) { return nil }
            if let b = buffers[size] { return Target(color: b.color, depth: b.depth, output: output) }
            guard let color = texture(Self.color), let depth = texture(Self.depth) else { return nil }
            if buffers.count >= 6 { buffers = [:] }
            buffers[size] = (color, depth)
            return Target(color: color, depth: depth, output: output)
        }
    }

    /// 退到后台、内存紧张时放掉，下次用到再建
    func trim() { lock.withLock { (maps, buffers) = ([:], [:]) } }
}

/// 颜色，随外观和主题色变化
struct MotionColors: Hashable {
    /// paper 是分享图，灰得更浅
    enum Look { case day, night, paper }
    let look: Look
    var skin: SIMD4<Float>, shorts: SIMD4<Float>, accent: SIMD4<Float>, shadow: SIMD4<Float>
    /// 轮廓上的一圈亮边。浅底上会变成白边，所以日间不要
    var rim: Float
    /// 顺序同 Prop.Tint
    var tints: [SIMD4<Float>]

    static func gray(_ v: Float) -> SIMD4<Float> { SIMD4(v, v, v * 1.02, 1) }
    init(accent: SIMD4<Float>, look: Look) {
        (self.accent, self.look) = (accent, look)
        rim = look == .day ? 0 : 1
        switch look {
        case .night:
            (skin, shorts, shadow) = (Self.gray(0.70), Self.gray(0.46), SIMD4(0, 0, 0, 0.35))
            tints = [0.42, 0.30, 0.80, 0.27, 0.62, 0.36].map(Self.gray)
        case .day:
            (skin, shorts, shadow) = (Self.gray(0.74), Self.gray(0.34), SIMD4(0, 0, 0, 0.13))
            tints = [0.44, 0.28, 0.62, 0.20, 0.36, 0.72].map(Self.gray)
        case .paper:
            (skin, shorts, shadow) = (Self.gray(0.86), Self.gray(0.60), SIMD4(0, 0, 0, 0.10))
            tints = [0.52, 0.34, 0.80, 0.27, 0.42, 0.74].map(Self.gray)
        }
    }
}

/// 画一个动作的某一刻。创建后同一时间只在一个线程上使用
final class MotionRenderer: @unchecked Sendable {
    /// 布局要和 Motion.metal 里的一致
    struct Uniforms {
        var viewProjection = matrix_identity_float4x4, sun = matrix_identity_float4x4
        var light = SIMD4<Float>.zero, eye = SIMD4<Float>.zero
        var skin = SIMD4<Float>.zero, shorts = SIMD4<Float>.zero, accent = SIMD4<Float>.zero, shadow = SIMD4<Float>.zero
        var more = SIMD4<Float>.zero
    }
    /// 角度和比例没变就不用重算：要把上千个点过一遍
    private struct Camera {
        var view: V3, matrix: simd_float4x4, eye: V3
        /// 离人那么远的地方，一个单位的画面高度是几米
        var height: Float
        /// 光、从光看过去的矩阵、横向和前后各几米、影子落在地上的四个角
        var light: V3, sun: simd_float4x4, width: Float, depth: Float, corners: [SIMD4<Float>]
    }

    let resources: MotionResources
    let motion: Motion
    private let props: (vertices: MTLBuffer, indices: MTLBuffer, count: Int)?
    private static let bind = Skeleton.bind.bones.map { $0.matrix.inverse }
    private let framing: Framing
    /// 取景要包住的点，覆盖整个动作过程。详情页能转着看，留着；格子和封面机位固定，算完相机就不留了
    private let extent: [V3]
    private var last: Camera?
    private let quality: MotionResources.Quality
    private let muscles: [SIMD2<Float>]
    /// 生成封面时用：镜头还在 aspect 该在的地方，但画面放宽到 reach 倍，边上露出来的也画进去
    var wide: (aspect: Float, reach: Float)? { didSet { last = nil } }

    /// 取景：page 是详情页，包住整个动作；tile 是列表里会动的格子，也包住整个动作，只是 close 里说了缩略图画全身的还画全身；still 只画封面那一刻，贴得更近
    enum Framing: Int, CaseIterable { case page, tile, still }

    /// isSmall：画得小，用简化的身体；highlight 的 x 为主要肌群、y 为辅助肌群，取 0 或 1。
    /// 有器械却没分到显存时返回空，过一会儿再建：不能当成徒手动作画出来
    init?(_ motion: Motion, resources: MotionResources, framing: Framing = .page, isSmall: Bool = false, highlight: (MuscleID) -> SIMD2<Float>) {
        self.motion = motion
        self.resources = resources
        quality = isSmall ? resources.small : resources.page
        self.framing = framing
        var mesh = MotionMesh()
        mesh.isSmall = isSmall
        for (i, prop) in motion.props.enumerated() { mesh.add(prop, joint: UInt8(Bone.allCases.count + i)) }
        if mesh.vertices.isEmpty { props = nil } else {
            guard let v = resources.buffer(mesh.vertices, mesh.vertices.count * MemoryLayout<MotionVertex>.stride), let i = resources.buffer(mesh.indices, mesh.indices.count * 2) else { return nil }
            props = (v, i, mesh.indices.count)
        }
        extent = framing == .page ? MotionRenderer.extent(motion, framing) : []
        muscles = MuscleID.allCases.sorted { $0.rawValue < $1.rawValue }.map(highlight)
    }

    private static func extent(_ motion: Motion, _ framing: Framing) -> [V3] {
        var points: [V3] = []
        // 每个关键姿势都要算上，起跳这种一闪而过的最高点才不会漏
        let times = framing == .still ? [motion.time(ofKey: motion.cover)] : (0..<14).map { motion.duration * Float($0) / 14 } + motion.keys.indices.map(motion.time(ofKey:))
        for (i, time) in times.enumerated() {
            let s = Skeleton(motion.pose(at: time))
            func around(_ p: V3, _ r: Float) { for a in 0..<3 { var d = V3.zero; d[a] = r; points += [p + d, p - d] } }
            if let close = motion.close, framing == .page || close.thumb {
                for bone in close.bones { around(s[bone].p, close.margin) }
                continue
            }
            around(s[.head].point(V3(0, 0.12, 0)), 0.11)
            for b in [Bone.pelvis, .chest] { around(s[b].p, 0.15) }
            for side in Side.allCases {
                around(s[.elbow.on(side)].p, 0.05); around(s.grip(side).p, 0.06); around(s[.knee.on(side)].p, 0.06); around(s[.clavicle.on(side)].p, 0.07)
                points += [s[.foot.on(side)].point(V3(0, -0.085, -0.075)), s[.foot.on(side)].point(V3(0, -0.085, 0.20))]
            }
            for prop in motion.props where prop.framed && (i == 0 || prop.moves) {
                let m = prop.matrix(s, at: motion.moment(at: time))
                points += prop.corners.map { let p = m * SIMD4($0, 1); return V3(p.x, p.y, p.z) }
            }
        }
        return points
    }

    /// 由机位角度和画面比例算出相机位置，刚好装下整个动作；光跟着镜头走，转到哪边都亮
    private func camera(yaw: Float, pitch: Float, aspect: Float) -> Camera {
        let wanted = V3(yaw, pitch, aspect)
        if let last, last.view == wanted { return last }
        func bounds(_ points: [V3]) -> (V3, V3) { points.reduce((V3(repeating: .infinity), V3(repeating: -.infinity))) { (simd_min($0.0, $1), simd_max($0.1, $1)) } }
        let extent = points, seen = extent.map(MotionRenderer.turn(yaw, pitch).inverse.act), (front, back) = bounds(seen)
        let framed = MotionView(seen), distance = framed.distance(wide?.aspect ?? aspect), tanV = MotionView.spread * (wide?.reach ?? 1), tanH = tanV * aspect
        let q = MotionRenderer.turn(yaw, pitch), eye = q.act(V3(framed.center.x, framed.center.y, distance))
        let view = Frame(q: q, p: eye).matrix.inverse
        let near: Float = 0.1, far = distance + 12
        let projection = simd_float4x4(SIMD4(1 / tanH, 0, 0, 0), SIMD4(0, 1 / tanV, 0, 0), SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0))

        // 光从镜头左上方来。从光那边看，把整个动作框住
        let light = simd_normalize(Quat.y(yaw).act(V3(-0.30, 1, 0.42))), sq = Quat(y: V3.forward.perp(to: light), z: light), si = sq.inverse
        var (a, b) = bounds(extent.map { si.act($0) })
        a -= 0.12; b += 0.12
        let width = max(b.x - a.x, b.y - a.y), mid = (a + b) / 2, depth = b.z - a.z + 1.2
        let scale = simd_float4x4(SIMD4(1 / width, 0, 0, 0), SIMD4(0, -1 / width, 0, 0), SIMD4(0, 0, -1 / depth, 0), SIMD4(0.5 - mid.x / width, 0.5 + mid.y / width, b.z / depth, 1))
        let corners = [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].map { k -> SIMD4<Float> in
            let p = sq.act(V3(mid.x + k.x * width / 2, mid.y + k.y * width / 2, 0))
            return SIMD4(p - light * (p.y / light.y), 1)
        }
        let camera = Camera(view: wanted, matrix: projection * view, eye: eye, height: 2 * tanV * (distance - (front.z + back.z) / 2), light: light, sun: scale * Frame(q: sq).matrix.inverse, width: width, depth: depth, corners: corners)
        last = camera
        return camera
    }
    private var points: [V3] { framing == .page ? extent : MotionRenderer.extent(motion, framing) }
    private static func turn(_ yaw: Float, _ pitch: Float) -> Quat { .y(yaw) * .x(-pitch) }
    /// 从这个角度看，要装下哪些点
    func view(yaw: Float, pitch: Float) -> MotionView { MotionView(facing(yaw: yaw, pitch: pitch)) }
    /// 要装下的点，转到镜头的方向
    func facing(yaw: Float, pitch: Float) -> [V3] { points.map(MotionRenderer.turn(yaw, pitch).inverse.act) }

    /// 封面姿势、器械、练到的肌肉、机位，各算成一个数。封面文件里记着生成时的，对不上就是改过动作、没重新生成
    var fingerprint: SIMD4<Float> {
        func sum(_ all: [SIMD4<Float>]) -> Float { all.enumerated().reduce(0) { $0 + simd_dot($1.element, SIMD4(1, 2, 3, 4)) * Float($1.offset % 31 + 1) } / Float(max(all.count, 1)) }
        func columns(_ m: simd_float4x4) -> [SIMD4<Float>] { [m.columns.0, m.columns.1, m.columns.2, m.columns.3] }
        let time = motion.time(ofKey: motion.cover), s = Skeleton(motion.pose(at: time)), moment = motion.moment(at: time)
        let props = motion.props.flatMap { prop in columns(prop.matrix(s, at: moment)) + prop.corners.map { SIMD4($0, Float(prop.tint.rawValue)) } }
        return SIMD4(sum(s.bones.flatMap { columns($0.matrix) }), sum(props), sum(muscles.map { SIMD4($0.x, $0.y, 0, 0) }), motion.yaw * 7 + motion.pitch)
    }

    /// 身体粗略当成 17 个胶囊，算贴着器械和地面的阴影用
    private static func capsules(_ s: Skeleton) -> [SIMD4<Float>] {
        var list: [SIMD4<Float>] = []
        func add(_ a: V3, _ b: V3, _ r: Float) { list += [SIMD4(a, r), SIMD4(b, 1 / max(simd_length_squared(b - a), 1e-6))] }
        let top = s[.head].point(V3(0, 0.11, 0))
        add(s[.head].point(V3(0, 0.06, 0.01)), top, 0.085)
        for side in Side.allCases {
            let x = side.sign, foot = s[.foot.on(side)]
            add(s[.pelvis].point(V3(0.055 * x, 0.02, -0.01)), s[.lumbar].point(V3(0.045 * x, 0.06, 0)), 0.095)
            add(s[.chest].point(V3(0.060 * x, 0.02, 0)), s[.chest].point(V3(0.075 * x, 0.22, -0.01)), 0.100)
            add(s[.upperArm.on(side)].p, s[.elbow.on(side)].p, 0.042)
            add(s[.elbow.on(side)].p, s[.hand.on(side)].p, 0.034)
            add(s[.hand.on(side)].p, s.grip(side).p, 0.026)
            add(s[.thigh.on(side)].p, s[.knee.on(side)].p, 0.066)
            add(s[.knee.on(side)].p, foot.p, 0.044)
            add(foot.point(V3(0, -0.052, -0.045)), foot.point(V3(0, -0.058, 0.135)), 0.030)
        }
        return list
    }

    /// 画一帧：先画光那边的深度图，再画人和器械，最后画地上的影子。显存不够、有一步没画成时返回假，这一帧不能拿去用
    func draw(_ commands: MTLCommandBuffer, to target: MotionResources.Target, time: Float, yaw: Float, pitch: Float, colors: MotionColors) -> Bool {
        guard let map = resources.map(quality.mapSize) else { return false }
        let moment = motion.moment(at: time), pose = motion.pose(at: time), s = Skeleton(pose)
        let cam = camera(yaw: yaw, pitch: pitch, aspect: Float(target.output.width) / Float(target.output.height)), effort = motion.effort(at: moment), breath = motion.breath(at: moment)

        // 骨头和器械的矩阵，只要前三行。胸口随呼吸微微张开
        var bones: [SIMD4<Float>] = []
        bones.reserveCapacity((s.bones.count + motion.props.count) * 3)
        func add(_ m: simd_float4x4) { let t = m.transpose; bones += [t.columns.0, t.columns.1, t.columns.2] }
        for (i, frame) in s.bones.enumerated() {
            var f = frame.matrix
            let bone = Bone(rawValue: i)!, full = s.fullness(bone), k = bone == .chest ? V3(1 + 0.012 * breath, 1, 1 + 0.028 * breath) : V3(repeating: full)
            (f.columns.0, f.columns.1, f.columns.2) = (f.columns.0 * k.x, f.columns.1 * k.y, f.columns.2 * k.z)
            add(f * Self.bind[i])
        }
        // 很细的绳索在小图里至少画一个多像素宽，才不会断断续续地闪
        let thinnest = cam.height / Float(target.output.height) * 0.7
        for prop in motion.props {
            var m = prop.matrix(s, at: moment)
            if case let .link(_, _, r) = prop.shape, r < thinnest { (m.columns.1, m.columns.2) = (m.columns.1 * (thinnest / r), m.columns.2 * (thinnest / r)) }
            add(m)
        }
        var uniforms = Uniforms(viewProjection: cam.matrix, sun: cam.sun, light: SIMD4(cam.light, cam.width), eye: SIMD4(cam.eye, colors.rim), skin: colors.skin, shorts: colors.shorts, accent: colors.accent, shadow: colors.shadow,
                                more: SIMD4(effort, cam.depth, 0, 0))
        let paint = colors.tints + muscles.map { SIMD4($0.x, $0.y, $0.x * effort * 0.0035, 0) }, capsules = MotionRenderer.capsules(s)

        func start(_ pass: MTLRenderPassDescriptor) -> MTLRenderCommandEncoder? {
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            set(bones, encoder)
            return encoder
        }
        func drawAll(_ encoder: MTLRenderCommandEncoder, level: Int) {
            encoder.setVertexBuffer(resources.vertices, offset: 0, index: 0)
            for part in [resources.body.body[level]] + (0..<2).map({ (pose.arms[$0].open ? resources.body.openHands : resources.body.fists)[$0][level] }) {
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.count, indexType: .uint16, indexBuffer: resources.indices, indexBufferOffset: part.lowerBound * 2)
            }
            guard let props else { return }
            encoder.setVertexBuffer(props.vertices, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: props.count, indexType: .uint16, indexBuffer: props.indices, indexBufferOffset: 0)
        }

        let depth = MTLRenderPassDescriptor()
        depth.depthAttachment.texture = map
        depth.depthAttachment.loadAction = .clear
        depth.depthAttachment.storeAction = .store
        depth.depthAttachment.clearDepth = 1
        guard let encoder = start(depth) else { return false }
        encoder.setRenderPipelineState(resources.shadow)
        encoder.setDepthStencilState(resources.depthOn)
        encoder.setDepthClipMode(.clamp)
        drawAll(encoder, level: quality.shadowLevel)
        encoder.endEncoding()

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.color
        pass.colorAttachments[0].resolveTexture = target.output
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = target.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = start(pass) else { return false }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(capsules, length: capsules.count * 16, index: 2)
        encoder.setFragmentBytes(paint, length: paint.count * 16, index: 3)
        encoder.setVertexBytes(paint, length: paint.count * 16, index: 3)
        encoder.setFragmentTexture(map, index: 0)
        encoder.setRenderPipelineState(quality.main)
        encoder.setDepthStencilState(resources.depthOn)
        drawAll(encoder, level: quality.level)
        if motion.hasGround {
            encoder.setRenderPipelineState(quality.ground)
            encoder.setDepthStencilState(resources.depthTest)
            encoder.setVertexBytes(cam.corners, length: 64, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        return true
    }

    /// 不超过 4 KB 的直接写进命令里，不用另建缓冲
    private func set(_ bones: [SIMD4<Float>], _ encoder: MTLRenderCommandEncoder) {
        let length = bones.count * 16
        if length <= 4096 { encoder.setVertexBytes(bones, length: length, index: 2) } else { encoder.setVertexBuffer(resources.device.makeBuffer(bytes: bones, length: length), offset: 0, index: 2) }
    }

    /// 画成一张图（缩略图和预览工具用）。会等 GPU 画完，不要在主线程调用。commit 把命令交给 GPU，返回假就是没交
    func image(width: Int, height: Int, time: Float, yaw: Float, pitch: Float, colors: MotionColors, commit: (MTLCommandBuffer) -> Bool = { $0.commit(); return true }) -> CGImage? {
        let bytes = width * 4, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: MotionResources.color, width: width, height: height, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        guard let resolved = resources.device.makeTexture(descriptor: d), let target = resources.target(resolved), let output = resources.device.makeBuffer(length: bytes * height),
              let commands = resources.queue.makeCommandBuffer() else { return nil }
        guard draw(commands, to: target, time: time, yaw: yaw, pitch: pitch, colors: colors), let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1), to: output, destinationOffset: 0, destinationBytesPerRow: bytes, destinationBytesPerImage: bytes * height)
        blit.endEncoding()
        guard commit(commands) else { return nil }
        commands.waitUntilCompleted()
        guard commands.status == .completed, let provider = CGDataProvider(data: Data(bytes: output.contents(), count: bytes * height) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

private extension Prop {
    /// 会动的器械，取景时每一刻都要算
    var moves: Bool { if case .world = anchor, case .still = drive { false } else { true } }
}
