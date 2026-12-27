import simd

// 胳膊要伸直的时候，都是先定躯干角度，再由握点反推身体或手放在哪，这样手刚好够到、胳膊也刚好伸直。
private let over = Arm.Grip.thumb(.inward), under = Arm.Grip.thumb(.out), neutral = Arm.Grip.thumb(.forward)

private extension Pose {
    var shoulder: V3 { Skeleton(self)[.clavicle].p }
    /// 躯干前表面附近的一点：从髋往头 s 米，离脊柱线往前 d 米
    func torso(_ s: Float, _ d: Float) -> V3 { Skeleton(self)[.chest].point(V3(0, s - Body.lumbarY - Body.chestY, d)) }
    func arms(_ arm: Arm, right: Arm? = nil) -> Pose { with { $0.arms = [arm, right ?? arm] } }
    /// 胳膊伸直时，肩和握点的高度差
    private func drop(_ dx: Float, _ dz: Float) -> Float { (0.633 * 0.633 - dx * dx - dz * dz).squareRoot() }
    /// 身体不动，手伸直到 (x, z)。up：手在肩的上方
    func reaching(_ x: Float, _ z: Float, up: Bool = false, elbow: V3 = V3(0.4, 0, -1), _ grip: Arm.Grip = over) -> Arm {
        let s = shoulder, d = drop(x - s.x, z - s.z)
        return .to(x, s.y + (up ? d : -d), z, elbow: elbow, grip)
    }
    /// 握点不动，整个人上下挪到胳膊刚好伸直。below：人吊在握点下面
    func holding(_ x: Float, _ y: Float, _ z: Float, below: Bool = false, elbow: V3 = V3(0.4, 0, -1), _ grip: Arm.Grip = over) -> Pose {
        let s = shoulder, d = drop(x - s.x, z - s.z)
        return arms(.to(x, y, z, elbow: elbow, grip)).with { $0.hip.y += y + (below ? -d : d) - s.y }
    }
}

// MARK: - 硬拉、划船

/// 硬拉的几个阶段：先伸膝把杠拉过膝盖（这时小腿已经竖直，杠才能贴着腿直线上去），再伸髋站直。floor：脚踩的高度
private func deadlift(floor: Float = 0) -> [Pose] {
    let legs = Leg.plant(0.11, 0, y: floor, turn: 7)
    let low = Pose(0.6, -0.33 - floor * 0.6, lean: 68 + floor * 50, bend: -4, neck: -20, legs: legs).holding(0.265, 0.22, 0.12)
    let knee = Pose(0.8, -0.27, lean: 48, bend: -4, neck: -16, legs: legs).holding(0.265, floor + 0.55, 0.125)
    let top = Pose(0.945 + floor, -0.01, lean: -1, legs: legs)
    // 伸髋时肩走弧线，中间补一个姿势，胳膊才一直是直的
    let hip = Pose.mix(knee, top, 0.5)
    return [low, knee, hip.arms(hip.reaching(0.265, 0.125)), top.arms(top.reaching(0.265, 0.125))]
}
/// 连续经过几个姿势到顶，再原路返回
private func through(_ p: [Pose], up: Float = 1.6, down: Float = 1.9, props: [Prop], yaw: Float, pitch: Float = 10) -> Motion {
    let n = Float(p.count - 1)
    let rise = p.enumerated().map { Motion.Key($1, move: ($0 == p.count - 1 ? down : up) / n, hold: $0 == 0 || $0 == p.count - 1 ? 0.4 : 0) }
    return Motion(rise + p.dropFirst().dropLast().reversed().map { Motion.Key($0, move: down / n) }, props: props, yaw: yaw, pitch: pitch, smooth: true)
}
/// 躯干固定，双手从肩下方伸直处拉到躯干上离髋 s 米的位置。x、z：伸直时手的位置，z 相对肩
private func row(_ base: Pose, x: Float, z: Float = 0, to s: Float, gap: Float = 0.15, topX: Float? = nil, elbow: V3, _ grip: Arm.Grip = over) -> (Pose, Pose) {
    let end = base.torso(s, gap)
    let low = base.with { $0.reach = 0.02; $0.shrug = 0.01 }
    return (low.arms(low.reaching(x, base.shoulder.z + z, elbow: elbow, grip)), base.with { $0.reach = -0.03 }.arms(.to(topX ?? x, end.y, end.z, elbow: elbow, grip)))
}
/// 从低到高往 +Z 方向升起的斜垫，人趴在上面。top：垫面上端
private func inclinePad(_ top: V3, angle: Float, length: Float, width: Float = 0.28) -> Prop {
    let q = Quat.x(-angle)
    return .box(V3(width, 0.07, length), at: top + q.act(V3(0, -0.035, -length / 2)), turn: q, round: 0.025, .pad)
}

