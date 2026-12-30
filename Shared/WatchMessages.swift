import Foundation

// 手机与手表之间的消息，以及两端共用的纯逻辑（放在这里才能写单元测试）。
// 兼容约定：字段只增不改，新增的必须是可选类型；含义变了才升 WatchWire.version。
// 对方版本更高时不解析也不确认，发送方会保留数据，等升级后再同步。

// MARK: - 打包

enum WatchWire {
    static let version = 1
    /// applicationContext 单次上限约 65 KB，资料之外还要装进行中的训练和确认列表
    static let limit = 48_000

    enum Key {
        static let version = "v"
        // 手机 → 手表
        static let library = "library"
        static let live = "live"
        static let received = "received"
        // 手表 → 手机
        static let workout = "workout"
        static let workoutID = "workoutID"
        static let edits = "edits"
        /// 手表上开始、还没练完的训练，只发给 WatchLive.canStart 的手机
        static let started = "started"
        static let refresh = "refresh"
    }

    static func pack(_ value: some Encodable) -> Data? {
        guard let json = try? JSONEncoder().encode(value) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }

    static func unpack<T: Decodable>(_ type: T.Type, from data: Any?) -> T? {
        guard let data = data as? Data, let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    static func isReadable(_ message: [String: Any]) -> Bool { (message[Key.version] as? Int ?? 0) <= version }

    /// 一周从周一开始，与 App 一致
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = .app
        c.firstWeekday = 2
        return c
    }
}

// MARK: - 训练数据

/// 与 App 的 TrackingMode 同名同值
enum WatchMode: String {
    case weightReps, bodyweight, assisted, duration, cardio
    var usesReps: Bool { self != .duration && self != .cardio }
}

/// 一组的数值，含义与 App 的 SetEntry 相同：kg、秒、米
struct WatchValues: Codable, Hashable {
    /// normal / warmup / drop / failure
    var kind = "normal"
    var weightKg = 0.0
    var reps = 0
    var seconds = 0
    var meters = 0.0
    var incline = 0.0
    var rpe = 0.0

    var isWarmup: Bool { kind == "warmup" }

    /// 填够了才能打勾
    func isFilled(_ mode: WatchMode) -> Bool {
        switch mode {
        case .weightReps, .bodyweight, .assisted: reps > 0
        case .duration: seconds > 0
        case .cardio: seconds > 0 || meters > 0
        }
    }
}

struct WatchExercise: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var mode: String
    /// 肌群中文名，用于分组
    var muscle: String
    var rest: Int
    /// 以前是置顶备注，现在总是空的；旧版手表要读这一项，不能去掉
    var note = ""
    /// 上次训练的正式组
    var last: [WatchValues] = []
    /// 杠铃动作的杆重（kg），手表据此画杠铃片
    var bar: Double?
    /// 加减一下变多少，按 WatchLibrary.unit。空的是通用的 5 磅 / 2.5 公斤
    var step: Double?
    var id: String { key }
    var displayName: String { trName(name) }
}

/// 可以直接开始的一次训练：个人模板，或计划里的一天
struct WatchPlan: Codable, Hashable, Identifiable {
    struct Item: Codable, Hashable {
        var key: String
        /// weightKg 为 0 表示沿用上次
        var sets: [WatchValues]
        var rest: Int
        var note = ""
        var superset = ""
    }
    var id: UUID
    var name: String
    var subtitle = ""
    /// 计划安排的日期；模板为空
    var date: Date?
    var items: [Item]
    var displayName: String { trName(name) }
}

struct WatchDay: Codable, Hashable {
    /// 当天零点
    var date: Date
    var minutes: Int
    var volumeKg = 0.0
}

/// 「结束并分享」发到哪里。由手机告诉手表，点了以后原样带回来
struct WatchShare: Codable, Hashable {
    /// 与 App 的 MomentScope 同名同值，只会是 public 或 friends
    var scope: String
    /// 账号编号的摘要，手机据此认出点过以后有没有换账号
    var account: String

    var explanation: String { scope == "friends" ? tr("发给朋友") : tr("发到广场，所有人都能看到") }
}

