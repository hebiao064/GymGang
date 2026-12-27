import simd

extension MotionLibrary {
    static func fullBody(_ key: String) -> Motion? {
        switch key {
        case "power_clean":
            return Motion(clean + [.init(rack, move: 0.45, hold: 0.7)] + lowering, props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 6)
        case "clean_and_jerk":
            let dip = barbell(0.85, -0.02, lean: 0, arms: racked(1.38, 0.075)), drive = barbell(0.985, 0.02, lean: -3, neck: -10, arms: grip(1.72, 0.17, elbow: V3(0.7, -1, 0.2)), heel: 24)
            // 前后分腿接杠，再收回前脚、后脚
            let split = barbell(0.75, 0, lean: 0, arms: grip(1.85, -0.02, elbow: over)).with { $0.legs = [.plant(0.13, 0.40, turn: 4), .plant(0.13, -0.56, turn: 2, heel: 48, knee: V3(0, -0.3, 1))] }
            let step = barbell(0.90, 0, lean: 0, arms: grip(2.0, -0.02, elbow: over)).with { $0.legs = [.plant(0.13, 0.14, turn: 6), .plant(0.13, -0.24, turn: 6, heel: 22)] }
            let top = barbell(0.94, 0, lean: 0, arms: grip(2.04, -0.01, elbow: over)), down = barbell(0.93, 0, lean: 0, neck: -6, arms: grip(1.72, 0.17, elbow: V3(0.7, -1, 0.2)))
            return Motion(clean + [.init(rack, move: 0.4, hold: 0.6), .init(dip, move: 0.22), .init(drive, move: 0.24), .init(split, move: 0.5, hold: 0.5), .init(step, move: 0.4), .init(top, move: 0.5, hold: 0.7), .init(down, move: 0.45), .init(rack, move: 0.45, hold: 0.3)] + lowering,
                          props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 9)
        case "snatch":
            func pose(_ y: Float, _ z: Float, lean: Float, neck: Float = 0, bar: (Float, Float), elbow: V3, heel: Float = 0, feet: Float = 0.13, shrug: Float = 0) -> Pose {
                barbell(y, z, lean: lean, neck: neck, arms: grip(bar.0, bar.1, x: 0.47, elbow: elbow), heel: heel, feet: feet, shrug: shrug)
            }
            let floor = pose(0.56, -0.29, lean: 61, neck: -30, bar: (0.22, 0.135), elbow: hanging), knee = pose(0.80, -0.27, lean: 56, neck: -26, bar: (0.52, 0.14), elbow: hanging)
            let hip = pose(0.87, -0.05, lean: 10, neck: -4, bar: (0.80, 0.165), elbow: hanging), extend = pose(0.99, 0.04, lean: -6, bar: (1.03, 0.16), elbow: V3(1, 0.2, -0.2), heel: 30, shrug: 0.05)
            let pull = pose(0.88, 0, lean: 4, bar: (1.36, 0.19), elbow: V3(1, 0.8, 0)), under = pose(0.64, -0.10, lean: 14, neck: -8, bar: (1.47, 0.20), elbow: V3(1, 0.2, -0.3), feet: 0.18)
            let catching = pose(0.45, -0.16, lean: 24, neck: -16, bar: (1.43, 0.02), elbow: over, feet: 0.20), top = pose(0.915, 0, lean: 2, bar: (1.96, -0.01), elbow: over, feet: 0.20)
            let down = pose(0.92, 0, lean: 0, neck: -6, bar: (1.68, 0.19), elbow: V3(1, -0.4, 0), feet: 0.17), waist = pose(0.89, -0.04, lean: 12, neck: -4, bar: (0.90, 0.17), elbow: V3(1, 0.2, -0.3))
            return Motion([.init(floor, move: 0.7, hold: 0.5), .init(knee, move: 0.36), .init(hip, move: 0.2), .init(extend, move: 0.2), .init(pull, move: 0.2), .init(under, move: 0.24), .init(catching, move: 0.9, hold: 0.5), .init(top, move: 0.5, hold: 0.7),
                           .init(down, move: 0.4), .init(pull, move: 0.45), .init(waist, move: 0.5), .init(knee, move: 0.5)], props: .barbell(plate: 0.22), yaw: -62, smooth: true, cover: 6)
        case "thruster":
            func pose(_ y: Float, _ z: Float, lean: Float, neck: Float = -6, _ arms: Arm) -> Pose { barbell(y, z, lean: lean, neck: neck, arms: arms, feet: 0.17, turn: 22) }
            let low = pose(0.44, -0.17, lean: 15, racked(0.965, 0.045)), drive = pose(0.92, 0, lean: 0, grip(1.56, 0.17, elbow: V3(0.7, -1, 0.4)))
            return Motion([.init(low, move: 0.6, hold: 0.25), .init(drive, move: 0.4), .init(pose(0.935, 0, lean: 0, neck: 0, grip(2.04, -0.01, elbow: over)), move: 0.6, hold: 0.4), .init(drive, move: 0.7)],
                          props: .barbell(plate: 0.19), yaw: -58, smooth: true, cover: 2)
        case "kettlebell_swing":
            func pose(_ y: Float, _ z: Float, lean: Float, neck: Float, hand: (Float, Float)) -> Pose {
                Pose(y, z, lean: lean, neck: neck, arms: .to(0.045, hand.0, hand.1, elbow: V3(1, 0, 0), .thumb(.inward)), legs: .plant(0.27, 0, turn: 26))
            }
            let back = pose(0.75, -0.27, lean: 66, neck: -24, hand: (0.525, -0.25)), pass = pose(0.86, -0.10, lean: 32, neck: -12, hand: (0.68, 0.20)), top = pose(0.93, 0.02, lean: -3, neck: 2, hand: (1.30, 0.60))
            // 两只手并排握一个壶铃：挂在左手上，再往中间挪半个拳头
            return Motion([.init(back, move: 0.4), .init(pass, move: 0.44), .init(top, move: 0.44, hold: 0.05), .init(pass, move: 0.4)], props: bell(.left, tilt: 90, handle: 0.17, shift: 0.045), yaw: -108, smooth: true, cover: 2)
        case "kettlebell_clean_press":
            func pose(_ y: Float, _ z: Float, lean: Float, neck: Float = 0, hand: V3, elbow: V3, thumb: V3) -> Pose {
                Pose(y, z, lean: lean, neck: neck, arms: .joint(12 + lean * 0.7, 40, elbow: 14), right: .to(hand.x, hand.y, hand.z, elbow: elbow, .thumb(thumb)), legs: .plant(0.22, 0, turn: 24))
            }
            // 手腕一直是直的，壶铃绕着握把从「垂在手下面」翻到「靠在前臂外侧」
            let floor = pose(0.57, -0.27, lean: 57, neck: -20, hand: V3(0.02, 0.24, 0.05), elbow: V3(0, 0, -1), thumb: .inward)
            let pull = pose(0.90, -0.02, lean: 10, hand: V3(0.13, 0.98, 0.29), elbow: V3(1, 0.1, -0.6), thumb: .inward)
            let rest = pose(0.925, 0, lean: -1, hand: V3(0.12, 1.36, 0.19), elbow: V3(0.35, -1, -0.1), thumb: V3(0.25, 0, -1))
            let top = pose(0.935, 0, lean: 0, hand: V3(0.20, 2.04, 0), elbow: V3(1, -0.2, 0.3), thumb: V3(-1, 0, -1))
            return Motion([.init(floor, move: 0.55, hold: 0.4), .init(pull, move: 0.4), .init(rest, move: 0.9, hold: 0.5), .init(top, move: 0.9, hold: 0.5), .init(rest, move: 0.5, hold: 0.3), .init(pull, move: 0.6)],
                          props: bell(.right, tilt: 90).map { var p = $0; p.drive = .tilt([0, -30, -128, -128, -128, -30]); return p }, yaw: -48, smooth: true, cover: 3)
        case "turkish_get_up":
            return turkishGetUp
        case "burpee":
            func pose(_ y: Float, _ z: Float, lean: Float, bend: Float = 0, neck: Float = 0, arms: Arm, feet: Leg) -> Pose { Pose(y, z, lean: lean, bend: bend, neck: neck, arms: arms, legs: feet) }
            func foot(_ z: Float, y: Float = 0) -> Leg { .plant(0.11, z, y: y, turn: 0, heel: 72, knee: V3(0, -0.6, 1)) }
            func planted(heel: Float = 0, y: Float = 0) -> Leg { .plant(0.11, 0, y: y, turn: 4, heel: heel) }
            let hands = Arm.floor(0.27, 0.42, elbow: V3(0.8, 0.3, -1)), side = Arm.joint(8, 40, elbow: 26, open: true)
            let stand = pose(0.94, 0, lean: 2, arms: side, feet: planted()), squat = pose(0.42, -0.17, lean: 58, bend: 14, neck: -20, arms: hands, feet: planted(heel: 24, y: 0.01))
            let hop = pose(0.52, -0.12, lean: 82, bend: 4, neck: -14, arms: hands, feet: foot(-0.55, y: 0.10))
            let plank = pose(0.43, -0.055, lean: 73, neck: -12, arms: hands, feet: foot(-1.0)), low = pose(0.175, -0.02, lean: 88, neck: -14, arms: hands, feet: foot(-1.0))
            let launch = pose(0.51, -0.18, lean: 48, bend: 14, neck: -12, arms: .floor(0.29, 0.36, y: 0.24, elbow: V3(0.8, 0.3, -1)), feet: planted(heel: 18, y: 0.012))
            let rise = pose(0.86, -0.08, lean: 16, neck: -6, arms: .joint(78, 20, elbow: 16, open: true), feet: planted(heel: 20, y: 0.01))
            let jump = pose(1.16, 0, lean: -2, neck: -6, arms: .joint(172, 20, elbow: 6, open: true), feet: planted(heel: 50, y: 0.16))
            let touch = pose(0.92, -0.02, lean: 8, arms: .joint(70, 40, elbow: 16, open: true), feet: planted(heel: 24, y: 0.01)), land = pose(0.80, -0.08, lean: 22, arms: side, feet: planted())
            return Motion([.init(stand, move: 0.25, hold: 0.5), .init(land, move: 0.2), .init(launch, move: 0.2), .init(squat, move: 0.3, hold: 0.1), .init(hop, move: 0.25), .init(plank, move: 0.7, hold: 0.2), .init(low, move: 0.65, hold: 0.2), .init(plank, move: 0.3, hold: 0.2), .init(hop, move: 0.25),
                           .init(squat, move: 0.23), .init(launch, move: 0.25), .init(rise, move: 0.2), .init(jump, move: 0.25), .init(touch, move: 0.18), .init(land, move: 0.4)], yaw: -64, smooth: true, cover: 5)
        case "mountain_climber":
            // 提膝那条腿和蹬直那条腿
            let knee = Leg.ankle(0.09, 0.19, -0.11, pitch: -58, knee: V3(0, -1, 1)), back = Leg(reach: .ankle(V3(0.09, 0.162, -0.876), pitch: -72, turn: 0, knee: V3(0, -1, 1)), toe: 72)
            let arms = Arm.floor(0.20, 0.40, elbow: V3(0.6, 0.3, -1)), base = Pose(0.445, -0.055, lean: 71, neck: -12, arms: arms, legs: knee, rightLeg: back)
            // 换腿时髋要抬高一点，膝盖才不会擦地
            let swap = Pose(0.53, -0.075, lean: 84, neck: -14, arms: arms, legs: .ankle(0.09, 0.30, -0.50, pitch: -70, knee: V3(0, -1, 1)))
            return Motion([.init(base, move: 0.2, hold: 0.08), .init(swap, move: 0.2), .init(base.mirrored, move: 0.2, hold: 0.08), .init(swap, move: 0.2)], yaw: -72, smooth: true)
        case "jumping_jack":
            func pose(_ y: Float, arm: Float, feet: Float, lift: Float, heel: Float) -> Pose { Pose(y, 0, arms: .joint(arm, 88, elbow: 14, open: true), legs: .plant(feet, 0, y: lift, turn: 12, heel: heel)) }
            let closed = pose(0.93, arm: 10, feet: 0.07, lift: 0, heel: 8), open = pose(0.87, arm: 164, feet: 0.40, lift: 0, heel: 8), air = pose(1.0, arm: 88, feet: 0.24, lift: 0.07, heel: 30)
            return Motion([.init(closed, move: 0.24, hold: 0.04), .init(air, move: 0.24), .init(open, move: 0.24, hold: 0.04), .init(air, move: 0.24)], yaw: -16, smooth: true, cover: 2)
        case "sled_push":
            let arms = Arm.to(0.24, 0.92, 0.88, elbow: V3(1, -0.6, -0.2), .thumb(.up))
            func pose(_ y: Float, _ left: Leg, _ right: Leg) -> Pose { Pose(y, 0, lean: 50, neck: -26, arms: arms, legs: left, rightLeg: right) }
            func foot(_ z: Float, _ y: Float = 0.014, heel: Float) -> Leg { .plant(0.10, z, y: y, turn: 4, heel: heel) }
            // 左脚从身下一直蹬到身后，右脚同时往前收
            let drive = pose(0.78, foot(-0.16, heel: 24), foot(-0.60, 0.18, heel: 58)), push = pose(0.80, foot(-0.64, heel: 52), foot(0.02, 0.18, heel: 18))
            return Motion([.init(drive, move: 0.4), .init(push, move: 0.32), .init(drive.mirrored, move: 0.4), .init(push.mirrored, move: 0.32)], props: sled + .track(travel: 1.0, dashes: 2, reach: 1.9), yaw: -72, smooth: true, cover: 1)
        case "battle_rope":
            // 拳头始终朝前，挂在手上的绳子只跟着上下走，不会乱甩
            func arm(_ y: Float) -> Arm { Arm(reach: .to(V3(0.20, y, 0.34), elbow: V3(0.5, -1, -0.8), .world), grip: .flat(fingers: .forward, back: .out)) }
            let a = Pose(0.80, -0.13, lean: 24, neck: -10, arms: arm(1.20), right: arm(0.82), legs: .plant(0.21, 0, turn: 16))
            return .rep(a, a.mirrored, up: 0.34, down: 0.34, top: 0, bottom: 0, props: ropes + [.ball(0, at: V3(0, 0.1, 1.25))], yaw: -56, cover: 0)
        default: return nil
        }
    }

