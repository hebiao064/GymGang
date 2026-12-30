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
    /// 手表来过消息，说明装了 App。只更新了手机、手表还没跟上时，系统会说手表没装 App：
    /// 什么都推不过去，手表发来的照样能到，也能答复
    @ObservationIgnored private var hasHeard = false
    private var isInUse: Bool { isWatchReady || hasHeard }

    // 测试时也用
    @ObservationIgnored var container: ModelContainer?
    @ObservationIgnored private weak var session: Session?
    @ObservationIgnored private weak var restTimer: RestTimer?
    @ObservationIgnored private let link = WatchLink()
    // 测试时也用
    @ObservationIgnored let mirror = LiveWorkoutMirror()

    @ObservationIgnored private var library: WatchLibrary?
    @ObservationIgnored private var libraryData: Data?
    @ObservationIgnored private var live = WatchLive(sentAt: .distantPast)
    /// 已写进数据库的手表训练，手表据此清除本地副本
    @ObservationIgnored private var received = UserDefaults.standard.stringArray(forKey: WatchBridge.receivedKey) ?? []
    /// 刚写入手表的训练，等资料更新后一起确认，免得手表上的计划和统计来回跳
    @ObservationIgnored private var hasNewReceipt = false
    /// 手表上开始的，因为手机上有另一场还没收
    @ObservationIgnored private var waiting: WatchStart?
    @ObservationIgnored private var libraryTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    /// 手表上点了结束，手机正在收尾
    @ObservationIgnored private var finishTask: Task<Void, Never>?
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
        // 在后台被手表唤醒时没有界面，休息倒计时照样要走
        if restTimer == nil { restTimer = .shared }
        MirroredSession.shared.listen { [weak self] in self?.showOnLockScreen() }
        link.onState = { [weak self] in self?.stateChanged() }
        link.onMessage = { [weak self] message, reply in
            guard let self else { reply?([:]); return }
            answer(message, reply)
        }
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
        guard isInUse, let container, context.container === container else { return }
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
        guard isInUse, let context else { return }
        takeWaiting(in: context)
        let (workout, next, rest) = withObservationTracking {
            // 点了「结束」、正在看总结时，手表也停下来
            let active = context.activeWorkout.flatMap { FinishFlow.shared.isFinishing($0) ? nil : $0 }
            return (active.map { mirror.snapshot(of: $0) }, active.flatMap(mirror.next), restTimer?.current.map { WatchRest(start: $0.start, end: $0.end) })
        } onChange: { [weak self] in
            Task { @MainActor in self?.scheduleLive() }
        }
        if workout == nil { mirror.reset() }
        var new = WatchLive(sentAt: live.sentAt, workout: workout, applied: mirror.applied, canGroup: true, next: next, canStart: true, mustAsk: isWatchReady ? nil : true)
        if workout != nil { new.rest = rest }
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

    /// 进行中的训练、资料和收到了哪些
    private var everything: [String: Any]? {
        guard var message = liveMessage else { return nil }
        message[WatchWire.Key.library] = libraryData
        message[WatchWire.Key.received] = received
        return message
    }

    private func sendContext() {
        guard isWatchReady, let message = everything else { return }
        try? WCSession.default.updateApplicationContext(message)
    }

    // MARK: - 接收

    /// 推得过去时，答复里只有进行中的训练，别的随后推。推不过去时，等刚收到的都写完，把该推的全放进答复
    func answer(_ message: [String: Any], _ reply: (([String: Any]) -> Void)?) {
        if WatchWire.isReadable(message) { hasHeard = true }
        let now = receive(message)
        guard let reply else { return }
        guard !isWatchReady, let context, WatchWire.isReadable(message) else { return reply(now) }
        Task {
            await finishTask?.value
            let isFirst = libraryData == nil
            if isFirst { push(in: context) } else { syncLive() }
            // 只是来问一声的先答，资料有变化下次问时再带
            if isFirst || message.count > 1 { await libraryTask?.value }
            reply(everything ?? now)
        }
    }

    private func receive(_ message: [String: Any]) -> [String: Any] {
        guard let context, WatchWire.isReadable(message) else { return [:] }
        if let record = WatchWire.unpack(WatchWorkout.self, from: message[WatchWire.Key.workout]) { receive(record, in: context) }
        if let start = WatchWire.unpack(WatchStart.self, from: message[WatchWire.Key.started]) {
            begin(start, in: context)
            syncLive(force: true)
        }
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

    // MARK: 在手表上开始的训练

    /// 手机上还没有就建一场同样编号的；已经有了，说明手表没收到回话，补上后来的变化。
    /// 手机上有另一场没练完时先不收，手表照旧自己记着，那场结束后再收
    func begin(_ start: WatchStart, in context: ModelContext) {
        let id = start.workout.id
        guard !received.contains(id.uuidString) else { return }
        if let workout = workout(id, in: context) {
            guard workout.endedAt == nil, !FinishFlow.shared.isFinishing(workout), !FinishFlow.shared.isDiscarding(workout) else { return }
            return mirror.catchUp(start, to: workout, in: context, timer: restTimer)
        }
        waiting = nil
        if let last = context.activeWorkout {
            // 上一场只差在总结页上点「结束」，又没写要发的话：和在手机上开始下一场一样，只保存。正看着总结页的，等选完
            guard FinishFlow.shared.isFinishing(last), !FinishFlow.shared.isInFront(), let draft = FinishFlow.shared.draft, draft.text.isEmpty, draft.photos.isEmpty else {
                waiting = start
                return
            }
            FinishFlow.shared.complete(last, in: context, .save)
            closeSummary(of: last, if: true)
        }
        guard let workout = try? mirror.start(start, in: context, timer: restTimer) else { return }
        WorkoutService.started(workout, in: context)
        showOnLockScreen()
    }

    /// 手机上那场结束了，现在收下手表上的
    func takeWaiting(in context: ModelContext) {
        guard let start = waiting, context.activeWorkout == nil else { return }
        begin(start, in: context)
    }

    /// 手表开始训练时，系统在后台打开手机 App，只有十秒能开锁屏上的实时活动。训练和这个通知谁先到都行
    private func showOnLockScreen() {
        guard MirroredSession.shared.canStartActivity, let workout = context?.activeWorkout, !FinishFlow.shared.isFinishing(workout) else { return }
        LiveActivityController.start(workout, fromWatch: true)
        if let rest = restTimer?.current { LiveActivityController.show(rest) }
    }

    private func workout(_ id: UUID, in context: ModelContext) -> Workout? { (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })))?.first }

    /// 在手表上放弃了
    private func discard(_ workout: Workout, in context: ModelContext) {
        guard workout.endedAt == nil, !FinishFlow.shared.isFinishing(workout) else { return }
        if SetStopwatch.shared.set?.entry?.workout === workout { SetStopwatch.shared.cancel() }
        restTimer?.stop()
        // 训练页开着的，等它收起来再删
        if let session, session.presented === workout { return session.discard(workout) }
        FinishFlow.shared.discard(workout)
        context.delete(workout)
        try? context.save()
        FinishFlow.shared.discarded()
        AppEvents.refresh(in: context)
    }

    // MARK: 在手表上练完的训练

    func receive(_ record: WatchWorkout, in context: ModelContext) {
        let id = record.id.uuidString
        if waiting?.workout.id == record.id { waiting = nil }
        FinishFlow.shared.trash.remove(record.id)
        if !received.contains(id) {
            if let workout = workout(record.id, in: context) {
                // 开始时手机已经收下了，后来没连上：补上后面做的，再照手表的结束
                mirror.merge(record, into: workout, in: context)
                finish(workout, .init(endedAt: record.endedAt ?? record.lastDoneAt ?? Date(), calories: record.calories, heartRate: record.heartRate, healthKitID: record.healthKitID, share: record.share), in: context)
            } else {
                // 没写成功就不确认，手表会再发
                do { try WatchImport.save(record, in: context) } catch { return }
            }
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
        if edit.action == .discard {
            // 放弃以后又在手表上找回来的，练完的那份先到了
            if received.contains(edit.workoutID.uuidString) { return }
            if waiting?.workout.id == edit.workoutID { waiting = nil }
        }
        guard let workout = workout(edit.workoutID, in: context), !FinishFlow.shared.isDiscarding(workout) else { return }
        if case .finish(let result) = edit.action {
            finish(workout, result, in: context)
        } else if edit.action == .discard {
            discard(workout, in: context)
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
        finishTask = Task {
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
    @MainActor var onMessage: (([String: Any], (([String: Any]) -> Void)?) -> Void)?

    private func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { onMain { self.onState?() } }
    func sessionWatchStateDidChange(_ session: WCSession) { onMain { self.onState?() } }
    func sessionReachabilityDidChange(_ session: WCSession) { onMain { self.onState?() } }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    /// 换了一块手表，重新激活
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { onMain { self.onMessage?(message, nil) } }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { onMain { self.onMessage?(userInfo, nil) } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        onMain {
            guard let onMessage = self.onMessage else { return replyHandler([:]) }
            onMessage(message, replyHandler)
        }
    }
}
