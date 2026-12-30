import Foundation
import Observation
import WatchConnectivity
import WidgetKit

/// 手机推来的资料、等待同步的训练和修改，以及它们的本地文件
@MainActor @Observable
final class PhoneStore {
    private(set) var library = WatchLibrary()
    private(set) var hasLibrary = false
    /// 完成但手机还没确认收到的训练
    private(set) var outbox: [WatchWorkout] = []
    /// 手机上进行中的训练
    private(set) var live: WatchLive?
    /// 手机版本更新，这边看不懂它的消息
    private(set) var needsUpdate = false
    /// 对手机训练的修改，手机处理后才移除
    private(set) var edits: [WatchEdit] = []

    /// 刚在手表上结束、手机还没来得及处理的训练
    private var hiddenWorkout: UUID?

    @ObservationIgnored var onLive: (() -> Void)?
    @ObservationIgnored private let link = PhoneLink()
    /// 正在写进健康，等结果出来再发送
    @ObservationIgnored private var holding: Set<UUID> = []
    /// 已交给系统发送的修改
    @ObservationIgnored private var sentEdits: Set<UUID> = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    private static let libraryFile = "library.json", editsFile = "edits.json", liveFile = "live.json"

    var isReachable: Bool { WCSession.default.isReachable }
    var unit: WatchUnit { WatchUnit(library.unit) }
    /// 还没同步到手机、但已经在手表上练完的计划
    var finishedDays: Set<UUID> { Set(outbox.compactMap(\.dayID)) }
    /// 手机上可以接着练的训练
    var phoneWorkout: WatchWorkout? {
        guard let workout = live?.workout, workout.id != hiddenWorkout, !edits.contains(where: { $0.workoutID == workout.id && $0.isFinish }) else { return nil }
        return workout
    }
    /// 手机还没说收到这次训练
    func isWaiting(for id: UUID) -> Bool { outbox.contains { $0.id == id } || edits.contains { $0.workoutID == id && $0.isFinish } }
    func hidePhoneWorkout(_ id: UUID) { hiddenWorkout = id }
    var week: WatchGlance.Week { WatchGlance(trained: library.trained, unsynced: outbox).week(at: Date()) }

    init() {
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        if let saved = LocalFiles.load(WatchLibrary.self, from: Self.libraryFile) {
            use(saved.language)
            library = saved
            hasLibrary = true
        }
        live = LocalFiles.load(WatchLive.self, from: Self.liveFile)
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        edits = (LocalFiles.load([WatchEdit].self, from: Self.editsFile) ?? []).filter { $0.at > weekAgo }
        outbox = LocalFiles.names(in: "outbox").compactMap { LocalFiles.load(WatchWorkout.self, from: $0) }.sorted { $0.startedAt < $1.startedAt }
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        link.onState = { [weak self] in self?.connected() }
        link.onMessage = { [weak self] in self?.receive($0) }
        WCSession.default.delegate = link
        WCSession.default.activate()
    }

    private func connected() {
        guard WCSession.default.activationState == .activated else { return }
        receive(WCSession.default.receivedApplicationContext)
        resend()
        refresh()
    }

    /// 请手机推送最新资料。会在后台唤醒手机 App，所以限制频率。
    func refresh() {
        let stale = Date().timeIntervalSince(lastRefresh) > 300 || !Calendar.current.isDateInToday(lastRefresh)
        guard isReachable, !hasLibrary || stale else { return }
        lastRefresh = Date()
        WCSession.default.sendMessage([WatchWire.Key.version: WatchWire.version, WatchWire.Key.refresh: true]) { reply in
            Task { @MainActor in self.receive(reply) }
        } errorHandler: { _ in
            Task { @MainActor in self.lastRefresh = .distantPast }
        }
    }

    // MARK: - 接收

    private func receive(_ message: [String: Any]) {
        guard !message.isEmpty else { return }
        needsUpdate = !WatchWire.isReadable(message)
        guard !needsUpdate else { return }
        if let received = message[WatchWire.Key.received] as? [String] {
            let done = outbox.filter { received.contains($0.id.uuidString) }
            done.forEach { LocalFiles.remove(Self.file($0.id)) }
            if !done.isEmpty { outbox.removeAll { received.contains($0.id.uuidString) } }
        }
        if let new = WatchWire.unpack(WatchLibrary.self, from: message[WatchWire.Key.library]) {
            hasLibrary = true
            if new != library {
                use(new.language)
                library = new
                LocalFiles.save(new, to: Self.libraryFile)
            }
        }
        if let new = WatchWire.unpack(WatchLive.self, from: message[WatchWire.Key.live]), new.sentAt > live?.sentAt ?? .distantPast {
            live = new
            LocalFiles.save(new, to: Self.liveFile)
            let count = edits.count
            edits.removeAll { new.applied.contains($0.id) }
            if edits.count != count { saveEdits() }
            onLive?()
        }
        updateGlance()
    }

