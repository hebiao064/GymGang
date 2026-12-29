import Foundation
import simd

// 生成动作示范用的人体模型：GymGang/Features/Motion/body.mesh
// 身体由一批椭球和圆锥（写在各骨头自己的坐标里）融合而成，再转成三角网格，算好蒙皮权重和每个点属于哪块肌肉，最后减面、压缩。
// 只做左半边，右半边由 App 读取时镜像出来，文件小一半。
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
cone(.elbow, V3(-0.012, 0, -0.002), V3(0.012, 0, -0.002), 0.033, 0.033)
// 肘尖：伸直时藏在里面，弯起来才看得出骨头
ell(.elbow, V3(0, -0.004, -0.018), V3(0.016, 0.022, 0.018))
// 前臂
cone(.forearm, V3(0, -0.03, 0), V3(0, -0.15, 0), 0.037, 0.033)
cone(.forearm, V3(0, -0.15, 0), V3(0, -0.262, 0), 0.033, 0.0245, bones: [(.wrist, 1)])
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
ell(.knee, V3(0, 0.004, 0.026), V3(0.031, 0.038, 0.030))
cone(.shin, V3(0, -0.03, 0.002), V3(0, -0.41, 0), 0.047, 0.032)
ell(.shin, V3(-0.020, -0.120, -0.024), V3(0.037, 0.118, 0.042), .gastrocnemius)
ell(.shin, V3(0.022, -0.110, -0.022), V3(0.035, 0.112, 0.040), .gastrocnemius)
ell(.shin, V3(0, -0.245, -0.014), V3(0.038, 0.105, 0.032), .soleus)
ell(.shin, V3(0.008, -0.140, 0.016), V3(0.034, 0.140, 0.030))
cone(.foot, V3(0, 0.03, -0.012), V3(0, -0.032, -0.022), 0.033, 0.034)
// 内外踝
ell(.foot, V3(0.026, -0.004, -0.006), V3(0.011, 0.015, 0.014))
ell(.foot, V3(-0.026, 0.002, -0.004), V3(0.011, 0.015, 0.014))
// 脚。脚底在脚踝下 0.085，由 sole 削平
ell(.foot, V3(0, -0.050, -0.038), V3(0.034, 0.040, 0.040))
cone(.foot, V3(0, -0.024, 0.010), V3(0.002, -0.050, 0.110), 0.035, 0.027)
ell(.foot, V3(0.006, -0.058, 0.058), V3(0.037, 0.030, 0.080))
ell(.foot, V3(0.003, -0.062, 0.122), V3(0.043, 0.026, 0.045), bones: [(.foot, 0.5), (.toes, 0.5)])
ell(.toes, V3(-0.012, -0.005, 0.034), V3(0.024, 0.020, 0.040))
ell(.toes, V3(0.014, -0.006, 0.024), V3(0.026, 0.017, 0.038))

let bodyCount = prims.count

// MARK: - 手（握拳和张开各一份，连着手腕一起建模）

