import Foundation
import HealthKit

/// 手表上正在进行的体能训练。手表开始训练时，系统会在后台打开手机 App 并交来这一份，
/// 给十秒钟开锁屏上的实时活动；平时在后台是开不了的。心率、热量和写进「健康」都归手表，这里什么也不记。
@MainActor
final class MirroredSession: NSObject {
    static let shared = MirroredSession()
    private let store = HKHealthStore()
    /// 拿着它，系统才当手机 App 也在这次训练里
    private var session: HKWorkoutSession?
    private var receivedAt = Date.distantPast
    private var onStart: (() -> Void)?

    /// 刚被唤醒，或者 App 就在前台
    var canStartActivity: Bool { Date().timeIntervalSince(receivedAt) < 10 }

    /// 要在 App 启动时就调用，在后台被唤醒时才接得到
    func listen(_ onStart: @escaping () -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        self.onStart = onStart
        store.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.receive(session) }
        }
    }

    private func receive(_ session: HKWorkoutSession) {
        session.delegate = self
        self.session = session
        receivedAt = Date()
        onStart?()
    }

    private func close(_ old: HKWorkoutSession) { if session === old { session = nil } }
}

extension MirroredSession: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in close(workoutSession) }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) { Task { @MainActor in close(workoutSession) } }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) { Task { @MainActor in close(workoutSession) } }
}
