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

/// 四肢的骨头左右各一套，右侧编号 = 左侧 + 14。shoulder / elbow / carpus / hip / knee 是关节处的过渡骨，转一半角度，弯曲时皮肤不塌。
enum Bone: Int, CaseIterable {
    case pelvis, lumbar, chest, neck, head
    case clavicle, shoulder, upperArm, elbow, forearm, wrist, carpus, hand, hip, thigh, knee, shin, foot, toes
    case clavicleR, shoulderR, upperArmR, elbowR, forearmR, wristR, carpusR, handR, hipR, thighR, kneeR, shinR, footR, toesR
    static let perSide = 14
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
    /// 手掌平放时手腕离平面多高
    static let palm: Float = 0.019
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
    /// 肘固定弯多少度。写了以后 .to 的位置只定方向：左右不动，上下前后按臂长算，手臂走弧线，途中不会突然屈肘
    var bend: Float?
    /// 这一侧的肩胛（米），加在 Pose 的上面：shrug 上提，reach 前伸
    var shrug: Float = 0, forward: Float = 0

    static func joint(_ raise: Float, _ plane: Float = 0, twist: Float = 0, elbow: Float = 8, roll: Float = 0, wrist: Float = 0, open: Bool = false) -> Arm {
        Arm(reach: .joint(raise: raise, plane: plane, twist: twist, elbow: elbow), grip: .roll(roll), wrist: wrist, open: open)
    }
    static func to(_ x: Float, _ y: Float, _ z: Float, elbow: V3 = .back, _ grip: Grip = .roll(0), in space: Space = .world, open: Bool = false) -> Arm {
        Arm(reach: .to(V3(x, y, z), elbow: elbow, space), grip: grip, open: open)
    }
    /// 手掌撑在高 y 的平面上，(x, z) 是手腕的位置
    static func floor(_ x: Float, _ z: Float, y: Float = 0, elbow: V3 = V3(0.5, 0, -1), fingers: V3 = .forward) -> Arm {
        Arm(reach: .to(V3(x, y + Body.palm, z), elbow: elbow, .world), grip: .flat(fingers: fingers, back: .up), open: true)
    }
    static let hang = joint(6, 60, elbow: 10)
    /// 手臂保持弯 deg 度
    func straight(_ deg: Float = 6) -> Arm { var a = self; a.bend = deg; return a }
    func scapula(shrug: Float = 0, reach: Float = 0) -> Arm { var a = self; (a.shrug, a.forward) = (shrug, reach); return a }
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
    /// 转头，向左为正
    var look: Float = 0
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
        (p.turn, p.tilt, p.side, p.twist, p.look) = (-turn, -tilt, -side, -twist, -look)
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
    /// 姿势里的全部数字排成一列，插值就是对这一列做加减。用哪种写法（角度还是位置）不在里面，同一条胳膊（腿）在各姿势里的写法要一样。
    /// 0–11 躯干，12–27、28–43 两条胳膊，44–52、53–61 两条腿，62 转头
    typealias Numbers = SIMD64<Float>
    private static let body = [\Pose.hip.x, \.hip.y, \.hip.z, \.lean, \.turn, \.tilt, \.bend, \.side, \.twist, \.neck, \.shrug, \.reach]
    /// 肩胛的那几个数：发力时先动，放下时后动
    static let scapula = [10, 11, 26, 27, 42, 43]

    var numbers: Numbers {
        var n = Numbers.zero
        for (i, k) in Pose.body.enumerated() { n[i] = self[keyPath: k] }
        for i in 0..<2 {
            for (j, v) in arms[i].numbers.enumerated() { n[12 + i * 16 + j] = v }
            for (j, v) in legs[i].numbers.enumerated() { n[44 + i * 9 + j] = v }
        }
        n[62] = look
        return n
    }
    /// 两个姿势之间，走了多少。写法要一样
    static func mix(_ a: Pose, _ b: Pose, _ t: Float) -> Pose { a.with(a.numbers + (b.numbers - a.numbers) * t) }
    /// 写法不变，换上另一列数字
    func with(_ n: Numbers) -> Pose {
        var p = self
        for (i, k) in Pose.body.enumerated() { p[keyPath: k] = n[i] }
        for i in 0..<2 {
            p.arms[i].read(n, 12 + i * 16)
            p.legs[i].read(n, 44 + i * 9)
        }
        p.look = n[62]
        return p
    }
}

