import Foundation

/// 关于模板的一句话拆成的一步。数字先不算，等知道是哪个动作（杠铃、哑铃、计时）再算
enum TemplateStep {
    /// 数字的来历：原话，或者云端拆好的
    enum Amount {
        case words(String), rows([CloudCommand.Row], sets: [Int], warmups: Int, rest: Int, isExtra: Bool)
        static var none: Amount { .words("") }
    }
    case name(String)
    /// 没有就加上；已经有了就照说的改
    case put(Exercise, Amount)
    /// nil：没说是哪个，指刚说到的那个
    case change(Exercise?, Amount)
    case changeAll(Amount)
    case remove(Exercise)
    /// 「卧推，去掉」：去掉前面说到的那个
    case removeLast
    case replace(Exercise, Exercise, Amount)
    /// 名字对不上，给几个像的
    case unsure(String, [Exercise], Amount)
    case missed(String)
    case keepName, done, cancel
}

/// 听懂「新建推日模板，卧推 5 组 60 公斤 8 次，再加上斜哑铃和侧平举」这类话。只拆句子、认名字，不碰数据库
@MainActor
struct TemplateTalk {
    let interpreter: VoiceInterpreter

    /// 要新建，或者要改哪个
    struct Opening {
        /// 空的：新建
        var routines: [Routine] = []
        /// 新模板的名字，没说就是空的
        var name = ""
        /// 去掉开头以后剩下的话
        var rest: String
        var isNew: Bool { routines.isEmpty }
    }

