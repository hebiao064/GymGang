import Foundation
import Observation
import SwiftData

/// 模板和朋友：自己的默认给朋友看，改了自动更新；朋友的可以看、收藏。
/// 单独的接口和文件，不经过同步，也不改本机的模板。旧服务器没有这些接口时 mine 一直是空的，界面上什么都不出现。
@MainActor @Observable
final class SharedRoutineStore {
    static let shared = SharedRoutineStore(files: "routines") { AccountStore.shared.signedIn.flatMap { api in AccountStore.shared.profile.map { ($0.id, api) } } }

    struct Mine: Codable, Equatable {
        var userID: String
        /// 总开关
        var on = true
        /// 单个关掉的
        var hidden: Set<String> = []
        /// 服务器上现在的内容
        var routines: [String: SharedRoutine.Content] = [:]
        /// 这台手机上次和服务器对过的内容。和它一样就是这台没改过，不去盖掉别的设备传的；这里没有的模板不当成删掉了
        var seen: [String: SharedRoutine.Content] = [:]

        mutating func forget(_ id: String) { (routines[id], seen[id]) = (nil, nil) }
    }
    private struct Others: Codable { var userID: String, friends: [SharedRoutine] = [], favorites: [SharedRoutine] = [], gone: [String] = [] }

    private(set) var mine: Mine?
    /// 所有朋友的，新的在前
    private(set) var friends: [SharedRoutine] = []
    private(set) var hasMoreFriends = false
    /// 朋友的这一份：还没拉过、拉到了，还是没连上（显示的是上次的）
    enum Load { case waiting, loaded, failed }
    private(set) var friendsLoad = Load.waiting
    private(set) var favorites: [SharedRoutine] = []
    /// 看不到了、从收藏里拿掉的，说明一次
    private(set) var gone: [String] = []
    private var refused: [String: (content: SharedRoutine.Content, error: AccountError)] = [:]
    /// 正在编辑模板，改完再传，免得朋友看到改了一半的
    @ObservationIgnored var isEditing = false { didSet { if !isEditing, oldValue { updateSoon() } } }

    @ObservationIgnored private let session: () -> (user: String, cloud: any SharedRoutineCloud)?
    @ObservationIgnored let files: [String]
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var copies: [String: [String]]
    @ObservationIgnored private var tail: Task<Void, Never>?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var next: Int?

    init(files name: String, session: @escaping () -> (String, any SharedRoutineCloud)?) {
        files = ["mine", "friends", "copies"].map { "\(name)-\($0).json" }
        self.session = session
        copies = AccountFiles.read([String: [String]].self, files[2]) ?? [:]
    }