/// 手机推给手表的资料
struct WatchLibrary: Codable, Equatable {
    var unit = "kg"
    var autoRest = true
    var bodyWeightKg = 0.0
    var exercises: [WatchExercise] = []
    /// 最近练过的动作，从近到远
    var recentKeys: [String] = []
    var routines: [WatchPlan] = []
    /// 启用中的计划里还没练的日子（一周内）
    var planDays: [WatchPlan] = []
    var autoPostpone = true
    /// 近两周有训练的日子
    var trained: [WatchDay] = []
    var intervals: [WatchInterval] = []
    /// 健身房没有的片，写法见 PlateRack
    var missingPlates: String?
    /// 手机上选的界面语言，手表跟着换
    var language: String?
    /// 练完能分享到哪里。手机没登录时为空，手表上只有「结束」
    var share: WatchShare?

    func exercise(_ key: String) -> WatchExercise? { exercises.first { $0.key == key } }

    /// 今天该练的。手机还没打开过、错过的训练没来得及顺延时，取最早错过的那次。
    func todayPlans(at now: Date, finished: Set<UUID> = []) -> [WatchPlan] {
        let calendar = WatchWire.calendar
        let pending = planDays.filter { $0.date != nil && !finished.contains($0.id) }
        let due = pending.filter { calendar.isDate($0.date!, inSameDayAs: now) }
        guard due.isEmpty, autoPostpone else { return due }
        let today = calendar.startOfDay(for: now)
        return pending.filter { $0.date! < today }.min { $0.date! < $1.date! }.map { [$0] } ?? []
    }

    /// 打包并保证不超过上限：先去掉不常用的动作，再从末尾减少模板
    func packed(limit: Int = WatchWire.limit) -> Data? {
        var copy = self
        while let data = WatchWire.pack(copy) {
            if data.count <= limit { return data }
            guard copy.trim() else { return nil }
        }
        return nil
    }

    private mutating func trim() -> Bool {
        let used = Set((routines + planDays).flatMap(\.items).map(\.key))
        let before = exercises.count
        exercises.removeAll { !used.contains($0.key) && !recentKeys.contains($0.key) }
        if exercises.count < before { return true }
        guard !routines.isEmpty else { return false }
        routines.removeLast(max(1, routines.count / 5))
        return true
    }
}

struct WatchSet: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var values = WatchValues()
    var isDone = false
    var doneAt: Date?
    /// 最近一次改动（打勾、取消或改数值）的时刻
    var changedAt: Date?

    /// 两端都改过同一组时，新的为准
    var stamp: Date { max(changedAt ?? .distantPast, doneAt ?? .distantPast) }
}

/// 一个动作几组，热身组分开数
struct SetCount: Codable, Hashable {
    var work = 0, warmup = 0
    init(work: Int = 0, warmup: Int = 0) { (self.work, self.warmup) = (work, warmup) }
    init(_ isWarmup: [Bool]) { self.init(work: isWarmup.count { !$0 }, warmup: isWarmup.count { $0 }) }
}

struct WatchEntry: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var key: String
    var name: String
    var mode: String
    var rest: Int
    var note = ""
    /// 相同且非空的动作组成超级组
    var superset = ""
    /// 组成超级组以前自己休息多久，拆开时还原。计划里本来就是超级组的没有
    var ownRest: Int?
    var sets: [WatchSet]
    var isSkipped = false
    /// 从模板开始时几组、结束时一共几组（算上没做的）。手机上问要不要更新模板时用；自己加的动作没有 began
    var began: SetCount?, ended: SetCount?

    var count: SetCount { SetCount(sets.map(\.values.isWarmup)) }
    var displayName: String { trName(name) }
    var trackingMode: WatchMode { WatchMode(rawValue: mode) ?? .weightReps }
    var doneCount: Int { sets.filter(\.isDone).count }
    /// 接下来要做的一组；都做完了为空
    var pending: WatchSet? { sets.first { !$0.isDone } }
    /// 换算成手机和手表共用的样子
    var member: SupersetRule.Member { .init(superset: superset, isSkipped: isSkipped, steps: sets.map { .init(isWarmup: $0.values.isWarmup, isDone: $0.isDone, at: $0.doneAt) }) }
}

