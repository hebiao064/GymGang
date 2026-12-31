import Foundation
import SwiftData

/// 说一句话能让 App 做的事。规则和大模型都只能从这里选，由 App 检查、执行。听懂了就直接做，做完都能撤销。
enum VoiceAction {
    case log(SpokenSetParser.Result, WorkoutEntry)
    /// 只说了重量和次数，没说做完：填进还没做的组，不打勾，不开始休息
    case fill(SpokenSetParser.Result, WorkoutEntry)
    /// 说的动作不在训练里：加进来并记下
    case logNew(SpokenSetParser.Result, Exercise)
    /// 改刚做完的那一组
    case correct(SetValues, SetEntry)
    /// plan 为空时按上次的成绩排，组数和手动加一样；有氧没说几组就是一次
    case add(Exercise, plan: [SetValues], startsNow: Bool, isGuess: Bool)
    case addSets(Int, WorkoutEntry)
    /// 「加一组热身」：插在接下来的正式组前面。说了重量、次数就带上
    case addWarmups(Int, WorkoutEntry, SetValues?)
    /// 「这组是热身」：只换类型，重量和次数不动
    case setKind(SetKind, [SetEntry])
    /// 「加一点」「轻一点」：还没做的这组加减一下，和点加减号一样。true 是加
    case nudge(SetEntry, Bool)
    case replace(WorkoutEntry, Exercise)
    case remove(WorkoutEntry)
    case setRest(Int, WorkoutEntry)
    case extendRest(Int)
    case skipRest
    /// 换到后面没做完的动作；没有了就说一声，不会结束训练
    case next
    case undo
    case finishWorkout
    case history(Exercise, best: Bool)

    /// 话可能还没说全，或者听错了
    var isUnsure: Bool {
        switch self {
        case .log(let result, _), .fill(let result, _), .logNew(let result, _): result.isUnsure
        case .add(_, _, _, let isGuess): isGuess
        default: false
        }
    }
}

/// 撤销得怎么样
enum VoiceUndo: Equatable {
    case done
    /// 后来做完或改过的留着没动，要告诉用户
    case partly
    /// 什么都没动
    case refused(VoiceError)

    /// false：后面又做了几组
    init(_ isDone: Bool) { self = isDone ? .done : .refused(.cannotUndo) }
    /// 一句话里的几件事合起来
    init(_ all: [VoiceUndo]) {
        let refused = all.filter { if case .refused = $0 { true } else { false } }
        self = refused.count == all.count ? refused.first ?? .done : all.allSatisfy { $0 == .done } ? .done : .partly
    }
}

/// 一句话说之前和说完时的休息
@MainActor
struct RestChange {
    let before: RestTimer.Rest?, start: Date
    let after: RestTimer.Rest?, end = Date()
    let workout: Workout, timer: RestTimer

    /// 回到说之前的那次，按真实时间接着走；已经走完就不再开始。后来的休息不动。
    func undo() {
        guard before != after, workout.modelContext != nil, workout.endedAt == nil else { return }
        let done = workout.completedSets.compactMap(\.completedAt)
        if let now = timer.current {
            guard now.start == after?.start else { return }
            // 这句话里有一组后来改过、留了下来，这次休息是它的
            if now.start != before?.start, done.contains(where: { $0 >= start && abs($0.timeIntervalSince(now.start)) < 1 }) { return }
        } else {
            // 自己跳过了休息，或者又做完了一组
            if let after, RestTimer.isAlive(after, now: Date()) { return }
            if done.contains(where: { $0 > end }) { return }
        }
        timer.resume(before)
    }
}

/// 做完之后告诉用户什么、怎么撤销
@MainActor
struct VoiceOutcome {
    var note: VoiceLogger.Note
    var entry: WorkoutEntry?
    /// 刚记上或填好的第一组
    var set: SetEntry?
    /// 这一组原来没有，是新加的
    var isAdded = false
    /// 休息不用管，由 VoiceLogger 按整句话恢复
    var undo: (() -> VoiceUndo)?
    /// 过了撤销时间才做的事
    var commit: (() -> Void)?

    init(note: VoiceLogger.Note, entry: WorkoutEntry? = nil, set: SetEntry? = nil, undo: (() -> VoiceUndo)? = nil) { (self.note, self.entry, self.set, self.undo) = (note, entry, set, undo) }
}

