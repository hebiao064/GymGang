import simd

extension MotionLibrary {
    static func legs(_ key: String) -> Motion? {
        switch key {
        // MARK: 深蹲
        case "squat":
            return LegRig.sweep(props: .barbell(plate: 0.22), LegRig.squat(0.40, lean: 38, arms: LegRig.highBar))
        case "low_bar_squat":
            return LegRig.sweep(props: .barbell(plate: 0.22), LegRig.squat(0.44, lean: 46, x: 0.20, turn: 25, load: LegRig.lowBarAt, arms: LegRig.lowBar))
        case "paused_squat":
            return LegRig.sweep(down: 1.9, end: 2.2, props: .barbell(plate: 0.19), LegRig.squat(0.38, lean: 38, arms: LegRig.highBar))
        case "front_squat":
            return LegRig.sweep(props: .barbell(plate: 0.20), LegRig.squat(0.37, lean: 17, load: LegRig.frontRackAt, arms: LegRig.frontRack))
        case "box_squat":
            // 坐到箱子上停一下，再站起来
            return LegRig.sweep(down: 1.8, end: 0.8, props: .barbell(plate: 0.22) + .box(0.50, 0.335, 0.36, z: -0.38), LegRig.squat(0.47, lean: 45, x: 0.23, turn: 25, over: 0.01, arms: LegRig.highBar))
        case "smith_squat":
            return LegRig.sweep(props: .smith(z: -0.05), LegRig.squat(0.42, lean: 26, over: -0.05, arms: LegRig.highBar))
        case "goblet_squat":
            return LegRig.sweep(props: .uprightDumbbell(top: V3(0, 0.21, 0.18), bottom: V3(0, 0.03, 0.18), size: 0.066, width: 0.07, on: .bone(.chest)), yaw: -40, LegRig.squat(0.34, lean: 18, x: 0.23, turn: 30, load: V3(0, -0.10, 0.06)) { _ in
                .to(0.046, -0.135, 0.165, elbow: V3(0.35, -1, 0), .flat(fingers: V3(0.42, 0.9, 0.1), back: V3(0.9, -0.42, 0.1)), in: .chest, open: true)
            })
        case "db_squat":
            return LegRig.sweep(props: .dumbbells(), LegRig.squat(0.43, lean: 34, x: 0.16, load: V3(0, -0.2, 0.05)) { $0.hanging(0.33) })
        case "bodyweight_squat":
            return LegRig.sweep(LegRig.squat(0.40, lean: 34, load: V3(0, -0.1, 0.03)) { .joint(88 + $0.lean, 4, elbow: 6, roll: -90, open: true) })
        case "belt_squat": return beltSquat
        case "hack_squat": return hackSquat
        case "pendulum_squat": return pendulumSquat
        case "pistol_squat":
            // 支撑腿是右腿，离镜头近
            return LegRig.sweep(down: 2.0, up: 1.4, yaw: -60) { u in
                let lean = lerp(3, 37, u), y = lerp(0.945, 0.33, u), free = acos((y - lerp(0.17, 0.27, u)) / 0.87) * 180 / .pi
                return Pose(y, lerp(0, -0.17, u), x: -0.02, lean: lean, bend: 12 * u, neck: -18 * u, arms: .joint(86 + lean + 12 * u, 4, elbow: 6, roll: -90, open: true),
                            legs: .joint(free + lean, knee: 4, ankle: 5), rightLeg: .plant(0.075, 0, turn: 6))
            }
        case "sissy_squat": return sissySquat
        case "wall_sit":
            let pose = Pose(0.52, 0, lean: -2, arms: .joint(9, 90, elbow: 6, roll: -80, open: true), legs: .plant(0.14, 0.42, turn: 6))
            return .hold(pose, props: [.box(V3(1.1, 1.5, 0.06), at: V3(0, 0.75, -0.16), .floor)], yaw: -60)

        // MARK: 弓步
        case "lunge": return LegRig.alternate(props: .dumbbells()) { LegRig.lunge($0) { $0.hanging(0.27) } }
        case "barbell_lunge": return LegRig.alternate(props: .barbell(plate: 0.17)) { LegRig.lunge($0, arms: LegRig.highBar) }
        case "walking_lunge":
            let n = 14, step = (0..<n).map { i in let u = Float(i) / Float(n); return Motion.Key(walkingStep(u), move: 1.6 / Float(n), effort: 1 - 0.8 * sin(u * .pi)) }
            return Motion(step + step.map { .init($0.pose.mirrored, move: $0.move, effort: $0.effort) }, props: .dumbbells() + .track(travel: 1.9), yaw: -65, smooth: true)
        case "bulgarian_split_squat":
            return LegRig.sweep(props: .dumbbells() + .crossBench(z: -0.71, width: 0.95), yaw: -60) { u in
                splitSquat(u, top: 0.85, low: 0.50, lean: 16, over: 0.06, rear: .ankle(0.10, 0.515, -0.60, pitch: -150, knee: V3(0, -1, 0.6))) { $0.hanging(0.27) }
            }
        case "smith_split_squat":
            return LegRig.sweep(props: .smith(z: -0.05), yaw: -60) { u in
                splitSquat(u, top: 0.83, low: 0.52, lean: 3, over: -0.05, rear: .plant(0.10, -0.60, turn: 0, heel: 55), arms: LegRig.highBar)
            }
        case "db_step_up":
            return .sweep(out: 1.35, back: 1.6, start: 0.3, end: 0.35, n: 8, props: .dumbbells() + .box(0.55, 0.40, 0.42, z: 0.38), yaw: -65, cover: 0.5, stepUp)

        // MARK: 硬拉
        case "romanian_deadlift":
            return LegRig.sweep(down: 2.0, up: 1.2, props: .barbell(plate: 0.20), yaw: -110) { LegRig.hinge($0, low: 0.41, knee: 30, shin: 2, x: 0.27) }
        case "stiff_leg_deadlift":
            return LegRig.sweep(down: 2.0, up: 1.2, props: .barbell(plate: 0.17), yaw: -110) { LegRig.hinge($0, low: 0.32, knee: 9, shin: -4, x: 0.27, barZ: 0.13) }
        case "db_romanian_deadlift":
            return LegRig.sweep(down: 2.0, up: 1.2, props: .dumbbells(), yaw: -110) { LegRig.hinge($0, low: 0.42, knee: 30, shin: 2, x: 0.16, gap: 0.04) }

        // MARK: 蹬腿、腿屈伸
        case "leg_press":
            let base = LegRig.reclined
            return LegRig.sweep(props: LegRig.legPressRig(base), yaw: -70) { base.pressed(lerp(0.853, 0.56, $0)) }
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
        return LegRig.sweep(down: 1.9, up: 1.3, props: [.beam(V3(post.x, 0, post.z), V3(post.x, 1.45, post.z), 0.025, .metal)] + .box(0.34, 0.03, 0.34, x: post.x, z: post.z), yaw: -70) { u in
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
            + sides { s in [.beam(V3(s * 0.28, 0.02, -0.40), V3(s * 0.28, 0.28, -0.40), 0.02), .beam(V3(s * 0.28, 0.02, -0.52), V3(s * 0.28, 0.02, -0.18), 0.025)] }
        return LegRig.sweep(down: 2.8, up: 1.4, start: 0.4, end: 0.25, n: 7, props: props, yaw: -100, cover: 0.5) { u in
            let lean = lerp(2, 72, u), hip = knee + Quat.x(lean).act(V3(0, Body.thigh, 0))
            let p = Pose(hip.y, hip.z, lean: lean, neck: -14 * u, legs: Leg(reach: .ankle(ankle, pitch: -90, turn: 0, knee: V3(0, -1, 1)), toe: 60))
            // 前半程双手放在胸前，快到底时伸出去撑地
            let ready = Skeleton(p)[.chest].point(V3(0.17, 0.16, 0.24)), floor = V3(0.25, Body.palm, 0.98), t = ramp(u, 0.45, 1), at = lerp(ready, floor, t)
            return p.with(arms: Arm(reach: .to(at, elbow: V3(0.8, -0.3, -0.6), .world), grip: .flat(fingers: lerp(V3(-0.2, 1, 0.1), .forward, t), back: lerp(.back, .up, t)), open: true))
        }
    }

    // MARK: - 弓步

    /// 前后脚站定的分腿蹲，身体竖直上下。前腿是右腿，离镜头近
    private static func splitSquat(_ u: Float, top: Float, low: Float, lean: Float, over: Float, rear: Leg, arms: (Pose) -> Arm) -> Pose {
        var p = Pose(lerp(top, low, u), 0, lean: lerp(lean * 0.6, lean, u), neck: -lean * 0.4, legs: rear, rightLeg: .plant(0.11, 0.36, turn: 4))
        p.hip.z = over - Skeleton(p)[.chest].point(LegRig.highBarAt + Body.shoulder).z
        return p.with(arms: arms(p))
    }

    /// 右腿先踩在箱子上，发力站上去，左脚抬过箱沿再轻轻放下
    private static func stepUp(_ u: Float) -> Pose {
        let at: [Float] = [0, 0.18, 0.5, 0.78, 0.92, 1]
        let left = Leg.plant(0.11, track(u, [-0.10, -0.10, -0.08, 0.20, 0.30, 0.30], at: at), y: track(u, [0, 0.012, 0.43, 0.47, 0.425, 0.40], at: at), turn: 6, heel: track(u, [0, 32, 40, 14, 0, 0], at: at))
        // 重心先移到箱子上的脚，再往上
        let p = Pose(lerp(0.915, 1.342, ramp(u, 0, 1) * 0.4 + u * 0.6), lerp(-0.01, 0.29, ramp(u, 0, 0.75)), lean: track(u, [16, 24, 14, 3], at: [0, 0.25, 0.7, 1]), neck: -6, legs: left, rightLeg: .plant(0.11, 0.32, y: 0.40, turn: 6))
        return p.with(arms: p.hanging(0.29))
    }

    /// 行走箭步蹲：人留在画面中间，踩住的脚跟着地面匀速往后退，后脚离地迈到前面
    private static func walkingStep(_ u: Float) -> Pose {
        let w = ramp(u, 0.1, 0.86), up = 0.5 - 0.5 * cos(2 * .pi * track(u, [0, 0.5, 1], at: [0, 0.42, 1]))
        let p = Pose(0.535 + 0.36 * up, 0.02 * sin(u * 2 * .pi), lean: 6, neck: -3,
                     legs: .plant(0.10, 0.39 - 0.95 * u, turn: 4, heel: 55 * ramp(u, 0.45, 1)), rightLeg: .plant(0.10, -0.56 - 0.95 * u + 1.9 * w, y: 0.15 * sin(ramp(u, 0, 0.94) * .pi), turn: 4, heel: 55 * (1 - ramp(u, 0.2, 0.8))))
        return p.with(arms: p.hanging(0.27))
    }
}

// MARK: - 器械

extension MotionLibrary {
    /// 人站在两块踏板上，杠杆从中间穿过：转轴在身前，吊绳把杠杆挂在腰带下面，配重片装在杠杆上
    private static var beltSquat: Motion {
        let step: Float = 0.30, belt = Prop.Anchor.bone(.pelvis), pivot = V3(0, 0.50, 0.80), r: Float = 0.80
        // 吊环在腰带正下方，绳长不变时正好落在杠杆的圆弧上
        let lever = Prop.Anchor.swing(pivot, to: .on(belt, V3(0, -0.45, 0.10))), ring = Prop.End.on(lever, V3(0, r, 0))
        var props = sides { s in [.box(V3(0.30, step, 0.55), at: V3(s * 0.25, step / 2, 0.05), .frame), .beam(V3(s * 0.24, 0, 0.66), V3(s * 0.24, 1.30, 0.48), 0.022, .metal), 
                                  .beam(V3(s * 0.12, 0.03, pivot.z), V3(s * 0.12, pivot.y, pivot.z), 0.024), .link(.on(belt, V3(s * 0.13, -0.03, 0.10)), ring, 0.009, .rope),
                                  .plate(0.15, 0.045, at: V3(s * 0.05, r * 0.56, 0), on: lever), .plate(0.105, 0.03, at: V3(s * 0.088, r * 0.56, 0), .frame, on: lever)] }
        props += .arm(pivot, to: .on(belt, V3(0, -0.45, 0.10)), length: r + 0.03, radius: 0.026) + [.beam(V3(-0.24, 0.03, pivot.z), V3(0.24, 0.03, pivot.z), 0.028), .tube(0.02, 0.24, at: pivot, .metal), .tube(0.017, 0.62, at: V3(0, 1.30, 0.46), .metal), .box(V3(0.35, 0.07, 0.25), at: V3(0, 0.03, -0.005), round: 0.03, .rope, on: belt)]
        return LegRig.sweep(props: props) { u in
            // 骨盆角度固定，配重才会一直垂在下面。手扶住立柱上的把手
            Pose(step + lerp(0.94, 0.38, u), lerp(0.02, -0.16, u), lean: 10, bend: lerp(-8, 6, u), arms: .to(0.17, 1.30, 0.46, elbow: V3(1, -0.7, -0.2), .thumb(.inward)), legs: .plant(0.20, 0, y: step, turn: 14))
        }
    }

    /// 肩垫、靠板和配重片是一个整体，跟着躯干走
    private static func sled(plates: Float) -> [Prop] {
        let back = Prop.Anchor.bone(.pelvis)
        return [.box(V3(0.36, 0.72, 0.06), at: V3(0, 0.35, -0.145), round: 0.025, .pad, on: back), .box(V3(0.60, 0.10, 0.04), at: V3(0, 0.30, -0.19), .frame, on: back)] + sides { s in
            [.box(V3(0.12, 0.07, 0.24), at: V3(s * 0.135, 0.60, -0.02), round: 0.025, .pad, on: back), .tube(0.02, 0.18, at: V3(s * 0.38, 0.30, -0.19), .metal, on: back), .plate(plates, 0.05, at: V3(s * 0.375, 0.30, -0.19), on: back), .plate(plates * 0.72, 0.035, at: V3(s * 0.42, 0.30, -0.19), .frame, on: back),
             .tube(0.015, 0.14, at: V3(s * 0.25, 0.60, 0.13), turn: .y(90), .metal, on: back), .link(.on(back, V3(s * 0.17, 0.60, 0.075)), .on(back, V3(s * 0.25, 0.60, 0.075)), 0.012, .metal)]
        }
    }
    private static func sledArms(_ lean: Float) -> Arm { .to(0.25, 0.115, 0.13, elbow: V3(0.7, -1, 0.3), .thumb(Quat.x(lean).act(.back)), in: .chest) }

    /// 斜面踏板：foot 为脚踝位置，pitch 为踏板倾角
    private static func footplate(_ ankle: V3, pitch: Float) -> [Prop] {
        let q = Quat.x(-pitch), c = V3(0, ankle.y, ankle.z) + q.act(V3(0, -0.11, 0.06))
        return [.box(V3(0.62, 0.05, 0.44), at: c, turn: q, .frame)] + sides { [.beam(V3($0 * 0.26, 0.02, c.z + 0.08), c + V3($0 * 0.26, 0, 0.08), 0.025)] }
    }

    private static var hackSquat: Motion {
        let tilt: Float = 38, q = Quat.x(-tilt), ankle = V3(0.15, 0.32, 0.36)
        // s 沿导轨方向
        func hip(_ s: Float) -> V3 { V3(0, ankle.y, ankle.z) + q.act(V3(0, s, -0.16)) }
        let low = hip(0.37) + q.act(V3(0, -0.22, -0.20)), high = hip(0.82) + q.act(V3(0, 0.75, -0.20))
        let rails = sides { s in
            let o = V3(s * 0.27, 0, 0)
            return [.beam(low + o, high + o, 0.022, .metal), .beam(V3(o.x, 0, high.z), high + o, 0.03), .beam(V3(o.x, 0.03, high.z), V3(o.x, 0.03, ankle.z + 0.2), 0.03),
                    .box(V3(0.07, 0.20, 0.07), at: V3(s * 0.27, 0.12, -0.20), round: 0.012, .frame, on: .bone(.pelvis)), .box(V3(0.07, 0.20, 0.07), at: V3(s * 0.27, 0.52, -0.20), round: 0.012, .frame, on: .bone(.pelvis))]
        }
        return LegRig.sweep(props: rails + sled(plates: 0.17) + footplate(ankle, pitch: 24), yaw: -65) { u in
            let h = hip(lerp(0.838, 0.37, u))
            return Pose(h.y, h.z, lean: -tilt, neck: 10, arms: sledArms(-tilt), legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: 24, turn: 6, knee: V3(0.12, 0.3, 1)))
        }
    }

    private static var pendulumSquat: Motion {
        // 靠垫装在长摆臂上，绕身后的转轴走弧线
        let pivot = V3(0, 1.25, -1.05), ankle = V3(0.15, 0.33, 0.33), radius: Float = 1.2
        let props = sides { s in
            let x = s * 0.30
            return [.link(.world(x, pivot.y, pivot.z), .on(.bone(.pelvis), V3(x, 0.50, -0.19)), 0.026, .frame), .link(.world(x, pivot.y, pivot.z), .on(.bone(.pelvis), V3(x, 0.08, -0.19)), 0.026, .frame),
                    .beam(V3(x, 0, pivot.z + 0.25), V3(x, pivot.y, pivot.z), 0.03), .beam(V3(x, 0, pivot.z - 0.35), V3(x, pivot.y, pivot.z), 0.03), .beam(V3(x, 0.03, pivot.z - 0.35), V3(x, 0.03, ankle.z + 0.2), 0.03)]
        } + [.tube(0.04, 0.7, at: pivot, .metal)]
        return LegRig.sweep(props: props + sled(plates: 0.17) + footplate(ankle, pitch: 20), yaw: -65) { u in
            let a = lerp(3.6, 36, u), h = pivot + Quat.x(a).act(V3(0, 0, radius))
            return Pose(h.y, h.z, lean: a - 41, neck: 8, arms: sledArms(a - 41), legs: .ankle(ankle.x, ankle.y, ankle.z, pitch: 20, turn: 6, knee: V3(0.12, 0.3, 1)))
        }
    }

    /// 踏板下面有滑座，沿固定导轨往前走；绳子牵着座椅后面的配重
    private static var seatedLegPress: Motion {
        let base = LegRig.Press(hip: V3(0, 0.56, -0.25), lean: -20, angle: 4, high: 0.02), s0: Float = 0.60, start = base.pressed(s0), tilt = Quat.x(-base.angle), c = base.footCenter(s0)
        func rail(_ s: Float) -> V3 { base.footCenter(s) - base.up * 0.50 }
        let carriage = LegRig.attach([.box(V3(0.50, 0.44, 0.04), at: c, turn: tilt, .frame), .box(V3(0.10, 0.48, 0.06), at: c - base.up * 0.24 + base.out * 0.045, turn: tilt, .frame), .box(V3(0.13, 0.075, 0.26), at: rail(s0) + base.out * 0.02, turn: tilt, .frame)], to: .foot, in: start)
        let props = carriage + .seat(height: 0.43, z: -0.18, depth: 0.40, backrest: 0.72, lean: 20) + LegRig.sideHandles(y: base.handle.y, z: base.handle.z, x: 0.27, along: base.grip)
            + [.beam(rail(0.36), rail(1.02), 0.028, .metal), .beam(V3(0, 0.03, -0.62), V3(0, 0.03, rail(1.0).z), 0.03), .beam(V3(-0.26, 0.03, rail(1.0).z), V3(0.26, 0.03, rail(1.0).z), 0.03), .beam(V3(0, 0.03, rail(1.0).z), rail(1.0), 0.03), .beam(V3(0, 0.03, rail(0.38).z), rail(0.38), 0.03)]
            + .stack(at: V3(0, 0, -0.78), height: 1.45, from: .world(0, 0.5, -0.7), to: .on(.bone(.foot), .zero))
        return .sweep(props: props, yaw: -65) { base.pressed(lerp(s0, 0.857, $0)) }
    }

    /// 坐姿腿屈伸、腿弯举、内收共用的坐姿，thigh 为大腿离竖直方向的角度
    private static func seated(_ y: Float = 0.68, lean: Float = -12, thigh: Float, out: Float = 0, knee: Float, ankle: Float = 0, x: Float = 0.25) -> Pose {
        Pose(y, 0, lean: lean, neck: 6, arms: .to(x, y - 0.10, 0.02, elbow: V3(0.4, 0, -1), .thumb(.forward)), legs: .joint(thigh + lean, out: out, knee: knee, ankle: ankle))
    }
    private static func chair(_ y: Float = 0.68, lean: Float = 12) -> [Prop] { .seat(height: y - 0.12, z: 0.10, depth: 0.46, backrest: 0.66, lean: lean) + LegRig.sideHandles(y: y - 0.10, z: 0.02) }
    /// 绕膝关节转的摇臂，末端是压在小腿上的滚筒。front：滚筒在小腿前面还是后面
    private static func shinArm(_ knee: V3, front z: Float, seat: V3) -> [Prop] {
        let end = V3(0.135, -0.36, z), a = Prop.Anchor.swing(knee, to: .on(.bone(.shin), end)), r = simd_length(SIMD2(end.y, end.z))
        return .roller(on: .shin, at: V3(-0.095, -0.36, z)) + [.tube(0.02, r, at: V3(0, r / 2, 0), turn: .z(90), .frame, on: a), .lathe([Prop].head(0.05, 0.05), at: knee, .metal), .beam(knee, seat, 0.02)]
    }

    private static var legExtension: Motion {
        func pose(_ knee: Float, _ ankle: Float) -> Pose { seated(thigh: 87, knee: knee, ankle: ankle) }
        let knee = Skeleton(pose(90, 0))[.knee].p
        return .rep(pose(92, -5), pose(4, 5), down: 2.2, top: 1.0, props: chair() + shinArm(V3(0.23, knee.y, knee.z), front: 0.088, seat: V3(0.15, 0.50, 0.20)), yaw: -60)
    }

    private static var seatedLegCurl: Motion {
        func pose(_ knee: Float, _ ankle: Float) -> Pose { seated(thigh: 92, knee: knee, ankle: ankle) }
        let p = Skeleton(pose(90, 0))[.knee].p, knee = V3(0.23, p.y, p.z)
        return .rep(pose(5, 5), pose(108, 0), down: 2.0, top: 1.0, props: chair() + shinArm(knee, front: -0.085, seat: V3(0.15, 0.50, 0.20)) + [.tube(0.05, 0.40, at: V3(0, 0.80, 0.30), .pad), .beam(knee, V3(0.20, 0.80, 0.30), 0.018)], yaw: -75, pitch: 4)
    }

    private static var legCurl: Motion {
        let y: Float = 0.74, knee = V3(0.23, y, -0.44)
        func pose(_ bend: Float) -> Pose { Pose(y, 0, lean: 90, neck: -28, arms: .to(0.23, 0.50, 0.62, elbow: V3(1, 0.3, 0.2), .thumb(.inward)), legs: .joint(0, knee: bend, ankle: 5)) }
        let props: [Prop] = [.box(V3(0.40, 0.08, 0.98), at: V3(0, y - 0.155, 0.10), round: 0.03, .pad), .beam(V3(0, 0.03, -0.20), V3(0, y - 0.19, -0.20), 0.035), .beam(V3(0, 0.03, 0.45), V3(0, y - 0.19, 0.45), 0.035),
                             .beam(V3(0, 0.03, -0.45), V3(0, 0.03, 0.65), 0.035), .beam(V3(-0.28, 0.03, 0.55), V3(0.28, 0.03, 0.55), 0.03), .beam(V3(-0.28, 0.03, -0.40), V3(0.28, 0.03, -0.40), 0.03),
                             .tube(0.015, 0.64, at: V3(0, 0.50, 0.62), .metal), .beam(V3(0, 0.50, 0.62), V3(0, 0.50, 0.45), 0.02)]
        return .rep(pose(5), pose(112), down: 2.0, top: 1.0, props: props + shinArm(knee, front: -0.085, seat: V3(0.17, y - 0.17, -0.25)), yaw: -120, pitch: 22)
    }

    private static var hipAdduction: Motion {
        func pose(_ out: Float) -> Pose { seated(0.60, thigh: 86, out: out, knee: 78) }
        let s = Skeleton(pose(20))
        // 摇臂在座位下面，转轴正对髋关节，再立起来托住大腿内侧的垫子
        let pads = Side.allCases.flatMap { side -> [Prop] in
            let x = side.sign, thigh = Prop.Anchor.bone(.thigh.on(side)), up = s[.pelvis].q.act(Quat.x(-86 + 12).act(.forward)).unit(), pivot = s[.thigh.on(side)].p - up * 0.17
            let a = Prop.Anchor.swing(pivot, to: .on(thigh, V3(-x * 0.10, -0.34, 0)), axis: up)
            return [.box(V3(0.05, 0.22, 0.15), at: V3(-x * 0.085, -0.34, 0), round: 0.02, .pad, on: thigh), .tube(0.02, 0.355, at: V3(0, 0.355 / 2, 0), turn: .z(90), .frame, on: a), .tube(0.018, 0.17, at: V3(0.085, 0.355, 0), .frame, on: a),
                    .box(V3(0.11, 0.025, 0.24), at: V3(0, -0.10, 0.05), .frame, on: .bone(.foot.on(side)))]
        }
        return .rep(pose(44), pose(4), down: 1.8, top: 1.0, props: chair(0.60) + pads, yaw: -28, pitch: 22, cover: 0)
    }
}

// MARK: - 共用

/// 腿部动作共用的姿势算法和器械，CalfMotions、FullBodyMotions 也用
enum LegRig {
    /// f(0) 站着，f(1) 最低处：慢慢下去，快一点起来。封面默认用最低处
    static func sweep(down: Float = 1.7, up: Float = 1.05, start: Float = 0.3, end: Float = 0.2, n: Int = 5, props: [Prop] = [], yaw: Float = -50, pitch: Float = 10, cover: Float = 1, _ f: (Float) -> Pose) -> Motion {
        .sweep(out: down, back: up, start: start, end: end, lifts: false, n: n, props: props, yaw: yaw, pitch: pitch, cover: cover, f)
    }
    /// 左右各走一个来回
    static func alternate(props: [Prop], yaw: Float = -60, _ f: (Float) -> Pose) -> Motion {
        let n = 9, keys = Motion.path(1.45, hold: 0.2, n: n, effort: (0.2, 1), f) + Motion.path(1.15, hold: 0.15, n: n, effort: (1, 0.2)) { f(1 - $0) }
        return Motion(keys + keys.map { .init($0.pose.mirrored, move: $0.move, hold: $0.hold, effort: $0.effort) }, props: props, yaw: yaw, smooth: true, cover: n)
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
    static let highBarAt = V3(0, 0.06, -0.105), lowBarAt = V3(0, 0.0, -0.125), frontRackAt = V3(0, 0.062, 0.094)
    static func highBar(_ p: Pose) -> Arm { .to(0.34, highBarAt.y, highBarAt.z, elbow: V3(0.3, -1, -0.5), .thumb(.inward), in: .chest) }
    static func lowBar(_ p: Pose) -> Arm { .to(0.40, lowBarAt.y, lowBarAt.z, elbow: V3(0.6, -1, -0.6), .thumb(.inward), in: .chest) }
    /// 前架位：杠搁在三角肌前束上，手腕后翻，手肘抬到身前
    static func frontRack(_ p: Pose) -> Arm {
        var a = Arm.to(0.30, frontRackAt.y, frontRackAt.z, elbow: V3(0.62, 0.28, 1), .thumb(.inward), in: .chest)
        a.wrist = -70
        return a.scapula(shrug: 0.012, reach: 0.02)
    }

    // MARK: 姿势

    /// 深蹲：低点髋高 depth。髋的前后位置由「重量 load 始终在 over 上方」反推，杠铃走竖直线
    static func squat(_ depth: Float, lean: Float, x: Float = 0.17, turn: Float = 20, load: V3 = highBarAt, over: Float = 0.045, arms: @escaping (Pose) -> Arm) -> (Float) -> Pose {
        // 站直时膝盖留一点弯
        func pose(_ y: Float, _ u: Float) -> Pose {
            var p = Pose(y, 0, lean: lerp(3, lean, u), bend: -3 * u, neck: -lean * 0.42 * u, legs: .plant(x, 0, turn: turn))
            p.hip.z = over - Skeleton(p)[.chest].point(load + V3(0, Body.shoulder.y, 0)).z
            return p.with(arms: arms(p))
        }
        let top = Pose.fit(9, 0.80...0.96, { $0.kneeAngle(.left) }) { pose($0, 0) }.hip.y
        return { u in pose(lerp(top, depth, u), u) }
    }

    /// 罗马尼亚硬拉一类：杠贴着腿走竖直线，躯干前倾多少由手臂长度反推
    static func hinge(_ u: Float, low: Float, knee: Float, shin: Float, x: Float, barZ: Float = 0.09, gap: Float = 0) -> Pose {
        let bend = lerp(6, knee, u), tilt = lerp(3, shin, u)
        let hip = V3(0, Body.ankle, 0) + Quat.x(tilt).act(V3(0, Body.shin, 0)) + Quat.x(tilt - bend).act(V3(0, Body.thigh, 0))
        // 过膝盖时让开几毫米
        let hand = V3(x, lerp(0.795, low, u), lerp(0.108, barZ, u) + 0.008 * sin(u * .pi) + gap)
        let p = Pose(hip.y, hip.z, bend: -4 * u, arms: .to(hand.x, hand.y, hand.z, elbow: V3(0.3, 0, -1), .thumb(gap > 0 ? V3(-1, 0, 0.35) : .inward)), legs: .plant(0.11, 0, turn: 6))
        return Pose.fit(6, -10...110) { lean in p.with { $0.lean = lean; $0.neck = -max(0, lean) * 0.3 } }.with { $0.arms = both($0.arms[0].straight(6)) }
    }

    /// 向前跨一步再下蹲：左脚前半程迈出、踩实，右脚原地踮起
    static func lunge(_ u: Float, arms: (Pose) -> Arm) -> Pose {
        let p = Pose(0.945 - 0.41 * track(u, [0, 0.10, 0.41, 1], at: [0, 0.22, 0.44, 1]), 0.55 * track(u, [0, 0.36, 0.83, 1], at: [0, 0.22, 0.44, 1]), lean: lerp(3, 7, u), neck: -2,
                     legs: .plant(0.11, 0.94 * ramp(u, 0.07, 0.43), y: 0.10 * sin(ramp(u, 0, 0.52) * .pi), turn: 6), rightLeg: .plant(0.11, 0, turn: 4, heel: 55 * ramp(u, 0.1, 0.85)))
        return p.with(arms: arms(p))
    }

    // MARK: 蹬腿机

    /// 靠坐着蹬踏板。angle：蹬的方向离地平线的角度；high：脚比髋高多少（沿踏板方向）
    struct Press {
        var hip: V3, lean: Float, angle: Float, high: Float, x: Float = 0.14
        /// 座椅两侧的扶手
        var handle: V3 { hip + V3(0, -0.08, 0.03) }
        /// 扶手的方向，和前臂垂直
        var grip: V3 { Quat.x(lean * 0.7).act(.forward) }
        var out: V3 { V3(0, sin(angle.rad), cos(angle.rad)) }
        var up: V3 { V3(0, cos(angle.rad), -sin(angle.rad)) }
        /// 脚踝离髋 s；heel 为踮脚角度：前脚掌贴着踏板不动，脚跟远离踏板
        func pressed(_ s: Float, heel: Float = 0) -> Pose {
            let flat = Quat.x(-90 - angle), a = hip + out * s + up * high + flat.act(Body.ball) - (Quat.x(-90 - angle + heel)).act(Body.ball)
            return Pose(hip.y, hip.z, lean: lean, neck: 12, arms: .to(0.27, handle.y, handle.z, elbow: V3(0.5, 0.3, -1), .thumb(grip)),
                        legs: Leg(reach: .ankle(V3(x, a.y, a.z), pitch: 90 + angle - heel, turn: 0, knee: up + V3(0.1, 0, 0)), toe: heel))
        }
        /// 踏板中心（板厚 0.04）
        func footCenter(_ s: Float) -> V3 { hip + out * (s + Body.ankle + 0.022) + up * (high + 0.06) }
    }

    static let reclined = Press(hip: V3(0, 0.42, -0.35), lean: -52, angle: 45, high: 0.10)
    /// 45 度倒蹬机：踏板两边的滑座套在导轨上，跟着前脚掌沿轨道走。raise：踏板往上挪多少，提踵时只让前脚掌踩在下沿
    static func legPressRig(_ base: Press, raise: Float = 0) -> [Prop] {
        let s: Float = 0.83, start = base.pressed(s), c = base.footCenter(s) + base.up * raise, q = Quat.x(-base.angle), back = Prop.Anchor.bone(.pelvis), x: Float = 0.345
        func rail(_ s: Float) -> V3 { base.footCenter(s) + base.up * -0.20 + base.out * 0.06 }
        var props = attach([.box(V3(0.60, 0.46, 0.04), at: c, turn: q, .frame), .tube(0.02, 1.0, at: c + base.out * 0.10, .metal)] + sides { side in
            [.plate(0.17, 0.05, at: c + base.out * 0.10 + V3(side * 0.40, 0, 0)), .plate(0.17, 0.05, at: c + base.out * 0.10 + V3(side * 0.455, 0, 0)), .box(V3(0.08, 0.08, 0.24), at: rail(s) + V3(side * x, 0, 0), turn: q, round: 0.014, .frame), .box(V3(0.05, 0.30 + raise, 0.05), at: c - base.up * (0.06 + raise / 2) + base.out * 0.05 + V3(side * 0.31, 0, 0), turn: q, .frame)]
        }, to: .toes, in: start)
        props += [.box(V3(0.36, 0.74, 0.07), at: V3(0, 0.40, -0.145), round: 0.03, .pad, on: back), .box(V3(0.36, 0.07, 0.30), at: V3(0, -0.15, 0.02), round: 0.03, .pad, on: back)]
        let high = rail(0.98), low = high - base.out * ((high.y - 0.03) / base.out.y)
        props += sides { side in
            let o = V3(side * x, 0, 0)
            return [.beam(low + o, high + o, 0.022, .metal), .beam(V3(o.x, 0.03, high.z), high + o, 0.03), .beam(V3(o.x, 0.03, -0.85), V3(o.x, 0.03, high.z), 0.03)]
        }
        return props + sideHandles(y: base.handle.y, z: base.handle.z, x: 0.27, along: base.grip) + [.beam(V3(0, 0.03, -0.85), V3(0, 0.62, -0.85), 0.03), .beam(V3(-x, 0.03, -0.85), V3(x, 0.03, -0.85), 0.03)]
    }

    // MARK: 零件

    /// 座椅两侧的扶手
    static func sideHandles(y: Float, z: Float, x: Float = 0.25, along: V3 = .forward) -> [Prop] {
        sides { s in
            let c = V3(s * x, y, z), end = c - along * 0.07
            return [.tube(0.015, 0.16, at: c, turn: Prop.along(along), .metal), .beam(end, V3(s * 0.12, end.y - 0.06, end.z), 0.013, .metal)]
        }
    }
}
