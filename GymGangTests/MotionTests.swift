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
        let colors = MotionColors(accent: SIMD4(0, 0.5, 1, 1), dark: false)
        for (key, motion) in motions {
            let renderer = MotionRenderer(motion, resources: resources, still: motion.time(ofKey: motion.cover)) { _ in .zero }
            let image = try XCTUnwrap(renderer.image(width: 64, height: 64, time: motion.time(ofKey: motion.cover), yaw: motion.yaw, pitch: motion.pitch, colors: colors), key)
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            let solid = stride(from: 3, to: data.count, by: 4).filter { data[$0] > 200 }.count
            XCTAssertGreaterThan(solid, 64 * 64 / 40, "\(key) 几乎是空白")
        }
    }
}
