import simd

extension MotionLibrary {
    static func triceps(_ key: String) -> Motion? {
        switch key {
        case "close_grip_bench": return press(low: V3(0.165, 0.715, -0.25), top: V3(0.165, 1.152, -0.44), props: .barbell(plate: 0.18, length: 1.6))
        case "smith_close_grip_bench": return press(low: V3(0.165, 0.715, -0.29), top: V3(0.165, 1.135, -0.29), props: .smith(z: -0.29))
        case "jm_press":
            // 介于卧推和臂屈伸之间：肘往脚的方向落，杠落到下巴和锁骨之间
            return press(low: V3(0.165, 0.90, -0.50), top: V3(0.165, 1.152, -0.46), props: .barbell(plate: 0.15, length: 1.5), yaw: -75)
        case "skull_crusher": return lying(raise: 106, elbow: 110, roll: -90, props: .barbell(plate: 0.13, length: 1.3))
        case "db_skull_crusher": return lying(raise: 94, elbow: 122, roll: 0, props: .dumbbells(size: 0.046))
        case "overhead_extension":
            let base = Pose(0.60, 0, lean: -2, legs: .plant(0.22, 0.36, turn: 18))
            func pose(_ elbow: Float, in inward: Float) -> Pose { base.with { $0.arms = both(aim(V3(-0.215, 1, 0.10), toward: V3(-inward, 0, -1), elbow: elbow)) } }
            // 哑铃竖着，双手托住上面那片
            let bell: [Prop] = [.tube(0.016, 0.2, at: V3(0, -0.05, 0), turn: .z(90), .metal, on: .hands), .tube(0.066, 0.075, at: V3(0, 0.055, 0), turn: .z(90), .plate, on: .hands), .tube(0.066, 0.075, at: V3(0, -0.14, 0), turn: .z(90), .plate, on: .hands)]
            return .rep(pose(134, in: 0.4), pose(8, in: 0), props: bell + .seat(height: 0.48), yaw: -75, cover: 0)
        case "db_kickback":
            let base = Pose(0.86, -0.25, lean: 76, neck: -18, arms: .floor(0.16, 0.42, y: 0.48, elbow: V3(0.6, 0, -1)), legs: .plant(0.12, 0.02), rightLeg: .plant(0.12, -0.42, turn: 20))
            func pose(_ elbow: Float) -> Pose { base.with { $0.arms[1] = .joint(-13, -8, elbow: elbow) } }
            return .rep(pose(88), pose(4), props: .dumbbell(.right) + .bench(z: 1.05, back: 0.72, seat: 0.28), yaw: -72)
        case "triceps_machine":
            // 大臂架在垫子上，肘对准转轴，把手绕着它往下压；配重箱放在远侧，不挡人
            let axis = V3(0.29, 0.93, 0.16), pad = V3(0, 0.905, 0.12)
            func pose(_ elbow: Float) -> Pose { Pose(0.60, -0.10, lean: -3, neck: 4, arms: .joint(59, 0, elbow: elbow), legs: .plant(0.22, 0.26, turn: 18)) }
            let shaft: [Prop] = Side.allCases.flatMap { side -> [Prop] in
                let p = axis * V3(side.sign, 1, 1)
                return .lever(p.x, p.y, p.z, to: .on(.grip(side), V3(0.05 * side.sign, 0, 0))) + .dHandle(side) + [.tube(0.055, 0.04, at: p, .frame)]
            }
            let stand: [Prop] = [.box(V3(0.50, 0.06, 0.24), at: pad, turn: .x(30), round: 0.025, .pad), .beam(pad - V3(0, 0.04, 0), V3(0, 0.03, 0.30), 0.03), .beam(V3(0, 0.03, -0.1), V3(0, 0.03, 0.5), 0.03), .beam(V3(-0.25, 0.03, 0.5), V3(0.25, 0.03, 0.5), 0.03),
                                 .beam(axis, V3(0.6, axis.y, axis.z), 0.018)]
            return .rep(pose(118), pose(6), props: shaft + stand + .seat(height: 0.48, z: -0.10, backrest: 0.55, lean: 3) + .box(0.20, 1.35, 0.52, x: 0.66, z: 0.16), yaw: -50)
        case "triceps_pushdown": return pushdown(top: .joint(14, 0, twist: -18, elbow: 100), end: .joint(16, 6, twist: 0, elbow: 5, roll: -25), props: rope(from: V3(0, 2.0, 0.62), knot: V3(0, 0.17, 0.02)), yaw: -68)
        case "bar_pushdown": return pushdown(top: .joint(14, 0, elbow: 100, roll: -90), end: .joint(14, 0, elbow: 5, roll: -90), props: .handle(0.5) + .cable(0, 2.0, 0.62, to: .hands))
        case "single_arm_pushdown":
            return pushdown(top: .joint(12, 0, elbow: 100, roll: -90), end: .joint(12, 0, elbow: 5, roll: -90), rest: .to(0.17, 1.0, 0.06, elbow: V3(1, 0, -0.5), .roll(-60)), props: .dHandle(.right) + .cable(0, 2.0, 0.62, to: .grip(.right)))
        case "overhead_cable_extension":
            let base = Pose(0.89, 0.02, lean: 20, neck: -6, legs: .plant(0.12, 0.26), rightLeg: .plant(0.12, -0.30, heel: 28))
            func pose(_ elbow: Float, in inward: Float) -> Pose { base.with { $0.arms = both(aim(V3(-0.16, 1, 0.25), toward: V3(-inward, 0, -1), elbow: elbow)) } }
            return .rep(pose(122, in: 0.25), pose(6, in: 0), props: rope(from: V3(0, 1.85, -1.0), knot: V3(0, 0.03, -0.17)), yaw: -75, cover: 0)
        case "bench_dip":
            func pose(_ y: Float, _ z: Float, _ lean: Float) -> Pose { Pose(y, z, lean: lean, neck: 4, arms: .floor(0.21, -0.02, y: 0.48, elbow: V3(0.1, 0.2, -1)), legs: .ankle(0.10, 0.095, 0.92, pitch: 25)) }
            return .rep(pose(0.33, 0.20, -4), pose(0.532, 0.18, -4), props: flatBench(z: -0.10), yaw: -75, cover: 0)
        case "triceps_dip":
            func pose(_ y: Float, _ z: Float, _ lean: Float) -> Pose { Pose(y, z, lean: lean, arms: .to(0.26, 1.24, 0.03, elbow: V3(0.1, 0, -1), .thumb(.forward)), legs: .joint(6, knee: 22, ankle: -15)) }
            return .rep(pose(1.11, -0.03, 10), pose(1.385, -0.01, 2), props: .dipBars(y: 1.24, x: 0.26, z: 0.03), yaw: -65, cover: 0)
        case "diamond_push_up":
            let foot = Leg(reach: .ankle(V3(0.06, 0.16, -0.93), pitch: -72, turn: 0, knee: V3(0, -1, 0)), toe: 62)
            func pose(_ y: Float, _ z: Float, _ lean: Float) -> Pose { Pose(y, z, lean: lean, neck: -14, arms: .floor(0.075, 0.33, elbow: V3(0.45, 0.2, -1), fingers: V3(-0.6, 0, 1)), legs: foot) }
            return .rep(pose(0.21, -0.07, 87), pose(0.44, -0.13, 73.5), yaw: -40, cover: 0)
        default: return nil
        }
    }
}

