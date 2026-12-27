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
    static func create(name: String, folder: String = "", items: [PlannedExercise] = [], in context: ModelContext) -> Routine {
        let routine = Routine(name: name)
        routine.folder = folder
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
        let item = RoutineItem(order: (routine.sortedItems.last?.order ?? -1) + 1, exercise: exercise, sets: plan.workSets, reps: plan.reps, restSeconds: plan.restSeconds)
        item.warmupSets = plan.warmupSets
        item.weightKg = plan.weightKg
        item.durationSeconds = plan.durationSeconds
        item.distanceMeters = plan.distanceMeters
        item.note = plan.note
        item.supersetID = plan.supersetID
        context.insert(item)
        item.routine = routine
        return item
    }

    static func duplicate(_ routine: Routine, in context: ModelContext) {
        let copy = Routine(name: routine.name + trKey(" 副本"))
        copy.folder = routine.folder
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

    /// 删除动作后整理超级组
    static func remove(_ item: RoutineItem, from routine: Routine, in context: ModelContext) {
        routine.items?.removeAll { $0 === item }
        context.delete(item)
        normalizeSupersets(routine)
        try? context.save()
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
    /// 转成计划里的写法，和计划共用文字、时长和肌群计算
    var planned: PlannedExercise {
        let set = PlannedSet(reps: reps, weightKg: weightKg, durationSeconds: durationSeconds, distanceMeters: distanceMeters)
        var plan = PlannedExercise(exercise?.refKey ?? "", sets: Array(repeating: set, count: max(1, sets)), rest: restSeconds, note: note, supersetID: supersetID)
        plan.warmupSets = warmupSets
        return plan
    }
}

extension PlannedExercise {
    /// 新加动作时的默认安排
    @MainActor
    init(default exercise: Exercise) {
        let rest = exercise.defaultRest > 0 ? exercise.defaultRest : UserDefaults.standard.object(forKey: Pref.defaultRest) as? Int ?? 90
        switch exercise.mode {
        case .cardio: self.init(exercise.refKey, sets: [PlannedSet(reps: 0, durationSeconds: 20 * 60)], rest: 0)
        case .duration: self.init(exercise.refKey, sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 45), count: 3), rest: rest)
        default: self.init(exercise.refKey, 3, 10, rest: rest)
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
