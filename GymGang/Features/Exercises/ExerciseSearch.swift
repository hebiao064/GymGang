import Foundation

/// 动作搜索：名称、肌群、细分、器材，支持汉字、英文、全拼和首字母（wt → 卧推）。
/// 多个词用空格隔开，需要同时命中，例如「哑铃 胸」。
enum ExerciseSearch {
    static func matches(_ exercise: Exercise, _ query: String) -> Bool { matches(exercise, words: words(query)) }
    /// 一次搜很多动作时，先把搜的词拆好
    static func matches(_ exercise: Exercise, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let fields = fields(exercise)
        return words.allSatisfy { word in fields.contains { matches($0, word: word) } }
    }

    /// 中英文名称都能搜，和界面语言无关
    private static func fields(_ exercise: Exercise) -> [String] {
        [exercise.name, exercise.displayName, exercise.muscle.title, exercise.subMuscle?.title ?? "", exercise.equipment.title] + (exercise.isCustom ? [] : [AppLanguage.english[exercise.name] ?? ""])
    }

    /// 先在后台把拼音算好，搜第一个字时不会卡
    @MainActor static func prepare(_ exercises: [Exercise]) async {
        let texts = Set(exercises.flatMap(fields))
        await Task.detached(priority: .utility) { for text in texts { _ = index(text) } }.value
    }

    static func matches(_ text: String, word: String) -> Bool {
        let index = index(text)
        if index.text.contains(word) { return true }
        guard word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        // 全拼只从字的开头匹配，避免 "an" 命中几乎所有动作
        return index.initials.contains(word) || index.pinyin.contains { $0.hasPrefix(word) }
    }

    static func words(_ query: String) -> [String] {
        query.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    struct Index {
        /// 小写原文，去掉空格
        var text: String
        var initials: String
        /// 从每个字开始到结尾的全拼："wotui"、"tui"
        var pinyin: [String]
    }

    static func index(_ text: String) -> Index {
        if let hit = cache.object(forKey: text as NSString) { return hit.index }
        let index = makeIndex(text)
        cache.setObject(Box(index), forKey: text as NSString)
        return index
    }

    private final class Box {
        let index: Index
        init(_ index: Index) { self.index = index }
    }
    private static let cache = NSCache<NSString, Box>()

    /// 系统按单字取最常用的读音，这几个字在动作名里读另一个音。语音认名字也用它
    static let sameSound = ["弹": "谈", "地": "第"]   // l10n: 拼音对照

    private static func makeIndex(_ text: String) -> Index {
        var latin = text
        for (char, same) in sameSound { latin = latin.replacingOccurrences(of: char, with: same) }
        let buffer = NSMutableString(string: latin)
        CFStringTransform(buffer, nil, kCFStringTransformToLatin, false)
        CFStringTransform(buffer, nil, kCFStringTransformStripCombiningMarks, false)
        let syllables = (buffer as String).lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
        return Index(text: text.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil).filter { !$0.isWhitespace },
                     initials: String(syllables.compactMap(\.first)),
                     pinyin: syllables.indices.map { syllables[$0...].joined() })
    }
}
