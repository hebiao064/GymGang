import Foundation

// 朋友圈里的内容。字段和 Server/src/moments.ts 对应，时间都是毫秒。

enum MomentScope: String, Codable, CaseIterable, Identifiable {
    case everyone = "public", friends, only, except, me = "self"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .everyone: tr("广场")
        case .friends: tr("朋友")
        case .only: tr("部分朋友可见")
        case .except: tr("不给谁看")
        case .me: tr("只有自己")
        }
    }
    var explanation: String {
        switch self {
        case .everyone: tr("所有人都能看到")
        case .friends: tr("只有加了的朋友能看到")
        case .only: tr("选中的朋友能看到")
        case .except: tr("选中的朋友看不到")
        case .me: tr("别人都看不到")
        }
    }
    var symbol: String {
        switch self {
        case .everyone: "globe"
        case .friends: "person.2"
        case .only: "person.crop.circle.badge.checkmark"
        case .except: "person.crop.circle.badge.xmark"
        case .me: "lock"
        }
    }
}

/// 动态里的训练卡片。只有这些字段会离开手机，体重、心率和位置不在里面。
struct MomentCard: Codable, Equatable, Sendable {
    /// 训练和动作都存原名，看的人用自己的语言显示
    var name = ""
    var sets = 0, seconds = 0
    var volumeKg: Double = 0
    var lift = "", liftKey = "", equipment = "", mode = ""
    var weightKg: Double = 0
    var reps = 0
    var isPounds = false
}

struct MomentPerson: Codable, Equatable, Identifiable, Hashable, Sendable {
    enum Relation: String, Codable, Sendable { case me = "self", friend, sent, received, none }
    var id: String, name: String
    var avatar: String?
    var relation = Relation.none
    var shownName: String { name.isEmpty ? tr("没起名字") : name }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.name == b.name && a.avatar == b.avatar && a.relation == b.relation }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(id: String, name: String, avatar: String? = nil, relation: Relation = .none) { (self.id, self.name, self.avatar, self.relation) = (id, name, avatar, relation) }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        avatar = try c.decodeIfPresent(String.self, forKey: .avatar)
        // 点赞和评论里的人不带关系
        relation = try c.decodeIfPresent(Relation.self, forKey: .relation) ?? .none
    }
}

struct MomentPhoto: Codable, Equatable, Hashable, Sendable {
    var sha: String, thumb: String
    var w: Int, h: Int
}

struct MomentComment: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var author: MomentPerson
    var replyTo: MomentPerson?
    var text: String
    var at: Int
    var canDelete = false
}

struct MomentLikes: Codable, Equatable, Sendable {
    var count = 0, mine = false
    var names: [MomentPerson] = []
}

struct MomentPost: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var author: MomentPerson
    var at: Int
    var text: String
    var card: MomentCard?
    var photos: [MomentPhoto]
    var scope: MomentScope
    var people: [String]
    var mentions: [MomentPerson]
    var publishesAt: Int?
    var likes: MomentLikes
    var comments: [MomentComment]
    var commentCount: Int
    var date: Date { Date(ms: at) }
}

struct MomentNotice: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case like, comment, reply, mention, request, accept }
    struct Post: Codable, Equatable, Sendable { var id: String, text: String, thumb: String?, card: MomentCard? }
    var id: String
    var kind: Kind
    var person: MomentPerson
    var post: Post?
    var text: String
    var at: Int
    var isRead: Bool
}

/// 对一个朋友的设置
struct MomentSettings: Codable, Equatable, Sendable {
    /// 不让 TA 看、不看 TA、黑名单
    var hidesMine = false, mutes = false, blocked = false
}

struct MomentMe: Codable, Equatable, Sendable {
    struct Profile: Codable, Equatable, Sendable {
        var id: String, name: String, avatar: String?, code: String
        /// 0 表示全部
        var lookBackDays: Int
    }
    var profile: Profile
    var unread: Int, friends: Int, requests: Int
    var person: MomentPerson { .init(id: profile.id, name: profile.name, avatar: profile.avatar, relation: .me) }
}

struct MomentFriend: Codable, Equatable, Identifiable, Sendable {
    var person: MomentPerson
    var since: Int
    var settings: MomentSettings
    var id: String { person.id }
}

extension Date {
    init(ms: Int) { self.init(timeIntervalSince1970: Double(ms) / 1000) }
    var ms: Int { Int(timeIntervalSince1970 * 1000) }
}

/// 「刚刚」「25 分钟前」「昨天」「12月3日」
func momentAgo(_ date: Date, now: Date = Date()) -> String {
    let seconds = now.timeIntervalSince(date), calendar = Calendar.current
    if seconds < 60 { return tr("刚刚") }
    if seconds < 3600 { return tr("\(Int(seconds / 60)) 分钟前") }
    if calendar.isDate(date, inSameDayAs: now) { return tr("\(Int(seconds / 3600)) 小时前") }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return tr("昨天") }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if days < 7 { return tr("\(days) 天前") }
    return calendar.isDate(date, equalTo: now, toGranularity: .year) ? date.formatted(.dateTime.month().day().locale(.app)) : date.formatted(.dateTime.year().month().day().locale(.app))
}
