import Foundation

/// 朋友圈的接口，都要登录
extension AccountAPI {
    struct FeedPage: Decodable, Sendable { var posts: [MomentPost], next: Int?, unread: Int? }
    struct NoticePage: Decodable, Sendable { var notices: [MomentNotice], next: Int? }
    struct PersonPage: Decodable, Sendable { var person: MomentPerson, since: Int?, settings: MomentSettings }
    struct FriendList: Decodable, Sendable {
        struct Request: Decodable, Identifiable, Equatable, Sendable { var person: MomentPerson, at: Int; var id: String { person.id } }
        var friends: [MomentFriend], requests: [Request], blocked: [MomentPerson]?
    }
    struct PostBody: Encodable, Sendable {
        var text: String, card: MomentCard?, scope: MomentScope, people: [String], mentions: [String], photos: [MomentPhoto], at: Int
        var delay: Int?
    }
    enum Target: Sendable {
        case post(String), comment(String), person(String)
        var field: [String: String] {
            switch self {
            case .post(let id): ["post": id]
            case .comment(let id): ["comment": id]
            case .person(let id): ["person": id]
            }
        }
    }

    func moments() async throws -> MomentMe { try await get("me") }
    func setMoments(name: String? = nil, avatar: String?? = nil, lookBackDays: Int? = nil) async throws -> MomentMe {
        struct Body: Encodable {
            var name: String?, avatar: String??, lookBackDays: Int?
            enum Keys: String, CodingKey { case name, avatar, lookBackDays }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: Keys.self)
                try c.encodeIfPresent(name, forKey: .name)
                // 写明 null 才是去掉头像
                if let avatar { try c.encode(avatar, forKey: .avatar) }
                try c.encodeIfPresent(lookBackDays, forKey: .lookBackDays)
            }
        }
        return try await put("me", Body(name: name, avatar: avatar, lookBackDays: lookBackDays))
    }

    func feed(_ tab: MomentTab, before: Int?) async throws -> FeedPage { try await get("feed?tab=\(tab.rawValue)" + Self.before(before)) }
    func person(_ id: String) async throws -> PersonPage { try await get("people/\(id)") }
    func posts(of id: String, before: Int?) async throws -> FeedPage { try await get("people/\(id)/posts?limit=20" + Self.before(before)) }
    func setPerson(_ id: String, _ settings: MomentSettings) async throws -> MomentSettings { try await put("people/\(id)/settings", settings) }

    func post(_ id: String) async throws -> MomentPost { try await get("posts/\(id)") }
    func publish(_ id: String, _ body: PostBody) async throws -> MomentPost { try await put("posts/\(id)", body) }
    func deletePost(_ id: String) async throws { _ = try await send("DELETE", "moments/posts/\(id)") }
    func like(_ id: String, _ isOn: Bool) async throws -> MomentLikes {
        struct Reply: Decodable { var likes: MomentLikes }
        let reply: Reply = try decode(try await send(isOn ? "PUT" : "DELETE", "moments/posts/\(id)/like"))
        return reply.likes
    }
    func comment(_ postID: String, id: String, text: String, replyTo: String?) async throws -> MomentComment {
        struct Body: Encodable { var text: String, replyTo: String? }
        return try await put("posts/\(postID)/comments/\(id)", Body(text: text, replyTo: replyTo))
    }
    func deleteComment(_ postID: String, id: String) async throws { _ = try await send("DELETE", "moments/posts/\(postID)/comments/\(id)") }

    func photo(_ postID: String, _ sha: String) async throws -> Data { try await send("GET", "moments/photos/\(postID)/\(sha)") }
    func avatar(_ userID: String, _ sha: String) async throws -> Data { try await send("GET", "moments/avatars/\(userID)/\(sha)") }
    func uploadMoment(_ data: Data, sha: String) async throws { _ = try await send("PUT", "blobs/\(sha)?kind=moment", body: data, type: "application/octet-stream") }

    func notices(before: Int?) async throws -> NoticePage { try await get("notices?limit=30" + Self.before(before)) }
    func readNotices(upTo ms: Int) async throws { _ = try await send("POST", "moments/notices/read", body: try JSONEncoder().encode(["upTo": ms])) }

    func friends() async throws -> FriendList { try await get("friends") }
    func person(code: String) async throws -> MomentPerson {
        struct Reply: Decodable { var person: MomentPerson }
        let reply: Reply = try await get("codes/\(code)")
        return reply.person
    }
    enum FriendAction { case request, accept, remove }
    func friend(_ id: String, _ action: FriendAction) async throws -> MomentPerson.Relation {
        struct Reply: Decodable { var relation: MomentPerson.Relation }
        let reply: Reply = try decode(try await send(action == .request ? "PUT" : action == .accept ? "POST" : "DELETE", "moments/friends/\(id)" + (action == .accept ? "/accept" : "")))
        return reply.relation
    }
    func report(_ target: Target, reason: String, text: String) async throws {
        _ = try await send("POST", "moments/reports", body: try JSONEncoder().encode(target.field.merging(["reason": reason, "text": text]) { $1 }))
    }

    private static func before(_ ms: Int?) -> String { ms.map { "&before=\($0)" } ?? "" }
    private func get<T: Decodable>(_ path: String) async throws -> T { try decode(try await send("GET", "moments/\(path)")) }
    private func put<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T { try await json("PUT", "moments/\(path)", body, as: T.self) }
}