extension Arm {
    fileprivate var numbers: [Float] {
        let r: [Float] = switch reach {
        case let .joint(raise, plane, twist, elbow): [raise, plane, twist, elbow, 0, 0]
        case let .to(v, e, _): [v.x, v.y, v.z, e.x, e.y, e.z]
        }
        let g: [Float] = switch grip {
        case let .roll(deg): [deg, 0, 0, 0, 0, 0]
        case let .thumb(v): [v.x, v.y, v.z, 0, 0, 0]
        case let .flat(f, b): [f.x, f.y, f.z, b.x, b.y, b.z]
        }
        return r + g + [wrist, bend ?? 0, shrug, forward]
    }
    fileprivate mutating func read(_ n: Pose.Numbers, _ i: Int) {
        let r = V3(n[i], n[i + 1], n[i + 2]), g = V3(n[i + 6], n[i + 7], n[i + 8])
        reach = switch reach {
        case .joint: .joint(raise: r.x, plane: r.y, twist: r.z, elbow: n[i + 3])
        case let .to(_, _, space): .to(r, elbow: V3(n[i + 3], n[i + 4], n[i + 5]), space)
        }
        grip = switch grip {
        case .roll: .roll(g.x)
        case .thumb: .thumb(g)
        case .flat: .flat(fingers: g, back: V3(n[i + 9], n[i + 10], n[i + 11]))
        }
        (wrist, shrug, forward) = (n[i + 12], n[i + 14], n[i + 15])
        if bend != nil { bend = n[i + 13] }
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
    fileprivate var numbers: [Float] {
        let r: [Float] = switch reach {
        case let .joint(flex, out, turn, knee, ankle): [flex, out, turn, knee, ankle, 0, 0, 0]
        case let .ankle(v, pitch, turn, k): [v.x, v.y, v.z, pitch, turn, k.x, k.y, k.z]
        case let .plant(v, turn, heel, k): [v.x, v.y, v.z, heel, turn, k.x, k.y, k.z]
        }
        return r + [toe]
    }
    fileprivate mutating func read(_ n: Pose.Numbers, _ i: Int) {
        let v = V3(n[i], n[i + 1], n[i + 2]), k = V3(n[i + 5], n[i + 6], n[i + 7])
        reach = switch reach {
        case .joint: .joint(flex: v.x, out: v.y, turn: v.z, knee: n[i + 3], ankle: n[i + 4])
        case .ankle: .ankle(v, pitch: n[i + 3], turn: n[i + 4], knee: k)
        case .plant: .plant(v, turn: n[i + 4], heel: n[i + 3], knee: k)
        }
        toe = n[i + 8]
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
    /// 手绕前臂转了多少度（左、右），0 对握
    private(set) var roll: [Float] = [0, 0]

    subscript(_ bone: Bone) -> Frame { bones[bone.rawValue] }
    /// 握杆中心
    func grip(_ side: Side) -> Frame { self[.hand.on(side)].child(V3(0, -Body.grip, 0)) }

    /// 屈肘、屈膝多少度，伸直为 0
    func elbowAngle(_ side: Side) -> Float { Skeleton.bend(self[.upperArm.on(side)], self[.forearm.on(side)]) }
    func kneeAngle(_ side: Side) -> Float { Skeleton.bend(self[.thigh.on(side)], self[.shin.on(side)]) }
    private static func bend(_ a: Frame, _ b: Frame) -> Float { acos(min(1, max(-1, simd_dot(a.q.act(.up), b.q.act(.up))))) * 180 / .pi }

    /// 关节弯得多时，过渡骨带的那圈皮肤会变瘦，按弯的角度放大一点补回来
    func fullness(_ bone: Bone) -> Float {
        func swing(_ a: Bone, _ b: Bone, _ rest: Quat) -> Float { acos(min(1, max(-1, simd_dot(self[a].q.inverse.act(self[b].q.act(.down)), rest.act(.down))))) * 180 / .pi }
        func grow(_ deg: Float, from a: Float, to b: Float, _ most: Float) -> Float { let u = min(1, max(0, (deg - a) / (b - a))); return 1 + most * u * u * (3 - 2 * u) }
        switch bone {
        case .shoulder: return grow(swing(.chest, .upperArm, Skeleton.armRest), from: 30, to: 125, 0.24)
        case .shoulderR: return grow(swing(.chest, .upperArmR, Skeleton.armRest.inverse), from: 30, to: 125, 0.24)
        case .hip: return grow(swing(.pelvis, .thigh, Skeleton.legRest), from: 50, to: 120, 0.10)
        case .hipR: return grow(swing(.pelvis, .thighR, Skeleton.legRest.inverse), from: 50, to: 120, 0.10)
        case .elbow: return grow(elbowAngle(.left), from: 60, to: 140, 0.08)
        case .elbowR: return grow(elbowAngle(.right), from: 60, to: 140, 0.08)
        default: return 1
        }
    }

    /// 建模时的姿势：胳膊、腿微微张开，互不粘连
    static let bind = Skeleton(Pose(Body.hipHeight, arms: .joint(50, 90, elbow: 0), legs: .joint(0, out: 9)), isBind: true)
    private static let armRest = Quat.z(50), legRest = Quat.z(9)

    init(_ pose: Pose) { self.init(pose, isBind: false) }

    private init(_ pose: Pose, isBind: Bool) {
        let pelvis = Frame(q: .y(pose.turn) * .z(-pose.tilt) * .x(pose.lean), p: pose.hip)
        let spine = Quat.x(pose.bend / 2) * .z(-pose.side / 2) * .y(pose.twist / 2)
        let lumbar = pelvis.child(V3(0, Body.lumbarY, 0), spine)
        let chest = lumbar.child(V3(0, Body.chestY, 0), spine)
        let neck = chest.child(V3(0, Body.neckY, 0), .y(pose.look / 2) * .x(pose.neck / 2))
        set(.pelvis, pelvis); set(.lumbar, lumbar); set(.chest, chest); set(.neck, neck)
        set(.head, neck.child(V3(0, Body.headY, 0), .y(pose.look / 2) * .x(pose.neck / 2)))
        for side in Side.allCases {
            solve(pose.arms[side.rawValue], side, chest, pose, isBind)
            solve(pose.legs[side.rawValue], side, pelvis, isBind)
        }
    }

    private mutating func set(_ bone: Bone, _ frame: Frame) { bones[bone.rawValue] = frame }

    // MARK: 胳膊

    private mutating func solve(_ arm: Arm, _ side: Side, _ chest: Frame, _ pose: Pose, _ isBind: Bool) {
        let s = side.sign, shrug = pose.shrug + arm.shrug, reach = pose.reach + arm.forward
        func world(_ v: V3, _ space: Space) -> V3 { space == .world ? V3(v.x * s, v.y, v.z) : chest.q.act(V3(v.x * s, v.y, v.z)) }
        /// 手臂抬得越高，肩胛跟着转上去越多。height：大臂朝向的高低，-1 垂下、1 举过头顶
        func clavicle(_ height: Float) -> Frame {
            let u = isBind ? 0 : min(1, max(0, (height + 0.75) / 1.7)), lift = u * u * (3 - 2 * u)
            return chest.child(V3((Body.shoulder.x - abs(reach) * 0.25 - lift * 0.010) * s, Body.shoulder.y + shrug + lift * 0.026, Body.shoulder.z + reach))
        }

        let shoulder: Frame, upperQ: Quat
        var lowerQ: Quat, handQ = Quat.one, roll: Float = 0
        switch arm.reach {
        case let .joint(raise, plane, twist, elbow):
            shoulder = clavicle(-cos(raise.rad))
            let axis = simd_cross(V3.down, V3(sin(plane.rad) * s, 0, cos(plane.rad)))
            upperQ = chest.q * Quat(angle: raise.rad, axis: axis) * .y(twist * s)
            lowerQ = upperQ * .x(-elbow)
            (handQ, roll) = Skeleton.hand(arm, s, lowerQ)
        case let .to(target, elbow, space):
            let aim = space == .world ? V3(target.x * s, target.y, target.z) : chest.point(V3(target.x * s, target.y + Body.shoulder.y, target.z))
            let level = chest.point(V3(Body.shoulder.x * s, Body.shoulder.y, Body.shoulder.z))
            shoulder = clavicle(simd_dot((aim - level).unit(), chest.q.act(.up)))
            // 前臂连同手掌当成一节来够；手腕要偏时手掌不在前臂的延长线上，反复算到握点对上为止。胳膊弯得很深时来回摆，每次只挪一部分
            var isFlat = false
            if case .flat = arm.grip { isFlat = true }
            var bent = false
            if case .thumb = arm.grip { bent = true }
            let pole = world(elbow, space), side3 = space == .world ? V3.out : chest.q.act(.out)
            var offset = V3.zero, l2 = Body.forearm + (isFlat ? 0 : Body.grip), upper = Quat.one, lower = Quat.one, gap: Float = 0
            for round in 0..<(bent ? 16 : 1) {
                if round == 1 { l2 = Body.forearm }
                var goal = aim   // 每一遍都从原来的握点算起，不然翻着腕时会越挪越远
                if let bend = arm.bend {
                    let want = (Body.upperArm * Body.upperArm + l2 * l2 + 2 * Body.upperArm * l2 * cos(bend.rad)).squareRoot()
                    let d = goal + offset - shoulder.p, x = simd_dot(d, side3), rest = d - side3 * x, length = simd_length(rest)
                    if want > abs(x) + 0.02, length > 0.01 { goal += rest * ((want * want - x * x).squareRoot() / length - 1) } else { goal += d * (want / max(simd_length(d), 0.01) - 1) }
                }
                let r = Skeleton.twoBone(shoulder.p, goal + offset, Body.upperArm, l2, pole)
                gap = r.miss
                upper = Quat(y: -r.first, z: -r.pole)
                lower = Quat(y: -r.second, z: simd_cross(upper.act(.out), -r.second))
                (handQ, roll) = Skeleton.hand(arm, s, lower)
                guard bent else { break }
                let change = handQ.act(V3(0, Body.grip, 0)) - offset, left = simd_length(change)
                offset += round < 2 ? change : change * 0.6
                if round > 0, left < 1e-4 { break }
                if round == 15 { gap += left }
            }
            miss[side.rawValue] = gap
            (upperQ, lowerQ) = (upper, lower)
        }
        let upper = Frame(q: upperQ, p: shoulder.p), lower = Frame(q: lowerQ, p: upper.point(V3(0, -Body.upperArm, 0)))
        // 前臂末端跟着手转，看起来像真的在旋前旋后；手腕再各占一半
        self.roll[side.rawValue] = roll
        let wristQ = lowerQ * .y(Skeleton.eased(roll) * 0.62)
        set(.clavicle.on(side), shoulder)
        set(.upperArm.on(side), upper)
        set(.shoulder.on(side), Frame(q: isBind ? upperQ : chest.q * Skeleton.halfway(chest.q.inverse * upperQ, rest: side == .left ? Skeleton.armRest : Skeleton.armRest.inverse), p: shoulder.p))
        set(.elbow.on(side), Frame(q: simd_slerp(upperQ, lowerQ, 0.5), p: lower.p))
        set(.forearm.on(side), lower)
        set(.wrist.on(side), Frame(q: wristQ, p: lower.p))
        let palm = lower.point(V3(0, -Body.forearm, 0))
        set(.carpus.on(side), Frame(q: simd_slerp(lowerQ * .y(Skeleton.eased(roll) * 0.9), handQ, 0.5), p: palm))
        set(.hand.on(side), Frame(q: handQ, p: palm))
    }

    /// 手的朝向，以及它绕前臂转了多少度（0 对握）
    private static func hand(_ arm: Arm, _ s: Float, _ lowerQ: Quat) -> (Quat, Float) {
        let y = lowerQ.act(.up)
        var q: Quat, roll: Float
        switch arm.grip {
        case let .roll(deg):
            roll = deg * s
            q = lowerQ * .y(roll)
        case let .thumb(v):
            // 拳心对准握杆：前臂和杆不垂直时手腕往大拇指或小指那边偏，最多 30°
            let along = V3(v.x * s, v.y, v.z).unit()
            q = Quat(y: y, z: along.perp(to: y, or: lowerQ.act(.forward)))
            roll = angle(lowerQ.act(.forward), q.act(.forward), about: y)
            q = q * .x(-min(30, max(-30, asin(min(1, max(-1, simd_dot(along, y)))) * 180 / .pi)))
        case let .flat(fingers, back):
            let up = back.unit(), f = V3(fingers.x * s, fingers.y, fingers.z).perp(to: V3(up.x * s, up.y, up.z))
            let x = V3(up.x * s, up.y, up.z) * s
            q = Quat(y: -f, z: simd_cross(x, -f))
            // 手背和前臂的夹角很大，只把绕前臂轴的那部分算作旋转
            roll = angle(lowerQ.act(.forward), q.act(.forward).perp(to: y, or: lowerQ.act(.forward)), about: y)
        }
        return (q * .z(-arm.wrist * s), roll)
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
        let twist = swing.inverse * delta, axis = from
        let turned = 2 * atan2(simd_dot(twist.imag, axis), twist.real) * 180 / .pi
        return swing.half * Quat(angle: (eased(remainder(turned, 360)) / 2).rad, axis: axis) * rest
    }

    /// 转角接近 ±180° 时两边是同一个朝向，取它的几分之几却差着半圈。所以过了 125° 往回收，跨过去时连续，皮肤不会翻面
    private static func eased(_ deg: Float) -> Float {
        let limit: Float = 125, a = abs(deg)
        return a <= limit ? deg : (deg < 0 ? -1 : 1) * limit * max(0, 180 - a) / (180 - limit)
    }

    private static func angle(_ a: V3, _ b: V3, about axis: V3) -> Float {
        atan2(simd_dot(simd_cross(a, b), axis), simd_dot(a, b)) * 180 / .pi
    }
}
