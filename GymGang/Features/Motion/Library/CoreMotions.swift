import simd

extension MotionLibrary {
    static func core(_ key: String) -> Motion? {
        switch key {
        case "crunch":
            // 骨盆和下背不动，只有肩胛骨卷离地面
            let low = supine(neck: 4, arms: ears(), legs: bent)
            return .rep(low, supine(bend: 40, neck: 24, arms: ears(0.05), legs: bent), yaw: -66, pitch: 14)
        case "sit_up":
            let low = supine(neck: 4, arms: crossed(0.125), right: crossed(0.165), legs: bent)
            let curl = supine(lean: -76, bend: 46, neck: 24, arms: crossed(0.125), right: crossed(0.165), legs: bent)
            let up = supine(lean: -14, bend: 26, neck: 10, arms: crossed(0.125), right: crossed(0.165), legs: bent)
            return Motion([.init(low, move: 0.6, hold: 0.3), .init(curl, move: 0.7), .init(up, move: 0.9, hold: 0.3), .init(curl, move: 0.8)], yaw: -66, pitch: 12, smooth: true, cover: 2)
        case "reverse_crunch":
            let low = supine(arms: palms, legs: .joint(90, knee: 90, ankle: -15))
            // 肩背贴地不动，骨盆向上卷
            let up = Pose(lean: -138, bend: 48, arms: palms, legs: .joint(112, knee: 105, ankle: -15)).pinned(.clavicle, y: 0.115, z: -0.485)
            return .rep(low, up, up: 0.9, down: 1.4, top: 0.8, yaw: -72, pitch: 12)
        case "lying_leg_raise":
            let low = supine(arms: palms, legs: together(5))
            return .rep(low, supine(arms: palms, legs: together(88)), up: 1.3, down: 1.9, yaw: -72, pitch: 12)
        case "hanging_leg_raise":
            return hanging(.joint(4, out: -2, knee: 4, ankle: -25), .joint(92, out: -2, knee: 4, ankle: -25), lean: -34, bend: 34)
        case "hanging_knee_raise":
            return hanging(.joint(4, out: -2, knee: 12, ankle: -25), .joint(104, out: -2, knee: 118, ankle: -10), lean: -34, bend: 44, top: 1)
        case "bicycle_crunch":
            // 左肘找右膝
            let a = supine(bend: 48, side: -12, twist: -50, neck: 18, arms: ears(0.03, elbow: 0.8), legs: .joint(16, knee: 6, ankle: -20), rightLeg: .joint(108, knee: 118, ankle: -10))
            return .rep(a, a.mirrored, up: 0.9, down: 0.9, top: 0.25, bottom: 0.25, yaw: -58, pitch: 20, cover: 0)
        case "v_up":
            let low = supine(neck: 6, arms: .joint(168, 8, elbow: 6, roll: 60, open: true), legs: together(5))
            let up = supine(lean: -36, bend: 40, neck: 4, arms: .joint(108, -8, elbow: 4, roll: -30, open: true), legs: together(116))
            return .rep(low, up, up: 0.9, down: 1.4, top: 0.4, yaw: -76)
        case "dead_bug":
            let arm = Arm.joint(90, elbow: 4, open: true), leg = Leg.joint(90, knee: 90)
            let a = supine(arms: arm, legs: leg)
            let b = supine(arms: .joint(172, elbow: 4, open: true), right: arm, legs: leg, rightLeg: .joint(9, knee: 6))
            return .alternating(a, b, up: 1.1, down: 1.1, top: 0.4, yaw: -68, pitch: 14)
        case "plank":
            return .hold(Pose(0.272, 0, lean: 82.5, neck: -8, arms: .to(0.17, 0.045, 0.82, elbow: .down), legs: .plant(0.07, -1.008, turn: 0, heel: 74, knee: .down)), yaw: -68)
        case "side_plank":
            let leg = Leg.joint(0, out: -3)
            let pose = Pose(tilt: 73, arms: .hang, right: .joint(90, 90, elbow: 4, open: true), legs: leg).pinned(.clavicle, y: 0.334, z: 0)
            let s = Skeleton(pose)[.clavicle].p
            return .hold(pose.with { $0.arms[0] = .to(s.x, 0.045, s.z + 0.34, elbow: .down, .thumb(.up)) }, yaw: -18)
        case "hollow_hold":
            return .hold(supine(lean: -88, bend: 20, neck: 8, arms: .joint(172, 6, elbow: 5, roll: 40, open: true), legs: together(13)), yaw: -74, pitch: 8)
        case "cable_crunch":
            let hands = Arm.to(0.11, 0.20, 0.09, elbow: V3(0.35, -1, 0.7), in: .chest)
            let up = kneel(90, lean: 4, bend: 4, neck: 6, arms: hands), low = kneel(94, lean: 26, bend: 82, neck: 16, arms: hands)
            let hub = Prop.End.on(.hands, V3(0, 0.19, 0.14))
            return .rep(up, low, top: 1, props: .cable(0, 2.05, 0.88, to: hub) + [.link(hub, .grip(.left), 0.012), .link(hub, .grip(.right), 0.012)], yaw: -68)
        case "cable_woodchop":
            func pose(_ y: Float, _ z: Float, hands: V3, turn: Float, twist: Float, lean: Float, bend: Float, left: Leg, right: Leg) -> Pose {
                Pose(y, z, lean: lean, turn: turn, bend: bend, twist: twist, arms: .to(hands.x, hands.y + 0.045, hands.z, elbow: V3(0.6, -1, 0), .thumb(.up), in: .chest),
                     right: .to(-hands.x, hands.y - 0.045, hands.z, elbow: V3(0.6, -1, 0), .thumb(.up), in: .chest), legs: left, rightLeg: right)
            }
            let high = pose(0.92, 0, hands: V3(0, 0.30, 0.50), turn: 28, twist: 40, lean: 0, bend: -4, left: .plant(0.24, 0, turn: 24), right: .plant(0.24, 0, turn: -20, heel: 24))
            let low = pose(0.76, -0.08, hands: V3(0, -0.375, 0.43), turn: -34, twist: -44, lean: 20, bend: 22, left: .plant(0.24, 0, turn: -26, heel: 30), right: .plant(0.24, 0, turn: 26))
            return .rep(high, low, up: 1.1, down: 1.6, props: .cable(1.25, 1.95, 0.1, to: .hands) + [.tube(0.014, 0.20, at: .zero, .metal, on: .hands)], yaw: -22)
        case "pallof_press":
            func pose(_ z: Float) -> Pose {
                Pose(0.925, 0, arms: .to(0.0, 1.27, z, elbow: V3(1, -0.7, -0.4), .thumb(.up)), right: .to(0.0, 1.19, z, elbow: V3(1, -0.7, -0.4), .thumb(.up)), legs: .plant(0.19, 0, turn: 10))
            }
            return .rep(pose(0.21), pose(0.57), top: 1.6, props: .cable(1.15, 1.23, 0.2, to: .hands) + [.tube(0.014, 0.20, at: .zero, .metal, on: .hands)], yaw: -48)
        case "crunch_machine":
            // 压杆绕腰侧的转轴走，横杆架在胸前
            let hands = Arm.to(0.20, 0.08, 0.19, elbow: V3(0.2, -1, 0.5), .thumb(.inward), in: .chest), legs = Leg.plant(0.13, 0.40, turn: 6)
            let up = Pose(0.575, 0, lean: -8, bend: 2, arms: hands, legs: legs), low = Pose(0.575, 0, lean: 2, bend: 70, neck: 12, arms: hands, legs: legs)
            let lever = [Float(-1), 1].flatMap { s -> [Prop] in
                [.link(.world(s * 0.32, 0.72, 0.02), .on(.bone(.chest), V3(s * 0.32, 0.325, 0.19)), 0.018, .frame), .tube(0.055, 0.04, at: V3(s * 0.32, 0.72, 0.02), .plate), .beam(V3(s * 0.32, 0, 0.02), V3(s * 0.32, 0.72, 0.02), 0.022)]
            }
            return .rep(up, low, top: 1, props: .seat(height: 0.46, backrest: 0.42) + lever + .box(0.34, 1.25, 0.22, z: -0.72)
                        + [.tube(0.015, 0.66, at: V3(0, 0.325, 0.19), .metal, on: .bone(.chest)), .tube(0.05, 0.42, at: V3(0, 0.27, 0.515), .pad), .beam(V3(0, 0.03, 0.1), V3(0, 0.27, 0.515))], yaw: -62)
        case "ab_wheel":
            func pose(_ thigh: Float, lean: Float, bend: Float, _ z: Float) -> Pose { kneel(thigh, lean: lean, bend: bend, neck: -14, arms: .to(0.13, 0.09, z, elbow: V3(1, 0, -0.4), .thumb(.inward))) }
            // 髋绕着膝盖走弧线，直线插值会把膝盖压进地里，所以加一个中间姿势
            let start = pose(96, lean: 58, bend: 28, 0.42), half = pose(60, lean: 74, bend: 14, 0.96), far = pose(27, lean: 80, bend: 4, 1.42)
            return Motion([.init(start, move: 0.9, hold: 0.3), .init(half, move: 0.9), .init(far, move: 0.8, hold: 0.4), .init(half, move: 0.8)],
                          props: [.tube(0.09, 0.05, at: .zero, .plate, on: .hands), .tube(0.013, 0.36, at: .zero, .metal, on: .hands)], yaw: -72, smooth: true, cover: 2)
        case "russian_twist":
            let a = Pose(0.115, 0, lean: -44, bend: 10, twist: 58, neck: 6, arms: .to(0.13, -0.16, 0.34, elbow: V3(1, -0.6, -0.2), in: .chest), right: .to(0.05, -0.16, 0.34, elbow: V3(1, -0.6, -0.2), in: .chest), legs: .plant(0.10, 0.52, turn: 4))
            return .rep(a, a.mirrored, up: 1, down: 1, props: [.ball(0.095, at: .zero, on: .hands)], yaw: -42, pitch: 12)
        case "db_side_bend":
            func pose(_ side: Float, _ x: Float) -> Pose {
                Pose(0.945, 0, x: x, side: side, arms: .joint(7 + side * 0.9, 90, elbow: 4), right: .to(0.195 - x, 1.04, 0.03, elbow: V3(1, 0.1, -0.5), .thumb(.back), open: true), legs: .plant(0.11, 0, turn: 10))
            }
            return .rep(pose(34, -0.03), pose(-4, 0), up: 1.2, down: 1.6, props: .dumbbell(.left, size: 0.06), yaw: -14, cover: 0)
        default: return nil
        }
    }

