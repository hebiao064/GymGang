import simd

extension MotionLibrary {
    static func cardio(_ key: String) -> Motion? {
        switch key {
        case "treadmill_run": return run(ground: 0.152, props: treadmill(travel: 1.74, stripes: 6), yaw: -60)
        case "outdoor_run": return run(stride: 1.12, seconds: 0.68, lean: 10, props: .track(travel: 1.74 * 1.12), yaw: -75)
        case "incline_walk": return walk(slope: 10)
        case "stationary_bike":
            let crank = V3(0, 0.36, 0.04), saddle = V3(0, 0.96, -0.24), bar = V3(0, 1.09, 0.48)
            var frame: [Prop] = [.beam(V3(0, 0.06, -0.55), V3(0, 0.06, 0.72), 0.03), .beam(V3(-0.26, 0.03, -0.55), V3(0.26, 0.03, -0.55), 0.03), .beam(V3(-0.26, 0.03, 0.72), V3(0.26, 0.03, 0.72), 0.03)]
            frame += [.beam(V3(0, 0.06, 0.10), saddle, 0.028), .beam(V3(0, 0.06, 0.20), bar, 0.028), .beam(crank, V3(0, 0.36, 0.56), 0.03), .beam(V3(0, 0.36, 0.56), V3(0, 0.06, 0.62), 0.03)]
            frame += [.tube(0.25, 0.05, at: V3(0, 0.36, 0.56), .plate), .tube(0.19, 0.06, at: V3(0, 0.36, 0.56), .metal), .tube(0.09, 0.05, at: crank, .plate)]
            frame += spokes(V3(0, 0.36, 0.56), radius: 0.18, count: 5, width: 0.066, 0.012)
            frame += [.box(V3(0.17, 0.06, 0.27), at: saddle, round: 0.028, .pad), .tube(0.017, 0.46, at: bar, .plate), .beam(bar + V3(-0.21, 0, 0), bar + V3(-0.18, 0.05, 0.17), 0.016, .plate), .beam(bar + V3(0.21, 0, 0), bar + V3(0.18, 0.05, 0.17), 0.016, .plate)]
            return pedal(hip: V3(0, 1.075, -0.23), lean: 34, crank: crank, seconds: 0.8, arms: .to(0.17, 1.10, 0.485, elbow: V3(0.5, -1, -0.2), .thumb(.inward)), props: frame, yaw: -62)
        case "cycling":
            let crank = V3(0, 0.28, 0), rear = V3(0, 0.34, -0.42), front = V3(0, 0.34, 0.62), saddle = V3(0, 0.90, -0.20), head = V3(0, 0.82, 0.42)
            var frame = wheel(rear) + wheel(front)
            frame += [.beam(crank, saddle, 0.018), .beam(crank, head, 0.022), .beam(V3(0, 0.80, -0.165), head, 0.018), .beam(crank, rear, 0.012), .beam(V3(0, 0.80, -0.165), rear, 0.010), .beam(head, front, 0.014), .tube(0.085, 0.02, at: crank + V3(-0.03, 0, 0), .plate)]
            frame += [.box(V3(0.14, 0.05, 0.27), at: saddle + V3(0, 0.005, 0), round: 0.024, .pad), .beam(head, V3(0, 0.90, 0.47), 0.014), .tube(0.014, 0.40, at: V3(0, 0.90, 0.47), .plate)]
            for x in [Float(-0.2), 0.2] { frame += [.beam(V3(x, 0.90, 0.47), V3(x, 0.92, 0.58), 0.015, .plate), .beam(V3(x, 0.92, 0.58), V3(x, 0.82, 0.60), 0.013, .plate), .beam(V3(x, 0.82, 0.60), V3(x, 0.76, 0.50), 0.013, .plate)] }
            frame += [.ball(0.108, at: V3(0, 0.150, -0.020), .plate, on: .bone(.head))]
            return pedal(hip: V3(0, 1.005, -0.20), lean: 47, crank: crank, seconds: 0.7, arms: .to(0.2, 0.94, 0.55, elbow: V3(0.4, -1, -0.3), .thumb(V3(0, 0.3, 1))), props: frame, yaw: -72)
        case "elliptical": return elliptical()
        case "rowing_machine": return row()
        case "stair_climber": return stairs()
        case "jump_rope": return jumpRope()
        case "swimming": return freestyle()
        default: return nil
        }
    }
}

