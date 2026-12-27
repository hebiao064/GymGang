import Foundation
import simd

// 生成动作示范用的人体模型：GymGang/Features/Motion/body.mesh
// 身体由一批椭球和圆锥（写在各骨头自己的坐标里）融合而成，再转成三角网格，并算好蒙皮权重和每个点属于哪块肌肉。
// 用法：Tools/Motion/bake.sh

struct Prim {
    var bones: [(Bone, Float)]
    var a: V3, b: V3, ra: Float, rb: Float        // 圆锥；椭球时 a 为中心、b 为三个半径
    var isCone: Bool
    var muscle: MuscleID
    var tilt: Quat = .one
    var frame: Bone
}

var prims: [Prim] = []
/// 椭球。x 不为 0 时自动镜像出右边
func ell(_ f: Bone, _ c: V3, _ r: V3, _ m: MuscleID = .none, tilt: Quat = .one, bones: [(Bone, Float)]? = nil) {
    add(Prim(bones: bones ?? [(f, 1)], a: c, b: r, ra: 0, rb: 0, isCone: false, muscle: m, tilt: tilt, frame: f))
}
func cone(_ f: Bone, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float, _ m: MuscleID = .none, bones: [(Bone, Float)]? = nil) {
    add(Prim(bones: bones ?? [(f, 1)], a: a, b: b, ra: ra, rb: rb, isCone: true, muscle: m, frame: f))
}
func add(_ p: Prim) {
    prims.append(p)
    let center = p.frame.rawValue < 5 && p.a.x == 0
    if center { return }
    var q = p
    q.frame = p.frame.on(.right)
    q.bones = p.bones.map { ($0.0.on(.right), $0.1) }
    q.a.x = -p.a.x
    if p.isCone { q.b.x = -p.b.x }
    let t = p.tilt
    q.tilt = Quat(ix: t.imag.x, iy: -t.imag.y, iz: -t.imag.z, r: t.real)
    prims.append(q)
}

// MARK: - 身体

