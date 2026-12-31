import ActivityKit
import UIKit

/// 锁屏和灵动岛上的训练状态。系统不支持或用户关掉时什么都不做。
/// 训练开始或第一次休息时出现，训练结束时由 end() 收起。
@MainActor
enum LiveActivityController {
    private typealias RestActivity = Activity<RestActivityAttributes>
    private static var workoutName = ""
    private static var workoutStart: Date?
    private static var voice: RestActivityAttributes.Voice?
    /// 现在该做的动作和第几组
    static var step: (() -> (exercise: String, detail: String)?)?
    /// 要按顺序做，否则「结束」可能被更早的「更新」盖掉。都不在主线程上：开一个新的要等系统答复，
    /// 偶尔要等一秒，放在主线程上点「开始训练」「完成」「接着练」就会卡住
    private static var queue: Task<Void, Never>?

    /// 系统最多让实时活动运行 8 小时，之后不再接受更新，但还会留在锁屏上
    nonisolated private static let maxAge: TimeInterval = 8 * 3600

    /// 训练开始时调用，显示训练名和已用时间。fromWatch：在手表上开始的，手机 App 可能在后台
    static func start(_ workout: Workout, fromWatch: Bool = false) {
        voice = nil
        workoutName = workout.displayName
        workoutStart = workout.startedAt
        #if DEBUG
        // 演示数据在启动时会连续「开始」几十次训练
        if DemoData.isEnabled { return }
        #endif
        guard fromWatch || UIApplication.shared.applicationState == .active else { return }
        let step = step?(), attributes = attributes
        let content = ActivityContent(state: RestActivityAttributes.ContentState(exercise: step?.exercise ?? "", detail: step?.detail ?? ""), staleDate: nil)
        enqueue {
            let old = RestActivity.activities
            request(attributes, content)
            await end(old)
        }
    }

    /// 休息开始、调整时传入休息；休息结束传 nil，回到「训练中」
    static func show(_ rest: RestTimer.Rest?) {
        // 休息结束就不再提示刚才记了什么
        if rest == nil, [.logged, .answer].contains(voice?.phase) { voice = nil }
        update(rest, startsActivity: rest != nil)
    }

    /// 没在休息时换了动作、加减了组，锁屏上的「第 3 组，共 5 组」跟着变
    static func refresh(_ rest: RestTimer.Rest?) { update(rest, startsActivity: false) }

    /// 语音记组的进展。录音期间必须有实时活动，否则系统会停掉后台录音，所以没有时会新建一个。
    static func show(_ voice: RestActivityAttributes.Voice?, for workout: Workout, rest: RestTimer.Rest?) {
        self.voice = voice
        // App 可能是被锁屏按钮在后台唤醒的，这时还没有调用过 start
        if workoutName.isEmpty { (workoutName, workoutStart) = (workout.displayName, workout.startedAt) }
        update(rest, startsActivity: voice != nil)
    }

    /// 等前面的更新都送到。App 在后台时，做完事马上会被系统挂起。
    static func flush() async { await queue?.value }

    private static func update(_ rest: RestTimer.Rest?, startsActivity: Bool) {
        let step = rest == nil ? step?() : nil
        let state = RestActivityAttributes.ContentState(
            restEnd: rest.flatMap { $0.isCountUp ? nil : $0.end },
            restStart: rest?.start,
            exercise: rest?.title ?? step?.exercise ?? "",
            detail: rest.map(detail) ?? step?.detail ?? "",
            voice: voice)
        let content = ActivityContent(state: state, staleDate: rest.flatMap { $0.isCountUp ? nil : $0.end }), attributes = attributes
        enqueue {
            let all = RestActivity.activities
            await end(all.filter(isExpired))
            if let current = all.first(where: { !isExpired($0) && ($0.activityState == .active || $0.activityState == .stale) }) {
                await current.update(content)
            } else if startsActivity {
                request(attributes, content)
            }
        }
    }
    nonisolated private static func isExpired(_ activity: RestActivity) -> Bool { activity.activityState == .ended || activity.attributes.startedAt.timeIntervalSinceNow < -maxAge }

    /// 训练完成或放弃时调用
    static func end() {
        workoutName = ""
        workoutStart = nil
        voice = nil
        enqueue { await end(RestActivity.activities) }
    }

    private static func detail(_ rest: RestTimer.Rest) -> String {
        if let next = rest.next { return tr("接下来\(next)") }
        guard rest.alerts else { return "" }
        return (rest.isCountUp ? tr("提醒时间") : tr("共")) + spokenDuration(Int(rest.total.rounded()))
    }

    private static var attributes: RestActivityAttributes {
        // 训练开了超过 8 小时就从现在算起，否则新的活动一出现就会被当成过期的收掉
        let start = workoutStart.flatMap { $0.timeIntervalSinceNow > -maxAge ? $0 : nil } ?? Date()
        return RestActivityAttributes(workoutName: workoutName.isEmpty ? tr("训练中") : workoutName, startedAt: start)
    }

    nonisolated private static func request(_ attributes: RestActivityAttributes, _ content: ActivityContent<RestActivityAttributes.ContentState>) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        _ = try? RestActivity.request(attributes: attributes, content: content)
    }

    nonisolated private static func end(_ activities: [RestActivity]) async {
        for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private static func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = queue
        queue = Task.detached(priority: .userInitiated) {
            await previous?.value
            await work()
        }
    }
}