    // l10n: 以下是要听懂的说法，不是界面文字
    private enum Say {
        static let template = "模板"   // l10n: 要听懂的说法
        /// 前面有这些就不是要新建：「怎么新建模板」「我昨天新建的模板」
        static let notNew = #"没|不|别|怎么|为什么|如何|昨天|刚才|开始|开启|打开|看|练|用|\b(how|why|not|don'?t|can'?t|start|open|show|use)\b"#
        static let new = #"^(.{0,8}?)(新建|创建|建立|新增|新做|建|(?:做|弄|搞|存|加)(?=一?个))(?!的|了|过)\s*(?:一个|个)?\s*(?:新的|新)?(.*?)的?\s*(?:训练)?模板(.*)$"#
        static let newEnglish = #"^(.{0,24}?)\b(create|make|build|set up|add|new)\b((?:(?!\b(?:to|from|in)\b)[^,.;])*?)\b(?:template|routine)\b(.*)$"#
        static let called = #"^[\s，,]*(?:名字|名称|取名|起名)?(?:就)?(?:叫做?|名为|是)\s*|^[\s,]*(?:called|named|for)\s+"#
        static let nameFiller = #"^\s*(?:(?:一个|个|新的|新|叫做?|名叫|关于|专门|用来)\s*)+|\s*的$"#
        static let nameFillerEnglish = #"\b(?:me|a|an|the|my|new|called|named|for)\b"#
        /// 紧跟在「新建模板」后面、不是名字的话
        static let notName = #"^(里|包括|有|加|先|第|动作|放|要|就|然后|把|吧|with\b|and\b|please\b)"#
        /// 加、删、换、改名
        static let edit = #"加|添|去掉|删|拿掉|不要|换|改|\b(add|put|remove|delete|drop|take out|replace|swap|change|rename)\b"#
        static let joint = #"[，,。；;、！!？?\n]+|然后|接着|以及|还有|最后|再?加上(?!斜)|(?<=\S)(?=再(加|来|去掉|删))|(?<=\S)(?=去掉|删掉|删除)|和|跟|与|\bthen\b|\bfollowed by\b|\band\b|\bplus\b|\bafter that\b"#
        static let remove = #"去掉|删掉|删了|删除|删|拿掉|不要|不做|不练|\b(remove|delete|drop|take out|get rid of)\b"#
        static let replace = #"换成|换为|换做|替换成|替换为|改成|改为|\b(with|for|to)\b"#
        static let replaceVerb = #"换|改成|改为|\b(replace|swap|switch|change)\b"#
        static let all = #"全部|所有|每个(动作)?|都|\b(all|every exercise|everything)\b"#
        static let rename = #"^\s*(?:换个名字|改个名字|改名|名字|名称|模板)?[，,\s]*(?:改成|改为|改名|换成)?\s*(?:就)?叫(?:做|它)?\s*(.+)$|^\s*(?:名字|名称)\s*(?:改成|改为|换成|是)\s*(.+)$|^\s*改名(?:成|为|叫)?\s*(.+)$|^\s*(?:please\s+)?(?:rename (?:it|this)?\s*(?:to)?|call it|name it)\s+(.+)$"#
        static let keepName = #"^\s*(?:还|就|仍然)?(?:叫这个|用这个名字|同名|重名)(?:也|都)?(?:行|可以|没关系|吧)?\s*[。.!！]?\s*$|^\s*keep the name\s*[.!]?\s*$"#
        static let done = #"^\s*(?:嗯|好|ok|okay)?[，,\s]*(?:好了|完了|可以了|就这些|就这样|就这几个|没有了|没了|存好|存了|存吧|存|保存|存起来|存下来|(?:that'?s (?:it|all|everything))|all done|done|save(?: it)?|finished|looks good)(?:吧|了)?\s*[。.!！]?\s*$"#
        static let cancel = #"^\s*(?:算了|不建了|不要了|不存了|不改了|取消|不用了|cancel|never ?mind|forget it)\s*[。.!！]?\s*$"#
        /// 说动作之前的客套。「加上斜哑铃」是「加」和「上斜」
        static let lead = #"^\s*(?:(?:再|先|就|还|也|要|想|我|帮我|给我|给|把|将|请|嗯|呃|那|那个|第[一二三四五六七八九十\d]+个(?:动作)?(?:是|做)?|动作(?:有|是)?|里面(?:有)?|包括|放|安排|来|做|练|添加|加入|加上(?!斜)|加|一个|个|一下|please|add|put in|put|include|with|some|an?|the|also|do|i want|i'd like|let'?s)\s*)+"#
        /// 「首先是卧推」「主项卧推」
        static let opener = #"首先|其次|主项|主要|辅助|接下来|后面|收尾|开头|开始|今天|动作|正式|热身|每个|大概|组"#
        static let tail = #"(?:\s*(?:吧|啊|呀|呢|了|到|进去|进来|从|里|就行|就好|please|to|from|in|into))+\s*$"#
        static let rest = #"(?:组间)?(?:休息|歇)\s*(?:时间)?\s*(?:到|成|为|改成|是)?\s*([\d.一二两三四五六七八九十百半]+\s*个?(?:分钟|分|秒钟|秒)\s*半?)|\brest(?:ing)?\s+(?:for\s+)?((?:\d+|[a-z]+)\s+(?:seconds?|secs?|minutes?|mins?))|((?:\d+|[a-z]+)\s+(?:seconds?|secs?|minutes?|mins?))\s+(?:of\s+)?rest\b"#
        static let warmups = #"热身\s*(\S{1,3}?\s*组)|(\S{1,3}?\s*组)\s*热身|\b((?:\d+|[a-z]+))\s+warm[ -]?up\s+sets?\b"#
        /// 「加两组卧推」：在原来的组数上加
        static let extra = #"(?:再|多)?(?:加|添|多做)\s*[\d一二两三四五六七八九十]{1,3}\s*组|\badd\s+(?:\d+|[a-z]+)\s+(?:more\s+)?sets?\b"#
        static let hello = #"^\s*(?:嗯|呃|啊|哦|那个|这个|好|好的|对|是|我想|想|要|帮我|修改|改|编辑|调整|一下|ok|okay|um|uh|edit|change it)*\s*$"#
    }

    /// 动作名拿掉以后留个记号：「加腿举 4 组」是加这个动作，「加 4 组腿举」才是多做 4 组
    private static let gap = "\u{FFFC}"

