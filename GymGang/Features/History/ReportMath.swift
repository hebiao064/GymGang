import Foundation

/// 报告里的一段时间（某周或某月）
struct ReportSpan: Identifiable, Equatable {
    /// 坐标轴文字，如「12/1」「3」
    var label: String
    /// 点选时显示的完整名称
    var title: String
    var totals: HistoryTotals
    var id: String { label }
}

struct ReportLift: Identifiable, Equatable {
    var key: String
    var name: String
    var sessions: Int
    var sets: Int
    var id: String { key }
}

struct ReportCardio: Equatable {
    var sessions = 0
    var seconds = 0
    var meters: Double = 0
}

/// 一个动作在一段时间里的估算 1RM 变化
struct ReportProgress: Identifiable, Equatable {
    struct Point: Identifiable, Equatable {
        var date: Date
        var kg: Double
        var id: Date { date }
    }
    var key: String
    var name: String
    var points: [Point]
    var first: Double { points.first?.kg ?? 0 }
    var best: Double { points.map(\.kg).max() ?? 0 }
    var gain: Double { best - first }
    var id: String { key }
}

struct MonthReport: Equatable {
    var period: HistoryPeriod
    var totals: HistoryTotals
    var previous: HistoryTotals
    var weeks: [ReportSpan]
    var muscles: [Muscle: Double]
    var shade: [Muscle: Double]
    var lifts: [ReportLift]
    var records: [HistoryRecord]
    var cardio: ReportCardio
}

struct YearReport: Equatable {
    var year: Int
    var period: HistoryPeriod
    var totals: HistoryTotals
    var previous: HistoryTotals
    /// 当天零点 → 训练分钟数
    var minutes: [Date: Int]
    /// 固定 12 项
    var months: [ReportSpan]
    var bestMonth: Int?
    var lifts: [ReportLift]
    var liftCount: Int
    var progress: [ReportProgress]
    var recordCount: Int
    var cardio: ReportCardio
    var streakWeeks: Int
    /// 练得最多的星期，1 = 周日
    var favoriteWeekday: Int?
    var favoriteTime: String?
}

extension YearReport {
    /// 年度总结页的几句话
    func summaryLines(unit: WeightUnit) -> [(icon: String, text: String)] {
        var lines = [("figure.strengthtraining.traditional", tr("训练 \(totals.sessions) 次，一共 \(HistoryText.hours(totals.duration))"))]
        if totals.volumeKg > 0 { lines.append(("scalemass.fill", tr("累计举起 \(unit.volume(totals.volumeKg))"))) }
        if streakWeeks > 1 { lines.append(("flame.fill", tr("最长连续 \(streakWeeks) 周没有中断"))) }
        if let favoriteWeekday, let favoriteTime {
            let names = [tr("周日"), tr("周一"), tr("周二"), tr("周三"), tr("周四"), tr("周五"), tr("周六")]
            if names.indices.contains(favoriteWeekday - 1) { lines.append(("clock.fill", tr("最常在\(names[favoriteWeekday - 1])训练，多数在\(favoriteTime)开始"))) }
        }
        if let lift = lifts.first { lines.append(("heart.fill", tr("练得最多的是\(lift.name)，共 \(lift.sessions) 次"))) }
        if recordCount > 0 { lines.append(("trophy.fill", tr("刷新 \(recordCount) 项个人纪录"))) }
        return lines
    }
}

/// 月报、年报的计算。sessions 需要包含更早的历史，用来判断个人纪录。
enum ReportMath {
    static func month(_ date: Date, sessions: [HistorySession], now: Date = Date(), calendar: Calendar = .training) -> MonthReport {
        let period = HistoryPeriod(.month, containing: date, now: now, calendar: calendar)
        let list = sessions.filter { period.interval.has($0.start) }
        let lifts = list.flatMap(\.lifts)
        return MonthReport(
            period: period, totals: HistoryTotals(list, calendar: calendar),
            previous: HistoryTotals(sessions.filter { period.previous.has($0.start) }, calendar: calendar),
            weeks: weeks(in: period.interval, sessions: list, calendar: calendar),
            muscles: HistoryMath.muscleSets(lifts), shade: HistoryMath.muscleSets(lifts, assist: 0.5),
            lifts: Array(topLifts(list).prefix(5)), records: newRecords(sessions, in: period.interval), cardio: cardio(list))
    }

    static func year(_ date: Date, sessions: [HistorySession], now: Date = Date(), calendar: Calendar = .training) -> YearReport {
        let period = HistoryPeriod(.year, containing: date, now: now, calendar: calendar)
        let list = sessions.filter { period.interval.has($0.start) }
        let months = (0..<12).map { i in
            let part = list.filter { calendar.component(.month, from: $0.start) == i + 1 }
            return ReportSpan(label: "\(i + 1)", title: MonthText.short(i + 1), totals: HistoryTotals(part, calendar: calendar))
        }
        // 先比容量；全是有氧时容量为 0，改比时长
        let best = months.indices.max { (months[$0].totals.volumeKg, months[$0].totals.duration) < (months[$1].totals.volumeKg, months[$1].totals.duration) }
        let all = topLifts(list)
        return YearReport(
            year: calendar.component(.year, from: period.interval.start), period: period,
            totals: HistoryTotals(list, calendar: calendar),
            previous: HistoryTotals(sessions.filter { period.previous.has($0.start) }, calendar: calendar),
            minutes: Dictionary(grouping: list) { calendar.startOfDay(for: $0.start) }.mapValues { day in max(1, Int(day.reduce(0) { $0 + $1.duration } / 60)) },
            months: months, bestMonth: list.isEmpty ? nil : best,
            lifts: Array(all.prefix(5)), liftCount: all.count, progress: Array(progress(list).prefix(3)),
            recordCount: newRecords(sessions, in: period.interval).count, cardio: cardio(list),
            streakWeeks: streakWeeks(list.map(\.start), calendar: calendar),
            favoriteWeekday: mostCommon(list.map { calendar.component(.weekday, from: $0.start) }),
            favoriteTime: mostCommon(list.map { timeName(hour: calendar.component(.hour, from: $0.start)) }))
    }

