import simd

/// 耸肩：站直，胳膊只当挂钩，用关节角度写，手会跟着肩一起上下
private func shrugs(_ arm: Arm, z: Float = 0, lean: Float = 3, props: [Prop], yaw: Float) -> Motion {
    let low = Pose(0.945, z, lean: lean, neck: 4, shrug: -0.02, arms: arm, legs: .plant(0.11, z, turn: 10))
    return .rep(low, low.with { $0.shrug = 0.075 }, up: 0.8, down: 1.2, top: 0.8, props: props, yaw: yaw)
        .closeUp([.head, .clavicle, .clavicleR, .hand, .handR], margin: 0.19)
}

extension MotionLibrary {
    static func traps(_ key: String) -> Motion? {
        /// 双手正握，杠在大腿前
        let front = Arm.joint(11, 25, elbow: 4, roll: -90)
        switch key {
        case "barbell_shrug":
            return shrugs(front, props: .barbell(plate: 0.20), yaw: -145)
        case "shrug":
            return shrugs(.joint(9, 90, elbow: 4), props: .dumbbells(size: 0.06), yaw: -145)
        case "smith_shrug":
            return shrugs(front, props: .smith(z: 0.12), yaw: -145)
        case "cable_shrug":
            return shrugs(.joint(13, 8, elbow: 4, roll: -90), props: .cable(0, 0.12, 0.42, to: .hands, column: 1.7) + .handle(0.6), yaw: -130)
        case "hammer_shrug":
            return shrugs(.joint(10, 90, elbow: 4), props: .dHandle(.left) + .dHandle(.right) + [Float(-1), 1].flatMap { s -> [Prop] in
                // 摇臂转轴在身前，配重片挂在手和转轴之间
                [.link(.world(s * 0.38, 0.78, 0.85), .on(.hands, V3(s * 0.38, 0, -0.04)), 0.02, .frame), .link(.on(.hands, V3(s * 0.38, 0, 0)), .grip(s > 0 ? .left : .right), 0.014, .metal), .plate(0.17, 0.05, at: V3(s * 0.43, 0, 0.36), on: .hands), .plate(0.12, 0.034, at: V3(s * 0.473, 0, 0.36), .frame, on: .hands),
                 .beam(V3(s * 0.38, 0, 0.85), V3(s * 0.38, 0.80, 0.85), 0.025), .beam(V3(s * 0.38, 0.03, -0.2), V3(s * 0.38, 0.03, 0.85), 0.025)]
            } + [.beam(V3(-0.38, 0.78, 0.85), V3(0.38, 0.78, 0.85), 0.025)], yaw: -140)
        case "y_raise":
            let base = Pose(0.86, -0.24, lean: 66, neck: -16, legs: .plant(0.13, 0, turn: 10))
            // 肩胛先往后下收，再把手抬成 Y 字
            return .rep(base.with { $0.reach = 0.015 }.with(arms: .joint(66, 5, elbow: 8)), base.with { $0.reach = -0.015; $0.shrug = -0.005 }.with(arms: .joint(150, 75, elbow: 6)), down: 1.7, top: 0.8, props: .dumbbells(size: 0.04), yaw: -128, pitch: 22)
        default: return nil
        }
    }
}
