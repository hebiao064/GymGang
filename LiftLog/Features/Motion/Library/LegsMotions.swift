import simd

extension MotionLibrary {
    static func legs(_ key: String) -> Motion? {
        switch key {
        // MARK: 深蹲
        case "squat":
            return LegRig.sweep(props: .barbell(plate: 0.22), LegRig.squat(0.40, lean: 38, arms: LegRig.highBar))
        case "low_bar_squat":
            return LegRig.sweep(props: .barbell(plate: 0.22), LegRig.squat(0.42, lean: 54, x: 0.20, turn: 25, load: LegRig.lowBarAt, arms: LegRig.lowBar))
        case "paused_squat":
            return LegRig.sweep(down: 1.8, end: 2.2, props: .barbell(plate: 0.19), LegRig.squat(0.38, lean: 38, arms: LegRig.highBar))
        case "front_squat":
            // 杠压在三角肌上，跟着躯干走；手腕后翻，手指勾住杠。肩膀压低一点，手肘才抬得起来
            let down = LegRig.squat(0.36, lean: 16, load: LegRig.frontRackAt) { _ in
                .to(0.24, 0.075, 0.175, elbow: V3(0.2, 0.3, 1), .flat(fingers: V3(0, -0.2, -1), back: V3(0, -1, 0.2)), in: .chest)
            }
            return LegRig.sweep(props: .barbell(plate: 0.20, at: LegRig.frontRackAt + V3(0, Body.shoulder.y, 0), on: .bone(.chest))) { u in down(u).with { ($0.shrug, $0.reach) = (-0.03, -0.03) } }
        case "box_squat":
            return LegRig.sweep(down: 1.7, end: 0.8, props: .barbell(plate: 0.22) + .box(0.50, 0.30, 0.36, z: -0.38),
                                LegRig.squat(0.43, lean: 52, x: 0.23, turn: 25, over: 0.01, arms: LegRig.highBar))
        case "smith_squat":
            return LegRig.sweep(props: .smith(z: -0.05), LegRig.squat(0.42, lean: 26, over: -0.05, arms: LegRig.highBar))
        case "goblet_squat":
            let bell: [Prop] = [.tube(0.016, 0.2, at: V3(0, 0.12, 0.18), turn: .z(90), .metal, on: .bone(.chest))]
                + [Float(0.03), 0.21].map { .tube(0.066, 0.07, at: V3(0, $0, 0.18), turn: .z(90), .plate, on: .bone(.chest)) }
            return LegRig.sweep(props: bell, yaw: -40, LegRig.squat(0.34, lean: 18, x: 0.23, turn: 30, load: V3(0, -0.10, 0.06)) { _ in
                .to(0.078, -0.09, 0.13, elbow: V3(0.35, -1, 0), .flat(fingers: V3(-0.2, 0.5, 0.8), back: V3(0.9, -0.5, 0)), in: .chest, open: true)
            })
        case "db_squat":
            return LegRig.sweep(props: .dumbbells(), LegRig.squat(0.43, lean: 34, x: 0.16, load: V3(0, -0.2, 0.05)) { LegRig.hanging($0, x: 0.33) })
        case "bodyweight_squat":
            return LegRig.sweep(LegRig.squat(0.40, lean: 34, load: V3(0, -0.1, 0.03)) { .joint(88 + $0.lean, 4, elbow: 4, roll: -90, open: true) })
        case "belt_squat": return beltSquat
        case "hack_squat": return hackSquat
        case "pendulum_squat": return pendulumSquat
        case "pistol_squat":
            // 支撑腿是右腿，离镜头近
            return LegRig.sweep(down: 1.8, up: 1.3, yaw: -60) { u in
                let lean = lerp(3, 40, u), y = lerp(0.94, 0.32, u), free = acos((y - lerp(0.17, 0.27, u)) / 0.87) * 180 / .pi
                return Pose(y, lerp(0, -0.17, u), x: -0.02, lean: lean, bend: 14 * u, neck: -20 * u, arms: .joint(86 + lean + 14 * u, 4, elbow: 4, roll: -90, open: true),
                            legs: .joint(free + lean, knee: 3, ankle: 5), rightLeg: .plant(0.075, 0, turn: 6))
            }
        case "sissy_squat": return sissySquat
        case "wall_sit":
            let pose = Pose(0.52, 0, lean: -2, arms: .joint(9, 90, elbow: 4, roll: -80, open: true), legs: .plant(0.14, 0.42, turn: 6))
            return .hold(pose, props: [.box(V3(1.1, 1.5, 0.06), at: V3(0, 0.75, -0.16), .floor)], yaw: -60)

        // MARK: 弓步
        case "lunge": return LegRig.alternate(props: .dumbbells()) { LegRig.lunge($0) { LegRig.hanging($0, x: 0.27) } }
        case "barbell_lunge": return LegRig.alternate(props: .barbell(plate: 0.17)) { LegRig.lunge($0, arms: LegRig.highBar) }
        case "walking_lunge":
            let keys = LegRig.path(1.6, n: 6, walkingStep)
            return Motion(keys + keys.map { .init($0.pose.mirrored, move: $0.move, hold: $0.hold) }, props: .dumbbells() + .track(travel: 1.9), yaw: -65, smooth: true)
        case "bulgarian_split_squat":
            return LegRig.sweep(props: .dumbbells() + LegRig.crossBench(z: -0.66), yaw: -60) { u in
                splitSquat(u, top: 0.85, low: 0.50, lean: 16, over: 0.06, rear: Leg(reach: .ankle(V3(0.10, 0.50, -0.60), pitch: -150, turn: 0, knee: V3(0, -1, 0.6)))) { LegRig.hanging($0, x: 0.27) }
            }
        case "smith_split_squat":
            return LegRig.sweep(props: .smith(z: -0.05), yaw: -60) { u in
                splitSquat(u, top: 0.83, low: 0.52, lean: 3, over: -0.05, rear: .plant(0.10, -0.60, turn: 0, heel: 55), arms: LegRig.highBar)
            }
        case "db_step_up": return LegRig.sweep(down: 1.3, up: 1.4, props: .dumbbells() + .box(0.55, 0.40, 0.42, z: 0.38), yaw: -65, cover: 0, stepUp)

        // MARK: 硬拉
        case "romanian_deadlift":
            return LegRig.sweep(down: 1.8, props: .barbell(plate: 0.20), yaw: -110) { LegRig.hinge($0, low: 0.41, knee: 30, shin: 2, x: 0.27) }
        case "stiff_leg_deadlift":
            return LegRig.sweep(down: 1.8, props: .barbell(plate: 0.17), yaw: -110) { LegRig.hinge($0, low: 0.32, knee: 9, shin: -4, x: 0.27, barZ: 0.13) }
        case "db_romanian_deadlift":
            return LegRig.sweep(down: 1.8, props: .dumbbells(), yaw: -110) { LegRig.hinge($0, low: 0.42, knee: 30, shin: 2, x: 0.16, gap: 0.04) }

        // MARK: 蹬腿、腿屈伸
        case "leg_press":
            let base = LegRig.reclined
            return LegRig.sweep(props: LegRig.legPressRig(base), yaw: -70) { base.pressed(lerp(0.83, 0.43, $0)) }
        case "seated_leg_press": return seatedLegPress
        case "leg_extension": return legExtension
        case "leg_curl": return legCurl
        case "seated_leg_curl": return seatedLegCurl
        case "hip_adduction": return hipAdduction
        case "nordic_curl": return nordicCurl
        default: return nil
        }
    }

