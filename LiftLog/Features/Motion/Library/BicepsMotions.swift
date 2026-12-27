import simd

extension MotionLibrary {
    static func biceps(_ key: String) -> Motion? {
        switch key {
        case "barbell_curl": return curl(raise: 13, props: .barbell(plate: 0.17, length: 1.5))
        case "ez_curl": return curl(raise: 13, roll: 68, props: ezBar(roll: 68), yaw: -35)
        case "drag_curl":
            // 杠贴着身体直上直下，手肘往后走
            func arms(_ y: Float, _ z: Float) -> Arm { .to(0.20, y, z, elbow: V3(0.15, 0, -1), .thumb(.out)) }
            let down = Pose(lean: 2, arms: arms(0.81, 0.125), legs: .plant(0.14))
            return .rep(down, down.with { $0.arms = both(arms(1.23, 0.165)); $0.lean = 0 }, props: .barbell(plate: 0.11, length: 1.5), yaw: -65)
        case "db_curl":
            let down = Pose(arms: .joint(4, 50, elbow: 10, roll: 15))
            let up = down.with { $0.arms[0] = .joint(14, 12, elbow: 134, roll: 88) }
            return .alternating(down, up, props: .dumbbells())
        case "hammer_curl": return curl(raise: 7, plane: 75, elbow: 8...128, roll: 0, props: .dumbbells(), yaw: -60)
        case "incline_db_curl":
            // 大臂垂向地面，也就是落在躯干后面；前臂略朝外，哑铃才不会碰到大腿
            let q = Pose(0.55, 0.07, lean: -35, neck: 4, legs: .plant(0.20, 0.50, turn: 18))
            func pose(_ elbow: Float) -> Pose { q.with { $0.arms = both(.joint(-36, -20, twist: 24, elbow: elbow, roll: 88)) } }
            return .rep(pose(8), pose(128), props: .dumbbells() + .bench(angle: 55), yaw: -65)
        case "concentration_curl":
            let base = Pose(0.55, -0.05, lean: 32, bend: 26, twist: -8, neck: 5, right: .to(0.25, 0.61, 0.30, elbow: V3(1, 0.2, -0.6), .roll(-90), open: true), legs: .plant(0.29, 0.34, turn: 32))
            func pose(_ elbow: Float) -> Pose { base.with { $0.arms[0] = .joint(64, 5, elbow: elbow, roll: 80) } }
            return .rep(pose(10), pose(122), props: .dumbbell(.left) + flatBench(z: -0.12), yaw: -15)
        case "preacher_curl": return preacher(props: .barbell(plate: 0.14, length: 1.3))
        case "db_preacher_curl":
            return preacher(props: .dumbbell(.right), free: .to(0.10, 0.97, 0.26, elbow: V3(1, -0.2, 0), .roll(-90), open: true))
        case "curl_machine":
            // 垫子比牧师凳平，把手绕着肘边的转轴走；配重箱放在远侧，不挡人
            let shaft: [Prop] = [Float(-0.29), 0.29].flatMap { x -> [Prop] in
                .lever(x, 0.88, 0.28, to: .on(.grip(x > 0 ? .left : .right), V3(0, 0, 0.105))) + [.tube(0.055, 0.04, at: V3(x, 0.88, 0.28), .frame)]
            }
            return preacher(raise: 70, slope: 28, props: shaft + .handle(0.58) + [.beam(V3(-0.29, 0.88, 0.28), V3(0.6, 0.88, 0.28), 0.018)] + .box(0.20, 1.35, 0.52, x: 0.66, z: 0.28))
        case "cable_curl": return curl(raise: 13, props: .handle(0.55) + .cable(0, 0.12, 0.95, to: .hands), yaw: -60)
        case "rope_hammer_curl": return curl(raise: 12, twist: -12, elbow: 10...126, roll: 0, props: rope(from: V3(0, 0.12, 0.95), knot: V3(0, -0.12, 0.10)), yaw: -60)
        case "high_cable_curl":
            // 大臂平举，掌心和肘窝朝上
            func pose(_ elbow: Float) -> Pose { Pose(arms: .joint(88, 88, twist: 88, elbow: elbow, roll: 88), legs: .plant(0.16)) }
            return .rep(pose(8), pose(132), props: .dHandle(.left) + .dHandle(.right) + .cable(1.15, 1.72, 0, to: .grip(.left)) + .cable(-1.15, 1.72, 0, to: .grip(.right)), yaw: -18)
        case "band_curl":
            let under = V3(0, -0.085, 0.06)
            let band: [Prop] = [.link(.on(.bone(.foot), under), .grip(.left), 0.010), .link(.on(.bone(.footR), under), .grip(.right), 0.010), .link(.on(.bone(.foot), under), .on(.bone(.footR), under), 0.010)]
            return curl(raise: 13, props: band + .dHandle(.left) + .dHandle(.right), yaw: -40)
        default: return nil
        }
    }
}

