import simd

// 常用器械。返回一组零件，在 Motion 的 props 里用 + 拼起来。

/// 左右各来一份，左边是 1、右边是 -1
func sides(_ make: (Float) -> [Prop]) -> [Prop] { make(1) + make(-1) }

extension [Prop] {
    /// 每个循环绕 axis 转 turns 圈
    func spinning(_ axis: V3 = .out, around: V3 = .zero, turns: Float = 1) -> [Prop] {
        map { var p = $0; p.drive = .spin(axis, around: around, turns: turns); return p }
    }
    /// 会往后走的地面标线，让人看出是在前进。travel：一个循环走多远
    static func track(travel: Float, x: Float = 0.42, dashes: Int = 4, reach: Float = 1.7) -> [Prop] {
        let step = travel / Float(dashes)
        return stride(from: reach, through: -reach, by: -step).flatMap { z in
            [-x, x].map { Prop(shape: .box(V3(0.045, 0.004, step * 0.5), round: 0.001), tint: .floor, at: V3($0, 0.002, z), framed: false, drive: .slide(V3(0, 0, -step), steps: Float(dashes))) }
        }
    }

    /// 杠铃，握在两手之间。plate 为杠铃片半径，0 为空杆
    static func barbell(plate: Float = 0.19, length: Float = 1.7, at: V3 = .zero, on anchor: Prop.Anchor = .hands) -> [Prop] {
        var p: [Prop] = [.tube(0.0135, length - 0.30, at: at, .metal, on: anchor)]
        for s in [Float(-1), 1] {
            // 袖套：里头一圈挡环，外头露出一截
            p.append(.lathe([SIMD2(-0.10, 0), SIMD2(-0.10, 0.030), SIMD2(-0.085, 0.030), SIMD2(-0.085, 0.024), SIMD2(0.096, 0.024), SIMD2(0.10, 0.020), SIMD2(0.10, 0)], at: at + V3(s * (length / 2 - 0.10), 0, 0), turn: s > 0 ? .one : .y(180), .metal, on: anchor))
            guard plate > 0 else { continue }
            p.append(.plate(plate, 0.045, at: at + V3(s * (length / 2 - 0.135), 0, 0), on: anchor))
            p.append(.plate(plate * 0.72, 0.032, at: at + V3(s * (length / 2 - 0.094), 0, 0), .frame, on: anchor))
            p.append(.lathe([SIMD2(-0.014, 0.024), SIMD2(-0.014, 0.036), SIMD2(0.010, 0.036), SIMD2(0.014, 0.032), SIMD2(0.014, 0.024)], at: at + V3(s * (length / 2 - 0.062), 0, 0), .metal, on: anchor))
        }
        return p
    }
    /// 哑铃的一头，沿 X 轴
    static func head(_ r: Float, _ width: Float) -> [SIMD2<Float>] {
        let h = width / 2, c = Swift.min(0.012, h * 0.4)
        return [SIMD2(-h, 0), SIMD2(-h, r - c), SIMD2(-h + c * 0.35, r - c * 0.35), SIMD2(-h + c, r), SIMD2(h - c, r), SIMD2(h - c * 0.35, r - c * 0.35), SIMD2(h, r - c), SIMD2(h, 0)]
    }
    static func dumbbell(_ side: Side, size: Float = 0.052) -> [Prop] {
        [.lathe([SIMD2(-0.062, 0.012), SIMD2(-0.03, 0.0145), SIMD2(0.03, 0.0145), SIMD2(0.062, 0.012)], turn: .y(90), .metal, on: .grip(side))]
            + [Float(-1), 1].map { .lathe(head(size, 0.066), at: V3(0, 0, $0 * 0.094), turn: .y(90), on: .grip(side)) }
    }
    static func dumbbells(size: Float = 0.052) -> [Prop] { dumbbell(.left, size: size) + dumbbell(.right, size: size) }
    /// 竖着的一个哑铃，沿 Y 轴，两头中心在 top 和 bottom
    static func uprightDumbbell(top: V3, bottom: V3, size: Float, width: Float = 0.075, on anchor: Prop.Anchor) -> [Prop] {
        [.tube(0.016, simd_distance(top, bottom), at: (top + bottom) / 2, turn: .z(90), .metal, on: anchor)] + [top, bottom].map { .lathe(head(size, width), at: $0, turn: .z(90), on: anchor) }
    }

