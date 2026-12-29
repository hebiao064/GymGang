import simd

extension MotionLibrary {
    static func chest(_ key: String) -> Motion? {
        switch key {
        // 杠铃
        case "bench_press": return barPress(0, touch: 0.10)
        case "paused_bench": return barPress(0, touch: 0.10, pause: 1.6)
        case "wide_bench": return barPress(0, grip: 0.46, touch: 0.13, yaw: -28, pitch: 16)
        case "incline_bench": return barPress(35, touch: 0.19)
        case "decline_bench": return barPress(-18, touch: 0.06)
        case "smith_bench": return barPress(0, touch: 0.09, smith: true)
        case "smith_incline_bench": return barPress(35, touch: 0.19, smith: true)
        case "floor_press":
            let base = Pose(0.118, 0, lean: -90, neck: 2, legs: .plant(0.17, 0.42, turn: 8, knee: V3(0.1, 1, 0.4)))
            // 大臂贴地：手肘在肩的侧下方，前臂竖直。握距全程不变
            let low = base.with(arms: .to(0.37, 0.383, -0.36, elbow: .down, .thumb(.inward)))
            let up = base.with(arms: Arm.to(0.37, 0.74, -0.45, elbow: V3(1, 0, 0.6), .thumb(.inward)).straight(8))
            return .rep(low, up, bottom: 0.7, props: .barbell(), cover: 0)

        // 哑铃
        case "db_bench": return dbPress(0, out: 68)
        case "incline_db_bench": return dbPress(35, out: 65)
        case "decline_db_bench": return dbPress(-18, out: 48)
        case "neutral_db_bench": return dbPress(0, out: 22, neutral: true)
        case "db_fly": return dbFly(0)
        case "incline_db_fly": return dbFly(30)
        case "db_pullover":
            let base = lying(0)
            // 双手掌心朝上，一前一后托着哑铃的上面一片，哑铃竖直垂下
            // a：手在肩的上方多少度，90 正上方、0 和身体一条线
            func pose(_ a: Float, bend: Float, neck: Float) -> Pose {
                let p = base.with { $0.bend = bend; $0.neck = neck }, s = p.shoulder
                return p.with(arms: Arm(reach: .to(V3(0.075, s.y + sin(a.rad) * 0.5, s.z - cos(a.rad) * 0.5), elbow: lerp(V3(1, 0.7, 0), V3(1, 0, 0.8), a / 90), .world), grip: .flat(fingers: V3(-0.34, 0, -0.94), back: .down), open: true).straight(22))
            }
            return .sweep(back: 1.9, props: .bench() + .uprightDumbbell(top: V3(0, 0.056, 0), bottom: V3(0, -0.144, 0), size: 0.066, on: .hands), yaw: -75, cover: 0) { pose(lerp(12, 88, $0), bend: lerp(-8, -6, $0), neck: lerp(12, 8, $0)) }

        // 固定器械
        case "hammer_chest_press":
            // 转轴在下方两侧，杠铃片挂在摇臂上跟着走
            return seatedPress(back: 8, touch: 0.10, push: 2, pivot: -0.62) { s, swing, axis in
                [.plate(0.17, 0.045, at: V3(s * 0.075, swing.radius * 0.50, 0), on: axis), .plate(0.12, 0.03, at: V3(s * 0.115, swing.radius * 0.50, 0), .frame, on: axis)]
                    + feet(s, swing.center, to: -0.34)
            }
        case "hammer_incline_press":
            // 转轴在头后上方，杠铃片挂在摇臂上
            return seatedPress(back: 28, touch: 0.19, push: 46, pivot: 0.62) { s, swing, axis in
                [.plate(0.17, 0.045, at: V3(s * 0.075, swing.radius * 0.62, 0), on: axis), .plate(0.12, 0.03, at: V3(s * 0.115, swing.radius * 0.62, 0), .frame, on: axis),
                 .beam(V3(s * 0.45, 0.03, swing.center.z - 0.10), swing.center + V3(s * 0.45, 0, 0), 0.03), .beam(V3(s * 0.45, 0.03, swing.center.z - 0.10), V3(0, 0.03, swing.center.z - 0.10), 0.025), .beam(swing.center + V3(s * 0.45, 0, 0), swing.center, 0.025)]
            }
        case "chest_press_machine":
            return seatedPress(back: 8, touch: 0.10, push: 0, pivot: 0.88, stack: -0.60) { s, swing, _ in
                [.beam(swing.center + V3(s * 0.45, 0, 0), swing.center, 0.028), .beam(V3(s * 0.20, swing.center.y, swing.center.z), V3(s * 0.20, swing.center.y, -0.60), 0.022)]
            }
        case "pec_deck":
            // 手臂抱大树：以肩为圆心，手和摇臂走同一段弧
            let base = seated(8)
            func pose(_ plane: Float) -> Pose { base.with(arms: hug(plane, raise: 84)) }
            return .rep(pose(84), pose(8), top: 0.8, props: .seat(height: 0.46, backrest: 0.62) + flyMachine(pose(40), rise: 0.42) + .stack(at: V3(0, 0, -0.52), height: 1.9, from: .grip(.right), to: .on(.bone(.shoulderR), V3(-0.3, 0, -0.6)), ratio: 0.4), yaw: -30)

        // 绳索
        case "cable_crossover": return cableFly(pulley: 1.55, open: hug(82, raise: 82), close: hug(3, raise: 74))
        case "low_cable_fly": return cableFly(pulley: 0.12, open: hug(75, raise: 34), close: hug(4, raise: 101))
        case "high_cable_fly": return cableFly(pulley: 2.0, open: hug(82, raise: 104), close: hug(3, raise: 46))

        // 自重
        case "push_up": return pushUp()
        case "incline_push_up": return pushUp(hands: 0.44)
        case "decline_push_up": return pushUp(feet: 0.44)
        case "chest_dip": return dip(assisted: false)
        case "assisted_dip": return dip(assisted: true)
        case "plate_squeeze":
            func arms(_ y: Float, _ z: Float) -> Arm { Arm(reach: .to(V3(0.049, y, z), elbow: V3(1, -0.5, -0.2), .world), grip: .flat(fingers: V3(0, 0.25, 1), back: .out), open: true) }
            let base = Pose(legs: .plant(0.13))
            return .rep(base.with { $0.arms = both(arms(1.29, 0.21)); $0.reach = -0.01 }, base.with { $0.arms = both(arms(1.33, 0.52)); $0.reach = 0.02 }, top: 0.8, props: [.plate(0.115, 0.054, at: V3(0, 0, 0.02), on: .hands)])
        default: return nil
        }
    }

