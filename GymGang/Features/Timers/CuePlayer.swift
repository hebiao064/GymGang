import AudioToolbox
import AVFoundation

/// 提示音和语音播报。
/// 提示音用 ambient：与用户的音乐混音，跟随静音键。
/// 语音只在用户打开「语音播报」后出现：播报时压低其他声音，说完立刻归还音频会话。
@MainActor
final class CuePlayer: NSObject {
    static let shared = CuePlayer()

    enum Tone: CaseIterable {
        case tick, go, finish
        /// 语音记组没听清或要确认
        case ask
        /// 依次播放的（频率，秒数）
        var notes: [(hz: Double, seconds: Double)] {
            switch self {
            case .tick: [(880, 0.12)]
            case .go: [(1320, 0.4)]
            case .finish: [(880, 0.16), (1109, 0.16), (1319, 0.4)]
            case .ask: [(660, 0.14), (494, 0.26)]
            }
        }
        var duration: Double { notes.reduce(0) { $0 + $1.seconds } }
    }

    private let session = AVAudioSession.sharedInstance()
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let s = AVSpeechSynthesizer()
        s.delegate = self
        return s
    }()
    private lazy var players = Dictionary(uniqueKeysWithValues: Tone.allCases.compactMap { tone in
        (try? AVAudioPlayer(data: Self.wav(tone.notes))).map { (tone, $0) }
    })
    private var speaking = false
    /// 正在录音，不能改会话类别，也不能出声盖住用户说的话
    private(set) var isRecording = false
    private var watchdog: Task<Void, Never>?

    /// text 只有在打开语音播报时才会念
    func play(_ tone: Tone? = nil, vibrate: Bool = false, say text: String? = nil) {
        if isRecording {
            if vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
            return
        }
        let voice = text != nil && UserDefaults.standard.bool(forKey: Pref.voiceCues)
        if voice {
            speaking = true
            try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try? session.setActive(true)
        } else if tone != nil, !speaking {
            // 必须先切到 ambient，默认类别一出声就会停掉用户的音乐
            try? session.setCategory(.ambient, mode: .default)
        }
        if let tone, let player = players[tone] {
            player.currentTime = 0
            player.play()
        }
        if vibrate { AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) }
        if voice, let text {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: AppLanguage.current == .zh ? "zh-CN" : "en-US")
            // 等正在响的提示音放完再开口
            utterance.preUtteranceDelay = players.values.filter(\.isPlaying).map { $0.duration - $0.currentTime }.max() ?? 0
            // 只念最新的一句
            if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
            synthesizer.speak(utterance)
            // 来电等打断可能让播报卡住，超时也要归还会话，否则用户的音乐会一直被压低
            watchdog?.cancel()
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.speaking else { return }
                self.synthesizer.stopSpeaking(at: .immediate)
                await self.releaseSession()
            }
        }
    }

    /// 离开计时页面时停掉还没说完的话
    func silence() {
        if speaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    // MARK: 录音

    /// 切到录音。用手机自己的麦克风，耳机里的音乐只会变小声，不会断，也不会变成通话音质。
    func beginRecording() throws {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speaking = false
        try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .allowBluetoothA2DP, .defaultToSpeaker])
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
        isRecording = true
    }

    /// 录完了。锁着屏也要听得到结果，所以这一声用 playback，放完归还会话。
    func endRecording(_ tone: Tone?) {
        guard isRecording else { return }
        isRecording = false
        speaking = true
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        if let tone, let player = players[tone] {
            player.currentTime = 0
            player.play()
        }
        Task { await releaseSession() }
    }

    private func releaseSession() async {
        // 会话里还有声音时停用会失败，等提示音放完
        while players.values.contains(where: \.isPlaying) { try? await Task.sleep(for: .milliseconds(200)) }
        guard speaking, !synthesizer.isSpeaking else { return }
        speaking = false
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// 生成 16 位单声道 WAV，首尾淡入淡出避免爆音
    nonisolated static func wav(_ notes: [(hz: Double, seconds: Double)], sampleRate: Int = 44100) -> Data {
        var samples: [Int16] = []
        for note in notes {
            let count = Int(note.seconds * Double(sampleRate))
            let fade = min(Double(sampleRate) * 0.01, Double(count) / 2)
            for i in 0..<count {
                let envelope = min(1, Double(i) / fade, Double(count - i) / fade)
                samples.append(Int16(sin(2 * .pi * note.hz * Double(i) / Double(sampleRate)) * envelope * 0.6 * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: "RIFF".utf8)
        append(UInt32(36 + bytes))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))                  // PCM
        append(UInt16(1))                  // 单声道
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(bytes))
        samples.forEach { append($0) }
        return data
    }
}

extension CuePlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in await self.releaseSession() }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in await self.releaseSession() }
    }
}
