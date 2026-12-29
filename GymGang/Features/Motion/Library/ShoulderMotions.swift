import simd

private let over = Arm.Grip.thumb(.inward)

extension MotionLibrary {
    static func shoulders(_ key: String) -> Motion? {
        switch key {
        // MARK: 推举
        case "ohp":
            // 肘在杠的正下方起推，头让开，杠过了额头再回到头顶上方
            return overhead(Pose(legs: .plant(0.13)), props: .barbell())
        case "push_press": return pushPress
        case "seated_ohp": return overhead(seated(back: 8), props: .barbell() + chair)
        case "smith_shoulder_press":
            // 导轨竖直，杠全程在脸前同一条直线上
            let base = seated(back: 8), s = base.shoulder, z = s.z + 0.155
            let top = Pose.fit(8, s.y + 0.4...s.y + 0.66) { y in base.with { $0.shrug = 0.02 }.with(arms: bar(y, z)) }, high = Skeleton(top).grip(.left).p.y
            return .sweep(props: .smith(z: z) + chair, yaw: -38) { u in
                base.with { $0.shrug = lerp(0, 0.02, ramp(u, 0.6, 1)); $0.neck = lerp(-4, 0, u) }.with(arms: bar(lerp(s.y + 0.075, high, u), z, elbow: lerp(V3(0.35, -1, 0.35), V3(1, -0.4, 0.4), u)))
            }
        case "db_shoulder_press":
            return dumbbellPress { u in (.thumb(.inward), lerp(0.44, 0.20, u), lerp(-0.01, 0.0, u), lerp(V3(1, -1, 0.3), V3(1, -0.3, 0.3), u)) }
        case "arnold_press":
            // 掌心从朝自己转到朝前，大拇指依次朝外、朝后、朝内
            return dumbbellPress(cover: 0) { u in
                let turn = 180 * ramp(u, 0.05, 0.75)
                return (.thumb(Quat.y(turn).act(.out)), track(u, [0.15, 0.36, 0.38, 0.20], at: [0, 0.35, 0.5, 1]), track(u, [0.17, 0.05, 0.02, 0], at: [0, 0.35, 0.5, 1]), track(u, [0, 1], at: [0, 0.4]) < 1 ? lerp(V3(0.35, -1, 0.35), V3(1, -0.8, 0.3), track(u, [0, 1], at: [0, 0.4])) : lerp(V3(1, -0.8, 0.3), V3(1, -0.3, 0.3), (u - 0.4) / 0.6))
            }
        case "hammer_shoulder_press":
            // 正握横把；两条摇臂在背后，配重片挂在把手外侧
            return machinePress(x: 0.33, pivot: V3(0, 1.16, -0.86)) { s, swing, a in
                [.tube(0.016, 0.30, at: V3(-s * 0.13, swing.radius, 0), .metal, on: a), .plate(0.16, 0.045, at: V3(s * 0.065, swing.radius * 0.80, 0), on: a), .plate(0.115, 0.03, at: V3(s * 0.105, swing.radius * 0.80, 0), .frame, on: a),
                 .beam(V3(s * 0.52, 0, swing.center.z), swing.center + V3(s * 0.52, 0, 0), 0.035), .beam(V3(s * 0.52, 0.03, swing.center.z), V3(s * 0.2, 0.03, 0), 0.025)]
            } extra: { c in [.beam(V3(-0.52, 0.9, c.z), V3(0.52, 0.9, c.z), 0.03)] }
        case "shoulder_press_machine":
            // 对握把手，和挂片款、史密斯区分开
            return machinePress(x: 0.31, pivot: V3(0, 1.20, -0.84), neutral: true, arm: 0.43) { s, swing, a in
                // 把手固定在摇臂上，走到一半时正好水平
                let m = swing.start - swing.turned(0.5).rad, d = V3(0, cos(m), sin(m)), c = V3(-s * 0.12, swing.radius, 0)
                return [.tube(0.016, 0.13, at: c, turn: Prop.along(d), .metal, on: a)] + [Float(-0.062), 0.062].map { .link(.on(a, c + d * $0), .on(a, V3(0, swing.radius + d.y * $0, d.z * $0)), 0.016, .frame) }
            } extra: { c in [.beam(V3(-0.43, c.y, c.z), V3(0.43, c.y, c.z), 0.03)] + .stack(at: V3(0, 0, c.z - 0.02), height: 1.62, from: .world(0, 1.1, -0.2), to: .hands) }

        // MARK: 提拉和平举
        case "upright_row":
            // 肘带着手走，杠贴着身体；底部胳膊几乎伸直
            let base = Pose(lean: 3, legs: .plant(0.13)), low = base.with { $0.shrug = -0.01 }
            return .rep(low.with(arms: low.reaching(0.225, 0.135, elbow: V3(1, 0, -0.3))), base.with { $0.lean = 1; $0.shrug = 0.025 }.with(arms: .to(0.225, 1.22, 0.155, elbow: V3(1, 1.05, 0.05), over)), props: .barbell(plate: 0.15, length: 1.4), yaw: -30)
        case "lateral_raise":
            return lateral(Pose(lean: 6, neck: -2, legs: .plant(0.12)), props: .dumbbells(), yaw: -25)
        case "seated_lateral_raise":
            return lateral(Pose(0.57, 0, lean: 5, legs: .plant(0.13, 0.40)), props: .dumbbells() + .crossBench(0.45, z: -0.03, depth: 0.36, width: 0.52), yaw: -35)
        case "front_raise":
            let down = Pose(arms: front(8)), up = Pose(arms: front(8), right: front(88).scapula(shrug: 0.012, reach: 0.01))
            return .alternating(down, up, up: 0.85, down: 1.2, top: 0.3, props: .dumbbells(), yaw: -60)
        case "cable_front_raise":
            // 背对滑轮，绳索从两腿之间穿过；手绕着肩走弧线，肘弯不变
            return .sweep(back: 1.8, props: .cable(0, 0.10, -0.55, to: .hands, column: 1.9) + .handle(0.5), yaw: -60) { u in
                let base = Pose(0.93, 0, lean: lerp(4, 1, u), shrug: 0.012 * u, reach: 0.01 * u, legs: .plant(0.20, 0, turn: 15)), s = base.shoulder, a = lerp(-73, 3, u).rad
                return base.with(arms: Arm.to(0.17, s.y + sin(a) * 0.6, s.z + cos(a) * 0.6, elbow: lerp(V3(1, 0, -0.6), V3(1, -0.4, 0), u), over).straight(14))
            }
        case "cable_lateral_raise":
            let hold = Arm.to(0.64, 1.15, 0.0, elbow: V3(0.2, -1, -0.4), .thumb(.up))
            func pose(_ arm: Arm) -> Pose { Pose(arms: arm, right: hold, legs: .plant(0.13)) }
            return .rep(pose(.joint(16, -25, elbow: 18).scapula(shrug: -0.01)), pose(.joint(86, 78, elbow: 14).scapula(shrug: 0.015)), down: 1.8, props: .cable(-0.72, 0.12, 0.14, to: .grip(.left)) + .dHandle(.left)
                        + [.tube(0.015, 0.34, at: V3(-0.64, 1.15, 0), turn: .z(90), .metal), .beam(V3(-0.64, 1.31, 0), V3(-0.80, 1.31, 0.12), 0.012, .metal), .beam(V3(-0.64, 0.99, 0), V3(-0.80, 0.99, 0.12), 0.012, .metal)], yaw: 25)
        case "lateral_raise_machine": return lateralMachine

        // MARK: 后束
        case "rear_delt_fly":
            func pose(_ plane: Float, _ raise: Float, _ reach: Float) -> Pose { Pose(0.86, -0.20, lean: 78, bend: -3, neck: -12, reach: reach, arms: fly(raise, plane, elbow: 18), legs: .plant(0.14, 0, turn: 8)) }
            return .rep(pose(8, 76, 0.02), pose(88, 88, -0.02), down: 1.8, props: .dumbbells(), yaw: -35, pitch: 14)
        case "cable_rear_delt_fly":
            // 左手拉右边的绳，两手一上一下交叉
            let legs = Leg.plant(0.14, 0.04)
            let start = Pose(reach: 0.02, arms: fly(94, -22, elbow: 14), right: fly(82, -22, elbow: 14), legs: legs), open = Pose(reach: -0.025, arms: fly(88, 82, elbow: 14), legs: legs)
            return .rep(start, open, props: .cable(-0.75, 1.46, 0.60, to: .grip(.left)) + .cable(0.75, 1.46, 0.60, to: .grip(.right)) + .dHandle(.left) + .dHandle(.right), yaw: -150, pitch: 16)
        case "reverse_pec_deck": return reversePecDeck
        case "face_pull":
            // 绳头往两耳旁边分开，肘和肩同高，前臂翻起来
            let start = Pose(0.935, lean: -2, reach: 0.02, arms: .to(0.075, 1.53, 0.572, elbow: V3(1, -0.2, 0), .thumb(V3(-0.45, 0.2, -1))), legs: .plant(0.13, 0.10, turn: 8), rightLeg: .plant(0.13, -0.16, turn: 16))
            let end = Pose(0.935, lean: -5, reach: -0.03, arms: .to(0.335, 1.66, 0.08, elbow: V3(1, 0.1, -0.5), .thumb(V3(0.1, 0.35, -1))), legs: .plant(0.13, 0.10, turn: 8), rightLeg: .plant(0.13, -0.16, turn: 16))
            return .rep(start, end, top: 0.5, props: .rope(0, 1.62, 1.05, knot: V3(0, 0, 0.20), tail: 1), yaw: -140)
        case "band_pull_apart":
            // 掌心朝下握住弹力带，水平往两边拉开
            func pose(_ plane: Float, _ reach: Float) -> Pose { Pose(lean: -2, reach: reach, arms: .joint(86, plane, twist: plane - 90, elbow: 8, roll: 0), legs: .plant(0.13)) }
            return .rep(pose(6, 0.02), pose(78, -0.03), top: 0.5, props: .band(.on(.grip(.left), V3(0, 0, -0.045)), .on(.grip(.right), V3(0, 0, -0.045))) + sides { s in let g = Prop.Anchor.grip(s > 0 ? .left : .right); return [.link(.on(g, V3(0, 0, -0.045)), .on(g, V3(0, 0, 0.065)), 0.012)] }, yaw: -125, pitch: 20)

        // MARK: 自重
        case "handstand_push_up":
            // 面向墙倒立：头朝下时人面朝 -Z，墙在 -Z。脚尖一直贴着墙上下滑，头顶落到两手后面的薄垫上再撑起
            let wall: Float = -0.25
            func pose(_ y: Float, _ z: Float) -> Pose {
                let p = Pose(1, 0, neck: -10, arms: .floor(0.27, -0.06, elbow: V3(0.8, 0, -1), fingers: V3(-0.1, 0, 1)), legs: .joint(-3, knee: 2, ankle: -38))
                return .fit(-wall - 0.021, 160...182, { -$0[.toes].point(V3(0, 0, 0.05)).z }) { lean in p.with { $0.lean = lean }.pinned(.clavicle, y: y, z: z) }
            }
            let top = Pose.fit(10, 0.50...0.66) { pose($0, -0.05) }.shoulder.y
            return .sweep(out: 0.95, back: 1.8, start: 0.25, end: 0.35, props: [.box(V3(1.5, 2.2, 0.08), at: V3(0, 1.1, wall - 0.04), .floor), .box(V3(0.40, 0.03, 0.34), at: V3(0, 0.015, 0.06), round: 0.014, .pad)], yaw: -52, cover: 0) { u in pose(lerp(0.338, top, u), lerp(0.055, -0.05, u)) }
        case "pike_push_up":
            // 手和前脚掌踩实不动，髋顶在最高处，头往两手前面落
            func pose(_ y: Float, _ z: Float, lean: Float, heel: Float) -> Pose { Pose(y, z, lean: lean, neck: -6, arms: .floor(0.27, 0.56, elbow: V3(0.9, 0.2, -0.6)), legs: .plant(0.10, -0.38, turn: 3, heel: heel)) }
            return .rep(pose(0.69, 0.36, lean: 136, heel: 50), pose(0.915, 0.02, lean: 149, heel: 35), down: 1.8, yaw: -62, cover: 1)
        default: return nil
        }
    }

