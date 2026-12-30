import Foundation
import SwiftData

struct HistoryTotals: Equatable {
    var sessions = 0
    var days = 0
    var duration: TimeInterval = 0
    var volumeKg: Double = 0
    var sets = 0

    init() {}
    init(_ list: [HistorySession], calendar: Calendar = .training) {
        sessions = list.count
        days = Set(list.map { calendar.startOfDay(for: $0.start) }).count
        duration = list.reduce(0) { $0 + $1.duration }
        volumeKg = list.reduce(0) { $0 + $1.volumeKg }
        sets = list.reduce(0) { $0 + $1.setCount }
    }
}

/// 一个月或一年，以及用来对比的上一段时间
struct HistoryPeriod: Equatable {
    var interval: DateInterval
    var previous: DateInterval
    /// 当前月（年）还没过完时，只和上月（去年）同样长的一段比，否则月初看到的永远是下降
    var isSamePeriod: Bool

    init(_ unit: Calendar.Component, containing date: Date, now: Date = Date(), calendar: Calendar = .training) {
        let current = calendar.dateInterval(of: unit, for: date) ?? DateInterval(start: date, duration: 0)
        let previousStart = calendar.date(byAdding: unit, value: -1, to: current.start) ?? current.start
        interval = current
        isSamePeriod = current.has(now)
        var previousEnd = current.start
        if isSamePeriod {
            let elapsed = (calendar.dateComponents([.day], from: current.start, to: now).day ?? 0) + 1
            previousEnd = min(previousEnd, calendar.date(byAdding: .day, value: elapsed, to: previousStart) ?? previousEnd)
        }
        previous = DateInterval(start: previousStart, end: max(previousStart, previousEnd))
    }
}

extension DateInterval {
    /// 左闭右开；系统的 contains 会把下个月 1 日零点也算进来
    func has(_ date: Date) -> Bool { date >= start && date < end }
}

extension Calendar {
    func monthStart(_ date: Date) -> Date { dateInterval(of: .month, for: date)?.start ?? startOfDay(for: date) }
}

enum HistoryRecordKind: String, CaseIterable {
    case weight, oneRepMax, addedWeight, reps, assist, duration, distance

    var title: String {
        switch self {
        case .weight: tr("最大重量")
        case .oneRepMax: tr("估算 1RM")
        case .addedWeight: tr("最大负重")
        case .reps: tr("单组最多次数")
        case .assist: tr("最小辅助重量")
        case .duration: tr("最长时间")
        case .distance: tr("最远距离")
        }
    }

    /// isWeighted：这个动作是否记过重量。弹力带这类从不填重量的动作改比次数。
    static func kinds(for mode: TrackingMode, isWeighted: Bool = true) -> [HistoryRecordKind] {
        switch mode {
        case .weightReps: isWeighted ? [.weight, .oneRepMax] : [.reps]
        // 自重动作的负荷随体重波动，只看额外负重和次数
        case .bodyweight: [.addedWeight, .reps]
        case .assisted: [.assist]
        case .duration: [.duration, .addedWeight]
        case .cardio: [.distance, .duration]
        }
    }

    /// 越大越好；nil 表示这组不参与。辅助重量越小越好，所以取负。
    /// 做过但没有这一项时是 0 而不是 nil：一直徒手的动作第一次加重也算纪录，和训练完成页一致。
    func score(_ set: HistorySet) -> Double? {
        if set.isWarmup || (set.reps <= 0 && set.seconds <= 0 && set.meters <= 0) { return nil }
        return switch self {
        case .weight: set.reps > 0 ? set.loadKg : 0
        case .oneRepMax: Stats.oneRepMax(weightKg: set.loadKg, reps: set.reps)
        case .addedWeight: set.reps > 0 || set.seconds > 0 ? set.weightKg : 0
        case .reps: Double(set.reps)
        case .duration: Double(set.seconds)
        case .distance: set.meters
        case .assist: -set.weightKg
        }
    }

    func text(_ score: Double, unit: WeightUnit) -> String {
        switch self {
        case .weight, .addedWeight, .assist: unit.text(abs(score))
        case .oneRepMax: unit.text(unit.toKg((unit.fromKg(score) * 10).rounded() / 10))
        case .reps: tr("\(Int(score)) 次", "reps")
        case .duration: durationText(score)
        case .distance: HistoryText.distance(score)
        }
    }
}

struct HistoryRecord: Identifiable, Equatable {
    var key: String
    var name: String
    var kind: HistoryRecordKind
    var score: Double
    var previous: Double
    var date: Date
    var ref: PersistentIdentifier?
    var id: String { "\(key)|\(kind.rawValue)" }
}

