import Foundation
import SwiftData

// MARK: - 和服务器交换的内容

struct SyncRemote: Decodable, Sendable {
    var kind: String, id: String, rev: Int
    /// 改动时间，毫秒
    var at: Int64
    /// 为空表示已删除
    var body: String?
}
struct SyncPage: Decodable, Sendable {
    var records: [SyncRemote], next: Int, more: Bool
    /// 同意上传的敏感分类 → 这次同意的编号。关了再开编号会变
    var grants: [String: String]
    /// 云端数据库的编号，从备份恢复后会变
    var instance: String
    /// 云端最新的版本号
    var seq: Int
}
struct SyncChange: Encodable, Sendable { var kind: String, id: String, base: Int, at: Int64, body: String?, blobs: [String] }
struct SyncOutcome: Decodable, Sendable {
    struct Current: Decodable, Sendable { var rev: Int, at: Int64, body: String? }
    var kind: String, id: String, status: String
    var rev: Int? = nil
    var record: Current? = nil
}

protocol SyncCloud: Sendable {
    func pull(since: Int) async throws -> SyncPage
    func push(_ changes: [SyncChange]) async throws -> [SyncOutcome]
    func missing(_ shas: [String]) async throws -> [String]
    func upload(_ data: Data, sha: String, kind: SyncKind) async throws
    /// 云端没有时返回空
    func download(_ sha: String) async throws -> Data?
}

/// 本机记住的同步进度，存成文件。丢了也没关系，下次按第一次同步处理，只合并不删除
struct SyncState: Codable, Equatable, Sendable {
    struct Mark: Codable, Equatable, Sendable {
        /// 云端版本
        var rev: Int
        /// 上次同步完时本机内容的 hash；空字符串表示本机没有这一条
        var hash: String
        /// 那份内容的改动时间
        var at: Int64
        /// 云端恢复过旧备份，要重新核对这一条还在不在、新不新
        var isStale = false
        /// 没登录时从备份里恢复出来的，hash 是刚恢复时的内容，at 算最早。没再动过就以云端为准。
        /// 这里再加内容也要能为空，见下面的 init(from:)
        var isRestored: Bool?
    }
    struct Pending: Codable, Equatable, Sendable { var hash: String, at: Int64 }
    struct Draft: Codable, Equatable, Sendable { var body: String, at: Int64 }

    var userID = ""
    /// 数据库文件的标识。换了数据库还拿旧进度比较，会误以为全都删掉了
    var storeID = ""
    var instance = ""
    var cursor = 0
    var grants: [String: String] = [:]
    var marks: [String: Mark] = [:]
    /// 还没传上去的改动是什么时候发现的，两台设备改了同一条时用来比先后
    var pending: [String: Pending] = [:]
    /// 计划、模板和设置上次同步时的内容。两边都改过时，靠它分清各自改了哪一部分
    var bases: [String: String] = [:]
    var photoHashes: [String: String] = [:]
    var lastSyncedAt: Date?
    /// 当时看不懂或缺图片的记录，过一阵再读一遍
    var skipped: Set<String> = []
    var appVersion = ""
    /// 上次检查云端图片是否齐全的时间
    var checkedAt: Date?
    /// 这次合并前已经备份过，中途断网重来时不用再备份
    var isBackedUp = false
    /// 其他设备上没练完的训练，不写进数据库，等用户决定要不要接着练
    var drafts: [String: Draft] = [:]
    /// 写这份进度的版本，会在没登录时替换数据的同时清掉进度。更早的版本不会，读出来是空的
    var tracksReplace: Bool?
    /// 上次没登录时恢复备份是什么时候
    var restoredAt: Int64?

    var optional: Set<SyncKind> { Set(grants.keys.compactMap(SyncKind.init)) }

    /// 从头合并，保留已算过的照片 hash
    mutating func restart() { self = SyncState(userID: userID, photoHashes: photoHashes) }
    /// 没登录时恢复了备份，这些是刚写好的样子。没有写进版本号，登录后会和云端逐条核对
    mutating func restored(_ records: [SyncRecord], now: Date = Date()) {
        for record in records where ![.prefs, .draft].contains(record.key.kind) && !SyncKind.retired.contains(record.key.kind) {
            let text = record.key.text
            marks[text] = .init(rev: 0, hash: record.hash, at: 0, isStale: true, isRestored: true)
            pending[text] = nil
            if SyncEngine.merged.contains(record.key.kind) { bases[text] = record.body }
        }
        restoredAt = Int64(now.timeIntervalSince1970 * 1000)
    }
    /// 云端恢复过旧备份：全部重新核对，比云端新的补传上去
    mutating func recheckAll() {
        for text in marks.keys { (marks[text]!.rev, marks[text]!.isStale) = (0, true) }
        (cursor, checkedAt, isBackedUp) = (0, nil, false)
    }

