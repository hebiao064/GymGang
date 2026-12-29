import Foundation
import simd
#if !LAB
@testable import GymGang
#endif

// 动作示范的自动检查。MotionTests 对全部动作跑一遍，Tools/Motion/preview.sh 出图前也跑，规则只有这一份。
// 量的是真正画出来的样子：皮肤上的点、器械的外形，不只是骨头。

struct MotionCheck {
    /// 检查出来的一处问题：哪一秒、是什么、多严重（厘米或度）
    struct Problem: CustomStringConvertible {
        let rule: Rule, time: Float, detail: String, amount: Float
        var description: String { "\(rule.rawValue) @\(String(format: "%.2f", time))s \(detail)" }
    }
    enum Rule: String, CaseIterable { case reach = "够不到", slide = "脚滑", grip = "手离开器械", gripSlide = "手在杠上滑", rigid = "硬杆伸缩", ground = "穿地", inside = "穿进器械", body = "身体相碰", joint = "关节角度", jump = "跳帧", seam = "首尾不接" }

    /// 左半边、右半边的皮肤。level：用哪一档，越大越粗越快
    final class Skin {
        struct Point { let p: V3, joints: [(Int, Float)], main: Bone }
        let body: [Point], fists: [[Point]], open: [[Point]]
        let bind = Skeleton.bind.bones.map { $0.matrix.inverse }

        init(_ mesh: MotionBody, level: Int) {
            func points(_ range: Range<Int>) -> [Point] {
                Set(mesh.mesh.indices[range]).sorted().map { i in
                    let v = mesh.mesh.vertices[Int(i)], j = [(v.joints.0, v.weights.0), (v.joints.1, v.weights.1), (v.joints.2, v.weights.2), (v.joints.3, v.weights.3)].filter { $0.1 > 0 }.map { (Int($0.0), Float($0.1) / 255) }
                    return Point(p: V3(Float(v.x), Float(v.y), Float(v.z)) / 16000, joints: j, main: Bone(rawValue: j.max { $0.1 < $1.1 }!.0)!)
                }
            }
            body = points(mesh.body[level])
            fists = mesh.fists.map { points($0[level]) }
            open = mesh.openHands.map { points($0[level]) }
        }

        func posed(_ s: Skeleton, _ pose: Pose) -> [(p: V3, bone: Bone)] {
            let m = zip(s.bones, bind).enumerated().map { i, pair -> simd_float4x4 in
                let k = s.fullness(Bone(rawValue: i)!)
                return pair.0.matrix * simd_float4x4(diagonal: SIMD4(k, k, k, 1)) * pair.1
            }
            return (body + (0..<2).flatMap { pose.arms[$0].open ? open[$0] : fists[$0] }).map { v in
                var q = SIMD4<Float>.zero
                for (j, w) in v.joints { q += m[j] * SIMD4(v.p, 1) * w }
                return (V3(q.x, q.y, q.z), v.main)
            }
        }
    }

    /// 已经知道、特意这样的：动作编号 → 不查的规则
    static let allowed: [String: Set<Rule>] = [
        // 双手抱胸、抱头、合掌夹片，手本来就贴着自己
        "sit_up": [.body], "back_extension": [.body], "back_extension_machine": [.body], "crunch": [.body], "bicycle_crunch": [.body], "goblet_squat": [.body], "sissy_squat": [.body],
        // 手指的模型不会动，合拢的是握力器
        "gripper": [.grip],
        // 手垫在头下面
        "side_leg_raise": [.body], "clamshell": [.body],
    ]

    let key: String, motion: Motion
    private(set) var problems: [Problem] = []

    static func run(_ key: String, _ motion: Motion, skin: Skin, shots: Int = 16) -> [Problem] {
        var c = MotionCheck(key: key, motion: motion)
        c.checkFrames(skin)
        c.checkShots(skin, shots)
        let skipped = allowed[key] ?? []
        // 同一种问题只留最严重的一处
        return Dictionary(grouping: c.problems.filter { !skipped.contains($0.rule) }, by: \.rule).values.compactMap { $0.max { $0.amount < $1.amount } }.sorted { $0.amount > $1.amount }
    }
    private init(key: String, motion: Motion) { (self.key, self.motion) = (key, motion) }