    // MARK: 杠铃

    private static let hanging = V3(1, 0, -0.5), over = V3(1, 0, 0.3)
    private static func grip(_ y: Float, _ z: Float, x: Float = 0.25, elbow: V3) -> Arm { .to(x, y, z, elbow: elbow, .thumb(.inward)) }
    /// 前架位：杠搁在三角肌前束上，手腕后翻、掌心朝上，手肘才抬得到前面
    private static func racked(_ y: Float, _ z: Float) -> Arm {
        let fingers = V3(-0.05, 0.12, -1).unit()
        return Arm(reach: .to(V3(0.25, y, z) - fingers * Body.grip, elbow: V3(0.15, -1, 0), .world), grip: .flat(fingers: fingers, back: V3(0, -1, -0.12)))
    }
    private static func barbell(_ y: Float, _ z: Float, lean: Float, neck: Float = 0, arms: Arm, heel: Float = 0, feet: Float = 0.13, turn: Float = 12, shrug: Float = 0) -> Pose {
        Pose(y, z, lean: lean, neck: neck, shrug: shrug, arms: arms, legs: .plant(feet, 0, turn: turn, heel: heel))
    }
    private static let floor = barbell(0.58, -0.28, lean: 57, neck: -28, arms: grip(0.22, 0.135, elbow: hanging))
    private static let knee = barbell(0.83, -0.25, lean: 52, neck: -24, arms: grip(0.50, 0.14, elbow: hanging))
    /// 手肘从杠的上方绕到杠的前下方
    private static let turnover = barbell(0.84, -0.04, lean: 6, arms: grip(1.24, 0.205, elbow: V3(1, -0.5, -0.5)))
    private static let rack = barbell(0.94, 0, lean: 0, arms: racked(1.475, 0.085))
    /// 从地面翻到肩前（不含站起）
    private static let clean: [Motion.Key] = [
        .init(floor, move: 0.7, hold: 0.5), .init(knee, move: 0.36),
        .init(barbell(0.86, -0.05, lean: 13, neck: -4, arms: grip(0.72, 0.165, elbow: hanging)), move: 0.2),
        .init(barbell(0.99, 0.04, lean: -6, arms: grip(0.97, 0.16, elbow: V3(1, 0.1, -0.4)), heel: 30, shrug: 0.05), move: 0.18),
        .init(barbell(0.93, 0.01, lean: 2, arms: grip(1.18, 0.185, elbow: V3(1, 0.6, 0))), move: 0.15), .init(turnover, move: 0.15),
        .init(barbell(0.73, -0.12, lean: 10, arms: racked(1.255, 0.05), feet: 0.17), move: 0.7, hold: 0.25),
    ]
    /// 从肩前放回地面，杠一路贴着身体
    private static let lowering: [Motion.Key] = [
        .init(turnover.with { $0.hip.y = 0.92 }, move: 0.35), .init(barbell(0.91, -0.03, lean: 8, arms: grip(0.92, 0.175, elbow: hanging)), move: 0.4),
        .init(barbell(0.89, -0.10, lean: 22, neck: -8, arms: grip(0.735, 0.165, elbow: hanging)), move: 0.4), .init(knee, move: 0.5),
    ]

