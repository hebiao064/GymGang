import Foundation
import simd

/// 一个动作的完整示范：关键姿势 + 器械 + 机位
struct Motion {
    struct Key {
        var pose: Pose
        /// 从这个姿势走到下一个姿势用几秒
        var move: Float
        /// 在这个姿势停几秒
        var hold: Float
        init(_ pose: Pose, move: Float = 1, hold: Float = 0) { (self.pose, self.move, self.hold) = (pose, move, hold) }
    }

    var keys: [Key]
    var props: [Prop]
    /// 机位。yaw：0 正面、-90 侧面（人面朝右）、180 背面；pitch：俯视角度
    var yaw: Float, pitch: Float
    /// 经过中间姿势时不停顿，用于跑步、高翻这类连续动作
    var smooth: Bool
    /// 缩略图用第几个关键姿势
    var cover: Int
    /// 幅度很小的动作（腕弯举、提踵）只拍局部：围着这些骨头取景，留 margin 米。thumb 为假时缩略图仍画全身
    var close: (bones: [Bone], margin: Float, thumb: Bool)?
    let duration: Float

    init(_ keys: [Key], props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, smooth: Bool = false, cover: Int = 0) {
        self.keys = Motion.unified(keys)
        (self.props, self.yaw, self.pitch, self.smooth, self.cover) = (props, yaw, pitch, smooth, min(cover, keys.count - 1))
        duration = keys.reduce(0) { $0 + $1.move + $1.hold }
    }

    /// 最常见的一上一下。a 起始姿势，b 发力到顶的姿势
    static func rep(_ a: Pose, _ b: Pose, up: Float = 1.0, down: Float = 1.5, top: Float = 0.3, bottom: Float = 0.3, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Int = 1) -> Motion {
        Motion([Key(a, move: up, hold: bottom), Key(b, move: down, hold: top)], props: props, yaw: yaw, pitch: pitch, cover: cover)
    }
    /// 左右交替：a → b → a → b 的镜像
    static func alternating(_ a: Pose, _ b: Pose, up: Float = 0.8, down: Float = 1.0, top: Float = 0.2, bottom: Float = 0.15, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10) -> Motion {
        Motion([Key(a, move: up, hold: bottom), Key(b, move: down, hold: top), Key(a.mirrored, move: up, hold: bottom), Key(b.mirrored, move: down, hold: top)], props: props, yaw: yaw, pitch: pitch, cover: 1)
    }
    /// 静止支撑：只有轻微起伏
    static func hold(_ pose: Pose, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10) -> Motion {
        let breathe = pose.with { $0.bend += 1.5; $0.hip.y += 0.004 }
        return Motion([Key(pose, move: 1.6), Key(breathe, move: 1.6)], props: props, yaw: yaw, pitch: pitch)
    }

    func closeUp(_ bones: [Bone], margin: Float, thumb: Bool = true) -> Motion {
        var m = self
        m.close = (bones, margin, thumb)
        return m
    }

    /// 循环进行到哪了
    struct Moment {
        /// 整个循环的进度，0...1
        var phase: Float = 0
        /// 正从第 key 个姿势走向下一个，走了多少（0...1，匀速）
        var key = 0, progress: Float = 0
    }

    func moment(at time: Float) -> Moment {
        guard keys.count > 1, duration > 0 else { return Moment() }
        var t = time.truncatingRemainder(dividingBy: duration)
        if t < 0 { t += duration }
        let phase = t / duration
        for i in keys.indices {
            if t <= keys[i].hold { return Moment(phase: phase, key: i) }
            t -= keys[i].hold
            if t <= keys[i].move { return Moment(phase: phase, key: i, progress: t / max(keys[i].move, 0.001)) }
            t -= keys[i].move
        }
        return Moment()
    }

    func pose(at time: Float) -> Pose {
        let m = moment(at: time), n = keys.count, i = m.key, u = m.progress
        if u == 0 { return keys[i].pose }
        if smooth { return Motion.curve(keys[(i + n - 1) % n].pose, keys[i].pose, keys[(i + 1) % n].pose, keys[(i + 2) % n].pose, u) }
        return Pose.mix(keys[i].pose, keys[(i + 1) % n].pose, u * u * (3 - 2 * u))
    }

