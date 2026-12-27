import AVFoundation
import SwiftUI

/// 回放控制。time 随播放更新，叠加层和曲线游标都以它为准。
@MainActor @Observable
final class LiftPlayer {
    private(set) var time = 0.0
    private(set) var isPlaying = false
    private(set) var rate: Float = 1
    let duration: Double

    @ObservationIgnored let player: AVPlayer
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var isSeeking = false

    init(url: URL, duration: Double) {
        self.duration = duration
        player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
        player.currentItem?.audioTimePitchAlgorithm = .timeDomain
    }

    /// 页面出现时调用，离开时必须 detach，否则观察者会让播放器无法释放
    func attach() {
        guard observer == nil else { return }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, !self.isSeeking, t.isNumeric else { return }
                self.time = t.seconds
                let playing = self.player.rate != 0
                if self.isPlaying != playing { self.isPlaying = playing }   // 不变时不触发界面刷新
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
    }

    func detach() {
        pause()
        if let observer { player.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observer = nil
        endObserver = nil
    }

    func toggle() {
        if isPlaying { return pause() }
        if time >= duration - 0.05 { seek(to: 0) }
        player.playImmediately(atRate: rate)
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func setRate(_ value: Float) {
        rate = value
        if isPlaying { player.rate = value }
    }

    /// 拖动时会连续调用：上一次跳转没完成就只记住最新位置
    func seek(to t: Double) {
        time = min(max(0, t), duration)
        guard !isSeeking else { return }
        isSeeking = true
        let target = time
        player.seek(to: CMTime(seconds: target, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSeeking = false
                if abs(self.time - target) > 0.001 { self.seek(to: self.time) }
            }
        }
    }

    /// 前进或后退 count 帧
    func step(_ count: Int, fps: Double) {
        pause()
        // 落在一帧的中间，避免边界上的舍入误差停在原来那一帧
        let frame = (time * fps + 0.01).rounded(.down) + Double(count)
        seek(to: (max(0, frame) + 0.5) / fps)
    }
}

/// 只负责显示画面，控制按钮由页面自己画
struct LiftPlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }
    func updateUIView(_ view: PlayerView, context: Context) {
        let layer = view.layer as? AVPlayerLayer
        if layer?.player !== player { layer?.player = player }
    }
}
