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

/// 做完的一组
struct MomentSet: Codable, Equatable, Sendable {
    /// 自重动作只是另外加的重量，不能让人推出体重；辅助动作是辅助重量
    var weightKg: Double = 0
    var reps = 0, durationSeconds = 0
    var distanceMeters: Double = 0
    var isWarmup = false
}

/// 做过的一个动作。内置动作带编号，自己建的编号为空，只有名称
struct MomentExercise: Codable, Equatable, Sendable {
    var key = "", name = "", equipment = "", mode = ""
    /// 同一个数字的是一个超级组，轮着做的。不是的没有；以前发的动态和旧服务器都没有
    var superset: Int?
    var sets: [MomentSet] = []
}

/// 列表里的一个动作：做了什么，正式几组、热身几组。每组多重、几次要打开那一条才有
struct MomentMove: Codable, Equatable, Sendable {
    var key = "", name = "", equipment = "", mode = ""
    var superset: Int?
    var sets = 0, warmupSets = 0
    /// 卡片上每组一根柱子的高度，热身在前。旧服务器没有
    var bars: [Int]?
}

/// 动态里的训练卡片。只有这些字段会离开手机，体重、心率、位置和备注不在里面。
/// 要加字段，先改 Server/src/moments.ts 和两处隐私说明。
struct MomentCard: Codable, Equatable, Sendable {
    /// 训练和动作都存原名，看的人用自己的语言显示
    var name = ""
    var sets = 0, seconds = 0
    var volumeKg: Double = 0
    var lift = "", liftKey = "", equipment = "", mode = ""
    var weightKg: Double = 0
    var reps = 0
    var isPounds = false
    /// 每个动作的每一组，按训练顺序。以前发的动态没有；列表里的也不带，只用 hasExercises 说有，打开那一条才读
    var exercises: [MomentExercise]?
    var hasExercises: Bool?
    /// 列表带来的动作清单，动作多时只有前面一些；moveCount 是一共几个。旧服务器没有
    var moves: [MomentMove]?
    var moveCount: Int?
    var hasDetail: Bool { exercises != nil || hasExercises == true }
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

    /// 刷新列表时，打开过的那几条留着已经读到的明细
    func keepingDetail(of old: MomentPost?) -> MomentPost {
        guard card?.hasExercises == true, card?.exercises == nil, let exercises = old?.card?.exercises else { return self }
        var post = self
        post.card?.exercises = exercises
        return post
    }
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
