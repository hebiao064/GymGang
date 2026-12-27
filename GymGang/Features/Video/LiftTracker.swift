import AVFoundation
import CoreImage
import Vision

/// 逐帧追踪杠铃片，并抽样识别人体姿态。同步运行，请放在后台任务里调用。
enum LiftTracker {
    struct Progress {
        var fraction: Double
        var time: Double
        var point: LiftTrackPoint
        /// 半径 ÷ 画面宽度
        var radius: Double
        /// 偶尔附带一张缩小的画面，用于预览
        var preview: CGImage?
    }

    /// previous：从丢失处接着追踪时传入，之前的轨迹和比例尺会保留
    static func run(_ info: LiftVideoInfo, calibration: LiftCalibration, continuing previous: LiftAnalysis? = nil,
                    withPose: Bool, onProgress: (Progress) -> Void) throws -> LiftAnalysis {
        let end = calibration.end > calibration.start ? min(calibration.end, info.duration) : info.duration
        let (reader, output) = try info.reader(maxSide: 1280, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, from: calibration.start, to: end)
        guard reader.startReading() else { throw LiftVideoError.from(reader.error) }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var tracker = PlateTracker(calibration: calibration, aspect: info.aspect)
        var poseReader = withPose ? PoseReader() : nil
        var track: [LiftTrackPoint] = [], poses: [LiftPose] = []
        var lostAt: Double?
        var lastTime = -Double.infinity, lastPose = -Double.infinity, lastPreview = Date.distantPast
        let ciContext = CIContext(options: [.cacheIntermediates: false])

        frames: while true {
            try Task.checkCancellation()
            // 每帧用完即释放，长视频也不会涨内存
            let more: Bool = autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // 高帧率视频按约 60 帧处理就足够
                guard time.isFinite, time - lastTime >= 1.0 / 70, let pixels = CMSampleBufferGetImageBuffer(sample) else { return true }
                lastTime = time
                guard let point = tracker.next(pixels, at: time) else { return !tracker.isLost }
                track.append(point)
                if poseReader != nil, time - lastPose >= 1.0 / 16 {
                    lastPose = time
                    if let pose = poseReader?.read(pixels, at: time, near: point) { poses.append(pose) }
                    if poseReader?.isUnavailable == true { poseReader = nil }
                }
                var progress = Progress(fraction: min(1, (time - calibration.start) / max(0.01, end - calibration.start)), time: time, point: point, radius: tracker.radius)
                if Date().timeIntervalSince(lastPreview) > 0.2 {
                    lastPreview = Date()
                    let image = CIImage(cvPixelBuffer: pixels), k = min(1, 480 / max(image.extent.width, image.extent.height))
                    let small = image.transformed(by: CGAffineTransform(scaleX: k, y: k))
                    progress.preview = ciContext.createCGImage(small, from: small.extent.integral)
                    onProgress(progress)
                }
                return true
            }
            if !more { break frames }
        }
        if reader.status == .failed { throw LiftVideoError.from(reader.error) }
        if let failure = tracker.failure { throw LiftVideoError.trackerFailed(failure.localizedDescription) }
        if tracker.isLost {
            lostAt = tracker.uncertainSince ?? lastTime
            // 丢失前那几帧已经不可信
            track.removeAll { $0.t >= lostAt! }
            poses.removeAll { $0.t >= lostAt! }
        }
        guard track.count >= 10 else { throw LiftVideoError.noCircle }

        var result = LiftAnalysis(calibration: calibration, aspect: info.aspect, fps: info.fps, track: track, poses: poses, lostAt: lostAt)
        if let previous {
            result.calibration = previous.calibration
            result.calibration.end = calibration.end
            result.track = previous.track.filter { $0.t < track[0].t } + track
            result.poses = previous.poses.filter { $0.t < track[0].t } + poses
            result.ignored = previous.ignored
        }
        result.usesLeftSide = clearerSide(result.poses)
        result.summary = LiftMath.report(result).summary
        return result
    }

    /// 侧面拍摄时靠近镜头的一侧识别得更完整
    static func clearerSide(_ poses: [LiftPose]) -> Bool {
        func count(_ joints: [LiftJoint]) -> Int { poses.reduce(0) { sum, pose in sum + joints.filter { pose[$0] != nil }.count } }
        return count([.leftShoulder, .leftElbow, .leftWrist, .leftHip, .leftKnee, .leftAnkle])
            >= count([.rightShoulder, .rightElbow, .rightWrist, .rightHip, .rightKnee, .rightAnkle])
    }
}

