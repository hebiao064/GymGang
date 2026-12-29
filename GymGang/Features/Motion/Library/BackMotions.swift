import simd

private let over = Arm.Grip.thumb(.inward), under = Arm.Grip.thumb(.out), neutral = Arm.Grip.thumb(.forward)

extension MotionLibrary {
    static func back(_ key: String) -> Motion? {
        switch key {
        // MARK: 硬拉
        case "deadlift": return deadlift()
        case "deficit_deadlift": return deadlift(floor: 0.06, props: .box(0.62, 0.06, 0.5, z: 0.03, .plate))
        case "rack_pull":
            // 立柱只放在身前，保护臂往后伸，从斜后方看不会挡住人
            return deadlift(from: 0.55, props: sides { s in
                [.beam(V3(s * 0.52, 0, 0.55), V3(s * 0.52, 1.5, 0.55), 0.03), .beam(V3(s * 0.52, 0.025, -0.3), V3(s * 0.52, 0.025, 0.55), 0.025), .box(V3(0.05, 0.05, 0.75), at: V3(s * 0.52, 0.511, 0.175), .metal)]
            } + [.beam(V3(-0.52, 1.5, 0.55), V3(0.52, 1.5, 0.55), 0.03)])
        case "good_morning":
            // 杠压在上背，跟着躯干走；髋往后推多少由「杠始终在脚掌中间上方」反推
            return LegRig.sweep(down: 1.9, props: .barbell(plate: 0.17), yaw: -140) { u in
                var p = Pose(lerp(0.948, 0.89, u), 0, lean: lerp(3, 74, u), bend: lerp(0, -5, u), neck: lerp(0, -22, u), legs: .plant(0.13, 0, turn: 10))
                p.hip.z = lerp(-0.012, -0.25, u)
                return p.with(arms: LegRig.highBar(p))
            }

        // MARK: 俯身划船
        case "barbell_row":
            return row(Pose(0.84, -0.27, lean: 58, bend: -4, neck: -18, legs: .plant(0.13, 0, turn: 10)), x: 0.29, to: 0.24, gap: 0.135, elbow: V3(0.5, 1, -0.5), props: .barbell(), yaw: -125)
        case "pendlay_row":
            // 躯干几乎水平，每次都从地面起，在地上停一下
            let base = Pose(0.78, -0.42, lean: 82, bend: -4, neck: -20, legs: .plant(0.13, 0, turn: 10)).holding(0.30, 0.22, 0.11, elbow: V3(0.7, 1, -0.4))
            return row(base, x: 0.30, z: 0.11 - base.shoulder.z, to: 0.37, gap: 0.135, elbow: V3(0.7, 1, -0.4), up: 0.75, start: 0.6, props: .barbell(plate: 0.22), yaw: -125)
        case "underhand_row":
            return row(Pose(0.87, -0.20, lean: 45, bend: -4, neck: -14, legs: .plant(0.12, 0, turn: 10)), x: 0.20, to: 0.17, gap: 0.135, elbow: V3(0.1, 1, -0.8), under, props: .barbell(), yaw: -125)
        case "smith_row":
            let base = Pose(0.89, -0.21, lean: 58, bend: -4, neck: -18, legs: .plant(0.13, 0, turn: 10)), z = base.torso(0.27, 0.135).z
            return row(base, x: 0.29, z: z - base.shoulder.z, to: 0.27, gap: 0.135, elbow: V3(0.5, 1, -0.5), props: .smith(z: z), yaw: -125)
        case "db_row": return dbRow
        case "chest_supported_row":
            let base = Pose(0.74, -0.28, lean: 52, neck: -12, legs: .plant(0.16, -0.90, turn: 6, heel: 34)), top = base.torso(0.50, 0.11), low = base.torso(-0.08, 0.11)
            return row(base, x: 0.20, to: 0.20, gap: 0.05, topX: 0.29, elbow: V3(0.4, 1, -0.6), neutral, props: .dumbbells() + [inclinePad(top, angle: 38, length: 0.60)]
                + stand([V3(0, 0.03, low.z), V3(0, 0.03, top.z - 0.1)]) + [.beam(V3(0, 0.03, top.z - 0.1), top + V3(0, -0.12, -0.1), 0.025), .beam(V3(0, 0.03, low.z), low + V3(0, -0.07, 0), 0.025)], yaw: -120)
        case "t_bar_row":
            // 杠的一端固定在身后地上，从两腿之间穿过
            return tBarRow(Pose(0.80, -0.26, lean: 52, bend: -4, neck: -16, legs: .plant(0.21, 0, turn: 16)), pivot: V3(0, 0.07, -1.55), x: 0.065, to: 0.22, gap: 0.23, elbow: V3(0.6, 1, -0.5), neutral, props: .dHandle(.left) + .dHandle(.right))
        case "chest_supported_t_bar":
            let base = Pose(1.0, -0.22, lean: 50, neck: -14, legs: .plant(0.15, -0.40, y: 0.12, turn: 8)), top = base.torso(0.50, 0.12)
            return tBarRow(base, pivot: V3(0, 0.07, -1.3), x: 0.27, to: 0.25, gap: 0.23, elbow: V3(0.6, 1, -0.5), over, props: .handle(0.66) + .box(0.6, 0.12, 0.42, z: -0.33)
                + [inclinePad(top, angle: 40, length: 0.34, width: 0.24)] + sides { [.beam(top + V3($0 * 0.10, -0.12, -0.10), V3($0 * 0.26, 0.03, 0.75), 0.022)] } + [.beam(V3(-0.3, 0.03, 0.75), V3(0.3, 0.03, 0.75))])

        // MARK: 坐姿划船
        case "seated_row":
            // 去程先坐直、收肩胛，再拉肘
            let legs = Leg.ankle(0.11, 0.30, 0.79, pitch: 68, knee: .up), y: Float = 0.80
            let end = Pose(0.47, 0, lean: -4, bend: -4, reach: -0.03, legs: legs), stop = end.torso(0.19, 0.20)
            let far = straightAhead(Pose(0.47, 0, lean: 10, bend: 5, reach: 0.035, legs: legs), 0.052, y).z
            return .sweep(props: .cable(0, 0.78, 1.30, to: .on(.hands, V3(0, 0, 0.10)), column: 1.5) + vHandle(V3(0, 0, 0.10)) + .box(0.34, 0.35, 0.5, z: -0.05, .pad)
                          + [.box(V3(0.46, 0.32, 0.03), at: V3(0, 0.31, 0.915), turn: .x(22), .plate), .beam(V3(0, 0.04, 0.1), V3(0, 0.04, 1.35), 0.035)], yaw: -115) { u in
                let trunk = ramp(u, 0, 0.7)
                return Pose(0.47, 0, lean: lerp(10, -4, trunk), bend: lerp(5, -4, trunk), neck: lerp(-4, 2, trunk), reach: lerp(0.035, -0.03, trunk), legs: legs)
                    .with(arms: .to(0.052, lerp(y, stop.y, u), lerp(far, stop.z, u), elbow: V3(0.7, -0.6, -1), .thumb(.up)))
            }
        case "single_arm_cable_row":
            // 前后脚站稳，躯干不转
            let base = Pose(0.88, -0.05, lean: 14, neck: -6, arms: .to(0.24, 0.93, 0.02, elbow: V3(1, 0, -0.6), .thumb(.forward)), legs: .plant(0.12, 0.26, turn: 8), rightLeg: .plant(0.14, -0.34, turn: 18, heel: 18))
            let low = base.with { $0.twist = 5; $0.reach = 0.02 }, up = base.with { $0.twist = -3; $0.reach = -0.025 }, end = up.torso(0.16, 0.02)
            return .rep(low.with { $0.arms[1] = straightAhead(low, 0.19, 1.05, .right).arm }, up.with { $0.arms[1] = .to(0.27, end.y, end.z, elbow: V3(0.15, -0.3, -1), .thumb(.up)) },
                        props: .cable(0, 1.05, 1.15, to: .grip(.right)) + .dHandle(.right), yaw: -110)
        case "machine_row":
            // 把手的摇臂从座位下面的转轴往上接，跟着手一起转
            return machineRow(x: 0.31, y: 0.90, pull: V3(0, 0.90, 0.10), pivot: -0.84, elbow: V3(0.7, -0.2, -1), over) { s, swing, a in
                [.tube(0.016, 0.30, at: V3(-s * 0.09, swing.radius, 0), .metal, on: a), .beam(V3(s * 0.46, swing.center.y, swing.center.z), V3(s * 0.31, swing.center.y, swing.center.z), 0.026),
                 .beam(V3(s * 0.31, swing.center.y, swing.center.z), V3(s * 0.31, 0.04, 0.70), 0.026)]   // 转轴在脚的外侧，绕过脚再接到一起
            } extra: { .stack(at: V3(0, 0, 1.02), height: 1.55, from: .world(0, $0.y, $0.z), to: .hands) + [.beam(V3(0, 0.03, 0.1), V3(0, 0.03, 0.95), 0.03), .beam(V3(-0.31, 0.04, 0.70), V3(0.31, 0.04, 0.70), 0.026),
                                                                                                                       // 胸垫的横梁接到横档上，横档两头各用一段短管接到配重架的立柱
                                                                                                                       .beam(V3(0, 0.80, 0.80), V3(0, 0.80, 0.945), 0.025), .beam(V3(-0.19, 0.80, 0.945), V3(0.19, 0.80, 0.945), 0.02)]
                + [Float(-1), 1].map { .beam(V3($0 * 0.175, 0.80, 0.945), V3($0 * 0.175, 0.80, 1.02), 0.016) } }
        case "hammer_row":
            // 两侧摇臂从头顶前方的转轴垂下来，配重片挂在摇臂上
            return machineRow(x: 0.24, y: 0.98, pull: V3(0, 0.96, 0.13), pivot: 0.86, elbow: V3(0.15, -0.3, -1), .thumb(.up)) { s, swing, a in
                [.tube(0.015, 0.20, at: V3(-s * 0.13, swing.radius, 0), .metal, on: a), .plate(0.16, 0.045, at: V3(s * 0.065, swing.radius * 0.72, 0), on: a), .plate(0.115, 0.03, at: V3(s * 0.105, swing.radius * 0.72, 0), .frame, on: a),
                 .beam(V3(s * 0.46, swing.center.y, swing.center.z), V3(0, swing.center.y, swing.center.z), 0.028)]
            } extra: { _ in [.beam(V3(0, 0, 0.82), V3(0, 1.83, 0.62), 0.04), .beam(V3(-0.28, 0.03, 0.82), V3(0.28, 0.03, 0.82), 0.03), .beam(V3(0, 0.03, 0.1), V3(0, 0.03, 0.82), 0.03)] }

        // MARK: 下拉
        case "lat_pulldown":
            return pulldown(0.38, low: V3(0.38, 0.03, 0.15), lean: -12, elbow: V3(0.8, -1, -0.5), props: pulldownStation() + .handle(1.0), yaw: -135)
        case "close_grip_pulldown":
            return pulldown(0.052, low: V3(0.052, -0.03, 0.21), lean: -16, elbow: V3(0.6, -1, -0.4), .thumb(.back), props: pulldownStation(to: .on(.hands, V3(0, 0.10, 0))) + vHandle(V3(0, 0.10, 0)), yaw: -130)
        case "reverse_grip_pulldown":
            return pulldown(0.19, low: V3(0.19, -0.03, 0.155), elbow: V3(0.15, -1, -0.5), high: V3(0.3, -1, 0.5), under, props: pulldownStation() + .handle(0.8), yaw: -130)
        case "single_arm_pulldown":
            // 手从头前上方拉到肩前，肘走在身体侧面，不往背后绕
            let rest = Arm.floor(0.15, 0.08, y: 0.665, elbow: V3(0.8, 0, -0.5), fingers: V3(-0.1, -0.1, 1))
            let m = pulldown(0.20, low: V3(0.27, -0.09, 0.14), lean: -8, elbow: V3(0.5, -1, -0.25), high: V3(0.5, -1, 0.4), .thumb(.back), props: pulldownStation(x: -0.18, to: .grip(.right)) + .dHandle(.right), yaw: -130)
            return m.mapPoses { p, u in p.with { $0.arms[0] = rest; $0.side = lerp(4, -4, u) } }
        case "hammer_pulldown":
            // 转轴在身前高处，两条摇臂各拉一边，配重片挂在摇臂前端
            let y: Float = 1.60, z: Float = 0.86
            return pulldown(0.30, low: V3(0.30, 0.02, 0.12), lean: -8, elbow: V3(0.6, -1, -0.2), .thumb(V3(-0.5, 0, -1)), around: V3(0, y, z), props: thighPadSeat(column: y) + [.beam(V3(-0.42, y, z), V3(0.42, y, z), 0.032)], yaw: -135) { swing in
                sides { s in
                    let c = V3(s * 0.42, y, z), a = Prop.Anchor.swing(c, to: .hands), r = swing.radius
                    return .arm(c, to: .hands, length: r + 0.02) + [.tube(0.015, 0.20, at: V3(-s * 0.08, r, 0), turn: Prop.along(V3(-s, 0, 0)), .metal, on: a),
                                                                    .plate(0.16, 0.045, at: V3(s * 0.065, r * 0.62, 0), on: a), .plate(0.115, 0.03, at: V3(s * 0.105, r * 0.62, 0), .frame, on: a)]
                } + .dHandle(.left) + .dHandle(.right)
            }
        case "straight_arm_pulldown":
            // 胳膊始终接近伸直，手绕着肩走弧线，握距不变
            return .sweep(props: .cable(0, 2.05, 0.72, to: .hands) + .handle(0.6), yaw: -112) { u in
                let base = Pose(0.90, -0.14, lean: lerp(24, 19, u), neck: -10, shrug: lerp(0.025, -0.02, u), legs: .plant(0.12, 0, turn: 10)), a = lerp(-24, 80, u).rad, s = base.shoulder
                return base.with(arms: Arm.to(0.20, s.y - sin(a) * 0.6, s.z + cos(a) * 0.6, elbow: V3(1, 0.2, -0.3), over).straight(14))
            }
        case "band_pull_down":
            // 弹力带挂在横梁上，两手各握一头，拉到肩两侧
            let legs = Leg.joint(-4, out: 6, knee: 92, ankle: -62), hang = V3(0, 2.09, 0.12)
            let up = Pose(0.505, 0, lean: 0, shrug: 0.03, legs: legs)
            let low = Pose(0.505, 0, lean: 0, bend: -6, shrug: -0.02, reach: -0.02, arms: .to(0.36, 0.96, 0.06, elbow: V3(0.6, -1, -0.4), .thumb(V3(-1, 0.35, 0))), legs: legs)
            return .rep(up.with(arms: up.reaching(0.24, 0.12, up: true, elbow: V3(1, 0, 0.3), .thumb(V3(-0.8, 0.6, 0)))), low, props: .pullUpBar(y: 2.1, z: 0.12, width: 1.1) + sides { s in
                let side: Side = s > 0 ? .left : .right
                return .band(.world(hang.x, hang.y, hang.z), .on(.grip(side), V3(0, 0, 0.045))) + [.link(.on(.grip(side), V3(0, 0, 0.045)), .on(.grip(side), V3(0, 0, -0.07)), 0.012)]
            }, yaw: -135)

        // MARK: 引体
        case "pull_up": return pullUp(0.31, elbow: V3(1, -0.7, -0.2), yaw: -140)
        case "chin_up": return pullUp(0.18, elbow: V3(0.3, -1, 0.2), high: V3(0.2, -0.3, 1), under, yaw: -130)
        case "neutral_pull_up":
            return pullUp(0.20, elbow: V3(0.4, -1, 0), high: V3(0.6, -0.2, 0.8), .thumb(.back), bar: .pullUpBar(y: barY, z: 0.26) + sides { [.tube(0.016, 0.34, at: V3($0 * 0.20, barY, 0.09), turn: .y(90), .metal)] }, yaw: -112, pitch: 4)
        case "assisted_pull_up": return assistedPullUp
        case "muscle_up": return muscleUp
        case "inverted_row": return invertedRow

        // MARK: 伸展
        case "back_extension": return backExtension
        case "back_extension_machine":
            // 靠垫装在腰侧转轴的摇臂上，跟着上背走圆弧
            let base = Pose(0.62, 0, legs: .plant(0.14, 0.44, y: 0.08, turn: 6)), pivot = V3(0, 0.70, 0)
            return .sweep(props: .seat(height: 0.50) + .roller(on: .chest, at: V3(0, 0.17, -0.155), length: 0.40, radius: 0.055) + sides { s in
                [.link(.world(s * 0.25, pivot.y, 0), .on(.bone(.chest), V3(s * 0.25, 0.17, -0.155)), 0.02, .frame), .lathe([Prop].head(0.045, 0.05), at: V3(s * 0.25, pivot.y, 0), .metal),
                 .beam(V3(s * 0.25, pivot.y, 0), V3(s * 0.25, 0.03, -0.12)), .beam(V3(s * 0.25, 0.03, -0.12), V3(s * 0.25, 0.03, -0.72))]
            } + .stack(at: V3(0, 0, -0.80), height: 1.5, from: .world(0, 0.95, -0.72), to: .on(.bone(.chest), V3(0, 0.17, -0.155)), ratio: 0.5) + .box(0.5, 0.08, 0.36, z: 0.48), yaw: -120) { u in
                // 上背到转轴的距离不变，髋跟着微调
                let p = base.with { $0.lean = lerp(38, -20, u); $0.bend = lerp(12, -4, u) }, c = Skeleton(p)[.chest].point(V3(0, 0.17, -0.155)), d = c - pivot
                return p.with { $0.hip += V3(0, d.y, d.z) * (0.375 / simd_length(d) - 1); $0.arms = [hugLeft, hugRight] }
            }
        case "superman":
            let low = Pose(0.12, 0, lean: 90, neck: -10, arms: .joint(172, 20, elbow: 8, roll: -90, open: true), legs: .joint(3, out: 4, ankle: -60))
            let up = low.with { $0.bend = -25; $0.lean = 87; $0.neck = -12; $0.shrug = 0.02 }.with(legs: .joint(-16, out: 4, ankle: -60)).with(arms: .joint(178, 20, elbow: 6, roll: -90, open: true))
            return .rep(low, up, top: 1.2, yaw: -70, pitch: 16)
        default: return nil
        }
    }

