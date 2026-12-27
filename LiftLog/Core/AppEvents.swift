import Foundation
import SwiftData

/// 数据变化后需要通知系统集成的地方，都从这里走。
@MainActor
enum AppEvents {
    static func workoutStarted(_ workout: Workout, in context: ModelContext) {
        LiveActivityController.start(workout)
        WatchBridge.shared.push(in: context)
    }
    static func workoutFinished(_ workout: Workout, in context: ModelContext) {
        HealthService.shared.save(workout, in: context)
        refresh(in: context)
        AccountStore.shared.workoutFinished()
    }
    static func dietChanged(in context: ModelContext) { WidgetBridge.refresh(in: context) }
    /// 历史、计划或断食状态变化
    static func refresh(in context: ModelContext) {
        WidgetBridge.refresh(in: context)
        WatchBridge.shared.push(in: context)
    }
}

extension ModelContext {
    /// 最近一次体重；没有返回 0
    func latestBodyWeightKg(before date: Date = .distantFuture) -> Double { latestBodyWeight(before: date)?.value ?? 0 }
    /// 记下训练时的体重
    func setBodyWeight(of workout: Workout, before date: Date = .distantFuture) {
        let latest = latestBodyWeight(before: date)
        (workout.bodyWeightKg, workout.isBodyWeightFromHealth) = (latest?.value ?? 0, latest?.source == "health")
    }
    private func latestBodyWeight(before date: Date) -> BodyMetric? {
        let raw = BodyMetricKind.weight.rawValue
        var d = FetchDescriptor<BodyMetric>(predicate: #Predicate { $0.kindRaw == raw && $0.date <= date }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? fetch(d))?.first
    }
    /// refKey → 动作
    func exercisesByKey() -> [String: Exercise] {
        Dictionary(((try? fetch(FetchDescriptor<Exercise>())) ?? []).map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
    }
    var activeWorkout: Workout? {
        (try? fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt == nil })))?.first
    }
}