// 骨盆
ell(.pelvis, V3(0, 0.045, -0.004), V3(0.146, 0.105, 0.096))
ell(.pelvis, V3(0, -0.026, 0.0), V3(0.100, 0.058, 0.080))
ell(.pelvis, V3(0.030, -0.034, 0.006), V3(0.060, 0.042, 0.070))
ell(.pelvis, V3(0.098, -0.005, 0.0), V3(0.074, 0.100, 0.086), bones: [(.pelvis, 0.5), (.hip, 0.5)])
ell(.pelvis, V3(0.070, -0.022, -0.056), V3(0.080, 0.098, 0.072), .gluteMax, bones: [(.pelvis, 0.6), (.hip, 0.4)])
ell(.pelvis, V3(0.100, 0.070, -0.030), V3(0.052, 0.062, 0.058), .gluteMed, bones: [(.pelvis, 0.8), (.hip, 0.2)])
ell(.pelvis, V3(0.030, 0.060, 0.074), V3(0.036, 0.075, 0.024), .abs)
// 腰腹
ell(.lumbar, V3(0, 0.02, 0), V3(0.130, 0.17, 0.090))
for y in [Float(-0.035), 0.030, 0.095] { ell(.lumbar, V3(0.032, y, 0.076), V3(0.034, 0.038, 0.022), .abs) }
ell(.lumbar, V3(0.086, 0.015, 0.022), V3(0.050, 0.125, 0.062), .obliques)
cone(.lumbar, V3(0.034, -0.09, -0.066), V3(0.036, 0.13, -0.074), 0.032, 0.028, .lowerBack)
// 胸廓
ell(.chest, V3(0, 0.120, -0.002), V3(0.158, 0.185, 0.108))
ell(.chest, V3(0, 0.225, -0.010), V3(0.165, 0.070, 0.084))
ell(.chest, V3(0.032, 0.034, 0.084), V3(0.034, 0.038, 0.022), .abs)
ell(.chest, V3(0.104, 0.045, 0.040), V3(0.044, 0.085, 0.052), .obliques)
let pecBones: [(Bone, Float)] = [(.chest, 0.85), (.shoulder, 0.15)]
ell(.chest, V3(0.080, 0.146, 0.056), V3(0.096, 0.068, 0.058), .midLowerChest, tilt: .z(8), bones: pecBones)
ell(.chest, V3(0.088, 0.208, 0.042), V3(0.100, 0.050, 0.054), .upperChest, tilt: .z(12), bones: pecBones)
ell(.chest, V3(0.114, 0.085, -0.036), V3(0.064, 0.150, 0.068), .lats, tilt: .z(-10))
ell(.chest, V3(0.140, 0.165, -0.038), V3(0.044, 0.078, 0.054), .lats, bones: [(.chest, 0.7), (.shoulder, 0.3)])
ell(.chest, V3(0.092, 0.200, -0.070), V3(0.072, 0.064, 0.038), .upperBack, tilt: .z(18), bones: [(.chest, 0.8), (.clavicle, 0.2)])
ell(.chest, V3(0.040, 0.130, -0.084), V3(0.038, 0.095, 0.028), .upperBack)
cone(.chest, V3(0.032, -0.02, -0.074), V3(0.030, 0.06, -0.082), 0.028, 0.022, .lowerBack)
// 斜方肌、锁骨
cone(.chest, V3(0.026, 0.345, -0.026), V3(0.140, 0.268, -0.024), 0.040, 0.026, .traps, bones: [(.chest, 0.35), (.clavicle, 0.45), (.neck, 0.2)])
ell(.chest, V3(0.040, 0.255, -0.062), V3(0.056, 0.066, 0.034), .traps, bones: [(.chest, 0.6), (.clavicle, 0.4)])
ell(.chest, V3(0, 0.262, -0.060), V3(0.050, 0.085, 0.036), .traps, bones: [(.chest, 0.8), (.neck, 0.2)])
ell(.clavicle, V3(-0.012, 0.004, 0), V3(0.056, 0.048, 0.050), bones: [(.clavicle, 0.6), (.shoulder, 0.4)])
// 脖子、头
cone(.neck, V3(0, -0.04, -0.008), V3(0, 0.085, 0.004), 0.062, 0.055)
ell(.head, V3(0, 0.118, -0.008), V3(0.077, 0.092, 0.094))
ell(.head, V3(0, 0.060, 0.026), V3(0.055, 0.060, 0.060))
ell(.head, V3(0, 0.022, 0.052), V3(0.030, 0.022, 0.028))
cone(.head, V3(0, 0.100, 0.080), V3(0, 0.072, 0.092), 0.009, 0.012)
ell(.head, V3(0.075, 0.080, -0.004), V3(0.008, 0.026, 0.015))
// 三角肌
let delt: [(Bone, Float)] = [(.shoulder, 0.55), (.upperArm, 0.45)]
ell(.upperArm, V3(-0.004, -0.040, 0.028), V3(0.044, 0.086, 0.038), .frontDelt, bones: delt)
ell(.upperArm, V3(0.024, -0.044, 0.0), V3(0.038, 0.092, 0.040), .sideDelt, bones: delt)
ell(.upperArm, V3(-0.002, -0.040, -0.030), V3(0.044, 0.084, 0.036), .rearDelt, bones: delt)
// 大臂
cone(.upperArm, V3(0, -0.05, 0), V3(0, -0.28, 0), 0.042, 0.036)
ell(.upperArm, V3(-0.004, -0.172, 0.020), V3(0.038, 0.098, 0.036), .biceps)
ell(.upperArm, V3(0.012, -0.152, -0.020), V3(0.038, 0.114, 0.038), .triceps)
ell(.upperArm, V3(-0.018, -0.170, -0.018), V3(0.030, 0.100, 0.034), .triceps)
cone(.elbow, V3(-0.010, 0, -0.002), V3(0.010, 0, -0.002), 0.035, 0.035)
// 前臂
cone(.forearm, V3(0, -0.03, 0), V3(0, -0.15, 0), 0.037, 0.033)
cone(.forearm, V3(0, -0.15, 0), V3(0, -0.262, 0), 0.033, 0.025, bones: [(.wrist, 1)])
ell(.forearm, V3(0.014, -0.070, 0.010), V3(0.031, 0.105, 0.035), .forearms)
ell(.forearm, V3(-0.012, -0.088, -0.002), V3(0.031, 0.108, 0.035), .forearms, bones: [(.forearm, 0.7), (.wrist, 0.3)])
// 大腿
cone(.thigh, V3(0, -0.02, -0.002), V3(0, -0.42, 0), 0.080, 0.050, bones: [(.thigh, 1)])
ell(.thigh, V3(0.004, 0.0, 0.0), V3(0.082, 0.085, 0.084), bones: [(.hip, 0.7), (.thigh, 0.3)])
ell(.thigh, V3(0.036, -0.195, 0.018), V3(0.047, 0.185, 0.056), .quads)
ell(.thigh, V3(0.004, -0.185, 0.042), V3(0.042, 0.185, 0.046), .quads)
ell(.thigh, V3(-0.026, -0.300, 0.022), V3(0.036, 0.098, 0.042), .quads)
ell(.thigh, V3(-0.040, -0.120, 0.004), V3(0.042, 0.145, 0.058), .adductors)
ell(.thigh, V3(0.024, -0.225, -0.038), V3(0.040, 0.185, 0.046), .hamstrings)
ell(.thigh, V3(-0.018, -0.225, -0.040), V3(0.038, 0.185, 0.044), .hamstrings)
// 膝盖、小腿
ell(.knee, V3(0, 0, 0.0), V3(0.049, 0.070, 0.050))
ell(.knee, V3(0, 0.004, 0.026), V3(0.032, 0.040, 0.030))
cone(.shin, V3(0, -0.03, 0.002), V3(0, -0.41, 0), 0.047, 0.032)
ell(.shin, V3(-0.020, -0.120, -0.024), V3(0.037, 0.118, 0.042), .gastrocnemius)
ell(.shin, V3(0.022, -0.110, -0.022), V3(0.035, 0.112, 0.040), .gastrocnemius)
ell(.shin, V3(0, -0.245, -0.014), V3(0.038, 0.105, 0.032), .soleus)
ell(.shin, V3(0.008, -0.140, 0.016), V3(0.034, 0.140, 0.030))
cone(.foot, V3(0, 0.03, -0.012), V3(0, -0.032, -0.026), 0.033, 0.036)
// 脚
ell(.foot, V3(0, -0.042, -0.038), V3(0.035, 0.033, 0.040))
cone(.foot, V3(0, -0.024, 0.010), V3(0.002, -0.047, 0.110), 0.035, 0.027)
ell(.foot, V3(0.004, -0.049, 0.060), V3(0.038, 0.025, 0.080))
ell(.foot, V3(0.004, -0.051, 0.122), V3(0.043, 0.023, 0.045), bones: [(.foot, 0.5), (.toes, 0.5)])
ell(.toes, V3(0.002, 0.008, 0.034), V3(0.040, 0.020, 0.038))

