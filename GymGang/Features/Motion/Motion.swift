import Foundation
import simd

/// 一个动作的完整示范：关键姿势 + 器械 + 机位
struct Motion {
    /// 走向下一个姿势时的快慢。lift：发力，起步快、到顶收住；lower：放下，慢慢松、匀速、轻轻停；even：两头一样
    enum Pace { case lift, lower, even }

    struct Key {
        var pose: Pose
        /// 从这个姿势走到下一个姿势用几秒
        var move: Float
        /// 在这个姿势停几秒
        var hold: Float
        var pace: Pace
        /// 这个姿势有多用力，0...1，练到的肌肉跟着亮一点、鼓一点。不写就按封面那个姿势最用力来估
        var effort: Float?
        init(_ pose: Pose, move: Float = 1, hold: Float = 0, _ pace: Pace = .even, effort: Float? = nil) { (self.pose, self.move, self.hold, self.pace, self.effort) = (pose, move, hold, pace, effort) }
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
    /// 游泳没有地面，不画影子
    var hasGround = true
    let duration: Float
    /// 每个关键姿势的数字；连续动作还有经过它时每秒变多少
    private let numbers: [Pose.Numbers], speeds: [Pose.Numbers]
    /// 一个循环呼吸几次
    private let breaths: Float

    init(_ keys: [Key], props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, smooth: Bool = false, cover: Int = 0) {
        let cover = min(cover, keys.count - 1)
        var keys = Motion.unified(keys)
        for i in keys.indices where keys[i].effort == nil { keys[i].effort = smooth ? 0.5 : i == cover ? 1 : 0.15 }
        self.keys = keys
        (self.yaw, self.pitch, self.smooth, self.cover) = (yaw, pitch, smooth, cover)
        duration = keys.reduce(0) { $0 + $1.move + $1.hold }
        breaths = max(1, (duration / 4).rounded())
        numbers = keys.map(\.pose.numbers)
        speeds = smooth ? Motion.speeds(keys, numbers) : []
        // 配重片从最低处量起，绳子拉出多少就升多少
        let skeletons = props.contains { if case .lift = $0.drive { true } else { false } } ? keys.map { Skeleton($0.pose) } : []
        self.props = props.map { prop in
            var p = prop
            switch prop.drive {
            case let .lift(a, b, ratio, _): p.drive = .lift(a, b, ratio: ratio, rest: skeletons.map { simd_distance(a.point($0), b.point($0)) }.min() ?? 0)
            case let .tilt(angles, axis, around, _) where smooth:
                // 连续动作里，转角经过每个姿势时也不停顿
                let v = Motion.speeds(keys, angles.map { Pose.Numbers(repeating: $0) })
                p.drive = .tilt(angles, axis: axis, around: around, speeds: keys.indices.map { SIMD2(v[$0][0], v[($0 + 1) % keys.count][0]) * keys[$0].move })
            default: break
            }
            return p
        }
    }

    /// 沿 f 走一程，u 从 0 到 1，中间取 n 个点。终点不在里面，由下一程接上。effort 是这一程两头各多用力
    static func path(_ seconds: Float, hold: Float = 0, _ pace: Pace = .even, n: Int = 5, effort: (Float, Float) = (0.5, 0.5), _ f: (Float) -> Pose) -> [Key] {
        (0..<n).map { i in
            let u = ease(Float(i) / Float(n), pace)
            return Key(f(u), move: seconds / Float(n), hold: i == 0 ? hold : 0, effort: lerp(effort.0, effort.1, u))
        }
    }
    /// 沿 f 从 0 走到 1 再原路回来。中间多取几个点：摇臂的弧线、杠铃的竖直线、踩实的脚，在半路才不会偏。
    /// out、back 是去和回用几秒，start、end 是两头停几秒；lifts：去的时候是发力（推、拉），否则是放下（下蹲）。cover 是封面用哪一处，0 起始、1 另一头，中间按去程算
    static func sweep(out: Float = 0.95, back: Float = 1.65, start: Float = 0.2, end: Float = 0.35, lifts: Bool = true, n: Int = 5, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Float = 1, _ f: (Float) -> Pose) -> Motion {
        Motion(path(out, hold: start, lifts ? .lift : .lower, n: n, effort: (0.2, 1), f) + path(back, hold: end, lifts ? .lower : .lift, n: n, effort: (1, 0.2)) { f(1 - $0) },
               props: props, yaw: yaw, pitch: pitch, smooth: true, cover: Int((cover * Float(n)).rounded()))
    }