// MARK: - 循环动作

/// 把一个周期的姿势均匀取样成关键姿势。phase 从 0 到 1，首尾相接
private func loop(_ seconds: Float, keys n: Int = 12, props: [Prop], yaw: Float, pitch: Float = 10, cover: Int = 0, _ pose: (Float) -> Pose) -> Motion {
    Motion((0..<n).map { .init(pose(Float($0) / Float(n)), move: seconds / Float(n)) }, props: props, yaw: yaw, pitch: pitch, smooth: true, cover: cover)
}
/// 一个周期里的起伏：1 在 peak 处最大
private func wave(_ phase: Float, peak: Float = 0) -> Float { cos((phase - peak) * 2 * .pi) }

/// 脚踝在一个周期里的轨迹，(前后, 离地高, 脚尖上翘)，均匀分布
private typealias Steps = [(z: Float, y: Float, pitch: Float)]
/// 前脚掌贴着地面往后走时脚踝的位置。ball：前脚掌的前后位置，heel：脚跟抬起的角度
private func stance(_ ball: Float, _ heel: Float = 0) -> (z: Float, y: Float, pitch: Float) {
    let a = Quat.x(heel).act(Body.ball)
    return (ball - a.z, 0.025 - a.y, -heel)
}
private func leg(_ path: Steps, _ phase: Float, x: Float, scale: Float = 1, ground: (Float) -> Float, slope: Float = 0) -> Leg {
    let i = Int((phase * Float(path.count)).rounded()) % path.count, p = path[i]
    return Leg(reach: .ankle(V3(x, p.y + ground(p.z * scale), p.z * scale), pitch: p.pitch + slope, turn: 4, knee: .forward), toe: p.y < 0.2 ? max(0, -p.pitch) : 8)
}

/// 跑：着地占三分之一，左右脚相差半个周期
private func run(ground: Float = 0, stride: Float = 1, seconds: Float = 0.72, lean: Float = 7, props: [Prop] = [], yaw: Float) -> Motion {
    let path: Steps = [stance(0.27), stance(0.125), stance(-0.02), stance(-0.165, 18), stance(-0.31, 50),
                       (-0.46, 0.34, -85), (-0.45, 0.50, -98), (-0.27, 0.56, -72), (0, 0.49, -38), (0.25, 0.37, -12), (0.38, 0.24, 6), (0.29, 0.135, 8)]
    return loop(seconds, props: props, yaw: yaw, cover: 9) { t in
        // 大腿在 10/12 处摆到最前，同侧手臂这时在最后
        let swing = wave(t, peak: 10 / 12)
        func arm(_ s: Float) -> Arm { .joint(4 - 36 * s, -10, elbow: 92 - 12 * s) }
        return Pose(ground + 0.912 + 0.022 * wave(2 * t, peak: 10 / 12), 0, lean: lean, turn: -5 * swing, bend: 2, twist: 13 * swing, neck: -4, arms: arm(swing), right: arm(-swing),
                    legs: leg(path, t, x: 0.075, scale: stride, ground: { _ in ground }), rightLeg: leg(path, t + 0.5, x: 0.075, scale: stride, ground: { _ in ground }))
    }
}