    private mutating func add(_ rule: Rule, _ time: Float, _ amount: Float, _ detail: String) { problems.append(Problem(rule: rule, time: time, detail: detail, amount: amount)) }
    private static func cm(_ v: Float) -> String { String(format: "%.1f cm", v * 100) }

    // MARK: 逐帧看骨头和器械

    private mutating func checkFrames(_ skin: Skin) {
        let frames = max(8, Int((motion.duration * 60).rounded(.up))), step = motion.duration / Float(frames)
        var last: Skeleton?, lastSoles: [[(V3, Ground)]] = [], drift = [[Float]](repeating: [0, 0, 0], count: 2), from = [[V3]](repeating: [.zero, .zero, .zero], count: 2)
        var lastRests: [Rest] = [], rested = [V3](repeating: .zero, count: 6)
        // 跑道、跑带自己在往后走
        let track = motion.props.first(where: isBelt).map { velocity($0) } ?? .zero
        let rods = motion.props.indices.filter { if case .link = motion.props[$0].shape { motion.props[$0].tint != .rope } else { false } }
        var lengths = [(Float, Float)](repeating: (.infinity, 0), count: motion.props.count), gripped = [Range<Float>?](repeating: nil, count: 2)
        var hands: [(time: Float, near: [(distance: Float, angle: Float, along: Float, prop: Int)?])] = []
        for i in 0...frames {
            let t = step * Float(i), pose = motion.pose(at: i == frames ? 0 : t), s = Skeleton(pose), moment = motion.moment(at: i == frames ? 0 : t)
            if s.miss.max()! > 0.004 { add(.reach, t, s.miss.max()!, "\(["左手", "右手", "左脚", "右脚"][s.miss.firstIndex(of: s.miss.max()!)!])差 \(Self.cm(s.miss.max()!))") }
            checkJoints(s, pose, t)

            // 皮肤会不会翻面：每根骨头 1/60 秒里转多少、挪多少
            if let last {
                for b in Bone.allCases {
                    let turn = 2 * acos(min(1, abs(simd_dot(last[b].q.vector, s[b].q.vector)))) * 180 / .pi, move = simd_distance(last[b].p, s[b].p)
                    if turn > 24 { add(i == frames ? .seam : .jump, t, turn / 100, "\(b) 一帧转 \(Int(turn))°") }
                    if move > 0.115 { add(i == frames ? .seam : .jump, t, move, "\(b) 一帧挪 \(Self.cm(move))") }
                }
            }

            // 脚跟、前脚掌、脚尖：踩着的时候不能在地上蹭
            let soles = Side.allCases.map { side -> [(V3, Ground)] in
                let f = s[.foot.on(side)], toe = s[.toes.on(side)]
                return [f.point(V3(0, -Body.ankle, -0.055)), toe.point(V3(0, -0.025, 0)), toe.point(V3(0, -0.025, 0.05))].map { ($0, support(under: $0, s, moment, track)) }
            }
            if let last, !lastSoles.isEmpty {
                _ = last
                for side in 0..<2 { for k in 0..<3 {
                    let (a, ha) = lastSoles[side][k], (b, hb) = soles[side][k]
                    if a.y - ha.height < 0.012, b.y - hb.height < 0.012 {
                        let d = b - a - hb.velocity * step
                        from[side][k] += V3(d.x, 0, d.z)
                        drift[side][k] = simd_length(from[side][k])
                        // 以前脚掌为轴转脚尖，不算滑
                        if k == 2, drift[side][1] < 0.012, soles[side][1].0.y - soles[side][1].1.height < 0.012 { continue }
                        if drift[side][k] > 0.012 { add(.slide, t, drift[side][k], "\(side == 0 ? "左" : "右")脚\(["跟", "掌", "尖"][k])蹭了 \(Self.cm(drift[side][k]))") }
                    } else { (from[side][k], drift[side][k]) = (.zero, 0) }
                } }
            }
            lastSoles = soles

            // 细长的杠从皮肤的点中间穿过去时，上面按点查不出来：直接量杠到颈椎多远。脖子半径约六厘米，最近的动作离八厘米
            for (k, prop) in motion.props.enumerated() {
                guard case let .tube(r, length) = prop.shape, r < 0.026, length > 0.5 else { continue }
                let m = prop.matrix(s, at: moment), a = m * SIMD4(-length / 2, 0, 0, 1), b = m * SIMD4(length / 2, 0, 0, 1)
                let gap = Self.distance(V3(a.x, a.y, a.z), V3(b.x, b.y, b.z), s[.neck].p, s[.head].p) - r
                if gap < 0.065 { add(.inside, t, 0.065 - gap, "第 \(k) 个零件离颈椎只有 \(Self.cm(gap))") }
            }

            // 跪着的膝盖、撑地的手掌和手肘，压在地上的时候也不能挪
            let rests = Side.allCases.flatMap { side -> [Rest] in
                let n = side == .left ? "左" : "右", isOpen = pose.arms[side.rawValue].open
                func rest(_ name: String, _ p: V3, _ near: Float) -> Rest { Rest(name: n + name, p: p, ground: support(under: p, s, moment, track), near: near) }
                return [rest("膝", s[.knee.on(side)].p, 0.066), rest("肘", s[.elbow.on(side)].p, 0.05), rest("掌", s.grip(side).p, isOpen ? 0.032 : -1)]
            }
            for (k, now) in rests.enumerated() {
                guard let old = lastRests.indices.contains(k) ? lastRests[k] : nil, now.p.y - now.ground.height < now.near, old.p.y - old.ground.height < old.near else { rested[k] = .zero; continue }
                let d = now.p - old.p - now.ground.velocity * step
                rested[k] += V3(d.x, 0, d.z)
                if simd_length(rested[k]) > 0.015 { add(.slide, t, simd_length(rested[k]), "\(now.name)在地上挪了 \(Self.cm(simd_length(rested[k])))") }
            }
            lastRests = rests

            for r in rods {
                guard case let .link(a, b, _) = motion.props[r].shape else { continue }
                let l = simd_distance(a.point(s), b.point(s))
                lengths[r] = (min(lengths[r].0, l), max(lengths[r].1, l))
            }
            hands.append((t, Side.allCases.map { pose.arms[$0.rawValue].open ? nil : nearestHandle(s, $0, moment) }))
            last = s
        }
        for r in rods where lengths[r].1 - lengths[r].0 > 0.012 { add(.rigid, 0, lengths[r].1 - lengths[r].0, "第 \(r) 个零件 \(Self.cm(lengths[r].0)) – \(Self.cm(lengths[r].1))") }
        // 只要有一刻握着，就得一直握着，位置也不能变
        for side in 0..<2 {
            let all = hands.compactMap { h in h.near[side].map { (h.time, $0) } }
            guard let best = all.map(\.1.distance).min(), best < 0.03 else { continue }
            for (t, h) in all {
                if h.distance > 0.016 { add(.grip, t, h.distance, "\(side == 0 ? "左" : "右")手离握把 \(Self.cm(h.distance))") } else {
                    if h.angle > 24 { add(.grip, t, h.angle / 1000, "\(side == 0 ? "左" : "右")手和握把歪了 \(Int(h.angle))°") }
                    gripped[side] = gripped[side].map { min($0.lowerBound, h.along)..<max($0.upperBound, h.along + 1e-5) } ?? h.along..<h.along + 1e-5
                }
            }
            if let g = gripped[side], g.upperBound - g.lowerBound > 0.012 { add(.gripSlide, 0, g.upperBound - g.lowerBound, "\(side == 0 ? "左" : "右")手滑了 \(Self.cm(g.upperBound - g.lowerBound))") }
        }
    }