struct WatchTarget: Codable, Hashable {
    var entry: String
    /// 为空表示这个动作的组都做完了
    var set: String?
}

struct WatchWorkout: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var startedAt: Date
    var endedAt: Date?
    var entries: [WatchEntry] = []
    /// 来自计划时对应的 ProgramDay.id
    var dayID: UUID?
    /// 来自个人模板时是哪一个
    var routineID: UUID?
    /// 手机上正在进行、在手表继续记录的训练
    var isFromPhone = false
    var bodyWeightKg = 0.0
    var calories = 0.0
    var heartRate = 0.0
    var healthKitID = ""
    var note = ""
    /// 点了「结束并分享」才有；点「结束」的为空，不发
    var share: WatchShare?
    var displayName: String { trName(name) }
}

// MARK: - 训练流程

extension WatchWorkout {
    /// 按计划或模板生成一次训练，plan 为空就是自由训练
    init(plan: WatchPlan?, library: WatchLibrary, at now: Date = Date()) {
        self.init(name: plan?.name ?? trKey("自由训练"), startedAt: now)
        bodyWeightKg = library.bodyWeightKg
        dayID = plan?.date == nil ? nil : plan?.id
        routineID = plan?.date == nil ? plan?.id : nil
        for item in plan?.items ?? [] {
            guard let exercise = library.exercise(item.key) else { continue }
            var entry = Self.entry(exercise, sets: item.sets, rest: item.rest, note: item.note, superset: item.superset)
            if routineID != nil { entry.began = entry.count }
            entries.append(entry)
        }
    }

    /// 不是从模板或计划开始的
    var isFree: Bool { dayID == nil && name == trKey("自由训练") }

    /// 训练中加动作：沿用上次的组数和数值，没练过就是 3 组；自由训练里的力量动作和手机一样是 5 组，不够的照最后一组
    mutating func add(_ exercise: WatchExercise) -> String {
        let mode = WatchMode(rawValue: exercise.mode) ?? .weightReps
        let fallback = WatchValues(reps: mode.usesReps ? 10 : 0, seconds: mode == .duration ? 45 : mode == .cardio ? 1200 : 0)
        var sets = exercise.last.map { v in WatchValues(weightKg: v.weightKg, reps: v.reps, seconds: v.seconds, meters: v.meters, incline: v.incline) }
        if sets.isEmpty { sets = Array(repeating: fallback, count: mode == .cardio ? 1 : 3) }
        if isFree, mode.usesReps { sets = (0..<5).map { sets[min($0, sets.count - 1)] } }
        let entry = Self.entry(exercise, sets: sets, rest: exercise.rest)
        entries.append(entry)
        return entry.id
    }

    /// 预填规则与手机一致：计划写明的数值优先，否则用上次同一组的
    private static func entry(_ exercise: WatchExercise, sets: [WatchValues], rest: Int, note: String = "", superset: String = "") -> WatchEntry {
        var n = 0
        let filled = sets.map { planned -> WatchSet in
            var v = planned
            if !v.isWarmup {
                let last = n < exercise.last.count ? exercise.last[n] : exercise.last.last
                n += 1
                if v.weightKg <= 0 { v.weightKg = last?.weightKg ?? 0 }
                if v.seconds <= 0 { v.seconds = last?.seconds ?? 0 }
                if v.meters <= 0 { v.meters = last?.meters ?? 0 }
                if v.incline <= 0 { v.incline = last?.incline ?? 0 }
            }
            return WatchSet(values: v)
        }
        return WatchEntry(key: exercise.key, name: exercise.name, mode: exercise.mode, rest: rest, note: note, superset: superset, sets: filled)
    }

    // MARK: 查找

    func entry(_ id: String?) -> WatchEntry? { entries.first { $0.id == id } }
    func entryIndex(ofSet id: String) -> Int? { entries.firstIndex { $0.sets.contains { $0.id == id } } }
    func set(_ id: String) -> WatchSet? { entryIndex(ofSet: id).flatMap { entries[$0].sets.first { $0.id == id } } }

