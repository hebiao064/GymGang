import Foundation

/// 统计页的数字与日期写法
enum StatsFormat {
    private static var locale: Locale { .app }

    private static func number(_ v: Double, _ fraction: Int = 0) -> String {
        v.formatted(.number.precision(.fractionLength(0...fraction)).locale(locale))
    }

    /// 十万以上用「万」，一亿以上用「亿」；英文用 K 和 M
    static func compact(_ v: Double, fraction: Int = 0) -> String {
        if AppLanguage.current == .en, v >= 1e5 { return L10n.short(v) }
        if v >= 1e8 { return number(v / 1e8, 2) + " 亿" }   // l10n: 英文在上面一行
        if v >= 1e5 { return number(v / 1e4, 1) + " 万" }   // l10n: 同上
        return number(v, fraction)
    }

    static func volume(_ kg: Double, _ unit: WeightUnit) -> String { "\(compact(unit.fromKg(kg))) \(unit.label)" }

    /// 估算重量保留一位小数
    static func weight(_ kg: Double, _ unit: WeightUnit) -> String { "\(number(unit.fromKg(kg), 1)) \(unit.label)" }

    static func sets(_ v: Double) -> String { number(v, 1) }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        let hours = minutes / 60
        if hours == 0 { return tr("\(minutes) 分钟") }
        if hours >= 100 || minutes % 60 == 0 { return tr("\(number(Double(hours))) 小时") }
        return tr("\(hours) 小时 \(minutes % 60) 分")
    }

    static func distance(_ meters: Double) -> String {
        meters >= 1000 ? tr("\(number(meters / 1000, 2)) 公里") : tr("\(number(meters)) 米")
    }

    /// 带正负号的变化比例
    static func change(_ ratio: Double) -> String {
        if ratio >= 10 { return tr("+\(compact(ratio)) 倍") }
        let percent = Int((ratio * 100).rounded())
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }

    static func day(_ date: Date, calendar: Calendar = .training) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 0)/\(c.day ?? 0)"
    }

    /// 坐标轴短标签
    static func axisLabel(_ start: Date, bucket: StatsPeriod.Bucket, multiYear: Bool, calendar: Calendar = .training) -> String {
        let c = calendar.dateComponents([.year, .month], from: start)
        return switch bucket {
        case .day, .week: day(start, calendar: calendar)
        case .month: multiYear ? "\(c.year ?? 0)/\(c.month ?? 0)" : MonthText.short(c.month ?? 1)
        case .year: "\(c.year ?? 0)"
        }
    }

    /// 浮层里的完整时间段
    static func span(_ start: Date, _ end: Date, bucket: StatsPeriod.Bucket, calendar: Calendar = .training) -> String {
        let c = calendar.dateComponents([.year, .month], from: start)
        let last = calendar.date(byAdding: .day, value: -1, to: end) ?? end
        return switch bucket {
        case .day: day(start, calendar: calendar)
        case .week: last > start ? "\(day(start, calendar: calendar))–\(day(last, calendar: calendar))" : day(start, calendar: calendar)
        case .month: MonthText.year(c.year ?? 0, c.month ?? 1)
        case .year: tr("\(c.year ?? 0)年")
        }
    }

    /// 整个统计区间；跨年时带上年份
    static func fullSpan(_ period: StatsPeriod, calendar: Calendar = .training) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: period.end) ?? period.end
        let a = calendar.component(.year, from: period.start), b = calendar.component(.year, from: last)
        if a == b { return "\(day(period.start, calendar: calendar))–\(day(last, calendar: calendar))" }
        return "\(a)/\(day(period.start, calendar: calendar))–\(b)/\(day(last, calendar: calendar))"
    }

    /// 今天 / 昨天 / N 天前
    static func ago(_ date: Date, now: Date = Date(), calendar: Calendar = .training) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case ...0: tr("今天")
        case 1: tr("昨天")
        default: tr("\(days) 天前")
        }
    }

    /// 精确到小时的将来时刻，如「明天 18 点」
    static func moment(_ date: Date, now: Date = Date(), calendar: Calendar = .training) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let prefix = switch days {
        case ...0: tr("今天")
        case 1: tr("明天")
        case 2: tr("后天")
        default: day(date, calendar: calendar)
        }
        if AppLanguage.current == .en { return "\(prefix) \(clockText(calendar.dateInterval(of: .hour, for: date)?.start ?? date))" }
        return "\(prefix) \(calendar.component(.hour, from: date)) 点"   // l10n: 英文在上面一行
    }
}