    // MARK: - 硬拉

    /// 先伸膝把杠拉过膝盖（这时小腿已经竖直，杠才能贴着腿直线上去），再伸髋站直。胳膊始终是一根绳子。
    /// floor：脚踩的高度；from：杠从多高起
    private static func deadlift(floor f: Float = 0, from: Float = 0.22, props: [Prop] = []) -> Motion {
        let x: Float = 0.265, legs = Leg.plant(0.11, 0, y: f, turn: 7), stand = Pose(0.949 + f, -0.005, lean: -1, legs: legs)
        let low: Float = 0.22, knee = f + 0.55, top = stand.with(arms: stand.reaching(x, 0.125, bend: 5)).gripHeight
        func pose(_ u: Float) -> Pose {
            let y = lerp(from, top, u), at = [low, knee, lerp(knee, top, 0.45), top]
            return Pose(1, track(y, [-0.33 - f * 0.6, -0.27, -0.16, -0.005], at: at), lean: track(y, [68, 48, 25, -1], at: at), bend: track(y, [-5 + f * 180, -4 + f * 60, 0], at: [low, knee, top]), neck: track(y, [-20, -16, 0], at: [low, knee, top]), legs: legs)
                .holding(x, y, track(y, [0.118, 0.125, 0.128], at: [low, knee, top]), bend: 5).with { $0.arms = both($0.arms[0].straight(5)) }
        }
        let long = from < 0.3
        return .sweep(out: long ? 1.35 : 1.0, back: long ? 1.9 : 1.4, start: 0.45, end: 0.5, n: 7, props: .barbell(plate: 0.22) + props, yaw: -128, pose)
    }

