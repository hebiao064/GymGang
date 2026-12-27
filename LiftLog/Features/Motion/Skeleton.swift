import Foundation
import simd

// 动作示范的骨架：姿势参数 → 每根骨头的位置和朝向。
// 单位米，角度用度。Y 向上，人面朝 +Z，人的左手边是 +X。
// 本文件不依赖 UIKit，Tools/Motion 里的建模和预览工具也会编译它。

typealias V3 = SIMD3<Float>
typealias Quat = simd_quatf

extension Float { var rad: Float { self * .pi / 180 } }
extension V3 {
    static let up = V3(0, 1, 0), down = V3(0, -1, 0), forward = V3(0, 0, 1), back = V3(0, 0, -1), out = V3(1, 0, 0), inward = V3(-1, 0, 0)
    /// 长度接近 0 时返回备用方向
    func unit(or fallback: V3 = .up) -> V3 { simd_length(self) < 1e-5 ? fallback : simd_normalize(self) }
    /// 去掉沿 axis 的分量
    func perp(to axis: V3, or fallback: V3 = .forward) -> V3 { (self - axis * simd_dot(self, axis)).unit(or: fallback) }
    var flipped: V3 { V3(-x, y, z) }
}
extension Quat {
    static let one = Quat(ix: 0, iy: 0, iz: 0, r: 1)
    static func x(_ deg: Float) -> Quat { Quat(angle: deg.rad, axis: V3(1, 0, 0)) }
    static func y(_ deg: Float) -> Quat { Quat(angle: deg.rad, axis: V3(0, 1, 0)) }
    static func z(_ deg: Float) -> Quat { Quat(angle: deg.rad, axis: V3(0, 0, 1)) }
    /// 由骨头的 Y、Z 轴方向得到旋转
    init(y: V3, z: V3) {
        let z = z.perp(to: y)
        self = Quat(simd_float3x3(simd_cross(y, z), y, z))
    }
    var half: Quat { simd_slerp(.one, real < 0 ? Quat(vector: -vector) : self, 0.5) }
}

struct Frame {
    var q: Quat = .one, p: V3 = .zero
    func point(_ v: V3) -> V3 { p + q.act(v) }
    func child(_ offset: V3, _ rotation: Quat = .one) -> Frame { Frame(q: q * rotation, p: point(offset)) }
    var matrix: simd_float4x4 {
        var m = simd_float4x4(q)
        m.columns.3 = SIMD4(p, 1)
        return m
    }
}

enum Side: Int, CaseIterable {
    case left, right
    var sign: Float { self == .left ? 1 : -1 }
}

/// 四肢的骨头左右各一套，右侧编号 = 左侧 + 13。shoulder / elbow / hip / knee 是关节处的过渡骨，转一半角度，弯曲时皮肤不塌。
enum Bone: Int, CaseIterable {
    case pelvis, lumbar, chest, neck, head
    case clavicle, shoulder, upperArm, elbow, forearm, wrist, hand, hip, thigh, knee, shin, foot, toes
    case clavicleR, shoulderR, upperArmR, elbowR, forearmR, wristR, handR, hipR, thighR, kneeR, shinR, footR, toesR
    static let perSide = 13
    func on(_ side: Side) -> Bone { side == .left || rawValue < 5 ? self : Bone(rawValue: rawValue + Bone.perSide)! }
}

/// 骨架尺寸
enum Body {
    static let hipHeight: Float = 0.955, hipHalf: Float = 0.095
    static let lumbarY: Float = 0.11, chestY: Float = 0.13, neckY: Float = 0.305, headY: Float = 0.075
    /// 肩关节在胸廓坐标里的位置
    static let shoulder = V3(0.185, 0.245, -0.005)
    static let upperArm: Float = 0.30, forearm: Float = 0.265
    /// 手腕到握杆中心
    static let grip: Float = 0.075
    static let thigh: Float = 0.44, shin: Float = 0.43, ankle: Float = 0.085
    /// 脚踝到前脚掌
    static let ball = V3(0, -0.06, 0.125)
    static let toe: Float = 0.075, heel: Float = 0.075
}

