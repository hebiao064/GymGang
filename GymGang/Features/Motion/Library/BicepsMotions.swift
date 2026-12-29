import simd

extension MotionLibrary {
    static func biceps(_ key: String) -> Motion? {
        switch key {
        case "barbell_curl": return curl(raise: 13, props: .barbell(plate: 0.17, length: 1.5))
        case "ez_curl": return curl(raise: 13, roll: 68, props: ezBar(roll: 68), yaw: -35)
        case "drag_curl":
            // 杠贴着身体直上直下，手肘往后走
            let base = Pose(lean: 1, legs: .plant(0.14)), low = base.with(arms: base.reaching(0.20, 0.122, elbow: V3(0.15, 0, -1), .thumb(.out))), y = Skeleton(low).grip(.left).p.y
            return .sweep(props: .barbell(plate: 0.11, length: 1.5), yaw: -65) { u in
                base.with(arms: .to(0.20, lerp(y, 1.23, u), track(u, [0.122, 0.142, 0.148], at: [0, 0.4, 1]), elbow: V3(0.15, 0, -1), .thumb(.out)))
            }
        case "db_curl":
            // 抬起时前臂慢慢往外转，掌心从朝大腿变成朝肩
            let down = Pose(arms: .joint(7, 72, elbow: 10, roll: 12), legs: .plant(0.12)), up = down.with { $0.arms[0] = .joint(13, 34, twist: -6, elbow: 134, roll: 86) }
            return .alternating(down, up, up: 0.85, down: 1.2, props: .dumbbells())
        case "hammer_curl": return curl(raise: 7, plane: 75, elbow: 9...128, roll: 0, props: .dumbbells(), yaw: -60)
        case "incline_db_curl":
            // 大臂垂向地面，也就是落在躯干后面；前臂略朝外，哑铃才不会碰到大腿
            let q = Pose(0.55, 0.07, lean: -35, neck: 4, legs: .plant(0.20, 0.50, turn: 18))
            func pose(_ elbow: Float) -> Pose { q.with(arms: .joint(-36, -20, twist: 24, elbow: elbow, roll: 88)) }
            return .rep(pose(9), pose(128), down: 1.9, props: .dumbbells() + .bench(angle: 55), yaw: -65)
        case "concentration_curl":
            // 大臂内侧抵住大腿，只有前臂在动
            let base = Pose(0.55, -0.05, lean: 32, bend: 26, twist: -8, neck: 5, right: .to(0.25, 0.61, 0.30, elbow: V3(1, 0.2, -0.6), .roll(-90), open: true), legs: .plant(0.29, 0.34, turn: 32))
            func pose(_ elbow: Float) -> Pose { base.with { $0.arms[0] = .joint(64, 5, elbow: elbow, roll: 80) } }
            return .rep(pose(10), pose(122), top: 0.5, props: .dumbbell(.left) + .crossBench(0.435, z: -0.12, width: 1.1), yaw: -15)
        case "preacher_curl": return preacher(props: .barbell(plate: 0.14, length: 1.3))
        case "db_preacher_curl":
            return preacher(props: .dumbbell(.right), free: .to(0.10, 0.985, 0.26, elbow: V3(1, -0.2, 0), .roll(-90), open: true))
        case "curl_machine": return machine
        case "cable_curl": return curl(raise: 13, props: .handle(0.55) + .cable(0, 0.12, 0.95, to: .hands), yaw: -60)
        case "rope_hammer_curl": return curl(raise: 12, twist: -12, elbow: 10...126, roll: 0, props: .rope(0, 0.12, 0.95, knot: V3(0, -0.12, 0.10), tail: 1), yaw: -60)
        case "high_cable_curl":
            // 大臂平举，掌心和肘窝朝上
            func pose(_ elbow: Float) -> Pose { Pose(arms: .joint(88, 88, twist: 88, elbow: elbow, roll: 88), legs: .plant(0.16)) }
            return .rep(pose(9), pose(130), top: 0.5, props: .dHandle(.left) + .dHandle(.right) + .cable(1.15, 1.72, 0, to: .grip(.left)) + .cable(-1.15, 1.72, 0, to: .grip(.right)), yaw: -18)
        case "band_curl":
            let under = V3(0, -0.085, 0.06)
            let band = sides { s in [.link(.on(.bone(s > 0 ? .foot : .footR), under), .on(.grip(s > 0 ? .left : .right), .zero), 0.010)] } + [.link(.on(.bone(.foot), under), .on(.bone(.footR), under), 0.010)]
            return curl(raise: 13, props: band + .dHandle(.left) + .dHandle(.right), yaw: -40)
        default: return nil
        }
    }