    // MARK: - 推举

    /// 靠背椅上的坐姿
    private static func seated(back: Float) -> Pose { Pose(0.58, -0.05, lean: -back, neck: 4, legs: .plant(0.18, 0.38, turn: 15)) }
    private static var chair: [Prop] { .seat(height: 0.46, z: 0.03, depth: 0.40, backrest: 0.62) }
    /// 正握杠铃，手离中线 x
    private static func bar(_ y: Float, _ z: Float, x: Float = 0.27, elbow: V3 = V3(1, -0.4, 0.4)) -> Arm { .to(x, y, z, elbow: elbow, over) }

    /// 杠铃从锁骨前推过头顶。u：0 架在肩前、1 锁定。杠先贴着脸直上，头让开，过了额头再往后收到头顶上方
    static func strict(_ base: Pose, _ u: Float, x: Float = 0.27) -> Pose {
        let away = sin(min(1, u / 0.7) * .pi)
        let p = base.with { $0.lean -= 5 * away - 2 * ramp(u, 0.6, 1); $0.neck = -6 - 4 * away + 8 * ramp(u, 0.6, 1); $0.shrug = 0.025 * ramp(u, 0.55, 1) }
        let s = base.shoulder, z = s.z + track(u, [0.135, 0.165, 0.16, 0.02, 0.005], at: [0, 0.25, 0.5, 0.85, 1])
        let high = Pose.fit(7, s.y + 0.4...s.y + 0.68) { y in p.with(arms: bar(y, s.z + 0.005, x: x)) }.arms[0]
        guard case let .to(top, _, _) = high.reach else { return p }
        return p.with(arms: bar(lerp(s.y + 0.045, top.y, u), z, x: x, elbow: lerp(V3(0.25, -1, 0.75), V3(1, -0.2, 0.5), min(1, u * 1.4))))
    }
    private static func overhead(_ base: Pose, props: [Prop]) -> Motion {
        .sweep(out: 1.15, back: 1.7, start: 0.3, end: 0.4, n: 6, props: props, yaw: -38) { strict(base, $0) }
    }

