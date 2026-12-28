import Foundation
import SwiftData

/// CSV 与数据库之间的转换。都可以在后台上下文里调用。
enum WorkoutCSVStore {
    // MARK: 导出

    static func workouts(in context: ModelContext) throws -> [CSVWorkout] {
        let sets = Dictionary(grouping: try context.fetch(FetchDescriptor<SetEntry>(predicate: #Predicate { $0.isCompleted }))) { $0.entry?.persistentModelID }
        let entries = Dictionary(grouping: try context.fetch(FetchDescriptor<WorkoutEntry>())) { $0.workout?.persistentModelID }
        let workouts = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt)]))
        return workouts.map { w in
            let list = (entries[w.persistentModelID] ?? []).sorted { $0.order < $1.order }
            var letters: [String: String] = [:]
            let exercises = list.compactMap { e -> CSVExercise? in
                let done = (sets[e.persistentModelID] ?? []).sorted { $0.order < $1.order }
                guard !done.isEmpty else { return nil }
                if !e.supersetID.isEmpty, letters[e.supersetID] == nil { letters[e.supersetID] = letter(letters.count) }
                return CSVExercise(name: e.title, note: e.note, superset: letters[e.supersetID] ?? "", muscle: e.exercise?.muscle, equipment: e.exercise?.equipment, mode: e.exercise?.mode,
                                   sets: done.map { CSVSet(kind: $0.kind, weightKg: $0.weightKg, reps: $0.reps, seconds: $0.durationSeconds, meters: $0.distanceMeters, incline: $0.incline, rpe: $0.rpe) })
            }
            return CSVWorkout(name: w.displayName, start: w.startedAt, end: w.endedAt ?? w.startedAt, note: w.note, exercises: exercises)
        }
    }

    private static func letter(_ n: Int) -> String { n < 26 ? String(UnicodeScalar(UInt8(65 + n))) : "\(n + 1)" }

    // MARK: 导入

    struct Match: Identifiable, Equatable, Sendable {
        /// 文件里的动作名
        var name: String
        /// 对应的本机动作；nil 表示新建
        var exerciseID: UUID?
        var exerciseName = ""
        var sets = 0
        var id: String { name }
    }
    struct Preview: Equatable, Sendable {
        var file: WorkoutCSV.File
        /// 本机还没有的训练
        var new: [CSVWorkout] = []
        var duplicates = 0
        /// 只含 new 里出现的动作，新建的排在前面
        var matches: [Match] = []
        var setCount: Int { new.reduce(0) { $0 + $1.setCount } }
    }

    /// 开始时间在同一分钟就算同一次训练：部分 App 导出时不带秒
    private static func minute(_ date: Date) -> Int { Int((date.timeIntervalSince1970 / 60).rounded(.down)) }

    static func preview(_ file: WorkoutCSV.File, in context: ModelContext) throws -> Preview {
        let existing = Set(try context.fetch(FetchDescriptor<Workout>()).map { minute($0.startedAt) })
        var preview = Preview(file: file, new: file.workouts.filter { !existing.contains(minute($0.start)) })
        preview.duplicates = file.workouts.count - preview.new.count

        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let bySeed = Dictionary(exercises.filter { !$0.isCustom }.map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        // 同名时优先用没归档的
        let byName = Dictionary(exercises.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { $0.isArchived ? $1 : $0 })
        // 内置动作的英文名；文件可能是英文界面导出的
        let byEnglish = Dictionary(exercises.compactMap { e in e.isCustom ? nil : AppLanguage.english[e.name].map { ($0.lowercased(), e) } }, uniquingKeysWith: { a, _ in a })
        var sets: [String: Int] = [:]
        for e in preview.new.flatMap(\.exercises) { sets[e.name, default: 0] += e.sets.count }
        preview.matches = sets.map { name, count in
            let found = byName[name.lowercased()] ?? byEnglish[name.lowercased()] ?? ImportedExerciseNames.seedKey(for: name).flatMap { bySeed[$0] }
            return Match(name: name, exerciseID: found?.id, exerciseName: found?.displayName ?? "", sets: count)
        }
        .sorted { a, b in
            if (a.exerciseID == nil) != (b.exerciseID == nil) { return a.exerciseID == nil }
            return a.sets != b.sets ? a.sets > b.sets : a.name < b.name
        }
        return preview
    }

    /// 只在最后保存一次；出错时丢弃 context 即可，数据库不变。返回新建的动作数。
    @discardableResult
    static func insert(_ workouts: [CSVWorkout], matches: [Match], in context: ModelContext) throws -> Int {
        context.autosaveEnabled = false
        let byID = Dictionary(try context.fetch(FetchDescriptor<Exercise>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var byName = Dictionary(matches.compactMap { m in m.exerciseID.flatMap { byID[$0] }.map { (m.name, $0) } }, uniquingKeysWith: { a, _ in a })
        let samples = Dictionary(grouping: workouts.flatMap(\.exercises), by: \.name)
        var created = 0
        for (name, list) in samples where byName[name] == nil {
            let guess = ImportedExerciseNames.guess(name)
            let muscle = list.lazy.compactMap(\.muscle).first ?? guess.muscle, equipment = list.lazy.compactMap(\.equipment).first ?? guess.equipment
            let exercise = Exercise(name: name, muscle: muscle, equipment: equipment)
            exercise.mode = list.lazy.compactMap(\.mode).first ?? ImportedExerciseNames.guessMode(list.flatMap(\.sets), muscle: muscle, equipment: equipment)
            context.insert(exercise)
            byName[name] = exercise
            created += 1
        }

        let raw = BodyMetricKind.weight.rawValue
        let weights = try context.fetch(FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == raw }, sortBy: [SortDescriptor(\.date)])).map { (date: $0.date, kg: $0.value, isFromHealth: $0.source == "health") }
        for row in workouts {
            let workout = Workout(name: row.name, startedAt: row.start)
            workout.endedAt = row.end
            workout.note = row.note
            // 当时没有体重记录就用最早的一条，比按 0 算准确
            let weight = weights.last { $0.date <= row.start } ?? weights.first
            (workout.bodyWeightKg, workout.isBodyWeightFromHealth) = (weight?.kg ?? 0, weight?.isFromHealth ?? false)
            context.insert(workout)
            let supersets = Dictionary(uniqueKeysWithValues: Set(row.exercises.map(\.superset)).filter { !$0.isEmpty }.map { ($0, UUID().uuidString) })
            for (n, e) in row.exercises.enumerated() {
                guard let exercise = byName[e.name] else { continue }
                let entry = WorkoutEntry(order: n, exercise: exercise, restSeconds: exercise.effectiveRest())
                entry.note = e.note
                entry.supersetID = supersets[e.superset] ?? ""
                context.insert(entry)
                entry.workout = workout
                for (i, s) in e.sets.enumerated() {
                    let set = SetEntry(order: i, weightKg: s.weightKg, reps: s.reps, kind: s.kind)
                    (set.durationSeconds, set.distanceMeters, set.incline, set.rpe) = (s.seconds, s.meters, s.incline, s.rpe)
                    (set.isCompleted, set.completedAt) = (true, row.start)
                    context.insert(set)
                    set.entry = entry
                }
            }
        }
        try context.save()
        return created
    }
}
