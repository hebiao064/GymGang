import Foundation
import SwiftData
import WidgetKit

/// 把小组件需要的数据写进 App Group，再让小组件刷新
@MainActor
enum WidgetBridge {
    private static var task: Task<Void, Never>?

    /// 可以放心频繁调用：连续调用只算最后一次，内容没变就不刷新小组件。
    static func refresh(in context: ModelContext) {
        // 训练完成或放弃后都会走到这里，顺便收起锁屏上的训练状态
        if context.activeWorkout == nil { LiveActivityController.end() }
        // 汇总在后台上下文里做，先存盘才能读到最新数据
        if context.hasChanges { try? context.save() }
        let container = context.container
        task?.cancel()
        task = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let snapshot = Database.read(container) { makeSnapshot(in: $0) }
            guard !Task.isCancelled else { return }
            await publish(snapshot)
        }
    }

    private static func publish(_ snapshot: WidgetSnapshot) {
        var old = WidgetSnapshot.load()
        old.updatedAt = snapshot.updatedAt
        guard old != snapshot else { return }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// 只读取小组件会用到的日期范围
    nonisolated static func makeSnapshot(in context: ModelContext, now: Date = Date(), defaults: UserDefaults = .standard) -> WidgetSnapshot {
        let calendar = Calendar.training
        let today = calendar.startOfDay(for: now)
        let day = { (n: Int) in calendar.date(byAdding: .day, value: n, to: today) ?? today }
        var s = WidgetSnapshot()
        s.updatedAt = now
        s.unit = defaults.string(forKey: Pref.unit) ?? WeightUnit.kg.rawValue
        s.days = trainedDays(from: day(-100), calendar: calendar, in: context)
        s.plans = plans(from: today, to: day(14), calendar: calendar, in: context)
        s.todayPlan = s.plan(on: now, calendar: calendar)?.title ?? ""

        let tomorrow = day(1)
        s.dietDate = today
        let foods = (try? context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { $0.date >= today && $0.date < tomorrow }))) ?? []
        for food in foods {
            s.kcalEaten += food.kcal
            s.protein += food.protein
            s.carbs += food.carbs
            s.fat += food.fat
        }
        let water = (try? context.fetch(FetchDescriptor<WaterLog>(predicate: #Predicate { $0.date >= today && $0.date < tomorrow }))) ?? []
        s.waterMl = water.reduce(0) { $0 + $1.ml }
        s.kcalGoal = defaults.double(forKey: Pref.kcalGoal)
        s.proteinGoal = defaults.double(forKey: Pref.proteinGoal)
        s.carbsGoal = defaults.double(forKey: Pref.carbsGoal)
        s.fatGoal = defaults.double(forKey: Pref.fatGoal)
        s.waterGoalMl = defaults.object(forKey: Pref.waterGoalMl) as? Double ?? 2000

        var fasting = FetchDescriptor<FastingSession>(predicate: #Predicate { $0.endedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        fasting.fetchLimit = 1
        if let session = (try? context.fetch(fasting))?.first {
            s.fastingStart = session.startedAt
            s.fastingTargetHours = session.targetHours
        }
        return s
    }

    nonisolated private static func trainedDays(from start: Date, calendar: Calendar, in context: ModelContext) -> [WidgetSnapshot.Day] {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= start }, sortBy: [SortDescriptor(\.startedAt)])
        d.relationshipKeyPathsForPrefetching = [\.entries]
        let byDay = Dictionary(grouping: (try? context.fetch(d)) ?? []) { calendar.startOfDay(for: $0.startedAt) }
        return byDay.keys.sorted().map { date in
            let workouts = (byDay[date] ?? []).sorted { ($0.dayOrder, $0.startedAt) < ($1.dayOrder, $1.startedAt) }
            return WidgetSnapshot.Day(date: date,
                                      volumeKg: workouts.reduce(0) { $0 + $1.volumeKg },
                                      title: workouts.map(\.displayName).filter { !$0.isEmpty }.joined(separator: WidgetSnapshot.titleSeparator),
                                      minutes: Int(workouts.reduce(0) { $0 + max(0, $1.duration) } / 60))
        }
    }

    nonisolated private static func plans(from start: Date, to end: Date, calendar: Calendar, in context: ModelContext) -> [WidgetSnapshot.Plan] {
        let d = FetchDescriptor<ProgramDay>(predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)])
        let days = ((try? context.fetch(d)) ?? []).filter { $0.program?.isActive == true && $0.status != .skipped }
        guard !days.isEmpty else { return [] }

        let decoded = days.map { (day: $0, items: $0.items) }
        let keys = Set(decoded.flatMap(\.items).map(\.exerciseKey))
        let builtIn = Array(keys), custom = keys.compactMap(UUID.init(uuidString:))
        let exercises = (try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { builtIn.contains($0.seedKey) || custom.contains($0.id) }))) ?? []
        let names = Dictionary(exercises.map { ($0.refKey, $0.displayName) }, uniquingKeysWith: { a, _ in a })

        // 同一天有多个计划时合并成一条
        return Dictionary(grouping: decoded) { calendar.startOfDay(for: $0.day.date) }
            .map { date, group in
                WidgetSnapshot.Plan(date: date,
                                    title: group.map(\.day.displayTitle).filter { !$0.isEmpty }.joined(separator: tr("、")),
                                    items: group.flatMap(\.items).compactMap { item in names[item.exerciseKey].map { .init(name: $0, sets: item.sets.count) } },
                                    isDone: group.allSatisfy { $0.day.status == .done })
            }
            .sorted { $0.date < $1.date }
    }
}