    private func isSliding(_ p: Prop) -> Bool { if case .slide = p.drive { true } else { false } }
    private func velocity(_ p: Prop) -> V3 { if case let .slide(step, steps) = p.drive { step * steps / motion.duration } else { .zero } }

    /// 跑道标线、跑带横纹：贴着面、一直往后走的薄片
    private func isBelt(_ p: Prop) -> Bool { if case let .box(size, _) = p.shape { size.y < 0.01 && isSliding(p) } else { false } }

    /// 脚下面踩着的东西：多高，自己往哪边走多快
    private typealias Ground = (height: Float, velocity: V3)
    /// 撑在地上的膝盖、手肘、手掌。离地不到 near 就算压着
    private struct Rest { let name: String, p: V3, ground: Ground, near: Float }
    private func support(under p: V3, _ s: Skeleton, _ moment: Motion.Moment, _ track: V3) -> Ground {
        var best: Ground = (0, track)
        for prop in motion.props {
            guard case .world = prop.anchor, case let .box(size, _) = prop.shape, prop.tint != .floor, !isBelt(prop) else { continue }
            let m = prop.matrix(s, at: moment), q = m.inverse * SIMD4(p, 1)
            guard abs(q.x) < size.x / 2 + 0.01, abs(q.z) < size.z / 2 + 0.01, q.y > size.y / 2 - 0.03, q.y < size.y / 2 + 0.05 else { continue }
            let h = p.y - (q.y - size.y / 2)
            if h > best.height { best = (h, isSliding(prop) ? velocity(prop) : track) }
        }
        return best
    }

