import simd

// 用到 LegsMotions 里的 LegRig、CardioMotions 里的 Gait
extension MotionLibrary {
    static func fullBody(_ key: String) -> Motion? {
        switch key {
        case "power_clean": return Motion(clean + [.init(rack, move: 0.45, hold: 0.7, effort: 0.6)] + lowering, props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 7)
        case "clean_and_jerk": return cleanAndJerk
        case "snatch": return snatch
        case "thruster": return thruster
        case "kettlebell_swing": return swing
        case "kettlebell_clean_press": return cleanPress
        case "turkish_get_up": return turkishGetUp
        case "burpee": return burpee
        case "mountain_climber": return mountainClimber
        case "jumping_jack":
            return .loop(1.04, keys: 16, yaw: -16, cover: 8) { t in
                // 半个循环跳开，半个循环跳回；脚先离地再往外走
                let half = t < 0.5 ? t * 2 : 2 - t * 2, u = ramp(half, 0.04, 0.96), air = sin(ramp(half, 0.10, 0.96) * .pi), go = ramp(half, 0.24, 0.84)
                return Pose(lerp(0.925, 0.868, u) + 0.09 * air, 0, arms: .joint(lerp(10, 164, u), 88, elbow: 14, open: true), legs: .plant(lerp(0.07, 0.40, go), 0, y: 0.075 * air, turn: 12, heel: 8 + 26 * air))
            }
        case "sled_push":
            // 身体压低，手臂撑住立杆；前脚掌落地后一直往后蹬，和地面一样快
            let gait = Gait(travel: 0.92, front: -0.115, stance: 0.55, lift: 0.09, strike: -34, flat: -46, push: 62, x: 0.10, turn: 4)
            return gait.motion(1.44, props: sled + .track(travel: 0.92, dashes: 2, reach: 1.9), yaw: -72, cover: 7) { t, legs, right in
                let sway = cos((t - 0.27) * 2 * .pi)
                return Pose(0.785 + 0.008 * cos((2 * t - 0.3) * 2 * .pi), 0, x: 0.008 * sway, lean: 50, tilt: 1.5 * sway, neck: -26, arms: .to(0.24, 0.92, 0.90, elbow: V3(1, -0.6, -0.2), .thumb(.up)), legs: legs, rightLeg: right)
            }
        case "battle_rope": return battleRope
        default: return nil
        }
    }

    // MARK: - 杠铃

    /// 握距全程不变
    private static let gripX: Float = 0.30, wideX: Float = 0.47
    private static let bent = V3(1, 0, -0.5)
    private static func stance(_ x: Float = 0.15, turn: Float = 16, heel: Float = 0, lift: Float = 0) -> Leg { .plant(x, 0, y: lift, turn: turn, heel: heel) }

    /// 从地上往上拉：胳膊像绳子一样直，躯干前倾多少、髋在哪都写好，髋的高度由杠的高度反推
    private static func pull(_ y: Float, _ z: Float, x: Float = gripX, lean: Float, hip: Float, neck: Float = 0, shrug: Float = 0, heel: Float = 0) -> Pose {
        Pose(1, hip, lean: lean, neck: neck, shrug: shrug, legs: stance(heel: heel)).holding(x, y, z, elbow: bent, bend: 5).with { $0.arms = both($0.arms[0].straight(5)) }
    }
    /// 二拉顶点：髋、膝、踝全部伸开，耸肩，胳膊还是直的
    private static func extended(x: Float = gripX) -> Pose {
        .fit(8, 0.70...1.05, { $0.kneeAngle(.left) }) { pull($0, 0.150, x: x, lean: -5, hip: 0.045, shrug: 0.045, heel: 30) }
    }
    private static func bar(_ y: Float, _ z: Float, x: Float = gripX, elbow: V3, wrist: Float = 0) -> Arm { var a = Arm.to(x, y, z, elbow: elbow, .thumb(.inward)); a.wrist = wrist; return a }
    /// 杠举在头顶，胳膊几乎伸直
    private static func overhead(_ p: Pose, x: Float = gripX, z: Float) -> Pose {
        let q = p.with { $0.shrug = 0.03 }
        return q.with(arms: q.reaching(x, z, up: true, elbow: V3(1, -0.2, 0.4), bend: 7))
    }
    private static func racked(_ p: Pose) -> Pose { p.with(arms: LegRig.frontRack(p)) }