// MARK: - 下拉、引体

/// 高位下拉的座位和立柱。pulley：滑轮前后位置
private func pulldownStation(pulley z: Float = 0.12, x: Float = 0, to end: Prop.End = .hands) -> [Prop] {
    thighPadSeat(column: 2.14) + [.beam(V3(x, 2.1, z), V3(0, 2.1, 0.82), 0.03), .tube(0.045, 0.03, at: V3(x, 2.05, z), .metal), .link(.world(x, 2.05, z), end)]
}
private func thighPadSeat(column h: Float) -> [Prop] {
    .seat(height: 0.47) + [.box(V3(0.14, h, 0.14), at: V3(0, h / 2, 0.82), round: 0.02, .frame), .tube(0.055, 0.44, at: V3(0, 0.725, 0.27), .pad), .beam(V3(0, 0.725, 0.27), V3(0, 0.725, 0.8), 0.025)]
}
private let pulldownSeat = Pose(0.59, 0, lean: -5, shrug: 0.03, legs: .plant(0.14, 0.36, turn: 8))
/// low：拉到底时手相对两肩中点的位置
private func pulldown(_ x: Float, low: V3, lean: Float = -15, elbow: V3, _ grip: Arm.Grip = over) -> (Pose, Pose) {
    let end = pulldownSeat.with { $0.lean = lean; $0.bend = -8; $0.shrug = -0.015; $0.reach = -0.02; $0.neck = 4 }
    let p = end.torso(0.485 + low.y, low.z)
    return (pulldownSeat.arms(pulldownSeat.reaching(x, 0.12, up: true, elbow: V3(1, 0, 0.3), grip)), end.arms(.to(low.x, p.y, p.z, elbow: elbow, grip)))
}
/// V 形对握把手
private let vHandle: [Prop] = .dHandle(.left) + .dHandle(.right) + [.link(.grip(.left), .on(.hands, V3(0, 0.10, 0)), 0.009, .metal), .link(.grip(.right), .on(.hands, V3(0, 0.10, 0)), 0.009, .metal)]

private let barY: Float = 2.14
/// 引体：从悬垂拉到下巴过杠。lift：顶点时肩在杠下方多少
private func pullUp(_ x: Float, z: Float = 0, lift: Float = 0.10, back: Float = 0.13, elbow: V3, _ grip: Arm.Grip = over, legs: Leg = .joint(6, knee: 60, ankle: -25), topLegs: Leg? = nil) -> (Pose, Pose) {
    let low = Pose(1, z - 0.02, lean: 0, shrug: 0.04, legs: legs).holding(x, barY, z, below: true, elbow: V3(1, 0, 0.3), grip)
    var up = Pose(1.5, 0, lean: -10, bend: -10, neck: -6, shrug: -0.02, reach: -0.02, legs: topLegs ?? legs).arms(.to(x, barY, z, elbow: elbow, grip))
    up.hip += V3(0, barY - lift, z - back) - V3(0, up.shoulder.y, up.shoulder.z)
    return (low, up)
}

