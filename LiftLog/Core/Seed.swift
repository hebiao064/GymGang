import Foundation
import SwiftData

@MainActor
enum Seed {
    /// 补齐内置动作并更新分类信息；不动用户改过的备注、收藏等。可重复执行。
    static func run(_ context: ModelContext) throws {
        let existing = Dictionary(try context.fetch(FetchDescriptor<Exercise>()).filter { !$0.isCustom }.map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        for item in ExerciseCatalog.items {
            let e: Exercise
            if let old = existing[item.key] { e = old } else {
                e = Exercise(name: item.name, muscle: item.muscle, equipment: item.equipment, seedKey: item.key)
                context.insert(e)
            }
            if e.name != item.name { e.name = item.name }
            if e.muscle != item.muscle { e.muscle = item.muscle }
            if e.subMuscle != item.sub { e.subMuscle = item.sub }
            if e.equipment != item.equipment { e.equipment = item.equipment }
            if e.mode != item.mode { e.mode = item.mode }
            if e.secondary != item.secondary { e.secondary = item.secondary }
        }
        try FoodCatalog.seed(context)
        try context.save()
    }
}
