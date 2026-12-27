import simd

extension MotionLibrary {
    static func glutes(_ key: String) -> Motion? {
        switch key {
        // MARK: 臀推
        case "hip_thrust":
            return .rep(thrust(-48, hands: 0.30), thrust(-92, hands: 0.30), top: 0.7, props: .barbell(plate: 0.17) + padding + crossBench, yaw: -45, pitch: 6)
        case "db_hip_thrust":
            return .rep(thrust(-48, hands: 0.19, bar: 0.138), thrust(-92, hands: 0.19, bar: 0.138), top: 0.7, props: wideDumbbell + crossBench, yaw: -60, pitch: 6)
        case "smith_hip_thrust":
            return .rep(thrust(-48, hands: 0.30, barZ: 0.055), thrust(-92, hands: 0.30, barZ: 0.055), top: 0.7, props: lowSmith(z: 0.055) + padding + crossBench, yaw: -45, pitch: 6)
        case "hip_thrust_machine":
            // 双脚踩在踏板上，压垫固定在髋部，手扶两侧把手
            func pose(_ lean: Float) -> Pose {
                thrust(lean, hands: 0).with { $0.arms = [Arm](repeating: .to(0.36, 0.46, -0.06, elbow: V3(0.6, 0.6, -1), .thumb(.forward)), count: 2); $0.legs = [Leg](repeating: .ankle(0.13, 0.20, 0.54, pitch: 14, turn: 6), count: 2) }
            }
            return .rep(pose(-50), pose(-94), top: 0.7, props: .roller(on: .pelvis, at: V3(0, 0.075, 0.135), length: 0.56, radius: 0.055) + stack(z: -0.95, height: 1.25)
                        + [.box(V3(0.50, 0.03, 0.34), at: V3(0, 0.12, 0.60), turn: .x(-14), .frame), .box(V3(0.50, 0.10, 0.06), at: V3(0, 0.05, 0.66)), .box(V3(0.52, 0.12, 0.34), at: V3(0, 0.36, -0.47), round: 0.04, .pad), .beam(V3(0, 0.03, -0.47), V3(0, 0.32, -0.47), 0.04), .beam(V3(0, 0.03, -0.95), V3(0, 0.03, 0.62), 0.03)]
                        + sides { s in [.link(.world(s * 0.31, 0.30, -0.55), .on(.bone(.pelvis), V3(s * 0.31, 0.075, 0.135)), 0.022, .frame), .tube(0.016, 0.16, at: V3(s * 0.36, 0.46, -0.06), turn: .y(90), .metal), .beam(V3(s * 0.36, 0.03, -0.14), V3(s * 0.36, 0.46, -0.14), 0.02)] }, yaw: -60, pitch: 6)

        // MARK: 蹲和拉
        case "sumo_deadlift":
            let legs = Leg.plant(0.42, 0, turn: 42)
            let low = Pose(0.50, -0.24, lean: 47, neck: -20, arms: .to(0.11, 0.22, 0.11, elbow: V3(1, 0, -0.6), .thumb(.inward)), legs: legs)
            let up = Pose(0.865, -0.02, lean: 0, arms: .to(0.11, 0.76, 0.115, elbow: V3(1, 0, -0.6), .thumb(.inward)), legs: legs)
            return .rep(low, up, props: .barbell(plate: 0.22), yaw: -40, cover: 0)
        case "db_sumo_squat":
            let legs = Leg.plant(0.38, 0, turn: 45)
            let up = Pose(0.89, -0.02, lean: 3, arms: .to(0.05, 0.76, 0.12, elbow: V3(1, 0, -0.4), .thumb(.forward)), legs: legs)
            let low = Pose(0.49, -0.12, lean: 16, neck: -8, arms: .to(0.05, 0.36, 0.13, elbow: V3(1, 0, -0.4), .thumb(.forward)), legs: legs)
            return .rep(low, up, props: hangingDumbbell, yaw: -30, cover: 0)
        case "cable_pull_through":
            let legs = Leg.plant(0.20, 0, turn: 14)
            let low = Pose(0.80, -0.24, lean: 72, neck: -10, arms: .to(0.05, 0.52, -0.12, elbow: V3(1, 0, 0.3), .thumb(V3(0, 1, 0.3))), legs: legs)
            let up = Pose(0.93, 0.02, lean: -2, arms: .to(0.05, 0.82, 0.17, elbow: V3(1, 0, -0.4), .thumb(V3(0, 0.4, 1))), legs: legs)
            return .rep(low, up, top: 0.6, props: .cable(0, 0.15, -1.0, to: .hands, column: 1.7), yaw: -105, cover: 0)

        // MARK: 后踢
        case "glute_kickback_machine":
            let hold = Arm.to(0.24, 1.20, 0.62, elbow: V3(1, -0.6, -0.3), .thumb(V3(-0.3, 1, 0)))
            func pose(_ leg: Leg) -> Pose { Pose(1.04, 0, lean: 32, neck: -12, arms: hold, legs: .plant(0.10, -0.02, y: 0.18, turn: 4), rightLeg: leg) }
            return .rep(pose(.joint(94, knee: 92, ankle: 5)), pose(.joint(2, knee: 14, ankle: 5)), top: 0.6, props:
                        [.box(V3(0.24, 0.03, 0.30), at: V3(0, -0.10, 0.03), .frame, on: .bone(.footR)), .link(.world(-0.32, 1.10, 0.30), .on(.bone(.footR), V3(-0.14, -0.10, 0.03)), 0.024, .frame),
                         .box(V3(0.28, 0.18, 0.50), at: V3(0.16, 0.09, 0.05), .frame), .beam(V3(0.10, 0.03, -0.2), V3(0.10, 0.03, 0.72), 0.03), .beam(V3(-0.30, 0.03, 0.66), V3(0.30, 0.03, 0.66), 0.03), .box(V3(0.34, 0.46, 0.08), at: V3(0, 1.16, 0.40), turn: .x(32), round: 0.03, .pad),
                         .beam(V3(0, 0.05, 0.62), V3(0, 1.18, 0.50), 0.04), .beam(V3(-0.32, 1.10, 0.30), V3(0, 1.10, 0.50), 0.03), .tube(0.016, 0.62, at: V3(0, 1.20, 0.62), .metal)], yaw: -85)
        case "cable_kickback":
            let hold = Arm.to(0.17, 1.12, 0.62, elbow: V3(0.6, -1, 0), .thumb(.up))
            func pose(_ leg: Leg) -> Pose { Pose(0.93, 0, lean: 22, neck: -10, arms: hold, legs: .plant(0.09, 0.02, turn: 6), rightLeg: leg) }
            return .rep(pose(.joint(50, knee: 52, ankle: 14)), pose(.joint(-16, knee: 14, ankle: 10)), top: 0.6, props: .cable(0, 0.14, 0.78, to: .on(.bone(.shinR), V3(0, -0.36, 0.05)))
                        + cuff(.shinR) + sides { s in [.tube(0.016, 0.30, at: V3(s * 0.17, 1.12, 0.62), turn: .z(90), .metal)] + [Float(0.98), 1.26].map { .beam(V3(s * 0.17, $0, 0.62), V3(s * 0.05, $0, 0.84), 0.014, .metal) } }, yaw: -85)
        case "donkey_kick":
            func pose(_ leg: Leg) -> Pose { Pose(0.495, 0, lean: 79, neck: -8, arms: .floor(0.19, 0.475, elbow: V3(0.3, 0.2, -1)), legs: .joint(79, knee: 90, ankle: -75), rightLeg: leg) }
            return .rep(pose(.joint(79, knee: 90, ankle: -75)), pose(.joint(-8, knee: 90, ankle: -5)), top: 0.6, yaw: -80)

        // MARK: 臀桥
        case "glute_bridge":
            return .rep(bridge(0), bridge(26), top: 0.7, yaw: -75)
        case "single_leg_glute_bridge":
            func pose(_ a: Float, _ flex: Float) -> Pose { bridge(a).with { $0.legs[0] = .joint(flex, knee: 6, ankle: -10) } }
            return .rep(pose(0, 48), pose(26, 6), top: 0.7, yaw: -75)

        // MARK: 髋外展
        case "hip_abduction":
            func pose(_ out: Float) -> Pose { Pose(0.58, -0.05, lean: -16, neck: 8, arms: .to(0.27, 0.56, 0.10, elbow: V3(1, 0, -0.6), .thumb(.forward)), legs: .joint(72, out: out, knee: 80, ankle: 0)) }
            return .rep(pose(2), pose(38), top: 0.6, props: .seat(height: 0.46, z: 0.03, depth: 0.40, backrest: 0.66, lean: 16) + stack(z: -0.75, height: 1.5) + sides { s in
                let shin = Prop.Anchor.bone(s > 0 ? .shin : .shinR), foot = Prop.Anchor.bone(s > 0 ? .foot : .footR)
                return [.box(V3(0.05, 0.22, 0.14), at: V3(s * 0.085, -0.06, 0), round: 0.02, .pad, on: shin), .box(V3(0.11, 0.02, 0.26), at: V3(0, -0.095, 0.05), .frame, on: foot),
                        .link(.world(s * 0.10, 0.30, 0.02), .on(shin, V3(s * 0.12, -0.12, 0)), 0.022, .frame), .link(.on(shin, V3(s * 0.12, -0.12, 0)), .on(foot, V3(s * 0.05, -0.095, 0)), 0.018, .frame),
                        .tube(0.016, 0.14, at: V3(s * 0.27, 0.56, 0.10), turn: .y(90), .metal), .beam(V3(s * 0.12, 0.40, 0.03), V3(s * 0.27, 0.55, 0.03), 0.016)]
            }, yaw: -45, pitch: 26)
        case "cable_hip_abduction":
            let hold = Arm.to(0.62, 1.12, 0.05, elbow: V3(0.2, -1, -0.4), .thumb(.up))
            func pose(_ out: Float) -> Pose { Pose(0.95, 0, x: -0.03, arms: .to(0.24, 0.98, 0.02, elbow: V3(1, 0, -0.6), .thumb(.forward)), right: hold, legs: .joint(8, out: out, knee: 3), rightLeg: .plant(0.10, 0, turn: 5)) }
            return .rep(pose(0), pose(36), top: 0.5, props: .cable(-0.72, 0.14, 0.14, to: .on(.bone(.shin), V3(-0.05, -0.36, 0.02))) + cuff(.shin)
                        + [.tube(0.015, 0.34, at: V3(-0.62, 1.12, 0.05), turn: .z(90), .metal), .beam(V3(-0.62, 1.28, 0.05), V3(-0.78, 1.28, 0.10), 0.012, .metal), .beam(V3(-0.62, 0.96, 0.05), V3(-0.78, 0.96, 0.10), 0.012, .metal)], yaw: 150)
        case "side_leg_raise":
            func pose(_ out: Float) -> Pose { lying(legs: .joint(25, knee: 45, ankle: -5), rightLeg: .joint(0, out: out, knee: 2, ankle: 0)) }
            return .rep(pose(0), pose(40), top: 0.6, yaw: 170, pitch: 20)
        case "clamshell":
            // 上方的腿绕「髋—脚踝」连线转 50 度，脚才不会离开下方的脚；下面的角度是这样算出来的
            let bottom = Leg.joint(45, knee: 90)
            return .rep(lying(legs: bottom, rightLeg: .joint(45, out: -13.4, knee: 88.3)), lying(legs: bottom, rightLeg: .joint(34, out: 18.6, turn: 37.8, knee: 88.3)), top: 0.6, props: loop, yaw: -150, pitch: 25)
        case "band_walk":
            func pose(_ x: Float, _ left: Leg, _ right: Leg) -> Pose { Pose(0.80, -0.08, x: x, lean: 24, neck: -12, arms: .to(0.05, -0.16, 0.32, elbow: V3(1, -0.8, 0), .thumb(.up), in: .chest), legs: left, rightLeg: right) }
            func foot(_ x: Float, lift: Float = 0) -> Leg { .plant(x, 0, y: lift, turn: 4) }
            // 右脚的 x 往左为负
            let steps = [pose(-0.14, foot(0.02), foot(0.30)), pose(-0.10, foot(0.18, lift: 0.05), foot(0.30)), pose(0, foot(0.32), foot(0.30)), pose(0.10, foot(0.32), foot(0.14, lift: 0.05))]
            return Motion((steps + [pose(0.14, foot(0.32), foot(-0.04)), pose(0.10, foot(0.32), foot(0.14, lift: 0.05)), pose(0, foot(0.32), foot(0.30)), pose(-0.10, foot(0.18, lift: 0.05), foot(0.30))]).map { .init($0, move: 0.4) }, props: loop, yaw: 155, smooth: true, cover: 2)
        default: return nil
        }
    }
}