    /// 壶铃：握把沿 along，壶身在握把的 down 方向。handle 为握把宽
    static func kettlebell(on anchor: Prop.Anchor, along: V3 = .forward, down: V3 = .down, handle: Float = 0.12, size: Float = 0.092, at: V3 = .zero) -> [Prop] {
        let w = handle / 2, q = Quat(y: -down, z: along)   // 自己的坐标里：握把沿 Z，壶身在 -Y
        func p(_ z: Float, _ y: Float) -> V3 { V3(0, y, z) }
        let c = -(size + 0.048)
        return [.pipe([p(w * 0.62, c + size * 0.72), p(w + 0.010, -0.052), p(w + 0.004, -0.014), p(w * 0.66, 0), p(0, 0), p(-w * 0.66, 0), p(-w - 0.004, -0.014), p(-w - 0.010, -0.052), p(-w * 0.62, c + size * 0.72)], 0.0145, at: at, turn: q, .metal, on: anchor),
                .lathe([SIMD2(-size * 0.93, 0), SIMD2(-size * 0.93, size * 0.42)] + (3...12).map { let a = Float($0) / 12 * .pi; return SIMD2(-cos(a) * size, sin(a) * size) }, at: at + q.act(V3(0, c, 0)), turn: q * .z(90), on: anchor)]
    }
    /// 弹力带
    static func band(_ a: Prop.End, _ b: Prop.End) -> [Prop] { [.link(a, b, 0.012, .rope)] }

