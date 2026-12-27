import AVFoundation
import CoreImage

enum LiftVideoError: LocalizedError {
    case unreadable, interrupted, noCircle, trackerFailed(String), writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: tr("无法读取这段视频，文件可能已损坏或格式不受支持。")
        case .interrupted: tr("处理被系统中断。请让 App 保持在前台，再试一次。")
        case .noCircle: tr("选中的位置没有可以追踪的内容，请重新对准杠铃片。")
        case .trackerFailed(let reason): tr("这台设备无法运行目标追踪：\(reason)")
        case .writeFailed(let reason): tr("视频写入失败：\(reason)")
        }
    }

    static func from(_ error: Error?) -> Error {
        guard let error else { return LiftVideoError.unreadable }
        // -11847 切到后台被中断，-11819 媒体服务重启
        let e = error as NSError
        return e.domain == AVFoundationErrorDomain && [-11847, -11819].contains(e.code) ? LiftVideoError.interrupted : error
    }
}

/// 一段视频的基本信息，尺寸已按拍摄方向转正
struct LiftVideoInfo {
    let asset: AVURLAsset
    let track: AVAssetTrack
    let size: CGSize
    let fps: Double
    let duration: Double
    private let transform: CGAffineTransform

    static func load(_ url: URL) async throws -> LiftVideoInfo {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LiftVideoError.unreadable }
        let (natural, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let duration = try await asset.load(.duration).seconds
        let box = CGRect(origin: .zero, size: natural).applying(transform)
        guard box.width >= 16, box.height >= 16, duration.isFinite, duration > 0 else { throw LiftVideoError.unreadable }
        // 有些视频的方向矩阵不带平移，这里统一挪回原点
        let upright = transform.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        return LiftVideoInfo(asset: asset, track: track, size: box.size, fps: rate > 0 ? Double(rate) : 30, duration: duration, transform: upright)
    }

    var aspect: Double { size.width / size.height }

    /// 长边不超过 maxSide 的输出尺寸，宽高取偶数（编码器要求）
    func fitted(_ maxSide: Double) -> CGSize {
        let k = min(1, maxSide / max(size.width, size.height))
        return CGSize(width: (size.width * k / 2).rounded() * 2, height: (size.height * k / 2).rounded() * 2)
    }

    /// 逐帧读取：画面已转正、缩小并统一为 SDR，时间戳沿用原视频的每一帧。
    /// 帧率高于 maxFPS 时按 maxFPS 抽帧；要在取出的画面上直接绘制时 writable 传 true。
    func reader(maxSide: Double, pixelFormat: OSType, from start: Double = 0, to end: Double? = nil,
                maxFPS: Double? = nil, writable: Bool = false) throws -> (AVAssetReader, AVAssetReaderVideoCompositionOutput) {
        let target = fitted(maxSide)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform.concatenating(CGAffineTransform(scaleX: target.width / size.width, y: target.height / size.height)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: .positiveInfinity)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = target
        if let maxFPS, fps > maxFPS + 1 {
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(maxFPS))
        } else {
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps.rounded())))
            composition.sourceTrackIDForFrameTiming = track.trackID
        }
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.instructions = [instruction]

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, start), preferredTimescale: 90_000),
                                       end: CMTime(seconds: min(end ?? duration, duration), preferredTimescale: 90_000))
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        output.videoComposition = composition
        output.alwaysCopiesSampleData = writable
        guard reader.canAdd(output) else { throw LiftVideoError.unreadable }
        reader.add(output)
        return (reader, output)
    }

    /// 取某一刻的画面。标定用的画面必须和追踪的第一帧一致，所以先按零误差取；
    /// 结尾处可能没有正好对应的帧，取不到时才允许往前找。
    func image(at t: Double, maxSide: Double = 1600) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = CMTime(seconds: min(max(0, t), max(0, duration - 0.02)), preferredTimescale: 90_000)
        do { return try await generator.image(at: time).image } catch {
            try Task.checkCancellation()
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 5)
            return try await generator.image(at: time).image
        }
    }
}