    // MARK: 划船

    /// 躯干固定，双手从肩下方伸直处拉到躯干上离髋 s 米的位置。x、z：伸直时手的位置，z 相对肩；gap：握点离脊柱线多远
    private static func rowPoses(_ base: Pose, x: Float, z: Float = 0, to s: Float, gap: Float, topX: Float? = nil, elbow: V3, _ grip: Arm.Grip) -> (Pose, Pose) {
        let end = base.torso(s, gap), low = base.with { $0.reach = 0.025; $0.shrug = 0.01 }, up = base.with { $0.reach = -0.03; $0.lean -= 1.5 }
        return (low.with(arms: low.reaching(x, base.shoulder.z + z, elbow: elbow, grip)), up.with(arms: .to(topX ?? x, end.y, end.z, elbow: elbow, grip)))
    }
    private static func row(_ base: Pose, x: Float, z: Float = 0, to s: Float, gap: Float, topX: Float? = nil, elbow: V3, _ grip: Arm.Grip = over, up: Float = 0.9, start: Float = 0.2, props: [Prop], yaw: Float) -> Motion {
        let (a, b) = rowPoses(base, x: x, z: z, to: s, gap: gap, topX: topX, elbow: elbow, grip)
        return .rep(a, b, up: up, bottom: start, props: props, yaw: yaw)
    }
    /// 右手拉，左手左膝撑在凳上
    private static var dbRow: Motion {
        let base = Pose(0.91, -0.42, x: -0.10, lean: 83, bend: -3, neck: -10, arms: .floor(0.05, 0.17, y: 0.44, elbow: V3(0.3, 0, -1)), legs: .ankle(0.01, 0.55, -0.78, pitch: -165, knee: V3(0, -1, 0.4)), rightLeg: .plant(0.32, -0.42, turn: 12))
        let low = base.with { $0.twist = 5 }, up = base.with { $0.twist = -4 }, end = up.torso(0.18, 0.11)
        // 手离身体远一点，哑铃才不会蹭到大腿
        func arm(_ x: Float, _ y: Float, _ z: Float) -> Arm { .to(x, y, z, elbow: V3(0.25, 1, -0.6), neutral) }
        let hang = Pose.fit(7, 0.10...0.50, { $0.elbowAngle(.right) }) { y in low.with { $0.arms[1] = arm(0.33, y, 0.06).scapula(reach: 0.025) } }
        return .rep(hang, up.with { $0.arms[1] = arm(0.355, end.y, end.z).scapula(reach: -0.03) }, props: .dumbbell(.right) + .bench(z: -0.02), yaw: -100)
    }
    /// T 杠：从身后地面的转轴到两手，再往前伸出一截挂配重片。手和杠走同一段圆弧
    private static func tBarRow(_ base: Pose, pivot: V3, x: Float, to s: Float, gap: Float, elbow: V3, _ grip: Arm.Grip, props: [Prop]) -> Motion {
        let (a, b) = rowPoses(base, x: x, to: s, gap: gap, elbow: elbow, grip), swing = Swing(Skeleton(a).gripCenter, Skeleton(b).gripCenter, around: pivot), r = swing.radius, bar = Prop.Anchor.swing(pivot, to: .hands)
        let load: [Prop] = [.box(V3(0.16, 0.1, 0.16), at: V3(0, 0.05, pivot.z), .frame), .tube(0.018, r + 0.10, at: V3(0, (r + 0.10) / 2, 0), turn: .z(90), .metal, on: bar), .tube(0.025, 0.32, at: V3(0, r + 0.25, 0), turn: .z(90), .metal, on: bar),
                            .plate(0.16, 0.05, at: V3(0, r + 0.28, 0), turn: .z(90), on: bar), .plate(0.12, 0.03, at: V3(0, r + 0.325, 0), turn: .z(90), .frame, on: bar)]
        return .sweep(props: load + props, yaw: -120) { u in
            let h = swing.at(u)
            return Pose.mix(a, b, u).with(arms: .to(x, h.y, h.z, elbow: elbow, grip))
        }
    }
    /// 双手（或单手）往前几乎伸直，够到高 y 的把手
    private static func straightAhead(_ p: Pose, _ x: Float, _ y: Float, _ side: Side = .left, elbow: V3 = V3(0.3, -1, 0), _ grip: Arm.Grip = .thumb(.up)) -> (arm: Arm, z: Float) {
        let s = Skeleton(p)[.clavicle.on(side)].p
        func arm(_ z: Float) -> Arm { .to(x, y, z, elbow: elbow, grip) }
        let q = Pose.fit(8, s.z + 0.3...s.z + 0.66, { $0.elbowAngle(side) }) { z in p.with { $0.arms[side.rawValue] = arm(z) } }
        return (q.arms[side.rawValue], Skeleton(q).grip(side).p.z)
    }
    /// 坐着、胸口顶着垫子划船。pull：拉到底时手的位置；pivot：转轴离把手轨迹多远（正数在上方）。parts 给出装在摇臂上的零件
    private static func machineRow(x: Float, y: Float, pull end: V3, pivot: Float, elbow: V3, _ grip: Arm.Grip, parts: (Float, Swing, Prop.Anchor) -> [Prop], extra: (V3) -> [Prop]) -> Motion {
        let base = Pose(0.59, 0, lean: 3, legs: .plant(0.17, 0.38, turn: 10)), low = base.with { $0.reach = 0.03 }
        let from = V3(0, y, straightAhead(low, x, y, elbow: elbow, grip).z), swing = Swing(from, end, pivot: -pivot), c = base.torso(0.37, 0.165)
        return .sweep(props: .seat(height: 0.47) + [.box(V3(0.24, 0.32, 0.07), at: c, turn: .x(base.lean), round: 0.025, .pad), .beam(c + V3(0, -0.05, 0.03), V3(0, 0.80, 0.80), 0.025)] + sides { s in
            let p = V3(s * 0.40, swing.center.y, swing.center.z), a = Prop.Anchor.swing(p, to: .hands)
            return .arm(p, to: .hands, length: swing.radius + 0.02) + parts(s, swing, a)
        } + (grip.isPronated ? [] : .dHandle(.left) + .dHandle(.right)) + extra(from), yaw: -120) { u in
            let h = swing.at(u)
            return base.with { $0.reach = lerp(0.03, -0.03, min(1, u * 1.3)) }.with(arms: .to(x, h.y, h.z, elbow: elbow, grip))
        }
    }

