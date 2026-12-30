import Foundation
import SwiftData

// 从模板开始的训练练完后，和模板比哪里不一样，挑中的写回模板。
// 什么时候问在 TemplateAsk，界面在 TemplateAskPanel。内置计划的训练日还没做：它们记在 programDayID 里，这里不管。

/// 开始时模板的样子，只有这台手机记着。组数要和开始时比，才知道是不是自己加减过的；中途换了什么也记在这里
struct TemplateStart: Codable, Equatable {
    struct Item: Codable, Equatable {
        var key: String, sets: SetCount
        /// 中途换成了什么
        var now: String?
        /// 换之前已经做过几组、还留在训练里的动作
        var old: [String] = []
        /// 和谁一组
        var superset: String?
    }
    var workoutID: UUID
    var unit: String
    var items: [Item]

    // 不能用 training. 开头，那些会跟着备份走
    private static let key = "template.start"

    init(workoutID: UUID, unit: WeightUnit, items: [Item]) { (self.workoutID, self.unit, self.items) = (workoutID, unit.rawValue, items) }

    @MainActor
    init(_ workout: Workout, _ routine: Routine) {
        self.init(workoutID: workout.id, unit: .saved, items: routine.sortedItems.compactMap { item in
            item.exercise.map { Item(key: $0.refKey, sets: SetCount(item.planned.sets.map { $0.kind == .warmup }), superset: item.supersetID) }
        })
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
    static func read(for id: UUID) -> TemplateStart? {
        guard let data = UserDefaults.standard.data(forKey: key), let start = try? JSONDecoder().decode(Self.self, from: data), start.workoutID == id else { return nil }
        return start
    }

    /// 训练中换动作之前调用。组都做完了再「换」的，是接着练另一个，算新加的
    @MainActor
    static func replaced(_ entry: WorkoutEntry, by new: Exercise, in workout: Workout) {
        guard workout.routineID != nil, var start = read(for: workout.id), let old = entry.exercise?.refKey else { return }
        let sets = entry.sets ?? []
        guard sets.contains(where: { !$0.isCompleted && $0.kind != .warmup }) else { return }
        let nth = workout.sortedEntries.filter { $0.exercise === entry.exercise }.firstIndex { $0 === entry } ?? 0
        let same = start.items.indices.filter { (start.items[$0].now ?? start.items[$0].key) == old }
        // 换的是这次新加的
        guard nth < same.count else { return }
        start.items[same[nth]].now = new.refKey
        if sets.contains(where: \.isCompleted) { start.items[same[nth]].old.append(old) }
        start.save()
    }
}

extension WeightUnit {
    static var saved: WeightUnit { UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg }
}

/// 练完时的样子，在丢掉没做的组之前取下来
struct TemplateFacts: Codable, Equatable {
    /// 模板里的第几个这个动作。同一个动作可以在模板里出现两次
    struct Slot: Codable, Hashable { var key: String, n = 0 }
    struct Did: Codable, Equatable { var set: PlannedSet, isDone: Bool }
    struct Entry: Codable, Equatable {
        var key: String
        /// 训练里排第几个
        var order: Int
        /// 模板里的哪一项；空的是这次新加的。动作和它不一样就是换过的
        var slot: Slot?
        /// 开始时几组；空的不比组数
        var began: SetCount?
        /// 一共几组，算上没做的
        var ended: SetCount
        var sets: [Did]
        var rest: Int, superset: String
        /// 第一组什么时候做完的
        var startedAt: Date?
        /// 开始时和谁一组；空的不知道
        var beganSuperset: String?