/// 手的坐标：+Y 往前臂，-Y 往指尖，+Z 往大拇指，手背朝 +X。握杆穿过 (0, -0.075)，和 Z 轴平行
func hand(_ open: Bool) {
    // 四根手指从食指到小指
    let zs: [Float] = [0.0295, 0.0098, -0.0096, -0.0280], thick: [Float] = [0.0099, 0.0102, 0.0098, 0.0088]
    let base: [(Bone, Float)] = [(.hand, 0.55), (.carpus, 0.45)]
    ell(.hand, V3(0.000, -0.004, 0.001), V3(0.018, 0.024, 0.026), bones: base)
    if open {
        // 掌根、指腹都落在 x = -0.022 的平面上，撑地时整只手贴地
        for i in 0..<4 { cone(.hand, V3(-0.004, -0.018, zs[i] * 0.66), V3(-0.005, -0.082, zs[i]), 0.0140, 0.0118) }
        ell(.hand, V3(-0.010, -0.034, 0.020), V3(0.013, 0.027, 0.016))
        ell(.hand, V3(-0.010, -0.034, -0.019), V3(0.012, 0.029, 0.013))
        let lengths: [[Float]] = [[0.040, 0.024, 0.017], [0.044, 0.028, 0.018], [0.041, 0.026, 0.018], [0.032, 0.019, 0.016]], spread: [Float] = [7, 2, -3, -10]
        for i in 0..<4 {
            var p = V3(-0.006, -0.084, zs[i]), r = thick[i], bend: Float = 3
            for (j, l) in lengths[i].enumerated() {
                let d = Quat.x(-spread[i]).act(Quat.z(-bend).act(.down)), q = p + d * l
                cone(.hand, p, q, r, r * 0.93)
                (p, r, bend) = (q, r * 0.93, bend + (j == 0 ? 6 : -2))
            }
        }
        cone(.hand, V3(-0.006, -0.020, 0.024), V3(-0.010, -0.050, 0.046), 0.0140, 0.0118)
        cone(.hand, V3(-0.010, -0.050, 0.046), V3(-0.012, -0.074, 0.058), 0.0112, 0.0102)
        cone(.hand, V3(-0.012, -0.074, 0.058), V3(-0.013, -0.093, 0.063), 0.0102, 0.0088)
    } else {
        // 手指绕着握杆弯成一圈，杆半径 0.014
        for i in 0..<4 {
            let z = zs[i], r = thick[i], ring = 0.0142 + r
            func at(_ deg: Float, _ out: Float = 0, _ dz: Float = 0) -> V3 { V3(cos(deg.rad) * (ring + out), -0.075 + sin(deg.rad) * (ring + out), z + dz) }
            cone(.hand, V3(0.006, -0.016, z * 0.66), at(12, 0.001), 0.0135, r * 1.16)
            let lean = -z * 0.06
            let joints = [at(12, 0.001), at(-66, 0.0035, lean), at(-124, 0.0015, lean), at(-178, 0, lean), at(-214, 0, lean)]
            for j in 0..<4 { cone(.hand, joints[j], joints[j + 1], r * (j == 0 ? 1.10 : 1 - Float(j) * 0.03), r * (1 - Float(j) * 0.03)) }
        }
        ell(.hand, V3(-0.007, -0.030, 0.019), V3(0.015, 0.027, 0.016))
        ell(.hand, V3(-0.006, -0.032, -0.019), V3(0.013, 0.027, 0.013))
        // 大拇指压在食指、中指外面
        cone(.hand, V3(-0.002, -0.022, 0.024), V3(-0.020, -0.047, 0.042), 0.0138, 0.0118)
        cone(.hand, V3(-0.020, -0.047, 0.042), V3(-0.038, -0.070, 0.033), 0.0114, 0.0106)
        cone(.hand, V3(-0.038, -0.070, 0.033), V3(-0.037, -0.090, 0.016), 0.0106, 0.0092)
    }
}
hand(false)
let fistCount = prims.count
hand(true)

// MARK: - 距离场

let bind = Skeleton.bind

struct Baked {
    var a: V3, b: V3, ra: Float, rb: Float, isCone: Bool, inv: Quat, minR: Float, reach: Float
    init(_ p: Prim) {
        let f = bind[p.frame]
        isCone = p.isCone; ra = p.ra; rb = p.rb
        a = f.point(p.a)
        b = p.isCone ? f.point(p.b) : p.b
        inv = (f.q * p.tilt).inverse
        minR = p.isCone ? 0 : p.b.min()
        reach = p.isCone ? max(ra, rb) : p.b.max()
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
    /// 不会比真实距离大，用来跳过离得远的
    func atLeast(_ x: V3) -> Float {
        if isCone { return distance(x) }
        return simd_length(x - a) - reach
    }
}

func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
    let h = max(k - abs(a - b), 0) / k
    return min(a, b) - h * h * k * 0.25
}
func smax(_ a: Float, _ b: Float, _ k: Float) -> Float { -smin(-a, -b, k) }

let muscleBlend: Float = 0.022