/// 位置和方向用哪个坐标系：世界，或跟着胸廓走（原点在两肩连线中点）
enum Space { case world, chest }

struct Arm {
    enum Reach {
        /// 关节角度。raise：0 垂在体侧、90 水平、180 举过头顶；plane：往哪个方向抬，0 前、90 侧、负数向内、180 后；
        /// twist：大臂外旋（弯肘时前臂转向外侧）为正；elbow：弯肘
        case joint(raise: Float, plane: Float, twist: Float, elbow: Float)
        /// 手握的位置，肘尖朝 elbow 方向。只写左手，右手自动镜像
        case to(V3, elbow: V3, Space)
    }
    enum Grip {
        /// 相对前臂的旋转：0 对握、90 掌心朝上（反握）、-90 掌心朝下（正握）
        case roll(Float)
        /// 大拇指朝向（世界坐标，写左手的）。握杠铃：正握 .inward，反握 .out
        case thumb(V3)
        /// 手掌贴住平面：指尖方向、手背朝向。这时 Reach 的位置是手腕
        case flat(fingers: V3, back: V3)
    }
    var reach: Reach
    var grip: Grip = .roll(0)
    /// 手腕：正数往掌心方向弯
    var wrist: Float = 0
    var open = false

    static func joint(_ raise: Float, _ plane: Float = 0, twist: Float = 0, elbow: Float = 8, roll: Float = 0, wrist: Float = 0, open: Bool = false) -> Arm {
        Arm(reach: .joint(raise: raise, plane: plane, twist: twist, elbow: elbow), grip: .roll(roll), wrist: wrist, open: open)
    }
    static func to(_ x: Float, _ y: Float, _ z: Float, elbow: V3 = .back, _ grip: Grip = .roll(0), in space: Space = .world, open: Bool = false) -> Arm {
        Arm(reach: .to(V3(x, y, z), elbow: elbow, space), grip: grip, open: open)
    }
    /// 手掌撑地
    static func floor(_ x: Float, _ z: Float, y: Float = 0.04, elbow: V3 = V3(0.5, 0, -1), fingers: V3 = .forward) -> Arm {
        Arm(reach: .to(V3(x, y, z), elbow: elbow, .world), grip: .flat(fingers: fingers, back: .up), open: true)
    }
    static let hang = joint(6, 60, elbow: 10)
}

struct Leg {
    enum Reach {
        /// 关节角度，相对骨盆。flex 屈髋、out 外展、turn 外旋、knee 屈膝、ankle 正数勾脚尖
        case joint(flex: Float, out: Float, turn: Float, knee: Float, ankle: Float)
        /// 脚踝位置；pitch 脚尖上翘为正，turn 脚尖外八；膝盖朝 knee 方向。只写左脚，右脚自动镜像
        case ankle(V3, pitch: Float, turn: Float, knee: V3)
        /// 脚掌踩在高 y 的平面上，(x, z) 是脚踝在地面的投影；heel 踮脚角度，以前脚掌为支点
        case plant(V3, turn: Float, heel: Float, knee: V3)
    }
    var reach: Reach
    /// 脚趾弯曲，正数往上
    var toe: Float = 0

    static func joint(_ flex: Float, out: Float = 0, turn: Float = 0, knee: Float = 0, ankle: Float = 0) -> Leg {
        Leg(reach: .joint(flex: flex, out: out, turn: turn, knee: knee, ankle: ankle))
    }
    static func ankle(_ x: Float, _ y: Float, _ z: Float, pitch: Float = 0, turn: Float = 0, knee: V3 = .forward) -> Leg {
        Leg(reach: .ankle(V3(x, y, z), pitch: pitch, turn: turn, knee: knee))
    }
    static func plant(_ x: Float = 0.12, _ z: Float = 0, y: Float = 0, turn: Float = 12, heel: Float = 0, knee: V3? = nil) -> Leg {
        Leg(reach: .plant(V3(x, y, z), turn: turn, heel: heel, knee: knee ?? Quat.y(turn).act(.forward)), toe: heel)
    }
}

