import Foundation
import SwiftData

/// 放弃掉的训练在这台手机上留 7 天，点错了能在「记录」里找回来。只存在本机，不上传，也不进备份
@MainActor @Observable
final class DiscardedWorkouts {
    static let shared = DiscardedWorkouts(file: "discarded-workouts.json")
    static let days = 7

    struct Item: Codable, Identifiable, Equatable {
        var at: Date
        var workout: WatchWorkout
        var feeling = 0
        var id: UUID { workout.id }
    }
    private var all: [Item]
    @ObservationIgnored private let file: String
    /// 演示数据只在内存里
    @ObservationIgnored private let isSaved: Bool

    init(file: String) {
        self.file = file
        #if DEBUG
        isSaved = !DemoData.isEnabled
        #else
        isSaved = true
        #endif
        all = isSaved ? AccountFiles.read([Item].self, file) ?? [] : []
        // 过期的从文件里也删掉
        if all.contains(where: { !Self.isFresh($0, at: Date()) }) { change { _ in } }
    }

    /// 还能找回来的，新的在前
    func items(at now: Date = Date()) -> [Item] { all.filter { Self.isFresh($0, at: now) }.sorted { $0.at > $1.at } }
    private static func isFresh(_ item: Item, at now: Date) -> Bool { now.timeIntervalSince(item.at) < Double(days) * 86400 }

    /// 一组都没做完的不留
    func keep(_ workout: Workout, at now: Date = Date()) {
        guard !workout.completedSets.isEmpty else { return }
        var copy = LiveWorkoutMirror().snapshot(of: workout)
        for (i, entry) in workout.sortedEntries.enumerated() { copy.entries[i].note = entry.note }
        (copy.isFromPhone, copy.note, copy.endedAt) = (false, workout.note, copy.lastDoneAt ?? now)
        let item = Item(at: now, workout: copy.pruned, feeling: workout.feeling)
        change { $0 = $0.filter { $0.id != item.id } + [item] }
    }

    func remove(_ id: UUID) { if all.contains(where: { $0.id == id }) { change { $0.removeAll { $0.id == id } } } }

    /// 当成练完的存回记录，时间和每一组都和当时一样。没存成就还留着，返回 false
    @discardableResult
    func restore(_ item: Item, in context: ModelContext) -> Bool {
        do {
            // 手表上已经找回来过的，不再多存一场
            if let workout = try WatchImport.save(item.workout, in: context) {
                (workout.source, workout.feeling) = ("app", item.feeling)
                try? context.save()
                AppEvents.workoutFinished(workout, in: context)
            }
        } catch { return false }
        remove(item.id)
        return true
    }

    private func change(_ edit: (inout [Item]) -> Void) {
        edit(&all)
        all.removeAll { !Self.isFresh($0, at: Date()) }
        guard isSaved else { return }
        if all.isEmpty { AccountFiles.delete(file) } else { AccountFiles.write(all, file) }
    }
}