/// 身体，或身体加一种手。手和前臂在同一个场里融合，手腕才没有接缝
struct Field {
    let prims: [Prim], baked: [Baked], isHand: [Bool]
    init(_ hands: Range<Int>?) {
        let all = Array(GymPrims.all[0..<bodyCount]) + (hands.map { Array(GymPrims.all[$0]) } ?? [])
        prims = all
        baked = all.map(Baked.init)
        isHand = all.indices.map { $0 >= bodyCount }
    }
    func callAsFunction(_ x: V3) -> Float {
        var core: Float = 1, muscle: Float = 1, hand: Float = 1
        for i in prims.indices {
            let far = baked[i].atLeast(x)
            if far > 0.12 {
                // 离得远：只要大概的距离
                if isHand[i] { hand = min(hand, far) } else if prims[i].muscle == .none { core = min(core, far) } else { muscle = min(muscle, far) }
                continue
            }
            let d = baked[i].distance(x)
            if isHand[i] { hand = smin(hand, d, 0.0075) } else if prims[i].muscle == .none { core = smin(core, d, 0.035) } else { muscle = smin(muscle, d, muscleBlend) }
        }
        return smin(sole(smin(core, muscle, 0.028), x), hand, 0.016)
    }
    /// 脚底削平
    private func sole(_ d: Float, _ x: V3) -> Float {
        let foot = bind[.foot.on(x.x >= 0 ? .left : .right)], y = foot.q.inverse.act(x - foot.p).y
        return y < -0.03 && y > -0.2 && simd_distance(x, foot.p) < 0.3 ? smax(d, -0.0850 - y, 0.012) : d
    }
    func normal(_ x: V3) -> V3 {
        let e: Float = 0.0012
        return V3(self(x + V3(e, 0, 0)) - self(x - V3(e, 0, 0)), self(x + V3(0, e, 0)) - self(x - V3(0, e, 0)), self(x + V3(0, 0, e)) - self(x - V3(0, 0, e))).unit()
    }
}
enum GymPrims { static let all = prims }

/// 短裤：腰线以下、大腿中段以上
func shorts(_ p: V3) -> Float {
    guard abs(p.x) < 0.3, p.y < 1.2 else { return 0 }
    let thigh = bind[.thigh]
    let waist = 0.088 - bind[.pelvis].q.inverse.act(p - bind[.pelvis].p).y, hem = thigh.q.inverse.act(p - thigh.p).y + 0.175
    return min(1, max(0, 0.5 + min(waist, hem) / 0.009))
}

// MARK: - 转成网格（surface nets）

struct Vertex { var p: V3, n: V3, ao: Float, shorts: Float, joints: [(Int, Float)], muscles: [(MuscleID, Float)] }
struct Mesh { var vertices: [Vertex] = [], indices: [Int] = [] }