    /// 一个周期均匀取 n 个姿势，首尾相接。f 的参数从 0 到 1
    static func loop(_ seconds: Float, keys n: Int = 16, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Int = 0, effort: (Float) -> Float = { _ in 0.5 }, _ f: (Float) -> Pose) -> Motion {
        Motion((0..<n).map { let t = Float($0) / Float(n); return Key(f(t), move: seconds / Float(n), effort: effort(t)) }, props: props, yaw: yaw, pitch: pitch, smooth: true, cover: cover)
    }

    /// 最常见的一上一下。a 起始姿势，b 发力到顶的姿势
    static func rep(_ a: Pose, _ b: Pose, up: Float = 0.95, down: Float = 1.65, top: Float = 0.35, bottom: Float = 0.2, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Int = 1) -> Motion {
        Motion([Key(a, move: up, hold: bottom, .lift, effort: 0.15), Key(b, move: down, hold: top, .lower, effort: 1)], props: props, yaw: yaw, pitch: pitch, cover: cover)
    }
    /// 左右交替：a → b → a → b 的镜像
    static func alternating(_ a: Pose, _ b: Pose, up: Float = 0.8, down: Float = 1.05, top: Float = 0.2, bottom: Float = 0.1, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10) -> Motion {
        Motion([Key(a, move: up, hold: bottom, .lift, effort: 0.2), Key(b, move: down, hold: top, .lower, effort: 1), Key(a.mirrored, move: up, hold: bottom, .lift, effort: 0.2), Key(b.mirrored, move: down, hold: top, .lower, effort: 1)],
               props: props, yaw: yaw, pitch: pitch, cover: 1)
    }
    /// 静止支撑：只有呼吸带起的轻微起伏
    static func hold(_ pose: Pose, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10) -> Motion {
        let breathe = pose.with { $0.bend += 1.2; $0.hip.y += 0.004 }
        return Motion([Key(pose, move: 1.5, effort: 0.6), Key(breathe, move: 1.9, effort: 0.8)], props: props, yaw: yaw, pitch: pitch)
    }

    /// 每个姿势再改一下。u 是走到哪了，0 起始、1 另一头（sweep、rep 才有意义）
    func mapPoses(_ change: (Pose, Float) -> Pose) -> Motion {
        let n = keys.count / 2
        var k = keys
        for i in k.indices { k[i].pose = change(k[i].pose, i <= n ? Motion.ease(Float(i) / Float(n), .lift) : 1 - Motion.ease(Float(i - n) / Float(n), .lower)) }
        var m = Motion(k, props: props, yaw: yaw, pitch: pitch, smooth: smooth, cover: cover)
        (m.close, m.hasGround) = (close, hasGround)
        return m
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
        /// 正从第 key 个姿势走向下一个，时间过了多少、动作走了多少（都是 0...1）
        var key = 0, progress: Float = 0, amount: Float = 0
    }

    func moment(at time: Float) -> Moment {
        guard keys.count > 1, duration > 0 else { return Moment() }
        var t = time.truncatingRemainder(dividingBy: duration)
        if t < 0 { t += duration }
        let phase = t / duration
        for i in keys.indices {
            if t <= keys[i].hold { return Moment(phase: phase, key: i) }
            t -= keys[i].hold
            if t <= keys[i].move {
                let u = t / max(keys[i].move, 0.001)
                return Moment(phase: phase, key: i, progress: u, amount: Motion.ease(u, smooth ? .even : keys[i].pace))
            }
            t -= keys[i].move
        }
        return Moment()
    }

    func pose(at time: Float) -> Pose {
        let m = moment(at: time), i = m.key, next = (i + 1) % keys.count, u = m.progress
        var n = numbers[i]
        if u > 0, smooth {
            // 每个姿势处的速度接得上，时间长短不一也不会顿一下
            let d = keys[i].move, u2 = u * u, u3 = u2 * u
            n = n * (2 * u3 - 3 * u2 + 1) + numbers[next] * (3 * u2 - 2 * u3) + speeds[i] * ((u3 - 2 * u2 + u) * d) + speeds[next] * ((u3 - u2) * d)
        } else if u > 0 {
            let change = numbers[next] - n
            n += change * m.amount
            // 肩胛带头：发力时先收，放下时最后松
            let lead = keys[i].pace == .lift ? Motion.ease(min(1, u * 1.35), .lift) : keys[i].pace == .lower ? Motion.ease(max(0, u * 1.35 - 0.35), .lower) : m.amount
            for k in Pose.scapula { n[k] = numbers[i][k] + change[k] * lead }
        }
        // 呼吸和重心：吸气时胸口微微抬起，身体有几毫米的晃动
        let turn = m.phase * 2 * .pi, breath = breath(at: m)
        n[0] += 0.0022 * sin(turn)
        n[10] += 0.0022 * breath
        n[6] -= 0.5 * breath
        n[9] += 0.6 * breath + 0.4 * sin(turn + 1)
        n[8] += 0.25 * sin(turn)
        return keys[i].pose.with(n)
    }

