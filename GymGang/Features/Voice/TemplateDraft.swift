import Foundation
import SwiftData

/// 用语音新建或要改的模板。点了「存好」才写进去，之前只在内存里
@MainActor
struct TemplateDraft {
    struct Row: Identifiable {
        let id = UUID()
        var exercise: Exercise
        var plan: PlannedExercise
        /// 改现有模板时，原来的那一项
        var item: RoutineItem?
    }
    /// 名字对不上，等人选
    struct Doubt: Identifiable {
        let id = UUID()
        let said: String
        let options: [Exercise]
        fileprivate let amount: TemplateStep.Amount
        /// 选好以后放在哪一行后面
        fileprivate let after: UUID?
    }

    /// 改哪个；空的是新建
    let routine: Routine?
    private let original: [Row]
    private let originalName: String
    /// 别的模板的名字
    private let taken: [String]
    /// 用户说的或改的名字；没说就是空的，按部位取
    var givenName = ""
    var rows: [Row] = []
    private(set) var doubts: [Doubt] = []
    /// 没听懂的几段原话
    private(set) var missed: [String] = []
    /// 要告诉用户的别的情况
    private(set) var notes: [String] = []
    /// 还在一个一个加，说「好了」才到确认
    var isBuilding: Bool
    /// 知道重名，就要这样叫
    var keepsName = false
    /// 刚说到的动作，「4 组」指它
    private var last: UUID?

    init(name: String = "", among routines: [Routine] = []) {
        (routine, original, originalName, givenName, isBuilding) = (nil, [], "", name, true)
        taken = routines.flatMap { [$0.name, $0.displayName] }
    }

    init(_ routine: Routine, among routines: [Routine] = []) {
        taken = routines.filter { $0 !== routine }.flatMap { [$0.name, $0.displayName] }
        let rows = routine.sortedItems.compactMap { item in item.exercise.map { Row(exercise: $0, plan: item.planned, item: item) } }
        (self.routine, original, originalName, givenName, self.rows, isBuilding) = (routine, rows, routine.name, routine.name, rows, false)
    }

