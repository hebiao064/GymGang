import Foundation
import SwiftData

/// 重点动作的增删和排序
@MainActor
enum KeyLifts {
    static func all(in context: ModelContext) -> [Exercise] {
        let d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.isKeyLift && !$0.isArchived }, sortBy: [SortDescriptor(\.keyLiftOrder), SortDescriptor(\.name)])
        return (try? context.fetch(d)) ?? []
    }

    /// 已经在列表里的会跳过
    static func add(_ exercises: [Exercise], in context: ModelContext) {
        var order = (all(in: context).map(\.keyLiftOrder).max() ?? -1) + 1
        for e in exercises where !e.isKeyLift {
            e.isKeyLift = true
            e.keyLiftOrder = order
            order += 1
        }
        try? context.save()
    }

    static func addBigThree(in context: ModelContext) {
        let byKey = context.exercisesByKey()
        add(BigThree.allCases.compactMap { byKey[$0.defaultKey] }, in: context)
    }

    static func remove(_ exercise: Exercise, in context: ModelContext) {
        exercise.isKeyLift = false
        exercise.keyLiftOrder = 0
        try? context.save()
    }

    static func reorder(_ exercises: [Exercise], in context: ModelContext) {
        for (i, e) in exercises.enumerated() where e.keyLiftOrder != i { e.keyLiftOrder = i }
        try? context.save()
    }
}
