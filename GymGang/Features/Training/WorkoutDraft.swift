import Foundation
import SwiftData

/// 编辑历史训练用的草稿。所有改动先留在这里，保存时才写回数据库，取消就直接丢掉。
struct WorkoutDraft: Equatable {
    struct SetDraft: Identifiable, Equatable {
        let id = UUID()
        /// 对应的已有记录；nil 表示新增
        var source: SetEntry?
        var values: SetValues

        // 手写比较：正式编译时合成 == 会早于 SwiftData 宏展开而失败
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.source === b.source && a.values == b.values }
    }

    struct EntryDraft: Identifiable, Equatable {
        let id = UUID()
        var source: WorkoutEntry?
        var exercise: Exercise?
        var title: String
        var mode: TrackingMode
        var note = ""
        var sets: [SetDraft]

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.source === b.source && a.exercise === b.exercise && a.title == b.title
                && a.mode == b.mode && a.note == b.note && a.sets == b.sets
        }
    }

    /// 打开时就有的动作和组。编辑期间手表上没送到的可能补进来，保存时不能当成是用户删掉的
    private struct Opened: Equatable {
        let entries: [WorkoutEntry], sets: [SetEntry]
        func has(_ entry: WorkoutEntry) -> Bool { entries.contains { $0 === entry } }
        func has(_ set: SetEntry) -> Bool { sets.contains { $0 === set } }
        /// 不算改动
        static func == (a: Self, b: Self) -> Bool { true }
    }

    private let opened: Opened
    var name: String
    var startedAt: Date
    var endedAt: Date
    var note: String
    var feeling: Int
    var bodyWeightKg: Double
    var entries: [EntryDraft]

    init(_ workout: Workout) {
        let all = workout.sortedEntries
        opened = Opened(entries: all, sets: all.flatMap(\.sortedSets))
        name = workout.name
        startedAt = workout.startedAt
        endedAt = workout.endedAt ?? workout.startedAt
        note = workout.note
        feeling = workout.feeling
        bodyWeightKg = workout.bodyWeightKg
        entries = all.map { entry in
            EntryDraft(source: entry, exercise: entry.exercise, title: entry.title, mode: entry.mode, note: entry.note,
                       sets: entry.sortedSets.map { SetDraft(source: $0, values: $0.values) })
        }
    }

    // 删除一行时输入框可能还会读写一次，所以按 id 查找，找不到就忽略
    subscript(entry entryID: UUID, set setID: UUID) -> SetValues {
        get { entries.first { $0.id == entryID }?.sets.first { $0.id == setID }?.values ?? SetValues() }
        set {
            guard let i = entries.firstIndex(where: { $0.id == entryID }), let j = entries[i].sets.firstIndex(where: { $0.id == setID }) else { return }
            entries[i].sets[j].values = newValue
        }
    }

    subscript(noteOf entryID: UUID) -> String {
        get { entries.first { $0.id == entryID }?.note ?? "" }
        set {
            guard let i = entries.firstIndex(where: { $0.id == entryID }) else { return }
            entries[i].note = newValue
        }
    }

    /// last 是最近一次的成绩，用来预填
    mutating func add(_ exercise: Exercise, last: [SetValues]) {
        var sets = last.isEmpty ? [SetValues(reps: exercise.mode.usesReps ? 10 : 0)] : last
        for i in sets.indices { sets[i].rpe = 0 }
        entries.append(EntryDraft(exercise: exercise, title: exercise.displayName, mode: exercise.mode, sets: sets.map { SetDraft(values: $0) }))
    }

    mutating func addSet(to entryID: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == entryID }) else { return }
        var values = entries[i].sets.last?.values ?? SetValues(reps: entries[i].mode.usesReps ? 10 : 0)
        values.kind = .normal
        values.rpe = 0
        entries[i].sets.append(SetDraft(values: values))
    }

    mutating func removeSet(_ setID: UUID, from entryID: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == entryID }) else { return }
        entries[i].sets.removeAll { $0.id == setID }
    }

    /// 改开始时间时，结束时间一起平移，时长不变
    mutating func moveStart(to date: Date) {
        endedAt = endedAt.addingTimeInterval(date.timeIntervalSince(startedAt))
        startedAt = date
    }

    /// 不能保存的原因；nil 表示没问题
    var problem: String? {
        if endedAt <= startedAt { return tr("结束时间要晚于开始时间。") }
        if endedAt > Date().addingTimeInterval(60) { return tr("结束时间不能晚于现在。") }
        if endedAt.timeIntervalSince(startedAt) > 24 * 3600 { return tr("一次训练不能超过 24 小时，请检查开始和结束时间。") }
        if entries.isEmpty { return tr("至少要保留一个动作。如果不想要这次训练，可以在历史里删除它。") }
        if let entry = entries.first(where: { e in e.sets.isEmpty || e.sets.contains { !$0.values.isFilled(e.mode) } }) {
            if entry.mode.usesReps { return tr("「\(entry.title)」有没填次数的组，请补上或删掉。") }
            return entry.mode == .duration ? tr("「\(entry.title)」有没填时长的组，请补上或删掉。") : tr("「\(entry.title)」有没填时长或距离的组，请补上或删掉。")
        }
        return nil
    }

    @MainActor
    func apply(to workout: Workout, in context: ModelContext) {
        // 训练整体挪到别的时间时，每组的完成时间跟着挪；要挪就全部一起挪，保持先后顺序
        let range = startedAt...max(startedAt, endedAt)
        let times = entries.flatMap(\.sets).compactMap { $0.source?.completedAt }
        let shift = times.allSatisfy(range.contains) ? 0 : startedAt.timeIntervalSince(workout.startedAt)
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        workout.name = trimmed.isEmpty ? trKey("训练") : storedName(trimmed, original: workout.name)
        workout.startedAt = startedAt
        workout.endedAt = endedAt
        workout.note = note
        workout.feeling = feeling
        if workout.bodyWeightKg != bodyWeightKg { (workout.bodyWeightKg, workout.isBodyWeightFromHealth) = (bodyWeightKg, false) }

        func move(_ set: SetEntry) {
            guard let done = set.completedAt else { return }
            let moved = min(max(done.addingTimeInterval(shift), range.lowerBound), range.upperBound)
            if moved != done { set.completedAt = moved }
        }
        // 编辑期间补进来的动作排到最后。删掉的动作里正好补进来一组的，只留那一组
        var late: [WorkoutEntry] = []
        for old in workout.sortedEntries where !entries.contains(where: { $0.source === old }) {
            let sets = old.sortedSets, new = sets.filter { !opened.has($0) }
            guard !opened.has(old) || !new.isEmpty else {
                WorkoutService.remove(old, from: workout, in: context)
                continue
            }
            for set in sets where opened.has(set) { WorkoutService.remove(set, from: old, in: context) }
            for (i, set) in new.enumerated() {
                set.order = i
                move(set)
            }
            late.append(old)
        }
        for (i, entry) in late.enumerated() { entry.order = entries.count + i }
        for (i, draft) in entries.enumerated() {
            let entry: WorkoutEntry
            if let source = draft.source {
                entry = source
            } else if let exercise = draft.exercise {
                entry = WorkoutEntry(order: i, exercise: exercise, restSeconds: exercise.effectiveRest())
                context.insert(entry)
                entry.workout = workout
            } else { continue }
            entry.order = i
            entry.note = draft.note
            var next = draft.sets.count
            for old in entry.sortedSets where !draft.sets.contains(where: { $0.source === old }) {
                if opened.has(old) { WorkoutService.remove(old, from: entry, in: context) } else {
                    old.order = next
                    next += 1
                    move(old)
                }
            }
            for (j, item) in draft.sets.enumerated() {
                let set: SetEntry
                if let source = item.source {
                    set = source
                } else {
                    set = SetEntry(order: j, weightKg: 0, reps: 0)
                    context.insert(set)
                    set.entry = entry
                    set.completedAt = endedAt
                }
                set.order = j
                set.isCompleted = true
                set.values = item.values
                if item.source != nil { move(set) }
            }
        }
    }
}
