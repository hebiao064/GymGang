import Foundation

/// 把「每边 20 做了 8 个」「四组都是 60 公斤 10 个」「225 for 5」这样的一句话变成一组或几组成绩。
/// 中英文混着说也认得，不依赖界面、数据库和网络。
enum SpokenSetParser {
    struct Context {
        var mode = TrackingMode.weightReps
        /// 没说单位时按这个算
        var unit = WeightUnit.kg
        /// 杠或器械本身的重量，说「每边」时要加上
        var barKg: Double = 0
        /// 哑铃和壶铃按单只记，「每边 20」就是 20
        var isHandheld = false
        /// 接下来要做的一组里预填的数值
        var planned: SetValues?
        /// 这个动作刚做完的一组
        var last: SetValues?
    }

    struct Result: Equatable {
        var sets: [SetValues]
        /// 说了「热身」「力竭」之类才有
        var kind: SetKind?
        /// 数字和平时差得远，或者漏说了次数：多等一会儿，或者换一种听写结果
        var isUnsure = false
        /// 拿不准只是因为没说次数，次数是按计划填的
        var guessesReps = false
    }

    /// 听不出重量、次数，也不是「再来一组」「做完了」时返回 nil
    static func parse(_ text: String, in context: Context) -> Result? {
        var builder = Builder(context: context)
        let (tokens, isOdd) = collapsePerSide(tokens(written(text, context.mode)), context)
        var result = builder.run(quantities(tokens, context))
        if isOdd {
            result?.isUnsure = true
            result?.guessesReps = false
        }
        return result
    }

    /// 模板里的一段话只说到了什么，没说的留空。重量已经换成公斤，「每边 20」也加上了杠
    struct Said: Equatable { var sets: Int?, weightKg: Double?, changeKg: Double?, reps: Int?, seconds: Int?, meters: Double? }

    /// 「4 组 60 公斤 8 次」是一段，「60 10 个，70 8 个」是两段
    static func said(_ text: String, in context: Context) -> [Said] {
        var builder = Builder(context: context)
        builder.collect(quantities(collapsePerSide(tokens(written(text, context.mode)), context).tokens, context))
        // 只说了几组
        if builder.current.count != nil { builder.items.append(builder.current) }
        return builder.items.map { .init(sets: $0.count, weightKg: $0.weight, changeKg: $0.change, reps: $0.reps, seconds: $0.duration, meters: $0.distance) }
    }

    /// 有没有提到重量或次数
    static func saysLoadOrReps(_ text: String) -> Bool {
        tokens(text).contains { [.word(.kg), .word(.jin), .word(.lb), .word(.reps), .word(.perSide), .word(.perSideAfter)].contains($0) }
    }

    /// 只有一个数，说的是几个，没说重量
    static func saysOnlyReps(_ text: String) -> Bool {
        let tokens = tokens(written(text, .weightReps)), numbers = tokens.filter { if case .number = $0 { true } else { false } }
        return numbers.count == 1 && tokens.contains(.word(.reps)) && !tokens.contains { unit($0) != nil || [.word(.perSide), .word(.perSideAfter), .word(.plates), .word(.bar), .word(.bodyweight)].contains($0) }
    }

    static func hasNumber(_ text: String) -> Bool { tokens(written(text, .weightReps)).contains { if case .number = $0 { true } else { false } } }

    enum Unit { case weight, reps, time, distance }
    /// 说到的一个数。没说单位的，说的是什么都有可能
    struct Number: Equatable { var value: Double, unit: Unit? }
    /// 改计划的一段话里说到的数，不算几组和星期几
    struct SaidNumbers: Equatable {
        /// 「加一组」前面的，说的是整个动作；没说加组时都在这里
        var all: [Number] = []
        /// 「加一组」后面的，说的是新加的组
        var added: [Number] = []
        /// 「加两组」里的 2。「做到 5 组」「5 组」是总数，不算
        var extraSets: Int?
    }

