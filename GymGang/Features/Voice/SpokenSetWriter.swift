import Foundation
import SwiftData

/// 把听懂的成绩写进正在进行的训练：找到该记到哪一组，写好后能整体撤销
@MainActor
enum SpokenSetWriter {
    // MARK: - 哪个动作

    /// 正在做的动作：秒表在走的 > 刚打过勾的（超级组轮到谁就是谁）> 下一个没做完的
    static func current(in workout: Workout) -> WorkoutEntry? {
        if let running = SetStopwatch.shared.set?.entry, running.workout === workout { return running }
        let entries = workout.sortedEntries
        func sets(_ entry: WorkoutEntry, done: Bool) -> [SetEntry] { (entry.sets ?? []).filter { $0.isCompleted == done } }
        func isPending(_ entry: WorkoutEntry) -> Bool { !sets(entry, done: false).isEmpty }
        let latest = entries.compactMap { entry in sets(entry, done: true).compactMap(\.completedAt).max().map { (entry, $0) } }.max { $0.1 < $1.1 }?.0
        guard let latest, let index = entries.firstIndex(where: { $0 === latest }) else { return entries.first(where: isPending) ?? entries.first }
        let group = latest.supersetID.isEmpty ? [latest] : entries.filter { $0.supersetID == latest.supersetID }
        func after(_ entry: WorkoutEntry) -> [WorkoutEntry] { group.firstIndex { $0 === entry }.map { Array(group[($0 + 1)...] + group[...$0]) } ?? group }
        // 热身不占一轮：先把热身轮完，再接着轮正式组。不然插进一组热身，后面两个动作就错开了
        let done = group.flatMap { sets($0, done: true) }.filter { $0.completedAt != nil }
        if group.count > 1, TrainingFlow.lastDone(done)?.kind == .warmup {
            if let next = after(latest).first(where: { TrainingFlow.pending($0)?.kind == .warmup }) { return next }
            if let work = TrainingFlow.lastDone(done.filter { $0.kind != .warmup })?.entry { if let next = after(work).first(where: isPending) { return next } }
            // 还没做过正式组，从最先热身的那个开始
            else if let first = done.min(by: { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) })?.entry, isPending(first) { return first }
        }
        // 从刚做的那个往后轮。半路才组成一组的，两边做过的组数不一样，不能按谁做得少来挑
        if let next = after(latest).first(where: isPending) { return next }
        return (entries[index...] + entries[..<index]).first(where: isPending) ?? latest
    }

    static func context(for entry: WorkoutEntry) -> SpokenSetParser.Context {
        let sets = entry.sortedSets
        return context(mode: entry.mode, equipment: entry.exercise?.equipment ?? .other, planned: sets.first { !$0.isCompleted }?.values, last: sets.last(where: \.isCompleted)?.values)
    }

    static func context(mode: TrackingMode, equipment: Equipment, planned: SetValues?, last: SetValues?) -> SpokenSetParser.Context {
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        return .init(mode: mode, unit: unit,
                     barKg: [.barbell, .plateLoaded, .smith, .tBar].contains(equipment) ? BarWeight.current(for: equipment, unit: unit) : 0,
                     isHandheld: equipment == .dumbbell || equipment == .kettlebell,
                     planned: planned, last: last)
    }

    // MARK: - 写入

    struct Undo {
        /// 改之前和当时写进去的
        fileprivate struct Change { let set: SetEntry, old: SetValues, new: SetValues }
        /// 说的一组，以及只是跟着它换重量、还没做的组
        fileprivate struct Logged { let change: Change, isAdded: Bool, date: Date, followers: [Change], isDone: Bool }
        fileprivate let unit: LoadUnit
        fileprivate var logged: [Logged] = []
        var first: SetEntry? { logged.first?.change.set }
        /// 没有要做的组了，第一组就是新加的
        var addsFirst: Bool { logged.first?.isAdded == true }
    }

    /// 依次填进还没做的组，不够就加组，并从最后一组开始休息。isDone 为 false 时只填好，不打勾，也不碰休息和秒表
    static func write(_ result: SpokenSetParser.Result, to entry: WorkoutEntry, in context: ModelContext, timer: RestTimer, at date: Date = Date(), isDone: Bool = true) -> Undo {
        var undo = Undo(unit: LoadUnit(entry))
        var pending = entry.sortedSets.filter { !$0.isCompleted }
        // 说了「热身」就先填计划里的热身组，不够再把后面的正式组改成热身
        if result.kind == .warmup { pending = pending.filter { $0.kind == .warmup } + pending.filter { $0.kind != .warmup } }
        for (i, said) in result.sets.enumerated() {
            let set: SetEntry, isAdded = pending.isEmpty
            if isAdded {
                let known = entry.sets ?? []
                WorkoutService.addSet(to: entry, in: context)
                guard let new = entry.sortedSets.last(where: { set in !known.contains { $0 === set } }) else { break }
                set = new
            } else {
                set = pending.removeFirst()
            }
            if isDone, SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
            let old = set.values
            var values = said
            values.kind = result.kind ?? old.kind
            values.incline = old.incline
            set.values = values
            var followers: [Undo.Change] = []
            // 换了重量，后面计划同重量的组也跟着换，这样接下来只说次数就行
            if entry.mode.usesReps, values.weightKg != old.weightKg, values.kind != .warmup {
                for next in pending where next.kind == old.kind && next.weightKg == old.weightKg {
                    let before = next.values
                    next.weightKg = values.weightKg
                    followers.append(.init(set: next, old: before, new: next.values))
                }
            }
            undo.logged.append(.init(change: .init(set: set, old: old, new: values), isAdded: isAdded, date: date, followers: followers, isDone: isDone))
            guard isDone else { continue }
            if i == result.sets.count - 1 {
                WorkoutService.setCompleted(set, true, at: date, timer: timer)
            } else {
                set.isCompleted = true
                set.completedAt = date
            }
        }
        if !isDone { try? context.save() }
        return undo
    }

    /// 后来在手机或手表上做完、改过的是新成绩，留着不动。休息由 VoiceLogger 按整句话恢复。
    static func revert(_ undo: Undo, rebuilt: Rebuilt, in context: ModelContext) -> VoiceUndo {
        func isAlive(_ set: SetEntry) -> Bool { !set.isDeleted && set.modelContext != nil && set.entry?.workout?.endedAt == nil }
        var isUndone = false, isKept = false
        for logged in undo.logged.reversed() {
            let set = rebuilt[logged.change.set]
            if isAlive(set), !logged.isDone {
                // 只是填好的：后来做完了就留着，自己改过的那几项也留着
                if set.isCompleted {
                    isKept = true
                    continue
                }
                if logged.isAdded, let entry = set.entry {
                    WorkoutService.remove(set, from: entry, in: context)
                    isUndone = true
                } else {
                    let before = set.values, isIntact = restore(set, logged.change, undo.unit)
                    if isIntact || set.values != before { isUndone = true }
                    if !isIntact { isKept = true }
                }
            } else if isAlive(set) {
                let isDone = set.isCompleted
                // 改过数值，或者取消后又重新打了勾。跟着它换的重量也留着。
                if isDone, set.values != logged.change.new || abs((set.completedAt ?? .distantPast).timeIntervalSince(logged.date)) >= 1 {
                    isKept = true
                    continue
                }
                isUndone = true
                if logged.isAdded, let entry = set.entry {
                    WorkoutService.remove(set, from: entry, in: context)
                } else if isDone {
                    (set.isCompleted, set.completedAt) = (false, nil)
                    set.values = logged.change.old
                    set.weightKg = undo.unit.now(logged.change.old.weightKg)
                } else {
                    restore(set, logged.change, undo.unit)
                }
            }
            for follower in logged.followers {
                let set = rebuilt[follower.set]
                guard isAlive(set) else { continue }
                if !set.isCompleted, restore(set, follower, undo.unit) { isUndone = true } else { isKept = true }
            }
        }
        try? context.save()
        return isUndone ? (isKept ? .partly : .done) : .refused(.message(tr("这一组后来改过，没有撤销")))
    }

    /// 逐项恢复。后来改过的那几项留着，返回 false。
    @discardableResult
    private static func restore(_ set: SetEntry, _ change: Undo.Change, _ unit: LoadUnit) -> Bool {
        var values = set.values, isIntact = true
        func back<T: Equatable>(_ field: WritableKeyPath<SetValues, T>) {
            guard change.old[keyPath: field] != change.new[keyPath: field] else { return }
            if values[keyPath: field] == change.new[keyPath: field] { values[keyPath: field] = change.old[keyPath: field] } else { isIntact = false }
        }
        if change.old.weightKg != change.new.weightKg {
            if unit.isSame(values.weightKg, as: change.new.weightKg) { values.weightKg = unit.now(change.old.weightKg) } else { isIntact = false }
        }
        back(\.reps)
        back(\.durationSeconds)
        back(\.distanceMeters)
        back(\.incline)
        back(\.rpe)
        back(\.kind)
        set.values = values
        return isIntact
    }

    /// 记的时候用的单位。之后换了磅或公斤，没做的组会换算成能装出来的重量，那不算用户改过。
    @MainActor
    fileprivate struct LoadUnit {
        private let unit = LoadUnit.current, conversions = TrainingFlow.conversions
        private let isBarbell: Bool, usesReps: Bool

        init(_ entry: WorkoutEntry) { (isBarbell, usesReps) = (entry.exercise?.equipment == .barbell, entry.mode.usesReps) }

        /// 还是写进去的重量，或者只是换算过
        func isSame(_ kg: Double, as written: Double) -> Bool {
            guard usesReps, conversions != TrainingFlow.conversions else { return kg == written }
            let there = TrainingFlow.loadable(written, from: unit, to: other, isBarbell: isBarbell), back = TrainingFlow.loadable(there, from: other, to: unit, isBarbell: isBarbell)
            return [written, there, back].contains { abs($0 - kg) < 0.001 }
        }
        /// 原来的重量，在现在的单位下是多少
        func now(_ kg: Double) -> Double {
            usesReps && (LoadUnit.current == .lb) != (unit == .lb) ? TrainingFlow.loadable(kg, from: unit, to: other, isBarbell: isBarbell) : kg
        }

        private var other: WeightUnit { unit == .lb ? .kg : .lb }
        private static var current: WeightUnit { UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg }
    }

    // MARK: - 说给用户看

    /// 「3 组 80 kg × 8」；各组不同时逐个列出
    static func summary(_ sets: [SetValues], mode: TrackingMode, unit: WeightUnit) -> String {
        func one(_ set: SetValues) -> String {
            let weight = "\(unit.number(set.weightKg)) \(unit.label)"
            switch mode {
            // 还没定重量时只说次数
            case .weightReps where set.weightKg == 0, .assisted where set.weightKg == 0: return set.text(.bodyweight, unit: unit)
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