    // MARK: 仰卧

    private static let bent = Leg.plant(0.11, 0.42, turn: 6)
    /// 手掌贴地放在身体两侧
    private static let palms = Arm.floor(0.27, 0.03, elbow: V3(1, 0.3, 0))
    /// 双手抱胸，手搭在对侧肩上；两条前臂一前一后错开 z
    private static func crossed(_ z: Float) -> Arm { .to(-0.10, -0.03, z, elbow: V3(1, -0.75, 0.3), .roll(35), in: .chest, open: true) }
    /// 手轻放耳侧；低头时头会往前移，手跟着往前 z
    private static func ears(_ z: Float = 0, elbow: Float = 0.25) -> Arm { .to(0.15, 0.20, z, elbow: V3(1, 0.15, elbow), in: .chest, open: true) }
    private static func together(_ flex: Float) -> Leg { .joint(flex, out: -4, knee: 3, ankle: -25) }
    private static func supine(lean: Float = -90, bend: Float = 0, side: Float = 0, twist: Float = 0, neck: Float = 0, arms: Arm, right: Arm? = nil, legs: Leg, rightLeg: Leg? = nil) -> Pose {
        Pose(0.115, 0, lean: lean, bend: bend, side: side, twist: twist, neck: neck, arms: arms, right: right, legs: legs, rightLeg: rightLeg)
    }

