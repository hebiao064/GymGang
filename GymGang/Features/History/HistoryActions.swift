import Foundation
import SwiftData

/// 历史训练的数据操作
@MainActor
enum HistoryActions {
    /// 删除确认框里的说明，只写会真的发生的事
    static func deleteMessage(_ workouts: [Workout]) -> String {
        var text = tr("删除后无法恢复。")
        if workouts.contains(where: { $0.programDayID != nil }) { text += tr("对应的计划日会恢复为未完成。") }
        // 从「健康」导入的训练由别的 App 写入，系统不允许我们删
        if UserDefaults.standard.bool(forKey: Pref.healthSync), workouts.contains(where: { !$0.healthKitID.isEmpty && $0.source != "health" }) {
            text += tr("同步到「健康」的记录也会一起移除。")
        }
        return text
    }

    /// 删除训练，并把关联的计划日恢复为未完成
    static func delete(_ workouts: [Workout], in context: ModelContext) {
        guard !workouts.isEmpty else { return }
        let ids = Set(workouts.map(\.id))
        for dayID in Set(workouts.compactMap(\.programDayID)) {
            // 没标完成的（比如之后又改成跳过）不用动
            guard let day = try? context.fetch(FetchDescriptor<ProgramDay>(predicate: #Predicate { $0.id == dayID })).first,
                  day.status == .done, day.workoutID.map(ids.contains) ?? true else { continue }
            // 同一个计划日可能练过两次，还有别的记录就仍算完成
            let others = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.programDayID == dayID && $0.endedAt != nil }))) ?? []
            let rest = others.first { !ids.contains($0.id) }
            day.workoutID = rest?.id
            if rest == nil {
                day.status = .pending
                // 和计划页「恢复为未练」一致：至少排到今天，否则自动顺延会把后面的训练全部推迟
                day.date = max(day.date, Calendar.training.startOfDay(for: Date()))
            }
        }
        for workout in workouts {
            if !workout.healthKitID.isEmpty { HealthService.shared.remove(healthKitID: workout.healthKitID) }
            for entry in workout.entries ?? [] { entry.exercise = nil }
            context.delete(workout)
        }
        try? context.save()
        AppEvents.refresh(in: context)
    }

    static func workouts(_ ids: Set<UUID>, in context: ModelContext) -> [Workout] {
        let ids = Array(ids)
        return (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
    }

    /// 写回同一天内的新顺序：训练 id → dayOrder
    static func reorder(_ orders: [UUID: Int], in context: ModelContext) {
        for workout in workouts(Set(orders.keys), in: context) { workout.dayOrder = orders[workout.id] ?? 0 }
        try? context.save()
    }

    /// 把一次训练的内容变成可以重新开始的动作清单；已删除的动作会跳过
    static func planned(from workout: Workout) -> [PlannedExercise] {
        zip(workout.sortedEntries, workout.restsForReuse).compactMap { entry, rest in
            guard let exercise = entry.exercise else { return nil }
            let sets = entry.sortedSets.filter(\.isCompleted).map {
                PlannedSet(reps: $0.reps, weightKg: $0.weightKg, kind: $0.kind, durationSeconds: $0.durationSeconds, distanceMeters: $0.distanceMeters)
            }
            return sets.isEmpty ? nil : PlannedExercise(exercise.refKey, sets: sets, rest: rest, supersetID: entry.supersetID)
        }
    }

    /// 存为个人模板。重量留 0，开始时会自动沿用上次每一组的重量。
    @discardableResult
    static func saveRoutine(from workout: Workout, name: String, in context: ModelContext) -> Routine {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let routine = Routine(name: trimmed.isEmpty ? workout.name : storedName(trimmed, original: workout.name))
        routine.order = (((try? context.fetch(FetchDescriptor<Routine>())) ?? []).map(\.order).max() ?? -1) + 1
        context.insert(routine)
        var order = 0
        for (entry, rest) in zip(workout.sortedEntries, workout.restsForReuse) {
            guard let exercise = entry.exercise else { continue }
            let done = entry.sortedSets.filter(\.isCompleted)
            let working = done.filter { $0.kind != .warmup }
            guard let last = working.last ?? done.last else { continue }
            let item = RoutineItem(order: order, exercise: exercise, sets: max(1, working.count), reps: commonReps(working.map(\.reps)) ?? last.reps, restSeconds: rest)
            item.warmupSets = done.count - working.count
            item.durationSeconds = last.durationSeconds
            item.distanceMeters = last.distanceMeters
            item.supersetID = entry.supersetID
            context.insert(item)
            item.routine = routine
            order += 1
        }
        try? context.save()
        return routine
    }

    /// 出现最多的次数；并列时取较大的
    nonisolated static func commonReps(_ reps: [Int]) -> Int? {
        Dictionary(grouping: reps, by: { $0 }).max { ($0.value.count, $0.key) < ($1.value.count, $1.key) }?.key
    }

    // MARK: 补录

    static func backfill(name: String, start: Date, minutes: Int, in context: ModelContext) -> Workout {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let workout = Workout(name: trimmed.isEmpty ? trKey("补录训练") : storedName(trimmed), startedAt: start)
        workout.endedAt = start.addingTimeInterval(TimeInterval(minutes * 60))
        // 那时还没记过体重就用最近一次的，否则自重动作的容量会是 0；编辑页里可以改
        context.setBodyWeight(of: workout, before: start)
        if workout.bodyWeightKg == 0 { context.setBodyWeight(of: workout) }
        context.insert(workout)
        try? context.save()
        return workout
    }

    /// 编辑页关闭后收尾：没加动作就不保留，否则按正常完成处理
    static func finishBackfill(_ workout: Workout, in context: ModelContext) {
        let sets = (workout.entries ?? []).flatMap { $0.sets ?? [] }
        guard !sets.isEmpty else { return delete([workout], in: context) }
        // 补录的都是已经做完的组
        if !sets.contains(where: \.isCompleted) {
            for set in sets {
                set.isCompleted = true
                set.completedAt = workout.startedAt
            }
        }
        try? context.save()
        if workout.healthKitID.isEmpty { AppEvents.workoutFinished(workout, in: context) } else { AppEvents.refresh(in: context) }
    }
}