    var isNew: Bool { routine == nil }
    var name: String {
        if !givenName.isEmpty { return givenName }
        let name = TemplateNaming.name(for: rows)
        return isTaken(name) ? free(name) : name
    }
    private func isTaken(_ name: String) -> Bool { taken.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
    /// 推日 → 推日 2
    private func free(_ name: String) -> String { (2...).lazy.map { "\(name) \($0)" }.first { !isTaken($0) }! }
    /// 和别的模板重名，要先问是换个名字还是就这样叫。返回可以换成什么
    var otherName: String? { !keepsName && (isNew || name != originalName) && isTaken(name) ? free(name) : nil }
    var isChanged: Bool { name != originalName || rows.map(\.id) != original.map(\.id) || zip(rows, original).contains { !$0.0.plan.isSame(as: $0.1.plan) || $0.0.exercise !== $0.1.exercise } }
    /// 都定下来了，可以存
    var isReady: Bool { !rows.isEmpty && doubts.isEmpty && isChanged && otherName == nil }

    // MARK: - 照说的改

    mutating func apply(_ steps: [TemplateStep]) {
        (missed, notes) = ([], [])
        for step in steps { apply(step) }
        if isNew, !givenName.isEmpty { givenName = TemplateNaming.spelled(givenName, rows) }
    }

    private mutating func apply(_ step: TemplateStep) {
        func index(_ exercise: Exercise) -> Int? { rows.firstIndex { $0.exercise === exercise } }
        switch step {
        case .name(let name): if !name.isEmpty { (givenName, keepsName) = (name, false) }
        case .keepName: keepsName = true
        case .put(let exercise, let amount):
            guard let i = index(exercise) else { return insert(exercise, amount, after: rows.last?.id) }
            last = rows[i].id
            if !change(i, amount) { notes.append(tr("\(exercise.displayName)已经在里面了")) }
        case .change(let exercise, let amount):
            guard let i = exercise.map(index) ?? rows.firstIndex(where: { $0.id == last }) ?? (rows.count == 1 ? 0 : nil) else { return note(missing: exercise) }
            last = rows[i].id
            _ = change(i, amount)
        case .changeAll(let amount): for i in rows.indices { _ = change(i, amount) }
        case .remove(let exercise):
            guard let i = index(exercise) else { return note(missing: exercise) }
            remove(rows[i].id)
        case .removeLast: if let last { remove(last) }
        case .replace(let old, let new, let amount):
            guard let i = index(old) else { return note(missing: old) }
            guard index(new) == nil else { return notes.append(tr("\(new.displayName)已经在里面了")) }
            rows[i].plan = rows[i].plan.replacing(old, with: new)
            rows[i].exercise = new
            last = rows[i].id
            _ = change(i, amount)
        case .unsure(let said, let options, let amount): doubts.append(.init(said: said, options: options, amount: amount, after: rows.last?.id))
        case .missed(let text): missed.append(text)
        case .done, .cancel: break
        }
    }

    private mutating func note(missing exercise: Exercise?) { notes.append(exercise.map { tr("里面没有\($0.displayName)") } ?? tr("先说是哪个动作")) }

    private mutating func insert(_ exercise: Exercise, _ amount: TemplateStep.Amount, after: UUID?) {
        // 组数、重量和次数先照手动新建的默认来，再改说到的
        let row = Row(exercise: exercise, plan: PlannedExercise(default: exercise))
        let at = after.flatMap { id in rows.firstIndex { $0.id == id } }.map { $0 + 1 } ?? (after == nil ? 0 : rows.count)
        rows.insert(row, at: at)
        last = row.id
        _ = change(at, amount, isNew: true)
    }

    /// 返回有没有说到数。不合理的数不动，记下来
    private mutating func change(_ i: Int, _ amount: TemplateStep.Amount, isNew: Bool = false) -> Bool {
        var numbers = TemplateTalk.numbers(amount, for: rows[i].exercise)
        // 「加 4 组卧推」：里面还没有卧推，就是一共 4 组
        if isNew { numbers.isExtra = false }
        guard !numbers.isEmpty else { return false }
        guard numbers.isSane else {
            notes.append(tr("\(rows[i].exercise.displayName)的数字好像不对，先没改"))
            return true
        }
        rows[i].plan.take(numbers)
        return true
    }

    mutating func remove(_ id: UUID) {
        rows.removeAll { $0.id == id }
        let supersets = Supersets.normalized(rows.map(\.plan.supersetID))
        for i in rows.indices { rows[i].plan.supersetID = supersets[i] }
        if last == id { last = nil }
    }

    /// 选了像的几个里的一个；nil 是都不是
    mutating func settle(_ doubt: Doubt, as exercise: Exercise?) {
        doubts.removeAll { $0.id == doubt.id }
        guard let exercise else { return }
        if rows.contains(where: { $0.exercise === exercise }) { return apply(.put(exercise, doubt.amount)) }
        insert(exercise, doubt.amount, after: doubt.after)
    }

    // MARK: - 改前改后

    enum Line: Identifiable {
        case kept(Row), added(Row), changed(Row, from: Row), removed(Row)
        var id: UUID {
            switch self {
            case .kept(let row), .added(let row), .changed(let row, _), .removed(let row): row.id
            }
        }
    }
    /// 改现有模板时只列有变化的
    var changes: [Line] {
        let now = rows.compactMap { row -> Line? in
            guard let old = original.first(where: { $0.id == row.id }) else { return .added(row) }
            return old.exercise === row.exercise && old.plan.isSame(as: row.plan) ? nil : .changed(row, from: old)
        }
        return now + original.filter { old in !rows.contains { $0.id == old.id } }.map { .removed($0) }
    }
    var rename: (old: String, new: String)? { isNew || name == originalName ? nil : (originalName, name) }

    // MARK: - 存

    /// 存好以后返回怎么撤销。等确认的时候模板在别处改过，就不写，返回 nil
    func save(in context: ModelContext) -> (() -> VoiceUndo)? {
        guard let routine else {
            let new = RoutineService.create(name: name, items: rows.map(\.plan), in: context), saved = new.sortedItems.map(\.planned)
            return {
                guard new.isAvailable else { return .refused(.nothingToUndo) }
                // 存好以后又手动改过的，不能一撤销就没了
                guard new.sortedItems.map(\.planned).isSame(as: saved) else { return .refused(.cannotUndo) }
                RoutineService.delete(new, in: context)
                return .done
            }
        }
        guard routine.isAvailable, routine.name == originalName, routine.sortedItems.map(\.planned).isSame(as: original.map(\.plan)) else { return nil }
        RoutineService.rewrite(routine, name: name, rows.map { ($0.item, $0.exercise, $0.plan) }, in: context)
        let (name, saved, original, originalName) = (name, rows.map(\.plan), original, originalName)
        return {
            guard routine.isAvailable, routine.name == name, routine.sortedItems.map(\.planned).isSame(as: saved) else { return .refused(.cannotUndo) }
            RoutineService.rewrite(routine, name: originalName, original.map { ($0.item, $0.exercise, $0.plan) }, in: context)
            return .done
        }
    }
}

extension RoutineService {
    /// 把模板改成这几项。原来的项留着接着用，已经删掉的重新加。exercise 是空的：动作已经不在了，那一项原样留着
    static func rewrite(_ routine: Routine, name: String, _ rows: [(item: RoutineItem?, exercise: Exercise?, plan: PlannedExercise)], in context: ModelContext) {
        if routine.name != name { routine.name = name }
        for item in routine.sortedItems where !rows.contains(where: { $0.item === item }) {
            routine.items?.removeAll { $0 === item }
            context.delete(item)
        }
        for (i, row) in rows.enumerated() {
            let item: RoutineItem
            if let old = row.item, old.isAvailable, old.routine === routine {
                item = old
                if item.exercise !== row.exercise { item.exercise = row.exercise }
                if !item.planned.isSame(as: row.plan) { item.take(row.plan) }
            } else if let exercise = row.exercise { item = add(exercise, row.plan, to: routine, in: context) } else { continue }
            if item.order != i { item.order = i }
        }
        normalizeSupersets(routine)
        ProgramService.commit(context)
    }
}

extension PlannedExercise {
    /// 内容一样，不看标识
    func isSame(as other: PlannedExercise) -> Bool {
        (exerciseKey, sets, restSeconds, note, supersetID) == (other.exerciseKey, other.sets, other.restSeconds, other.note, other.supersetID)
    }
}
extension [PlannedExercise] {
    func isSame(as other: [PlannedExercise]) -> Bool { count == other.count && zip(self, other).allSatisfy { $0.isSame(as: $1) } }
}

/// 模板叫什么
@MainActor
enum TemplateNaming {
    /// 没说名字时按主要练的部位取：练胸日、推日、全身
    static func name(for rows: [TemplateDraft.Row]) -> String {
        var sets: [Muscle: Int] = [:]
        for row in rows { sets[row.exercise.muscle, default: 0] += max(1, row.plan.workSets) }
        let total = sets.values.reduce(0, +)
        guard total > 0, let top = sets.max(by: { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }) else { return tr("新模板") }
        if top.value * 10 >= total * 6, let name = single(top.key) { return name }
        let muscles = Set(sets.keys).subtracting([.core, .cardio, .forearms])
        let push: Set<Muscle> = [.chest, .shoulders, .triceps], pull: Set<Muscle> = [.back, .biceps, .traps], lower: Set<Muscle> = [.legs, .glutes, .calves]
        if muscles.isSubset(of: push) { return trName(trKey("推日")) }
        if muscles.isSubset(of: pull) { return trName(trKey("拉日")) }
        if muscles.isSubset(of: lower) { return trName(trKey("腿日")) }
        return trName(muscles.isDisjoint(with: lower) && !muscles.contains(.fullBody) ? trKey("上肢") : trKey("全身"))
    }