    // MARK: 躺在凳上


    /// 仰卧在 inclineBench(angle) 上：背贴靠背，坐垫和靠背的交界在 z = 0
    private static func lying(_ angle: Float) -> Pose {
        let a = angle.rad, height: Float = angle < 0 ? 0.62 : 0.44
        let y = height - 0.035 + 0.155 * cos(a) + 0.05 * sin(a), z = 0.155 * sin(a) - 0.05 * cos(a)
        // 下斜：膝盖搭在凳子高的一头，脚踝勾住滚筒
        let legs = angle < 0 ? Leg.ankle(0.11, 0.42, 0.52, pitch: -10, knee: V3(0, 1, 0.6)) : .plant(0.22, z + 0.40, turn: 18, knee: V3(0.35, 0.4, 1))
        return Pose(y, z, lean: angle - 90, bend: -6, neck: 8, legs: legs)
    }
    private static func inclineBench(_ angle: Float) -> [Prop] {
        angle >= 0 ? .bench(angle: angle) : .bench(angle: angle, height: 0.62, seat: 0.33, seatAngle: -angle)
            + [.tube(0.05, 0.42, at: V3(0, 0.47, 0.60), .pad), .beam(V3(0, 0.33, 0.25), V3(0, 0.47, 0.60), 0.02)]
    }

