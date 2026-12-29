import simd

extension MotionLibrary {
    static func triceps(_ key: String) -> Motion? {
        switch key {
        case "close_grip_bench": return press(touch: 0.07, props: .barbell(plate: 0.18, length: 1.6))
        case "smith_close_grip_bench": return press(touch: 0.07, smith: true, props: [])
        case "jm_press":
            // 介于卧推和臂屈伸之间：肘往脚的方向落，杠落到下巴和锁骨之间
            let base = supine, s = base.shoulder
            return .rep(base.with(arms: narrow(V3(0, 0.90, -0.50))), base.with(arms: narrow(V3(0, s.y + 0.6, s.z - 0.03)).straight(7)), props: .barbell(plate: 0.15, length: 1.5) + .bench(z: 0.12), yaw: -75, cover: 0)
        case "skull_crusher": return lying(raise: 106, elbow: 110, roll: -90, props: .barbell(plate: 0.13, length: 1.3))
        case "db_skull_crusher": return lying(raise: 96, elbow: 120, roll: 0, props: .dumbbells(size: 0.046))
        case "overhead_extension": return overheadExtension
        case "db_kickback":
            // 左手左前方撑凳，右臂大臂贴着身体不动，只伸前臂；哑铃从大腿外侧经过
            let base = Pose(0.86, -0.25, lean: 76, bend: -3, neck: -18, arms: .floor(0.16, 0.375, y: 0.44, elbow: V3(0.6, 0, -1)), legs: .plant(0.12, 0.02), rightLeg: .plant(0.12, -0.42, turn: 20))
            func pose(_ elbow: Float) -> Pose { base.with { $0.arms[1] = .joint(-15, -32, twist: 26, elbow: elbow) } }
            return .rep(pose(88), pose(6), top: 0.5, props: .dumbbell(.right) + .bench(z: 1.05, back: 0.72, seat: 0.28), yaw: -72)
        case "triceps_machine": return dipMachine
        case "triceps_pushdown":
            // 大臂夹住身体不动，前臂往下压；到底时两手往外分开，绳头朝后
            return pushdown(props: .rope(0, 2.0, 0.62, knot: V3(0, 0.17, 0.02)), yaw: -68) { u in .joint(14, lerp(0, 8, u), twist: lerp(-18, 2, u), elbow: lerp(100, 6, u), roll: lerp(0, -28, ramp(u, 0.5, 1))) }
        case "bar_pushdown": return pushdown(props: .handle(0.5) + .cable(0, 2.0, 0.62, to: .hands), yaw: -100) { .joint(14, 0, elbow: lerp(100, 6, $0), roll: -90) }
        case "single_arm_pushdown":
            return pushdown(rest: .to(0.17, 1.0, 0.06, elbow: V3(1, 0, -0.5), .roll(-60)), props: .dHandle(.right) + .cable(0, 2.0, 0.62, to: .grip(.right)), yaw: -100) { .joint(12, 0, elbow: lerp(100, 6, $0), roll: -90) }
        case "overhead_cable_extension":
            let base = Pose(0.89, 0.02, lean: 20, bend: -3, neck: -6, legs: .plant(0.12, 0.26), rightLeg: .plant(0.12, -0.30, heel: 28))
            return .sweep(back: 1.8, props: .rope(0, 1.85, -1.0, knot: V3(0, 0.03, -0.17), tail: 1), yaw: -75, cover: 0) { u in
                base.with(arms: aim(V3(-0.16, 1, 0.25), toward: V3(lerp(-0.25, 0, u), 0, -1), elbow: lerp(122, 7, u)))
            }
        case "bench_dip":
            // 手撑在身后凳沿，脚跟踩在前面
            func pose(_ y: Float, _ z: Float) -> Pose { Pose(y, z, lean: -4, neck: 4, arms: .floor(0.21, -0.02, y: 0.44, elbow: V3(0.1, 0.2, -1)), legs: .ankle(0.10, 0.095, 0.905, pitch: 25)) }
            let up = Pose.fit(8, 0.36...0.56) { pose($0, 0.155) }
            return .sweep(props: .crossBench(z: -0.10, width: 1.1), yaw: -75, cover: 0) { pose(lerp(0.32, up.hip.y, $0), lerp(0.185, 0.155, $0)).with(shrug: lerp(0.02, -0.01, $0)) }
        case "triceps_dip":
            // 身体基本竖直，肘往正后方弯
            func pose(_ y: Float, _ u: Float) -> Pose {
                Pose(1, 0, lean: lerp(12, 3, u), arms: .to(0.26, 1.24, 0.03, elbow: V3(0.1, lerp(0.2, 0, u), -1), .thumb(.forward)), legs: .joint(6, knee: 22, ankle: -15)).with(shrug: lerp(0.02, -0.015, u)).pinned(.clavicle, y: y, z: lerp(0.11, 0.04, u * u * (2 - u)))
            }
            let high = Pose.fit(8, 1.60...1.90) { pose($0, 1) }.shoulder.y
            return .sweep(props: .dipBars(y: 1.24, x: 0.26, z: 0.03), yaw: -65, cover: 0) { pose(lerp(1.57, high, $0), $0) }
        case "diamond_push_up":
            // 两手食指、拇指相碰，围出一个菱形
            return pushUp(x: 0.105, wide: 0.6, fingers: V3(-0.30, 0, 1), yaw: -40)
        default: return nil
        }
    }

