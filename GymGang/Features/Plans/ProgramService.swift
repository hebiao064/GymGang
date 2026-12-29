import Foundation
import SwiftData

/// 启用中的计划的数据操作
@MainActor
enum ProgramService {
    static func active(in context: ModelContext) -> Program? {
        try? context.fetch(FetchDescriptor<Program>(predicate: #Predicate { $0.isActive }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).first
    }

    /// 把计划落到日期上并启用；之前启用的计划会停用但保留
    @discardableResult
    static func activate(_ draft: PlanDraft, start: Date, weekdays: Set<Int>, autoPostpone: Bool, cycle: Int = 1, in context: ModelContext) -> Program {
        let byKey = context.exercisesByKey()
        let days = (1...max(1, draft.weeks)).flatMap { week in draft.days(week: week).map { (week: week, title: $0.title, items: $0.items.map { $0.resolvingRest(byKey) }) } }
        return insert(name: draft.name, summary: draft.summary, sourceKey: draft.sourceKey, weeks: draft.weeks, cycle: cycle,
                      days: days, start: start, weekdays: weekdays, autoPostpone: autoPostpone, in: context)
    }

    /// 用刚结束的内容开始下一周期，可整体加重
    @discardableResult
    static func startNextCycle(of program: Program, start: Date, weekdays: Set<Int>, increase: Double, unit: WeightUnit, in context: ModelContext) -> Program {
        let old = program.sortedDays
        let byKey = context.exercisesByKey(), history = WorkoutService.LastTime(in: context)
        let items = PlanLoad.nextCycle(old.map(\.items), increase: increase, unit: unit) { key in
            byKey[key].map(history.sets)?.map(\.weightKg).max() ?? 0
        } isAssisted: { byKey[$0]?.mode == .assisted }
        let days = zip(old, items).map { (week: $0.week, title: $0.title, items: $1) }
        return insert(name: program.name, summary: program.summary, sourceKey: program.sourceKey, weeks: program.weeks, cycle: program.cycle + 1,
                      days: days, start: start, weekdays: weekdays, autoPostpone: program.autoPostpone, in: context)
    }

    private static func insert(name: String, summary: String, sourceKey: String, weeks: Int, cycle: Int, days: [(week: Int, title: String, items: [PlannedExercise])],
                               start: Date, weekdays: Set<Int>, autoPostpone: Bool, in context: ModelContext) -> Program {
        deactivateAll(in: context)
        let program = Program(name: name, startDate: Calendar.training.startOfDay(for: start), weeks: weeks)
        program.summary = summary
        program.sourceKey = sourceKey
        program.cycle = cycle
        program.autoPostpone = autoPostpone
        context.insert(program)
        let dates = PlanSchedule.dates(from: start, weekdays: weekdays, count: days.count)
        for (i, (day, date)) in zip(days, dates).enumerated() {
            let new = ProgramDay(order: i, week: day.week, title: day.title, date: date, items: day.items)
            context.insert(new)
            new.program = program
        }
        commit(context)
        return program
    }

    static func deactivate(_ program: Program, in context: ModelContext) {
        program.isActive = false
        commit(context)
    }

    private static func deactivateAll(in context: ModelContext) {
        let running = (try? context.fetch(FetchDescriptor<Program>(predicate: #Predicate { $0.isActive }))) ?? []
        running.forEach { $0.isActive = false }
    }

    /// 重新启用以前的计划，没练完的从今天接着排
    static func resume(_ program: Program, in context: ModelContext) {
        deactivateAll(in: context)
        program.isActive = true
        postpone(program)
        commit(context)
    }

    /// 打开页面时调用：自动顺延，并把已完成日的日期对齐到实际训练那天
    static func sync(in context: ModelContext, today: Date = Date()) {
        guard let program = active(in: context) else { return }
        var changed = false
        if program.autoPostpone { changed = postpone(program, today: today, running: context.activeWorkout?.programDayID) }
        let done = program.sortedDays.filter { $0.status == .done && $0.workoutID != nil }
        if !done.isEmpty {
            let ids = done.compactMap(\.workoutID)
            let workouts = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
            let starts = Dictionary(workouts.map { ($0.id, Calendar.training.startOfDay(for: $0.startedAt)) }, uniquingKeysWith: { a, _ in a })
            for day in done {
                if let id = day.workoutID, let date = starts[id], date != day.date {
                    day.date = date
                    changed = true
                }
            }
        }
        if changed { commit(context) }
    }

    /// 把过期未练的日子整体移到今天及以后。running 是正在练的那天，不移动。
    @discardableResult
    static func postpone(_ program: Program, today: Date = Date(), running: UUID? = nil) -> Bool {
        let pending = program.sortedDays.filter { $0.status == .pending && $0.id != running }
        let dates = PlanSchedule.postponed(pending.map(\.date), today: today)
        guard dates != pending.map(\.date) else { return false }
        for (day, date) in zip(pending, dates) { day.date = date }
        return true
    }

    /// 没练的训练按新的星期几重新排
    static func reschedule(_ program: Program, from start: Date, weekdays: Set<Int>, in context: ModelContext) {
        let pending = program.sortedDays.filter { $0.status == .pending }
        for (day, date) in zip(pending, PlanSchedule.dates(from: start, weekdays: weekdays, count: pending.count)) { day.date = date }
        commit(context)
    }

    static func move(_ day: ProgramDay, to date: Date, withFollowing: Bool, in context: ModelContext) {
        let cal = Calendar.training
        let target = cal.startOfDay(for: date)
        let delta = cal.dateComponents([.day], from: cal.startOfDay(for: day.date), to: target).day ?? 0
        if withFollowing {
            for other in day.program?.sortedDays ?? [] where other.order > day.order && other.status == .pending {
                other.date = PlanSchedule.shift(other.date, days: delta)
            }
        }
        day.date = target
        commit(context)
    }

    static func setStatus(_ status: ProgramDay.Status, for day: ProgramDay, in context: ModelContext) {
        let today = Calendar.training.startOfDay(for: Date())
        day.status = status
        // 恢复成未练时至少排到今天，否则自动顺延会把后面全部推迟
        if status == .pending {
            day.workoutID = nil
            day.date = max(day.date, today)
        }
        // 手动标记完成算在今天，除非本来就是更早的日子
        if status == .done { day.date = min(day.date, today) }
        commit(context)
    }

    static func commit(_ context: ModelContext) {
        try? context.save()
        AppEvents.refresh(in: context)
    }
}

extension PersistentModel {
    /// 计划可能在别的标签页被删掉，还停在导航里的旧页面不能再读它
    var isAvailable: Bool { !isDeleted && modelContext != nil }
}

extension ProgramDay {
    var isOverdue: Bool { status == .pending && date < Calendar.training.startOfDay(for: Date()) }
}

extension Program {
    struct Progress {
        var done = 0, skipped = 0, pending = 0
        var total: Int { done + skipped + pending }
        var fraction: Double { total == 0 ? 0 : Double(done + skipped) / Double(total) }
        var isFinished: Bool { total > 0 && pending == 0 }
    }
    var progress: Progress {
        (days ?? []).reduce(into: Progress()) { p, day in
            switch day.status {
            case .done: p.done += 1
            case .skipped: p.skipped += 1
            case .pending: p.pending += 1
            }
        }
    }
    /// 按日期排在最前的一次未练训练
    var nextDay: ProgramDay? {
        (days ?? []).filter { $0.status == .pending }.min { ($0.date, $0.order) < ($1.date, $1.order) }
    }
    var currentWeek: Int { nextDay?.week ?? sortedDays.last?.week ?? 1 }
    /// 推测训练日：取最后一周的星期几，不完整时用默认值
    var weekdayGuess: Set<Int> {
        let last = sortedDays.last?.week
        let days = sortedDays.filter { $0.week == last }
        let set = Set(days.map { Calendar.training.component(.weekday, from: $0.date) })
        return set.count == days.count && !set.isEmpty ? set : PlanSchedule.defaultWeekdays(max(1, days.count))
    }
}