    /// 站姿弯举：大臂贴着身体，几乎只有肘在动，到顶时肘微微往前送
    private static func curl(raise: Float, plane: Float = 0, twist: Float = 0, elbow: ClosedRange<Float> = 10...130, roll: Float = 90, props: [Prop], yaw: Float = -50) -> Motion {
        .sweep(back: 1.8, props: props, yaw: yaw) { u in
            Pose(lean: lerp(1, -0.5, u), arms: .joint(raise + 5 * ramp(u, 0.5, 1), plane, twist: twist, elbow: lerp(elbow.lowerBound, elbow.upperBound, u), roll: roll), legs: .plant(0.14))
        }
    }

    /// 坐在斜垫后面，大臂架在垫子上。raise 大臂抬多高，slope 垫子多斜
    private static func seat(raise: Float, slope: Float, elbow: Float) -> Pose {
        Pose(0.60, -0.08, lean: 10, bend: 8, neck: 6, arms: .joint(raise, 0, elbow: elbow, roll: 90), legs: .plant(0.24, 0.26, turn: 20))
    }
    /// 斜垫托住大臂后半段，肘在垫子前沿外面一点
    private static func pad(raise: Float, slope: Float) -> [Prop] {
        let s = Skeleton(seat(raise: raise, slope: slope, elbow: 30)), a = s[.upperArm].p, e = s[.forearm].p, q = Quat.x(slope), c = lerp(a, e, 0.74) + q.act(V3(0, -0.088, 0)), top = V3(0, c.y, c.z)
        return [.box(V3(0.52, 0.06, 0.30), at: top, turn: q, round: 0.025, .pad), .beam(top - V3(0, 0.04, 0), V3(0, 0.03, 0.30), 0.03), .beam(V3(0, 0.03, -0.1), V3(0, 0.03, 0.5), 0.03), .beam(V3(-0.25, 0.03, 0.5), V3(0.25, 0.03, 0.5), 0.03)] + .seat(height: 0.48, z: -0.08)
    }
    /// 牧师凳弯举。free 不为空时左手扶凳，只有右手弯举
    private static func preacher(props: [Prop], free: Arm? = nil) -> Motion {
        func pose(_ elbow: Float) -> Pose { let p = seat(raise: 66, slope: 40, elbow: elbow); return p.with(arms: free ?? p.arms[0], right: p.arms[0]) }
        return .rep(pose(12), pose(115), down: 1.9, props: props + pad(raise: 66, slope: 40), yaw: -45)
    }
    /// 垫子比牧师凳平，把手绕着肘的转轴走；配重箱放在远侧，不挡人
    private static var machine: Motion {
        func pose(_ elbow: Float) -> Pose { seat(raise: 70, slope: 28, elbow: elbow) }
        let e = Skeleton(pose(60))[.forearm].p, r = Body.forearm + Body.grip, x = e.x + 0.10
        let arms = sides { s in .arm(V3(s * x, e.y, e.z), to: .on(.hands, V3(s * x, 0, 0)), length: r + 0.015, radius: 0.018) }
        return .rep(pose(12), pose(115), down: 1.9, props: arms + .handle(x * 2) + pad(raise: 70, slope: 28) + [.beam(V3(x, e.y, e.z), V3(0.62, e.y, e.z), 0.018), .beam(V3(-x, e.y, e.z), V3(-0.38, e.y, e.z), 0.018), .beam(V3(-0.38, e.y, e.z), V3(-0.38, 0.03, 0.5), 0.02), .beam(V3(-0.38, 0.03, 0.5), V3(-0.25, 0.03, 0.5), 0.03)]
                    + .stack(at: V3(0.70, 0, e.z), height: 1.4, across: .forward, from: .world(0.29, e.y - 0.5, e.z), to: .grip(.left), ratio: 0.5), yaw: -45)
    }
}

/// 曲杆：左右两半各跟一只手，杆身的弯折随前臂一起转
private func ezBar(roll: Float) -> [Prop] {
    // x 从手往外、z 朝掌心一侧
    let points: [(Float, Float)] = [(-0.185, 0.005), (-0.13, 0.005), (-0.07, -0.026), (0.065, 0.026), (0.13, 0), (0.44, 0)]
    return Side.allCases.flatMap { side -> [Prop] in
        let s = side.sign, q = Quat.y(-roll * s), anchor = Prop.Anchor.grip(side)
        func at(_ p: (Float, Float)) -> V3 { q.act(V3(p.0 * s, 0, p.1)) }
        return [.pipe(points.map(at), 0.0135, .metal, on: anchor), .tube(0.024, 0.13, at: at((0.415, 0)), turn: q, .metal, on: anchor),
                .plate(0.14, 0.045, at: at((0.375, 0)), turn: q, on: anchor), .plate(0.10, 0.03, at: at((0.415, 0)), turn: q, .frame, on: anchor)]
    }
}
