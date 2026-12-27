import Observation
import SwiftData
import UIKit

/// 语音记组的全过程：听 → 听懂 → 写进训练 → 可以撤销。界面、锁屏按钮、控制中心和 Siri 都走这里。
@MainActor @Observable
final class VoiceLogger {
    static let shared: VoiceLogger = {
        #if DEBUG
        if ScriptedSpeech.line != nil { return VoiceLogger(source: ScriptedSpeech(), timer: .shared) }
        #endif
        return VoiceLogger(source: SpeechListener(), timer: .shared)
    }()

    struct Proposal {
        let entry: WorkoutEntry
        let result: SpokenSetParser.Result
        let note: Note
    }
    /// 「杠铃卧推 · 80 kg × 8」
    struct Note {
        var exercise: String
        var sets: String
        var text: String { "\(exercise) · \(sets)" }
    }
    enum Phase {
        case idle, starting
        case listening(String)
        /// 正在收尾和理解
        case working(String)
        /// 可能听错了，先给用户看一眼
        case check(Proposal)
        case logged(Note)
        case failed(VoiceError)
    }

    private(set) var phase = Phase.idle
    /// 每记一次加一，训练页据此展开下一个动作
    private(set) var logCount = 0
    private(set) var lastEntry: WorkoutEntry?

    /// 规则听不懂时的后备，例如交给服务器上的大模型。没有设置就直接提示没听懂。
    @ObservationIgnored var fallback: ((String, SpokenSetParser.Context) async -> SpokenSetParser.Result?)?
    /// 停顿多久算说完：已经听懂时短一些，话没说全时多等一会儿
    @ObservationIgnored var pauses = (complete: 1.4, partial: 3.0, silence: 7.0, longest: 25.0)

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private let source: SpeechSource
    @ObservationIgnored private let timer: RestTimer
    @ObservationIgnored private var undoable: SpokenSetWriter.Undo?
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var lastShown = Date.distantPast
    /// 每次重新开始都换一个号，上一次还没走完的步骤就不再生效
    @ObservationIgnored private var round = 0
    /// 麦克风正在打开，这时不能再开一次
    @ObservationIgnored private var isOpening = false

    init(source: SpeechSource, timer: RestTimer) {
        self.source = source
        self.timer = timer
    }

    func activate(_ container: ModelContainer) {
        self.container = container
        VoiceCommand.handler = { [weak self] in try await self?.run($0) }
    }

    private var workout: Workout? { container?.mainContext.activeWorkout }

    private func run(_ command: VoiceCommand) async throws {
        switch command {
        case .record: try await record()
        case .finish: await finish()
        case .confirm: confirm()
        case .cancel: cancel()
        case .undo: undo()
        }
        await LiveActivityController.flush()
    }

    // MARK: - 听

    /// 再按一次等于说完了
    func record() async throws {
        switch phase {
        case .listening: return await finish()
        case .starting, .working: return
        default: if isOpening { return }
        }
        isOpening = true
        defer { isOpening = false }
        round += 1
        let round = round
        do {
            guard let workout else { throw VoiceError.noWorkout }
            guard let current = SpokenSetWriter.current(in: workout) else { throw VoiceError.noExercise }
            phase = .starting
            // 必须先有实时活动，系统才允许在后台录音
            show(.init(phase: .listening, text: ""))
            await LiveActivityController.flush()
            try await source.start(hints: Self.hints(for: workout, current: current)) { [weak self] in self?.receive($0, round) }
            // 麦克风还没打开完就点了取消，要马上关掉，不能在背后继续录
            guard round == self.round else { return source.close(nil) }
            if case .starting = phase { phase = .listening("") }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            wait(pauses.silence, round)
            limitTask = Task { [weak self, pauses] in
                try? await Task.sleep(for: .seconds(pauses.longest))
                if !Task.isCancelled, round == self?.round { await self?.finish() }
            }
        } catch {
            guard round == self.round else { return }
            let error = error as? VoiceError ?? .microphone
            fail(error)
            await LiveActivityController.flush()
            throw error
        }
    }

    private func receive(_ event: SpeechEvent, _ round: Int) {
        guard round == self.round else { return }
        switch event {
        case .text(let text): heard(text, round)
        case .stopped(let error?): fail(error)
        case .stopped(nil): cancel()
        }
    }

    private func heard(_ text: String, _ round: Int) {
        switch phase {
        case .starting, .listening: phase = .listening(text)
        default: return
        }
        // 锁屏上不用逐字刷新
        if Date().timeIntervalSince(lastShown) > 0.4 { show(.init(phase: .listening, text: text)) }
        wait(understand(text).map { $0.result.needsCheck ? pauses.partial : pauses.complete } ?? pauses.partial, round)
    }

