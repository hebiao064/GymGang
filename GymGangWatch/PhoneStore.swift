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
    /// 放弃了的，做过几组才有。在手表上留 7 天，点错了能找回来
    private(set) var discarded: [WatchWorkout] = []
    /// 手机上进行中的训练
    private(set) var live: WatchLive?
    /// 手机版本更新，这边看不懂它的消息
    private(set) var needsUpdate = false
    /// 对手机训练的修改，手机处理后才移除
    private(set) var edits: [WatchEdit] = []

    /// 刚在手表上结束、手机还没来得及处理的训练
    private var hiddenWorkout: UUID?

    @ObservationIgnored var onLive: (() -> Void)?
    /// 连上手机了，或者刚才没送到、该再试一次
    @ObservationIgnored var onConnect: (() -> Void)?
    /// 手机不在旁边。断开一小会儿又连上的不算
    private(set) var isOffline = false
    @ObservationIgnored private var offlineTask: Task<Void, Never>?
    /// 最近一次发给手机的、在手表上开始的训练
    @ObservationIgnored private var offered: WatchStart?
    /// 发给手机的训练还没有回话
    @ObservationIgnored private var isOfferPending = false
    @ObservationIgnored private var lastHeard = Date.distantPast
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private let link = PhoneLink()
    /// 正在写进健康，等结果出来再发送
    @ObservationIgnored private var holding: Set<UUID> = []
    /// 已交给系统发送的修改
    @ObservationIgnored private var sentEdits: Set<UUID> = []
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var askTask: Task<Void, Never>?
    private static let libraryFile = "library.json", editsFile = "edits.json", liveFile = "live.json"

    var isReachable: Bool { WCSession.default.isReachable }
    var unit: WatchUnit { WatchUnit(library.unit) }
    /// 手机收得下在手表上开始的训练
    var canStart: Bool { live?.canStart == true }
    /// 练完了、手机还没收到的。跟着手机练、在手表上结束的也算
    var unsynced: [WatchWorkout] {
        guard var workout = live?.workout, edits.contains(where: { $0.workoutID == workout.id && $0.isFinish }) else { return outbox }
        for edit in edits { workout.apply(edit) }
        return outbox + [workout.pruned]
    }
    /// 还没同步到手机、但已经在手表上练完的计划
    var finishedDays: Set<UUID> { Set(unsynced.compactMap(\.dayID)) }
    /// 手机上可以接着练的训练
    var phoneWorkout: WatchWorkout? {
        guard let workout = live?.workout, workout.id != hiddenWorkout, !outbox.contains(where: { $0.id == workout.id }), !edits.contains(where: { $0.workoutID == workout.id && $0.isEnding }) else { return nil }
        return workout
    }
    /// 还有没处理的修改
    func hasEdits(for id: UUID) -> Bool { edits.contains { $0.workoutID == id } }
    /// 手机还没说收到这次训练
    func isWaiting(for id: UUID) -> Bool { outbox.contains { $0.id == id } || edits.contains { $0.workoutID == id && $0.isFinish } }
    func hidePhoneWorkout(_ id: UUID) { hiddenWorkout = id }
    var week: WatchGlance.Week { WatchGlance(trained: library.trained, unsynced: unsynced).week(at: Date()) }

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
        for name in LocalFiles.names(in: "discarded") {
            guard let workout = LocalFiles.load(WatchWorkout.self, from: name) else { continue }
            if workout.endedAt ?? workout.startedAt > weekAgo { discarded.append(workout) } else { LocalFiles.remove(name) }
        }
        discarded.sort { $0.startedAt > $1.startedAt }
        outbox = LocalFiles.names(in: "outbox").compactMap { LocalFiles.load(WatchWorkout.self, from: $0) }.sorted { $0.startedAt < $1.startedAt }
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        link.onState = { [weak self] in self?.stateChanged() }
        link.onMessage = { [weak self] in self?.answered($0) }
        WCSession.default.delegate = link
        WCSession.default.activate()
    }

    private func stateChanged() {
        guard WCSession.default.activationState == .activated else { return }
        offlineTask?.cancel()
        if isReachable { isOffline = false } else {
            offlineTask = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { isOffline = !isReachable }
            }
        }
        receive(WCSession.default.receivedApplicationContext)
        resend()
        refresh()
        if isReachable { onConnect?() }
    }

    /// 请手机推送最新资料。会在后台唤醒手机 App，所以限制频率。
    func refresh() {
        let stale = Date().timeIntervalSince(lastRefresh) > 300 || !Calendar.current.isDateInToday(lastRefresh)
        guard isReachable, !hasLibrary || stale else { return }
        lastRefresh = Date()
        WCSession.default.sendMessage([WatchWire.Key.version: WatchWire.version, WatchWire.Key.refresh: true]) { reply in
            Task { @MainActor in self.answered(reply) }
        } errorHandler: { _ in
            Task { @MainActor in self.lastRefresh = .distantPast }
        }
    }

    /// 手机推不过来的时候，正看着手表就隔几秒去问一次，放下手就停。推得过来时什么也不发
    func keepAsking(_ isActive: Bool) {
        askTask?.cancel()
        askTask = nil
        guard isActive else { return }
        askTask = Task {
            while !Task.isCancelled {
                if live?.mustAsk == true, isReachable {
                    WCSession.default.sendMessage([WatchWire.Key.version: WatchWire.version]) { reply in
                        Task { @MainActor in self.answered(reply) }
                    } errorHandler: { _ in }
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    // MARK: - 有没有回音

    /// 还有等手机答复的
    private var hasUnanswered: Bool { !edits.isEmpty || isOfferPending || outbox.contains { !holding.contains($0.id) } }

    /// 手机关了、走远了，系统可能过好几分钟才知道，这期间发的都石沉大海。
    /// 八秒没有回音就当没连上，隔一会儿再发一遍，直到有回音。重复的由手机去重
    private func waitForReply() {
        guard replyTask == nil else { return }
        replyTask = Task {
            defer { replyTask = nil }
            var wait = 8.0
            while true {
                let since = Date()
                try? await Task.sleep(for: .seconds(wait))
                guard hasUnanswered else { return }
                if lastHeard > since {
                    wait = 8
                    continue
                }
                // 系统已经知道断开了：交给它排队，连上时会送达
                guard isReachable else { return }
                isOffline = true
                sendAgain()
                wait = min(30, wait * 2)
            }
        }
    }

    private func sendAgain() {
        sentEdits = []
        (offered, isOfferPending) = (nil, false)
        resend()
        onConnect?()
    }

    /// 手机有回音了
    private func answered(_ message: [String: Any]) {
        lastHeard = Date()
        let wasOffline = isOffline && isReachable
        if wasOffline { isOffline = false }
        receive(message)
        // 断开时发的可能都没送到
        if wasOffline, hasUnanswered { sendAgain() }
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
            // 手机上另一场刚练完：手表上这场可能刚才没收，让它再发一遍
            if let other = live?.workout?.id, other != offered?.workout.id, new.workout?.id != other { offered = nil }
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
        let glance = WatchGlance(trained: library.trained, unsynced: unsynced)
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

    // MARK: - 放弃了的

    func toss(_ workout: WatchWorkout) {
        discarded.insert(workout, at: 0)
        LocalFiles.save(workout, to: Self.discardedFile(workout.id))
    }

    /// 当成练完的，和点了「结束」一样存好、传给手机。没发出去的「放弃」不再发
    func restore(_ workout: WatchWorkout) {
        edits.removeAll { $0.workoutID == workout.id && $0.action == .discard }
        saveEdits()
        keep(workout, hold: false)
        discarded.removeAll { $0.id == workout.id }
        LocalFiles.remove(Self.discardedFile(workout.id))
    }

    private static func discardedFile(_ id: UUID) -> String { "discarded/\(id.uuidString).json" }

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
                Task { @MainActor in self.answered(reply) }
            } errorHandler: { _ in
                Task { @MainActor in if self.outbox.contains(where: { $0.id == workout.id }) { WCSession.default.transferUserInfo(message) } }
            }
            waitForReply()
        }
        flushEdits()
    }

    // MARK: - 在手表上开始的训练

    /// 手机就在旁边时，把现在的样子整个发过去。手机收下后会在 live 里带回来。
    /// 手机上有另一场没练完的，先不发；没变过的也不再发
    func offer(_ start: WatchStart) {
        guard canStart, isReachable, live?.workout.map({ $0.id == start.workout.id }) ?? true, start != offered, let data = WatchWire.pack(start) else { return }
        (offered, isOfferPending) = (start, true)
        WCSession.default.sendMessage([WatchWire.Key.version: WatchWire.version, WatchWire.Key.started: data]) { reply in
            Task { @MainActor in
                self.isOfferPending = false
                self.answered(reply)
            }
        } errorHandler: { _ in
            Task { @MainActor in
                // 可能手机已经收到、只是没答上来，再发一遍也不会多出一场
                guard self.offered == start else { return }
                self.isOfferPending = false
                try? await Task.sleep(for: .seconds(3))
                guard self.offered == start else { return }
                self.offered = nil
                self.onConnect?()
            }
        }
        waitForReply()
    }
    /// 手机可能已经有这场了
    func wasOffered(_ id: UUID) -> Bool { offered?.workout.id == id || live?.workout?.id == id }

    // MARK: - 修改手机上的训练

    /// 连续转表冠时同一组只保留最后一次改动，稍等一下再发
    func submit(_ action: WatchEdit.Action, for workout: UUID, soon: Bool = false) {
        let edit = WatchEdit(workoutID: workout, at: Date(), action: action)
        if let set = edit.updatedSet { edits.removeAll { $0.updatedSet == set && !sentEdits.contains($0.id) } }
        edits.append(edit)
        if edit.isEnding { updateGlance() }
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
        if pending.contains(where: \.isEnding) { pending = edits }
        guard wc.activationState == .activated, !pending.isEmpty, let data = WatchWire.pack(pending) else { return }
        sentEdits.formUnion(pending.map(\.id))
        let message: [String: Any] = [WatchWire.Key.version: WatchWire.version, WatchWire.Key.edits: data]
        guard wc.isReachable else {
            wc.transferUserInfo(message)
            return
        }
        wc.sendMessage(message) { reply in
            Task { @MainActor in self.answered(reply) }
        } errorHandler: { _ in
            // 没送到就改走排队通道，手机连上后一定会收到。后来又送到了的不用再送
            Task { @MainActor in
                let sent = Set(pending.map(\.id))
                if self.edits.contains(where: { sent.contains($0.id) }) { WCSession.default.transferUserInfo(message) }
            }
        }
        waitForReply()
    }

    private func saveEdits() { LocalFiles.save(edits, to: Self.editsFile) }

    #if DEBUG
    func loadDemo(_ library: WatchLibrary, live: WatchLive?, isOffline: Bool) {
        self.library = library
        self.live = live
        self.isOffline = isOffline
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
    func sessionReachabilityDidChange(_ session: WCSession) { onMain { self.onState?() } }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { onMain { self.onMessage?(applicationContext) } }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { onMain { self.onMessage?(message) } }
}
