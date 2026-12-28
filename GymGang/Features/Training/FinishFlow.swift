import Foundation
import Observation
import SwiftData
import UserNotifications

/// 从点「结束」到真正保存、发出去之间的这段时间。
/// 这时还能接着练；离开 App 十分钟没回来，就按默认的样子自动结束并发出。
@MainActor @Observable
final class FinishFlow {
    static let shared = FinishFlow()

    struct Draft: Codable, Equatable {
        var workoutID: UUID
        var postID = UUID()
        var endedAt: Date
        var text = ""
        /// 空表示不发
        var scope: MomentScope?
        var photos: [MomentPhoto] = []
        var card: MomentCard?
        /// 离开 App 之后，到这个时间就自动完成
        var deadline: Date?
    }

    /// 离开多久算不回来了
    nonisolated static let grace: TimeInterval = 600
    /// 服务器最多替人留一小时
    nonisolated static let longestWait: TimeInterval = 3600
    private static let file = "finishing.json", notificationID = "moment-auto"

    var draft: Draft? { didSet { if draft != oldValue { save() } } }
    @ObservationIgnored private var outbox: MomentOutbox { MomentStore.shared.outbox }

    private init() { draft = AccountFiles.read(Draft.self, Self.file) }

    private func save() { if let draft { AccountFiles.write(draft, Self.file) } else { AccountFiles.delete(Self.file) } }

    func isFinishing(_ workout: Workout) -> Bool { draft?.workoutID == workout.id }

    static var defaultScope: MomentScope? { MomentStore.shared.isSignedIn && MomentPref.isAutoPosting ? MomentPref.scope : nil }

    /// 看过一次总结页、知道会发出去，才替人自动发
    private static var knowsSharing: Bool { UserDefaults.standard.bool(forKey: MomentPref.knowsSharing) }

    // MARK: 总结页

    func begin(_ workout: Workout, at date: Date) {
        guard !isFinishing(workout) else { return }
        try? workout.modelContext?.save()
        LiveActivityController.end()
        draft = Draft(workoutID: workout.id, endedAt: date, text: workout.note, scope: Self.defaultScope, card: MomentCard(workout, until: date))
    }

    /// 接着练：什么都没保存，也不会发
    func resume(_ workout: Workout) {
        guard let draft, isFinishing(workout) else { return }
        workout.note = draft.text
        clear()
        if draft.deadline != nil { outbox.remove(draft.postID) }
        LiveActivityController.start(workout)
    }

    /// 点了「完成」：结束训练，选了就发
    func complete(_ workout: Workout, in context: ModelContext) {
        guard let draft, isFinishing(workout) else { return }
        end(workout, draft, in: context)
        clear()
        if draft.scope != nil { outbox.add(item(draft)) } else if draft.deadline != nil { outbox.remove(draft.postID) }
    }

    private func end(_ workout: Workout, _ draft: Draft, in context: ModelContext) {
        workout.note = draft.text
        if workout.endedAt == nil { WorkoutService.finish(workout, in: context, at: draft.endedAt) } else { try? context.save() }
    }

    private func clear() {
        draft = nil
        removeNotification()
    }

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    private func item(_ draft: Draft, publishAt: Date? = nil) -> MomentOutbox.Item {
        .init(id: draft.postID, text: draft.text.trimmingCharacters(in: .whitespacesAndNewlines), card: draft.card, scope: draft.scope ?? .me, photos: draft.photos, at: min(draft.endedAt, Date()), publishAt: publishAt)
    }

    // MARK: 离开和回来

    /// 总结页开着就离开了 App。先传给服务器，由它到点公开，这样 App 不用再醒来。
    func suspend(now: Date = Date()) {
        guard var draft else { return }
        let wasScheduled = draft.deadline != nil
        draft.deadline = now.addingTimeInterval(Self.grace)
        self.draft = draft
        guard let scope = draft.scope, MomentStore.shared.isSignedIn, Self.knowsSharing else {
            // 上次离开时排好了，回来又改成不发
            if wasScheduled { outbox.remove(draft.postID) }
            return
        }
        outbox.add(item(draft, publishAt: draft.deadline))
        notify(draft, scope)
    }

    /// 手表、锁屏或语音直接结束的训练，没有人看总结页，也按默认的发
    func finishedElsewhere(_ workout: Workout) {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard Self.defaultScope != nil, Self.knowsSharing, !workout.completedSets.isEmpty, !isFinishing(workout) else { return }
        begin(workout, at: workout.endedAt ?? Date())
        suspend()
    }

    /// 回到 App：没过时间就接着看总结，过了就算完成。返回要打开的训练。
    func restore(in context: ModelContext, now: Date = Date()) -> Workout? {
        guard var draft else { return nil }
        let id = draft.workoutID
        guard let workout = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first else {
            clear()
            if draft.deadline != nil { outbox.remove(draft.postID) }
            return nil
        }
        guard let deadline = draft.deadline else { return workout }
        guard now >= deadline else {
            // 正看着总结时不能到点就发出去，让服务器再等等；又离开时会重新算十分钟
            draft.deadline = now.addingTimeInterval(Self.longestWait)
            self.draft = draft
            if draft.scope != nil { outbox.add(item(draft, publishAt: draft.deadline)) }
            removeNotification()
            return workout
        }
        end(workout, draft, in: context)
        clear()
        return nil
    }

    private func notify(_ draft: Draft, _ scope: MomentScope) {
        let content = UNMutableNotificationContent()
        content.title = tr("\(trName(draft.card?.name ?? ""))，练完了")
        content.body = tr("10 分钟后发到\(scope.title)。点开可以改，也可以不发。")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil))
    }
}

extension MomentCard {
    @MainActor
    init(_ workout: Workout, until end: Date) {
        self.init()
        name = workout.name
        sets = workout.completedSets.count
        seconds = Int((workout.endedAt ?? end).timeIntervalSince(workout.startedAt))
        volumeKg = workout.volumeKg
        isPounds = UserDefaults.standard.string(forKey: Pref.unit) == WeightUnit.lb.rawValue
        guard let entry = Self.mainEntry(workout), let best = Self.best(entry) else { return }
        lift = entry.exercise?.name ?? entry.exerciseName
        liftKey = entry.exercise?.seedKey ?? ""
        equipment = entry.exercise?.equipmentRaw ?? ""
        mode = entry.exercise?.modeRaw ?? ""
        (weightKg, reps) = (best.weightKg, best.reps)
    }

    /// 卡片和海报上画哪个动作：先挑杠铃动作，通常是当天的主项
    @MainActor static func mainEntry(_ workout: Workout) -> WorkoutEntry? {
        let done = workout.sortedEntries.filter { best($0) != nil }
        return done.first { $0.mode == .weightReps && $0.exercise?.equipment == .barbell } ?? done.first { $0.mode.usesReps } ?? done.first
    }
    @MainActor static func best(_ entry: WorkoutEntry) -> SetEntry? {
        entry.sortedSets.filter { $0.isCompleted && $0.kind != .warmup }.max {
            let sign: Double = entry.mode == .assisted ? -1 : 1
            return ($0.weightKg * sign, Double($0.reps)) < ($1.weightKg * sign, Double($1.reps))
        }
    }
}