    // MARK: 壶铃

    /// 单手壶铃。tilt：壶身在手的哪个方向，90 顺着前臂垂在拳头外面，0 在手背一侧，负数靠向前臂
    private static func bell(_ side: Side, tilt: Float, handle: Float = 0.12, shift: Float = 0) -> [Prop] {
        let d = V3(cos(tilt.rad) * side.sign, -sin(tilt.rad), 0), c = V3(0, 0, shift), a = Prop.Anchor.grip(side)
        return [.tube(0.015, handle, at: c, turn: .y(90), .metal, on: a), .ball(0.095, at: c + d * 0.155, .plate, on: a)]
            + [Float(-1), 1].map { .tube(0.014, 0.10, at: c + d * 0.05 + V3(0, 0, $0 * (handle / 2 - 0.008)), turn: Prop.along(d), .metal, on: a) }
    }

    /// 左手举壶铃，右手右腿支撑，朝镜头这边转身
    private static let turkishGetUp: Motion = {
        // 手臂始终竖直指向天花板
        func locked(_ p: Pose) -> Pose {
            let s = Skeleton(p)[.clavicle].p
            return p.with { $0.arms[0] = .to(s.x, s.y + 0.625, s.z, elbow: V3(1, 0, -0.3), .thumb(.back)) }
        }
        func hand(_ x: Float, _ z: Float, y: Float = 0.04, elbow: V3 = V3(0.3, -0.4, -1), fingers: V3 = V3(0.7, 0, -0.7)) -> Arm { .floor(x, z, y: y, elbow: elbow, fingers: fingers) }
        let foot = Leg.plant(0.20, 0.42, turn: 14)
        func straight(_ x: Float, _ z: Float) -> Leg { .ankle(x, 0.095, z, pitch: 62, turn: 18, knee: V3(0.2, 1, 0.3)) }
        let lying = locked(Pose(0.115, 0, lean: -90, arms: .hang, right: hand(0.64, -0.22), legs: foot, rightLeg: straight(0.36, 0.80)))
        let elbow = locked(Pose(0.125, 0, lean: -58, turn: -8, bend: 6, side: -14, twist: -22, neck: -6, arms: .hang, right: hand(0.54, -0.22, elbow: V3(0, -1, -0.4)), legs: foot, rightLeg: straight(0.36, 0.80)))
        let sit = locked(Pose(0.125, 0, lean: -34, turn: -10, bend: 4, side: -8, twist: -16, neck: -8, arms: .hang, right: hand(0.46, -0.36), legs: foot, rightLeg: straight(0.36, 0.80)))
        let bridge = locked(Pose(0.37, 0.02, lean: -56, turn: -16, tilt: -23, side: -7, twist: -12, neck: -8, arms: .hang, right: hand(0.46, -0.36), legs: foot, rightLeg: straight(0.32, 0.76)))
        // 伸直的腿先收到身下，再穿到后面跪下
        let thread = locked(Pose(0.46, 0, lean: -28, turn: -26, tilt: -50, side: -8, twist: -6, neck: -8, arms: .hang, right: hand(0.48, -0.37), legs: foot, rightLeg: .ankle(0.20, 0.22, 0.12, pitch: -48, turn: 6, knee: V3(0.3, 0.2, 1))))
        let sweep = locked(Pose(0.54, -0.02, lean: -6, turn: -34, tilt: -60, side: -6, neck: -8, arms: .hang, right: hand(0.50, -0.38), legs: foot, rightLeg: .ankle(0.16, 0.12, -0.40, pitch: -178, turn: -10, knee: V3(0.3, -0.5, 1))))
        let kneel = locked(Pose(0.49, 0.0, lean: 2, neck: -10, arms: .hang, right: hand(0.38, -0.10, y: 0.50, fingers: V3(0.2, -1, 0.1)), legs: .plant(0.14, 0.42, turn: 6), rightLeg: Leg(reach: .ankle(V3(0.10, 0.155, -0.40), pitch: -76, turn: 0, knee: V3(0, -0.4, 1)), toe: 74)))
        let rise = locked(Pose(0.72, 0.22, lean: 14, neck: -10, arms: .hang, right: hand(0.40, 0.32, y: 0.68, fingers: V3(0.2, -1, 0.1)), legs: .plant(0.14, 0.42, turn: 6), rightLeg: .ankle(0.11, 0.22, -0.16, pitch: -56, knee: V3(0, -0.4, 1))))
        let stand = locked(Pose(0.94, 0.40, lean: 0, neck: -10, arms: .hang, right: hand(0.36, 0.43, y: 0.90, fingers: V3(0.15, -1, 0.1)), legs: .plant(0.14, 0.42, turn: 6), rightLeg: .ankle(0.13, 0.085, 0.38, turn: 8)))
        // 每到一个支撑姿势都停稳；thread 和 rise 只是路过
        let steps: [(Pose, Float, Float)] = [(lying, 0.9, 0.5), (elbow, 0.8, 0.5), (sit, 0.8, 0.4), (bridge, 0.45, 0.4), (thread, 0.45, 0), (sweep, 0.9, 0.5), (kneel, 0.5, 0.5), (rise, 0.5, 0)]
        let up = steps.map { Motion.Key($0.0, move: $0.1, hold: $0.2) }, down = steps.indices.dropFirst().reversed().map { Motion.Key(steps[$0].0, move: steps[$0 - 1].1, hold: steps[$0].2) }
        return Motion(up + [.init(stand, move: 0.5, hold: 0.9)] + down, props: bell(.left, tilt: -40), yaw: -56, cover: 6)
    }()

