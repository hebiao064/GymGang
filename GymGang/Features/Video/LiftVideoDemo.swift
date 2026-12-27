#if DEBUG
import AVFoundation
import SwiftData
import UIKit

/// 开发预览用：合成一段画面简单的深蹲视频，配上已知的真实轨迹。只在 `-demo YES` 时使用。
enum LiftVideoDemo {
    private static let size = CGSize(width: 540, height: 960)
    private static let radius = 58.0, seconds = 13.0, fps = 30
    private static var metersPerPixel: Double { 0.45 / (2 * radius) }

    @MainActor
    static func fill(_ context: ModelContext) async {
        let name = "demo-squat-v1.mov"
        do {
            try FileManager.default.createDirectory(at: LiftFiles.folder, withIntermediateDirectories: true)
            if !LiftFiles.exists(name) {
                try await Task.detached(priority: .userInitiated) { try await render(to: LiftFiles.url(name)) }.value
            }
            let done = LiftVideo(date: Date().addingTimeInterval(-86400), exerciseName: "杠铃深蹲", fileName: name)
            done.weightKg = 100
            done.resultData = try JSONEncoder().encode(analysis())
            context.insert(done)
            let copy = "demo-squat-new.mov"   // 各用各的文件，删一条不影响另一条
            if !LiftFiles.exists(copy) { try FileManager.default.copyItem(at: LiftFiles.url(name), to: LiftFiles.url(copy)) }
            let fresh = LiftVideo(date: Date(), exerciseName: "杠铃深蹲", fileName: copy)
            fresh.weightKg = 110
            context.insert(fresh)
            try context.save()
        } catch { print("示例视频生成失败：\(error)") }
    }

    /// 每次下放 1.4 秒，上升越来越慢；返回相对起点的位移（米，向上为正）
    private static func bar(at t: Double) -> (x: Double, h: Double) {
        var s = 1.0
        for i in 0..<4 {
            let up = 0.75 + 0.14 * Double(i)
            if t < s { return (0, 0) }
            if t < s + 1.4 { let k = (t - s) / 1.4; return (0.03 * sin(k * .pi), -0.52 * (1 - cos(k * .pi)) / 2) }
            s += 1.4
            if t < s + up { let k = (t - s) / up; return (-0.025 * sin(k * .pi), -0.52 * (1 + cos(k * .pi)) / 2) }
            s += up + 0.6
        }
        return (0, 0)
    }

    private static func center(at t: Double) -> CGPoint {
        let p = bar(at: t)
        return CGPoint(x: 285 + p.x / metersPerPixel, y: 360 - p.h / metersPerPixel)
    }

    /// 由杠铃位置推出的侧面火柴人
    private static func joints(at t: Double) -> [LiftJoint: CGPoint] {
        let c = center(at: t), depth = (c.y - 360) / 134   // 0 站直，1 最低
        let shoulder = CGPoint(x: c.x + 4, y: c.y + 6)
        let hip = CGPoint(x: 285 - 95 * depth, y: 530 + 130 * depth), knee = CGPoint(x: 290 + 60 * depth, y: 675 + 5 * depth)
        return [.neck: CGPoint(x: shoulder.x + 8, y: shoulder.y - 22), .rightShoulder: shoulder, .rightElbow: CGPoint(x: shoulder.x - 16, y: shoulder.y + 60),
                .rightWrist: CGPoint(x: shoulder.x + 30, y: shoulder.y + 8), .rightHip: hip, .rightKnee: knee, .rightAnkle: CGPoint(x: 275, y: 815)]
    }

    private static func analysis() -> LiftAnalysis {
        let track = (0..<Int(seconds) * fps).map { i -> LiftTrackPoint in
            let t = Double(i) / Double(fps), c = center(at: t)
            return LiftTrackPoint(t: t, x: c.x / size.width, y: c.y / size.height)
        }
        let poses = stride(from: 0, to: seconds, by: 1.0 / 15).map { t -> LiftPose in
            let points = joints(at: t)
            return LiftPose(t: t, joints: LiftJoint.allCases.map { points[$0].map { LiftPoint(x: $0.x / size.width, y: $0.y / size.height) } })
        }
        let start = center(at: 0)
        var result = LiftAnalysis(calibration: LiftCalibration(x: start.x / size.width, y: start.y / size.height, radius: radius / size.width),
                                  aspect: size.width / size.height, fps: Double(fps), track: track, poses: poses, usesLeftSide: false)
        result.summary = LiftMath.report(result).summary
        return result
    }

    private static func render(to url: URL) async throws {
        let temporary = url.appendingPathExtension("part.mov")
        LiftFiles.remove(temporary)
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw LiftVideoError.from(writer.error) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<Int(seconds) * fps {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw LiftVideoError.from(writer.error) }
                try await Task.sleep(for: .milliseconds(3))
            }
            try autoreleasepool {
                var made: CVPixelBuffer?
                if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
                guard let pixels = made else { throw LiftVideoError.writeFailed("内存不足") }
                paint(pixels, at: Double(i) / Double(fps))
                guard adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else { throw LiftVideoError.from(writer.error) }
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw LiftVideoError.from(writer.error) }
        try FileManager.default.moveItem(at: temporary, to: url)
    }

    private static func paint(_ pixels: CVPixelBuffer, at t: Double) {
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        c.translateBy(x: 0, y: size.height)
        c.scaleBy(x: 1, y: -1)
        // 墙、地面、深蹲架
        c.setFillColor(gray: 0.78, alpha: 1)
        c.fill(CGRect(origin: .zero, size: size))
        c.setFillColor(gray: 0.42, alpha: 1)
        c.fill(CGRect(x: 0, y: 830, width: size.width, height: 130))
        c.setFillColor(red: 0.55, green: 0.3, blue: 0.2, alpha: 1)
        c.fill(CGRect(x: 430, y: 180, width: 26, height: 650))
        c.setFillColor(red: 0.35, green: 0.5, blue: 0.62, alpha: 1)
        c.fill(CGRect(x: 30, y: 120, width: 110, height: 170))
        // 人
        let points = joints(at: t)
        c.setLineCap(.round)
        c.setStrokeColor(red: 0.25, green: 0.28, blue: 0.4, alpha: 1)
        for (a, b, width) in [(LiftJoint.rightAnkle, LiftJoint.rightKnee, 30.0), (.rightKnee, .rightHip, 40), (.rightHip, .rightShoulder, 52), (.rightShoulder, .rightElbow, 22), (.rightElbow, .rightWrist, 18)] {
            guard let p = points[a], let q = points[b] else { continue }
            c.setLineWidth(width)
            c.move(to: p)
            c.addLine(to: q)
            c.strokePath()
        }
        if let neck = points[.neck] {
            c.setFillColor(red: 0.85, green: 0.66, blue: 0.52, alpha: 1)
            c.fillEllipse(in: CGRect(x: neck.x - 22, y: neck.y - 62, width: 52, height: 60))
        }
        // 杠铃片
        let p = center(at: t)
        func disc(_ r: Double, _ gray: CGFloat) {
            c.setFillColor(gray: gray, alpha: 1)
            c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }
        disc(radius, 0.1)
        disc(radius * 0.72, 0.2)
        disc(radius * 0.62, 0.12)
        disc(radius * 0.2, 0.75)
    }
}
#endif