    var allSets: [WatchSet] { entries.flatMap(\.sets) }
    var doneSets: [WatchSet] { allSets.filter(\.isDone) }
    var lastDoneAt: Date? { doneSets.compactMap(\.doneAt).max() }
    /// 刚做完的那一组
    var lastDone: WatchSet? { doneSets.max { ($0.doneAt ?? .distantPast) < ($1.doneAt ?? .distantPast) } }
    var lastDoneEntry: String? { lastDone.flatMap { entryIndex(ofSet: $0.id) }.map { entries[$0].id } }
    var hasPending: Bool { entries.contains { !$0.isSkipped && $0.sets.contains { !$0.isDone } } }

    /// 不含热身组；自重动作加上体重，辅助动作减去辅助重量
    var volumeKg: Double {
        entries.reduce(0) { total, entry in
            entry.sets.filter { $0.isDone && !$0.values.isWarmup }.reduce(total) { sum, set in
                let v = set.values
                let load = switch entry.trackingMode {
                case .weightReps: v.weightKg
                case .bodyweight: bodyWeightKg + v.weightKg
                case .assisted: max(0, bodyWeightKg - v.weightKg)
                case .duration, .cardio: 0.0
                }
                return sum + load * Double(v.reps)
            }
        }
    }

    /// 现有的超级组；只剩一个动作的不算
    var supersets: Set<String> { SupersetRule.valid(entries.map(\.superset)) }
    /// 和它轮着做的，算上它自己；不在超级组里的是空的
    func mates(_ entry: WatchEntry) -> [WatchEntry] { supersets.contains(entry.superset) ? entries.filter { $0.superset == entry.superset } : [] }

    /// 刚从一个没做完的动作换过来做了一组：返回刚做的和换过来之前的那个，规则和手机一样
    func partner(declinedAt: Date) -> (last: WatchEntry, partner: WatchEntry)? {
        let supersets = supersets
        let members = entries.map { entry in
            var member = entry.member
            if !supersets.contains(entry.superset) { member.superset = "" }
            return member
        }
        return SupersetRule.partner(members, declinedAt: declinedAt).map { (entries[$0.last], entries[$0.partner]) }
    }

    private func members(of entry: WatchEntry) -> [WatchEntry] {
        entry.superset.isEmpty ? [entry] : entries.filter { $0.superset == entry.superset && ($0.id == entry.id || !$0.isSkipped) }
    }

    // MARK: 顺序

    /// 接下来做哪一组：先把当前动作（或所在超级组）做完，再往后找，最后回头补漏掉的
    func next(after entryID: String?) -> WatchTarget? {
        guard !entries.isEmpty else { return nil }
        let start = entries.firstIndex { $0.id == entryID } ?? 0
        for entry in entries[start...] + entries[..<start] where !entry.isSkipped {
            if let target = pending(in: members(of: entry)) { return target }
        }
        return nil
    }

    private func pending(in members: [WatchEntry]) -> WatchTarget? {
        SupersetRule.next(members.map(\.member)).map { WatchTarget(entry: members[$0].id, set: members[$0].pending?.id) }
    }

    /// 做完一组后休息多久。超级组等一轮做完；全部做完后不再休息。
    func restSeconds(afterSet id: String) -> Int? {
        guard hasPending, let i = entryIndex(ofSet: id), let set = entries[i].sets.first(where: { $0.id == id }) else { return nil }
        func progress(_ e: WatchEntry) -> SupersetRule.Progress {
            let same = e.sets.filter { $0.values.isWarmup == set.values.isWarmup }
            return .init(done: same.filter(\.isDone).count, total: same.count)
        }
        let group = members(of: entries[i])
        guard SupersetRule.roundFinished(current: progress(entries[i]), others: group.map(progress)) else { return nil }
        let rest = group.map(\.rest).max() ?? 0
        return rest > 0 ? rest : nil
    }

    // MARK: 修改

