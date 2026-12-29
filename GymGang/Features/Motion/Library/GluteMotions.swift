import simd

extension MotionLibrary {
    static func glutes(_ key: String) -> Motion? {
        switch key {
        // MARK: 臀推
        case "hip_thrust": return thrust(hands: 0.30, load: 0.045, props: .barbell(plate: 0.17) + padding, yaw: -45)
        case "db_hip_thrust": return thrust(hands: 0.19, load: 0.075, props: wideDumbbell, yaw: -60)
        case "smith_hip_thrust": return thrust(hands: 0.30, load: 0.045, barZ: 0.045, props: lowSmith(z: 0.045) + padding, yaw: -45)
        case "hip_thrust_machine": return thrustMachine

        // MARK: 蹲和拉
        case "sumo_deadlift": return sumoDeadlift
        case "db_sumo_squat":
            // 手指勾住竖着的哑铃上面那片，胳膊一直垂直
            return LegRig.sweep(props: .uprightDumbbell(top: .zero, bottom: V3(0, -0.20, 0), size: 0.075, on: .hands), yaw: -30) { u in
                let p = Pose(lerp(0.895, 0.47, u), lerp(-0.02, -0.12, u), lean: lerp(2, 17, u), neck: -8 * u, legs: .plant(0.38, 0, turn: 45))
                return p.with(arms: p.reaching(0.074, p.shoulder.z + lerp(0.10, 0.03, u), elbow: V3(1, 0, -0.4), .thumb(.forward)))
            }
        case "cable_pull_through":
            // 绳索从两腿之间穿过，胳膊始终是直的，只有髋在折叠
            return LegRig.sweep(down: 1.7, up: 1.0, end: 0.3, props: .rope(0, 0.15, -1.0, knot: V3(0, -0.063, -0.135), tail: 1), yaw: -105) { u in
                let p = Pose(lerp(0.918, 0.80, u), lerp(0.03, -0.25, u), lean: lerp(-3, 66, u), bend: lerp(0, -3, u), neck: -12 * u, legs: .plant(0.25, 0, turn: 20))
                let s = p.shoulder, a = lerp(-15, 31, u).rad
                return p.with(arms: Arm.to(0.062, s.y - cos(a) * 0.6, s.z - sin(a) * 0.6, elbow: V3(1, 0, -0.4), .thumb(V3(0, -sin(a), cos(a)))).straight(7))
            }

        // MARK: 后踢
        case "glute_kickback_machine": return kickbackMachine
        case "cable_kickback":
            let base = Pose(0.945, 0, lean: 22, neck: -10, arms: .to(0.17, 1.12, 0.62, elbow: V3(0.6, -1, 0), .thumb(.up)), legs: .plant(0.09, 0.02, turn: 6))
            // 腿往后摆时脚一直离地
            return .sweep(out: 1.0, back: 1.6, end: 0.6, n: 6, props: .cable(0, 0.14, 0.78, to: .on(.bone(.shinR), V3(0, -0.36, 0.05))) + cuff(.shinR)
                            + sides { s in [.tube(0.016, 0.30, at: V3(s * 0.17, 1.12, 0.62), turn: .z(90), .metal)] + [Float(0.98), 1.26].map { .beam(V3(s * 0.17, $0, 0.62), V3(s * 0.05, $0, 0.84), 0.014, .metal) } }, yaw: -85) { u in
                base.with { $0.legs[1] = .joint(lerp(50, -16, u), knee: track(u, [54, 50, 38, 12], at: [0, 0.35, 0.65, 1]), ankle: 12); $0.lean = lerp(20, 24, u) }
            }
        case "donkey_kick":
            let rest = Leg.joint(83, knee: 90, ankle: -70)
            return .sweep(end: 0.6, yaw: -80) { u in
                // 重心靠到撑地的左膝上，右膝先离地一点，抬起、放回时才不蹭地
                Pose(0.503, 0, lean: 83, tilt: 5, neck: -10, arms: .floor(0.19, 0.475, elbow: V3(0.3, 0.2, -1)), legs: rest, rightLeg: .joint(lerp(83, -6, u), knee: 90, ankle: lerp(-70, -5, ramp(u, 0, 0.6))))
            }

        // MARK: 臀桥
        case "glute_bridge": return .sweep(end: 1.0, yaw: -75) { bridge(26 * $0) }
        case "single_leg_glute_bridge":
            return .sweep(end: 1.0, yaw: -75) { u in bridge(26 * u).with { $0.legs[0] = .joint(lerp(48, 6, u), knee: 6, ankle: -10) } }

        // MARK: 髋外展
        case "hip_abduction": return abductionMachine
        case "cable_hip_abduction":
            let base = Pose(0.95, 0, x: -0.03, arms: .to(0.24, 0.98, 0.02, elbow: V3(1, 0, -0.6), .thumb(.forward)), right: .to(0.62, 1.12, 0.05, elbow: V3(0.2, -1, -0.4), .thumb(.up)), rightLeg: .plant(0.10, 0, turn: 5))
            // 骨盆把左脚稍微提起来，全程不碰地
            return .sweep(out: 1.0, back: 1.6, end: 0.5, props: .cable(-0.72, 0.14, 0.14, to: .on(.bone(.shin), V3(-0.05, -0.36, 0.02))) + cuff(.shin)
                            + [.tube(0.015, 0.34, at: V3(-0.62, 1.12, 0.05), turn: .z(90), .metal), .beam(V3(-0.62, 1.28, 0.05), V3(-0.78, 1.28, 0.10), 0.012, .metal), .beam(V3(-0.62, 0.96, 0.05), V3(-0.78, 0.96, 0.10), 0.012, .metal)], yaw: 150) { u in
                base.with { $0.legs[0] = .joint(lerp(16, 8, u), out: lerp(-1, 36, u), knee: lerp(27, 6, ramp(u, 0, 0.7)), ankle: 9); $0.tilt = -4; $0.side = 4 }
            }
        case "side_leg_raise":
            return .sweep(end: 0.6, yaw: 170, pitch: 20) { u in lying(legs: .joint(25, knee: 45, ankle: -5), rightLeg: .joint(0, out: lerp(-2, 40, u), knee: 2)) }
        case "clamshell":
            // 上方的腿绕「髋—脚踝」连线转，脚才不会离开下方的脚；两头的角度是这样算出来的
            return .rep(lying(legs: .joint(45, knee: 90), rightLeg: .joint(45, out: -13.4, knee: 88.3)), lying(legs: .joint(45, knee: 90), rightLeg: .joint(34, out: 18.6, turn: 37.8, knee: 88.3)), top: 0.6, props: loop, yaw: -150, pitch: 25)
        case "band_walk": return bandWalk
        default: return nil
        }
    }

