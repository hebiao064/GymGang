import Foundation

// 坐标约定：都以「转正后的画面」为准，原点在左上，x、y 归一化到 0...1；时间是视频里的秒数。

struct LiftPoint: Equatable {
    var x = 0.0
    var y = 0.0
}

/// 用户对准的杠铃片
struct LiftCalibration: Codable, Equatable {
    var x = 0.5
    var y = 0.5
    /// 半径 ÷ 画面宽度
    var radius = 0.15
    var plateMM = 450.0
    var start = 0.0
    /// 0 表示到视频结尾
    var end = 0.0

    /// 画面宽度对应多少米
    var metersPerWidth: Double { radius > 0 ? plateMM / 1000 / (2 * radius) : 0 }
}

/// 某一帧里杠铃片的中心
struct LiftTrackPoint: Equatable {
    var t: Double
    var x: Double
    var y: Double
}

enum LiftJoint: Int, CaseIterable {
    case neck, leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    static let bones: [(LiftJoint, LiftJoint)] = [
        (.neck, .leftShoulder), (.neck, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip), (.leftHip, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
    ]
}

struct LiftPose: Equatable {
    var t: Double
    /// 下标是 LiftJoint.rawValue；置信度低的关节为 nil
    var joints: [LiftPoint?]
    subscript(_ joint: LiftJoint) -> LiftPoint? { joints.indices.contains(joint.rawValue) ? joints[joint.rawValue] : nil }
}

struct LiftSummary: Codable, Equatable {
    var reps = 0
    /// 各次平均向心速度的平均值，m/s
    var meanVelocity = 0.0
    var bestVelocity = 0.0
    /// 最快一次到最后一次的下降百分比；不足两次为 nil
    var velocityLoss: Double?
}

/// 存进 LiftVideo.resultData 的分析结果
struct LiftAnalysis: Equatable {
    var calibration: LiftCalibration
    /// 画面宽 ÷ 高
    var aspect: Double
    var fps: Double
    var track: [LiftTrackPoint]
    var poses: [LiftPose] = []
    /// 角度用哪一侧身体计算
    var usesLeftSide = true
    /// 从这一刻起找不到杠铃片；nil 表示完整追踪
    var lostAt: Double?
    /// 用户标为「不计入」的次，记开始时刻
    var ignored: [Double] = []
    var summary = LiftSummary()

    /// 列表只需要汇总，不解析轨迹
    static func summary(from data: Data) -> LiftSummary? {
        struct Header: Decodable { var summary: LiftSummary }
        return (try? JSONDecoder().decode(Header.self, from: data))?.summary
    }
    static func decode(_ data: Data) -> LiftAnalysis? { try? JSONDecoder().decode(LiftAnalysis.self, from: data) }

    /// 从丢失处继续时的起点，圆圈放在那一刻杠铃片的位置。
    /// 丢失处离片段结尾太近时往前挪，至少留出 minimum 秒可以追踪。
    func resumeCalibration(duration: Double, minimum: Double = 0.5) -> LiftCalibration {
        var c = calibration
        let end = c.end > 0 ? min(c.end, duration) : duration
        c.start = max(0, min(lostAt ?? track.last?.t ?? 0, end - minimum))
        if let p = track.last(where: { $0.t <= c.start }) ?? track.first { (c.x, c.y) = (p.x, p.y) }
        return c
    }
}

/// 轨迹和骨架用整数数组存，一分钟 60 帧的视频约 100 KB
extension LiftAnalysis: Codable {
    private enum Key: String, CodingKey { case version, calibration, aspect, fps, times, xs, ys, poseTimes, poseJoints, left, lostAt, ignored, summary }
    private static let scale = 100_000.0
    private static func pack(_ v: Double) -> Int { v.isFinite ? Int((v * scale).rounded()) : 0 }
    /// 关节坐标在画面内，不会是负数
    private static let missing = -1_000_000

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(1, forKey: .version)
        try c.encode(calibration, forKey: .calibration)
        try c.encode(aspect, forKey: .aspect)
        try c.encode(fps, forKey: .fps)
        try c.encode(track.map { Self.pack($0.t) }, forKey: .times)
        try c.encode(track.map { Self.pack($0.x) }, forKey: .xs)
        try c.encode(track.map { Self.pack($0.y) }, forKey: .ys)
        try c.encode(poses.map { Self.pack($0.t) }, forKey: .poseTimes)
        try c.encode(poses.map { pose in
            LiftJoint.allCases.flatMap { joint in pose[joint].map { [Self.pack($0.x), Self.pack($0.y)] } ?? [Self.missing, Self.missing] }
        }, forKey: .poseJoints)
        try c.encode(usesLeftSide, forKey: .left)
        try c.encodeIfPresent(lostAt, forKey: .lostAt)
        try c.encode(ignored, forKey: .ignored)
        try c.encode(summary, forKey: .summary)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        calibration = try c.decode(LiftCalibration.self, forKey: .calibration)
        aspect = try c.decode(Double.self, forKey: .aspect)
        fps = try c.decode(Double.self, forKey: .fps)
        let times = try c.decode([Int].self, forKey: .times)
        let xs = try c.decode([Int].self, forKey: .xs)
        let ys = try c.decode([Int].self, forKey: .ys)
        // 半径或片径为 0 时换算不出距离，按损坏处理
        guard times.count == xs.count, times.count == ys.count, aspect > 0, calibration.radius > 0, (1...10_000).contains(calibration.plateMM) else {
            throw DecodingError.dataCorruptedError(forKey: .times, in: c, debugDescription: tr("轨迹数据不完整"))
        }
        track = times.indices.map { LiftTrackPoint(t: Double(times[$0]) / Self.scale, x: Double(xs[$0]) / Self.scale, y: Double(ys[$0]) / Self.scale) }
        let poseTimes = try c.decodeIfPresent([Int].self, forKey: .poseTimes) ?? []
        let poseJoints = try c.decodeIfPresent([[Int]].self, forKey: .poseJoints) ?? []
        poses = zip(poseTimes, poseJoints).map { t, flat in
            LiftPose(t: Double(t) / Self.scale, joints: stride(from: 0, to: flat.count - 1, by: 2).map { i in
                flat[i] == Self.missing ? nil : LiftPoint(x: Double(flat[i]) / Self.scale, y: Double(flat[i + 1]) / Self.scale)
            })
        }
        usesLeftSide = try c.decodeIfPresent(Bool.self, forKey: .left) ?? true
        lostAt = try c.decodeIfPresent(Double.self, forKey: .lostAt)
        ignored = try c.decodeIfPresent([Double].self, forKey: .ignored) ?? []
        summary = try c.decodeIfPresent(LiftSummary.self, forKey: .summary) ?? LiftSummary()
    }
}
