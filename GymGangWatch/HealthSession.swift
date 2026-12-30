import Foundation
import HealthKit
import Observation

/// 体能训练会话：让 App 在抬腕放下后继续运行，并采集心率和热量。
/// 没有授权或设备不支持时 isRunning 一直为 false，训练照常记录。
@MainActor @Observable
final class HealthSession: NSObject {
    private(set) var isRunning = false
    private(set) var heartRate = 0.0
    private(set) var averageHeartRate = 0.0
    private(set) var calories = 0.0

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    /// 启动要等授权，期间训练可能已经结束；编号变了就说明这次启动作废
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var isStarting = false
    /// 上一次训练还在写入健康。系统同时只允许一个会话，期间开始的训练先排着
    @ObservationIgnored private var isFinishing = false
    @ObservationIgnored private var queued: (date: Date, activity: HKWorkoutActivityType)?

    /// 要不要让手机也知道这次体能训练
    @ObservationIgnored private var wantsMirror = false
    @ObservationIgnored private var isMirrored = false

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// 开始采集。App 重启后先尝试接回系统里还在进行的会话。
    func start(at date: Date, activity: HKWorkoutActivityType = .traditionalStrengthTraining) {
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        if isFinishing {
            queued = (date, activity)
            return
        }
        guard HKHealthStore.isHealthDataAvailable(), session == nil, !isStarting else { return }
        let mine = beginAttempt()
        Task {
            defer { if mine == attempt { isStarting = false } }
            let share: Set<HKSampleType> = [.workoutType(), HKQuantityType(.activeEnergyBurned)]
            let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
            try? await store.requestAuthorization(toShare: share, read: read)
            guard mine == attempt else { return }
            let old = try? await store.recoverActiveWorkoutSession()
            guard mine == attempt else { return end(old) }
            if let old {
                attach(old)
                return mirrorIfNeeded()
            }

            let configuration = HKWorkoutConfiguration()
            configuration.activityType = activity
            configuration.locationType = .indoor
            guard let new = try? HKWorkoutSession(healthStore: store, configuration: configuration) else { return }
            attach(new)
            // 授权弹窗可能耽误一会儿，开始时间仍按训练的开始时间算
            new.startActivity(with: date)
            do {
                try await builder?.beginCollection(at: date)
                mirrorIfNeeded()
            } catch { if session === new { fail() } }
        }
    }

    /// 在手表上开始的训练：系统会在后台打开手机 App，给它十秒开锁屏上的实时活动。
    /// 只靠手表发消息唤醒的话，手机锁着时开不了。可以重复调用，没成功的下次再试
    func mirror() {
        wantsMirror = true
        mirrorIfNeeded()
    }
    private func mirrorIfNeeded() {
        guard wantsMirror, !isMirrored, let session, session.state == .running else { return }
        isMirrored = true
        Task {
            do { try await session.startMirroringToCompanionDevice() } catch { if session === self.session { isMirrored = false } }
        }
    }

    /// 系统在 App 异常退出后重新打开它，但本地已没有进行中的训练：结束遗留的会话
    func discardLeftover() {
        guard session == nil, !isStarting, !isFinishing else { return }
        Task {
            let old = try? await store.recoverActiveWorkoutSession()
            // 等待期间用户可能已经开始了新的训练
            if session == nil, !isStarting, !isFinishing { end(old) }
        }
    }

    private func beginAttempt() -> Int {
        attempt += 1
        isStarting = true
        return attempt
    }

    private func cancelAttempt() {
        attempt += 1
        isStarting = false
    }

    private func end(_ session: HKWorkoutSession?) {
        session?.end()
        session?.associatedWorkoutBuilder().discardWorkout()
    }

    private func attach(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        isRunning = session.state == .running
        update(from: builder)
    }

    /// 结束并写入健康，返回是否写成功
    func finish(at end: Date, id: UUID) async -> Bool {
        cancelAttempt()
        queued = nil
        guard !isFinishing, let session, let builder else { return false }
        reset()
        isFinishing = true
        session.stopActivity(with: end)
        // 等系统收完最后一批数据
        for _ in 0..<30 where session.state != .stopped && session.state != .ended { try? await Task.sleep(for: .milliseconds(100)) }
        var saved = false
        do {
            try await builder.addMetadata([HKMetadataKeyExternalUUID: id.uuidString])
            try await builder.endCollection(at: end)
            try await builder.finishWorkout()
            saved = true
        } catch {
            builder.discardWorkout()
        }
        session.end()
        isFinishing = false
        if let next = queued {
            queued = nil
            start(at: next.date, activity: next.activity)
        }
        return saved
    }

    func discard() {
        cancelAttempt()
        queued = nil
        end(session)
        reset()
    }

    private func fail() {
        session?.end()
        reset()
    }

    private func reset() {
        session = nil
        builder = nil
        isRunning = false
        (wantsMirror, isMirrored) = (false, false)
        (heartRate, averageHeartRate, calories) = (0, 0, 0)
    }

    private func update(from builder: HKLiveWorkoutBuilder) {
        let rate = builder.statistics(for: HKQuantityType(.heartRate))
        heartRate = rate?.mostRecentQuantity()?.doubleValue(for: Self.bpm) ?? heartRate
        averageHeartRate = rate?.averageQuantity()?.doubleValue(for: Self.bpm) ?? averageHeartRate
        calories = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? calories
    }

    #if DEBUG
    func loadDemo() { (heartRate, averageHeartRate, calories) = (128, 117, 236) }
    #endif
}

extension HealthSession: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard workoutSession === session else { return }
            isRunning = toState == .running
            mirrorIfNeeded()
        }
    }
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in if workoutSession === session { fail() } }
    }
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Task { @MainActor in if workoutBuilder === builder { update(from: workoutBuilder) } }
    }
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
