import Foundation

/// 从一句话里认出动作名。中文按读音比较，「我推」也能认成「卧推」；英文不分单复数、空格和连字符。
@MainActor
enum ExerciseNames {
    struct Word { var key: String; var text: String; var range: Range<String.Index> }
    /// isFull：完整的名字，不是去掉器材的简称
    struct Form { var key: String; var text: String; var length: Int; var isFull: Bool }
    struct Hit { var range: Range<String.Index>; var length: Int; var isFull: Bool }

    // MARK: - 直接说出了名字

    /// 名字在这句话里的位置。length 是名字的字数，越长越可靠：「上斜卧推」里也有「卧推」。
    static func find(_ forms: [Form], in words: [Word]) -> Hit? {
        var best: Hit?
        for form in forms where form.length > best?.length ?? 0 {
            for start in words.indices where form.key.hasPrefix(words[start].key) {
                var joined = "", end = start
                while end < words.count, joined.count < form.key.count { joined += words[end].key; end += 1 }
                guard joined == form.key else { continue }
                // 「推举」和「腿举」同音：说的字本来就是个动作时，不能当成听错的字
                let said = words[start..<end].map(\.text).joined()
                if said != form.text, said.first?.isASCII != true, catalog.contains(said) { continue }
                best = Hit(range: words[start].range.lowerBound..<words[end - 1].range.upperBound, length: form.length, isFull: form.isFull)
                break
            }
        }
        return best
    }

    /// 中英文全名，加上去掉器材的简称：杠铃卧推 → 卧推，Barbell Bench Press → bench press
    static func forms(of names: [String]) -> [Form] {
        let id = names.joined(separator: "|") as NSString
        if let hit = cache.object(forKey: id) { return hit.forms }
        let all = names + names.flatMap { name in gear.map { name.replacingOccurrences(of: $0, with: "", options: .caseInsensitive) } }
        var seen = Set<String>()
        let forms = all.enumerated().compactMap { n, name -> Form? in
            let words = words(name), key = words.map(\.key).joined()
            // 太短的容易撞上别的话
            guard name.first?.isASCII == true ? key.count >= 3 : words.count >= 2, seen.insert(key).inserted else { return nil }
            return Form(key: key, text: words.map(\.text).joined(), length: name.first?.isASCII == true ? words.count * 2 : words.count, isFull: n < names.count)
        }
        cache.setObject(Box(forms), forKey: id)
        return forms
    }

    private static let gear = ["杠铃", "哑铃", "壶铃", "绳索", "器械", "史密斯", "弹力带", "自重", "传统", "barbell ", "dumbbell ", "kettlebell ", "cable ", "smith machine ", "machine ", "band ", "conventional "]   // l10n: 要听懂的说法