struct Pose {
    /// 两侧髋关节中点
    var hip = V3(0, 0.95, 0)
    /// 骨盆：lean 前倾（90 俯卧、-90 仰卧），turn 向左转身，tilt 向左倒
    var lean: Float = 0, turn: Float = 0, tilt: Float = 0
    /// 脊柱：bend 前屈，side 向左侧屈，twist 向左扭转；neck 低头
    var bend: Float = 0, side: Float = 0, twist: Float = 0, neck: Float = 0
    /// 肩胛（米）：shrug 上提，reach 前伸
    var shrug: Float = 0, reach: Float = 0
    var arms: [Arm], legs: [Leg]

    init(_ y: Float = 0.95, _ z: Float = 0, x: Float = 0, lean: Float = 0, turn: Float = 0, tilt: Float = 0, bend: Float = 0, side: Float = 0, twist: Float = 0, neck: Float = 0,
         shrug: Float = 0, reach: Float = 0, arms: Arm = .hang, right: Arm? = nil, legs: Leg = .plant(), rightLeg: Leg? = nil) {
        hip = V3(x, y, z)
        (self.lean, self.turn, self.tilt, self.bend, self.side, self.twist, self.neck, self.shrug, self.reach) = (lean, turn, tilt, bend, side, twist, neck, shrug, reach)
        self.arms = [arms, right ?? arms]
        self.legs = [legs, rightLeg ?? legs]
    }

    /// 左右互换，用于交替动作
    var mirrored: Pose {
        var p = self
        p.hip = hip.flipped
        (p.turn, p.tilt, p.side, p.twist) = (-turn, -tilt, -side, -twist)
        p.arms.swapAt(0, 1)
        p.legs.swapAt(0, 1)
        return p
    }
    func with(_ change: (inout Pose) -> Void) -> Pose { var p = self; change(&p); return p }
}

// MARK: - 插值

func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
func lerp(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }

extension Pose {
    /// t 可以超出 0...1，平滑曲线会用到外推
    static func mix(_ a: Pose, _ b: Pose, _ t: Float) -> Pose {
        var p = a
        p.hip = lerp(a.hip, b.hip, t)
        for k in [\Pose.lean, \.turn, \.tilt, \.bend, \.side, \.twist, \.neck, \.shrug, \.reach] { p[keyPath: k] = lerp(a[keyPath: k], b[keyPath: k], t) }
        for i in 0..<2 {
            p.arms[i] = Arm.mix(a.arms[i], b.arms[i], t)
            p.legs[i] = Leg.mix(a.legs[i], b.legs[i], t)
        }
        return p
    }
}

extension Arm {
    fileprivate static func mix(_ a: Arm, _ b: Arm, _ t: Float) -> Arm {
        var m = t < 0.5 ? a : b
        m.wrist = lerp(a.wrist, b.wrist, t)
        switch (a.reach, b.reach) {
        case let (.joint(r0, p0, t0, e0), .joint(r1, p1, t1, e1)): m.reach = .joint(raise: lerp(r0, r1, t), plane: lerp(p0, p1, t), twist: lerp(t0, t1, t), elbow: lerp(e0, e1, t))
        case let (.to(v0, e0, s), .to(v1, e1, _)): m.reach = .to(lerp(v0, v1, t), elbow: lerp(e0, e1, t), s)
        default: break
        }
        switch (a.grip, b.grip) {
        case let (.roll(x), .roll(y)): m.grip = .roll(lerp(x, y, t))
        case let (.thumb(x), .thumb(y)): m.grip = .thumb(lerp(x, y, t))
        case let (.flat(f0, b0), .flat(f1, b1)): m.grip = .flat(fingers: lerp(f0, f1, t), back: lerp(b0, b1, t))
        default: break
        }
        return m
    }
    /// 两个姿势的写法不同时没法直接插值，要先统一换算
    func sameKind(as o: Arm) -> Bool {
        let reach = switch (reach, o.reach) {
        case (.joint, .joint): true
        case let (.to(_, _, a), .to(_, _, b)): a == b
        default: false
        }
        let grip = switch (grip, o.grip) { case (.roll, .roll), (.thumb, .thumb), (.flat, .flat): true; default: false }
        return reach && grip
    }
}

