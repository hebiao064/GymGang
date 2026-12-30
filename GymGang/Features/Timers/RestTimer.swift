import Foundation
import Observation
import UIKit
import UserNotifications

/// 组间计时。以时刻为准，切到后台也不会走偏；后台由本地通知提醒，App 被系统结束后重开能接着走。
@MainActor @Observable
final class RestTimer {
    struct Rest: Codable, Equatable {
        var start: Date
        /// 倒计时的结束时刻；正计时的提醒时刻，过了仍继续计时
        var end: Date
        /// 接下来要做的动作
        var title = ""
        /// 接下来是第几组，「第 4 组，共 4 组」
        var next: String?
        var isCountUp = false
        /// 正计时没开提醒时为 false，此时 end 只用来画进度
        var alerts = true
        /// 在手表上做完的组：到点由手表提醒，手机不再发通知，免得手表上又响一遍
        var isOnWatch: Bool?
        var total: TimeInterval { end.timeIntervalSince(start) }
    }

    /// 正在进行的休息；nil 表示没在休息
    private(set) var current: Rest?

    var endDate: Date? { current?.end }
    var total: TimeInterval { current?.total ?? 0 }
    /// 接下来的动作名，锁屏和灵动岛会显示
    var title: String { current?.title ?? "" }
    var startDate: Date? { current?.start }
    var isCountUp: Bool { current?.isCountUp ?? false }

