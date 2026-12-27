import Foundation
import SwiftData

/// 说一句话能让 App 做的事。规则和大模型都只能从这里选，由 App 检查、执行，能撤销的都能撤销。
enum VoiceAction {
    case log(SpokenSetParser.Result, WorkoutEntry)
    /// 说的动作不在训练里：加进来并记下
    case logNew(SpokenSetParser.Result, Exercise)
    /// 改刚做完的那一组
    case correct(SetValues, SetEntry)
    /// plan 为空时按上次的成绩排 3 组
    case add(Exercise, plan: [SetValues], startsNow: Bool, isGuess: Bool)
    case addSets(Int, WorkoutEntry)
    case replace(WorkoutEntry, Exercise)
    case remove(WorkoutEntry)
    case setRest(Int, WorkoutEntry)
    case extendRest(Int)
    case skipRest
    case undo
    case finishWorkout
    case history(Exercise, best: Bool)

    /// 不好撤销的，或者没把握的，先问一句
    var needsCheck: Bool {
        switch self {
        case .log(let result, _): result.needsCheck
        case .add(_, _, _, let isGuess): isGuess
        case .logNew, .replace, .remove, .finishWorkout: true
        case .correct, .addSets, .setRest, .extendRest, .skipRest, .undo, .history: false
        }
    }
}

/// 做完之后告诉用户什么、怎么撤销
@MainActor
struct VoiceOutcome {
    var note: VoiceLogger.Note
    var entry: WorkoutEntry?
    var undo: (() -> Void)?
}

@MainActor
struct VoiceActionRunner {
    let workout: Workout
    let context: ModelContext
    let timer: RestTimer

    private var unit: WeightUnit { UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg }

    // MARK: - 先说清楚要做什么

    func describe(_ action: VoiceAction) -> VoiceLogger.Note {
        switch action {
        case .log(let result, let entry): .init(exercise: entry.title, detail: summary(result.sets, entry.mode))
        case .logNew(let result, let exercise): .init(exercise: exercise.displayName, detail: tr("新加这个动作，记下 \(summary(result.sets, exercise.mode))"))
        case .correct(let values, let set): .init(exercise: set.entry?.title ?? "", detail: tr("改成 \(summary([values], set.entry?.mode ?? .weightReps))"))
        case .add(let exercise, let plan, _, _): .init(exercise: exercise.displayName, detail: plan.isEmpty ? tr("加进训练") : tr("加进训练，\(summary(plan, exercise.mode))"))
        case .addSets(let count, let entry): .init(exercise: entry.title, detail: tr("再加 \(count) 组"))
        case .replace(let entry, let exercise): .init(exercise: entry.title, detail: tr("换成 \(exercise.displayName)"))
        case .remove(let entry): .init(exercise: entry.title, detail: tr("从这次训练里删掉"))
        case .setRest(let seconds, let entry): .init(exercise: entry.title, detail: tr("组间休息") + spokenDuration(seconds))
        case .extendRest(let seconds): .init(exercise: tr("休息"), detail: tr("多休息") + spokenDuration(seconds))
        case .skipRest: .init(exercise: tr("休息"), detail: tr("结束休息"))
        case .undo: .init(exercise: "", detail: tr("已撤销"))
        case .finishWorkout: .init(exercise: workout.displayName, detail: tr("结束训练，保存已完成的 \(workout.completedSets.count) 组"))
        case .history(let exercise, let best): .init(exercise: exercise.displayName, detail: history(exercise, best: best))
        }
    }

    private func summary(_ sets: [SetValues], _ mode: TrackingMode) -> String { SpokenSetWriter.summary(sets, mode: mode, unit: unit) }

    private func history(_ exercise: Exercise, best: Bool) -> String {
        if best {
            let sets = exercise.finishedEntries.flatMap(\.sortedSets).filter { $0.isCompleted && $0.kind != .warmup }
            guard let top = sets.max(by: { ($0.weightKg, $0.reps) < ($1.weightKg, $1.reps) }) else { return tr("还没有记录") }
            return tr("最好 \(summary([top.values], exercise.mode))")
        }
        let sets = WorkoutService.lastSets(exercise)
        guard !sets.isEmpty else { return tr("还没有记录") }
        return tr("上次 \(summary(sets.map(\.values), exercise.mode))")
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
            return .init(note: note, entry: entry) { SpokenSetWriter.revert(written, in: context, timer: timer) }

        case .logNew(let result, let exercise):
            let entry = WorkoutService.add(exercise, to: workout, in: context)
            let written = SpokenSetWriter.write(result, to: entry, in: context, timer: timer)
            return .init(note: .init(exercise: exercise.displayName, detail: summary(result.sets, exercise.mode)), entry: entry) {
                SpokenSetWriter.revert(written, in: context, timer: timer)
                removeIfHere(entry)
            }

        case .correct(let values, let set):
            guard let entry = set.entry, isHere(entry) else { return nil }
            let old = set.values
            set.values = values
            try? context.save()
            return .init(note: note, entry: entry) {
                guard set.modelContext != nil, !set.isDeleted else { return }
                set.values = old
                try? context.save()
            }

        case .add(let exercise, let plan, _, _):
            let entry = WorkoutService.add(exercise, to: workout, sets: plan.isEmpty ? 3 : plan.count, in: context)
            for (set, values) in zip(entry.sortedSets, plan) { set.values = values }
            try? context.save()
            return .init(note: note, entry: entry) { removeIfHere(entry) }

        case .addSets(let count, let entry):
            guard isHere(entry) else { return nil }
            let known = entry.sets ?? []
            for _ in 0..<count { WorkoutService.addSet(to: entry, in: context) }
            let added = (entry.sets ?? []).filter { set in !known.contains { $0 === set } }
            return .init(note: note, entry: entry) {
                guard isHere(entry) else { return }
                for set in added where set.modelContext != nil && !set.isDeleted && !set.isCompleted { WorkoutService.remove(set, from: entry, in: context) }
            }

        case .replace(let entry, let exercise):
            guard isHere(entry) else { return nil }
            stopStopwatch(in: entry)
            return .init(note: note, entry: WorkoutService.replace(entry, with: exercise, in: workout, context: context))

        case .remove(let entry):
            guard isHere(entry) else { return nil }
            stopStopwatch(in: entry)
            WorkoutService.remove(entry, from: workout, in: context)
            return .init(note: .init(exercise: note.exercise, detail: tr("已从这次训练里删掉")))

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
                for (entry, seconds) in zip(group, old) where isHere(entry) { entry.restSeconds = seconds }
                try? context.save()
            }

        case .extendRest(let seconds):
            if timer.current == nil { timer.start(seconds, title: SpokenSetWriter.current(in: workout)?.title ?? "") } else { timer.adjust(TimeInterval(seconds)) }
            return .init(note: note)

        case .skipRest:
            timer.stop()
            return .init(note: note)

        case .finishWorkout:
            guard !workout.completedSets.isEmpty else { return nil }
            timer.stop()
            WorkoutService.finish(workout, in: context)
            return .init(note: note)

        case .undo, .history:
            return .init(note: note)
        }
    }

    private func stopStopwatch(in entry: WorkoutEntry) {
        if SetStopwatch.shared.set?.entry === entry { SetStopwatch.shared.cancel() }
    }

    private func removeIfHere(_ entry: WorkoutEntry) {
        guard entry.modelContext != nil, !entry.isDeleted, workout.modelContext != nil, workout.endedAt == nil else { return }
        stopStopwatch(in: entry)
        WorkoutService.remove(entry, from: workout, in: context)
    }
}