        var isSwapped: Bool { slot.map { $0.key != key } ?? false }
        func did(warmup: Bool) -> [Did] { sets.filter { ($0.set.kind == .warmup) == warmup } }
        var worked: Bool { did(warmup: false).contains(where: \.isDone) }
    }
    var workoutID: UUID, routineID: UUID, startedAt: Date, endedAt: Date
    /// 开始时和结束时的单位
    var units: [String]
    /// 至少做完一组的，按做的先后
    var entries: [Entry]
    /// 手动删掉的
    var removed: [Slot]
    struct Idle: Codable, Equatable { var slot: Slot, superset: String }
    /// 模板里的、还在训练里但一组没做的，结束时和谁一组
    var idle: [Idle]?
    /// 开始时模板里的动作
    var began: [String]
}

extension TemplateFacts {
    /// 不是从模板开始的、一组都没做的，返回 nil
    @MainActor
    init?(_ workout: Workout, at end: Date, in context: ModelContext) {
        guard let id = workout.routineID else { return nil }
        var start = TemplateStart.read(for: workout.id)
        if start == nil {
            // 换了手机接着练的，不记得开始时的样子，就当模板没变过
            let routine = try? context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
            start = routine.map { TemplateStart(workout, $0) }
        }
        guard let start else { return nil }
        let rows = workout.sortedEntries.enumerated().map { i, entry in
            let sets = entry.sortedSets
            return Entry(key: entry.exercise?.refKey ?? "", order: i, slot: nil, began: nil, ended: SetCount(sets.map { $0.kind == .warmup }), sets: sets.map { set in
                Did(set: PlannedSet(reps: set.reps, weightKg: set.weightKg, kind: set.kind, durationSeconds: set.durationSeconds, distanceMeters: set.distanceMeters), isDone: set.isCompleted)
            }, rest: entry.restSeconds, superset: entry.supersetID, startedAt: sets.filter(\.isCompleted).compactMap(\.completedAt).min())
        }
        self.init(workoutID: workout.id, routineID: id, from: workout.startedAt, to: end, units: [start.unit, WeightUnit.saved.rawValue], rows, start.items)
    }

    /// 只用手表练的。手表上不能换动作，也不能删掉，只能跳过；没做的组已经不在里面了
    init?(_ record: WatchWorkout, endedAt: Date) {
        guard let id = record.routineID else { return nil }
        let rows = record.entries.enumerated().map { i, entry in
            Entry(key: entry.key, order: i, slot: nil, began: nil, ended: entry.ended ?? entry.count, sets: entry.sets.map { set in
                let v = set.values
                return Did(set: PlannedSet(reps: v.reps, weightKg: v.weightKg, kind: SetKind(rawValue: v.kind) ?? .normal, durationSeconds: v.seconds, distanceMeters: v.meters), isDone: set.isDone)
            }, rest: entry.rest, superset: entry.superset, startedAt: entry.sets.filter(\.isDone).compactMap(\.doneAt).min())
        }
        let items = record.entries.compactMap { entry in entry.began.map { TemplateStart.Item(key: entry.key, sets: $0) } }
        self.init(workoutID: record.id, routineID: id, from: record.startedAt, to: endedAt, units: [WeightUnit.saved.rawValue], rows, items)
        removed = []
    }

