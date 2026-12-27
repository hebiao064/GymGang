import simd

extension MotionLibrary {
    static func shoulders(_ key: String) -> Motion? {
        switch key {
        // MARK: 推举
        case "ohp":
            let rack = Pose(lean: -4, neck: -6, arms: bar(1.44, 0.14), legs: .plant(0.13))
            let pass = Pose(lean: -7, neck: -8, arms: bar(1.72, 0.14), legs: .plant(0.13))
            let top = Pose(lean: 2, shrug: 0.02, arms: bar(2.05, 0.01), legs: .plant(0.13))
            return press(rack, pass, top, props: .barbell())
        case "push_press":
            let rack = Pose(lean: -4, neck: -6, arms: bar(1.44, 0.14), legs: .plant(0.15))
            let dip = Pose(0.82, -0.04, lean: 0, neck: -6, arms: bar(1.31, 0.14), legs: .plant(0.15, turn: 18))
            let drive = Pose(0.99, lean: -6, neck: -8, arms: bar(1.72, 0.15), legs: .plant(0.15, heel: 22))
            let top = Pose(lean: 2, shrug: 0.02, arms: bar(2.05, 0.01), legs: .plant(0.15))
            let lower = Pose(lean: -7, neck: -8, arms: bar(1.72, 0.15), legs: .plant(0.15))
            return Motion([.init(rack, move: 0.45, hold: 0.4), .init(dip, move: 0.25), .init(drive, move: 0.3), .init(top, move: 0.6, hold: 0.4), .init(lower, move: 0.5), .init(dip, move: 0.45)],
                          props: .barbell(), smooth: true, cover: 2)
        case "seated_ohp":
            return press(seated(bar(1.17, 0.06), neck: -4), seated(bar(1.38, 0.07), neck: -6), seated(bar(1.67, -0.08), shrug: 0.02), props: .barbell() + chair)
        case "smith_shoulder_press":
            // 导轨竖直，杠全程在脸前同一条直线上
            return .rep(seated(bar(1.17, 0.06), neck: -4), seated(bar(1.65, 0.06), shrug: 0.02), props: .smith(z: 0.06) + chair)
        case "db_shoulder_press":
            let low = Arm.to(0.44, 1.26, -0.03, elbow: V3(1, -1, 0.3), .thumb(.inward)), top = Arm.to(0.21, 1.66, -0.10, elbow: V3(1, -0.3, 0.2), .thumb(.inward))
            return .rep(seated(low), seated(top), props: .dumbbells() + chair, yaw: -35)
        case "arnold_press":
            // 掌心从朝自己转到朝前，大拇指依次朝外、朝后、朝内
            let low = Arm.to(0.15, 1.22, 0.16, elbow: V3(0.3, -1, 0.3), .thumb(.out)), mid = Arm.to(0.38, 1.38, 0.0, elbow: V3(1, -0.8, 0.3), .thumb(.back))
            let top = Arm.to(0.21, 1.66, -0.10, elbow: V3(1, -0.3, 0.2), .thumb(.inward))
            return press(seated(low), seated(mid), seated(top), props: .dumbbells() + chair, yaw: -35, cover: 0)
        case "hammer_shoulder_press":
            let low = Arm.to(0.38, 1.18, 0.0, elbow: V3(1, -1, 0.1), .thumb(.inward)), top = Arm.to(0.27, 1.62, 0.0, elbow: V3(1, -0.3, 0.2), .thumb(.inward))
            return .rep(seated(low), seated(top), props: chair + sides { s in
                [.tube(0.016, 0.34, at: V3(s * 0.40, 0, 0), .metal, on: .hands), .link(.world(s * 0.55, 1.10, -0.55), .on(.hands, V3(s * 0.55, 0, 0)), 0.026, .frame),
                 .tube(0.16, 0.05, at: V3(s * 0.61, 0, 0), .plate, on: .hands), .tube(0.115, 0.03, at: V3(s * 0.65, 0, 0), .frame, on: .hands),
                 .beam(V3(s * 0.55, 0, -0.55), V3(s * 0.55, 1.14, -0.55), 0.035), .beam(V3(s * 0.55, 0.03, -0.55), V3(s * 0.2, 0.03, 0), 0.025)]
            } + [.beam(V3(-0.55, 0.9, -0.55), V3(0.55, 0.9, -0.55), 0.03)], yaw: -35)
        case "shoulder_press_machine":
            // 对握把手，和挂片款、史密斯区分开
            let low = Arm.to(0.31, 1.16, 0.02, elbow: V3(0.5, -1, 0.2), .thumb(.back)), top = Arm.to(0.31, 1.63, 0.0, elbow: V3(1, -0.2, 0.3), .thumb(.back))
            return .rep(seated(low), seated(top), props: chair + stack(z: -0.62, height: 1.7) + sides { s in
                [.tube(0.016, 0.20, at: V3(s * 0.31, 0, 0), turn: .y(90), .metal, on: .hands), .link(.on(.hands, V3(s * 0.31, 0, -0.10)), .on(.hands, V3(s * 0.42, 0.02, -0.12)), 0.02, .frame),
                 .link(.world(s * 0.42, 1.25, -0.62), .on(.hands, V3(s * 0.42, 0.02, -0.12)), 0.024, .frame)]
            } + [.beam(V3(-0.42, 1.25, -0.62), V3(0.42, 1.25, -0.62), 0.03)], yaw: -40)

        // MARK: 提拉和平举
        case "upright_row":
            let down = Pose(lean: 4, arms: .to(0.21, 0.81, 0.15, elbow: V3(1, 0, -0.3), .thumb(.inward)))
            let up = Pose(lean: 2, shrug: 0.02, arms: .to(0.21, 1.22, 0.17, elbow: V3(1, 0.7, 0), .thumb(.inward)))
            return .rep(down, up, props: .barbell(plate: 0.15, length: 1.4), yaw: -30)
        case "lateral_raise":
            return .rep(Pose(lean: 6, arms: side(10)), Pose(lean: 6, arms: side(86)), props: .dumbbells(), yaw: -25)
        case "seated_lateral_raise":
            func pose(_ raise: Float) -> Pose { Pose(0.57, 0, lean: 5, arms: side(raise), legs: .plant(0.13, 0.40)) }
            return .rep(pose(12), pose(86), props: .dumbbells() + .bench(z: 0.0, height: 0.45, back: 0.95, seat: 0.12), yaw: -35)
        case "front_raise":
            let down = Pose(arms: front(8)), up = Pose(arms: front(8), right: front(88))
            return .alternating(down, up, props: .dumbbells(), yaw: -60)
        case "cable_front_raise":
            // 背对滑轮，绳索从两腿之间穿过
            let legs = Leg.plant(0.20, 0, turn: 15)
            let down = Pose(0.93, 0, lean: 4, arms: .to(0.17, 0.80, 0.18, elbow: V3(1, 0.2, -0.3), .thumb(.inward)), legs: legs)
            let up = Pose(0.93, 0, lean: 2, arms: .to(0.17, 1.42, 0.62, elbow: V3(1, -0.4, 0), .thumb(.inward)), legs: legs)
            return .rep(down, up, props: .cable(0, 0.10, -0.55, to: .hands, column: 1.9) + .handle(0.5), yaw: -60)
        case "cable_lateral_raise":
            let hold = Arm.to(0.64, 1.15, 0.0, elbow: V3(0.2, -1, -0.4), .thumb(.up))
            func pose(_ arm: Arm) -> Pose { Pose(arms: arm, right: hold, legs: .plant(0.13)) }
            return .rep(pose(.joint(16, -25, elbow: 18)), pose(.joint(86, 78, elbow: 14)), props: .cable(-0.72, 0.12, 0.14, to: .grip(.left)) + .dHandle(.left)
                        + [.tube(0.015, 0.34, at: V3(-0.64, 1.15, 0), turn: .z(90), .metal), .beam(V3(-0.64, 1.31, 0), V3(-0.78, 1.31, 0.10), 0.012, .metal), .beam(V3(-0.64, 0.99, 0), V3(-0.78, 0.99, 0.10), 0.012, .metal)], yaw: 25)
        case "lateral_raise_machine":
            // 垫子压在手肘外侧，转轴对准肩关节
            func pose(_ raise: Float) -> Pose { seated(.joint(raise, 85, elbow: 88)) }
            return .rep(pose(12), pose(86), props: chair + stack(z: -0.62, height: 1.6) + sides { s in
                let bone = Prop.Anchor.bone(s > 0 ? .upperArm : .upperArmR), pivot = V3(s * 0.21, 1.07, -0.32)
                return [.box(V3(0.05, 0.20, 0.13), at: V3(s * 0.085, -0.22, 0), round: 0.02, .pad, on: bone), .link(.world(pivot.x, pivot.y, pivot.z), .on(bone, V3(s * 0.12, -0.24, -0.20)), 0.02, .frame),
                        .link(.on(bone, V3(s * 0.12, -0.24, -0.20)), .on(bone, V3(s * 0.12, -0.24, 0)), 0.02, .frame), .beam(pivot, V3(pivot.x, pivot.y, -0.62), 0.03)]
            }, yaw: -25)

        // MARK: 后束
        case "rear_delt_fly":
            func pose(_ plane: Float, _ raise: Float) -> Pose { Pose(0.86, -0.20, lean: 78, neck: -12, arms: fly(raise, plane, elbow: 18), legs: .plant(0.14, 0, turn: 8)) }
            return .rep(pose(8, 74), pose(88, 88), props: .dumbbells(), yaw: -35, pitch: 14)
        case "cable_rear_delt_fly":
            // 左手拉右边的绳，两手一上一下交叉
            let legs = Leg.plant(0.14, 0.04)
            let start = Pose(arms: fly(94, -22, elbow: 14), right: fly(82, -22, elbow: 14), legs: legs), open = Pose(arms: fly(88, 82, elbow: 14), legs: legs)
            return .rep(start, open, props: .cable(-0.75, 1.46, 0.60, to: .grip(.left)) + .cable(0.75, 1.46, 0.60, to: .grip(.right)) + .dHandle(.left) + .dHandle(.right), yaw: -150, pitch: 16)
        case "reverse_pec_deck":
            let legs = Leg.plant(0.24, 0.30, turn: 25)
            func pose(_ plane: Float) -> Pose { Pose(0.58, 0, lean: 2, arms: fly(86, plane, elbow: 12), legs: legs) }
            return .rep(pose(2), pose(86), props: .seat(height: 0.46, z: 0) + stack(z: 0.86, height: 1.7) + [.box(V3(0.26, 0.42, 0.07), at: V3(0, 0.98, 0.175), turn: .x(2), round: 0.025, .pad), .beam(V3(0, 0.9, 0.19), V3(0, 0.9, 0.80), 0.03)] + sides { s in
                let grip = Prop.Anchor.grip(s > 0 ? .left : .right)
                return [.tube(0.016, 0.20, at: V3(0, 0, 0.04), turn: .y(90), .metal, on: grip), .link(.world(s * 0.17, 1.40, 0.12), .on(grip, V3(0, 0, 0.14)), 0.02, .frame), .beam(V3(s * 0.17, 1.40, 0.12), V3(s * 0.19, 1.40, 0.86), 0.025)]
            }, yaw: -145, pitch: 16)
        case "face_pull":
            let start = Pose(lean: -3, arms: .to(0.09, 1.56, 0.58, elbow: V3(1, -0.3, 0), .thumb(V3(-0.5, 1, -0.3))))
            let end = Pose(lean: -5, arms: .to(0.36, 1.72, 0.07, elbow: V3(1, 0, -0.5), .thumb(V3(0, 0.3, -1))))
            let knot = Prop.End.on(.hands, V3(0, 0, 0.24))
            return .rep(start, end, props: .cable(0, 1.62, 1.05, to: knot) + [.link(knot, .grip(.left), 0.014), .link(knot, .grip(.right), 0.014)], yaw: -140)
        case "band_pull_apart":
            func pose(_ plane: Float) -> Pose { Pose(lean: -2, arms: .joint(86, plane, elbow: 5)) }
            return .rep(pose(2), pose(74), props: .band(.grip(.left), .grip(.right)), yaw: -125, pitch: 20)

        // MARK: 自重
        case "handstand_push_up":
            // 背对墙倒立：头朝下时人面朝 -Z，墙在 +Z
            let legs = Leg.joint(-3, knee: 2, ankle: -55)
            func pose(_ y: Float, _ z: Float, lean: Float) -> Pose { Pose(y, z, lean: lean, neck: -10, arms: .floor(0.27, -0.06, elbow: V3(0.8, 0, -1), fingers: V3(-0.1, 0, 1)), legs: legs) }
            return .rep(pose(0.89, 0.04, lean: 180), pose(1.07, 0.0, lean: 178), props: [.box(V3(1.5, 2.2, 0.08), at: V3(0, 1.1, 0.225), .floor)], yaw: -145, cover: 0)
        case "pike_push_up":
            func pose(_ y: Float, _ z: Float, lean: Float, heel: Float) -> Pose { Pose(y, z, lean: lean, neck: -6, arms: .floor(0.27, 0.56, elbow: V3(0.9, 0.2, -0.6)), legs: .plant(0.10, -0.38, turn: 3, heel: heel)) }
            return .rep(pose(0.70, 0.36, lean: 136, heel: 50), pose(0.93, 0.02, lean: 149, heel: 35), yaw: -62, cover: 1)
        default: return nil
        }
    }
}

