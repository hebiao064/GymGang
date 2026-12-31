import Foundation

struct AccountProfile: Codable, Equatable, Sendable {
    struct Identity: Codable, Equatable, Sendable { var provider: String, subject: String, email: String? }
    var id: String, bytes: Int, optional: [String], identities: [Identity], sessions: Int
    /// 注销前要再用 Apple 确认一次，否则没法撤销授权
    var needsApple: Bool?
}

struct AccountError: LocalizedError, Equatable {
    var code: String
    static let offline = AccountError(code: "offline"), server = AccountError(code: "server")
    var isBlockedWords: Bool { code.hasPrefix("blocked_words") }

    var errorDescription: String? {
        switch code {
        case "offline": tr("连不上服务器，请检查网络后再试。")
        case "signed_out": tr("登录已失效，请重新登录。")
        case "challenge_expired": tr("登录等待太久了，请再试一次。")
        case "invalid_identity": tr("没能确认你的身份，请再试一次。")
        case "provider_unavailable": tr("暂时连不上登录验证服务，请稍后再试。")
        case "identity_in_use": tr("这个账号已经单独登录过本 App，不能再绑定到当前账号。")
        case "provider_already_linked": tr("当前账号已经绑定了另一个同类账号，请先解绑。")
        case "last_identity": tr("这是唯一的登录方式，解绑后就登录不了了。")
        case "quota_exceeded": tr("云端空间已满，新内容暂时没有上传。可以关闭进度照片同步来腾出空间。")
        case "rate_limited": tr("操作太频繁，请过一会儿再试。")
        case "apple_failed": tr("Apple 登录没有完成。请先在系统设置里登录 Apple 账号，再试一次。")
        // 点后面是原因，见服务器的 filter.ts。认不出的原因用最后一句
        case "blocked_words.sexual": tr("里面有色情内容，不能发。改一改再试。")
        case "blocked_words.hate": tr("里面有歧视或仇恨的话，不能发。改一改再试。")
        case "blocked_words.threat": tr("里面有威胁别人的话，不能发。改一改再试。")
        case "blocked_words.illegal": tr("里面像是在说赌博或违禁品买卖，不能发。改一改再试。")
        case "blocked_words.abuse": tr("里面有骂人的话，不能发到大家都看得到的地方。改一改再试。")
        case "blocked_words.ads": tr("里面像是广告或联系方式，不能发到大家都看得到的地方。改一改再试。")
        case _ where isBlockedWords: tr("里面有不能发的词，改一改再发。")
        case "too_many_photos": tr("最多 9 张照片。")
        case "too_many_routines": tr("最多给朋友看 100 个模板。")
        case "too_many_favorites": tr("最多收藏 200 个朋友的模板。")
        case "friends_full": tr("朋友已经加满了。")
        case "not_found": tr("看不到了，可能已经删除。")
        case "has_replies": tr("已经有朋友赞过或评论过，不能改成广场。想公开，请重新发一条。")
        case "banned": tr("因为违反社区规则，你暂时不能发动态和评论。")
        case "keychain": tr("没能在这台手机上保存登录状态，请再试一次。")
        case "unreadable_progress": tr("读不出上次同步到哪里了，先停下没有同步，手机里的数据没有动。退出登录再登录一次，就会重新合并。")
        default: tr("服务器出了点问题，请稍后再试。")
        }
    }
}

/// 和自己的服务器通信
struct AccountAPI: SyncCloud {
    let server: URL
    var token = ""

    /// 不缓存、不存 Cookie，内容不落盘
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    // MARK: 登录

    struct SignIn: Decodable, Sendable { var token: String, isNew: Bool, user: AccountProfile }
    /// Apple / Google 给的登录凭证
    struct Credential: Sendable {
        var provider: String
        var fields: [String: String]
        /// 只有 Apple 第一次登录时有
        var name = ""
    }

    func challenge() async throws -> String {
        struct Reply: Decodable { var nonce: String }
        return try await json("POST", "auth/challenge", [String: String](), as: Reply.self).nonce
    }
    func signIn(_ credential: Credential, device: String) async throws -> SignIn {
        try await json("POST", "auth/\(credential.provider)", credential.fields.merging(["device": device]) { $1 }, as: SignIn.self)
    }
    func profile() async throws -> AccountProfile { try decode(try await send("GET", "me")) }
    func link(_ credential: Credential) async throws -> AccountProfile { try await json("POST", "me/identities/\(credential.provider)", credential.fields, as: AccountProfile.self) }
    func unlink(_ provider: String) async throws -> AccountProfile { try decode(try await send("DELETE", "me/identities/\(provider)")) }
    func setOptional(_ kinds: Set<SyncKind>) async throws -> AccountProfile { try await json("PUT", "me/optional", ["kinds": kinds.map(\.rawValue)], as: AccountProfile.self) }
    func signOut(everywhere: Bool) async throws { _ = try await send("POST", "signout", body: try JSONEncoder().encode(["everywhere": everywhere])) }
    func deleteAccount() async throws { _ = try await send("DELETE", "me") }

    // MARK: 同步

    func pull(since: Int) async throws -> SyncPage { try decode(try await send("GET", "sync?since=\(since)")) }
    func push(_ changes: [SyncChange]) async throws -> [SyncOutcome] {
        struct Reply: Decodable { var results: [SyncOutcome] }
        return try await json("POST", "sync", ["changes": changes], as: Reply.self).results
    }
    func missing(_ shas: [String]) async throws -> [String] {
        struct Reply: Decodable { var missing: [String] }
        return try await json("POST", "blobs/missing", ["shas": shas], as: Reply.self).missing
    }
    func upload(_ data: Data, sha: String, kind: SyncKind) async throws { _ = try await send("PUT", "blobs/\(sha)?kind=\(kind.rawValue)", body: data, type: "application/octet-stream") }
    func download(_ sha: String) async throws -> Data? {
        do { return try await send("GET", "blobs/\(sha)") } catch let error as AccountError where error.code == "not_found" { return nil }
    }

    // MARK: 请求

    func json<T: Decodable>(_ method: String, _ path: String, _ body: some Encodable, as type: T.Type) async throws -> T {
        try decode(try await send(method, path, body: try JSONEncoder().encode(body)))
    }
    func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw AccountError.server }
    }

    func send(_ method: String, _ path: String, body: Data? = nil, type: String = "application/json") async throws -> Data {
        guard let url = URL(string: "v1/\(path)", relativeTo: server.appending(path: "/")) else { throw AccountError.server }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(for: request) } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw AccountError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct Reply: Decodable { struct Detail: Decodable { var code: String, kind: String? }; var error: Detail }
            throw (try? JSONDecoder().decode(Reply.self, from: data)).map { AccountError(code: [$0.error.code, $0.error.kind].compactMap(\.self).joined(separator: ".")) } ?? .server
        }
        return data
    }
}