    // MARK: - 徒手

    /// 膝盖以上成一条直线往后倒，膝盖往前推，脚跟越抬越高
    private static var sissySquat: Motion {
        let post = V3(0.46, 1.08, 0.22)
        return LegRig.sweep(down: 1.8, up: 1.2, props: [.beam(V3(post.x, 0, post.z), V3(post.x, 1.45, post.z), 0.025, .metal)] + .box(0.34, 0.03, 0.34, x: post.x, z: post.z), yaw: -70) { u in
            let heel = lerp(12, 58, u), shin = lerp(6, 62, u), back = lerp(3, 48, u)
            let ball = V3(0, 0.025, 0.125), ankle = ball - Quat.x(heel).act(Body.ball)
            let hip = ankle + Quat.x(shin).act(V3(0, Body.shin, 0)) + Quat.x(-back).act(V3(0, Body.thigh, 0))
            return Pose(hip.y, hip.z, lean: -back, neck: back * 0.5, arms: .to(post.x, post.y, post.z, elbow: V3(0.3, -1, -0.3), .thumb(.up)),
                        right: .to(0.10, -0.16, 0.13, elbow: V3(1, -0.6, 0), .flat(fingers: .inward, back: .forward), in: .chest, open: true), legs: .plant(Body.hipHalf, 0, turn: 0, heel: heel))
        }
    }