let bodyCount = prims.count

// MARK: - 手（单独建模，握拳和张开各一份）

func hand(_ open: Bool) -> [Prim] {
    let start = prims.count
    ell(.hand, V3(0.004, -0.050, 0.0), V3(0.017, 0.048, 0.040))
    cone(.hand, V3(0, 0.03, 0), V3(0.002, -0.03, 0), 0.0235, 0.022)
    let zs: [Float] = [-0.030, -0.011, 0.009, 0.029], len: [Float] = [0.052, 0.068, 0.075, 0.068]
    for i in 0..<4 {
        let z = zs[i]
        if open {
            cone(.hand, V3(0.004, -0.085, z), V3(0.001, -0.095 - len[i], z * 1.15), 0.0105, 0.0085)
        } else {
            // 绕着握杆（通过 (0,-0.075,z)）弯成拳
            let pts = [V3(0.014, -0.088, z), V3(0.0, -0.103, z), V3(-0.022, -0.098, z), V3(-0.030, -0.078, z), V3(-0.022, -0.062, z)]
            for j in 0..<4 { cone(.hand, pts[j], pts[j + 1], 0.0115, 0.0105) }
        }
    }
    if open {
        cone(.hand, V3(0.0, -0.030, 0.030), V3(-0.006, -0.070, 0.062), 0.0135, 0.011)
        cone(.hand, V3(-0.006, -0.070, 0.062), V3(-0.008, -0.100, 0.070), 0.011, 0.0085)
    } else {
        cone(.hand, V3(0.0, -0.028, 0.030), V3(-0.022, -0.052, 0.046), 0.0135, 0.0115)
        cone(.hand, V3(-0.022, -0.052, 0.046), V3(-0.034, -0.080, 0.034), 0.0115, 0.010)
    }
    let made = Array(prims[start...])
    prims.removeSubrange(start...)
    return made
}

