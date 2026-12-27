import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications

/// 间歇计时的运行状态。所有时间都由时间戳推算，锁屏或切到后台再回来也是准的。
@MainActor @Observable
final class IntervalEngine {
    enum State { case running, paused, finished }

    let plan: IntervalPlan
    let phases: [IntervalPhase]
    private(set) var state = State.paused
    /// 每秒更新一次；完成后为 nil
    private(set) var position: IntervalPosition?
    private(set) var startedAt = Date()
    /// 实际计时的秒数，不含暂停和跳过的部分
    private(set) var activeSeconds: TimeInterval = 0
    /// 完成的运动轮数，不含跳过的
    private(set) var completedRounds = 0
    @ObservationIgnored private var skippedRounds = 0
    var totalRounds: Int { phases.filter { $0.kind == .work }.count }

    /// 运行时：阶段时间轴 0 点对应的时刻
    @ObservationIgnored private var anchor = Date()
    /// 暂停时：停在时间轴的哪里
    @ObservationIgnored private var held: TimeInterval = 0
    /// 本段连续计时从何时开始
    @ObservationIgnored private var resumedAt = Date()
    @ObservationIgnored private var task: Task<Void, Never>?

    var total: TimeInterval { TimeInterval(phases.last?.end ?? 0) }

    init(plan: IntervalPlan) {
        self.plan = plan
        phases = plan.phases
        position = IntervalMath.position(in: phases, elapsed: 0)
    }

    func elapsed(at now: Date = Date()) -> TimeInterval {
        switch state {
        case .running: min(total, max(0, now.timeIntervalSince(anchor)))
        case .paused: held
        case .finished: total
        }
    }

    // MARK: - 操作

    func restart() {
        task?.cancel()
        held = 0
        activeSeconds = 0
        completedRounds = 0
        skippedRounds = 0
        startedAt = Date()
        position = nil
        state = .paused
        resume()
    }

    func resume() {
        guard state == .paused else { return }
        let now = Date()
        anchor = now.addingTimeInterval(-held)
        resumedAt = now
        state = .running
        loop()
    }

    func pause() {
        guard state == .running else { return }
        let now = Date()
        held = elapsed(at: now)
        activeSeconds += now.timeIntervalSince(resumedAt)
        state = .paused
        task?.cancel()
        CuePlayer.shared.silence()
    }

    /// 跳到下一阶段
    func skip() {
        guard state != .finished, let current = IntervalMath.position(in: phases, elapsed: elapsed()) else { return }
        let target = TimeInterval(current.phase.end)
        if current.phase.kind == .work { skippedRounds += 1 }
        if state == .running {
            anchor = Date().addingTimeInterval(-target)
            loop()
        } else {
            held = target
            if let next = IntervalMath.position(in: phases, elapsed: target) { position = next } else { finish(at: Date()) }
        }
    }

    /// 提前结束
    func finishNow() {
        guard state != .finished else { return }
        finish(at: Date(), completed: false)
    }

    func tearDown() {
        task?.cancel()
        CuePlayer.shared.silence()
        Self.removeNotifications()
    }

    // MARK: - 走时

    private func loop() {
        task?.cancel()
        // 先同步走一次，界面立刻更新
        guard var wait = tick() else { return }
        task = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let next = self?.tick() else { return }
                wait = next
            }
        }
    }

    /// 更新当前阶段并给出提示，返回到下一个整秒还要等多久；已完成返回 nil
    private func tick() -> TimeInterval? {
        guard state == .running else { return nil }
        let elapsed = Date().timeIntervalSince(anchor)
        guard let new = IntervalMath.position(in: phases, elapsed: elapsed) else {
            finish(at: anchor.addingTimeInterval(total))
            return nil
        }
        let cue = IntervalMath.cue(from: position, to: new)
        position = new
        if UIApplication.shared.applicationState != .background {
            switch cue {
            case .tick: CuePlayer.shared.play(.tick)
            case .phase: CuePlayer.shared.play(.go, vibrate: true, say: announcement(new.phase))
            case nil: break
            }
        }
        // 略微越过整秒再醒，避免因精度落在边界前面而空转
        return new.remaining - Double(new.secondsLeft - 1) + 0.005
    }

    private func finish(at date: Date, completed: Bool = true) {
        let reached = completed ? total : elapsed(at: date)
        completedRounds = phases.filter { $0.kind == .work && Double($0.end) <= reached }.count - skippedRounds
        if state == .running { activeSeconds += max(0, date.timeIntervalSince(resumedAt)) }
        task?.cancel()
        state = .finished
        position = nil
        // 从后台回来时早已结束就不再响
        if completed, Date().timeIntervalSince(date) < 1.5, UIApplication.shared.applicationState != .background {
            CuePlayer.shared.play(.finish, vibrate: true, say: tr("训练完成"))
        } else {
            CuePlayer.shared.silence()
        }
    }

    private func announcement(_ phase: IntervalPhase) -> String {
        phase.kind == .work && plan.rounds > 1 ? tr("第 \(phase.round) 轮，运动") : phase.title
    }

    // MARK: - 后台通知

    private static let notificationIDs = (0..<40).map { "interval-\($0)" }

    /// 进入后台时，为接下来的阶段切换安排通知
    func scheduleNotifications() {
        guard state == .running else { return }
        let now = elapsed()
        for (id, event) in zip(Self.notificationIDs, IntervalMath.reminders(for: plan, after: now, limit: Self.notificationIDs.count)) {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(0.1, event.at - now), repeats: false)
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func removeNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: notificationIDs)
        center.removeDeliveredNotifications(withIdentifiers: notificationIDs)
    }

    // MARK: - 记录

    /// 记为一次没有动作的训练，时长只算实际计时的部分
    @discardableResult
    func record(in context: ModelContext) -> Workout {
        let workout = Workout(name: plan.name, startedAt: startedAt)
        workout.endedAt = startedAt.addingTimeInterval(activeSeconds.rounded())
        context.setBodyWeight(of: workout)
        workout.note = plan.summary + (completedRounds < totalRounds ? tr("（完成 \(completedRounds)/\(totalRounds) 轮）") : "")
        context.insert(workout)
        try? context.save()
        AppEvents.workoutFinished(workout, in: context)
        return workout
    }
}