    // MARK: 仰卧

    /// 平躺在凳上，两脚踩在凳脚外侧
    private static let supine = Pose(0.56, 0.06, lean: -90, bend: -6, neck: 8, legs: .plant(0.27, 0.42, turn: 18, knee: V3(0.35, 0.4, 1)))
    /// 窄握：肘贴着身体，朝脚的方向
    private static func narrow(_ p: V3, elbow: V3 = V3(0.35, -0.3, 1)) -> Arm { .to(0.165, p.y, p.z, elbow: elbow, .thumb(.inward)) }

    /// 窄距卧推：杠落到胸口下沿碰一下，前臂竖直
    private static func press(touch: Float, smith: Bool = false, props: [Prop]) -> Motion {
        let base = supine, chest = Skeleton(base)[.chest], low = chest.point(V3(0, touch, 0.127)), s = chest.point(V3(0, Body.shoulder.y, 0))
        let bottom = base.with { $0.reach = -0.012 }.with(arms: narrow(low, elbow: V3(0.25, -1, 0.35)))
        let top = smith ? .fit(8, low.y + 0.1...low.y + 0.7) { base.with(arms: narrow(V3(0, $0, low.z))) } : base.with(arms: narrow(V3(0, s.y + 0.6, s.z)).straight(7))
        return .rep(bottom, top, down: 1.8, props: props + (smith ? .smith(z: low.z, framed: false) : []) + .bench(z: 0.12), cover: 0)
    }

    /// 仰卧臂屈伸：大臂不动。raise 大于 90 时大臂往头顶方向倾
    private static func lying(raise: Float, elbow: Float, roll: Float, props: [Prop]) -> Motion {
        func pose(_ elbow: Float) -> Pose { supine.with(arms: .joint(raise, 0, elbow: elbow, roll: roll)) }
        return .rep(pose(elbow), pose(6), down: 1.8, props: props + .bench(z: 0.12), yaw: -75, cover: 0)
    }

    // MARK: 过头、器械、下压

    /// 双手掌心朝上托住哑铃的上面一片，大臂贴着耳朵不动，哑铃始终竖直垂下
    private static var overheadExtension: Motion {
        let base = Pose(0.60, 0, lean: -2, neck: 2, legs: .plant(0.22, 0.36, turn: 18))
        func pose(_ u: Float) -> Pose {
            let s = Skeleton(base.with(arms: aim(V3(-0.17, 1, 0.12), toward: V3(-0.25, 0, -1), elbow: lerp(128, 10, u)))), wrist = s[.hand].p, elbow = s[.forearm].p - s[.upperArm].p
            return base.with { $0.shrug = 0.015 }.with(arms: Arm(reach: .to(V3(0.075, wrist.y, wrist.z), elbow: elbow - simd_dot(elbow, V3.up) * V3.up + V3(0.6, 0, 0.6), .world), grip: .flat(fingers: V3(-0.34, 0, -0.94), back: .down), open: true))
        }
        return .sweep(back: 1.8, props: .uprightDumbbell(top: V3(0, 0.056, 0), bottom: V3(0, -0.144, 0), size: 0.066, on: .hands) + .seat(height: 0.48), yaw: -75, cover: 0, pose)
    }