    private static var nordicCurl: Motion {
        let knee = V3(0, 0.105, 0), ankle = V3(0.095, 0.17, -0.425)
        let props: [Prop] = [.box(V3(0.55, 0.05, 0.42), at: V3(0, 0.025, -0.02), round: 0.02, .pad), .tube(0.05, 0.5, at: V3(0, 0.262, -0.40), .pad)]
            + [Float(-1), 1].flatMap { s -> [Prop] in [.beam(V3(s * 0.28, 0.02, -0.40), V3(s * 0.28, 0.28, -0.40), 0.02), .beam(V3(s * 0.28, 0.02, -0.52), V3(s * 0.28, 0.02, -0.18), 0.025)] }
        return LegRig.sweep(down: 2.8, up: 1.4, start: 0.4, end: 0.2, props: props, yaw: -100, cover: 2) { u in
            let lean = lerp(2, 72, u), hip = knee + Quat.x(lean).act(V3(0, Body.thigh, 0))
            var p = Pose(hip.y, hip.z, lean: lean, neck: -14 * u, legs: Leg(reach: .ankle(ankle, pitch: -90, turn: 0, knee: V3(0, -1, 1)), toe: 60))
            // 前半程双手放在胸前，快到底时伸出去撑地
            let ready = Skeleton(p)[.chest].point(V3(0.17, 0.16, 0.24)), floor = V3(0.25, 0.04, 0.98), t = max(0, (u - 0.45) / 0.55), at = lerp(ready, floor, t)
            p.arms = LegRig.both(Arm(reach: .to(at, elbow: V3(0.8, -0.3, -0.6), .world), grip: .flat(fingers: lerp(V3(-0.2, 1, 0.1), .forward, t), back: lerp(.back, .up, t)), open: true))
            return p
        }
    }

    // MARK: - 弓步

    /// 前后脚站定的分腿蹲，身体竖直上下。前腿是右腿，离镜头近
    private static func splitSquat(_ u: Float, top: Float, low: Float, lean: Float, over: Float, rear: Leg, arms: (Pose) -> Arm) -> Pose {
        var p = Pose(lerp(top, low, u), 0, lean: lean, neck: -lean * 0.4, legs: rear, rightLeg: .plant(0.11, 0.36, turn: 4))
        p.hip.z = over - Skeleton(p)[.chest].point(LegRig.highBarAt + Body.shoulder).z
        p.arms = LegRig.both(arms(p))
        return p
    }

    /// 右腿先踩在箱子上，发力站上去，左脚跟着轻轻点箱
    private static func stepUp(_ u: Float) -> Pose {
        // 左脚先抬过箱沿再往前放
        let lift = 0.44 * min(u / 0.6, 1) - 0.04 * max(0, u - 0.6) / 0.4, ahead = max(0, (u - 0.55) / 0.45)
        var p = Pose(lerp(0.92, 1.335, u), lerp(0.02, 0.30, u), lean: lerp(20, 4, u), legs: .plant(0.11, lerp(-0.10, 0.30, ahead), y: lift, heel: 30 * sin(u * .pi)), rightLeg: .plant(0.11, 0.32, y: 0.40, turn: 6))
        p.arms = LegRig.both(LegRig.hanging(p, x: 0.28))
        return p
    }

    /// 行走箭步蹲：人留在画面中间，左脚踩住地面往后退，右脚迈到前面
    private static func walkingStep(_ u: Float) -> Pose {
        let w = min(max((u - 0.12) / 0.76, 0), 1), swing = w * w * (3 - 2 * w), up = sin(u * .pi)
        var p = Pose(0.535 + 0.38 * up, 0, lean: 6)
        p.legs = [.plant(0.10, 0.39 - 0.95 * u, turn: 4, heel: 55 * max(0, u * 2 - 1)),
                  .plant(0.10, -0.56 + 1.9 * swing - 0.95 * u, y: 0.17 * sin(swing * .pi), turn: 4, heel: 55 * (1 - swing))]
        p.arms = LegRig.both(LegRig.hanging(p, x: 0.27))
        return p
    }
}

// MARK: - 器械

