import Observation
import SwiftData
import UIKit

/// 语音助手的全过程：听 → 听懂 → 直接执行 → 几秒内可以撤销。相信用户说的话，不事先问。界面、锁屏按钮、控制中心和 Siri 都走这里。
@MainActor @Observable
final class VoiceLogger {
    static let shared: VoiceLogger = {
        #if DEBUG
        if ScriptedSpeech.line != nil { return VoiceLogger(source: ScriptedSpeech(), timer: .shared) }
        #endif
        return VoiceLogger(source: SpeechListener(), timer: .shared)
    }()

    /// 「杠铃卧推 · 80 kg × 8」
    struct Note {
        var exercise: String
        var detail: String
        /// 训练页里回一句整话：「第 3 组，记了 80 kg × 8」
        var reply = ""
        var text: String { exercise.isEmpty ? detail : "\(exercise) · \(detail)" }
    }
    enum Phase {
        case idle, starting
        case listening(String)
        /// 正在收尾和理解
        case working(String)
        /// 做好了，正在问要不要撤销
        case logged(Note)
        /// 回答问题，或者撤销好了
        case answer(Note)
        case failed(VoiceError)
    }

    private(set) var phase = Phase.idle
    /// 每记一次加一，训练页据此展开下一个动作
    private(set) var logCount = 0
    private(set) var lastEntry: WorkoutEntry?
    /// 这一轮听到的话
    private(set) var said = ""
    /// 连着几次没听懂。两次以后就不再劝人重说，改为提示点屏幕。
    private(set) var misses = 0
    /// 正开着的训练页
    @ObservationIgnored weak var openWorkout: Workout?
    /// 没在训练时说的话由界面来做：开始训练、打开哪一页
    @ObservationIgnored var home: ((HomeCommand) -> Void)?
    /// 总结页开着时，说的话交给它；返回回什么话
    @ObservationIgnored var page: ((String) -> Note?)?
    var isTraining: Bool { workout != nil && page == nil }

