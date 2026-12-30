import Foundation
import SwiftData

/// 把手表上完成的训练写进数据库
@MainActor
enum WatchImport {
    /// 同一次训练只写一次。写入失败时抛出错误并撤回，手表会保留副本稍后重发。
    @discardableResult
    static func save(_ record: WatchWorkout, in context: ModelContext) throws -> Workout? {
        let id = record.id
        guard try context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })) == 0 else { return nil }

        let day = try record.dayID.flatMap { dayID in try context.fetch(FetchDescriptor<ProgramDay>(predicate: #Predicate { $0.id == dayID })).first }

        let workout = Workout(name: record.name.isEmpty ? trKey("自由训练") : record.name, startedAt: record.startedAt)
        workout.id = id
        workout.endedAt = max(record.endedAt ?? record.lastDoneAt ?? record.startedAt, record.startedAt)
        workout.source = "watch"
        // 手表已经写进健康的训练带着标识，手机不会再写一遍
        workout.healthKitID = record.healthKitID
        workout.calories = record.calories.rounded()
        workout.averageHeartRate = record.heartRate.rounded()
        context.setBodyWeight(of: workout, before: workout.endedAt ?? record.startedAt)
        // 手机上已经没有体重记录，分不清手表上那份是哪来的，按「健康」处理
        if workout.bodyWeightKg == 0 { (workout.bodyWeightKg, workout.isBodyWeightFromHealth) = (record.bodyWeightKg, true) }
        workout.note = record.note
        workout.programDayID = record.dayID
        workout.routineID = record.routineID
        context.insert(workout)

        let kept = record.pruned
        let supersets = kept.supersets
        let byKey = kept.entries.isEmpty ? [:] : context.exercisesByKey()
        for item in kept.entries { append(item, superset: supersets.contains(item.superset) ? item.superset : "", rest: item.rest, byKey, to: workout, in: context) }
        let old = day.map { (status: $0.status, workoutID: $0.workoutID) }
        if let day, day.status != .done {
            day.status = .done
            day.workoutID = id
        }
        do { try context.save() } catch {
            if let day, let old { (day.status, day.workoutID) = (old.status, old.workoutID) }
            context.delete(workout)
            throw error
        }
        if let facts = TemplateFacts(record, endedAt: workout.endedAt ?? record.startedAt) { TemplateAsk.shared.finished(facts) }
        return workout
    }

    /// 手表上刚开始的训练，手机上也建一场编号一样、还没练完的。写入失败时撤回
    static func start(_ record: WatchWorkout, in context: ModelContext) throws -> Workout {
        let workout = Workout(name: record.name.isEmpty ? trKey("自由训练") : record.name, startedAt: record.startedAt)
        workout.id = record.id
        context.setBodyWeight(of: workout)
        if workout.bodyWeightKg == 0 { (workout.bodyWeightKg, workout.isBodyWeightFromHealth) = (record.bodyWeightKg, true) }
        workout.programDayID = record.dayID
        workout.routineID = record.routineID
        context.insert(workout)
        let byKey = record.entries.isEmpty ? [:] : context.exercisesByKey()
        // 练的时候才组成的超级组，等存好以后再组，这样记得住各自原来休息多久
        for item in record.entries { append(item, superset: item.ownRest == nil ? item.superset : "", rest: item.ownRest ?? item.rest, byKey, to: workout, in: context) }
        do { try context.save() } catch {
            context.delete(workout)
            throw error
        }
        return workout
    }

    @discardableResult
    static func append(_ item: WatchEntry, superset: String = "", rest: Int, _ byKey: [String: Exercise], to workout: Workout, in context: ModelContext) -> WorkoutEntry {
        let entry = WorkoutEntry(order: ((workout.entries ?? []).map(\.order).max() ?? -1) + 1, exercise: byKey[item.key] ?? placeholder(for: item, in: context), restSeconds: rest)
        entry.note = item.note
        entry.supersetID = superset
        context.insert(entry)
        entry.workout = workout
        for (n, set) in item.sets.enumerated() { append(set, order: n, to: entry, in: context) }
        return entry
    }

    @discardableResult
    static func append(_ set: WatchSet, order: Int, to entry: WorkoutEntry, in context: ModelContext) -> SetEntry {
        let new = SetEntry(order: order, weightKg: set.values.weightKg, reps: set.values.reps)
        new.values = set.values.setValues
        new.isCompleted = set.isDone
        new.completedAt = set.doneAt
        context.insert(new)
        new.entry = entry
        return new
    }

    /// 动作在手机上已经找不到时补一个归档的自定义动作，成绩不丢，也不会出现在动作库里
    private static func placeholder(for item: WatchEntry, in context: ModelContext) -> Exercise {
        let exercise = Exercise(name: item.name, muscle: .fullBody, equipment: .other)
        exercise.modeRaw = item.mode
        exercise.isArchived = true
        context.insert(exercise)
        return exercise
    }
}