    // MARK: - 臀推

    /// 上背靠在横放的凳沿（高 0.42，z = -0.30）上转动。load：压在髋上的东西半径多大。它卡在躯干和大腿之间的折缝里，两边都刚好挨着
    private static func thrustPose(_ u: Float, load: Float, legs: Leg = .plant(0.14, 0.49, turn: 8)) -> (Pose, V3) {
        let lean = lerp(-48, -92, u), up = V3(0, cos(lean.rad), sin(lean.rad)), front = V3(0, -sin(lean.rad), cos(lean.rad)), hip = V3(0, 0.42, -0.30) - up * 0.36 + front * 0.10
        let p = Pose(hip.y, hip.z, lean: lean, neck: lerp(12, 28, u), legs: legs), s = Skeleton(p), thigh = s[.thigh].q.act(.forward), n = V3(0, front.y + thigh.y, front.z + thigh.z).unit()
        // 折缝越窄，离髋关节越远
        return (p, hip + n * ((0.104 + load) / max(0.5, simd_dot(n, front))))
    }
    private static func thrust(hands x: Float, load: Float, barZ: Float? = nil, props: [Prop], yaw: Float) -> Motion {
        .sweep(out: 0.9, back: 1.6, end: 0.8, props: props + .crossBench(0.42, z: -0.45, depth: 0.30), yaw: yaw, pitch: 6) { u in
            var (p, bar) = thrustPose(u, load: load)
            // 史密斯的杠只能走竖直线，人跟着它前后挪一点
            if let barZ { p.hip.z += barZ - bar.z; bar.z = barZ }
            return p.with(arms: .to(x, bar.y, bar.z, elbow: V3(1, 0.2, -0.3), .thumb(.inward)))
        }
    }
    /// 双脚踩在踏板上，滚筒压在髋上，两侧的定长摇臂绕身后的转轴走，手扶立着的把手
    private static var thrustMachine: Motion {
        let legs = Leg.ankle(0.14, 0.20, 0.54, pitch: 14, turn: 6, knee: V3(0.12, 1, 0)), x: Float = 0.39, a = thrustPose(0, load: 0.055, legs: legs).1, b = thrustPose(1, load: 0.055, legs: legs).1, swing = Swing(a, b, pivot: 0.60)
        // 折缝的方向正好是髋部过渡骨的朝向，摇臂瞄着它转
        func local(_ u: Float, _ p: V3) -> V3 { let f = Skeleton(thrustPose(u, load: 0.055, legs: legs).0)[.hip]; return f.q.inverse.act(p + V3(f.p.x, 0, 0) - f.p) }
        let arm = Prop.Anchor.swing(swing.center, to: .on(.bone(.hip), (local(0, a) + local(1, b)) / 2)), c = swing.center
        // 滚筒装在摇臂上，走的弧线就是摇臂的弧线
        let props: [Prop] = [.tube(0.055, 0.46, at: V3(0, swing.radius, 0), .pad, on: arm), .tube(0.018, 2 * x, at: V3(0, swing.radius, 0), .metal, on: arm), .box(V3(0.50, 0.03, 0.34), at: V3(0, 0.12, 0.60), turn: .x(-14), .frame), .box(V3(0.50, 0.10, 0.06), at: V3(0, 0.05, 0.66)),
                             .box(V3(0.52, 0.12, 0.34), at: V3(0, 0.36, -0.47), round: 0.04, .pad), .beam(V3(0, 0.03, -0.47), V3(0, 0.32, -0.47), 0.04), .beam(V3(0, 0.03, -1.0), V3(0, 0.03, 0.62), 0.03), .beam(V3(-x, 0.16, c.z), V3(x, 0.16, c.z), 0.026)]
        return .sweep(out: 0.9, back: 1.6, end: 0.8, props: props + .stack(at: V3(0, 0, -1.05), height: 1.25, from: .on(.bone(.pelvis), .zero), to: .world(0, -0.2, -0.3)) + sides { s in
            [.tube(0.018, swing.radius, at: V3(s * x, swing.radius / 2, 0), turn: .z(90), .frame, on: arm), .lathe([Prop].head(0.05, 0.06), at: V3(s * x, c.y, c.z), .metal), .beam(V3(s * x, 0.03, c.z), V3(s * x, c.y, c.z), 0.026),
             .tube(0.016, 0.16, at: V3(s * 0.30, 0.40, 0.02), turn: .z(90), .metal), .beam(V3(s * 0.30, 0.32, 0.02), V3(s * 0.30, 0.03, 0.02), 0.018), .beam(V3(s * 0.30, 0.03, 0.02), V3(0, 0.03, 0.02), 0.022)]
        }, yaw: -60, pitch: 6) { u in
            thrustPose(u, load: 0.055, legs: legs).0.with(arms: .to(0.30, 0.40, 0.02, elbow: V3(0.7, -0.2, -1), .thumb(.up)))
        }
    }

