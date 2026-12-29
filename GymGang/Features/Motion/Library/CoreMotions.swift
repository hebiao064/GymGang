import simd

extension MotionLibrary {
    static func core(_ key: String) -> Motion? {
        switch key {
        // MARK: 仰卧
        case "crunch":
            // 骨盆和下背不动，肩胛骨一节一节卷离地面
            return .sweep(back: 1.6, end: 0.5, yaw: -66, pitch: 14) { u in supine(bend: 40 * u, neck: lerp(4, 24, ramp(u, 0, 0.7)), arms: ears(0.05 * u), legs: bent) }
        case "sit_up":
            // 先卷腹，再把骨盆带起来
            return .sweep(out: 1.4, back: 1.8, start: 0.3, end: 0.35, n: 7, yaw: -66, pitch: 12) { u in
                supine(lean: track(u, [-90, -76, -14], at: [0, 0.42, 1]), bend: track(u, [0, 44, 26], at: [0, 0.45, 1]), neck: track(u, [4, 24, 10], at: [0, 0.4, 1]), arms: crossed(0.125), right: crossed(0.165), legs: bent)
            }
        case "reverse_crunch":
            // 肩背贴地不动，骨盆向上卷
            return .sweep(back: 1.7, end: 0.6, n: 6, yaw: -72, pitch: 12) { u in
                Pose(lean: lerp(-90, -138, u), bend: 48 * u, arms: palms, legs: .joint(lerp(90, 112, u), knee: lerp(90, 105, u), ankle: -15)).pinned(.clavicle, y: 0.115, z: -0.485)
            }
        case "lying_leg_raise":
            return .sweep(out: 1.3, back: 2.0, yaw: -72, pitch: 12) { u in supine(bend: 3 * u, arms: palms, legs: together(lerp(5, 88, u))) }
        case "bicycle_crunch":
            // 左肘找右膝
            let a = supine(bend: 48, side: -12, twist: -50, neck: 18, arms: ears(0.03, elbow: 0.8), legs: .joint(16, knee: 6, ankle: -20), rightLeg: .joint(108, knee: 118, ankle: -10))
            return .rep(a, a.mirrored, up: 0.9, down: 0.9, top: 0.25, bottom: 0.25, yaw: -58, pitch: 20, cover: 0)
        case "v_up":
            // 手脚同时抬起，在脚踝上方碰头
            return .sweep(out: 1.0, back: 1.7, n: 6, yaw: -76) { u in
                supine(lean: lerp(-90, -36, u), bend: track(u, [0, 34, 40], at: [0, 0.45, 1]), neck: lerp(6, 4, u), arms: .joint(lerp(168, 108, u), lerp(8, -8, u), elbow: 5, roll: lerp(60, -30, u), open: true), legs: together(lerp(5, 116, u))).with { $0.hip.y += 0.016 * ramp(u, 0, 0.5) }
            }
        case "dead_bug":
            let arm = Arm.joint(90, elbow: 4, open: true), leg = Leg.joint(90, knee: 90), a = supine(arms: arm, legs: leg)
            // 伸出去的手脚慢慢放低，不碰地
            return .alternating(a, supine(arms: .joint(172, elbow: 4, open: true), right: arm, legs: leg, rightLeg: .joint(9, knee: 6)), up: 1.2, down: 1.2, top: 0.4, yaw: -68, pitch: 14)
        case "hollow_hold":
            return .hold(supine(lean: -88, bend: 20, neck: 8, arms: .joint(172, 6, elbow: 5, roll: 40, open: true), legs: together(13)), yaw: -74, pitch: 8)

        // MARK: 悬垂
        case "hanging_leg_raise":
            return hanging(.joint(4, out: -2, knee: 4, ankle: -25), .joint(92, out: -2, knee: 4, ankle: -25), bend: 34)
        case "hanging_knee_raise":
            return hanging(.joint(4, out: -2, knee: 12, ankle: -25), .joint(104, out: -2, knee: 118, ankle: -10), bend: 44, top: 0.8)

        // MARK: 支撑
        case "plank":
            return .hold(Pose(0.272, 0, lean: 82.5, neck: -8, arms: .to(0.17, 0.045, 0.82, elbow: .down), legs: .plant(0.07, -1.008, turn: 0, heel: 74, knee: .down)), yaw: -68)
        case "side_plank":
            let leg = Leg.joint(0, out: -3)
            let pose = Pose(tilt: 73, arms: .hang, right: .joint(90, 90, elbow: 4, open: true), legs: leg).pinned(.clavicle, y: 0.334, z: 0)
            let s = Skeleton(pose)[.clavicle].p
            return .hold(pose.with { $0.arms[0] = .to(s.x, 0.045, s.z + 0.34, elbow: .down, .thumb(.up)) }, yaw: -18)
        case "ab_wheel": return abWheel

        // MARK: 绳索和器械
        case "cable_crunch":
            // 髋不动，双手把绳头按在头两侧，脊柱一节节往下卷
            func pose(_ u: Float) -> Pose {
                kneel(lerp(90, 94, u), lean: lerp(4, 26, u), bend: lerp(4, 80, u), neck: lerp(6, 14, u), arms: .to(0.105, 0.20, 0.10, elbow: V3(0.35, -1, 0.7), .thumb(Quat.x(lerp(4, 26, u) + lerp(4, 80, u)).act(V3(0, -0.4, -1))), in: .chest))
            }
            return .sweep(back: 1.8, end: 0.8, n: 6, props: .rope(0, 2.05, 0.88, knot: V3(0, 0.13, 0.13), tail: 1), yaw: -68, pose)
        case "cable_woodchop": return woodchop
        case "pallof_press":
            // 两手一上一下握住同一根把手，往正前方推直，身体不跟着绳子转
            let base = Pose(0.925, 0, legs: .plant(0.19, 0, turn: 10))
            func arm(_ y: Float, _ z: Float) -> Arm { .to(0, y, z, elbow: V3(1, -0.7, -0.4), .thumb(.up)) }
            return .sweep(back: 1.6, end: 2.0, props: .cable(1.15, 1.28, 0.2, to: .hands) + [.tube(0.014, 0.22, at: .zero, .metal, on: .hands)], yaw: -48) { u in
                base.with { $0.reach = 0.012 * u }.with(arms: arm(lerp(1.32, 1.335, u), lerp(0.21, 0.592, u)), right: arm(lerp(1.22, 1.235, u), lerp(0.21, 0.585, u)))
            }
        case "crunch_machine": return crunchMachine

        // MARK: 负重
        case "russian_twist":
            let a = Pose(0.115, 0, lean: -44, bend: 10, twist: 58, neck: 6, arms: .to(0.13, -0.16, 0.34, elbow: V3(1, -0.6, -0.2), in: .chest), right: .to(0.05, -0.16, 0.34, elbow: V3(1, -0.6, -0.2), in: .chest), legs: .plant(0.10, 0.52, turn: 4))
            return .rep(a, a.mirrored, up: 1, down: 1, props: [.ball(0.095, at: .zero, on: .hands)], yaw: -42, pitch: 12)
        case "db_side_bend":
            func pose(_ side: Float, _ x: Float) -> Pose {
                Pose(0.945, 0, x: x, side: side, arms: .joint(7 + side * 0.9, 90, elbow: 4), right: .to(0.195 - x, 1.04, 0.03, elbow: V3(1, 0.1, -0.5), .thumb(.back), open: true), legs: .plant(0.11, 0, turn: 10))
            }
            return .rep(pose(34, -0.03), pose(-4, 0), up: 1.2, down: 1.7, props: .dumbbell(.left, size: 0.06), yaw: -14, cover: 0)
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

    /// 胳膊几乎伸直吊着，先抬腿，再卷起骨盆
    private static func hanging(_ low: Leg, _ up: Leg, bend: Float, top: Float = 0.4) -> Motion {
        guard case let .joint(a, out, _, ka, fa) = low.reach, case let .joint(b, _, _, kb, fb) = up.reach else { return .rep(Pose(arms: .hang), Pose(arms: .hang)) }
        let bar: Float = 2.215
        return .sweep(out: 1.15, back: 1.8, end: top, n: 6, props: .pullUpBar(y: bar), yaw: -62) { u in
            let curl = ramp(u, 0.25, 1), p = Pose(1.1, 0, lean: -34 * curl, bend: bend * curl, shrug: 0.02, legs: .joint(lerp(a, b, u), out: out, knee: lerp(ka, kb, u), ankle: lerp(fa, fb, u)))
            return p.with { $0.hip.z -= 0.05 * u + p.shoulder.z }.holding(0.26, bar, 0, below: true, elbow: V3(1, 0, 0.2), bend: 7)
        }
    }

    /// 双膝跪在 z = 0，thigh 为大腿和地面的夹角（90 竖直，越小髋越往前）
    private static func kneel(_ thigh: Float, lean: Float, bend: Float, neck: Float, arms: Arm = .hang) -> Pose {
        Pose(0.066 + 0.44 * sin(thigh.rad), 0.44 * cos(thigh.rad), lean: lean, bend: bend, neck: neck, arms: arms, legs: Leg(reach: .ankle(V3(0.10, 0.092, -0.428), pitch: -156, turn: 0, knee: V3(0, -0.4, 1)), toe: 0))
    }

    /// 膝盖不动，胳膊几乎伸直，轮子越滚越远，髋跟着往前沉
    private static var abWheel: Motion {
        let axle: Float = 0.09
        let props: [Prop] = [.lathe([SIMD2(-0.026, 0), SIMD2(-0.026, 0.070), SIMD2(-0.022, 0.084), SIMD2(-0.012, axle), SIMD2(0.012, axle), SIMD2(0.022, 0.084), SIMD2(0.026, 0.070), SIMD2(0.026, 0)], on: .hands), .tube(0.013, 0.36, at: .zero, .metal, on: .hands)]
        return .sweep(out: 1.9, back: 1.5, start: 0.3, end: 0.35, lifts: false, n: 7, props: props, yaw: -72, cover: 1) { u in
            // 肩和轮子的距离正好是胳膊的长度，由它反推轮子滚到哪
            let p = kneel(track(u, [84, 56, 27], at: [0, 0.5, 1]), lean: track(u, [52, 72, 80], at: [0, 0.5, 1]), bend: track(u, [34, 16, 4], at: [0, 0.5, 1]), neck: lerp(-8, -14, u)), s = p.shoulder
            return .fit(lerp(16, 9, u), s.z + 0.05...s.z + 0.62) { z in p.with(arms: .to(0.13, axle, z, elbow: V3(1, 0, -0.4), .thumb(.inward))) }
        }
    }

    // MARK: 绳索和器械

    /// 从右上方拉到左下方（画面里人的左右相反）。胳膊几乎不弯，转的是髋和躯干，后脚以前脚掌为轴跟着转
    private static var woodchop: Motion {
        .sweep(out: 1.15, back: 1.8, n: 7, props: .cable(1.25, 1.95, 0.1, to: .hands) + [.tube(0.014, 0.22, at: .zero, .metal, on: .hands)], yaw: -22) { u in
            // 脚跟抬起来以后才转脚尖，支点是前脚掌
            func foot(_ out: Float) -> Leg {
                let turn = lerp(20, -30, ramp(out, 0.2, 1)), at = V3(0.24, 0, 0) + Quat.y(20).act(Body.ball) - Quat.y(turn).act(Body.ball)
                return .plant(at.x, at.z, turn: turn, heel: 30 * ramp(out, 0, 0.6))
            }
            let turn = lerp(28, -34, u), twist = lerp(36, -40, u), lean = lerp(0, 20, u)
            let p = Pose(lerp(0.925, 0.79, u), lerp(0, -0.06, u), lean: lean, turn: turn, bend: lerp(-4, 18, u), twist: twist, legs: foot(ramp(u, 0.35, 1)), rightLeg: foot(1 - ramp(u, 0, 0.6)))
            // 两手握着同一根把手，在胸前走一段圆弧：先到身体前面，再到下面
            let a = lerp(32, -40, u).rad, dir = V3(0, sin(a), cos(a)), across = V3(0, cos(a), -sin(a))
            func arm(_ side: Float) -> Arm { let h = dir * 0.61 + across * 0.05 * side; return .to(0, h.y, h.z, elbow: V3(0.7, -1, 0), .thumb(across), in: .chest) }
            return p.with { $0.reach = 0.012 }.with(arms: arm(1), right: arm(-1)).worldThumbs()
        }
    }

    /// 压杆绕腰侧的转轴走，横杆架在胸前，手扶着它
    private static var crunchMachine: Motion {
        let bar = V3(0, 0.325, 0.19), legs = Leg.plant(0.13, 0.40, turn: 6)
        func body(_ u: Float) -> Pose { Pose(0.575, 0, lean: lerp(-8, 2, u), bend: lerp(2, 68, u), neck: 12 * u, legs: legs) }
        func at(_ u: Float) -> V3 { Skeleton(body(u))[.chest].point(bar) }
        // 横杆真正走的弧线：过起点、中点、终点的圆心就是转轴
        let a = at(0), m = at(0.5), b = at(1)
        func bisector(_ p: V3, _ q: V3) -> (Float, Float, Float) { (q.y - p.y, q.z - p.z, (simd_length_squared(q) - simd_length_squared(p)) / 2) }
        let e = bisector(a, m), f = bisector(m, b), det = e.0 * f.1 - e.1 * f.0, pivot = V3(0, (e.2 * f.1 - e.1 * f.2) / det, (e.0 * f.2 - e.2 * f.0) / det)
        let swing = Swing(a, b, around: pivot), arm = Prop.Anchor.swing(pivot, to: .on(.bone(.chest), bar)), r = swing.radius
        let lever = sides { s in
            [.tube(0.018, r, at: V3(s * 0.32, r / 2, 0), turn: .z(90), .frame, on: arm), .lathe([Prop].head(0.055, 0.045), at: pivot + V3(s * 0.32, 0, 0), .metal), .beam(V3(s * 0.32, 0, pivot.z), pivot + V3(s * 0.32, 0, 0), 0.022), .beam(V3(s * 0.32, 0.03, pivot.z), V3(s * 0.32, 0.03, -0.72), 0.022)]
        }
        let props: [Prop] = [.tube(0.015, 0.66, at: V3(0, r, 0), .metal, on: arm), .tube(0.05, 0.42, at: V3(0, 0.27, 0.515), .pad), .beam(V3(0, 0.03, 0.1), V3(0, 0.27, 0.515))]
        return .sweep(back: 1.8, end: 0.8, n: 6, props: .seat(height: 0.46, backrest: 0.42) + lever + props + .stack(at: V3(0, 0, -0.72), height: 1.30, from: .on(arm, V3(0, r, 0)), to: .world(0, a.y, a.z)), yaw: -62) { u in
            let f = Skeleton(body(u))[.chest], p = f.q.inverse.act(pivot + (at(u) - pivot).unit() * r - f.p)
            return body(u).with(arms: .to(0.20, p.y - Body.shoulder.y, p.z, elbow: V3(0.2, -1, 0.5), .thumb(.inward), in: .chest))
        }
    }
}

private extension Pose {
    /// 手的朝向按胸廓的坐标写，换算成世界坐标
    func worldThumbs() -> Pose {
        let q = Skeleton(self)[.chest].q
        return with { p in
            for side in Side.allCases {
                guard case let .thumb(v) = p.arms[side.rawValue].grip else { continue }
                let w = q.act(V3(v.x * side.sign, v.y, v.z))
                p.arms[side.rawValue].grip = .thumb(V3(w.x * side.sign, w.y, w.z))
            }
        }
    }
}
