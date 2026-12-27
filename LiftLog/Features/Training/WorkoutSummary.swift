import Foundation
import SwiftData

/// 总结页里需要翻历史才能得到的数据
struct WorkoutSummary {
    struct Record: Identifiable {
        let id = UUID()
        var exercise: String
        var pr: WorkoutPR
    }
    struct Totals {
        var duration: TimeInterval
        var volumeKg: Double
        var sets: Int

        init(_ workout: Workout) {
            duration = workout.duration
            volumeKg = workout.volumeKg
            sets = workout.completedSets.count
        }
    }
    var records: [Record] = []
    /// 上一次同名训练
    var last: (date: Date, totals: Totals)?

    /// 训练多年后要读几千组，放到后台用单独的 context 算，不卡界面。训练需已保存。
    static func load(workoutID: UUID, container: ModelContainer) async -> WorkoutSummary {
        await Task.detached(priority: .userInitiated) {
            Database.read(container) { context in
                var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.id == workoutID })
                d.fetchLimit = 1
                guard let workout = try? context.fetch(d).first else { return WorkoutSummary() }
                return WorkoutSummary(records: records(of: workout), last: lastSameName(as: workout, in: context).map { ($0.startedAt, Totals($0)) })
            }
        }.value
    }

    private static func records(of workout: Workout) -> [Record] {
        // 同一动作可能分成两张卡片，合起来比
        var seen: [Exercise] = []
        return workout.sortedEntries.flatMap { entry -> [Record] in
            guard let exercise = entry.exercise, !seen.contains(where: { $0 === exercise }) else { return [] }
            seen.append(exercise)
            var current: [SetValues] = [], history: [SetValues] = []
            for other in exercise.entries ?? [] {
                guard let owner = other.workout else { continue }
                let done = (other.sets ?? []).filter(\.isCompleted).map(\.values)
                if owner === workout {
                    current += done
                } else if owner.endedAt != nil, owner.startedAt < workout.startedAt {
                    history += done
                }
            }
            return WorkoutPR.detect(mode: exercise.mode, current: current, history: history).map { Record(exercise: exercise.displayName, pr: $0) }
        }
    }

    private static func lastSameName(as workout: Workout, in context: ModelContext) -> Workout? {
        let name = workout.name, start = workout.startedAt
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.name == name && $0.startedAt < start && $0.endedAt != nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }
}