    /// 离握拳中心最近的握把：多远、和拳心歪多少度、握在长度方向的哪里
    private func nearestHandle(_ s: Skeleton, _ side: Side, _ moment: Motion.Moment) -> (distance: Float, angle: Float, along: Float, prop: Int)? {
        let g = s.grip(side), axis = g.q.act(.forward)
        var best: (distance: Float, angle: Float, along: Float, prop: Int)?
        for (i, prop) in motion.props.enumerated() {
            let r: Float, half: Float
            switch prop.shape {
            case let .tube(radius, length): (r, half) = (radius, length / 2)
            case let .link(_, _, radius):
                guard prop.tint != .rope || radius > 0.008 else { continue }   // 绳索不是用来握的
                (r, half) = (radius, 0.5)
            case let .pipe(points, radius, closed):
                guard radius < 0.026 else { continue }
                // 弯管：看最近的一段
                let m = prop.matrix(s, at: moment), q4 = m.inverse * SIMD4(g.p, 1), q = V3(q4.x, q4.y, q4.z)
                var along: Float = 0
                for (a, b) in zip(points, closed ? Array(points.dropFirst()) + [points[0]] : Array(points.dropFirst())) {
                    let ba = b - a, u = min(1, max(0, simd_dot(q - a, ba) / simd_length_squared(ba))), d = simd_distance(q, a + ba * u), dir = m * SIMD4(ba.unit(), 0)
                    if d < best?.distance ?? .infinity { best = (d, Self.angle(axis, V3(dir.x, dir.y, dir.z)), along + simd_length(ba) * u, i) }
                    along += simd_length(ba)
                }
                continue
            default: continue
            }
            guard r < 0.026 else { continue }
            let m = prop.matrix(s, at: moment), q = m.inverse * SIMD4(g.p, 1), x = min(half, max(-half, q.x)), at = m * SIMD4(x, 0, 0, 1), d = simd_distance(V3(at.x, at.y, at.z), g.p)
            let tilt = Self.angle(axis, V3(m.columns.0.x, m.columns.0.y, m.columns.0.z))
            // 几根杆都经过拳心时，和拳心方向最近的才是握把
            if best == nil || d < best!.distance - 0.004 || d < best!.distance + 0.004 && tilt < best!.angle {
                var along = x
                if case .link = prop.shape { along = 0 }
                best = (d, tilt, along, i)
            }
        }
        return best
    }
    private static func angle(_ a: V3, _ b: V3) -> Float { acos(min(1, abs(simd_dot(a.unit(), b.unit())))) * 180 / .pi }