    /// 训练凳，人躺着时头朝 -Z。z：坐垫和靠背的交界；angle：靠背角度，0 平、负数下斜；height：坐垫上表面高度
    static func bench(angle: Float = 0, z: Float = 0, height: Float = 0.44, back: Float = 0.92, seat: Float = 0.38, seatAngle: Float = 0) -> [Prop] {
        let t: Float = 0.07, w: Float = 0.29
        let hinge = V3(0, height - t / 2, z), q = Quat.x(angle), sq = Quat.x(-seatAngle)
        let backCenter = hinge + q.act(V3(0, 0, -back / 2)), seatCenter = hinge + sq.act(V3(0, 0, seat / 2 + 0.01))
        let backLeg = hinge + q.act(V3(0, -t / 2, -back * 0.72)), seatLeg = hinge + sq.act(V3(0, -t / 2, seat * 0.7))
        return [.box(V3(w, t, back), at: backCenter, turn: q, round: 0.025, .pad), .box(V3(w, t, seat), at: seatCenter, turn: sq, round: 0.025, .pad),
                .beam(backLeg, V3(0, 0.03, backLeg.z), 0.025), .beam(seatLeg, V3(0, 0.03, seatLeg.z), 0.025), .beam(V3(0, 0.03, backLeg.z), V3(0, 0.03, seatLeg.z), 0.025),
                .beam(V3(-0.2, 0.025, backLeg.z), V3(0.2, 0.025, backLeg.z), 0.025), .beam(V3(-0.2, 0.025, seatLeg.z), V3(0.2, 0.025, seatLeg.z), 0.025)]
    }
    /// 坐凳（带或不带靠背），人面朝 +Z。z：坐垫中心
    static func seat(height: Float = 0.46, z: Float = 0, depth: Float = 0.36, backrest: Float = 0, lean: Float = 8) -> [Prop] {
        var p: [Prop] = [.box(V3(0.34, 0.07, depth), at: V3(0, height - 0.035, z), round: 0.025, .pad), .beam(V3(0, 0.03, z), V3(0, height - 0.07, z), 0.03),
                         .box(V3(0.42, 0.03, 0.42), at: V3(0, 0.015, z), .frame)]
        if backrest > 0 {
            let q = Quat.x(-lean), base = V3(0, height + 0.02, z - depth / 2 - 0.03)
            p += [.box(V3(0.30, backrest, 0.07), at: base + q.act(V3(0, backrest / 2 + 0.04, 0)), turn: q, round: 0.025, .pad), .beam(V3(0, 0.05, z - depth / 2 - 0.05), base + q.act(V3(0, backrest * 0.7, -0.05)), 0.025)]
        }
        return p
    }
    static func box(_ width: Float, _ height: Float, _ depth: Float, x: Float = 0, y: Float = 0, z: Float = 0, _ tint: Prop.Tint = .frame) -> [Prop] {
        [.box(V3(width, height, depth), at: V3(x, y + height / 2, z), round: 0.015, tint)]
    }
    /// 史密斯架：杠铃沿竖直导轨走。z：导轨位置；height：导轨多高；framed 为假时架子不算进取景，免得人变得很小
    static func smith(z: Float, plate: Float = 0.17, height: Float = 2.05, framed: Bool = true) -> [Prop] {
        barbell(plate: plate, length: 1.5) + [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(V3(s * 0.56, 0.03, z), V3(s * 0.56, height, z), 0.016, .metal, framed: framed), .beam(V3(s * 0.56, 0.028, z - 0.38), V3(s * 0.56, 0.028, z + 0.38), 0.028, framed: framed),
             .box(V3(0.055, 0.10, 0.055), at: V3(s * 0.56, 0, 0), round: 0.012, .frame, on: .hands)]   // 滑块
        } + [.beam(V3(-0.56, height, z), V3(0.56, height, z), 0.028, framed: framed)]
    }
    /// 单杠
    static func pullUpBar(y: Float, z: Float = 0, width: Float = 1.3) -> [Prop] {
        [.tube(0.016, width, at: V3(0, y, z), .metal)] + [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(V3(s * width / 2, 0.02, z), V3(s * width / 2, y + 0.05, z), 0.028), .box(V3(0.07, 0.024, 0.46), at: V3(s * width / 2, 0.012, z), round: 0.01)]
        }
    }
    /// 双杠，沿 Z 方向
    static func dipBars(y: Float, x: Float, z: Float = 0, length: Float = 0.8) -> [Prop] {
        [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(V3(s * x, y, z - length / 2), V3(s * x, y, z + length / 2), 0.018, .metal), .beam(V3(s * x, 0, z - length / 2), V3(s * x, y, z - length / 2), 0.025), .beam(V3(s * x, 0, z + length / 2), V3(s * x, y, z + length / 2), 0.025)]
        }
    }

    /// 滑轮：中间有槽的轮子，加一个支架。axis 为轮轴方向
    static func pulley(at p: V3, axis: V3 = .out, radius r: Float = 0.045) -> [Prop] {
        [.lathe([SIMD2(-0.014, 0), SIMD2(-0.014, r), SIMD2(-0.009, r), SIMD2(-0.003, r * 0.80), SIMD2(0.003, r * 0.80), SIMD2(0.009, r), SIMD2(0.014, r), SIMD2(0.014, 0)], at: p, turn: Prop.along(axis), .metal)]
    }
    /// 配重箱：两根导杆、一摞配重片，上面几片跟着 a、b 之间拉开的距离升起来。中心在 at，across 是箱子宽的方向
    static func stack(at p: V3, height: Float, across: V3 = .out, from a: Prop.End, to b: Prop.End, ratio: Float = 1) -> [Prop] {
        let q = Prop.along(across), n = 9, step: Float = 0.043
        func at(_ x: Float, _ y: Float) -> V3 { p + across * x + V3(0, y, 0) }
        return (0..<n).map { i -> Prop in
            var plate = Prop.box(V3(0.25, step - 0.006, 0.105), at: at(0, 0.08 + Float(i) * step), turn: q, round: 0.003, .plate)
            if i >= n - 4 { plate.drive = .lift(a, b, ratio: ratio) }
            return plate
        } + [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(at(s * 0.075, 0.03), at(s * 0.075, height - 0.02), 0.008, .metal), .box(V3(0.045, height, 0.055), at: at(s * 0.175, height / 2), turn: q, round: 0.012, .frame)]
        } + [.box(V3(0.42, 0.045, 0.075), at: at(0, height), turn: q, round: 0.012, .frame), .box(V3(0.44, 0.04, 0.24), at: at(0, 0.02), turn: q, round: 0.012, .frame)]
    }

    /// 龙门架的一根立柱，滑轮在 (x, y, z)，绳索连到 to，配重片跟着绳子升降。单手拉时画上 D 形把手的三角环
    static func cable(_ x: Float, _ y: Float, _ z: Float, to end: Prop.End, column: Float = 2.1, behind: Float = 0.13) -> [Prop] {
        let p = V3(x, y, z), out = x == 0 ? V3(0, 0, z < 0 ? -1 : 1) : V3(x < 0 ? -1 : 1, 0, 0), base = V3(x, 0, z) + out * behind, across: V3 = x == 0 ? .out : .forward
        var end = end, strap: [Prop] = []
        if case let .on(.grip(side), v) = end, v == .zero {
            let a = Prop.Anchor.pulled(side, p)
            strap = [.pipe([V3(0, 0, 0.062), V3(0, 0.055, 0.050), V3(0, 0.105, 0), V3(0, 0.055, -0.050), V3(0, 0, -0.062)], 0.0055, .metal, on: a)]
            end = .on(a, V3(0, 0.105, 0))
        }
        return stack(at: base, height: column, across: across, from: .world(x, y, z), to: end) + pulley(at: p, axis: across)
            + [.box(V3(0.36, 0.05, 0.05), at: base + V3(0, y, 0) - out * 0.02, turn: Prop.along(across), round: 0.012, .frame), .link(.world(x, y, z), end)] + strap
    }

    // MARK: 摇臂

    /// 从转轴 pivot 伸出、指向 to 的定长摇臂，带转轴的圆盖。x 是相对转轴往左右错开多少
    static func arm(_ pivot: V3, to end: Prop.End, length: Float, x: Float = 0, radius: Float = 0.022, from start: Float = 0, hub: Bool = true) -> [Prop] {
        let a = Prop.Anchor.swing(pivot, to: end)
        return [.tube(radius, length - start, at: V3(x, (length + start) / 2, 0), turn: .z(90), .frame, on: a)] + (hub ? [.lathe(head(0.042, 0.06), at: pivot, .metal)] : [])
    }

    /// 横放的平凳，中心在 z，上表面高 height
    static func crossBench(_ height: Float = 0.44, z: Float, depth: Float = 0.32, width: Float = 1.0) -> [Prop] {
        [.box(V3(width, 0.07, depth), at: V3(0, height - 0.035, z), round: 0.025, .pad)]
            + sides { s in let x = s * width * 0.38; return [.beam(V3(x, 0.03, z), V3(x, height - 0.06, z), 0.025), .beam(V3(x, 0.025, z - 0.16), V3(x, 0.025, z + 0.16), 0.025)] }
    }
    /// 三头绳：滑轮到绳结一根，再分到两手，手外面露出绳头。knot：绳结相对两手中点；tail：绳头在拳头的哪一头，1 大拇指侧、-1 小指侧
    static func rope(_ x: Float, _ y: Float, _ z: Float, knot: V3, tail: Float = -1) -> [Prop] {
        let end = Prop.End.on(.hands, knot)
        return .cable(x, y, z, to: end) + [.lathe(head(0.020, 0.030), at: knot, turn: .z(90), .metal, on: .hands)] + Side.allCases.flatMap { side -> [Prop] in
            let inner = Prop.End.on(.grip(side), V3(0, 0, -tail * 0.045))
            return [.link(end, inner, 0.011), .link(inner, .on(.grip(side), V3(0, 0, tail * 0.055)), 0.013), .lathe(head(0.024, 0.036), at: V3(0, 0, tail * 0.062), turn: .y(90), .rope, on: .grip(side))]
        }
    }

    /// 横握把（直杆），跟着两手
    static func handle(_ length: Float = 0.5) -> [Prop] { [.tube(0.013, length, at: .zero, .metal, on: .hands)] }
    /// 单手握把
    static func dHandle(_ side: Side) -> [Prop] { [.tube(0.014, 0.125, at: .zero, turn: .y(90), .metal, on: .grip(side))] }
    /// 固定在身上的滚筒海绵垫，沿 X 轴
    static func roller(on bone: Bone, at: V3, length: Float = 0.42, radius: Float = 0.05) -> [Prop] { [.tube(radius, length, at: at, .pad, on: .bone(bone))] }
    /// 连杆：从固定转轴到身上某处
    static func lever(_ x: Float, _ y: Float, _ z: Float, to end: Prop.End, radius: Float = 0.02) -> [Prop] { [.link(.world(x, y, z), end, radius, .frame)] }
}