    /// 把训练里的动作和开始时模板里的一个个对上
    private init?(workoutID: UUID, routineID: UUID, from: Date, to: Date, units: [String], _ rows: [Entry], _ items: [TemplateStart.Item]) {
        var left = rows, found: [Entry] = [], removed: [Slot] = [], idle: [Idle] = [], seen: [String: Int] = [:]
        func claim(_ key: String) -> Entry? { left.firstIndex { $0.key == key }.map { left.remove(at: $0) } }
        let slots = items.map { item in
            defer { seen[item.key, default: 0] += 1 }
            return Slot(key: item.key, n: seen[item.key, default: 0])
        }
        let current = items.map { claim($0.now ?? $0.key) }
        for (i, item) in items.enumerated() {
            let earlier = item.old.compactMap(claim)
            var entry = current[i]
            // 换走又换回来的，两段合起来
            for part in earlier where part.key == entry?.key {
                guard let one = entry else { continue }
                entry?.sets = part.order < one.order ? part.sets + one.sets : one.sets + part.sets
                entry?.startedAt = [part.startedAt, one.startedAt].compactMap { $0 }.min()
            }
            // 换来的那个一组没做、又删了，或者撤销了：就当没换
            if entry.map({ $0.key != item.key && !$0.worked }) ?? true {
                let back = earlier.first { $0.key == item.key } ?? (item.now == nil ? nil : claim(item.key))
                if entry == nil, back == nil { removed.append(slots[i]) }
                entry = back
            }
            guard var entry else {
                // 换来的那个一组没做
                if let left = current[i] { idle.append(.init(slot: slots[i], superset: left.superset)) }
                continue
            }
            entry.slot = slots[i]
            entry.beganSuperset = item.superset
            if item.now == nil { entry.began = item.sets }
            if entry.sets.contains(where: \.isDone) { found.append(entry) } else { idle.append(.init(slot: slots[i], superset: entry.superset)) }
        }
        found += left.filter { !$0.key.isEmpty && $0.worked }
        guard !found.isEmpty else { return nil }
        found.sort { $0.order < $1.order }
        // 做的先后。有一个不知道时间的，就都按训练里排的
        if found.allSatisfy({ $0.startedAt != nil }) { found.sort { ($0.startedAt!, $0.order) < ($1.startedAt!, $1.order) } }
        // 有动作被从动作库里删了，对不上的那一项说不准是不是它
        if rows.contains(where: \.key.isEmpty) { removed = [] }
        self.init(workoutID: workoutID, routineID: routineID, startedAt: from, endedAt: to, units: units, entries: found, removed: removed, idle: idle, began: items.map(\.key))
    }
}

/// 这次和现在的模板哪里不一样。每次要用时重新算：开始以后模板可能在别处改过
@MainActor
struct TemplateDiff {
    struct Row {
        var item: RoutineItem?
        /// 空的：动作已经不在了，原样留着
        var exercise: Exercise?
        var plan: PlannedExercise
        init(_ item: RoutineItem) { (self.item, exercise, plan) = (item, item.exercise, item.planned) }
        init(_ exercise: Exercise, _ plan: PlannedExercise) { (self.exercise, self.plan) = (exercise, plan) }
    }
    struct Change: Identifiable, Equatable {
        enum Kind: String { case added, swapped, removed, superset, sets, warmups, weight }
        var id: String, kind: Kind, title: String, detail: String
        /// 「4 → 5 组」；新加的、换掉的没有 old，删掉的两个都没有
        var old = "", new = ""
    }

    let facts: TemplateFacts
    let rows: [Row]
    let changes: [Change]
    private let unit: WeightUnit
    private let exercises: [String: Exercise]
    /// 训练里第几个动作 → 模板里第几项
    private let matched: [Int: Int]
    private let supersets: TemplateSupersets

