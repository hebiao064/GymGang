import AuthenticationServices
import Network
import Observation
import SwiftData
import UIKit

/// 登录状态和自动同步。没登录时什么都不做
@MainActor @Observable
final class AccountStore {
    static let shared = AccountStore()

    enum Phase: Equatable { case idle, syncing, failed(String) }

    private(set) var profile: AccountProfile?
    private(set) var phase = Phase.idle
    private(set) var lastSyncedAt: Date?
    /// 登录成功，但这台手机的数据之前属于另一个账号，等用户决定要不要合并
    private(set) var awaitingMerge: AccountAPI.SignIn?
    /// 其他设备上没练完、已经放了一阵的训练
    private(set) var lostWorkout: LostWorkout?

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var running: Task<Outcome, Never>?
    @ObservationIgnored private var delayed: Task<Void, Never>?
    @ObservationIgnored private var token = ""
    /// 连续失败了几次，传成功后归零
    @ObservationIgnored private var failures = 0
    /// 该拉取云端内容却没拉成（断网，或当时正在训练），下次补上
    @ObservationIgnored private var owesReceive = false
    @ObservationIgnored private var lastAttempt = Date.distantPast
    /// 打开 App 时排上第一次同步的时间
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var isOnline = true

    /// retry：断网之类的，过一阵再试就行；stopped：取消了，或再试也没用
    enum Outcome { case done, retry, stopped }

    /// 平时用 shared，测试里另建一个来模拟重启 App
    init() {}

    /// 登录着，或者还没启动完、暂时不知道
    var mayBeSignedIn: Bool { profile != nil || container == nil && AccountConfig.isAvailable }
    /// 现在没登录，但这台手机的数据和云端同步过
    var isSignedOut: Bool { profile == nil && AccountFiles.exists(AccountFiles.sync) }

    private var api: AccountAPI? { AccountConfig.server.map { AccountAPI(server: $0, token: token) } }
    /// 朋友圈也用同一个登录；没登录时为空
    var signedIn: AccountAPI? { profile == nil ? nil : api }
    private func connected() throws -> AccountAPI {
        guard let api else { throw AccountError.server }
        return api
    }

    // MARK: 启动

