import Foundation

/// 原话里有没有「做完了」的意思。只说重量和次数，是在定正要做的那一组；说了做完才打勾、开始休息。
/// 只看原话，不问模型，所以由 Apple、Claude 还是 GPT 来听，结果都一样。拿不准的当成没做完：填错了改一下就行，记错了会乱掉成绩和休息。
enum SpokenDone {
    // l10n: 以下是要听懂的说法，不是界面文字。「做完」常听写成「坐完」「做玩」
    private static let verb = "[做作坐座练推拉蹲举跑划撑跳骑提干整]"
    private static let finish = "(\(verb)\\s*完|[做作坐座]\\s*[玩晚]|完成|搞定|打卡|打勾|打钩|勾上|拿下)"
    private static let number = #"([\d.]+|[零一二两三四五六七八九十百半]+)"#
    private static let edge = #"[^，,。.;；、！!？?\s]"#

    /// 说了这些就是做完了
    private static let done = [
        finish,
        // 做了、推起来了、做到了、做够了；做 10 个了
        "\(verb)\\s*(到|满|够|出|出来|起|起来)?\\s*了", "\(verb)\\s*\(number)\\s*(个|次|下|组|秒钟?|分钟|公里|米)\\s*了",
        "[刚][刚才]?\\s*\(verb)", "刚才|刚刚", "已经\\s*\(verb)", "力竭了", "这一?组\\s*(完|结束)了", #"(^|[，,。\s]|[个次下组磅斤秒])\s*完了"#,
        // 记一组、帮我记上。「记得」「忘记」不是
        "(?<![忘笔日])记(?![得错住忆性])", "算(上|一组|我?\(verb)?完)",
        #"\b(did|done|finished|completed|logged|recorded|managed|nailed|knocked out|banged out|cranked out|pushed|pressed|pulled|lifted|squatted|benched|curled|rowed|ran|that was|in the books|check it off|mark it|got|hit|made it|log|record)\b"#,
        #"\bcomplete\s*([.!,]|$)"#,
    ].joined(separator: "|")

    /// 带着「做完」这些字，意思却不是做完了：先去掉再看。「没做完，做了 8 个」去掉前一半，后一半还算
    private static let not = [
        // 做完了没
        "\(finish)\\s*了?\\s*(没有?|么|吗)",
        // 还没做完、先别记、不用打勾
        negative,
        // 准备做完、想把这组做完、开始做了、等我做完、快做完了、还差两个做完
        "(准备|打算|想要?|要|计划|争取|目标是?|马上|就要|即将|等我?|如果|要是|尽量|必须|(?<![觉记值懂舍])得|需要|试着|试试|开始)(\\s|去|来|再|把|先|就|能|会|我|一口气|一起|开始)*((这|那|它|下|上)?(一)?(组|个)?)?\\s*(\(finish)|\(verb)(到|满|够)?)\\s*了?",
        "快要?\\s*(\(finish)|完)(成)?\\s*了?", "(差|还差|还剩|剩)\(edge){0,5}?\(finish)",
        "(下一?组|下次|接下来|再|还要|还得)\(edge){0,4}?\(finish)(?!\(edge){0,6}了)",
        // 做完再说、做完这组就休息
        "\(finish)\\s*(这|那)?一?组?\\s*(之后|以后|后|再|才|就|的话|休息|歇)", "(休息|歇)\\s*完了?",
        // 跟刚才一样、比刚才重、刚才那个重量
        "(跟|和|与|比|像|照|按照?|同|还是|保持|维持|用)\\s*我?\\s*(刚刚|刚才)", "(刚刚|刚才)\\s*(的|那个|这个|那种)?\\s*(重量|次数|强度|一样|同样)",
        negativeEnglish,
        #"\b(going to|gonna|about to|want to|wanna|need to|have to|gotta|try(ing)? to|aim(ing)? (to|for)|plan(ning)? to|will|i'll|we'll|let me|let's|should|ready to|hope to|to be|almost|nearly|get)\s+(\w+\s+){0,2}?(done|finished|completed|complete|hit|did|got|get)\b"#,
        #"\b(when|once|until|till|after|before|if)\s+(i|i'm|i am|i've|it's|it is|we're|we)\s+(\w+\s+)?(done|finished|completed|complete|did|hit|got)\b"#,
        #"\b(same|like|as|what)\s+(as\s+|what\s+)?(i|we)\s+(just\s+)?(did|got|hit|pushed|pressed|pulled|lifted)\b"#,
        // got it 是「知道了」；I've got 35 on the bar 说的是装好了
        #"\bgot it\b"#, #"\b(i've|i have|we've) got\b"#, #"\bgot\b(?=.*\b(on the bar|on it|loaded|left|to go|set up)\b)"#, #"\brecord\b(?=\s+(is|was|for)\b)"#,
    ].joined(separator: "|")
    private static let negative = "(没有?|未|不要|不用|不算|别|甭)(?!忘)\(edge){0,4}?(\(finish)|\(verb)(到|满|够|完)?|完|勾|记|算|开始|休息)(上|到)?了?(?!过)"
    private static let negativeEnglish = #"\b(not|never|cannot|without|\w*n't)(\s+\w+){0,1}?\s+(done|finished|finish|completed|complete|did|do|got|get|hit|logged|log|recorded|record|started|start)\b"#