    /// 借力推举：微蹲蓄力，蹬地把杠送过额头，再锁定
    private static var pushPress: Motion {
        func pose(_ u: Float, dip: Float = 0, heel: Float = 0) -> Pose {
            let base = Pose(0.945 - dip + (heel > 0 ? 0.035 : 0), -dip * 0.25, legs: .plant(0.15, turn: 16, heel: heel))
            return strict(base, u)
        }
        return Motion([.init(pose(0), move: 0.42, hold: 0.35, effort: 0.2), .init(pose(0, dip: 0.13), move: 0.13, effort: 0.6), .init(pose(0.10, dip: 0.03), move: 0.12, effort: 1), .init(pose(0.36, heel: 20), move: 0.16, effort: 1), .init(pose(0.70, dip: 0.015, heel: 8), move: 0.24, effort: 0.9),
                       .init(pose(1), move: 0.45, hold: 0.45, effort: 0.8), .init(pose(0.68), move: 0.4, effort: 0.5), .init(pose(0.32), move: 0.4, effort: 0.4), .init(pose(0.02, dip: 0.09), move: 0.35, effort: 0.4)], props: .barbell(), yaw: -38, smooth: true, cover: 1)
    }

    /// 坐姿哑铃推举。at 给出走到 u 时的握法、手离中线多远、手在肩前面多少
    private static func dumbbellPress(cover: Float = 1, _ at: @escaping (Float) -> (Arm.Grip, x: Float, z: Float, elbow: V3)) -> Motion {
        let base = seated(back: 8), s = base.shoulder
        func pose(_ y: Float, _ u: Float) -> Pose {
            let (grip, x, z, elbow) = at(u)
            return base.with { $0.shrug = 0.02 * ramp(u, 0.5, 1) }.with(arms: .to(x, y, s.z + z, elbow: elbow, grip))
        }
        let high = Skeleton(Pose.fit(8, s.y + 0.4...s.y + 0.68) { pose($0, 1) }).grip(.left).p.y
        return .sweep(props: .dumbbells() + chair, yaw: -35, cover: cover) { pose(lerp(s.y + 0.185, high, $0), $0) }
    }