    private func wait(_ seconds: Double, _ round: Int) {
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, round == self?.round { await self?.finish() }
        }
    }

    func finish() async {
        guard case .listening(let heard) = phase else { return }
        phase = .working(heard)
        stopWaiting()
        // 录音一停，后台的 App 很快会被挂起，先申请把这次记完
        let background = UIApplication.shared.beginBackgroundTask()
        let round = round
        var texts = await source.finish()
        if texts.isEmpty, !heard.isEmpty { texts = [heard] }
        if round == self.round { await settle(texts, round) }
        await LiveActivityController.flush()
        UIApplication.shared.endBackgroundTask(background)
    }

    private func settle(_ texts: [String], _ round: Int) async {
        guard let text = texts.first else { return fail(.silence) }
        let understood = texts.lazy.compactMap(understand)
        // 第一种写法有疑问时，看看其他写法有没有更合理的
        var found = understood.first { !$0.result.needsCheck } ?? understood.first
        if found == nil, let fallback, let workout, let target = SpokenSetWriter.target(of: text, in: workout) {
            // 猜出来的一律先确认
            if var result = await fallback(text, SpokenSetWriter.context(for: target.entry)) { result.needsCheck = true; found = (target.entry, result) }
            guard round == self.round else { return }
        }
        guard let found else { return fail(.notUnderstood(text)) }
        if found.result.needsCheck {
            let proposal = Proposal(entry: found.entry, result: found.result, note: note(found.result, of: found.entry))
            phase = .check(proposal)
            source.close(.ask)
            show(.init(phase: .check, text: proposal.note.sets, exercise: proposal.note.exercise))
        } else {
            source.close(.go)
            commit(found.result, to: found.entry)
        }
    }

    private func understand(_ text: String) -> (entry: WorkoutEntry, result: SpokenSetParser.Result)? {
        guard let workout, let target = SpokenSetWriter.target(of: text, in: workout) else { return nil }
        return SpokenSetParser.parse(target.text, in: SpokenSetWriter.context(for: target.entry)).map { (target.entry, $0) }
    }

    // MARK: - 记

    func confirm() {
        guard case .check(let proposal) = phase else { return }
        guard proposal.entry.modelContext != nil, let workout, proposal.entry.workout === workout else { return cancel() }
        commit(proposal.result, to: proposal.entry)
    }

    private func commit(_ result: SpokenSetParser.Result, to entry: WorkoutEntry) {
        guard let context = container?.mainContext else { return }
        let note = note(result, of: entry)
        undoable = SpokenSetWriter.write(result, to: entry, in: context, timer: timer)
        lastEntry = entry
        logCount += 1
        phase = .logged(note)
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        show(.init(phase: .logged, text: note.sets, exercise: note.exercise))
    }

    func undo() {
        guard let undoable, let context = container?.mainContext else { return }
        self.undoable = nil
        SpokenSetWriter.revert(undoable, in: context, timer: timer)
        dismiss()
    }

    /// 停止听，或放弃要确认的成绩
    func cancel() {
        if case .idle = phase { return }
        source.close(nil)
        dismiss()
    }

    /// 收起提示，不影响已经记下的
    func dismiss() {
        round += 1
        stopWaiting()
        phase = .idle
        show(nil)
    }

    private func fail(_ error: VoiceError) {
        round += 1
        stopWaiting()
        source.close(.ask)
        phase = .failed(error)
        // 没有训练时没有可以显示的卡片
        show(.init(phase: .failed, text: error.message))
    }

    private func stopWaiting() {
        pauseTask?.cancel()
        limitTask?.cancel()
    }

    // MARK: - Siri

    enum Reply { case logged(Note), check(Note) }

    /// Siri 已经把话转成了文字。confirmed 表示用户听过一遍并同意了。
    func log(_ text: String, confirmed: Bool = false) throws -> Reply {
        guard let workout else { throw VoiceError.noWorkout }
        guard SpokenSetWriter.current(in: workout) != nil else { throw VoiceError.noExercise }
        guard let found = understand(text) else { throw VoiceError.notUnderstood(text) }
        if found.result.needsCheck, !confirmed { return .check(note(found.result, of: found.entry)) }
        commit(found.result, to: found.entry)
        return .logged(note(found.result, of: found.entry))
    }

    // MARK: - 显示

    private func note(_ result: SpokenSetParser.Result, of entry: WorkoutEntry) -> Note {
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        return Note(exercise: entry.title, sets: SpokenSetWriter.summary(result.sets, mode: entry.mode, unit: unit))
    }

    private func show(_ voice: RestActivityAttributes.Voice?) {
        guard let workout else { return }
        lastShown = Date()
        LiveActivityController.show(voice, for: workout, rest: timer.current)
    }

    /// 告诉系统可能会听到哪些词，动作名和「每边」这类说法才不容易听错
    private static func hints(for workout: Workout, current: WorkoutEntry) -> [String] {
        let names = ([current] + workout.sortedEntries).flatMap(SpokenSetWriter.names)
        let phrases = ["公斤", "每边", "组", "八个", "十个", "再来一组", "跟刚才一样", "空杆", "热身", "力竭", "kg", "reps", "each side", "same again"]   // l10n: 要听懂的说法
        return Array((phrases + names).prefix(100))
    }
}