    // MARK: 下拉、引体

    /// 高位下拉的座位和立柱。pulley：滑轮前后位置
    private static func pulldownStation(pulley z: Float = 0.12, x: Float = 0, to end: Prop.End = .hands) -> [Prop] {
        var end = end, strap: [Prop] = []
        let p = V3(x, 2.08, z)
        if case let .on(.grip(side), _) = end {
            let a = Prop.Anchor.pulled(side, p)
            strap = [.pipe([V3(0, 0, 0.062), V3(0, 0.055, 0.050), V3(0, 0.105, 0), V3(0, 0.055, -0.050), V3(0, 0, -0.062)], 0.0055, .metal, on: a)]
            end = .on(a, V3(0, 0.105, 0))
        }
        return .seat(height: 0.47) + thighPad + .stack(at: V3(0, 0, 0.86), height: 2.12, from: .world(p.x, p.y, p.z), to: end)
            + [.beam(V3(x, 2.15, z - 0.04), V3(0, 2.15, 0.84), 0.028), .link(.world(p.x, p.y, p.z), end)] + .pulley(at: p) + strap
    }
    private static var thighPad: [Prop] { [.tube(0.055, 0.44, at: V3(0, 0.725, 0.27), .pad), .beam(V3(0, 0.725, 0.27), V3(0, 0.725, 0.80), 0.025)] }
    private static func thighPadSeat(column h: Float) -> [Prop] {
        .seat(height: 0.47) + thighPad + [.box(V3(0.10, h, 0.10), at: V3(0, h / 2, 0.86), round: 0.02, .frame), .beam(V3(-0.28, 0.03, 0.86), V3(0.28, 0.03, 0.86), 0.03), .beam(V3(0, 0.03, 0), V3(0, 0.03, 0.86), 0.03)]
    }
    /// low：拉到底时手相对两肩中点的位置。先沉肩、挺胸，再拉肘。around 不为空时手绕着这根轴走
    private static func pulldown(_ x: Float, low: V3, lean: Float = -15, elbow: V3, high: V3 = V3(1, -0.4, 0.3), _ grip: Arm.Grip = over, around: V3? = nil, props: [Prop], yaw: Float, machine: (Swing) -> [Prop] = { _ in [] }) -> Motion {
        func seat(_ t: Float) -> Pose { Pose(0.59, 0, lean: lerp(-5, lean, t), bend: lerp(0, -8, t), neck: lerp(0, 4, t), shrug: lerp(0.03, -0.015, t), reach: lerp(0, -0.02, t), legs: .plant(0.14, 0.36, turn: 8)) }
        let start = seat(0), top = Skeleton(start.with(arms: start.reaching(x, 0.12, up: true, elbow: high, bend: 9, grip))).gripCenter, end = seat(1).torso(0.485 + low.y, low.z)
        // 绕轴走时，底部的前后位置由半径定
        let swing = around.map { c in Swing(top, V3(0, end.y, c.z - ((top.y - c.y) * (top.y - c.y) + (top.z - c.z) * (top.z - c.z) - (end.y - c.y) * (end.y - c.y)).squareRoot()), around: c) }
        return .sweep(props: props + (swing.map(machine) ?? []), yaw: yaw) { u in
            let p = swing?.at(u) ?? V3(0, lerp(top.y, end.y, u), lerp(top.z, end.z, u * u * (2 - u)))
            return seat(ramp(u, 0, 0.75)).with(arms: .to(lerp(x, low.x, u), p.y, p.z, elbow: lerp(high, elbow, min(1, u * 1.6)), grip))
        }
    }
    /// V 形对握把手，knot 是绳子接的地方
    private static func vHandle(_ knot: V3) -> [Prop] {
        .dHandle(.left) + .dHandle(.right) + sides { s in
            let g = Prop.Anchor.grip(s > 0 ? .left : .right)
            return [.link(.on(g, V3(0, 0, 0.058)), .on(.hands, knot), 0.008, .metal), .link(.on(g, V3(0, 0, -0.058)), .on(.hands, knot), 0.008, .metal)]
        }
    }

