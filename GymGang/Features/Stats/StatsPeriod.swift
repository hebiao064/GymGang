import Foundation

enum StatsRange: String, CaseIterable, Identifiable {
    case weeks4, months3, months6, year1, all, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weeks4: tr("近 4 周")
        case .months3: tr("3 个月")
        case .months6: tr("半年")
        case .year1: tr("1 年")
        case .all: tr("全部")
        case .custom: tr("自定义")
        }
    }
}

/// 一段统计区间，前闭后开
struct StatsPeriod: Equatable {
    enum Bucket: Equatable {
        case day, week, month, year
        var title: String {
            switch self {
            case .day: tr("每日")
            case .week: tr("每周")
            case .month: tr("每月")
            case .year: tr("每年")
            }
        }
    }

    var start: Date
    var end: Date
    /// 等长的上一周期；「全部」没有
    var previous: DateInterval?
    var bucket: Bucket

    /// 4 周、3 个月、半年都取 7 的整数倍天，这样每根柱子都是完整的 7 天，上期对比也公平。
    /// 1 年取包含本月在内的 12 个自然月，与去年同期比较。
    init(_ range: StatsRange, now: Date = Date(), firstWorkout: Date?, from: Date = Date(), to: Date = Date(), calendar: Calendar = .training) {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        func shift(_ date: Date, _ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }
        func days(_ a: Date, _ b: Date) -> Int { calendar.dateComponents([.day], from: a, to: b).day ?? 0 }

        end = tomorrow
        switch range {
        case .weeks4: start = shift(tomorrow, -28)
        case .months3: start = shift(tomorrow, -91)
        case .months6: start = shift(tomorrow, -182)
        case .year1:
            let month = calendar.dateInterval(of: .month, for: now)?.start ?? today
            start = calendar.date(byAdding: .month, value: -11, to: month) ?? month
        case .all:
            start = calendar.startOfDay(for: min(firstWorkout ?? now, now))
        case .custom:
            start = calendar.startOfDay(for: min(from, to))
            end = shift(calendar.startOfDay(for: max(from, to)), 1)
        }

        let length = max(1, days(start, end))
        bucket = switch length {
        case ...14: .day
        case ...190: .week
        case ...1461: .month
        default: .year
        }
        switch range {
        case .all:
            previous = nil
            // 向前补齐到整周，让最后一根柱子不是残缺的一周
            if bucket == .week { start = shift(end, -(length + 6) / 7 * 7) }
        case .year1:
            if let a = calendar.date(byAdding: .year, value: -1, to: start), let b = calendar.date(byAdding: .year, value: -1, to: end) {
                previous = DateInterval(start: a, end: b)
            }
        default:
            previous = DateInterval(start: shift(start, -length), end: start)
        }
    }

    func contains(_ date: Date) -> Bool { date >= start && date < end }

    /// 每根柱子的起止时间，首尾相接覆盖整个区间
    func buckets(calendar: Calendar = .training) -> [(start: Date, end: Date)] {
        var result: [(start: Date, end: Date)] = []
        var cursor = start
        while cursor < end {
            let next: Date? = switch bucket {
            case .day: calendar.date(byAdding: .day, value: 1, to: cursor)
            case .week: calendar.date(byAdding: .day, value: 7, to: cursor)
            case .month: calendar.dateInterval(of: .month, for: cursor)?.end
            case .year: calendar.dateInterval(of: .year, for: cursor)?.end
            }
            guard let next, next > cursor else { break }
            result.append((cursor, min(next, end)))
            cursor = next
        }
        return result
    }
}