extension MotionLibrary {
    private static var beltSquat: Motion {
        // 人站在两块踏板上，杠杆从中间穿过，配重挂在髋部腰带下面
        let step: Float = 0.30, belt = Prop.Anchor.bone(.pelvis), end = V3(0, -0.55, -0.40)
        var props: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
            [.box(V3(0.30, step, 0.55), at: V3(s * 0.25, step / 2, 0.05), .frame), .beam(V3(s * 0.24, 0, 0.62), V3(s * 0.24, 1.30, 0.44), 0.022, .metal), .tube(0.018, 0.14, at: V3(s * 0.24, 1.30, 0.44), turn: .y(90), .pad)]
        }
        props += [.link(.world(0, 0.18, 0.70), .on(belt, end), 0.028, .frame), .tube(0.17, 0.05, at: end + V3(0.05, 0, 0), .plate, on: belt), .tube(0.17, 0.05, at: end - V3(0.05, 0, 0), .plate, on: belt),
                  .link(.on(belt, V3(0, 0, 0.09)), .on(belt, V3(0, -0.41, -0.02)), 0.012, .rope), .box(V3(0.35, 0.07, 0.25), at: V3(0, 0.03, -0.005), round: 0.03, .rope, on: belt)]
        return LegRig.sweep(props: props) { u in
            // 骨盆角度固定，配重才会一直垂在下面
            Pose(step + lerp(0.94, 0.38, u), lerp(0.02, -0.16, u), lean: 10, bend: lerp(-8, 6, u), arms: .to(0.24, 1.32, 0.42, elbow: V3(0.6, -1, -0.4), .thumb(.forward)), legs: .plant(0.20, 0, y: step, turn: 14))
        }
    }

    /// 肩垫、靠板和配重片是一个整体，跟着躯干走
    private static func sled(plates: Float) -> [Prop] {
        let back = Prop.Anchor.bone(.pelvis)
        return [.box(V3(0.36, 0.72, 0.06), at: V3(0, 0.35, -0.145), round: 0.025, .pad, on: back), .box(V3(0.60, 0.10, 0.04), at: V3(0, 0.30, -0.19), .frame, on: back)] + [Float(-1), 1].flatMap { s -> [Prop] in
            [.box(V3(0.12, 0.07, 0.24), at: V3(s * 0.135, 0.60, -0.02), round: 0.025, .pad, on: back), .tube(0.02, 0.18, at: V3(s * 0.38, 0.30, -0.19), .metal, on: back), .tube(plates, 0.09, at: V3(s * 0.40, 0.30, -0.19), .plate, on: back),
             .tube(0.015, 0.14, at: V3(s * 0.25, 0.60, 0.13), turn: .y(90), .metal, on: back)]
        }
    }
    private static let sledArms = Arm.to(0.25, 0.115, 0.13, elbow: V3(0.6, -1, 0.3), .thumb(.forward), in: .chest)

    /// 斜面踏板：foot 为脚踝位置，pitch 为踏板倾角
    private static func footplate(_ ankle: V3, pitch: Float) -> [Prop] {
        let q = Quat.x(-pitch), c = V3(0, ankle.y, ankle.z) + q.act(V3(0, -0.11, 0.06))
        return [.box(V3(0.62, 0.05, 0.44), at: c, turn: q, .frame)] + [Float(-1), 1].map { .beam(V3($0 * 0.26, 0.02, c.z + 0.08), c + V3($0 * 0.26, 0, 0.08), 0.025) }
    }

    private static var hackSquat: Motion {
        let tilt: Float = 38, q = Quat.x(-tilt), ankle = V3(0.15, 0.32, 0.36)
        // s 沿导轨方向
        func hip(_ s: Float) -> V3 { V3(0, ankle.y, ankle.z) + q.act(V3(0, s, -0.16)) }
        let low = hip(0.37) + q.act(V3(0, -0.22, -0.20)), high = hip(0.82) + q.act(V3(0, 0.75, -0.20))
        let rails: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
            let o = V3(s * 0.27, 0, 0)
            return [.beam(low + o, high + o, 0.025, .metal), .beam(V3(o.x, 0, high.z), high + o, 0.03), .beam(V3(o.x, 0.03, high.z), V3(o.x, 0.03, ankle.z + 0.2), 0.03)]
        }
        return LegRig.sweep(props: rails + sled(plates: 0.17) + footplate(ankle, pitch: 24), yaw: -65) { u in
            let h = hip(lerp(0.82, 0.37, u))
            return Pose(h.y, h.z, lean: -tilt, neck: 10, arms: sledArms, legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: 24, turn: 6, knee: V3(0.12, 0.3, 1)))
        }
    }

    private static var pendulumSquat: Motion {
        // 靠垫装在长摆臂上，绕身后的转轴走弧线
        let pivot = V3(0, 1.25, -1.05), ankle = V3(0.15, 0.33, 0.33), radius: Float = 1.2
        let props: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
            let x = s * 0.30
            return [.link(.world(x, pivot.y, pivot.z), .on(.bone(.pelvis), V3(x, 0.50, -0.19)), 0.026, .frame), .link(.world(x, pivot.y, pivot.z), .on(.bone(.pelvis), V3(x, 0.08, -0.19)), 0.026, .frame),
                    .beam(V3(x, 0, pivot.z + 0.25), V3(x, pivot.y, pivot.z), 0.03), .beam(V3(x, 0, pivot.z - 0.35), V3(x, pivot.y, pivot.z), 0.03), .beam(V3(x, 0.03, pivot.z - 0.35), V3(x, 0.03, ankle.z + 0.2), 0.03)]
        } + [.tube(0.04, 0.7, at: pivot, .metal)]
        return LegRig.sweep(props: props + sled(plates: 0.17) + footplate(ankle, pitch: 20), yaw: -65) { u in
            let a = lerp(5, 36, u), h = pivot + Quat.x(a).act(V3(0, 0, radius))
            return Pose(h.y, h.z, lean: a - 41, neck: 8, arms: sledArms, legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: 20, turn: 6, knee: V3(0.12, 0.3, 1)))
        }
    }

    private static var seatedLegPress: Motion {
        let base = LegRig.Press(hip: V3(0, 0.56, -0.25), lean: -20, angle: 4, high: 0.02)
        let start = base.pressed(0.60)
        let plate = LegRig.attach([.box(V3(0.50, 0.44, 0.04), at: base.footCenter(0.60), turn: .x(-base.angle), .frame)], to: .foot, in: start)
        let props = plate + .seat(height: 0.43, z: -0.18, depth: 0.40, backrest: 0.72, lean: 20) + LegRig.sideHandles(y: 0.42, z: -0.12)
            + [.beam(V3(0, 0.05, -0.2), V3(0, 0.05, 0.85), 0.03), .link(.world(0, 0.08, 0.10), .on(.bone(.foot), V3(-base.x, -0.12, -0.02)), 0.028, .frame)]
        return .rep(start, base.pressed(0.83), props: props, yaw: -65)
    }

    /// 坐姿腿屈伸、腿弯举、内收共用的坐姿，thigh 为大腿离竖直方向的角度
    private static func seated(_ y: Float = 0.68, lean: Float = -12, thigh: Float, out: Float = 0, knee: Float, ankle: Float = 0, x: Float = 0.25) -> Pose {
        Pose(y, 0, lean: lean, neck: 6, arms: .to(x, y - 0.10, 0.02, elbow: V3(0.4, 0, -1), .thumb(.forward)), legs: .joint(thigh + lean, out: out, knee: knee, ankle: ankle))
    }
    private static func chair(_ y: Float = 0.68, lean: Float = 12) -> [Prop] { .seat(height: y - 0.12, z: 0.10, depth: 0.46, backrest: 0.66, lean: lean) + LegRig.sideHandles(y: y - 0.10, z: 0.02) }

    private static var legExtension: Motion {
        let knee = V3(0, 0.66, 0.44)
        return .rep(seated(thigh: 87, knee: 92, ankle: -5), seated(thigh: 87, knee: 3, ankle: 5), down: 2.2, top: 1.0,
                    props: chair() + .roller(on: .shin, at: V3(-0.095, -0.36, 0.088)) + .lever(0.23, knee.y, knee.z, to: .on(.bone(.shin), V3(0.135, -0.36, 0.088)))
                        + [.tube(0.05, 0.05, at: V3(0.23, knee.y, knee.z), .metal), .beam(V3(0.23, knee.y, knee.z), V3(0.15, 0.50, 0.20), 0.02)], yaw: -60)
    }

    private static var seatedLegCurl: Motion {
        let knee = V3(0, 0.695, 0.44)
        return .rep(seated(thigh: 92, knee: 4, ankle: 5), seated(thigh: 92, knee: 108), down: 2.0, top: 1.0,
                    props: chair() + .roller(on: .shin, at: V3(-0.095, -0.36, -0.085)) + .lever(0.23, knee.y, knee.z, to: .on(.bone(.shin), V3(0.135, -0.36, -0.085)))
                        + [.tube(0.05, 0.05, at: V3(0.23, knee.y, knee.z), .metal), .beam(V3(0.23, knee.y, knee.z), V3(0.15, 0.50, 0.20), 0.02),
                           .tube(0.05, 0.40, at: V3(0, 0.80, 0.30), .pad), .beam(V3(0.23, knee.y, knee.z), V3(0.20, 0.80, 0.30), 0.018)], yaw: -75, pitch: 4)
    }

    private static var legCurl: Motion {
        let y: Float = 0.74, knee = V3(0.23, y, -0.44)
        func pose(_ bend: Float) -> Pose { Pose(y, 0, lean: 90, neck: -28, arms: .to(0.23, 0.50, 0.62, elbow: V3(1, 0.2, 0.2), .thumb(.forward)), legs: .joint(0, knee: bend, ankle: 5)) }
        let props: [Prop] = [.box(V3(0.40, 0.08, 0.98), at: V3(0, y - 0.155, 0.10), round: 0.03, .pad), .beam(V3(0, 0.03, -0.20), V3(0, y - 0.19, -0.20), 0.035), .beam(V3(0, 0.03, 0.45), V3(0, y - 0.19, 0.45), 0.035),
                             .beam(V3(0, 0.03, -0.45), V3(0, 0.03, 0.65), 0.035), .beam(V3(-0.28, 0.03, 0.55), V3(0.28, 0.03, 0.55), 0.03), .beam(V3(-0.28, 0.03, -0.40), V3(0.28, 0.03, -0.40), 0.03),
                             .beam(V3(0.23, 0.50, 0.55), V3(0.23, 0.50, 0.70), 0.015, .metal), .beam(V3(-0.23, 0.50, 0.55), V3(-0.23, 0.50, 0.70), 0.015, .metal), .beam(V3(-0.23, 0.50, 0.55), V3(0.23, 0.50, 0.55), 0.015, .metal),
                             .tube(0.05, 0.05, at: knee, .metal), .beam(knee, V3(0.17, y - 0.17, -0.25), 0.02)]
        return .rep(pose(4), pose(112), down: 2.0, top: 1.0, props: props + .roller(on: .shin, at: V3(-0.095, -0.37, -0.085)) + .lever(knee.x, knee.y, knee.z, to: .on(.bone(.shin), V3(0.135, -0.37, -0.085))), yaw: -120, pitch: 22)
    }

    private static var hipAdduction: Motion {
        let pads: [Prop] = [Side.left, .right].flatMap { side -> [Prop] in
            let s = side.sign, thigh = Prop.Anchor.bone(Bone.thigh.on(side))
            return [.box(V3(0.05, 0.22, 0.15), at: V3(-s * 0.085, -0.34, 0), round: 0.02, .pad, on: thigh), .link(.world(s * 0.06, 0.42, 0.10), .on(thigh, V3(-s * 0.10, -0.34, -0.05)), 0.02, .frame),
                    .box(V3(0.11, 0.025, 0.24), at: V3(0, -0.10, 0.05), .frame, on: .bone(Bone.foot.on(side)))]
        }
        return .rep(seated(0.60, thigh: 86, out: 46, knee: 78), seated(0.60, thigh: 86, out: 3, knee: 78), down: 1.8, top: 1.0, props: chair(0.60) + pads, yaw: -28, pitch: 22, cover: 0)
    }
}