// MARK: - 距离场

let bind = Skeleton.bind

struct Baked {
    var a: V3, b: V3, ra: Float, rb: Float, isCone: Bool, inv: Quat, minR: Float
    init(_ p: Prim) {
        let f = bind[p.frame]
        isCone = p.isCone; ra = p.ra; rb = p.rb
        a = f.point(p.a)
        b = p.isCone ? f.point(p.b) : p.b
        inv = (f.q * p.tilt).inverse
        minR = p.isCone ? 0 : p.b.min()
    }
    func distance(_ x: V3) -> Float {
        if isCone {
            let ba = b - a, h = min(1, max(0, simd_dot(x - a, ba) / simd_length_squared(ba)))
            return simd_length(x - a - ba * h) - (ra + (rb - ra) * h)
        }
        let q = inv.act(x - a)
        let k0 = simd_length(q / b), k1 = simd_length(q / (b * b))
        return k0 < 1e-4 ? -minR : k0 * (k0 - 1) / k1
    }
}

func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k * 0.25
}

let muscleBlend: Float = 0.022

struct Field {
    let prims: [Prim], baked: [Baked], blend: Float
    init(_ p: [Prim], blend: Float) { prims = p; baked = p.map(Baked.init); self.blend = blend }
    func callAsFunction(_ x: V3) -> Float {
        var core: Float = 1, muscle: Float = 1
        for i in prims.indices {
            let d = baked[i].distance(x)
            if prims[i].muscle == .none { core = smin(core, d, blend) } else { muscle = smin(muscle, d, muscleBlend) }
        }
        return smin(core, muscle, 0.028)
    }
    func normal(_ x: V3) -> V3 {
        let e: Float = 0.0015
        return V3(self(x + V3(e, 0, 0)) - self(x - V3(e, 0, 0)), self(x + V3(0, e, 0)) - self(x - V3(0, e, 0)), self(x + V3(0, 0, e)) - self(x - V3(0, 0, e))).unit()
    }
}

/// 短裤：腰线以下、大腿中段以上
func shorts(_ p: V3) -> Float {
    guard abs(p.x) < 0.3, p.y < 1.2 else { return 0 }
    let thigh = bind[.thigh.on(p.x >= 0 ? .left : .right)]
    let waist = 0.088 - bind[.pelvis].q.inverse.act(p - bind[.pelvis].p).y, hem = thigh.q.inverse.act(p - thigh.p).y + 0.175
    return min(1, max(0, 0.5 + min(waist, hem) / 0.009))
}

// MARK: - 转成网格（surface nets）

struct Vertex { var p: V3, n: V3, ao: Float, shorts: Float, joints: [(Int, Float)], muscles: [(MuscleID, Float)] }