@MainActor
struct VoiceActionRunner {
    let workout: Workout
    let context: ModelContext
    let timer: RestTimer
    /// 正在做的动作
    let current: WorkoutEntry?
    /// 一句话用一个 runner，撤销时几件事共用
    private let rebuilt = Rebuilt()

    init(workout: Workout, context: ModelContext, timer: RestTimer, current: WorkoutEntry? = nil) { (self.workout, self.context, self.timer, self.current) = (workout, context, timer, current) }

    private var unit: WeightUnit { UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg }

    // MARK: - 做了什么

    func describe(_ action: VoiceAction) -> VoiceLogger.Note {
        switch action {
        case .log(let result, let entry), .fill(let result, let entry): .init(exercise: entry.title, detail: summary(result, entry.mode))
        case .logNew(let result, let exercise): .init(exercise: exercise.displayName, detail: tr("新加这个动作，记下 \(summary(result, exercise.mode, isNew: true))"))
        case .correct(let values, let set): .init(exercise: set.entry?.title ?? "", detail: tr("改成 \(summary([values], set.entry?.mode ?? .weightReps))"))
        case .add(let exercise, let plan, _, _): .init(exercise: exercise.displayName, detail: plan.isEmpty ? tr("加进训练") : tr("加进训练，\(summary(plan, exercise.mode))"))
        case .addSets(let count, let entry): .init(exercise: entry.title, detail: tr("再加 \(count) 组"))
        case .addWarmups(let count, let entry, let said): .init(exercise: entry.title, detail: [tr("再加 \(count) 组热身"), said.flatMap { $0.weightKg > 0 && $0.reps > 0 ? summary([$0], entry.mode) : nil }].compactMap { $0 }.joined(separator: tr("，")))
        case .setKind(let kind, let sets): .init(exercise: sets.first?.entry?.title ?? "", detail: tr("\(place(sets))改成\(kind.title)"))
        case .nudge(let set, let up): .init(exercise: set.entry?.title ?? "", detail: tr("\(set.entry.map { TrainingFlow.title(set, in: $0) } ?? "")改成 \(unit.text(nudged(set, up)))"))
        case .replace(let entry, let exercise): .init(exercise: entry.title, detail: tr("换成 \(exercise.displayName)"))
        case .remove(let entry): .init(exercise: entry.title, detail: tr("已从这次训练里删掉"))
        case .setRest(let seconds, let entry): .init(exercise: entry.title, detail: tr("组间休息") + spokenDuration(seconds))
        case .extendRest(let seconds): .init(exercise: tr("休息"), detail: tr("多休息") + spokenDuration(seconds))
        case .skipRest: .init(exercise: tr("休息"), detail: tr("结束休息"))
        case .next: following.map { .init(exercise: $0.title, detail: tr("接下来做这个")) } ?? .init(exercise: "", detail: tr("后面没有动作了。可以说「加深蹲」，或者说「结束训练」"))
        case .undo: .init(exercise: "", detail: tr("已撤销"))
        case .finishWorkout: .init(exercise: workout.displayName, detail: tr("结束训练，保存已完成的 \(workout.completedSets.count) 组"))
        case .history(let exercise, let best): Self.history(exercise, best: best)
        }
    }

    private func nudged(_ set: SetEntry, _ up: Bool) -> Double {
        let exercise = set.entry?.exercise
        return TrainingFlow.nudged(set.weightKg, up: up, exercise, unit: unit, step: exercise?.step(unit) ?? LoadStep.standard(isPounds: unit == .lb, isJin: unit == .jin))
    }

    /// 「第 1 组」「第 1、2 组」「热身第 1 组」
    private func place(_ sets: [SetEntry]) -> String {
        guard sets.count > 1, !sets.contains(where: { $0.kind == .warmup }) else { return sets.compactMap { set in set.entry.map { TrainingFlow.title(set, in: $0) } }.joined(separator: tr("、", "separator")) }
        return tr("第 \(sets.compactMap { set in set.entry.map { "\(TrainingFlow.index(set, in: $0))" } }.joined(separator: tr("、", "separator"))) 组")
    }

    /// 从现在这个往后，下一个没做完的动作
    private var following: WorkoutEntry? { current.flatMap { TrainingFlow.following($0, in: workout) } }

