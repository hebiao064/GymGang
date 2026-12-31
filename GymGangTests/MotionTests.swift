import simd
import XCTest
@testable import GymGang

/// 动作示范：每个内置动作都有，姿势够得着、不穿地、不跳帧，画得出来
final class MotionTests: XCTestCase {
    private let motions = ExerciseCatalog.items.compactMap { item in MotionLibrary.motion(for: item.key).map { (item.key, $0) } }

    func testEveryBuiltInExerciseHasMotion() {
        let keys = Set(motions.map(\.0))
        XCTAssertEqual(ExerciseCatalog.items.map(\.key).filter { !keys.contains($0) }, [])
        XCTAssertNil(MotionLibrary.motion(for: "not_a_key"))
        XCTAssertEqual(ExerciseCatalog.items.map(\.key).filter { !MotionLibrary.hasMotion($0) }, [])
        XCTAssertFalse(MotionLibrary.hasMotion("not_a_key"))
    }

    func testPosesAreReachableAndAboveGround() {
        for (key, motion) in motions {
            XCTAssertGreaterThan(motion.duration, 0.3, key)
            XCTAssertLessThanOrEqual(motion.props.count + Bone.allCases.count, 255, key)
            for i in 0..<24 {
                let s = Skeleton(motion.pose(at: motion.duration * Float(i) / 24))
                XCTAssertTrue(s.bones.allSatisfy { $0.p.x.isFinite && $0.p.y.isFinite && $0.p.z.isFinite && abs(simd_length($0.q.vector) - 1) < 0.01 }, key)
                XCTAssertLessThan(s.miss.max()!, 0.03, "\(key) 第 \(i) 帧手脚够不到目标")
                for side in Side.allCases {
                    XCTAssertGreaterThan(s[.foot.on(side)].point(V3(0, -0.085, -0.07)).y, -0.03, "\(key) 第 \(i) 帧脚跟穿地")
                    XCTAssertGreaterThan(s[.knee.on(side)].p.y, 0.02, "\(key) 第 \(i) 帧膝盖穿地")
                    XCTAssertGreaterThan(s.grip(side).p.y, -0.01, "\(key) 第 \(i) 帧手穿地")
                }
                XCTAssertGreaterThan(s[.pelvis].p.y, 0.07, "\(key) 第 \(i) 帧骨盆穿地")
                XCTAssertGreaterThan(s[.head].p.y, 0.03, "\(key) 第 \(i) 帧头穿地")
            }
        }
    }

    /// 相邻两帧（1/60 秒）之间，任何关节都不该瞬移，包括循环接头处
    func testMotionIsContinuous() {
        for (key, motion) in motions {
            let frames = Int((motion.duration * 60).rounded(.up)), step = motion.duration / Float(frames)
            var last = Skeleton(motion.pose(at: 0))
            for i in 1...frames {
                let now = Skeleton(motion.pose(at: step * Float(i)))
                let jump = zip(last.bones, now.bones).map { simd_distance($0.p, $1.p) }.max()!
                XCTAssertLessThan(jump, 0.16, "\(key) 在 \(step * Float(i)) 秒处跳了一下")
                last = now
            }
        }
    }

    // MARK: 做得像不像

