import Foundation
import HealthKit
import Observation
import SwiftData
import UIKit
import WatchConnectivity

/// 与 Apple Watch 通信：推送模板、计划和进行中的训练，接收手表完成的训练和修改
@MainActor @Observable
final class WatchBridge {
    static let shared = WatchBridge()
    /// 已配对，并且手表上装了 App
    private(set) var isWatchReady = false

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private weak var restTimer: RestTimer?
    @ObservationIgnored private let link = WatchLink()
    @ObservationIgnored private let mirror = LiveWorkoutMirror()

    @ObservationIgnored private var library: WatchLibrary?
    @ObservationIgnored private var libraryData: Data?
    @ObservationIgnored private var live = WatchLive(sentAt: .distantPast)
    /// 已写进数据库的手表训练，手表据此清除本地副本
    @ObservationIgnored private var received = UserDefaults.standard.stringArray(forKey: WatchBridge.receivedKey) ?? []
    /// 刚写入手表的训练，等资料更新后一起确认，免得手表上的计划和统计来回跳
    @ObservationIgnored private var hasNewReceipt = false
    @ObservationIgnored private var libraryTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    private static let receivedKey = "watch.received"

    private var context: ModelContext? { container?.mainContext }

    // MARK: - 启动

    func activate(container: ModelContainer, session: Session) {
        activate(container: container, session: session, restTimer: nil)
    }

    /// 传入 restTimer 后，在手表上打勾时手机也会开始休息计时
    func activate(container: ModelContainer, session: Session, restTimer: RestTimer?) {
        self.session = session
        if let restTimer { self.restTimer = restTimer }
        listen(container: container)
    }

    /// 只收发数据，不需要界面。手表发来训练时系统可能在后台启动 App，这时要在 App.init 里调用才收得到。
    func listen(container: ModelContainer) {
        guard WCSession.isSupported(), self.container !== container else { return }
        self.container = container
        link.onState = { [weak self] in self?.stateChanged() }
        link.onMessage = { [weak self] message in self?.receive(message) ?? [:] }
        WCSession.default.delegate = link
        WCSession.default.activate()
        stateChanged()
        watchShare()
    }

    /// 登录、退出、定好名字以后，手表上能不能分享跟着变
    private func watchShare() {
        withObservationTracking { _ = WatchShare.current } onChange: { [weak self] in
            Task { @MainActor in
                self?.shareChanged()
                self?.watchShare()
            }
        }
    }
    func shareChanged() { if let context { push(in: context) } }

    /// 手表上点了分享、还没发的，现在发。被手表在后台唤醒时还没读登录状态，先读出来
    func sendShares() {
        guard let container, !FinishFlow.shared.posts.waiting.isEmpty else { return }
        if UIApplication.shared.applicationState == .background { AccountStore.shared.start(container, syncs: false) }
        FinishFlow.shared.posts.send(in: container.mainContext)
    }

    private func stateChanged() {
        let wc = WCSession.default
        let ready = wc.activationState == .activated && wc.isPaired && wc.isWatchAppInstalled
        if isWatchReady != ready {
            isWatchReady = ready
            // 刚装上手表 App 或换了手表，全部重新发一遍
            live.sentAt = .distantPast
        }
        if ready, let context { push(in: context) }
    }

    // MARK: - 推送