extension MotionLibrary {
    static func back(_ key: String) -> Motion? {
        switch key {
        // MARK: 硬拉
        case "deadlift":
            return through(deadlift(), props: .barbell(plate: 0.22), yaw: -128)
        case "deficit_deadlift":
            return through(deadlift(floor: 0.06), props: .barbell(plate: 0.22) + .box(0.62, 0.06, 0.5, z: 0.03, .plate), yaw: -128)
        case "rack_pull":
            let p = deadlift()
            // 立柱只放在身前，保护臂往后伸，从斜后方看不会挡住人
            let rack: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
                [.beam(V3(s * 0.52, 0, 0.55), V3(s * 0.52, 1.5, 0.55), 0.03), .beam(V3(s * 0.52, 0.025, -0.3), V3(s * 0.52, 0.025, 0.55), 0.025), .box(V3(0.05, 0.05, 0.75), at: V3(s * 0.52, 0.512, 0.175), .metal)]
            } + [.beam(V3(-0.52, 1.5, 0.55), V3(0.52, 1.5, 0.55), 0.03)]
            return through(Array(p.dropFirst()), up: 1.1, down: 1.4, props: .barbell(plate: 0.22) + rack, yaw: -128)
        case "good_morning":
            let bar = Arm.to(0.33, 0.015, -0.125, elbow: V3(0.3, -1, -0.5), over, in: .chest), legs = Leg.plant(0.13, 0, turn: 10)
            return .rep(Pose(0.87, -0.27, lean: 74, bend: -4, neck: -22, arms: bar, legs: legs), Pose(0.94, -0.01, lean: 4, arms: bar, legs: legs), props: .barbell(plate: 0.17), yaw: -140, cover: 0)

        // MARK: 俯身划船
        case "barbell_row":
            let (a, b) = row(Pose(0.84, -0.27, lean: 58, neck: -18, legs: .plant(0.13, 0, turn: 10)), x: 0.29, to: 0.24, elbow: V3(0.5, 1, -0.5))
            return .rep(a, b, props: .barbell(), yaw: -125)
        case "pendlay_row":
            // 躯干几乎水平，每次都从地面起
            let base = Pose(0.78, -0.42, lean: 82, neck: -20, legs: .plant(0.13, 0, turn: 10)), low = base.holding(0.30, 0.22, 0.11, elbow: V3(0.7, 1, -0.4))
            let end = low.torso(0.37, 0.15)
            return .rep(low, low.with { $0.reach = -0.03 }.arms(.to(0.30, end.y, end.z, elbow: V3(0.7, 1, -0.4), over)), up: 0.7, bottom: 0.6, props: .barbell(plate: 0.22), yaw: -125)
        case "underhand_row":
            let (a, b) = row(Pose(0.87, -0.20, lean: 45, neck: -14, legs: .plant(0.12, 0, turn: 10)), x: 0.20, to: 0.17, elbow: V3(0.1, 1, -0.8), under)
            return .rep(a, b, props: .barbell(), yaw: -125)
        case "smith_row":
            let base = Pose(0.89, -0.21, lean: 58, neck: -18, legs: .plant(0.13, 0, turn: 10)), z = base.torso(0.27, 0.15).z
            let (a, b) = row(base, x: 0.29, z: z - base.shoulder.z, to: 0.27, elbow: V3(0.5, 1, -0.5))
            return .rep(a, b, props: .smith(z: z), yaw: -125)
        case "db_row":
            // 左手左膝撑在凳上，右手拉
            let base = Pose(0.87, -0.42, x: -0.10, lean: 80, neck: -10, arms: .floor(0.05, 0.22, y: 0.48, elbow: V3(0.3, 0, -1)), legs: .ankle(0.01, 0.50, -0.78, pitch: -165, knee: V3(0, -1, 0.4)), rightLeg: .plant(0.32, -0.42, turn: 12))
            let low = base.with { $0.twist = 5 }, up = base.with { $0.twist = -4 }, end = up.torso(0.18, 0.11)
            return .rep(low.with { $0.arms[1] = .to(0.28, 0.32, 0.06, elbow: V3(0.2, 1, -0.6), neutral) }, up.with { $0.arms[1] = .to(0.30, end.y, end.z, elbow: V3(0.2, 1, -0.6), neutral) },
                        props: .dumbbell(.right) + .bench(z: -0.02), yaw: -100)
        case "chest_supported_row":
            let base = Pose(0.74, -0.28, lean: 52, neck: -12, legs: .plant(0.16, -0.90, turn: 6, heel: 34))
            let (a, b) = row(base, x: 0.20, to: 0.20, gap: 0.06, topX: 0.28, elbow: V3(0.4, 1, -0.6), neutral)
            let top = base.torso(0.50, 0.11), low = base.torso(-0.08, 0.11)
            return .rep(a, b, props: .dumbbells() + [inclinePad(top, angle: 38, length: 0.60), .beam(V3(0, 0.03, top.z - 0.1), top + V3(0, -0.12, -0.1), 0.025), .beam(V3(0, 0.03, low.z), V3(0, 0.03, top.z - 0.1), 0.025),
                                                     .beam(V3(0, 0.03, low.z), low + V3(0, -0.07, 0), 0.025), .beam(V3(-0.22, 0.025, top.z - 0.1), V3(0.22, 0.025, top.z - 0.1), 0.025), .beam(V3(-0.22, 0.025, low.z), V3(0.22, 0.025, low.z), 0.025)], yaw: -120)
        case "t_bar_row":
            // 杠的一端固定在身后地上，从两腿之间穿过
            let (a, b) = row(Pose(0.80, -0.26, lean: 52, neck: -16, legs: .plant(0.21, 0, turn: 16)), x: 0.065, to: 0.22, gap: 0.23, elbow: V3(0.6, 1, -0.5), neutral)
            return .rep(a, b, props: tBar(pivot: -1.55) + .dHandle(.left) + .dHandle(.right), yaw: -120)
        case "chest_supported_t_bar":
            let base = Pose(1.0, -0.22, lean: 50, neck: -14, legs: .plant(0.15, -0.40, y: 0.12, turn: 8))
            let (a, b) = row(base, x: 0.27, to: 0.25, gap: 0.23, elbow: V3(0.6, 1, -0.5))
            let top = base.torso(0.50, 0.12)
            return .rep(a, b, props: tBar(pivot: -1.3) + .handle(0.66) + .box(0.6, 0.12, 0.42, z: -0.33)
                        + [inclinePad(top, angle: 40, length: 0.34, width: 0.24)] + [Float(-1), 1].map { .beam(top + V3($0 * 0.10, -0.12, -0.10), V3($0 * 0.26, 0.03, 0.75), 0.022) } + [.beam(V3(-0.3, 0.03, 0.75), V3(0.3, 0.03, 0.75))], yaw: -120)

        // MARK: 坐姿划船
        case "seated_row":
            let base = Pose(0.47, 0, lean: 8, legs: .ankle(0.11, 0.30, 0.79, pitch: 68, knee: .up))
            let low = base.with { $0.reach = 0.03; $0.bend = 4 }, up = base.with { $0.lean = -4; $0.reach = -0.03; $0.bend = -4 }, end = up.torso(0.19, 0.215)
            return .rep(low.arms(pull(low, 0.05, 0.80)), up.arms(.to(0.05, end.y, end.z, elbow: V3(0.7, -0.6, -1), .thumb(.up))),
                        props: .cable(0, 0.78, 1.30, to: .hands, column: 1.5) + vRow + .box(0.34, 0.35, 0.5, z: -0.05, .pad)
                        + [.box(V3(0.46, 0.32, 0.03), at: V3(0, 0.31, 0.915), turn: .x(22), .plate), .beam(V3(0, 0.04, 0.1), V3(0, 0.04, 1.35), 0.035)], yaw: -115)
        case "single_arm_cable_row":
            // 前后脚站稳，躯干不转
            let base = Pose(0.88, -0.05, lean: 14, neck: -6, arms: .to(0.24, 0.93, 0.02, elbow: V3(1, 0, -0.6), .thumb(.forward)), legs: .plant(0.12, 0.26, turn: 8), rightLeg: .plant(0.14, -0.34, turn: 18, heel: 18))
            let low = base.with { $0.twist = 5; $0.reach = 0.02 }, up = base.with { $0.twist = -3; $0.reach = -0.02 }, end = up.torso(0.16, 0.02)
            return .rep(low.with { $0.arms[1] = pull(low, 0.19, 1.05, .right) }, up.with { $0.arms[1] = .to(0.27, end.y, end.z, elbow: V3(0.15, -0.3, -1), .thumb(.up)) },
                        props: .cable(0, 1.05, 1.15, to: .grip(.right)) + .dHandle(.right), yaw: -110)
        case "machine_row":
            // 把手的连杆从座位下面的转轴往上接
            let base = Pose(0.59, 0, lean: 3, legs: .plant(0.17, 0.38, turn: 10)), low = base.with { $0.reach = 0.03 }, up = base.with { $0.reach = -0.03 }
            return .rep(low.arms(pull(low, 0.30, 0.90, grip: over)), up.arms(.to(0.33, 0.90, 0.10, elbow: V3(0.7, -0.2, -1), over)), props: rowMachine(base) + [Float(-1), 1].flatMap { s -> [Prop] in
                let side: Side = s > 0 ? .left : .right
                return .lever(s * 0.36, 0.06, 0.36, to: .on(.grip(side), V3(0, 0, -0.06))) + [.beam(V3(s * 0.36, 0.03, 0.1), V3(s * 0.36, 0.03, 0.85))] + [.tube(0.014, 0.15, at: .zero, turn: .y(90), .metal, on: .grip(side))]
            } + .box(0.36, 1.5, 0.22, z: 0.85) + [.beam(V3(-0.36, 0.03, 0.85), V3(0.36, 0.03, 0.85))], yaw: -120)
        case "hammer_row":
            // 两侧摇臂从头顶前方的转轴垂下来，配重片挂在摇臂上
            let base = Pose(0.59, 0, lean: 3, legs: .plant(0.17, 0.38, turn: 10)), low = base.with { $0.reach = 0.03 }, up = base.with { $0.reach = -0.03 }
            return .rep(low.arms(pull(low, 0.24, 0.98)), up.arms(.to(0.26, 0.96, 0.10, elbow: V3(0.15, -0.3, -1), .thumb(.up))), props: rowMachine(base) + .dHandle(.left) + .dHandle(.right) + [Float(-1), 1].flatMap { s -> [Prop] in
                .lever(s * 0.36, 1.8, 0.34, to: .on(.hands, V3(s * 0.36, 0.0, 0))) + [.link(.on(.hands, V3(s * 0.36, 0, 0)), .grip(s > 0 ? .left : .right), 0.014, .metal), .link(.on(.hands, V3(s * 0.36, 0, 0)), .on(.hands, V3(s * 0.36, -0.24, 0)), 0.02, .frame), .tube(0.14, 0.05, at: V3(s * 0.41, -0.20, 0), .plate, on: .hands)]
            } + [.beam(V3(-0.36, 1.8, 0.34), V3(0.36, 1.8, 0.34), 0.03), .beam(V3(0, 1.8, 0.34), V3(0, 1.6, 0.82), 0.03), .beam(V3(0, 0, 0.82), V3(0, 1.62, 0.82), 0.04)], yaw: -120)

        // MARK: 下拉
        case "lat_pulldown":
            let (a, b) = pulldown(0.38, low: V3(0.38, 0.03, 0.16), lean: -12, elbow: V3(0.8, -1, -0.5))
            return .rep(a, b, props: pulldownStation() + .handle(1.0), yaw: -135)
        case "close_grip_pulldown":
            let (a, b) = pulldown(0.06, low: V3(0.06, -0.03, 0.22), lean: -16, elbow: V3(0.6, -1, -0.4), .thumb(.back))
            return .rep(a, b, props: pulldownStation(to: .on(.hands, V3(0, 0.10, 0))) + vHandle, yaw: -130)
        case "reverse_grip_pulldown":
            let (a, b) = pulldown(0.19, low: V3(0.19, -0.03, 0.17), elbow: V3(0.15, -1, -0.5), under)
            return .rep(a, b, props: pulldownStation() + .handle(0.8), yaw: -130)
        case "single_arm_pulldown":
            let rest = Arm.to(0.17, 0.70, 0.26, elbow: V3(0.8, 0, -0.5), over, open: true)
            let (a, b) = pulldown(0.17, low: V3(0.25, -0.10, 0.06), lean: -8, elbow: V3(0.35, -1, -0.3), .thumb(.back))
            return .rep(a.with { $0.arms[0] = rest; $0.side = 4 }, b.with { $0.arms[0] = rest; $0.side = -4 }, props: pulldownStation(x: -0.16, to: .grip(.right)) + .dHandle(.right), yaw: -130)
        case "hammer_pulldown":
            let (a, b) = pulldown(0.30, low: V3(0.32, 0.02, 0.10), lean: -8, elbow: V3(0.6, -1, -0.2), .thumb(V3(-0.5, 0, -1)))
            return .rep(a, b, props: thighPadSeat(column: 1.5) + .dHandle(.left) + .dHandle(.right) + [Float(-1), 1].flatMap { s -> [Prop] in
                .lever(s * 0.40, 1.42, 0.82, to: .on(.hands, V3(s * 0.38, 0, 0.02))) + [.link(.on(.hands, V3(s * 0.38, 0, 0.02)), .grip(s > 0 ? .left : .right), 0.014, .metal), .tube(0.16, 0.05, at: V3(s * 0.43, 0, 0.24), .plate, on: .hands)]
            } + [.beam(V3(-0.40, 1.42, 0.82), V3(0.40, 1.42, 0.82), 0.03)], yaw: -135)
        case "straight_arm_pulldown":
            // 胳膊始终接近伸直，手走弧线
            let base = Pose(0.90, -0.14, lean: 24, neck: -10, legs: .plant(0.12, 0, turn: 10))
            return .rep(base.arms(.joint(132, 2, elbow: 12, roll: -90)), base.with { $0.lean = 20; $0.shrug = -0.02 }.arms(.joint(27, 6, elbow: 8, roll: -90)), props: .cable(0, 2.05, 0.72, to: .hands) + .handle(0.6), yaw: -112)
        case "band_pull_down":
            let base = Pose(0.505, 0, lean: 0, shrug: 0.03, legs: .joint(-4, out: 6, knee: 92, ankle: -62))
            let up = base.arms(base.reaching(0.24, 0.12, up: true, elbow: V3(1, 0, 0.3)))
            let low = base.with { $0.shrug = -0.02; $0.bend = -6; $0.reach = -0.02 }.arms(.to(0.36, 0.96, 0.06, elbow: V3(0.6, -1, -0.4), over))
            return .rep(up, low, props: .pullUpBar(y: 2.1, z: 0.12, width: 1.1) + .band(.world(0, 2.09, 0.12), .grip(.left)) + .band(.world(0, 2.09, 0.12), .grip(.right)), yaw: -135)

        // MARK: 引体
        case "pull_up":
            let (a, b) = pullUp(0.31, elbow: V3(1, -0.7, -0.2))
            return .rep(a, b, props: .pullUpBar(y: barY), yaw: -140)
        case "chin_up":
            let (a, b) = pullUp(0.18, elbow: V3(0.3, -1, 0.2), under)
            return .rep(a, b, props: .pullUpBar(y: barY), yaw: -130)
        case "neutral_pull_up":
            let (a, b) = pullUp(0.20, elbow: V3(0.4, -1, 0), .thumb(.back))
            return .rep(a, b, props: .pullUpBar(y: barY, z: 0.26) + [Float(-1), 1].map { .tube(0.016, 0.34, at: V3($0 * 0.20, barY, 0.09), turn: .y(90), .metal) }, yaw: -112, pitch: 4)
        case "assisted_pull_up":
            // 膝盖跪在会跟着上下走的踏板上
            let (a, b) = pullUp(0.31, elbow: V3(1, -0.7, -0.2), legs: .joint(8, knee: 98, ankle: -45), topLegs: .joint(-2, knee: 98, ankle: -45))
            return .rep(a, b, props: .pullUpBar(y: barY) + [.box(V3(0.42, 0.36, 0.06), at: V3(-0.095, -0.12, 0.085), round: 0.02, .pad, on: .bone(.shin)), .box(V3(0.12, 2.1, 0.12), at: V3(0, 1.05, 0.62), round: 0.02), .beam(V3(0, 0.03, 0), V3(0, 0.03, 0.62), 0.03), .beam(V3(-0.65, 0.03, 0), V3(0.65, 0.03, 0), 0.03), .beam(V3(0, 2.1, 0.62), V3(0, barY, 0), 0.025),
                                                            .link(.on(.bone(.shin), V3(-0.095, 0.02, 0.10)), .world(0, 0.75, 0.6), 0.025, .frame)], yaw: -130)
        case "muscle_up":
            return muscleUp
        case "inverted_row":
            return invertedRow

        // MARK: 伸展
        case "back_extension":
            // 腿和垫子成 45 度固定不动，只在髋部折叠
            let ankle = V3(0.10, 0.36, -0.60), hip = V3(0, ankle.y, ankle.z) + Quat.x(45).act(V3(0, 0.866, 0))
            func pose(_ lean: Float, _ bend: Float) -> Pose { Pose(hip.y, hip.z, lean: lean, bend: bend, arms: hugLeft, right: hugRight, legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: -40, knee: V3(0, 1, -1))) }
            func along(_ up: Float, _ front: Float) -> V3 { V3(0, ankle.y, ankle.z) + Quat.x(45).act(V3(0, up, front)) }
            let pad = along(0.70, 0.12), plate = along(-0.10, 0.06)
            return .rep(pose(122, 14), pose(45, 0), props: [.box(V3(0.34, 0.08, 0.26), at: pad, turn: .x(-45), round: 0.025, .pad), .box(V3(0.42, 0.025, 0.28), at: plate, turn: .x(42), .frame), .tube(0.045, 0.40, at: along(0.07, -0.095), .pad),
                                                              .beam(pad, V3(0, 0.03, pad.z), 0.03), .beam(plate, pad, 0.025), .beam(plate, V3(0, 0.03, plate.z), 0.03), .beam(V3(0, 0.03, plate.z), V3(0, 0.03, pad.z), 0.03),
                                                              .beam(V3(-0.22, 0.025, plate.z), V3(0.22, 0.025, plate.z)), .beam(V3(-0.22, 0.025, pad.z), V3(0.22, 0.025, pad.z))], yaw: -110, cover: 1)
        case "back_extension_machine":
            let base = Pose(0.62, 0, arms: hugLeft, right: hugRight, legs: .plant(0.14, 0.44, y: 0.08, turn: 6))
            return .rep(base.with { $0.lean = 38; $0.bend = 12 }, base.with { $0.lean = -20; $0.bend = -4 }, props: .seat(height: 0.50) + .roller(on: .chest, at: V3(0, 0.17, -0.155), length: 0.40, radius: 0.055)
                        + [Float(-1), 1].flatMap { s -> [Prop] in [.link(.world(s * 0.25, 0.62, 0), .on(.bone(.chest), V3(s * 0.25, 0.17, -0.155)), 0.02, .frame), .beam(V3(s * 0.25, 0.62, 0), V3(s * 0.25, 0.03, -0.12)), .beam(V3(s * 0.25, 0.03, -0.12), V3(s * 0.25, 0.03, -0.72))] }
                        + .box(0.36, 1.25, 0.18, z: -0.74) + .box(0.5, 0.08, 0.36, z: 0.48), yaw: -120)
        case "superman":
            let low = Pose(0.12, 0, lean: 90, neck: -10, arms: .joint(172, 20, elbow: 8, roll: -90, open: true), legs: .joint(3, out: 4, ankle: -60))
            let up = low.with { $0.bend = -25; $0.lean = 87; $0.neck = -12; $0.legs = [Leg](repeating: .joint(-16, out: 4, ankle: -60), count: 2) }.arms(.joint(178, 20, elbow: 6, roll: -90, open: true))
            return .rep(low, up, top: 1.2, yaw: -70, pitch: 16)
        default: return nil
        }
    }

    /// 双力臂：摆动 → 爆发上拉 → 翻腕到杠上 → 撑直，再原路放下
    private static var muscleUp: Motion {
        func arm(_ elbow: V3) -> Arm { .to(0.25, barY, 0, elbow: elbow, over) }
        /// 由肩的位置反推髋
        func pose(shoulder y: Float, _ z: Float, lean: Float, bend: Float = 0, neck: Float = 0, elbow: V3, legs: Leg) -> Pose {
            var p = Pose(1, 0, lean: lean, bend: bend, neck: neck, arms: arm(elbow), legs: legs)
            p.hip += V3(0, y, z) - V3(0, p.shoulder.y, p.shoulder.z)
            return p
        }
        let hang = pose(shoulder: barY - 0.61, -0.12, lean: 12, bend: -14, elbow: V3(1, 0, 0.3), legs: .joint(-16, knee: 30, ankle: -30))
        let swing = pose(shoulder: barY - 0.565, -0.17, lean: -22, bend: 8, elbow: V3(1, -0.3, 0.3), legs: .joint(18, knee: 10, ankle: -30))
        let high = pose(shoulder: barY + 0.10, -0.24, lean: -14, bend: 6, elbow: V3(0.8, -1, -0.3), legs: .joint(30, knee: 30, ankle: -30))
        let flip = pose(shoulder: barY + 0.24, 0.02, lean: 34, bend: 10, neck: -10, elbow: V3(0.5, 0.5, -1), legs: .joint(30, knee: 30, ankle: -30))
        let top = pose(shoulder: barY + 0.62, 0.03, lean: 6, elbow: V3(0.3, 0, -1), legs: .joint(-2, knee: 14, ankle: -30))
        // 下放时先过两个中间姿势再到悬垂，平滑曲线才不会冲过头、把胳膊拉断
        let lower = pose(shoulder: barY - 0.28, -0.24, lean: -8, elbow: V3(1, -0.7, 0), legs: .joint(12, knee: 30, ankle: -30))
        let settle = pose(shoulder: barY - 0.575, -0.13, lean: 2, bend: -6, elbow: V3(1, 0, 0.3), legs: .joint(-4, knee: 30, ankle: -30))
        return Motion([.init(hang, move: 0.55), .init(swing, move: 0.45), .init(high, move: 0.4), .init(flip, move: 0.6), .init(top, move: 0.8, hold: 0.4), .init(flip, move: 0.55), .init(high, move: 0.4), .init(lower, move: 0.4), .init(settle, move: 0.4)],
                      props: .pullUpBar(y: barY, width: 1.7), yaw: -118, smooth: true, cover: 3)
    }

    /// 反向划船：身体绷直，以脚跟为支点转动
    private static var invertedRow: Motion {
        let heel = V3(0.09, 0.09, 0.75), bar = V3(0.30, 0.90, -0.24)
        func pose(_ angle: Float) -> Pose {
            let d = Quat.x(angle).act(.back), hip = V3(0, heel.y, heel.z) + d * 0.866
            return Pose(hip.y, hip.z, lean: angle - 90, neck: 6, arms: .to(bar.x, bar.y, bar.z, elbow: V3(0.9, -1, 0.1), over), legs: .ankle(heel.x, heel.y, heel.z, pitch: 80 - angle * 0.6, knee: .up))
        }
        return .rep(pose(12), pose(34).with { $0.reach = -0.03 }, props: .pullUpBar(y: bar.y, z: bar.z, width: 1.9), yaw: -140, pitch: 3)
    }
}