    init(_ facts: TemplateFacts, _ routine: Routine, unit: WeightUnit = .saved, in context: ModelContext) {
        self.facts = facts
        self.unit = unit
        let rows = routine.sortedItems.map(Row.init), exercises = context.exercisesByKey()
        (self.rows, self.exercises) = (rows, exercises)

        func place(_ slot: TemplateFacts.Slot) -> Int? {
            let same = rows.indices.filter { rows[$0].exercise != nil && rows[$0].plan.exerciseKey == slot.key }
            return slot.n < same.count ? same[slot.n] : nil
        }
        /// 开始以后在别处已经加进模板了
        func isAlreadyIn(_ key: String) -> Bool { rows.count { $0.plan.exerciseKey == key } > facts.began.count { $0 == key } }

        var matched: [Int: Int] = [:], new: [Int] = [], skipped: [Int: String] = [:], added: [Change] = [], swapped: [Change] = [], inside: [(Int, [Change])] = []
        for (e, entry) in facts.entries.enumerated() {
            guard let exercise = exercises[entry.key] else { continue }
            let id = "\(e)"
            guard let slot = entry.slot else {
                if entry.worked, !isAlreadyIn(entry.key) {
                    new.append(e)
                    added.append(.init(id: "added." + id, kind: .added, title: exercise.displayName, detail: tr("新加的动作"), new: tr("\(entry.did(warmup: false).count(where: \.isDone)) 组")))
                }
                continue
            }
            guard let r = place(slot), let old = rows[r].exercise else { continue }
            matched[e] = r
            // 只做了热身，还没真的轮起来
            if !entry.worked { skipped[r] = entry.superset }
            if entry.isSwapped {
                guard !isAlreadyIn(entry.key) else { skipped[r] = entry.superset; continue }
                swapped.append(.init(id: "swapped." + id, kind: .swapped, title: tr("\(old.displayName) 换成 \(exercise.displayName)"), detail: tr("换了动作"), new: tr("\(rows[r].plan.workSets) 组")))
                continue
            }
            var here: [Change] = []
            let plan = rows[r].plan
            if let n = Self.sets(entry, plan) { here.append(.init(id: "sets." + id, kind: .sets, title: exercise.displayName, detail: tr("组数"), old: "\(plan.workSets)", new: tr("\(n) 组"))) }
            if let n = Self.warmups(entry, plan) { here.append(.init(id: "warmups." + id, kind: .warmups, title: exercise.displayName, detail: tr("热身组", "count"), old: "\(plan.warmupSets)", new: tr("\(n) 组"))) }
            let weights = Self.weights(entry, plan, exercise, units: facts.units)
            if !weights.isEmpty {
                let isBarbell = exercise.equipment == .barbell, work = plan.sets.filter { $0.kind != .warmup }, at = weights.keys.sorted()
                let detail = at.count == work.count ? tr("重量") : tr("第 \(at.map { "\($0 + 1)" }.joined(separator: tr("、", "separator"))) 组的重量")
                here.append(.init(id: "weight." + id, kind: .weight, title: exercise.displayName, detail: detail,
                                  old: Self.range(at.map { exercise.mode.usesReps ? TrainingFlow.prefill(work[$0].weightKg, unit: unit, isBarbell: isBarbell) : work[$0].weightKg }, unit),
                                  new: Self.range(at.map { weights[$0]! }, unit) + " " + unit.label))
            }
            if !here.isEmpty { inside.append((r, here)) }
        }
        let removed = facts.removed.compactMap { slot in
            place(slot).map { r in Change(id: "removed.\(slot.key).\(slot.n)", kind: .removed, title: tr("去掉 \(rows[r].exercise?.displayName ?? "")", "title"), detail: tr("这次删掉了")) }
        }
        for item in facts.idle ?? [] { if let r = place(item.slot) { skipped[r] = item.superset } }
        let supersets = TemplateSupersets(facts, template: rows.map(\.plan.supersetID), done: matched.filter { skipped[$0.value] == nil }, added: new, idle: skipped,
                                          names: { exercises[facts.entries[$0].key]?.displayName ?? "" }, rowNames: { rows[$0].exercise?.displayName ?? tr("已删除的动作") })
        // 新加的和谁轮着做，写在它自己那一行；模板里原来的也变了，才另列一行
        for (i, e) in new.enumerated() where supersets.change(of: e) == nil {
            guard let id = supersets.groups[e] else { continue }
            let mates = facts.entries.indices.filter { $0 != e && supersets.groups[$0] == id }.compactMap { exercises[facts.entries[$0].key]?.displayName }
            if !mates.isEmpty { added[i].detail = tr("新加的动作，和\(mates.joined(separator: tr("、", "separator")))轮着做") }
        }
        (self.matched, self.supersets) = (matched, supersets)
        // 先是多了、少了哪个动作，再是谁和谁轮着做，然后按模板的顺序列组数和重量
        changes = added + swapped + removed + supersets.changes.map { .init(id: $0.id, kind: .superset, title: $0.title, detail: $0.detail) } + inside.sorted { $0.0 < $1.0 }.flatMap(\.1)
    }

    // MARK: 哪里不一样