extension Leg {
    fileprivate static func mix(_ a: Leg, _ b: Leg, _ t: Float) -> Leg {
        var m = t < 0.5 ? a : b
        m.toe = lerp(a.toe, b.toe, t)
        switch (a.reach, b.reach) {
        case let (.joint(f0, o0, t0, k0, a0), .joint(f1, o1, t1, k1, a1)):
            m.reach = .joint(flex: lerp(f0, f1, t), out: lerp(o0, o1, t), turn: lerp(t0, t1, t), knee: lerp(k0, k1, t), ankle: lerp(a0, a1, t))
        case let (.ankle(v0, p0, t0, k0), .ankle(v1, p1, t1, k1)): m.reach = .ankle(lerp(v0, v1, t), pitch: lerp(p0, p1, t), turn: lerp(t0, t1, t), knee: lerp(k0, k1, t))
        case let (.plant(v0, t0, h0, k0), .plant(v1, t1, h1, k1)): m.reach = .plant(lerp(v0, v1, t), turn: lerp(t0, t1, t), heel: lerp(h0, h1, t), knee: lerp(k0, k1, t))
        default: break
        }
        return m
    }
    func sameKind(as o: Leg) -> Bool {
        switch (reach, o.reach) { case (.joint, .joint), (.ankle, .ankle), (.plant, .plant): true; default: false }
    }
}

// MARK: - 求解

/// 一个姿势算出来的全部骨头位置
struct Skeleton {
    private(set) var bones = [Frame](repeating: Frame(), count: Bone.allCases.count)
    /// 够不到目标时差多少米（左手、右手、左脚、右脚），写动作时用来检查
    private(set) var miss: [Float] = [0, 0, 0, 0]

    subscript(_ bone: Bone) -> Frame { bones[bone.rawValue] }
    /// 握杆中心
    func grip(_ side: Side) -> Frame { self[.hand.on(side)].child(V3(0, -Body.grip, 0)) }

    /// 建模时的姿势：胳膊、腿微微张开，互不粘连
    static let bind = Skeleton(Pose(Body.hipHeight, arms: .joint(50, 90, elbow: 0), legs: .joint(0, out: 9)), isBind: true)
    private static let armRest = Quat.z(50), legRest = Quat.z(9)

    init(_ pose: Pose) { self.init(pose, isBind: false) }

    private init(_ pose: Pose, isBind: Bool) {
        let pelvis = Frame(q: .y(pose.turn) * .z(-pose.tilt) * .x(pose.lean), p: pose.hip)
        let spine = Quat.x(pose.bend / 2) * .z(-pose.side / 2) * .y(pose.twist / 2)
        let lumbar = pelvis.child(V3(0, Body.lumbarY, 0), spine)
        let chest = lumbar.child(V3(0, Body.chestY, 0), spine)
        let neck = chest.child(V3(0, Body.neckY, 0), .x(pose.neck / 2))
        set(.pelvis, pelvis); set(.lumbar, lumbar); set(.chest, chest); set(.neck, neck)
        set(.head, neck.child(V3(0, Body.headY, 0), .x(pose.neck / 2)))
        for side in Side.allCases {
            solve(pose.arms[side.rawValue], side, chest, pose, isBind)
            solve(pose.legs[side.rawValue], side, pelvis, isBind)
        }
    }

    private mutating func set(_ bone: Bone, _ frame: Frame) { bones[bone.rawValue] = frame }