    private static let floor = pull(0.22, 0.118, lean: 60, hip: -0.30, neck: -28), knee = pull(0.50, 0.128, lean: 52, hip: -0.25, neck: -22), thigh = pull(0.72, 0.145, lean: 17, hip: -0.075, neck: -4)
    private static let rack = racked(Pose(0.938, 0, lean: -1, neck: -2, legs: stance()))
    /// 手肘从杠的上方绕到后面，再从下面转到前面。under：转到下面了没有
    private static func turnover(_ y: Float, _ z: Float, hip: Float, under: Bool, lift: Float = 0) -> Pose { Pose(hip, -0.03, lean: 3, neck: -4, shrug: 0.01, arms: bar(y, z, elbow: under ? V3(0.45, -1, -0.1) : V3(0.7, 0.05, -1), wrist: under ? -24 : -8), legs: stance(heel: lift > 0 ? 6 : 0, lift: lift)) }
    /// 从地面翻到肩前（不含站起）：慢慢离地，过膝后爆发伸髋，伸到头了才提肘、下蹲、翻腕接杠
    private static let clean: [Motion.Key] = [
        .init(floor, move: 0.62, hold: 0.5, effort: 0.3), .init(knee, move: 0.32, effort: 0.7), .init(thigh, move: 0.19, effort: 0.9), .init(extended(), move: 0.17, effort: 1),
        .init(Pose(0.945, 0.01, lean: 0, shrug: 0.03, arms: bar(1.13, 0.175, elbow: V3(1, 0.6, -0.1)), legs: stance(heel: 14, lift: 0.012)), move: 0.13, effort: 0.7),
        .init(turnover(1.225, 0.195, hip: 0.89, under: false, lift: 0.02), move: 0.10, effort: 0.6), .init(turnover(1.285, 0.180, hip: 0.82, under: true, lift: 0.018), move: 0.13, effort: 0.5),
        .init(racked(Pose(0.73, -0.11, lean: 9, neck: -5, legs: stance())), move: 0.75, hold: 0.22, effort: 0.8),
    ]
    /// 从肩前放回地面，杠一路贴着身体
    private static let lowering: [Motion.Key] = [
        .init(turnover(1.37, 0.200, hip: 0.925, under: true), move: 0.16, effort: 0.3), .init(turnover(1.22, 0.215, hip: 0.925, under: false), move: 0.16, effort: 0.3), .init(Pose(0.93, 0, lean: 3, arms: bar(1.05, 0.190, elbow: V3(1, 0.35, -0.3)), legs: stance()), move: 0.24, effort: 0.3), .init(pull(0.82, 0.150, lean: 6, hip: -0.02), move: 0.32, effort: 0.4),
        .init(thigh, move: 0.34, effort: 0.4), .init(knee, move: 0.5, effort: 0.4),
    ]

    private static var cleanAndJerk: Motion {
        let dip = racked(Pose(0.845, -0.02, lean: -1, neck: -3, legs: stance()))
        func feet(_ front: Float, _ back: Float, lift: (Float, Float) = (0, 0)) -> (Leg, Leg) {
            (.plant(0.13, front, y: lift.0, turn: lerp(16, 4, min(1, front / 0.3))), .plant(0.13, back, y: lift.1, turn: lerp(16, 2, min(1, -back / 0.4)), heel: 46 * min(1, -back / 0.5), knee: V3(0.1 * (1 + back / 0.52), -0.3 * min(1, -back / 0.3), 1)))
        }
        func body(_ y: Float, _ legs: (Leg, Leg), z: Float = 0) -> Pose { Pose(y, z, lean: 0, neck: 0, legs: legs.0, rightLeg: legs.1) }
        // 蹬起来以后杠自己往上走，脚离地分开，人钻到杠下面
        let drive = Pose(0.985, 0.012, lean: -3, neck: -10, arms: bar(1.60, 0.150, elbow: V3(0.8, -0.6, 0.8), wrist: -34), legs: stance(heel: 26))
        let split = overhead(body(0.735, feet(0.40, -0.53)), z: -0.005)
        let locked = Skeleton(split).grip(.left).p
        /// 脚先离地，再往前后分开；u：0 蹬地到顶，1 落稳
        func fly(_ u: Float) -> Pose {
            let go = ramp(u, 0.16, 0.86), air = 0.05 * sin(ramp(u, 0, 0.97) * .pi)
            return body(lerp(0.985, 0.735, u * (1.5 - 0.5 * u)), feet(0.40 * go, -0.53 * go, lift: (air, air)), z: lerp(0.012, 0, u)).with(arms: bar(lerp(1.60, locked.y, ramp(u, -0.2, 0.95)), lerp(0.150, locked.z, u), elbow: lerp(V3(0.8, -0.6, 0.8), V3(1, -0.2, 0.4), u), wrist: lerp(-34, 0, u)))
        }
        // 先收前脚，再收后脚，都抬离地面
        func recover(_ u: Float) -> Pose {
            let front = (0.40 * (1 - ramp(u, 0.07, 0.42)), 0.05 * sin(ramp(u, 0, 0.47) * .pi)), back = (-0.53 * (1 - ramp(u, 0.57, 0.93)), 0.05 * sin(ramp(u, 0.5, 0.98) * .pi))
            return overhead(body(track(u, [0.735, 0.825, 0.850, 0.938], at: [0, 0.35, 0.55, 1]), feet(front.0, back.0, lift: (front.1, back.1)), z: track(u, [0, -0.09, -0.07, 0], at: [0, 0.4, 0.55, 1])), z: track(u, [-0.005, -0.09, -0.07, 0], at: [0, 0.4, 0.55, 1]))
        }
        let top = overhead(body(0.938, (stance(0.13), stance(0.13))), z: 0), n = 10
        let steps = (0..<n).map { i in Motion.Key(i == 0 ? split : recover(Float(i) / Float(n)), move: 1.3 / Float(n), hold: i == 0 ? 0.5 : 0, effort: 0.9) }
        let receive = Pose(0.915, -0.01, lean: 0, neck: -6, arms: bar(1.64, 0.155, elbow: V3(0.9, -0.5, 0.7), wrist: -30), legs: stance(0.13))
        let ready = rack.with(legs: stance(0.13))
        return Motion(clean.map { var k = $0; k.pose.legs = k.pose.legs.map(narrow); return k } + [.init(ready, move: 0.42, hold: 0.55, effort: 0.6), .init(dip.with(legs: stance(0.13)), move: 0.17, effort: 0.8), .init(drive.with(legs: stance(0.13, heel: 26)), move: 0.07, effort: 1)] + (1...5).map { .init(fly(Float($0) / 6), move: 0.07, effort: 1) } + steps
                        + [.init(top, move: 0.5, hold: 0.7, effort: 1), .init(receive, move: 0.32, effort: 0.5), .init(ready.with { $0.hip.y = 0.90 }, move: 0.3, effort: 0.6), .init(ready, move: 0.35, hold: 0.25, effort: 0.5)] + lowering.map { var k = $0; k.pose.legs = k.pose.legs.map(narrow); return k },
                      props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 16)
    }
    /// 站距收窄一点，分腿时脚走直线
    private static func narrow(_ l: Leg) -> Leg {
        guard case let .plant(p, turn, heel, knee) = l.reach else { return l }
        return Leg(reach: .plant(V3(0.13, p.y, p.z), turn: turn, heel: heel, knee: knee), toe: l.toe)
    }

