import Foundation

/// 经期相关的纯计算。只做日期统计，不是医学判断。
enum CycleMath {
    struct Period: Equatable, Identifiable {
        let start: Date
        var end: Date
        let days: Int
        var id: Date { start }
    }
    /// 一个完整周期：从一次经期开始到下一次开始
    struct Cycle: Equatable, Identifiable {
        let start: Date
        let length: Int
        /// 间隔过长多半是漏记，不计入平均
        var isCounted: Bool { length <= CycleMath.maxLength }
        var id: Date { start }
    }
    enum Prediction: Equatable {
        /// 数据不足，附带已有的有效周期数
        case insufficient(have: Int)
        /// 距上次记录太久
        case stale
        case ready(Forecast)
    }
    struct Forecast: Equatable {
        let next: Date
        /// 前后可能相差的天数
        let margin: Int
        let periodDays: Int
        let ovulation: ClosedRange<Date>
        /// 预计的经期最后一天
        let nextEnd: Date
    }
    struct Summary: Equatable {
        var periods: [Period] = []
        var cycles: [Cycle] = []
        var averageCycle: Int?
        var averagePeriod: Int?
        var prediction = Prediction.insufficient(have: 0)
        var forecast: Forecast? { if case .ready(let f) = prediction { f } else { nil } }
    }
    enum Phase: String { case period, follicular, ovulation, luteal, late }

    static let minCycles = 2
    static let minLength = 15
    static let maxLength = 60
    /// 只用最近几个周期算平均，更贴近当前状态
    static let recentCount = 6

    private static func days(_ a: Date, _ b: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }
    private static func add(_ n: Int, to date: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: n, to: date) ?? date
    }

    /// 存盘用当天中午。存零点的话，换到西边的时区就会整体变成前一天。
    static func stamp(_ day: Date, calendar: Calendar = .training) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
    }

    /// 把有流量的日子归并成一次次经期。
    /// 中间漏记一两天仍算同一次；距上次开始不足 15 天的零星出血不算新的经期。
    static func periods(_ bleeding: [Date], calendar: Calendar = .training) -> [Period] {
        let sorted = Set(bleeding.map { calendar.startOfDay(for: $0) }).sorted()
        var ranges: [(start: Date, end: Date)] = []
        var isSpotting = false
        var previous: Date?
        for day in sorted {
            defer { previous = day }
            guard let last = ranges.last, let previous else {
                ranges.append((day, day))
                continue
            }
            if !isSpotting, days(previous, day, calendar) <= 3 {
                ranges[ranges.count - 1].end = day
            } else {
                isSpotting = days(last.start, day, calendar) < minLength
                if !isSpotting { ranges.append((day, day)) }
            }
        }
        return ranges.map { Period(start: $0.start, end: $0.end, days: days($0.start, $0.end, calendar) + 1) }
    }

    static func summary(bleeding: [Date], today: Date = Date(), calendar: Calendar = .training) -> Summary {
        let today = calendar.startOfDay(for: today)
        var s = Summary()
        s.periods = periods(bleeding.filter { calendar.startOfDay(for: $0) <= today }, calendar: calendar)
        s.cycles = zip(s.periods, s.periods.dropFirst()).map { Cycle(start: $0.start, length: days($0.start, $1.start, calendar)) }

        let counted = s.cycles.filter(\.isCounted).suffix(recentCount).map(\.length)
        guard let last = s.periods.last, counted.count >= minCycles else {
            s.prediction = .insufficient(have: counted.count)
            return s
        }
        let average = average(counted)
        // 还在进行中的经期天数不完整，不算进平均
        let finished = s.periods.filter { days($0.end, today, calendar) > 1 }.suffix(recentCount).map(\.days)
        let periodDays = finished.isEmpty ? last.days : self.average(finished)
        s.averageCycle = average
        s.averagePeriod = periodDays

        let next = add(average, to: last.start, calendar)
        guard days(next, today, calendar) <= 30 else {
            s.prediction = .stale
            return s
        }
        // 排卵一般在下次经期前 12–16 天
        s.prediction = .ready(Forecast(
            next: next,
            margin: max(1, counted.map { abs($0 - average) }.max() ?? 1),
            periodDays: periodDays,
            ovulation: add(-16, to: next, calendar)...add(-12, to: next, calendar),
            nextEnd: add(periodDays - 1, to: next, calendar)))
        return s
    }

    private static func average(_ values: [Int]) -> Int {
        Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// 今天是周期第几天
    static func dayOfCycle(_ s: Summary, today: Date = Date(), calendar: Calendar = .training) -> Int? {
        s.periods.last.map { days($0.start, calendar.startOfDay(for: today), calendar) + 1 }
    }

    static func phase(_ s: Summary, today: Date = Date(), calendar: Calendar = .training) -> Phase? {
        guard let f = s.forecast, let last = s.periods.last, let day = dayOfCycle(s, today: today, calendar: calendar) else { return nil }
        let today = calendar.startOfDay(for: today)
        if day <= max(last.days, f.periodDays) { return .period }
        if today >= f.next { return .late }
        if f.ovulation.contains(today) { return .ovulation }
        return today < f.ovulation.lowerBound ? .follicular : .luteal
    }

    /// 月历格子，周一开头；前面的空位用 nil 补齐
    static func monthGrid(_ month: Date, calendar: Calendar = .training) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let blanks = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: blanks) + (0..<count).map { add($0, to: interval.start, calendar) }
    }
}
