import Foundation

enum CoachPref {
    /// Int，剩余课时不多于这个数就提醒
    static let lowLessons = "coachLowLessons"
    static let defaultLowLessons = 3
}

/// 一次上课记录的值快照
struct CoachLesson: Equatable {
    var date: Date
    var count = 1
    var sets = 0
    var volumeKg: Double = 0
}

enum CoachRange: String, CaseIterable, Identifiable {
    case week, month, year, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .week: tr("周")
        case .month: tr("月")
        case .year: tr("年")
        case .custom: tr("自定义")
        }
    }
    private var component: Calendar.Component? {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        case .custom: nil
        }
    }

    /// 往前或往后翻一期；自定义没有上一期
    func shift(_ date: Date, by value: Int, calendar: Calendar = .training) -> Date {
        component.flatMap { calendar.date(byAdding: $0, value: value, to: date) } ?? date
    }

    /// anchor 所在的那一周、月、年；自定义用 from 到 to，含首尾两天
    func period(anchor: Date, from: Date, to: Date, calendar: Calendar = .training) -> StatsPeriod {
        guard let component, let interval = calendar.dateInterval(of: component, for: anchor) else {
            return StatsPeriod(.custom, firstWorkout: nil, from: from, to: to, calendar: calendar)
        }
        return StatsPeriod(.custom, firstWorkout: nil, from: interval.start, to: interval.end.addingTimeInterval(-1), calendar: calendar)
    }

    func title(_ period: StatsPeriod, calendar: Calendar = .training) -> String {
        let c = calendar.dateComponents([.year, .month], from: period.start)
        return switch self {
        case .week, .custom: StatsFormat.fullSpan(period, calendar: calendar)
        case .month: MonthText.year(c.year ?? 0, c.month ?? 1)
        case .year: tr("\(c.year ?? 0)年")
        }
    }
}

/// 一段时间内的上课统计
struct CoachStats: Equatable {
    struct Bar: Equatable, Identifiable {
        var label: String
        /// 浮层里的完整时间段
        var span: String
        var total = Total()
        var id: String { label }
    }
    struct Total: Equatable {
        /// 上课次数，一条记录算一次
        var sessions = 0
        /// 扣掉的课时
        var lessons = 0
        var sets = 0
        var volumeKg: Double = 0

        mutating func add(_ l: CoachLesson) {
            sessions += 1
            lessons += l.count
            sets += l.sets
            volumeKg += l.volumeKg
        }
    }
    var total = Total()
    var bars: [Bar] = []

    init(_ lessons: [CoachLesson], in period: StatsPeriod, calendar: Calendar = .training) {
        let list = lessons.filter { period.contains($0.date) }
        list.forEach { total.add($0) }
        let last = calendar.date(byAdding: .day, value: -1, to: period.end) ?? period.end
        let isMultiYear = calendar.component(.year, from: period.start) != calendar.component(.year, from: last)
        bars = period.buckets(calendar: calendar).map { start, end in
            var bar = Bar(label: StatsFormat.axisLabel(start, bucket: period.bucket, multiYear: isMultiYear, calendar: calendar),
                          span: StatsFormat.span(start, end, bucket: period.bucket, calendar: calendar))
            for l in list where l.date >= start && l.date < end { bar.total.add(l) }
            return bar
        }
    }

    /// 坐标轴只标其中几个，避免挤在一起；柱子很多时避开两端，否则标签会被截断
    static func axisLabels(_ labels: [String]) -> [String] {
        let limit = labels.contains { $0.count > 5 } ? 4 : 7
        let step = Swift.max(1, Int((Double(labels.count) / Double(limit)).rounded(.up)))
        return stride(from: step / 2, to: labels.count, by: step).filter { $0 + step / 2 <= labels.count }.map { labels[$0] }
    }
}

enum CoachMath {
    static func isLow(remaining: Int, purchased: Int, threshold: Int) -> Bool { purchased > 0 && remaining <= threshold }

    /// 搜索姓名、电话、目标；空格隔开的每个词都要出现
    static func matches(name: String, phone: String, goal: String, query: String) -> Bool {
        let text = "\(name)\n\(phone)\n\(phone.filter { !$0.isWhitespace && $0 != "-" })\n\(goal)".lowercased()
        return query.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }
}