// MARK: - 共用

/// 腿部动作共用的姿势算法和器械，CalfMotions 也用
enum LegRig {
    static func both(_ arm: Arm) -> [Arm] { [arm, arm] }

    /// 沿 f 从 0 走到 1，快慢变化和 Motion.rep 一样。中间多取几个点，杠铃的竖直路线、导轨、踩实的脚才不会在半路偏掉
    static func path(_ seconds: Float, hold: Float = 0, n: Int = 4, _ f: (Float) -> Pose) -> [Motion.Key] {
        (0..<n).map { i in
            let t = Float(i) / Float(n)
            return .init(f(t * t * (3 - 2 * t)), move: seconds / Float(n), hold: i == 0 ? hold : 0)
        }
    }
    /// f(0) 起始，f(1) 另一头，走一个来回。缩略图默认用另一头，cover 从 0 到 4 对应 f(0) 到 f(1)
    static func sweep(down: Float = 1.5, up: Float = 1.0, start: Float = 0.3, end: Float = 0.3, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Int = 4, _ f: (Float) -> Pose) -> Motion {
        Motion(path(down, hold: start, f) + path(up, hold: end) { f(1 - $0) }, props: props, yaw: yaw, pitch: pitch, smooth: true, cover: cover)
    }
    /// 左右各走一个来回
    static func alternate(props: [Prop], yaw: Float = -60, _ f: (Float) -> Pose) -> Motion {
        let keys = path(1.3, hold: 0.2, n: 6, f) + path(1.1, hold: 0.2, n: 6) { f(1 - $0) }
        return Motion(keys + keys.map { .init($0.pose.mirrored, move: $0.move, hold: $0.hold) }, props: props, yaw: yaw, smooth: true, cover: 6)
    }
    /// 把按世界坐标摆好的零件固定到某根骨头上
    static func attach(_ props: [Prop], to bone: Bone, in pose: Pose) -> [Prop] {
        let f = Skeleton(pose)[bone], back = f.q.inverse
        return props.map { p in
            var p = p
            (p.anchor, p.at, p.turn) = (.bone(bone), back.act(p.at - f.p), back * p.turn)
            return p
        }
    }