    private static func newRecords(_ sessions: [HistorySession], in interval: DateInterval) -> [HistoryRecord] {
        HistoryMath.records(sessions.filter { $0.start < interval.end }) { interval.has($0.start) }
    }

    /// 与这段时间相交的每一周，首尾裁到边界
    static func weeks(in interval: DateInterval, sessions: [HistorySession], calendar: Calendar = .training) -> [ReportSpan] {
        var result: [ReportSpan] = []
        var day = interval.start
        while day < interval.end, let week = calendar.dateInterval(of: .weekOfYear, for: day) {
            let end = min(week.end, interval.end)
            let part = DateInterval(start: day, end: end)
            let last = calendar.date(byAdding: .day, value: -1, to: end) ?? day
            let from = HistoryText.short(day, calendar: calendar), to = HistoryText.short(last, calendar: calendar)
            result.append(ReportSpan(label: from, title: from == to ? from : "\(from) – \(to)",
                                     totals: HistoryTotals(sessions.filter { part.has($0.start) }, calendar: calendar)))
            day = end
        }
        return result
    }

    /// 按练过的次数排序，次数相同比组数
    static func topLifts(_ sessions: [HistorySession]) -> [ReportLift] {
        var result: [String: ReportLift] = [:]
        for session in sessions {
            var seen: Set<String> = []
            for lift in session.lifts {
                result[lift.key, default: ReportLift(key: lift.key, name: lift.name, sessions: 0, sets: 0)].sets += lift.workingSets.count
                // 同一次训练里重复出现只算一次
                if seen.insert(lift.key).inserted { result[lift.key]?.sessions += 1 }
            }
        }
        return result.values.sorted { ($0.sessions, $0.sets, $1.name) > ($1.sessions, $1.sets, $0.name) }
    }

    static func cardio(_ sessions: [HistorySession]) -> ReportCardio {
        var result = ReportCardio()
        for session in sessions {
            let sets = session.lifts.filter { $0.mode == .cardio }.flatMap(\.sets)
            guard !sets.isEmpty else { continue }
            result.sessions += 1
            result.seconds += sets.reduce(0) { $0 + $1.seconds }
            result.meters += sets.reduce(0) { $0 + $1.meters }
        }
        return result
    }

    /// 估算 1RM 提升最多的动作：以这段时间第一次练的成绩为起点
    static func progress(_ sessions: [HistorySession]) -> [ReportProgress] {
        var result: [String: ReportProgress] = [:]
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            var best: [String: (name: String, kg: Double)] = [:]
            for lift in session.lifts where lift.mode == .weightReps {
                let kg = lift.sets.compactMap(HistoryRecordKind.oneRepMax.score).max() ?? 0
                if kg > best[lift.key]?.kg ?? 0 { best[lift.key] = (lift.name, kg) }
            }
            for (key, b) in best {
                result[key, default: ReportProgress(key: key, name: b.name, points: [])].points.append(.init(date: session.start, kg: b.kg))
            }
        }
        return result.values.filter { $0.gain > 0.01 }.sorted { ($0.gain, $1.name) > ($1.gain, $0.name) }
    }

    /// 最长连续有训练的周数
    static func streakWeeks(_ dates: [Date], calendar: Calendar = .training) -> Int {
        let weeks = Set(dates.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start }).sorted()
        var longest = 0, current = 0
        var expected: Date?
        for week in weeks {
            current = week == expected ? current + 1 : 1
            longest = max(longest, current)
            expected = calendar.date(byAdding: .weekOfYear, value: 1, to: week)
        }
        return longest
    }

    static func timeName(hour: Int) -> String {
        switch hour {
        case 5..<9: tr("清晨")
        case 9..<12: tr("上午")
        case 12..<14: tr("中午")
        case 14..<18: tr("下午")
        case 18..<23: tr("晚上")
        default: tr("深夜")
        }
    }

    /// 出现最多的一项；并列取先出现的
    static func mostCommon<T: Hashable>(_ items: [T]) -> T? {
        var counts: [T: Int] = [:]
        for item in items { counts[item, default: 0] += 1 }
        let top = counts.values.max()
        return items.first { counts[$0] == top }
    }

    /// 热力图深浅：0 没练，1...4 依次为 30 分钟以内、30–60、60–90、90 以上
    static func heatLevel(minutes: Int) -> Int {
        switch minutes {
        case ..<1: 0
        case ..<30: 1
        case ..<60: 2
        case ..<90: 3
        default: 4
        }
    }
}