    private static var snatch: Motion {
        let x = wideX
        // 宽站距一直不变，接杠前只轻轻跳离地面一下
        func wide(_ p: Pose) -> Pose { p.with { $0.legs = $0.legs.map { l in
            guard case let .plant(q, _, heel, _) = l.reach else { return l }
            return Leg(reach: .plant(V3(0.17, q.y, q.z), turn: 24, heel: heel, knee: Quat.y(24).act(.forward)), toe: l.toe)
        } } }
        let floor = wide(pull(0.22, 0.120, x: x, lean: 60, hip: -0.305, neck: -28)), knee = wide(pull(0.50, 0.130, x: x, lean: 57, hip: -0.28, neck: -26)), hip = wide(pull(0.80, 0.135, x: x, lean: 13, hip: -0.06, neck: -4)), extend = wide(extended(x: x))
        let high = wide(Pose(0.955, 0.01, lean: 0, shrug: 0.03, arms: bar(1.26, 0.175, x: x, elbow: V3(1, 0.7, -0.1)), legs: stance(heel: 16, lift: 0.015)))
        let under = wide(Pose(0.70, -0.07, lean: 9, neck: -6, arms: bar(1.49, 0.145, x: x, elbow: V3(1, 0.0, 0.2)), legs: stance(heel: 5, lift: 0.025)))
        let low = wide(Pose(0.44, -0.165, lean: 25, neck: -16)), catching = overhead(low, x: x, z: 0.035), half = overhead(wide(Pose(0.68, -0.11, lean: 17, neck: -9)), x: x, z: 0.028), top = overhead(wide(Pose(0.932, 0, lean: 1, neck: 0)), x: x, z: 0.0)
        let down = wide(Pose(0.915, 0, lean: 0, neck: -6, arms: bar(1.60, 0.185, x: x, elbow: V3(1, -0.1, 0.2)), legs: stance())), chest = wide(Pose(0.925, 0, lean: 1, arms: bar(1.22, 0.200, x: x, elbow: V3(1, 0.4, -0.2)), legs: stance())), waist = wide(pull(0.88, 0.150, x: x, lean: 5, hip: -0.02))
        return Motion([.init(floor, move: 0.62, hold: 0.5, effort: 0.3), .init(knee, move: 0.32, effort: 0.7), .init(hip, move: 0.18, effort: 0.9), .init(extend, move: 0.18, effort: 1), .init(high, move: 0.22, effort: 0.8), .init(under, move: 0.24, effort: 0.7), .init(catching, move: 0.55, hold: 0.45, effort: 1), .init(half, move: 0.5, effort: 1),
                       .init(top, move: 0.4, hold: 0.7, effort: 0.9), .init(down, move: 0.24, effort: 0.4), .init(chest, move: 0.26, effort: 0.3), .init(waist, move: 0.36, effort: 0.4), .init(hip, move: 0.32, effort: 0.4), .init(knee, move: 0.5, effort: 0.4)], props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 6)
    }

    /// 前蹲站起来的劲接着把杠推过头顶
    private static var thruster: Motion {
        let squat = LegRig.squat(0.38, lean: 17, turn: 22, load: LegRig.frontRackAt, arms: LegRig.frontRack)
        return .sweep(out: 1.35, back: 1.75, start: 0.25, end: 0.35, n: 8, props: .barbell(plate: 0.19), yaw: -58) { u in
            let p = squat(1 - ramp(u, 0, 0.58)), push = ramp(u, 0.42, 1)
            return push > 0 ? strict(p, push, x: gripX) : p
        }
    }

    // MARK: - 壶铃

    /// 力从髋来：先伸髋，胳膊只是绳子，壶铃跟着飘上去；下来时等它快碰到身体才后坐
    private static var swing: Motion {
        // 壶身总在肩和手的延长线上
        let bell = [Prop].kettlebell(on: .hung(.on(.bone(.chest), V3(0, Body.shoulder.y, 0))), along: .out, handle: 0.19, size: 0.098)
        return .loop(1.62, props: bell, yaw: -108, cover: 8, effort: { 1 - abs($0 - 0.28) * 1.3 }) { t in
            let stand = track(t, [0, 0.62, 1, 1, 0.55, 0.06, 0], at: [0, 0.17, 0.31, 0.68, 0.84, 0.95, 1]), swing = track(t, [-44, -5, 25, 78, 76, 27, -24, -44], at: [0, 0.16, 0.30, 0.50, 0.56, 0.76, 0.91, 1])
            let p = Pose(lerp(0.745, 0.928, stand), lerp(-0.27, 0.02, stand), lean: lerp(65, -4, stand), neck: lerp(-24, 2, stand), legs: .plant(0.29, 0, turn: 26)), s = p.shoulder, a = swing.rad
            return p.with(arms: Arm.to(0.054, s.y - cos(a) * 0.6, s.z + sin(a) * 0.6, elbow: V3(1, -0.2, -0.2), .thumb(.inward)).straight(10))
        }
    }