    /// 说的是后面的一组
    private static let next = #"下一?组|接下来|\bnext (set|one)\b"#
    /// 开头的「准备做」「下一组」「记一组」这类，去掉之后剩下的就是重量和次数
    private static let intent = #"准备|打算|想要?|我?要|计划|争取|马上|待会儿?|等会儿?|等下|开始|接下来|下一?组|这一?组|(帮我|给我)?记(录|上|下|一下)?\s*(一组)?|"#
        + #"\b(next (set|one)|this (set|one)|going to|gonna|about to|want to|wanna|ready to|let me|let's|i'll|i'm|i|(log|record)( a set)?( of)?|do|doing|try|aiming for)\b"#

    private static func plain(_ text: String) -> String { text.replacingOccurrences(of: "’", with: "'") }
    private static func has(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    private static func remove(_ pattern: String, _ text: String) -> String { text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive]) }

    /// 说了做完
    static func says(_ text: String) -> Bool { has(done, remove(not, plain(text))) }

    /// 整句就是「还没做完」「先别记」，没说别的：什么都不用做
    static func saysNotYet(_ text: String) -> Bool {
        let parts = clauses(text), negative = negative + "|" + negativeEnglish
        return !parts.isEmpty && !says(text) && parts.allSatisfy { has(negative, $0) && !SpokenSetParser.hasUnknownWords(remove(#"\b(yet|still|it|that)\b"#, remove(negative, $0))) }
    }

    /// 去掉「做完了」「准备做」这类，只留下说的内容
    static func core(_ text: String) -> String {
        remove(intent, remove("\(finish)\\s*了?|刚才|刚刚|已经|\(verb)\\s*了|\\b(just )?(did|done|finished|completed|got|hit|that was)\\b", remove(not, plain(text))))
    }

    /// 「35 磅 10 个做完了，下一组 40 磅」：前半句是做完的，后半句是后面的一组
    static func split(_ text: String) -> (done: String, next: String)? {
        let text = plain(text)
        guard let range = text.range(of: next, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let before = String(text[..<range.lowerBound]), after = String(text[range.lowerBound...])
        guard says(before), !says(after), SpokenSetParser.hasNumber(after) else { return nil }
        return (before, after)
    }

    /// 按标点和「然后」「下一组」断开。「62.5」里的点不算
    static func clauses(_ text: String) -> [String] {
        let marked = plain(text).replacingOccurrences(of: #"[，,。；;、！!？?\n]|\.(?!\d)|(?=然后|接着|下一?组|接下来|\bthen\b|\bnext set\b)"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        return marked.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 一句话里有几组成绩时逐件判断。starts 是每件从第几段开始；对不上原话的给 nil
    static func each(_ clauses: [String], starts: [Int?]) -> [Bool] {
        let all = clauses.joined(separator: "，")
        // 都做完了
        if has(#"(都|全部?)\s*(\#(verb))?\s*(完|搞定)|\b(both|all) (done|finished)\b"#, remove(not, all)) { return starts.map { _ in true } }
        let known = starts.compactMap { $0 }
        guard known.count == starts.count, zip(known, known.dropFirst()).allSatisfy(<) else { return starts.map { _ in says(all) && !has(next, all) } }
        return known.enumerated().map { i, start in
            // 「做完了，下一组 35 磅」：做完的不是 35 磅这组
            if has(next, clauses[start]), !says(clauses[start]) { return false }
            let from = i == 0 ? 0 : start, to = i + 1 < known.count ? known[i + 1] : clauses.count
            return says(clauses[from..<to].joined(separator: "，"))
        }
    }
}
