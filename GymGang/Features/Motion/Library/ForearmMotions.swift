import simd

extension MotionLibrary {
    static func forearms(_ key: String) -> Motion? {
        switch key {
        case "wrist_curl": return seatedWrist(palmUp: true, props: .barbell(plate: 0.13, length: 1.15), yaw: -40, pitch: 9)
        case "reverse_wrist_curl": return seatedWrist(palmUp: false, props: .barbell(plate: 0.10, length: 1.15), yaw: -48, pitch: 20)
        case "db_wrist_curl":
            // 单手做，另一只手扶着大腿
            return seatedWrist(palmUp: true, rest: .floor(0.15, 0.31, y: 0.588, elbow: V3(1, 0, -0.6), fingers: V3(0, -0.15, 1)), props: .dumbbell(.right), yaw: -62, pitch: 14)
        case "reverse_curl":
            // 大臂贴着身体，手背一直朝上
            let base = Pose(0.945, legs: .plant(0.12))
            return .sweep(back: 1.8, props: .barbell(plate: 0.15, length: 1.4)) { u in
                base.with { $0.lean = lerp(1, -1, u) }.with(arms: .joint(lerp(9, 20, u), lerp(4, 0, u), elbow: lerp(8, 126, u), roll: -90, wrist: lerp(0, 6, u)))
            }
        case "farmer_walk":
            // 步子小、躯干稳，哑铃贴着身体两侧几乎不晃
            let gait = Gait(travel: 0.92, front: 0.20, lift: 0.06, strike: 14, push: 40)
            return gait.motion(1.24, props: .dumbbells(size: 0.072) + .track(travel: 0.92, dashes: 2), yaw: -50) { t, legs, right in
                let swing = cos((t - 0.97) * 2 * .pi)
                return Pose(0.941 + 0.008 * cos((2 * t - 0.62) * 2 * .pi), 0, x: 0.012 * cos((t - 0.31) * 2 * .pi), lean: 3, turn: -3 * swing, tilt: 1.2 * cos((t - 0.31) * 2 * .pi), twist: 4 * swing, neck: -2, shrug: 0.004, arms: .joint(9 - 3 * swing, 78, elbow: 5), right: .joint(9 + 3 * swing, 78, elbow: 5), legs: legs, rightLeg: right)
            }
        case "dead_hang":
            // 胳膊几乎伸直，肩轻轻往下沉住
            let bar: Float = 2.25, p = Pose(1.06, 0, shrug: 0.03, legs: .joint(4, knee: 10, ankle: -35))
            return .hold(p.holding(0.21, bar, 0.01, below: true, elbow: V3(1, 0, -0.3), bend: 6), props: .pullUpBar(y: bar, z: 0.01), yaw: -35)
        case "gripper": return gripper
        default: return nil
        }
    }

    /// 坐着把前臂平放在大腿上，只有手腕在动。rest：左手不拿重量时放哪
    private static func seatedWrist(palmUp: Bool, rest: Arm? = nil, props: [Prop], yaw: Float, pitch: Float) -> Motion {
        let base = Pose(0.58, 0, lean: 14, bend: 40, neck: 8, legs: .plant(0.14, 0.42, turn: 6))
        func pose(_ up: Float) -> Pose {
            var arm = Arm.to(0.14, 0.60, 0.55, elbow: V3(0, -0.6, -1), .thumb(palmUp ? .out : .inward))
            arm.wrist = palmUp ? up : -up
            return base.with(arms: rest ?? arm, right: arm)
        }
        return .rep(pose(-48), pose(48), up: 0.9, down: 1.5, top: 0.6, props: .seat(height: 0.46) + props, yaw: yaw, pitch: pitch)
            .closeUp(rest == nil ? [.hand, .handR, .elbow, .elbowR, .knee, .kneeR] : [.handR, .elbowR, .kneeR], margin: rest == nil ? 0.135 : 0.15)
    }

    /// 握力器：靠掌根的一根手柄不动，手指那根绕着弹簧合拢，捏住停一下再慢慢松开
    private static var gripper: Motion {
        let pose = Pose(0.58, 0, lean: -2, neck: 14, arms: .floor(0.15, 0.24, y: 0.601, elbow: V3(1, 0, -0.6), fingers: V3(0, -0.15, 1)), right: .joint(34, 24, elbow: 80), legs: .plant(0.14, 0.42, turn: 0))
        let grip = Prop.Anchor.grip(.right), coil = V3(0.015, 0.0, 0.085), drive = Prop.Drive.tilt([0, 23], axis: .out, around: coil)
        /// 一根手柄：弹簧钢丝，外面套着握把
        func handle(_ end: V3) -> [Prop] {
            let d = end - coil, turn = Prop.along(d), n = simd_length(d)
            return [.tube(0.005, n, at: coil + d / 2, turn: turn, .metal, on: grip), .lathe([SIMD2(-0.066, 0), SIMD2(-0.066, 0.009), SIMD2(-0.060, 0.013), SIMD2(0, 0.0145), SIMD2(0.060, 0.013), SIMD2(0.066, 0.009), SIMD2(0.066, 0)], at: coil + d * (1 - 0.066 / n), turn: turn, .plate, on: grip)]
        }
        let moving = handle(V3(0.02, -0.075, -0.13)).map { var p = $0; p.drive = drive; return p }
        let tight = pose.with { $0.arms[1] = .joint(35, 24, elbow: 82, wrist: 4) }
        return .rep(pose, tight, up: 0.6, down: 1.2, top: 1.4, props: .seat(height: 0.46) + handle(V3(0.02, 0.045, -0.13)) + moving
                        + [Float(-0.012), 0, 0.012].map { .lathe([SIMD2(-0.005, 0), SIMD2(-0.005, 0.017), SIMD2(0.005, 0.017), SIMD2(0.005, 0)], at: coil + V3($0, 0, 0), .metal, on: grip) }, yaw: -65)
            .closeUp([.handR, .elbowR], margin: 0.16)
    }
}