    private static let barY: Float = 2.17
    /// 引体：从悬垂拉到下巴过杠。先沉肩，再拉肘；胸口向杠靠，身体略往后仰
    private static func pullUp(_ x: Float, lift: Float = 0.10, back: Float = 0.13, elbow: V3, high: V3 = V3(1, -0.4, 0.3), _ grip: Arm.Grip = over, legs: @escaping (Float) -> Leg = { .joint(lerp(4, 10, $0), knee: lerp(56, 64, $0), ankle: -25) }, bar: [Prop]? = nil, yaw: Float, pitch: Float = 10) -> Motion {
        func body(_ u: Float) -> Pose {
            let t = ramp(u, 0, 0.8)
            return Pose(1, 0, lean: lerp(0, -10, t), bend: lerp(0, -9, t), neck: lerp(2, -6, t), shrug: lerp(0.04, -0.02, ramp(u, 0, 0.5)), reach: lerp(0, -0.02, t), legs: legs(u))
        }
        let hang = body(0).pinned(.clavicle, y: 1.5, z: -0.02).holding(x, barY, 0, below: true, elbow: high, grip).shoulder
        return .sweep(out: 1.15, back: 1.75, start: 0.3, props: bar ?? .pullUpBar(y: barY), yaw: yaw, pitch: pitch) { u in
            body(u).with(arms: .to(x, barY, 0, elbow: lerp(high, elbow, min(1, u * 1.6)), grip)).pinned(.clavicle, y: lerp(hang.y, barY - lift, u), z: lerp(hang.z, -back, ramp(u, 0, 1)))
        }
    }
    /// 膝盖跪在沿立柱上下走的垫子上
    private static var assistedPullUp: Motion {
        // 小腿保持水平：躯干后仰多少，屈髋屈膝跟着补多少
        let shin = Prop.Anchor.bone(.shin), pad = V3(-Body.hipHalf, -0.16, 0.085)
        let machine: [Prop] = .pullUpBar(y: barY) + [.box(V3(0.42, 0.36, 0.06), at: pad, round: 0.025, .pad, on: shin), .box(V3(0.07, 0.05, 0.40), at: pad + V3(0, 0.30, 0.05), turn: .x(90), .frame, on: shin),
                                                     .beam(V3(0, 0.03, 0.44), V3(0, 1.75, 0.44), 0.022, .metal), .box(V3(0.36, 0.04, 0.30), at: V3(0, 0.02, 0.46), .frame)]
            + .stack(at: V3(0, 0, 0.72), height: 1.75, from: .on(.bone(.knee), .zero), to: .world(0.095, 2.4, 0), ratio: 1)
        return pullUp(0.31, elbow: V3(1, -0.7, -0.2), legs: { u in let lean = lerp(0, -10, ramp(u, 0, 0.8)), flex = lerp(6, 2, u); return .joint(flex, knee: 90 + flex - lean, ankle: -45) }, bar: machine, yaw: -130)
    }

