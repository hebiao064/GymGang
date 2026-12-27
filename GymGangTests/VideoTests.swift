import CoreGraphics
import SwiftData
import XCTest
@testable import GymGang

/// 杠铃轨迹计算
final class LiftMathTests: XCTestCase {
    private typealias Sample = LiftMath.Sample

    /// 按「(秒数, 位移)」逐段生成平滑轨迹，位移 0 表示停顿
    private func motion(_ parts: [(Double, Double)], fps: Double = 60, noise: Double = 0, drift: Double = 0) -> [Sample] {
        var result: [Sample] = [], start = 0.0, h = 0.0, n = 0
        for (duration, move) in parts {
            while Double(n) / fps < start + duration {
                let t = Double(n) / fps, k = (t - start) / duration
                // 固定的伪随机误差，每次运行结果一致
                let e = noise * sin(Double(n) * 12.9898) * cos(Double(n) * 78.233)
                result.append(Sample(t: t, x: move == 0 ? 0 : drift * sin(k * .pi) + e, h: h + move * (1 - cos(k * .pi)) / 2 + e))
                n += 1
            }
            start += duration
            h += move
        }
        return result
    }

    private func squat(ups: [Double], travel: Double = 0.5) -> [(Double, Double)] {
        [(1, 0)] + ups.flatMap { [(1.5, -travel), ($0, travel), (0.8, 0)] }
    }

    func testSquatSetMatchesKnownMotion() throws {
        for fps in [30.0, 60, 240] {
            let ups = [0.8, 0.9, 1.0, 1.25]
            let report = LiftMath.report(motion(squat(ups: ups), fps: fps, noise: 0.002, drift: 0.04))
            XCTAssertEqual(report.reps.count, 4, "\(fps) fps")
            for (rep, up) in zip(report.reps, ups) {
                XCTAssertEqual(rep.travel, 0.5, accuracy: 0.01)
                XCTAssertEqual(rep.meanVelocity, 0.5 / up, accuracy: 0.5 / up * 0.08)
                XCTAssertEqual(rep.peakVelocity, 0.5 * .pi / 2 / up, accuracy: 0.05)
                XCTAssertEqual(rep.drift, 0.04, accuracy: 0.01)
                XCTAssertEqual(try XCTUnwrap(rep.eccentricTime), 1.5, accuracy: 0.12)
            }
            XCTAssertNil(report.reps[0].gap)
            XCTAssertEqual(try XCTUnwrap(report.reps[1].gap), 0.8, accuracy: 0.15)
            // 0.625 → 0.4 m/s
            XCTAssertEqual(try XCTUnwrap(report.summary.velocityLoss), 36, accuracy: 6)
        }
    }

    func testDeadliftPairsLoweringAfterwards() throws {
        let parts: [(Double, Double)] = [(1, 0), (1, 0.6), (0.5, 0), (1.2, -0.6), (0.7, 0), (1.1, 0.6), (0.5, 0), (0.9, -0.6), (0.5, 0)]
        let reps = LiftMath.report(motion(parts)).reps
        XCTAssertEqual(reps.count, 2)
        XCTAssertEqual(try XCTUnwrap(reps[0].eccentricTime), 1.2, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(reps[1].eccentricTime), 0.9, accuracy: 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(reps[0].down).lowerBound, reps[0].up.upperBound)
        XCTAssertEqual(try XCTUnwrap(reps[1].gap), 0.7, accuracy: 0.15)
    }

    func testUnrackAndRerackAreNotReps() {
        let parts: [(Double, Double)] = [(0.5, 0), (0.6, 0.07), (1.5, 0)] + squat(ups: [0.9, 1.0]) + [(0.6, -0.07), (0.5, 0)]
        XCTAssertEqual(LiftMath.report(motion(parts)).reps.count, 2)
    }

