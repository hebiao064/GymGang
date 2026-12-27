import Foundation
import SwiftData

/// 把听懂的成绩写进正在进行的训练：找到说的是哪个动作、哪一组，写好后能整体撤销
@MainActor
enum SpokenSetWriter {
    // MARK: - 哪个动作

    /// 说了动作名就用那个动作，没说就用正在做的。返回去掉动作名之后的话，免得名字里的数字被当成成绩。
    static func target(of text: String, in workout: Workout) -> (entry: WorkoutEntry, text: String)? {
        let current = current(in: workout)
        var best: (entry: WorkoutEntry, name: Range<String.Index>, length: Int)?
        for entry in workout.sortedEntries {
            for name in names(of: entry) {
                guard let range = text.range(of: name, options: [.caseInsensitive, .widthInsensitive]) else { continue }
                // 「上斜卧推」里也有「卧推」，取最长的；一样长时优先正在做的
                if let found = best, found.length > name.count || (found.length == name.count && entry !== current) { continue }
                best = (entry, range, name.count)
            }
        }
        if let best { return (best.entry, text.replacingCharacters(in: best.name, with: " ")) }
        return current.map { ($0, text) }
    }

    /// 完整的中英文名，加上去掉器材的简称：杠铃卧推 → 卧推，Barbell Bench Press → bench press
    static func names(of entry: WorkoutEntry) -> [String] {
        let stored = entry.exercise?.name ?? entry.exerciseName
        let full = [entry.title, stored, entry.exercise?.isCustom == true ? "" : AppLanguage.english[stored] ?? ""]
        let gear = ["杠铃", "哑铃", "壶铃", "绳索", "器械", "史密斯", "弹力带", "自重", "barbell ", "dumbbell ", "kettlebell ", "cable ", "machine ", "smith machine ", "band "]   // l10n: 要听懂的说法
        let short = full.flatMap { name in gear.map { name.replacingOccurrences(of: $0, with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces) } }
        return Array(Set((full + short).filter { $0.count >= ($0.first?.isASCII == true ? 4 : 2) }))
    }

    /// 正在做的动作：秒表在走的 > 刚打过勾的（超级组轮到谁就是谁）> 下一个没做完的
    static func current(in workout: Workout) -> WorkoutEntry? {
        if let running = SetStopwatch.shared.set?.entry, running.workout === workout { return running }
        let entries = workout.sortedEntries
        func sets(_ entry: WorkoutEntry, done: Bool) -> [SetEntry] { (entry.sets ?? []).filter { $0.isCompleted == done } }
        func isPending(_ entry: WorkoutEntry) -> Bool { !sets(entry, done: false).isEmpty }
        let latest = entries.compactMap { entry in sets(entry, done: true).compactMap(\.completedAt).max().map { (entry, $0) } }.max { $0.1 < $1.1 }?.0
        guard let latest, let index = entries.firstIndex(where: { $0 === latest }) else { return entries.first(where: isPending) ?? entries.first }
        let group = latest.supersetID.isEmpty ? [latest] : entries.filter { $0.supersetID == latest.supersetID }
        if let next = group.filter(isPending).min(by: { sets($0, done: true).count < sets($1, done: true).count }) { return next }
        return (entries[index...] + entries[..<index]).first(where: isPending) ?? latest
    }

    static func context(for entry: WorkoutEntry) -> SpokenSetParser.Context {
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        let equipment = entry.exercise?.equipment ?? .other, sets = entry.sortedSets
        return .init(mode: entry.mode, unit: unit,
                     barKg: [.barbell, .plateLoaded, .smith, .tBar].contains(equipment) ? BarWeight.current(for: equipment, unit: unit) : 0,
                     isHandheld: equipment == .dumbbell || equipment == .kettlebell,
                     planned: sets.first { !$0.isCompleted }?.values, last: sets.last(where: \.isCompleted)?.values)
    }

    // MARK: - 写入

    struct Undo {
        fileprivate var changed: [(set: SetEntry, old: SetValues)] = []
        fileprivate var completed: [SetEntry] = []
        fileprivate var added: [SetEntry] = []
    }

    /// 依次填进还没做的组，不够就加组，并从最后一组开始休息
    static func write(_ result: SpokenSetParser.Result, to entry: WorkoutEntry, in context: ModelContext, timer: RestTimer, at date: Date = Date()) -> Undo {
        var undo = Undo()
        var pending = entry.sortedSets.filter { !$0.isCompleted }
        // 说了「热身」就先填计划里的热身组
        if result.kind == .warmup, pending.contains(where: { $0.kind == .warmup }) { pending.removeAll { $0.kind != .warmup } }
        for (i, said) in result.sets.enumerated() {
            let set: SetEntry
            if pending.isEmpty {
                let known = entry.sets ?? []
                WorkoutService.addSet(to: entry, in: context)
                guard let new = entry.sortedSets.last(where: { set in !known.contains { $0 === set } }) else { break }
                undo.added.append(new)
                set = new
            } else {
                set = pending.removeFirst()
            }
            if SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
            let old = set.values
            var values = said
            values.kind = result.kind ?? old.kind
            values.incline = old.incline
            undo.changed.append((set, old))
            undo.completed.append(set)
            set.values = values
            // 换了重量，后面计划同重量的组也跟着换，这样接下来只说次数就行
            if entry.mode.usesReps, values.weightKg != old.weightKg, values.kind != .warmup {
                for next in pending where next.kind == old.kind && next.weightKg == old.weightKg {
                    undo.changed.append((next, next.values))
                    next.weightKg = values.weightKg
                }
            }
            if i == result.sets.count - 1 {
                WorkoutService.setCompleted(set, true, at: date, timer: timer)
            } else {
                set.isCompleted = true
                set.completedAt = date
            }
        }
        return undo
    }

    static func revert(_ undo: Undo, in context: ModelContext, timer: RestTimer) {
        func isAlive(_ set: SetEntry) -> Bool { !set.isDeleted && set.modelContext != nil && set.entry?.workout?.endedAt == nil }
        for set in undo.completed.reversed() where isAlive(set) { WorkoutService.setCompleted(set, false, timer: timer) }
        for (set, old) in undo.changed.reversed() where isAlive(set) { set.values = old }
        for set in undo.added where isAlive(set) { if let entry = set.entry { WorkoutService.remove(set, from: entry, in: context) } }
        try? context.save()
    }

    // MARK: - 说给用户看

    /// 「3 组 80 kg × 8」；各组不同时逐个列出
    static func summary(_ sets: [SetValues], mode: TrackingMode, unit: WeightUnit) -> String {
        func one(_ set: SetValues) -> String {
            let weight = "\(unit.number(set.weightKg)) \(unit.label)"
            switch mode {
            case .weightReps: return "\(weight) × \(set.reps)"
            case .bodyweight where set.weightKg > 0: return "+\(weight) × \(set.reps)"
            case .assisted: return "−\(weight) × \(set.reps)"
            default: return set.text(mode, unit: unit)
            }
        }
        guard let first = sets.first else { return "" }
        if sets.allSatisfy({ one($0) == one(first) }) { return sets.count > 1 ? tr("\(sets.count) 组 \(one(first))") : one(first) }
        return sets.map(one).joined(separator: ", ")
    }
}