// MARK: - 共用

/// 正握杠铃推举
private func bar(_ y: Float, _ z: Float) -> Arm { .to(0.27, y, z, elbow: V3(0.6, -1, 0.35), .thumb(.inward)) }
/// 侧平举：大臂略靠前，肘微屈，掌心朝下
private func side(_ raise: Float) -> Arm { .joint(raise, 82, elbow: 14) }
/// 前平举，掌心朝下
private func front(_ raise: Float) -> Arm { .joint(raise, 4, elbow: 10, roll: -80) }
/// 水平外展：肘弯始终朝着合拢的方向，大拇指朝头
private func fly(_ raise: Float, _ plane: Float, elbow: Float) -> Arm { .joint(raise, plane, twist: plane - 90, elbow: elbow, roll: 90) }

/// 靠背椅上的坐姿，肩关节在 (1.06, -0.12)
private func seated(_ arms: Arm, neck: Float = 4, shrug: Float = 0) -> Pose { Pose(0.58, -0.05, lean: -8, neck: neck, shrug: shrug, arms: arms, legs: .plant(0.18, 0.38, turn: 15)) }
private var chair: [Prop] { .seat(height: 0.46, z: 0.03, depth: 0.40, backrest: 0.62) }

/// 杠要让开脸，走直线会穿过下巴，所以中间加一个姿势
private func press(_ a: Pose, _ via: Pose, _ b: Pose, props: [Prop], yaw: Float = -38, cover: Int = 2) -> Motion {
    Motion([.init(a, move: 0.5, hold: 0.3), .init(via, move: 0.5), .init(b, move: 0.7, hold: 0.3), .init(via, move: 0.7)], props: props, yaw: yaw, smooth: true, cover: cover)
}
private func sides(_ make: (Float) -> [Prop]) -> [Prop] { make(1) + make(-1) }
/// 配重箱，中心在 z
private func stack(z: Float, height: Float) -> [Prop] {
    [.box(V3(0.30, 0.50, 0.14), at: V3(0, 0.30, z), .plate), .box(V3(0.44, 0.05, 0.22), at: V3(0, 0.025, z)), .box(V3(0.44, 0.05, 0.14), at: V3(0, height, z))]
        + sides { [.beam(V3($0 * 0.19, 0, z), V3($0 * 0.19, height, z), 0.022)] }
}