    private static var cleanPress: Motion {
        func pose(_ y: Float, _ z: Float, lean: Float, neck: Float = 0, hand: V3, elbow: V3, thumb: V3) -> Pose {
            Pose(y, z, lean: lean, neck: neck, arms: .joint(12 + lean * 0.7, 40, elbow: 14), right: .to(hand.x, hand.y, hand.z, elbow: elbow, .thumb(thumb)), legs: .plant(0.22, 0, turn: 24))
        }
        func right(_ s: Skeleton) -> Float { s.elbowAngle(.right) }
        // 手腕一直是直的，壶铃绕着握把从「垂在手下面」翻到「靠在前臂外侧」
        let floor = Pose.fit(9, 0.40...0.75, right) { pose($0, -0.29, lean: 58, neck: -20, hand: V3(0.02, 0.236, 0.04), elbow: V3(0, 0, -1), thumb: .inward) }.hanging9
        let hip = Pose.fit(9, 0.70...1.0, right) { pose($0, -0.06, lean: 18, neck: -6, hand: V3(0.09, 0.66, 0.16), elbow: V3(0.6, 0, -1), thumb: .inward) }.hanging9
        let shin = Pose.fit(9, 0.55...0.90, right) { pose($0, -0.18, lean: 40, neck: -14, hand: V3(0.05, 0.44, 0.10), elbow: V3(0.3, 0, -1), thumb: .inward) }.hanging9
        let pull = pose(0.935, 0.01, lean: 2, hand: V3(0.14, 1.02, 0.23), elbow: V3(1, 0.2, -0.6), thumb: V3(-1, 0, -0.2)), turn = pose(0.925, 0, lean: 0, hand: V3(0.14, 1.26, 0.24), elbow: V3(0.5, -0.9, -0.3), thumb: V3(-0.5, 0, -1))
        let rest = pose(0.915, 0, lean: -1, hand: V3(0.12, 1.36, 0.19), elbow: V3(0.35, -1, -0.1), thumb: V3(0.25, 0, -1)), dip = rest.with { $0.hip.y = 0.905 }
        let half = pose(0.935, 0, lean: -1, hand: V3(0.22, 1.70, 0.10), elbow: V3(1, -0.7, 0.2), thumb: V3(-0.5, 0, -1))
        let top = Pose.fit(7, 1.85...2.12, right) { pose(0.935, 0, lean: 0, hand: V3(0.20, $0, 0.0), elbow: V3(1, -0.2, 0.3), thumb: V3(-1, 0, -1)).with { $0.arms[1].shrug = 0.025 } }
        return Motion([.init(floor, move: 0.24, hold: 0.4, effort: 0.3), .init(shin, move: 0.17, effort: 0.7), .init(hip, move: 0.24, effort: 0.8), .init(pull, move: 0.22, effort: 1), .init(turn, move: 0.24, effort: 0.7), .init(dip, move: 0.2, effort: 0.6), .init(rest, move: 0.5, hold: 0.4, effort: 0.6), .init(half, move: 0.42, effort: 1), .init(top, move: 0.6, hold: 0.5, effort: 0.9), .init(half, move: 0.55, effort: 0.5), .init(rest, move: 0.26, hold: 0.25, effort: 0.4), .init(turn, move: 0.24, effort: 0.3), .init(pull, move: 0.28, effort: 0.3), .init(hip, move: 0.24, effort: 0.4), .init(shin, move: 0.34, effort: 0.4)],
                      props: [Prop].kettlebell(on: .grip(.right)).map { var p = $0; p.drive = .tilt([0, -2, -6, -24, -96, -126, -128, -128, -128, -128, -128, -96, -24, -6, -2]); return p }, yaw: -48, smooth: true, cover: 8)
    }