    /// 界面上该显示的秒数：倒计时为剩余，正计时为已休息
    func displaySeconds(at now: Date = Date()) -> TimeInterval {
        guard let current else { return 0 }
        return max(0, current.isCountUp ? now.timeIntervalSince(current.start) : current.end.timeIntervalSince(now).rounded(.up))
    }

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    private static let notificationID = "rest-timer"
    static let storageKey = "restTimer.current"
    /// 界面、手表和锁屏按钮共用同一个计时
    static let shared = RestTimer()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        IntervalEngine.removeNotifications()
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        restore()
    }

    /// date 是那一组做完的时间。手表上做的，传过来要一会儿，两边的倒计时要对得上
    func start(_ seconds: Int, title: String = "", next: String? = nil, at date: Date = Date(), onWatch: Bool = false) {
        guard seconds > 0 else { return }
        let countUp = defaults.bool(forKey: Pref.restCountUp)
        let alertAfter = defaults.integer(forKey: Pref.countUpAlert)
        let target = countUp && alertAfter > 0 ? alertAfter : seconds
        run(Rest(start: date, end: date.addingTimeInterval(TimeInterval(target)), title: title, next: next, isCountUp: countUp, alerts: !countUp || alertAfter > 0, isOnWatch: onWatch ? true : nil))
        CuePlayer.shared.play(say: countUp ? tr("开始休息") : tr("休息\(spokenDuration(target))"))
    }

    func adjust(_ delta: TimeInterval) {
        guard var rest = current else { return }
        rest.end = rest.end.addingTimeInterval(delta)
        if rest.isCountUp {
            rest.end = max(rest.end, rest.start.addingTimeInterval(1))
        } else if rest.end <= Date() {
            return stop()
        }
        run(rest)
    }

    /// 在手表上加减了时间，或者手表上的训练刚传过来、正在休息
    func follow(_ rest: WatchRest, title: String, next: String?) {
        if var now = current {
            guard now.end != rest.end else { return }
            now.end = rest.end
            return run(now)
        }
        run(Rest(start: rest.start, end: rest.end, title: title, next: next, isCountUp: defaults.bool(forKey: Pref.restCountUp), isOnWatch: true))
    }

    /// 休息到一半换了接下来的动作
    func retitle(_ title: String, next: String?) {
        guard var rest = current, rest.title != title || rest.next != next else { return }
        (rest.title, rest.next) = (title, next)
        run(rest)
    }

    /// 撤销时回到原来的休息；已经过了时间就不再继续
    func resume(_ rest: Rest?) {
        if let rest, Self.isAlive(rest, now: Date()) { run(rest) } else { stop() }
    }

    func stop() {
        clear()
        Self.removeNotifications()
    }

    static func requestPermission() {
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
    }

    // MARK: - 计时

    private func run(_ rest: Rest) {
        current = rest
        defaults.set(try? JSONEncoder().encode(rest), forKey: Self.storageKey)
        LiveActivityController.show(rest)
        scheduleNotification(for: rest)
        task?.cancel()
        task = Task { [weak self] in
            for cue in Self.cues(for: rest, now: Date()) {
                let fireAt = rest.end.addingTimeInterval(-TimeInterval(cue.rawValue))
                try? await Task.sleep(for: .seconds(max(0, fireAt.timeIntervalSinceNow)))
                guard !Task.isCancelled, let self else { return }
                self.fire(cue, of: rest, late: Date().timeIntervalSince(fireAt))
            }
        }
    }

    private func clear() {
        task?.cancel()
        task = nil
        current = nil
        defaults.removeObject(forKey: Self.storageKey)
        LiveActivityController.show(nil)
    }

    private func restore() {
        let saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Rest.self, from: $0) }
        if let saved, Self.isAlive(saved, now: Date()) { run(saved) } else { clear() }
    }

    /// 重开 App 时是否接着走。正计时没有终点，超过 1 小时视为忘了关。
    nonisolated static func isAlive(_ rest: Rest, now: Date) -> Bool {
        rest.isCountUp ? now.timeIntervalSince(rest.start) < 3600 : rest.end > now
    }

    // MARK: - 提醒

    /// 原始值是距离到点的秒数
    enum Cue: Int, CaseIterable { case ten = 10, three = 3, two = 2, one = 1, finish = 0 }

    /// 还没发生的提醒，按时间先后。总时长太短就不报「还剩 10 秒」。
    nonisolated static func cues(for rest: Rest, now: Date) -> [Cue] {
        guard rest.alerts else { return [] }
        return Cue.allCases.filter { cue in
            if cue == .ten && (rest.isCountUp || rest.total < 20) { return false }
            return rest.end.addingTimeInterval(-TimeInterval(cue.rawValue)) >= now
        }
    }

    private func fire(_ cue: Cue, of rest: Rest, late: TimeInterval) {
        if cue == .finish && !rest.isCountUp { clear() }
        // 后台由通知提醒；从后台恢复时已经通知过，不再响
        guard late < 1.5, UIApplication.shared.applicationState != .background else { return }
        switch cue {
        case .ten: CuePlayer.shared.play(say: tr("还剩 10 秒"))
        case .three, .two, .one: CuePlayer.shared.play(.tick)
        case .finish: CuePlayer.shared.play(.finish, vibrate: true, say: rest.isCountUp ? tr("已休息\(spokenDuration(Int(rest.total)))") : tr("休息结束，开始下一组"))
        }
    }

    private func scheduleNotification(for rest: Rest) {
        Self.removeNotifications()
        let wait = rest.end.timeIntervalSinceNow
        guard rest.alerts, rest.isOnWatch != true, wait > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = rest.isCountUp ? tr("已休息\(spokenDuration(Int(rest.total)))") : tr("休息结束")
        content.body = rest.title.isEmpty ? tr("开始下一组吧") : rest.next.map { "\(rest.title)\n\($0)" } ?? tr("\(rest.title)，开始下一组吧")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, wait), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
    }

    private static func removeNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        center.removeDeliveredNotifications(withIdentifiers: [notificationID])
    }
}

/// 适合朗读和通知的时长，如「1 分 30 秒」
func spokenDuration(_ seconds: Int) -> String {
    let s = max(0, seconds)
    switch (s / 60, s % 60) {
    case (0, let r): return tr(" \(r) 秒")
    case (let m, 0): return tr(" \(m) 分钟")
    case (let m, let r): return tr(" \(m) 分 \(r) 秒")
    }
}