/// 在坡上走：总有一只脚着地
private func walk(slope: Float) -> Motion {
    let path: Steps = [(0.245, 0.10, 14), stance(0.27), stance(0.18), stance(0.09), stance(0), stance(-0.09, 8), stance(-0.18, 26), stance(-0.27, 48),
                       (-0.26, 0.26, -48), (-0.03, 0.21, -20), (0.17, 0.15, 4), (0.27, 0.13, 16)]
    let k = tan(slope.rad), deck: Float = 0.30
    return loop(1.15, props: treadmill(slope: slope, height: deck, travel: 1.08, stripes: 4), yaw: -115) { t in
        let swing = wave(t, peak: 11.5 / 12)
        func arm(_ s: Float) -> Arm { .joint(2 - 24 * s, -6, elbow: 38 - 14 * s) }
        func side(_ phase: Float) -> Leg { leg(path, phase, x: 0.085, ground: { deck + $0 * k }, slope: slope) }
        return Pose(deck + 0.90 + 0.014 * wave(2 * t, peak: 0.55), 0, lean: 9, turn: -5 * swing, twist: 10 * swing, neck: -5, arms: arm(swing), right: arm(-swing), legs: side(t), rightLeg: side(t + 0.5))
    }
}

/// height：跑带中点的高度；travel：一个循环里跑带走多远，要和脚后退的速度一致；stripes：这段距离里有几条横纹
private func treadmill(slope: Float = 0, height: Float = 0.152, travel: Float, stripes: Int) -> [Prop] {
    let q = Quat.x(-slope), belt = V3(0, height, 0), step = travel / Float(stripes)
    func at(_ x: Float, _ y: Float, _ z: Float) -> V3 { belt + q.act(V3(x, y, z)) }
    return [.box(V3(0.62, 0.13, 1.6), at: at(0, -0.075, 0), turn: q, round: 0.03, .frame), .box(V3(0.48, 0.012, 1.52), at: at(0, -0.006, 0), turn: q, .rope),
            .beam(at(0.32, -0.05, 0.68), at(0.32, 0, 0.74) + V3(0, 1.0, 0)), .beam(at(-0.32, -0.05, 0.68), at(-0.32, 0, 0.74) + V3(0, 1.0, 0)),
            .box(V3(0.68, 0.22, 0.05), at: at(0, 0, 0.75) + V3(0, 1.03, 0), turn: .x(-20), .plate)]
        + (slope > 0 ? [.beam(at(0.26, -0.1, 0.6), V3(0.26, 0.02, 0.62), 0.03), .beam(at(-0.26, -0.1, 0.6), V3(-0.26, 0.02, 0.62), 0.03)] : [])
        + stride(from: Float(0.75), to: -0.75 + step, by: -step).map {
            Prop(shape: .box(V3(0.46, 0.004, 0.022), round: 0.001), tint: .plate, at: at(0, 0.001, $0), turn: q, drive: .slide(q.act(V3(0, 0, -step)), steps: Float(stripes)))
        }
}

// MARK: - 骑行、椭圆机、爬楼机

/// 踩踏圈：phase 0 在最高点，往前往下转。曲柄和脚踏跟着脚走
private func pedal(hip: V3, lean: Float, crank c: V3, seconds: Float, arms: Arm, props: [Prop], yaw: Float) -> Motion {
    let r: Float = 0.17, x: Float = 0.10
    func side(_ phase: Float) -> Leg {
        let a = phase * 2 * .pi, pitch = -13 + 9 * sin(a)
        let ankle = c + V3(x, r * cos(a) + 0.04, r * sin(a)) - Quat.x(-pitch).act(Body.ball)
        return .ankle(ankle.x, ankle.y, ankle.z, pitch: pitch)
    }
    let cranks: [Prop] = Side.allCases.flatMap { side -> [Prop] in
        let foot = Prop.Anchor.bone(.foot.on(side)), sole = Body.ball - V3(0, 0.04, 0)
        return [.link(.world(0.055 * side.sign, c.y, c.z), .on(foot, sole + V3(-0.045 * side.sign, 0, 0)), 0.013, .metal), .box(V3(0.09, 0.02, 0.09), at: sole, .plate, on: foot)]
    }
    return loop(seconds, props: props + cranks, yaw: yaw, cover: 3) { t in
        Pose(hip.y, hip.z, lean: lean, tilt: 1.2 * wave(t, peak: 0.3), bend: 8, side: -1.2 * wave(t, peak: 0.3), neck: -lean * 0.7, arms: arms, legs: side(t), rightLeg: side(t + 0.5))
    }
}

