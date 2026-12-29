#if DEBUG
import Foundation
import SwiftData

/// 仅供开发预览和界面测试：启动参数 `-demo YES [-tab 0…4] [-openWorkout YES] [-free YES] [-left 还剩几组没做] [-record YES 第一个动作破了纪录] [-idle YES 没在训练，模板叫练胸日、练背日] [-screen 名称]`，数据只在内存里。
@MainActor
enum DemoData {
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: "demo") }

    static func fill(_ context: ModelContext) throws {
        try fillBody(context)
        let keys: [(String, [PlannedExercise])] = [
            ("推日", [.init("bench_press", 4, 8, rest: 150), .init("incline_db_bench", 3, 10), .init("db_shoulder_press", 3, 10), .init("lateral_raise", 4, 15, rest: 60), .init("triceps_pushdown", 3, 12, rest: 60)]),
            ("拉日", [.init("pull_up", 4, 8, rest: 120), .init("barbell_row", 4, 8, rest: 120), .init("seated_row", 3, 10), .init("face_pull", 3, 15, rest: 60), .init("barbell_curl", 3, 10, rest: 60)]),
            ("腿日", [.init("squat", 4, 6, rest: 180), .init("romanian_deadlift", 3, 8, rest: 120), .init("leg_press", 3, 10, rest: 120), .init("leg_curl", 3, 12, rest: 60), .init("calf_raise", 4, 15, rest: 60)]),
        ]
        let byKey = context.exercisesByKey()
        let isIdle = UserDefaults.standard.bool(forKey: "idle")
        for (n, (name, items)) in keys.enumerated() {
            let routine = Routine(name: isIdle ? ["练胸日", "练背日", "练腿日"][n] : name)
            routine.order = n
            context.insert(routine)
            for (i, p) in items.enumerated() {
                guard let e = byKey[p.exerciseKey] else { continue }
                let item = RoutineItem(order: i, exercise: e, sets: p.sets.count, reps: p.sets.first?.reps ?? 10, restSeconds: p.restSeconds)
                context.insert(item)
                item.routine = routine
            }
        }
        let base: [Muscle: Double] = [.chest: 60, .back: 55, .legs: 80, .shoulders: 20, .triceps: 25, .biceps: 25, .calves: 60]
        for n in 0..<42 {
            let start = Date().addingTimeInterval(Double(n - 42) * 2.3 * 86400)
            let (name, items) = keys[n % 3]
            let workout = WorkoutService.start(name: name, planned: items, in: context)
            workout.startedAt = start
            for entry in workout.sortedEntries {
                for set in entry.sortedSets {
                    set.weightKg = entry.mode == .bodyweight ? Double(n / 9) * 2.5 : ((base[entry.exercise?.muscle ?? .chest] ?? 40) + Double(n / 6) * 2.5)
                    set.isCompleted = true
                    set.completedAt = start
                }
            }
            WorkoutService.finish(workout, in: context, at: start.addingTimeInterval(3600 + Double(n % 5) * 240))
        }
        try fillPlans(context)
        if isIdle { return }
        // `-free YES`：正在自由训练，还没有动作
        if UserDefaults.standard.bool(forKey: "free") { return _ = WorkoutService.start(routine: nil, in: context) }
        let current = WorkoutService.start(name: "推日", planned: keys[0].1, in: context)
        current.startedAt = Date().addingTimeInterval(-754)
        // `-left 2`：只剩最后两组没做
        let sets = current.sortedEntries.flatMap(\.sortedSets), left = UserDefaults.standard.string(forKey: "left").flatMap(Int.init)
        sets.prefix(left.map { max(0, sets.count - $0) } ?? 2).forEach { $0.isCompleted = true; $0.completedAt = Date() }
        // `-record YES`：第一个动作最后一组加了重量，破了纪录
        if UserDefaults.standard.bool(forKey: "record"), let set = current.sortedEntries.first?.sortedSets.last { set.weightKg += 2.5 }
        try context.save()
    }
}
#endif