    // MARK: 悬垂、跪姿

    private static func hanging(_ low: Leg, _ up: Leg, lean: Float, bend: Float, top: Float = 0.4) -> Motion {
        func pose(_ legs: Leg, lean: Float, bend: Float, z: Float) -> Pose {
            Pose(lean: lean, bend: bend, shrug: 0.02, arms: .to(0.26, 2.16, 0, elbow: V3(1, 0, 0.2), .thumb(.inward)), legs: legs).pinned(.clavicle, y: 1.54, z: z)
        }
        return .rep(pose(low, lean: 0, bend: 0, z: 0), pose(up, lean: lean, bend: bend, z: -0.05), up: 1.1, down: 1.6, top: top, props: .pullUpBar(y: 2.16), yaw: -62)
    }

    /// 双膝跪在 z = 0，thigh 为大腿和地面的夹角（90 竖直，越小髋越往前）
    private static func kneel(_ thigh: Float, lean: Float, bend: Float, neck: Float, arms: Arm) -> Pose {
        Pose(0.066 + 0.44 * sin(thigh.rad), 0.44 * cos(thigh.rad), lean: lean, bend: bend, neck: neck, arms: arms, legs: .ankle(0.10, 0.075, -0.428, pitch: -168, knee: V3(0, -0.4, 1)))
    }
}

private extension Pose {
    /// 平移整个人，让某根骨头落在指定的高度和前后位置
    func pinned(_ bone: Bone, y: Float, z: Float) -> Pose {
        let p = Skeleton(self)[bone].p
        return with { $0.hip += V3(0, y - p.y, z - p.z) }
    }
}