    /// 改一组的数值，并带上后面重量相同的同类组，省得每组都转一遍表冠。改已经做完的组时不影响别的。返回所有变化的组。
    mutating func setValues(_ values: WatchValues, forSet id: String, at now: Date) -> [WatchSet] {
        guard let e = entryIndex(ofSet: id), let s = entries[e].sets.firstIndex(where: { $0.id == id }) else { return [] }
        let old = entries[e].sets[s].values
        guard old != values else { return [] }
        entries[e].sets[s].values = values
        entries[e].sets[s].changedAt = now
        var changed = [entries[e].sets[s]]
        guard old.weightKg != values.weightKg, !entries[e].sets[s].isDone else { return changed }
        for i in entries[e].sets.indices.dropFirst(s + 1) {
            let other = entries[e].sets[i]
            guard !other.isDone, other.values.kind == old.kind, other.values.weightKg == old.weightKg else { continue }
            entries[e].sets[i].values.weightKg = values.weightKg
            entries[e].sets[i].changedAt = now
            changed.append(entries[e].sets[i])
        }
        return changed
    }

    /// 打勾或取消打勾
    mutating func setDone(_ done: Bool, forSet id: String, at date: Date, now: Date = Date()) -> WatchSet? {
        guard let e = entryIndex(ofSet: id), let s = entries[e].sets.firstIndex(where: { $0.id == id }) else { return nil }
        entries[e].sets[s].isDone = done
        entries[e].sets[s].doneAt = done ? date : nil
        entries[e].sets[s].changedAt = now
        return entries[e].sets[s]
    }

    /// 让这些动作组成一个超级组并排在一起，和手机的 WorkoutService.group 一样；不足两个时什么都不变
    mutating func group(_ ids: [String], as superset: String) {
        let members = entries.indices.filter { ids.contains(entries[$0].id) }
        guard members.count > 1 else { return }
        let rest = members.map { entries[$0].rest }.max() ?? 0
        for i in members {
            // 已经在组里的，记着的才是它自己的
            if entries[i].superset.isEmpty { entries[i].ownRest = entries[i].rest }
            (entries[i].superset, entries[i].rest) = (superset, rest)
        }
        tidy(superset)
    }

    /// 这个动作不轮着做了：两个动作的整组拆开；三个以上的只移出这一个。做过的组和填着的数字都不动，休息回到各自原来的。
    /// 计划里就是超级组的，有的只在最后一个动作上写休息，别的是 0：拆开后用 defaultRest
    mutating func leave(_ id: String, defaultRest: (String) -> Int? = { _ in nil }) {
        guard let i = entries.firstIndex(where: { $0.id == id }), !entries[i].superset.isEmpty else { return }
        let superset = entries[i].superset, all = entries.indices.filter { entries[$0].superset == superset }, rest = all.map { entries[$0].rest }.max() ?? 0
        release(i, defaultRest)
        // 拿出去的正好是写着休息的那个，剩下的也要照样休息
        if all.count > 2 { for other in all where other != i { entries[other].rest = rest } }
        tidy(superset, defaultRest)
    }

    private mutating func release(_ i: Int, _ defaultRest: (String) -> Int?) {
        entries[i].superset = ""
        if let rest = entries[i].ownRest { entries[i].rest = rest } else if entries[i].rest == 0, let rest = defaultRest(entries[i].key) { entries[i].rest = rest }
        entries[i].ownRest = nil
    }
    /// 落单的不再算一组，剩下的挨在一起
    private mutating func tidy(_ superset: String, _ defaultRest: (String) -> Int? = { _ in nil }) {
        let valid = supersets
        for i in entries.indices where !entries[i].superset.isEmpty && !valid.contains(entries[i].superset) { release(i, defaultRest) }
        entries = SupersetRule.gathered(entries.map(\.superset), group: superset).map { entries[$0] }
    }

    /// 再加一组时默认照抄最后一组
    func newSet(for entryID: String) -> WatchSet? {
        guard let entry = entry(entryID) else { return nil }
        var values = entry.sets.last?.values ?? WatchValues(reps: entry.trackingMode.usesReps ? 10 : 0)
        values.kind = "normal"
        values.rpe = 0
        return WatchSet(values: values)
    }

    /// 只保留打了勾的组，去掉空动作
    var pruned: WatchWorkout {
        var copy = self
        copy.entries = entries.compactMap { entry in
            var e = entry
            if routineID != nil { e.ended = entry.ended ?? entry.count }
            e.sets = entry.sets.filter(\.isDone)
            return e.sets.isEmpty ? nil : e
        }
        return copy
    }
}

// MARK: - 接着手机的训练练