    /// 坐姿推肩机：手、把手、摇臂绕背后的同一根轴走圆弧。x 手离中线，arm 摇臂离中线
    private static func machinePress(x: Float, pivot: V3, neutral: Bool = false, arm: Float = 0.52, parts: (Float, Swing, Prop.Anchor) -> [Prop], extra: (V3) -> [Prop]) -> Motion {
        let base = seated(back: 8), s = base.shoulder, low = V3(0, s.y + 0.10, s.z + 0.10)
        let r = simd_length(SIMD2(low.y - pivot.y, low.z - pivot.z))
        // 顶端：沿圆弧往上，直到胳膊几乎伸直
        func hand(_ a: Float) -> V3 { V3(0, pivot.y + r * sin(a), pivot.z + r * cos(a)) }
        var tilt: Float = 0
        func pose(_ h: V3, _ u: Float) -> Pose { base.with { $0.shrug = 0.02 * ramp(u, 0.5, 1) }.with(arms: .to(x, h.y, h.z, elbow: neutral ? lerp(V3(0.45, -1, 0.25), V3(0.7, -0.4, 1), ramp(u, 0, 0.8)) : lerp(V3(1, -1, 0.1), V3(1, -0.3, 0.2), u), neutral ? .thumb(Quat.x(lerp(tilt, -tilt, u)).act(.back)) : over)) }
        let from = atan2(low.y - pivot.y, low.z - pivot.z)
        var (a, b) = (from + 0.2, from + 1.2)
        for _ in 0..<16 { let m = (a + b) / 2; if Skeleton(pose(hand(m), 1)).elbowAngle(.left) > 9 { a = m } else { b = m } }
        let swing = Swing(low, hand(a), around: pivot)
        tilt = (swing.turned(0) - swing.turned(1)) / 2
        return .sweep(props: chair + sides { s in
            let c = swing.center + V3(s * arm, 0, 0)
            return .arm(c, to: .hands, length: r + 0.02) + parts(s, swing, .swing(c, to: .hands))
        } + extra(swing.center), yaw: -38) { pose(swing.at($0), $0) }
    }

