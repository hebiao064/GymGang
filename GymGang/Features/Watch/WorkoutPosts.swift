import CryptoKit
import Foundation
import SwiftData

/// 每次训练发没发过朋友圈，只记在这台手机上，靠它保证同一次训练只发一次。
/// 手表上点的「结束并分享」也从这里发：训练存好、知道登录的是谁以后才发，内容和手机上点的一样。
@MainActor @Observable
final class WorkoutPosts {
    static let shared = WorkoutPosts()

    /// 已经有结果的训练
    struct Item: Codable, Equatable {
        var id: UUID
        /// 用哪个账号发的，写法见 WatchShare.account。空的是点了「结束」，不发
        var account: String?
    }
    /// 手表上点了「结束并分享」，手机还没发
    struct Waiting: Codable, Equatable {
        var id: UUID
        var share: WatchShare
        var at = Date()
    }
    private struct Saved: Codable {
        var items: [Item] = [], waiting: [Waiting] = []
    }
    enum Account: Equatable {
        /// 刚在后台启动，还没读出来
        case unknown
        case signedOut
        case signedIn(String)
    }

    private(set) var items: [Item]
    private(set) var waiting: [Waiting]
    @ObservationIgnored private let file: String
    // 测试时可以换掉
    @ObservationIgnored var account = { WatchShare.account }

    init(file: String = "workout-posts.json") {
        self.file = file
        let saved = AccountFiles.read(Saved.self, file) ?? Saved()
        (items, waiting) = (saved.items, saved.waiting)
    }

    private func save() { AccountFiles.write(Saved(items: items, waiting: waiting), file) }

    // MARK: 发没发过

    /// 点过「结束」或已经发了，手表上晚到的「结束并分享」不再算
    func isSettled(_ id: UUID) -> Bool { items.contains { $0.id == id } }
    /// 现在登录的账号发过这次训练
    func hasPosted(_ id: UUID) -> Bool {
        guard case .signedIn(let account) = account() else { return false }
        return items.contains { $0.id == id && $0.account == account }
    }
    /// 点了「结束」，不发
    func ended(_ id: UUID) { if !isSettled(id) { settle(id, account: nil) } }
    func posted(_ id: UUID) { if case .signedIn(let account) = account() { settle(id, account: account) } }

    private func settle(_ id: UUID, account: String?) {
        items.removeAll { $0.id == id }
        items = (items + [Item(id: id, account: account)]).suffix(1000)
        waiting.removeAll { $0.id == id }
        save()
    }

    // MARK: 手表上点的

    /// 先记下来。手机这时可能刚被唤醒，还不知道登录没有；没发完就退出了，下次启动接着发
    func add(_ id: UUID, _ share: WatchShare) {
        guard !isSettled(id), !waiting.contains(where: { $0.id == id }) else { return }
        waiting.append(Waiting(id: id, share: share))
        save()
    }
    func isWaiting(_ id: UUID) -> Bool { waiting.contains { $0.id == id } }

    /// 把等着的发出去。可以随时调用
    func send(in context: ModelContext) {
        let account = account()
        guard !waiting.isEmpty, account != .unknown else { return }
        for item in waiting {
            let id = item.id, workout = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == id })).first
            // 点过以后退出登录、换了账号，或者训练已经删了，都不发
            guard account == .signedIn(item.share.account), let scope = MomentScope(rawValue: item.share.scope), scope.isOpen, let workout, item.at > Date().addingTimeInterval(-7 * 86400) else {
                drop(id)
                continue
            }
            let flow = FinishFlow.shared
            if let draft = flow.draft, flow.isFinishing(workout) {
                // 手机上正开着总结页。已经写了字、选了照片的，由手机上决定
                guard draft.text.isEmpty, draft.photos.isEmpty else { drop(id); continue }
                flow.draft?.scope = scope
                flow.complete(workout, in: context, .share)
            } else if let end = workout.endedAt {
                flow.outbox.add(.init(id: id, card: MomentCard(workout, until: end), scope: scope, at: min(end, Date())))
                posted(id)
            }
        }
    }

    func drop(_ id: UUID) {
        guard isWaiting(id) else { return }
        waiting.removeAll { $0.id == id }
        save()
    }
}

extension WatchShare {
    /// 现在登录的是谁
    @MainActor static var account: WorkoutPosts.Account {
        guard let id = AccountStore.shared.profile?.id else { return AccountStore.shared.mayBeSignedIn ? .unknown : .signedOut }
        return .signedIn(digest(id))
    }
    /// 手表只需要认出换没换账号，不用知道是谁
    static func digest(_ userID: String) -> String { SHA256.hash(data: Data(userID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }

    /// 告诉手表能不能分享、发到哪里。没登录、还没定过别人看到的名字，或者没同意过用户协议，都不能。
    /// 协议是后来才问的：以前发过的先照常，等在手机上发下一条时再问
    @MainActor static var current: WatchShare? {
        let key = "watch.share", defaults = UserDefaults.standard
        switch account {
        // 在后台刚启动，先照上次的，不然手表上的按钮会忽然没了
        case .unknown: return defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchShare.self, from: $0) }
        case .signedOut:
            defaults.removeObject(forKey: key)
            return nil
        case .signedIn(let account):
            let isReady = MomentStore.shared.hasName && (MomentStore.shared.hasAgreed || WorkoutPosts.shared.items.contains { $0.account == account })
            let share = isReady ? WatchShare(scope: MomentPref.scope.rawValue, account: account) : nil
            defaults.set(share.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
            return share
        }
    }
}