/// 会转的辐条，每踩一圈转两圈
private func spokes(_ hub: V3, radius r: Float, count: Int, width: Float, _ thick: Float) -> [Prop] {
    (0..<count).map { i -> Prop in
        let q = Quat.x(Float(i) / Float(count) * 360)
        return .box(V3(width, r, thick), at: hub + q.act(V3(0, r / 2, 0)), turn: q, round: 0.002, .plate)
    }.spinning(around: hub, turns: 2)
}

/// 车轮：一圈短杆拼成的圆环
private func wheel(_ hub: V3) -> [Prop] {
    let n = 20, r: Float = 0.325
    func at(_ i: Int) -> V3 { let a = Float(i) / Float(n) * 2 * .pi; return hub + V3(0, r * cos(a), r * sin(a)) }
    return (0..<n).map { .beam(at($0), at($0 + 1), 0.015, .plate) } + [.tube(0.03, 0.09, at: hub, .metal)] + spokes(hub, radius: 0.32, count: 8, width: 0.006, 0.006)
}

/// 椭圆机：脚走扁圆，同侧的手和脚一前一后
private func elliptical() -> Motion {
    let pivot = V3(0.29, 0.92, 0.50)
    func leg(_ phase: Float) -> Leg {
        let a = phase * 2 * .pi, pitch = -6 + 8 * sin(a), sole = V3(0.12, 0.30 + 0.09 * cos(a), 0.21 * sin(a))
        let ankle = sole + Quat.x(-pitch).act(V3(0, Body.ankle, -0.06))
        return .ankle(ankle.x, ankle.y, ankle.z, pitch: pitch, turn: 0)
    }
    func arm(_ phase: Float) -> Arm {
        let a = (-12 - 22 * sin(phase * 2 * .pi)).rad
        return .to(0.27, pivot.y + 0.42 * cos(a), pivot.z + 0.42 * sin(a), elbow: V3(0.5, -1, -0.4), .thumb(V3(0, 1, 0.1)))
    }
    var props: [Prop] = Side.allCases.flatMap { side -> [Prop] in
        let s = side.sign, foot = Prop.Anchor.bone(.foot.on(side))
        return [.box(V3(0.14, 0.03, 0.36), at: V3(0, -Body.ankle - 0.016, 0.06), .plate, on: foot), .link(.on(foot, V3(0, -0.11, 0.16)), .world(0.11 * s, 0.36, 0.82), 0.02, .frame),
                .link(.on(foot, V3(0.10 * s, -0.10, 0.20)), .world(pivot.x * s, pivot.y, pivot.z), 0.017, .frame), .link(.world(pivot.x * s, pivot.y, pivot.z), .grip(side), 0.017, .frame),
                .tube(0.019, 0.20, at: V3(0, 0, 0.03), turn: .y(90), .pad, on: .grip(side)), .tube(0.035, 0.05, at: V3(pivot.x * s, pivot.y, pivot.z), .metal)]
    }
    props += [.tube(0.29, 0.16, at: V3(0, 0.36, 0.86), .plate), .tube(0.20, 0.17, at: V3(0, 0.36, 0.86), .frame), .beam(V3(0, 0.05, -0.55), V3(0, 0.05, 1.05), 0.035), .beam(V3(-0.26, 0.035, -0.55), V3(0.26, 0.035, -0.55), 0.035), .beam(V3(-0.26, 0.035, 1.05), V3(0.26, 0.035, 1.05), 0.035),
              .beam(V3(0, 0.4, 0.72), V3(0, 1.30, 0.60), 0.035), .beam(V3(-pivot.x, pivot.y, pivot.z), pivot, 0.018), .beam(V3(0, pivot.y, pivot.z), V3(0, pivot.y, 0.65), 0.025), .box(V3(0.30, 0.20, 0.05), at: V3(0, 1.36, 0.60), turn: .x(-20), .plate)]
    return loop(1.4, props: props, yaw: -58, cover: 3) { t in
        let swing = wave(t, peak: 0.25)
        return Pose(1.115 + 0.012 * wave(2 * t, peak: 0.25), 0, lean: 4, turn: -4 * swing, twist: 9 * swing, arms: arm(t), right: arm(t + 0.5), legs: leg(t), rightLeg: leg(t + 0.5))
    }
}