    private static func range(_ pattern: String, _ text: String) -> Range<String.Index>? { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) }
    private static func removing(_ pattern: String, _ text: String, with new: String = "") -> String { text.replacingOccurrences(of: pattern, with: new, options: [.regularExpression, .caseInsensitive]) }
    /// 第一处匹配里的各个括号
    private static func groups(_ pattern: String, _ text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]), let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    // MARK: - 是不是在说模板

    /// 整句就是「好了」「存好」「不建了」，不用再等下半句
    static func isCommand(_ text: String) -> Bool { range(Say.done, text) != nil || range(Say.cancel, text) != nil }
    /// 提到了模板：多半是一长串，停顿时多等一会儿
    static func mentionsTemplate(_ text: String) -> Bool { range(#"模板|\b(template|routine)\b"#, spelled(text)) != nil }   // l10n: 要听懂的说法

    /// 说到了叫什么
    static func mentionsName(_ text: String) -> Bool { range(#"叫|名|\b(call|name|rename)\b"#, text) != nil }   // l10n: 要听懂的说法

    /// 「模版」「磨板」「心建」都按读音认
    static func spelled(_ text: String) -> String {
        let words = ExerciseNames.words(text)
        var result = text
        for (first, second) in zip(words, words.dropFirst()).reversed() where first.text.first?.isASCII == false && first.range.upperBound == second.range.lowerBound {
            let right = switch (first.key, second.key) {
            case ("mo", "ban"): "模板"   // l10n: 要听懂的说法
            case ("xin", "jian"): "新建"   // l10n: 要听懂的说法
            case ("chuang", "jian"): "创建"   // l10n: 要听懂的说法
            default: ""
            }
            if !right.isEmpty { result.replaceSubrange(first.range.lowerBound..<second.range.upperBound, with: right) }
        }
        return result
    }

    func opening(_ said: String, _ routines: [Routine]) -> Opening? {
        let text = Self.spelled(said)
        return creating(text) ?? editing(text, routines)
    }

    private func creating(_ text: String) -> Opening? {
        let isChinese = text.contains(Say.template)
        guard let parts = Self.groups(isChinese ? Say.new : Say.newEnglish, text), let lead = parts[1], Self.range(Say.notNew, lead) == nil, var name = parts[3], var after = parts[4] else { return nil }
        // 「新建一个卧推和飞鸟的模板」说的是动作
        if names(in: name).count > 1 { return Opening(rest: name + "，" + after) }   // l10n: 断句用的，不是界面文字
        name = clean(name)
        if let called = Self.range(Say.called, after) {
            let (chunk, more) = head(String(after[called.upperBound...]))
            if name.isEmpty { name = clean(chunk) }
            after = more
        } else if name.isEmpty, after.first?.isASCII != true || after.first == " " {
            // 「新建模板推日，卧推……」
            let (chunk, more) = head(after)
            if !chunk.isEmpty, chunk.count <= 8, chunk == clean(chunk), Self.range(Say.notName, chunk) == nil, !SpokenSetParser.hasNumber(chunk), names(in: chunk).isEmpty { (name, after) = (chunk, more) }
        }
        return Opening(name: name, rest: after)
    }

    /// 到第一个停顿为止
    private func head(_ text: String) -> (String, String) {
        let end = Self.range(#"[，,。；;、.!！?？\n]|\bwith\b"#, text)?.lowerBound ?? text.endIndex
        return (text[..<end].trimmingCharacters(in: .whitespaces), String(text[end...]))
    }

    private func clean(_ name: String) -> String {
        var name = Self.removing(Say.nameFiller, name)
        if name.first?.isASCII == true { name = Self.removing(#"\s+"#, Self.removing(Say.nameFillerEnglish, name, with: " "), with: " ") }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return String((name.first?.isLowercase == true ? name.prefix(1).uppercased() + name.dropFirst() : name).prefix(30))
    }

    /// 「推日模板加上侧平举」「把侧平举加到推日模板里」
    private func editing(_ text: String, _ routines: [Routine]) -> Opening? {
        guard Self.range(Say.edit, text) != nil, let found = HomeMenu.routines(in: text, routines) else { return nil }
        var before = String(text[..<found.range.lowerBound]), after = String(text[found.range.upperBound...])
        let word = Self.range(#"^\s*的?\s*(模板|template\b|routine\b)\s*(里面|里|中)?的?"#, after)
        if let word { after = String(after[word.upperBound...]) } else {
            // 没说「模板」的，名字要在开头，后面马上说加什么、去掉什么
            guard Self.removing(Say.lead, before).trimmingCharacters(in: .whitespaces).isEmpty, Self.range(#"^\s*(里面?)?\s*(再|也|还|把)?\s*("# + Say.edit + ")", after) != nil, Self.range(Say.notNew, before) == nil else { return nil }
        }
        guard word == nil || Self.range(Say.edit, before + after) != nil, Self.range(#"怎么|为什么|昨天|\b(how|why)\b"#, before) == nil else { return nil }
        if word == nil, !steps(after).contains(where: { if case .missed = $0 { false } else { true } }) { return nil }
        before = Self.removing(#"(给|从|在|\b(to|from|in|on)\b)\s*(我的?|the|my)?\s*$"#, before)
        return Opening(routines: found.routines, rest: before + "，" + after)   // l10n: 断句用的，不是界面文字
    }

    // MARK: - 拆句子

    private struct Named { var at: Range<Int>, exercise: Exercise, said: String, isLoose: Bool }

    /// 原话里一字不差的动作名，按先后
    private func names(in text: String) -> [Named] {
        var masked = text, found: [Named] = []
        while found.count < 20, let mention = interpreter.mention(in: masked), let exercise = mention.exercise, let range = masked.range(of: mention.said) {
            let start = masked.distance(from: masked.startIndex, to: range.lowerBound)
            found.append(.init(at: start..<(start + mention.said.count), exercise: exercise, said: mention.said, isLoose: mention.isLoose))
            // 占住位置，先后顺序才对
            masked.replaceSubrange(range, with: String(repeating: " ", count: mention.said.count))
        }
        return found.sorted { $0.at.lowerBound < $1.at.lowerBound }
    }

    func steps(_ said: String) -> [TemplateStep] {
        let text = Self.spelled(said)
        // 整句就是一个意思
        if Self.range(Say.cancel, text) != nil { return [.cancel] }
        if Self.range(Say.done, text) != nil { return [.done] }
        if Self.range(Say.keepName, text) != nil { return [.keepName] }
        var steps: [TemplateStep] = [], isRemoving = false
        for clause in clauses(text) { add(clause, to: &steps, &isRemoving) }
        return steps
    }

    private struct Clause { var text: String, names: [Named] }

    /// 在标点和「然后」「和」「再加」处断开，动作名里面不断
    private func clauses(_ text: String) -> [Clause] {
        let named = names(in: text), all = Array(text)
        var masked = all
        for one in named { for i in one.at { masked[i] = "　" } }   // l10n: 断句用的，不是界面文字
        let plain = String(masked)
        var cuts: [Range<Int>] = [], from = plain.startIndex
        while from < plain.endIndex, let hit = plain.range(of: Say.joint, options: [.regularExpression, .caseInsensitive], range: from..<plain.endIndex) {
            cuts.append(plain.distance(from: plain.startIndex, to: hit.lowerBound)..<plain.distance(from: plain.startIndex, to: hit.upperBound))
            from = hit.isEmpty ? plain.index(after: hit.upperBound) : hit.upperBound
        }
        var result: [Clause] = [], start = 0
        for cut in cuts + [all.count..<all.count] {
            // 「加上」是动词，留给后半句
            let range = start..<cut.lowerBound
            let inside = named.filter { range.contains($0.at.lowerBound) }.map { Named(at: ($0.at.lowerBound - start)..<($0.at.upperBound - start), exercise: $0.exercise, said: $0.said, isLoose: $0.isLoose) }
            let piece = String(all[range])
            if piece.contains(where: { $0.isLetter || $0.isNumber }) { result.append(.init(text: piece, names: inside)) }
            start = cut.upperBound
        }
        return result
    }

    private func add(_ clause: Clause, to steps: inout [TemplateStep], _ isRemoving: inout Bool) {
        let text = clause.text, removes = Self.range(Say.remove, text) != nil
        // 「把卧推换成哑铃卧推」
        if let verb = Self.range(Say.replaceVerb, text), let to = text.range(of: Say.replace, options: [.regularExpression, .caseInsensitive], range: verb.lowerBound..<text.endIndex), !startsWithNumber(String(text[to.upperBound...])) {
            isRemoving = false
            let old = resolve(String(text[..<to.lowerBound]).replacingOccurrences(of: Say.replaceVerb, with: " ", options: [.regularExpression, .caseInsensitive])), new = resolve(String(text[to.upperBound...]))
            if case .found(let a, _)? = old, case .found(let b, let rest)? = new, a !== b { return steps.append(.replace(a, b, .words(rest))) }
        }
        if let name = Self.groups(Say.rename, text)?.dropFirst().compactMap({ $0 }).first, clause.names.isEmpty || Self.range("叫|名|name|call", text) != nil { return steps.append(.name(clean(name))) }   // l10n: 断句用的，不是界面文字
        if clause.names.isEmpty { return addUnnamed(text, to: &steps, &isRemoving, removes: removes) }

        // 一段话里连着说了几个：数字在名字后面，就从名字断开；在名字前面（「5 组卧推 4 组飞鸟」），就断在名字后面
        let all = Array(text), leads = SpokenSetParser.hasNumber(String(all[..<clause.names[0].at.lowerBound]))
        for (i, one) in clause.names.enumerated() {
            let isLast = i == clause.names.count - 1
            let from = i == 0 ? 0 : leads ? clause.names[i - 1].at.upperBound : one.at.lowerBound
            let to = isLast ? all.count : leads ? one.at.upperBound : clause.names[i + 1].at.lowerBound
            let words = String(all[from..<one.at.lowerBound]) + Self.gap + String(all[one.at.upperBound..<to])
            let hasNumber = SpokenSetParser.hasNumber(words)
            // 「去掉侧平举和飞鸟」：飞鸟也去掉
            if removes || isRemoving && !hasNumber && Self.range(#"加|添|\badd\b"#, words) == nil {
                isRemoving = true
                steps.append(.remove(one.exercise))
            } else {
                isRemoving = false
                // 「飞天卧推」不一定是卧推
                let odd = unknownPrefix(String(all[from..<one.at.lowerBound])), said = odd + one.said
                steps.append(one.isLoose || !odd.isEmpty ? .unsure(said, similar(to: said, first: one.exercise), .words(words.replacingOccurrences(of: odd + Self.gap, with: Self.gap))) : .put(one.exercise, .words(words)))
            }
        }
    }

    /// 紧挨着动作名前面、听不懂的几个字
    private func unknownPrefix(_ text: String) -> String {
        guard let last = text.last, last.isLetter, !last.isASCII else { return "" }
        let words = String(text.reversed().prefix { $0.isLetter && !$0.isASCII }.reversed())
        let bare = Self.removing(Say.lead, Self.removing(Say.opener, words)).trimmingCharacters(in: .whitespaces)
        return bare.count <= 6 && SpokenSetParser.hasUnknownWords(bare) && !SpokenSetParser.hasNumber(bare) ? bare : ""
    }

    /// 没有认出动作名的一段：只有数字、只有动词，或者名字说得不一样
    private func addUnnamed(_ text: String, to steps: inout [TemplateStep], _ isRemoving: inout Bool, removes: Bool) {
        if Self.range(Say.hello, text) != nil { return }
        if Self.range(Say.done, text) != nil { return steps.append(.done) }
        let bare = Self.removing(Say.tail, Self.removing(Say.lead, Self.removing(Say.remove, text, with: " "))).trimmingCharacters(in: .whitespaces)
        if bare.isEmpty {
            if removes { steps.append(.removeLast) }
            return
        }
        let isNumbers = SpokenSetParser.hasNumber(bare) && !SpokenSetParser.hasUnknownWords(Self.removing(Say.rest + "|" + Say.warmups + "|" + Say.all, bare, with: " "))
        if isNumbers {
            isRemoving = false
            if Self.range(Say.all, text) != nil { return steps.append(.changeAll(.words(text))) }
            // 「卧推，5 组，60 公斤」：数字跟着前面的动作
            switch steps.last {
            case .put(let exercise, .words(let words))?: steps[steps.count - 1] = .put(exercise, .words(words + "，" + text))   // l10n: 断句用的，不是界面文字
            case .replace(let old, let new, .words(let words))?: steps[steps.count - 1] = .replace(old, new, .words(words + "，" + text))   // l10n: 断句用的，不是界面文字
            case .unsure(let said, let options, .words(let words))?: steps[steps.count - 1] = .unsure(said, options, .words(words + "，" + text))   // l10n: 断句用的，不是界面文字
            case .change(let exercise, .words(let words))?: steps[steps.count - 1] = .change(exercise, .words(words + "，" + text))   // l10n: 断句用的，不是界面文字
            default: steps.append(.change(nil, .words(text)))
            }
            return
        }
        // 「加两组我推」的「加」刚才去掉了
        let isExtra = Self.range(Say.extra, text) != nil
        func amount(_ rest: String) -> TemplateStep.Amount { .words(isExtra ? (rest.contains("组") ? "加" : "add ") + rest.trimmingCharacters(in: .whitespaces) : rest) }   // l10n: 断句用的，不是界面文字
        switch resolve(bare) {
        case .found(let exercise, let rest)?:
            if removes || isRemoving && !SpokenSetParser.hasNumber(rest) {
                isRemoving = true
                steps.append(.remove(exercise))
            } else {
                isRemoving = false
                steps.append(.put(exercise, amount(rest)))
            }
        case .unsure(let said, let options, let rest)? where !removes && !isRemoving: steps.append(.unsure(said, options, amount(rest)))
        default: steps.append(.missed(text.trimmingCharacters(in: .whitespaces)))
        }
    }

    private func startsWithNumber(_ text: String) -> Bool {
        let chars = Array(text.drop { $0.isWhitespace })
        return SpokenSetParser.number(chars, 0) != nil || Self.range(#"^\s*(每边|每侧|自重|空杆|休息|热身|轻|重)"#, text) != nil
    }

    // MARK: - 名字

    private enum Found { case found(Exercise, String), unsure(String, [Exercise], String) }

    /// 一小段话里说的是哪个动作。名字对不上时，给几个像的让人选
    private func resolve(_ text: String) -> Found? {
        let text = Self.removing(Say.tail, Self.removing(Say.lead, text)).trimmingCharacters(in: .whitespaces)
        if let named = interpreter.mentionBySound(in: text), let exercise = named.exercise, !named.isLoose || named.isNear { return .found(exercise, named.rest) }
        // 名字是数字前面（或者后面）的那一段
        let said = nameOnly(text)
        guard !said.isEmpty else { return nil }
        let rest = text.replacingOccurrences(of: said, with: " ")
        if let named = interpreter.exerciseNamed(said), !named.isGuess { return .found(named.exercise, rest) }
        let options = similar(to: said)
        return options.isEmpty ? nil : .unsure(said, options, rest)
    }

    private func nameOnly(_ text: String) -> String {
        let pieces = text.split { $0.isNumber || $0.isPunctuation || "一二两三四五六七八九十百半".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }   // l10n: 要听懂的说法
        // 数字后面的「组」「公斤」「个」不是名字
        return pieces.map { Self.removing(#"^\s*(组|公斤|千克|斤|磅|个|次|下|秒|分钟|分|kg|kgs|kilos?|lbs?|pounds?|sets?|reps?|seconds?|minutes?)(的|of\b)?\s*"#, $0) }.first { $0.count >= 2 && SpokenSetParser.hasUnknownWords($0) } ?? ""
    }

    /// 最像的几个，最多三个
    func similar(to said: String, first: Exercise? = nil) -> [Exercise] {
        let soft = ExerciseNames.words(said).map(\.soft)
        let scored = interpreter.library.map { exercise in
            (exercise, exercise.spokenNames.map { name in max(ExerciseNames.similarity(said, name), 0.95 * ExerciseNames.likeness(soft, ExerciseNames.words(name).map(\.soft))) }.max() ?? 0)
        }.filter { $0.1 >= 0.5 }
        let best = scored.sorted { ($0.1, $0.0.isFavorite ? 1 : 0, -interpreter.order($0.0)) > ($1.1, $1.0.isFavorite ? 1 : 0, -interpreter.order($1.0)) }.map(\.0)
        return Array(((first.map { [$0] } ?? []) + best.filter { $0 !== first }).prefix(3))
    }

    // MARK: - 数字

    /// 一个动作说到的数。没说的留空
    struct Numbers {
        var parts: [SpokenSetParser.Said] = []
        var warmups: Int?, rest: Int?
        /// 「加两组」是在原来的上面加
        var isExtra = false
        var isEmpty: Bool { parts.isEmpty && warmups == nil && rest == nil }
        /// 听错的数不能存进去
        var isSane: Bool {
            parts.allSatisfy { part in
                (1...PlannedExercise.maxSets).contains(part.sets ?? 1) && (0...1000).contains(part.weightKg ?? 0) && (1...500).contains(part.reps ?? 1) && (1...86400).contains(part.seconds ?? 1) && (0...1_000_000).contains(part.meters ?? 0)
            } && parts.reduce(0) { $0 + ($1.sets ?? 1) } <= PlannedExercise.maxSets && (0...PlannedExercise.maxWarmups).contains(warmups ?? 0) && (0...1800).contains(rest ?? 0)
        }
    }

    static func numbers(_ amount: TemplateStep.Amount, for exercise: Exercise) -> Numbers {
        let context = SpokenSetWriter.context(mode: exercise.mode, equipment: exercise.equipment, planned: nil, last: nil)
        var numbers = Numbers()
        switch amount {
        case .rows(let rows, let sets, let warmups, let rest, let isExtra):
            (numbers.warmups, numbers.rest, numbers.isExtra) = (warmups >= 0 ? warmups : nil, rest >= 0 ? rest : nil, isExtra)
            numbers.parts = rows.enumerated().map { i, row in
                var part = SpokenSetParser.Said(sets: i < sets.count && sets[i] > 0 ? sets[i] : nil, reps: row.reps > 0 ? Int(row.reps) : nil, seconds: row.seconds > 0 ? Int(row.seconds) : nil, meters: row.meters > 0 ? row.meters : nil)
                if row.weight >= 0 {
                    let unit = WeightUnit(rawValue: row.unit) ?? context.unit, kg = unit.toKg(row.weight)
                    part.weightKg = row.perSide && !context.isHandheld ? kg * 2 + context.barKg : kg
                }
                return part
            }.filter { $0 != .init() }
        case .words(var words):
            words = spelled(words)
            if let hit = groups(Say.rest, words), let whole = hit[0], let time = hit.dropFirst().compactMap({ $0 }).first {
                numbers.rest = SpokenSetParser.parse(time, in: .init(mode: .duration))?.sets.first?.durationSeconds
                words = words.replacingOccurrences(of: whole, with: " ")
            }
            if let hit = groups(Say.warmups, words), let whole = hit[0], let count = hit.dropFirst().compactMap({ $0 }).first {
                numbers.warmups = SpokenSetParser.setCount(count.last?.isASCII == true ? count + " sets" : count)
                words = words.replacingOccurrences(of: whole, with: " ")
            }
            if let extra = range(Say.extra, words) {
                numbers.isExtra = true
                words = removing(#"再|多|加|添|做|\b(add|more)\b"#, String(words[extra])) + words[extra.upperBound...]
            }
            // 「加」紧挨着动作名是加这个动作，不是加重
            words = removing(#"(加上|加入|添加|加|\badd)\s*(?:一个|个|a|an|the|some)?\s*(?=\x{FFFC})"#, words).replacingOccurrences(of: gap, with: " ")
            numbers.parts = SpokenSetParser.said(words, in: context).filter { $0 != .init() }
        }
        // 计时的动作不看次数，记次数的不看时间
        for i in numbers.parts.indices {
            if exercise.mode.usesReps { (numbers.parts[i].seconds, numbers.parts[i].meters) = (nil, nil) } else { numbers.parts[i].reps = nil }
        }
        numbers.parts.removeAll { $0 == .init() }
        return numbers
    }
}

extension PlannedExercise {
    /// 只改说到的，没说的不动
    mutating func take(_ numbers: TemplateTalk.Numbers) {
        let warm = sets.filter { $0.kind == .warmup }
        var work = sets.filter { $0.kind != .warmup }
        if work.isEmpty { work = [PlannedSet()] }
        func changed(_ set: PlannedSet, _ said: SpokenSetParser.Said) -> PlannedSet {
            var set = set
            if let kg = said.weightKg { set.weightKg = kg }
            if let kg = said.changeKg { set.weightKg = max(0, set.weightKg + kg) }
            if let reps = said.reps { set.reps = reps }
            if let seconds = said.seconds { set.durationSeconds = seconds }
            if let meters = said.meters { set.distanceMeters = meters }
            return set
        }
        if numbers.parts.count == 1 {
            let said = numbers.parts[0], count = min(Self.maxSets, max(1, said.sets.map { numbers.isExtra ? work.count + $0 : $0 } ?? work.count))
            work = (0..<count).map { changed($0 < work.count ? work[$0] : work.last!, said) }
        } else if numbers.parts.count > 1 {
            // 一组一组说的：60 10 个，70 8 个
            var all: [PlannedSet] = []
            for said in numbers.parts { for _ in 0..<(said.sets ?? 1) { all.append(changed(all.count < work.count ? work[all.count] : work.last!, said)) } }
            work = Array(all.prefix(Self.maxSets))
        }
        sets = warm + work
        if let warmups = numbers.warmups { warmupSets = warmups }
        if let rest = numbers.rest { restSeconds = rest }
    }
}