/// 手机上进行中的训练。workout 为空表示没有。
struct WatchLive: Codable, Equatable {
    var sentAt: Date
    var workout: WatchWorkout?
    /// 手机已经处理过的手表修改
    var applied: [UUID] = []
    /// 手机认识 WatchEdit.Action 的 group 和 leave。旧版手机没有这一项，不能发给它：一条不认识，整批修改它都读不了
    var canGroup: Bool?
    /// 手机上接下来做哪个动作
    var next: String?
    /// 手机收得下在手表上开始的训练，也认识 WatchEdit.Action 里 addEntry 以后的那几种
    var canStart: Bool?
    /// 手机上正在走的休息。只有 canStart 的手机会说
    var rest: WatchRest?
    /// 手机推不过来，要手表自己来问。手表上的 App 比手机旧、还没跟着更新时会这样
    var mustAsk: Bool?
}

/// 正在走的一次休息
struct WatchRest: Codable, Hashable {
    var start: Date
    var end: Date
}

/// 在手表上开始的训练现在的样子。手机收下以前，每次有变化都整个发一遍；收下以后，就和跟着手机练一样，改哪里发哪里
struct WatchStart: Codable, Equatable {
    var workout: WatchWorkout
    /// 开始以后在手表上减掉的组，手机可能已经收到过
    var removed: [String] = []
    /// 接下来做哪个动作
    var next: String?
    var rest: WatchRest?

    /// 手机那份已经有手表上的全部内容，可以跟着手机练了
    func isCovered(by phone: WatchWorkout) -> Bool {
        guard phone.id == workout.id, !removed.contains(where: { phone.set($0) != nil }) else { return false }
        // 只剩一个动作的不算超级组，手机上会拆掉
        let mine = workout.supersets, theirs = phone.supersets
        return workout.entries.allSatisfy { entry in
            guard let same = phone.entry(entry.id), mine.contains(entry.superset) || theirs.contains(same.superset) ? same.superset == entry.superset : true else { return false }
            return entry.sets.allSatisfy { set in
                guard let other = same.sets.first(where: { $0.id == set.id }) else { return false }
                return other.values == set.values && other.isDone == set.isDone || other.stamp > set.stamp
            }
        }
    }
}

/// 手表对手机训练的一次修改。手表先在本地生效，同时发给手机；可能重复送达，按 id 去重。
struct WatchEdit: Codable, Hashable, Identifiable {
    struct Finish: Codable, Hashable {
        var endedAt: Date
        var calories = 0.0
        var heartRate = 0.0
        var healthKitID = ""
        /// 点了「结束并分享」才有
        var share: WatchShare?
    }
    /// 组成超级组
    struct Group: Codable, Hashable {
        struct Member: Codable, Hashable {
            var entry: String
            /// 动作的 key：训练已在手机上结束、补回去的动作换了编号时，靠它认
            var exercise: String
        }
        /// 手表定的编号，手机照着用，再拆开时才认得出是哪一组
        var id: String
        var members: [Member]
        /// 接下来做哪个动作
        var next: String?
    }
    /// 一个动作不轮着做了
    struct Leave: Codable, Hashable {
        /// 只拆这一组。晚到时它已经在别的组里，就不动
        var id: String
        var entry: String
        var next: String?
    }
    enum Action: Codable, Hashable {
        /// exercise 是动作的 key：训练已在手机上结束时，靠它把这组补回去
        case update(WatchSet, exercise: String)
        case add(WatchSet, entry: String)
        case remove(set: String)
        case finish(Finish)
        // 只能发给 WatchLive.canGroup 的手机
        case group(Group)
        case leave(Leave)
        // 只能发给 WatchLive.canStart 的手机
        case addEntry(WatchEntry)
        /// 接下来换成做这个动作
        case choose(entry: String)
        /// 加减、跳过了休息；空的是不休息了
        case rest(WatchRest?)
        /// 不要这次训练了。只有在手表上开始的才能在手表上放弃
        case discard
    }
    var id = UUID()
    var workoutID: UUID
    var at: Date
    var action: Action

    var updatedSet: String? { if case .update(let set, _) = action { set.id } else { nil } }
    var isFinish: Bool { if case .finish = action { true } else { false } }
    /// 做完这一条，训练就不在了
    var isEnding: Bool { isFinish || action == .discard }
}