    /// 杠铃（史密斯）卧推。touch：杠落在胸廓坐标的哪个高度，越小越靠近腹部
    private static func barPress(_ angle: Float, grip: Float = 0.34, touch: Float, pause: Float = 0.25, smith: Bool = false, yaw: Float = -50, pitch: Float = 10) -> Motion {
        // 放下时肩胛收紧，推起时略微前送
        let base = lying(angle), chest = Skeleton(base)[.chest], tight = base.with { $0.reach = -0.015; $0.shrug = -0.01 }
        let bottom = chest.point(V3(0, touch, 0.127)), shoulder = chest.point(V3(0, Body.shoulder.y, 0))
        // 底部手肘在杠的正下方，前臂竖直
        let low = tight.with(arms: .to(grip, bottom.y, bottom.z, elbow: V3(0.1, -1, 0), .thumb(.inward)))
        let over = V3(1, -0.3, 0.6)
        // 史密斯走竖直线，自由杠铃推到肩的正上方
        let up = smith ? .fit(8, bottom.y + 0.1...bottom.y + 0.7) { y in base.with(arms: .to(grip, y, bottom.z, elbow: over, .thumb(.inward))) }
            : base.with(arms: Arm.to(grip, shoulder.y + 0.6, shoulder.z, elbow: over, .thumb(.inward)).straight(7))
        return .rep(low, up, down: pause > 1 ? 2.0 : 1.7, bottom: pause, props: (smith ? .smith(z: bottom.z, framed: false) : .barbell()) + inclineBench(angle), yaw: yaw, pitch: pitch, cover: pause > 1 ? 0 : 1)
    }

    /// 哑铃卧推。out：底部大臂和躯干的夹角
    private static func dbPress(_ angle: Float, out: Float, neutral: Bool = false) -> Motion {
        let base = lying(angle), chest = Skeleton(base)[.chest], shoulder = chest.point(Body.shoulder)
        // 大臂略低于水平，前臂竖直
        let feet = chest.q.act(.down), flat = V3(sin(out.rad), 0, 0) + V3(0, feet.y, feet.z) * cos(out.rad)
        let elbow = shoulder + (flat + V3(0, -0.15, 0)).unit() * Body.upperArm, hand = elbow + V3(0, 0.34, 0)
        let grip = Arm.Grip.thumb(neutral ? chest.q.act(.up) : V3(-1, 0, 0))
        let low = base.with(arms: .to(hand.x, hand.y, hand.z, elbow: .down, grip)).with { $0.reach = -0.015 }
        let up = base.with(arms: Arm.to(neutral ? 0.17 : 0.19, shoulder.y + 0.6, shoulder.z, elbow: neutral ? V3(0.4, -0.3, 1) : V3(1, -0.3, 0.6), grip).straight(8))
        return .rep(low, up, props: .dumbbells() + inclineBench(angle), cover: 0)
    }

    /// 抱大树的手臂：plane 90 完全打开、0 在正前方，手肘弯曲固定，肘尖始终朝外
    private static func hug(_ plane: Float, raise: Float = 90, roll: Float = 90) -> Arm { .joint(raise, plane, twist: plane - 90, elbow: 24, roll: roll) }

    private static func dbFly(_ angle: Float) -> Motion {
        let base = lying(angle)
        return .rep(base.with { $0.arms = both(hug(92, raise: 82)); $0.reach = -0.015 }, base.with(arms: hug(16, raise: 88 + angle * 0.8)), down: 1.9, top: 0.5, props: .dumbbells() + inclineBench(angle), yaw: -35, pitch: 16, cover: 0)
    }

    // MARK: 坐姿器械

    /// 坐在 seat(backrest:, lean: back) 上，臀和上背都贴着靠背（臀更厚，所以躯干比靠背多仰一点）
    private static func seated(_ back: Float) -> Pose {
        Pose(0.58, -0.21 + (0.165 - 0.10 * sin(back.rad)) / cos(back.rad), lean: -back - 4, neck: back * 0.6, legs: .plant(0.17, 0.40, turn: 12))
    }
    /// 摇臂转轴在低处时的落地架
    private static func feet(_ s: Float, _ c: V3, to z: Float) -> [Prop] {
        [.beam(V3(s * 0.45, 0.03, c.z), c + V3(s * 0.45, 0, 0), 0.028), .beam(V3(s * 0.45, 0.03, c.z + 0.06), V3(s * 0.45, 0.03, z), 0.025), .beam(V3(s * 0.45, 0.03, z), V3(0, 0.03, z), 0.025)]
    }

