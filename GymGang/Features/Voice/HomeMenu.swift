import Foundation
import SwiftData

/// 没在训练时能选的一项：模板、计划里的训练日、动作、页面
struct HomeChoice: Identifiable {
    /// 「练背日」
    let name: String
    let command: HomeCommand
    var id: String { title }
    /// 按钮上的字
    var title: String {
        switch command {
        case .start(.free): tr("自由训练")
        case .open: tr("打开\(name)")
        default: tr("开始\(name)")
        }
    }
}

/// 一句话听出了什么
enum HomeReading {
    /// 有把握，直接做
    case sure(HomeCommand)
    /// 不太有把握，或者有几个分不出来：问一句
    case ask([HomeChoice])
}

/// 没在训练时能选的全部东西，每次开口前准备一份。先比字，再比不带声调的拼音，最后放过常听混的音。
@MainActor
final class HomeMenu {
    typealias Word = ExerciseNames.Word
    /// 说的和名字有多像，越小越像
    enum Sound: Int, Comparable {
        case same, sound, near
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    private struct Item {
        let choice: HomeChoice
        /// 全名，加上不用说全的叫法：练背日、练背、背日、背
        let forms: [[Word]]
        /// 名字里写的部位
        let parts: Set<String>
        var isFree = false
    }
    /// length：名字占了几个字
    private struct Match { var items: [Int], sound: Sound, isSure: Bool, length = 0 }

    let interpreter: VoiceInterpreter
    let today: HomeChoice
    private let routines: [Routine]
    /// 全部模板，和计划里同名的、还没有动作的也在内
    let allRoutines: [Routine]
    private let days: [ProgramDay]
    private let items: [Item]
    /// 主要练哪里，用到才算
    private lazy var mainMuscles: [Muscle?] = {
        let byKey = days.isEmpty ? [:] : Dictionary(interpreter.library.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        return days.map { day in Self.main(day.items.map { (byKey[$0.exerciseKey]?.muscle, $0.sets.count) }) } + routines.map { Self.main($0.sortedItems.map { ($0.exercise?.muscle, $0.sets) }) }
    }()

    init(_ interpreter: VoiceInterpreter, in context: ModelContext) {
        self.interpreter = interpreter
        let program = ProgramService.active(in: context), next = program?.nextDay
        // 每周重复的只留最近一次；和计划里同名的模板，说名字时指计划里那次
        var seen: Set<String> = []
        days = (program?.sortedDays ?? []).filter { $0.status == .pending && seen.insert($0.title).inserted }
        allRoutines = (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))) ?? []
        routines = allRoutines.filter { !$0.sortedItems.isEmpty && seen.insert($0.name).inserted }
        let free = HomeChoice(name: tr("自由训练"), command: .start(.free))
        today = next.map { HomeChoice(name: $0.displayTitle, command: .start(.day($0))) } ?? free
        items = days.map { Self.item(.init(name: $0.displayTitle, command: .start(.day($0))), [$0.title, $0.displayTitle]) } + routines.map { Self.item(.init(name: $0.displayName, command: .start(.routine($0))), [$0.name, $0.displayName]) }
            + [Item(choice: free, forms: ["自由训练", "随便练", "随便练练", "空白训练", "自由练", "free workout", "empty workout", "blank workout", "quick workout"].map(Self.words), parts: [], isFree: true)]   // l10n: 要听懂的说法
    }
    convenience init?(_ interpreter: VoiceInterpreter) {
        guard let context = interpreter.library.first?.modelContext else { return nil }
        self.init(interpreter, in: context)
    }

    /// 模板和训练日里排了的动作，最可能说到
    var planned: Set<String> { Set(days.flatMap { $0.items.map(\.exerciseKey) } + routines.flatMap { $0.sortedItems.compactMap { $0.exercise?.refKey } }) }
    /// 模板和训练日的名字，不含自由训练
    var names: [String] { items.filter { !$0.isFree }.map(\.choice.name) }
    func choice(named name: String) -> HomeChoice? { items.first { $0.choice.name == name }?.choice }

    // MARK: - 听懂

    /// 识别给出的几种写法，越靠前越有把握
    func read(_ texts: [String]) -> HomeReading? {
        guard let first = texts.first else { return nil }
        let top = read(first)
        if case .sure? = top { return top }
        if refuses(first) { return top }
        let others = texts.dropFirst().compactMap(read)
        return others.first { if case .sure = $0 { true } else { false } } ?? top ?? others.first
    }