private func both(_ arm: Arm) -> [Arm] { [arm, arm] }

/// 站姿弯举：大臂贴着身体，几乎只有肘在动
private func curl(raise: Float, plane: Float = 0, twist: Float = 0, elbow: ClosedRange<Float> = 10...130, roll: Float = 90, props: [Prop], yaw: Float = -50) -> Motion {
    func pose(_ lift: Float, _ elbow: Float) -> Pose { Pose(arms: .joint(raise + lift, plane, twist: twist, elbow: elbow, roll: roll), legs: .plant(0.14)) }
    return .rep(pose(0, elbow.lowerBound), pose(5, elbow.upperBound), props: props, yaw: yaw)
}

/// 牧师凳：大臂平放在斜垫上。free 不为空时左手扶凳，只有右手弯举
private func preacher(raise: Float = 66, slope: Float = 40, props: [Prop], free: Arm? = nil, yaw: Float = -45) -> Motion {
    let q = Pose(0.60, -0.08, lean: 10, bend: 8, neck: 6, legs: .plant(0.24, 0.26, turn: 20))
    func pose(_ elbow: Float) -> Pose {
        let arm = Arm.joint(raise, 0, elbow: elbow, roll: 90)
        return q.with { $0.arms = [free ?? arm, arm] }
    }
    let top = V3(0, 0.88, 0.26)
    let stand: [Prop] = [.box(V3(0.52, 0.06, 0.34), at: top, turn: .x(slope), round: 0.025, .pad), .beam(top - V3(0, 0.04, 0), V3(0, 0.03, 0.30), 0.03), .beam(V3(0, 0.03, -0.1), V3(0, 0.03, 0.5), 0.03), .beam(V3(-0.25, 0.03, 0.5), V3(0.25, 0.03, 0.5), 0.03)]
    return .rep(pose(12), pose(115), props: props + stand + .seat(height: 0.48, z: -0.08), yaw: yaw)
}

/// 横放的平凳
private func flatBench(z: Float) -> [Prop] {
    [.box(V3(1.1, 0.07, 0.30), at: V3(0, 0.40, z), round: 0.025, .pad)] + [Float(-0.42), 0.42].flatMap { [.beam(V3($0, 0.03, z), V3($0, 0.38, z), 0.025), .beam(V3($0, 0.025, z - 0.2), V3($0, 0.025, z + 0.2), 0.025)] }
}

/// 曲杆：左右两半各跟一只手，杆身的弯折随前臂一起转
private func ezBar(roll: Float) -> [Prop] {
    // x 从手往外、z 朝掌心一侧
    let points: [(Float, Float)] = [(-0.185, 0.005), (-0.13, 0.005), (-0.07, -0.026), (0.065, 0.026), (0.13, 0), (0.50, 0)]
    return Side.allCases.flatMap { side -> [Prop] in
        let s = side.sign, q = Quat.y(-roll * s), anchor = Prop.Anchor.grip(side)
        func at(_ p: (Float, Float)) -> V3 { q.act(V3(p.0 * s, 0, p.1)) }
        func disc(_ x: Float, _ r: Float, _ l: Float, _ tint: Prop.Tint) -> Prop { .tube(r, l, at: at((x, 0)), turn: q, tint, on: anchor) }
        return zip(points, points.dropFirst()).map { a, b in
            let d = at(b) - at(a)
            return .tube(0.013, simd_length(d) + 0.012, at: (at(a) + at(b)) / 2, turn: Prop.along(d), .metal, on: anchor)
        } + [disc(0.36, 0.14, 0.045, .plate), disc(0.40, 0.10, 0.03, .frame), disc(0.42, 0.024, 0.14, .metal)]
    }
}

/// 绳索把手：滑轮到绳结一根，再分到两手，手下露出绳头
private func rope(from p: V3, knot: V3) -> [Prop] {
    let end = Prop.End.on(.hands, knot)
    return .cable(p.x, p.y, p.z, to: end) + [.link(end, .grip(.left), 0.012), .link(end, .grip(.right), 0.012), .ball(0.018, at: knot, .metal, on: .hands)]
        + Side.allCases.map { .ball(0.026, at: V3(0, 0, 0.055), .rope, on: .grip($0)) }
}