    // MARK: 伸展

    /// 山羊挺身：腿和垫子成 45 度固定不动，只在髋部折叠
    private static var backExtension: Motion {
        let ankle = V3(0.10, 0.36, -0.60), hip = V3(0, ankle.y, ankle.z) + Quat.x(45).act(V3(0, 0.866, 0))
        // 膝盖朝前下方（垫子那边），大腿的朝向才不会在途中翻面
        func pose(_ lean: Float, _ bend: Float, _ neck: Float) -> Pose { Pose(hip.y, hip.z, lean: lean, bend: bend, neck: neck, arms: hugLeft, right: hugRight, legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: -40, knee: V3(0, -1, 1))) }
        func along(_ up: Float, _ front: Float) -> V3 { V3(0, ankle.y, ankle.z) + Quat.x(45).act(V3(0, up, front)) }
        let pad = along(0.655, 0.128), plate = along(-0.10, 0.06)
        return .rep(pose(122, 14, 4), pose(45, 0, 0), up: 1.1, down: 1.8, props: [.box(V3(0.34, 0.08, 0.26), at: pad, turn: .x(-45), round: 0.025, .pad), .box(V3(0.42, 0.025, 0.28), at: plate, turn: .x(42), .frame), .tube(0.045, 0.40, at: along(0.07, -0.095), .pad)]
                    + stand([V3(0, 0.03, plate.z), V3(0, 0.03, pad.z)]) + [.beam(pad, V3(0, 0.03, pad.z), 0.03), .beam(plate, pad, 0.025), .beam(plate, V3(0, 0.03, plate.z), 0.03)], yaw: -110)
    }

    /// 双力臂：摆动 → 爆发上拉 → 翻腕到杠上 → 撑直，再原路放下
    private static var muscleUp: Motion {
        let y = barY + 0.06
        /// 由肩的位置反推髋
        func pose(shoulder h: Float, _ z: Float, lean: Float, bend: Float = 0, neck: Float = 0, elbow: V3, legs: Leg) -> Pose {
            Pose(1, 0, lean: lean, bend: bend, neck: neck, arms: .to(0.25, y, 0, elbow: elbow, over), legs: legs).pinned(.clavicle, y: y + h, z: z)
        }
        let hang = pose(shoulder: -0.615, -0.10, lean: 10, bend: -12, elbow: V3(1, 0, 0.3), legs: .joint(-14, knee: 34, ankle: -30))
        let swing = pose(shoulder: -0.590, -0.17, lean: -22, bend: 8, elbow: V3(1, -0.3, 0.3), legs: .joint(18, knee: 14, ankle: -30))
        let high = pose(shoulder: 0.10, -0.24, lean: -14, bend: 6, elbow: V3(0.8, -1, -0.3), legs: .joint(30, knee: 30, ankle: -30))
        let flip = pose(shoulder: 0.24, 0.00, lean: 36, bend: 12, neck: -10, elbow: V3(0.5, 0.5, -1), legs: .joint(34, knee: 30, ankle: -30))
        let top = pose(shoulder: 0.625, 0.045, lean: 13, elbow: V3(0.3, 0, -1), legs: .joint(-2, knee: 14, ankle: -30))
        // 下放时先过两个中间姿势再到悬垂
        let lower = pose(shoulder: -0.28, -0.24, lean: -8, elbow: V3(1, -0.7, 0), legs: .joint(12, knee: 30, ankle: -30))
        let settle = pose(shoulder: -0.585, -0.13, lean: 2, bend: -6, elbow: V3(1, 0, 0.3), legs: .joint(-4, knee: 34, ankle: -30))
        return Motion([.init(hang, move: 0.55, effort: 0.3), .init(swing, move: 0.45, effort: 0.5), .init(high, move: 0.42, effort: 1), .init(flip, move: 0.55, effort: 1), .init(top, move: 0.8, hold: 0.45, effort: 0.7), .init(flip, move: 0.6, effort: 0.8),
                       .init(high, move: 0.45, effort: 0.7), .init(lower, move: 0.45, effort: 0.5), .init(settle, move: 0.4, effort: 0.3)], props: .pullUpBar(y: y, width: 1.7), yaw: -118, smooth: true, cover: 3)
    }

    /// 反向划船：身体绷直，以脚跟为支点转动
    private static var invertedRow: Motion {
        let heel = V3(0.09, 0.09, 0.75), bar = V3(0.30, 0.92, -0.24), leg: Float = 0.862
        func pose(_ angle: Float, _ u: Float) -> Pose {
            let d = Quat.x(angle).act(.back), hip = V3(0, heel.y, heel.z) + d * leg
            return Pose(hip.y, hip.z, lean: angle - 90, neck: 6, shrug: lerp(0.01, -0.01, u), reach: lerp(0.02, -0.03, min(1, u * 1.4)), arms: .to(bar.x, bar.y, bar.z, elbow: V3(0.9, -1, 0.1), over), legs: .ankle(heel.x, heel.y, heel.z, pitch: 74, knee: .up))
        }
        let low = Pose.fit(8, 4...30) { pose($0, 0) }.lean + 90
        return .sweep(props: .pullUpBar(y: bar.y, z: bar.z, width: 1.9), yaw: -140, pitch: 3) { u in pose(lerp(low, 34, u), u) }
    }
}

