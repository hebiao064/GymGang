import Foundation
import SwiftData

/// 训练流程的数据操作
@MainActor
enum WorkoutService {
    static func start(routine: Routine?, in context: ModelContext) -> Workout {
        let workout = begin(routine?.name ?? trKey("自由训练"), in: context)
        for item in routine?.sortedItems ?? [] {
            guard let exercise = item.exercise else { continue }
            let warmups = Array(repeating: PlannedSet(reps: item.reps, kind: .warmup), count: max(0, item.warmupSets))
            let sets = Array(repeating: PlannedSet(reps: item.reps, weightKg: item.weightKg, durationSeconds: item.durationSeconds, distanceMeters: item.distanceMeters), count: max(1, item.sets))
            append(exercise, sets: warmups + sets, rest: item.restSeconds, note: item.note, supersetID: item.supersetID, to: workout, in: context)
        }
        try? context.save()
        AppEvents.workoutStarted(workout, in: context)
        return workout
    }

    /// 从计划开始。exerciseKey 找不到的动作会跳过。
    static func start(name: String, planned: [PlannedExercise], programDay: ProgramDay? = nil, in context: ModelContext) -> Workout {
        let workout = begin(name, in: context)
        workout.programDayID = programDay?.id
        let byKey = context.exercisesByKey()
        for p in planned {
            guard let exercise = byKey[p.exerciseKey] else { continue }
            append(exercise, sets: p.sets, rest: p.restSeconds, note: p.note, supersetID: p.supersetID, to: workout, in: context)
        }
        try? context.save()
        AppEvents.workoutStarted(workout, in: context)
        return workout
    }

    private static func begin(_ name: String, in context: ModelContext) -> Workout {
        let workout = Workout(name: name)
        context.setBodyWeight(of: workout)
        context.insert(workout)
        return workout
    }

    /// 训练中手动加动作
    @discardableResult
    static func add(_ exercise: Exercise, to workout: Workout, sets: Int = 3, in context: ModelContext) -> WorkoutEntry {
        let last = lastSets(exercise)
        let planned = (0..<max(1, sets)).map { i in
            let p = i < last.count ? last[i] : last.last
            return PlannedSet(reps: p?.reps ?? (exercise.mode.usesReps ? 10 : 0), durationSeconds: p?.durationSeconds ?? 0, distanceMeters: p?.distanceMeters ?? 0)
        }
        let rest = exercise.defaultRest > 0 ? exercise.defaultRest : UserDefaults.standard.object(forKey: Pref.defaultRest) as? Int ?? 90
        let entry = append(exercise, sets: planned, rest: rest, to: workout, in: context)
        // 立即保存：新对象保存后标识才固定，否则列表里的行会被当成另一行重建
        try? context.save()
        return entry
    }

    /// 预填优先级：计划里写明的重量 > 上次训练同一组的重量；热身组没写重量时按第一个正式组推算
    @discardableResult
    private static func append(_ exercise: Exercise, sets: [PlannedSet], rest: Int, note: String = "", supersetID: String = "", to workout: Workout, in context: ModelContext) -> WorkoutEntry {
        let last = lastSets(exercise)
        let entry = WorkoutEntry(order: ((workout.entries ?? []).map(\.order).max() ?? -1) + 1, exercise: exercise, restSeconds: rest)
        entry.note = note
        entry.supersetID = supersetID
        context.insert(entry)
        entry.workout = workout
        let planned = sets.first { $0.kind != .warmup }?.weightKg ?? 0
        let unit = UserDefaults.standard.string(forKey: Pref.unit).flatMap(WeightUnit.init) ?? .kg
        let work = exercise.mode == .weightReps ? TrainingFlow.prefill(planned > 0 ? planned : last.first?.weightKg ?? 0, unit: unit, isBarbell: exercise.equipment == .barbell) : 0
        let warmups = sets.filter { $0.kind == .warmup }.count
        let bar = exercise.equipment == .barbell ? BarWeight.current(for: .barbell, unit: unit) : 0
        var n = 0, w = 0
        for (i, p) in sets.enumerated() {
            let previous = p.kind == .warmup ? nil : (n < last.count ? last[n] : last.last)
            var weight = p.weightKg > 0 ? p.weightKg : previous?.weightKg ?? 0
            if exercise.mode.usesReps, p.kind != .warmup { weight = TrainingFlow.prefill(weight, unit: unit, isBarbell: exercise.equipment == .barbell) }
            if p.kind == .warmup {
                if weight == 0 { weight = WarmupPlan.weight(workKg: work, index: w, count: warmups, stepKg: WarmupPlan.stepKg(unit), minKg: bar) }
                w += 1
            } else {
                n += 1
            }
            let set = SetEntry(order: i, weightKg: weight, reps: p.reps, kind: p.kind)
            set.durationSeconds = p.durationSeconds > 0 ? p.durationSeconds : previous?.durationSeconds ?? 0
            set.distanceMeters = p.distanceMeters > 0 ? p.distanceMeters : previous?.distanceMeters ?? 0
            set.incline = previous?.incline ?? 0
            context.insert(set)
            set.entry = entry
        }
        return entry
    }

