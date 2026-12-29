import simd

extension MotionLibrary {
    static func cardio(_ key: String) -> Motion? {
        switch key {
        case "treadmill_run": return run(ground: 0.152, props: treadmill(travel: 1.74, stripes: 6), yaw: -60)
        case "outdoor_run": return run(stride: 1.12, seconds: 0.70, lean: 10, props: .track(travel: 1.74 * 1.12), yaw: -75)
        case "incline_walk": return inclineWalk()
        case "stationary_bike": return stationaryBike()
        case "cycling": return roadBike()
        case "elliptical": return elliptical()
        case "rowing_machine": return row()
        case "stair_climber": return stairs()
        case "jump_rope": return jumpRope()
        case "swimming": return freestyle()
        default: return nil
        }
    }
}

// MARK: - 走路

/// 走路的脚：脚跟先着地，全脚掌踩实，再用前脚掌蹬离。踩住的脚跟着地面匀速往后退，正好和地面标线、跑带一样快
struct Gait {
    /// 一个循环地面往后走多远
    var travel: Float
    /// 着地时脚踝在髋前面多远
    var front: Float
    /// 踩在地上占多少时间；另一只脚错开半个循环
    var stance: Float = 0.62
    /// 迈步时脚离地多高
    var lift: Float = 0.045
    /// 脚的角度，脚尖上翘为正：着地时、踩实时、蹬离时（写正数）
    var strike: Float = 16, flat: Float = 0, push: Float = 46
    var x: Float = 0.09, turn: Float = 5, knee = V3.forward
    /// 地面中点和坡度
    var origin = V3.zero, slope: Float = 0

    /// 脚踝在哪。脚尖上翘时以脚跟为支点，脚跟抬起时以前脚掌为支点
    private func planted(_ z: Float, _ angle: Float) -> V3 {
        let pivot = angle > 0 ? V3(0, -Body.ankle, -0.055) : Body.ball
        return V3(x, Body.ankle, z) + Quat.y(turn).act(pivot - Quat.x(-angle).act(pivot))
    }
    func leg(_ phase: Float) -> Leg {
        let t = phase - phase.rounded(.down)
        var angle: Float, p: V3, toe: Float
        if t < stance {
            angle = lerp(strike, flat, ramp(t, 0, 0.12)) - (push + flat) * ramp(t, stance * 0.5, stance)
            p = planted(front - travel * t, angle)
            toe = max(0, -angle)
        } else {
            let u = (t - stance) / (1 - stance), a = planted(front - travel * stance, -push), b = planted(front, strike), v = -travel * (1 - stance), u2 = u * u, u3 = u2 * u
            angle = track(u, [-push, -push * 0.92, lerp(-push, strike, 0.48), lerp(-push, strike, 0.9), strike + 4, strike], at: [0, 0.14, 0.38, 0.66, 0.88, 1])
            p = a + (b - a) * (3 * u2 - 2 * u3) + V3(0, lift * track(u, [0, 1, 0.72, 0], at: [0, 0.36, 0.84, 1]), v * (2 * u3 - 3 * u2 + u))
            toe = push * (1 - ramp(u, 0.05, 0.6))
        }
        let q = Quat.x(-slope), at = origin + q.act(V3(0, p.y, p.z))
        return Leg(reach: .ankle(V3(p.x, at.y, at.z), pitch: angle + slope, turn: turn, knee: knee), toe: toe)
    }
    /// 取一圈关键姿势。t：左脚着地后走了多少
    func motion(_ seconds: Float, keys n: Int = 20, props: [Prop], yaw: Float, pitch: Float = 10, cover: Int = 0, _ pose: (Float, Leg, Leg) -> Pose) -> Motion {
        Motion((0..<n).map { let t = Float($0) / Float(n); return .init(pose(t, leg(t), leg(t + 0.5)), move: seconds / Float(n)) }, props: props, yaw: yaw, pitch: pitch, smooth: true, cover: cover)
    }
}

// MARK: - 跑步、坡度走

/// 一个周期里的起伏：1 在 peak 处最大
private func wave(_ phase: Float, peak: Float = 0) -> Float { cos((phase - peak) * 2 * .pi) }