/// 封装 Vision 的目标追踪，并判断什么时候算丢失
private struct PlateTracker {
    private let handler = VNSequenceRequestHandler()
    private var observation: VNDetectedObjectObservation
    private let startSize: CGSize
    private let calibration: LiftCalibration
    private let aspect: Double
    private var last: LiftTrackPoint?
    /// 正常追踪时的平均置信度。不同画面差别很大（0.3 到 0.95），所以和自己比，不用固定阈值
    private var usual: Double?
    /// 从哪一刻开始不可信；恢复后清空
    private(set) var uncertainSince: Double?
    private(set) var isLost = false
    /// 第一帧就报错，说明是设备或系统的问题，不是画面的问题
    private(set) var failure: Error?

    init(calibration c: LiftCalibration, aspect: Double) {
        calibration = c
        self.aspect = aspect
        let height = c.radius * aspect   // 半径 ÷ 画面高度
        // Vision 的原点在左下
        let box = CGRect(x: c.x - c.radius, y: 1 - c.y - height, width: 2 * c.radius, height: 2 * height).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        observation = VNDetectedObjectObservation(boundingBox: box)
        startSize = box.size
    }

    var radius: Double { observation.boundingBox.width / 2 }

    /// 这一帧的位置；暂时看不清时返回 nil，持续看不清则 isLost 变为 true
    mutating func next(_ pixels: CVPixelBuffer, at time: Double) -> LiftTrackPoint? {
        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = .accurate
        do { try handler.perform([request], on: pixels) } catch {
            if last == nil { failure = error }
            isLost = true
            return nil
        }
        guard let found = request.results?.first as? VNDetectedObjectObservation else {
            isLost = true
            return nil
        }
        observation = found
        let box = found.boundingBox
        let point = LiftTrackPoint(t: time, x: box.midX, y: 1 - box.midY)
        // 杠铃片消失时置信度会骤降，过一会儿又会因为锁定背景而回升，所以恢复的要求更高
        let confidence = Double(found.confidence)
        let needed = usual.map { max(0.15, $0 * (uncertainSince == nil ? 0.4 : 0.7)) } ?? 0
        if confidence >= needed, isPlausible(box), !jumped(to: point) {
            uncertainSince = nil
            // 第一帧的置信度总是 1，不计入
            if last != nil { usual = usual.map { $0 * 0.9 + confidence * 0.1 } ?? confidence }
            last = point
            return point
        }
        if uncertainSince == nil { uncertainSince = time }
        // 短暂遮挡给 0.25 秒恢复
        if time - uncertainSince! > 0.25 { isLost = true }
        return nil
    }

    /// 出画或框的大小突变都说明跟到别的东西上了
    private func isPlausible(_ box: CGRect) -> Bool {
        let visible = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard box.width > 0, box.height > 0, visible.width * visible.height > box.width * box.height * 0.6 else { return false }
        let k = (box.width * box.height) / (startSize.width * startSize.height)
        return (0.35...2.8).contains(k)
    }

    /// 杠铃速度不会超过约 8 m/s
    private func jumped(to point: LiftTrackPoint) -> Bool {
        guard let last, point.t > last.t else { return false }
        let meters = hypot(point.x - last.x, (point.y - last.y) / aspect) * calibration.metersPerWidth
        return meters > 0.03 && meters / (point.t - last.t) > 8
    }
}

private struct PoseReader {
    private let request = VNDetectHumanBodyPoseRequest()
    /// 设备或模拟器不支持时不再尝试
    private(set) var isUnavailable = false

    private static let names: [VNHumanBodyPoseObservation.JointName] = [
        .neck, .leftShoulder, .rightShoulder, .leftElbow, .rightElbow, .leftWrist, .rightWrist,
        .leftHip, .rightHip, .leftKnee, .rightKnee, .leftAnkle, .rightAnkle,
    ]

    mutating func read(_ pixels: CVPixelBuffer, at time: Double, near bar: LiftTrackPoint) -> LiftPose? {
        do { try VNImageRequestHandler(cvPixelBuffer: pixels).perform([request]) } catch {
            isUnavailable = true
            return nil
        }
        // 画面里有多个人时，取离杠铃近、个头大的那个
        let people = (request.results ?? []).compactMap { person -> (pose: LiftPose, score: Double)? in
            guard let points = try? person.recognizedPoints(.all) else { return nil }
            let joints = Self.names.map { name -> LiftPoint? in
                guard let p = points[name], p.confidence >= 0.3 else { return nil }
                return LiftPoint(x: p.location.x, y: 1 - p.location.y)
            }
            let seen = joints.compactMap { $0 }
            guard seen.count >= 5, let top = seen.map(\.y).min(), let bottom = seen.map(\.y).max() else { return nil }
            let distance = seen.map { hypot($0.x - bar.x, $0.y - bar.y) }.min() ?? 1
            return (LiftPose(t: time, joints: joints), bottom - top - distance)
        }
        return people.max { $0.score < $1.score }?.pose
    }
}