    /// 左手举壶铃，右手右腿支撑，朝镜头这边转身
    private static var turkishGetUp: Motion {
        // 手臂始终竖直指向天花板，眼睛看着壶铃
        func locked(_ p: Pose, lowers: Bool = true) -> Pose {
            // 撑地的右手够不到时，整个人放低一点；跪着时膝盖钉住了，不能再放低
            var p = p
            if lowers, case .flat = p.arms[1].grip, Skeleton(p).elbowAngle(.right) < 11 { p = .fit(11, p.hip.y - 0.08...p.hip.y, { $0.elbowAngle(.right) }) { y in p.with { $0.hip.y = y } } }
            let s = Skeleton(p)[.clavicle].p
            return p.with { $0.arms[0] = Arm.to(s.x, s.y + 0.625, s.z, elbow: V3(1, 0, -0.3), .thumb(.back)).straight(4) }
        }
        func hand(_ x: Float, _ z: Float, y: Float = 0, elbow: V3 = V3(0.3, -0.4, -1), fingers: V3 = V3(1, 0, -0.35)) -> Arm { .floor(x, z, y: y, elbow: elbow, fingers: fingers) }
        /// 手离开地面以后放松，手指朝下。u：0 还是撑地的样子，1 完全垂下
        func loose(_ x: Float, _ y: Float, _ z: Float, _ u: Float = 1) -> Arm { Arm(reach: .to(V3(x, y, z), elbow: V3(0.3, -0.4, -1), .world), grip: .flat(fingers: V3(cos(u * 1.4), -sin(u * 1.4), -0.35 + 0.5 * u), back: V3(sin(u * 1.4), cos(u * 1.4), 0)), open: true) }
        let foot = Leg.plant(0.20, 0.42, turn: 14)
        // 右掌从坐起到跪稳都按在同一处；右膝跪下后也钉在一处，髋和小腿绕着它转
        let palm = hand(0.46, -0.36), knee = V3(-0.17, 0.056, 0)
        func kneeling(_ p: Pose, above: Float = 0) -> Pose {
            guard case let .ankle(v, pitch, turn, _) = p.legs[1].reach else { return p }
            var p = p
            let knee = knee + V3(0, above, 0), hip = Skeleton(p)[.thighR].p, up = knee + (hip - knee).unit() * Body.thigh, ankle = knee + (V3(-v.x, v.y, v.z) - knee).unit() * Body.shin, out = knee - (up + ankle) / 2
            p.hip += up - hip
            p.legs[1].reach = .ankle(V3(-ankle.x, ankle.y, ankle.z), pitch: pitch, turn: turn, knee: V3(-out.x, out.y, out.z))
            return p
        }
        func straight(_ x: Float, _ z: Float) -> Leg { .ankle(x, 0.095, z, pitch: 62, turn: 18, knee: V3(0.2, 1, 0.3)) }
        let lying = locked(Pose(0.115, 0, lean: -90, arms: .hang, right: hand(0.64, -0.22, elbow: V3(0.5, 0.35, -1)), legs: foot, rightLeg: straight(0.34, 0.77)))
        let elbow = locked(Pose(0.125, 0, lean: -58, turn: -8, bend: 6, side: -14, twist: -22, neck: -6, arms: .hang, right: hand(0.54, -0.22, elbow: V3(0, -1, -0.4)), legs: foot, rightLeg: straight(0.34, 0.77)))
        let sit = locked(Pose(0.125, 0, lean: -34, turn: -10, bend: 4, side: -8, twist: -16, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: straight(0.34, 0.77)))
        // 换支撑的时候手掌先抬一点，挪到位再按下去，不在地上拖
        func shifting(_ a: Pose, _ b: Pose, _ u: Float, _ x: Float, _ z: Float, elbow: V3) -> Pose { locked(Pose.mix(a, b, u).with { $0.arms[1] = hand(x, z, y: 0.04, elbow: elbow) }) }
        let offBack = shifting(lying, elbow, 0.12, 0.64, -0.22, elbow: V3(0.45, 0.5, -1)), ontoElbow = shifting(lying, elbow, 0.85, 0.54, -0.22, elbow: V3(0.3, 0.1, -0.8))
        let offElbow = shifting(elbow, sit, 0.10, 0.54, -0.22, elbow: V3(0, -1, -0.4)), ontoHand = shifting(elbow, sit, 0.85, 0.46, -0.36, elbow: V3(0.25, -0.5, -0.9))
        let bridge = locked(Pose(0.37, 0.02, lean: -56, turn: -16, tilt: -23, side: -7, twist: -12, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: straight(0.34, 0.77)))
        // 伸直的腿先抬起来收到身下，再穿到后面跪下；放回去时脚跟先到位再落地
        let lift = locked(Pose(0.385, 0.018, lean: -52, turn: -17.5, tilt: -27, side: -7, twist: -11, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: .ankle(0.332, 0.165, 0.735, pitch: 50, turn: 17, knee: V3(0.2, 1, 0.4))))
        let thread = locked(Pose(0.46, 0, lean: -28, turn: -26, tilt: -50, side: -8, twist: -6, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: .ankle(0.20, 0.23, 0.12, pitch: -48, turn: 6, knee: V3(0.3, 0.2, 1))))
        let through = locked(Pose(0.51, -0.01, lean: -14, turn: -31, tilt: -56, side: -7, twist: -2, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: .ankle(0.18, 0.24, -0.17, pitch: -112, turn: -4, knee: V3(0.3, -0.2, 1))))
        // 身体往右倒多少，由撑地的胳膊正好伸直反推
        let sweep = locked(.fit(12, -80...(-54), { $0.elbowAngle(.right) }) { tilt in kneeling(Pose(0.54, -0.02, x: -0.02, lean: -6, turn: -34, tilt: tilt, side: -6, neck: -8, arms: .hang, right: palm, legs: foot, rightLeg: .ankle(0.11, 0.12, -0.40, pitch: -170, turn: -10))) }, lowers: false)
        // 膝盖先到正上方，再竖直落下去
        let lower = locked(kneeling(sweep.with { $0.tilt -= 9 }, above: 0.05), lowers: false)
        let kneel = locked(kneeling(Pose(0.49, 0.0, x: -0.05, lean: 2, neck: -10, arms: .hang, right: loose(0.38, 0.50, -0.10), legs: foot, rightLeg: Leg(reach: .ankle(V3(0.17, 0.155, -0.41), pitch: -76, turn: 0, knee: .forward), toe: 74))), lowers: false)
        // 膝盖跪稳，小腿抬起来把脚尖踩到地上
        let tuck = locked(kneeling(Pose.mix(sweep, kneel, 0.45).with { $0.arms[1] = loose(0.44, 0.27, -0.24, 0.55); $0.legs[1] = Leg(reach: .ankle(V3(0.14, 0.36, -0.33), pitch: -122, turn: -4, knee: .forward), toe: 30) }), lowers: false)
        let settle = locked(kneeling(Pose.mix(sweep, kneel, 0.85).with { $0.legs[1] = Leg(reach: .ankle(V3(0.165, 0.30, -0.37), pitch: -90, turn: 0, knee: .forward), toe: 66) }), lowers: false)
        let rise = locked(Pose(0.72, 0.22, x: -0.02, lean: 14, neck: -10, arms: .hang, right: loose(0.38, 0.68, 0.30), legs: foot, rightLeg: .ankle(0.14, 0.24, -0.16, pitch: -56, knee: V3(0, -0.4, 1))))
        // 后脚掌先不动，膝盖离地；重心移到前脚上，后脚再离地
        let push = locked(Pose.mix(kneel, rise, 0.35).with { $0.legs[1] = Leg(reach: .ankle(V3(0.17, 0.158, -0.452), pitch: -62, turn: 0, knee: V3(0, -0.4, 1)), toe: 60) })
        let peel = locked(Pose.mix(push, rise, 0.35).with { $0.legs[1] = Leg(reach: .ankle(V3(0.168, 0.285, -0.425), pitch: -68, turn: 0, knee: V3(0, -0.4, 1)), toe: 25) })
        let close = locked(Pose(0.88, 0.36, lean: 5, neck: -10, arms: .hang, right: loose(0.35, 0.83, 0.40), legs: foot, rightLeg: .ankle(0.153, 0.160, 0.385, pitch: -6, turn: 10, knee: .forward)))
        let stand = locked(Pose(0.94, 0.40, lean: 0, neck: -10, arms: .hang, right: loose(0.33, 0.89, 0.42), legs: foot, rightLeg: .ankle(0.16, 0.085, 0.42, turn: 12)))
        // 每到一个支撑姿势都停稳；offBack、ontoElbow、offElbow、ontoHand、lift、thread、through、tuck、settle、push、peel、rise、close 只是路过
        let steps: [(Pose, Float, Float)] = [(lying, 0.16, 0.5), (offBack, 0.56, 0), (ontoElbow, 0.18, 0), (elbow, 0.16, 0.5), (offElbow, 0.46, 0), (ontoHand, 0.18, 0), (sit, 0.8, 0.4), (bridge, 0.2, 0.4), (lift, 0.42, 0), (thread, 0.32, 0), (through, 0.3, 0), (lower, 0.14, 0), (sweep, 0.5, 0.5), (tuck, 0.30, 0), (settle, 0.22, 0), (kneel, 0.26, 0.5), (push, 0.16, 0), (peel, 0.24, 0), (rise, 0.42, 0), (close, 0.36, 0), (stand, 0, 0.9)]
        // 两个姿势之间再插一个，举铃的手始终在肩的正上方；跪着的时候多插几个，膝盖才钉得住
        func between(_ a: Pose, _ b: Pose, _ time: Float, _ hold: Float) -> [Motion.Key] {
            let same = a.arms[1].sameKind(as: b.arms[1]) && a.legs[1].sameKind(as: b.legs[1])
            guard same else { return [.init(a, move: time, hold: hold)] }
            let isKneeling = [a, b].allSatisfy { p in [sweep, tuck, settle, kneel].contains { $0.hip == p.hip } }, n = isKneeling ? 4 : 2
            return [.init(a, move: time / Float(n), hold: hold)] + (1..<n).map { i in let mid = Pose.mix(a, b, Float(i) / Float(n)); return .init(isKneeling ? locked(kneeling(mid), lowers: false) : locked(mid), move: time / Float(n)) }
        }
        let up = steps.indices.dropLast().flatMap { between(steps[$0].0, steps[$0 + 1].0, steps[$0].1, steps[$0].2) }
        let down = steps.indices.dropFirst().reversed().flatMap { between(steps[$0].0, steps[$0 - 1].0, steps[$0 - 1].1, steps[$0].2) }
        let a: Float = -40, bell = [Prop].kettlebell(on: .grip(.left), down: V3(cos(a.rad), -sin(a.rad), 0))
        return Motion(up + down, props: bell, yaw: -56, smooth: false, cover: 0).flowing(cover: up.firstIndex { $0.pose.hip == sweep.hip } ?? 0)
    }

