import simd

// 常用器械。返回一组零件，在 Motion 的 props 里用 + 拼起来。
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
        var p: [Prop] = [.tube(0.013, length, at: at, .metal, on: anchor)]
        for s in [Float(-1), 1] where plate > 0 {
            p.append(.tube(plate, 0.045, at: at + V3(s * (length / 2 - 0.12), 0, 0), .plate, on: anchor))
            p.append(.tube(plate * 0.72, 0.03, at: at + V3(s * (length / 2 - 0.08), 0, 0), .frame, on: anchor))
            p.append(.tube(0.024, 0.16, at: at + V3(s * (length / 2 - 0.08), 0, 0), .metal, on: anchor))
        }
        return p
    }
    static func dumbbell(_ side: Side, size: Float = 0.052) -> [Prop] {
        let turn = Quat.y(90)
        return [.tube(0.014, 0.15, at: .zero, turn: turn, .metal, on: .grip(side))]
            + [Float(-1), 1].map { .tube(size, 0.062, at: V3(0, 0, $0 * 0.092), turn: turn, .plate, on: .grip(side)) }
    }
    static func dumbbells(size: Float = 0.052) -> [Prop] { dumbbell(.left, size: size) + dumbbell(.right, size: size) }

    /// 壶铃，挂在手下面；swing 时手臂往哪壶铃就往哪
    static func kettlebell(_ side: Side, on anchor: Prop.Anchor? = nil) -> [Prop] {
        let a = anchor ?? .grip(side), along: Quat = anchor == nil ? .y(90) : .one
        return [.tube(0.015, 0.11, at: .zero, turn: along, .metal, on: a), .ball(0.085, at: V3(0, -0.145, 0), .plate, on: a)]
            + [Float(-1), 1].map { .tube(0.013, 0.09, at: V3(0, -0.04, 0) + along.act(V3($0 * 0.05, 0, 0)), turn: .z(90), .metal, on: a) }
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
    /// 史密斯架：杠铃沿竖直导轨走。z：导轨位置
    static func smith(z: Float, plate: Float = 0.17) -> [Prop] {
        barbell(plate: plate, length: 1.5) + [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(V3(s * 0.56, 0, z), V3(s * 0.56, 2.05, z), 0.017, .metal), .beam(V3(s * 0.56, 0.02, z - 0.35), V3(s * 0.56, 0.02, z + 0.35), 0.03)]
        } + [.beam(V3(-0.56, 2.05, z), V3(0.56, 2.05, z), 0.03)]
    }
    /// 单杠
    static func pullUpBar(y: Float, z: Float = 0, width: Float = 1.3) -> [Prop] {
        [.tube(0.016, width, at: V3(0, y, z), .metal)] + [Float(-1), 1].map { .beam(V3($0 * width / 2, 0, z), V3($0 * width / 2, y + 0.05, z), 0.03) }
    }
    /// 双杠，沿 Z 方向
    static func dipBars(y: Float, x: Float, z: Float = 0, length: Float = 0.8) -> [Prop] {
        [Float(-1), 1].flatMap { s -> [Prop] in
            [.beam(V3(s * x, y, z - length / 2), V3(s * x, y, z + length / 2), 0.018, .metal), .beam(V3(s * x, 0, z - length / 2), V3(s * x, y, z - length / 2), 0.025), .beam(V3(s * x, 0, z + length / 2), V3(s * x, y, z + length / 2), 0.025)]
        }
    }
    /// 龙门架的一根立柱，滑轮在 (x, y, z)，绳索连到 to
    static func cable(_ x: Float, _ y: Float, _ z: Float, to end: Prop.End, column: Float = 2.1, behind: Float = 0.1) -> [Prop] {
        let direction = x == 0 ? V3(0, 0, z < 0 ? -behind : behind) : V3(x < 0 ? -behind : behind, 0, 0)
        let base = V3(x, 0, z) + direction
        return [.box(V3(0.14, column, 0.14), at: base + V3(0, column / 2, 0), round: 0.02, .frame), .tube(0.045, 0.03, at: V3(x, y, z), turn: x == 0 ? .one : .y(90), .metal), .link(.world(x, y, z), end)]
    }
    /// 横握把（直杆），跟着两手
    static func handle(_ length: Float = 0.5) -> [Prop] { [.tube(0.013, length, at: .zero, .metal, on: .hands)] }
    /// 单手 D 形把手
    static func dHandle(_ side: Side) -> [Prop] { [.tube(0.013, 0.12, at: .zero, turn: .y(90), .metal, on: .grip(side))] }
    /// 固定在身上的滚筒海绵垫，沿 X 轴
    static func roller(on bone: Bone, at: V3, length: Float = 0.42, radius: Float = 0.05) -> [Prop] { [.tube(radius, length, at: at, .pad, on: .bone(bone))] }
    /// 连杆：从固定转轴到身上某处
    static func lever(_ x: Float, _ y: Float, _ z: Float, to end: Prop.End, radius: Float = 0.02) -> [Prop] { [.link(.world(x, y, z), end, radius, .frame)] }
}