    /// 草稿以正在练的那台设备为准，云端的新内容不会改动本机的训练
    mutating func receiveDraft(_ remote: SyncRemote) {
        let text = "\(remote.kind)/\(remote.id)", mark = marks[text]
        let isMine = !(pending[text]?.hash ?? mark?.hash ?? "").isEmpty
        marks[text] = .init(rev: remote.rev, hash: isMine ? remote.body.map { SyncCoding.sha(Data($0.utf8)) } ?? "" : "", at: remote.at)
        drafts[remote.id] = isMine ? nil : remote.body.map { Draft(body: $0, at: remote.at) }
    }
    /// 用户处理过，或那场训练已经练完了：下次同步时把云端的删掉
    mutating func dropDraft(_ id: String) {
        drafts[id] = nil
        marks["\(SyncKind.draft.rawValue)/\(id)"]?.hash = "dropped"
    }
}

extension SyncState {
    /// 旧版本写的文件没有后来加的内容，缺的按空的算，不能整份读不出来。
    /// 有这一项但读不懂的照样报错：当成空的，就会忘了同步到哪里，用云端的旧内容盖掉这台手机上改过的
    init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ old: T) throws -> T { try values.decodeIfPresent(T.self, forKey: key) ?? old }
        (userID, storeID, instance) = (try read(.userID, userID), try read(.storeID, storeID), try read(.instance, instance))
        (cursor, grants, marks) = (try read(.cursor, cursor), try read(.grants, grants), try read(.marks, marks))
        (pending, bases, photoHashes) = (try read(.pending, pending), try read(.bases, bases), try read(.photoHashes, photoHashes))
        (lastSyncedAt, checkedAt) = (try read(.lastSyncedAt, lastSyncedAt), try read(.checkedAt, checkedAt))
        (skipped, appVersion) = (try read(.skipped, skipped), try read(.appVersion, appVersion))
        (isBackedUp, drafts) = (try read(.isBackedUp, isBackedUp), try read(.drafts, drafts))
        (tracksReplace, restoredAt) = (try read(.tracksReplace, tracksReplace), try read(.restoredAt, restoredAt))
    }
}

struct SyncResult: Sendable {
    var received = 0, sent = 0
    /// 收到后写进本机的
    var keys: Set<SyncKey> = []
}

/// 一次完整的同步：找出本机改动 → 拉取并写入云端改动 → 上传本机改动
struct SyncEngine: Sendable {
    let cloud: any SyncCloud
    let container: ModelContainer
    /// 每前进一步就保存，中途断网下次接着来
    var save: @Sendable (SyncState) -> Void = { _ in }
    /// 第一次合并前给本机数据留一份备份
    var backup: @Sendable () throws -> Void = {}
    /// 收到的设置。要先写好再记进度，否则中途断掉就丢了
    var applyPreferences: @Sendable ([String: Data]) async -> Void = { _ in }
    var now: @Sendable () -> Date = { Date() }
    var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    /// 正在把收到的内容写进界面用的上下文，这时的保存不是用户操作
    @MainActor static private(set) var isWriting = false

    /// 一条里有好几样东西、两台都可能改到的，逐项合并
    static let merged: Set<SyncKind> = [.program, .routine]
    private static let batch = 200, batchBytes = 4_000_000, imageBatch = 500, checkInterval: TimeInterval = 7 * 86400