    // MARK: 平举

    /// 侧平举：大臂略靠前，肘微屈不变，掌心朝下。肩胛先稳住，抬过一半才跟着上转
    private static func lateral(_ base: Pose, props: [Prop], yaw: Float) -> Motion {
        .sweep(out: 1.0, back: 1.9, end: 0.4, props: props, yaw: yaw) { u in
            base.with(arms: .joint(lerp(9, 87, u), 82, twist: lerp(0, 6, u), elbow: lerp(11, 15, u)).scapula(shrug: lerp(-0.008, 0.012, ramp(u, 0.4, 1))))
        }
    }
    /// 垫子压在手肘外侧，摇臂的转轴在肩后面，正对肩关节，跟着大臂一起转
    private static var lateralMachine: Motion {
        func pose(_ u: Float) -> Pose { seated(back: 8).with(arms: .joint(lerp(12, 86, u), 85, elbow: 88)) }
        let mid = Skeleton(pose(0.5)), chest = mid[.chest].q
        return .sweep(props: chair + .stack(at: V3(0, 0, -0.66), height: 1.62, from: .world(0.3, 0.6, -0.1), to: .on(.bone(.elbow), .zero), ratio: 0.6) + Side.allCases.flatMap { side -> [Prop] in
            let s = side.sign, bone = Prop.Anchor.bone(.upperArm.on(side)), axis = chest.act(.forward), pivot = mid[.clavicle.on(side)].p - axis * 0.20
            let a = Prop.Anchor.swing(pivot, to: .on(bone, V3(s * 0.115, -0.24, 0)), axis: axis), r: Float = 0.27
            return [.box(V3(0.05, 0.20, 0.13), at: V3(s * 0.085, -0.22, 0), round: 0.02, .pad, on: bone), .tube(0.02, r, at: V3(0, r / 2, 0), turn: .z(90), .frame, on: a), .tube(0.018, 0.20, at: V3(0.10, r, 0), .frame, on: a),
                    .beam(pivot, V3(pivot.x, pivot.y, -0.66), 0.03), .lathe([Prop].head(0.042, 0.06), at: pivot, turn: Prop.along(axis), .metal)]
        } + [.beam(V3(-0.2, 1.05, -0.66), V3(0.2, 1.05, -0.66), 0.026)], yaw: -25, pose)
    }

