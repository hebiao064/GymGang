import Foundation
import SwiftData

/// 全部历史训练的轻量汇总，一次读出来后所有图表共用，不再碰数据库对象。
struct StatsData: Sendable {
    struct ExerciseInfo: Sendable {
        /// 动作仍在库里时才有，用来跳转详情
        var id: UUID?
        var seedKey = ""
        var name: String
        var muscle: Muscle?
        var secondary: [Muscle] = []
        var mode = TrackingMode.weightReps
    }

    struct WorkoutRow: Sendable {
        var start: Date
        var end: Date
        var hasBodyWeight = false
        /// 正式组数，不含热身
        var sets = 0
        var volumeKg = 0.0
        var seconds: Double { max(0, end.timeIntervalSince(start)) }
    }

    /// 一次训练里的一个动作
    struct Entry: Sendable {
        /// workouts 的下标
        var workout: Int
        /// exercises 的键
        var exercise: String
        var sets = 0
        var volumeKg = 0.0
        var bestOneRepMax = 0.0
        var topWeightKg = 0.0
        var bestReps = 0
        /// 计时动作单组最长
        var bestSeconds = 0
        /// 有氧动作合计
        var cardioSeconds = 0
        var cardioMeters = 0.0
    }

    /// 按开始时间从旧到新
    var workouts: [WorkoutRow] = []
    /// 按所属训练从旧到新
    var entries: [Entry] = []
    var exercises: [String: ExerciseInfo] = [:]

    func date(of entry: Entry) -> Date { workouts[entry.workout].start }

    /// 所有历史里某几个动作的最好成绩（任取其一）
    func best(seedKeys: Set<String>, _ value: (Entry) -> Double) -> Double {
        let keys = Set(exercises.filter { seedKeys.contains($0.value.seedKey) }.keys)
        return entries.lazy.filter { keys.contains($0.exercise) }.map(value).max() ?? 0
    }
}

extension StatsData {
    /// 在后台用独立的 context 读取，不阻塞界面
    static func load(_ container: ModelContainer) async -> StatsData? {
        await Task.detached(priority: .userInitiated) { try? Database.read(container) { try load($0) } }.value
    }

    static func load(_ context: ModelContext) throws -> StatsData {
        var data = StatsData()
        // 四张表各查一次，再按关系归并。从 entry.sets 往下取会逐条查库，组数上万时慢几倍。
        let workouts = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt)]))
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        let entries = try context.fetch(FetchDescriptor<WorkoutEntry>())
        let sets = try context.fetch(FetchDescriptor<SetEntry>(predicate: #Predicate { $0.isCompleted }))

        var workoutIndex: [PersistentIdentifier: Int] = [:]
        for w in workouts {
            workoutIndex[w.persistentModelID] = data.workouts.count
            data.workouts.append(WorkoutRow(start: w.startedAt, end: w.endedAt ?? w.startedAt, hasBodyWeight: w.bodyWeightKg > 0))
        }
        var keys: [PersistentIdentifier: String] = [:]
        for e in exercises {
            let key = e.id.uuidString
            keys[e.persistentModelID] = key
            data.exercises[key] = ExerciseInfo(id: e.id, seedKey: e.seedKey, name: e.displayName, muscle: e.muscle, secondary: e.secondary, mode: e.mode)
        }

        var rows: [PersistentIdentifier: Entry] = [:]
        for entry in entries {
            // 进行中的训练不在 workoutIndex 里，自然跳过
            guard let workoutID = entry.workout?.persistentModelID, let n = workoutIndex[workoutID] else { continue }
            if let key = entry.exercise.flatMap({ keys[$0.persistentModelID] }) {
                rows[entry.persistentModelID] = Entry(workout: n, exercise: key)
            } else {
                // 动作已不在库里，按当时的名称归并
                let key = "name:" + entry.exerciseName
                data.exercises[key] = ExerciseInfo(name: entry.title)
                rows[entry.persistentModelID] = Entry(workout: n, exercise: key)
            }
        }

        var used: Set<PersistentIdentifier> = []
        for set in sets {
            guard let id = set.entry?.persistentModelID, var row = rows[id] else { continue }
            used.insert(id)
            let mode = data.exercises[row.exercise]?.mode ?? .weightReps
            if mode == .cardio {
                row.cardioSeconds += set.durationSeconds
                row.cardioMeters += set.distanceMeters
            }
            let record = set.record
            // 自重和辅助动作不知道体重时，负荷不完整，不估算 1RM，否则补上体重后会显示成大幅进步
            let loadKnown = (mode != .bodyweight && mode != .assisted) || data.workouts[row.workout].hasBodyWeight
            if !record.isWarmup {
                row.sets += 1
                row.volumeKg += Stats.volume([record])
                if loadKnown { row.bestOneRepMax = max(row.bestOneRepMax, Stats.bestOneRepMax([record])) }
                if record.reps > 0 { row.topWeightKg = max(row.topWeightKg, record.weightKg) }
                row.bestReps = max(row.bestReps, record.reps)
                row.bestSeconds = max(row.bestSeconds, set.durationSeconds)
            }
            rows[id] = row
        }
        // 按训练排序；同一场训练内的先后不影响任何统计
        data.entries = rows.filter { used.contains($0.key) }.values.sorted { ($0.workout, $0.exercise) < ($1.workout, $1.exercise) }
        for row in data.entries {
            data.workouts[row.workout].sets += row.sets
            data.workouts[row.workout].volumeKg += row.volumeKg
        }
        return data
    }
}