    // MARK: - 蹲和拉

    /// 宽站距，手在两腿之间。胳膊始终是直的，膝盖先往外让开，杠再贴着腿上去
    private static var sumoDeadlift: Motion {
        let x: Float = 0.12, legs = Leg.plant(0.42, 0, turn: 42), stand = Pose(0.880, -0.015, lean: -1, legs: legs)
        let low: Float = 0.22, knee: Float = 0.50, top = Skeleton(stand.with(arms: stand.reaching(x, 0.128, bend: 5))).grip(.left).p.y
        return .sweep(out: 1.35, back: 1.9, start: 0.45, end: 0.5, n: 7, props: .barbell(plate: 0.22), yaw: -40, cover: 0) { u in
            let y = lerp(low, top, u), at = [low, knee, top]
            return Pose(1, track(y, [-0.215, -0.20, -0.015], at: at), lean: track(y, [47, 41, -1], at: at), bend: track(y, [-3, -3, 0], at: at), neck: track(y, [-18, -12, 0], at: at), legs: legs)
                .holding(x, y, 0.128, elbow: V3(1, 0, -0.6), bend: 5).with { $0.arms = both($0.arms[0].straight(5)) }
        }
    }

    // MARK: - 后踢

    /// 踏板装在长摆臂上，绕髋后上方的转轴走圆弧；脚掌贴着踏板一起转
    private static var kickbackMachine: Motion {
        let pivot = V3(-0.32, 1.01, -0.30), r: Float = 0.71, arm = Prop.Anchor.swing(pivot, to: .on(.bone(.footR), .zero))
        func pose(_ u: Float) -> Pose {
            let a = lerp(41, -17, u).rad, ankle = V3(0.10, pivot.y - cos(a) * r, pivot.z + sin(a) * r)
            return Pose(1.04, 0, lean: 32, neck: -12, arms: .to(0.24, 1.20, 0.62, elbow: V3(1, -0.6, -0.3), .thumb(.inward)), legs: .plant(0.10, -0.02, y: 0.18, turn: 4), rightLeg: .ankle(ankle.x, ankle.y, ankle.z, pitch: lerp(-8, -66, u)))
        }
        // 踏板中心在摆臂的坐标里不动
        let s = Skeleton(pose(0)), f = arm.frame(s), plate = f.q.inverse.act(s[.footR].point(V3(0, -Body.ankle - 0.016, 0.03)) - f.p)
        return .sweep(end: 0.6, n: 6, props:
                        [.box(V3(0.24, 0.03, 0.30), at: V3(0, -Body.ankle - 0.016, 0.03), .frame, on: .bone(.footR)), .link(.on(arm, .zero), .on(arm, V3(0, plate.y, plate.z)), 0.024, .frame), .link(.on(arm, V3(0, plate.y, plate.z)), .on(arm, plate), 0.022, .frame), .lathe([Prop].head(0.05, 0.07), at: pivot, .metal),
                         .plate(0.15, 0.05, at: V3(-0.06, plate.y * 0.55, plate.z * 0.55), on: arm),
                         .box(V3(0.28, 0.18, 0.50), at: V3(0.16, 0.09, 0.05), .frame), .beam(V3(0.10, 0.03, -0.2), V3(0.10, 0.03, 0.72), 0.03), .beam(V3(-0.30, 0.03, 0.66), V3(0.30, 0.03, 0.66), 0.03), .box(V3(0.34, 0.46, 0.08), at: V3(0, 1.16, 0.40), turn: .x(32), round: 0.03, .pad),
                         .beam(V3(0, 0.05, 0.62), V3(0, 1.18, 0.50), 0.04), .beam(pivot, V3(-0.32, 1.10, 0.50), 0.028), .beam(V3(-0.32, 1.10, 0.50), V3(0, 1.10, 0.50), 0.03), .tube(0.016, 0.62, at: V3(0, 1.20, 0.62), .metal)], yaw: -85, pose)
    }