    func read(_ text: String) -> HomeReading? {
        func says(_ pattern: String) -> Bool { VoiceHome.says(pattern, text) }
        if says(VoiceHome.Say.next) { return .sure(.answer(VoiceHome.next(today))) }
        let said = Said(text), named = exercise(in: text, said)
        if says(VoiceHome.Say.ask), let exercise = named?.exercise { return .sure(.answer(VoiceActionRunner.history(exercise, best: says(VoiceHome.Say.best)))) }
        let match = refuses(text) ? exactName(said) : match(said)
        if says(VoiceHome.Say.open) {
            // 「打开练背日」多半是想练
            if let match, says(VoiceHome.Say.look) { return .ask(choices(match)) }
            if let page = VoiceHome.page(text) { return .sure(.open(page.1, page.2)) }
        }
        // 「练我推」是卧推，不是「我」加「推」
        let isWhole = named.map { Said($0.rest).isEmpty } == true
        if let named, let exercise = named.exercise, isWhole, said.hasVerb, !named.isNear, let match, ExerciseNames.words(named.said).count > match.length { return .sure(.start(.exercise(exercise))) }
        if let match { return match.isSure ? .sure(items[match.items[0]].choice.command) : .ask(choices(match)) }
        guard !refuses(text) else { return nil }
        if says(VoiceHome.Say.free) { return .sure(.start(.free)) }
        if let named, let exercise = named.exercise {
            let choice = HomeChoice(name: exercise.displayName, command: .start(.exercise(exercise)))
            if isWhole, said.hasVerb, !named.isNear { return .sure(choice.command) }
            if isWhole && !named.isNear || said.hasVerb || says(VoiceHome.Say.start) { return .ask([choice]) }
        }
        // 只说了要开始，没说练什么
        if said.isEmpty, !said.words.isEmpty {
            if said.cores.contains(where: { $0.words.isEmpty && $0.verb == .strong }) || said.hasVerb && says(VoiceHome.Say.workout) { return .sure(today.command) }
            if says(VoiceHome.Say.workout) { return .ask([today]) }
        }
        return contained(said).map { .ask(choices($0)) }
    }

    /// 话里的动作名。读音只是相近时，去掉「开始」和客套以后要整句都是名字
    private func exercise(in text: String, _ said: Said) -> VoiceInterpreter.Mention? {
        if let named = interpreter.mentionBySound(in: text) { return named }
        return said.cores.lazy.dropFirst().compactMap { core in
            guard core.words.count > 1, let first = core.words.first, let last = core.words.last else { return nil }
            return self.interpreter.mentionBySound(in: String(text[first.range.lowerBound..<last.range.upperBound]))
        }.first
    }

    /// 说的只是「开始」，后面多半还有话
    func isJustStart(_ text: String) -> Bool { Said(text).isEmpty && !VoiceHome.says(VoiceHome.Say.workout, text) }

    /// 在说别的：没练、疼、昨天练的……
    func refuses(_ text: String) -> Bool {
        if VoiceHome.says(VoiceHome.Say.other, text) { return true }
        let said = Said(text)
        return said.words.last?.text == "了" && !said.cores.contains { $0.verb == .strong }   // l10n: 要听懂的说法
    }

    private func choices(_ match: Match) -> [HomeChoice] { match.items.prefix(3).map { items[$0].choice } }

    // MARK: - 比名字