    /// 人做得到的范围
    private mutating func checkJoints(_ s: Skeleton, _ pose: Pose, _ t: Float) {
        func limit(_ name: String, _ v: Float, _ range: ClosedRange<Float>) {
            if !range.contains(v) { add(.joint, t, max(range.lowerBound - v, v - range.upperBound) / 1000, "\(name) \(Int(v))°") }
        }
        for side in Side.allCases {
            let n = side == .left ? "左" : "右", lower = s[.forearm.on(side)], hand = s[.hand.on(side)], isOpen = pose.arms[side.rawValue].open
            limit(n + "肘", s.elbowAngle(side), 0...152)
            limit(n + "膝", s.kneeAngle(side), 0...158)
            // 手和前臂不在一条线上多少
            limit(n + "腕", acos(min(1, max(-1, simd_dot(lower.q.act(.down), hand.q.act(.down))))) * 180 / .pi, 0...(isOpen ? 95 : 82))
            limit(n + "前臂旋转", abs(s.roll[side.rawValue]), 0...115)
            let pelvis = s[.pelvis].q.inverse, thigh = pelvis.act(s[.thigh.on(side)].q.act(.down))
            limit(n + "髋", atan2(thigh.z, -thigh.y) * 180 / .pi, -38...146)
            let foot = s[.shin.on(side)].q.inverse.act(s[.foot.on(side)].q.act(.forward))
            limit(n + "踝", atan2(foot.y, foot.z) * 180 / .pi, -72...48)
        }
    }

    // MARK: 取几个时刻看皮肤

    private mutating func checkShots(_ skin: Skin, _ shots: Int) {
        let holds = Set(motion.props.indices.filter { i in
            switch motion.props[i].anchor { case .hands, .grip, .pulled, .hung: true; default: false }
        })
        for i in 0..<shots {
            let t = motion.duration * Float(i) / Float(shots), pose = motion.pose(at: t), s = Skeleton(pose), moment = motion.moment(at: t), points = skin.posed(s, pose)
            if motion.hasGround, let low = points.min(by: { $0.p.y < $1.p.y }), low.p.y < -0.014 { add(.ground, t, -low.p.y, "\(low.bone) 低于地面 \(Self.cm(-low.p.y))") }
            for (k, prop) in motion.props.enumerated() where prop.tint != .rope {
                let m = prop.matrix(s, at: moment), back = m.inverse, stretch: Float
                if case .link = prop.shape { stretch = simd_length(m.columns.0) } else { stretch = 1 }
                // 软垫会陷下去；硬的只算皮肤被压扁一点，细杆按粗细算，不然整根穿过去都看不出来
                let soft: Float = prop.tint == .pad ? 0.034 : min(0.016, max(0.006, prop.thin * 0.55)), r = simd_length(prop.corners.first ?? .zero) + (stretch > 1 ? stretch : 0.6 * stretch) + 0.05, center = V3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
                for v in points where simd_distance_squared(v.p, center) < r * r {
                    let isHand = v.bone.isHand
                    if case .bone(.head) = prop.anchor, v.bone == .head { continue }   // 头盔戴在头上
                    if isHand { if holds.contains(k) || prop.isHandle { continue } }
                    // 垫在身上、挂在身上的零件跟着那根骨头走，允许陷进去一点
                    let q = back * SIMD4(v.p, 1), d = prop.depth(V3(q.x, q.y, q.z), stretch)
                    if d > (isHand ? 0.03 : soft) { add(.inside, t, d, "\(v.bone) 进了第 \(k) 个零件（\(prop.tint)）\(Self.cm(d))") }
                }
            }
            checkBody(s, pose, t)
        }
    }