/// 跑：每只脚着地占三分之一多一点，左右脚相差半个周期，中间有一小段两脚都离地
private func run(ground: Float = 0, stride: Float = 1, seconds: Float = 0.72, lean: Float = 7, props: [Prop] = [], yaw: Float) -> Motion {
    let travel = 1.74 * stride, front = 0.27 * stride, stance: Float = 0.345
    /// 前脚掌踩住往后走。heel：脚跟抬起多少度，以前脚掌为支点
    func planted(_ t: Float) -> (z: Float, y: Float, heel: Float) {
        let heel = 50 * ramp(t, 0.16, 0.38) / ramp(stance, 0.16, 0.38), a = Quat.x(heel).act(Body.ball)
        return (front - travel * t - a.z, 0.025 - a.y, heel)
    }
    let land = planted(0), off = planted(stance)
    // 离地后脚跟往臀部收，膝盖带到前面，小腿放下来，着地前脚已经在往后走
    let time: [Float] = [stance, 5 / 12, 0.5, 7 / 12, 8 / 12, 0.75, 10 / 12, 11 / 12, 1]
    let z = [off.z] + [-0.46, -0.445, -0.265, 0, 0.25, 0.37, 0.285].map { $0 * stride } + [land.z], y = [off.y, 0.31, 0.50, 0.56, 0.49, 0.37, 0.24, 0.142, land.y], pitch: [Float] = [-off.heel, -85, -98, -72, -38, -12, 5, 6, 0]
    func leg(_ phase: Float) -> Leg {
        let t = phase - phase.rounded(.down)
        if t < stance {
            let p = planted(t)
            return Leg(reach: .ankle(V3(0.075, p.y + ground, p.z), pitch: -p.heel, turn: 4, knee: .forward), toe: p.heel)
        }
        // 脚趾离地后慢慢松开，不一下子弹回去
        return Leg(reach: .ankle(V3(0.075, track(t, y, at: time) + ground, track(t, z, at: time)), pitch: track(t, pitch, at: time), turn: 4, knee: .forward), toe: lerp(off.heel, 0, ramp(t, stance + 0.005, stance + 0.20)) + 6 * (ramp(t, 0.5, 0.7) - ramp(t, 0.85, 1)))
    }
    return .loop(seconds, keys: 24, props: props, yaw: yaw, cover: 18) { t in
        // 大腿在 10/12 处摆到最前，同侧手臂这时在最后；头一直朝前，肩和髋反着转
        let swing = wave(t, peak: 10 / 12)
        func arm(_ s: Float) -> Arm { .joint(4 - 36 * s, -10, elbow: 92 - 12 * s) }
        return Pose(ground + 0.912 + 0.022 * wave(2 * t, peak: 10 / 12), 0, lean: lean, turn: -5 * swing, tilt: 1.6 * wave(t, peak: 0.12), bend: 2, side: -1.6 * wave(t, peak: 0.12), twist: 13 * swing, neck: -4, arms: arm(swing), right: arm(-swing), legs: leg(t), rightLeg: leg(t + 0.5))
            .with { $0.look = -8 * swing }
    }
}

/// 在坡上走：总有一只脚着地，身体跟着坡往前倾
private func inclineWalk() -> Motion {
    let deck: Float = 0.30, gait = Gait(travel: 1.08, front: 0.235, stance: 0.60, lift: 0.075, strike: 9, push: 44, x: 0.085, turn: 4, origin: V3(0, deck, 0), slope: 10)
    return gait.motion(1.15, props: treadmill(slope: 10, height: deck, travel: 1.08, stripes: 4), yaw: -115) { t, legs, right in
        let swing = wave(t, peak: 0.98), sway = wave(t, peak: 0.30)
        func arm(_ s: Float) -> Arm { .joint(2 - 24 * s, -6, elbow: 38 - 14 * s) }
        return Pose(deck + 0.90 + 0.013 * wave(2 * t, peak: 0.58), 0, x: 0.012 * sway, lean: 9, turn: -5 * swing, tilt: 1.8 * sway, side: -1.8 * sway, twist: 10 * swing, neck: -5, arms: arm(swing), right: arm(-swing), legs: legs, rightLeg: right)
            .with { $0.look = -5 * swing }
    }
}