    /// 自己加减过才算。没做完剩下的不算减少，加了没做的不算增加
    private static func count(began: Int, ended: Int, done: Int, now: Int) -> Int? {
        if ended > began { return done > began && done > now ? done : nil }
        return ended < began && ended < now ? ended : nil
    }
    private static func sets(_ entry: TemplateFacts.Entry, _ plan: PlannedExercise) -> Int? { counts(entry, plan).work.flatMap { $0 == 0 ? nil : $0 } }
    private static func warmups(_ entry: TemplateFacts.Entry, _ plan: PlannedExercise) -> Int? { counts(entry, plan).warmup }
    private static func counts(_ entry: TemplateFacts.Entry, _ plan: PlannedExercise) -> (work: Int?, warmup: Int?) {
        guard let began = entry.began else { return (nil, nil) }
        let done = SetCount(entry.sets.filter(\.isDone).map { $0.set.kind == .warmup }), ended = entry.ended
        func work(_ moved: Int) -> Int? { count(began: began.work, ended: ended.work + moved, done: done.work, now: plan.workSets) }
        func warmup(_ moved: Int) -> Int? { count(began: began.warmup, ended: ended.warmup + moved, done: done.warmup, now: plan.warmupSets) }
        // 改了类型却没做的，那边没算增加，这边也不算减少，不然一组就凭空没了
        let toWarmup = max(0, ended.warmup - max(began.warmup, done.warmup)), toWork = max(0, ended.work - max(began.work, done.work))
        return (work(ended.work < began.work ? min(toWarmup, began.work - ended.work) : 0), warmup(ended.warmup < began.warmup ? min(toWork, began.warmup - ended.warmup) : 0))
    }

    /// 第几个正式组要改成多重。模板里没写重量的每次都沿用上次，不用改；没做的组跟着模板里一样重、最后做完的那组
    private static func weights(_ entry: TemplateFacts.Entry, _ plan: PlannedExercise, _ exercise: Exercise, units: [String]) -> [Int: Double] {
        guard exercise.mode != .cardio else { return [:] }
        let work = plan.sets.filter { $0.kind != .warmup }, did = entry.did(warmup: false)
        var result: [Int: Double] = [:]
        for (i, set) in work.enumerated() where set.weightKg > 0 {
            let mine = did.indices.contains(i) && did[i].isDone ? i : did.indices.last { did[$0].isDone && $0 < work.count && work[$0].weightKg == set.weightKg }
            guard let mine, let kg = weight(did[mine], exercise), !isSame(kg, as: set.weightKg, exercise, units: units) else { continue }
            result[i] = kg
        }
        return result
    }
    /// 没填重量的不算
    private static func weight(_ did: TemplateFacts.Did, _ exercise: Exercise) -> Double? {
        did.set.weightKg > 0 || exercise.mode == .bodyweight || exercise.mode == .assisted ? did.set.weightKg : nil
    }

    /// kg 和 lb 换算带来的零头不算改动：模板写 60 kg，用磅的人开始时看到的就是 135 lb
    static func isSame(_ kg: Double, as planned: Double, _ exercise: Exercise, units: [String]) -> Bool {
        if abs(kg - planned) < 0.05 { return true }
        guard exercise.mode.usesReps else { return false }
        let isBarbell = exercise.equipment == .barbell, units = units.map { WeightUnit(rawValue: $0) ?? .kg }
        var shown = units.map { TrainingFlow.prefill(planned, unit: $0, isBarbell: isBarbell) }
        // 练到一半换了单位，没做的组又换算过一次
        if let from = units.first, let to = units.last, (from == .lb) != (to == .lb) { shown.append(TrainingFlow.loadable(shown[0], from: from, to: to, isBarbell: isBarbell)) }
        return shown.contains { abs($0 - kg) < 0.005 }
    }

    private static func range(_ kg: [Double], _ unit: WeightUnit) -> String {
        let (low, high) = (unit.number(kg.min() ?? 0), unit.number(kg.max() ?? 0))
        return low == high ? low : "\(low)–\(high)"
    }

    // MARK: 改成什么样

    /// 只改挑中的几处，别的照现在的模板
    func applying(_ ids: Set<String>) -> [Row] {
        var places = rows.enumerated().map { Place(row: $1, at: $0) }
        for (e, r) in matched {
            places[r].entry = e
            let entry = facts.entries[e]
            guard let exercise = exercises[entry.key], let old = rows[r].exercise else { continue }
            if entry.isSwapped {
                guard ids.contains("swapped.\(e)") else { continue }
                (places[r].row.exercise, places[r].row.plan) = (exercise, swap(rows[r].plan, old, exercise, entry))
            } else { places[r].row.plan = revise(rows[r].plan, exercise, entry, e, ids) }
        }
        for slot in facts.removed where ids.contains("removed.\(slot.key).\(slot.n)") {
            let same = rows.indices.filter { rows[$0].plan.exerciseKey == slot.key }
            if slot.n < same.count { places[same[slot.n]].isGone = true }
        }
        for (e, entry) in facts.entries.enumerated() where ids.contains("added.\(e)") {
            guard let exercise = exercises[entry.key] else { continue }
            insert(Row(exercise, new(exercise, entry)), e, into: &places)
        }
        for change in supersets.changes where ids.contains(change.id) { regroup(change, &places) }
        var result = places.filter { !$0.isGone }.map(\.row)
        // 只剩一个动作的超级组拆开
        for (i, id) in Supersets.normalized(result.map(\.plan.supersetID)).enumerated() where result[i].plan.supersetID != id { result[i].plan.supersetID = id }
        return result
    }

