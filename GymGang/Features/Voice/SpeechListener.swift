import AVFAudio
import Speech
import UIKit

/// 语音记组说哪种语言。识别一次只能选一种，中文模式也能听懂夹杂的英文数字和单位。
enum SpeechLanguage: String, CaseIterable, Identifiable {
    case auto, zh, en
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: tr("跟随界面语言")
        case .zh: "中文"        // l10n: 语言名用它自己的文字
        case .en: "English"
        }
    }
    static var current: SpeechLanguage { UserDefaults.standard.string(forKey: Pref.voiceLanguage).flatMap(SpeechLanguage.init) ?? .auto }

    var locale: Locale {
        switch self {
        case .auto: Locale(identifier: AppLanguage.current == .zh ? "zh-CN" : "en-US")
        case .zh: Locale(identifier: "zh-CN")
        case .en: Locale(identifier: "en-US")
        }
    }
}

enum VoiceError: Error, Equatable {
    case noWorkout, noExercise, denied, needsApp, unavailable, microphone, silence, nothingToUndo, cannotUndo, nothingDone, changed
    case notUnderstood(String)
    /// 听懂了，但这句话没有要改的
    case nothingAsked(String)
    /// 没用云端模型时改不了长期计划
    case needsCloud
    case noProgram
    /// 其他要直接告诉用户的原因
    case message(String)

    var message: String {
        switch self {
        case .noWorkout: tr("先开始训练，再说一组")
        case .noExercise: tr("先给这次训练加动作")
        case .denied: tr("没有麦克风或语音识别权限")
        case .needsApp: tr("第一次使用请先打开 App，在训练页点「说一组」")
        case .unavailable: tr("语音识别暂时不可用，稍后再试")
        case .microphone: tr("麦克风正被占用，稍后再试")
        case .silence: tr("没听到声音，再说一次")
        case .nothingToUndo: tr("没有可以撤销的")
        case .cannotUndo: tr("后面又做了几组，不能撤销了")
        case .nothingDone: tr("还没有完成的组")
        case .changed: tr("训练已经变了，再说一次")
        case .notUnderstood(let text): tr("没听懂「\(text)」")
        case .nothingAsked(let text): tr("没有改动：「\(text)」")
        case .needsCloud: StoreRegion.allowsCloudVoice ? tr("用语音改长期计划，要先到「我的 → 语音」选 Claude 或 GPT") : tr("长期计划不能用语音改，请到计划页里改")
        case .noProgram: tr("没有启用中的计划")
        case .message(let text): text
        }
    }
}

enum SpeechEvent {
    /// 到目前为止听到的全部文字
    case text(String)
    /// 没法继续听了；来电之类的打断没有原因
    case stopped(VoiceError?)
}

/// 听一句话。测试里换成假的。
@MainActor
protocol SpeechSource: AnyObject {
    func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws
    /// 说完了：停止录音，返回识别结果，最有把握的在前
    func finish() async -> [String]
    /// 结束，播一声提示并归还声音
    func close(_ tone: CuePlayer.Tone?)
}

@MainActor
final class SpeechListener: SpeechSource {
    private(set) var feed = AudioFeed()
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var hints: [String] = []
    private var transcript = Transcript()
    private var candidates: [String] = []
    private var isFinal = false
    private var onEvent: (@MainActor (SpeechEvent) -> Void)?
    private var interruption: NSObjectProtocol?

