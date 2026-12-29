import CoreGraphics
import Metal
import simd

/// 所有示范共用的 GPU 资源：着色器和人体模型
final class MotionResources: @unchecked Sendable {
    /// 一段网格在共用缓冲区里的位置
    struct Part { let vertices: MTLBuffer, indices: MTLBuffer, count: Int }

    let device: MTLDevice, queue: MTLCommandQueue
    let body: Part
    /// 画小图用的身体，三角形只有四分之一，看不出差别。第一次用到时算，约几毫秒
    var smallBody: Part {
        lock.withLock {
            if let small { return small }
            let part = MotionResources.simplified(body, cell: 0.015, device) ?? body
            small = part
            return part
        }
    }
    private var small: Part?
    private let lock = NSLock()
    /// 左右各一个
    let fists: [Part], openHands: [Part]
    let main: MTLRenderPipelineState, shadow: MTLRenderPipelineState
    let depthOn: MTLDepthStencilState, depthOff: MTLDepthStencilState
    static let samples = 4
    static let color = MTLPixelFormat.bgra8Unorm, depth = MTLPixelFormat.depth32Float

    init?(device: MTLDevice, library: MTLLibrary, mesh data: Data) {
        self.device = device
        guard let queue = device.makeCommandQueue(),
              let parts = MotionResources.parse(data, device), parts.count == 5 else { return nil }
        self.queue = queue
        (body, fists, openHands) = (parts[0], Array(parts[1...2]), Array(parts[3...4]))

        let layout = MTLVertexDescriptor()
        let formats: [(MTLVertexFormat, Int)] = [(.short3Normalized, 0), (.char3Normalized, 6), (.ucharNormalized, 9), (.uchar4, 10), (.uchar4Normalized, 14), (.uchar2, 18), (.uchar2Normalized, 20), (.ucharNormalized, 22)]
        for (i, f) in formats.enumerated() {
            layout.attributes[i].format = f.0
            layout.attributes[i].offset = f.1
            layout.attributes[i].bufferIndex = 0
        }
        layout.layouts[0].stride = MemoryLayout<MotionVertex>.stride
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.vertexDescriptor = layout
            d.colorAttachments[0].pixelFormat = Self.color
            d.depthAttachmentPixelFormat = Self.depth
            d.rasterSampleCount = Self.samples
            do { return try device.makeRenderPipelineState(descriptor: d) } catch {
                assertionFailure("动作示范的着色器建不起来：\(error)")
                return nil
            }
        }
        func depth(_ on: Bool) -> MTLDepthStencilState? {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = on ? .less : .always
            d.isDepthWriteEnabled = on
            return device.makeDepthStencilState(descriptor: d)
        }
        guard let main = pipeline("motionVertex", "motionFragment"), let shadow = pipeline("shadowVertex", "shadowFragment"), let on = depth(true), let off = depth(false) else { return nil }
        (self.main, self.shadow, depthOn, depthOff) = (main, shadow, on, off)
    }

    /// 边长 cell 米的小格里，所有点并成最靠中间的那个。点还是原来的，只换索引
    private static func simplified(_ part: Part, cell: Float, _ device: MTLDevice) -> Part? {
        let count = part.vertices.length / MemoryLayout<MotionVertex>.stride, size = Int(cell * 16000), side = 65536 / size + 1
        let vertices = part.vertices.contents().bindMemory(to: MotionVertex.self, capacity: count), indices = part.indices.contents().bindMemory(to: UInt16.self, capacity: part.count)
        let points = (0..<count).map { V3(Float(vertices[$0].x), Float(vertices[$0].y), Float(vertices[$0].z)) + 32768 }
        // 每个点属于第几组，每组的中心
        var numbers: [Int: Int] = [:], sums: [SIMD4<Float>] = []
        numbers.reserveCapacity(count / 2)
        let groups = points.map { p -> Int in
            let c = SIMD3<Int>(p) / size, key = (c.x * side + c.y) * side + c.z, number = numbers[key] ?? sums.count
            if number == sums.count {
                numbers[key] = number
                sums.append(.zero)
            }
            sums[number] += SIMD4(p, 1)
            return number
        }
        var nearest = [(index: UInt16, distance: Float)](repeating: (0, .infinity), count: sums.count)
        for i in 0..<count {
            let sum = sums[groups[i]], d = simd_distance_squared(points[i], V3(sum.x, sum.y, sum.z) / sum.w)
            if d < nearest[groups[i]].distance { nearest[groups[i]] = (UInt16(i), d) }
        }
        var kept: [UInt16] = []
        kept.reserveCapacity(part.count / 3)
        for i in stride(from: 0, to: part.count, by: 3) {
            let a = nearest[groups[Int(indices[i])]].index, b = nearest[groups[Int(indices[i + 1])]].index, c = nearest[groups[Int(indices[i + 2])]].index
            if a != b, b != c, a != c { kept += [a, b, c] }
        }
        return device.makeBuffer(bytes: kept, length: kept.count * 2).map { Part(vertices: part.vertices, indices: $0, count: kept.count) }
    }

    /// 文件格式见 Tools/Motion/bake.swift
    private static func parse(_ data: Data, _ device: MTLDevice) -> [Part]? {
        data.withUnsafeBytes { raw in
            var offset = 0, parts: [Part] = []
            while offset + 8 <= raw.count {
                let v = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)), n = Int(raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self))
                let vBytes = v * MemoryLayout<MotionVertex>.stride, iBytes = n * 2
                offset += 8
                guard v > 0, n > 0, offset + vBytes + iBytes <= raw.count,
                      let vb = device.makeBuffer(bytes: raw.baseAddress! + offset, length: vBytes),
                      let ib = device.makeBuffer(bytes: raw.baseAddress! + offset + vBytes, length: iBytes) else { return nil }
                parts.append(Part(vertices: vb, indices: ib, count: n))
                offset += vBytes + iBytes
            }
            return parts
        }
    }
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
    struct Uniforms {
        var viewProjection = matrix_identity_float4x4
        var light = SIMD4<Float>.zero, eye = SIMD4<Float>.zero
        var skin = SIMD4<Float>.zero, shorts = SIMD4<Float>.zero, accent = SIMD4<Float>.zero, shadow = SIMD4<Float>.zero
        var tints: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero, .zero)
        var muscles: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                      SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>,
                      SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
            = (.zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero, .zero)
    }

    let resources: MotionResources
    let motion: Motion
    private let props: MotionResources.Part?
    private var uniforms = Uniforms()
    private let bind: [simd_float4x4]
    /// 取景要包住的点，覆盖整个动作过程
    private let extent: [V3]
    /// 角度和比例没变就不用重算机位：要把上千个点过一遍
    private var lastCamera: (view: V3, matrix: simd_float4x4, eye: V3)?
    private let isSmall: Bool
    /// 生成封面时用：镜头还在 aspect 该在的地方，但画面放宽到 reach 倍，边上露出来的也画进去
    var wide: (aspect: Float, reach: Float)? { didSet { lastCamera = nil } }

    /// 取景：page 是详情页，包住整个动作；tile 是列表里会动的格子，也包住整个动作，只是 close 里说了缩略图画全身的还画全身；still 只画封面那一刻，贴得更近
    enum Framing: Int, CaseIterable { case page, tile, still }

    /// isSmall：画得小，用简化的身体；highlight 的 x 为主要肌群、y 为辅助肌群，取 0 或 1
    init(_ motion: Motion, resources: MotionResources, framing: Framing = .page, isSmall: Bool = false, highlight: (MuscleID) -> SIMD2<Float>) {
        self.motion = motion
        self.resources = resources
        self.isSmall = isSmall
        bind = Skeleton.bind.bones.map { $0.matrix.inverse }
        var mesh = MotionMesh()
        for (i, prop) in motion.props.enumerated() { mesh.add(prop, joint: UInt8(Bone.allCases.count + i)) }
        if mesh.vertices.isEmpty { props = nil } else {
            props = resources.device.makeBuffer(bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<MotionVertex>.stride).flatMap { v in
                resources.device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * 2).map { MotionResources.Part(vertices: v, indices: $0, count: mesh.indices.count) }
            }
        }
        extent = MotionRenderer.extent(motion, framing)
        withUnsafeMutableBytes(of: &uniforms.muscles) { raw in
            let m = raw.bindMemory(to: SIMD4<Float>.self)
            for id in MuscleID.allCases { let v = highlight(id); m[Int(id.rawValue)] = SIMD4(v.x, v.y, 0, 0) }
        }
        uniforms.light = SIMD4(simd_normalize(V3(-0.35, 1, 0.55)), 0)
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

    /// 由机位角度和画面比例算出相机位置，刚好装下整个动作
    private func camera(yaw: Float, pitch: Float, aspect: Float) -> (matrix: simd_float4x4, eye: V3) {
        let wanted = V3(yaw, pitch, aspect)
        if let last = lastCamera, last.view == wanted { return (last.matrix, last.eye) }
        let q = Quat.y(yaw) * .x(-pitch), view = self.view(yaw: yaw, pitch: pitch), distance = view.distance(wide?.aspect ?? aspect)
        let tanV = MotionView.spread * (wide?.reach ?? 1), tanH = tanV * aspect
        let eye = q.act(V3(view.center.x, view.center.y, distance))
        let world = Frame(q: q, p: eye).matrix.inverse
        let near: Float = 0.1, far = distance + 12
        let projection = simd_float4x4(SIMD4(1 / tanH, 0, 0, 0), SIMD4(0, 1 / tanV, 0, 0), SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0))
        lastCamera = (wanted, projection * world, eye)
        return (projection * world, eye)
    }
    /// 从这个角度看，要装下哪些点
    func view(yaw: Float, pitch: Float) -> MotionView { MotionView(facing(yaw: yaw, pitch: pitch)) }
    /// 要装下的点，转到镜头的方向
    func facing(yaw: Float, pitch: Float) -> [V3] {
        let turn = (Quat.y(yaw) * .x(-pitch)).inverse
        return extent.map { turn.act($0) }
    }

    /// 封面姿势、器械、练到的肌肉、机位，各算成一个数。封面文件里记着生成时的，对不上就是改过动作、没重新生成
    var fingerprint: SIMD4<Float> {
        func sum(_ all: [SIMD4<Float>]) -> Float { all.enumerated().reduce(0) { $0 + simd_dot($1.element, SIMD4(1, 2, 3, 4)) * Float($1.offset % 31 + 1) } / Float(max(all.count, 1)) }
        func columns(_ m: simd_float4x4) -> [SIMD4<Float>] { [m.columns.0, m.columns.1, m.columns.2, m.columns.3] }
        let time = motion.time(ofKey: motion.cover), s = Skeleton(motion.pose(at: time)), moment = motion.moment(at: time)
        let props = motion.props.flatMap { prop in columns(prop.matrix(s, at: moment)) + prop.corners.map { SIMD4($0, Float(prop.tint.rawValue)) } }
        let muscles = withUnsafeBytes(of: uniforms.muscles) { Array($0.bindMemory(to: SIMD4<Float>.self)) }
        return SIMD4(sum(s.bones.flatMap { columns($0.matrix) }), sum(props), sum(muscles), motion.yaw * 7 + motion.pitch)
    }

    func encode(_ encoder: MTLRenderCommandEncoder, time: Float, yaw: Float, pitch: Float, aspect: Float, colors: MotionColors) {
        let pose = motion.pose(at: time), s = Skeleton(pose)
        var palette = zip(s.bones, bind).map { $0.matrix * $1 }
        let moment = motion.moment(at: time)
        palette += motion.props.map { $0.matrix(s, at: moment) }
        let cam = camera(yaw: yaw, pitch: pitch, aspect: aspect)
        uniforms.viewProjection = cam.matrix
        uniforms.eye = SIMD4(cam.eye, colors.rim)
        // 光从镜头左上方来，转到哪边都亮
        uniforms.light = SIMD4(simd_normalize(Quat.y(yaw).act(V3(-0.30, 1, 0.42))), 0)
        (uniforms.skin, uniforms.shorts, uniforms.accent, uniforms.shadow) = (colors.skin, colors.shorts, colors.accent, colors.shadow)
        let t = colors.tints
        uniforms.tints = (t[0], t[1], t[2], t[3], t[4], t[5])
        guard let bones = resources.device.makeBuffer(bytes: palette, length: palette.count * MemoryLayout<simd_float4x4>.stride) else { return }
        encoder.setVertexBuffer(bones, offset: 0, index: 2)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        for pass in 0..<2 {
            encoder.setRenderPipelineState(pass == 0 ? resources.shadow : resources.main)
            encoder.setDepthStencilState(pass == 0 ? resources.depthOff : resources.depthOn)
            draw(isSmall ? resources.smallBody : resources.body, encoder)
            if let props { draw(props, encoder) }
            for i in 0..<2 { draw(pose.arms[i].open ? resources.openHands[i] : resources.fists[i], encoder) }
        }
    }

    private func draw(_ part: MotionResources.Part, _ encoder: MTLRenderCommandEncoder) {
        encoder.setVertexBuffer(part.vertices, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.count, indexType: .uint16, indexBuffer: part.indices, indexBufferOffset: 0)
    }
    /// 画成一张图（缩略图和预览工具用）。会等 GPU 画完，不要在主线程调用。
    func image(width: Int, height: Int, time: Float, yaw: Float, pitch: Float, colors: MotionColors) -> CGImage? {
        func texture(_ format: MTLPixelFormat, _ samples: Int, _ storage: MTLStorageMode) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = storage
            d.sampleCount = samples
            d.textureType = samples > 1 ? .type2DMultisample : .type2D
            return resources.device.makeTexture(descriptor: d)
        }
        let bytes = width * 4
        guard let color = texture(MotionResources.color, MotionResources.samples, .private), let depth = texture(MotionResources.depth, MotionResources.samples, .private),
              let resolved = texture(MotionResources.color, 1, .private), let output = resources.device.makeBuffer(length: bytes * height),
              let commands = resources.queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(encoder, time: time, yaw: yaw, pitch: pitch, aspect: Float(width) / Float(height), colors: colors)
        encoder.endEncoding()
        guard let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: resolved, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: width, height: height, depth: 1), to: output, destinationOffset: 0, destinationBytesPerRow: bytes, destinationBytesPerImage: bytes * height)
        blit.endEncoding()
        commands.commit()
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