    /// receives 为 false 时只上传：正在训练时不改动本机数据
    func run(_ state: inout SyncState, preferences: [String: Data], receives: Bool = true) async throws -> SyncResult {
        let store = Self.storeID(container)
        if state.storeID != store { state.restart(); state.storeID = store }
        state.tracksReplace = true
        let needsCheck = state.checkedAt.map { abs(now().timeIntervalSince($0)) > Self.checkInterval } ?? true
        if receives, needsCheck || state.appVersion != appVersion {
            if !state.skipped.isEmpty {
                for text in state.skipped { state.marks[text]?.rev = 0 }
                (state.skipped, state.cursor) = ([], 0)
            }
            state.appVersion = appVersion
        }
        var result = SyncResult(), preferences = preferences
        var local = try snapshot(&state, preferences)
        // 旧版本没记模板上次同步时的样子。没动过的，现在的就是
        for (key, record) in local.records where key.kind == .routine && state.bases[key.text] == nil && state.marks[key.text]?.hash == record.hash { state.bases[key.text] = record.body }
        note(local, &state)
        save(state)

        if receives {
            let (records, next) = try await pull(&state)
            let fresh = records.filter { $0.rev > (state.marks["\($0.kind)/\($0.id)"]?.rev ?? 0) }
            if state.cursor == 0, !state.isBackedUp, !fresh.isEmpty, local.records.keys.contains(where: { $0.kind == .workout }) {
                try backup()
                state.isBackedUp = true
                save(state)
            }
            note(local, &state)
            try await receive(fresh, &state, &preferences, &result)
            state.cursor = next
            save(state)
            local = try snapshot(&state, preferences)
            // 那场训练已经练完了，草稿没用了。草稿比练完的更新，说明那台设备又接着练了，不能删
            for (id, draft) in state.drafts where local.records[SyncKey(kind: .workout, id: id)] != nil && state.marks["\(SyncKind.workout.rawValue)/\(id)"].map({ $0.at >= draft.at }) ?? false { state.dropDraft(id) }
            note(local, &state)
        }

        // 上传时发现云端又有新内容，处理完再传一轮
        var isFull = false
        for _ in 0..<3 {
            let conflicts = try await send(local, &state, &result, &isFull)
            guard !conflicts.isEmpty, receives else { break }
            try await receive(conflicts, &state, &preferences, &result)
            local = try snapshot(&state, preferences)
            note(local, &state)
        }
        if needsCheck, receives, !isFull {
            // 云端的图片可能意外丢失，本机有的补传
            let images = local.records.values.filter { $0.image != nil }
            for start in stride(from: 0, to: images.count, by: Self.imageBatch) { try await upload(Array(images[start..<min(start + Self.imageBatch, images.count)]), &isFull) }
            state.checkedAt = now()
        }
        state.lastSyncedAt = now()
        save(state)
        if isFull { throw AccountError(code: "quota_exceeded") }
        return result
    }

    private func pull(_ state: inout SyncState) async throws -> (records: [SyncRemote], next: Int) {
        var records: [SyncRemote] = [], next = state.cursor, more = true
        while more {
            let page = try await cloud.pull(since: next)
            let isRestored = !state.instance.isEmpty && state.instance != page.instance || next > page.seq || state.marks.values.contains { $0.rev > page.seq }
            state.instance = page.instance
            if isRestored {
                state.recheckAll()
                save(state)
                (records, next) = ([], 0)
                continue
            }
            // 关掉的分类云端已经抹掉，本机的留着，只是不再同步；关了又开的，云端是空的，要重新传
            for (name, grant) in state.grants where page.grants[name] != grant {
                if let kind = SyncKind(rawValue: name) { forget(kind, &state) }
                records.removeAll { $0.kind == name }
            }
            state.grants = page.grants
            records += page.records
            (next, more) = (page.next, page.more)
        }
        return (records, next)
    }

    static func storeID(_ container: ModelContainer) -> String {
        guard let url = container.configurations.first?.url, let made = try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date else { return "memory" }
        return "\(made.timeIntervalSince1970)"
    }

    private var milliseconds: Int64 { Int64(now().timeIntervalSince1970 * 1000) }

    private func forget(_ kind: SyncKind, _ state: inout SyncState) {
        let prefix = "\(kind.rawValue)/"
        state.marks = state.marks.filter { !$0.key.hasPrefix(prefix) }
        state.pending = state.pending.filter { !$0.key.hasPrefix(prefix) }
    }

    private func snapshot(_ state: inout SyncState, _ preferences: [String: Data]) throws -> SyncSnapshot {
        var hashes = state.photoHashes
        let result = try Database.read(container) { try SyncSnapshot($0, optional: state.optional, preferences: preferences, photoHashes: &hashes) }
        state.photoHashes = hashes
        return result
    }

    // MARK: 本机改动