    /// 大臂架在垫子上，肘对准转轴，把手绕着它往下压；配重箱放在远侧，不挡人
    private static var dipMachine: Motion {
        func pose(_ elbow: Float) -> Pose { Pose(0.60, -0.10, lean: -3, neck: 4, arms: .joint(61, 0, elbow: elbow), legs: .plant(0.22, 0.26, turn: 18)) }
        let e = Skeleton(pose(60))[.forearm].p, r = Body.forearm + Body.grip, tilt = Quat.x(29), pad = lerp(Skeleton(pose(60))[.upperArm].p, e, 0.80) + tilt.act(V3(0, -0.092, 0))
        let arms = Side.allCases.flatMap { side -> [Prop] in
            let c = V3((e.x + 0.075) * side.sign, e.y, e.z), a = Prop.Anchor.swing(c, to: .on(.grip(side), V3(0.075 * side.sign, 0, 0)))
            return .arm(c, to: .on(.grip(side), V3(0.075 * side.sign, 0, 0)), length: r, radius: 0.018) + .dHandle(side) + [.tube(0.014, 0.075, at: V3(-0.0375 * side.sign, r, 0), .metal, on: a)]
        }
        let c = V3(0, pad.y, pad.z)
        return .rep(pose(118), pose(7), props: arms + [.box(V3(0.44, 0.06, 0.24), at: c, turn: tilt, round: 0.025, .pad), .beam(c - V3(0, 0.04, 0), V3(0, 0.03, 0.30), 0.03), .beam(V3(0, 0.03, -0.1), V3(0, 0.03, 0.5), 0.03), .beam(V3(-0.25, 0.03, 0.5), V3(0.25, 0.03, 0.5), 0.03),
                                                       .beam(V3(e.x + 0.075, e.y, e.z), V3(0.62, e.y, e.z), 0.018), .beam(V3(-e.x - 0.075, e.y, e.z), V3(-0.38, e.y, e.z), 0.018), .beam(V3(-0.38, e.y, e.z), V3(-0.38, 0.03, 0.5), 0.022), .beam(V3(-0.38, 0.03, 0.5), V3(-0.25, 0.03, 0.5), 0.03)]
                    + .seat(height: 0.48, z: -0.10, backrest: 0.55, lean: 3) + .stack(at: V3(0.70, 0, e.z), height: 1.4, across: .forward, from: .world(0.29, e.y + 0.5, e.z), to: .grip(.left), ratio: 0.5), yaw: -50)
    }

    /// 站姿下压：大臂不动，身体略前倾。rest 不为空时只有右手发力，左手叉腰
    private static func pushdown(rest: Arm? = nil, props: [Prop], yaw: Float, _ arm: @escaping (Float) -> Arm) -> Motion {
        .sweep(back: 1.6, end: 0.45, props: props, yaw: yaw) { u in Pose(0.94, -0.02, lean: lerp(8, 10, u), neck: -2, shrug: lerp(0.004, -0.012, ramp(u, 0, 0.6)), arms: rest ?? arm(u), right: arm(u), legs: .plant(0.13)) }
    }

    /// 大臂指向 upper、弯肘时手往 toward 摆（相对胸廓，写左手的）。手举过头时直接写关节角度很难想象，用这个换算
    private static func aim(_ upper: V3, toward: V3, elbow: Float, roll: Float = 0) -> Arm {
        let d = upper.unit(), raise = acos(-d.y), plane = atan2(d.x, d.z)
        let z = Quat(angle: raise, axis: simd_cross(V3.down, V3(sin(plane), 0, cos(plane)))).act(.forward), want = toward.perp(to: d)
        let twist = atan2(simd_dot(simd_cross(z, want), -d), simd_dot(z, want))
        return .joint(raise * 180 / .pi, plane * 180 / .pi, twist: twist * 180 / .pi, elbow: elbow, roll: roll)
    }
}