/// height：跑带中点的高度；travel：一个循环里跑带走多远，要和脚后退的速度一致；stripes：这段距离里有几条横纹
private func treadmill(slope: Float = 0, height: Float = 0.152, travel: Float, stripes: Int) -> [Prop] {
    let q = Quat.x(-slope), belt = V3(0, height, 0), step = travel / Float(stripes)
    func at(_ x: Float, _ y: Float, _ z: Float) -> V3 { belt + q.act(V3(x, y, z)) }
    // 底座、跑带、两边的踏板、前面的电机罩
    var p: [Prop] = [.box(V3(0.62, 0.11, 1.56), at: at(0, -0.080, 0), turn: q, round: 0.03, .frame), .box(V3(0.48, 0.012, 1.52), at: at(0, -0.006, 0), turn: q, .rope), .box(V3(0.58, 0.10, 0.20), at: at(0, -0.012, 0.74), turn: q, round: 0.035, .frame)]
    p += sides { s in
        let foot = at(s * 0.32, -0.05, 0.68), top = at(s * 0.32, 0, 0.74) + V3(0, 1.0, 0)
        return [.box(V3(0.075, 0.022, 1.44), at: at(s * 0.283, -0.010, -0.04), turn: q, round: 0.008, .plate), .beam(foot, top),
                .pipe([top + V3(0, -0.16, -0.02), top + V3(0, -0.10, -0.10), top + V3(0, -0.10, -0.19)], 0.016, .metal), .tube(0.030, 0.05, at: at(s * 0.27, -0.045, -0.77), .metal)]
    }
    p.append(.box(V3(0.68, 0.22, 0.05), at: at(0, 0, 0.75) + V3(0, 1.03, 0), turn: .x(-20), round: 0.02, .plate))
    if slope > 0 { p += sides { s in [.beam(at(s * 0.26, -0.1, 0.6), V3(s * 0.26, 0.02, 0.62), 0.03)] } }
    return p + stride(from: Float(0.62), to: -0.75 + step, by: -step).map {
        Prop(shape: .box(V3(0.46, 0.004, 0.022), round: 0.001), tint: .plate, at: at(0, 0.001, $0), turn: q, drive: .slide(q.act(V3(0, 0, -step)), steps: Float(stripes)))
    }
}

// MARK: - 骑行

/// 踩踏圈：phase 0 在最高点，往前往下转。脚踏中心正好在 17 厘米的圆上，曲柄和脚踏跟着脚走
private func pedal(hip: V3, lean: Float, crank c: V3, seconds: Float, arms: Arm, props: [Prop], yaw: Float) -> Motion {
    let r: Float = 0.17, x: Float = 0.10, sole = Body.ball - V3(0, 0.040, 0)
    func side(_ phase: Float) -> Leg {
        // 往下踩时脚跟沉一点，往上提时脚跟抬起来
        let a = phase * 2 * .pi, pitch = -13 + 9 * sin(a), ankle = c + V3(x, r * cos(a), r * sin(a)) - Quat.x(-pitch).act(sole)
        return .ankle(ankle.x, ankle.y, ankle.z, pitch: pitch, turn: 0)
    }
    let cranks: [Prop] = Side.allCases.flatMap { side -> [Prop] in
        let foot = Prop.Anchor.bone(.foot.on(side)), s = side.sign
        return [.link(.world(0.038 * s, c.y, c.z), .on(foot, sole + V3(-0.062 * s, 0, 0)), 0.011, .metal), .box(V3(0.09, 0.018, 0.085), at: sole, round: 0.006, .plate, on: foot), .tube(0.007, 0.065, at: sole + V3(-0.047 * s, 0, 0), .metal, on: foot)]
    }
    return .loop(seconds, props: props + cranks, yaw: yaw, cover: 4) { t in
        let sway = wave(t, peak: 0.3)
        return Pose(hip.y + 0.003 * wave(2 * t, peak: 0.3), hip.z, x: 0.006 * sway, lean: lean, tilt: 1.2 * sway, bend: 8, side: -1.2 * sway, neck: -lean * 0.7, arms: arms, legs: side(t), rightLeg: side(t + 0.5))
    }
}

/// 会转的辐条，每踩一圈转两圈
private func spokes(_ hub: V3, radius r: Float, count: Int, width: Float, _ thick: Float) -> [Prop] {
    (0..<count).map { i -> Prop in
        let q = Quat.x(Float(i) / Float(count) * 360)
        return .box(V3(width, r, thick), at: hub + q.act(V3(0, r / 2, 0)), turn: q, round: 0.002, .plate)
    }.spinning(around: hub, turns: 2)
}
/// 车轮：外胎、轮圈、花鼓、辐条
private func wheel(_ hub: V3) -> [Prop] {
    func ring(_ r: Float) -> [V3] { (0..<28).map { let a = Float($0) / 28 * 2 * .pi; return hub + V3(0, r * cos(a), r * sin(a)) } }
    return [.pipe(ring(0.325), 0.015, closed: true, .plate), .pipe(ring(0.305), 0.009, closed: true, .frame), .tube(0.022, 0.09, at: hub, .metal)] + spokes(hub, radius: 0.305, count: 10, width: 0.005, 0.005)
}

