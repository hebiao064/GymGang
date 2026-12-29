import Foundation

/// 选了 Claude 或 GPT 时，请它把一长句拆成几步。只发这句话、模板和训练日的名字、动作名单；和训练中用的 CloudPrompt 各写各的
@MainActor
enum TemplatePrompt {
    private struct Reply: Decodable {
        struct Set: Decodable { var count = -1.0, weight = -1.0, unit = "none", perSide = false, reps = -1.0, seconds = -1.0, meters = -1.0 }
        struct Step: Decodable {
            enum Kind: String, Decodable, CaseIterable { case add, change, moreSets, remove, replace }
            var kind: Kind, exercise: String, to: String, sets: [Set], warmups: Double, rest: Double, said: String
            private enum CodingKeys: String, CodingKey { case kind = "do", exercise, to, sets, warmups, rest, said }
        }
        var name: String, steps: [Step], unknown: [String]
    }

    /// 听不懂和拿不准的有几处
    static func problems(_ steps: [TemplateStep]) -> Int { steps.count { switch $0 { case .missed, .unsure: true; default: false } } }

    /// 一次说一个动作、又都听懂了，本机就够了
    static func isWorthAsking(_ steps: [TemplateStep]) -> Bool {
        // 「每个都 4 组」要看现在的列表，它看不到
        if problems(steps) == 0, steps.contains(where: { if case .changeAll = $0 { true } else { false } }) { return false }
        return problems(steps) > 0 || steps.count { switch $0 { case .put, .change, .replace, .remove: true; default: false } } > 1
    }

    static func request(_ text: String, _ menu: HomeMenu) -> CloudRequest {
        CloudRequest(
            system: rules + "\n\n" + CloudPrompt.catalog(menu.interpreter.library),
            user: "已有的模板和训练日：\(menu.names.isEmpty ? "没有" : menu.names.joined(separator: "、"))\n\n用户说：\(text.prefix(800))",   // l10n: 给模型看的
            schema: schema, name: "template")
    }

    /// 动作要在动作库里，数字要是原话里说过的，不然不算
    static func steps(_ answer: String, said text: String, _ talk: TemplateTalk) throws -> [TemplateStep] {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(answer.utf8)) else { throw CloudError.badAnswer }
        var numbers: [Double] = []
        for token in SpokenSetParser.tokens(text) { if case .number(let n) = token { numbers.append(n) } }
        let mayCompute = text.range(of: #"片|半|杆|杠|自重|\b(plates?|half|bar|bodyweight)\b"#, options: [.regularExpression, .caseInsensitive]) != nil   // l10n: 要听懂的说法
        func isSaid(_ value: Double) -> Bool { value < 0 || numbers.contains { abs($0 - value) < 0.01 } }
        func find(_ name: String) -> Exercise? { talk.interpreter.library.first { $0.name.lowercased() == name.lowercased() || $0.displayName.lowercased() == name.lowercased() } }

        var steps: [TemplateStep] = []
        let spoken = ExerciseNames.key(text)
        if !reply.name.isEmpty, spoken.contains(ExerciseNames.key(reply.name)) { steps.append(.name(String(reply.name.prefix(30)))) }
        for step in reply.steps.prefix(30) {
            let rows = step.sets.prefix(20).map { set in
                CloudCommand.Row(weight: isSaid(set.weight) || mayCompute ? set.weight : -1, unit: set.unit, perSide: set.perSide, reps: isSaid(set.reps) ? set.reps : -1,
                                 // 「两分钟」会换成 120 秒
                                 seconds: isSaid(set.seconds) || isSaid(set.seconds / 60) || mayCompute ? set.seconds : -1, meters: isSaid(set.meters) || isSaid(set.meters / 1000) ? set.meters : -1)
            }
            let amount = TemplateStep.Amount.rows(rows, sets: step.sets.prefix(20).map { isSaid($0.count) ? Int(max(-1, min(99, $0.count))) : -1 },
                                                  warmups: isSaid(step.warmups) ? Int(max(-1, min(99, step.warmups))) : -1, rest: isSaid(step.rest) || isSaid(step.rest / 60) || mayCompute ? Int(max(-1, min(9999, step.rest))) : -1, isExtra: step.kind == .moreSets)
            guard let exercise = find(step.exercise) else {
                // 没说是哪个，指刚说到的
                if step.exercise.isEmpty, [.change, .moreSets].contains(step.kind) { steps.append(.change(nil, amount)); continue }
                let said = step.said.isEmpty ? step.exercise : step.said, options = talk.similar(to: said)
                if !said.isEmpty { steps.append(options.isEmpty ? .missed(said) : .unsure(said, options, amount)) }
                continue
            }
            switch step.kind {
            case .add, .change, .moreSets: steps.append(.put(exercise, amount))
            case .remove: steps.append(.remove(exercise))
            case .replace: steps.append(find(step.to).map { .replace(exercise, $0, amount) } ?? .missed(step.said.isEmpty ? step.to : step.said))
            }
        }
        return steps + reply.unknown.filter { !$0.isEmpty && spoken.contains(ExerciseNames.key($0)) }.prefix(5).map { .missed($0) }
    }