    // MARK: - 自重

    /// 以前脚掌为支点、两手撑地的平板。手在 z = hands，slope 是身体和地面的夹角
    private struct Board {
        let hands: Float, heel: Float = 72, x: Float = 0.10
        static let leg: Float = 0.862, body: Float = leg + 0.485
        /// 脚踝相对它在地面投影的位置
        var raised: V3 { V3(0, Body.ankle, 0) + Body.ball - Quat.x(heel).act(Body.ball) }
        /// 胳膊撑直、手在肩正下方时身体多斜
        var top: Float { asin((0.573 - raised.y) / Board.body) }
        var low: Float { atan((0.170 - raised.y) / (hands - feet - raised.z)) }
        /// 脚踩在哪
        var feet: Float { hands - Board.body * cos(top) - raised.z }
        var foot: Leg { .plant(x, feet, turn: 0, heel: heel, knee: V3(0, -1, 0.2)) }
        func pose(_ slope: Float, arms: Arm) -> Pose {
            let hip = V3(0, raised.y, feet + raised.z) + V3(0, sin(slope), cos(slope)) * Board.leg
            return Pose(hip.y, hip.z, lean: 90 - slope * 180 / .pi, neck: -14, arms: arms, legs: foot)
        }
    }

    private static var burpee: Motion {
        let board = Board(hands: 0.40), hands = Arm.floor(0.25, 0.40, elbow: V3(0.9, 0.3, -1)), crouchFoot = Leg.plant(0.11, 0, turn: 4, heel: 40, knee: V3(0.3, 0, 1))
        func planted(heel: Float = 0, y: Float = 0) -> Leg { .plant(0.11, 0, y: y, turn: 4, heel: heel) }
        func arm(_ x: Float, _ y: Float, _ z: Float, fingers: V3, back: V3, elbow: V3 = V3(0.8, -0.4, -1)) -> Arm { Arm(reach: .to(V3(x, y, z), elbow: elbow, .world), grip: .flat(fingers: fingers, back: back), open: true) }
        let side = arm(0.27, 0.92, 0.05, fingers: V3(0.05, -1, 0.15), back: V3(1, 0.1, 0.1)), reach = arm(0.24, 0.60, 0.42, fingers: V3(0, -0.4, 1), back: V3(0.3, 1, 0.3))
        let stand = Pose(0.940, 0, lean: 2, arms: side, legs: planted()), sink = Pose(0.70, -0.16, lean: 36, bend: 14, neck: -16, arms: reach, legs: planted(heel: 6))
        let crouch = Pose(0.468, -0.135, lean: 38, bend: 62, neck: -36, arms: hands, legs: crouchFoot), top = board.pose(board.top, arms: hands), low = board.pose(board.low, arms: hands)
        // 两脚一起跳：先离地再移动。u：0 平板，1 蹲下
        func hop(_ u: Float) -> Pose {
            let go = ramp(u, 0.12, 0.88)
            func t(_ a: Float, _ mid: Float, _ b: Float) -> Float { track(u, [a, mid, b]) }
            return Pose(t(top.hip.y, 0.515, crouch.hip.y), t(top.hip.z, -0.095, crouch.hip.z), lean: t(top.lean, 67, crouch.lean), bend: t(0, 30, crouch.bend), neck: t(top.neck, -22, crouch.neck), arms: hands,
                        legs: .plant(lerp(0.10, 0.11, u), lerp(board.feet, 0, go), y: 0.11 * sin(ramp(u, 0, 0.96) * .pi), turn: 4 * u, heel: lerp(72, 40, ramp(u, 0.3, 1)), knee: lerp(V3(0, -1, 0.2), V3(0.3, 0, 1), ramp(u, 0, 0.5))))
        }
        func hops(_ seconds: Float, out: Bool) -> [Motion.Key] { (1...4).map { i in let u = Float(i) / 5; return .init(hop(out ? 1 - u : u), move: seconds / 5, effort: 0.7) } }
        // 手离地后先经过胸前，再往上甩过头顶
        let rise = Pose(0.60, -0.165, lean: 38, bend: 16, neck: -14, arms: arm(0.22, 0.72, 0.33, fingers: V3(0, 0.2, 1), back: V3(0.8, 0.6, -0.1)), legs: planted(heel: 16)), drive = Pose(0.86, -0.05, lean: 12, bend: 4, neck: -6, arms: arm(0.21, 1.27, 0.36, fingers: V3(0, 0.6, 1), back: V3(1, 0.2, -0.1)), legs: planted(heel: 18))
        let extend = Pose(1.012, 0.02, lean: -2, neck: -6, arms: arm(0.21, 1.93, 0.17, fingers: V3(0, 1, 0.2), back: V3(1, 0, 0), elbow: V3(1, -0.2, 0.3)), legs: planted(heel: 40)), jump = Pose(1.165, 0.01, lean: -2, neck: -6, arms: arm(0.20, 2.205, 0.04, fingers: V3(0, 1, 0.05), back: V3(1, 0, 0), elbow: V3(1, 0, 0.3)), legs: planted(heel: 50, y: 0.15))
        let touch = Pose(0.965, 0, lean: 4, arms: arm(0.30, 1.62, 0.26, fingers: V3(0.1, 0.8, 0.6), back: V3(1, 0, 0), elbow: V3(1, -0.4, 0.1)), legs: planted(heel: 30, y: 0.006)), land = Pose(0.83, -0.07, lean: 18, bend: 4, neck: -4, arms: arm(0.31, 1.02, 0.24, fingers: V3(0.1, -0.5, 1), back: V3(1, 0.4, 0)), legs: planted())
        return Motion([.init(stand, move: 0.26, hold: 0.45, effort: 0.2), .init(sink, move: 0.26, effort: 0.4), .init(crouch, move: 0.09, hold: 0.06, effort: 0.5)] + hops(0.45, out: true) + [.init(top, move: 0.62, hold: 0.12, effort: 0.6), .init(low, move: 0.55, hold: 0.12, effort: 0.8), .init(top, move: 0.09, hold: 0.06, effort: 1)] + hops(0.45, out: false) + [
                       .init(crouch, move: 0.18, hold: 0.04, effort: 0.6), .init(rise, move: 0.17, effort: 0.8), .init(drive, move: 0.15, effort: 1), .init(extend, move: 0.05, effort: 1), .init(Pose.mix(extend, jump, 0.36).with { $0.legs = [planted(heel: 52, y: 0.046), planted(heel: 52, y: 0.046)] }, move: 0.12, effort: 1), .init(jump, move: 0.21, effort: 0.6), .init(touch, move: 0.15, effort: 0.5), .init(land, move: 0.42, effort: 0.6)], yaw: -64, smooth: true, cover: 7)
    }