private func stationaryBike() -> Motion {
    let crank = V3(0, 0.36, 0.04), saddle = V3(0, 0.96, -0.24), bar = V3(0, 1.09, 0.48), hub = V3(0, 0.36, 0.56)
    var p: [Prop] = [.beam(V3(0, 0.06, -0.55), V3(0, 0.06, 0.72), 0.03), .beam(V3(-0.26, 0.03, -0.55), V3(0.26, 0.03, -0.55), 0.03), .beam(V3(-0.26, 0.03, 0.72), V3(0.26, 0.03, 0.72), 0.03)]
    p += [.beam(V3(0, 0.06, 0.10), saddle, 0.028), .beam(V3(0, 0.06, 0.20), bar, 0.028), .beam(crank, hub, 0.03), .beam(hub, V3(0, 0.06, 0.62), 0.03)]
    p += [.lathe([SIMD2(-0.025, 0), SIMD2(-0.025, 0.238), SIMD2(-0.018, 0.25), SIMD2(0.018, 0.25), SIMD2(0.025, 0.238), SIMD2(0.025, 0)], at: hub, .plate), .tube(0.19, 0.06, at: hub, .metal), .tube(0.028, 0.10, at: hub, .metal), .tube(0.088, 0.05, at: crank, .plate), .tube(0.022, 0.116, at: crank, .metal)]
    p += spokes(hub, radius: 0.18, count: 5, width: 0.066, 0.012)
    // 车座前窄后宽，车把两头往前弯
    p += [.box(V3(0.17, 0.055, 0.15), at: saddle + V3(0, 0, -0.055), round: 0.027, .pad), .box(V3(0.075, 0.048, 0.22), at: saddle + V3(0, 0.002, 0.045), round: 0.023, .pad),
          .pipe([bar + V3(-0.18, 0.06, 0.17), bar + V3(-0.215, 0.012, 0.06), bar + V3(-0.215, 0, 0), bar + V3(-0.12, 0, 0), bar + V3(0.12, 0, 0), bar + V3(0.215, 0, 0), bar + V3(0.215, 0.012, 0.06), bar + V3(0.18, 0.06, 0.17)], 0.016, .plate)]
    return pedal(hip: V3(0, 1.075, -0.23), lean: 34, crank: crank, seconds: 0.8, arms: .to(0.165, 1.092, 0.48, elbow: V3(0.5, -1, -0.2), .thumb(.inward)), props: p, yaw: -62)
}

private func roadBike() -> Motion {
    let crank = V3(0, 0.28, 0), rear = V3(0, 0.34, -0.42), front = V3(0, 0.34, 0.62), saddle = V3(0, 0.90, -0.20), head = V3(0, 0.82, 0.42), seat = V3(0, 0.80, -0.165)
    var p = wheel(rear) + wheel(front)
    p += [.beam(crank, saddle, 0.017), .beam(crank, head, 0.022), .beam(seat, head, 0.018), .beam(head, V3(0, 0.90, 0.47), 0.014)]
    // 后叉、前叉都是左右两根，夹着轮子
    p += sides { s in
        let x = V3(s * 0.040, 0, 0)
        return [.beam(crank + x, rear + x, 0.009), .beam(seat + x * 0.4, rear + x, 0.008), .beam(head + x * 0.7, front + x, 0.011)]
    }
    p += [.tube(0.085, 0.008, at: crank + V3(-0.045, 0, 0), .plate), .tube(0.018, 0.105, at: crank, .metal)]
    p += [.box(V3(0.14, 0.045, 0.13), at: saddle + V3(0, 0.005, -0.06), round: 0.022, .pad), .box(V3(0.06, 0.040, 0.21), at: saddle + V3(0, 0.006, 0.04), round: 0.019, .pad)]
    // 弯把：横把往前，再往下弯回来
    let half = [V3(0.06, 0.90, 0.47), V3(0.185, 0.90, 0.47), V3(0.20, 0.905, 0.49), V3(0.20, 0.948, 0.59), V3(0.20, 0.895, 0.635), V3(0.20, 0.82, 0.62), V3(0.20, 0.765, 0.56), V3(0.20, 0.76, 0.50)]
    p.append(.pipe(half.reversed().map { V3(-$0.x, $0.y, $0.z) } + half, 0.0145, .plate))
    p.append(.ball(0.108, at: V3(0, 0.150, -0.020), .plate, on: .bone(.head)))
    return pedal(hip: V3(0, 1.005, -0.20), lean: 47, crank: crank, seconds: 0.7, arms: .to(0.20, 0.9265, 0.54, elbow: V3(0.6, -1, -0.5), .thumb(V3(0, 0.43, 1))), props: p, yaw: -72)
}

// MARK: - 椭圆机、爬楼机

