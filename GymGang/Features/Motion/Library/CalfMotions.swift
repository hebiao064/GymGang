import simd

// 用到 LegsMotions 里的 LegRig，单独预览时写 ONLY="Legs Calf"
extension MotionLibrary {
    static func calves(_ key: String) -> Motion? {
        switch key {
        case "calf_raise": return standingMachine
        case "smith_calf_raise":
            return raises(props: step + .smith(z: 0.055)) { p in
                p.hip.z += 0.055 - Skeleton(p)[.chest].point(LegRig.highBarAt + V3(0, Body.shoulder.y, 0)).z
                p.arms = both(LegRig.highBar(p))
            }
        case "db_calf_raise":
            // 右腿单脚站，右手拿哑铃，左手扶墙
            return raises(props: step + wall + .dumbbell(.right)) { p in
                p.hip.x = -0.05
                p.legs = [.joint(8, knee: 62, ankle: -15), p.legs[1].moved(x: -0.03)]
                p.arms = [wallHand, p.hanging(0.28)]
            }
        case "bodyweight_calf_raise":
            return raises(props: step + wall) { p in p.arms = both(wallHand) }
        case "seated_calf_raise": return seatedRaise
        case "leg_press_calf_raise":
            // 前掌踩在踏板下沿，膝盖角度不变，只有脚踝在动，把踏板推远
            let base = LegRig.reclined
            return raises(props: LegRig.legPressRig(base, raise: 0.24), yaw: -68, pitch: 4) { u in Pose.fit(12, 0.70...0.95, { $0.kneeAngle(.left) }) { base.pressed($0, heel: lerp(-24, 42, u)) } }
        default: return nil
        }
    }

    private static let height: Float = 0.16
    /// 只垫住前脚掌的台阶，脚跟悬空
    private static let step: [Prop] = .box(0.50, height, 0.28, z: 0.235)
    private static let wall: [Prop] = [.box(V3(0.95, 1.95, 0.05), at: V3(0, 0.975, 0.62), .floor)]
    private static let wallHand = Arm(reach: .to(V3(0.21, 1.47, 0.595 - Body.palm), elbow: V3(0.5, -1, 0), .world), grip: .flat(fingers: .up, back: .back), open: true)

    /// 提踵的节奏：蹬起来，顶端停 1 秒，慢慢放到最低，拉伸一下
    private static func raises(props: [Prop], yaw: Float = -142, pitch: Float = 6, _ f: @escaping (Float) -> Pose) -> Motion {
        .sweep(out: 0.95, back: 1.7, start: 0.45, end: 1.0, props: props, yaw: yaw, pitch: pitch, f)
    }
    /// 站着提踵：前脚掌踩在台阶边上不动，膝盖几乎伸直，整个人跟着脚跟升降
    private static func standing(_ u: Float) -> Pose {
        let heel = lerp(-24, 50, u), ankle = V3(0, height + Body.ankle, 0) + Body.ball - Quat.x(heel).act(Body.ball), z: Float = 0.11
        return Pose(ankle.y + (0.862 * 0.862 - (z - ankle.z) * (z - ankle.z)).squareRoot(), z, lean: 3, legs: .plant(0.10, 0, y: height, turn: 0, heel: heel))
    }
    private static func raises(props: [Prop], _ change: @escaping (inout Pose) -> Void) -> Motion {
        raises(props: props) { standing($0).with(change) }.closeUp(calfBones, margin: 0.24, thumb: false)
    }
    private static let calfBones: [Bone] = [.knee, .kneeR, .foot, .footR]