    static func saidNumbers(_ text: String) -> SaidNumbers {
        // l10n: 要听懂的说法。「多做两组」和「加两组」一个意思
        let text = text.replacingOccurrences(of: #"(周|星期|礼拜)\s*[\d一二三四五六]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"多(做|来|练|加)?(?=\s*[\d一两二三四五六七八九十]+\s*组)"#, with: "加", options: .regularExpression)
        let tokens = tokens(written(text, .weightReps))
        func isNumber(_ i: Int) -> Bool { tokens.indices.contains(i) ? { if case .number = tokens[i] { true } else { false } }() : false }
        var result = SaidNumbers()
        var split: Int?
        for i in tokens.indices where tokens[i] == .word(.sets) && split == nil {
            let count: Double = if i > 0, case .number(let n) = tokens[i - 1] { n } else { 1 }
            let before = isNumber(i - 1) ? i - 2 : i - 1
            if tokens.indices.contains(before), [.word(.plus), .word(.same)].contains(tokens[before]), (1...20).contains(count) { (result.extraSets, split) = (Int(count), i) }
        }
        for i in tokens.indices {
            guard case .number(let value) = tokens[i] else { continue }
            var unit: Unit?
            if tokens.indices.contains(i + 1), case .word(let word) = tokens[i + 1] {
                switch word {
                case .sets: continue
                case .kg, .jin, .lb: unit = .weight
                case .reps: unit = .reps
                case .seconds, .minutes: unit = .time
                case .km, .meters, .miles: unit = .distance
                default: break
                }
            }
            if let split, i > split { result.added.append(.init(value: value, unit: unit)) } else { result.all.append(.init(value: value, unit: unit)) }
        }
        return result
    }

    /// 有没有说成绩：重量、次数、几组，或者至少两个数
    static func saysWork(_ text: String) -> Bool {
        saysLoadOrReps(text) || setCount(text) != nil || tokens(text).filter { if case .number = $0 { true } else { false } }.count >= 2
    }

    /// 整句就是「80 公斤 8 个」或「8 个」，没有别的内容
    static func saysOnlyLoadAndReps(_ text: String) -> Bool { shape(text).map { ["nunr", "nun", "nr"].contains($0) } ?? false }

    /// 和上面一样，标点和「做」不算，只说了重量也行。allowsBare：「不对，35」这样没说单位的也算
    static func isOneSet(_ text: String, allowsBare: Bool = false) -> Bool {
        shape(text, skips: [.pause, .done, .toReps]).map { ["nunr", "nun", "nr", "nu"].contains($0) || allowsBare && $0 == "n" } ?? false
    }

    /// 数字、单位、次数依次是什么；有听不懂的词就是 nil
    private static func shape(_ text: String, skips: [Word] = []) -> String? {
        let (tokens, unknown) = scan(text)
        let rest = unknown.replacingOccurrences(of: filler, with: " ", options: [.regularExpression, .caseInsensitive])
        guard !rest.contains(where: \.isLetter) else { return nil }
        return tokens.map { token in
            switch token {
            case .number: "n"
            case .word(.kg), .word(.jin), .word(.lb): "u"
            case .word(.reps): "r"
            // 「热身 40 公斤 10 个」也是一组，类型另外读
            case .word(.warmup), .word(.drop), .word(.failure): ""
            case .word(let word) where skips.contains(word): ""
            default: "?"
            }
        }.joined()
    }

    /// 说到的数，不管是什么单位
    static func numbers(_ text: String) -> [Double] { tokens(written(text, .weightReps)).compactMap { if case .number(let n) = $0 { n } else { nil } } }

    /// 除了成绩和「我刚才做了」这类话，还有没有听不懂的词。可能是没认出来的动作名，不能装作没听见。
    static func hasUnknownWords(_ text: String) -> Bool {
        let rest = scan(text).unknown.replacingOccurrences(of: filler, with: " ", options: [.regularExpression, .caseInsensitive])
        return rest.split { !$0.isLetter }.contains { word in
            word.first!.isASCII ? word.count >= 3 : word.count >= 2 && !word.allSatisfy { "推拉蹲举练".contains($0) }
        }
    }

    private static let filler = #"比上|比刚才|一点|一直|有点|换成|换到|换了|我们|我|你|刚刚|刚才|刚|这|那|的|了|是|都|在|又|就|也|还|有|呢|啊|嗯|呃|哦|额|噢|哎|好|吧|吗|嘛|呀|完|得|地|过|今天|感觉|觉得|轻松|很|太|挺|比较|累|难|大概|差不多|左右|杠铃|哑铃|器械|重|力|现在|终于|应该|其实|只|全部|全|每|第|可以|结束|动作|正式|训练|帮|给|记录|记|写|来|再|到|从|把|休息|"#
        + #"\b(switched to|switch to|did|just|got|get|was|were|the|that|this|these|those|today|hit|pushed|pulled|lifted|okay|yeah|barbell|dumbbells?|machine|bar|pretty|easy|hard|heavy|light|felt|feels|about|around|each|per|all|weight|now|here|have|had|log|record|please|working|only|actually|rest|total|time|times|every|one|and|then|its|it's|for|with|from|they|them|some|more|round)\b"#

    /// 「加两组」「add another set」里的组数
    static func setCount(_ text: String) -> Int? {
        let tokens = tokens(text)
        guard let i = tokens.firstIndex(of: .word(.sets)) else { return nil }
        for token in tokens[..<i].reversed() { if case .number(let n) = token { return Int(n) } }
        return tokens[..<i].contains(.word(.same)) ? 1 : nil
    }

    // MARK: - 分词

    enum Word {
        case kg, jin, lb, reps, sets, seconds, minutes, km, meters, miles, half
        case perSide, perSideAfter, plates, same, done, plus, minus, and, times, toReps, toWeight, toCount
        case bar, bodyweight, warmup, drop, failure, rpe, reserve, reserveAfter, noise, pause, setMark
    }
    enum Token: Equatable { case number(Double), word(Word), weight(Double) }

    // l10n: 以下是要听懂的说法，不是界面文字
    private static let vocabulary: [(String, Word)] = {
        let groups: [(Word, String)] = [
            (.kg, "公斤|千克|kg|kgs|kilo|kilos|kilogram|kilograms"), (.jin, "斤|市斤"), (.lb, "磅|lb|lbs|pound|pounds"),
            (.reps, "个|次|下|rep|reps|wrap|wraps|raps"), (.sets, "组|set|sets"),
            (.seconds, "秒|秒钟|second|seconds|sec|secs"), (.minutes, "分|分钟|minute|minutes|min|mins"),
            (.km, "公里|千米|km|kilometer|kilometers|kilometre|kilometres"), (.meters, "米|meter|meters|metre|metres"), (.miles, "英里|mile|miles"),
            (.half, "半|and a half"),
            (.perSide, "每边|每侧|每一边|每一侧|一边|一侧|单边|单侧|两边|两侧|两边各|两侧各|左右各|两边都是|两边各是"),
            (.perSideAfter, "each side|per side|a side|on each side|either side|both sides|on both sides"),
            (.plates, "片|plate|plates"),
            (.same, "一样|同样|相同|照旧|不变|再来|再做|same|same again|again|another|one more"),
            (.done, "做完|做完了|完成|搞定|打卡|done|finished|complete|completed"),
            (.plus, "加|加了|加重|加重了|重了|多了|+|plus|add|added|up"), (.minus, "减|减了|减重|轻了|少了|minus|down"), (.and, "和|and"),
            (.times, "x|×|*|乘|乘以|by"), (.toReps, "做|做了|次数|for|of"), (.toWeight, "用|重量|at|@|with"), (.toCount, "组数"),
            (.bar, "空杆|空杠|空竿|空感|空干|光杆|空杠铃|empty bar|just the bar|the bar"), (.bodyweight, "自重|徒手|bodyweight|body weight"),
            (.warmup, "热身|warmup|warm up|warm-up"), (.drop, "递减|drop set"), (.failure, "力竭|failure|to failure"),
            (.rpe, "rpe"), (.reserve, "还能做|还能再做|还能|还剩|留了"), (.reserveAfter, "in reserve|in the tank|left in the tank|rir"),
            // 「加到 60」说的是最终重量；「每组」「上一组」里的「组」不是数量
            (.noise, "加到|加重到|升到|减到|降到|up to|down to|每组|各组|这组|这一组|上组|上一组|下一组|那组|那一组|最后一组|一共|总共|一下"),
            (.pause, "，|,|。|、|；|;|然后|接着|之后|then"), (.setMark, "first set|second set|third set|fourth set|fifth set|last set"),
        ]
        return groups.flatMap { word, list in list.split(separator: "|").map { (String($0), word) } }.sorted { $0.0.count > $1.0.count }
    }()

    /// 语音识别常写错的同音字，例如「每边 20」会变成「没编20」
    private static let homophones: [(String, String)] = [
        (#"[每没美梅妹煤媒]\s*[边编变遍鞭便](?=\s*(各|都|是|\d|[一二两三四五六七八九十]))"#, "每边"),
        (#"[两二2]\s*[编变遍便](?=\s*(各|都|是|\d|[三四五六七八九十]))"#, "两边"),
        (#"(?<=[\d一二两三四五六七八九十])\s*[足祖阻租卒]"#, "组"), (#"(?<=[\d一二两三四五六七八九十])\s*[各格哥歌]"#, "个"),
        (#"(?<=[\d一二两三四五六七八九十])\s*[篇骗偏]"#, "片"), (#"(?<=[\d一二两三四五六七八九十半])\s*(工斤|公金|公今|公筋)"#, "公斤"),
    ]

    /// 英文听写会把 one thirty five 写成 1:35，把 and a half 写成 1/2
    private static func written(_ text: String, _ mode: TrackingMode) -> String {
        text.replacingOccurrences(of: #"\b([1-9]):(\d\d)\b"#, with: mode == .duration || mode == .cardio ? "$1分$2秒" : "$1$2", options: .regularExpression)
            // 「轻一点」「一直」里没有数；「一点五」还是 1.5
            .replacingOccurrences(of: #"(?<![\d十百])一(点(?![\d一二三四五六七八九])|直|起|定|般|些|阵|会儿?)"#, with: " ", options: .regularExpression)
            // 「比上次少一个」不是又做了一个
            .replacingOccurrences(of: #"比\S{1,4}?[多少]了?\s*[\d一二两三四五六]+\s*[个次下]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)\s*(½|\s1/2)"#, with: "$1.5", options: .regularExpression)
    }

    static func tokens(_ text: String) -> [Token] { scan(text).tokens }

    /// unknown 是不认识的部分，认识的地方留空格
    private static func scan(_ text: String) -> (tokens: [Token], unknown: String) {
        var text = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        for (wrong, right) in homophones { text = text.replacingOccurrences(of: wrong, with: right, options: .regularExpression) }
        // 「62点5」；「两个 20 的哑铃」里的「两个」不是次数
        text = text.replacingOccurrences(of: #"(\d)点(\d)"#, with: "$1.$2", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[两2]\s*[个只]\s*(?=\d+(\.\d+)?\s*(公斤|千克|kg|磅|斤)?\s*的)"#, with: " ", options: .regularExpression)
        let chars = Array(text)
        var result: [Token] = [], unknown = "", i = 0
        func isLetter(_ index: Int) -> Bool { chars.indices.contains(index) && chars[index].isASCII && chars[index].isLetter }
        while i < chars.count {
            // 第三组
            if chars[i] == "第", let (_, end) = number(chars, i + 1), end < chars.count, chars[end] == "组" {
                result.append(.word(.setMark)); unknown += " "; i = end + 1; continue
            }
            if let (word, end) = lookUp(chars, i, isLetter) { result.append(.word(word)); unknown += " "; i = end; continue }
            if let (value, end) = number(chars, i) { result.append(.number(value)); unknown += " "; i = end; continue }
            // 不认识的英文整个跳过，免得从单词中间开始认
            let start = i
            if isLetter(i) { while isLetter(i) { i += 1 } } else { i += 1 }
            unknown += String(chars[start..<i])
        }
        return (result, unknown)
    }

    private static func lookUp(_ chars: [Character], _ start: Int, _ isLetter: (Int) -> Bool) -> (Word, Int)? {
        for (phrase, word) in vocabulary {
            let end = start + phrase.count
            guard end <= chars.count, zip(phrase, chars[start..<end]).allSatisfy(==) else { continue }
            // 英文要整词匹配，"80kg"、"3x8" 里贴着数字的也算
            if phrase.first!.isASCII, phrase.first!.isLetter, isLetter(start - 1) || isLetter(end) { continue }
            return (word, end)
        }
        return nil
    }

    // MARK: 数字

    /// 从 start 开始读一个数：62.5、六十二点五、一百二、two twenty five
    static func number(_ chars: [Character], _ start: Int) -> (Double, Int)? {
        guard start < chars.count else { return nil }
        if chars[start].isASCII, chars[start].isNumber {
            var end = start
            while end < chars.count, chars[end].isASCII, chars[end].isNumber { end += 1 }
            if end + 1 < chars.count, chars[end] == ".", chars[end + 1].isASCII, chars[end + 1].isNumber {
                end += 1
                while end < chars.count, chars[end].isASCII, chars[end].isNumber { end += 1 }
            }
            return Double(String(chars[start..<end])).map { ($0, end) }
        }
        return chineseNumber(chars, start) ?? englishNumber(chars, start)
    }

    private static let digits: [Character: Double] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "俩": 2, "三": 3, "仨": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]

    private static func chineseNumber(_ chars: [Character], _ start: Int) -> (Double, Int)? {
        var i = start
        func digit(_ index: Int) -> Double? { index < chars.count ? digits[chars[index]] : nil }
        func at(_ index: Int, _ c: Character) -> Bool { index < chars.count && chars[index] == c }
        var value = 0.0
        if let d = digit(i), at(i + 1, "百") {
            value = d * 100
            i += 2
            if at(i, "零"), let ones = digit(i + 1) { value += ones; i += 2 }
            else if let tens = digit(i), tens > 0, at(i + 1, "十") {
                value += tens * 10; i += 2
                if let ones = digit(i), ones > 0 { value += ones; i += 1 }
            } else if let tens = digit(i), tens > 0 { value += tens * 10; i += 1 }   // 一百二 = 120
        } else if at(i, "十") || (digit(i) != nil && at(i + 1, "十")) {
            value = (digit(i) ?? 1) * 10
            i += at(i, "十") ? 1 : 2
            if let ones = digit(i), ones > 0 { value += ones; i += 1 }
        } else if let d = digit(i) {
            value = d
            i += 1
            while at(i, "零") || at(i, "〇") { value *= 10; i += 1 }   // 八零 = 80
        } else { return nil }
        if at(i, "点"), digit(i + 1) != nil {
            i += 1
            var place = 0.1
            while let d = digit(i) { value += d * place; place /= 10; i += 1 }
        }
        return (value, i)
    }

    private static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
                                "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    private static func englishNumber(_ chars: [Character], _ start: Int) -> (Double, Int)? {
        func word(_ index: Int) -> (String, Int)? {
            var i = index
            while i < chars.count, chars[i] == " " || chars[i] == "-" { i += 1 }
            var end = i
            while end < chars.count, chars[end].isASCII, chars[end].isLetter { end += 1 }
            return end > i ? (String(chars[i..<end]), end) : nil
        }
        guard chars[start].isASCII, chars[start].isLetter, let (first, firstEnd) = word(start) else { return nil }
        /// 1–99
        func belowHundred(_ index: Int) -> (Double, Int)? {
            guard let (text, end) = word(index) else { return nil }
            if let n = small.firstIndex(of: text), n > 0 { return (Double(n), end) }
            guard let t = tens.firstIndex(of: text) else { return nil }
            if let (next, nextEnd) = word(end), let n = small.firstIndex(of: next), (1...9).contains(n) { return (Double((t + 2) * 10 + n), nextEnd) }
            return (Double((t + 2) * 10), end)
        }
        var value: Double, end: Int
        if first == "a", let (next, nextEnd) = word(firstEnd), next == "hundred" { (value, end) = (1, firstEnd); _ = nextEnd }
        else if let n = belowHundred(start) { (value, end) = n }
        else { return nil }
        if value < 10, let (next, nextEnd) = word(end) {
            if next == "hundred" {
                value *= 100
                end = nextEnd
                let rest = word(end).flatMap { $0.0 == "and" ? $0.1 : nil } ?? end
                if let (more, moreEnd) = belowHundred(rest) { value += more; end = moreEnd }
            } else if let (more, moreEnd) = belowHundred(end), more >= 10 { value = value * 100 + more; end = moreEnd }   // two twenty five = 225
        }
        if let (point, pointEnd) = word(end), point == "point", let (fraction, fractionEnd) = word(pointEnd), let n = small.firstIndex(of: fraction), n < 10 {
            value += Double(n) / 10
            end = fractionEnd
        }
        return (value, end)
    }

    // MARK: - 每边多少

    /// 「每边 20 加 10」「45 each side」换算成总重量。isOdd：每边 21 这样用杠铃片配不出来的，多半是听错了
    private static func collapsePerSide(_ input: [Token], _ context: Context) -> (tokens: [Token], isOdd: Bool) {
        var tokens = input, isOdd = false
        func total(_ side: Double) -> Double {
            if context.isHandheld { return side }
            let plates = [WeightUnit.kg.fromKg(side) / 1.25, WeightUnit.lb.fromKg(side) / 2.5]
            if plates.allSatisfy({ abs($0 - $0.rounded()) > 0.01 }) { isOdd = true }
            return context.barKg + side * 2
        }

        // two plates：每边两片最大的
        while let i = tokens.indices.first(where: { tokens[$0] == .word(.plates) }), i > 0, case .number(let n) = tokens[i - 1], n <= 8 {
            if i + 1 < tokens.count, case .number(let each) = tokens[i + 1] {
                // 两片 20：合成一个数，由下面的「每边」来处理
                tokens.replaceSubrange((i - 1)...(i + 1), with: [.number(n * each)])
                // 一片 20 一片 10
                if i - 2 >= 0, case .number = tokens[i - 2] { tokens.insert(.word(.plus), at: i - 1) }
            } else {
                let plate = context.unit == .lb ? WeightUnit.lb.toKg(45) : 20
                tokens.replaceSubrange((i - 1)...i, with: [.weight(total(n * plate))])
            }
        }
        while let i = tokens.indices.first(where: { tokens[$0] == .word(.perSide) || tokens[$0] == .word(.perSideAfter) }) {
            var after = run(tokens, from: i + 1, step: 1, context), before = run(tokens, from: i - 1, step: -1, context)
            // 「80 公斤每边 8 个」「60 pounds, 8 each side」：已经说了重量，每边说的是次数
            let others = tokens.enumerated().contains { n, token in unit(token) != nil && !(after?.range.contains(n) ?? false) && !(before?.range.contains(n) ?? false) }
            if after == nil, tokens[i] == .word(.perSide), i + 2 < tokens.count, case .number = tokens[i + 1] { before = nil }
            if others, let b = before, b.range.count == 1 { before = nil }
            if others, let a = after, a.range.count == 1 { after = nil }
            // 中文先说「每边」，英文一般后说
            let found = tokens[i] == .word(.perSide) ? after ?? before : before ?? after
            guard let found else { tokens.remove(at: i); continue }   // 「每边 8 个」说的是次数
            tokens.replaceSubrange(min(i, found.range.lowerBound)...max(i, found.range.upperBound), with: [.weight(total(found.kg))])
        }
        return (tokens, isOdd)
    }

    /// 紧挨着的一个或几个相加的重量
    private static func run(_ tokens: [Token], from start: Int, step: Int, _ context: Context) -> (kg: Double, range: ClosedRange<Int>)? {
        var i = start, sum = 0.0, last: Int?
        while tokens.indices.contains(i) {
            // 往前读时先遇到单位
            var unit: WeightUnit?, n = i
            if step < 0, let u = self.unit(tokens[i]) { unit = u; n -= 1 }
            guard tokens.indices.contains(n), case .number(let value) = tokens[n] else { break }
            var end = n
            if step > 0, tokens.indices.contains(n + 1) {
                if let u = self.unit(tokens[n + 1]) { unit = u; end = n + 1 }
                else if case .word(let w) = tokens[n + 1], [.reps, .sets, .seconds, .minutes].contains(w) { break }
            }
            sum += (unit ?? context.unit).toKg(value)
            last = end
            let joint = end + step
            guard tokens.indices.contains(joint), tokens[joint] == .word(.plus) || tokens[joint] == .word(.and) else { break }
            i = joint + step
        }
        return last.map { (sum, min(start, $0)...max(start, $0)) }
    }

    fileprivate static func unit(_ token: Token) -> WeightUnit? {
        switch token {
        case .word(.kg): .kg
        case .word(.jin): .jin
        case .word(.lb): .lb
        default: nil
        }
    }

    // MARK: - 数字带上含义

    enum Quantity: Equatable {
        case weight(Double), change(Double), reps(Int), count(Int), duration(Int), distance(Double), rpe(Double), kind(SetKind)
        /// 没说单位的数。hint 来自前面的「做了」「at」
        case bare(Double, hint: Word?)
        case same, done, pause, setMark
    }

    private static func quantities(_ tokens: [Token], _ context: Context) -> [Quantity] {
        var result: [Quantity] = [], i = 0, sign = 0.0, hint: Word?, expectsRPE = false, expectsReserve = false
        func word(_ index: Int) -> Word? { if tokens.indices.contains(index), case .word(let w) = tokens[index] { w } else { nil } }
        func value(_ index: Int) -> Double? { if tokens.indices.contains(index), case .number(let n) = tokens[index] { n } else { nil } }
        let saysWeight = tokens.indices.contains { unit(tokens[$0]) != nil || (tokens[$0] == .word(.toWeight) && value($0 + 1) != nil) || { if case .weight = $0 { true } else { false } }(tokens[$0]) }

        while i < tokens.count {
            switch tokens[i] {
            case .weight(let kg): result.append(.weight(kg)); i += 1
            case .number(let n):
                let next = word(i + 1), signed = sign, hinted = hint
                (sign, hint) = (0, nil)
                i += 1
                if hinted == .toCount { result.append(.count(Int(n))); continue }
                if expectsRPE { result.append(.rpe(n)); expectsRPE = false; continue }
                if expectsReserve {
                    result.append(.rpe(10 - n)); expectsReserve = false
                    if next == .reps { i += 1 }
                    continue
                }
                // 2 in reserve、2 reps in reserve
                func isReserve(_ index: Int) -> Bool { word(index) == .reserveAfter && value(index + 1) == nil }
                if isReserve(i) || (next == .reps && isReserve(i + 1)) { result.append(.rpe(10 - n)); i += next == .reps ? 2 : 1; continue }
                switch next {
                case .kg?, .jin?, .lb?:
                    let unit = unit(tokens[i])!
                    i += 1
                    var said = n
                    if word(i) == .half { said += 0.5; i += 1 }   // 二十二公斤半
                    result.append(signed == 0 ? .weight(unit.toKg(said)) : .change(signed * unit.toKg(said)))
                case .reps?: result.append(.reps(Int(n))); i += 1
                case .sets?: result.append(.count(Int(n))); i += 1
                case .seconds?: result.append(.duration(Int(n))); i += 1
                case .minutes?:
                    i += 1
                    var seconds = n * 60
                    if word(i) == .half { seconds += 30; i += 1 }
                    else if let more = value(i), more < 60, word(i + 1) != .reps, word(i + 1) != .sets { seconds += more; i += word(i + 1) == .seconds ? 2 : 1 }
                    result.append(.duration(Int(seconds)))
                case .km?: result.append(.distance(n * 1000)); i += 1
                case .meters?: result.append(.distance(n)); i += 1
                case .miles?: result.append(.distance(n * 1609.344)); i += 1
                case .times? where value(i + 1) != nil && unit(tokens.indices.contains(i + 2) ? tokens[i + 2] : .number(0)) == nil:
                    // 3x8 可能是三组八个，也可能是 3 公斤八个
                    let reference = context.unit.fromKg(context.planned?.weightKg ?? context.last?.weightKg ?? 0)
                    let looksLikeWeight = reference > 0 && abs(n - reference) <= max(2.5, reference * 0.35)
                    let isSets = n <= 10 && n == n.rounded() && (saysWeight || !looksLikeWeight)
                    let reps = Int(value(i + 1)!)
                    i += 2
                    if word(i) == .reps { i += 1 }
                    result += isSets ? [.count(Int(n)), .reps(reps)] : [.weight(context.unit.toKg(n)), .reps(reps)]
                    if isSets, word(i) == .times { hint = .toWeight; i += 1 }   // 3x8x80
                case .half? where word(i + 1) == .minutes: result.append(.duration(Int(n * 60 + 30))); i += 2   // 2 and a half minutes
                case .half?: result.append(.bare(n + 0.5, hint: hinted)); i += 1
                default: result.append(signed == 0 ? .bare(n, hint: hinted) : .change(signed * context.unit.toKg(n)))
                }
            case .word(let w):
                i += 1
                switch w {
                case .plus: sign = 1
                case .minus: sign = -1
                case .toReps, .toWeight, .toCount: hint = w
                case .times: hint = .toReps   // 80kg x 8
                case .rpe: expectsRPE = true
                case .reserve, .reserveAfter: expectsReserve = true
                case .same: result.append(.same)
                case .done: result.append(.done)
                case .bar: result.append(.weight(context.barKg))
                case .bodyweight: result.append(.weight(0))
                case .warmup: result.append(.kind(.warmup))
                case .drop: result.append(.kind(.drop))
                case .failure: result.append(.kind(.failure))
                case .pause: result.append(.pause); hint = nil
                case .setMark: result.append(.setMark)
                default: break
                }
            }
        }
        return result
    }

    // MARK: - 拼成一组一组

    private struct Item {
        var weight: Double?, change: Double?, reps: Int?, duration: Int?, distance: Double?, rpe: Double?, count: Int?
        /// 重量沿用自上一组，再说新的重量时可以盖掉
        var inherited = false
        var hasLoad: Bool { weight != nil || change != nil }
        var hasWork: Bool { reps != nil || duration != nil || distance != nil }
        var isEmpty: Bool { !hasLoad && !hasWork }
    }

    private struct Builder {
        let context: Context
        var items: [Item] = [], current = Item(), kind: SetKind?, isSame = false, isDone = false

        init(context: Context) { self.context = context }

        mutating func run(_ list: [Quantity]) -> Result? {
            collect(list)
            return finish()
        }

        mutating func collect(_ list: [Quantity]) {
            var list = list, afterPause = false
            var i = 0
            while i < list.count {
                if case .bare(let n, let hint) = list[i] { list[i] = resolve(n, hint, rest: list[(i + 1)...]) }
                switch list[i] {
                case .weight(let kg): startIfNeeded(current.hasLoad && !current.inherited); current.weight = kg; current.change = nil; current.inherited = false
                case .change(let kg):
                    // 自重动作说「加 10 公斤」就是负重 10 公斤
                    if context.mode == .bodyweight { startIfNeeded(current.hasLoad && !current.inherited); current.weight = max(0, kg) }
                    else if let weight = current.weight, !current.inherited, !current.hasWork { current.weight = weight + kg }
                    else { startIfNeeded(current.hasLoad && !current.inherited); current.weight = nil; current.change = kg }
                    current.inherited = false
                case .reps(let n): startIfNeeded(current.reps != nil, keepingWeight: true); current.reps = n
                case .duration(let s): startIfNeeded(current.duration != nil, keepingWeight: true); current.duration = s
                case .distance(let m): current.distance = m
                case .rpe(let value): current.rpe = value
                case .count(let n):
                    let more = list[(i + 1)...].contains { if case .weight = $0 { true } else if case .reps = $0 { true } else if case .bare = $0 { true } else { false } }
                    startIfNeeded(current.hasWork && more && (afterPause || current.count != nil))
                    current.count = n
                case .kind(let k): kind = k
                case .same: isSame = true
                case .done: isDone = true
                case .setMark: startIfNeeded(!current.isEmpty)
                case .pause, .bare: break
                }
                afterPause = list[i] == .pause
                i += 1
            }
            startIfNeeded(!current.isEmpty)
            // 三组 60 公斤，10、10、8：开头的「三组」已经逐个说了
            if items.count > 1, items[0].count == items.count, items.dropFirst().allSatisfy({ $0.count == nil }) { items[0].count = 1 }
        }

        private mutating func startIfNeeded(_ needed: Bool, keepingWeight: Bool = false) {
            guard needed else { return }
            items.append(current)
            var next = Item()
            if keepingWeight { (next.weight, next.change, next.inherited) = (current.weight, current.change, current.hasLoad) }
            current = next
        }

        private func looksLikeReps(_ n: Double) -> Bool { n == n.rounded() && (1...30).contains(n) }

        /// 没说单位的数，结合前后文和计划里的重量来判断是重量还是次数
        private func resolve(_ n: Double, _ hint: Word?, rest: ArraySlice<Quantity>) -> Quantity {
            let weight = Quantity.weight(context.unit.toKg(n)), reps = Quantity.reps(Int(n))
            if hint == .toWeight { return weight }
            if context.mode == .duration, !current.hasWork { return .duration(Int(n)) }
            if context.mode == .cardio { return .duration(Int(n * 60)) }
            let next = rest.first { if case .pause = $0 { false } else if case .count = $0 { false } else if case .rpe = $0 { false } else { true } }
            let said = current.hasLoad && !current.inherited
            if said, current.reps == nil { return reps }
            if case .reps = next, !(hint == .toReps && looksLikeReps(n)) { return weight }
            if current.reps != nil {
                guard let load = current.weight else { return weight }
                // 80 8 85 6 是两组；60 10 10 8 是三组同重量
                let bares = rest.prefix { if case .bare = $0 { true } else { $0 == .pause } }.filter { $0 != .pause }.count + 1
                let isPair = bares % 2 == 0 && abs(n - context.unit.fromKg(load)) < abs(n - Double(current.reps!))
                return looksLikeReps(n) && !isPair ? reps : weight
            }
            if case .weight = next { return reps }
            let plan = context.planned ?? context.last
            let planned = context.unit.fromKg(plan?.weightKg ?? 0)
            if case .bare(let other, _) = next {
                // 默认先说重量。「8 个 80」漏了「个」时靠平时的重量来认
                guard looksLikeReps(n) else { return weight }
                if !looksLikeReps(other) { return reps }
                guard planned > 0, other > 0 else { return weight }
                return abs(log(other / planned)) + 0.7 < abs(log(n / planned)) ? reps : weight
            }
            guard looksLikeReps(n) else { return weight }
            if hint == .toReps || planned == 0 { return reps }
            return abs(n - Double(plan?.reps ?? 10)) <= abs(n - planned) ? reps : weight
        }

        private func finish() -> Result? {
            let base = (isSame ? context.last ?? context.planned : context.planned ?? context.last)
            var items = items
            if items.isEmpty {
                // 「再来一组」「做完了」「做完三组」
                guard isSame || isDone || current.count != nil, let base, base.isFilled(context.mode) else { return nil }
                items = [current]
            }
            let previous = context.last ?? context.planned
            var isUnsure = false, isStrange = false
            var sets: [SetValues] = []
            for item in items {
                // 「休息两分钟」里只有时间，不是做了一组
                if context.mode.usesReps, item.reps == nil, !item.hasLoad, item.hasWork { return nil }
                var set = base ?? SetValues()
                (set.rpe, set.kind) = (item.rpe.map { min(10, max(6, $0)) } ?? 0, .normal)
                if let weight = item.weight { set.weightKg = weight }
                if let change = item.change { set.weightKg = max(0, (previous?.weightKg ?? 0) + change) }
                if let reps = item.reps { set.reps = reps }
                if let seconds = item.duration { set.durationSeconds = seconds }
                if let meters = item.distance { set.distanceMeters = meters }
                guard set.isFilled(context.mode) else { return nil }
                // 只说了重量，次数是按计划猜的
                if context.mode.usesReps, item.reps == nil, item.hasLoad, !isSame { isUnsure = true }
                if isUnusual(set) { isStrange = true }
                sets += Array(repeating: set, count: min(20, max(1, item.count ?? 1)))
            }
            if sets.count > 10 { isStrange = true }
            return Result(sets: Array(sets.prefix(20)), kind: kind, isUnsure: isUnsure || isStrange, guessesReps: isUnsure && !isStrange)
        }

        /// 和平时差得远，多半是听错了：18 和 80、15 和 50
        private func isUnusual(_ set: SetValues) -> Bool {
            if set.reps > 50 || set.weightKg > 500 { return true }
            guard context.mode == .weightReps, kind != .warmup, set.weightKg > 0 else { return false }
            let usual = [context.last, context.planned].compactMap { $0?.weightKg }.filter { $0 > 0 }
            guard !usual.isEmpty else { return false }
            return usual.allSatisfy { abs($0 - set.weightKg) > 7.5 && (set.weightKg > $0 * 1.6 || set.weightKg < $0 * 0.55) }
        }
    }
}