/// 只做 x >= 0 的一半：x = 0 正好在格子中间，中线上的点就落在 0 上。keep 是要留下的部分
func mesh(_ field: Field, step: Float, lo: V3, hi: V3, keep: (V3) -> Bool) -> Mesh {
    let half = lo.x <= 0, lo = V3(half ? -step / 2 : lo.x, lo.y, lo.z)
    let n = SIMD3<Int>(Int((hi.x - lo.x) / step) + 2, Int((hi.y - lo.y) / step) + 2, Int((hi.z - lo.z) / step) + 2)
    func at(_ i: Int, _ j: Int, _ k: Int) -> Int { i + n.x * (j + n.y * k) }
    func node(_ i: Int, _ j: Int, _ k: Int) -> V3 { lo + V3(Float(i), Float(j), Float(k)) * step }
    var values = [Float](repeating: 1, count: n.x * n.y * n.z)
    let block = 6, blocks = SIMD3((n.x + block - 1) / block, (n.y + block - 1) / block, (n.z + block - 1) / block)
    values.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let out = buffer
        DispatchQueue.concurrentPerform(iterations: blocks.z * blocks.y) { b in
            let bk = b / blocks.y * block, bj = b % blocks.y * block
            for bi in stride(from: 0, to: n.x, by: block) {
                // 整块都离表面很远就不细算
                let rough = field(node(bi, bj, bk) + V3(repeating: Float(block - 1) / 2 * step)), isFar = abs(rough) > Float(block) * step * 1.3
                for k in bk..<min(bk + block, n.z) { for j in bj..<min(bj + block, n.y) { for i in bi..<min(bi + block, n.x) { out[at(i, j, k)] = isFar ? rough : field(node(i, j, k)) } } }
            }
        }
    }
    var points: [V3] = [], cellVertex = [Int32](repeating: -1, count: values.count), indices: [Int] = []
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
        var p = lo + (V3(Float(i), Float(j), Float(k)) + sum / count) * step
        if half, i == 0 { p.x = 0 }
        points.append(p)
    } } }
    for k in 1..<n.z - 1 { for j in 1..<n.y - 1 { for i in 1..<n.x - 1 {
        let u = values[at(i, j, k)]
        for axis in 0..<3 {
            var e = [0, 0, 0]; e[axis] = 1
            let v = values[at(i + e[0], j + e[1], k + e[2])]
            guard (u < 0) != (v < 0) else { continue }
            var b = [0, 0, 0], c = [0, 0, 0]
            b[(axis + 1) % 3] = 1; c[(axis + 2) % 3] = 1
            let quad = [cellVertex[at(i, j, k)], cellVertex[at(i - b[0], j - b[1], k - b[2])], cellVertex[at(i - b[0] - c[0], j - b[1] - c[1], k - b[2] - c[2])], cellVertex[at(i - c[0], j - c[1], k - c[2])]].map { Int($0) }
            guard quad.allSatisfy({ $0 >= 0 }) else { continue }
            let q = u < 0 ? quad : quad.reversed()
            // 沿短的对角线切，弯曲处更顺
            if simd_distance_squared(points[q[0]], points[q[2]]) <= simd_distance_squared(points[q[1]], points[q[3]]) { indices += [q[0], q[1], q[2], q[0], q[2], q[3]] } else { indices += [q[1], q[2], q[3], q[1], q[3], q[0]] }
        }
    } } }
    // 去掉不要的部分
    var number = [Int](repeating: -1, count: points.count), kept: [V3] = [], triangles: [Int] = []
    for t in stride(from: 0, to: indices.count, by: 3) where indices[t..<t + 3].allSatisfy({ keep(points[$0]) }) {
        for v in indices[t..<t + 3] {
            if number[v] < 0 { number[v] = kept.count; kept.append(points[v]) }
            triangles.append(number[v])
        }
    }
    return Mesh(vertices: finish(kept, field), indices: triangles)
}

/// 每个点：推到表面上，算法线、环境光遮蔽、蒙皮权重、属于哪块肌肉
func finish(_ points: [V3], _ field: Field) -> [Vertex] {
    var vertices = [Vertex?](repeating: nil, count: points.count)
    vertices.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let out = buffer
        DispatchQueue.concurrentPerform(iterations: points.count) { i in
            var p = points[i]
            let isMiddle = p.x == 0
            for _ in 0..<3 {
                p -= field.normal(p) * field(p)
                if isMiddle { p.x = 0 }
            }
            var normal = field.normal(p)
            if isMiddle { normal = V3(0, normal.y, normal.z).unit() }
            var ao: Float = 0
            for (r, w) in [(Float(0.012), Float(0.5)), (0.035, 0.3), (0.08, 0.2)] { ao += w * min(1, max(0, field(p + normal * r) / r)) }
            // 蒙皮：离哪块近就跟哪根骨头走
            var weights = [Float](repeating: 0, count: Bone.allCases.count)
            var nearest: [MuscleID: Float] = [:], d1: Float = 1, d2: Float = 1
            for (k, (prim, b)) in zip(field.prims, field.baked).enumerated() {
                let d = b.distance(p), w = exp(-max(d, -0.02) / (field.isHand[k] ? 0.006 : 0.011))
                for (bone, share) in prim.bones { weights[bone.rawValue] += w * share }
                guard prim.muscle != .none else { continue }
                nearest[prim.muscle] = min(nearest[prim.muscle] ?? 1, d)
                if d < d1 { (d1, d2) = (d, d1) } else { d2 = min(d2, d) }
            }
            var top = weights.enumerated().sorted { ($0.element, -$0.offset) > ($1.element, -$1.offset) }.prefix(4).map { ($0.offset, $0.element) }
            // 中线上的点左右要一样重，少了一边就两边都不要
            if isMiddle { top = top.filter { b in b.0 < 5 || top.contains { $0.0 == (b.0 < 5 + Bone.perSide ? b.0 + Bone.perSide : b.0 - Bone.perSide) } } }
            let total = top.reduce(0) { $0 + $1.1 }
            top = top.filter { $0.1 / total > 0.004 }
            let sum = top.reduce(0) { $0 + $1.1 }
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
            out[i] = Vertex(p: p, n: normal, ao: ao, shorts: shorts(p), joints: top.map { ($0.0, $0.1 / sum) }, muscles: muscles)
        }
    }
    return vertices.map { $0! }
}

