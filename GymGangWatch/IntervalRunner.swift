import Foundation
import Observation
import WatchKit

/// 间歇计时的运行状态。时间都由时刻推算，恢复后仍然准确。
@MainActor @Observable
final class IntervalRunner {
    private struct Saved: Codable {
        var run: WatchIntervalRun
        var endedAt: Date?
    }

    private(set) var run: WatchIntervalRun?
    private(set) var position: WatchIntervalRun.Position?
    /// 全部完成或提前结束的时刻，之后显示完成页
    private(set) var endedAt: Date?

    @ObservationIgnored private let store: PhoneStore
    @ObservationIgnored private let health: HealthSession
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let file = "interval.json"

    init(store: PhoneStore, health: HealthSession) {
        self.store = store
        self.health = health
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        guard let saved = LocalFiles.load(Saved.self, from: Self.file) else { return }
        run = saved.run
        endedAt = saved.endedAt
        startHealth()
        loop()
    }

    func start(_ plan: WatchInterval) {
        guard !plan.phases.isEmpty else { return }
        run = WatchIntervalRun(plan: plan)
        endedAt = nil
        position = nil
        save()
        startHealth()
        loop()
    }

    func becameActive() {
        guard run != nil else { return }
        startHealth()
        loop()
    }

    private func startHealth() {
        guard let run, endedAt == nil else { return }
        health.start(at: run.startedAt, activity: .highIntensityIntervalTraining)
    }

    func togglePause() {
        guard let paused = run?.isPaused else { return }
        if paused { run?.resume(at: Date()) } else { run?.pause(at: Date()) }
        play(paused ? .start : .stop)
        save()
        loop()
    }

    func skip() {
        run?.skip(at: Date())
        save()
        loop()
    }

    func stop() { end(at: Date()) }

    private func end(at date: Date) {
        task?.cancel()
        run?.pause(at: date)
        position = nil
        endedAt = date
        save()
    }

    // MARK: - 走时

    private func loop() {
        task?.cancel()
        guard endedAt == nil, var wait = tick() else { return }
        task = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let next = self?.tick() else { return }
                wait = next
            }
        }
    }

    /// 更新阶段并震动提示，返回到下一个整秒还要等多久；暂停或完成时返回 nil
    private func tick() -> TimeInterval? {
        guard let run else { return nil }
        let now = Date()
        guard let new = run.position(at: now) else {
            let finished = run.anchor?.addingTimeInterval(run.total) ?? now
            end(at: finished)
            if now.timeIntervalSince(finished) < 1.5 { play(.success) }
            return nil
        }
        let old = position
        position = new
        guard !run.isPaused else { return nil }
        if old?.index != new.index {
            // 挂起后回来落在阶段中间，不补震
            if Double(new.phase.seconds) - new.remaining < 1 { play(new.phase.kind == .work ? .start : .stop) }
        } else if old?.secondsLeft != new.secondsLeft, (1...3).contains(new.secondsLeft) {
            play(.click)
        }
        return new.remaining - Double(new.secondsLeft - 1) + 0.005
    }

    private func play(_ haptic: WKHapticType) { WKInterfaceDevice.current().play(haptic) }

    // MARK: - 记录

    var record: WatchWorkout? {
        guard let run, let endedAt else { return nil }
        var workout = run.record(at: endedAt)
        workout.calories = health.calories
        workout.heartRate = health.averageHeartRate
        return workout
    }

    func keep() {
        guard let record, let endedAt else { return }
        store.keep(record, hold: true)
        clear()
        play(.success)
        Task {
            let saved = await health.finish(at: endedAt, id: record.id)
            store.release(record.id, healthKitID: saved ? record.id.uuidString : "")
        }
    }

    func discard() {
        health.discard()
        clear()
    }

    private func clear() {
        task?.cancel()
        (run, position, endedAt) = (nil, nil, nil)
        LocalFiles.remove(Self.file)
    }

    private func save() {
        if let run { LocalFiles.save(Saved(run: run, endedAt: endedAt), to: Self.file) }
    }
}
