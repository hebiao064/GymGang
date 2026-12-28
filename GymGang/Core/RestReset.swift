import Foundation
import SwiftData

/// 有了推荐休息之后，把以前设过的休息都换成推荐值。每份数据只换一次，之后用户自己设的照常优先。
///
/// 换：设置里的固定时长、单个动作设过的、所有模板、所有计划。
/// 不换：练过的和正在练的训练、超级组、循环训练、故意不休息的，以及没有推荐值的自建动作。
///
/// 登录后要先从账号拉取一次再换：别的设备可能已经换过，也免得把那边还没拉下来的改动盖掉。
@MainActor
enum RestReset {
    /// 换的时间。随账号同步，别的设备看到就不再换
    static let accountKey = "training.restResetAt"
    /// 没登录时换的时间，只管这台手机。以后登录的账号里可能还是旧值
    static let phoneKey = "restResetAt"

    /// 刚从账号拉取到的内容，和拉取前设置里的固定时长
    struct Received { var keys: Set<SyncKey>, uniformBefore: Int }

    private static var isRunning = false

    /// 换过了、正在训练或备份没存成都不做，后两种下次再试。返回这次做了没有
    @discardableResult
    static func run(after received: Received? = nil, in context: ModelContext, defaults: UserDefaults = .standard, now: Date = Date()) async -> Bool {
        let onPhone = defaults.object(forKey: phoneKey) as? Double
        guard !isRunning, defaults.object(forKey: accountKey) == nil, received != nil || onPhone == nil, context.activeWorkout == nil else { return false }
        isRunning = true
        defer { isRunning = false }
        // 登录前已经换过的，只换刚从账号拉下来的旧内容，不动用户之后自己设的
        let only = onPhone == nil ? nil : received?.keys
        let uniform = onPhone == nil ? 0 : received?.uniformBefore ?? 0
        func changes() -> [() -> Void] {
            var list = edits(in: context, only: only)
            if defaults.integer(forKey: Pref.defaultRest) != uniform { list.append { defaults.set(uniform, forKey: Pref.defaultRest) } }
            return list
        }
        do {
            let hasChanges = !changes().isEmpty
            if hasChanges {
                try await backUp(context, defaults)
                // 备份时用户可能开始训练了
                guard context.activeWorkout == nil else { return false }
                changes().forEach { $0() }
                do { try context.save() } catch {
                    context.rollback()
                    throw error
                }
            }
            defaults.set(onPhone ?? now.timeIntervalSince1970, forKey: received == nil ? phoneKey : accountKey)
            if hasChanges { AppEvents.refresh(in: context) }
            return true
        } catch {
            return false
        }
    }

    /// 旧值在「数据备份」页的自动备份里，选「替换」就能恢复。不含图片，替换时会保留现有的图片
    private static func backUp(_ context: ModelContext, _ defaults: UserDefaults) async throws {
        if context.hasChanges { try context.save() }
        let container = context.container, preferences = BackupPreferences.export(defaults)
        try await Task.detached(priority: .userInitiated) {
            let file = try Database.read(container) { try BackupService.makeFile(from: $0, includesImages: false, preferences: preferences) }
            _ = try BackupStore.save(file.encoded(), name: tr("改休息时长前的备份-\(BackupStore.stamp()).json"))
        }.value
    }

    // MARK: 换哪些

    private static func edits(in context: ModelContext, only: Set<SyncKey>?) -> [() -> Void] {
        func all<T: PersistentModel>(_ type: T.Type) -> [T] { (try? context.fetch(FetchDescriptor<T>())) ?? [] }
        func includes(_ kind: SyncKind, _ id: String) -> Bool { only?.contains(SyncKey(kind: kind, id: id)) ?? true }
        let exercises = all(Exercise.self)
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        var list: [() -> Void] = []

        for e in exercises where e.defaultRest > 0 && e.restAdvice != .unknown && includes(.exercise, e.refKey) { list.append { e.defaultRest = 0 } }
        for routine in all(Routine.self) where includes(.routine, routine.id.uuidString) {
            let items = routine.sortedItems
            for (item, rest) in zip(items, recommended(items.map { Slot($0.restSeconds, sets: $0.sets, supersetID: $0.supersetID, $0.exercise) })) where item.restSeconds != rest {
                list.append { item.restSeconds = rest }
            }
        }
        for program in all(Program.self) where includes(.program, program.id.uuidString) {
            // 力量周期的三大项按当天的强度休息 2–4 分钟，不按动作
            let byIntensity: Set<String> = program.sourceKey == StrengthCycle.key ? ["squat", "bench_press", "deadlift"] : []
            // 练完的日子也换：开始下一周期时会照抄
            for day in program.sortedDays {
                var items = day.items
                let rests = recommended(items.map { Slot($0.restSeconds, sets: $0.workSets, supersetID: $0.supersetID, byIntensity.contains($0.exerciseKey) ? nil : byKey[$0.exerciseKey]) })
                guard rests != items.map(\.restSeconds) else { continue }
                for i in items.indices { items[i].restSeconds = rests[i] }
                list.append { day.items = items }
            }
        }
        return list
    }

    /// 模板、计划或训练里的一个动作
    struct Slot {
        var rest: Int, supersetID: String
        /// 换成多久；nil 表示没有可换的
        var new: Int?
        /// respectsUser：用户给这个动作或在设置里设过时长就用它
        @MainActor init(_ rest: Int, sets: Int, supersetID: String, _ exercise: Exercise?, respectsUser: Bool = false) {
            (self.rest, self.supersetID) = (rest, supersetID)
            switch exercise?.restAdvice {
            case .recommended(let tier): new = respectsUser ? exercise?.effectiveRest() : tier.seconds
            // 有氧做好几组的是间歇，休息是自己排的
            case .notApplicable: new = sets > 1 ? nil : 0
            case .unknown, nil: break
            }
        }
    }

    /// 按顺序给出一份模板或一天计划里每个动作换成多久，不该换的照旧
    static func recommended(_ slots: [Slot]) -> [Int] {
        // 连着两个以上动作都只歇 30 秒以内是循环训练，后面那个是歇完一轮的
        let isShort = slots.map { $0.supersetID.isEmpty && 1...30 ~= $0.rest }
        func isCircuit(_ i: Int) -> Bool {
            let start = isShort[i] ? i : i - 1
            guard start >= 0, isShort[start] else { return false }
            return start > 0 && isShort[start - 1] || start + 1 < slots.count && isShort[start + 1]
        }
        return slots.enumerated().map { i, slot in
            slot.rest == 0 || !slot.supersetID.isEmpty || isCircuit(i) ? slot.rest : slot.new ?? slot.rest
        }
    }
}

extension Workout {
    /// 照这次再练或存成模板时，各个动作休息多久。换成推荐值以前练的不沿用旧时长；这次的记录本身不改
    @MainActor var restsForReuse: [Int] {
        let entries = sortedEntries, defaults = UserDefaults.standard
        guard let time = (defaults.object(forKey: RestReset.accountKey) ?? defaults.object(forKey: RestReset.phoneKey)) as? Double, startedAt.timeIntervalSince1970 < time else { return entries.map(\.restSeconds) }
        return RestReset.recommended(entries.map { .init($0.restSeconds, sets: $0.sortedSets.count, supersetID: $0.supersetID, $0.exercise, respectsUser: true) })
    }
}