// MARK: - 减面

/// 对称 4×4 矩阵，记一个点离一批平面有多远
struct Quadric {
    var a = SIMD4<Double>.zero, b = SIMD4<Double>.zero, c = SIMD2<Double>.zero
    init() {}
    init(_ n: SIMD3<Double>, _ d: Double, _ w: Double) {
        a = SIMD4(n.x * n.x, n.x * n.y, n.x * n.z, n.x * d) * w
        b = SIMD4(n.y * n.y, n.y * n.z, n.y * d, n.z * n.z) * w
        c = SIMD2(n.z * d, d * d) * w
    }
    static func += (l: inout Quadric, r: Quadric) { l.a += r.a; l.b += r.b; l.c += r.c }
    func error(_ p: SIMD3<Double>) -> Double {
        let x = a.x * p.x * p.x + 2 * a.y * p.x * p.y + 2 * a.z * p.x * p.z + 2 * a.w * p.x
        let y = b.x * p.y * p.y + 2 * b.y * p.y * p.z + 2 * b.z * p.y
        return max(0, x + y + b.w * p.z * p.z + 2 * c.x * p.z + c.y)
    }
}

/// 一次并掉一条边，点只会并到另一个原有的点上，所以几档精细度能共用同一份顶点。
/// 关节附近（权重变化快）、肌肉和短裤的边线、切口处保留得多一些。返回每个目标数量对应的索引
func simplify(_ mesh: Mesh, to targets: [Int]) -> [[Int]] {
    let v = mesh.vertices, n = v.count, points = v.map { SIMD3<Double>($0.p) }
    var triangles = stride(from: 0, to: mesh.indices.count, by: 3).map { SIMD3(mesh.indices[$0], mesh.indices[$0 + 1], mesh.indices[$0 + 2]) }
    var alive = [Bool](repeating: true, count: triangles.count), around = [[Int]](repeating: [], count: n), quadrics = [Quadric](repeating: Quadric(), count: n)
    for (t, tri) in triangles.enumerated() { for k in 0..<3 { around[tri[k]].append(t) } }
    func normal(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> SIMD3<Double> { simd_cross(b - a, c - a) }
    for tri in triangles {
        let c = normal(points[tri.x], points[tri.y], points[tri.z]), area = simd_length(c)
        guard area > 1e-14 else { continue }
        let q = Quadric(c / area, -simd_dot(c / area, points[tri.x]), area)
        for k in 0..<3 { quadrics[tri[k]] += q }
    }
    /// 上什么颜色。颜色不同的两点之间有一条看得见的边线
    let label = v.map { p -> Int in (p.shorts > 0.5 ? 100 : 0) + Int(p.muscles.max { $0.1 < $1.1 }.map { $0.1 > 0.5 ? $0.0.rawValue : 0 } ?? 0) }
    var edges: [SIMD2<Int>: (count: Int, third: Int)] = [:]
    for tri in triangles { for k in 0..<3 {
        let a = tri[k], b = tri[(k + 1) % 3], key = SIMD2(min(a, b), max(a, b))
        edges[key, default: (0, 0)].count += 1
        edges[key]!.third = tri[(k + 2) % 3]
    } }
    var isBorder = [Bool](repeating: false, count: n)
    /// 沿 a→b 竖起一面墙，离开这条线就算误差
    func wall(_ a: Int, _ b: Int, _ up: SIMD3<Double>, _ weight: Double) {
        let d = points[b] - points[a], c = simd_cross(d, up), l = simd_length(c)
        guard l > 1e-12 else { return }
        let q = Quadric(c / l, -simd_dot(c / l, points[a]), simd_length_squared(d) * weight)
        quadrics[a] += q; quadrics[b] += q
    }
    for (e, info) in edges where info.count == 1 {
        isBorder[e.x] = true; isBorder[e.y] = true
        wall(e.x, e.y, simd_normalize(normal(points[e.x], points[e.y], points[info.third])), 12)
    }
    for tri in triangles where !(label[tri.x] == label[tri.y] && label[tri.y] == label[tri.z]) {
        // 单独在一边的那个点和另外两个点之间，是边线经过的地方
        let odd = label[tri.x] == label[tri.y] ? 2 : label[tri.y] == label[tri.z] ? 0 : 1, a = tri[(odd + 1) % 3], b = tri[(odd + 2) % 3]
        wall(a, b, simd_normalize(normal(points[tri.x], points[tri.y], points[tri.z]) + 1e-15), 2.2)
    }
    let weights = v.map { p -> [Float] in var w = [Float](repeating: 0, count: Bone.allCases.count); for (j, x) in p.joints { w[j] = x }; return w }
    func bendCost(_ a: Int, _ b: Int) -> Double {
        var sum: Float = 0
        for k in weights[a].indices { let d = weights[a][k] - weights[b][k]; sum += d * d }
        return Double(sum) * Double(simd_distance_squared(v[a].p, v[b].p)) * 0.0009
    }
    var version = [Int](repeating: 0, count: n), gone = [Bool](repeating: false, count: n)
    struct Item { var cost: Double, from: Int, to: Int, stamp: Int }
    var heap: [Item] = []
    func push(_ x: Item) {
        heap.append(x)
        var i = heap.count - 1
        while i > 0, heap[(i - 1) / 2].cost > heap[i].cost { heap.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
    }
    func pop() -> Item? {
        guard let first = heap.first else { return nil }
        let last = heap.removeLast()
        if !heap.isEmpty {
            heap[0] = last
            var i = 0
            while true {
                var m = i
                for c in [2 * i + 1, 2 * i + 2] where c < heap.count && heap[c].cost < heap[m].cost { m = c }
                if m == i { break }
                heap.swapAt(i, m); i = m
            }
        }
        return first
    }
    func neighbors(_ a: Int) -> Set<Int> {
        var s = Set<Int>()
        for t in around[a] where alive[t] { for k in 0..<3 where triangles[t][k] != a { s.insert(triangles[t][k]) } }
        return s
    }
    func offer(_ a: Int, _ b: Int) {
        // 切口和中线上的点只能沿着边并
        for (from, to) in [(a, b), (b, a)] where !isBorder[from] || isBorder[to] && edges[SIMD2(min(a, b), max(a, b))]?.count == 1 {
            var q = quadrics[from]; q += quadrics[to]
            let attribute = (abs(v[from].ao - v[to].ao) + (label[from] == label[to] ? 0 : 0.6))
            push(Item(cost: q.error(points[to]) + bendCost(from, to) + Double(attribute * attribute) * simd_distance_squared(points[a], points[b]) * 3e-5, from: from, to: to, stamp: version[from] + version[to]))
        }
    }
    for e in edges.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) { offer(e.x, e.y) }
    var count = triangles.count, results: [[Int]] = []
    for target in targets {
        while count > target, let item = pop() {
            let a = item.from, b = item.to
            guard !gone[a], !gone[b], item.stamp == version[a] + version[b] else { continue }
            let common = neighbors(a).intersection(neighbors(b))
            let shared = around[a].filter { alive[$0] && (triangles[$0].x == b || triangles[$0].y == b || triangles[$0].z == b) }
            guard !shared.isEmpty, common.count == shared.count else { continue }
            // 并完以后不能有三角形翻面或变成细条
            var isBad = false
            for t in around[a] where alive[t] && !shared.contains(t) {
                var tri = triangles[t]
                let before = normal(points[tri.x], points[tri.y], points[tri.z])
                for k in 0..<3 where tri[k] == a { tri[k] = b }
                let p = (points[tri.x], points[tri.y], points[tri.z]), after = normal(p.0, p.1, p.2), longest = max(simd_distance_squared(p.0, p.1), simd_distance_squared(p.1, p.2), simd_distance_squared(p.2, p.0))
                if simd_dot(before, after) < 0.35 * simd_length(before) * simd_length(after) || simd_length(after) < 0.09 * longest { isBad = true; break }
                let mean = SIMD3<Double>(v[tri.x].n + v[tri.y].n + v[tri.z].n)
                if simd_dot(after, mean) < 0.45 * simd_length(after) * simd_length(mean) { isBad = true; break }
            }
            if isBad { continue }
            for t in shared { alive[t] = false; count -= 1 }
            for t in around[a] where alive[t] {
                for k in 0..<3 where triangles[t][k] == a { triangles[t][k] = b }
                around[b].append(t)
            }
            around[a] = []; around[b].removeAll { !alive[$0] }
            quadrics[b] += quadrics[a]
            gone[a] = true
            version[b] += 1
            // 边界边跟着走
            let ring = neighbors(b)
            for c in ring where isBorder[b] && isBorder[c] {
                let sides = around[b].filter { alive[$0] && (triangles[$0].x == c || triangles[$0].y == c || triangles[$0].z == c) }.count
                edges[SIMD2(min(b, c), max(b, c))] = (sides, 0)
            }
            for c in ring { offer(b, c) }
        }
        results.append(triangles.indices.filter { alive[$0] }.flatMap { [triangles[$0].x, triangles[$0].y, triangles[$0].z] })
    }
    return results
}

/// 三角形按相邻的顺序排，显卡能多用刚算过的点；顶点按第一次用到的顺序排，也更好压缩
func reorder(_ indices: [Int], cache size: Int = 24) -> [Int] {
    let count = indices.count / 3
    var around: [Int: [Int]] = [:]
    for t in 0..<count { for k in 0..<3 { around[indices[t * 3 + k], default: []].append(t) } }
    var live = around.mapValues(\.count), stamp: [Int: Int] = [:], time = size + 1, done = [Bool](repeating: false, count: count), stack: [Int] = [], out: [Int] = [], next = 0
    var fan: Int? = indices.first
    while let f = fan {
        var ring: [Int] = []
        for t in around[f]! where !done[t] {
            for k in 0..<3 {
                let v = indices[t * 3 + k]
                out.append(v); stack.append(v); ring.append(v)
                live[v]! -= 1
                if time - (stamp[v] ?? 0) > size { stamp[v] = time; time += 1 }
            }
            done[t] = true
        }
        var best = -1
        fan = nil
        for v in ring where live[v]! > 0 {
            let age = time - stamp[v]!, score = age + 2 * live[v]! <= size ? age : 0
            if score > best { (best, fan) = (score, v) }
        }
        while fan == nil, let v = stack.popLast() { if live[v]! > 0 { fan = v } }
        while fan == nil, next < count { if !done[next] { fan = indices[next * 3] } else { next += 1 } }
    }
    return out
}

// MARK: - 写文件
// 先是 "GGM2"，后面是 LZMA 压缩的一段：3 份（左半边身体、左手握拳、左手张开），每份 = 顶点数、档数、每档索引数（u32），
// 再把 24 个字节逐列存（位置、法线是和上一个点的差，差值折成无号数），索引存和上一个的差（u16 折成无号数，先低字节后高字节）

var data = Data()
func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
func fold16(_ d: Int) -> UInt16 { let s = Int16(truncatingIfNeeded: d); return UInt16(bitPattern: (s << 1) ^ (s >> 15)) }
func fold8(_ d: Int) -> UInt8 { let s = Int8(truncatingIfNeeded: d); return UInt8(bitPattern: (s << 1) ^ (s >> 7)) }

func write(_ name: String, _ mesh: Mesh, _ targets: [Int]) {
    let levels = simplify(mesh, to: targets).map { reorder($0) }
    var number = [Int](repeating: -1, count: mesh.vertices.count), used: [Int] = []
    for v in levels[0] where number[v] < 0 { number[v] = used.count; used.append(v) }
    precondition(used.count * 2 < 65536, "顶点太多：\(used.count)")
    put(UInt32(used.count)); put(UInt32(levels.count))
    for l in levels { put(UInt32(l.count)) }
    let rows = used.map { index -> [UInt8] in
        let v = mesh.vertices[index]
        var row: [UInt8] = []
        func add<T>(_ x: T) { withUnsafeBytes(of: x) { row.append(contentsOf: $0) } }
        for i in 0..<3 { add(Int16((v.p[i] * 16000).rounded())) }
        for i in 0..<3 { add(Int8((v.n[i] * 127).rounded())) }
        add(UInt8(min(255, max(0, v.ao * 255))))
        var bytes = v.joints.map { Int(($0.1 * 255).rounded()) }
        bytes[0] += 255 - bytes.reduce(0, +)
        for i in 0..<4 { add(UInt8(i < v.joints.count ? v.joints[i].0 : 0)) }
        for i in 0..<4 { add(UInt8(clamping: i < bytes.count ? bytes[i] : 0)) }
        for i in 0..<2 { add(i < v.muscles.count ? v.muscles[i].0.rawValue : 0) }
        for i in 0..<2 { add(UInt8(i < v.muscles.count ? min(1, max(0, v.muscles[i].1)) * 255 : 0)) }
        add(UInt8(v.shorts * 255)); add(UInt8(0))
        return row
    }
    for i in 0..<3 {
        let values = rows.map { Int(Int16(bitPattern: UInt16($0[i * 2]) | UInt16($0[i * 2 + 1]) << 8)) }
        let folded = zip(values, [0] + values).map { fold16($0 - $1) }
        folded.forEach { put(UInt8($0 & 255)) }
        folded.forEach { put(UInt8($0 >> 8)) }
    }
    for i in 6..<9 { let values = rows.map { Int(Int8(bitPattern: $0[i])) }; zip(values, [0] + values).forEach { put(fold8($0 - $1)) } }
    for i in 9..<24 { rows.forEach { put($0[i]) } }
    for l in levels {
        let values = l.map { number[$0] }, folded = zip(values, [0] + values).map { fold16($0 - $1) }
        folded.forEach { put(UInt8($0 & 255)) }
        folded.forEach { put(UInt8($0 >> 8)) }
    }
    print("\(name)：\(used.count) 顶点，\(levels.map { "\($0.count / 3)" }.joined(separator: " / ")) 三角形（减面前 \(mesh.indices.count / 3)）")
}

/// 前臂的坐标里离肘多远。手和身体在手腕上方重叠 1 厘米，两边的表面一样，看不出接缝
let forearm = bind[.forearm]
func along(_ p: V3) -> Float { forearm.q.inverse.act(p - forearm.p).y }
func isArm(_ p: V3) -> Bool { let q = forearm.q.inverse.act(p - forearm.p); return q.y < -0.15 && abs(q.x) < 0.12 && abs(q.z) < 0.12 }

write("左半边身体", mesh(Field(nil), step: 0.0062, lo: V3(0, -0.02, -0.25), hi: V3(0.80, 1.95, 0.30)) { !isArm($0) || along($0) > -0.226 }, [19000, 4600, 1050])
let palm = bind[.hand].point(V3(0, -0.06, 0))
for (name, range) in [("握拳的左手", bodyCount..<fistCount), ("张开的左手", fistCount..<prims.count)] {
    write(name, mesh(Field(range), step: 0.0024, lo: palm - 0.14, hi: palm + 0.14) { isArm($0) && along($0) < -0.214 }, [3000, 620, 130])
}
let packed = try! (data as NSData).compressed(using: .lzma) as Data
let output = CommandLine.arguments.last!
try! (Data("GGM2".utf8) + withUnsafeBytes(of: UInt32(data.count)) { Data($0) } + packed).write(to: URL(fileURLWithPath: output), options: .atomic)
print("\(output)：\((packed.count + 8) / 1024) KB（解开 \(data.count / 1024) KB，LZFSE 要 \(try! (data as NSData).compressed(using: .lzfse).length / 1024) KB）")
