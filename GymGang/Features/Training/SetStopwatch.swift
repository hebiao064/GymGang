import SwiftUI
import UserNotifications

/// 组内秒表，用于平板支撑这类计时动作。全局同一时间只有一个，最小化训练页后继续走。
@MainActor @Observable
final class SetStopwatch {
    static let shared = SetStopwatch()

    private(set) var set: SetEntry?
    private(set) var startedAt = Date()
    /// 倒计时的目标秒数；0 为正计时
    private(set) var target = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var onStop: ((SetEntry, Date) -> Void)?
    private static let notificationID = "set-stopwatch"

    /// 正计时显示已用时间，倒计时显示剩余时间
    func displaySeconds(at now: Date = Date()) -> Int {
        let elapsed = max(0, Int(now.timeIntervalSince(startedAt)))
        return target > 0 ? max(0, target - elapsed) : elapsed
    }

    /// onStop 在时长写入后调用，参数是实际结束的时刻
    func start(_ set: SetEntry, target: Int, onStop: @escaping (SetEntry, Date) -> Void) {
        cancel()
        self.set = set
        self.target = target
        self.onStop = onStop
        startedAt = Date()
        UIApplication.shared.isIdleTimerDisabled = true
        guard target > 0 else { return }
        let end = startedAt.addingTimeInterval(TimeInterval(target))
        scheduleNotification(after: target)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            if Date().timeIntervalSince(end) < 2 { CuePlayer.shared.play(.finish, vibrate: true, say: tr("时间到")) }
            self?.stop(at: end)
        }
    }

    /// 停止并把时长写进这一组
    func stop(at end: Date = Date()) {
        guard let set else { return }
        let seconds = max(1, Int(end.timeIntervalSince(startedAt)))
        set.durationSeconds = target > 0 ? min(seconds, target) : seconds
        let callback = onStop
        cancel()
        callback?(set, end)
    }

    /// 不记录，直接结束
    func cancel() {
        task?.cancel()
        task = nil
        if set != nil {
            UIApplication.shared.isIdleTimerDisabled = false
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        }
        set = nil
        onStop = nil
    }

    /// 晚 1 秒触发：App 在前台时会先走完上面的流程并撤回通知，只有退到后台才会弹出
    private func scheduleNotification(after seconds: Int) {
        let content = UNMutableNotificationContent()
        content.title = tr("时间到")
        content.body = tr("\(set?.entry?.title ?? tr("这一组"))计时结束")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds + 1), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
    }
}

/// 开始 / 停止按钮。停止后自动打勾并开始休息。
struct StopwatchButton: View {
    @Environment(RestTimer.self) private var rest
    @AppStorage(TrainingPref.countdown) private var countdown = true
    let set: SetEntry

    var body: some View {
        let stopwatch = SetStopwatch.shared
        let running = stopwatch.set === set
        Button {
            if running {
                stopwatch.stop()
            } else {
                rest.stop()
                let timer = rest
                stopwatch.start(set, target: countdown ? set.durationSeconds : 0) { set, end in
                    WorkoutService.setCompleted(set, true, at: end, timer: timer)
                }
            }
        } label: {
            Label(running ? tr("停止") : tr("开始"), systemImage: running ? "stop.fill" : "play.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(running ? Color.white : Color.accentColor)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(running ? Color.red : Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(running ? tr("停止计时") : tr("开始计时"))
    }
}

/// 训练页自己的偏好键
enum TrainingPref {
    static let countdown = "training.setCountdown"   // Bool，计时动作用倒计时，默认 true
    static let recordRPE = "training.recordRPE"      // Bool，显示 RPE 一列，默认 false
}