    // MARK: 手

    // 杠在肩上的位置，相对两肩连线中点
    static let highBarAt = V3(0, 0.06, -0.105), lowBarAt = V3(0, 0.0, -0.125), frontRackAt = V3(0, 0.06, 0.10)
    static func highBar(_ p: Pose) -> Arm { .to(0.34, highBarAt.y, highBarAt.z, elbow: V3(0.3, -1, -0.5), .thumb(.inward), in: .chest) }
    static func lowBar(_ p: Pose) -> Arm { .to(0.42, lowBarAt.y, lowBarAt.z, elbow: V3(0.3, -0.7, -1), .thumb(.inward), in: .chest) }
    /// 手臂从肩膀垂直向下，手离身体中线 x
    static func hanging(_ p: Pose, x: Float) -> Arm {
        let s = Skeleton(p)[.clavicle].p, reach: Float = 0.632
        return .to(x, s.y - (reach * reach - (x - s.x) * (x - s.x)).squareRoot(), s.z, elbow: .back, .thumb(.forward))
    }

    // MARK: 姿势

    /// 深蹲：低点髋高 depth。髋的前后位置由「重量 load 始终在 over 上方」反推，杠铃走竖直线
    static func squat(_ depth: Float, lean: Float, x: Float = 0.17, turn: Float = 20, load: V3 = highBarAt, over: Float = 0.045, arms: @escaping (Pose) -> Arm) -> (Float) -> Pose {
        { u in
            var p = Pose(lerp(0.94, depth, u), 0, lean: lerp(3, lean, u), neck: -lean * 0.45 * u, legs: .plant(x, 0, turn: turn))
            p.hip.z = over - Skeleton(p)[.chest].point(load + V3(0, Body.shoulder.y, 0)).z
            p.arms = both(arms(p))
            return p
        }
    }