    /// 坐姿推胸。back：靠背后仰；push：往上推的角度；pivot：转轴离把手轨迹多远（正数在上方）。手、把手、摇臂一起走同一段圆弧
    private static func seatedPress(back: Float, touch: Float, push: Float, pivot: Float, stack z: Float? = nil, extra: (Float, Swing, Prop.Anchor) -> [Prop]) -> Motion {
        let base = seated(back), chest = Skeleton(base)[.chest], shoulder = chest.point(V3(0, Body.shoulder.y, 0)), hand: Float = 0.30, x: Float = 0.45
        let from = chest.point(V3(0, touch, 0.17)), far = shoulder + V3(0, sin(push.rad), cos(push.rad)) * 0.628 + V3(0, -0.03, 0)
        let swing = Swing(from, far, pivot: pivot)
        func pose(_ u: Float) -> Pose {
            let p = swing.at(u)
            return base.with(arms: .to(hand, p.y, p.z, elbow: lerp(V3(0.9, -0.6, -1), V3(1, -0.6, 0), u), .thumb(.inward))).with { $0.reach = lerp(-0.015, 0.01, u) }
        }
        return .sweep(props: .seat(height: 0.46, backrest: 0.66, lean: back) + sides { s in
            let c = swing.center + V3(s * x, 0, 0), axis = Prop.Anchor.swing(c, to: .hands)
            return .arm(c, to: .hands, length: swing.radius + 0.02) + [.tube(0.016, x - hand + 0.075, at: V3(-s * (x - hand - 0.075) / 2, swing.radius, 0), .metal, on: axis)] + extra(s, swing, axis)
        } + (z.map { .stack(at: V3(0, 0, $0), height: 1.86, from: .world(0, from.y, from.z), to: .hands) } ?? []), yaw: -63, pose)
    }

    /// 夹胸机的两条摇臂：绕肩的正上方转，先水平伸出去，再垂到手边。mid 是途中的姿势，用来量半径
    private static func flyMachine(_ mid: Pose, rise: Float) -> [Prop] {
        let s = Skeleton(mid), up = s[.chest].q.act(.up)
        return Side.allCases.flatMap { side -> [Prop] in
            let shoulder = s[.clavicle.on(side)].p, grip = s.grip(side).p, height = simd_dot(grip - shoulder, up), pivot = shoulder + up * (height + rise), radius = simd_distance(grip, shoulder + up * height)
            let a = Prop.Anchor.swing(pivot, to: .grip(side), axis: up)
            return [.tube(0.022, radius, at: V3(0, radius / 2, 0), turn: .z(90), .frame, on: a), .tube(0.017, rise + 0.10, at: V3(-(rise + 0.10) / 2, radius, 0), .metal, on: a), .lathe([Prop].head(0.05, 0.07), at: V3(0, 0, 0), .metal, on: a),
                    .beam(pivot + up * 0.05, V3(0, pivot.y + 0.05, -0.45), 0.026)]
        }
    }

    // MARK: 绳索

    private static func cableFly(pulley y: Float, open: Arm, close: Arm) -> Motion {
        let base = Pose(0.90, 0, lean: 14, neck: -8, legs: .plant(0.10, 0.24, turn: 5), rightLeg: .plant(0.10, -0.30, turn: 15, heel: 25))
        return .rep(base.with { $0.arms = both(open); $0.reach = -0.015 }, base.with { $0.arms = both(close); $0.reach = 0.015 }, down: 1.9, top: 0.7,
                    props: .cable(1.05, y, -0.15, to: .grip(.left)) + .cable(-1.05, y, -0.15, to: .grip(.right)) + .dHandle(.left) + .dHandle(.right), yaw: -20)
    }

    // MARK: 自重