    private func summary(_ sets: [SetValues], _ mode: TrackingMode) -> String { SpokenSetWriter.summary(sets, mode: mode, unit: unit) }
    /// 「40 kg × 10，力竭组」。热身前面已经写了「热身第 1 组」，只有新加动作时才写
    private func summary(_ result: SpokenSetParser.Result, _ mode: TrackingMode, isNew: Bool = false) -> String {
        [summary(result.sets, mode), result.kind.flatMap { $0 == .normal || $0 == .warmup && !isNew ? nil : $0.title }].compactMap { $0 }.joined(separator: tr("，"))
    }

    /// 以前的成绩，没在训练时也能问
    static func history(_ exercise: Exercise, best: Bool) -> VoiceLogger.Note {
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        func answer() -> String {
            if best {
                let sets = exercise.finishedEntries.flatMap(\.sortedSets).filter { $0.isCompleted && $0.kind != .warmup }
                guard let top = sets.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { return tr("还没有记录") }
                return tr("最好 \(SpokenSetWriter.summary([top.values], mode: exercise.mode, unit: unit))")
            }
            let sets = WorkoutService.lastSets(exercise)
            guard !sets.isEmpty else { return tr("还没有记录") }
            return tr("上次 \(SpokenSetWriter.summary(sets.map(\.values), mode: exercise.mode, unit: unit))")
        }
        return .init(exercise: exercise.displayName, detail: answer())
    }

    // MARK: - 执行