    // l10n: 给模型看的，不是界面文字
    private static let rules = #"""
        你是健身 App 的语音助手。用户在新建或修改一个训练模板，说了一段话，由语音识别转成文字，可能有错字、同音字，也可能没有标点。把它拆成一步一步，按说的先后写进 steps。

        do 只能是：
        - add：加一个动作。
        - change：改已经说过的动作的组数、重量、次数或休息。没说是哪个动作时 exercise 填空字符串。
        - moreSets：在原来的组数上再加几组，加几组写在 sets 第一项的 count 里。
        - remove：去掉一个动作。
        - replace：把 exercise 换成 to。

        每一步的其他字段：
        - exercise、to：一字不差地抄动作清单里「=」前面的名字。没有对得上的，exercise 填空字符串，做这一步的原话写进 unknown，不要写进 steps。
        - sets：每组都一样时只写一项，count 是组数；每组不一样时按顺序一项一项写。没说的数填 -1，不要自己补。
        - weight 照说的数写，不换算；unit 是说的单位：kg（公斤）、lb（磅）、jin（斤），没说填 none；说「每边」时 perSide 填 true。
        - seconds 是秒，meters 是米。
        - warmups：热身几组；rest：每组休息几秒。没说填 -1。
        - said：这一步的原话。

        其他：
        - name：用户说了模板叫什么才填，没说填空字符串。
        - unknown：没听懂的原话，一段一项。宁可写进这里，也不要猜一个动作。
        - 听错的字按读音猜：「我推」是「卧推」，「声蹲」是「深蹲」。
        """#   // l10n: 给模型看的

    private static let schema: String = {
        let number = #"{"type":"number"}"#, string = #"{"type":"string"}"#
        let set = #"{"type":"object","properties":{"count":\#(number),"weight":\#(number),"unit":{"type":"string","enum":["kg","lb","jin","none"]},"perSide":{"type":"boolean"},"reps":\#(number),"seconds":\#(number),"meters":\#(number)},"required":["count","weight","unit","perSide","reps","seconds","meters"],"additionalProperties":false}"#
        let kinds = Reply.Step.Kind.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let step = #"{"type":"object","properties":{"do":{"type":"string","enum":[\#(kinds)]},"exercise":\#(string),"to":\#(string),"sets":{"type":"array","items":\#(set)},"warmups":\#(number),"rest":\#(number),"said":\#(string)},"required":["do","exercise","to","sets","warmups","rest","said"],"additionalProperties":false}"#
        return #"{"type":"object","properties":{"name":\#(string),"steps":{"type":"array","items":\#(step)},"unknown":{"type":"array","items":\#(string)}},"required":["name","steps","unknown"],"additionalProperties":false}"#
    }()
}