    /// 和上次同步时相比变了的：改过或新增的带 record，删掉的 record 为空
    private func changes(_ local: SyncSnapshot, _ state: SyncState) -> [(key: SyncKey, record: SyncRecord?)] {
        var list: [(SyncKey, SyncRecord?)] = local.records.values.filter { record in !SyncKind.retired.contains(record.key.kind) && state.marks[record.key.text].map { $0.hash != record.hash || $0.isStale } ?? true }.map { ($0.key, $0) }
        for (text, mark) in state.marks where !mark.hash.isEmpty {
            guard let key = SyncKey(text), key.kind != .prefs, !SyncKind.retired.contains(key.kind), local.records[key] == nil, !local.unfinished.contains(key) else { continue }
            list.append((key, nil))
        }
        let order = Dictionary(uniqueKeysWithValues: SyncKind.allCases.enumerated().map { ($1, $0) })
        // 先删后增：空间满了时要先腾地方
        return list.sorted { ($0.1 == nil ? 0 : 1, order[$0.0.kind]!, $0.0.id) < ($1.1 == nil ? 0 : 1, order[$1.0.kind]!, $1.0.id) }.map { (key: $0.0, record: $0.1) }
    }

    /// 记下改动时间。内容又变了才更新
    private func note(_ local: SyncSnapshot, _ state: inout SyncState) {
        var pending: [String: SyncState.Pending] = [:]
        for change in changes(local, state) {
            let hash = change.record?.hash ?? "", old = state.pending[change.key.text], mark = state.marks[change.key.text]
            // 上次同步后没改过，只是云端可能没有：时间按原来的算
            let known = mark.flatMap { $0.hash == hash ? $0.at : nil }
            pending[change.key.text] = old?.hash == hash ? old : .init(hash: hash, at: known ?? milliseconds)
        }
        state.pending = pending
    }

    // MARK: 接收

    private func receive(_ records: [SyncRemote], _ state: inout SyncState, _ preferences: inout [String: Data], _ result: inout SyncResult) async throws {
        // 看不懂的分类来自更新版本的 App，跳过
        for r in records where SyncKind(rawValue: r.kind) == nil { state.skipped.insert("\(r.kind)/\(r.id)") }
        let known = records.compactMap { r in SyncKind(rawValue: r.kind).map { Incoming(key: SyncKey(kind: $0, id: r.id), remote: r) } }
        let order = Dictionary(uniqueKeysWithValues: SyncKind.allCases.enumerated().map { ($1, $0) })
        let sorted = known.sorted { (order[$0.key.kind]!, $0.remote.rev) < (order[$1.key.kind]!, $1.remote.rev) }

        for item in sorted where item.key.kind == .prefs { await receivePreferences(item.remote, &state, &preferences) }
        for item in sorted where item.key.kind == .draft { state.receiveDraft(item.remote) }
        let rest = sorted.filter { ![.prefs, .draft].contains($0.key.kind) }
        // 照片多时分批，免得一次占用太多内存
        for start in stride(from: 0, to: rest.count, by: 100) {
            let chunk = Array(rest[start..<min(start + 100, rest.count)])
            let images = try await download(Set(chunk.compactMap { $0.remote.body.flatMap(Self.image) }))
            // 本机没有的在后台新增
            var before = state
            let added = try Database.write(container) { context in
                let writer = SyncWriter(context, keys: chunk.map(\.key), photoHashes: before.photoHashes)
                return try merge(chunk.filter { !writer.exists($0.key) }, before, images, writer)
            }
            added.save(to: &state)
            result.received += added.received
            result.keys.formUnion(added.keys)
            save(state)
            // 本机已有的要改或要删，就在界面用的上下文里做。放在后台改，界面手里还是旧内容，下次保存时会把旧内容写回来
            let changed = chunk.filter { added.marks[$0.key.text] == nil }
            for start in stride(from: 0, to: max(changed.count, 1), by: 25) {
                let part = Array(changed[start..<min(start + 25, changed.count)]), isLast = start + 25 >= changed.count
                before = state
                let merged = try await MainActor.run { [before] in
                    let context = container.mainContext
                    if context.hasChanges { try context.save() }
                    Self.isWriting = true
                    defer { Self.isWriting = false }
                    let writer = SyncWriter(context, keys: part.map(\.key), photoHashes: before.photoHashes)
                    let merged: Merged
                    do {
                        merged = try merge(part, before, images, writer) { if isLast { try writer.resolveDuplicates(in: Set(chunk.map(\.key.kind))) } }
                    } catch {
                        context.rollback()
                        throw error
                    }
                    // 后台新增的训练和记录连着这些对象，重新查询一次才看得到
                    if isLast, added.received > 0 { BackupActions.refetch(context) }
                    return merged
                }
                merged.save(to: &state)
                result.received += merged.received
                result.keys.formUnion(merged.keys)
                save(state)
            }
        }
    }

