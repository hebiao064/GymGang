import Observation
import SwiftData
import UIKit

/// 语音助手的全过程：听 → 听懂 → 直接执行 → 几秒内可以撤销。相信用户说的话，今天的训练不事先问；长期计划影响以后很多次，先看改前改后再确认。
/// 界面、锁屏按钮、控制中心和 Siri 都走这里。
@MainActor @Observable
final class VoiceLogger {
    static let shared: VoiceLogger = {
        #if DEBUG
        if ScriptedSpeech.line != nil {
            let logger = VoiceLogger(source: ScriptedSpeech(), timer: .shared)
            if let reply = ScriptedCloud.reply { logger.cloud = { ScriptedCloud(reply: reply) } }
            return logger
        }
        #endif
        return VoiceLogger(source: SpeechListener(), timer: .shared)
    }()

    /// 「杠铃卧推 · 80 kg × 8」
    struct Note {
        var exercise: String
        var detail: String
        /// 用户该知道的情况，例如没连上 Claude、这次由本机判断
        var warning: String?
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
        /// 没把握，等用户再说一句
        case question(String)
        /// 长期计划改前改后，等用户确认
        case confirm(PlanChange)
        case failed(VoiceError)
    }

    private(set) var phase = Phase.idle
    /// 每记一次加一，训练页据此展开下一个动作
    private(set) var logCount = 0
    private(set) var lastEntry: WorkoutEntry?
    /// 说了结束训练而训练页开着：由训练页收起自己再结束，不然它还在读要删掉的组
    var finishRequest: Date?
    /// 正开着的训练页
    @ObservationIgnored weak var openWorkout: Workout?

