import Observation
import SwiftData
import UIKit

/// 语音助手的全过程：听 → 听懂 → 执行 → 可以撤销。界面、锁屏按钮、控制中心和 Siri 都走这里。
@MainActor @Observable
final class VoiceLogger {
    static let shared: VoiceLogger = {
        #if DEBUG
        if ScriptedSpeech.line != nil { return VoiceLogger(source: ScriptedSpeech(), timer: .shared) }
        #endif
        return VoiceLogger(source: SpeechListener(), timer: .shared)
    }()

    struct Proposal {
        let action: VoiceAction
        let note: Note
    }
    /// 「杠铃卧推 · 80 kg × 8」
    struct Note {
        var exercise: String
        var detail: String
        var text: String { exercise.isEmpty ? detail : "\(exercise) · \(detail)" }
    }
    enum Phase {
        case idle, starting
        case listening(String)
        /// 正在收尾和理解
        case working(String)
        /// 可能听错了，先给用户看一眼
        case check(Proposal)
        case logged(Note)
        /// 回答问题，或做了不能撤销的事
        case answer(Note)
        case failed(VoiceError)
    }

    private(set) var phase = Phase.idle
    /// 每记一次加一，训练页据此展开下一个动作
    private(set) var logCount = 0
    private(set) var lastEntry: WorkoutEntry?

    /// 规则听不懂时来判断想做什么；没有就直接提示没听懂
    @ObservationIgnored var assistant: VoiceAssistant? = VoiceAssistants.onDevice()
    /// 停顿多久算说完：已经听懂时短一些，话没说全时多等一会儿
    @ObservationIgnored var pauses = (complete: 1.4, partial: 3.0, silence: 7.0, longest: 25.0)

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private let source: SpeechSource
    @ObservationIgnored private let timer: RestTimer
    @ObservationIgnored private var undoable: (() -> Void)?
    /// 刚加的、接下来就要做的动作。做完一组之后就能从打勾时间看出来，不用再记着。
    @ObservationIgnored private var focus: (entry: WorkoutEntry, since: Date)?
    /// 这一轮用的动作名单，不用每听到几个字就重读一遍
    @ObservationIgnored private var interpreter: VoiceInterpreter?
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
            phase = .starting
            let interpreter = makeInterpreter(workout)
            self.interpreter = interpreter
            assistant?.prepare()
            // 必须先有实时活动，系统才允许在后台录音
            show(.init(phase: .listening, text: ""))
            await LiveActivityController.flush()
            try await source.start(hints: Self.hints(interpreter)) { [weak self] in self?.receive($0, round) }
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
        wait(interpreter?.rules(text).map { $0.needsCheck ? pauses.partial : pauses.complete } ?? pauses.partial, round)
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
        guard let action = await understand(texts) else {
            if round == self.round { fail(interpreter?.current == nil ? .noExercise : .notUnderstood(text)) }
            return
        }
        guard round == self.round, let runner else { return }
        if case .finishWorkout = action, runner.workout.completedSets.isEmpty { return fail(.nothingDone) }
        if action.needsCheck {
            let proposal = Proposal(action: action, note: runner.describe(action))
            phase = .check(proposal)
            source.close(.ask)
            show(.init(phase: .check, text: proposal.note.detail, exercise: proposal.note.exercise))
        } else {
            source.close(.go)
            perform(action)
        }
    }

    private func understand(_ texts: [String]) async -> VoiceAction? {
        guard let interpreter, let text = texts.first else { return nil }
        // 第一种写法有疑问时，看看其他写法有没有更合理的
        let ruled = texts.lazy.compactMap(interpreter.rules)
        if let action = ruled.first(where: { !$0.needsCheck }) ?? ruled.first { return action }
        guard let intent = await assistant?.intent(of: text) else { return nil }
        return interpreter.check(intent, text)
    }

    private func makeInterpreter(_ workout: Workout) -> VoiceInterpreter {
        VoiceInterpreter(workout: workout, current: current(in: workout), context: container!.mainContext)
    }

    private func current(in workout: Workout) -> WorkoutEntry? {
        if let focus, focus.entry.modelContext != nil, focus.entry.workout === workout, !(workout.completedSets.contains { ($0.completedAt ?? .distantPast) > focus.since }) { return focus.entry }
        return SpokenSetWriter.current(in: workout)
    }

    private var runner: VoiceActionRunner? {
        guard let workout, let context = container?.mainContext else { return nil }
        return VoiceActionRunner(workout: workout, context: context, timer: timer)
    }

    // MARK: - 做

    func confirm() {
        guard case .check(let proposal) = phase else { return }
        perform(proposal.action)
    }

    private func perform(_ action: VoiceAction) {
        if case .undo = action {
            guard undoable != nil else { return fail(.nothingToUndo) }
            undoable?()
            undoable = nil
        }
        let wasBusy = workout.flatMap(current(in:))?.sets?.contains { !$0.isCompleted } == true
        guard let runner, let outcome = runner.run(action) else { return fail(.changed) }
        switch action {
        case .undo, .history: break
        default: undoable = outcome.undo
        }
        if case .add(_, _, let startsNow, _) = action, let entry = outcome.entry, startsNow || !wasBusy { focus = (entry, Date()) }
        lastEntry = outcome.entry
        logCount += 1
        phase = outcome.undo == nil ? .answer(outcome.note) : .logged(outcome.note)
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        show(.init(phase: outcome.undo == nil ? .answer : .logged, text: outcome.note.detail, exercise: outcome.note.exercise))
    }

    func undo() {
        guard let undoable else { return }
        self.undoable = nil
        undoable()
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

    enum Reply { case done(Note), check(Proposal) }

    /// Siri 已经把话转成了文字。需要确认时由 Siri 问，用户同意后调用 confirm(_:)。
    func handle(_ text: String) async throws -> Reply {
        guard let workout else { throw VoiceError.noWorkout }
        interpreter = makeInterpreter(workout)
        guard let action = await understand([text]), let runner else { throw interpreter?.current == nil ? VoiceError.noExercise : .notUnderstood(text) }
        if case .finishWorkout = action, workout.completedSets.isEmpty { throw VoiceError.nothingDone }
        if action.needsCheck { return .check(Proposal(action: action, note: runner.describe(action))) }
        return .done(try confirm(action))
    }

    func confirm(_ action: VoiceAction) throws -> Note {
        perform(action)
        switch phase {
        case .logged(let note), .answer(let note): return note
        case .failed(let error): throw error
        default: throw VoiceError.changed
        }
    }

    // MARK: - 显示

    private func show(_ voice: RestActivityAttributes.Voice?) {
        guard let workout else { return }
        lastShown = Date()
        LiveActivityController.show(voice, for: workout, rest: timer.current)
    }

    /// 告诉系统可能会听到哪些词，动作名和「每边」这类说法才不容易听错。最多 100 个，训练里的动作排前面。
    private static func hints(_ interpreter: VoiceInterpreter) -> [String] {
        let phrases = ["公斤", "每边", "组", "八个", "十个", "再来一组", "跟刚才一样", "空杆", "热身", "力竭", "加一个动作", "kg", "reps", "each side", "same again"]   // l10n: 要听懂的说法
        let isChinese = SpeechLanguage.current.locale.language.languageCode == .chinese
        func names(_ all: [String]) -> [String] { all.filter { ($0.first?.isASCII == true) != isChinese } }
        let library = interpreter.library.sorted { $0.isFavorite && !$1.isFavorite }
        return Array((phrases + interpreter.workout.sortedEntries.flatMap { names($0.spokenNames) } + library.flatMap { names($0.spokenNames) }).prefix(100))
    }
}