    /// 先把杠从地上翻到肩上再推举：第一次推和准备动作连在一起，只计后面 3 次
    func testLargeSetupLiftIsNotARep() {
        let press: [(Double, Double)] = [(0.9, 0.5), (0.4, 0), (1, -0.5), (0.4, 0)]
        let reps = LiftMath.report(motion([(0.5, 0), (1, 1.3), (1, 0)] + press + press + press + press)).reps
        XCTAssertEqual(reps.count, 3)
        XCTAssertTrue(reps.allSatisfy { abs($0.travel - 0.5) < 0.02 })
    }

    /// 上升途中几乎停住再推起来，仍算一次
    func testStickingPointStaysOneRep() {
        let reps = LiftMath.report(motion([(1, 0), (1.5, -0.5), (0.7, 0.25), (0.6, 0), (0.8, 0.25), (0.5, 0)])).reps
        XCTAssertEqual(reps.count, 1)
        XCTAssertEqual(reps.first?.travel ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(reps.first?.concentricTime ?? 0, 2.1, accuracy: 0.15)
    }

    func testStillOrTooShortDataHasNoReps() {
        XCTAssertTrue(LiftMath.report(motion([(5, 0)], noise: 0.003)).reps.isEmpty)
        XCTAssertEqual(LiftMath.report([]), LiftMath.Report())
        XCTAssertTrue(LiftMath.report([Sample(t: 0, x: 0, h: 0), Sample(t: 0.1, x: 0, h: 1)]).curve.isEmpty)
    }

    func testSingleRepHasNoVelocityLoss() {
        let report = LiftMath.report(motion(squat(ups: [1])))
        XCTAssertEqual(report.summary.reps, 1)
        XCTAssertNil(report.summary.velocityLoss)
    }

    func testIgnoredRepIsExcludedFromSummary() throws {
        let samples = motion(squat(ups: [0.8, 0.9, 1.6]))
        let all = LiftMath.report(samples)
        let some = LiftMath.report(samples, ignored: [try XCTUnwrap(all.reps.last).id])
        XCTAssertEqual(some.reps.count, 3)
        XCTAssertEqual(some.summary.reps, 2)
        XCTAssertLessThan(try XCTUnwrap(some.summary.velocityLoss), try XCTUnwrap(all.summary.velocityLoss))
    }

    func testTrackingGapSplitsSegments() {
        let samples = motion(squat(ups: [0.9, 1.0]))
        // 第一次结束后的停顿里断开 0.5 秒
        let report = LiftMath.report(samples.filter { !(3.5...4.0).contains($0.t) })
        XCTAssertEqual(Set(report.curve.map(\.segment)), [0, 1])
        XCTAssertEqual(report.reps.count, 2)
        XCTAssertNil(LiftMath.value(at: 3.75, in: report.curve))
        XCTAssertNil(report.reps[1].gap, "中间断开过，不知道停了多久")
    }

    /// 在 9.8 秒丢失、片段到 10 秒结束：起点要退到 9.5 秒，圆圈放在当时的位置
    func testResumeNearEndLeavesRoomToTrack() {
        let track = (0..<98).map { LiftTrackPoint(t: Double($0) / 10, x: Double($0) / 100, y: 0.5) }
        var analysis = LiftAnalysis(calibration: LiftCalibration(start: 0, end: 10), aspect: 0.5625, fps: 30, track: track, lostAt: 9.8)
        let late = analysis.resumeCalibration(duration: 12)
        XCTAssertEqual(late.start, 9.5, accuracy: 1e-9)
        XCTAssertEqual(late.x, 0.95, accuracy: 1e-9)
        XCTAssertEqual(late.radius, analysis.calibration.radius)

        analysis.lostAt = 4.05
        let middle = analysis.resumeCalibration(duration: 12)
        XCTAssertEqual(middle.start, 4.05, accuracy: 1e-9)
        XCTAssertEqual(middle.x, 0.4, accuracy: 1e-9)
    }

    /// 半径为 0 换算不出距离，按损坏处理，不能带着无穷大的坐标去画
    func testDecodeRejectsUnusableCalibration() throws {
        let track = [LiftTrackPoint(t: 0, x: 0.5, y: 0.5)]
        XCTAssertNotNil(LiftAnalysis.decode(try JSONEncoder().encode(LiftAnalysis(calibration: LiftCalibration(), aspect: 1, fps: 30, track: track))))
        XCTAssertNil(LiftAnalysis.decode(try JSONEncoder().encode(LiftAnalysis(calibration: LiftCalibration(radius: 0), aspect: 1, fps: 30, track: track))))
        XCTAssertNil(LiftAnalysis.decode(try JSONEncoder().encode(LiftAnalysis(calibration: LiftCalibration(plateMM: 0), aspect: 1, fps: 30, track: track))))
    }

    func testBadTimestampsAreDropped() {
        let raw: [(Double, Double)] = [(0, 0), (0.03, 0), (0.03, 9), (0.01, 9), (0.06, .nan), (0.09, 0), (0.12, 0), (0.15, 0)]
        let samples = raw.map { Sample(t: $0.0, x: 0, h: $0.1) }
        XCTAssertEqual(LiftMath.split(samples).first?.map(\.t), [0, 0.03, 0.09, 0.12, 0.15])
    }

    func testSavitzkyGolayKeepsQuadratic() {
        let y = (0..<40).map { (i: Int) -> Double in let x = Double(i); return 0.3 + 0.2 * x + 0.01 * x * x }
        let result = LiftMath.savitzkyGolay(y, half: 4)
        for i in 4..<36 {
            XCTAssertEqual(result.value[i], y[i], accuracy: 1e-9)
            XCTAssertEqual(result.slope[i], 0.2 + 0.02 * Double(i), accuracy: 1e-9)
        }
    }

    func testSpikeIsRemoved() {
        var y = [Double](repeating: 1, count: 11)
        y[5] = 1.4
        XCTAssertEqual(LiftMath.removeSpikes(y), [Double](repeating: 1, count: 11))
    }

    func testTurningPoints() {
        XCTAssertEqual(LiftMath.turningPoints([0, 0, 5, 4.8, 9, 3, 3.2, 1, 8], threshold: 1), [1, 4, 7, 8])
        XCTAssertEqual(LiftMath.turningPoints([1, 1.1, 1, 1.1], threshold: 1), [])
    }

    func testTypicalTravel() throws {
        XCTAssertNil(LiftMath.typicalTravel([]))
        XCTAssertEqual(try XCTUnwrap(LiftMath.typicalTravel([0.08, 0.07, 0.5])), 0.5)
        XCTAssertEqual(try XCTUnwrap(LiftMath.typicalTravel([1.8, 0.5, 0.52, 0.48])), 0.5, accuracy: 0.001)
    }

    func testNearest() {
        let t = [0.0, 1, 2, 3]
        XCTAssertNil(LiftMath.nearest(1, count: 0, time: { _ in 0 }))
        XCTAssertEqual(LiftMath.nearest(-5, count: 4, time: { t[$0] }), 0)
        XCTAssertEqual(LiftMath.nearest(1.4, count: 4, time: { t[$0] }), 1)
        XCTAssertEqual(LiftMath.nearest(1.6, count: 4, time: { t[$0] }), 2)
        XCTAssertEqual(LiftMath.nearest(99, count: 4, time: { t[$0] }), 3)
    }

    func testAngleAccountsForAspect() throws {
        let a = LiftPoint(x: 0.5, y: 0), b = LiftPoint(x: 0.5, y: 0.5), c = LiftPoint(x: 1, y: 0.5)
        XCTAssertEqual(try XCTUnwrap(LiftMath.angle(a, b, c, aspect: 0.5625)), 90, accuracy: 0.001)
        // 画面宽是高的一半：横向 0.5 只相当于纵向 0.25
        XCTAssertEqual(try XCTUnwrap(LiftMath.angle(a, b, LiftPoint(x: 1, y: 0.25), aspect: 0.5)), 45, accuracy: 0.001)
        XCTAssertNil(LiftMath.angle(a, b, nil, aspect: 1))
        XCTAssertNil(LiftMath.angle(b, b, c, aspect: 1))
    }

    /// 归一化坐标 → 实际距离：片径 450 mm、半径占宽度 0.1，则画面宽 2.25 m
    func testScaleFromPlate() throws {
        let calibration = LiftCalibration(x: 0.5, y: 0.5, radius: 0.1, plateMM: 450)
        XCTAssertEqual(calibration.metersPerWidth, 2.25, accuracy: 1e-9)
        let aspect = 0.5625
        let track = motion(squat(ups: [1, 1])).map { LiftTrackPoint(t: $0.t, x: 0.5, y: 0.4 - $0.h * aspect / 2.25) }
        let report = LiftMath.report(LiftAnalysis(calibration: calibration, aspect: aspect, fps: 60, track: track))
        XCTAssertEqual(try XCTUnwrap(report.reps.first).travel, 0.5, accuracy: 0.01)
    }

    func testAnalysisRoundTrip() throws {
        var pose = LiftPose(t: 0.5, joints: [LiftPoint?](repeating: nil, count: LiftJoint.allCases.count))
        pose.joints[LiftJoint.leftKnee.rawValue] = LiftPoint(x: 0.25, y: 0.75)
        var analysis = LiftAnalysis(calibration: LiftCalibration(start: 1, end: 9), aspect: 0.5625, fps: 59.94,
                                    track: [LiftTrackPoint(t: 1.00417, x: 0.12345, y: 0.54321), LiftTrackPoint(t: 1.02083, x: -0.01, y: 1.01)],
                                    poses: [pose], usesLeftSide: false, lostAt: 7.5, ignored: [2.25])
        analysis.summary = LiftSummary(reps: 3, meanVelocity: 0.5, bestVelocity: 0.6, velocityLoss: 12)
        let data = try JSONEncoder().encode(analysis)
        XCTAssertEqual(LiftAnalysis.decode(data), analysis)
        XCTAssertEqual(LiftAnalysis.summary(from: data), analysis.summary)
        XCTAssertNil(LiftAnalysis.decode(Data("坏数据".utf8)))
        XCTAssertNil(LiftAnalysis.summary(from: Data()))
    }

    // MARK: 找圆

    private func circlePoints(_ degrees: ClosedRange<Double>, x: Double = 300, y: Double = 200, r: Double = 80) -> [CGPoint] {
        stride(from: degrees.lowerBound, to: degrees.upperBound, by: 2).map { d in
            let a = d * .pi / 180, wobble = 0.5 * sin(d)
            return CGPoint(x: x + (r + wobble) * cos(a), y: y + (r + wobble) * sin(a))
        }
    }

    func testFindsFullCircle() throws {
        let c = try XCTUnwrap(LiftCircleFinder.fit(circlePoints(0...360), minRadius: 20, maxRadius: 300))
        XCTAssertEqual(c.x, 300, accuracy: 1)
        XCTAssertEqual(c.y, 200, accuracy: 1)
        XCTAssertEqual(c.radius, 80, accuracy: 1)
        XCTAssertGreaterThan(c.score, 0.9)
    }

    /// 杠铃片和身体连成一条轮廓
    func testFindsCircleMergedWithOtherShape() throws {
        let body = (0..<80).map { CGPoint(x: 380 + Double($0) * 3, y: 200 + Double($0 % 40) * 4) }
        let c = try XCTUnwrap(LiftCircleFinder.fit(circlePoints(20...340) + body, minRadius: 20, maxRadius: 300))
        XCTAssertEqual(c.x, 300, accuracy: 4)
        XCTAssertEqual(c.radius, 80, accuracy: 4)
    }

    func testRejectsRectangle() {
        var box: [CGPoint] = []
        for i in 0..<100 { box.append(CGPoint(x: i * 3, y: 0)) }
        for i in 0..<30 { box.append(CGPoint(x: 300, y: i * 3)) }
        for i in 0..<100 { box.append(CGPoint(x: 300 - i * 3, y: 90)) }
        for i in 0..<30 { box.append(CGPoint(x: 0, y: 90 - i * 3)) }
        XCTAssertNil(LiftCircleFinder.fit(box, minRadius: 10, maxRadius: 300))
    }

    func testDistinctPrefersOuterEdge() {
        typealias Circle = LiftCircleFinder.Circle
        let found = LiftCircleFinder.distinct([Circle(x: 0, y: 0, radius: 50, score: 0.9), Circle(x: 1, y: 0, radius: 80, score: 0.9), Circle(x: 0, y: 1, radius: 78, score: 0.88)])
        XCTAssertEqual(found.map(\.radius), [80, 50])
    }

    // MARK: 叠加层

    func testOverlaySplitsByDirection() {
        let report = LiftMath.report(motion(squat(ups: [1, 1])))
        let parts = LiftOverlay.split(report.curve)
        XCTAssertEqual(parts.map(\.rising), [false, true, false, true])
        // 相邻两段共用端点
        XCTAssertEqual(parts[0].points.last, parts[1].points.first)
    }

    func testClearerSide() {
        var joints = [LiftPoint?](repeating: nil, count: LiftJoint.allCases.count)
        joints[LiftJoint.rightKnee.rawValue] = LiftPoint(x: 0.5, y: 0.5)
        XCTAssertFalse(LiftTracker.clearerSide([LiftPose(t: 0, joints: joints)]))
        XCTAssertTrue(LiftTracker.clearerSide([]))
    }
}

/// 视频文件和记录
@MainActor
final class LiftVideoServiceTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func temporaryVideo() throws -> URL {
        let url = try LiftFiles.temporary(like: URL(filePath: "/a/IMG_1.MOV"))
        try Data("video".utf8).write(to: url)
        return url
    }

