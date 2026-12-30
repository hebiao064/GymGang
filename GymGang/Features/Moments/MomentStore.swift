import Foundation
import Observation

enum MomentTab: String, CaseIterable, Identifiable, Hashable {
    case plaza, friends
    var id: String { rawValue }
    var title: String { self == .plaza ? tr("广场") : tr("朋友") }
}

enum MomentPref {
    // 旧版的 moments.autoPost（练完自动发）不再用，值留着：设置会同步，别的手机上的旧版还认它
    static let defaultScope = "moments.autoScope"  // MomentScope，总结页上先选好分享给谁，默认广场
    static let namedFor = "moments.namedFor"     // String，账号编号。这个账号确认过别人看到的名字，只是还没传上去
    static let agreedFor = "moments.agreedFor"   // String，账号编号。这个账号发第一条动态或评论之前同意过用户协议
    static let tab = "moments.tab"                 // MomentTab，上次看的页
    static var scope: MomentScope { UserDefaults.standard.string(forKey: defaultScope).flatMap(MomentScope.init) == .friends ? .friends : .everyone }
}

/// 同一条动态连着点几下赞：一个一个传，屏幕上只认最后一下。
/// 不然先点的那下的回音晚到，会把后点的盖掉，看着像点了又跳回去。每次登录用新的一个，退出就关掉
@MainActor
final class LatestWins<Value> {
    private var turns: [String: Int] = [:], last: [String: Task<Void, Never>] = [:], saved: [String: Value] = [:]
    private var isClosed = false
    /// 每次点和每次传完都加一，用来看读到的内容是不是旧的
    private(set) var clock = 0
    private var changed: [String: Int] = [:]

    /// fallback：第一下之前的样子，没传成时退回去
    func run(_ id: String, fallback: Value, _ send: @escaping () async throws -> Value, show: @escaping (Value) -> Void, failed: @escaping (Error) -> Void) async {
        let turn = (turns[id] ?? 0) + 1, before = last[id]
        turns[id] = turn
        if before == nil { saved[id] = fallback }
        touch(id)
        let task = Task {
            await before?.value
            // 排队时又点了，这一下不用传了
            guard turns[id] == turn, !isClosed else { return }
            do {
                let value = try await send()
                saved[id] = value
            } catch { if turns[id] == turn, !isClosed { failed(error) } }
            guard turns[id] == turn, !isClosed, let now = saved[id] else { return }
            show(now)
            touch(id)
            (turns[id], last[id], saved[id]) = (nil, nil, nil)
        }
        last[id] = task
        await task.value
    }
    private func touch(_ id: String) {
        clock += 1
        changed[id] = clock
    }

    /// 从那时开始读的内容，这一条已经旧了：读的时候又点过，或者还没传完
    func isStale(_ id: String, since start: Int) -> Bool { last[id] != nil || (changed[id] ?? 0) > start }
    /// 换了账号：排着的不传了，传完的也不再显示
    func close() { isClosed = true }
}

/// 朋友圈的内容。同一条动态只存一份，各页只记 id，赞一下处处都变。
@MainActor @Observable
final class MomentStore {
    static let shared = MomentStore()

    struct Feed: Equatable {
        var ids: [String] = []
        var next: Int?
        var isLoading = false
        /// 从服务器读到过
        var isLoaded = false
        var error: AccountError?
    }

    private(set) var me: MomentMe?
    private(set) var posts: [String: MomentPost] = [:]
    private(set) var feeds: [MomentTab: Feed] = [:]
    private(set) var unread = 0
    /// 刚才的操作没成功，弹一次说明
    var problem: String?
    let outbox = MomentOutbox()
    private var namedFor = UserDefaults.standard.string(forKey: MomentPref.namedFor)
    private var agreedFor = UserDefaults.standard.string(forKey: MomentPref.agreedFor)

    var isSignedIn: Bool { AccountStore.shared.profile != nil }
    private var api: AccountAPI? { AccountStore.shared.signedIn }

