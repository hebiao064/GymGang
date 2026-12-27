import AVFoundation
import CoreGraphics

/// 把叠加层画进视频并导出为 mp4。逐帧处理，内存占用与视频长度无关。
enum LiftExporter {
    struct Options {
        var overlay = LiftOverlayOptions()
        var keepsAudio = true
        var includesSummary = true
        /// 只导出分析过的片段
        var onlyAnalyzed = false
        var title = ""
        var detail = ""
    }

    static let summarySeconds = 4.0

    /// 请在后台任务里调用；任务取消时抛出 CancellationError，并删除写了一半的文件
    static func export(_ info: LiftVideoInfo, overlay: LiftOverlay, options: Options, to url: URL, onProgress: (Double) -> Void) async throws {
        do {
            try await write(info, overlay: overlay, options: options, to: url, onProgress: onProgress)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private static func write(_ info: LiftVideoInfo, overlay: LiftOverlay, options: Options, to url: URL, onProgress: (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let analyzed = overlay.analysis.calibration
        let start = options.onlyAnalyzed ? analyzed.start : 0
        let end = options.onlyAnalyzed && analyzed.end > start ? min(analyzed.end, info.duration) : info.duration
        let size = info.fitted(1920)
        let total = end - start + (options.includesSummary ? summarySeconds : 0)

        // 画面和声音各用一个读取器，避免互相等待
        let (videoReader, frames) = try info.reader(maxSide: 1920, pixelFormat: kCVPixelFormatType_32BGRA, from: start, to: end, maxFPS: 60, writable: true)
        var audioReader: AVAssetReader?
        var audioOutput: AVAssetReaderAudioMixOutput?
        if options.keepsAudio, let track = try await info.asset.loadTracks(withMediaType: .audio).first {
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            let reader = try AVAssetReader(asset: info.asset)
            reader.timeRange = videoReader.timeRange
            guard reader.canAdd(output) else { throw LiftVideoError.unreadable }
            reader.add(output)
            audioReader = reader
            audioOutput = output
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(size.width * size.height * min(info.fps, 60) * 0.12)],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        guard writer.canAdd(videoInput) else { throw LiftVideoError.writeFailed(tr("编码设置不受支持")) }
        writer.add(videoInput)
        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000,
            ])
            guard writer.canAdd(input) else { throw LiftVideoError.writeFailed(tr("音频设置不受支持")) }
            writer.add(input)
            audioInput = input
        }

        guard videoReader.startReading() else { throw LiftVideoError.from(videoReader.error) }
        if let audioReader, !audioReader.startReading() { throw LiftVideoError.from(audioReader.error) }
        guard writer.startWriting() else { throw LiftVideoError.from(writer.error) }
        writer.startSession(atSourceTime: videoReader.timeRange.start)
        defer {
            if videoReader.status == .reading { videoReader.cancelReading() }
            if audioReader?.status == .reading { audioReader?.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }

        var state = VideoState.frames
        var lastFrame: CVPixelBuffer?
        var lastTime = videoReader.timeRange.start
        var card: CVPixelBuffer?
        var cardsLeft = 0
        var audioDone = audioInput == nil
        var reported = 0.0

        while state != .done || !audioDone {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw LiftVideoError.from(writer.error) }
            var waiting = true

            if !audioDone, let audioInput, let audioOutput, audioInput.isReadyForMoreMediaData {
                waiting = false
                try autoreleasepool {
                    if let sample = audioOutput.copyNextSampleBuffer() {
                        guard audioInput.append(sample) else { throw LiftVideoError.from(writer.error) }
                    } else {
                        if audioReader?.status == .failed { throw LiftVideoError.from(audioReader?.error) }
                        // 必须立刻结束音轨，否则写入器会一直等更多声音，画面写不进去
                        audioInput.markAsFinished()
                        audioDone = true
                    }
                }
            }
            if state != .done, videoInput.isReadyForMoreMediaData {
                waiting = false
                try autoreleasepool {
                    switch state {
                    case .frames:
                        guard let sample = frames.copyNextSampleBuffer() else {
                            if videoReader.status == .failed { throw LiftVideoError.from(videoReader.error) }
                            guard let lastFrame else { throw LiftVideoError.unreadable }
                            if options.includesSummary, let pool = adaptor.pixelBufferPool {
                                card = try makeCard(over: lastFrame, size: size, pool: pool, overlay: overlay, options: options)
                                cardsLeft = Int(summarySeconds * 10)
                                state = .summary
                            } else {
                                videoInput.markAsFinished()
                                state = .done
                            }
                            return
                        }
                        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
                        let time = CMSampleBufferGetPresentationTimeStamp(sample)
                        draw(on: pixels) { overlay.draw(in: $0, size: size, at: time.seconds, options: options.overlay) }
                        guard adaptor.append(pixels, withPresentationTime: time) else { throw LiftVideoError.from(writer.error) }
                        lastFrame = pixels
                        lastTime = time
                    case .summary:
                        guard cardsLeft > 0, let card else {
                            videoInput.markAsFinished()
                            state = .done
                            return
                        }
                        lastTime = lastTime + CMTime(value: 1, timescale: 10)
                        cardsLeft -= 1
                        guard adaptor.append(card, withPresentationTime: lastTime) else { throw LiftVideoError.from(writer.error) }
                    case .done: break
                    }
                }
                let fraction = min(1, (lastTime.seconds - start) / max(0.1, total))
                if fraction - reported > 0.005 {
                    reported = fraction
                    onProgress(fraction)
                }
            }
            if waiting { try await Task.sleep(for: .milliseconds(3)) }
        }

        await writer.finishWriting()
        guard writer.status == .completed else { throw LiftVideoError.from(writer.error) }
        onProgress(1)
    }

    private enum VideoState { case frames, summary, done }

    /// 片尾：最后一帧压暗后写总结
    private static func makeCard(over frame: CVPixelBuffer, size: CGSize, pool: CVPixelBufferPool, overlay: LiftOverlay, options: Options) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let card = made else { throw LiftVideoError.writeFailed(tr("内存不足")) }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        CVPixelBufferLockBaseAddress(card, [])
        if let from = CVPixelBufferGetBaseAddress(frame), let to = CVPixelBufferGetBaseAddress(card) {
            let a = CVPixelBufferGetBytesPerRow(frame), b = CVPixelBufferGetBytesPerRow(card)
            for row in 0..<min(CVPixelBufferGetHeight(frame), CVPixelBufferGetHeight(card)) { memcpy(to + row * b, from + row * a, min(a, b)) }
        }
        CVPixelBufferUnlockBaseAddress(card, [])
        CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        draw(on: card) { overlay.drawSummary(in: $0, size: size, title: options.title, detail: options.detail) }
        return card
    }

    /// 直接在像素上绘制，context 已翻成左上原点
    private static func draw(on pixels: CVPixelBuffer, _ body: (CGContext) -> Void) {
        CVPixelBufferLockBaseAddress(pixels, [])
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: CVPixelBufferGetWidth(pixels), height: CVPixelBufferGetHeight(pixels),
                                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        c.translateBy(x: 0, y: CGFloat(CVPixelBufferGetHeight(pixels)))
        c.scaleBy(x: 1, y: -1)
        body(c)
    }
}