    /// 确认期间训练可能变了，对象已经不在时返回 nil
    func run(_ action: VoiceAction) -> VoiceOutcome? {
        guard workout.modelContext != nil, workout.endedAt == nil else { return nil }
        let note = describe(action)
        func isHere(_ entry: WorkoutEntry) -> Bool { entry.modelContext != nil && !entry.isDeleted && entry.workout === workout }
        switch action {
        case .log(let result, let entry):
            guard isHere(entry) else { return nil }
            let written = SpokenSetWriter.write(result, to: entry, in: context, timer: timer)
            return .init(note: note, entry: entry, set: written.first) { SpokenSetWriter.revert(written, rebuilt: rebuilt, in: context) }

        case .fill(let result, let entry):
            guard isHere(entry) else { return nil }
            let written = SpokenSetWriter.write(result, to: entry, in: context, timer: timer, isDone: false)
            var outcome = VoiceOutcome(note: note, entry: entry, set: written.first) { SpokenSetWriter.revert(written, rebuilt: rebuilt, in: context) }
            outcome.isAdded = written.addsFirst
            return outcome

        case .logNew(let result, let exercise):
            let entry = WorkoutService.add(exercise, to: workout, in: context)
            let written = SpokenSetWriter.write(result, to: entry, in: context, timer: timer)
            return .init(note: note, entry: entry) {
                let undone = SpokenSetWriter.revert(written, rebuilt: rebuilt, in: context)
                if removeUnlessUsed(rebuilt[entry]) { return .done }
                // 后来又做了几组，动作要留着
                return undone == .done ? .partly : undone
            }

        case .correct(let values, let set):
            guard let entry = set.entry, isHere(entry) else { return nil }
            let old = set.values
            set.values = values
            try? context.save()
            return .init(note: note, entry: entry) {
                let set = rebuilt[set]
                guard set.modelContext != nil, !set.isDeleted else { return .init(false) }
                guard set.values == values else { return .refused(.message(tr("这一组后来改过，没有撤销"))) }
                set.values = old
                try? context.save()
                return .done
            }

        case .add(let exercise, let plan, _, _):
            let entry = WorkoutService.add(exercise, to: workout, sets: !plan.isEmpty ? plan.count : exercise.mode == .cardio ? 1 : nil, in: context)
            for (set, values) in zip(entry.sortedSets, plan) { set.values = values }
            try? context.save()
            return .init(note: note, entry: entry) { .init(removeUnlessUsed(rebuilt[entry])) }

        case .addSets(let count, let entry):
            guard isHere(entry) else { return nil }
            let known = entry.sets ?? []
            for _ in 0..<count { WorkoutService.addSet(to: entry, in: context) }
            let added = (entry.sets ?? []).filter { set in !known.contains { $0 === set } }
            return .init(note: note, entry: entry) {
                let entry = rebuilt[entry]
                guard isHere(entry) else { return .init(false) }
                let left = added.map { rebuilt[$0] }.filter { $0.modelContext != nil && !$0.isDeleted }, open = left.filter { !$0.isCompleted }
                open.forEach { WorkoutService.remove($0, from: entry, in: context) }
                try? context.save()
                // 做完的留着，要说一声
                return open.count == left.count ? .done : open.isEmpty ? .init(false) : .partly
            }

        case .addWarmups(let count, let entry, let said):
            guard isHere(entry) else { return nil }
            let added = WorkoutService.addWarmups(count, to: entry, said, in: context)
            return .init(note: note, entry: entry) {
                let entry = rebuilt[entry]
                guard isHere(entry) else { return .init(false) }
                let left = added.map { rebuilt[$0] }.filter { $0.modelContext != nil && !$0.isDeleted && !$0.isCompleted }
                left.forEach { WorkoutService.remove($0, from: entry, in: context) }
                try? context.save()
                return left.count == added.count ? .done : left.isEmpty ? .init(false) : .partly
            }

        case .setKind(let kind, let sets):
            guard let entry = sets.first?.entry, isHere(entry), sets.allSatisfy({ $0.modelContext != nil && !$0.isDeleted }) else { return nil }
            let old = sets.map(\.kind)
            sets.forEach { $0.kind = kind }
            try? context.save()
            return .init(note: note, entry: entry) {
                let mine = zip(sets.map { rebuilt[$0] }, old).filter { $0.0.modelContext != nil && !$0.0.isDeleted && $0.0.kind == kind }
                mine.forEach { $0.0.kind = $0.1 }
                try? context.save()
                return mine.count == sets.count ? .done : mine.isEmpty ? .refused(.message(tr("这一组后来改过，没有撤销"))) : .partly
            }

        case .nudge(let set, let up):
            guard let entry = set.entry, isHere(entry), !set.isCompleted else { return nil }
            // 后面同样重量的组会跟着改，撤销时一起改回来
            let before = (entry.sets ?? []).map { (set: $0, kg: $0.weightKg) }
            TrainingFlow.setWeight(nudged(set, up), of: set)
            try? context.save()
            let changes = before.filter { $0.set.weightKg != $0.kg }.map { (set: $0.set, old: $0.kg, new: $0.set.weightKg) }
            return .init(note: note, entry: entry) {
                let mine = changes.map { (set: rebuilt[$0.set], old: $0.old, new: $0.new) }.filter { $0.set.modelContext != nil && !$0.set.isDeleted && !$0.set.isCompleted && $0.set.weightKg == $0.new }
                mine.forEach { $0.set.weightKg = $0.old }
                try? context.save()
                return mine.count == changes.count ? .done : mine.isEmpty ? .refused(.message(tr("这一组后来改过，没有撤销"))) : .partly
            }

        case .replace(let entry, let exercise):
            guard isHere(entry) else { return nil }
            stopStopwatch(in: entry)
            let old = EntrySnapshot(entry, in: workout, unit: unit), new = WorkoutService.replace(entry, with: exercise, in: workout, context: context)
            return .init(note: note, entry: new) { .init(removeUnlessUsed(rebuilt[new]) && old.restore(in: workout, unit: unit, context, rebuilt)) }

        case .remove(let entry):
            guard isHere(entry) else { return nil }
            stopStopwatch(in: entry)
            let old = EntrySnapshot(entry, in: workout, unit: unit)
            WorkoutService.remove(entry, from: workout, in: context)
            return .init(note: note) { .init(workout.modelContext != nil && workout.endedAt == nil && old.restore(in: workout, unit: unit, context, rebuilt)) }

        case .setRest(let seconds, let entry):
            guard isHere(entry) else { return nil }
            // 超级组一起休息，时间也一起改
            let group = entry.supersetID.isEmpty ? [entry] : workout.sortedEntries.filter { $0.supersetID == entry.supersetID }
            let old = group.map(\.restSeconds)
            group.forEach { $0.restSeconds = seconds }
            try? context.save()
            // 正在休息时，这一次也按新的时间
            if timer.current != nil, !timer.isCountUp { timer.adjust(TimeInterval(seconds) - timer.total) }
            return .init(note: note) {
                for (entry, seconds) in zip(group.map { rebuilt[$0] }, old) where isHere(entry) { entry.restSeconds = seconds }
                try? context.save()
                return .done
            }

        case .extendRest(let seconds):
            if timer.current == nil { timer.start(seconds, title: SpokenSetWriter.current(in: workout)?.title ?? "") } else { timer.adjust(TimeInterval(seconds)) }
            return .init(note: note) { .done }

        case .skipRest:
            timer.stop()
            return .init(note: note) { .done }

        case .finishWorkout:
            guard !workout.completedSets.isEmpty else { return nil }
            // 结束后没做的组会删掉，还会写进「健康」，所以过了撤销时间才真的结束
            let date = Date()
            var outcome = VoiceOutcome(note: note) { .done }
            outcome.commit = {
                guard workout.modelContext != nil, workout.endedAt == nil else { return }
                timer.stop()
                WorkoutService.finish(workout, in: context, at: date)
                FinishFlow.shared.finishedElsewhere(workout)
            }
            return outcome

        case .next:
            return .init(note: note, entry: following)

        case .undo, .history:
            return .init(note: note)
        }
    }