    private struct Place {
        var row: Row
        /// 模板里第几项；空的是新加的
        var at: Int?
        /// 训练里第几个动作
        var entry: Int?
        var isGone = false
    }

    /// 轮着做的排到一起，跟着先做的那个的位置，别的动作顺序不动。休息和训练里组成超级组时一样：组里统一用最长的
    private func regroup(_ change: TemplateSupersets.Change, _ places: inout [Place]) {
        // 有的模板只在组里最后一个动作上写休息，拆开前先看整组的
        let whole = Dictionary(places.map { ($0.row.plan.supersetID, $0.row.plan.restSeconds) }, uniquingKeysWith: max)
        var groups: [String] = [], rests: [String: Int] = [:]
        for i in places.indices {
            guard let id = places[i].entry.flatMap({ change.entries[$0] }) ?? places[i].at.flatMap({ change.idle[$0] }) else { continue }
            let plan = places[i].row.plan
            places[i].row.plan.supersetID = id
            if id.isEmpty {
                if plan.restSeconds == 0, let exercise = places[i].row.exercise { places[i].row.plan.restSeconds = places[i].entry.map { facts.entries[$0].rest }.flatMap { $0 > 0 ? $0 : nil } ?? exercise.effectiveRest() }
            } else {
                if !groups.contains(id) { groups.append(id) }
                rests[id] = max(rests[id] ?? 0, plan.restSeconds, plan.supersetID.isEmpty ? 0 : whole[plan.supersetID] ?? 0)
            }
        }
        for id in groups {
            var members = places.indices.filter { places[$0].row.plan.supersetID == id }
            for i in members { places[i].row.plan.restSeconds = rests[id]! }
            if change.isFormed { members.sort { (places[$0].entry ?? .max, $0) < (places[$1].entry ?? .max, $1) } }
            guard let first = members.first else { continue }
            let others = places.indices.filter { !members.contains($0) }
            places = (others.filter { $0 < first } + members + others.filter { $0 > first }).map { places[$0] }
        }
    }

    private func revise(_ plan: PlannedExercise, _ exercise: Exercise, _ entry: TemplateFacts.Entry, _ e: Int, _ ids: Set<String>) -> PlannedExercise {
        var warm = plan.sets.filter { $0.kind == .warmup }, work = plan.sets.filter { $0.kind != .warmup }
        let written = work.last?.weightKg ?? 0, weights = Self.weights(entry, plan, exercise, units: facts.units), takesWeight = ids.contains("weight.\(e)")
        if takesWeight { for (i, kg) in weights { work[i].weightKg = kg } }
        if ids.contains("sets.\(e)"), let n = Self.sets(entry, plan) {
            work.removeLast(max(0, work.count - n))
            let did = entry.did(warmup: false)
            while work.count < n {
                // 次数照模板的最后一组，重量用这次做的。重量那条没选，就还是模板的
                var set = work.last ?? PlannedSet()
                if written > 0, weights.isEmpty || takesWeight, let mine = did.indices.contains(work.count) && did[work.count].isDone ? did[work.count] : did.last(where: \.isDone), let kg = Self.weight(mine, exercise) {
                    set.weightKg = Self.isSame(kg, as: written, exercise, units: facts.units) ? written : kg
                }
                work.append(set)
            }
        }
        if ids.contains("warmups.\(e)"), let n = Self.warmups(entry, plan) {
            let did = entry.did(warmup: true).filter(\.isDone), hasWeight = warm.contains { $0.weightKg > 0 }
            warm.removeLast(max(0, warm.count - n))
            while warm.count < n {
                let mine = warm.count < did.count ? did[warm.count].set : did.last?.set ?? PlannedSet()
                // 模板的热身组没写重量时，开始训练按正式重量推算
                warm.append(PlannedSet(reps: mine.reps, weightKg: hasWeight ? mine.weightKg : 0, kind: .warmup, durationSeconds: mine.durationSeconds, distanceMeters: mine.distanceMeters))
            }
        }
        var result = plan
        result.sets = warm + work
        return result
    }

