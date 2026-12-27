import Foundation
import SwiftData

/// 其他设备上没练完的训练，多半是手机丢了、坏了或重装了 App
struct LostWorkout: Equatable, Identifiable {
    /// 云端草稿的编号
    var id: String
    var row: BackupFile.WorkoutRow
    var sets: Int

    /// 这么久没有新动静才提示，免得那边其实还在练
    static let quiet: TimeInterval = 15 * 60

    static func find(in state: SyncState, context: ModelContext, now: Date = Date()) -> LostWorkout? {
        let limit = Int64((now.timeIntervalSince1970 - quiet) * 1000)
        for (id, draft) in state.drafts.sorted(by: { ($0.value.at, $0.key) > ($1.value.at, $1.key) }) where draft.at <= limit {
            guard let row = SyncCoding.decode(SyncBody<BackupFile.WorkoutRow>.self, draft.body)?.row else { continue }
            let original = row.id
            // 这台手机上已经有这场训练了
            guard (try? context.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == original }))) == 0 else { continue }
            return LostWorkout(id: id, row: row, sets: row.entries.flatMap(\.sets).count(where: \.isCompleted))
        }
        return nil
    }

    /// 用新的编号存一场。原来那台手机要是找回来了，两边各算一场，不会互相覆盖
    @MainActor
    func restore(in context: ModelContext) throws -> Workout? {
        var row = row
        row.id = UUID()
        let new = row.id, record = SyncCoding.record(.workout, new.uuidString, row)
        let writer = SyncWriter(context, keys: [record.key], photoHashes: [:])
        guard writer.apply(record.key, body: record.body, images: [:], keepsLocal: false) != nil,
              let workout = try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == new })).first else { return nil }
        workout.endedAt = nil
        context.setBodyWeight(of: workout)
        try context.save()
        return workout
    }
}