    /// 俯卧撑：以前脚掌为支点，身体绷成一条线。hands / feet：手、脚垫高多少
    static func pushUp(hands: Float = 0, feet: Float = 0, x: Float = 0.26, wide: Float = 1, fingers: V3 = .forward, yaw: Float = -50) -> Motion {
        let heel: Float = 75, foot = Leg.plant(0.08, 0, y: feet, turn: 0, heel: heel, knee: .down)
        let ankle = V3(0, feet + Body.ankle, 0) + Body.ball - Quat.x(heel).act(Body.ball), leg: Float = 0.862, body = leg + 0.485
        let top = asin((hands + 0.573 - ankle.y) / body), handZ = ankle.z + body * cos(top)
        func pose(_ slope: Float, elbow: V3) -> Pose {
            let hip = ankle + V3(0, sin(slope), cos(slope)) * leg
            return Pose(hip.y, hip.z, lean: 90 - slope * 180 / .pi, neck: -14, arms: .floor(x, handZ, y: hands, elbow: elbow * V3(wide, 1, 1), fingers: fingers), legs: foot)
        }
        let low = atan((hands + 0.170 - ankle.y) / (handZ - ankle.z))
        // 身体绕前脚掌转，推到顶时肩胛再往前送一点
        return .sweep(start: 0.25, props: hands > 0 ? .crossBench(hands, z: handZ + 0.10, depth: 0.36) : feet > 0 ? .crossBench(feet, z: 0.06, depth: 0.36) : [], yaw: yaw, cover: 0) { u in
            pose(lerp(low, top, u), elbow: lerp(V3(1, 0.6, -1), V3(1, 0, -1), u)).with { $0.reach = lerp(-0.02, 0.012, u) }
        }
    }
    private static func dip(assisted: Bool) -> Motion {
        let bar: Float = 1.15
        func pose(_ shoulder: V3, lean: Float, elbow: V3) -> Pose {
            // 跪姿时小腿保持水平，垫子才是平的
            let flex: Float = assisted ? lean : 8
            var p = Pose(1, 0, lean: lean, neck: -lean * 0.4, arms: .to(0.29, bar, 0, elbow: elbow, .thumb(.forward)), legs: .joint(flex, knee: assisted ? 90 + flex - lean : 70, ankle: -30))
            p.hip += shoulder - Skeleton(p)[.chest].point(V3(0, Body.shoulder.y, Body.shoulder.z))
            return p
        }
        let low = V3(0, bar + 0.31, 0.20)
        let up = Pose.fit(8, bar + 0.5...bar + 0.66) { pose(V3(0, $0, 0.03), lean: 20, elbow: V3(0.7, 0, -1)) }, top = Skeleton(up)[.chest].point(V3(0, Body.shoulder.y, Body.shoulder.z))
        // 助力垫托着小腿，沿立柱上下走，配重跟着反方向动
        let pad = V3(-Body.hipHalf, -0.20, 0.085), shin = Prop.Anchor.bone(.shin)
        let machine: [Prop] = [.box(V3(0.40, 0.40, 0.06), at: pad, round: 0.025, .pad, on: shin), .box(V3(0.07, 0.34, 0.04), at: pad + V3(0, -0.36, 0.035), .frame, on: shin), .beam(V3(0, 0.03, -0.66), V3(0, 1.35, -0.66), 0.022, .metal),
                               .box(V3(0.36, 0.04, 0.30), at: V3(0, 0.02, -0.60), .frame)] + .stack(at: V3(0, 0, 0.78), height: 1.5, from: .on(.bone(.knee), .zero), to: .world(0.095, 1.6, 0), ratio: 1)
        return .sweep(start: 0.25, props: .dipBars(y: bar, x: 0.29) + (assisted ? machine : []), cover: 0) { u in
            // 肩的前后位置走弧线：胳膊越直越靠近把手正上方
            pose(V3(0, lerp(low.y, top.y, u), lerp(low.z, top.z, u * u * (2 - u))), lean: lerp(34, 20, u), elbow: lerp(V3(0.7, 0.2, -1), V3(0.7, 0, -1), u)).with { $0.shrug = lerp(0.02, -0.015, u) }
        }
    }
}