    /// 用户选了 Claude 或 GPT 时，由它理解整句话
    @ObservationIgnored var cloud: () -> CloudVoice? = { CloudAPI.current() }
    /// 不用云端时，规则听不懂的由手机自带的模型判断想做什么；没有就直接提示没听懂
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
    /// 等用户确认时，今天的训练已经改好的部分
    @ObservationIgnored private var doneToday: Note?
    /// 刚问了什么。用户接着说的话要和上一句合起来理解。
    @ObservationIgnored private var asked: (said: String, question: String, at: Date)?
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
        let isAnswering = if case .confirm = phase { true } else { false }
        if !isAnswering { closeUndoWindow() }
        do {
            guard let workout else { throw VoiceError.noWorkout }
            phase = .starting
            let interpreter = makeInterpreter(workout)
            self.interpreter = interpreter
            if cloud() == nil { assistant?.prepare() }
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
        let action = interpreter?.rules(text)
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

    private func settle(_ texts: [String], _ round: Int) async {
        do {
            let heard = try await understand(texts)
            guard round == self.round else { return }
            source.close(.go)
            perform(heard)
        } catch {
            if round == self.round { fail(error as? VoiceError ?? .changed) }
        }
    }

    /// 听懂之后要做的事，按顺序
    private struct Heard {
        enum Step { case ready(VoiceAction), command(CloudCommand) }
        var text: String
        var steps: [Step]
        var warning: String?
        /// 回答「要不要这样改计划」
        var answer: Bool?
    }

    private func understand(_ texts: [String]) async throws -> Heard {
        guard let interpreter, let text = texts.first else { throw VoiceError.silence }
        if change != nil {
            var answer = interpreter.answer(text)
            // 只等着改计划时说「撤销」，就是不改
            if doneToday == nil, case .undo? = interpreter.plain(text) { answer = false }
            if let answer { return Heard(text: text, steps: [], answer: answer) }
            change = nil
        }
        let question = question
        // 刚问过「哪个动作、多重」时，这句是回答，不一定指当前动作
        if question == nil, let action = interpreter.plain(text) { return Heard(text: text, steps: [.ready(action)]) }
        guard let cloud = cloud() else { return Heard(text: text, steps: [.ready(try await understandHere(texts, interpreter))]) }
        do {
            let commands = try await cloud.commands(prompt(text, question, interpreter))
            UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
            return Heard(text: text, steps: commands.map { .command($0) })
        } catch {
            // 连不上时改用本机，要让用户看得出来
            let problem = (error as? CloudError ?? .offline).message(cloud.provider)
            UserDefaults.standard.set(problem, forKey: Pref.voiceProblem)
            if question != nil { throw VoiceError.message(tr("\(problem)，请把整句话再说一次")) }
            do { return Heard(text: text, steps: [.ready(try await understandHere(texts, interpreter))], warning: tr("\(problem)，这次由本机判断")) } catch VoiceError.notUnderstood, VoiceError.needsCloud {
                throw VoiceError.message(tr("\(problem)，本机没听懂"))
            }
        }
    }

    /// 刚问过的问题。隔太久就不是在回答它了。
    private var question: CloudPrompt.Earlier? {
        asked.flatMap { Date().timeIntervalSince($0.at) < 120 ? .init(said: $0.said, question: $0.question) : nil }
    }

    private func prompt(_ text: String, _ question: CloudPrompt.Earlier?, _ interpreter: VoiceInterpreter) -> CloudPrompt {
        CloudPrompt(text, earlier: question, interpreter: interpreter, program: container.flatMap { ProgramService.active(in: $0.mainContext) }, rest: timer.current, unit: unit)
    }

    private var unit: WeightUnit { UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg }

    /// 只靠规则和手机自带的模型
    func understandHere(_ texts: [String], _ interpreter: VoiceInterpreter) async throws -> VoiceAction {
        let text = texts[0]
        if interpreter.saysPlan(text) { throw VoiceError.needsCloud }
        // 第一种写法有疑问时，看看其他写法有没有更合理的
        let ruled = texts.lazy.compactMap { text in interpreter.rules(text).map { (action: $0, text: text) } }
        let best = ruled.first { !$0.action.isUnsure } ?? ruled.first
        if let best {
            guard interpreter.wantsSecondOpinion(best.action, best.text), let intent = await assistant?.intent(of: best.text) else { return best.action }
            // 多半是在跟别人说话，不能把里面的数字当成绩记下来
            if intent.kind == .unknown { throw VoiceError.notUnderstood(best.text) }
            return interpreter.secondOpinion(intent, best.text) ?? best.action
        }
        if let intent = await assistant?.intent(of: text), let action = interpreter.check(intent, text) { return action }
        throw interpreter.current == nil ? VoiceError.noExercise : .notUnderstood(text)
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

    private func perform(_ heard: Heard) {
        if let answer = heard.answer { return answer ? confirm() : decline() }
        closeUndoWindow()
        let earlier = question
        (change, doneToday, asked) = (nil, nil, nil)
        guard !heard.steps.isEmpty else { return fail(.nothingAsked(heard.text)) }
        guard let workout, let context = container?.mainContext, let runner else { return fail(.noWorkout) }
        let wasBusy = current(in: workout)?.sets?.contains { !$0.isCompleted } == true
        var outcomes: [VoiceOutcome] = [], editor: PlanEditor?, added: WorkoutEntry?, lastUndo = undoable, didUndo = false
        do {
            for step in heard.steps {
                let action: VoiceAction
                switch step {
                case .ready(let ready): action = ready
                case .command(let command):
                    // 前一步可能换了动作，每一步都按最新的训练来找
                    let resolver = CloudResolver(interpreter: makeInterpreter(workout), unit: unit)
                    if command.kind.changesPlan {
                        if editor == nil {
                            guard let program = ProgramService.active(in: context) else { throw VoiceError.noProgram }
                            editor = PlanEditor(program, resolver: resolver)
                        }
                        try editor!.apply(command)
                        continue
                    }
                    action = try resolver.action(command)
                }
                if case .undo = action {
                    guard let undo = lastUndo else { throw VoiceError.nothingToUndo }
                    (lastUndo, undoable, didUndo) = (nil, nil, true)
                    guard undo() else { throw VoiceError.cannotUndo }
                }
                if case .finishWorkout = action, workout.completedSets.isEmpty { throw VoiceError.nothingDone }
                guard let outcome = runner.run(action) else { throw VoiceError.changed }
                outcomes.append(outcome)
                if case .add(_, _, let startsNow, _) = action, let entry = outcome.entry, startsNow || !wasBusy { added = entry }
            }
        } catch {
            // 一句话里的几件事要么都做，要么都不做
            for outcome in outcomes.reversed() { _ = outcome.undo?() }
            if let question = error as? VoiceQuestion { return ask(question.text, heard.text, earlier) }
            return fail(error as? VoiceError ?? .changed)
        }
        if let added { focus = (added, Date()) }
        lastEntry = outcomes.last { $0.entry != nil }?.entry
        logCount += 1
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        let undos = outcomes.compactMap(\.undo)
        // 只是问成绩时，之前那次还能撤销
        if !undos.isEmpty { undoable = { undos.reversed().map { $0() }.allSatisfy { $0 } } } else if didUndo { undoable = nil }
        pending = outcomes.lazy.compactMap(\.commit).last
        var note = outcomes.count == 1 ? outcomes[0].note : Note(exercise: "", detail: outcomes.map(\.note.text).joined(separator: tr("；", "separator")))
        note.warning = heard.warning
        if let change = editor?.change {
            self.change = change
            doneToday = outcomes.isEmpty ? nil : note
            phase = .confirm(change)
            return show(.init(phase: .confirm, text: change.summary, exercise: tr("改长期计划")))
        }
        guard !outcomes.isEmpty else { return fail(.message(tr("计划本来就是这样，没有改动"))) }
        finish(note, canUndo: !undos.isEmpty)
    }

    /// 说一声做了什么，能撤销的再问几秒
    private func finish(_ note: Note, canUndo: Bool) {
        let text = [note.detail, note.warning].compactMap { $0 }.joined(separator: " · ")
        guard canUndo else {
            phase = .answer(note)
            return show(.init(phase: .answer, text: text, exercise: note.exercise))
        }
        phase = .logged(note)
        show(.init(phase: .logged, text: text, exercise: note.exercise, until: Date().addingTimeInterval(undoWindow)))
        openUndoWindow(note)
    }

    private func ask(_ question: String, _ said: String, _ earlier: CloudPrompt.Earlier?) {
        // 连着问两次时，前面说的也要记得
        let said = earlier.map { "\($0.said) / \(said)" } ?? said
        asked = (said, question, Date())
        phase = .question(question)
        show(.init(phase: .question, text: question))
    }

    // MARK: - 改长期计划

    /// 等着用户确认的改动
    @ObservationIgnored private(set) var change: PlanChange?

    func confirm() {
        guard let change, let context = container?.mainContext else { return }
        self.change = nil
        guard let undo = change.apply(in: context) else { return fail(.message(tr("计划已经变了，再说一次"))) }
        let earlier = doneToday == nil ? nil : undoable
        undoable = { [undo() , earlier?() ?? true].allSatisfy { $0 } }
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        logCount += 1
        finish(Note(exercise: change.program, detail: tr("改好了，以后 \(change.count) 次训练按新的来"), warning: doneToday?.warning), canUndo: true)
        doneToday = nil
    }

    /// 计划不改；今天已经改好的留着
    func decline() {
        change = nil
        guard let note = doneToday else { return dismiss() }
        doneToday = nil
        finish(note, canUndo: undoable != nil)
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
            if let workout, openWorkout === workout { finishRequest = Date() } else { pending() }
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
        // 不改计划，今天已经改好的留着
        if case .confirm = phase { return decline() }
        source.close(nil)
        dismiss()
    }

    /// 收起提示，不影响已经记下的
    func dismiss() {
        round += 1
        stopWaiting()
        closeUndoWindow()
        (change, doneToday, asked) = (nil, nil, nil)
        phase = .idle
        show(nil)
    }

    private func fail(_ error: VoiceError) {
        round += 1
        stopWaiting()
        source.close(.ask)
        phase = .failed(error)
        (change, doneToday) = (nil, nil)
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
        guard let workout else { throw VoiceError.noWorkout }
        interpreter = makeInterpreter(workout)
        perform(try await understand([text]))
        switch phase {
        case .logged(let note), .answer(let note): return note
        case .question(let question): throw VoiceQuestion(text: question)
        case .confirm(let change): throw VoiceError.message(tr("要改长期计划，请打开 App 确认。") + change.summary)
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
