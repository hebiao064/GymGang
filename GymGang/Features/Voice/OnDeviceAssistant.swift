import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 规则听不懂时来判断想做什么。以后接服务器上的大模型也实现这个协议。
@MainActor
protocol VoiceAssistant {
    /// 开始录音时就准备，说完后能更快回答
    func prepare()
    /// 用不了或拿不准时返回 nil
    func intent(of text: String) async -> VoiceIntent?
    /// 没在训练时：从模板、训练日、页面里挑一个，或者说是哪个动作。用不了时返回 nil
    func pick(_ text: String, from menu: HomeMenu) async -> HomePick?
}
extension VoiceAssistant {
    func pick(_ text: String, from menu: HomeMenu) async -> HomePick? { nil }
}

enum VoiceAssistants {
    /// 手机自带的大模型：iOS 26 起、支持并打开了 Apple 智能的机型才有。免费、离线，话不出手机。
    @MainActor static func onDevice() -> VoiceAssistant? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return OnDeviceAssistant() }
        #endif
        return nil
    }
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@MainActor
final class OnDeviceAssistant: VoiceAssistant {
    @Generable enum Kind: String { case logSets, addExercise, replaceExercise, removeExercise, addSets, setRest, extendRest, skipRest, undo, finishWorkout, askHistory, unknown }
    @Generable struct Answer {
        var action: Kind
        @Guide(description: "Exercise the user named, copied word for word, never translated. Empty if they named none") var exercise: String
        @Guide(description: "Only for replaceExercise: the new exercise, copied word for word, never translated. Empty otherwise") var newExercise: String
    }

    private var session: LanguageModelSession?

    func prepare() {
        guard SystemLanguageModel.default.isAvailable else { return }
        // 每句话用新的会话，上一句不影响这一句
        let session = LanguageModelSession(instructions: Self.instructions)
        session.prewarm()
        self.session = session
    }

    func intent(of text: String) async -> VoiceIntent? {
        if session == nil { prepare() }
        guard let session else { return nil }
        self.session = nil
        // 正常不到一秒。手机太忙时不能让用户一直等。
        let answer = Task { try await session.respond(to: "\"\(text.prefix(200))\"", generating: Answer.self, options: GenerationOptions(samplingMode: .greedy)).content }
        let timeout = Task { try await Task.sleep(for: .seconds(6)); answer.cancel() }
        defer { timeout.cancel() }
        guard let result = try? await answer.value, let kind = VoiceIntent.Kind(rawValue: result.action.rawValue) else { return nil }
        return VoiceIntent(kind: kind, exercise: result.exercise, newExercise: result.newExercise)
    }

    /// 只能从列出来的里面选，选不出就是 none，所以不会编出没有的模板
    func pick(_ text: String, from menu: HomeMenu) async -> HomePick? {
        guard SystemLanguageModel.default.isAvailable else { return nil }
        let free = tr("自由训练"), pages = VoiceHome.pages.map(\.name)
        var options: [(label: String, pick: HomePick)] = [("none of these", .init(kind: .none))]
        for name in menu.names.prefix(40) + [free] { options.append(("start \(name)", .init(kind: .start, name: name))) }
        for name in pages { options.append(("open \(name)", .init(kind: .open, name: name))) }
        options += [("start one exercise", .init(kind: .start)), ("ask last result", .init(kind: .last)), ("ask best result", .init(kind: .best))]
        let answer = DynamicGenerationSchema(name: "Answer", properties: [
            .init(name: "choice", schema: DynamicGenerationSchema(name: "Choice", anyOf: options.map(\.label))),
            .init(name: "exercise", description: "Exercise the user named, copied word for word. Empty if they named none", schema: DynamicGenerationSchema(type: String.self)),
        ])
        guard let schema = try? GenerationSchema(root: answer, dependencies: []) else { return nil }
        let prompt = "Choices:\n" + options.map(\.label).joined(separator: "\n") + "\n\nThe user said: \"\(text.prefix(200))\""
        let session = LanguageModelSession(instructions: Self.homeInstructions)
        let reply = Task { try await session.respond(to: prompt, schema: schema, options: GenerationOptions(samplingMode: .greedy)).content }
        let timeout = Task { try await Task.sleep(for: .seconds(6)); reply.cancel() }
        defer { timeout.cancel() }
        guard let content = try? await reply.value, let label = try? content.value(String.self, forProperty: "choice"), var pick = options.first(where: { $0.label == label })?.pick else { return nil }
        guard pick.name.isEmpty, pick.kind != .none else { return pick }
        // 动作名要是原话里有的，模型偶尔会编一个
        let said = (try? content.value(String.self, forProperty: "exercise")) ?? ""
        guard !said.isEmpty, ExerciseNames.key(text).contains(ExerciseNames.key(said)), let found = menu.interpreter.exerciseNamed(said), !found.isGuess else { return nil }
        pick.name = found.exercise.name
        return pick
    }

    /// 改了要重新测一遍。l10n: 给模型看的，不是界面文字
    private static let homeInstructions = """
        You help a gym app understand one sentence. No workout is running yet. The sentence is Chinese or English and comes from speech recognition, so characters may be wrong but sound alike.
        Pick the one choice the user is asking for right now. If the sentence is small talk, a complaint, about pain, weather, food, music, yesterday or tomorrow, or no choice clearly fits, pick "none of these". Do not force a match.
        """

    /// 改了例子要重新测一遍准确率。l10n: 给模型的例子，不是界面文字
    static let instructions = """
        You sort what a lifter says during a workout into one action. The speech is Chinese or English and may contain recognition mistakes. Another program reads the numbers, so ignore them.

        logSets: reports sets that are already done, usually weight and reps, with or without an exercise name
        addExercise: wants to add or start a new exercise
        replaceExercise: swap one exercise for another
        removeExercise: drop an exercise
        addSets: plan more sets of an exercise, not done yet
        setRest: rest should be a certain length
        extendRest: wants more rest time now
        skipRest: stop resting, start the next set now
        undo: the last entry was wrong, take it back
        finishWorkout: the whole workout is over
        askHistory: asks about past results
        unknown: anything else, such as weather or music

        Examples:
        "70公斤12个" -> logSets, "", ""
        "硬拉140公斤3个" -> logSets, "硬拉", ""
        "做了十个，重量一样" -> logSets, "", ""
        "加个划船" -> addExercise, "划船", ""
        "add face pulls, 3 sets of 15" -> addExercise, "face pulls", ""
        "把腿举换成哈克深蹲" -> replaceExercise, "腿举", "哈克深蹲"
        "replace dips with push ups" -> replaceExercise, "dips", "push ups"
        "不做卷腹了" -> removeExercise, "卷腹", ""
        "再加两组硬拉" -> addSets, "硬拉", ""
        "one more set of rows please, haven't done it yet" -> addSets, "rows", ""
        "每组歇三分钟" -> setRest, "", ""
        "再歇一会儿" -> extendRest, "", ""
        "I want to rest a bit longer" -> extendRest, "", ""
        "休息够了" -> skipRest, "", ""
        "let's go, no more rest" -> skipRest, "", ""
        "不对，删了刚才那条" -> undo, "", ""
        "练完了，结束训练" -> finishWorkout, "", ""
        "硬拉最好成绩是多少" -> askHistory, "硬拉", ""
        "how much did I row last week" -> askHistory, "row", ""
        "讲个笑话" -> unknown, "", ""
        """
}
#endif
