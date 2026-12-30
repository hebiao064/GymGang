import Foundation

/// 「这组是热身」「前两组是热身」「上一组改成递减」：只说这组是什么类型，没说重量和次数。
/// 整句都得听懂才算，多一个不认识的词就交给别人判断。
enum SpokenKind {
    /// 说的是哪几组
    enum Which: Equatable {
        /// 正要做的这组
        case now
        /// 刚做完的那组
        case last
        /// 第几组，从 1 数，热身组不算在里面
        case numbers([Int])
    }

    // l10n: 以下是要听懂的说法，不是界面文字。「热身」常听写成「热声」「热生」
    private static let kinds: [(SetKind, String)] = [
        (.warmup, #"热[身生声伸]|\bwarm(ed|ing)?[\s-]?ups?\b"#), (.drop, #"递减|\bdrop(?=\s+sets?\b)"#), (.failure, #"力竭(?=\s*组)|\bfailure(?=\s+sets?\b)"#),
        (.normal, #"(正式|普通)(?=\s*(组|的))|\b(working|work|normal|regular)(?=\s+sets?\b)"#),
    ]
    private static let number = #"(\d+|[一二两三四五六七八九十]+|one|two|three|four|five|six)"#
    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth"]
    private static let not = #"不是|不算|别算|\b(is|are|was|were)\s?n['’]?t\b|\bnot\b"#
    private static let last = #"(上一?|刚才那?一?|刚刚那?一?|刚做完?的?那?一?|刚才做的那?一?|前一)\s*组|\b(the\s+)?(last|previous)\s+(set|one)\b|\bthat\s+(set\s+|one\s+)?was\b"#
    private static let now = #"(现在|当前)?(这一?|下一?|接下来这?一?|现在这?一?)\s*组|\b(this|the|my)?\s*(current|next)\s+(set|one)\b|\bthis\s+(set|one)\b"#
    private static let filler = #"[好嗯那就把我要想都全也先请给帮了吧啊哦呢的是算当作成做为到用来改换设标记变回组一个]|\b(ok|okay|please|can|you|could|let['’]?s|make|mark|change|switch|turn|set|sets|call|count|it|that|this|these|those|they|is|are|was|were|be|as|to|into|a|an|the|my|and|just|actually|should|do|it['’]?s|that['’]?s)\b"#

    private static func has(_ pattern: String, _ text: String) -> Range<String.Index>? { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) }
    private static func remove(_ pattern: String, from text: inout String) -> Bool {
        let old = text
        text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        return text != old
    }

    static func read(_ said: String) -> (kind: SetKind, which: Which)? {
        var text = said
        let found = kinds.filter { has($0.1, text) != nil }
        guard found.count == 1, var kind = found.first?.0, remove(found[0].1, from: &text) else { return nil }
        if remove(not, from: &text) {
            // 「这组不是正式组」没说是什么
            guard kind != .normal else { return nil }
            kind = .normal
        }
        var which = Which.now
        if let numbers = numbered(&text) { which = .numbers(numbers) } else if remove(last, from: &text) { which = .last } else { _ = remove(now, from: &text) }
        _ = remove(filler, from: &text)
        return text.contains { $0.isLetter || $0.isNumber } ? nil : (kind, which)
    }

    /// 「第二组」「第一、二组」「前两组」，说到的都去掉
    private static func numbered(_ text: inout String) -> [Int]? {
        func value(_ text: Substring) -> Int? {
            let chars = Array(text.lowercased())
            guard let (n, end) = SpokenSetParser.number(chars, 0), end == chars.count, (1...20).contains(n) else { return nil }
            return Int(n)
        }
        func all(_ range: Range<String.Index>, in text: String) -> [Int] {
            var result: [Int] = [], rest = text[range]
            while let next = rest.range(of: number, options: [.regularExpression, .caseInsensitive]) {
                if let n = value(rest[next]) { result.append(n) }
                rest = rest[next.upperBound...]
            }
            return result
        }
        let and = #"\s*([、,，和跟]|and|\s)\s*"#
        if let range = has(#"(前面?|\bfirst\s+)\s*\#(number)\s*(组|sets?\b)"#, text), let n = all(range, in: text).first {
            text.removeSubrange(range)
            return Array(1...n)
        }
        if let range = has(#"第\s*\#(number)(\s*组)?(\#(and)第?\s*\#(number))*\s*组|\bsets?\s+\#(number)(\#(and)\#(number))*\b"#, text) {
            let numbers = all(range, in: text)
            guard !numbers.isEmpty else { return nil }
            text.removeSubrange(range)
            return numbers
        }
        if let i = ordinals.firstIndex(where: { has("\\b\($0)\\s+(set|one)\\b", text) != nil }) {
            _ = remove("\\b(the\\s+)?\(ordinals[i])\\s+(set|one)\\b", from: &text)
            return [i + 1]
        }
        return nil
    }

    /// 「加一组热身」「再加两组热身组」「加一组热身 40 公斤 10 个」：加几组，后面还说了什么
    static func added(_ said: String) -> (count: Int, rest: String)? {
        guard let head = has(#"^\s*((好|嗯|那|就|再|多|给我|帮我|我|想|要|先)[，,\s]*)*[加添补]\s*上?\s*(\#(number)\s*(组|个\s*组?)|个)?"#
            + #"|^\s*((ok|okay|please|can you|let['’]?s)[,\s]+)*add\s+((a|an|another|\#(number))\s+)?(more\s+)?"#, said) else { return nil }
        var rest = String(said[head.upperBound...]), count = 1
        guard let word = has(#"的?\s*(\#(kinds[0].1))\s*(组|sets?\b)?"#, rest) else { return nil }
        let phrase = String(said[head])
        // 「加 5 公斤热身」没说加几组，前面却有个数：说的是重量
        if has(#"组|个|\b(a|an|another|more)\b|\#(number)"#, phrase) == nil, rest[..<word.lowerBound].contains(where: { $0.isNumber }) || has(number, String(rest[..<word.lowerBound])) != nil { return nil }
        rest.replaceSubrange(word, with: " ")
        if let word = phrase.range(of: number, options: [.regularExpression, .caseInsensitive]), let (n, _) = SpokenSetParser.number(Array(phrase[word].lowercased()), 0) {
            guard (1...10).contains(n) else { return nil }
            count = Int(n)
        }
        // 「加两组热身，每组 40 公斤 10 个」：每组都一样，按一组听
        rest = rest.replacingOccurrences(of: #"^[\s，,、]*(每一?组|各|\beach(\s+set)?\b)"#, with: " ", options: [.regularExpression, .caseInsensitive])
        rest = rest.replacingOccurrences(of: #"[吧了的]\s*[。.!！\s]*$"#, with: "", options: .regularExpression)
        return (count, rest.contains { $0.isLetter || $0.isNumber } ? rest : "")
    }
}