    // MARK: - 髋外展

    /// 垫子在膝盖外侧，摇臂在座位下面，转轴正对髋关节
    private static var abductionMachine: Motion {
        func pose(_ out: Float) -> Pose { Pose(0.58, -0.05, lean: -16, neck: 8, arms: .to(0.30, 0.52, -0.05, elbow: V3(1, 0, -0.6), .thumb(.forward)), legs: .joint(72, out: out, knee: 80)) }
        let s = Skeleton(pose(20)), up = s[.pelvis].q.act(Quat.x(-72).act(.forward)).unit()
        let pads = Side.allCases.flatMap { side -> [Prop] in
            let x = side.sign, thigh = Prop.Anchor.bone(.thigh.on(side)), pivot = s[.thigh.on(side)].p - up * 0.17, a = Prop.Anchor.swing(pivot, to: .on(thigh, V3(x * 0.115, -0.34, 0)), axis: up)
            return [.box(V3(0.05, 0.22, 0.15), at: V3(x * 0.100, -0.34, 0), round: 0.02, .pad, on: thigh), .tube(0.02, 0.36, at: V3(0, 0.18, 0), turn: .z(90), .frame, on: a), .tube(0.018, 0.17, at: V3(0.085, 0.36, 0), .frame, on: a),
                    .box(V3(0.11, 0.025, 0.24), at: V3(0, -0.10, 0.05), .frame, on: .bone(.foot.on(side)))]
        }
        return .rep(pose(2), pose(38), down: 1.8, top: 0.8, props: .seat(height: 0.46, z: 0.03, depth: 0.40, backrest: 0.66, lean: 16) + .stack(at: V3(0, 0, -0.75), height: 1.5, from: .on(.bone(.knee), .zero), to: .on(.bone(.kneeR), .zero), ratio: 0.5) + pads
                        + LegRig.sideHandles(y: 0.52, z: -0.05, x: 0.30), yaw: -45, pitch: 26)
    }

