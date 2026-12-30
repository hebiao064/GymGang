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
            // 模拟器里有没有本机模型不一定，`-noModel YES` 固定不用
            if UserDefaults.standard.bool(forKey: "noModel") { logger.assistant = nil }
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
        /// 训练页里回一句整话：「第 3 组，记了 80 kg × 8」
        var reply = ""
        /// 用户该知道的情况，例如没连上 Claude、这次由本机判断
        var warning: String?
        /// 只是填好了，还没做
        var isFilled = false
        var text: String { exercise.isEmpty ? detail : "\(exercise) · \(detail)" }
        var answer: String { reply.isEmpty ? text : reply }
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
        /// 列出新建或要改的模板，等用户看过再存
        case template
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
    /// 没在训练时拿不准：能点的几个。问「开始「练背日」？」和没听懂时都有
    private(set) var choices: [HomeChoice] = []
    /// 没在训练时问的话，边等回答边显示
    private(set) var homeQuestion: String?
    /// 没连上云端之类的，跟在回话前面
    private(set) var homeNote: String?
    /// 要先问能不能把模板名也发给这一家
    private(set) var consent: VoiceProvider?
    /// 正在新建或修改的模板。存好或者不要了才清掉
    private(set) var draft: TemplateDraft?
    /// 没录上音之类的
    private(set) var draftProblem: String?
    /// 正开着的训练页
    @ObservationIgnored weak var openWorkout: Workout?
    /// 没在训练时说的话由界面来做：开始训练、打开哪一页
    @ObservationIgnored var home: ((HomeCommand) -> Void)?
    /// 总结页开着时，说的话交给它；返回回什么话
    @ObservationIgnored var page: ((String) -> Note?)?
    /// 那一页里可以说什么，点一下也行
    @ObservationIgnored var pageExamples: [String] = []
    var isTraining: Bool { workout != nil && page == nil }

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
    @ObservationIgnored private var undoable: (() -> VoiceUndo)?
    /// 过了撤销时间才做的事
    @ObservationIgnored private var pending: (() -> Void)?
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    /// 等用户确认时，今天的训练已经改好的部分
    @ObservationIgnored private(set) var doneToday: Note?
    /// 刚问了什么。用户接着说的话要和上一句合起来理解。
    @ObservationIgnored private var asked: (said: String, question: String, at: Date)?
    /// 刚加的或在训练页上选中的、接下来就要做的动作。做完一组之后就能从打勾时间看出来，不用再记着。
    private var focus: (entry: WorkoutEntry, since: Date)?
    /// 刚按说的填好、还没做的那组
    @ObservationIgnored private var filled: (set: SetEntry, at: Date)?
    /// 这一轮用的动作名单，不用每听到几个字就重读一遍
    @ObservationIgnored private var interpreter: VoiceInterpreter?
    /// 没在训练时能选的模板、训练日，也是一轮一份
    @ObservationIgnored private var menu: HomeMenu?
    /// 问完自己再听一次，直接说「对」就行，不用再点话筒。旁白要念问题，会被录进去，所以不听
    @ObservationIgnored var listensForAnswer = true
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var lastShown = Date.distantPast
    /// 每次重新开始都换一个号，上一次还没走完的步骤就不再生效
    @ObservationIgnored private var round = 0
    /// 上一次记上是什么时候
    @ObservationIgnored private var loggedAt = Date.distantPast
    /// 麦克风正在打开，这时不能再开一次
    @ObservationIgnored private var isOpening = false
    /// 这一轮已经放宽了最多听多久
    @ObservationIgnored private var isLong = false

    init(source: SpeechSource, timer: RestTimer) {
        self.source = source
        self.timer = timer
    }

    func activate(_ container: ModelContainer) {
        self.container = container
        LiveActivityController.step = { [weak self] in self?.workout.flatMap(TrainingFlow.status) }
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
        // 锁屏上「撤销」出现在「确定」的位置，连点两下不能把刚记的又撤掉
        case .undo: if Date().timeIntervalSince(loggedAt) > 0.8 { undo() }
        }
        await LiveActivityController.flush()
    }

    // MARK: - 听

    /// 再按一次等于「确定」。isAnswer：刚问完，自己接着听
    func record(isAnswer: Bool = false) async throws {
        switch phase {
        case .listening: return await finish()
        case .starting, .working: return
        default: if isOpening { return }
        }
        isOpening = true
        defer { isOpening = false }
        round += 1
        isLong = false
        let round = round
        // 还没真的结束训练就又开口，说明还要接着练
        let isAnswering = if case .confirm = phase { true } else { false }
        if !isAnswering { closeUndoWindow() }
        do {
            // 锁屏上没有训练就没有实时活动，录不了音
            guard workout != nil || (home != nil || page != nil) && UIApplication.shared.applicationState == .active else { throw VoiceError.noWorkout }
            phase = .starting
            if homeQuestion == nil { forgetHome(); said = "" }
            // 开麦克风要占住主线程一会儿，先让对话框出来
            if UIApplication.shared.applicationState == .active {
                await nextFrame()
                guard round == self.round else { return }
            }
            let interpreter = makeInterpreter()
            self.interpreter = interpreter
            menu = workout == nil && page == nil ? HomeMenu(interpreter) : nil
            // 连接放久了会断，趁说话的时候先接通
            if let cloud = cloud() { if workout != nil || page == nil && cloud.provider.sendsHome == true { cloud.warmUp() } } else if workout != nil { assistant?.prepare() }
            // 必须先有实时活动，系统才允许在后台录音
            show(.init(phase: .listening, text: ""))
            await LiveActivityController.flush()
            try await source.start(hints: Self.hints(interpreter, menu, isDrafting: draft != nil)) { [weak self] in self?.receive($0, round) }
            // 麦克风还没打开完就点了取消，要马上关掉，不能在背后继续录
            guard round == self.round else { return source.close(nil) }
            if case .starting = phase { phase = .listening("") }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            wait(pauses.silence, round)
            limit(pauses.longest, round)
        } catch {
            guard round == self.round else { return }
            let error = error as? VoiceError ?? .microphone
            // 自己接着听没听成，问题还在屏幕上，点就行
            if isAnswer { askAgain() } else { fail(error) }
            await LiveActivityController.flush()
            throw error
        }
    }

    private func receive(_ event: SpeechEvent, _ round: Int) {
        guard round == self.round else { return }
        if case .stopped(let error) = event, draft != nil { return showDraft(error?.message) }
        if case .stopped = event, homeQuestion != nil { return askAgain() }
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
        if menu != nil, draft != nil || TemplateTalk.mentionsTemplate(text) {
            // 一长串动作，25 秒说不完
            if !isLong { limit(pauses.longest * 2.4, round) }
            isLong = true
            return wait(draft == nil ? pauses.partial : TemplateTalk.isCommand(text) ? pauses.complete : pauses.phrase, round)
        }
        if let menu { return wait(isSettled(text, menu) ? pauses.complete : pauses.phrase, round) }
        let action = interpreter.rules(text)
        // 「下一个动作」后面可能还要说是哪个
        if case .next? = action { return wait(pauses.phrase, round) }
        wait(action.map { $0.isUnsure ? pauses.partial : pauses.complete } ?? (SpokenSetParser.hasNumber(text) ? pauses.partial : pauses.phrase), round)
    }

    /// 最多听多久
    private func limit(_ seconds: Double, _ round: Int) {
        limitTask?.cancel()
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, round == self?.round { self?.finishSoon() }
        }
    }

    private func wait(_ seconds: Double, _ round: Int) {
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, round == self?.round { self?.finishSoon() }
        }
    }

    /// 停顿够了，自己结束。要另开一个任务：finish 先停掉计时，如果就在计时的任务里，后面的请求一发出去就被取消，看着像没连上
    private func finishSoon() { Task { await finish() } }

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
        if change == nil { closeUndoWindow() }
        forgetHome()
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
            if let interpreter, interpreter.workout == nil { return try await settleHome(texts, interpreter, round) }
            let heard = try await understand(texts)
            guard round == self.round else { return }
            source.close(.go)
            perform(heard)
        } catch {
            guard round == self.round else { return }
            if error is CancellationError { return cancel() }
            // 等回答时没出声，问题接着留在屏幕上
            if homeQuestion != nil, error as? VoiceError == .silence { askAgain() } else { fail(error as? VoiceError ?? .changed) }
        }
    }

    // MARK: - 没在训练时

    /// 已经听明白了，不用再等下半句
    private func isSettled(_ text: String, _ menu: HomeMenu) -> Bool {
        if homeQuestion != nil { return if case .other = menu.answer(text, to: choices) { false } else { true } }
        return if case .sure? = menu.read(text) { !menu.isJustStart(text) } else { false }
    }

    private func settleHome(_ texts: [String], _ interpreter: VoiceInterpreter, _ round: Int) async throws {
        guard var text = texts.first else { throw VoiceError.silence }
        guard let menu = menu ?? HomeMenu(interpreter) else { throw VoiceError.notUnderstood(text) }
        if draft != nil { return await settleDraft(texts, interpreter, menu, round) }
        let isAnswer = homeQuestion != nil
        if isAnswer {
            switch menu.answer(text, to: choices) {
            case .pick(let choice): return carryOut(choice.command)
            case .no:
                source.close(nil)
                return dismiss()
            case .other(let rest): text = rest
            }
        }
        // 刚存好的模板，过了几秒也能说「撤销」
        if case .undo? = interpreter.plain(text), undoable != nil { return undo() }
        if let opening = TemplateTalk(interpreter: interpreter).opening(text, menu.allRoutines) { return try await openDraft(opening, texts, interpreter, menu, round) }
        // 长期计划要照着正在练的训练来听，没在训练时先不改，免得「以后卧推做 6 组」变成开始练卧推
        if VoiceHome.isAboutLater(text) { throw VoiceError.message(tr("用语音改长期计划，要在训练时说。现在可以到计划页修改")) }
        let texts = [text] + texts.dropFirst()
        var reading = menu.read(texts)
        if reading == nil {
            reading = try await askModel(text, menu, round)
            guard round == self.round, consent == nil else { return }
        }
        switch reading {
        case .sure(let command): carryOut(command)
        case .ask(let found): askHome(found, listens: !isAnswer)
        case nil where isAnswer: askAgain()
        case nil:
            choices = menu.nearest(texts)
            throw VoiceError.notUnderstood(text)
        }
    }

    /// 规则和读音都定不下来：选了 Claude 或 GPT 就问它，没选、没同意或没连上就问手机自带的
    private func askModel(_ text: String, _ menu: HomeMenu, _ round: Int) async throws -> HomeReading? {
        if let cloud = cloud() {
            guard let isAllowed = cloud.provider.sendsHome else {
                askConsent(cloud.provider)
                return nil
            }
            if isAllowed {
                do {
                    let answer = try await cloud.answer(HomePrompt.request(text, menu))
                    guard let pick = try? JSONDecoder().decode(HomePick.self, from: Data(answer.utf8)) else { throw CloudError.badAnswer }
                    UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
                    return menu.check(pick)
                } catch {
                    guard round == self.round else { return nil }
                    homeNote = tr("\(try problem(error, cloud))，这次由本机判断")
                }
            }
        }
        guard !menu.refuses(text), let pick = await assistant?.pick(text, from: menu) else { return nil }
        return menu.check(pick)
    }

    private func carryOut(_ command: HomeCommand) {
        // 问的时候模板可能正好被删了
        if case .start(.routine(let routine)) = command, !routine.isAvailable { return fail(.changed) }
        if case .start(.day(let day)) = command, !day.isAvailable { return fail(.changed) }
        source.close(.go)
        misses = 0
        logCount += 1
        if case .answer(let note) = command {
            forgetHome()
            phase = .answer(note)
        } else {
            dismiss()
            home?(command)
        }
    }

    /// 点了下面的一个
    func pick(_ choice: HomeChoice) {
        stopWaiting()
        round += 1
        carryOut(choice.command)
    }

    /// 「开始「练背日」？」或者「是哪个？」
    private func askHome(_ found: [HomeChoice], listens: Bool) {
        stopWaiting()
        source.close(.ask)
        let question = found.count == 1 ? tr("开始「\(found[0].name)」？") : tr("听着都像，是哪个？")
        (choices, homeQuestion, phase) = (found, question, .question(question))
        UIAccessibility.post(notification: .announcement, argument: question)
        if listens { listenAgain() }
    }

    /// 自己再听一次，不用再点话筒
    private func listenAgain() {
        guard listensForAnswer, !UIAccessibility.isVoiceOverRunning else { return }
        let round = round
        Task { [weak self] in
            // 等提示音放完再开麦克风
            try? await Task.sleep(for: .seconds(CuePlayer.Tone.ask.duration + 0.3))
            guard let self, round == self.round, UIApplication.shared.applicationState == .active else { return }
            switch phase {
            case .question where homeQuestion != nil, .template: try? await record(isAnswer: true)
            default: break
            }
        }
    }

    /// 没等到能用的回答，问题和选项留在屏幕上
    private func askAgain() {
        if draft != nil { return showDraft() }
        guard let homeQuestion else { return dismiss() }
        round += 1
        stopWaiting()
        source.close(nil)
        phase = .question(homeQuestion)
    }

    private func askConsent(_ provider: VoiceProvider) {
        source.close(.ask)
        consent = provider
        phase = .question(VoiceProvider.homeQuestion(provider))
    }
    /// 同不同意都接着听懂刚才那句
    func allowHome(_ isAllowed: Bool) async {
        guard let consent else { return }
        consent.sendsHome = isAllowed
        await submit(said)
    }

    // MARK: - 新建和修改模板

    private func openDraft(_ opening: TemplateTalk.Opening, _ texts: [String], _ interpreter: VoiceInterpreter, _ menu: HomeMenu, _ round: Int) async throws {
        guard opening.routines.count < 2 else { throw VoiceError.message(tr("有几个模板听着差不多，说全名再试一次")) }
        guard let steps = await split(texts, opening.rest, interpreter, menu, round) else { return }
        var new = opening.routines.first.map { TemplateDraft($0, among: menu.allRoutines) } ?? TemplateDraft(name: opening.name, among: menu.allRoutines)
        new.apply(steps)
        if !new.isNew, !new.isChanged, new.doubts.isEmpty, new.missed.isEmpty, new.notes.isEmpty { throw VoiceError.message(tr("要改「\(trName(new.name))」的什么？可以说「\(trName(new.name))模板加上侧平举」")) }
        // 一个动作都没说，就一个一个加
        new.isBuilding = new.isNew && new.rows.isEmpty && new.doubts.isEmpty
        draft = new
        listDraft()
    }

    private func settleDraft(_ texts: [String], _ interpreter: VoiceInterpreter, _ menu: HomeMenu, _ round: Int) async {
        guard var draft, let text = texts.first else { return showDraft() }
        // 还没加动作就重新说了一遍
        if draft.isNew, draft.rows.isEmpty, let opening = TemplateTalk(interpreter: interpreter).opening(text, menu.allRoutines), opening.isNew {
            self.draft = nil
            do { return try await openDraft(opening, texts, interpreter, menu, round) } catch { return fail(error as? VoiceError ?? .changed) }
        }
        guard let steps = await split(texts, nil, interpreter, menu, round) else { return }
        let isDone = steps.contains { if case .done = $0 { true } else { false } }
        if steps.contains(where: { if case .cancel = $0 { true } else { false } }) || !draft.isBuilding && interpreter.answer(text) == false {
            source.close(nil)
            return dismiss()
        }
        if !draft.isBuilding, isDone && steps.count == 1 || interpreter.answer(text) == true { return saveDraft() }
        draft.apply(steps)
        if isDone, !draft.rows.isEmpty { draft.isBuilding = false }
        self.draft = draft
        listDraft()
    }

    /// 把一句话拆成几步：选了 Claude 或 GPT、又不是一两个词就能说清的，让它拆；连不上就由本机来。返回 nil：在问能不能发，或者已经不是这一轮了
    private func split(_ texts: [String], _ rest: String?, _ interpreter: VoiceInterpreter, _ menu: HomeMenu, _ round: Int) async -> [TemplateStep]? {
        let talk = TemplateTalk(interpreter: interpreter)
        homeNote = nil
        // 识别给了几种写法时，用听不懂的地方最少的
        let ways = (rest.map { [$0] } ?? []) + (rest == nil ? Array(texts.prefix(3)) : texts.dropFirst().prefix(2).compactMap { talk.opening($0, menu.allRoutines)?.rest })
        let all = ways.map { (text: $0, steps: talk.steps($0)) }
        guard let best = all.enumerated().min(by: { (TemplatePrompt.problems($0.element.steps), $0.offset) < (TemplatePrompt.problems($1.element.steps), $1.offset) })?.element else { return [] }
        guard TemplatePrompt.isWorthAsking(best.steps), let cloud = cloud() else { return best.steps }
        guard let isAllowed = cloud.provider.sendsHome else {
            askConsent(cloud.provider)
            return nil
        }
        guard isAllowed else { return best.steps }
        do {
            var steps = try TemplatePrompt.steps(try await cloud.answer(TemplatePrompt.request(best.text, menu)), said: best.text, talk)
            guard round == self.round else { return nil }
            UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
            // 改到一半提到的模板名不是要改名
            if rest == nil, !TemplateTalk.mentionsName(best.text) { steps.removeAll { if case .name = $0 { true } else { false } } }
            // 「加深蹲和腿举，好了」：「好了」不归它拆
            return steps.isEmpty ? best.steps : steps + best.steps.filter { switch $0 { case .done, .keepName: true; default: false } }
        } catch {
            guard round == self.round else { return nil }
            guard let problem = try? problem(error, cloud) else {
                cancel()
                return nil
            }
            homeNote = tr("\(problem)，这次由本机判断")
            return best.steps
        }
    }

    /// 听完一句，把现在的样子列出来。一个一个加的时候自己接着听
    private func listDraft() {
        guard let draft else { return }
        let isMissed = !draft.missed.isEmpty || !draft.doubts.isEmpty
        stopWaiting()
        source.close(isMissed ? .ask : .go)
        misses = 0
        logCount += 1
        draftProblem = nil
        phase = .template
        UIAccessibility.post(notification: .announcement, argument: ([draft.reply].compactMap { $0 } + [draft.summary]).joined(separator: tr("，")))
        if draft.isBuilding { listenAgain() }
    }

    private func showDraft(_ problem: String? = nil) {
        round += 1
        stopWaiting()
        source.close(nil)
        draftProblem = problem
        phase = .template
    }

    /// 在屏幕上改的：选动作、换名字、编辑页
    func edit(_ change: (inout TemplateDraft) -> Void) {
        guard var draft else { return }
        change(&draft)
        self.draft = draft
        if case .template = phase { return }
        showDraft()
    }

    /// 看过列表，点了「存好」
    func saveDraft() {
        guard let draft, draft.isReady, let context = container?.mainContext else { return showDraft() }
        closeUndoWindow()
        round += 1
        stopWaiting()
        guard let undo = draft.save(in: context) else {
            self.draft = nil
            return fail(.message(tr("模板已经变了，再说一次")))
        }
        source.close(.go)
        undoable = undo
        (self.draft, draftProblem) = (nil, nil)
        forgetHome()
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        logCount += 1
        home?(.open(.training))
        finish(Note(exercise: trName(draft.name), detail: draft.isNew ? tr("存好了，\(draft.rows.count) 个动作") : tr("模板改好了")), canUndo: true)
    }

    private func forgetHome() { (choices, homeQuestion, homeNote, consent) = ([], nil, nil, nil) }

    /// 听懂之后要做的事，按顺序
    private struct Heard {
        struct Step {
            enum What { case ready(VoiceAction), command(CloudCommand) }
            var what: What
            /// 说了做完才打勾、开始休息，不然只填好
            var isDone: Bool
        }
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
        // 问过一句时，两句话合起来看有没有说做完
        let whole = Self.whole(question, text)
        func isDone(_ said: String) -> Bool { interpreter.logsRightAway || SpokenDone.says(said) }
        func here() async throws -> [Heard.Step] {
            let action = try await understandHere(texts, interpreter)
            return [.init(what: .ready(action), isDone: isDone(whole))]
        }
        // 刚问过「哪个动作、多重」时，这句是回答，不一定指当前动作
        if question == nil {
            if !interpreter.logsRightAway, SpokenDone.saysNotYet(text) { throw VoiceError.nothingAsked(text) }
            if let action = interpreter.plain(text) { return Heard(text: text, steps: [.init(what: .ready(action), isDone: isDone(text))]) }
            if let both = interpreter.doneThenNext(text) { return Heard(text: text, steps: [.init(what: .ready(both.done), isDone: true), .init(what: .ready(both.next), isDone: false)]) }
        }
        guard let cloud = cloud() else { return Heard(text: text, steps: try await here()) }
        do {
            let commands = try await cloud.commands(prompt(interpreter.spelledOut(text), question, interpreter))
            UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
            return Heard(text: text, steps: zip(commands, interpreter.areDone(commands, in: whole)).map { .init(what: .command($0), isDone: $1) })
        } catch {
            // 连不上时改用本机，要让用户看得出来
            let problem = try problem(error, cloud)
            if question != nil { throw VoiceError.message(tr("\(problem)，请把整句话再说一次")) }
            do { return Heard(text: text, steps: try await here(), warning: tr("\(problem)，这次由本机判断")) } catch VoiceError.notUnderstood, VoiceError.needsCloud {
                throw VoiceError.message(tr("\(problem)，本机没听懂"))
            }
        }
    }

    /// 回答一个问题时，连上一句一起看
    private static func whole(_ earlier: CloudPrompt.Earlier?, _ text: String) -> String { [earlier?.said, text].compactMap { $0 }.joined(separator: ", ") }

    /// 没问成：留下原因，返回要说的话。自己取消的不是没连上，照原样抛出去
    private func problem(_ error: Error, _ cloud: CloudVoice) throws -> String {
        if error is CancellationError { throw error }
        let problem = (error as? CloudError ?? .badAnswer).message(cloud.provider)
        UserDefaults.standard.set(problem, forKey: Pref.voiceProblem)
        return problem
    }

    /// 刚问过的问题。隔太久就不是在回答它了。
    var question: CloudPrompt.Earlier? {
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

    private func makeInterpreter(logsRightAway: Bool = false) -> VoiceInterpreter {
        var interpreter = VoiceInterpreter(workout: workout, current: workout.flatMap(current(in:)), context: container!.mainContext)
        interpreter.logsRightAway = logsRightAway
        if !logsRightAway { interpreter.justFilled = justFilled }
        return interpreter
    }

    /// 填好之后还没做完它，也没做完别的
    private var justFilled: SetEntry? {
        guard let workout, let filled, filled.set.modelContext != nil, !filled.set.isDeleted, !filled.set.isCompleted, filled.set.entry?.workout === workout,
              !workout.completedSets.contains(where: { ($0.completedAt ?? .distantPast) > filled.at }) else { return nil }
        return filled.set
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
    func choose(_ entry: WorkoutEntry?, at date: Date = Date()) { focus = entry.map { ($0, date) } }
    /// 什么时候说的不轮着做了，在手表上说的也算
    var unpairedAt = Date.distantPast

    private var runner: VoiceActionRunner? {
        guard let workout, let context = container?.mainContext else { return nil }
        return VoiceActionRunner(workout: workout, context: context, timer: timer, current: current(in: workout))
    }

    // MARK: - 做

    private func perform(_ heard: Heard) {
        if let answer = heard.answer { return answer ? confirm() : decline() }
        closeUndoWindow()
        let earlier = question, whole = Self.whole(question, heard.text)
        (change, doneToday, asked) = (nil, nil, nil)
        guard !heard.steps.isEmpty else { return fail(.nothingAsked(heard.text)) }
        guard let workout, let context = container?.mainContext, let runner else { return fail(.noWorkout) }
        let shown = current(in: workout), focusBefore = focus, logsRightAway = interpreter?.logsRightAway == true, wasBusy = shown?.sets?.contains { !$0.isCompleted } == true
        var outcomes: [VoiceOutcome] = [], editor: PlanEditor?, added: WorkoutEntry?, lastUndo = undoable, didUndo = false, isPartly = false
        var resting = (rest: timer.current, at: Date()), lastFilled: SetEntry?
        do {
            for step in heard.steps {
                var action: VoiceAction
                switch step.what {
                case .ready(let ready): action = ready
                case .command(let command):
                    // 前一步可能换了动作，每一步都按最新的训练来找
                    let resolver = CloudResolver(interpreter: makeInterpreter(logsRightAway: logsRightAway), unit: unit, said: whole)
                    if command.kind.changesPlan {
                        if editor == nil {
                            guard let program = ProgramService.active(in: context) else { throw VoiceError.noProgram }
                            editor = PlanEditor(program, resolver: resolver, said: whole)
                        }
                        try editor!.apply(command)
                        continue
                    }
                    action = command.kind == .finish ? resolver.interpreter.finishing(heard.text) : try resolver.action(command)
                }
                if !step.isDone { action = try filling(action, whole) }
                if case .undo = action {
                    guard let undo = lastUndo else { throw VoiceError.nothingToUndo }
                    (lastUndo, undoable, didUndo) = (nil, nil, true)
                    switch undo() {
                    case .done: break
                    case .partly: isPartly = true
                    case .refused(let error): throw error
                    }
                    // 撤销过的不能再撤回来，这句话剩下的从这里算起
                    resting = (timer.current, Date())
                }
                if case .finishWorkout = action, workout.completedSets.isEmpty { throw VoiceError.nothingDone }
                guard var outcome = runner.run(action) else { throw VoiceError.changed }
                if case .undo = action, isPartly { outcome.note = Self.partlyUndone }
                if let set = outcome.set, let entry = outcome.entry, case .log(let result, _) = action {
                    let place = (entry === shown ? "" : entry.title) + TrainingFlow.title(set, in: entry)
                    outcome.note.reply = result.sets.count > 1 ? tr("\(place)起，记了 \(outcome.note.detail)") : tr("\(place)，记了 \(outcome.note.detail)")
                }
                if let set = outcome.set, let entry = outcome.entry, case .fill(let result, _) = action {
                    let place = TrainingFlow.title(set, in: entry)
                    func said(_ place: String) -> String {
                        outcome.isAdded ? tr("加了\(place)，\(outcome.note.detail)") : result.sets.count > 1 ? tr("\(place)起，改成 \(outcome.note.detail)") : tr("\(place)改成 \(outcome.note.detail)")
                    }
                    (outcome.note.reply, outcome.note.detail, outcome.note.isFilled) = (said((entry === shown ? "" : entry.title) + place), said(place), true)
                    lastFilled = set
                    // 说了别的动作的重量和次数，就是接下来要做它
                    if entry !== shown { added = entry }
                }
                outcomes.append(outcome)
                if case .add(_, _, let startsNow, _) = action, let entry = outcome.entry, startsNow || !wasBusy { added = entry }
                if case .next = action, let entry = outcome.entry { added = entry }
                // 正在休息时加了热身、换了类型，锁屏上写的「接下来」跟着换
                switch action {
                case .addWarmups, .setKind: if timer.current != nil, let step = TrainingFlow.next(in: workout) { timer.retitle(step.entry.title, next: TrainingFlow.position(step)) }
                default: break
                }
            }
        } catch {
            // 一句话里的几件事要么都做，要么都不做
            for outcome in outcomes.reversed() { _ = outcome.undo?() }
            if timer.current != resting.rest { timer.resume(resting.rest) }
            if let question = error as? VoiceQuestion { return ask(question.text, heard.text, earlier) }
            return fail(error as? VoiceError ?? .changed)
        }
        misses = 0
        if let added {
            focus = (added, Date())
            // 正在休息的话，锁屏和通知上写的「接下来」跟着换
            if let set = TrainingFlow.pending(added) { timer.retitle(added.title, next: TrainingFlow.position(.init(entry: added, set: set))) }
        }
        lastEntry = outcomes.last { $0.entry != nil }?.entry
        if let lastFilled { filled = (lastFilled, Date()) } else if outcomes.contains(where: { $0.undo != nil }) { filled = nil }
        logCount += 1
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        let undos = outcomes.compactMap(\.undo)
        // 只是问成绩时，之前那次还能撤销
        if !undos.isEmpty {
            let rest = RestChange(before: resting.rest, start: resting.at, after: timer.current, workout: workout, timer: timer)
            undoable = { [weak self] in
                // 那一场已经练完存好了，在新的一场里说「撤销」不能改到它
                guard workout.modelContext != nil, workout.endedAt == nil else { return .refused(.nothingToUndo) }
                let undone = VoiceUndo(undos.reversed().map { $0() })
                if case .refused = undone { return undone }
                rest.undo()
                // 换到了说的那个动作，撤销时回到原来的
                if let self, let added, focus?.entry === added { focus = focusBefore }
                return undone
            }
        } else if didUndo { undoable = nil }
        pending = outcomes.lazy.compactMap(\.commit).last
        let isFilled = outcomes.allSatisfy(\.note.isFilled)
        var note = outcomes.count == 1 ? outcomes[0].note : Note(exercise: "", detail: outcomes.map(\.note.text).joined(separator: tr("；", "separator")), reply: outcomes.map(\.note.answer).joined(separator: "\n"))
        (note.warning, note.isFilled) = (heard.warning, isFilled && !outcomes.isEmpty)
        if let change = editor?.change {
            self.change = change
            doneToday = outcomes.isEmpty ? nil : note
            phase = .confirm(change)
            return show(.init(phase: .confirm, text: change.summary, exercise: tr("改长期计划")))
        }
        guard !outcomes.isEmpty else { return fail(.message(tr("计划本来就是这样，没有改动"))) }
        finish(note, canUndo: !undos.isEmpty)
    }

    /// 没说做完：只填好，不打勾，不开始休息
    private func filling(_ action: VoiceAction, _ said: String) throws -> VoiceAction {
        switch action {
        case .log(let result, let entry):
            // 没说数，也不是跟刚才一样，没有可以填的
            guard SpokenSetParser.hasNumber(said) || interpreter?.saysAgain(said) == true else { throw VoiceError.nothingAsked(said) }
            return .fill(result, entry)
        case .logNew(let result, let exercise):
            var sets = result.sets
            if let kind = result.kind { for i in sets.indices { sets[i].kind = kind } }
            // 没说几组，就和手动加一样多
            if sets.count == 1, SpokenSetParser.setCount(said) == nil, let interpreter { sets = Array(repeating: sets[0], count: interpreter.defaultSets(exercise)) }
            return .add(exercise, plan: sets, startsNow: true, isGuess: false)
        case .add(let exercise, let plan, false, let isGuess) where interpreter?.saysAdd(said) == false:
            return .add(exercise, plan: plan, startsNow: true, isGuess: isGuess)
        default: return action
        }
    }

    /// 说一声做了什么，能撤销的再问几秒
    private func finish(_ note: Note, canUndo: Bool) {
        let text = [note.detail, note.warning].compactMap { $0 }.joined(separator: " · ")
        guard canUndo else {
            phase = .answer(note)
            return show(.init(phase: .answer, text: text, exercise: note.exercise))
        }
        phase = .logged(note)
        loggedAt = Date()
        show(.init(phase: .logged, text: text, exercise: note.exercise, until: Date().addingTimeInterval(undoWindow), isFilled: note.isFilled))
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
        undoable = { VoiceUndo([.init(undo())] + (earlier.map { [$0()] } ?? [])) }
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
            // 训练页开着就换成总结页，不能直接结束：它还在读要删掉的组
            if let workout, openWorkout === workout { showSummary(workout) } else { pending() }
        } else {
            // 休息时锁屏上还留着刚才记了什么，只是不再问
            show(timer.current == nil ? nil : .init(phase: .answer, text: note.detail, exercise: note.exercise, isFilled: note.isFilled))
        }
    }

    private func closeUndoWindow() {
        undoTask?.cancel()
        pending = nil
    }

    func undo() {
        guard let undoable else { return }
        self.undoable = nil
        switch undoable() {
        case .done: dismiss()
        case .partly:
            closeUndoWindow()
            finish(Self.partlyUndone, canUndo: false)
        case .refused(let error): fail(error)
        }
    }
    private static var partlyUndone: Note { .init(exercise: "", detail: tr("已撤销，后来做完或改过的没有动")) }

    /// 停止听
    func cancel() {
        if case .idle = phase { return }
        // 只是不说了，列好的模板还在
        if draft != nil { return showDraft() }
        // 不改计划，今天已经改好的留着
        if case .confirm = phase { return decline() }
        stop()
    }

    /// 训练结束或放弃时，不管说到哪一步都收起来
    func stop() {
        if case .idle = phase { return }
        source.close(nil)
        dismiss()
    }

    /// 收起提示，不影响已经记下的
    func dismiss() {
        round += 1
        stopWaiting()
        closeUndoWindow()
        (change, doneToday, asked) = (nil, nil, nil)
        (draft, draftProblem) = (nil, nil)
        forgetHome()
        phase = .idle
        show(nil)
    }

    private func fail(_ error: VoiceError) {
        if draft != nil { return showDraft(error == .silence ? nil : error.message) }
        round += 1
        stopWaiting()
        source.close(.ask)
        if case .notUnderstood = error { misses += 1 } else { choices = [] }
        (homeQuestion, consent) = (nil, nil)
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
        guard workout != nil else { throw VoiceError.noWorkout }
        // 明说了要记一组，不用再说做完
        interpreter = makeInterpreter(logsRightAway: true)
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

    /// 告诉系统可能会听到哪些词，动作名和「每边」这类说法才不容易听错。最多 100 个：训练中训练里的动作排前面，没在训练时模板和训练日的名字排前面。
    static func hints(_ interpreter: VoiceInterpreter, _ menu: HomeMenu?, isDrafting: Bool = false) -> [String] {
        let phrases = ["公斤", "每边", "组", "八个", "十个", "做完了", "完成", "再来一组", "跟刚才一样", "空杆", "热身", "力竭", "加一个动作", "kg", "reps", "done", "each side", "same again"]   // l10n: 要听懂的说法
        let isChinese = SpeechLanguage.current.locale.language.languageCode == .chinese
        func names(_ all: [String]) -> [String] { all.filter { ($0.first?.isASCII == true) != isChinese } }
        let library = interpreter.library.sorted { $0.isFavorite && !$1.isFavorite }.flatMap { names($0.spokenNames) }
        if let menu {
            var seen: Set<String> = []
            func unique(_ all: [String]) -> [String] { all.filter { !$0.isEmpty && seen.insert($0).inserted } }
            // 模板再多也给动作名留一些：模板里有的、收藏的在前
            let planned = menu.planned
            func rank(_ exercise: Exercise) -> Int { planned.contains(exercise.refKey) ? 0 : exercise.isFavorite ? 1 : 2 }
            let library = interpreter.library.map { ($0, rank($0)) }.sorted { $0.1 < $1.1 }.flatMap { names($0.0.spokenNames) }
            // 正在列模板的动作时，最可能说的是动作名
            if isDrafting { return Array(unique((isChinese ? ["好了", "存好", "去掉", "换成", "组", "公斤", "次"] : ["done", "save", "remove", "sets", "reps"]) + library).prefix(100)) }   // l10n: 要听懂的说法
            return Array((unique(menu.hints).prefix(68) + unique((isChinese ? ["自由训练", "新建模板", "模板加上"] : ["free workout", "new template"]) + library)).prefix(100))   // l10n: 要听懂的说法
        }
        return Array((phrases + (interpreter.workout?.sortedEntries ?? []).flatMap { names($0.spokenNames) } + library).prefix(100))
    }
}