func mesh(_ field: Field, step: Float) -> (vertices: [Vertex], indices: [UInt16]) {
    var lo = V3(repeating: 9), hi = V3(repeating: -9)
    for b in field.baked {
        let r = b.isCone ? max(b.ra, b.rb) : b.b.max()
        for q in b.isCone ? [b.a, b.b] : [b.a] { lo = simd_min(lo, q - r); hi = simd_max(hi, q + r) }
    }
    lo -= step * 3; hi += step * 3
    let n = SIMD3<Int>(Int((hi.x - lo.x) / step) + 1, Int((hi.y - lo.y) / step) + 1, Int((hi.z - lo.z) / step) + 1)
    func at(_ i: Int, _ j: Int, _ k: Int) -> Int { i + n.x * (j + n.y * k) }
    var values = [Float](repeating: 0, count: n.x * n.y * n.z)
    values.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let out = buffer
        DispatchQueue.concurrentPerform(iterations: n.z) { k in
            for j in 0..<n.y { for i in 0..<n.x { out[at(i, j, k)] = field(lo + V3(Float(i), Float(j), Float(k)) * step) } }
        }
    }
    var points: [V3] = [], cellVertex = [Int32](repeating: -1, count: values.count), indices: [UInt16] = []
    for k in 0..<n.z - 1 { for j in 0..<n.y - 1 { for i in 0..<n.x - 1 {
        var sum = V3.zero, count: Float = 0
        func value(_ c: Int) -> Float { values[at(i + (c & 1), j + (c >> 1 & 1), k + (c >> 2))] }
        for c in 0..<8 { for axis in 0..<3 where c >> axis & 1 == 0 {
            let d = c | 1 << axis, u = value(c), v = value(d)
            guard (u < 0) != (v < 0) else { continue }
            var q = V3(Float(c & 1), Float(c >> 1 & 1), Float(c >> 2))
            q[axis] = u / (u - v)
            sum += q; count += 1
        } }
        guard count > 0 else { continue }
        cellVertex[at(i, j, k)] = Int32(points.count)
        points.append(lo + (V3(Float(i), Float(j), Float(k)) + sum / count) * step)
    } } }
    for k in 1..<n.z - 1 { for j in 1..<n.y - 1 { for i in 1..<n.x - 1 {
        let u = values[at(i, j, k)]
        for axis in 0..<3 {
            var e = [0, 0, 0]; e[axis] = 1
            let v = values[at(i + e[0], j + e[1], k + e[2])]
            guard (u < 0) != (v < 0) else { continue }
            var b = [0, 0, 0], c = [0, 0, 0]
            b[(axis + 1) % 3] = 1; c[(axis + 2) % 3] = 1
            let quad = [cellVertex[at(i, j, k)], cellVertex[at(i - b[0], j - b[1], k - b[2])], cellVertex[at(i - b[0] - c[0], j - b[1] - c[1], k - b[2] - c[2])], cellVertex[at(i - c[0], j - c[1], k - c[2])]].map { UInt16($0) }
            let q = u < 0 ? quad : quad.reversed()
            indices += [q[0], q[1], q[2], q[0], q[2], q[3]]
        }
    } } }
    precondition(points.count < 65536, "顶点太多：\(points.count)")

    var vertices = [Vertex?](repeating: nil, count: points.count)
    vertices.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let out = buffer
        let input = points
        DispatchQueue.concurrentPerform(iterations: input.count) { i in
            var p = input[i]
            for _ in 0..<3 { p -= field.normal(p) * field(p) }
            let normal = field.normal(p)
            var ao: Float = 0
            for (r, w) in [(Float(0.012), Float(0.5)), (0.035, 0.3), (0.08, 0.2)] { ao += w * min(1, max(0, field(p + normal * r) / r)) }
            // 蒙皮：离哪块近就跟哪根骨头走
            var weights = [Float](repeating: 0, count: Bone.allCases.count)
            var nearest: [MuscleID: Float] = [:], d1: Float = 1, d2: Float = 1
            for (prim, b) in zip(field.prims, field.baked) {
                let d = b.distance(p), w = exp(-max(d, -0.02) / 0.011)
                for (bone, share) in prim.bones { weights[bone.rawValue] += w * share }
                guard prim.muscle != .none else { continue }
                nearest[prim.muscle] = min(nearest[prim.muscle] ?? 1, d)
                if d < d1 { (d1, d2) = (d, d1) } else { d2 = min(d2, d) }
            }
            let top = weights.enumerated().sorted { $0.element > $1.element }.prefix(4)
            let total = top.reduce(0) { $0 + $1.element }
            // 肌肉归属：贴着表面的算，两块之间按远近分
            let near = nearest.sorted { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }.prefix(2)
            var muscles: [(MuscleID, Float)] = []
            if let first = near.first {
                let gap = near.count > 1 ? near.last!.value - first.value : 1
                func inside(_ d: Float) -> Float { min(1, max(0, 0.5 + (0.0105 - d) / 0.009)) }
                muscles = [(first.key, min(1, 0.5 + gap / 0.012) * inside(first.value))]
                if near.count > 1 { muscles.append((near.last!.key, max(0, 0.5 - gap / 0.012) * inside(near.last!.value))) }
            }
            // 两块肌肉交界处压暗一点，勾出分离度
            if d1 < 0.012 { ao *= 0.72 + 0.28 * min(1, (d2 - d1) / 0.007) }
            // 短裤下面不画腹肌
            muscles = muscles.map { ($0.0, $0.0 == .abs || $0.0 == .obliques ? $0.1 * (1 - shorts(p)) : $0.1) }
            out[i] = Vertex(p: p, n: normal, ao: ao, shorts: shorts(p), joints: top.map { ($0.offset, $0.element / total) }, muscles: muscles)
        }
    }
    return (vertices.map { $0! }, indices)
}