    /// 吸了多少气，0...1
    /// 循环很短的动作（跳绳）一圈就要呼吸一次，幅度跟着减小，不然像在抖
    func breath(at m: Moment) -> Float { (0.5 + 0.5 * cos((m.phase * breaths - 0.05) * 2 * .pi)) * min(1, duration / 2.5) }

    /// 有多用力，0...1
    func effort(at m: Moment) -> Float {
        let a = keys[m.key].effort ?? 0, b = keys[(m.key + 1) % keys.count].effort ?? 0
        // 发力一开始就绷紧，放下时慢慢松
        return a < b ? lerp(a, b, 1 - (1 - m.progress) * (1 - m.progress)) : lerp(a, b, m.progress * m.progress)
    }

    /// 第 i 个关键姿势出现的时刻
    func time(ofKey i: Int) -> Float { keys[..<i].reduce(0) { $0 + $1.move + $1.hold } }

    static func ease(_ u: Float, _ pace: Pace) -> Float {
        switch pace {
        case .even: return u * u * (3 - 2 * u)
        case .lift:
            let w = u + 0.22 * u * (1 - u)
            return w * w * w * (w * (w * 6 - 15) + 10)
        case .lower:
            // 前 35% 加速、后 35% 减速，中间匀速
            let a: Float = 0.35, top = 1 / (1 - a)
            func ramp(_ x: Float) -> Float { let r = x / a; return top * a * r * r * r * (1 - r / 2) }
            return u < a ? ramp(u) : u > 1 - a ? 1 - ramp(1 - u) : top * (u - a / 2)
        }
    }

    /// 经过每个姿势时每秒变多少。某个数到了最高或最低点、或者在那里停一下，就是 0，所以踩住的脚不会滑，也不会冲过头
    private static func speeds(_ keys: [Key], _ numbers: [Pose.Numbers]) -> [Pose.Numbers] {
        let n = keys.count
        return keys.indices.map { i in
            guard keys[i].hold == 0 else { return .zero }
            let last = (i + n - 1) % n, h0 = max(keys[last].move, 0.001), h1 = max(keys[i].move, 0.001)
            let a = (numbers[i] - numbers[last]) / h0, b = (numbers[(i + 1) % n] - numbers[i]) / h1
            var v = Pose.Numbers.zero
            for k in 0..<v.scalarCount where a[k] * b[k] > 0 { v[k] = 3 * (h0 + h1) / ((2 * h1 + h0) / a[k] + (h1 + 2 * h0) / b[k]) }
            return v
        }
    }