    private func match(_ said: Said) -> Match? {
        // 名字，或者名字的简称
        var best: (sound: Sound, items: [Int], core: Said.Core, isOther: Bool, isExact: Bool)?
        for core in said.cores where !core.words.isEmpty {
            for (i, item) in items.enumerated() {
                for form in item.forms {
                    guard let own = Self.compare(Self.joined(core.words), form) else { continue }
                    let sound = max(own, core.sound)
                    let isOther = own != .same && isKnown(core.words, not: form)
                    if let old = best, (old.sound, old.isOther ? 1 : 0) <= (sound, isOther ? 1 : 0) {
                        if old.sound == sound, old.isOther == isOther, !old.items.contains(i) { best!.items.append(i) }
                    } else { best = (sound, [i], core, isOther, own == .same) }
                }
            }
        }
        if let best { return Match(items: best.items, sound: best.sound, isSure: best.items.count == 1 && isSure(best.sound, best.core, said, isExact: best.isExact, isOther: best.isOther), length: best.core.words.count) }
        // 名字对不上，按部位找
        let parts = said.cores.compactMap { core in Self.parts(of: core.words).map { (parts: $0.0, sound: max($0.1, core.sound), core: core, isExact: $0.1 == .same) } }.min { $0.sound < $1.sound }
        if let parts, let found = byPart(parts.parts) {
            return Match(items: found.items, sound: parts.sound, isSure: found.isSure && found.items.count == 1 && isSure(parts.sound, parts.core, said, isExact: parts.isExact, isOther: false), length: parts.core.words.count)
        }
        // 只说了名字的一部分：「上肢」和「上肢 A」
        for core in said.cores.reversed() where core.words.count > 1 || Self.parts(of: core.words)?.1 == .same {
            let words = Self.joined(core.words)
            let found = items.indices.compactMap { i in items[i].isFree ? nil : Self.position(of: words, in: items[i].forms[0]).map { (i, max($0.sound, core.sound)) } }.filter { $0.1 < .near }
            if let least = found.map(\.1).min() {
                let top = found.filter { $0.1 == least }.map(\.0)
                return Match(items: top, sound: least, isSure: top.count == 1 && isSure(least, core, said, isExact: false, isOther: false), length: core.words.count)
            }
        }
        return nil
    }

    /// 字对得上，或者音对得上又说了要练，就不用再问
    private func isSure(_ sound: Sound, _ core: Said.Core, _ said: Said, isExact: Bool, isOther: Bool) -> Bool {
        let isStrong = said.cores.contains { $0.verb == .strong && $0.sound < .near }
        return switch sound {
        case .same: true
        // 「来杯」只有一个同音字，要说了「开始」才算
        case .sound: !isOther && (isExact || isStrong || core.words.count > 1)
        case .near: !isOther && isStrong
        }
    }

    /// 整句就是名字，一字不差
    private func exactName(_ said: Said) -> Match? {
        items.indices.first { items[$0].forms[0].map(\.text) == said.words.map(\.text) }.map { Match(items: [$0], sound: .same, isSure: true) }
    }

    /// 话里有名字，但还有别的听不懂的
    private func contained(_ said: Said) -> Match? {
        let isStrong = said.cores.contains { $0.verb == .strong }
        var best: (count: Int, items: [Int])?
        for (i, item) in items.enumerated() {
            for form in item.forms where form.count > 1 {
                guard let hit = Self.position(of: form, in: said.words), hit.sound == .same || isStrong && hit.sound == .sound else { continue }
                if form.count > best?.count ?? 0 { best = (form.count, [i]) } else if form.count == best?.count, !best!.items.contains(i) { best!.items.append(i) }
            }
        }
        return best.map { Match(items: $0.items, sound: .same, isSure: false) }
    }

    /// 说的字本来就是另一个部位或另一个名字：「推日」不能悄悄当成「腿日」
    private func isKnown(_ words: ArraySlice<Word>, not form: [Word]) -> Bool {
        let text = words.map(\.text).joined()
        // 「推日」「练推日」里说的是「推」
        var bare = words
        if let tail = Say.dayTails.first(where: { bare.count > $0.count && bare.suffix($0.count).map(\.text) == $0 }) { bare = bare.dropLast(tail.count) }
        if let head = Say.trainHeads.first(where: { bare.count > $0.count && bare.prefix($0.count).map(\.text) == $0 }) { bare = bare.dropFirst(head.count) }
        return Self.parts(of: bare)?.1 == .same || text != form.map(\.text).joined() && items.contains { $0.forms.contains { $0.map(\.text).joined() == text } }
    }

    private func byPart(_ parts: Set<String>) -> (items: [Int], isSure: Bool)? {
        let named = items.indices.filter { items[$0].parts == parts }
        if !named.isEmpty { return (named, true) }
        let wider = items.indices.filter { parts.count > 1 && items[$0].parts.isSuperset(of: parts) }
        if !wider.isEmpty { return (wider, true) }
        guard parts.count == 1, let part = parts.first else { return nil }
        let muscles = Self.muscles[part] ?? Set([Muscle(rawValue: part)].compactMap { $0 })
        let trained = mainMuscles.indices.filter { mainMuscles[$0].map(muscles.contains) == true }
        return trained.isEmpty ? nil : (trained, Self.muscles[part] == nil || part == "arms")
    }