// MARK: - 共用

/// 上背靠在横放的凳沿（高 0.42，z = -0.30）上转动，lean 从 -48 到 -92。杠压在大腿根的折缝里（髋正上方 bar 米，
/// 屈髋时折缝变窄要再高一点），往前挪就会穿进大腿；barZ 固定时杠走竖直线
private func thrust(_ lean: Float, hands x: Float, bar: Float = 0.115, barZ: Float? = nil) -> Pose {
    let up = V3(0, cos(lean.rad), sin(lean.rad)), front = V3(0, -sin(lean.rad), cos(lean.rad))
    let hip = V3(0, 0.42, -0.30) - up * 0.36 + front * 0.10, hand = hip + V3(0, bar + (92 + lean) * 0.0006, 0.01)
    return Pose(hip.y, hip.z, lean: lean, neck: 28, arms: .to(x, hand.y, barZ ?? hand.z, elbow: V3(1, 0.2, -0.3), .thumb(.inward)), legs: .plant(0.14, 0.49, turn: 8))
}
/// 横放的凳子，人的上背靠在前沿
private var crossBench: [Prop] {
    [.box(V3(1.0, 0.08, 0.30), at: V3(0, 0.38, -0.45), round: 0.025, .pad), .beam(V3(-0.36, 0.34, -0.45), V3(0.36, 0.34, -0.45), 0.025)]
        + sides { [.beam(V3($0 * 0.34, 0.03, -0.45), V3($0 * 0.34, 0.34, -0.45), 0.025), .beam(V3($0 * 0.34, 0.025, -0.62), V3($0 * 0.34, 0.025, -0.28), 0.025)] }
}
/// 杠上的护垫
private var padding: [Prop] { [.tube(0.045, 0.38, at: .zero, .pad, on: .hands)] }
/// 史密斯架只画下半截，不然人在画面里太小
private func lowSmith(z: Float) -> [Prop] {
    .barbell(plate: 0.17, length: 1.5) + sides { [.beam(V3($0 * 0.56, 0, z), V3($0 * 0.56, 1.15, z), 0.017, .metal), .beam(V3($0 * 0.56, 0.02, z - 0.35), V3($0 * 0.56, 0.02, z + 0.35), 0.03)] } + [.beam(V3(-0.56, 1.15, z), V3(0.56, 1.15, z), 0.03)]
}
/// 横在髋上的大哑铃，两手扶住两头
private var wideDumbbell: [Prop] { [.tube(0.016, 0.36, at: .zero, .metal, on: .hands)] + sides { [.tube(0.085, 0.09, at: V3($0 * 0.10, 0, 0), .plate, on: .hands)] } }
/// 竖着的哑铃，两手托住上面那头
private var hangingDumbbell: [Prop] { [.tube(0.016, 0.24, at: V3(0, -0.12, 0), turn: .z(90), .metal, on: .hands)] + [Float(0), -0.24].map { .tube(0.08, 0.08, at: V3(0, $0, 0), turn: .z(90), .plate, on: .hands) } }