    /// 紧挨在名字前面的器材：「哑铃弯举」里的「哑铃」
    static func gear(before range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        let before = text[..<range.lowerBound]
        return gear.lazy.compactMap { before.range(of: $0.trimmingCharacters(in: .whitespaces) + #"\s*$"#, options: [.regularExpression, .caseInsensitive]) }.first
    }

    // MARK: - 只说了一部分

    /// 原话里和某个动作名的一段一字不差的最长部分，比如「腿弯举」（俯卧腿弯举）
    static func literalPart(of text: String, longerThan length: Int, extra names: [String]) -> Range<String.Index>? {
        let known = ([catalog] + names).joined(separator: "|")
        var best: Range<String.Index>?, longest = max(length, 2)
        for start in text.indices where !text[start].isASCII {
            var end = start, count = 0
            while end < text.endIndex, !text[end].isASCII, text[end].isLetter {
                end = text.index(after: end)
                count += 1
                guard count > longest else { continue }
                let part = String(text[start..<end])
                guard known.contains(part) else { break }
                // 「史密斯」「坐姿哑铃」只是器材和姿势，不是动作
                guard part.replacingOccurrences(of: "杠铃|哑铃|壶铃|绳索|龙门架|器械|史密斯|弹力带|挂片|坐姿|站姿|跪姿|俯身|俯卧|仰卧|侧卧|上斜|下斜|单臂|单腿|反握|对握|宽距|窄距|高位|低位", with: "", options: .regularExpression).count >= 2 else { continue }   // l10n: 要听懂的说法
                (best, longest) = (start..<end, count)
            }
        }
        return best
    }
    /// 全部内置动作的中文名和常用叫法
    private static let catalog = ExerciseCatalog.items.flatMap { catalogNames(of: $0.name, isCustom: false) }.filter { $0.first?.isASCII != true }.joined(separator: "|")

    /// query 的字按顺序都能在名字里找到时，返回名字多出来几个字；找不全时返回 nil
    static func extra(_ query: String, in name: String) -> Int? {
        let q = words(query).map(\.key), n = words(name).map(\.key)
        guard !q.isEmpty, common(q, n) == q.count else { return nil }
        return n.count - q.count
    }

    /// 名字和 query 有几成相同，0–1
    static func similarity(_ query: String, _ name: String) -> Double {
        let q = words(query).map(\.key), n = words(name).map(\.key)
        guard !q.isEmpty, !n.isEmpty else { return 0 }
        return Double(common(q, n)) / Double(max(q.count, min(n.count, q.count + 2)))
    }

    /// 最长公共子序列
    private static func common(_ a: [String], _ b: [String]) -> Int {
        var row = Array(repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = x == y ? diagonal + 1 : max(above, row[j])
                diagonal = above
            }
        }
        return row[b.count]
    }

    // MARK: - 读音

    static func key(_ text: String) -> String { words(text).map(\.key).joined() }

    /// 汉字一个字一个读音，英文和数字按词
    static func words(_ text: String) -> [Word] {
        var result: [Word] = [], i = text.startIndex
        while i < text.endIndex {
            let next = text.index(after: i), c = text[i]
            if c.isASCII, c.isLetter || c.isNumber {
                var end = next
                while end < text.endIndex, text[end].isASCII, text[end].isLetter == c.isLetter, text[end].isNumber == c.isNumber { end = text.index(after: end) }
                var key = text[i..<end].lowercased()
                if key.count > 2, key.hasSuffix("s") { key.removeLast() }
                result.append(Word(key: key, text: text[i..<end].lowercased(), range: i..<end))
                i = end
            } else {
                if let sound = sound(c) { result.append(Word(key: sound, text: String(c), range: i..<next)) }
                i = next
            }
        }
        return result
    }

    private static func sound(_ c: Character) -> String? {
        if let hit = sounds[c] { return hit.isEmpty ? nil : hit }
        var key = ""
        if c.isLetter {
            let latin = NSMutableString(string: String(c))
            CFStringTransform(latin, nil, kCFStringTransformToLatin, false)
            CFStringTransform(latin, nil, kCFStringTransformStripCombiningMarks, false)
            key = (latin as String).lowercased().filter(\.isLetter)
        }
        sounds[c] = key
        return key.isEmpty ? nil : key
    }

    private static var sounds: [Character: String] = [:]
    private static let cache = NSCache<NSString, Box>()
    private final class Box {
        let forms: [Form]
        init(_ forms: [Form]) { self.forms = forms }
    }
}

@MainActor
extension Exercise {
    /// 能用来称呼这个动作的名字，中英文都有
    var spokenNames: [String] { catalogNames(of: name, isCustom: isCustom) }
}
@MainActor
extension WorkoutEntry {
    var spokenNames: [String] { catalogNames(of: exercise?.name ?? exerciseName, isCustom: exercise?.isCustom ?? false) }
}
@MainActor private func catalogNames(of name: String, isCustom: Bool) -> [String] {
    if isCustom { return [name] }
    if let known = knownNames[name] { return known }
    let official = [name] + [AppLanguage.english[name]].compactMap { $0 }
    let all = official + official.flatMap { name in nicknames.filter { name.contains($0.0) }.map { name.replacingOccurrences(of: $0.0, with: $0.1) } }
    knownNames[name] = all
    return all
}
@MainActor private var knownNames: [String: [String]] = [:]
/// 健身房里常用、和动作库写法不同的叫法。l10n: 要听懂的说法，不是界面文字
private let nicknames = [
    ("推举", "肩推"), ("推肩", "肩推"), ("倒蹬", "腿举"), ("坐姿蹬腿", "坐姿腿举"), ("绳索", "龙门架"), ("箭步蹲", "弓步蹲"), ("引体向上", "引体"), ("（胸）", ""), ("（三头）", ""),   // l10n: 要听懂的说法
    ("哑铃交替弯举", "哑铃弯举"),   // l10n: 要听懂的说法
    ("Overhead Press", "Shoulder Press"), ("Overhead Press", "OHP"), ("Romanian Deadlift", "RDL"),
]