    private func skin() throws -> MotionCheck.Skin {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "body", withExtension: "mesh")), body = try XCTUnwrap(MotionBody(Data(contentsOf: file)))
        return MotionCheck.Skin(body, level: 2)
    }

    /// 全部动作逐帧看：脚踩着不打滑，手握着不离开也不来回滑，硬杆不伸缩，皮肤不穿进器械、地面和自己，关节在人做得到的范围里，首尾接得上
    func testMotionsLookRight() throws {
        let skin = try skin(), motions = motions, lock = NSLock()
        nonisolated(unsafe) var found: [String] = []
        DispatchQueue.concurrentPerform(iterations: motions.count) { i in
            let (key, motion) = motions[i], problems = MotionCheck.run(key, motion, skin: skin, shots: 10)
            if !problems.isEmpty { lock.withLock { found.append("\(key)：" + problems.map(\.description).joined(separator: "；")) } }
        }
        XCTAssertEqual(found.sorted(), [])
    }

    /// 把好好的动作改坏一点，每条规则都要看得出来
    func testCheckCatchesBrokenMotions() throws {
        let skin = try skin()
        func motion(_ key: String) throws -> Motion { try XCTUnwrap(MotionLibrary.motion(for: key)) }
        func caught(_ rule: MotionCheck.Rule, _ broken: Motion, line: UInt = #line) {
            let problems = MotionCheck.run("broken", broken, skin: skin, shots: 10)
            XCTAssertTrue(problems.contains { $0.rule == rule }, "没看出\(rule.rawValue)，只看到：\(problems.map(\.description))", line: line)
        }
        /// 走到一半时把姿势改掉
        func bent(_ key: String, _ change: @escaping (inout Pose, Float) -> Void) throws -> Motion { try motion(key).mapPoses { pose, u in pose.with { change(&$0, u) } } }

        XCTAssertEqual(MotionCheck.run("squat", try motion("squat"), skin: skin).map(\.description), [])
        caught(.reach, try bent("pull_up") { p, _ in p.hip.y -= 0.15 })
        caught(.slide, try bent("squat") { p, u in p.legs = [.plant(0.16, 0.05 * u, turn: 20), .plant(0.16, 0.05 * u, turn: 20)] })
        caught(.grip, try bent("pull_up") { p, u in p.hip.z += 0.3 * u; p.arms = p.arms.map { var a = $0; if case let .to(v, elbow, space) = a.reach { a.reach = .to(v + V3(0, -0.05 * u, 0), elbow: elbow, space) }; return a } })
        caught(.inside, try { var m = try motion("bench_press"); m.props = m.props.map { var p = $0; if p.tint == .pad { p.at.y += 0.06 }; return p }; return m }())
        // 架在前肩的杠往后挪两厘米，就压进脖子里了
        caught(.inside, try { var m = try motion("clean_and_jerk"); m.props = m.props.map { var p = $0; p.at.z -= 0.02; return p }; return m }())
        // 撑在地上的手掌、跪着的膝盖慢慢往前蹭
        caught(.slide, try bent("push_up") { p, u in p.arms = p.arms.map { var a = $0; if case let .to(v, elbow, space) = a.reach { a.reach = .to(v + V3(0, 0, 0.04 * u), elbow: elbow, space) }; return a } })
        caught(.slide, try bent("ab_wheel") { p, u in p.hip.z += 0.05 * u; p.legs = p.legs.map { var l = $0; if case let .ankle(v, pitch, turn, knee) = l.reach { l.reach = .ankle(v + V3(0, 0, 0.05 * u), pitch: pitch, turn: turn, knee: knee) }; return l } })
        caught(.ground, try bent("squat") { p, _ in p.hip.y -= 0.06; p.legs = [.joint(4), .joint(4)] })
        caught(.rigid, try { var m = try motion("squat"); m.props.append(.link(.world(0, 0, 1), .on(.bone(.pelvis), .zero), 0.02, .metal)); return m }())
        caught(.body, try bent("lateral_raise") { p, u in p.arms = p.arms.map { _ in .to(0.02, 1.2, 0.02, elbow: .out, .thumb(.up)) } })
        caught(.joint, try bent("squat") { p, _ in p.hip.y = 0.20; p.hip.z = 0 })
        let squat = try motion("squat"), low = squat.keys[squat.keys.count / 2].pose
        caught(.jump, Motion([.init(squat.keys[0].pose, move: 0.04, hold: 0.5), .init(low, move: 1)], props: squat.props))
    }

    func testPrimaryMuscleIsHighlighted() {
        for item in ExerciseCatalog.items {
            let lit = MuscleID.allCases.filter { $0.highlight(item.muscle, focus: item.sub, secondary: item.secondary).x > 0 }
            // 没有指定肌群的全身、有氧动作可以不亮
            if item.muscle == .fullBody || item.muscle == .cardio { XCTAssertEqual(lit.isEmpty, item.secondary.isEmpty, item.key) } else { XCTAssertFalse(lit.isEmpty, item.key) }
        }
        XCTAssertEqual(MuscleID.upperChest.highlight(.chest, focus: .upperChest, secondary: []), SIMD2(1, 0))
        XCTAssertEqual(MuscleID.midLowerChest.highlight(.chest, focus: .upperChest, secondary: []), SIMD2(0, 1))
        XCTAssertEqual(MuscleID.none.highlight(.chest, focus: nil, secondary: [.back]), .zero)
    }

    /// 真的画出来，画面里要有人，也不能顶到边
    func testRendersEveryMotion() throws {
        let resources = try XCTUnwrap(MotionResources.shared, "着色器或人体模型没有加载")
        let colors = MotionColors(accent: SIMD4(0, 0.5, 1, 1), look: .day)
        for (key, motion) in motions {
            let renderer = try XCTUnwrap(MotionRenderer(motion, resources: resources, framing: .still) { _ in .zero }, key)
            let image = try XCTUnwrap(renderer.image(width: 64, height: 64, time: motion.time(ofKey: motion.cover), yaw: motion.yaw, pitch: motion.pitch, colors: colors), key)
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            let solid = stride(from: 3, to: data.count, by: 4).filter { data[$0] > 200 }.count
            XCTAssertGreaterThan(solid, 64 * 64 / 40, "\(key) 几乎是空白")
        }
    }
}