    func start(_ container: ModelContainer, observes: Bool = true) {
        guard self.container == nil else { return }
        self.container = container
        guard observes else { return }
        NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] _ in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { if !SyncEngine.isWriting { self?.updateSoon() } }
        }
    }

    /// 登录、退出和启动时调用
    func accountChanged(updates: Bool = true) {
        (mine, friends, favorites, gone, refused, next, hasMoreFriends, friendsLoad) = (nil, [], [], [], [:], nil, false, .waiting)
        // 朋友的东西不留给下一个账号
        guard let user = session()?.user else { return AccountFiles.delete(files[1]) }
        if let saved = AccountFiles.read(Mine.self, files[0]), saved.userID == user { mine = saved }
        if let saved = AccountFiles.read(Others.self, files[1]), saved.userID == user { (friends, favorites, gone) = (saved.friends, saved.favorites, saved.gone) }
        if updates { refresh() }
    }

    /// 回到前台时
    func refresh() {
        guard session() != nil, container != nil else { return }
        Task {
            await update(reload: true)
            await refreshFavorites()
        }
    }

    // MARK: 自己的

    private func key(_ routine: Routine) -> String { routine.id.uuidString.lowercased() }

    /// 空表示不用出现开关：没登录、服务器太旧，或者已经全部关掉
    func isShared(_ routine: Routine) -> Bool? { mine.flatMap { $0.on ? !$0.hidden.contains(key(routine)) : nil } }
    /// 朋友看到的还是旧的，原因
    func problem(_ routine: Routine) -> AccountError? { isShared(routine) == true ? refused[key(routine)]?.error : nil }

    func setSharing(_ on: Bool) async throws {
        try await inOrder {
            let (user, cloud) = try self.signedIn()
            self.take(try await cloud.setSharing(on), user)
        }
        await update()
    }
    func set(_ routine: Routine, shared: Bool) async throws {
        let id = key(routine)
        try await inOrder {
            let (user, cloud) = try self.signedIn()
            try await cloud.setSharing(id, shared)
            guard self.mine?.userID == user else { return }
            if shared { self.mine?.hidden.remove(id) } else {
                self.mine?.hidden.insert(id)
                self.mine?.forget(id)
            }
            self.keepMine()
        }
        if shared { await update() }
    }

    private func updateSoon() {
        guard mine != nil else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, !isEditing { await update() }
        }
    }

    /// 把改过的传上去，删掉的拿掉。没有变化就不联网；reload 时先看服务器上现在怎样
    func update(reload: Bool = false) async {
        try? await inOrder {
            var reload = reload
            // 别的设备刚关掉时，本机记的是旧的，看一眼再来一次
            for _ in 0..<2 { reload = try await self.reconcile(reload); if !reload { break } }
        }
    }

    /// 返回 true 表示本机记的和服务器对不上，要重新看一眼
    private func reconcile(_ reload: Bool) async throws -> Bool {
        guard let (user, cloud) = session(), let container else { return false }
        if reload {
            do { take(try await cloud.myRoutines(), user) } catch let error as AccountError where error.code == "not_found" {
                guard session()?.user == user else { return false }
                // 服务器太旧，没有这个功能：当成朋友没有模板
                (mine, friends, favorites, gone, hasMoreFriends, friendsLoad) = (nil, [], [], [], false, .loaded)
                files.prefix(2).forEach(AccountFiles.delete)
                return false
            }
        }
        guard mine?.userID == user, mine?.on == true, let all = try? container.mainContext.fetch(FetchDescriptor<Routine>()) else { return false }
        defer { keepMine() }
        let local = Dictionary(all.map { (key($0), SharedRoutine.Content($0)) }) { a, _ in a }
        for (id, content) in local where !content.items.isEmpty {
            guard let mine, !mine.hidden.contains(id) else { continue }
            if mine.routines[id] == content {
                self.mine?.seen[id] = content
                refused[id] = nil
                continue
            }
            if refused[id]?.content == content || mine.routines[id] != nil && mine.seen[id] == content { continue }
            do {
                _ = try await cloud.upload(content, id: id)
                guard self.mine?.userID == user, session()?.user == user else { return false }
                self.mine?.routines[id] = content
                self.mine?.seen[id] = content
                refused[id] = nil
            } catch let error as AccountError {
                switch error.code {
                case "not_shared": return true
                // 内容不能发、或者太多了：不反复传，改了再试
                case _ where error.isBlockedWords, "bad_request", "too_many_exercises", "too_many_routines", "too_large", "banned": refused[id] = (content, error)
                default: throw error
                }
            }
        }
        for id in mine?.seen.keys.filter({ local[$0] == nil }) ?? [] {
            if mine?.routines[id] != nil { try await cloud.remove(id) }
            guard mine?.userID == user else { return false }
            mine?.forget(id)
        }
        return false
    }

    private func take(_ loaded: MyRoutines, _ user: String) {
        guard session()?.user == user else { return }
        var new = mine?.userID == user ? mine ?? Mine(userID: user) : Mine(userID: user)
        (new.on, new.hidden) = (loaded.on, Set(loaded.hidden))
        new.routines = Dictionary(loaded.routines.map { ($0.routineID, $0.content) }) { a, _ in a }
        mine = new
        keepMine()
    }
    private func keepMine() { if let mine { AccountFiles.write(mine, files[0]) } }
    private func signedIn() throws -> (user: String, cloud: any SharedRoutineCloud) {
        guard let session = session() else { throw AccountError(code: "signed_out") }
        return session
    }

    /// 一个一个来：刚点了关掉，不能被还没传完的更新又打开
    private func inOrder(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let before = tail
        let task = Task {
            await before?.value
            try await work()
        }
        tail = Task { _ = try? await task.value }
        try await task.value
    }

    // MARK: 朋友的

    /// 打开有「朋友的模板」的页面时
    func loadFriends() async {
        guard let user = session()?.user else { return }
        if mine == nil {
            friendsLoad = .waiting
            await update(reload: true)
            // 换到别的标签时会取消，不算没连上
            if mine == nil, friendsLoad == .waiting, !Task.isCancelled, session()?.user == user { friendsLoad = .failed }
        }
        await refreshFriends()
    }
    func refreshFriends() async {
        guard mine != nil, let (user, cloud) = session() else { return }
        do {
            let page = try await cloud.friendRoutines(before: nil)
            guard session()?.user == user else { return }
            (friends, next, hasMoreFriends, friendsLoad) = (page.routines, page.next, page.next != nil, .loaded)
            keepOthers()
        } catch { if !Task.isCancelled, session()?.user == user { friendsLoad = .failed } }
    }
    func moreFriends() async {
        guard let before = next, let (user, cloud) = session(), let page = try? await cloud.friendRoutines(before: before), session()?.user == user, next == before else { return }
        friends += page.routines.filter { new in !friends.contains { $0.id == new.id } }
        (next, hasMoreFriends) = (page.next, page.next != nil)
    }
    func routines(of person: MomentPerson) async -> [SharedRoutine] {
        guard person.relation == .friend else { return [] }
        if mine == nil { await update(reload: true) }
        guard mine != nil, let cloud = session()?.cloud else { return [] }
        return (try? await cloud.routines(of: person.id)) ?? friends.filter { $0.owner.id == person.id }
    }

    /// 打开时看一眼最新的。断网时用手上的；空表示看不到了
    func reload(_ routine: SharedRoutine) async -> SharedRoutine? {
        guard let (user, cloud) = session() else { return nil }
        do {
            let new = try await cloud.routine(routine.routineID, of: routine.owner.id)
            guard session()?.user == user else { return nil }
            if let i = friends.firstIndex(where: { $0.id == new.id }) { friends[i] = new }
            if let i = favorites.firstIndex(where: { $0.id == new.id }) { favorites[i] = new }
            keepOthers()
            return new
        } catch {
            guard (error as? AccountError)?.code == "not_found" else { return routine }
            drop { $0.id == routine.id }
            return nil
        }
    }

    /// 自己刚删了朋友、拉黑或不看 TA：不等服务器，马上不显示
    func lost(_ person: String) { drop { $0.owner.id == person } }
    /// 不看 TA 的朋友圈：不再列出来，收藏过的还在
    func muted(_ person: String) {
        friends.removeAll { $0.owner.id == person }
        keepOthers()
    }

    // MARK: 收藏

    /// 打开「收藏」时
    func loadFavorites() async {
        if mine == nil { await update(reload: true) }
        await refreshFavorites()
    }

    func isFavorite(_ routine: SharedRoutine) -> Bool { favorites.contains { $0.id == routine.id } }

    func setFavorite(_ routine: SharedRoutine, _ on: Bool) async throws {
        let (user, cloud) = try signedIn()
        do { try await cloud.setFavorite(routine.routineID, of: routine.owner.id, on) } catch let error as AccountError where error.code == "not_found" {
            friends.removeAll { $0.id == routine.id }
            throw error
        }
        guard session()?.user == user else { return }
        favorites.removeAll { $0.id == routine.id }
        if on { favorites.insert(routine, at: 0) }
        keepOthers()
    }

    func refreshFavorites() async {
        guard mine != nil, let (user, cloud) = session(), let list = try? await cloud.favoriteRoutines(), session()?.user == user else { return }
        let lost = favorites.filter { old in !list.contains { $0.id == old.id } }
        favorites = list
        // 也可能是自己在别的设备上取消的，那就不用说
        for routine in lost {
            do { _ = try await cloud.routine(routine.routineID, of: routine.owner.id) } catch let error as AccountError where error.code == "not_found" { gone.append(routine.content.name) } catch {}
        }
        keepOthers()
    }
    func dismissGone() {
        gone = []
        keepOthers()
    }

    private func drop(_ matches: (SharedRoutine) -> Bool) {
        friends.removeAll(where: matches)
        gone += favorites.filter(matches).map(\.content.name)
        favorites.removeAll(where: matches)
        keepOthers()
    }
    private func keepOthers() {
        guard let user = session()?.user else { return }
        AccountFiles.write(Others(userID: user, friends: Array(friends.prefix(30)), favorites: favorites, gone: gone), files[1])
    }

    // MARK: 存成我的

    @discardableResult
    func save(_ routine: SharedRoutine, in context: ModelContext) -> Routine {
        let mine = SharedRoutineLibrary.save(routine, in: context)
        copies[routine.id, default: []].append(mine.id.uuidString)
        AccountFiles.write(copies, files[2])
        return mine
    }

    /// 已经存过的那份。改过名字也认得；从别的设备同步过来的，除了重量都一样也算
    func copy(of routine: SharedRoutine, in routines: [Routine]) -> Routine? {
        let ids = copies[routine.id] ?? []
        if let known = ids.reversed().lazy.compactMap({ id in routines.first { $0.id.uuidString == id } }).first { return known }
        return routines.last { !$0.sortedItems.isEmpty && SharedRoutine.Content($0).plan == routine.content.plan }
    }
}