/// 椭圆机。踏板长杆前头装在飞轮的曲柄上，后头是在地轨上来回滚的轮子，脚就走出一个扁圆；摆把的下端用一根短连杆接在长杆上，所以同侧的手和脚一前一后
private func elliptical() -> Motion {
    let hub = V3(0, 0.36, 0.86), r: Float = 0.21, bar: Float = 1.5, rail: Float = 0.10, pivot = V3(0.285, 0.92, 0.47), lower: Float = 0.55, rod: Float = 0.30, upper: Float = 0.42
    // 站的地方在长杆的 0.43 处、比杆高 7 厘米；短连杆接在 0.62 处。脚掌比长杆低头 14 度，脚走到后上方时脚跟抬起来，前脚掌不离开踏板
    let stand: Float = 0.43, joint: Float = 0.62, x: Float = 0.12, tip: Float = 14
    let along = Quat.x(-tip).act(.forward), under = V3(0, -0.055, -0.06) - Quat.x(-tip).act(.up) * 0.045
    /// 一侧某一刻：脚踝、脚尖上翘角度、摆把转了多少
    func side(_ phase: Float) -> (ankle: V3, pitch: Float, heel: Float, handle: Float) {
        let a = phase * 2 * .pi, pin = V3(x, hub.y + r * cos(a), hub.z + r * sin(a)), roll = V3(x, rail, pin.z - sqrt(bar * bar - (pin.y - rail) * (pin.y - rail)))
        let slope = asin((pin.y - rail) / bar), heel = 22 * pow(0.5 + 0.5 * wave(phase, peak: 0.86), 2), flat = slope * 180 / .pi - tip, pitch = flat - heel, ankle = lerp(roll, pin, stand) - Quat.x(-flat).act(under) - Quat.x(-pitch).act(Body.ball)
        // 两圆交点：摆把下端离转轴 lower，离短连杆那头 rod
        let e = lerp(roll, pin, joint) - pivot, d = simd_length(SIMD2(e.y, e.z)), open = acos(min(1, (lower * lower + d * d - rod * rod) / (2 * lower * d)))
        return (ankle, pitch, heel, atan2(e.z, -e.y) + open)
    }
    func leg(_ phase: Float) -> Leg { let s = side(phase); return Leg(reach: .ankle(s.ankle, pitch: s.pitch, turn: 0, knee: .forward), toe: s.heel) }
    func arm(_ phase: Float) -> Arm {
        let a = -side(phase).handle, d = V3(0, cos(a), sin(a))
        return .to(pivot.x, pivot.y + upper * d.y, pivot.z + upper * d.z, elbow: V3(0.5, -1, -0.4), .thumb(d))
    }
    var props: [Prop] = Side.allCases.flatMap { side -> [Prop] in
        let s = side.sign, foot = Prop.Anchor.bone(.toes.on(side)), swing = Prop.Anchor.swing(V3(s * pivot.x, pivot.y, pivot.z), to: .grip(side))
        let tail = under - along * (bar * stand), pin = under + along * (bar * (1 - stand)), link = under + along * (bar * (joint - stand)), out = V3(s * (pivot.x - x), 0, 0)
        // 摆把是一整根直杆，绕中间的转轴摆；下端用短连杆接到长杆上
        let low = Prop.End.on(swing, V3(0, -lower, 0))
        return [.box(V3(0.14, 0.028, 0.36), at: V3(0, -0.041, -0.06), round: 0.012, .plate, on: foot), .link(.on(foot, tail), .on(foot, pin), 0.021, .frame), .lathe([Prop].head(0.036, 0.034), at: tail, .plate, on: foot), .lathe([Prop].head(0.030, 0.05), at: pin, .metal, on: foot),
                .link(.on(foot, pin + V3(-s * 0.026, 0, 0)), .world((x - 0.026) * s, hub.y, hub.z), 0.017, .metal),
                .tube(0.013, pivot.x - x + 0.03, at: link + out * 0.5, .metal, on: foot),
                .tube(0.017, upper + lower + 0.06, at: V3(0, (upper - lower) / 2 + 0.03, 0), turn: .z(90), .frame, on: swing), .link(low, .on(foot, link + out), 0.013, .metal), .tube(0.019, 0.20, at: V3(0, upper + 0.03, 0), turn: .z(90), .pad, on: swing), .lathe([Prop].head(0.035, 0.05), at: V3(pivot.x * s, pivot.y, pivot.z), .metal)]
    }
    props += [.tube(0.29, 0.13, at: hub, .plate), .tube(0.20, 0.14, at: hub, .frame), .tube(0.030, 0.20, at: hub, .metal), .beam(V3(0, 0.05, -0.90), V3(0, 0.05, 1.05), 0.032), .beam(V3(-0.26, 0.035, 1.05), V3(0.26, 0.035, 1.05), 0.032), .beam(V3(-0.26, 0.032, -0.90), V3(0.26, 0.032, -0.90), 0.030),
              .beam(V3(0, 0.4, 0.72), V3(0, 1.30, 0.60), 0.035), .beam(V3(-pivot.x, pivot.y, pivot.z), pivot, 0.016, .metal), .beam(V3(0, pivot.y, pivot.z), V3(0, pivot.y, 0.65), 0.025), .box(V3(0.30, 0.20, 0.05), at: V3(0, 1.36, 0.60), turn: .x(-20), round: 0.02, .plate)]
    props += sides { s in [.box(V3(0.055, 0.030, 0.52), at: V3(s * x, 0.049, -0.62), round: 0.008, .metal)] }
    return .loop(1.4, keys: 16, props: props, yaw: -58, cover: 4) { t in
        let swing = wave(t, peak: 0.25), sway = wave(t, peak: 0.40)
        return Pose(1.075 + 0.010 * wave(2 * t, peak: 0.25), 0, x: 0.010 * sway, lean: 4, turn: -4 * swing, tilt: 1.2 * sway, side: -1.2 * sway, twist: 9 * swing, arms: arm(t), right: arm(t + 0.5), legs: leg(t), rightLeg: leg(t + 0.5))
            .with { $0.look = -5 * swing }
    }
}