private extension Skeleton {
    var gripCenter: V3 { (grip(.left).p + grip(.right).p) / 2 }
}
private extension Pose {
    var gripHeight: Float { Skeleton(self).grip(.left).p.y }
}
private extension Arm.Grip {
    var isPronated: Bool { if case let .thumb(v) = self { v.x < -0.5 } else { false } }
}

/// 双手抱胸，右臂压在左臂外面
private let hugLeft = hug(-0.08, 0.155), hugRight = hug(-0.10, 0.225)
private func hug(_ y: Float, _ z: Float) -> Arm { Arm(reach: .to(V3(-0.09, y, z), elbow: V3(0.8, -1, 0.7), .chest), grip: .roll(0), wrist: 28, open: true) }
/// 从低到高往 +Z 方向升起的斜垫，人趴在上面。top：垫面上端
private func inclinePad(_ top: V3, angle: Float, length: Float, width: Float = 0.28) -> Prop {
    let q = Quat.x(-angle)
    return .box(V3(width, 0.07, length), at: top + q.act(V3(0, -0.035, -length / 2)), turn: q, round: 0.025, .pad)
}
/// 贴地的工字底架，两头各一根横管
private func stand(_ ends: [V3]) -> [Prop] { [.beam(ends[0], ends[1], 0.028)] + ends.map { .beam(V3(-0.22, 0.025, $0.z), V3(0.22, 0.025, $0.z), 0.025) } }
