import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// 从练完到真正保存之间的这段时间。这时还能接着练；离开 App 十分钟没回来就算结束，只保存。
/// 只有点了「结束并分享」才发到朋友圈。没点之前什么都不上传、不排队、不定时。
@MainActor @Observable
final class FinishFlow {
    static let shared = FinishFlow()

    struct Draft: Codable, Equatable {
        var workoutID: UUID
        var postID = UUID()
        var endedAt: Date
        /// 要跟着动态发出去的文字。训练里的心得只给自己看，不会自动带过来
        var text = ""
        /// 「结束并分享」发到哪里。旧版存下的可能是空的，那时按默认的选
        var scope: MomentScope?
        var photos: [MomentPhoto] = []
        var card: MomentCard?
        /// 离开 App 之后，到这个时间就算结束
        var deadline: Date?
        /// 只有旧版存下的才有：排好了自动发、在朋友圈里又改过
        var isScheduled: Bool?, isSettled: Bool?
    }

    /// 怎么离开总结页的
    enum Ending {
        /// 点了「结束」，或者没点就开始了下一次训练：只保存，绝不发
        case save
        /// 点了「结束并分享」：保存，照选的范围发出去
        case share
    }

    /// 离开多久算不回来了
    nonisolated static let grace: TimeInterval = 600
    private static let file = "finishing.json"

    var draft: Draft? { didSet { if draft != oldValue { save() } } }
    /// 打开总结页，由界面设置；打不开时返回 false
    @ObservationIgnored var show: ((Workout) -> Bool)?
    // 测试时可以换掉
    @ObservationIgnored lazy var outbox = MomentStore.shared.outbox
    @ObservationIgnored lazy var posts = WorkoutPosts.shared
    @ObservationIgnored lazy var trash = DiscardedWorkouts.shared
    @ObservationIgnored var isSignedIn = { MomentStore.shared.isSignedIn }
    @ObservationIgnored var isInFront = { UIApplication.shared.applicationState == .active }

    private init() { draft = AccountFiles.read(Draft.self, Self.file) }

    private func save() { if let draft { AccountFiles.write(draft, Self.file) } else { AccountFiles.delete(Self.file) } }

    func isFinishing(_ workout: Workout) -> Bool { draft?.workoutID == workout.id }

    // MARK: 放弃

    /// 确认放弃了、还没删的那一场。要等训练页收起来才能删，这中间不算在练：
    /// 锁屏、手表和首页都不能再打开它，晚到的「结束」也不算
    private(set) var discarding: UUID?
    func isDiscarding(_ workout: Workout) -> Bool { discarding != nil && discarding == workout.id }
    func discard(_ workout: Workout) {
        trash.keep(workout)
        discarding = workout.id
        LiveActivityController.end()
    }
    func discarded() { discarding = nil }

    // MARK: 总结页

    func begin(_ workout: Workout, at date: Date) {
        guard !isFinishing(workout), !isDiscarding(workout) else { return }
        try? workout.modelContext?.save()
        LiveActivityController.end()
        // 动态和训练用同一个编号：手机和手表都点了，也还是同一条
        draft = Draft(workoutID: workout.id, postID: workout.id, endedAt: date, scope: MomentPref.scope, card: MomentCard(workout, until: date))
    }

    /// 接着练：什么都没保存，也不会发
    func resume(_ workout: Workout) {
        guard let draft, isFinishing(workout) else { return }
        keepText(draft, in: workout)
        close(draft)
        LiveActivityController.start(workout)
    }

    /// 结束训练。连点时第二下已经没有 draft，不会再存或再发一次
    func complete(_ workout: Workout, in context: ModelContext, _ ending: Ending) {
        guard let draft, isFinishing(workout) else { return }
        end(workout, draft, in: context)
        let shares = ending == .share && isSignedIn()
        close(draft, keepsPhotos: shares)
        if ending == .save { posts.ended(workout.id) }
        guard shares else { return }
        outbox.add(.init(id: draft.postID, text: draft.text.trimmingCharacters(in: .whitespacesAndNewlines), card: draft.card, scope: draft.scope ?? MomentPref.scope, photos: draft.photos, at: min(draft.endedAt, Date())))
        posts.posted(workout.id)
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
        if !keepsPhotos { outbox.dropFiles(draft.photos) }
    }

    // MARK: 离开和回来

    /// 总结页开着就离开了 App：只记下时间，什么都不传
    func suspend(now: Date = Date()) { draft?.deadline = now.addingTimeInterval(Self.grace) }

    /// 手表、锁屏或语音直接结束的训练，已经存好了。手机正开着就打开总结页；没开着的，十分钟内回来也能看到，想发再点
    func finishedElsewhere(_ workout: Workout) {
        guard !isDiscarding(workout), !workout.completedSets.isEmpty, !isFinishing(workout) else { return }
        if isInFront(), show?(workout) == true { return begin(workout, at: workout.endedAt ?? Date()) }
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard isSignedIn() else { return }
        begin(workout, at: workout.endedAt ?? Date())
        suspend()
    }

    /// 回到 App：没过时间就接着看总结，过了就算完成。返回要打开的训练。
    func restore(in context: ModelContext, now: Date = Date()) -> Workout? {
        guard let draft else { return nil }
        let id = draft.workoutID
        guard let workout = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first else {
            close(draft)
            return nil
        }
        guard let deadline = draft.deadline else { return workout }
        guard now >= deadline else {
            // 又离开时会重新算十分钟
            self.draft?.deadline = nil
            return workout
        }
        end(workout, draft, in: context)
        close(draft)
        return nil
    }

    /// 旧版没点按钮就离开，也会排好自动发。登录状态读出来以后调用一次：还没公开的撤回来，已经公开的、自己在朋友圈里改过的不动
    func cancelAutomaticPost(now: Date = Date()) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["moment-auto"])
        guard var draft, draft.isScheduled == true else { return }
        if draft.isSettled != true, now < draft.deadline ?? .distantFuture { outbox.remove(draft.postID) }
        // 服务器不再收删掉的编号；还想发的话是新的一条
        (draft.postID, draft.isScheduled, draft.isSettled) = (UUID(), nil, nil)
        self.draft = draft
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
