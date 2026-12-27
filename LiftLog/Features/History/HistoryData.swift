import Foundation
import SwiftData

// 训练的纯值快照。日历、纪录和报告的计算都只认它，不依赖数据库，便于放到后台和写测试。

struct HistorySet: Equatable, Sendable {
    /// 对应的 SetEntry，用来在详情页标出纪录
    var ref: PersistentIdentifier?
    /// 用户填写的重量
    var weightKg: Double = 0
    /// 实际负荷，自重动作已加上体重
    var loadKg: Double = 0
    var reps = 0
    var seconds = 0
    var meters: Double = 0
    var isWarmup = false
}

struct HistoryLift: Equatable, Sendable {
    /// Exercise.refKey；动作已删除时用名称代替
    var key: String
    var name: String
    var muscle: Muscle?
    var secondary: [Muscle] = []
    var mode = TrackingMode.weightReps
    var sets: [HistorySet]

    var workingSets: [HistorySet] { sets.filter { !$0.isWarmup } }
}

struct HistorySession: Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var start: Date
    var duration: TimeInterval = 0
    var dayOrder = 0
    /// 只含已完成的组
    var lifts: [HistoryLift] = []

    var volumeKg: Double {
        Stats.volume(lifts.flatMap(\.sets).map { SetRecord(weightKg: $0.loadKg, reps: $0.reps, isWarmup: $0.isWarmup) })
    }
    /// 不含热身组，与统计页口径一致
    var setCount: Int { lifts.reduce(0) { $0 + $1.workingSets.count } }
}

extension HistoryLift {
    /// 体重和记录方式只取一次，避免每组都顺着关系去查。负荷算法与 SetEntry.loadKg 一致。
    init(_ entry: WorkoutEntry, sets: [SetEntry], bodyWeightKg body: Double) {
        let exercise = entry.exercise
        let mode = exercise?.mode ?? .weightReps
        let facts = sets.compactMap { set -> (Int, HistorySet)? in
            guard set.isCompleted else { return nil }
            let weight = set.weightKg
            let load: Double = switch mode {
            case .weightReps: weight
            case .bodyweight: body + weight
            case .assisted: max(0, body - weight)
            case .duration, .cardio: 0
            }
            return (set.order, HistorySet(ref: set.persistentModelID, weightKg: weight, loadKg: load, reps: set.reps,
                                          seconds: set.durationSeconds, meters: set.distanceMeters, isWarmup: set.kind == .warmup))
        }
        self.init(key: exercise?.refKey ?? entry.exerciseName, name: entry.title, muscle: exercise?.muscle,
                  secondary: exercise?.secondary ?? [], mode: mode, sets: facts.sorted { $0.0 < $1.0 }.map(\.1))
    }
}

extension HistorySession {
    init(_ workout: Workout) {
        self.init(workout, entries: workout.entries ?? []) { $0.sets ?? [] }
    }

    init(_ workout: Workout, entries: [WorkoutEntry], setsOf: (WorkoutEntry) -> [SetEntry]) {
        let body = workout.bodyWeightKg
        let lifts = entries.map { ($0.order, HistoryLift($0, sets: setsOf($0), bodyWeightKg: body)) }
        self.init(id: workout.id, name: workout.name.isEmpty ? tr("未命名训练") : workout.displayName, start: workout.startedAt,
                  duration: max(0, workout.duration), dayOrder: workout.dayOrder,
                  lifts: lifts.filter { !$0.1.sets.isEmpty }.sorted { $0.0 < $1.0 }.map(\.1))
    }
}

/// 在单独的后台上下文读取已完成的训练，从旧到新。
/// 三张表各查一次再在内存里拼起来：逐个训练读关系会产生上万次小查询，一千多次训练要好几秒。
enum HistoryLoader {
    /// interval 为空表示全部
    static func sessions(_ container: ModelContainer, in interval: DateInterval? = nil) async -> [HistorySession] {
        await Task.detached(priority: .userInitiated) {
            Database.read(container) { context -> [HistorySession] in
                guard let interval else {
                    return assemble(context, workouts: #Predicate { $0.endedAt != nil }, entries: nil, sets: #Predicate { $0.isCompleted })
                }
                let from = interval.start, to = interval.end
                return assemble(
                    context, workouts: #Predicate { $0.endedAt != nil && $0.startedAt >= from && $0.startedAt < to },
                    entries: #Predicate { e in e.workout.flatMap { $0.startedAt >= from && $0.startedAt < to } == true },
                    sets: #Predicate { s in s.isCompleted && s.entry.flatMap { $0.workout.flatMap { $0.startedAt >= from && $0.startedAt < to } } == true })
            }
        }.value
    }

    /// 只取指定动作到某个时间为止（含）的记录
    static func past(_ container: ModelContainer, exerciseIDs ids: [UUID], until date: Date) async -> [HistorySession] {
        await Task.detached(priority: .userInitiated) {
            Database.read(container) { context -> [HistorySession] in
                assemble(
                    context, workouts: #Predicate { $0.endedAt != nil && $0.startedAt <= date },
                    entries: #Predicate { e in e.exercise.flatMap { ids.contains($0.id) } == true },
                    sets: #Predicate { s in s.isCompleted && s.entry.flatMap { $0.exercise.flatMap { ids.contains($0.id) } } == true })
                .filter { !$0.lifts.isEmpty }
            }
        }.value
    }

    private static func assemble(_ context: ModelContext, workouts: Predicate<Workout>, entries: Predicate<WorkoutEntry>?, sets: Predicate<SetEntry>) -> [HistorySession] {
        let list = (try? context.fetch(FetchDescriptor(predicate: workouts, sortBy: [SortDescriptor(\.startedAt)]))) ?? []
        guard let allEntries = try? context.fetch(FetchDescriptor(predicate: entries)), let allSets = try? context.fetch(FetchDescriptor(predicate: sets)) else {
            // 系统不支持上面的跨表条件时退回逐个读关系，慢但结果一样
            return list.map(HistorySession.init)
        }
        let entriesByWorkout = Dictionary(grouping: allEntries) { $0.workout?.persistentModelID }
        let setsByEntry = Dictionary(grouping: allSets) { $0.entry?.persistentModelID }
        return list.map { workout in
            HistorySession(workout, entries: entriesByWorkout[workout.persistentModelID] ?? []) { setsByEntry[$0.persistentModelID] ?? [] }
        }
    }
}