    private struct Incoming: Sendable { var key: SyncKey, remote: SyncRemote }
    /// 写入一批记录后的新进度
    private struct Merged: Sendable {
        var marks: [String: SyncState.Mark] = [:], bases: [String: String?] = [:], hashes: [String: String] = [:], skipped: Set<String> = [], received = 0, keys: Set<SyncKey> = []
        func save(to state: inout SyncState) {
            state.marks.merge(marks) { $1 }
            for (key, body) in bases { state.bases[key] = body }
            state.photoHashes.merge(hashes) { $1 }
            state.skipped.formUnion(skipped)
        }
    }

    private func merge(_ list: [Incoming], _ state: SyncState, _ images: [String: Data], _ writer: SyncWriter, finally: () throws -> Void = {}) throws -> Merged {
        var result = Merged()
        let time = milliseconds
        for (key, remote) in list.map({ ($0.key, $0.remote) }) {
            let text = key.text
            let (mark, outcome) = Self.merge(key, remote, state, now: time, images: images, writer)
            result.marks[text] = mark
            if Self.merged.contains(key.kind), outcome != .unreadable { result.bases.updateValue(remote.body, forKey: text) }
            if outcome == .written || outcome == .incomplete {
                result.received += 1
                result.keys.insert(key)
            }
            if outcome == .unreadable || outcome == .incomplete { result.skipped.insert(text) }
        }
        try finally()
        try writer.save()
        result.hashes = writer.newPhotoHashes
        return result
    }

    /// incomplete：写入了，但云端缺图片
    private enum Outcome { case kept, written, incomplete, unreadable }

    /// 决定一条云端记录怎么处理，返回新的进度
    private static func merge(_ key: SyncKey, _ remote: SyncRemote, _ state: SyncState, now: Int64, images: [String: Data], _ writer: SyncWriter) -> (SyncState.Mark, Outcome) {
        let mark = state.marks[key.text], pending = state.pending[key.text]
        func done(_ hash: String) -> SyncState.Mark { .init(rev: remote.rev, hash: hash, at: remote.at) }
        // 正在练的那次训练不动
        if writer.isUnfinished(key) { return (done(mark?.hash ?? ""), .kept) }
        let local = writer.current(key), localHash = local?.hash ?? ""
        let changedHere = localHash != (mark?.hash ?? "")

        // 云端恢复成了旧备份，本机这份更新
        let isOlder = mark.map { $0.isStale && $0.at > remote.at } ?? false, isRestored = mark?.isRestored == true
        guard let body = remote.body else {
            // 用备份找回来的也留着。内置动作删掉的只是收藏、备注这些设置，照云端的
            let isFound = isRestored && UUID(uuidString: key.id) != nil
            // 那边删了、这边改过（或从没同步过）：保留，稍后传回去
            if local == nil || changedHere || isOlder || isFound { return (done(""), .kept) }
            writer.remove(key)
            return (done(writer.current(key)?.hash ?? ""), .written)
        }
        let remoteHash = SyncCoding.sha(Data(body.utf8))
        // 恢复备份以后删的，云端那份更早就有了：删掉算数
        if local == nil, isRestored, remote.at <= state.restoredAt ?? 0 { return (done(remoteHash), .kept) }
        if local?.body == body { return (done(localHash), .kept) }
        if local != nil, isOlder, !changedHere { return (done(remoteHash), .kept) }
        // 两边都改过，留后改的；这边删了、那边改过，恢复那边的
        let isFirst = mark == nil && local != nil, bothChanged = mark != nil && changedHere && local != nil
        let isNewerHere = bothChanged && (pending?.hash == localHash ? pending!.at : now) > remote.at
        var merged = body
        if isFirst || bothChanged, let mine = local?.body, let both = combined(key.kind, base: isOlder ? nil : state.bases[key.text], mine: mine, theirs: body, isMineNewer: isNewerHere) {
            merged = both
        } else if isNewerHere {
            return (done(remoteHash), .kept)
        }
        guard let isComplete = writer.apply(key, body: merged, images: images, keepsLocal: isFirst) else {
            // 看不懂的内容不动本机，也不会反过来覆盖云端，等本机这条再改动时才上传
            return (done(localHash), .unreadable)
        }
        // 合并后可能比云端多出内容，记云端的 hash，稍后会把合并结果传上去
        return (done(isFirst || merged != body ? remoteHash : writer.current(key)?.hash ?? ""), isComplete ? .written : .incomplete)
    }