    /// 前臂、手和头、躯干、大腿、另一条胳膊
    private mutating func checkBody(_ s: Skeleton, _ pose: Pose, _ t: Float) {
        typealias Capsule = (name: String, a: V3, b: V3, r: Float)
        let head: Capsule = ("头", s[.head].point(V3(0, 0.06, 0.01)), s[.head].point(V3(0, 0.12, 0)), 0.080)
        func torso(_ side: Side) -> [Capsule] {
            let x = side.sign
            return [("胸", s[.chest].point(V3(0.060 * x, 0.04, 0)), s[.chest].point(V3(0.075 * x, 0.20, -0.01)), 0.092), ("腹", s[.pelvis].point(V3(0.055 * x, 0.02, 0)), s[.lumbar].point(V3(0.045 * x, 0.06, 0)), 0.085)]
        }
        func arm(_ side: Side) -> [Capsule] {
            let n = side == .left ? "左" : "右"
            return [(n + "前臂", lerp(s[.elbow.on(side)].p, s[.hand.on(side)].p, 0.35), s[.hand.on(side)].p, 0.028), (n + "手", s[.hand.on(side)].p, s.grip(side).p, 0.026)]
        }
        func thigh(_ side: Side) -> Capsule { ((side == .left ? "左" : "右") + "大腿", lerp(s[.thigh.on(side)].p, s[.knee.on(side)].p, 0.2), s[.knee.on(side)].p, 0.056) }
        func shin(_ side: Side) -> Capsule { ((side == .left ? "左" : "右") + "小腿", s[.knee.on(side)].p, s[.foot.on(side)].p, 0.038) }
        var pairs: [(Capsule, Capsule)] = [(thigh(.left), thigh(.right)), (shin(.left), shin(.right))]
        for side in Side.allCases { for a in arm(side) { for b in [head] + torso(.left) + torso(.right) + [thigh(.left), thigh(.right)] { pairs.append((a, b)) } } }
        for a in arm(.left) { for b in arm(.right) { pairs.append((a, b)) } }
        for (a, b) in pairs {
            let deep = a.r + b.r - Self.distance(a.a, a.b, b.a, b.b)
            if deep > 0.02 { add(.body, t, deep, "\(a.name)和\(b.name)重叠 \(Self.cm(deep))") }
        }
    }

    /// 两条线段最近的距离
    private static func distance(_ p1: V3, _ q1: V3, _ p2: V3, _ q2: V3) -> Float {
        let d1 = q1 - p1, d2 = q2 - p2, r = p1 - p2, a = simd_length_squared(d1), e = simd_length_squared(d2), f = simd_dot(d2, r), c = simd_dot(d1, r), b = simd_dot(d1, d2), den = a * e - b * b
        var s = den > 1e-9 ? min(1, max(0, (b * f - c * e) / den)) : 0, t = e > 1e-9 ? (b * s + f) / e : 0
        if t < 0 { (t, s) = (0, min(1, max(0, -c / max(a, 1e-9)))) } else if t > 1 { (t, s) = (1, min(1, max(0, (b - c) / max(a, 1e-9)))) }
        return simd_distance(p1 + d1 * s, p2 + d2 * t)
    }
}

extension Bone {
    var isHand: Bool { [.hand, .handR, .carpus, .carpusR].contains(self) }
}
extension Prop {
    /// 细到能握住的杆
    var isHandle: Bool {
        switch shape {
        case let .tube(r, _), let .link(_, _, r), let .pipe(_, r, _): r < 0.026
        default: false
        }
    }
    /// 杆的半径；不是杆就当很粗
    var thin: Float {
        switch shape {
        case let .tube(r, _), let .link(_, _, r), let .pipe(_, r, _): r
        default: 1
        }
    }
    /// 点在零件里面多深，在外面是负数。自己的坐标系
    func depth(_ p: V3, _ stretch: Float) -> Float {
        func tube(_ x: Float, _ half: Float, _ r: Float) -> Float { min(half - abs(x), r - simd_length(SIMD2(p.y, p.z))) }
        switch shape {
        case let .box(size, _): return (size / 2 - simd_abs(p)).min()
        case let .tube(r, l): return tube(p.x, l / 2, r)
        case let .link(_, _, r): return tube(p.x * stretch, stretch / 2, r)
        case let .ball(r): return r - simd_length(p)
        case let .plate(r, w): return tube(p.x, w / 2, r)
        case let .lathe(profile):
            for (a, b) in zip(profile, profile.dropFirst()) where p.x >= a.x && p.x <= b.x && b.x > a.x {
                return min(lerp(a.y, b.y, (p.x - a.x) / (b.x - a.x)) - simd_length(SIMD2(p.y, p.z)), min(p.x - profile[0].x, profile.last!.x - p.x))
            }
            return -1
        case let .pipe(points, r, closed):
            return zip(points, closed ? Array(points.dropFirst()) + [points[0]] : Array(points.dropFirst())).map { a, b in
                let ba = b - a, u = min(1, max(0, simd_dot(p - a, ba) / simd_length_squared(ba)))
                return r - simd_distance(p, a + ba * u)
            }.max() ?? -1
        }
    }
}