    /// 罗马尼亚硬拉一类：杠贴着腿走竖直线，躯干前倾多少由手臂长度反推
    static func hinge(_ u: Float, low: Float, knee: Float, shin: Float, x: Float, barZ: Float = 0.085, gap: Float = 0) -> Pose {
        let bend = lerp(6, knee, u), tilt = lerp(3, shin, u)
        let hip = V3(0, Body.ankle, 0) + Quat.x(tilt).act(V3(0, Body.shin, 0)) + Quat.x(tilt - bend).act(V3(0, Body.thigh, 0))
        let hand = V3(x, lerp(0.80, low, u), lerp(0.105, barZ, u) + gap)
        var p = Pose(hip.y, hip.z, arms: .to(hand.x, hand.y, hand.z, elbow: V3(0.3, 0, -1), .thumb(.inward)), legs: .plant(0.11, 0, turn: 6))
        var (a, b): (Float, Float) = (0, 110)
        for _ in 0..<16 {
            p.lean = (a + b) / 2
            if simd_distance(Skeleton(p)[.clavicle].p, hand) > 0.632 { a = p.lean } else { b = p.lean }
        }
        p.neck = -p.lean * 0.3
        return p
    }

    /// 向前跨一步再下蹲：左脚前半程迈出落地，右脚原地踮起
    static func lunge(_ u: Float, arms: (Pose) -> Arm) -> Pose {
        let s = min(u / 0.5, 1), swing = s * s * (3 - 2 * s)
        var p = Pose(0.94 - 0.405 * pow(u, 1.4), 0.55 * sin(min(u / 0.9, 1) * .pi / 2), lean: lerp(3, 7, u),
                     legs: .plant(0.11, 0.94 * swing, y: 0.12 * sin(swing * .pi), turn: 6), rightLeg: .plant(0.11, 0, turn: 4, heel: 55 * min(u * 1.4, 1)))
        p.arms = both(arms(p))
        return p
    }