/// 爬楼机：台阶像自动扶梯一样往下滚，人在原地往上迈。一个循环滚两级，左右脚各踩一级
private func stairs() -> Motion {
    let rise: Float = 0.20, depth: Float = 0.25, top: Float = 0.66, z0: Float = 0.10, down = V3(0, -rise, -depth), landed: Float = 0.60
    func leg(_ phase: Float) -> Leg {
        let t = phase.truncatingRemainder(dividingBy: 1)
        // 踩住后跟着台阶走，然后抬脚迈上两级之后的那一级
        let ride = down * 2 * min(t, landed), u = max(0, (t - landed) / (1 - landed)), back = u * u * (3 - 2 * u), lift = sin(u * .pi)
        let p = V3(0.105, top + Body.ankle, z0 - 0.02) + ride * (1 - back) + V3(0, 0.13 * lift + 0.05 * sin(min(1, u * 2) * .pi), -0.06 * lift)
        return .ankle(p.x, p.y, p.z, pitch: -38 * sin(min(1, u * 1.6) * .pi) * (u > 0 ? 1 : 0), turn: 4)
    }
    let steps: [Prop] = (-2...2).map { k in
        Prop(shape: .box(V3(0.50, 0.11, depth + 0.02), round: 0.012), tint: .plate, at: V3(0, top - 0.055, z0) - down * Float(k), framed: false, drive: .slide(down, steps: 2))
    }
    let slope = Quat.x(-atan2(rise, depth) * 180 / .pi), middle = V3(0, top - 0.17, z0 + 0.02)
    var props = steps
    for s in [Float(-1), 1] {
        props += [.box(V3(0.045, 0.26, 1.45), at: middle + V3(0.285 * s, 0, 0), turn: slope, round: 0.02, .frame), .beam(V3(0.285 * s, 0, -0.42), V3(0.285 * s, 0.16, -0.42), 0.03), .beam(V3(0.285 * s, 0, 0.62), V3(0.285 * s, 1.0, 0.62), 0.03),
                  .beam(V3(0.32 * s, 1.72, 0.52), V3(0.32 * s, 1.40, -0.22), 0.02, .metal), .beam(V3(0.32 * s, 1.40, -0.22), V3(0.29 * s, 0.35, -0.30), 0.02, .metal), .beam(V3(0.285 * s, 0.03, -0.62), V3(0.285 * s, 0.03, 0.85), 0.03)]
    }
    props += [.box(V3(0.56, 1.22, 0.24), at: V3(0, 0.61, 0.78), round: 0.03, .frame), .beam(V3(0, 1.2, 0.76), V3(0, 1.85, 0.62), 0.04), .beam(V3(-0.32, 1.72, 0.52), V3(0.32, 1.72, 0.52), 0.02, .metal), .box(V3(0.36, 0.24, 0.05), at: V3(0, 1.92, 0.60), turn: .x(-20), .plate),
              .box(V3(0.52, 0.20, 0.16), at: V3(0, 0.10, -0.60), round: 0.03, .frame)]
    return loop(1.7, keys: 20, props: props, yaw: -112, cover: 1) { t in
        let sway = wave(t, peak: 0.3)
        return Pose(top + 0.70, -0.09, x: 0.012 * sway, lean: 12, tilt: -2 * sway, side: 2 * sway, twist: 4 * sway, neck: -8,
                    arms: .to(0.32, 1.555, 0.14, elbow: V3(0.6, -0.8, -1), .thumb(V3(0, 0.4, 1))), legs: leg(t), rightLeg: leg(t + 0.5))
    }
}