    // MARK: 胳膊

    private mutating func solve(_ arm: Arm, _ side: Side, _ chest: Frame, _ pose: Pose, _ isBind: Bool) {
        let s = side.sign
        let clavicle = chest.child(V3(Body.shoulder.x * s - abs(pose.reach) * 0.25 * s, Body.shoulder.y + pose.shrug, Body.shoulder.z + pose.reach))
        set(.clavicle.on(side), clavicle)
        func world(_ v: V3, _ space: Space) -> V3 { space == .world ? V3(v.x * s, v.y, v.z) : chest.q.act(V3(v.x * s, v.y, v.z)) }

        let upperQ: Quat, lowerQ: Quat
        var isFlat = false
        if case .flat = arm.grip { isFlat = true }
        switch arm.reach {
        case let .joint(raise, plane, twist, elbow):
            let axis = simd_cross(V3.down, V3(sin(plane.rad) * s, 0, cos(plane.rad)))
            upperQ = chest.q * Quat(angle: raise.rad, axis: axis) * .y(twist * s)
            lowerQ = upperQ * .x(-elbow)
        case let .to(target, elbow, space):
            let goal = space == .world ? V3(target.x * s, target.y, target.z) : chest.point(V3(target.x * s, target.y + Body.shoulder.y, target.z))
            let r = Skeleton.twoBone(clavicle.p, goal, Body.upperArm, Body.forearm + (isFlat ? 0 : Body.grip), world(elbow, space))
            miss[side.rawValue] = r.miss
            upperQ = Quat(y: -r.first, z: -r.pole)
            let x = upperQ.act(.out)
            lowerQ = Quat(y: -r.second, z: simd_cross(x, -r.second))
        }
        let upper = Frame(q: upperQ, p: clavicle.p)
        let lower = Frame(q: lowerQ, p: upper.point(V3(0, -Body.upperArm, 0)))
        let y = lowerQ.act(.up)
        let wristPoint = lower.point(V3(0, -Body.forearm, 0))
        // 手的朝向；前臂末端跟着转一半，看起来像真的在旋前旋后
        var handQ: Quat, roll: Float
        switch arm.grip {
        case let .roll(deg):
            roll = deg * s
            handQ = lowerQ * .y(roll)
        case let .thumb(v):
            handQ = Quat(y: y, z: V3(v.x * s, v.y, v.z).perp(to: y, or: lowerQ.act(.forward)))
            roll = Skeleton.angle(lowerQ.act(.forward), handQ.act(.forward), about: y)
        case let .flat(fingers, back):
            let up = back.unit(), f = V3(fingers.x * s, fingers.y, fingers.z).perp(to: V3(up.x * s, up.y, up.z))
            let x = V3(up.x * s, up.y, up.z) * s
            handQ = Quat(y: -f, z: simd_cross(x, -f))
            // 手背和前臂的夹角很大，只把绕前臂轴的那部分算作旋转
            roll = Skeleton.angle(lowerQ.act(.forward), handQ.act(.forward).perp(to: y, or: lowerQ.act(.forward)), about: y)
        }
        handQ = handQ * .z(-arm.wrist * s)
        set(.upperArm.on(side), upper)
        set(.shoulder.on(side), Frame(q: isBind ? upperQ : chest.q * Skeleton.halfway(chest.q.inverse * upperQ, rest: side == .left ? Skeleton.armRest : Skeleton.armRest.inverse), p: clavicle.p))
        set(.elbow.on(side), Frame(q: simd_slerp(upperQ, lowerQ, 0.5), p: lower.p))
        set(.forearm.on(side), lower)
        set(.wrist.on(side), Frame(q: lowerQ * .y(roll * 0.6), p: lower.p))
        set(.hand.on(side), Frame(q: handQ, p: wristPoint))
    }

    // MARK: 腿