// MARK: - 写文件
// 格式：5 段（身体、左拳、右拳、左手张开、右手张开），每段 = 顶点数 u32、索引数 u32、顶点（24 字节）、索引 u16

var data = Data()
func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
func write(_ name: String, _ m: (vertices: [Vertex], indices: [UInt16])) {
    put(UInt32(m.vertices.count)); put(UInt32(m.indices.count))
    for v in m.vertices {
        for i in 0..<3 { put(Int16((v.p[i] * 16000).rounded())) }
        for i in 0..<3 { put(Int8((v.n[i] * 127).rounded())) }
        put(UInt8(v.ao * 255))
        var bytes = v.joints.map { Int(($0.1 * 255).rounded()) }
        bytes[0] += 255 - bytes.reduce(0, +)
        for i in 0..<4 { put(UInt8(i < v.joints.count ? v.joints[i].0 : 0)) }
        for i in 0..<4 { put(UInt8(clamping: i < bytes.count ? bytes[i] : 0)) }
        for i in 0..<2 { put(i < v.muscles.count ? v.muscles[i].0.rawValue : 0) }
        for i in 0..<2 { put(UInt8(i < v.muscles.count ? v.muscles[i].1 * 255 : 0)) }
        put(UInt8(v.shorts * 255)); put(UInt8(0))
    }
    for i in m.indices { put(i) }
    print("\(name)：\(m.vertices.count) 顶点，\(m.indices.count / 3) 三角形")
}
write("身体", mesh(Field(Array(prims[0..<bodyCount]), blend: 0.035), step: 0.0085))
for (name, open) in [("拳", false), ("张开的手", true)] {
    for side in Side.allCases {
        write(name, mesh(Field(hand(open).filter { $0.frame == Bone.hand.on(side) }, blend: open ? 0.010 : 0.008), step: 0.0058))
    }
}
let output = CommandLine.arguments.last!
try! data.write(to: URL(fileURLWithPath: output), options: .atomic)
print("\(output)：\(data.count / 1024) KB")