    private static func combined(_ kind: SyncKind, base: String?, mine: String, theirs: String, isMineNewer: Bool) -> String? {
        switch kind {
        case .program: ProgramMerge.merge(base: base, mine: mine, theirs: theirs, isMineNewer: isMineNewer)
        case .routine: RoutineMerge.merge(base: base, mine: mine, theirs: theirs, isMineNewer: isMineNewer)
        default: nil
        }
    }

    /// 逐项比较：只有一边改过的取改过的，两边都改了同一项时取后改的
    private func receivePreferences(_ remote: SyncRemote, _ state: inout SyncState, _ preferences: inout [String: Data]) async {
        typealias Values = SyncBody<[String: Data]>
        let key = "prefs/main", mark = state.marks[key], local = SyncRecord.make(preferences: preferences)
        guard let body = remote.body, let theirs = SyncCoding.decode(Values.self, body)?.row else { return }
        let base = state.bases[key].flatMap { SyncCoding.decode(Values.self, $0)?.row } ?? [:], pending = state.pending[key]
        // 云端恢复成了旧备份，本机这份更新
        let isOlder = mark.map { $0.isStale && $0.at > remote.at } ?? false
        let isNewerHere = isOlder || mark != nil && mark!.hash != local.hash && (pending?.hash == local.hash ? pending!.at : milliseconds) > remote.at
        let changed = theirs.filter { name, value in
            guard let mine = preferences[name], mine != value else { return preferences[name] == nil }
            if mark != nil, !isOlder, let old = base[name] {
                if old == value { return false }
                if old == mine { return true }
            }
            return !isNewerHere
        }
        if !changed.isEmpty {
            preferences.merge(changed) { $1 }
            await applyPreferences(changed)
        }
        state.marks[key] = .init(rev: remote.rev, hash: SyncCoding.sha(Data(body.utf8)), at: remote.at)
        state.bases[key] = body
        save(state)
    }

    private static func image(_ body: String) -> String? {
        struct Image: Decodable { var image: String? }
        return SyncCoding.decode(Image.self, body)?.image
    }

    private func download(_ shas: Set<String>) async throws -> [String: Data] {
        try await withThrowingTaskGroup(of: (String, Data?).self) { group in
            var rest = Array(shas)[...], result: [String: Data] = [:]
            func next() { if let sha = rest.popFirst() { group.addTask { [cloud] in (sha, try await cloud.download(sha)) } } }
            for _ in 0..<4 { next() }
            while let (sha, data) = try await group.next() {
                if let data, SyncCoding.sha(data) == sha { result[sha] = data }
                next()
            }
            return result
        }
    }

    // MARK: 上传

    /// 返回云端已经有新版本的记录
    private func send(_ local: SyncSnapshot, _ state: inout SyncState, _ result: inout SyncResult, _ isFull: inout Bool) async throws -> [SyncRemote] {
        let optional = state.optional
        var rest = changes(local, state).filter { !SyncKind.optional.contains($0.key.kind) || optional.contains($0.key.kind) }[...]
        var conflicts: [SyncRemote] = []
        while !rest.isEmpty {
            var batch: [(key: SyncKey, record: SyncRecord?)] = [], bytes = 0
            while let item = rest.first, batch.count < Self.batch, batch.isEmpty || bytes + (item.record?.body.utf8.count ?? 0) < Self.batchBytes {
                bytes += item.record?.body.utf8.count ?? 0
                batch.append(item)
                rest.removeFirst()
            }
            try await upload(batch.compactMap(\.record), &isFull)
            let changes = batch.map { key, record in
                SyncChange(kind: key.kind.rawValue, id: key.id, base: state.marks[key.text]?.rev ?? 0, at: state.pending[key.text]?.at ?? milliseconds,
                           body: record?.body, blobs: record?.image.map { [$0] } ?? [])
            }
            let outcomes = try await cloud.push(changes)
            let sent = Dictionary(uniqueKeysWithValues: zip(batch, changes).map { ($0.key.text, (record: $0.record, at: $1.at)) })
            for outcome in outcomes {
                let text = "\(outcome.kind)/\(outcome.id)"
                guard let (record, at) = sent[text] else { continue }
                if outcome.status == "ok", let rev = outcome.rev {
                    state.marks[text] = .init(rev: rev, hash: record?.hash ?? "", at: at)
                    state.pending[text] = nil
                    if record == nil || record!.key.kind == .prefs || Self.merged.contains(record!.key.kind) { state.bases[text] = record?.body }
                    if outcome.kind != SyncKind.draft.rawValue { result.sent += 1 }
                } else if let current = outcome.record, outcome.kind == SyncKind.draft.rawValue {
                    state.receiveDraft(.init(kind: outcome.kind, id: outcome.id, rev: current.rev, at: current.at, body: current.body))
                } else if let current = outcome.record {
                    conflicts.append(.init(kind: outcome.kind, id: outcome.id, rev: current.rev, at: current.at, body: current.body))
                } else if outcome.status == "quota_exceeded" { isFull = true }
                // 其余情况（图片还没传上去、刚好在别处关掉了这个分类）留到下次
            }
            save(state)
        }
        return conflicts
    }