    private mutating func solve(_ leg: Leg, _ side: Side, _ pelvis: Frame, _ isBind: Bool) {
        let s = side.sign
        let root = pelvis.point(V3(Body.hipHalf * s, 0, 0))
        let thighQ: Quat, shinQ: Quat, footQ: Quat
        func reach(_ ankle: V3, _ foot: Quat, _ knee: V3) -> (Quat, Quat, Quat) {
            let r = Skeleton.twoBone(root, ankle, Body.thigh, Body.shin, V3(knee.x * s, knee.y, knee.z))
            miss[2 + side.rawValue] = r.miss
            let q = Quat(y: -r.first, z: r.pole)
            return (q, Quat(y: -r.second, z: simd_cross(q.act(.out), -r.second)), foot)
        }
        switch leg.reach {
        case let .joint(flex, out, turn, knee, ankle):
            thighQ = pelvis.q * .x(-flex) * .z(out * s) * .y(turn * s)
            shinQ = thighQ * .x(knee)
            footQ = shinQ * .x(-ankle)
        case let .ankle(p, pitch, turn, knee):
            (thighQ, shinQ, footQ) = reach(V3(p.x * s, p.y, p.z), .y(turn * s) * .x(-pitch), knee)
        case let .plant(p, turn, heel, knee):
            let flat = Quat.y(turn * s), q = flat * .x(heel)
            let ball = V3(p.x * s, p.y + Body.ankle, p.z) + flat.act(Body.ball)
            (thighQ, shinQ, footQ) = reach(ball - q.act(Body.ball), q, knee)
        }
        let thigh = Frame(q: thighQ, p: root)
        let shin = Frame(q: shinQ, p: thigh.point(V3(0, -Body.thigh, 0)))
        let foot = Frame(q: footQ, p: shin.point(V3(0, -Body.shin, 0)))
        set(.thigh.on(side), thigh)
        set(.hip.on(side), Frame(q: isBind ? thighQ : pelvis.q * Skeleton.halfway(pelvis.q.inverse * thighQ, rest: side == .left ? Skeleton.legRest : Skeleton.legRest.inverse), p: root))
        set(.knee.on(side), Frame(q: simd_slerp(thighQ, shinQ, 0.5), p: shin.p))
        set(.shin.on(side), shin)
        set(.foot.on(side), foot)
        set(.toes.on(side), foot.child(Body.ball, .x(-leg.toe)))
    }

    // MARK: 工具

    /// 两节骨头够目标点。返回两节的方向，以及关节凸向哪边（和第一节垂直）
    private static func twoBone(_ root: V3, _ goal: V3, _ l1: Float, _ l2: Float, _ pole: V3) -> (first: V3, second: V3, pole: V3, miss: Float) {
        let d = goal - root, n = d.unit(or: .down), wanted = simd_length(d)
        let dist = min(max(wanted, abs(l1 - l2) + 0.01), l1 + l2 - 0.0005)
        let p = pole.perp(to: n, or: V3.back.perp(to: n, or: .up))
        let c = min(1, max(-1, (l1 * l1 + dist * dist - l2 * l2) / (2 * l1 * dist)))
        let mid = root + n * (c * l1) + p * ((1 - c * c).squareRoot() * l1)
        let first = (mid - root).unit()
        return (first, (root + n * dist - mid).unit(), p.perp(to: first, or: p), abs(wanted - dist))
    }

    /// 从建模姿势转到目标姿势走到一半；摆动和自转分开算，胳膊举过头顶也不会翻面
    private static func halfway(_ q: Quat, rest: Quat) -> Quat {
        let from = rest.act(.down), delta = q * rest.inverse, to = delta.act(from)
        let swing = simd_dot(from, to) < -0.9999 ? Quat(angle: .pi, axis: .forward) : Quat(from: from, to: to)
        let twist = swing.inverse * delta
        return swing.half * twist.half * rest
    }

    private static func angle(_ a: V3, _ b: V3, about axis: V3) -> Float {
        atan2(simd_dot(simd_cross(a, b), axis), simd_dot(a, b)) * 180 / .pi
    }
}