/// 爬楼机：台阶像自动扶梯一样往下滚，人在原地往上迈。一个循环滚两级，左右脚各踩一级
private func stairs() -> Motion {
    let rise: Float = 0.20, depth: Float = 0.25, top: Float = 0.66, z0: Float = 0.10, down = V3(0, -rise, -depth), landed: Float = 0.60
    /// 脚踝落在台阶中间靠后 6 厘米，前脚掌、脚尖都在这一级上
    let home = V3(0.105, top + Body.ankle, z0 - 0.055)
    func leg(_ phase: Float) -> Leg {
        let t = phase - phase.rounded(.down)
        // 踩住后跟着台阶走，快到底时脚跟先抬起来
        func ride(_ t: Float) -> (p: V3, heel: Float) {
            let heel = 30 * ramp(t, landed - 0.16, landed + 0.02)
            return (home + down * 2 * t + Body.ball - Quat.x(heel).act(Body.ball), heel)
        }
        if t < landed { let r = ride(t); return Leg(reach: .ankle(r.p, pitch: -r.heel, turn: 4, knee: .forward), toe: r.heel) }
        // 再迈上两级之后的那一级：先提起来，越过台阶边再往前放；离开和踩上时都和台阶一样快
        let u = (t - landed) / (1 - landed), off = ride(landed), v = down * 2 * (1 - landed), u2 = u * u, u3 = u2 * u, a = off.p, b = home
        var p = a + (b - a) * (3 * u2 - 2 * u3) + v * (2 * u3 - 3 * u2 + u)
        p += V3(0, 0.200 * track(u, [0, 0.66, 1, 0.52, 0], at: [0, 0.17, 0.50, 0.80, 1]), -0.105 * track(u, [0, 1, 0.55, 0], at: [0, 0.30, 0.68, 1]))
        return Leg(reach: .ankle(p, pitch: track(u, [-off.heel, -off.heel, -20, -11, 0], at: [0, 0.10, 0.40, 0.70, 1]), turn: 4, knee: .forward), toe: off.heel * (1 - ramp(u, 0, 0.45)))
    }
    let steps: [Prop] = (-2...2).map { k in
        Prop(shape: .box(V3(0.50, 0.11, depth + 0.02), round: 0.012), tint: .plate, at: V3(0, top - 0.055, z0) - down * Float(k), framed: false, drive: .slide(down, steps: 2))
    }
    let slope = Quat.x(-atan2(rise, depth) * 180 / .pi), middle = V3(0, top - 0.17, z0 + 0.02)
    var props = steps
    for s in [Float(-1), 1] {
        props += [.box(V3(0.045, 0.26, 1.45), at: middle + V3(0.285 * s, 0, 0), turn: slope, round: 0.02, .frame), .beam(V3(0.285 * s, 0, -0.42), V3(0.285 * s, 0.16, -0.42), 0.03), .beam(V3(0.285 * s, 0, 0.62), V3(0.285 * s, 1.0, 0.62), 0.03),
                  .pipe([V3(0.32 * s, 1.59, 0.52), V3(0.32 * s, 1.285, -0.185), V3(0.318 * s, 1.23, -0.235), V3(0.29 * s, 0.35, -0.30)], 0.019, .metal), .beam(V3(0.285 * s, 0.03, -0.62), V3(0.285 * s, 0.03, 0.85), 0.03)]
    }
    props += [.box(V3(0.56, 1.22, 0.24), at: V3(0, 0.61, 0.78), round: 0.03, .frame), .beam(V3(0, 1.2, 0.76), V3(0, 1.85, 0.62), 0.04), .beam(V3(-0.32, 1.59, 0.52), V3(0.32, 1.59, 0.52), 0.019, .metal), .box(V3(0.36, 0.24, 0.05), at: V3(0, 1.92, 0.60), turn: .x(-20), round: 0.02, .plate),
              .box(V3(0.52, 0.20, 0.16), at: V3(0, 0.10, -0.60), round: 0.03, .frame)]
    return .loop(1.7, keys: 24, props: props, yaw: -112, cover: 1) { t in
        // 重心压到踩实的那条腿上，每上一级身体轻轻起伏一下
        let sway = wave(t, peak: 0.3)
        return Pose(top + 0.70 + 0.008 * wave(2 * t, peak: 0.62), -0.09, x: 0.012 * sway, lean: 12, tilt: -2 * sway, side: 2 * sway, twist: 4 * sway, neck: -8,
                    arms: .to(0.32, 1.4256, 0.14, elbow: V3(0.6, -0.5, -1), .thumb(V3(0, 0.43, 1))), legs: leg(t), rightLeg: leg(t + 0.5)).with { $0.look = -3 * sway }
    }
}