/// 仰卧，肩不动，髋抬到身体倾斜 a 度
private func bridge(_ a: Float) -> Pose {
    Pose(0.115 + 0.485 * sin(a.rad), -0.42 + 0.485 * cos(a.rad), lean: -90 - a, neck: a * 0.9, arms: .floor(0.32, 0.06, elbow: V3(1, 0.3, 0)), legs: .plant(0.13, 0.42, turn: 6))
}
/// 左侧在下的侧卧，左臂弯起来垫着头，右手撑在胸前
private func lying(legs: Leg, rightLeg: Leg) -> Pose {
    Pose(0.18, 0, tilt: 84, arms: .to(0.76, 0.14, 0.0, elbow: V3(0.2, -0.15, 1), .thumb(.out), open: true), right: .floor(-0.30, 0.30, elbow: V3(-1, 0.6, 0.2), fingers: V3(-1, 0, 0.4)), legs: legs, rightLeg: rightLeg)
}
/// 套在膝盖上方的弹力圈
private var loop: [Prop] {
    let l = Prop.Anchor.bone(.thigh), r = Prop.Anchor.bone(.thighR), y: Float = -0.32
    return [l, r].map { .tube(0.082, 0.035, at: V3(0, y, 0.004), turn: .z(90), .rope, on: $0) } + [Float(0.06), -0.055].map { .link(.on(l, V3(0, y, $0)), .on(r, V3(0, y, $0)), 0.016) }
}
/// 脚踝套
private func cuff(_ shin: Bone) -> [Prop] { [.tube(0.052, 0.06, at: V3(0, -0.36, -0.005), turn: .z(90), .rope, on: .bone(shin))] }
private func sides(_ make: (Float) -> [Prop]) -> [Prop] { make(1) + make(-1) }
/// 配重箱，中心在 z
private func stack(z: Float, height: Float) -> [Prop] {
    [.box(V3(0.30, 0.50, 0.14), at: V3(0, 0.30, z), .plate), .box(V3(0.44, 0.05, 0.22), at: V3(0, 0.025, z)), .box(V3(0.44, 0.05, 0.14), at: V3(0, height, z))]
        + sides { [.beam(V3($0 * 0.19, 0, z), V3($0 * 0.19, height, z), 0.022)] }
}