/// 双手抱胸，右臂压在左臂外面
private let hugLeft = hug(-0.08, 0.155), hugRight = hug(-0.10, 0.225)
private func hug(_ y: Float, _ z: Float) -> Arm { Arm(reach: .to(V3(-0.09, y, z), elbow: V3(0.8, -1, 0.7), .chest), grip: .roll(0), wrist: 28, open: true) }
/// T 杠：从身后地面的转轴到两手，再往前伸出一截挂配重片
private func tBar(pivot z: Float) -> [Prop] {
    let d = V3(0, 0.31, 0.95)
    return [.box(V3(0.16, 0.1, 0.16), at: V3(0, 0.05, z), .frame), .link(.world(0, 0.07, z), .hands, 0.018, .metal), .link(.hands, .on(.hands, d * 0.44), 0.02, .metal),
            .tube(0.16, 0.05, at: d * 0.34, turn: Prop.along(d), .plate, on: .hands), .tube(0.12, 0.03, at: d * 0.385, turn: Prop.along(d), .frame, on: .hands)]
}
/// 双手（或单手）往前伸直够到高 y 的把手
private func pull(_ p: Pose, _ x: Float, _ y: Float, _ side: Side = .left, grip: Arm.Grip = .thumb(.up)) -> Arm {
    let s = Skeleton(p)[.clavicle.on(side)].p, dx = x - abs(s.x), dy = y - s.y
    return .to(x, y, s.z + (0.633 * 0.633 - dx * dx - dy * dy).squareRoot(), elbow: V3(0.3, -1, 0), grip)
}
/// 坐姿划船用的对握窄把手
private let vRow: [Prop] = .dHandle(.left) + .dHandle(.right) + [.link(.grip(.left), .on(.hands, V3(0, 0, 0.10)), 0.009, .metal), .link(.grip(.right), .on(.hands, V3(0, 0, 0.10)), 0.009, .metal)]
/// 坐垫加胸垫
private func rowMachine(_ p: Pose) -> [Prop] {
    let c = p.torso(0.37, 0.165)
    return .seat(height: 0.47) + [.box(V3(0.24, 0.32, 0.07), at: c, turn: .x(p.lean), round: 0.025, .pad), .beam(c + V3(0, -0.05, 0.03), V3(0, 0.80, 0.82), 0.025), .beam(V3(0, 0.03, 0), V3(0, 0.03, 0.82), 0.03)]
}