// MARK: - 划船机、游泳

/// 发力：先蹬腿，再后倾，最后拉臂；还原顺序相反。发力占三分之一时间。蹬腿和后倾时胳膊一直是直的
private func row() -> Motion {
    let feet = Leg.ankle(0.10, 0.27, 0.50, pitch: 38, turn: 4, knee: V3(0.12, 1, 0))
    var props: [Prop] = [.box(V3(0.07, 0.06, 2.05), at: V3(0, 0.30, 0.10), .metal), .beam(V3(0, 0.30, -0.80), V3(0, 0.03, -0.86), 0.025), .beam(V3(-0.22, 0.03, -0.86), V3(0.22, 0.03, -0.86), 0.025), .beam(V3(-0.28, 0.03, 1.2), V3(0.28, 0.03, 1.2), 0.03), .beam(V3(0, 0.03, 1.2), V3(0, 0.4, 1.2), 0.04),
                         .lathe([SIMD2(-0.06, 0), SIMD2(-0.06, 0.25), SIMD2(-0.045, 0.27), SIMD2(0.045, 0.27), SIMD2(0.06, 0.25), SIMD2(0.06, 0)], at: V3(0, 0.46, 1.22), .plate), .tube(0.19, 0.13, at: V3(0, 0.46, 1.22), .frame), .tube(0.05, 0.14, at: V3(0, 0.46, 1.22), .metal), .beam(V3(0, 0.6, 1.15), V3(0, 1.02, 0.98), 0.02), .box(V3(0.18, 0.15, 0.03), at: V3(0, 1.06, 0.97), turn: .x(-15), .plate),
                         .box(V3(0.28, 0.05, 0.24), at: V3(0, -0.125, -0.02), round: 0.024, .pad, on: .bone(.pelvis)), .link(.hands, .world(0, 0.62, 1.10), 0.006)]
    // 踏板和绑脚的带子
    props += sides { s in
        let at = V3(0.10 * s, 0.27, 0.50), q = Quat.x(-38)
        return [.box(V3(0.12, 0.03, 0.31), at: at + q.act(V3(0, -0.10, 0.06)), turn: q, round: 0.012, .plate), .box(V3(0.112, 0.012, 0.045), at: at + q.act(V3(0, 0.012, 0.075)), turn: q * .x(26), round: 0.005, .pad)]
    }
    return .loop(2.6, keys: 24, props: props + .handle(0.46), yaw: -72, cover: 8, effort: { 0.35 + 0.65 * (ramp($0, 0, 0.12) - ramp($0, 0.34, 0.5)) }) { t in
        let legs = ramp(t, 0, 0.24) - ramp(t, 0.62, 1), back = ramp(t, 0.12, 0.30) - ramp(t, 0.50, 0.68), pull = ramp(t, 0.20, 0.35) - ramp(t, 0.40, 0.54)
        var p = Pose(0.475, lerp(0.10, -0.335, legs), lean: lerp(8, -6, back), bend: lerp(24, -12, back), neck: lerp(-16, 6, back), reach: lerp(0.02, -0.02, pull), legs: feet)
        let s = Skeleton(p), far = s[.clavicle].p + V3(0, -0.16, 0.613), near = s[.chest].point(V3(0, 0.05, 0.15))
        p.arms = both(.to(0.19, lerp(far.y, near.y, pull), lerp(far.z, near.z, pull), elbow: V3(0.45, -0.45, -1), .thumb(.inward)))
        return p
    }
}