/// 日历和报告共用的纯计算
enum HistoryMath {
    /// 覆盖整个月的完整周，含前后月补齐的日子
    static func grid(for month: Date, calendar: Calendar = .training) -> [Date] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              var day = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start else { return [] }
        var days: [Date] = []
        while day < interval.end || days.count % 7 != 0 {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            // 有的地区夏令时从零点开始，那天的起点是 1 点，不对齐的话之后每天都对不上
            day = calendar.startOfDay(for: next)
        }
        return days
    }

    /// 按天分组，同一天内按手动顺序、再按时间
    static func byDay(_ sessions: [HistorySession], calendar: Calendar = .training) -> [Date: [HistorySession]] {
        Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.start) }.mapValues { list in
            list.sorted { ($0.dayOrder, $0.start) < ($1.dayOrder, $1.start) }
        }
    }

    /// 拖动排序后写回的 dayOrder。用负数，之后新增的训练（默认 0）自然排在最后。
    static func dayOrders(count: Int) -> [Int] { (0..<count).map { $0 - count } }

    /// 相同且非空的 id 合成一组，位置以第一次出现为准
    static func grouped<T>(_ items: [T], id: (T) -> String) -> [[T]] {
        var groups: [[T]] = []
        var index: [String: Int] = [:]
        for item in items {
            let key = id(item)
            if !key.isEmpty, let i = index[key] { groups[i].append(item) } else {
                if !key.isEmpty { index[key] = groups.count }
                groups.append([item])
            }
        }
        return groups
    }

    /// 各肌群的正式组数。assist 是辅助肌群每组折算的组数。
    static func muscleSets(_ lifts: [HistoryLift], assist: Double = 0) -> [Muscle: Double] {
        var counts: [Muscle: Double] = [:]
        for lift in lifts {
            let n = Double(lift.workingSets.count)
            guard n > 0, let muscle = lift.muscle, muscle != .cardio else { continue }
            counts[muscle, default: 0] += n
            if assist > 0 { for m in lift.secondary where m != muscle { counts[m, default: 0] += n * assist } }
        }
        return counts
    }

    /// 肌群图用的 0...1 深浅
    static func intensity(_ sets: [Muscle: Double]) -> [Muscle: Double] {
        guard let top = sets.values.max(), top > 0 else { return [:] }
        return sets.mapValues { max(0.15, $0 / top) }
    }

    /// 新的个人纪录：以 isNew 之前的最好成绩为准，每个动作每种纪录只留最高的一条。
    /// 第一次练的动作没有可比的成绩，那次只作为起点，不算纪录。
    static func records(_ sessions: [HistorySession], isNew: (HistorySession) -> Bool) -> [HistoryRecord] {
        struct Slot: Hashable { let key: String, kind: HistoryRecordKind }
        let weighted = Set(sessions.flatMap(\.lifts).filter { $0.sets.contains { $0.weightKg > 0 } }.map(\.key))
        var baseline: [Slot: Double] = [:]
        var found: [Slot: HistoryRecord] = [:]
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            var best: [Slot: (score: Double, set: HistorySet, name: String)] = [:]
            for lift in session.lifts {
                for kind in HistoryRecordKind.kinds(for: lift.mode, isWeighted: weighted.contains(lift.key)) {
                    let slot = Slot(key: lift.key, kind: kind)
                    for set in lift.sets {
                        guard let score = kind.score(set), score > best[slot]?.score ?? -.infinity else { continue }
                        best[slot] = (score, set, lift.name)
                    }
                }
            }
            let new = isNew(session)
            for (slot, b) in best {
                guard let base = baseline[slot] else {
                    baseline[slot] = b.score
                    continue
                }
                guard new else {
                    baseline[slot] = max(base, b.score)
                    continue
                }
                // 单位换算会带来极小误差
                if b.score > (found[slot]?.score ?? base) + 0.001 {
                    found[slot] = HistoryRecord(key: slot.key, name: b.name, kind: slot.kind, score: b.score, previous: base, date: session.start, ref: b.set.ref)
                }
            }
        }
        let order = HistoryRecordKind.allCases
        return found.values.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.name != $1.name { return $0.name < $1.name }
            return (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0)
        }
    }

    // MARK: 搜索

    static func searchText(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
    static func searchText(_ session: HistorySession) -> String {
        searchText(([session.name] + session.lifts.map(\.name)).joined(separator: "\n"))
    }
    /// 空格隔开的每个词都要出现在训练名或动作名里
    static func matches(_ text: String, query: String) -> Bool {
        searchText(query).split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }
}

