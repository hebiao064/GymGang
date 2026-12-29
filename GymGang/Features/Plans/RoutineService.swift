import Foundation
import SwiftData

/// 个人模板的数据操作
@MainActor
enum RoutineService {
    static func nextOrder(in context: ModelContext) -> Int {
        var d = FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order, order: .reverse)])
        d.fetchLimit = 1
        return ((try? context.fetch(d))?.first?.order ?? -1) + 1
    }

    @discardableResult
    static func create(name: String, items: [PlannedExercise] = [], in context: ModelContext) -> Routine {
        let routine = Routine(name: name)
        routine.order = nextOrder(in: context)
        context.insert(routine)
        let byKey = items.isEmpty ? [:] : context.exercisesByKey()
        for item in items { if let exercise = byKey[item.exerciseKey] { add(exercise, item, to: routine, in: context) } }
        try? context.save()
        AppEvents.refresh(in: context)
        return routine
    }

    @discardableResult
    static func add(_ exercise: Exercise, _ plan: PlannedExercise, to routine: Routine, in context: ModelContext) -> RoutineItem {
        let item = RoutineItem(order: (routine.sortedItems.last?.order ?? -1) + 1, exercise: exercise)
        item.take(plan)
        context.insert(item)
        item.routine = routine
        return item
    }

    static func duplicate(_ routine: Routine, in context: ModelContext) {
        let copy = Routine(name: routine.name + trKey(" 副本"))
        copy.note = routine.note
        context.insert(copy)
        for item in routine.sortedItems { if let exercise = item.exercise { add(exercise, item.planned, to: copy, in: context) } }
        // 放在原模板后面
        let all = ((try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.createdAt)]))) ?? []).filter { $0 !== copy }
        var order = 0
        for r in all {
            r.order = order
            order += 1
            if r === routine {
                copy.order = order
                order += 1
            }
        }
        try? context.save()
        AppEvents.refresh(in: context)
    }

    static func delete(_ routine: Routine, in context: ModelContext) {
        context.delete(routine)
        try? context.save()
        AppEvents.refresh(in: context)
    }

    /// 换成别的动作，组数和次数留着，重量清空
    static func replace(_ item: RoutineItem, with new: Exercise) {
        if let old = item.exercise { item.take(item.planned.replacing(old, with: new)) }
        item.exercise = new
    }

    /// 删除动作后整理超级组
    static func remove(_ item: RoutineItem, from routine: Routine, in context: ModelContext) {
        routine.items?.removeAll { $0 === item }
        context.delete(item)
        normalizeSupersets(routine)
        try? context.save()
    }

    /// 换顺序。超级组被拆开、只剩一个动作的，就不再算一组
    static func move(_ routine: Routine, from: IndexSet, to: Int) {
        var items = routine.sortedItems
        items.move(fromOffsets: from, toOffset: to)
        for (i, item) in items.enumerated() where item.order != i { item.order = i }
        normalizeSupersets(routine)
    }

    static func normalizeSupersets(_ routine: Routine) { apply(Supersets.normalized(routine.sortedItems.map(\.supersetID)), to: routine) }

    static func apply(_ ids: [String], to routine: Routine) {
        for (item, id) in zip(routine.sortedItems, ids) where item.supersetID != id { item.supersetID = id }
    }

    /// 最近用过的模板排前面，没用过的按原来的顺序
    nonisolated static func recent(_ names: [String], usedNames: [String]) -> [Int] {
        let rank = Dictionary(usedNames.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return names.indices.sorted { (rank[names[$0]] ?? .max, $0) < (rank[names[$1]] ?? .max, $1) }
    }
}

extension RoutineItem {
    /// 每一组各自的数，热身组在前。空的是旧模板，或者旧版 App 改过：每组都按 reps、weightKg 这几个数
    var each: [PlannedSet]? {
        get {
            guard !setsData.isEmpty, let list = try? JSONDecoder().decode([PlannedSet].self, from: setsData) else { return nil }
            let work = list.filter { $0.kind != .warmup }
            guard let first = work.first, work.count == sets, list.count - work.count == warmupSets else { return nil }
            return (first.reps, first.weightKg, first.durationSeconds, first.distanceMeters) == (reps, weightKg, durationSeconds, distanceMeters) ? list : nil
        }
        set { setsData = newValue.flatMap { try? JSONEncoder().encode($0) } ?? Data() }
    }

    /// 按计划里的写法改，动作不变。模板里只分热身组和正式组
    func take(_ plan: PlannedExercise) {
        var work = plan.sets.filter { $0.kind != .warmup }
        if work.isEmpty { work = [plan.sets.last ?? PlannedSet()] }
        for i in work.indices { work[i].kind = .normal }
        let warmups = plan.sets.filter { $0.kind == .warmup }
        (sets, warmupSets) = (work.count, warmups.count)
        (reps, weightKg, durationSeconds, distanceMeters) = (work[0].reps, work[0].weightKg, work[0].durationSeconds, work[0].distanceMeters)
        (restSeconds, note, supersetID) = (plan.restSeconds, plan.note, plan.supersetID)
        each = warmups + work
    }

    /// 转成计划里的写法，和计划共用文字、时长和肌群计算
    var planned: PlannedExercise {
        if let each { return PlannedExercise(exercise?.refKey ?? "", sets: each, rest: restSeconds, note: note, supersetID: supersetID) }
        let set = PlannedSet(reps: reps, weightKg: weightKg, durationSeconds: durationSeconds, distanceMeters: distanceMeters)
        var plan = PlannedExercise(exercise?.refKey ?? "", sets: Array(repeating: set, count: max(1, sets)), rest: restSeconds, note: note, supersetID: supersetID)
        plan.warmupSets = warmupSets
        return plan
    }
}

extension PlannedSet {
    /// 照着练过的一组再练：重量留 0，开始时沿用上次同一组的
    init(repeating set: SetEntry) {
        self.init(reps: set.reps, kind: set.kind, durationSeconds: set.durationSeconds, distanceMeters: set.distanceMeters)
    }
}

extension PlannedExercise {
    /// 往模板或计划日里新加动作时的默认安排。力量动作和自由训练一样
    @MainActor
    init(default exercise: Exercise) {
        let rest = exercise.effectiveRest()
        switch exercise.mode {
        case .cardio: self.init(exercise.refKey, sets: [PlannedSet(reps: 0, durationSeconds: 20 * 60)], rest: exercise.recommendedRest == nil ? 0 : rest)
        case .duration: self.init(exercise.refKey, sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3), rest: rest)
        default: self.init(exercise.refKey, sets: WorkoutService.setsLikeLast(exercise, count: WorkoutService.strengthSets), rest: rest)
        }
    }
}

extension Routine {
    var shares: [MuscleShare] {
        sortedItems.compactMap { item in item.exercise.map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: item.sets) } }
    }
}

extension [PlannedExercise] {
    func shares(_ byKey: [String: Exercise]) -> [MuscleShare] {
        compactMap { item in byKey[item.exerciseKey].map { MuscleShare(muscle: $0.muscle, secondary: $0.secondary, sets: item.workSets) } }
    }
}