/// 自由泳：身体随划水左右转，一臂划水时另一臂在空中移臂，每个周期打六次腿；右臂移臂时向右转头换气
private func freestyle() -> Motion {
    // 手的位置，相对胸廓：x 往外、y 往头顶、z 往胸前（水下）；从入水开始
    let path: [(V3, elbow: V3)] = [(V3(0.16, 0.61, 0.04), V3(1, 0, -0.3)), (V3(0.17, 0.60, 0.09), V3(1, 0, -0.4)), (V3(0.20, 0.50, 0.24), V3(1, 0.3, -0.5)), (V3(0.20, 0.28, 0.40), V3(1, 0.3, -0.5)),
                                   (V3(0.14, 0.02, 0.47), V3(1, 0, -0.4)), (V3(0.15, -0.25, 0.38), V3(1, 0, -0.5)), (V3(0.20, -0.46, 0.20), V3(1, 0, -0.8)), (V3(0.25, -0.50, 0.03), V3(0.6, 0, -1)),
                                   (V3(0.36, -0.33, -0.07), V3(0.3, 0, -1)), (V3(0.43, -0.05, -0.11), V3(0.1, 0, -1)), (V3(0.39, 0.24, -0.10), V3(0.3, 0, -1)), (V3(0.25, 0.49, -0.04), V3(0.7, 0, -0.8))]
    /// 过这些点的圆滑闭合曲线
    func smooth(_ u: Float, _ f: (Int) -> V3) -> V3 {
        let i = Int(u), t = u - Float(i), a = f((i + 11) % 12), b = f(i % 12), c = f((i + 1) % 12), d = f((i + 2) % 12), t2 = t * t, t3 = t2 * t
        let m = (c - a) * 0.5, n = (d - b) * 0.5
        return b * (2 * t3 - 3 * t2 + 1) + m * (t3 - 2 * t2 + t) + c * (3 * t2 - 2 * t3) + n * (t3 - t2)
    }
    func arm(_ phase: Float) -> Arm {
        let u = (phase - phase.rounded(.down)) * 12, p = smooth(u) { path[$0].0 }
        return .to(p.x, p.y, p.z, elbow: smooth(u) { path[$0].elbow }, .roll(-90), in: .chest, open: true)
    }
    func leg(_ phase: Float) -> Leg { .joint(1 + 9 * wave(3 * phase), out: 2, turn: -5, knee: 11 - 8 * wave(3 * phase, peak: 0.25), ankle: -42) }
    // 只在远侧放一条水道线，交代水面高度又不挡人
    let lane: [Prop] = (0..<22).map { .tube(0.032, 0.10, at: V3(0.68, 0.84, -1.35 + Float($0) * 0.125), turn: .y(90), $0 % 4 < 2 ? .plate : .metal, framed: false) }
    var m = Motion.loop(1.9, keys: 24, props: lane, yaw: -62, pitch: 20, cover: 18) { t in
        Pose(0.80 + 0.006 * wave(2 * t, peak: 0.1), -0.2, lean: 88, tilt: 28 * wave(t, peak: 0.12), neck: -14, arms: arm(t), right: arm(t + 0.5), legs: leg(t), rightLeg: leg(t + 1.0 / 6))
            .with { $0.look = -40 * (ramp(t, 0.06, 0.20) - ramp(t, 0.33, 0.47)) }
    }
    m.hasGround = false
    return m
}

// MARK: - 跳绳

/// 绳子绕两手连线转，从头顶、身前、脚下、身后绕过来。大臂贴着身体，只用手腕画小圈；脚离地两三厘米，刚够绳子过去
private func jumpRope() -> Motion {
    let hand: Float = 0.955, circle: Float = 0.016
    // 绳子的形状：两手之间一条 U 形线，t = 0 时最低点在脚下，离地一厘米多
    let points = (0...20).map { i -> V3 in
        let a = (Float(i) * 9).rad, c = cos(a)
        return V3((c < 0 ? -1 : 1) * 0.47 * pow(abs(c), 0.77), -0.957 * pow(max(0, sin(a)), 0.77), 0)
    }
    let handles: [Prop] = [Float(-1), 1].map { .lathe([SIMD2(-0.085, 0), SIMD2(-0.085, 0.012), SIMD2(-0.03, 0.0145), SIMD2(0.05, 0.0125), SIMD2(0.085, 0.010), SIMD2(0.085, 0)], at: V3($0 * 0.40, 0, 0), turn: $0 > 0 ? .one : .y(180), .plate, on: .hands) }
    return .loop(0.56, props: [.pipe(points, 0.006, .plate, on: .hands)].spinning() + handles, yaw: -40, cover: 8) { t in
        let u = t - t.rounded(), air = max(0, 0.031 * (1 - u * u / 0.07)), dip = max(0, 1 - pow((abs(u) - 0.5) / 0.24, 2)), a = t * 2 * .pi, rise = air - 0.036 * dip
        return Pose(0.963 + rise, 0, lean: 3, bend: 2, neck: 2, arms: .to(0.36, hand + rise - circle * cos(a), 0.14 - circle * sin(a), elbow: V3(0.4, -0.3, -1), .thumb(V3(1, 0, 0.1))),
                    legs: .plant(0.065, 0, y: air, turn: 6, heel: 26 - 14 * dip))
    }
}

