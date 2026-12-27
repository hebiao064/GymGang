import AuthenticationServices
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

    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var delayed: Task<Void, Never>?
    @ObservationIgnored private var token = ""

    private init() {}

    private var api: AccountAPI? { AccountConfig.server.map { AccountAPI(server: $0, token: token) } }
    private func connected() throws -> AccountAPI {
        guard let api else { throw AccountError.server }
        return api
    }

    // MARK: 启动

    func start(_ container: ModelContainer) {
        guard self.container == nil, AccountConfig.isAvailable else { return }
        self.container = container
        // 卸载重装后钥匙串里可能还留着旧凭证，没有对应的账号文件就不算登录
        if let saved = AccountFiles.read(AccountProfile.self, AccountFiles.profile), let token = AccountKeychain.read() {
            (profile, self.token) = (saved, token)
            lastSyncedAt = AccountFiles.read(SyncState.self, AccountFiles.sync)?.lastSyncedAt
        } else { AccountKeychain.delete() }

        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in
            // 只关心用户操作产生的保存
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { if !SyncEngine.isWriting { AccountStore.shared.syncSoon() } }
        }
        if profile != nil {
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
        let previous = AccountFiles.read(SyncState.self, AccountFiles.sync)?.userID ?? ""
        if !previous.isEmpty, previous != reply.user.id { awaitingMerge = reply } else { try finish(reply) }
    }

    func resolveMerge(_ accepts: Bool) async throws {
        guard let reply = awaitingMerge else { return }
        awaitingMerge = nil
        if accepts { try finish(reply) } else { try? await AccountAPI(server: connected().server, token: reply.token).signOut(everywhere: false) }
    }

    private func finish(_ reply: AccountAPI.SignIn) throws {
        guard AccountKeychain.write(reply.token) else { throw AccountError(code: "keychain") }
        token = reply.token
        save(reply.user)
        sync()
    }

    private func save(_ profile: AccountProfile) {
        self.profile = profile
        AccountFiles.write(profile, AccountFiles.profile)
    }

    /// 只清登录状态。同步进度留着，同一个账号再登录时能接着来
    private func clear() {
        delayed?.cancel()
        running?.cancel()
        (profile, token, phase) = (nil, "", .idle)
        AccountKeychain.delete()
        AccountFiles.delete(AccountFiles.profile)
    }

    /// 先把没传完的传上去，再退出。本机数据保留
    func signOut(everywhere: Bool) async throws {
        let api = try connected()
        await sync(receives: false).value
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
        await running?.value
    }

    /// 回到前台时同步，刚同步过就不再来一次
    func resume() {
        if phase == .idle, let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < 60 { return }
        sync()
    }

    /// 退到后台时把改动传完
    func suspend() {
        guard profile != nil else { return }
        delayed?.cancel()
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        id = app.beginBackgroundTask { app.endBackgroundTask(id); id = .invalid }
        let work = sync(receives: false)
        Task {
            await work.value
            if id != .invalid { app.endBackgroundTask(id) }
        }
    }

    /// 改动后稍等一会儿再传，连续修改只传一次
    private func syncSoon() {
        guard profile != nil else { return }
        delayed?.cancel()
        delayed = Task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { sync(receives: false) }
        }
    }

    /// 同一时间只跑一个，后来的排队
    @discardableResult
    func sync(receives: Bool = true) -> Task<Void, Never> {
        let previous = running
        let task = Task {
            // 取消时连同前面排着的一起取消
            await withTaskCancellationHandler { await previous?.value } onCancel: { previous?.cancel() }
            if !Task.isCancelled { await perform(receives: receives) }
        }
        running = task
        return task
    }

    private func perform(receives: Bool) async {
        guard let profile, let container, let api else { return }
        phase = .syncing
        do {
            let context = container.mainContext
            if context.hasChanges { try context.save() }
            // 训练中不改动本机数据，免得正在用的内容突然变化
            let receives = receives && context.activeWorkout == nil
            var state = AccountFiles.read(SyncState.self, AccountFiles.sync) ?? SyncState()
            if state.userID != profile.id { state = SyncState(userID: profile.id, photoHashes: state.photoHashes) }
            let optional = Set(profile.optional.compactMap(SyncKind.init)), preferences = SyncPreferences.export(optional: optional)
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
            guard !Task.isCancelled, self.profile != nil else { return phase = .idle }
            if result.received > 0 { ProgramService.sync(in: context) }
            lastSyncedAt = final.lastSyncedAt
            phase = .idle
            if result.sent + result.received > 0 || final.optional != optional, let fresh = try? await api.profile(), self.profile != nil { save(fresh) }
        } catch is CancellationError {
            phase = .idle
        } catch let error as AccountError where error.code == "signed_out" {
            clear()
            phase = .failed(error.localizedDescription)
        } catch {
            phase = .failed(error is AccountError ? error.localizedDescription : tr("同步没有完成，稍后会自动重试。"))
        }
    }

    /// 和「数据备份」里的自动备份放在一起，合并结果不对时可以恢复
    private nonisolated static func backup(_ container: ModelContainer) throws {
        let file = try Database.read(container) { try BackupService.makeFile(from: $0, includesImages: true, preferences: BackupPreferences.export()) }
        _ = try BackupStore.save(file.encoded(), name: tr("自动备份-\(BackupStore.stamp()).json"))
    }
}