    private func stopStopwatch(in entry: WorkoutEntry) {
        if SetStopwatch.shared.set?.entry === entry { SetStopwatch.shared.cancel() }
    }

    /// 撤销新加的动作。已经在做了就留着，不能把成绩一起删掉。
    private func removeUnlessUsed(_ entry: WorkoutEntry) -> Bool {
        guard entry.modelContext != nil, !entry.isDeleted, workout.modelContext != nil, workout.endedAt == nil, entry.sets?.contains(where: \.isCompleted) != true else { return false }
        stopStopwatch(in: entry)
        WorkoutService.remove(entry, from: workout, in: context)
        return true
    }
}

/// 重建的动作和组是新的对象。「80 公斤 8 个，换成俯卧撑」撤销时，前面几步要靠它找到现在的那一个。
@MainActor
final class Rebuilt {
    private var models: [ObjectIdentifier: AnyObject] = [:]
    subscript<Model: AnyObject>(old: Model) -> Model {
        get { models[ObjectIdentifier(old)] as? Model ?? old }
        set { models[ObjectIdentifier(old)] = newValue }
    }
}

/// 换掉或删掉之前的样子。删掉的对象不能再用，撤销时照着重建。
@MainActor
private struct EntrySnapshot {
    private struct Row { let set: SetEntry, values: SetValues, order: Int, isCompleted: Bool, completedAt: Date? }
    private let entry: WorkoutEntry, exercise: Exercise?, name: String, rest: Int, note: String, sets: [Row]
    /// 每个动作原来的位置、超级组和休息。少了一个动作，剩下的可能不再轮着做，休息也跟着变
    private let places: [(entry: WorkoutEntry, order: Int, supersetID: String, rest: Int)]
    private let unit: WeightUnit

    /// unit 是现在用的单位
    init(_ entry: WorkoutEntry, in workout: Workout, unit: WeightUnit) {
        (self.entry, self.unit) = (entry, unit)
        (exercise, name, rest, note) = (entry.exercise, entry.exerciseName, entry.restSeconds, entry.note)
        sets = entry.sortedSets.map { Row(set: $0, values: $0.values, order: $0.order, isCompleted: $0.isCompleted, completedAt: $0.completedAt) }
        places = workout.sortedEntries.map { ($0, $0.order, $0.supersetID, $0.restSeconds) }
    }

    /// 中间换过单位的，没做的组和别的没做的一样，换成杠上装得出来的重量
    func restore(in workout: Workout, unit now: WeightUnit, _ context: ModelContext, _ rebuilt: Rebuilt) -> Bool {
        let entry = rebuilt[self.entry]
        let isAlive = entry.modelContext != nil && !entry.isDeleted && entry.workout === workout
        guard let exercise, exercise.modelContext != nil else { return false }
        let target = isAlive ? entry : WorkoutEntry(order: 0, exercise: exercise, restSeconds: rest)
        if !isAlive {
            (target.exerciseName, target.note) = (name, note)
            context.insert(target)
            target.workout = workout
            rebuilt[self.entry] = target
        }
        // 换动作时，做完的组还留在原来的动作里
        for row in sets where !isAlive || !row.isCompleted {
            let set = SetEntry(order: row.order, weightKg: 0, reps: 0)
            context.insert(set)
            set.values = row.values
            if !row.isCompleted { set.weightKg = TrainingFlow.converted(set.weightKg, exercise, exercise.mode, from: unit, to: now) }
            (set.isCompleted, set.completedAt) = (row.isCompleted, row.completedAt)
            set.entry = target
            rebuilt[row.set] = set
        }
        for place in places {
            let entry = rebuilt[place.entry]
            guard entry === target || (entry.modelContext != nil && !entry.isDeleted) else { continue }
            if entry.supersetID != place.supersetID { entry.restSeconds = place.rest }
            (entry.order, entry.supersetID) = (place.order, place.supersetID)
        }
        // 先保存，新对象的标识才固定
        try? context.save()
        return true
    }
}