    static func addSet(to entry: WorkoutEntry, in context: ModelContext) {
        let last = entry.sortedSets.last
        let set = SetEntry(order: (last?.order ?? -1) + 1, weightKg: last?.weightKg ?? 0, reps: last?.reps ?? (entry.mode.usesReps ? 10 : 0))
        set.durationSeconds = last?.durationSeconds ?? 0
        set.distanceMeters = last?.distanceMeters ?? 0
        set.incline = last?.incline ?? 0
        context.insert(set)
        set.entry = entry
        try? context.save()
    }

    /// 上次训练的正式组
    static func lastSets(_ exercise: Exercise?) -> [SetEntry] {
        guard let exercise else { return [] }
        // 大多数动作最近都练过，先看最近 30 次训练，避免把这个动作的全部历史读出来
        var recent = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        recent.fetchLimit = 30
        let workouts = (try? exercise.modelContext?.fetch(recent)) ?? []
        let entry = workouts.lazy.compactMap { $0.sortedEntries.first { $0.exercise === exercise } }.first ?? exercise.finishedEntries.first
        return entry?.sortedSets.filter { $0.isCompleted && $0.kind != .warmup } ?? []
    }

    /// 结束训练，丢弃没打勾的组和空动作；若来自计划则标记完成
    static func finish(_ workout: Workout, in context: ModelContext, at date: Date = Date()) {
        // 训练也可能在手表上结束，秒表不能再指着会被删除的组
        if let running = SetStopwatch.shared.set, running.entry?.workout === workout { SetStopwatch.shared.cancel() }
        for entry in workout.sortedEntries {
            let all = entry.sets ?? []
            let done = all.filter(\.isCompleted)
            if done.isEmpty {
                workout.entries?.removeAll { $0 === entry }
                context.delete(entry)
            } else {
                entry.sets = done
                all.filter { !$0.isCompleted }.forEach(context.delete)
            }
        }
        dropLoneSupersets(in: workout)
        workout.endedAt = max(date, workout.startedAt)
        if workout.name.trimmingCharacters(in: .whitespaces).isEmpty { workout.name = trKey("自由训练") }
        if let dayID = workout.programDayID,
           let day = try? context.fetch(FetchDescriptor<ProgramDay>(predicate: #Predicate { $0.id == dayID })).first {
            day.status = .done
            day.workoutID = workout.id
        }
        try? context.save()
        AppEvents.workoutFinished(workout, in: context)
    }

    // MARK: - 打勾与休息

    /// 打勾或取消打勾，并按设置开始休息。date 是这组实际做完的时间。
    static func setCompleted(_ set: SetEntry, _ done: Bool, at date: Date = Date(), timer: RestTimer) {
        // 点错又取消时，由这组开始的休息也一起取消
        if !done, let finished = set.completedAt, let started = timer.startDate, abs(started.timeIntervalSince(finished)) < 1 { timer.stop() }
        set.isCompleted = done
        set.completedAt = done ? date : nil
        try? set.modelContext?.save()
        guard done else { return }
        let autoRest = UserDefaults.standard.object(forKey: Pref.autoRest) as? Bool ?? true
        // 组内倒计时可能在后台就结束了，回到前台才补记，这时不再开始休息
        if autoRest, Date().timeIntervalSince(date) < 5, let seconds = restAfter(set) {
            // 休息时要看的是接下来做什么
            let next = set.entry?.workout.flatMap(TrainingFlow.next)
            timer.start(seconds, title: (next?.entry ?? set.entry)?.title ?? "", next: next.map(TrainingFlow.position))
        } else {
            timer.stop()
        }
    }

    /// 做完这一组后该休息多久。超级组要等一轮做完；全部做完后不再休息。
    static func restAfter(_ set: SetEntry) -> Int? {
        guard let entry = set.entry, let workout = entry.workout else { return nil }
        let entries = workout.entries ?? []
        guard entries.contains(where: { ($0.sets ?? []).contains { !$0.isCompleted } }) else { return nil }
        let others = entry.supersetID.isEmpty ? [] : entries.filter { $0.supersetID == entry.supersetID && $0 !== entry }
        // 热身组只和热身组比轮次，正式组只和正式组比
        func progress(_ e: WorkoutEntry) -> SupersetRule.Progress {
            let same = (e.sets ?? []).filter { ($0.kind == .warmup) == (set.kind == .warmup) }
            return .init(done: same.filter(\.isCompleted).count, total: same.count)
        }
        guard SupersetRule.roundFinished(current: progress(entry), others: others.map(progress)) else { return nil }
        let rest = (others + [entry]).map(\.restSeconds).max() ?? 0
        return rest > 0 ? rest : nil
    }

    // MARK: - 调整动作

    static func reorder(_ entries: [WorkoutEntry]) {
        for (i, entry) in entries.enumerated() where entry.order != i { entry.order = i }
    }

    static func remove(_ set: SetEntry, from entry: WorkoutEntry, in context: ModelContext) {
        entry.sets?.removeAll { $0 === set }
        context.delete(set)
    }

    static func remove(_ entry: WorkoutEntry, from workout: Workout, in context: ModelContext) {
        workout.entries?.removeAll { $0 === entry }
        context.delete(entry)
        dropLoneSupersets(in: workout)
    }

    /// 换成别的动作。已经打勾的组仍算在原动作名下，剩下的组换过去。返回新的记录。
    @discardableResult
    static func replace(_ entry: WorkoutEntry, with exercise: Exercise, in workout: Workout, context: ModelContext) -> WorkoutEntry {
        let sets = entry.sortedSets
        let pending = sets.filter { !$0.isCompleted }
        // 原动作的热身重量对新动作没有意义
        let planned = pending.filter { $0.kind != .warmup }.map {
            PlannedSet(reps: exercise.mode.usesReps ? ($0.reps > 0 ? $0.reps : 10) : 0, kind: $0.kind,
                       durationSeconds: exercise.mode == entry.mode ? $0.durationSeconds : 0)
        }
        let fallback = PlannedSet(reps: exercise.mode.usesReps ? 10 : 0)
        let new = append(exercise, sets: planned.isEmpty ? [fallback] : planned, rest: exercise.defaultRest > 0 ? exercise.defaultRest : entry.restSeconds,
                         supersetID: entry.supersetID, to: workout, in: context)
        // 先保存新记录让标识固定下来，再删旧的；删除留给自动保存，免得正在移除的行读到失效的对象
        try? context.save()
        var order = workout.sortedEntries.filter { $0 !== new }
        order.insert(new, at: (order.firstIndex { $0 === entry } ?? order.count - 1) + 1)
        if pending.count == sets.count {
            order.removeAll { $0 === entry }
            workout.entries?.removeAll { $0 === entry }
            context.delete(entry)
        } else {
            pending.forEach { remove($0, from: entry, in: context) }
        }
        reorder(order)
        return new
    }

    /// 替换时的推荐：同肌群，细分相同的在前，其次是器材相同、收藏过的
    static func replacements(for exercise: Exercise, in all: [Exercise], excluding used: [Exercise] = []) -> [Exercise] {
        func score(_ e: Exercise) -> Int {
            (!exercise.subMuscleRaw.isEmpty && e.subMuscleRaw == exercise.subMuscleRaw ? 8 : 0)
                + (e.modeRaw == exercise.modeRaw ? 4 : 0) + (e.equipmentRaw == exercise.equipmentRaw ? 2 : 0) + (e.isFavorite ? 1 : 0)
        }
        return all
            .filter { e in e.muscleRaw == exercise.muscleRaw && e !== exercise && !e.isHidden && !e.isArchived && !used.contains { $0 === e } }
            .map { ($0, score($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
            .map(\.0)
    }

    /// 在正式组前面放热身组，替换掉还没做的旧热身组。返回新增的组数。
    @discardableResult
    static func insertWarmups(_ warmups: [PlannedSet], into entry: WorkoutEntry, in context: ModelContext) -> Int {
        guard !warmups.isEmpty else { return 0 }
        let old = entry.sortedSets.filter { $0.kind == .warmup && !$0.isCompleted }
        let kept = entry.sortedSets.filter { set in !old.contains { $0 === set } }
        let head = kept.prefix { $0.kind == .warmup }
        for (i, set) in kept.enumerated() { set.order = i < head.count ? i : i + warmups.count }
        for (i, p) in warmups.enumerated() {
            let set = SetEntry(order: head.count + i, weightKg: p.weightKg, reps: p.reps, kind: .warmup)
            context.insert(set)
            set.entry = entry
        }
        // 和替换动作一样：先保存新的，再删旧的
        try? context.save()
        old.forEach { remove($0, from: entry, in: context) }
        return warmups.count
    }

    // MARK: - 超级组

    /// 让 members 组成一个超级组并排在一起；不足两个时等于拆开
    static func group(_ members: [WorkoutEntry], in workout: Workout) {
        let id = UUID().uuidString
        members.forEach { $0.supersetID = id }
        // 一轮做完一起休息，组内统一休息时间
        let rest = members.map(\.restSeconds).max() ?? 0
        members.forEach { $0.restSeconds = rest }
        dropLoneSupersets(in: workout)
        let entries = workout.sortedEntries
        reorder(SupersetRule.gathered(entries.map(\.supersetID), group: id).map { entries[$0] })
    }

    static func ungroup(_ id: String, in workout: Workout) {
        for entry in workout.entries ?? [] where !id.isEmpty && entry.supersetID == id { entry.supersetID = "" }
    }

    private static func dropLoneSupersets(in workout: Workout) {
        let entries = workout.entries ?? []
        let valid = SupersetRule.letters(entries.map(\.supersetID))
        for entry in entries where !entry.supersetID.isEmpty && valid[entry.supersetID] == nil { entry.supersetID = "" }
    }

    // MARK: - 存为模板

    /// 重量不写进模板：0 表示沿用上次，这样以后每次开始都会带出最新重量
    @discardableResult
    static func saveAsRoutine(_ workout: Workout, name: String, in context: ModelContext) throws -> Routine {
        let routine = Routine(name: name)
        routine.order = (try context.fetch(FetchDescriptor<Routine>()).map(\.order).max() ?? -1) + 1
        context.insert(routine)
        for (i, entry) in workout.sortedEntries.enumerated() {
            guard let exercise = entry.exercise else { continue }
            let sets = entry.sortedSets
            let working = sets.filter { $0.kind != .warmup }
            let item = RoutineItem(order: i, exercise: exercise, sets: max(1, working.count), reps: working.first?.reps ?? 10, restSeconds: entry.restSeconds)
            item.warmupSets = sets.count - working.count
            item.durationSeconds = working.first?.durationSeconds ?? 0
            item.distanceMeters = working.first?.distanceMeters ?? 0
            item.note = entry.note
            item.supersetID = entry.supersetID
            context.insert(item)
            item.routine = routine
        }
        try context.save()
        return routine
    }
}