    private init() { outbox.published = { [weak self] in self?.published($0) } }

    // MARK: 账号

    /// 登录、退出和启动时调用
    func accountChanged() {
        SharedRoutineStore.shared.accountChanged()
        guard isSignedIn else { return reset() }
        me = AccountFiles.read(MomentMe.self, Self.meFile)
        if me?.profile.id != AccountStore.shared.profile?.id {
            let kept = outbox.items.first?.userID == AccountStore.shared.profile?.id
            if !kept, me != nil { reset() }
            me = nil
        }
        for tab in MomentTab.allCases {
            guard let saved = AccountFiles.read([MomentPost].self, Self.feedFile(tab)), feeds[tab]?.isLoaded != true else { continue }
            keep(saved, since: likes.clock)
            feeds[tab] = Feed(ids: saved.map(\.id))
        }
        Task { await loadMe() }
        FinishFlow.shared.cancelAutomaticPost()
        outbox.send()
    }

    private func reset() {
        (me, posts, feeds, unread) = (nil, [:], [:], 0)
        likes.close()
        likes = .init()
        outbox.clear()
        MomentImage.clearCache()
        FriendsCache.clear()
        ([Self.meFile] + MomentTab.allCases.map(Self.feedFile)).forEach(AccountFiles.delete)
    }

    private static let meFile = "moments-me.json"
    private static func feedFile(_ tab: MomentTab) -> String { "moments-\(tab.rawValue).json" }

