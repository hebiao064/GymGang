import simd

extension MotionLibrary {
    static func forearms(_ key: String) -> Motion? {
        switch key {
        case "wrist_curl": return seatedWrist(palmUp: true, props: .barbell(plate: 0.13, length: 1.15))
        case "reverse_wrist_curl": return seatedWrist(palmUp: false, props: .barbell(plate: 0.10, length: 1.15))
        case "db_wrist_curl":
            // 单手做，另一只手扶着大腿
            return seatedWrist(palmUp: true, yaw: -62, rest: .floor(0.15, 0.31, y: 0.607, elbow: V3(1, 0, -0.6), fingers: V3(0, -0.15, 1)), props: .dumbbell(.right))
        case "reverse_curl":
            let down = Pose(0.945, arms: .joint(9, 4, elbow: 10, roll: -90))
            return .rep(down, down.with { $0.arms = [Arm](repeating: .joint(20, 0, elbow: 128, roll: -90), count: 2) }, props: .barbell(plate: 0.15, length: 1.4))
        case "farmer_walk":
            func pose(_ y: Float, twist: Float, _ left: Leg, _ right: Leg) -> Pose { Pose(y, 0, lean: 3, twist: twist, neck: -2, arms: .joint(9, 90, elbow: 5), legs: left, rightLeg: right) }
            let step = pose(0.925, twist: -4, .plant(0.09, 0.19, y: 0.03, turn: 6, heel: -7), .plant(0.09, -0.21, turn: 6, heel: 35))
            let pass = pose(0.945, twist: 0, .plant(0.09, -0.01, turn: 6), .plant(0.09, 0.0, y: 0.06, turn: 6, heel: 28))
            return Motion([.init(step, move: 0.36), .init(pass, move: 0.36), .init(step.mirrored, move: 0.36), .init(pass.mirrored, move: 0.36)], props: .dumbbells(size: 0.072) + .track(travel: 0.8, dashes: 2), smooth: true)
        case "dead_hang":
            let bar: Float = 2.2
            return .hold(Pose(1.06, 0, shrug: 0.03, arms: .to(0.21, bar, 0.01, elbow: V3(1, 0, -0.3), .thumb(.inward)), legs: .joint(4, knee: 10, ankle: -35)), props: .pullUpBar(y: bar, z: 0.01), yaw: -35)
        case "gripper": return gripper()
        default: return nil
        }
    }

    /// 坐着把前臂平放在大腿上，只有手腕在动。rest：左手不拿重量时放哪
    private static func seatedWrist(palmUp: Bool, yaw: Float = -26, rest: Arm? = nil, props: [Prop]) -> Motion {
        func pose(_ up: Float) -> Pose {
            var arm = Arm.to(0.14, 0.60, 0.55, elbow: V3(0, -0.6, -1), .thumb(palmUp ? .out : .inward))
            arm.wrist = palmUp ? up : -up
            return Pose(0.58, 0, lean: 14, bend: 40, neck: 8, arms: rest ?? arm, right: arm, legs: .plant(0.14, 0.42, turn: 6))
        }
        return .rep(pose(-48), pose(48), up: 0.9, down: 1.3, top: 0.6, props: .seat(height: 0.46) + props, yaw: yaw, pitch: 14)
            .closeUp(rest == nil ? [.hand, .handR, .elbow, .elbowR, .knee, .kneeR] : [.handR, .elbowR, .kneeR], margin: rest == nil ? 0.16 : 0.15)
    }

    private static func gripper() -> Motion {
        // 手指不会动，合拢的是握力器：让左脚趾翘 4 度，带动 0.8 米外的手柄末端，脚上看不出来
        func pose(_ toe: Float) -> Pose {
            var foot = Leg.plant(0.14, 0.42, turn: 0)
            foot.toe = toe
            return Pose(0.58, 0, lean: -2, neck: 14, arms: .floor(0.15, 0.24, y: 0.62, elbow: V3(1, 0, -0.6), fingers: V3(0, -0.15, 1)), right: .joint(34, 24, elbow: 80), legs: foot)
        }
        let open = Skeleton(pose(0)), hand = open.grip(.right), toes = open[.toes]
        func fixed(_ v: V3) -> Prop.End { .on(.grip(.right), v) }
        func moving(_ v: V3) -> Prop.End { .on(.bone(.toes), toes.q.inverse.act(hand.point(v) - toes.p)) }
        let coil = V3(0.015, 0.0, 0.085)
        return .rep(pose(0), pose(4), up: 0.6, down: 1.2, top: 1.4, props: .seat(height: 0.46) + [
            .link(fixed(coil), fixed(V3(0.02, 0.045, -0.13)), 0.014, .plate), .link(fixed(coil), moving(V3(0.02, -0.075, -0.13)), 0.014, .plate),
            .tube(0.028, 0.035, at: coil, .metal, on: .grip(.right))], yaw: -65)
            .closeUp([.handR, .elbowR], margin: 0.16)
    }
}