    /// 组数、次数留着，重量用新动作这次做的
    private func swap(_ plan: PlannedExercise, _ old: Exercise, _ new: Exercise, _ entry: TemplateFacts.Entry) -> PlannedExercise {
        var result = plan.replacing(old, with: new)
        result.restSeconds = entry.rest
        // 原来就没写重量，换了也一样沿用上次
        if old.mode.usesReps, plan.sets.allSatisfy({ $0.kind == .warmup || $0.weightKg == 0 }) { return result }
        let did = entry.did(warmup: false)
        for (n, i) in result.sets.indices.filter({ result.sets[$0].kind != .warmup }).enumerated() {
            guard let mine = did.indices.contains(n) && did[n].isDone ? did[n] : did.last(where: \.isDone) else { continue }
            result.sets[i].weightKg = mine.set.weightKg
        }
        return result
    }

    /// 只带做完的组。别的动作都没写重量（从训练存成的模板）时，它也不写，和它们一样每次沿用上次
    private func new(_ exercise: Exercise, _ entry: TemplateFacts.Entry) -> PlannedExercise {
        let weighted = rows.filter { $0.exercise?.mode.usesReps == true }
        let follows = !weighted.isEmpty && weighted.allSatisfy { $0.plan.sets.allSatisfy { $0.weightKg == 0 } }
        let sets = entry.sets.filter(\.isDone).map { did -> PlannedSet in
            var set = did.set
            if set.kind != .warmup { set.kind = .normal }
            if follows || set.kind == .warmup { set.weightKg = 0 }
            return set
        }
        return PlannedExercise(exercise.refKey, sets: sets, rest: entry.rest)
    }

    /// 放在练的时候的位置：排在它前面做的那个动作后面。和谁轮着做，就挨着谁
    private func insert(_ row: Row, _ e: Int, into places: inout [Place]) {
        let entry = facts.entries[e]
        var place = Place(row: row, entry: e)
        func group(at i: Int) -> ClosedRange<Int> {
            let id = places[i].row.plan.supersetID
            guard !id.isEmpty else { return i...i }
            var (low, high) = (i, i)
            while low > 0, places[low - 1].row.plan.supersetID == id { low -= 1 }
            while high + 1 < places.count, places[high + 1].row.plan.supersetID == id { high += 1 }
            return low...high
        }
        // 模板里原来的也变了的，跟着那一行走
        let id = supersets.change(of: e) == nil ? supersets.groups[e] : nil
        let mates = places.indices.filter { i in id != nil && !places[i].isGone && places[i].entry.map { supersets.groups[$0] == id } ?? false }
        if let mate = mates.last(where: { places[$0].entry! < e }) ?? mates.first {
            if places[mate].row.plan.supersetID.isEmpty { places[mate].row.plan.supersetID = entry.superset }
            place.row.plan.supersetID = places[mate].row.plan.supersetID
            let around = group(at: mate), rest = max(row.plan.restSeconds, places[around].map(\.row.plan.restSeconds).max() ?? 0)
            place.row.plan.restSeconds = rest
            for i in around { places[i].row.plan.restSeconds = rest }
            let isFirst = mates.allSatisfy { facts.entries[places[$0].entry!].order > entry.order }
            return places.insert(place, at: isFirst ? around.lowerBound : around.upperBound + 1)
        }
        let before = places.indices.filter { places[$0].entry.map { $0 < e } ?? false }.max { places[$0].entry! < places[$1].entry! }
        places.insert(place, at: before.map { group(at: $0).upperBound + 1 } ?? 0)
    }
}