// MARK: - 划船机、游泳

private func ramp(_ t: Float, _ a: Float, _ b: Float) -> Float { let u = min(1, max(0, (t - a) / (b - a))); return u * u * (3 - 2 * u) }

/// 发力：先蹬腿，再后倾，最后拉臂；还原顺序相反。发力占三分之一时间
private func row() -> Motion {
    let feet = Leg.ankle(0.10, 0.27, 0.50, pitch: 38, turn: 4, knee: V3(0.12, 1, 0))
    var props: [Prop] = [.box(V3(0.07, 0.06, 2.05), at: V3(0, 0.30, 0.10), .metal), .beam(V3(0, 0.30, -0.80), V3(0, 0.03, -0.86), 0.025), .beam(V3(-0.22, 0.03, -0.86), V3(0.22, 0.03, -0.86), 0.025), .beam(V3(-0.28, 0.03, 1.2), V3(0.28, 0.03, 1.2), 0.03), .beam(V3(0, 0.03, 1.2), V3(0, 0.4, 1.2), 0.04),
                         .tube(0.27, 0.12, at: V3(0, 0.46, 1.22), .plate), .tube(0.19, 0.13, at: V3(0, 0.46, 1.22), .frame), .beam(V3(0, 0.6, 1.15), V3(0, 1.02, 0.98), 0.02), .box(V3(0.18, 0.15, 0.03), at: V3(0, 1.06, 0.97), turn: .x(-15), .plate),
                         .box(V3(0.28, 0.05, 0.24), at: V3(0, -0.125, -0.02), round: 0.024, .pad, on: .bone(.pelvis)), .link(.hands, .world(0, 0.62, 1.10), 0.006)]
    for s in [Float(-1), 1] { props.append(.box(V3(0.12, 0.03, 0.31), at: V3(0.10 * s, 0.27, 0.50) + Quat.x(-38).act(V3(0, -0.10, 0.06)), turn: .x(-38), .plate)) }
    return loop(2.6, keys: 24, props: props + .handle(0.46), yaw: -72, cover: 8) { t in
        let legs = ramp(t, 0, 0.24) - ramp(t, 0.62, 1), back = ramp(t, 0.12, 0.30) - ramp(t, 0.50, 0.68), pull = ramp(t, 0.20, 0.35) - ramp(t, 0.40, 0.54)
        var p = Pose(0.475, lerp(0.10, -0.31, legs), lean: lerp(8, -6, back), bend: lerp(24, -12, back), neck: lerp(-16, 6, back), legs: feet)
        let s = Skeleton(p), far = s[.clavicle].p + V3(0, -0.16, 0.585), near = s[.chest].point(V3(0, 0.05, 0.15))
        p.arms = [Arm](repeating: .to(0.19, lerp(far.y, near.y, pull), lerp(far.z, near.z, pull), elbow: V3(0.45, -0.45, -1), .thumb(.inward)), count: 2)
        return p
    }
}