    func start(_ container: ModelContainer, syncs: Bool = true) {
        guard self.container == nil, AccountConfig.isAvailable else { return }
        #if DEBUG
        // 换一个开发账号：上次登录的不算
        if let name = UserDefaults.standard.string(forKey: "devLogin"), AccountFiles.read(AccountProfile.self, AccountFiles.profile)?.identities.contains(where: { $0.subject == name }) != true {
            AccountKeychain.delete()
            [AccountFiles.profile, AccountFiles.sync].forEach(AccountFiles.delete)
        }
        #endif
        let saved = AccountFiles.read(AccountProfile.self, AccountFiles.profile)
        // 手机重启后还没解锁过，文件读不出来。不是没登录，等下次再说
        if saved == nil, AccountFiles.exists(AccountFiles.profile), !UIApplication.shared.isProtectedDataAvailable { return }
        self.container = container
        // 卸载重装后钥匙串里可能还留着旧凭证，没有对应的账号文件就不算登录
        if let saved, let token = AccountKeychain.read() {
            // 上次同步的时间等同步开始时一起读，不耽误打开 App
            (profile, self.token) = (saved, token)
        } else { AccountKeychain.delete() }

        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in
            // 只关心用户操作产生的保存
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { if !SyncEngine.isWriting { AccountStore.shared.syncSoon() } }
        }
        Task {
            for await path in NWPathMonitor() { networkChanged(path.status == .satisfied) }
        }
        if profile != nil { MomentStore.shared.accountChanged() }
        if profile != nil, syncs {
            startedAt = Date()
            sync()
            Task { await checkApple() }
        }
        #if DEBUG
        if profile == nil, let name = UserDefaults.standard.string(forKey: "devLogin") { Task { try? await signIn(.init(provider: "dev", fields: ["name": name])) } }
        #endif
    }

    /// 用户可能在系统设置里停用了 Apple 登录
    private func checkApple() async {
        guard let profile, profile.identities.count == 1, let apple = profile.identities.first, apple.provider == "apple" else { return }
        if (try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: apple.subject)) == .revoked { clear() }
    }

    // MARK: 登录和退出

    /// 登录前向服务器要一个一次性随机数
    func challenge() async throws -> String { try await connected().challenge() }

    func signIn(_ credential: AccountAPI.Credential) async throws {
        let reply = try await connected().signIn(credential, device: UIDevice.current.model)
        if !credential.name.isEmpty, (UserDefaults.standard.string(forKey: Pref.nickname) ?? "").isEmpty { UserDefaults.standard.set(String(credential.name.prefix(20)), forKey: Pref.nickname) }
        // 可能正在替换数据，或者上次退出时的同步还没停下，等它们结束再看进度
        _ = await running?.value
        let asks = switch AccountFiles.progress() {
        case .none: false
        case .saved(let state): !state.userID.isEmpty && state.userID != reply.user.id
        // 不知道这些数据是谁的
        case .unreadable: true
        }
        if asks { awaitingMerge = reply } else { try finish(reply) }
    }

    func resolveMerge(_ accepts: Bool) async throws {
        guard let reply = awaitingMerge else { return }
        awaitingMerge = nil
        if accepts { try finish(reply) } else { try? await AccountAPI(server: connected().server, token: reply.token).signOut(everywhere: false) }
    }

    private func finish(_ reply: AccountAPI.SignIn) throws {
        let isReady = switch AccountFiles.progress() {
        case .none: true
        // 旧版本留下的进度，看不出退出后有没有替换过数据，当成替换过
        case .saved(let state): state.tracksReplace != nil || forgetProgress()
        case .unreadable: AccountFiles.setProgressAside()
        }
        guard isReady else { throw AccountError(code: "keychain") }
        guard AccountKeychain.write(reply.token) else { throw AccountError(code: "keychain") }
        token = reply.token
        save(reply.user)
        sync()
        MomentStore.shared.accountChanged()
    }

    private func save(_ profile: AccountProfile) {
        self.profile = profile
        AccountFiles.write(profile, AccountFiles.profile)
    }

    /// 只清登录状态。同步进度留着，同一个账号再登录时能接着来
    private func clear() {
        delayed?.cancel()
        running?.cancel()
        (profile, token, phase, lostWorkout, failures, owesReceive) = (nil, "", .idle, nil, 0, false)
        BackgroundSync.cancel()
        AccountKeychain.delete()
        AccountFiles.delete(AccountFiles.profile)
        MomentStore.shared.accountChanged()
    }

    /// 先把没传完的传上去，再退出。本机数据保留
    func signOut(everywhere: Bool) async throws {
        let api = try connected()
        _ = await sync(receives: false).value
        do { try await api.signOut(everywhere: everywhere) } catch {
            // 只退出这台时，断网也能退；凭证删掉后就用不了了
            if everywhere, (error as? AccountError)?.code != "signed_out" { throw error }
        }
        clear()
    }

    /// 登录时没拿到 Apple 的长期授权的话，要再确认一次才能撤销。补过还是没有就不再拦着
    func deleteAccount() async throws {
        let api = try connected(), fresh = try await api.profile()
        if fresh.needsApple == true { save(try await api.link(AppleSignIn.credential(nonce: api.challenge()))) }
        await stop()
        do { try await api.deleteAccount() } catch {
            sync()
            throw error
        }
        clear()
        AccountFiles.delete(AccountFiles.sync)
        lastSyncedAt = nil
    }

    func link(_ credential: AccountAPI.Credential) async throws { save(try await connected().link(credential)) }
    func unlink(_ provider: String) async throws { save(try await connected().unlink(provider)) }

    func setOptional(_ kind: SyncKind, _ isOn: Bool) async throws {
        var kinds = Set((profile?.optional ?? []).compactMap(SyncKind.init))
        if isOn { kinds.insert(kind) } else { kinds.remove(kind) }
        // 正在传的先停下，免得关掉后还在继续传
        await stop()
        defer { sync() }
        save(try await connected().setOptional(kinds))
    }

    // MARK: 同步

    /// 停下正在跑和排着队的同步，等它们真正结束
    private func stop() async {
        delayed?.cancel()
        running?.cancel()
        _ = await running?.value
    }

    /// 回到前台时同步，刚同步过就不再来一次
    func resume() {
        if phase == .idle, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < 60 { return }
        // 刚打开 App 时也会来一次，那时 start 已经排上了
        if Date().timeIntervalSince(startedAt) < 5 { return }
        sync()
    }

    /// 退到后台时把改动传完。没传完就请系统等有网时再唤醒一次
    func suspend() {
        guard profile != nil else { return }
        delayed?.cancel()
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            if id != .invalid { app.endBackgroundTask(id) }
            id = .invalid
        }
        id = app.beginBackgroundTask {
            BackgroundSync.schedule()
            end()
        }
        let work = sync(receives: false)
        Task {
            if await work.value == .retry { BackgroundSync.schedule() }
            end()
        }
    }

    /// 系统在后台唤醒时调用，此时界面可能没有出现过
    func syncInBackground(_ container: ModelContainer) async -> Outcome {
        start(container, syncs: false)
        return profile == nil ? .done : await sync(receives: false).value
    }
    /// 系统给的后台时间用完了
    func stopInBackground() { running?.cancel() }

    /// 练完马上传，顺便补上训练中没拉取的内容
    func workoutFinished() {
        guard profile != nil else { return }
        sync(receives: owesReceive)
    }

    /// 改动后稍等一会儿再传，连续修改只传一次。训练中每组都会保存，隔一分钟才传一次草稿
    private func syncSoon() {
        guard profile != nil else { return }
        schedule(after: SyncSchedule.quiet, waitsForDraft: true)
    }

    private func schedule(after delay: TimeInterval, waitsForDraft: Bool = false) {
        delayed?.cancel()
        delayed = Task {
            try? await Task.sleep(for: .seconds(delay))
            if waitsForDraft, !Task.isCancelled, container?.mainContext.activeWorkout != nil {
                try? await Task.sleep(for: .seconds(SyncSchedule.draftWait(since: lastAttempt)))
            }
            if !Task.isCancelled { sync(receives: owesReceive) }
        }
    }

    private func networkChanged(_ isOnline: Bool) {
        defer { self.isOnline = isOnline }
        // 刚连上时往往还不稳，稍等一下
        if isOnline, !self.isOnline, failures > 0, profile != nil { schedule(after: 2) }
        if isOnline, !self.isOnline { MomentStore.shared.outbox.send() }
    }

    /// 同一时间只跑一个，后来的排队
    @discardableResult
    func sync(receives: Bool = true) -> Task<Outcome, Never> {
        delayed?.cancel()
        return enqueue { await self.perform(receives: receives) }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Outcome) -> Task<Outcome, Never> {
        let previous = running
        let task = Task {
            // 取消时连同前面排着的一起取消
            _ = await withTaskCancellationHandler { await previous?.value } onCancel: { previous?.cancel() }
            return Task.isCancelled ? .stopped : await work()
        }
        running = task
        return task
    }

    /// 没登录时整份替换本机数据。备份里没有的不是用户删的，所以先清掉同步进度，下次登录时从头合并，不会去删云端的。
    /// 替换完再记下写成了什么样，登录时才分得清哪些是备份里的旧内容、哪些是用户后来改的。
    /// work 抛错时，数据必须还是原样
    func replaceLocally<T: Sendable>(in container: ModelContainer? = nil, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        try await queued {
            let old = AccountFiles.read(SyncState.self, AccountFiles.sync)
            guard self.forgetProgress() else { throw BackupActions.ActionError.safetyCopyFailed }
            let result: T
            do { result = try await work() } catch {
                // 没替换成，数据没变，进度也放回去，退出期间的修改和删除才能接着传。App 中途被杀时分不清写没写成，就让它清着
                if let old { AccountFiles.write(old, AccountFiles.sync) }
                throw error
            }
            // 记不成也没关系，和中途被杀一样，只合并不删除
            if let container, let old, var state = AccountFiles.read(SyncState.self, AccountFiles.sync) {
                (state.grants, state.storeID, state.tracksReplace) = (old.grants, SyncEngine.storeID(container), true)
                if let now = await Self.contents(container, &state) {
                    state.restored(Array(now.values))
                    AccountFiles.write(state, AccountFiles.sync)
                }
            }
            return result
        }
    }

    /// 没登录时用「合并」找回记录。退出期间自己改的、删的照常接着传；找回来的是旧内容，别的手机上有更新的就以那边为准
    func mergeLocally<T: Sendable>(in container: ModelContainer, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        try await queued {
            guard var state = AccountFiles.read(SyncState.self, AccountFiles.sync), state.storeID == SyncEngine.storeID(container), let before = await Self.contents(container, &state) else { return try await work() }
            let result = try await work()
            if let after = await Self.contents(container, &state) {
                // 找回来的，和合并时补了内容的。自己改过还没传的不算，哪怕合并时又补了点
                state.restored(after.values.filter { record in
                    guard let old = before[record.key]?.hash else { return true }
                    return record.hash != old && old == state.marks[record.key.text]?.hash
                })
                AccountFiles.write(state, AccountFiles.sync)
            }
            return result
        }
    }

    /// 本机现在的全部内容
    private static func contents(_ container: ModelContainer, _ state: inout SyncState) async -> [SyncKey: SyncRecord]? {
        if container.mainContext.hasChanges { try? container.mainContext.save() }
        let (optional, old) = (state.optional, state.photoHashes)
        let read = try? await Task.detached(priority: .userInitiated) {
            var hashes = old
            let records = try Database.read(container) { try SyncSnapshot($0, optional: optional, preferences: [:], photoHashes: &hashes).records }
            return (records, hashes)
        }.value
        if let read { state.photoHashes = read.1 }
        return read?.0
    }

    /// 和同步一起排队：做完之前就算登录成功了，也不会开始同步
    private func queued<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = running
        let task = Task {
            _ = await previous?.value
            return try await work()
        }
        // 取消同步时不会连它一起取消
        running = Task {
            _ = await task.result
            return .done
        }
        return try await task.value
    }

    /// 还记得属于哪个账号，换账号登录时照样会问。没写成时返回 false，旧进度还在，不能接着往下做
    private func forgetProgress() -> Bool {
        guard var state = AccountFiles.read(SyncState.self, AccountFiles.sync) else { return true }
        state.restart()
        return AccountFiles.write(state, AccountFiles.sync)
    }

    // MARK: 没练完的训练

    /// 接着练：在这台手机上新建一场，和原来那场互不影响
    func resumeLostWorkout() async -> Workout? {
        guard let lost = lostWorkout, let context = container?.mainContext, context.activeWorkout == nil else { return nil }
        guard let workout = try? lost.restore(in: context) else { return nil }
        AppEvents.workoutStarted(workout, in: context)
        await dropLostWorkout()
        return workout
    }

    /// 云端的草稿也删掉
    func dropLostWorkout() async {
        guard let id = lostWorkout?.id else { return }
        lostWorkout = nil
        // 同步进度由同步任务读写，排队改才不会被盖掉
        _ = await enqueue {
            if var state = AccountFiles.read(SyncState.self, AccountFiles.sync) {
                state.dropDraft(id)
                AccountFiles.write(state, AccountFiles.sync)
            }
            return .done
        }.value
        sync(receives: false)
    }

    private func perform(receives wantsReceive: Bool) async -> Outcome {
        guard let profile, let container, let api else { return .stopped }
        phase = .syncing
        lastAttempt = Date()
        if wantsReceive { owesReceive = true }
        do {
            // 进度文件不小，打开 App 时就要读，放在后台
            let progress = await Task.detached(priority: .userInitiated) { AccountFiles.progress() }.value
            // 读的这一会儿里退出登录了
            try Task.checkCancellation()
            var state = SyncState()
            switch progress {
            case .none: break
            case .saved(let saved): state = saved
            // 当成新手机从头合并，会用云端的旧内容盖掉这台手机上改过的。先停下，数据和文件都不动
            case .unreadable: throw AccountError(code: "unreadable_progress")
            }
            if state.userID != profile.id { state = SyncState(userID: profile.id, photoHashes: state.photoHashes) }
            if lastSyncedAt == nil { lastSyncedAt = state.lastSyncedAt }
            let context = container.mainContext
            if context.hasChanges { try context.save() }
            // 训练中不改动本机数据，免得正在用的内容突然变化
            let receives = wantsReceive && context.activeWorkout == nil
            let optional = Set(profile.optional.compactMap(SyncKind.init)), preferences = SyncPreferences.export(optional: optional), uniformRest = UserDefaults.standard.integer(forKey: Pref.defaultRest)
            let engine = SyncEngine(cloud: api, container: container, save: { AccountFiles.write($0, AccountFiles.sync) }, backup: { try Self.backup(container) },
                                    applyPreferences: { values in await MainActor.run { SyncPreferences.apply(values) } })
            // 中途断网时前面收到的也已经写入，都要更新小组件和手表
            defer { if receives { AppEvents.refresh(in: context) } }
            let work = Task.detached(priority: .utility) { [state] in
                var state = state
                let result = try await engine.run(&state, preferences: preferences, receives: receives)
                return (state, result)
            }
            let (final, result) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled, self.profile != nil else {
                phase = .idle
                return .stopped
            }
            if result.received > 0 { ProgramService.sync(in: context) }
            lastSyncedAt = final.lastSyncedAt
            phase = .idle
            failures = 0
            if receives { owesReceive = false }
            lostWorkout = LostWorkout.find(in: final, context: context)
            BackgroundSync.cancel()
            if result.sent + result.received > 0 || final.optional != optional, let fresh = try? await api.profile(), self.profile != nil { save(fresh) }
            // 换好后马上传上去，其他设备才不会再换一次
            if receives, await RestReset.run(after: .init(keys: result.keys, uniformBefore: uniformRest), in: context) { syncSoon() }
            return .done
        } catch is CancellationError {
            phase = .idle
            return .stopped
        } catch let error as AccountError where error.code == "signed_out" {
            clear()
            phase = .failed(error.localizedDescription)
            return .stopped
        } catch {
            let canRetry = SyncSchedule.canRetry(error)
            phase = .failed(error as? AccountError == .offline ? tr("连不上服务器，记录已存在手机里，联网后会自动上传。") : canRetry ? tr("同步没有完成，稍后会自动重试。") : error.localizedDescription)
            guard canRetry else { return .stopped }
            failures += 1
            schedule(after: SyncSchedule.retry(after: failures))
            return .retry
        }
    }

    /// 和「数据备份」里的自动备份放在一起，合并结果不对时可以恢复
    private nonisolated static func backup(_ container: ModelContainer) throws {
        let file = try Database.read(container) { try BackupService.makeFile(from: $0, includesImages: true, preferences: BackupPreferences.export()) }
        _ = try BackupStore.save(file.encoded(), name: tr("自动备份-\(BackupStore.stamp()).json"))
    }
}