    /// 同一条胳膊（腿）在各个姿势里写法不一致时，统一换算成世界坐标，才能插值
    private static func unified(_ keys: [Key]) -> [Key] {
        var keys = keys
        for side in Side.allCases {
            let i = side.rawValue, s = side.sign
            // 有的姿势写了手臂弯多少，其余的照实际弯度补上
            if keys.contains(where: { $0.pose.arms[i].bend != nil }) {
                for k in keys.indices where keys[k].pose.arms[i].bend == nil {
                    let sk = Skeleton(keys[k].pose)
                    keys[k].pose.arms[i].bend = sk.elbowAngle(side)
                }
            }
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

// MARK: - 写动作用的小工具

func both(_ arm: Arm) -> [Arm] { [arm, arm] }

/// 平滑地经过 values 各点，不冲过头。at 是每个点在 u 的哪里，不写就均匀分开
func track(_ u: Float, _ values: [Float], at: [Float]? = nil) -> Float {
    let n = values.count, x = at ?? (0..<n).map { Float($0) / Float(n - 1) }
    guard u > x[0] else { return values[0] }
    guard u < x[n - 1] else { return values[n - 1] }
    let i = x.lastIndex { $0 <= u }!, h = x[i + 1] - x[i], t = (u - x[i]) / h
    func slope(_ k: Int) -> Float { (values[k + 1] - values[k]) / (x[k + 1] - x[k]) }
    /// 两边的坡度取调和平均；到了最高、最低点就是 0
    func tangent(_ k: Int) -> Float {
        if k == 0 { return slope(0) }
        if k == n - 1 { return slope(n - 2) }
        let a = slope(k - 1), b = slope(k), h0 = x[k] - x[k - 1], h1 = x[k + 1] - x[k]
        return a * b > 0 ? 3 * (h0 + h1) / ((2 * h1 + h0) / a + (h1 + 2 * h0) / b) : 0
    }
    let t2 = t * t, t3 = t2 * t
    return values[i] * (2 * t3 - 3 * t2 + 1) + values[i + 1] * (3 * t2 - 2 * t3) + (tangent(i) * (t3 - 2 * t2 + t) + tangent(i + 1) * (t3 - t2)) * h
}
/// 0 → 1，只在 a 到 b 这一段里动，两头缓
func ramp(_ u: Float, _ a: Float, _ b: Float) -> Float { let t = min(1, max(0, (u - a) / (b - a))); return t * t * (3 - 2 * t) }

extension Pose {
    /// 在 range 里找一个数，让 f 给出的姿势里某个角度正好是 deg。默认看左肘：胳膊伸到几乎直、手又正好够到
    static func fit(_ deg: Float, _ range: ClosedRange<Float>, _ angle: (Skeleton) -> Float = { $0.elbowAngle(.left) }, _ f: (Float) -> Pose) -> Pose {
        var (a, b) = (range.lowerBound, range.upperBound)
        let rises = angle(Skeleton(f(b))) > angle(Skeleton(f(a)))
        for _ in 0..<18 {
            let m = (a + b) / 2
            if (angle(Skeleton(f(m))) < deg) == rises { a = m } else { b = m }
        }
        return f((a + b) / 2)
    }
    func with(arms: Arm, right: Arm? = nil) -> Pose { with { $0.arms = [arms, right ?? arms] } }
    func with(legs: Leg, right: Leg? = nil) -> Pose { with { $0.legs = [legs, right ?? legs] } }

    func with(shrug: Float, reach: Float? = nil) -> Pose { with { $0.shrug = shrug; $0.reach = reach ?? $0.reach } }

    /// 左肩关节
    var shoulder: V3 { Skeleton(self)[.clavicle].p }
    /// 躯干前表面附近的一点：从髋往头 s 米，离脊柱线往前 d 米
    func torso(_ s: Float, _ d: Float, x: Float = 0) -> V3 { Skeleton(self)[.chest].point(V3(x, s - Body.lumbarY - Body.chestY, d)) }
    /// 平移整个人，让某根骨头落在指定的高度和前后位置
    func pinned(_ bone: Bone, y: Float, z: Float) -> Pose {
        let p = Skeleton(self)[bone].p
        return with { $0.hip += V3(0, y - p.y, z - p.z) }
    }

    /// 两臂从肩上垂直垂下，手离中线 x。拿哑铃时用
    func hanging(_ x: Float, z: Float = 0, elbow: V3 = .back, bend: Float = 7, _ grip: Arm.Grip = .thumb(.forward)) -> Arm {
        let s = shoulder
        return Arm.to(x, s.y - 0.6, s.z + z, elbow: elbow, grip).straight(bend)
    }
    /// 身体不动，胳膊几乎伸直够到 (x, z) 这条竖线上。up：手在肩的上方
    func reaching(_ x: Float, _ z: Float, up: Bool = false, elbow: V3 = V3(0.4, 0, -1), bend: Float = 7, _ grip: Arm.Grip = .thumb(.inward)) -> Arm {
        let s = shoulder
        return Pose.fit(bend, up ? s.y + 0.30...s.y + 0.66 : s.y - 0.66...s.y - 0.30) { with(arms: .to(x, $0, z, elbow: elbow, grip)) }.arms[0]
    }
    /// 握点不动，整个人上下挪到胳膊几乎伸直。below：人吊在握点下面
    func holding(_ x: Float, _ y: Float, _ z: Float, below: Bool = false, elbow: V3 = V3(0.4, 0, -1), bend: Float = 7, _ grip: Arm.Grip = .thumb(.inward)) -> Pose {
        let p = with(arms: .to(x, y, z, elbow: elbow, grip)), h = p.hip.y - p.shoulder.y + y
        return Pose.fit(bend, below ? h - 0.66...h - 0.30 : h + 0.30...h + 0.66) { v in p.with { $0.hip.y = v } }
    }
}

/// 绕左右方向的轴走的一段圆弧，给摇臂式器械用：手（或脚）和机器走同一条弧，摇臂才不用伸缩
struct Swing {
    let center: V3, radius: Float
    private let from: Float, sweep: Float

    /// 经过 a、b 两点。pivot：转轴离两点连线多远，正数在行进方向的左手边（从 a 看向 b、人朝右时是上方）
    init(_ a: V3, _ b: V3, pivot: Float) {
        let d = b - a, normal = V3(0, d.z, -d.y).unit(), c = (a + b) / 2 + normal * pivot
        self.init(a, b, around: V3(0, c.y, c.z))
    }
    init(_ a: V3, _ b: V3, around c: V3) {
        func angle(_ p: V3) -> Float { atan2(p.y - c.y, p.z - c.z) }
        (center, radius, from) = (c, simd_length(SIMD2(a.y - c.y, a.z - c.z)), angle(a))
        sweep = remainder(angle(b) - angle(a), 2 * .pi)
    }
    /// 走到 u（0...1）时在哪
    func at(_ u: Float, x: Float = 0) -> V3 { let a = from + sweep * u; return V3(x, center.y + radius * sin(a), center.z + radius * cos(a)) }
    /// 起点在转轴的哪个方向（弧度，0 朝前、往上为正）
    var start: Float { from }
    /// 走到 u 时转过了多少度
    func turned(_ u: Float) -> Float { -sweep * u * 180 / .pi }
}

// MARK: - 器械

struct Prop {
    enum Shape {
        /// 长宽高，round 为圆角
        case box(V3, round: Float)
        /// 沿 X 轴的圆柱
        case tube(radius: Float, length: Float)
        case ball(Float)
        /// 绕 X 轴转一圈的零件：从 -X 到 +X 每个点是 (x, 半径)，拐角小于 40° 的地方是圆滑的
        case lathe([SIMD2<Float>])
        /// 杠铃片：中间和外圈厚、中间一圈凹进去。沿 X 轴
        case plate(radius: Float, width: Float)
        /// 沿着一串点弯过去的圆管
        case pipe([V3], radius: Float, closed: Bool)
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
        /// 握点，但 Y 轴朝着世界里的一点（滑轮），把手的三角环就总被绳子拉直
        case pulled(Side, V3)
        /// 两手中点，X 轴从右手指向左手，-Y 朝着远离 End 的方向。甩壶铃时壶身总在肩和手的延长线上
        indirect case hung(End)
        /// 摇臂：原点在转轴，X 轴沿 axis，Y 轴指向 to。装在上面的零件都是定长的，跟着一起转
        indirect case swing(V3, to: End, axis: V3 = .out)
    }
    /// 不靠人带、自己循环运动的部分
    enum Drive {
        case still
        /// 每个循环绕 axis 转几圈（整数），around 是转轴经过的点
        case spin(V3, around: V3, turns: Float)
        /// 传送带：每个循环走 steps 格，每格 step。零件按 step 等距排开，走完一格跳回来，看上去就是连续的
        case slide(V3, steps: Float)
        /// 每个关键姿势绕 axis 转到多少度，around 是转轴经过的点。壶铃在手里翻转、握力器合拢用它
        case tilt([Float], axis: V3 = .forward, around: V3 = .zero, speeds: [SIMD2<Float>] = [])
        /// 配重片：两点之间拉开多少，就升它的几倍。rest 由 Motion 算好
        indirect case lift(End, End, ratio: Float, rest: Float = 0)
    }
    enum End {
        case world(Float, Float, Float)
        case on(Anchor, V3)
        /// 自己起伏的点：平时在 V3，每个循环沿第二个 V3 来回一次，第三个数是晚多少个循环。战绳的波浪用它
        case wave(V3, V3, Float)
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
    static func lathe(_ profile: [SIMD2<Float>], at: V3 = .zero, turn: Quat = .one, _ tint: Tint = .plate, on anchor: Anchor = .world, framed: Bool = true) -> Prop {
        Prop(shape: .lathe(profile), tint: tint, anchor: anchor, at: at, turn: turn, framed: framed)
    }
    static func plate(_ radius: Float, _ width: Float, at: V3, turn: Quat = .one, _ tint: Tint = .plate, on anchor: Anchor = .world) -> Prop {
        Prop(shape: .plate(radius: radius, width: width), tint: tint, anchor: anchor, at: at, turn: turn)
    }
    static func pipe(_ points: [V3], _ radius: Float, at: V3 = .zero, turn: Quat = .one, closed: Bool = false, _ tint: Tint = .metal, on anchor: Anchor = .world, framed: Bool = true) -> Prop {
        Prop(shape: .pipe(points, radius: radius, closed: closed), tint: tint, anchor: anchor, at: at, turn: turn, framed: framed)
    }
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
        case let .pulled(side, target):
            let g = s.grip(side), z = g.q.act(.forward)
            return Frame(q: Quat(y: (target - g.p).perp(to: z, or: g.q.act(.down)), z: z), p: g.p)
        case let .swing(pivot, end, axis):
            let x = axis.unit(), y = (end.point(s) - pivot).perp(to: x, or: .up)
            return Frame(q: Quat(y: y, z: simd_cross(x, y)), p: pivot)
        case let .hung(end):
            let l = s.grip(.left).p, r = s.grip(.right).p, x = (l - r).unit(or: .out), y = (end.point(s) - (l + r) / 2).perp(to: x, or: .up)
            return Frame(q: Quat(y: y, z: simd_cross(x, y)), p: (l + r) / 2)
        case .hands:
            let l = s.grip(.left).p, r = s.grip(.right).p, x = (l - r).unit(or: .out)
            // 竖直方向尽量保持朝上；两手一上一下时改用朝前
            let up = abs(x.y) > 0.95 ? V3.forward.perp(to: x) : V3.up.perp(to: x)
            return Frame(q: Quat(y: up, z: simd_cross(x, up)), p: (l + r) / 2)
        }
    }
}

extension Prop.End {
    func point(_ s: Skeleton, at moment: Motion.Moment = .init()) -> V3 {
        switch self {
        case let .world(x, y, z): V3(x, y, z)
        case let .wave(p, d, late): p + d * cos((moment.phase - late) * 2 * .pi)
        case let .on(anchor, offset): anchor.frame(s).point(offset)
        }
    }
}

extension Prop {
    func matrix(_ s: Skeleton, at moment: Motion.Moment = .init()) -> simd_float4x4 {
        if case let .link(a, b, _) = shape {
            // 单位长度的圆柱，沿 X 拉伸
            let from = a.point(s, at: moment), d = b.point(s, at: moment) - from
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
        case let .tilt(angles, axis, around, speeds):
            let i = moment.key % angles.count, a = angles[i], b = angles[(i + 1) % angles.count]
            var deg = lerp(a, b, moment.amount)
            if !speeds.isEmpty {
                let u = moment.progress, u2 = u * u, u3 = u2 * u
                deg = a * (2 * u3 - 3 * u2 + 1) + b * (3 * u2 - 2 * u3) + speeds[i].x * (u3 - 2 * u2 + u) + speeds[i].y * (u3 - u2)
            }
            let q = Quat(angle: deg.rad, axis: axis)
            return Frame(q: f.q * q * turn, p: f.point(around + q.act(at - around))).matrix
        case let .lift(a, b, ratio, rest): return Frame(q: f.q * turn, p: f.point(at) + V3(0, max(0, simd_distance(a.point(s), b.point(s)) - rest) * ratio, 0)).matrix
        }
    }
    /// 取景用的角点（自己的坐标系）
    var corners: [V3] {
        let h: V3 = switch shape {
        case let .box(size, _): size / 2
        case let .tube(r, l): V3(l / 2, r, r)
        case let .ball(r): V3(r, r, r)
        case let .lathe(p): V3(p.map { abs($0.x) }.max() ?? 0, p.map(\.y).max() ?? 0, p.map(\.y).max() ?? 0)
        case let .plate(r, w): V3(w / 2, r, r)
        case let .pipe(p, r, _): p.reduce(V3.zero) { simd_max($0, simd_abs($1)) } + r
        case .link: .zero
        }
        return (0..<8).map { V3($0 & 1 == 0 ? h.x : -h.x, $0 & 2 == 0 ? h.y : -h.y, $0 & 4 == 0 ? h.z : -h.z) }
    }
}