    /// 反向蝴蝶机：胸口顶住垫子，手和摇臂绕着肩往后打开
    private static var reversePecDeck: Motion {
        let legs = Leg.plant(0.24, 0.30, turn: 25), base = Pose(0.58, 0, lean: 2, legs: legs)
        // 手绕肩走圆弧；肩胛先收，肘弯跟着变一点
        let center = base.shoulder + V3(0, -0.02, 0), r: Float = 0.605
        func pose(_ u: Float) -> Pose {
            let a = lerp(4, 84, u).rad, d = V3(sin(a), 0, cos(a)), h = center + d * r
            return base.with { $0.reach = lerp(0.015, -0.015, ramp(u, 0, 0.7)) }.with(arms: .to(h.x, h.y, h.z, elbow: V3(cos(a), -0.15, -sin(a)), .thumb(.up)))
        }
        let up = V3.up
        let arms = Side.allCases.flatMap { side -> [Prop] in
            let rise: Float = 0.34, pivot = V3(center.x * side.sign, center.y + rise, center.z), a = Prop.Anchor.swing(pivot, to: .grip(side), axis: up)
            return [.tube(0.022, r, at: V3(0, r / 2, 0), turn: .z(90), .frame, on: a), .tube(0.017, rise + 0.08, at: V3(-(rise + 0.08) / 2, r, 0), .metal, on: a), .lathe([Prop].head(0.05, 0.07), at: .zero, .metal, on: a), .beam(pivot + up * 0.05, V3(pivot.x * 0.6, pivot.y + 0.05, 0.80), 0.026)]
        }
        return .sweep(props: .seat(height: 0.46, z: 0) + .stack(at: V3(0, 0, 0.90), height: 1.78, from: .grip(.right), to: .on(.bone(.clavicleR), V3(0.3, 0, 0.6)), ratio: 0.4) + arms
                        + [.box(V3(0.26, 0.42, 0.07), at: V3(0, 0.98, 0.175), turn: .x(2), round: 0.025, .pad), .beam(V3(0, 0.9, 0.19), V3(0, 0.9, 0.82), 0.03), .beam(V3(0, 0.03, 0.05), V3(0, 0.03, 0.85), 0.03)], yaw: -145, pitch: 16, pose)
    }
}

/// 前平举，掌心朝下
private func front(_ raise: Float) -> Arm { .joint(raise, 4, elbow: 10, roll: -80) }
/// 水平外展：肘弯始终朝着合拢的方向，大拇指朝头
private func fly(_ raise: Float, _ plane: Float, elbow: Float) -> Arm { .joint(raise, plane, twist: plane - 90, elbow: elbow, roll: 90) }