    func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws {
        try await Self.authorize()
        try listen(hints: hints, onEvent: onEvent)
        let engine = AVAudioEngine()
        do {
            try CuePlayer.shared.beginRecording()
            guard engine.inputNode.outputFormat(forBus: 0).sampleRate > 0 else { throw VoiceError.microphone }
            Self.tap(engine.inputNode, into: feed)
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            reset()
            CuePlayer.shared.endRecording(nil)
            throw VoiceError.microphone
        }
        self.engine = engine
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.stopped(nil)) }
        }
    }

    /// 开始识别送进 feed 的声音
    func listen(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: SpeechLanguage.current.locale) else { throw VoiceError.unavailable }
        (self.recognizer, self.hints, self.onEvent) = (recognizer, hints, onEvent)
        (feed, transcript, candidates) = (AudioFeed(), Transcript(), [])
        recognize(onDevice: recognizer.supportsOnDeviceRecognition)
    }

    private func recognize(onDevice: Bool) {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        request.contextualStrings = hints
        request.taskHint = .dictation
        self.request = request
        isFinal = false
        task = Self.recognize(request, with: recognizer) { [weak self] update in self?.receive(update, of: request) }
        feed.connect(request)
    }

    func finish() async -> [String] {
        stopEngine()
        // 收尾的几个字通常几百毫秒内就到。一个字都没听到时多等一会儿，可能正在换识别方式。
        for i in 0..<100 where !isFinal && request != nil && (i < 30 || transcript.text.isEmpty) { try? await Task.sleep(for: .milliseconds(50)) }
        let text = transcript.text
        let all = [text] + candidates.filter { $0 != text }
        reset()
        return all.filter { !$0.isEmpty }
    }

    func close(_ tone: CuePlayer.Tone?) {
        stopEngine()
        reset()
        CuePlayer.shared.endRecording(tone)
    }

    private func stopEngine() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        onEvent = nil
        feed.end()
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
    }

    private func reset() {
        task?.cancel()
        (task, request, recognizer, onEvent) = (nil, nil, nil, nil)
    }

    private func receive(_ update: Update, of request: SFSpeechAudioBufferRecognitionRequest) {
        guard request === self.request else { return }
        if let best = update.texts.first, !best.isEmpty {
            transcript.update(best)
            candidates = update.texts
            feed.forget()
            onEvent?(.text(transcript.text))
        }
        if let error = update.error, transcript.text.isEmpty {
            // 本机的语音模型没下载好或起不来时，改用苹果的服务器，把录到的声音从头再识别一遍
            if request.requiresOnDeviceRecognition, error != .silence { return recognize(onDevice: false) }
            isFinal = true
            onEvent?(.stopped(error))
        } else if update.isFinal || update.error != nil {
            isFinal = true
        }
    }

    // MARK: 系统回调在别的线程，都放在不属于主线程的函数里

    private struct Update: Sendable { var texts: [String]; var isFinal: Bool; var error: VoiceError? }

    nonisolated private static func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer, onUpdate: @escaping @MainActor (Update) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let texts = result.map { [$0.bestTranscription.formattedString] + $0.transcriptions.map(\.formattedString) } ?? []
            // 1110：没有听到说话
            let update = Update(texts: texts, isFinal: result?.isFinal == true, error: error.map { ($0 as NSError).code == 1110 ? .silence : .unavailable })
            // 用主队列而不是 Task，保证先后顺序
            DispatchQueue.main.async { MainActor.assumeIsolated { onUpdate(update) } }
        }
    }

    nonisolated private static func tap(_ node: AVAudioInputNode, into feed: AudioFeed) {
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { buffer, _ in feed.append(buffer) }
    }

    private static func authorize() async throws {
        let speech = SFSpeechRecognizer.authorizationStatus(), microphone = AVAudioApplication.shared.recordPermission
        if speech == .denied || speech == .restricted || microphone == .denied { throw VoiceError.denied }
        if speech == .authorized, microphone == .granted { return }
        // 系统的权限弹窗只有 App 在前台时才能出现
        guard UIApplication.shared.applicationState == .active else { throw VoiceError.needsApp }
        guard await AVAudioApplication.requestRecordPermission(), await requestSpeech() else { throw VoiceError.denied }
    }

    nonisolated private static func requestSpeech() async -> Bool {
        await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }
    }
}

/// 把声音送去识别。听到第一个字之前在内存里留一份，换识别方式时从头再送一遍；不写入文件。
final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var kept: [AVAudioPCMBuffer]? = []
    private var isEnded = false

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !isEnded else { return }
            request?.append(buffer)
            if kept != nil, let copy = buffer.copy() as? AVAudioPCMBuffer { kept?.append(copy) }
        }
    }
    func connect(_ request: SFSpeechAudioBufferRecognitionRequest) {
        lock.withLock {
            self.request = request
            kept?.forEach(request.append)
            if isEnded { request.endAudio() }
        }
    }
    func forget() { lock.withLock { kept = nil } }
    func end() {
        lock.withLock {
            guard !isEnded else { return }
            isEnded = true
            request?.endAudio()
        }
    }
}

/// 把识别过程中不断变化的文字拼起来。停顿以后，系统有时会从头给出新的一段，把前面说的丢掉。
struct Transcript: Equatable {
    private var kept = ""
    private var current = ""

    var text: String {
        // 最后的完整结果会把前面的话再包含一遍
        if kept.isEmpty || Self.plain(current).contains(Self.plain(kept)) { return current }
        return current.isEmpty ? kept : kept + "，" + current   // l10n: 识别文字，不是界面
    }

    mutating func update(_ new: String) {
        let old = Self.plain(current), next = Self.plain(new)
        guard !next.isEmpty else { return }
        // 一般是在原来的基础上改几个字。突然短了一大截，开头也不一样，就是新的一段。
        if old.count >= 4, next.count * 2 <= old.count, old.prefix(2) != next.prefix(2) { kept = text }
        current = new
    }

    private static func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
}
