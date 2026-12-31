import CryptoKit
import Foundation
import SwiftData

/// 手机上进行中的训练 ↔ 手表看到的快照。
/// 组没有自己的 id，用数据库标识的摘要指代；手表加的组沿用手表给的 id。
@MainActor
final class LiveWorkoutMirror {
    /// 已处理的修改，避免重复送达时执行两遍
    private(set) var applied: [UUID]
    /// 手机侧标识 → 手表给的 id
    private var aliases: [String: String]
    /// 上一次快照里的组，用来发现哪些组刚在手机上改过
    private var seen: [String: WatchSet] = [:]
    private var digests: [PersistentIdentifier: String] = [:]
    /// 换动作时移走的没做的组 → 换成了哪个动作，按训练记。手表上可能已经打了勾、还没送到，晚到时补回原来的动作。
    /// 自己删掉的组不在里面
    private var swapped: [String: [String: String]]
    /// 刚换的，还没算好编号
    private var swaps: [(workout: String, sets: [PersistentIdentifier], place: PersistentIdentifier)] = []
    private let defaults: UserDefaults
    private static let appliedKey = "watch.appliedEdits", aliasKey = "watch.setAliases", swappedKey = "watch.swappedSets"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        applied = (defaults.stringArray(forKey: Self.appliedKey) ?? []).compactMap(UUID.init(uuidString:))
        aliases = defaults.dictionary(forKey: Self.aliasKey) as? [String: String] ?? [:]
        swapped = defaults.dictionary(forKey: Self.swappedKey) as? [String: [String: String]] ?? [:]
    }

    /// 换动作时，在删掉这些组之前调用。算编号要一点时间，放在后台，不耽误换动作
    func replaced(_ sets: [SetEntry], by new: WorkoutEntry, in workout: Workout) {
        guard !sets.isEmpty else { return }
        let ids = sets.map(\.persistentModelID), place = new.persistentModelID
        swaps.append((workout.id.uuidString, ids, place))
        Task {
            let found = await Task.detached { (ids + [place]).map { ($0, Self.digest(of: $0)) } }.value
            digests.merge(found) { old, _ in old }
            keepSwaps()
        }
    }
    /// 只记最近一场训练的
    private func keepSwaps() {
        guard !swaps.isEmpty else { return }
        for swap in swaps {
            let place = ref(swap.place)
            swapped = [swap.workout: (swapped[swap.workout] ?? [:]).merging(swap.sets.map { (ref($0), place) }) { $1 }]
        }
        swaps = []
        defaults.set(swapped, forKey: Self.swappedKey)
    }

    func snapshot(of workout: Workout, now: Date = Date()) -> WatchWorkout {
        var result = WatchWorkout(id: workout.id, name: workout.name, startedAt: workout.startedAt, endedAt: workout.endedAt)
        result.isFromPhone = true
        result.bodyWeightKg = workout.bodyWeightKg
        result.dayID = workout.programDayID
        result.entries = workout.sortedEntries.map { entry in
            WatchEntry(id: ref(entry), key: entry.exercise?.refKey ?? "", name: entry.exercise?.name ?? entry.exerciseName, mode: entry.mode.rawValue, rest: entry.restSeconds,
                       note: PlanNote.official(entry.note), superset: entry.supersetID, ownRest: WorkoutService.ownRest(entry, in: workout), sets: entry.sortedSets.map { snapshot(of: $0, now: now) })
        }
        return result
    }

    private func snapshot(of set: SetEntry, now: Date) -> WatchSet {
        var new = WatchSet(id: ref(set), values: WatchValues(set), isDone: set.isCompleted, doneAt: set.completedAt)
        if let old = seen[new.id] {
            new.changedAt = old.values == new.values && old.isDone == new.isDone ? old.changedAt : now
        }
        seen[new.id] = new
        return new
    }

    /// 第一次见到返回 true
    func markApplied(_ id: UUID) -> Bool {
        guard !applied.contains(id) else { return false }
        // 要装得下离线练完整场的修改，否则手表等不到确认
        applied = (applied + [id]).suffix(200)
        defaults.set(applied.map(\.uuidString), forKey: Self.appliedKey)
        return true
    }

    /// 把手表的一次修改写进训练。timer 不为空时，打勾会同时在手机上开始休息。
    func apply(_ edit: WatchEdit, to workout: Workout, in context: ModelContext, timer: RestTimer? = nil) {
        // 先记下手机上刚发生的改动，才能比出谁新
        _ = snapshot(of: workout)
        let entries = workout.sortedEntries
        let find = { (id: String) in entries.lazy.flatMap(\.sortedSets).first { self.ref($0) == id } }
        switch edit.action {
        case .update(let new, let key):
            // 训练已在手机上结束：只收打了勾的组，不把已有的成绩改回未完成
            guard workout.endedAt == nil || new.isDone else { return }
            keepSwaps()
            let place = swapped[workout.id.uuidString]?[new.id]
            guard let set = find(new.id) else {
                // 离线时打的勾晚到，这一组已在结束时清掉，或者换动作时移走了：补回去
                if new.isDone, workout.endedAt != nil || place != nil { restore(new, exerciseKey: key, before: place, to: workout, in: context) }
                return
            }
            guard new.stamp >= seen[new.id]?.stamp ?? .distantPast else { return }
            // 换动作后补回来的，又取消了打勾：和没打过勾的一样，不留
            if place != nil, set.isCompleted, !new.isDone, let entry = set.entry {
                if entry.sortedSets.count > 1 { WorkoutService.remove(set, from: entry, in: context) } else { WorkoutService.remove(entry, from: workout, in: context) }
                break
            }
            set.values = new.values.setValues
            let date = new.doneAt ?? edit.at
            if new.isDone, SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
            // 晚到的打勾只写数据，不打断手机上正在走的休息
            if set.isCompleted != new.isDone, !new.isDone || Date().timeIntervalSince(date) < 5, let timer, workout.endedAt == nil {
                WorkoutService.setCompleted(set, new.isDone, at: date, timer: timer, onWatch: true)
            } else {
                set.isCompleted = new.isDone
                set.completedAt = new.doneAt
            }
            seen[new.id] = new
        case .add(let new, let entryID):
            guard workout.endedAt == nil, find(new.id) == nil, let entry = entries.first(where: { ref($0) == entryID }) else { return }
            append(new, to: entry, in: context)
        case .remove(let id):
            guard workout.endedAt == nil, let set = find(id), let entry = set.entry, entry.sortedSets.count > 1 else { return }
            if SetStopwatch.shared.set === set { SetStopwatch.shared.cancel() }
            WorkoutService.remove(set, from: entry, in: context)
        case .finish:
            break
        case .group(let new):
            let found = new.members.compactMap { member in
                entries.first { ref($0) == member.entry } ?? (workout.endedAt == nil ? nil : entries.last { $0.exercise?.refKey == member.exercise })
            }
            let members = entries.filter { entry in found.contains { $0 === entry } }
            // 动作已经在手机上删掉了，剩下的不动
            guard members.count > 1 else { return }
            WorkoutService.group(members, in: workout, as: new.id)
            moveOn(to: new.next, at: edit.at, in: workout, timer)
        case .leave(let old):
            guard let entry = entries.first(where: { ref($0) == old.entry }), entry.supersetID == old.id else { return }
            WorkoutService.leaveSuperset(entry, in: workout)
            if workout.endedAt == nil { VoiceLogger.shared.unpairedAt = max(VoiceLogger.shared.unpairedAt, edit.at) }
            moveOn(to: old.next, at: edit.at, in: workout, timer)
        case .addEntry(let new):
            guard workout.endedAt == nil, !entries.contains(where: { ref($0) == new.id }) else { return }
            append([new], to: workout, in: context)
        case .choose(let id):
            choose(id, at: edit.at, in: workout, timer)
        case .rest(let rest):
            guard workout.endedAt == nil, let timer else { return }
            follow(rest, at: edit.at, in: workout, timer)
        case .discard:
            break // 由 WatchBridge 处理
        }
        try? context.save()
    }

    // MARK: - 在手表上开始的训练

    /// 手机上也建一场，编号和手表上的一样，之后的修改才对得上
    func start(_ start: WatchStart, in context: ModelContext, timer: RestTimer?) throws -> Workout {
        let record = start.workout, workout = try WatchImport.start(record, in: context)
        for (entry, item) in zip(workout.sortedEntries, record.entries) { remember(entry, as: item) }
        defaults.set(aliases, forKey: Self.aliasKey)
        matchSupersets(record, in: workout)
        try? context.save()
        follow(start, in: workout, timer)
        return workout
    }

    /// 手表还没收到回话，又发来新的样子：补上没有的，同一组以新的为准。手机上自己加的、改得更晚的都留着
    func catchUp(_ start: WatchStart, to workout: Workout, in context: ModelContext, timer: RestTimer?) {
        merge(start.workout, removed: start.removed, into: workout, in: context)
        if workout.endedAt == nil { follow(start, in: workout, timer) }
    }

    /// 训练已经在手机上结束的，只补做完的组
    func merge(_ record: WatchWorkout, removed: [String] = [], into workout: Workout, in context: ModelContext) {
        _ = snapshot(of: workout)
        guard workout.endedAt == nil else {
            for item in record.entries { for set in item.sets where set.isDone { apply(WatchEdit(workoutID: workout.id, at: Date(), action: .update(set, exercise: item.key)), to: workout, in: context) } }
            return
        }
        for id in removed { apply(WatchEdit(workoutID: workout.id, at: Date(), action: .remove(set: id)), to: workout, in: context) }
        let known = Set(workout.sortedEntries.map { ref($0) })
        append(record.entries.filter { !known.contains($0.id) }, to: workout, in: context)
        for entry in workout.sortedEntries {
            guard let item = record.entry(ref(entry)), known.contains(item.id) else { continue }
            for new in item.sets {
                if let set = entry.sortedSets.first(where: { ref($0) == new.id }) {
                    guard new.stamp >= seen[new.id]?.stamp ?? .distantPast else { continue }
                    set.values = new.values.setValues
                    (set.isCompleted, set.completedAt) = (new.isDone, new.doneAt)
                    seen[new.id] = new
                } else { append(new, to: entry, in: context) }
            }
        }
        matchSupersets(record, in: workout)
        try? context.save()
    }

    /// 休息和接下来做什么也照手表的
    private func follow(_ start: WatchStart, in workout: Workout, _ timer: RestTimer?) {
        if let next = start.next { choose(next, at: Date(), in: workout, nil) }
        guard let timer else { return }
        if let rest = start.rest, rest.end > Date() { follow(rest, at: Date(), in: workout, timer) } else { TrainingFlow.retitle(timer, in: workout) }
    }

    private func follow(_ rest: WatchRest?, at date: Date, in workout: Workout, _ timer: RestTimer) {
        guard let rest else {
            // 说这句话以后手机上才开始的休息不动
            if let started = timer.startDate, started <= date { timer.stop() }
            return
        }
        guard rest.end > Date() else { return }
        let next = TrainingFlow.next(in: workout)
        timer.follow(rest, title: next?.entry.title ?? "", next: next.map(TrainingFlow.position))
    }

    private func choose(_ id: String, at date: Date, in workout: Workout, _ timer: RestTimer?) {
        guard workout.endedAt == nil, let entry = workout.sortedEntries.first(where: { ref($0) == id }) else { return }
        VoiceLogger.shared.choose(entry, at: date)
        if let timer { TrainingFlow.retitle(timer, in: workout) }
    }

    private func matchSupersets(_ record: WatchWorkout, in workout: Workout) {
        func pairs() -> [(entry: WorkoutEntry, item: WatchEntry)] { workout.sortedEntries.compactMap { entry in record.entry(ref(entry)).map { (entry, $0) } } }
        let supersets = record.supersets
        for (entry, item) in pairs() where !entry.supersetID.isEmpty && !supersets.contains(item.superset) { WorkoutService.leaveSuperset(entry, in: workout) }
        for id in supersets {
            let members = pairs().filter { $0.item.superset == id }.map(\.entry)
            if members.count > 1, members.contains(where: { $0.supersetID != id }) { WorkoutService.group(members, in: workout, as: id) }
        }
    }

    private func append(_ items: [WatchEntry], to workout: Workout, in context: ModelContext) {
        guard !items.isEmpty else { return }
        let byKey = context.exercisesByKey(), new = items.map { WatchImport.append($0, rest: $0.ownRest ?? $0.rest, byKey, to: workout, in: context) }
        // 保存后数据库标识才固定
        try? context.save()
        for (entry, item) in zip(new, items) { remember(entry, as: item) }
        defaults.set(aliases, forKey: Self.aliasKey)
    }

    private func remember(_ entry: WorkoutEntry, as item: WatchEntry) {
        aliases[digest(entry.persistentModelID)] = item.id
        for (set, new) in zip(entry.sortedSets, item.sets) {
            aliases[digest(set.persistentModelID)] = new.id
            seen[new.id] = new
        }
    }

    /// 手表上组成或拆开以后，手机上接下来也做同一个动作。晚到的不改
    private func moveOn(to next: String?, at date: Date, in workout: Workout, _ timer: RestTimer?) {
        guard workout.endedAt == nil else { return }
        if Date().timeIntervalSince(date) < 5, let entry = workout.sortedEntries.first(where: { ref($0) == next }) { VoiceLogger.shared.choose(entry) }
        if let timer { TrainingFlow.retitle(timer, in: workout) }
    }

    /// 手机上接下来做哪个动作
    func next(in workout: Workout) -> String? { VoiceLogger.shared.current(in: workout).map { ref($0) } }

    /// 没有进行中的训练时释放缓存。对照表留着，手表晚到的修改还要用它找到对应的组。
    func reset() {
        seen = [:]
        digests = [:]
        if aliases.count > 400 {
            aliases = [:]
            defaults.removeObject(forKey: Self.aliasKey)
        }
    }

    /// 写入手表的一组，并记住它在手表上的 id，之后的修改才能找到它
    private func append(_ new: WatchSet, to entry: WorkoutEntry, in context: ModelContext) {
        let set = WatchImport.append(new, order: (entry.sortedSets.last?.order ?? -1) + 1, to: entry, in: context)
        // 保存后数据库标识才固定
        try? context.save()
        aliases[digest(set.persistentModelID)] = new.id
        defaults.set(aliases, forKey: Self.aliasKey)
        seen[new.id] = new
    }

    /// before 是换成的那个动作，补回来的排在它前面
    private func restore(_ set: WatchSet, exerciseKey: String, before place: String?, to workout: Workout, in context: ModelContext) {
        let entry: WorkoutEntry
        if let old = workout.sortedEntries.last(where: { $0.exercise?.refKey == exerciseKey }) {
            entry = old
        } else if let exercise = context.exercisesByKey()[exerciseKey] {
            var order = workout.sortedEntries
            entry = WorkoutEntry(order: (order.last?.order ?? -1) + 1, exercise: exercise, restSeconds: exercise.effectiveRest())
            context.insert(entry)
            entry.workout = workout
            if let place, let new = order.first(where: { ref($0) == place }) {
                // 不插在超级组中间
                order.insert(entry, at: order.firstIndex { $0 === new || !new.supersetID.isEmpty && $0.supersetID == new.supersetID } ?? order.count)
                WorkoutService.reorder(order)
            }
        } else { return }
        append(set, to: entry, in: context)
    }

    private func ref(_ model: any PersistentModel) -> String { ref(model.persistentModelID) }
    private func ref(_ id: PersistentIdentifier) -> String {
        let digest = digest(id)
        return aliases[digest] ?? digest
    }

    private func digest(_ id: PersistentIdentifier) -> String {
        if let hit = digests[id] { return hit }
        let text = Self.digest(of: id)
        digests[id] = text
        return text
    }
    private nonisolated static func digest(of id: PersistentIdentifier) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(id)) ?? Data("\(id)".utf8)
        return SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