    /// 第 i 个关键姿势出现的时刻
    func time(ofKey i: Int) -> Float { keys[..<i].reduce(0) { $0 + $1.move + $1.hold } }

    /// 过四个姿势的平滑曲线（Catmull-Rom）
    private static func curve(_ a: Pose, _ b: Pose, _ c: Pose, _ d: Pose, _ t: Float) -> Pose {
        let bc = Pose.mix(b, c, t)
        return .mix(.mix(.mix(a, b, t + 1), bc, (t + 1) / 2), .mix(bc, .mix(c, d, t - 1), t / 2), t)
    }

    /// 同一条胳膊（腿）在各个姿势里写法不一致时，统一换算成世界坐标，才能插值
    private static func unified(_ keys: [Key]) -> [Key] {
        var keys = keys
        for side in Side.allCases {
            let i = side.rawValue, s = side.sign
            if !keys.allSatisfy({ $0.pose.arms[i].sameKind(as: keys[0].pose.arms[i]) }) {
                let flat = keys.contains { if case .flat = $0.pose.arms[i].grip { true } else { false } }
                for k in keys.indices {
                    let sk = Skeleton(keys[k].pose), hand = sk[.hand.on(side)]
                    let p = flat ? hand.p : sk.grip(side).p, elbow = -sk[.upperArm.on(side)].q.act(.forward)
                    func own(_ v: V3) -> V3 { V3(v.x * s, v.y, v.z) }
                    keys[k].pose.arms[i].reach = .to(own(p), elbow: own(elbow), .world)
                    keys[k].pose.arms[i].grip = flat ? .flat(fingers: own(hand.q.act(.down)), back: own(hand.q.act(.out) * s)) : .thumb(own(hand.q.act(.forward)))
                    if flat { keys[k].pose.arms[i].wrist = 0 }
                }
            }
            if !keys.allSatisfy({ $0.pose.legs[i].sameKind(as: keys[0].pose.legs[i]) }) {
                for k in keys.indices {
                    let sk = Skeleton(keys[k].pose), foot = sk[.foot.on(side)], f = foot.q.act(.forward), knee = sk[.thigh.on(side)].q.act(.forward)
                    keys[k].pose.legs[i].reach = .ankle(V3(foot.p.x * s, foot.p.y, foot.p.z), pitch: asin(min(1, max(-1, f.y))) * 180 / .pi, turn: atan2(f.x * s, f.z) * 180 / .pi, knee: V3(knee.x * s, knee.y, knee.z))
                }
            }
        }
        return keys
    }
}

// MARK: - 器械

struct Prop {
    enum Shape {
        /// 长宽高，round 为圆角
        case box(V3, round: Float)
        /// 沿 X 轴的圆柱
        case tube(radius: Float, length: Float)
        case ball(Float)
        /// 连接两个点的绳索或杆件，每帧重新摆放
        case link(from: End, to: End, radius: Float)
    }
    enum Tint: UInt8 { case frame = 64, pad, metal, plate, rope, floor }
    /// 跟着谁动
    enum Anchor {
        case world
        case bone(Bone)
        /// 两手连线：X 轴从右手指向左手，原点在中间
        case hands
        /// 单手握点：Z 轴沿握杆（大拇指方向），-Y 沿前臂往外
        case grip(Side)
    }
    /// 不靠人带、自己循环运动的部分
    enum Drive {
        case still
        /// 每个循环绕 axis 转几圈（整数），around 是转轴经过的点
        case spin(V3, around: V3, turns: Float)
        /// 传送带：每个循环走 steps 格，每格 step。零件按 step 等距排开，走完一格跳回来，看上去就是连续的
        case slide(V3, steps: Float)
        /// 在手里翻转（壶铃）：每个关键姿势绕握杆转到多少度
        case tilt([Float])
    }
    enum End {
        case world(Float, Float, Float)
        case on(Anchor, V3)
        static func grip(_ side: Side) -> End { .on(.grip(side), .zero) }
        static let hands = End.on(.hands, .zero)
    }

    var shape: Shape
    var tint: Tint
    var anchor: Anchor = .world
    var at: V3 = .zero
    var turn: Quat = .one
    /// 取景时是否把它算进画面
    var framed = true
    var drive = Drive.still

