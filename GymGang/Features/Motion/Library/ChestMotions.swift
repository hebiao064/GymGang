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
            let base = Pose(0.13, 0, lean: -90, neck: 6, legs: .plant(0.17, 0.42, turn: 8, knee: V3(0.1, 1, 0.4)))
            // 大臂贴地：手肘在肩的侧下方，前臂竖直
            let low = base.with { $0.arms = both(.to(0.37, 0.385, -0.36, elbow: .down, .thumb(.inward))) }
            let up = base.with { $0.arms = both(.to(0.30, 0.74, -0.46, elbow: V3(1, 0, 0.6), .thumb(.inward))) }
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
            // 双手掌心朝上托着哑铃的上面一片，哑铃竖直垂下
            func arms(_ raise: Float) -> [Arm] { both(Arm(reach: .joint(raise: raise, plane: -4, twist: -90, elbow: 20), grip: .flat(fingers: V3(-1, 0, -0.6), back: .down), open: true)) }
            let up = base.with { $0.arms = arms(92) }, low = base.with { $0.arms = arms(172) }
            return .rep(low, up, props: .bench() + [.tube(0.016, 0.16, at: V3(0, -0.05, 0), turn: .z(90), .metal, on: .hands), .tube(0.075, 0.07, at: V3(0, 0.05, 0), turn: .z(90), .plate, on: .hands),
                                                    .tube(0.075, 0.07, at: V3(0, -0.15, 0), turn: .z(90), .plate, on: .hands)], yaw: -75, cover: 0)

        // 固定器械
        case "hammer_chest_press":
            // 转轴在下方两侧，杠铃片挂在转轴旁
            return seatedPress(back: 8, touch: 0.10, push: 2, pivot: 0.62) { p in
                [.tube(0.19, 0.06, at: p + V3(p.x > 0 ? 0.08 : -0.08, 0, 0), .plate), .beam(V3(p.x, 0, p.z), p, 0.03), .beam(V3(p.x, 0.03, p.z), V3(0, 0.03, p.z), 0.025), .beam(V3(p.x, 0.03, p.z), V3(p.x, 0.03, -0.35), 0.025)]
            }
        case "hammer_incline_press":
            // 转轴在头后上方
            return seatedPress(back: 28, touch: 0.19, push: 46, pivot: -0.62) { p in
                [.tube(0.19, 0.06, at: p + V3(p.x > 0 ? 0.08 : -0.08, 0, 0), .plate), .beam(V3(p.x, 0, p.z - 0.12), p, 0.03), .beam(V3(p.x, 0.03, p.z - 0.12), V3(0, 0.03, p.z - 0.12), 0.025), .beam(p, V3(0, p.y, p.z), 0.025)]
            }
        case "chest_press_machine":
            return seatedPress(back: 8, touch: 0.10, push: 0, pivot: -0.88, extra: weightStack(z: -0.55)) { p in [.beam(p, V3(0, p.y, p.z), 0.03), .beam(V3(p.x * 0.45, p.y, p.z), V3(p.x * 0.45, p.y, -0.55), 0.025)] }
        case "pec_deck":
            let base = seated(8)
            let open = base.with { $0.arms = both(hug(84, raise: 84)) }, close = base.with { $0.arms = both(hug(6, raise: 84)) }
            return .rep(open, close, top: 0.8, props: .seat(height: 0.46, backrest: 0.62) + sides { s in
                let side: Side = s > 0 ? .left : .right
                return [.link(.on(.grip(side), V3(0, 0, -0.08)), .on(.grip(side), V3(0, 0, 0.5)), 0.018, .metal), .link(.on(.grip(side), V3(0, 0, 0.5)), .world(s * 0.19, 1.8, -0.1), 0.025, .frame)]
            } + [.beam(V3(-0.25, 1.86, -0.1), V3(0.25, 1.86, -0.1), 0.035), .beam(V3(0, 1.86, -0.1), V3(0, 1.86, -0.42), 0.035)] + weightStack(z: -0.5), yaw: -30)

        // 绳索
        case "cable_crossover": return cableFly(pulley: 1.55, open: hug(82, raise: 82), close: hug(1, raise: 74))
        case "low_cable_fly": return cableFly(pulley: 0.12, open: hug(75, raise: 34), close: hug(2, raise: 101))
        case "high_cable_fly": return cableFly(pulley: 2.0, open: hug(82, raise: 104), close: hug(1, raise: 46))

        // 自重
        case "push_up": return pushUp()
        case "incline_push_up": return pushUp(hands: 0.44)
        case "decline_push_up": return pushUp(feet: 0.44)
        case "chest_dip": return dip(assisted: false)
        case "assisted_dip": return dip(assisted: true)
        case "plate_squeeze":
            func arms(_ y: Float, _ z: Float) -> [Arm] { both(Arm(reach: .to(V3(0.045, y, z), elbow: V3(1, -0.5, -0.2), .world), grip: .flat(fingers: V3(0, 0.25, 1), back: .out), open: true)) }
            let base = Pose(legs: .plant(0.13))
            return .rep(base.with { $0.arms = arms(1.29, 0.21) }, base.with { $0.arms = arms(1.32, 0.52) }, top: 0.8, props: [.tube(0.115, 0.05, at: V3(0, 0, 0.02), .plate, on: .hands), .tube(0.03, 0.056, at: V3(0, 0, 0.02), .metal, on: .hands)])
        default: return nil
        }
    }

    // MARK: 躺在凳上

    private static func both(_ arm: Arm) -> [Arm] { [arm, arm] }
    private static func sides(_ make: (Float) -> [Prop]) -> [Prop] { make(1) + make(-1) }

    /// 仰卧在 inclineBench(angle) 上：背贴靠背，坐垫和靠背的交界在 z = 0
    private static func lying(_ angle: Float) -> Pose {
        let a = angle.rad, height: Float = angle < 0 ? 0.62 : 0.44
        let y = height - 0.035 + 0.155 * cos(a) + 0.05 * sin(a), z = 0.155 * sin(a) - 0.05 * cos(a)
        // 下斜：膝盖搭在凳子高的一头，脚踝勾住滚筒
        let legs = angle < 0 ? Leg.ankle(0.11, 0.42, 0.52, pitch: -10, knee: V3(0, 1, 0.6)) : .plant(0.22, z + 0.40, turn: 18, knee: V3(0.35, 0.4, 1))
        return Pose(y, z, lean: angle - 90, bend: -6, neck: 8, legs: legs)
    }
    private static func inclineBench(_ angle: Float) -> [Prop] {
        angle >= 0 ? .bench(angle: angle) : .bench(angle: angle, height: 0.62, seatAngle: -angle)
            + [.tube(0.05, 0.42, at: V3(0, 0.47, 0.60), .pad), .beam(V3(0, 0.33, 0.25), V3(0, 0.47, 0.60), 0.02)]
    }

    /// 立柱太高，不算进取景，免得人变得很小
    private static func smithRack(_ z: Float) -> [Prop] { .smith(z: z).map { var p = $0; if case .world = p.anchor { p.framed = false }; return p } }

    /// 杠铃（史密斯）卧推。touch：杠落在胸廓坐标的哪个高度，越小越靠近腹部
    private static func barPress(_ angle: Float, grip: Float = 0.34, touch: Float, pause: Float = 0.3, smith: Bool = false, yaw: Float = -50, pitch: Float = 10) -> Motion {
        let base = lying(angle), chest = Skeleton(base)[.chest]
        let bottom = chest.point(V3(0, touch, 0.145)), shoulder = chest.point(V3(0, Body.shoulder.y, 0))
        let z = smith ? bottom.z : shoulder.z, dx = grip - Body.shoulder.x, dz = z - shoulder.z
        let top = shoulder.y + (0.63 * 0.63 - dx * dx - dz * dz).squareRoot()
        // 底部手肘在杠的正下方，前臂竖直
        let low = base.with { $0.arms = both(.to(grip, bottom.y, bottom.z, elbow: V3(0.1, -1, 0), .thumb(.inward))) }
        let up = base.with { $0.arms = both(.to(grip, top, z, elbow: V3(1, -0.3, 0.6), .thumb(.inward))) }
        return .rep(low, up, down: pause > 1 ? 1.9 : 1.5, bottom: pause, props: (smith ? smithRack(z) : .barbell()) + inclineBench(angle), yaw: yaw, pitch: pitch, cover: pause > 1 ? 0 : 1)
    }

    /// 哑铃卧推。out：底部大臂和躯干的夹角
    private static func dbPress(_ angle: Float, out: Float, neutral: Bool = false) -> Motion {
        let base = lying(angle), chest = Skeleton(base)[.chest], shoulder = chest.point(Body.shoulder)
        // 大臂略低于水平，前臂竖直
        let feet = chest.q.act(.down), flat = V3(sin(out.rad), 0, 0) + V3(0, feet.y, feet.z) * cos(out.rad)
        let elbow = shoulder + (flat + V3(0, -0.15, 0)).unit() * Body.upperArm, hand = elbow + V3(0, 0.34, 0)
        let grip = Arm.Grip.thumb(neutral ? chest.q.act(.up) : V3(-1, 0, 0))
        let low = base.with { $0.arms = both(.to(hand.x, hand.y, hand.z, elbow: .down, grip)) }
        let up = base.with { $0.arms = both(.to(0.18, shoulder.y + 0.625, shoulder.z, elbow: neutral ? V3(0.4, -0.3, 1) : V3(1, -0.3, 0.6), grip)) }
        return .rep(low, up, props: .dumbbells() + inclineBench(angle), cover: 0)
    }

    /// 抱大树的手臂：plane 90 完全打开、0 在正前方，手肘弯曲固定，肘尖始终朝外
    private static func hug(_ plane: Float, raise: Float = 90, roll: Float = 90) -> Arm { .joint(raise, plane, twist: plane - 90, elbow: 24, roll: roll) }

    private static func dbFly(_ angle: Float) -> Motion {
        let base = lying(angle)
        return .rep(base.with { $0.arms = both(hug(92, raise: 82)) }, base.with { $0.arms = both(hug(16, raise: 88 + angle * 0.8)) }, top: 0.6, props: .dumbbells() + inclineBench(angle), yaw: -35, pitch: 16, cover: 0)
    }

    // MARK: 坐姿器械

    /// 坐在 seat(backrest:, lean: back) 上，臀和上背都贴着靠背（臀更厚，所以躯干比靠背多仰一点）
    private static func seated(_ back: Float) -> Pose {
        Pose(0.58, -0.21 + (0.165 - 0.10 * sin(back.rad)) / cos(back.rad), lean: -back - 4, neck: back * 0.6, legs: .plant(0.17, 0.40, turn: 12))
    }
    private static func weightStack(z: Float) -> [Prop] {
        [.box(V3(0.30, 0.5, 0.16), at: V3(0, 0.32, z), .plate)] + sides { [.beam(V3($0 * 0.2, 0, z), V3($0 * 0.2, 1.86, z), 0.025)] } + [.beam(V3(-0.2, 1.86, z), V3(0.2, 1.86, z), 0.025)]
    }

    /// 坐姿推胸。back：靠背后仰；push：往上推的角度；pivot：转轴在把手轨迹下方多远（负数在上方），起点终点离它一样远，摆臂长度才不变
    private static func seatedPress(back: Float, touch: Float, push: Float, pivot: Float, extra: [Prop] = [], frame: (V3) -> [Prop]) -> Motion {
        let base = seated(back), chest = Skeleton(base)[.chest], shoulder = chest.point(V3(0, Body.shoulder.y, 0))
        let from = chest.point(V3(0, touch, 0.17)), to = shoulder + V3(0, sin(push.rad), cos(push.rad)) * 0.61 + V3(0, -0.03, 0)
        let low = base.with { $0.arms = both(.to(0.33, from.y, from.z, elbow: V3(0.9, -0.6, -1), .thumb(.inward))) }
        let up = base.with { $0.arms = both(.to(0.25, to.y, to.z, elbow: V3(1, -0.6, 0), .thumb(.inward))) }
        let axis = (from + to) / 2 + V3(0, from.z - to.z, to.y - from.y).unit() * pivot, x: Float = 0.45
        return .rep(low, up, props: .seat(height: 0.46, backrest: 0.66, lean: back) + sides { s in
            let end = Prop.End.on(.hands, V3(s * x, 0, 0))
            return [.link(end, .grip(s > 0 ? .left : .right), 0.016, .metal), .link(.world(s * x, axis.y, axis.z), end, 0.024, .frame)] + frame(V3(s * x, axis.y, axis.z))
        } + extra, yaw: -63)
    }

    // MARK: 绳索

    private static func cableFly(pulley y: Float, open: Arm, close: Arm) -> Motion {
        let base = Pose(0.90, 0, lean: 14, neck: -8, legs: .plant(0.10, 0.24, turn: 5), rightLeg: .plant(0.10, -0.30, turn: 15, heel: 25))
        return .rep(base.with { $0.arms = both(open) }, base.with { $0.arms = both(close) }, top: 0.8,
                    props: .cable(1.05, y, -0.15, to: .grip(.left)) + .cable(-1.05, y, -0.15, to: .grip(.right)) + .dHandle(.left) + .dHandle(.right), yaw: -20)
    }

    // MARK: 自重

    /// 俯卧撑：以前脚掌为支点，身体绷成一条线。hands / feet：手、脚垫高多少
    private static func pushUp(hands: Float = 0, feet: Float = 0) -> Motion {
        let heel: Float = 75, foot = Leg.plant(0.08, 0, y: feet, turn: 0, heel: heel, knee: .down)
        let ankle = V3(0, feet + Body.ankle, 0) + Body.ball - Quat.x(heel).act(Body.ball), leg: Float = 0.862, body = leg + 0.485
        let top = asin((hands + 0.595 - ankle.y) / body), handZ = ankle.z + body * cos(top)
        func pose(_ slope: Float, elbow: V3) -> Pose {
            let hip = ankle + V3(0, sin(slope), cos(slope)) * leg
            return Pose(hip.y, hip.z, lean: 90 - slope * 180 / .pi, neck: -14, arms: .floor(0.26, handZ, y: hands + 0.04, elbow: elbow), legs: foot)
        }
        return .rep(pose(atan((hands + 0.18 - ankle.y) / (handZ - ankle.z)), elbow: V3(1, 0.6, -1)), pose(top, elbow: V3(1, 0, -1)),
                    props: hands > 0 ? crossBench(hands, z: handZ + 0.10) : feet > 0 ? crossBench(feet, z: 0.06) : [], cover: 0)
    }
    /// 横放的凳子
    private static func crossBench(_ height: Float, z: Float) -> [Prop] {
        [.box(V3(1.0, 0.07, 0.36), at: V3(0, height - 0.035, z), round: 0.025, .pad)] + sides { [.beam(V3($0 * 0.38, 0, z), V3($0 * 0.38, height - 0.06, z), 0.025), .beam(V3($0 * 0.38, 0.025, z - 0.15), V3($0 * 0.38, 0.025, z + 0.15), 0.025)] }
    }

    private static func dip(assisted: Bool) -> Motion {
        let bar: Float = 1.15
        func pose(_ shoulder: V3, lean: Float, elbow: V3) -> Pose {
            // 跪姿时小腿保持水平，垫子才是平的
            let flex: Float = assisted ? lean : 8
            return Pose(shoulder.y - 0.485 * cos(lean.rad), shoulder.z - 0.485 * sin(lean.rad), lean: lean, neck: -lean * 0.4, arms: .to(0.29, bar, 0, elbow: elbow, .thumb(.forward)),
                        legs: .joint(flex, knee: assisted ? 90 + flex - lean : 70, ankle: -30))
        }
        let low = pose(V3(0, bar + 0.31, 0.22), lean: 34, elbow: V3(0.7, 0.2, -1)), up = pose(V3(0, bar + 0.62, 0.03), lean: 20, elbow: V3(0.7, 0, -1))
        // 助力垫托着小腿，随人升降；配重在前面
        let pad = V3(-Body.hipHalf, -0.20, 0.085)
        let machine: [Prop] = [.box(V3(0.40, 0.40, 0.06), at: pad, round: 0.025, .pad, on: .bone(.shin)), .link(.world(0, 0.55, 0.62), .on(.bone(.shin), pad + V3(0, 0.1, 0.03)), 0.025, .frame)] + weightStack(z: 0.7)
        return .rep(low, up, props: .dipBars(y: bar, x: 0.29) + (assisted ? machine : []), cover: 0)
    }
}
