import Foundation
import SwiftData

/// 动作相关的数据库读写。查询结果都是值类型，可以在后台上下文里算好再交给界面。
enum ExerciseStore {
    /// 内置动作按清单顺序（常见的在前），自定义动作排在后面
    static let catalogOrder = Dictionary(uniqueKeysWithValues: ExerciseCatalog.items.enumerated().map { ($1.key, $0) })

    static func sorted(_ exercises: [Exercise]) -> [Exercise] {
        exercises.sorted {
            let a = catalogOrder[$0.seedKey] ?? .max, b = catalogOrder[$1.seedKey] ?? .max
            return a != b ? a < b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// 在后台读取，练了几年、上千次记录时也不卡界面
    @MainActor
    static func background<T: Sendable>(_ context: ModelContext, _ work: @escaping @Sendable (ModelContext) -> T) async -> T {
        // 后台上下文只能看到已保存的数据
        if context.hasChanges { try? context.save() }
        let container = context.container
        return await Task.detached(priority: .userInitiated) { Database.read(container, work) }.value
    }

    /// 已完成训练中的记录，从新到旧。同一次训练里出现两次的动作合并成一条。
    static func sessions(exerciseID id: UUID, in context: ModelContext) -> [ExerciseSession] {
        var descriptor = FetchDescriptor<WorkoutEntry>(predicate: #Predicate { $0.exercise?.id == id }, sortBy: [SortDescriptor(\.order)])
        // 一次取回，避免上千次历史逐条查询
        descriptor.relationshipKeyPathsForPrefetching = [\.workout, \.sets]
        var result: [UUID: ExerciseSession] = [:]
        for entry in (try? context.fetch(descriptor)) ?? [] {
            guard let workout = entry.workout, workout.endedAt != nil else { continue }
            let loadKnown = (entry.mode != .bodyweight && entry.mode != .assisted) || workout.bodyWeightKg > 0
            let sets = entry.sortedSets.filter(\.isCompleted).map {
                LoggedSet(kind: $0.kind, weightKg: $0.weightKg, loadKg: $0.loadKg, loadKnown: loadKnown, reps: $0.reps, seconds: $0.durationSeconds,
                          meters: $0.distanceMeters, incline: $0.incline, rpe: $0.rpe)
            }
            guard !sets.isEmpty else { continue }
            var session = result[workout.id] ?? ExerciseSession(id: workout.id, date: workout.startedAt, title: workout.displayName, sets: [])
            session.sets += sets
            session.note = [session.note, entry.note].filter { !$0.isEmpty }.joined(separator: "\n")
            result[workout.id] = session
        }
        return result.values.sorted { $0.date > $1.date }
    }

    static func workout(id: UUID, in context: ModelContext) -> Workout? {
        (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })))?.first
    }

    /// 最近 90 天每个动作练了几次
    static func recentUsage(now: Date = Date(), in context: ModelContext) -> [UUID: Int] {
        let start = now.addingTimeInterval(-90 * 86400)
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= start })
        descriptor.relationshipKeyPathsForPrefetching = [\.entries]
        var count: [UUID: Int] = [:]
        for workout in (try? context.fetch(descriptor)) ?? [] {
            // 同一次训练里重复出现只算一次
            for id in Set((workout.entries ?? []).compactMap { $0.exercise?.id }) { count[id, default: 0] += 1 }
        }
        return count
    }
}

/// 新建或编辑自定义动作时的表单内容，保存前不影响原数据
struct ExerciseDraft: Equatable {
    var name = ""
    var muscle = Muscle.chest
    var subMuscle: SubMuscle?
    var secondary: Set<Muscle> = []
    var equipment = Equipment.barbell
    var mode = TrackingMode.weightReps
    /// 0 表示没单独设过
    var defaultRest = 0
    var imageData: Data?

    init(name: String = "", muscle: Muscle = .chest, subMuscle: SubMuscle? = nil) {
        self.name = name
        self.muscle = muscle
        self.subMuscle = subMuscle
    }

    init(_ exercise: Exercise) {
        name = exercise.name
        muscle = exercise.muscle
        subMuscle = exercise.subMuscle
        secondary = Set(exercise.secondary)
        equipment = exercise.equipment
        mode = exercise.mode
        defaultRest = exercise.defaultRest
        imageData = exercise.imageData
    }

    /// 随填写的肌群和器材变化
    var restAdvice: RestAdvice { .custom(muscle: muscle, sub: subMuscle, secondary: Array(secondary), equipment: equipment, mode: mode) }
    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    func apply(to exercise: Exercise) {
        exercise.name = trimmedName
        exercise.muscle = muscle
        exercise.subMuscle = subMuscle?.parent == muscle ? subMuscle : nil
        exercise.secondary = Muscle.allCases.filter { secondary.contains($0) && $0 != muscle }
        exercise.equipment = equipment
        exercise.mode = mode
        exercise.defaultRest = defaultRest
        if exercise.imageData != imageData { exercise.imageData = imageData }
    }
}