    // MARK: 雪橇、战绳

    private static let sled: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
        [.beam(V3(s * 0.24, 0.08, 0.90), V3(s * 0.24, 1.10, 0.90), 0.022, .metal), .box(V3(0.07, 0.06, 1.0), at: V3(s * 0.24, 0.03, 1.28), .frame)]
    } + [.box(V3(0.55, 0.04, 0.62), at: V3(0, 0.08, 1.30), .frame), .beam(V3(-0.24, 0.55, 0.90), V3(0.24, 0.55, 0.90), 0.018), .beam(V3(0, 0.1, 1.30), V3(0, 0.45, 1.30), 0.024, .metal)]
        + (0..<3).map { .tube(0.20, 0.05, at: V3(0, 0.13 + Float($0) * 0.055, 1.30), turn: .z(90), .plate) }

    /// 绳子上的波浪：波峰挂在同侧的手上，波谷挂在另一只手上，两手交替时波峰波谷跟着互换
    private static let ropes: [Prop] = Side.allCases.flatMap { side -> [Prop] in
        let s = side.sign, other: Side = side == .left ? .right : .left
        // 拳头朝前时，手的坐标系：X 往左，-Y 往前，Z 往上
        func node(_ on: Side, _ z: Float, _ drop: Float) -> Prop.End { .on(.grip(on), V3(on == side ? 0 : s * 0.40, -z, -drop)) }
        let nodes = [.grip(side), node(side, 0.12, 0), node(other, 0.42, 0.04), node(other, 0.60, 0.08), node(side, 0.94, 0.16), node(side, 1.14, 0.22), node(other, 1.50, 0.34), node(other, 1.70, 0.42), .world(s * 0.12, 0.05, 2.7)]
        return zip(nodes, nodes.dropFirst()).map { .link($0, $1, 0.018, .rope) }
    }
}