    /// 肩垫装在前方立柱伸出的两条定长摆臂上，跟着肩膀升降
    private static var standingMachine: Motion {
        let at = V3(0, 0.385, 0.03), mid = Skeleton(standing(0.5))[.chest].point(at), pivot = V3(0, mid.y, 0.72), r = pivot.z - mid.z
        let arms = sides { s in
            let a = Prop.Anchor.swing(pivot + V3(s * 0.135, 0, 0), to: .on(.bone(.chest), at + V3(s * 0.135, 0, 0)))
            return .arm(pivot + V3(s * 0.135, 0, 0), to: .on(.bone(.chest), at + V3(s * 0.135, 0, 0)), length: r + 0.05)
                + [.box(V3(0.12, 0.24, 0.07), at: V3(0, r + 0.02, -0.022), round: 0.025, .pad, on: a),
                   .tube(0.015, 0.14, at: V3(s * 0.10, r - 0.14, -0.02), turn: .z(90), .metal, on: a), .link(.on(a, V3(0, r - 0.20, 0)), .on(a, V3(s * 0.10, r - 0.20, -0.02)), 0.012, .metal)]
        }
        return raises(props: step + arms + .stack(at: V3(0, 0, 0.80), height: 1.78, from: .on(.bone(.chest), .zero), to: .world(0, 0.5, 0.1), ratio: 0.8)) { p in
            // 握住肩垫前面的把手
            let q = Skeleton(p)[.chest].point(at), d = (V3(0, q.y, q.z) - pivot).unit(), up = simd_cross(V3.out, d)
            let hand = pivot + d * (r - 0.14) - up * 0.02
            p.arms = both(.to(0.235, hand.y, hand.z, elbow: V3(0.6, -1, 0.2), .thumb(V3(0, d.y, d.z))))
        }
    }

    /// 坐着提踵：垫子压在膝盖上方，摇臂的转轴在前面，配重片挂在上面
    private static var seatedRaise: Motion {
        let top: Float = 0.12
        func seat(_ u: Float) -> Pose { Pose(0.58, 0, lean: 2, legs: .plant(0.115, 0.36, y: top, turn: 0, heel: lerp(-22, 46, u))) }
        func pad(_ u: Float) -> V3 { let p = Skeleton(seat(u))[.thigh].point(V3(0, -0.34, 0.128)); return V3(0, p.y, p.z) }
        // 垫子走的弧线两头都贴着大腿
        let a = pad(0), b = pad(1), n = V3(0, -(b - a).z, (b - a).y).unit(), pivot = (a + b) / 2 + n * 0.46, swing = Swing(a, b, around: pivot), r = swing.radius
        let arm = Prop.Anchor.swing(pivot, to: .on(.bone(.thigh), V3(-Body.hipHalf - 0.02, -0.34, 0.128)))
        let props: [Prop] = [.tube(0.05, 0.44, at: V3(0, r, 0), .pad, on: arm), .tube(0.024, r - 0.03, at: V3(0, (r - 0.03) / 2, 0), turn: .z(90), .frame, on: arm), .lathe([Prop].head(0.045, 0.09), at: pivot, .metal),
                             .tube(0.016, 0.38, at: V3(0, r - 0.045, 0.115), .metal, on: arm), .link(.on(arm, V3(0, r - 0.045, 0)), .on(arm, V3(0, r - 0.045, 0.115)), 0.016, .frame),
                             .tube(0.016, 0.22, at: V3(0, r * 0.45, 0.06), .metal, on: arm), .link(.on(arm, V3(0, r * 0.45, 0)), .on(arm, V3(0, r * 0.45, 0.06)), 0.018, .frame),
                             .beam(V3(0, 0, pivot.z), pivot, 0.03), .beam(V3(0, 0.03, 0), V3(0, 0.03, pivot.z), 0.03), .beam(V3(-0.25, 0.03, pivot.z), V3(0.25, 0.03, pivot.z), 0.03), .beam(V3(0, 0.03, 0.55), V3(0, top, 0.55), 0.03)]
            + sides { s in [.plate(0.13, 0.045, at: V3(s * 0.065, r * 0.45, 0.06), on: arm)] }
        return raises(props: props + .seat(height: 0.46, z: 0.02, depth: 0.34) + .box(0.50, 0.05, 0.24, y: top - 0.05, z: 0.595), yaw: -118) { u in
            // 把手固定在摇臂上，手跟着它走
            let c = swing.at(u), d = (c - pivot).unit(), up = simd_cross(V3.out, d), hand = pivot + d * (r - 0.045) + up * 0.115
            return seat(u).with(arms: .to(0.135, hand.y, hand.z, elbow: V3(0.9, -0.5, -0.6), .thumb(.inward)))
        }
    }
}

private extension Leg {
    /// 踩的位置往旁边挪一点
    func moved(x: Float) -> Leg {
        guard case let .plant(p, turn, heel, knee) = reach else { return self }
        return Leg(reach: .plant(p + V3(x, 0, 0), turn: turn, heel: heel, knee: knee), toe: toe)
    }
}