    /// 把模板、今日计划和进行中的训练推给手表。可以频繁调用，内容没变就不发送。
    func push(in context: ModelContext) {
        guard isWatchReady, let container, context.container === container else { return }
        // 汇总在后台上下文里做，先存盘才能读到最新数据
        if context.hasChanges { try? context.save() }
        syncLive()
        libraryTask?.cancel()
        let share = WatchShare.current
        libraryTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }
            var library = Database.read(container) { WatchLibraryBuilder.make(in: $0) }
            library.share = share
            let data = library.packed()
            guard !Task.isCancelled else { return }
            await self?.publish(library, data)
        }
    }

    private func publish(_ library: WatchLibrary, _ data: Data?) {
        guard library != self.library || hasNewReceipt else { return }
        hasNewReceipt = false
        self.library = library
        libraryData = data ?? libraryData
        sendContext()
    }

    /// 生成进行中训练的快照，并跟踪它的每一处改动（包括还没保存的）
    private func syncLive(force: Bool = false) {
        guard isWatchReady, let context else { return }
        let (workout, next) = withObservationTracking {
            // 点了「结束」、正在看总结时，手表也停下来
            let active = context.activeWorkout.flatMap { FinishFlow.shared.isFinishing($0) ? nil : $0 }
            return (active.map { mirror.snapshot(of: $0) }, active.flatMap(mirror.next))
        } onChange: { [weak self] in
            Task { @MainActor in self?.scheduleLive() }
        }
        if workout == nil { mirror.reset() }
        let new = WatchLive(sentAt: live.sentAt, workout: workout, applied: mirror.applied, canGroup: true, next: next)
        guard force || new != live || live.sentAt == .distantPast else { return }
        live = new
        live.sentAt = Date()
        sendContext()
        if WCSession.default.isReachable, let message = liveMessage {
            WCSession.default.sendMessage(message, replyHandler: nil) { _ in } // 送不到也没关系，上面的 context 会补上
        }
    }

    private func scheduleLive() {
        liveTask?.cancel()
        liveTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            syncLive()
        }
    }

    private var liveMessage: [String: Any]? {
        WatchWire.pack(live).map { [WatchWire.Key.version: WatchWire.version, WatchWire.Key.live: $0] }
    }

    private func sendContext() {
        guard isWatchReady, var message = liveMessage else { return }
        message[WatchWire.Key.library] = libraryData
        message[WatchWire.Key.received] = received
        try? WCSession.default.updateApplicationContext(message)
    }

    // MARK: - 接收

    private func receive(_ message: [String: Any]) -> [String: Any] {
        guard let context, WatchWire.isReadable(message) else { return [:] }
        if let record = WatchWire.unpack(WatchWorkout.self, from: message[WatchWire.Key.workout]) { receive(record, in: context) }
        if let edits = WatchWire.unpack([WatchEdit].self, from: message[WatchWire.Key.edits]) {
            for edit in edits where mirror.markApplied(edit.id) { apply(edit, in: context) }
            syncLive(force: true)
        }
        if message[WatchWire.Key.refresh] != nil {
            ProgramService.sync(in: context)
            syncLive(force: true)
            push(in: context)
        }
        return liveMessage ?? [:]
    }

    func receive(_ record: WatchWorkout, in context: ModelContext) {
        let id = record.id.uuidString
        if !received.contains(id) {
            // 没写成功就不确认，手表会再发
            do { try WatchImport.save(record, in: context) } catch { return }
            if let share = record.share {
                // 先记下再确认，这中间退出了也不会漏发
                FinishFlow.shared.posts.add(record.id, share)
                send(in: context)
            }
            #if DEBUG
            // 演示数据只在内存里，不能让手表清掉副本
            if DemoData.isEnabled { return AppEvents.refresh(in: context) }
            #endif
            received = (received + [id]).suffix(100)
            UserDefaults.standard.set(received, forKey: Self.receivedKey)
            hasNewReceipt = true
            AppEvents.refresh(in: context)
        } else {
            // 手表没收到上次的确认，再发一遍
            syncLive(force: true)
        }
    }

    private func send(in context: ModelContext) {
        if context === self.context { sendShares() } else { FinishFlow.shared.posts.send(in: context) }
    }

    func apply(_ edit: WatchEdit, in context: ModelContext) {
        let id = edit.workoutID
        guard let workout = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })))?.first, !FinishFlow.shared.isDiscarding(workout) else { return }
        if case .finish(let result) = edit.action {
            finish(workout, result, in: context)
        } else {
            mirror.apply(edit, to: workout, in: context, timer: restTimer)
            if workout.endedAt != nil { AppEvents.refresh(in: context) }
        }
    }

    /// 在手表上结束手机的训练
    private func finish(_ workout: Workout, _ result: WatchEdit.Finish, in context: ModelContext) {
        if let share = result.share { FinishFlow.shared.posts.add(workout.id, share) }
        guard workout.endedAt == nil else {
            // 已在手机上结束，只补心率和热量。手机上选过的以手机为准，没选过的照手表上点的发
            let isOpen = FinishFlow.shared.isFinishing(workout)
            fill(workout, result)
            try? context.save()
            send(in: context)
            return closeSummary(of: workout, if: isOpen)
        }
        if FinishFlow.shared.isFinishing(workout) {
            (workout.calories, workout.averageHeartRate) = (0, 0)
            fill(workout, result)
            send(in: context)
            return closeSummary(of: workout, if: true)
        }
        guard !workout.completedSets.isEmpty else { return FinishFlow.shared.posts.drop(workout.id) }
        let showing = session?.presented === workout
        if showing { session?.presented = nil }
        // 可能是被手表在后台唤醒的，保证写完再挂起
        let background = UIApplication.shared.beginBackgroundTask()
        Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            // 等训练页收起，避免它还在读取即将删除的组
            if showing { try? await Task.sleep(for: .milliseconds(800)) }
            guard workout.modelContext != nil, !workout.isDeleted, workout.endedAt == nil, !FinishFlow.shared.isDiscarding(workout) else { return }
            if SetStopwatch.shared.set?.entry?.workout === workout { SetStopwatch.shared.cancel() }
            restTimer?.stop()
            fill(workout, result)
            WorkoutService.finish(workout, in: context, at: result.endedAt)
            send(in: context)
            // 手表上点了「结束并分享」，手机上不用再问
            let posts = FinishFlow.shared.posts
            if posts.isWaiting(workout.id) || posts.hasPosted(workout.id) { return }
            // 手机上正看着就在总结页里选；没看着的，回来时再打开总结页
            if !showing || UIApplication.shared.applicationState != .active { FinishFlow.shared.finishedElsewhere(workout) }
            if showing { session?.presented = workout }
        }
    }

    /// 总结页开着，照手表上点的发完了，就不用再停在那里
    private func closeSummary(of workout: Workout, if wasOpen: Bool) {
        if wasOpen, !FinishFlow.shared.isFinishing(workout), session?.presented === workout { session?.presented = nil }
    }

    private func fill(_ workout: Workout, _ result: WatchEdit.Finish) {
        if workout.calories == 0 { workout.calories = result.calories.rounded() }
        if workout.averageHeartRate == 0 { workout.averageHeartRate = result.heartRate.rounded() }
        guard !result.healthKitID.isEmpty else { return }
        // 手表已写进健康：删掉手机写的那份，以后也不再写
        if workout.source == "app", !workout.healthKitID.isEmpty { HealthService.shared.remove(healthKitID: workout.healthKitID) }
        workout.source = "watch"
        workout.healthKitID = result.healthKitID
    }

    // MARK: - 在手表上打开

    /// 唤起手表 App 接着练，失败返回 false
    func continueOnWatch() async -> Bool {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        do {
            try await HKHealthStore().startWatchApp(toHandle: configuration)
            return true
        } catch { return false }
    }
}

/// WCSession 的回调都在后台队列，这里转到主线程，并保持先后顺序
private final class WatchLink: NSObject, WCSessionDelegate {
    @MainActor var onState: (() -> Void)?
    @MainActor var onMessage: (([String: Any]) -> [String: Any])?

    private func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { onMain { self.onState?() } }
    func sessionWatchStateDidChange(_ session: WCSession) { onMain { self.onState?() } }
    func sessionReachabilityDidChange(_ session: WCSession) { onMain { self.onState?() } }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    /// 换了一块手表，重新激活
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { onMain { _ = self.onMessage?(message) } }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { onMain { _ = self.onMessage?(userInfo) } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        onMain { replyHandler(self.onMessage?(message) ?? [:]) }
    }
}