private func both(_ arm: Arm) -> [Arm] { [arm, arm] }

/// 平躺在凳上
private func supine(_ arms: Arm) -> Pose { Pose(0.56, 0.06, lean: -90, bend: -6, neck: 8, arms: arms, legs: .plant(0.20, 0.42, turn: 15)) }

/// 窄握推：肘贴着身体，朝脚的方向
private func press(low: V3, top: V3, props: [Prop], yaw: Float = -50) -> Motion {
    func arms(_ p: V3) -> Arm { .to(p.x, p.y, p.z, elbow: V3(0.35, -0.3, 1), .thumb(.inward)) }
    return .rep(supine(arms(low)), supine(arms(top)), props: props + .bench(z: 0.12), yaw: yaw, cover: 0)
}

/// 仰卧臂屈伸：大臂不动。raise 大于 90 时大臂往头顶方向倾
private func lying(raise: Float, elbow: Float, roll: Float, props: [Prop]) -> Motion {
    func pose(_ elbow: Float) -> Pose { supine(.joint(raise, 0, elbow: elbow, roll: roll)) }
    return .rep(pose(elbow), pose(5), props: props + .bench(z: 0.12), yaw: -75, cover: 0)
}

/// 站姿下压。rest 不为空时只有右手发力，左手叉腰
private func pushdown(top: Arm, end: Arm, rest: Arm? = nil, props: [Prop], yaw: Float = -100) -> Motion {
    func pose(_ arm: Arm) -> Pose { Pose(0.94, -0.02, lean: 9, arms: rest ?? arm, right: arm, legs: .plant(0.13)) }
    return .rep(pose(top), pose(end), props: props, yaw: yaw)
}

/// 大臂指向 upper、弯肘时手往 toward 摆（相对胸廓，写左手的）。手举过头时直接写关节角度很难想象，用这个换算
private func aim(_ upper: V3, toward: V3, elbow: Float, roll: Float = 0) -> Arm {
    let d = upper.unit(), raise = acos(-d.y), plane = atan2(d.x, d.z)
    let z = Quat(angle: raise, axis: simd_cross(V3.down, V3(sin(plane), 0, cos(plane)))).act(.forward), want = toward.perp(to: d)
    let twist = atan2(simd_dot(simd_cross(z, want), -d), simd_dot(z, want))
    return .joint(raise * 180 / .pi, plane * 180 / .pi, twist: twist * 180 / .pi, elbow: elbow, roll: roll)
}

/// 横放的平凳
private func flatBench(z: Float) -> [Prop] {
    [.box(V3(1.1, 0.07, 0.30), at: V3(0, 0.405, z), round: 0.025, .pad)] + [Float(-0.42), 0.42].flatMap { [.beam(V3($0, 0.03, z), V3($0, 0.38, z), 0.025), .beam(V3($0, 0.025, z - 0.2), V3($0, 0.025, z + 0.2), 0.025)] }
}

/// 绳索把手：滑轮到绳结一根，再分到两手，手下露出绳头
private func rope(from p: V3, knot: V3) -> [Prop] {
    let end = Prop.End.on(.hands, knot)
    return .cable(p.x, p.y, p.z, to: end) + [.link(end, .grip(.left), 0.012), .link(end, .grip(.right), 0.012), .ball(0.018, at: knot, .metal, on: .hands)]
        + Side.allCases.map { .ball(0.026, at: V3(0, 0, -0.055), .rope, on: .grip($0)) }
}