    /// 换成手机上选的语言，表盘组件一起换
    private func use(_ language: String?) {
        guard let language = language.flatMap(AppLanguage.init), language != .current || AppLanguage.defaults.string(forKey: AppLanguage.key) == nil else { return }
        AppLanguage.set(language)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func updateGlance() {
        let glance = WatchGlance(trained: library.trained, unsynced: outbox)
        guard glance != WatchGlance.load() else { return }
        glance.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - 完成的训练

    /// 先存盘。hold 为真时等 release 再发送。
    func keep(_ workout: WatchWorkout, hold: Bool) {
        outbox.removeAll { $0.id == workout.id }
        outbox.append(workout)
        LocalFiles.save(workout, to: Self.file(workout.id))
        if hold {
            holding.insert(workout.id)
            // 健康迟迟没有结果也不能耽误同步
            Task {
                try? await Task.sleep(for: .seconds(30))
                if holding.contains(workout.id) { release(workout.id, healthKitID: "") }
            }
        } else { resend() }
        updateGlance()
    }

    /// 健康写入有了结果，补上标识后发送
    func release(_ id: UUID, healthKitID: String) {
        holding.remove(id)
        if let i = outbox.firstIndex(where: { $0.id == id }) {
            outbox[i].healthKitID = healthKitID
            LocalFiles.save(outbox[i], to: Self.file(id))
        }
        resend()
    }

    private static func file(_ id: UUID) -> String { "outbox/\(id.uuidString).json" }

    /// 把没确认的都送给手机；手机不在旁边就交给系统排队，连上时送达。重复的由手机去重
    func resend() {
        let wc = WCSession.default
        guard wc.activationState == .activated else { return }
        let queued = Set(wc.outstandingUserInfoTransfers.compactMap { $0.userInfo[WatchWire.Key.workoutID] as? String })
        for workout in outbox where !holding.contains(workout.id) && !queued.contains(workout.id.uuidString) {
            guard let data = WatchWire.pack(workout) else { continue }
            let message: [String: Any] = [WatchWire.Key.version: WatchWire.version, WatchWire.Key.workout: data, WatchWire.Key.workoutID: workout.id.uuidString]
            guard wc.isReachable else {
                wc.transferUserInfo(message)
                continue
            }
            // 手机就在旁边：直接送，练完马上能在手机上看到
            wc.sendMessage(message) { reply in
                Task { @MainActor in self.receive(reply) }
            } errorHandler: { _ in
                WCSession.default.transferUserInfo(message)
            }
        }
        flushEdits()
    }

    // MARK: - 修改手机上的训练

    /// 连续转表冠时同一组只保留最后一次改动，稍等一下再发
    func submit(_ action: WatchEdit.Action, for workout: UUID, soon: Bool = false) {
        let edit = WatchEdit(workoutID: workout, at: Date(), action: action)
        if let set = edit.updatedSet { edits.removeAll { $0.updatedSet == set && !sentEdits.contains($0.id) } }
        edits.append(edit)
        flushTask?.cancel()
        guard !soon else {
            saveEdits()
            return flushEdits()
        }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            saveEdits()
            flushEdits()
        }
    }

    private func flushEdits() {
        let wc = WCSession.default
        var pending = edits.filter { !sentEdits.contains($0.id) }
        // 「结束」可能比还在排队的打勾先送达：把没确认的一起带上，手机按顺序处理并去重
        if pending.contains(where: \.isFinish) { pending = edits }
        guard wc.activationState == .activated, !pending.isEmpty, let data = WatchWire.pack(pending) else { return }
        sentEdits.formUnion(pending.map(\.id))
        let message: [String: Any] = [WatchWire.Key.version: WatchWire.version, WatchWire.Key.edits: data]
        guard wc.isReachable else {
            wc.transferUserInfo(message)
            return
        }
        wc.sendMessage(message) { reply in
            Task { @MainActor in self.receive(reply) }
        } errorHandler: { _ in
            // 没送到就改走排队通道，手机连上后一定会收到
            WCSession.default.transferUserInfo(message)
        }
    }

    private func saveEdits() { LocalFiles.save(edits, to: Self.editsFile) }

    #if DEBUG
    func loadDemo(_ library: WatchLibrary, live: WatchLive?) {
        self.library = library
        self.live = live
        hasLibrary = true
        updateGlance()
    }
    #endif
}

/// WCSession 的回调在后台队列，这里转到主线程，并保持先后顺序
private final class PhoneLink: NSObject, WCSessionDelegate {
    @MainActor var onState: (() -> Void)?
    @MainActor var onMessage: (([String: Any]) -> Void)?

    private func onMain(_ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) { onMain { self.onState?() } }
    func sessionReachabilityDidChange(_ session: WCSession) { if session.isReachable { onMain { self.onState?() } } }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { onMain { self.onMessage?(applicationContext) } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { onMain { self.onMessage?(message) } }
}