    /// 弹力圈一直绷着，往左横走两步再走回来。迈的脚先离地，落稳了重心才跟过去
    private static var bandWalk: Motion {
        func pose(_ x: Float, _ left: Leg, _ right: Leg) -> Pose { Pose(0.80, -0.08, x: x, lean: 24, neck: -12, arms: .to(0.05, -0.16, 0.32, elbow: V3(1, -0.8, 0), .thumb(.up), in: .chest), legs: left, rightLeg: right) }
        // 四次迈步：左脚出去、右脚跟上、右脚回来、左脚收回。右脚的 x 往左为负
        let moves: [(left: (Float, Float), right: (Float, Float), body: (Float, Float))] = [((0.02, 0.32), (0.30, 0.30), (-0.14, 0.01)), ((0.32, 0.32), (0.30, -0.04), (0.01, 0.14)), ((0.32, 0.32), (-0.04, 0.30), (0.14, 0.01)), ((0.32, 0.02), (0.30, 0.30), (0.01, -0.14))]
        let n = 6
        return Motion(moves.flatMap { m in (0..<n).map { i -> Motion.Key in
            let u = Float(i) / Float(n), go = ramp(u, 0.16, 0.80), up = 0.055 * sin(ramp(u, 0, 0.94) * .pi)
            func foot(_ x: (Float, Float)) -> Leg { .plant(lerp(x.0, x.1, go), 0, y: x.0 == x.1 ? 0 : up, turn: 4) }
            return .init(pose(lerp(m.body.0, m.body.1, ramp(u, 0, 1)), foot(m.left), foot(m.right)), move: 0.66 / Float(n), hold: i == 0 ? 0.14 : 0)
        } }, props: loop, yaw: 155, smooth: true, cover: n)
    }
}

// MARK: - 共用

/// 杠上的护垫
private var padding: [Prop] { [.tube(0.045, 0.38, at: .zero, .pad, on: .hands)] }
/// 史密斯架只画下半截，不然人在画面里太小
private func lowSmith(z: Float) -> [Prop] {
    .barbell(plate: 0.17, length: 1.5) + sides { [.beam(V3($0 * 0.56, 0, z), V3($0 * 0.56, 1.15, z), 0.017, .metal), .beam(V3($0 * 0.56, 0.02, z - 0.35), V3($0 * 0.56, 0.02, z + 0.35), 0.03), .box(V3(0.055, 0.10, 0.055), at: V3($0 * 0.56, 0, 0), round: 0.012, .frame, on: .hands)] } + [.beam(V3(-0.56, 1.15, z), V3(0.56, 1.15, z), 0.03)]
}
/// 横在髋上的大哑铃，两手扶住两头
private var wideDumbbell: [Prop] { [.tube(0.016, 0.40, at: .zero, .metal, on: .hands)] + sides { [.lathe([Prop].head(0.080, 0.09), at: V3($0 * 0.105, 0, 0), on: .hands)] } }

/// 仰卧，肩不动，髋抬到身体倾斜 a 度；头一直枕在地上
private func bridge(_ a: Float) -> Pose {
    let p = Pose(0.115 + 0.485 * sin(a.rad), -0.42 + 0.485 * cos(a.rad), lean: -90 - a, arms: .floor(0.32, 0.06, elbow: V3(1, 0.3, 0)), legs: .plant(0.13, 0.42, turn: 6))
    func back(_ s: Skeleton) -> Float { s[.head].point(V3(0, 0.10, -0.09)).y }
    return .fit(0.018, -10...60, back) { n in p.with { $0.neck = n } }
}
/// 左侧在下的侧卧，左臂弯起来垫着头，右手撑在胸前
private func lying(legs: Leg, rightLeg: Leg) -> Pose {
    Pose(0.178, 0, tilt: 88, side: -16, arms: Arm(reach: .to(V3(0.74, 0.040, 0.0), elbow: V3(0.2, 0.15, 1), .world), grip: .flat(fingers: V3(0.3, 0, -1), back: .down), open: true, shrug: 0.02, forward: 0.03), right: .floor(-0.33, 0.29, elbow: V3(0.2, 1, -0.2), fingers: V3(-1, 0, 0.6)), legs: legs, rightLeg: rightLeg)
}
/// 套在膝盖上方的弹力圈
private var loop: [Prop] {
    let l = Prop.Anchor.bone(.thigh), r = Prop.Anchor.bone(.thighR), y: Float = -0.32
    return [l, r].map { .tube(0.082, 0.035, at: V3(0, y, 0.004), turn: .z(90), .rope, on: $0) } + [Float(0.06), -0.055].map { .link(.on(l, V3(0, y, $0)), .on(r, V3(0, y, $0)), 0.016) }
}
/// 脚踝套
private func cuff(_ shin: Bone) -> [Prop] { [.tube(0.052, 0.06, at: V3(0, -0.36, -0.005), turn: .z(90), .rope, on: .bone(shin))] }