    /// 空间满了就不再传图片，其余内容照常
    private func upload(_ records: [SyncRecord], _ isFull: inout Bool) async throws {
        let images = Dictionary(records.compactMap { r in r.image.map { ($0, r.key) } }, uniquingKeysWith: { a, _ in a })
        guard !images.isEmpty, !isFull else { return }
        for sha in try await cloud.missing(Array(images.keys)) {
            guard let key = images[sha], let data = try Database.read(container, { try SyncSnapshot.image(for: key, in: $0) }), SyncCoding.sha(data) == sha else { continue }
            do { try await cloud.upload(data, sha: sha, kind: key.kind) } catch let error as AccountError where error.code == "quota_exceeded" {
                isFull = true
                return
            } catch let error as AccountError where error.code == "kind_disabled" { continue }
        }
    }
}

/// 每台设备打开时都会自动顺延计划，不能整份比先后，否则另一台上练完的那天会变回没练，改过的动作会变回原样
enum ProgramMerge {
    private typealias Row = BackupFile.ProgramRow
    private typealias Day = BackupFile.ProgramDayRow

    /// base 是上次同步时的样子。逐项比较，只有一边改过的取改过的，两边都改了的取后改的
    static func merge(base: String?, mine: String, theirs: String, isMineNewer: Bool) -> String? {
        func read(_ body: String) -> Row? { SyncCoding.decode(SyncBody<Row>.self, body)?.row }
        guard let mine = read(mine), var result = read(theirs) else { return nil }
        let theirs = result, base = base.flatMap(read)
        func pick<T, V: Equatable>(_ path: KeyPath<T, V>, _ mine: T, _ theirs: T, _ base: T?) -> V {
            let (m, t) = (mine[keyPath: path], theirs[keyPath: path])
            guard m != t else { return t }
            if let old = base?[keyPath: path] {
                if old == m { return t }
                if old == t { return m }
            }
            return isMineNewer ? m : t
        }
        (result.name, result.summary, result.startDate) = (pick(\.name, mine, theirs, base), pick(\.summary, mine, theirs, base), pick(\.startDate, mine, theirs, base))
        (result.weeks, result.cycle) = (pick(\.weeks, mine, theirs, base), pick(\.cycle, mine, theirs, base))
        (result.isActive, result.autoPostpone) = (pick(\.isActive, mine, theirs, base), pick(\.autoPostpone, mine, theirs, base))

        func index(_ row: Row?) -> [UUID: Day] { Dictionary((row?.days ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        let mineDays = index(mine), theirDays = index(theirs), oldDays = index(base)
        result.days = pick(\.dayIDs, mine, theirs, base).compactMap { id in
            guard let m = mineDays[id], let t = theirDays[id] else { return mineDays[id] ?? theirDays[id] }
            let old = oldDays[id]
            var day = t
            (day.order, day.week, day.title, day.items) = (pick(\.order, m, t, old), pick(\.week, m, t, old), pick(\.title, m, t, old), pick(\.items, m, t, old))
            if m.status == t.status { (day.date, day.workoutID) = (pick(\.date, m, t, old), pick(\.workoutID, m, t, old)) } else {
                // 没有依据时，练完或跳过的优先于没练的
                let pending = ProgramDay.Status.pending.rawValue
                let usesMine = old == nil && (m.status == pending || t.status == pending) ? t.status == pending : pick(\.status, m, t, old) == m.status
                let from = usesMine ? m : t
                (day.status, day.workoutID, day.date) = (from.status, from.workoutID, from.date)
            }
            return day
        }
        return SyncRecord.make(result).body
    }
}
private extension BackupFile.ProgramRow { var dayIDs: [UUID] { days.map(\.id) } }

/// 复制、拖动一个模板，后面的模板顺序都会变；休息时间一次性换过，每个动作也都变了。
/// 整份比先后的话，会盖掉另一台刚加的动作
enum RoutineMerge {
    private typealias Row = BackupFile.RoutineRow
    private typealias Item = BackupFile.RoutineItemRow

    /// base 是上次同步时的样子。逐项比较，只有一边改过的取改过的，两边都改了的取后改的。
    /// 没有 base 分不清各自改了什么，返回空，整份取后改的
    static func merge(base: String?, mine: String, theirs: String, isMineNewer: Bool) -> String? {
        func read(_ body: String) -> Row? { SyncCoding.decode(SyncBody<Row>.self, body)?.row }
        guard let base = base.flatMap(read), let mine = read(mine), let theirs = read(theirs) else { return nil }
        func pick<V: Equatable>(_ m: V, _ t: V, _ old: V?) -> V { m == t || old == m ? t : old == t || isMineNewer ? m : t }

        // 同一个动作可能排了两次，按第几次出现来对
        func keyed(_ row: Row) -> (order: [String], items: [String: Item]) {
            var count: [String: Int] = [:], order: [String] = [], items: [String: Item] = [:]
            for var item in row.items {
                let name = item.exercise ?? "", key = "\(name)#\(count[name, default: 0])"
                count[name, default: 0] += 1
                item.order = 0
                order.append(key)
                items[key] = item
            }
            return (order, items)
        }
        /// 组数、重量和次数算一项
        func sets(_ item: Item) -> Item {
            var item = item
            (item.restSeconds, item.note, item.supersetID) = (0, "", "")
            return item
        }
        let (m, t, old) = (keyed(mine), keyed(theirs), keyed(base))
        func merged(_ key: String) -> Item? {
            let before = old.items[key]
            guard let a = m.items[key], var b = t.items[key] else {
                // 只剩一边有：是新加的，或者那边删了、这边改过，就留着
                let left = m.items[key] ?? t.items[key]
                return left == before ? nil : left
            }
            // 旧版 App 传上来的没有每组的数，别的数没变就是没动过
            if b.each == nil, let same = [before, a].compactMap({ $0 }).first(where: { var bare = sets($0); bare.each = nil; return bare == sets(b) }) { b.each = same.each }
            var item = pick(sets(a), sets(b), before.map(sets))
            (item.restSeconds, item.note, item.supersetID) = (pick(a.restSeconds, b.restSeconds, before?.restSeconds), pick(a.note, b.note, before?.note), pick(a.supersetID, b.supersetID, before?.supersetID))
            return item
        }
        // 顺序照改过的那边，另一边多出来的跟在它原来的前一个后面
        let first = pick(m.order, t.order, old.order), second = first == m.order ? t.order : m.order
        var order = first, isLast = true
        for (i, key) in second.enumerated().reversed() where !first.contains(key) {
            isLast = isLast && !second[i...].contains(where: first.contains)
            let place = isLast ? nil : second[..<i].last(where: first.contains).flatMap(order.firstIndex)
            order.insert(key, at: isLast ? first.count : place.map { $0 + 1 } ?? 0)
        }
        var result = theirs
        (result.name, result.folder, result.note) = (pick(mine.name, theirs.name, base.name), pick(mine.folder, theirs.folder, base.folder), pick(mine.note, theirs.note, base.note))
        result.order = pick(mine.order, theirs.order, base.order)
        result.items = order.compactMap(merged)
        let supersets = Supersets.normalized(result.items.map(\.supersetID))
        for i in result.items.indices { (result.items[i].order, result.items[i].supersetID) = (i, supersets[i]) }
        return SyncRecord.make(result).body
    }
}

private extension SyncKey {
    init?(_ text: String) {
        guard let slash = text.firstIndex(of: "/"), let kind = SyncKind(rawValue: String(text[..<slash])) else { return nil }
        self.init(kind: kind, id: String(text[text.index(after: slash)...]))
    }
}