    static func box(_ size: V3, at: V3, turn: Quat = .one, round: Float = 0.01, _ tint: Tint = .frame, on anchor: Anchor = .world, framed: Bool = true) -> Prop {
        Prop(shape: .box(size, round: round), tint: tint, anchor: anchor, at: at, turn: turn, framed: framed)
    }
    /// turn 不写时沿 X 轴
    static func tube(_ radius: Float, _ length: Float, at: V3, turn: Quat = .one, _ tint: Tint = .metal, on anchor: Anchor = .world, framed: Bool = true) -> Prop {
        Prop(shape: .tube(radius: radius, length: length), tint: tint, anchor: anchor, at: at, turn: turn, framed: framed)
    }
    static func ball(_ radius: Float, at: V3, _ tint: Tint = .plate, on anchor: Anchor = .world) -> Prop { Prop(shape: .ball(radius), tint: tint, anchor: anchor, at: at) }
    static func link(_ a: End, _ b: End, _ radius: Float = 0.005, _ tint: Tint = .rope) -> Prop { Prop(shape: .link(from: a, to: b, radius: radius), tint: tint, framed: false) }
    /// 两点之间的固定杆件
    static func beam(_ a: V3, _ b: V3, _ radius: Float = 0.022, _ tint: Tint = .frame, framed: Bool = true) -> Prop {
        let d = b - a
        return tube(radius, simd_length(d), at: (a + b) / 2, turn: Prop.along(d), tint, framed: framed)
    }
    /// 把 X 轴转到 d 方向
    static func along(_ d: V3) -> Quat {
        let n = d.unit(or: .out)
        return n.x < -0.9999 ? .y(180) : Quat(from: .out, to: n)
    }
}

extension Prop.Anchor {
    func frame(_ s: Skeleton) -> Frame {
        switch self {
        case .world: return Frame()
        case let .bone(b): return s[b]
        case let .grip(side): return s.grip(side)
        case .hands:
            let l = s.grip(.left).p, r = s.grip(.right).p, x = (l - r).unit(or: .out)
            // 竖直方向尽量保持朝上；两手一上一下时改用朝前
            let up = abs(x.y) > 0.95 ? V3.forward.perp(to: x) : V3.up.perp(to: x)
            return Frame(q: Quat(y: up, z: simd_cross(x, up)), p: (l + r) / 2)
        }
    }
}

extension Prop.End {
    func point(_ s: Skeleton) -> V3 {
        switch self {
        case let .world(x, y, z): V3(x, y, z)
        case let .on(anchor, offset): anchor.frame(s).point(offset)
        }
    }
}

extension Prop {
    func matrix(_ s: Skeleton, at moment: Motion.Moment = .init()) -> simd_float4x4 {
        if case let .link(a, b, _) = shape {
            // 单位长度的圆柱，沿 X 拉伸
            let from = a.point(s), d = b.point(s) - from
            return Frame(q: Prop.along(d), p: from + d / 2).matrix * simd_float4x4(diagonal: SIMD4(max(simd_length(d), 0.001), 1, 1, 1))
        }
        let f = anchor.frame(s)
        switch drive {
        case .still: return Frame(q: f.q * turn, p: f.point(at)).matrix
        case let .spin(axis, around, turns):
            let q = Quat(angle: moment.phase * turns * 2 * .pi, axis: axis)
            return Frame(q: f.q * q * turn, p: f.point(around + q.act(at - around))).matrix
        case let .slide(step, steps):
            let u = moment.phase * steps
            return Frame(q: f.q * turn, p: f.point(at + step * (u - u.rounded(.down)))).matrix
        case let .tilt(angles):
            let u = moment.progress, q = Quat.z(lerp(angles[moment.key % angles.count], angles[(moment.key + 1) % angles.count], u * u * (3 - 2 * u)))
            return Frame(q: f.q * q * turn, p: f.point(q.act(at))).matrix
        }
    }
    /// 取景用的角点（自己的坐标系）
    var corners: [V3] {
        let h: V3 = switch shape {
        case let .box(size, _): size / 2
        case let .tube(r, l): V3(l / 2, r, r)
        case let .ball(r): V3(r, r, r)
        case .link: .zero
        }
        return (0..<8).map { V3($0 & 1 == 0 ? h.x : -h.x, $0 & 2 == 0 ? h.y : -h.y, $0 & 4 == 0 ? h.z : -h.z) }
    }
}