    func loadMe() async {
        guard let api, let loaded = try? await api.moments() else { return }
        setMe(loaded)
        // 本机的昵称可能是 Apple 给的真名，用户确认过才带上去
        let nickname = (UserDefaults.standard.string(forKey: Pref.nickname) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !loaded.profile.name.isEmpty { UserDefaults.standard.set(loaded.profile.name, forKey: Pref.nickname) } else if hasName, !nickname.isEmpty { try? await setName(nickname) }
    }
    private func setMe(_ me: MomentMe) {
        (self.me, unread) = (me, me.unread)
        AccountFiles.write(me, Self.meFile)
    }

    /// 别人看得到的名字已经由用户自己定过。没定过的，发第一条之前先问
    var hasName: Bool { me?.profile.name.isEmpty == false || (namedFor != nil && namedFor == AccountStore.shared.profile?.id) }

    /// 发动态和评论之前要同意用户协议，每个账号问一次
    var hasAgreed: Bool { agreedFor != nil && agreedFor == AccountStore.shared.profile?.id }
    func agree() {
        agreedFor = AccountStore.shared.profile?.id
        UserDefaults.standard.set(agreedFor, forKey: MomentPref.agreedFor)
    }

    /// 断网时先记下，联网后再传
    func confirmName(_ name: String) async throws {
        do { try await setName(name) } catch let error as AccountError where ["offline", "server", "not_found", "rate_limited", "internal"].contains(error.code) {
            UserDefaults.standard.set(name, forKey: Pref.nickname)
            namedFor = AccountStore.shared.profile?.id
            UserDefaults.standard.set(namedFor, forKey: MomentPref.namedFor)
        }
    }

    func setName(_ name: String) async throws {
        guard let api else { return }
        setMe(try await api.setMoments(name: name))
        UserDefaults.standard.set(me?.profile.name ?? name, forKey: Pref.nickname)
        for (id, post) in posts where post.author.id == me?.profile.id { posts[id]?.author.name = me?.profile.name ?? "" }
    }
    func setAvatar(_ data: Data?) async throws {
        guard let api else { return }
        guard let data else { return setMe(try await api.setMoments(avatar: .some(nil))) }
        guard let image = await Task.detached(operation: { MomentImage.encode(data, maxPixel: 480) }).value else { throw AccountError.server }
        try await api.uploadMoment(image.data, sha: image.sha)
        MomentImage.store(image.data, image.sha)
        setMe(try await api.setMoments(avatar: .some(image.sha)))
        for (id, post) in posts where post.author.id == me?.profile.id { posts[id]?.author.avatar = image.sha }
    }
    func setLookBack(_ days: Int) async {
        guard let api else { return }
        await attempt { self.setMe(try await api.setMoments(lookBackDays: days)) }
    }

    // MARK: 广场和朋友

    /// 等着发的排在最前面；已经传上去的以服务器为准
    func waiting(_ tab: MomentTab) -> [MomentOutbox.Item] {
        outbox.items.filter { $0.userID == me?.profile.id && !$0.isDeletion && (tab == .friends || $0.scope == .everyone) }.reversed()
    }
    func list(_ tab: MomentTab) -> [MomentPost] {
        let hidden = Set(outbox.items.map(\.postID))
        return (feeds[tab]?.ids ?? []).compactMap { hidden.contains($0) ? nil : posts[$0] }
    }

    func refresh(_ tab: MomentTab) async {
        guard let api, feeds[tab]?.isLoading != true else { return }
        feeds[tab, default: Feed()].isLoading = true
        defer { feeds[tab]?.isLoading = false }
        do {
            let start = likes.clock, page = try await api.feed(tab, before: nil)
            keep(page.posts, since: start)
            feeds[tab]?.ids = page.posts.map(\.id)
            feeds[tab]?.next = page.next
            feeds[tab]?.isLoaded = true
            feeds[tab]?.error = nil
            if let unread = page.unread { self.unread = unread }
            AccountFiles.write(page.posts, Self.feedFile(tab))
        } catch { if !Task.isCancelled, !(error is CancellationError) { feeds[tab]?.error = error as? AccountError ?? .server } }
    }

    func more(_ tab: MomentTab) async {
        guard let api, let before = feeds[tab]?.next, feeds[tab]?.isLoading != true else { return }
        feeds[tab]?.isLoading = true
        defer { feeds[tab]?.isLoading = false }
        let start = likes.clock
        guard let page = try? await api.feed(tab, before: before) else { return }
        keep(page.posts, since: start)
        let known = Set(feeds[tab]?.ids ?? [])
        feeds[tab]?.ids += page.posts.map(\.id).filter { !known.contains($0) }
        feeds[tab]?.next = page.next
    }

    /// 开始读之前记下来，读完交给 keep
    var likesClock: Int { likes.clock }
    /// start：开始读的时候。读的这会儿刚点过赞的，赞还照手机上的，不然点了又跳回去
    func keep(_ list: [MomentPost], since start: Int) {
        for post in list {
            let old = posts[post.id]
            var new = post.keepingDetail(of: old)
            if let old, likes.isStale(post.id, since: start) { new.likes = old.likes }
            posts[post.id] = new
        }
    }

    private func published(_ post: MomentPost) {
        posts[post.id] = post
        for tab in MomentTab.allCases {
            var ids = feeds[tab]?.ids ?? []
            ids.removeAll { $0 == post.id }
            if tab == .friends || (post.scope == .everyone && post.publishesAt == nil) { ids.insert(post.id, at: ids.firstIndex { (posts[$0]?.at ?? 0) <= post.at } ?? ids.count) }
            feeds[tab, default: Feed()].ids = ids
        }
    }

    // MARK: 赞、评论、删除

    func like(_ id: String) async {
        guard let api, let old = posts[id]?.likes, let me = me?.person else { return }
        var new = old
        new.mine.toggle()
        new.count += new.mine ? 1 : -1
        if new.mine { new.names.insert(me, at: 0) } else { new.names.removeAll { $0.id == me.id } }
        posts[id]?.likes = new
        let mine = new.mine
        await likes.run(id, fallback: old) { try await api.like(id, mine) } show: { [weak self] in self?.posts[id]?.likes = $0 } failed: { [weak self] in self?.problem = $0.localizedDescription }
    }
    @ObservationIgnored private var likes = LatestWins<MomentLikes>()

    func comment(_ postID: String, _ text: String, replyTo: MomentComment?) async -> Bool {
        guard let api else { return false }
        return await attempt {
            let comment = try await api.comment(postID, id: UUID().uuidString.lowercased(), text: text, replyTo: replyTo?.id)
            self.posts[postID]?.comments.append(comment)
            self.posts[postID]?.commentCount += 1
        }
    }
    func deleteComment(_ comment: MomentComment, in postID: String) async {
        guard let api else { return }
        await attempt {
            try await api.deleteComment(postID, id: comment.id)
            self.posts[postID]?.comments.removeAll { $0.id == comment.id }
            self.posts[postID]?.commentCount -= 1
        }
    }

    func delete(_ postID: String) {
        guard let id = UUID(uuidString: postID) else { return }
        forget(postID)
        outbox.remove(id)
    }
    /// 写好的或改好的
    func send(_ item: MomentOutbox.Item) { outbox.add(item) }
    private func forget(_ id: String) {
        posts[id] = nil
        for tab in MomentTab.allCases { feeds[tab]?.ids.removeAll { $0 == id } }
    }

    func report(_ target: AccountAPI.Target, reason: String, text: String = "") async -> Bool {
        guard let api else { return false }
        return await attempt { try await api.report(target, reason: reason, text: text) }
    }
    /// 举报后自己先看不到。举报那一页是从这条动态上打开的，关上以后再拿走，不然「收到了」会跟着一起消失
    func dropReported(_ target: AccountAPI.Target) {
        switch target {
        case .post(let id): forget(id)
        case .comment(let id):
            for post in posts.values where post.comments.contains(where: { $0.id == id }) {
                posts[post.id]?.comments.removeAll { $0.id == id }
                posts[post.id]?.commentCount -= 1
            }
        case .person: break
        }
    }

    func reload(_ id: String) async -> Bool {
        guard let api else { return false }
        do {
            let start = likes.clock
            var post = try await api.post(id)
            if let old = posts[id], likes.isStale(id, since: start) { post.likes = old.likes }
            posts[id] = post
            return true
        } catch {
            if (error as? AccountError)?.code == "not_found" { forget(id) }
            return posts[id] != nil
        }
    }

    // MARK: 朋友

    func setPerson(_ id: String, _ settings: MomentSettings) async -> MomentSettings? {
        guard let api else { return nil }
        var result: MomentSettings?
        await attempt { result = try await api.setPerson(id, settings) }
        if settings.blocked { forget(author: id) } else if settings.mutes { hide(id) }
        if let result { if result.blocked { SharedRoutineStore.shared.lost(id) } else if result.mutes { SharedRoutineStore.shared.muted(id) } }
        return result
    }
    func friend(_ id: String, _ action: AccountAPI.FriendAction) async -> MomentPerson.Relation? {
        guard let api else { return nil }
        var result: MomentPerson.Relation?
        await attempt { result = try await api.friend(id, action) }
        if result != nil {
            if action == .remove { SharedRoutineStore.shared.lost(id) } else if action == .accept { Task { await SharedRoutineStore.shared.refreshFriends() } }
            await loadMe()
        }
        return result
    }
    /// 拉黑以后，正开着的页面上也不再有 TA 的动态和评论
    private func forget(author: String) {
        for var post in posts.values {
            if post.author.id == author { forget(post.id); continue }
            let left = post.comments.filter { $0.author.id != author }
            guard left.count < post.comments.count else { continue }
            post.commentCount -= post.comments.count - left.count
            post.comments = left
            posts[post.id] = post
        }
    }
    private func hide(_ person: String) {
        for tab in MomentTab.allCases { feeds[tab]?.ids.removeAll { posts[$0]?.author.id == person } }
    }

    func noticesRead(upTo ms: Int) async {
        guard let api, (try? await api.readNotices(upTo: ms)) != nil else { return }
        unread = 0
        me?.unread = 0
    }

    @discardableResult
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch is CancellationError { return false } catch {
            problem = error.localizedDescription
            return false
        }
    }
}