    /// 规则听不懂时来判断想做什么；没有就直接提示没听懂
    @ObservationIgnored var assistant: VoiceAssistant? = VoiceAssistants.onDevice()
    /// 停顿多久算说完：已经听懂时短一些，话没说全时多等一会儿；没有数字的多半是一句要求，不用等下半句
    @ObservationIgnored var pauses = (complete: 1.4, phrase: 2.0, partial: 3.0, silence: 7.0, longest: 25.0)
    /// 做完之后问几秒要不要撤销。过后还可以说「撤销」。
    @ObservationIgnored var undoSeconds: Double = {
        #if DEBUG
        let seconds = UserDefaults.standard.double(forKey: "undoSeconds")
        if seconds > 0 { return seconds }
        #endif
        return 3
    }()
    /// 旁白要先念完内容，3 秒来不及
    var undoWindow: Double { UIAccessibility.isVoiceOverRunning ? max(10, undoSeconds) : undoSeconds }

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private let source: SpeechSource
    @ObservationIgnored private let timer: RestTimer
    @ObservationIgnored private var undoable: (() -> Bool)?
    /// 过了撤销时间才做的事
    @ObservationIgnored private var pending: (() -> Void)?
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    /// 刚加的或在训练页上选中的、接下来就要做的动作。做完一组之后就能从打勾时间看出来，不用再记着。
    private var focus: (entry: WorkoutEntry, since: Date)?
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
        LiveActivityController.step = { [weak self] in self?.workout.flatMap(TrainingFlow.next).map { ($0.entry.title, TrainingFlow.position($0)) } }
        VoiceCommand.handler = { [weak self] in try await self?.run($0) }
    }

    /// 点了「结束」、正在看总结的不算在训练
    private var workout: Workout? { container?.mainContext.activeWorkout.flatMap { FinishFlow.shared.isFinishing($0) ? nil : $0 } }

    private func showSummary(_ workout: Workout) {
        TrainingKeyboard.hide()
        SetStopwatch.shared.cancel()
        timer.stop()
        FinishFlow.shared.begin(workout, at: Date())
        // 锁着屏说的：和离开总结页一样，十分钟没回来就算完成
        if UIApplication.shared.applicationState != .active { FinishFlow.shared.suspend() }
    }

    private func run(_ command: VoiceCommand) async throws {
        switch command {
        case .record: try await record()
        case .finish: await finish()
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
        // 还没真的结束训练就又开口，说明还要接着练
        closeUndoWindow()
        do {
            // 锁屏上没有训练就没有实时活动，录不了音
            guard workout != nil || (home != nil || page != nil) && UIApplication.shared.applicationState == .active else { throw VoiceError.noWorkout }
            phase = .starting
            said = ""
            let interpreter = makeInterpreter()
            self.interpreter = interpreter
            if workout != nil { assistant?.prepare() }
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
        said = text
        // 锁屏上不用逐字刷新
        if Date().timeIntervalSince(lastShown) > 0.4 { show(.init(phase: .listening, text: text)) }
        guard let interpreter else { return }
        if page != nil { return wait(pauses.phrase, round) }
        if interpreter.workout == nil { return wait(VoiceHome.understand(text, interpreter) == nil ? pauses.phrase : pauses.complete, round) }
        let action = interpreter.rules(text)
        wait(action.map { $0.isUnsure ? pauses.partial : pauses.complete } ?? (SpokenSetParser.hasNumber(text) ? pauses.partial : pauses.phrase), round)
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

    /// 不方便出声时点提示里的一句，和说出来一样
    func submit(_ text: String) async {
        source.close(nil)
        stopWaiting()
        closeUndoWindow()
        round += 1
        phase = .working(text)
        interpreter = makeInterpreter()
        await settle([text], round)
        await LiveActivityController.flush()
    }

    private func settle(_ texts: [String], _ round: Int) async {
        said = texts.first ?? said
        do {
            if let page {
                guard let text = texts.first else { throw VoiceError.silence }
                guard let note = page(text) else { throw VoiceError.notUnderstood(text) }
                source.close(.go)
                misses = 0
                logCount += 1
                phase = .answer(note)
                return
            }
            if let interpreter, interpreter.workout == nil { return try settleHome(texts, interpreter) }
            let action = try await understand(texts)
            guard round == self.round else { return }
            source.close(.go)
            perform(action)
        } catch {
            if round == self.round { fail(error as? VoiceError ?? .changed) }
        }
    }

    private func settleHome(_ texts: [String], _ interpreter: VoiceInterpreter) throws {
        guard let text = texts.first else { throw VoiceError.silence }
        guard let command = texts.lazy.compactMap({ VoiceHome.understand($0, interpreter) }).first else { throw VoiceError.notUnderstood(text) }
        source.close(.go)
        misses = 0
        logCount += 1
        if case .answer(let note) = command { phase = .answer(note) } else {
            dismiss()
            home?(command)
        }
    }

    private func understand(_ texts: [String]) async throws -> VoiceAction {
        guard let interpreter, let text = texts.first else { throw VoiceError.silence }
        // 第一种写法有疑问时，看看其他写法有没有更合理的
        let ruled = texts.lazy.compactMap { text in interpreter.rules(text).map { (action: $0, text: text) } }
        let best = ruled.first { !$0.action.isUnsure } ?? ruled.first
        if let best {
            guard interpreter.wantsSecondOpinion(best.action, best.text), let intent = await assistant?.intent(of: best.text) else { return best.action }
            return interpreter.secondOpinion(intent, best.text) ?? best.action
        }
        if let intent = await assistant?.intent(of: text), let action = interpreter.check(intent, text) { return action }
        throw interpreter.current == nil ? VoiceError.noExercise : .notUnderstood(text)
    }

    private func makeInterpreter() -> VoiceInterpreter {
        VoiceInterpreter(workout: workout, current: workout.flatMap(current(in:)), context: container!.mainContext)
    }

    /// 正在做的动作。训练页显示哪个，说话就记到哪个
    func current(in workout: Workout) -> WorkoutEntry? {
        if let entry = chosen(in: workout) { return entry }
        return SpokenSetWriter.current(in: workout)
    }
    /// 用户自己挑的动作；做完一组后就不再特殊
    func chosen(in workout: Workout) -> WorkoutEntry? {
        guard let focus, focus.entry.modelContext != nil, !focus.entry.isDeleted, focus.entry.workout === workout, !(workout.completedSets.contains { ($0.completedAt ?? .distantPast) > focus.since }) else { return nil }
        return focus.entry
    }
    func choose(_ entry: WorkoutEntry?) { focus = entry.map { ($0, Date()) } }

    private var runner: VoiceActionRunner? {
        guard let workout, let context = container?.mainContext else { return nil }
        return VoiceActionRunner(workout: workout, context: context, timer: timer)
    }

    // MARK: - 做

    private func perform(_ action: VoiceAction) {
        closeUndoWindow()
        if case .undo = action {
            guard let undoable else { return fail(.nothingToUndo) }
            self.undoable = nil
            guard undoable() else { return fail(.cannotUndo) }
        }
        if case .finishWorkout = action, workout?.completedSets.isEmpty == true { return fail(.nothingDone) }
        let shown = workout.flatMap(current(in:)), wasBusy = shown?.sets?.contains { !$0.isCompleted } == true
        guard let runner, var outcome = runner.run(action) else { return fail(.changed) }
        if let set = outcome.set, let entry = outcome.entry, case .log(let result, _) = action {
            let place = (entry === shown ? "" : entry.title) + TrainingFlow.title(set, in: entry)
            outcome.note.reply = result.sets.count > 1 ? tr("\(place)起，记了 \(outcome.note.detail)") : tr("\(place)，记了 \(outcome.note.detail)")
        }
        misses = 0
        if case .add(_, _, let startsNow, _) = action, let entry = outcome.entry, startsNow || !wasBusy { focus = (entry, Date()) }
        lastEntry = outcome.entry
        logCount += 1
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        guard let undo = outcome.undo else {
            phase = .answer(outcome.note)
            return show(.init(phase: .answer, text: outcome.note.detail, exercise: outcome.note.exercise))
        }
        undoable = undo
        pending = outcome.commit
        phase = .logged(outcome.note)
        show(.init(phase: .logged, text: outcome.note.detail, exercise: outcome.note.exercise, until: Date().addingTimeInterval(undoWindow)))
        openUndoWindow(outcome.note)
    }

    /// 锁屏上 App 随时会被挂起，这几秒要向系统申请
    private func openUndoWindow(_ note: Note) {
        let background = UIApplication.shared.beginBackgroundTask()
        undoTask = Task { [weak self, undoWindow] in
            try? await Task.sleep(for: .seconds(undoWindow))
            if !Task.isCancelled { self?.undoWindowPassed(note) }
            await LiveActivityController.flush()
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    private func undoWindowPassed(_ note: Note) {
        guard case .logged = phase else { return }
        phase = .idle
        if let pending {
            (self.pending, undoable) = (nil, nil)
            // 训练页开着就换成总结页，不能直接结束：它还在读要删掉的组
            if let workout, openWorkout === workout { showSummary(workout) } else { pending() }
        } else {
            // 休息时锁屏上还留着刚才记了什么，只是不再问
            show(timer.current == nil ? nil : .init(phase: .answer, text: note.detail, exercise: note.exercise))
        }
    }

    private func closeUndoWindow() {
        undoTask?.cancel()
        pending = nil
    }

    func undo() {
        guard let undoable else { return }
        self.undoable = nil
        if undoable() { dismiss() } else { fail(.cannotUndo) }
    }

    /// 停止听
    func cancel() {
        if case .idle = phase { return }
        source.close(nil)
        dismiss()
    }

    /// 收起提示，不影响已经记下的
    func dismiss() {
        round += 1
        stopWaiting()
        closeUndoWindow()
        phase = .idle
        show(nil)
    }

    private func fail(_ error: VoiceError) {
        round += 1
        stopWaiting()
        source.close(.ask)
        if case .notUnderstood = error { misses += 1 }
        phase = .failed(error)
        // 没有训练时没有可以显示的卡片
        show(.init(phase: .failed, text: error.message))
    }

    private func stopWaiting() {
        pauseTask?.cancel()
        limitTask?.cancel()
    }

    // MARK: - Siri

    /// Siri 已经把话转成了文字。返回做了什么。
    func handle(_ text: String) async throws -> Note {
        guard workout != nil else { throw VoiceError.noWorkout }
        interpreter = makeInterpreter()
        perform(try await understand([text]))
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
        return Array((phrases + (interpreter.workout?.sortedEntries ?? []).flatMap { names($0.spokenNames) } + library.flatMap { names($0.spokenNames) }).prefix(100))
    }
}