extension WatchWorkout {
    /// 在手机发来的最新状态上重放还没被处理的修改。同一组以较新的改动为准。
    mutating func apply(_ edit: WatchEdit) {
        guard edit.workoutID == id else { return }
        switch edit.action {
        case .update(let new, _):
            guard let e = entryIndex(ofSet: new.id), let s = entries[e].sets.firstIndex(where: { $0.id == new.id }),
                  new.stamp >= entries[e].sets[s].stamp else { return }
            entries[e].sets[s] = new
        case .add(let set, let entry):
            guard let e = entries.firstIndex(where: { $0.id == entry }), self.set(set.id) == nil else { return }
            entries[e].sets.append(set)
        case .remove(let set):
            guard let e = entryIndex(ofSet: set) else { return }
            entries[e].sets.removeAll { $0.id == set }
        case .finish(let finish):
            endedAt = finish.endedAt
        case .group(let new):
            group(new.members.map(\.entry), as: new.id)
        case .leave(let old):
            if entry(old.entry)?.superset == old.id { leave(old.entry) }
        case .addEntry(let new):
            if entry(new.id) == nil { entries.append(new) }
        case .choose, .rest, .discard:
            break
        }
    }
}

// MARK: - 间歇计时

struct WatchInterval: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var prepare = 10
    var work = 20
    var rest = 10
    var rounds = 8
    var sets = 1
    var setRest = 60
    var displayName: String { trName(name) }

    struct Phase: Equatable {
        enum Kind { case prepare, work, rest, setRest }
        var kind: Kind
        var seconds: Int
        var round: Int
        var set: Int
        /// 从开始算起的秒数
        var start: Int
        var end: Int { start + seconds }
        var title: String {
            switch kind {
            case .prepare: tr("准备")
            case .work: tr("运动")
            case .rest: tr("休息")
            case .setRest: tr("组间休息")
            }
        }
    }

    /// 从没和手机同步过时用这些
    static let presets = [
        WatchInterval(id: "tabata", name: "Tabata"),
        WatchInterval(id: "hiit", name: "HIIT", work: 40, rest: 20, rounds: 10),
        WatchInterval(id: "emom", name: "EMOM", work: 60, rest: 0, rounds: 10),
    ]

    /// 规则与手机端 IntervalPlan.phases 相同：每组最后一轮后不休息，组间用组间休息
    var phases: [Phase] {
        var list: [Phase] = []
        func add(_ kind: Phase.Kind, _ seconds: Int, _ round: Int, _ set: Int) {
            guard seconds > 0 else { return }
            list.append(Phase(kind: kind, seconds: seconds, round: round, set: set, start: list.last?.end ?? 0))
        }
        add(.prepare, prepare, 1, 1)
        for set in 1...max(1, sets) {
            for round in 1...max(1, rounds) {
                add(.work, work, round, set)
                if round < rounds { add(.rest, rest, round, set) }
            }
            if set < sets { add(setRest > 0 ? .setRest : .rest, setRest > 0 ? setRest : rest, rounds, set) }
        }
        return list
    }

    var summary: String {
        var text = tr("运动 \(work) 秒")
        if rest > 0 { text += tr("，休息 \(rest) 秒") }
        text += tr("，\(rounds) 轮")
        if sets > 1 { text += tr(" × \(sets) 组") }
        return text
    }
}

/// 一次间歇计时的进度。只记时刻，恢复后按当前时间重新推算。
struct WatchIntervalRun: Codable, Equatable {
    var plan: WatchInterval
    var startedAt: Date
    /// 阶段时间轴 0 点对应的时刻；暂停时为空
    var anchor: Date?
    /// 暂停时停在时间轴的哪里
    var held: TimeInterval = 0
    var skippedSeconds: TimeInterval = 0
    var skippedRounds = 0

    init(plan: WatchInterval, at now: Date = Date()) {
        self.plan = plan
        startedAt = now
        anchor = now
    }

    struct Position: Equatable {
        var index: Int
        var phase: WatchInterval.Phase
        var remaining: TimeInterval
        var secondsLeft: Int { Int(remaining.rounded(.up)) }
    }

