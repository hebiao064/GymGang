import simd

// 用到 LegsMotions 里的 LegRig，单独预览时写 ONLY="Legs Calf"
extension MotionLibrary {
    static func calves(_ key: String) -> Motion? {
        switch key {
        case "calf_raise":
            // 肩垫装在前方立柱伸出的摆臂上，跟着肩膀升降
            let arms: [Prop] = [Float(-1), 1].flatMap { s -> [Prop] in
                [.box(V3(0.12, 0.07, 0.24), at: V3(s * 0.135, 0.365, -0.01), round: 0.025, .pad, on: .bone(.chest)), .link(.world(s * 0.135, 1.62, 0.72), .on(.bone(.chest), V3(s * 0.135, 0.40, 0.04)), 0.024, .frame),
                 .tube(0.015, 0.14, at: V3(s * 0.23, 0.36, 0.15), turn: .y(90), .metal, on: .bone(.chest)), .link(.on(.bone(.chest), V3(s * 0.14, 0.38, 0.11)), .on(.bone(.chest), V3(s * 0.23, 0.36, 0.15)), 0.012, .metal)]
            }
            return raises(props: step + arms + .box(0.42, 1.75, 0.16, z: 0.80)) { p in
                p.arms = LegRig.both(.to(0.23, 0.115, 0.15, elbow: V3(0.6, -1, 0.2), .thumb(.forward), in: .chest))
            }
        case "smith_calf_raise":
            return raises(props: step + .smith(z: 0.055)) { p in
                p.hip.z += 0.055 - Skeleton(p)[.chest].point(LegRig.highBarAt + V3(0, Body.shoulder.y, 0)).z
                p.arms = LegRig.both(LegRig.highBar(p))
            }
        case "db_calf_raise":
            // 右腿单脚站，右手拿哑铃，左手扶墙
            return raises(props: step + wall + .dumbbell(.right)) { p in
                p.legs[0] = .joint(8, knee: 62, ankle: -15)
                p.arms = [wallHand, LegRig.hanging(p, x: 0.28)]
            }
        case "bodyweight_calf_raise":
            return raises(props: step + wall) { p in p.arms = LegRig.both(wallHand) }
        case "seated_calf_raise": return seatedRaise
        case "leg_press_calf_raise":
            let base = LegRig.reclined
            return raises(props: LegRig.legPressRig(base, raise: 0.24), yaw: -68, pitch: 4) { u in base.pressed(0.835, heel: lerp(-24, 42, u)) }
        default: return nil
        }
    }

    private static let height: Float = 0.16
    /// 只垫住前脚掌的台阶，脚跟悬空
    private static let step: [Prop] = .box(0.50, height, 0.28, z: 0.235)
    private static let wall: [Prop] = [.box(V3(0.95, 1.95, 0.05), at: V3(0, 0.975, 0.62), .floor)]
    private static let wallHand = Arm(reach: .to(V3(0.21, 1.42, 0.565), elbow: V3(0.5, -1, 0), .world), grip: .flat(fingers: .up, back: .back), open: true)

    /// 提踵的节奏：顶端停 1 秒，慢慢放下
    private static func raises(props: [Prop], yaw: Float = -142, pitch: Float = 6, _ f: @escaping (Float) -> Pose) -> Motion {
        LegRig.sweep(down: 1.0, up: 1.7, start: 0.5, end: 1.0, props: props, yaw: yaw, pitch: pitch, f)
    }
    /// 站着提踵：前脚掌踩在台阶边上不动，膝盖角度不变，整个人跟着脚跟升降
    private static func raises(props: [Prop], _ change: @escaping (inout Pose) -> Void) -> Motion {
        raises(props: props) { u in
            let heel = lerp(-24, 50, u), ankle = V3(0, height + Body.ankle, 0) + Body.ball - Quat.x(heel).act(Body.ball), z: Float = 0.11
            return Pose(ankle.y + (0.862 * 0.862 - (z - ankle.z) * (z - ankle.z)).squareRoot(), z, lean: 3, legs: .plant(0.10, 0, y: height, turn: 0, heel: heel)).with(change)
        }
        .closeUp([.knee, .kneeR, .foot, .footR], margin: 0.24, thumb: false)
    }

    private static var seatedRaise: Motion {
        let top: Float = 0.12, thigh = Prop.Anchor.bone(.thigh), mid: Float = -Body.hipHalf - 0.02, load = V3(mid, -0.62, 0.17)
        let props: [Prop] = [.tube(0.05, 0.44, at: V3(mid, -0.34, 0.108), .pad, on: thigh), .link(.world(0, 0.62, 1.0), .on(thigh, load), 0.026, .frame), .link(.on(thigh, load), .on(thigh, V3(mid, -0.34, 0.16)), 0.026, .frame), .beam(V3(0, 0, 1.0), V3(0, 0.62, 1.0), 0.03),
                             .beam(V3(0, 0.03, 0), V3(0, 0.03, 1.0), 0.03), .beam(V3(-0.25, 0.03, 1.0), V3(0.25, 0.03, 1.0), 0.03), .tube(0.016, 0.36, at: V3(mid, -0.34, 0.24), .metal, on: thigh),
                             .beam(V3(0, 0.03, 0.55), V3(0, top, 0.55), 0.03)]
            + [Float(-1), 1].map { .tube(0.13, 0.05, at: load + V3($0 * 0.06, 0, 0), .plate, on: thigh) }
        return raises(props: props + .seat(height: 0.46, z: 0.02, depth: 0.34) + .box(0.50, 0.05, 0.24, y: top - 0.05, z: 0.595), yaw: -118) { u in
            var p = Pose(0.58, 0, lean: 2, legs: .plant(0.115, 0.36, y: top, turn: 0, heel: lerp(-22, 46, u)))
            p.arms = LegRig.both(Arm(reach: .to(Skeleton(p)[.thigh].point(V3(0.05, -0.34, 0.24)), elbow: V3(0.8, -0.6, -0.6), .world), grip: .thumb(.inward)))
            return p
        }
    }
}