    /// 组数最多的部位；有两个一样多就不算
    private static func main(_ sets: [(Muscle?, Int)]) -> Muscle? {
        var counts: [Muscle: Int] = [:]
        for (muscle, count) in sets { if let muscle { counts[muscle, default: 0] += count } }
        guard let most = counts.values.max(), case let top = counts.filter({ $0.value == most }), top.count == 1 else { return nil }
        return top.first?.key
    }

    // MARK: - 没听懂时最可能的几个

    func nearest(_ texts: [String]) -> [HomeChoice] {
        let cores = texts.prefix(3).flatMap { Said($0).cores.map { Self.joined($0.words).map(\.soft) } }.filter { !$0.isEmpty }
        func likeness(_ core: [String], _ form: [String]) -> Double {
            // 字都在、只是顺序反了的也算像：「背连」；话里带着整个名字的，多出来几个字也算
            let inOrder = ExerciseNames.likeness(core, form), any = 0.9 * Double(Set(core).intersection(form).count) / Double(max(core.count, form.count))
            return max(inOrder, any, core.count > form.count && Set(form).isSubset(of: core) ? 0.5 : 0)
        }
        func likeness(_ item: Item) -> Double { cores.flatMap { core in item.forms.map { likeness(core, $0.map(\.soft)) } }.max() ?? 0 }
        let near = items.map { ($0.choice, likeness($0)) }.filter { $0.1 >= 0.34 }.enumerated().sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }.map(\.element)
        var found = near.filter { $0.1 >= 0.5 }.map(\.0)
        if let text = texts.first, let core = Said(text).cores.last?.words, core.count > 1, let first = core.first, let last = core.last, let named = interpreter.exerciseNamed(String(text[first.range.lowerBound..<last.range.upperBound])) {
            found.append(.init(name: named.exercise.displayName, command: .start(.exercise(named.exercise))))
        }
        found += near.map(\.0) + [today] + items.map(\.choice).filter { $0.name != tr("自由训练") }.prefix(2) + [items.last!.choice]
        var seen: Set<String> = []
        return Array(found.filter { seen.insert($0.title).inserted }.prefix(3))
    }

    // MARK: - 回答刚才问的

    enum Answer { case pick(HomeChoice), no, other(String) }

    func answer(_ text: String, to choices: [HomeChoice]) -> Answer {
        let said = Said(text), keys = said.words.map(\.key).joined()
        if choices.count == 1, interpreter.answer(text) == true || ["dui", "duide", "haode", "shide", "xing", "keyi", "yes", "yep", "yeah"].contains(keys) || said.isEmpty && said.cores.contains(where: { $0.verb == .strong }) { return .pick(choices[0]) }
        if interpreter.answer(text) == false { return .no }
        // 第二个、the second one
        if let n = VoiceHome.ordinals.firstIndex(where: { VoiceHome.says($0, text) }), n < choices.count { return .pick(choices[n]) }
        // 「不是，练胸」
        let rest = text.replacingOccurrences(of: VoiceHome.Say.notThat, with: "", options: [.regularExpression, .caseInsensitive])
        let offered = items.indices.filter { i in choices.contains { $0.title == items[i].choice.title } }
        if let match = match(Said(rest)), case let hits = match.items.filter(offered.contains), hits.count == 1, let hit = hits.first { return .pick(items[hit].choice) }
        return .other(rest)
    }

    // MARK: - 名字的几种叫法

    private static func item(_ choice: HomeChoice, _ names: [String]) -> Item {
        var forms: [[Word]] = [], parts: Set<String> = []
        func add(_ words: some Collection<Word>) { if !words.isEmpty, !forms.contains(where: { $0.map(\.text) == words.map(\.text) }) { forms.append(Array(words)) } }
        for name in names {
            // 「推日（减量）」说「推日」也行
            for text in [name, name.replacingOccurrences(of: #"[（(].*?[）)]"#, with: "", options: .regularExpression)] {
                let full = joined(words(text)[...])
                add(full)
                var short = full[...]
                if let tail = Say.dayTails.first(where: { short.count > $0.count && short.suffix($0.count).map(\.text) == $0 }) { short = short.dropLast(tail.count) }
                let heads = [full[...], short].map { words in Say.trainHeads.first { words.count > $0.count && words.prefix($0.count).map(\.text) == $0 }.map { words.dropFirst($0.count) } ?? words }
                // 「训练 A」不能只剩一个字母
                for words in [short] + heads where words.count > 1 || words.first.map({ $0.text.first?.isASCII != true || $0.text.count > 1 }) == true { add(words) }
                if parts.isEmpty { parts = Self.parts(of: heads[1]).flatMap { $0.1 == .same ? $0.0 : nil } ?? Self.muscles(in: full) }
            }
        }
        return Item(choice: choice, forms: forms.isEmpty ? [words(choice.name)] : forms, parts: parts)
    }

    /// 汉字按字、英文按词；数字写成汉字的读音，「第一天」和「第 1 天」才对得上
    fileprivate static func words(_ text: String) -> [Word] {
        ExerciseNames.words(text).map { word in
            guard let n = Say.digits[word.text] else { return word }
            return Word(key: Say.sounds[n - 1], text: "\(n)", range: word.range)
        }
    }

    /// 去掉中间的「和」「加」
    private static func joined(_ words: ArraySlice<Word>) -> [Word] {
        words.enumerated().filter { i, word in i == 0 || i == words.count - 1 || !Say.joints.contains(word.text) }.map(\.element)
    }

    static func compare(_ a: some Collection<Word>, _ b: some Collection<Word>) -> Sound? {
        guard a.count == b.count, !a.isEmpty else { return nil }
        if zip(a, b).allSatisfy({ $0.text == $1.text }) { return .same }
        if zip(a, b).allSatisfy({ $0.key == $1.key }) { return .sound }
        return zip(a, b).allSatisfy { $0.soft == $1.soft } ? .near : nil
    }

    private static func position(of part: [Word], in all: [Word]) -> (start: Int, sound: Sound)? {
        guard !part.isEmpty, part.count <= all.count else { return nil }
        return (0...(all.count - part.count)).compactMap { i in compare(part, all[i..<(i + part.count)]).map { (i, $0) } }.min { $0.1 < $1.1 }
    }

    /// 话里提到了哪个模板。叫法最长的优先，一样长的先比字再比音；还分不出来就都给
    static func routines(in text: String, _ routines: [Routine]) -> (routines: [Routine], range: Range<String.Index>)? {
        let said = words(text)
        var best: (length: Int, sound: Sound, range: Range<String.Index>, routines: [Routine])?
        for routine in routines {
            let forms = item(.init(name: routine.displayName, command: .start(.routine(routine))), [routine.name, routine.displayName]).forms
            for form in forms {
                guard let hit = position(of: form, in: said) else { continue }
                let end = hit.start + form.count
                // 一个字的「背」，和只是音相近的，后面要紧跟着「模板」
                if form.count == 1 || hit.sound == .near { guard said.count > end + 1, said[end].key == "mo", said[end + 1].key == "ban" else { continue } }
                if let old = best {
                    if (old.length, -old.sound.rawValue) > (form.count, -hit.sound.rawValue) { continue }
                    if old.length == form.count, old.sound == hit.sound {
                        if !old.routines.contains(where: { $0 === routine }) { best!.routines.append(routine) }
                        continue
                    }
                }
                best = (form.count, hit.sound, said[hit.start].range.lowerBound..<said[end - 1].range.upperBound, [routine])
            }
        }
        return best.map { ($0.routines, $0.range) }
    }

    // MARK: - 部位

    /// 整段说的都是部位才算：「背」「胸和三头」
    static func parts(of words: some Collection<Word>) -> (Set<String>, Sound)? {
        var rest = Array(joined(ArraySlice(words)))[...], found: Set<String> = [], worst = Sound.same
        while let first = rest.first {
            if Say.joints.contains(first.text), !found.isEmpty { rest.removeFirst(); continue }
            let hit = Say.parts.compactMap { part in rest.count >= part.words.count ? compare(rest.prefix(part.words.count), part.words).map { (part, $0) } : nil }.min { ($0.1, -$0.0.words.count) < ($1.1, -$1.0.words.count) }
            guard let hit else { return nil }
            found.insert(hit.0.id)
            worst = max(worst, hit.1)
            rest = rest.dropFirst(hit.0.words.count)
        }
        return found.isEmpty ? nil : (found, worst)
    }
    /// 名字里写到的肌群：「背 · 宽度」。「推举日」里的「推」不算
    private static func muscles(in words: [Word]) -> Set<String> {
        var found: Set<String> = [], i = 0
        while i < words.count {
            let hit = Say.parts.first { muscles[$0.id] == nil && i + $0.words.count <= words.count && compare(words[i..<(i + $0.words.count)], $0.words) == .same }
            if let hit { found.insert(hit.id) }
            i += hit?.words.count ?? 1
        }
        return found
    }
    /// 不是单独一块肌肉的说法
    private static let muscles: [String: Set<Muscle>] = [
        "arms": [.biceps, .triceps, .forearms], "push": [.chest, .shoulders, .triceps], "pull": [.back, .biceps, .traps],
        "upper": [.chest, .back, .shoulders, .biceps, .triceps, .traps], "lower": [.legs, .glutes, .calves],
    ]

    // MARK: - 一句话去掉客套和「开始」

    @MainActor
    private struct Said {
        enum Verb: Int { case none, weak, strong }
        struct Core { var words: ArraySlice<Word>, sound: Sound, verb: Verb }
        let words: [Word]
        /// 从一个字不去，到能去的都去掉
        let cores: [Core]
        /// 除了客套和「开始」没有别的
        var isEmpty: Bool { cores.contains { $0.words.isEmpty } }
        var hasVerb: Bool { cores.contains { $0.verb != .none && $0.sound < .near } }

        init(_ text: String) {
            let words = HomeMenu.words(text)
            self.words = words
            var fronts = [Core(words: words[...], sound: .same, verb: .none)]
            while let last = fronts.last, let next = Self.strip(last) { fronts.append(next) }
            cores = fronts.flatMap { front in
                var all = [front]
                while let last = all.last, let tail = Say.tails.first(where: { last.words.count >= $0.count && last.words.suffix($0.count).map(\.text) == $0 }) { all.append(.init(words: last.words.dropLast(tail.count), sound: last.sound, verb: last.verb)) }
                return all
            }
        }

        private static func strip(_ core: Core) -> Core? {
            if let head = Say.heads.first(where: { core.words.count >= $0.count && core.words.prefix($0.count).map(\.text) == $0 }) { return .init(words: core.words.dropFirst(head.count), sound: core.sound, verb: core.verb) }
            let hits = Say.verbs.compactMap { verb in core.words.count >= verb.words.count ? compare(core.words.prefix(verb.words.count), verb.words).map { (verb, $0) } : nil }
            // 越像越好，一样像就取长的
            guard let hit = hits.min(by: { ($0.1, -$0.0.words.count) < ($1.1, -$1.0.words.count) }) else { return nil }
            return .init(words: core.words.dropFirst(hit.0.words.count), sound: max(core.sound, hit.1), verb: Verb(rawValue: max(core.verb.rawValue, hit.0.verb.rawValue))!)
        }
    }

    // l10n: 以下是要听懂的说法，不是界面文字
    @MainActor
    private enum Say {
        private static func phrases(_ list: String) -> [[String]] { list.split(separator: "|").map { words(String($0)).map(\.text) }.sorted { $0.count > $1.count } }
        static let verbs: [(words: [Word], verb: Said.Verb)] = [
            (Said.Verb.strong, "开始|开启|启动|开练|开始练|开始做|开始了|开启了|启动了|start|begin|kick off|launch"),   // l10n: 要听懂的说法
            (.weak, "练|练习|来|做|搞|整|来练|来个|来一个|来次|来一次|练个|练练|做个|进行|进入|安排|打开|do|train|hit|work out|work on|let's|let's do|let's go|let's hit|open"),   // l10n: 要听懂的说法
        ].flatMap { verb, list in list.split(separator: "|").map { (words(String($0)), verb) } }
        static let heads = phrases("对|对的|对对|是|是的|行|没错|yes|yeah|yep|sure|right|那什么|嗯|呃|啊|哎|那|那个|那就|好|好的|好了|请|帮我|给我|我|我们|咱|咱们|我要|我想|想|要|准备|打算|现在|今天|今天的|今天就|今晚|今儿|就|先|可以|能|能不能|直接|马上|立刻|接下来|然后|一下|一下子|个|一个|的|这个|去|去练|训练|锻炼|ok|okay|please|hey|i|i'm|i want to|i wanna|i'd like to|want to|wanna|can you|can we|could you|we|me|let me|now|today|today's|my|the|a|an|some|just|go|going|gonna|to|ready to|time for|with|on")   // l10n: 要听懂的说法
        static let tails = phrases("那什么|那个|吧|了|啊|呀|呢|哦|嘛|哈|的|训练|锻炼|的训练|模板|模版|的模板|的模版|计划|的计划|好吗|可以吗|行吗|好不好|谢谢|那天|这天|的日子|一下|现在|今天|日|天|please|now|today|workout|session|routine|template|plan|training|day|thanks|for today")   // l10n: 要听懂的说法
        static let dayTails = phrases("日|天|训练|训练日|计划|模板|模版|课|day|workout|routine|session|training")   // l10n: 要听懂的说法
        static let trainHeads = phrases("练|训练")   // l10n: 要听懂的说法
        static let joints: Set<String> = ["和", "加", "与", "跟", "and", "plus"]   // l10n: 要听懂的说法
        static let digits: [String: Int] = {
            var all: [String: Int] = [:]
            for (i, names) in [["一", "one"], ["二", "two"], ["三", "three"], ["四", "four"], ["五", "five"], ["六", "six"], ["七", "seven"], ["八", "eight"], ["九", "nine"], ["十", "ten"]].enumerated() { for name in names + ["\(i + 1)"] { all[name] = i + 1 } }   // l10n: 要听懂的说法
            return all
        }()
        static let sounds = ["yi", "er", "san", "si", "wu", "liu", "qi", "ba", "jiu", "shi"]
        static let parts: [(id: String, words: [Word])] = [
            ("chest", "胸|胸部|胸肌|胸大肌|chest|pecs"), ("back", "背|背部|后背|背肌|背阔肌|back|lats"), ("legs", "腿|腿部|大腿|leg|legs|quads"), ("shoulders", "肩|肩部|肩膀|三角肌|shoulder|delts"),   // l10n: 要听懂的说法
            ("arms", "手臂|胳膊|臂|arm|arms"), ("biceps", "二头|二头肌|肱二头|肱二头肌|biceps|bicep"), ("triceps", "三头|三头肌|肱三头|肱三头肌|triceps|tricep"), ("forearms", "前臂|小臂|forearms"),   // l10n: 要听懂的说法
            ("traps", "斜方|斜方肌|traps"), ("glutes", "臀|臀部|屁股|glutes|butt"), ("calves", "小腿|calves|calf"), ("core", "核心|腹|腹部|腹肌|肚子|core|abs"), ("fullBody", "全身|full body|whole body"), ("cardio", "有氧|cardio"),   // l10n: 要听懂的说法
            ("push", "推|推类|push"), ("pull", "拉|拉类|pull"), ("upper", "上肢|上半身|上身|upper|upper body"), ("lower", "下肢|下半身|下身|lower|lower body"),   // l10n: 要听懂的说法
        ].flatMap { id, list in list.split(separator: "|").map { (id, words(String($0))) } }.sorted { $0.1.count > $1.1.count }
    }

    // MARK: - 告诉系统可能会听到什么

    /// 名字、简称、「开始/开启 + 名字」，最要紧的在前
    var hints: [String] {
        let names = items.filter { !$0.isFree }.map { item -> (full: String, short: String) in
            let name = item.choice.name.replacingOccurrences(of: #"[（(].*?[）)]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            let short = name.replacingOccurrences(of: #"(训练日|训练|日|天|\s+(day|workout))$"#, with: "", options: [.regularExpression, .caseInsensitive])   // l10n: 要听懂的说法
            return (name, short.count > 1 ? short : name)
        }
        let starts: [(String) -> String] = SpeechLanguage.current.locale.language.languageCode == .chinese ? [{ "开始" + $0 }, { "开启" + $0 }] : [{ "start " + $0 }]   // l10n: 要听懂的说法
        return names.map(\.full) + names.map(\.short) + starts.flatMap { start in names.flatMap { [start($0.full), start($0.short)] } }
    }
}