    var isPaused: Bool { anchor == nil }
    var total: TimeInterval { TimeInterval(plan.phases.last?.end ?? 0) }
    var totalRounds: Int { max(1, plan.rounds) * max(1, plan.sets) }

    func elapsed(at now: Date) -> TimeInterval {
        min(total, max(0, anchor.map { now.timeIntervalSince($0) } ?? held))
    }

    /// nil 表示全部完成
    func position(at now: Date) -> Position? {
        let t = elapsed(at: now), phases = plan.phases
        guard let i = phases.firstIndex(where: { t < Double($0.end) }) else { return nil }
        return Position(index: i, phase: phases[i], remaining: Double(phases[i].end) - t)
    }

    mutating func pause(at now: Date) {
        held = elapsed(at: now)
        anchor = nil
    }

    mutating func resume(at now: Date) {
        guard anchor == nil else { return }
        anchor = now.addingTimeInterval(-held)
    }

    /// 跳到下一阶段
    mutating func skip(at now: Date) {
        guard let p = position(at: now) else { return }
        skippedSeconds += p.remaining
        if p.phase.kind == .work { skippedRounds += 1 }
        if anchor == nil { held = TimeInterval(p.phase.end) } else { anchor = now.addingTimeInterval(-TimeInterval(p.phase.end)) }
    }

    func completedRounds(at now: Date) -> Int {
        let t = elapsed(at: now)
        return max(0, plan.phases.filter { $0.kind == .work && Double($0.end) <= t }.count - skippedRounds)
    }

    /// 记为一次没有动作的训练，时长只算实际计时的部分
    func record(at now: Date) -> WatchWorkout {
        let rounds = completedRounds(at: now)
        var workout = WatchWorkout(name: plan.name, startedAt: startedAt)
        workout.endedAt = startedAt.addingTimeInterval(max(0, elapsed(at: now) - skippedSeconds).rounded())
        workout.note = plan.summary + (rounds < totalRounds ? tr("（完成 \(rounds)/\(totalRounds) 轮）") : "")
        return workout
    }
}

// MARK: - 表盘组件

/// 手表 App 写、表盘组件读
struct WatchGlance: Codable, Equatable {
    var trained: [WatchDay] = []

    private static let key = "watchGlance"
    private static var defaults: UserDefaults { UserDefaults(suiteName: WidgetSnapshot.appGroup) ?? .standard }

    static func load() -> WatchGlance {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchGlance.self, from: $0) } ?? WatchGlance()
    }
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.defaults.set(data, forKey: Self.key)
    }

    /// 手机资料加上还没同步到手机的训练
    init(trained: [WatchDay] = [], unsynced: [WatchWorkout] = []) {
        self.trained = trained
        for workout in unsynced {
            let date = WatchWire.calendar.startOfDay(for: workout.startedAt)
            let minutes = Int(max(0, (workout.endedAt ?? workout.startedAt).timeIntervalSince(workout.startedAt)) / 60)
            if let i = self.trained.firstIndex(where: { $0.date == date }) {
                self.trained[i].minutes += minutes
                self.trained[i].volumeKg += workout.volumeKg
            } else {
                self.trained.append(WatchDay(date: date, minutes: minutes, volumeKg: workout.volumeKg))
            }
        }
    }

    struct Week: Equatable {
        /// 周一到周日是否练过
        var days = [Bool](repeating: false, count: 7)
        var today = 0
        var minutes = 0
        var volumeKg = 0.0
        var count: Int { days.filter { $0 }.count }
        /// 「2 小时 5 分」
        var timeText: String { minutes >= 60 ? tr("\(minutes / 60) 小时 \(minutes % 60) 分") : tr("\(minutes) 分钟") }
    }

    func week(at now: Date) -> Week {
        let calendar = WatchWire.calendar
        var week = Week()
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return week }
        func index(_ date: Date) -> Int { calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? -1 }
        week.today = index(now)
        for day in trained {
            let i = index(day.date)
            guard (0..<7).contains(i), day.date >= start else { continue }
            week.days[i] = true
            week.minutes += day.minutes
            week.volumeKg += day.volumeKg
        }
        return week
    }
}