    func testCreateMovesFileAndDeleteRemovesIt() throws {
        let file = try temporaryVideo()
        XCTAssertEqual(file.pathExtension, "mov")
        let video = try LiftVideoService.create(from: file, name: "  深蹲 ", weightKg: 100, date: Date(), in: context)
        XCTAssertEqual(video.exerciseName, "深蹲")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(LiftFiles.exists(video.fileName))

        let name = video.fileName
        try LiftVideoService.delete(video, in: context)
        XCTAssertFalse(LiftFiles.exists(name))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftVideo>()), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: LiftFiles.folder.path), "只删一个文件，不能删掉整个目录")
    }

    func testDeleteWithBadFileNameKeepsFolder() throws {
        let other = try LiftVideoService.create(from: temporaryVideo(), name: "", weightKg: 0, date: Date(), in: context)
        XCTAssertEqual(other.exerciseName, LiftVideoService.untitled)
        for name in ["", ".", "..", "../LiftVideos"] {
            let broken = LiftVideo(date: Date(), exerciseName: "x", fileName: name)
            context.insert(broken)
            try LiftVideoService.delete(broken, in: context)
            XCTAssertFalse(LiftFiles.exists(name))
        }
        XCTAssertTrue(LiftFiles.exists(other.fileName))
        try LiftVideoService.delete(other, in: context)
    }

    func testFormat() {
        XCTAssertEqual(LiftFormat.clock(67.34), "1:07.3")
        XCTAssertEqual(LiftFormat.clock(59.97), "1:00.0")
        XCTAssertEqual(LiftFormat.clock(-1), "0:00.0")
        XCTAssertEqual(LiftFormat.seconds(nil), "—")
        XCTAssertEqual(LiftFormat.percent(12.4), "12%")
        XCTAssertEqual(LiftExportSheet.safeName("深蹲/暂停"), "深蹲 暂停")
        XCTAssertEqual(LiftExportSheet.safeName(" / "), "训练视频")
    }

    func testThinKeepsPeak() {
        var curve = (0..<5000).map { LiftMath.CurvePoint(t: Double($0) / 100, x: 0, h: 0, v: 0.1 * sin(Double($0) / 50)) }
        curve[2503].v = 2
        let thin = LiftSpeedCard.thin(curve)
        XCTAssertLessThanOrEqual(thin.count, 400)
        XCTAssertEqual(thin.map(\.v).max(), 2)
        XCTAssertEqual(thin.map(\.t), thin.map(\.t).sorted())
    }
}