    // MARK: 蹬腿机

    /// 靠坐着蹬踏板。angle：蹬的方向离地平线的角度；high：脚比髋高多少（沿踏板方向）
    struct Press {
        var hip: V3, lean: Float, angle: Float, high: Float, x: Float = 0.14
        var out: V3 { V3(0, sin(angle.rad), cos(angle.rad)) }
        var up: V3 { V3(0, cos(angle.rad), -sin(angle.rad)) }
        /// 脚踝离髋 s；heel 为踮脚角度，脚掌不动、脚跟远离踏板
        func pressed(_ s: Float, heel: Float = 0) -> Pose {
            let a = hip + out * s + up * high
            return Pose(hip.y, hip.z, lean: lean, neck: 12, arms: .to(0.27, hip.y - 0.08, hip.z + 0.12, elbow: V3(0.6, 0, -1), .thumb(.forward)),
                        legs: Leg(reach: .ankle(V3(x, a.y, a.z), pitch: 90 + angle - heel, turn: 0, knee: up + V3(0.1, 0, 0)), toe: heel))
        }
        /// 踏板中心（板厚 0.04）
        func footCenter(_ s: Float) -> V3 { hip + out * (s + Body.ankle + 0.022) + up * (high + 0.06) }
    }

    static let reclined = Press(hip: V3(0, 0.42, -0.35), lean: -52, angle: 45, high: 0.10)
    /// 45 度倒蹬机。raise：踏板往上挪多少，提踵时只让前脚掌踩在下沿
    static func legPressRig(_ base: Press, raise: Float = 0) -> [Prop] {
        let s: Float = 0.83, start = base.pressed(s), c = base.footCenter(s) + base.up * raise, q = Quat.x(-base.angle), back = Prop.Anchor.bone(.pelvis)
        var props: [Prop] = attach([.box(V3(0.60, 0.46, 0.04), at: c, turn: q, .frame), .tube(0.02, 1.0, at: c + base.out * 0.10, .metal)]
            + [Float(-1), 1].map { .tube(0.17, 0.10, at: c + base.out * 0.10 + V3($0 * 0.42, 0, 0), .plate) }, to: .toes, in: start)
        props += [.box(V3(0.36, 0.74, 0.07), at: V3(0, 0.40, -0.145), round: 0.03, .pad, on: back), .box(V3(0.36, 0.07, 0.30), at: V3(0, -0.15, 0.02), round: 0.03, .pad, on: back)]
        for x in [Float(-0.33), 0.33] {
            // 导轨从踏板下沿穿过
            let high = base.footCenter(0.92) - base.up * 0.30 + V3(x, 0, 0), low = high - base.out * ((high.y - 0.03) / base.out.y)
            props += [.beam(low, high, 0.025, .metal), .beam(V3(x, 0.03, high.z), high, 0.03), .beam(V3(x, 0.03, -0.85), V3(x, 0.03, high.z), 0.03)]
        }
        return props + sideHandles(y: base.hip.y - 0.08, z: base.hip.z + 0.12, x: 0.27) + [.beam(V3(0, 0.03, -0.85), V3(0, 0.62, -0.85), 0.03)]
    }

    // MARK: 零件

    /// 座椅两侧的扶手
    static func sideHandles(y: Float, z: Float, x: Float = 0.25) -> [Prop] {
        [Float(-1), 1].flatMap { s -> [Prop] in [.tube(0.015, 0.16, at: V3(s * x, y, z), turn: .y(90), .metal), .beam(V3(s * x, y, z - 0.07), V3(s * 0.12, y - 0.06, z - 0.07), 0.013, .metal)] }
    }
    /// 横放的平凳，放后脚用
    static func crossBench(z: Float) -> [Prop] {
        [.box(V3(0.95, 0.07, 0.29), at: V3(0, 0.405, z), round: 0.025, .pad)] + [Float(-1), 1].flatMap { s -> [Prop] in [.beam(V3(s * 0.35, 0.03, z), V3(s * 0.35, 0.38, z), 0.025), .beam(V3(s * 0.35, 0.025, z - 0.18), V3(s * 0.35, 0.025, z + 0.18), 0.025)] }
    }
}
