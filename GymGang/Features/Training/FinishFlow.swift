import Foundation
import Observation
import SwiftData
import UIKit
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
        /// 要跟着动态发出去的文字。训练里的心得只给自己看，不会自动带过来
        var text = ""
        /// 「结束并分享」发到哪里。旧版存下的可能是空的，那时表示不发
        var scope: MomentScope?
        /// 什么按钮都没点就离开，到点要不要替人发
        var postsOnLeaving: Bool?
        var photos: [MomentPhoto] = []
        var card: MomentCard?
        /// 离开 App 之后，到这个时间就自动完成
        var deadline: Date?
        /// 已经排队或传给服务器了，不发的话要去删掉
        var isScheduled = false
        /// 在朋友圈里改过，以那边改的为准，这里不再动它
        var isSettled = false
        var isAutomatic: Bool { scope != nil && postsOnLeaving != false }
    }

    /// 怎么离开总结页的
    enum Ending {
        /// 点了「结束」：只保存，绝不发
        case save
        /// 点了「结束并分享」：保存，照选的范围发出去
        case share
        /// 没点按钮就开始了下一次训练：和离开 App 一样，只发训练卡片
        case next
    }

    /// 离开多久算不回来了
    nonisolated static let grace: TimeInterval = 600
    /// 服务器最多替人留一小时
    nonisolated static let longestWait: TimeInterval = 3600
    private static let file = "finishing.json", notificationID = "moment-auto"

    var draft: Draft? { didSet { if draft != oldValue { save() } } }
    /// 打开总结页，由界面设置；打不开时返回 false
    @ObservationIgnored var show: ((Workout) -> Bool)?
    // 测试时可以换掉
    @ObservationIgnored lazy var outbox = MomentStore.shared.outbox
    @ObservationIgnored var isSignedIn = { MomentStore.shared.isSignedIn }
    @ObservationIgnored var hasName = { MomentStore.shared.hasName }
    @ObservationIgnored var isInFront = { UIApplication.shared.applicationState == .active }

    private init() { draft = AccountFiles.read(Draft.self, Self.file) }

    private func save() { if let draft { AccountFiles.write(draft, Self.file) } else { AccountFiles.delete(Self.file) } }

    func isFinishing(_ workout: Workout) -> Bool { draft?.workoutID == workout.id }

    private var isAutomatic: Bool { isSignedIn() && MomentPref.isAutoPosting }

    /// 看过一次总结页、知道会发出去，也确认过别人看到的名字，才替人自动发
    var postsAlone: Bool { isSignedIn() && hasName() && UserDefaults.standard.bool(forKey: MomentPref.knowsSharing) }

    // MARK: 总结页

    func begin(_ workout: Workout, at date: Date) {
        guard !isFinishing(workout) else { return }
        try? workout.modelContext?.save()
        LiveActivityController.end()
        draft = Draft(workoutID: workout.id, endedAt: date, scope: MomentPref.scope, postsOnLeaving: isAutomatic, card: MomentCard(workout, until: date))
    }

    /// 在总结页里登录好了：没点按钮就离开时，按设置里的来
    func signedIn() { if isSignedIn() { draft?.postsOnLeaving = isAutomatic } }

    /// 接着练：什么都没保存，也不会发
    func resume(_ workout: Workout) {
        guard let draft, isFinishing(workout) else { return }
        keepText(draft, in: workout)
        close(draft)
        withdraw(draft)
        LiveActivityController.start(workout)
    }

    /// 结束训练。连点时第二下已经没有 draft，不会再存或再发一次
    func complete(_ workout: Workout, in context: ModelContext, _ ending: Ending) {
        guard let draft, isFinishing(workout) else { return }
        end(workout, draft, in: context)
        let posts = switch ending {
        case .save: false
        case .share: isSignedIn() && !draft.isSettled
        case .next: draft.isAutomatic && !draft.isSettled && postsAlone
        }
        close(draft, keepsPhotos: posts && ending == .share)
        if posts { outbox.add(Self.item(draft, isConfirmed: ending == .share)) } else { withdraw(draft) }
    }

    private func end(_ workout: Workout, _ draft: Draft, in context: ModelContext) {
        keepText(draft, in: workout)
        if workout.endedAt == nil { WorkoutService.finish(workout, in: context, at: draft.endedAt) } else { try? context.save() }
    }

    /// 在总结页写的话也留在训练记录里。只往心得里加，不会删掉或盖掉原来的
    private func keepText(_ draft: Draft, in workout: Workout) {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines), note = workout.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !note.contains(text) else { return }
        workout.note = note.isEmpty || text.contains(note) ? text : note + "\n" + text
    }

    private func close(_ draft: Draft, keepsPhotos: Bool = false) {
        self.draft = nil
        removeNotification()
        if !keepsPhotos { outbox.dropFiles(draft.photos) }
    }

    private func withdraw(_ draft: Draft) { if draft.isScheduled, !draft.isSettled { outbox.remove(draft.postID) } }

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
    }

    /// 点了「结束并分享」才带文字和照片；没点就离开的，到点只发训练卡片
    private static func item(_ draft: Draft, isConfirmed: Bool, publishAt: Date? = nil) -> MomentOutbox.Item {
        .init(id: draft.postID, text: isConfirmed ? draft.text.trimmingCharacters(in: .whitespacesAndNewlines) : "", card: draft.card, scope: draft.scope ?? MomentPref.scope, photos: isConfirmed ? draft.photos : [], at: min(draft.endedAt, Date()), publishAt: publishAt)
    }

    // MARK: 在朋友圈里动了这一条

    /// 删掉了：离开时也不再自动发。还想发的话点「结束并分享」，算新的一条
    func postDeleted(_ id: UUID) {
        guard var draft, draft.postID == id else { return }
        (draft.postsOnLeaving, draft.postID, draft.isScheduled, draft.isSettled) = (false, UUID(), false, false)
        self.draft = draft
        removeNotification()
    }
    func postEdited(_ id: UUID) {
        guard draft?.postID == id else { return }
        draft?.isSettled = true
        removeNotification()
    }

    // MARK: 离开和回来

    /// 总结页开着就离开了 App。先传给服务器，由它到点公开，这样 App 不用再醒来。
    func suspend(now: Date = Date()) {
        guard draft != nil else { return }
        draft?.deadline = now.addingTimeInterval(Self.grace)
        if schedule(), let draft, let scope = draft.scope { notify(draft, scope) }
    }

    /// 到 deadline 自动发。上次离开时排好了、回来又改成不发的，去删掉
    @discardableResult
    private func schedule() -> Bool {
        guard var draft, !draft.isSettled else { return false }
        guard draft.isAutomatic, postsAlone else {
            withdraw(draft)
            // 删掉的编号服务器不会再收
            if draft.isScheduled { (draft.postID, draft.isScheduled) = (UUID(), false) }
            self.draft = draft
            return false
        }
        draft.isScheduled = true
        self.draft = draft
        outbox.add(Self.item(draft, isConfirmed: false, publishAt: draft.deadline))
        return true
    }

    /// 手表、锁屏或语音直接结束的训练。手机正开着就让人自己选，否则没有人看总结页，按默认的发
    func finishedElsewhere(_ workout: Workout) {
        guard !workout.completedSets.isEmpty, !isFinishing(workout) else { return }
        if isInFront(), show?(workout) == true { return begin(workout, at: workout.endedAt ?? Date()) }
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard isAutomatic, postsAlone else { return }
        begin(workout, at: workout.endedAt ?? Date())
        suspend()
    }

    /// 回到 App：没过时间就接着看总结，过了就算完成。返回要打开的训练。
    func restore(in context: ModelContext, now: Date = Date()) -> Workout? {
        guard let draft else { return nil }
        let id = draft.workoutID
        guard let workout = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first else {
            close(draft)
            withdraw(draft)
            return nil
        }
        guard let deadline = draft.deadline else { return workout }
        guard now >= deadline else {
            // 正看着总结时不能到点就发出去，让服务器再等等；又离开时会重新算十分钟
            self.draft?.deadline = now.addingTimeInterval(Self.longestWait)
            if draft.isScheduled { schedule() }
            removeNotification()
            return workout
        }
        end(workout, draft, in: context)
        close(draft)
        return nil
    }

    private func notify(_ draft: Draft, _ scope: MomentScope) {
        let content = UNMutableNotificationContent()
        content.title = tr("\(trName(draft.card?.name ?? ""))，练完了")
        content.body = tr("10 分钟后发到\(scope.title)，只有训练成绩。点开可以改，也可以不发。")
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
        // App 里看的总重量，自重动作会算上体重。这个数别人看得到，用它能反推出体重，所以只算外加的重量
        volumeKg = Stats.volume(workout.completedSets.filter { [.weightReps, .bodyweight].contains($0.entry?.mode) }.map { SetRecord(weightKg: $0.weightKg, reps: $0.reps, isWarmup: $0.kind == .warmup) })
        isPounds = UserDefaults.standard.string(forKey: Pref.unit) == WeightUnit.lb.rawValue
        exercises = MomentExercise.list(workout)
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