    private static func single(_ muscle: Muscle) -> String? {
        switch muscle {
        case .chest: tr("练胸日")
        case .back, .traps: tr("练背日")
        case .legs, .calves: tr("练腿日")
        case .shoulders: tr("练肩日")
        case .biceps, .triceps, .forearms: tr("练手臂")
        case .glutes: tr("练臀日")
        case .core: tr("练核心")
        case .cardio: tr("有氧")
        default: nil
        }
    }

    /// 「退日」「连背日」：名字也会听错。读音和部位一样的字换回来；「推」「腿」同音，看里面练什么
    static func spelled(_ name: String, _ rows: [TemplateDraft.Row]) -> String {
        guard name.first?.isASCII == false, name.count <= 6 else { return name }
        let known: Set<Character> = Set("胸背腿肩臂臀推拉")   // l10n: 要听懂的说法
        // 「连背日」是「练背日」
        if name.contains(where: known.contains) {
            guard let first = ExerciseNames.words(name).first, first.key == "lian", first.text != "练", known.contains(name.dropFirst().first ?? " ") else { return name }   // l10n: 要听懂的说法
            return "练" + name.dropFirst()   // l10n: 要听懂的说法
        }
        let lower: Set<Muscle> = [.legs, .glutes, .calves], isLower = !rows.isEmpty && rows.allSatisfy { lower.contains($0.exercise.muscle) }
        // l10n: 以下是要听懂的说法，不是界面文字
        let sounds: [String: Character] = ["xiong": "胸", "bei": "背", "jian": "肩", "tun": "臀", "la": "拉", "tui": isLower ? "腿" : "推"]   // l10n: 要听懂的说法
        let words = ExerciseNames.words(name)
        // 「拉」「臂」太常见，只认「X日」「练X」「练X日」这几种样子
        guard let last = words.last, words.count >= 2, words.count <= 3 else { return name }
        let hasDay = last.key == "ri", hasTrain = words[0].key == "lian", at = hasTrain ? 1 : 0
        guard hasDay || hasTrain, words.count == 1 + (hasDay ? 1 : 0) + (hasTrain ? 1 : 0), let right = sounds[words[at].key] else { return name }
        return (hasTrain ? "练" : "") + String(right) + (hasDay ? "日" : "")   // l10n: 要听懂的说法
    }
}

extension TemplateDraft {
    /// 列表上面回的一句话
    var reply: String? {
        var parts = notes
        if !missed.isEmpty { parts.append(tr("没听懂「\(missed.joined(separator: tr("」「", "separator")))」") + (rows.isEmpty ? "" : tr("，听懂的都列在下面"))) }
        if isBuilding, rows.isEmpty, parts.isEmpty { return tr("说要加的动作，例如「加深蹲，4 组 8 个」。加完说「好了」") }
        return parts.isEmpty ? nil : parts.joined(separator: tr("；", "separator"))
    }

    /// 读屏念的整个列表
    var summary: String {
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        let lines = isNew ? rows.map { "\($0.exercise.displayName) \($0.detail(unit))" } : changes.map { line in
            switch line {
            case .kept(let row), .added(let row): tr("加上 \(row.exercise.displayName) \(row.detail(unit))")
            case .changed(let row, _): "\(row.exercise.displayName) \(row.detail(unit))"
            case .removed(let row): tr("去掉 \(row.exercise.displayName)")
            }
        }
        return ([trName(name)] + lines + doubts.map { tr("「\($0.said)」是哪个动作？") }).joined(separator: tr("，"))
    }
}

@MainActor
extension TemplateDraft.Row {
    /// 5 组 × 8 次 · 60 kg
    func detail(_ unit: WeightUnit, rest: Bool = false) -> String {
        let item = plan.loaded(unit, for: exercise)
        return item.setsText(mode: exercise.mode, unit: unit).map { "\(item.countText(rest: rest)) · \($0)" } ?? item.summary(mode: exercise.mode, unit: unit, rest: rest)
    }
}