    /// 两脚在空中交换，髋只轻轻抬一点
    private static var mountainClimber: Motion {
        let board = Board(hands: 0.40), arms = Arm.floor(0.20, 0.40, elbow: V3(0.6, 0.3, -1)), base = board.pose(board.top, arms: arms), back = V3(0.09, board.raised.y, board.feet + board.raised.z)
        func leg(_ t: Float) -> Leg {
            // 0 蹬直，1 膝盖提到胸前
            let u = t - t.rounded(.down), v = track(u, [0, 0, 1, 1, 0], at: [0, 0.06, 0.46, 0.56, 1])
            return Leg(reach: .ankle(V3(0.09, lerp(back.y, 0.255, v) + 0.12 * sin(min(1, v * 1.1) * .pi), lerp(back.z, -0.10, ramp(v, 0.06, 1))), pitch: track(v, [-72, -86, -72], at: [0, 0.4, 1]), turn: 0, knee: V3(0, -1, 1)), toe: 72 * (1 - ramp(v, 0, 0.35)))
        }
        return .loop(0.96, yaw: -72, cover: 8) { t in
            let up = 0.5 - 0.5 * cos(4 * .pi * (t - 0.02))
            return base.with { $0.hip.y += 0.097 * up; $0.lean += 14 * up; $0.neck -= 5 * up; $0.legs = [leg(t), leg(t + 0.5)] }
        }
    }

