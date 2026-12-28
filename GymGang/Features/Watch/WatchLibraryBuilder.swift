import Foundation
import SwiftData

/// 汇总手表需要的资料。只读，可以在后台上下文里跑。
enum WatchLibraryBuilder {
    static func make(in context: ModelContext, now: Date = Date(), defaults: UserDefaults = .standard) -> WatchLibrary {
        let calendar = Calendar.training
        let today = calendar.startOfDay(for: now)
        let day = { (n: Int) in calendar.date(byAdding: .day, value: n, to: today) ?? today }

        var library = WatchLibrary()
        library.unit = defaults.string(forKey: Pref.unit) ?? WeightUnit.kg.rawValue
        library.autoRest = defaults.object(forKey: Pref.autoRest) as? Bool ?? true
        library.bodyWeightKg = context.latestBodyWeightKg()
        library.language = AppLanguage.current.rawValue

        let routines = (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))) ?? []
        library.routines = routines.map(plan).filter { !$0.items.isEmpty }

        var programs = FetchDescriptor<Program>(predicate: #Predicate { $0.isActive }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        programs.fetchLimit = 1
        if let program = (try? context.fetch(programs))?.first {
            library.autoPostpone = program.autoPostpone
            library.planDays = (program.days ?? [])
                .filter { $0.status == .pending && $0.date < day(7) }
                .sorted { ($0.date, $0.order) < ($1.date, $1.order) }
                .prefix(10)
                .map { plan($0, program: program) }
        }

        // 引用到的动作必须带上；动作库里隐藏、归档的不用再列出来
        let used = Set((library.routines + library.planDays).flatMap(\.items).map(\.key))
        let exercises = ((try? context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.name)]))) ?? [])
            .filter { used.contains($0.refKey) || (!$0.isHidden && !$0.isArchived) }
        let history = lastSets(in: context)
        let weightUnit = WeightUnit(rawValue: library.unit) ?? .kg
        library.missingPlates = defaults.string(forKey: PlateRack.key(isPounds: weightUnit == .lb))
        let bar = BarWeight.current(for: .barbell, unit: weightUnit)
        let standard = LoadStep.standard(isPounds: weightUnit == .lb, isJin: weightUnit == .jin)
        library.exercises = exercises.map { e in
            let key = e.refKey
            let defaultRest = e.effectiveRest(defaults)
            let last = history.sets[key] ?? (used.contains(key) ? values(e.finishedEntries.first) : [])
            let step = e.step(weightUnit, defaults)
            return WatchExercise(key: key, name: e.name, mode: e.modeRaw, muscle: e.muscle.title, rest: e.defaultRest > 0 ? e.defaultRest : defaultRest, note: e.note, last: last, bar: e.equipment == .barbell ? bar : nil, step: step == standard ? nil : step)
        }
        // 热身组没写重量时按正式重量推算；找不到的动作手机上也会跳过
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        let last = Dictionary(library.exercises.map { ($0.key, $0.last) }, uniquingKeysWith: { a, _ in a })
        let unit = WeightUnit(rawValue: library.unit) ?? .kg
        func prepared(_ plan: WatchPlan) -> WatchPlan {
            var plan = plan
            plan.items = plan.items.compactMap { item in
                guard let exercise = byKey[item.key] else { return nil }
                var item = item
                item.sets = withWarmupWeights(item.sets, for: exercise, last: last[item.key] ?? [], unit: unit)
                return item
            }
            return plan
        }
        library.routines = library.routines.map(prepared)
        library.planDays = library.planDays.map(prepared)

        let listed = Set(exercises.filter { !$0.isHidden && !$0.isArchived }.map(\.refKey))
        library.recentKeys = Array(history.recent.filter(listed.contains).prefix(20))

        library.trained = trainedDays(from: day(-14), calendar: calendar, in: context)
        var fasting = FetchDescriptor<FastingSession>(predicate: #Predicate { $0.endedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        fasting.fetchLimit = 1
        library.fasting = (try? context.fetch(fasting))?.first.map { WatchFasting(start: $0.startedAt, targetHours: $0.targetHours) }
        library.intervals = (IntervalPlan.builtIn + IntervalPlanStore(defaults: defaults).load()).map(WatchInterval.init)
        return library
    }

    /// 与 WorkoutService.start(routine:) 的展开方式一致
    private static func plan(_ routine: Routine) -> WatchPlan {
        let items = routine.sortedItems.compactMap { item -> WatchPlan.Item? in
            guard let exercise = item.exercise else { return nil }
            let warmup = WatchValues(kind: SetKind.warmup.rawValue, reps: item.reps)
            let work = WatchValues(weightKg: item.weightKg, reps: item.reps, seconds: item.durationSeconds, meters: item.distanceMeters)
            return WatchPlan.Item(key: exercise.refKey, sets: Array(repeating: warmup, count: max(0, item.warmupSets)) + Array(repeating: work, count: max(1, item.sets)),
                                  rest: item.restSeconds, note: item.note, superset: item.supersetID)
        }
        return WatchPlan(id: routine.id, name: routine.name, subtitle: trName(routine.folder), items: items)
    }

    /// 规则与 WorkoutService 开始训练时相同
    private static func withWarmupWeights(_ sets: [WatchValues], for exercise: Exercise, last: [WatchValues], unit: WeightUnit) -> [WatchValues] {
        let count = sets.filter(\.isWarmup).count
        guard count > 0, exercise.mode == .weightReps else { return sets }
        let planned = sets.first { !$0.isWarmup }?.weightKg ?? 0
        let work = planned > 0 ? planned : last.first?.weightKg ?? 0
        let bar = exercise.equipment == .barbell ? BarWeight.current(for: .barbell, unit: unit) : 0
        var result = sets, index = 0
        for i in result.indices where result[i].isWarmup {
            if result[i].weightKg <= 0 { result[i].weightKg = WarmupPlan.weight(workKg: work, index: index, count: count, stepKg: WarmupPlan.stepKg(unit), minKg: bar) }
            index += 1
        }
        return result
    }

    private static func plan(_ day: ProgramDay, program: Program) -> WatchPlan {
        let items = day.items.map { item in
            WatchPlan.Item(key: item.exerciseKey, sets: item.sets.map(WatchValues.init), rest: item.restSeconds, note: item.note, superset: item.supersetID)
        }
        return WatchPlan(id: day.id, name: day.title, subtitle: tr("\(program.displayName) · 第 \(day.week) 周"), date: day.date, items: items)
    }

    /// 最近 100 次训练里每个动作最后一次的正式组，以及动作从近到远的顺序
    private static func lastSets(in context: ModelContext) -> (sets: [String: [WatchValues]], recent: [String]) {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 100
        d.relationshipKeyPathsForPrefetching = [\.entries]
        var sets: [String: [WatchValues]] = [:], recent: [String] = []
        for workout in (try? context.fetch(d)) ?? [] {
            for entry in workout.sortedEntries {
                guard let key = entry.exercise?.refKey, sets[key] == nil else { continue }
                sets[key] = values(entry)
                recent.append(key)
            }
        }
        return (sets, recent)
    }

    private static func values(_ entry: WorkoutEntry?) -> [WatchValues] {
        (entry?.sortedSets ?? []).filter { $0.isCompleted && $0.kind != .warmup }.map(WatchValues.init)
    }

    private static func trainedDays(from start: Date, calendar: Calendar, in context: ModelContext) -> [WatchDay] {
        let d = FetchDescriptor<Workout>(predicate: #Predicate { $0.endedAt != nil && $0.startedAt >= start })
        return Dictionary(grouping: (try? context.fetch(d)) ?? []) { calendar.startOfDay(for: $0.startedAt) }
            .map { date, workouts in
                WatchDay(date: date, minutes: Int(workouts.reduce(0) { $0 + max(0, $1.duration) } / 60), volumeKg: workouts.reduce(0) { $0 + $1.volumeKg })
            }
            .sorted { $0.date < $1.date }
    }
}

// MARK: - 与 App 模型互转

extension WatchValues {
    init(_ set: SetEntry) {
        self.init(kind: set.kindRaw, weightKg: set.weightKg, reps: set.reps, seconds: set.durationSeconds, meters: set.distanceMeters, incline: set.incline, rpe: set.rpe)
    }
    init(_ planned: PlannedSet) {
        self.init(kind: planned.kind.rawValue, weightKg: planned.weightKg, reps: planned.reps, seconds: planned.durationSeconds, meters: planned.distanceMeters)
    }
    var setValues: SetValues {
        SetValues(weightKg: weightKg, reps: reps, durationSeconds: seconds, distanceMeters: meters, incline: incline, rpe: rpe, kind: SetKind(rawValue: kind) ?? .normal)
    }
}

extension WatchInterval {
    init(_ plan: IntervalPlan) {
        self.init(id: plan.id, name: plan.name, prepare: plan.prepare, work: plan.work, rest: plan.rest, rounds: plan.rounds, sets: plan.sets, setRest: plan.setRest)
    }
}