/// 自由泳：身体随划水左右转，一臂划水时另一臂在空中移臂，每个周期打六次腿
private func freestyle() -> Motion {
    // 手的位置，相对胸廓：x 往外、y 往头顶、z 往胸前（水下）；从入水开始
    let path: [(V3, elbow: V3)] = [(V3(0.16, 0.61, 0.04), V3(1, 0, -0.3)), (V3(0.17, 0.60, 0.09), V3(1, 0, -0.4)), (V3(0.20, 0.50, 0.24), V3(1, 0.3, -0.5)), (V3(0.20, 0.28, 0.40), V3(1, 0.3, -0.5)),
                                   (V3(0.14, 0.02, 0.47), V3(1, 0, -0.4)), (V3(0.15, -0.25, 0.38), V3(1, 0, -0.5)), (V3(0.20, -0.46, 0.20), V3(1, 0, -0.8)), (V3(0.25, -0.50, 0.03), V3(0.6, 0, -1)),
                                   (V3(0.36, -0.33, -0.07), V3(0.3, 0, -1)), (V3(0.43, -0.05, -0.11), V3(0.1, 0, -1)), (V3(0.39, 0.24, -0.10), V3(0.3, 0, -1)), (V3(0.25, 0.49, -0.04), V3(0.7, 0, -0.8))]
    func arm(_ phase: Float) -> Arm {
        let u = phase.truncatingRemainder(dividingBy: 1) * 12, i = Int(u), f = u - Float(i), a = path[i % 12], b = path[(i + 1) % 12], p = lerp(a.0, b.0, f), e = lerp(a.elbow, b.elbow, f)
        return .to(p.x, p.y, p.z, elbow: e, .roll(-90), in: .chest, open: true)
    }
    func leg(_ phase: Float) -> Leg { let k = wave(3 * phase); return .joint(1 + 9 * k, out: 2, turn: -5, knee: 11 - 8 * wave(3 * phase, peak: 0.25), ankle: -42) }
    // 只在远侧放一条水道线，交代水面高度又不挡人
    let lane: [Prop] = (0..<22).map { .tube(0.032, 0.10, at: V3(0.68, 0.84, -1.35 + Float($0) * 0.125), turn: .y(90), $0 % 4 < 2 ? .plate : .metal, framed: false) }
    return loop(1.9, keys: 24, props: lane, yaw: -62, pitch: 20, cover: 18) { t in
        Pose(0.80, -0.2, lean: 88, tilt: 28 * wave(t, peak: 0.12), neck: -14, arms: arm(t), right: arm(t + 0.5), legs: leg(t), rightLeg: leg(t + 1.0 / 6))
    }
}

// MARK: - 跳绳

/// 绳子绕两手连线转，从头顶、身前、脚下、身后绕过来；手腕只画小圈
private func jumpRope() -> Motion {
    let n = 16
    // 绳子的形状：两手之间一条 U 形线，t = 0 时最低点在脚下
    let points = (0...20).map { i -> V3 in
        let a = (Float(i) * 9).rad, c = cos(a)
        return V3((c < 0 ? -1 : 1) * 0.47 * pow(abs(c), 0.77), -0.93 * pow(max(0, sin(a)), 0.77), 0)
    }
    let rope: [Prop] = zip(points, points.dropFirst()).map { a, b in .tube(0.007, simd_length(b - a) + 0.004, at: (a + b) / 2, turn: Prop.along(b - a), .plate, on: .hands) }
    let handles: [Prop] = [Float(-1), 1].map { .tube(0.013, 0.17, at: V3($0 * 0.40, 0, 0), .plate, on: .hands) }
    return loop(0.56, keys: n, props: rope.spinning() + handles, yaw: -40, cover: 8) { t in
        let u = t - t.rounded(), air = max(0, 0.05 * (1 - u * u / 0.07)), dip = max(0, 1 - pow((abs(u) - 0.5) / 0.24, 2)), a = t * 2 * .pi
        return Pose(0.955 + air - 0.03 * dip, 0, lean: 3, bend: 2, neck: 2, arms: .to(0.36, 0.955 - 0.022 * cos(a), 0.14 - 0.022 * sin(a), elbow: V3(0.4, -0.3, -1), .thumb(V3(1, 0, 0.1))),
                    legs: .plant(0.065, 0, y: air, turn: 6, heel: 26 - 14 * dip))
    }
}