    // MARK: - 雪橇、战绳

    private static let sled: [Prop] = sides { s in
        [.beam(V3(s * 0.24, 0.08, 0.90), V3(s * 0.24, 1.10, 0.90), 0.022, .metal), .box(V3(0.07, 0.06, 1.0), at: V3(s * 0.24, 0.03, 1.28), .frame)]
    } + [.box(V3(0.55, 0.04, 0.62), at: V3(0, 0.08, 1.30), .frame), .beam(V3(-0.24, 0.55, 0.90), V3(0.24, 0.55, 0.90), 0.018), .beam(V3(0, 0.1, 1.30), V3(0, 0.45, 1.30), 0.024, .metal)]
        + (0..<3).map { .plate(0.20, 0.05, at: V3(0, 0.13 + Float($0) * 0.055, 1.30), turn: .z(90)) }

    /// 两手交替上下甩，波浪从手里出发，一路传到固定在地上的那头，越走越小
    private static var battleRope: Motion {
        let seconds: Float = 0.68, mid: Float = 1.00, swing: Float = 0.17, start: Float = 0.52, end: Float = 2.72
        func arm(_ t: Float) -> Arm { .to(0.20, mid + swing * cos(t * 2 * .pi), 0.36, elbow: V3(0.5, -1, -0.8), .thumb(V3(0, 0.86, -0.5))) }
        // 每一小段绳子都比前一段晚一点动
        let ropes = Side.allCases.flatMap { side -> [Prop] in
            let n = 12, late: Float = side == .left ? 0 : 0.5, low = Prop.End.on(.grip(side), V3(0, -0.012, -0.075))
            let nodes = [Prop.End.on(.grip(side), V3(0, 0, 0.075)), .grip(side), low] + (1...n).map { i -> Prop.End in
                let d = Float(i) / Float(n), fade = (1 - d) * (1 - d * 0.35), rest = track(d, [mid - 0.10, 0.62, 0.22, 0.045], at: [0, 0.25, 0.62, 1])
                return .wave(V3(side.sign * lerp(0.20, 0.10, d), max(rest, 0.045 + swing * fade), start + (end - start) * d), V3(0, swing * fade, 0), late + d * 0.40 * (end - start) / seconds)
            }
            return zip(nodes, nodes.dropFirst()).map { .link($0, $1, 0.018, .rope) }
        }
        return .loop(seconds, keys: 12, props: ropes + [.lathe([Prop].head(0.035, 0.30), at: V3(0, 0.045, end), .metal), .ball(0, at: V3(0, 0.1, 1.25))], yaw: -56) { t in
            let bob = cos(t * 4 * .pi)
            return Pose(0.80 + 0.012 * bob, -0.13, lean: 24, twist: -4 * cos(t * 2 * .pi), neck: -10, arms: arm(t), right: arm(t + 0.5), legs: .plant(0.21, 0, turn: 16))
        }
    }
}

private func both(_ leg: Leg) -> [Leg] { [leg, leg] }
private extension Pose {
    /// 右臂像绳子一样拎着，全程弯 9 度
    var hanging9: Pose { with { $0.arms[1] = $0.arms[1].straight(9) } }
}
private extension Motion {
    /// 换成经过中间姿势不停顿的走法
    func flowing(cover: Int) -> Motion { Motion(keys, props: props, yaw: yaw, pitch: pitch, smooth: true, cover: cover) }
}