/// 数值和日期的显示文字
enum HistoryText {
    /// 小格子里的训练名。中文写头一个字；英文只写一个字母时 Push 和 Pull 都是 P，所以写整个词，太长的写前四个字母。
    /// 格子很窄时写两个字母：头一个，加上后面第一个不一样的辅音，Push 是 Ps，Pull 是 Pl，Press 是 Pr
    static func mark(_ name: String, isTight: Bool = false) -> String {
        let word = name.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard word.count > 1, let first = word.first else { return String(name.prefix(1)) }
        guard isTight else { return String(word.count > 5 ? word.prefix(4) : word) }
        let rest = word.dropFirst()
        let second = rest.first { !"aeiou".contains($0.lowercased()) && $0.lowercased() != first.lowercased() } ?? rest.first
        return String([first, second].compactMap { $0 })
    }

    /// 固定公历，手机设成佛历、和历时年份也和日历对得上
    private static var style: Date.FormatStyle { Date.FormatStyle(locale: .app, calendar: .training) }

    static func day(_ date: Date) -> String { date.formatted(style.month().day().weekday()) }
    static func dayOfMonth(_ date: Date, calendar: Calendar = .training) -> String {
        AppLanguage.current == .zh ? "\(calendar.component(.day, from: date))日 \(date.formatted(style.weekday()))" :   // l10n: 英文在下一行
             date.formatted(style.month().day().weekday())
    }
    static func fullDay(_ date: Date) -> String { date.formatted(style.year().month().day().weekday()) }
    static func month(_ date: Date) -> String { date.formatted(style.year().month()) }
    static func time(_ date: Date, calendar: Calendar = .training) -> String {
        AppLanguage.current == .zh ? String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date)) : clockText(date)
    }
    static func short(_ date: Date, calendar: Calendar = .training) -> String {
        "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
    }

    static func hours(_ t: TimeInterval) -> String {
        let minutes = max(0, Int((t / 60).rounded()))
        if minutes < 60 { return tr("\(minutes) 分钟") }
        if minutes >= 6000 || minutes % 60 == 0 { return tr("\(minutes / 60) 小时") }
        return tr("\(minutes / 60) 小时 \(minutes % 60) 分")
    }

    static func distance(_ meters: Double) -> String {
        let en = Locale(identifier: "en_US")
        return meters < 1000
            ? "\(meters.formatted(.number.precision(.fractionLength(0)).grouping(.never).locale(en))) m"
            : "\((meters / 1000).formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(en))) km"
    }

    /// 日历小格子和坐标轴用的短数字
    static func compact(_ value: Double, from threshold: Double = 100_000) -> String {
        let en = Locale(identifier: "en_US")
        func number(_ v: Double, _ digits: Int) -> String { v.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(en)) }
        if AppLanguage.current == .en, value >= min(threshold, 100_000) { return L10n.short(value) }
        if value >= 99_999_500 { return number(value / 1e8, 1) + "亿" }   // l10n: 英文在上面一行
        if value >= threshold { return number(value / 1e4, value < 1e6 ? 1 : 0) + "万" }   // l10n: 同上
        return number(value, value < 10 ? 1 : 0)
    }

    /// 次数类用差值，时长和容量用百分比。没有可比数据返回 nil。
    static func delta(_ current: Double, _ previous: Double, percent: Bool) -> String? {
        guard previous > 0 else { return nil }
        if !percent {
            let d = Int(current - previous)
            return d == 0 ? tr("持平") : (d > 0 ? "+\(d)" : "−\(-d)")
        }
        let p = ((current - previous) / previous * 100).rounded()
        if p == 0 { return tr("持平") }
        if p > 999 { return tr("+999% 以上") }
        return p > 0 ? "+\(Int(p))%" : "−\(Int(-p))%"
    }

    /// 一组的内容，按记录方式显示
    static func set(_ set: HistorySet, incline: Double = 0, mode: TrackingMode, unit: WeightUnit) -> String {
        switch mode {
        case .weightReps: return "\(unit.text(set.weightKg)) × \(set.reps)"
        case .bodyweight: return (set.weightKg > 0 ? tr("自重 + \(unit.text(set.weightKg))") : tr("自重")) + " × \(set.reps)"
        case .assisted: return (set.weightKg > 0 ? tr("辅助 \(unit.text(set.weightKg))") : tr("无辅助")) + " × \(set.reps)"
        case .duration: return durationText(TimeInterval(set.seconds)) + (set.weightKg > 0 ? " · \(unit.text(set.weightKg))" : "")
        case .cardio:
            var parts: [String] = []
            if set.seconds > 0 || set.meters <= 0 { parts.append(durationText(TimeInterval(set.seconds))) }
            if set.meters > 0 { parts.append(distance(set.meters)) }
            if incline > 0 { parts.append(tr("坡度 \(incline.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US"))))")) }
            return parts.joined(separator: " · ")
        }
    }
}
