import Foundation

/// 身体数据的纯计算，不依赖界面和数据库
enum BodyMath {
    struct Point: Identifiable, Equatable {
        let date: Date
        var value: Double
        /// 7 日移动平均
        var average: Double = 0
        var id: Date { date }
    }

    static func bmi(weightKg: Double, heightCm: Double) -> Double? {
        guard weightKg > 0, heightCm > 0 else { return nil }
        let m = heightCm / 100
        return weightKg / (m * m)
    }

    static func age(birthYear: Int, now: Date = Date(), calendar: Calendar = .training) -> Int? {
        let year = calendar.component(.year, from: now)
        guard birthYear > 0, birthYear <= year else { return nil }
        return year - birthYear
    }

    /// 每天只留当天最后一次记录，并算出移动平均（窗口为含当天在内的 7 天）
    static func daily(_ records: [(date: Date, value: Double)], window: Int = 7, calendar: Calendar = .training) -> [Point] {
        var points: [Point] = []
        for r in records.sorted(by: { $0.date < $1.date }) {
            let day = calendar.startOfDay(for: r.date)
            if points.last?.date == day { points[points.count - 1].value = r.value } else { points.append(Point(date: day, value: r.value)) }
        }
        var first = 0
        for i in points.indices {
            let start = calendar.date(byAdding: .day, value: 1 - window, to: points[i].date) ?? points[i].date
            while points[first].date < start { first += 1 }
            points[i].average = points[first...i].reduce(0) { $0 + $1.value } / Double(i - first + 1)
        }
        return points
    }

    /// 点太多时等间隔抽样，保留最后一个点
    static func thin(_ points: [Point], limit: Int = 200) -> [Point] {
        guard limit > 0, points.count > limit else { return points }
        let step = Int((Double(points.count) / Double(limit)).rounded(.up))
        let last = points.count - 1
        return points.enumerated().filter { (last - $0.offset) % step == 0 }.map(\.element)
    }

    static func nearest(_ points: [Point], to date: Date) -> Point? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// 坐标轴刻度取在每一段的中间，首尾标签不会被裁掉
    static func ticks(in range: ClosedRange<Date>, count: Int = 4) -> [Date] {
        let length = range.upperBound.timeIntervalSince(range.lowerBound)
        guard count > 0, length > 0 else { return [range.lowerBound] }
        return (0..<count).map { range.lowerBound.addingTimeInterval(length * (Double($0) + 0.5) / Double(count)) }
    }

    /// 上下各留一点空白；数值全相同时也有高度
    static func yDomain(_ values: [Double]) -> ClosedRange<Double> {
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        let pad = max((hi - lo) * 0.15, max(abs(hi) * 0.01, 0.5))
        return max(0, lo - pad)...(hi + pad)
    }
}

// MARK: - 显示

extension BodyMetricKind {
    /// 左右成对的部位
    static var pairs: [(title: String, left: BodyMetricKind, right: BodyMetricKind)] { [
        (tr("上臂"), .leftArm, .rightArm), (tr("前臂", "size"), .leftForearm, .rightForearm),
        (tr("大腿"), .leftThigh, .rightThigh), (tr("小腿", "size"), .leftCalf, .rightCalf),
    ] }

    /// 不分左右的围度
    static func girths(for gender: Gender) -> [BodyMetricKind] {
        [.neck, .shoulderWidth] + (gender == .female ? [.upperBust, .lowerBust] : [.chest]) + [.waist, .hip]
    }

    /// 存储值 → 用户看到的数
    func display(_ value: Double, unit: WeightUnit) -> Double { self.unit == .mass ? unit.fromKg(value) : value }
    func stored(_ shown: Double, unit: WeightUnit) -> Double { self.unit == .mass ? unit.toKg(shown) : shown }

    /// 公斤秤常精确到 0.05，其余一位小数足够
    func fraction(_ unit: WeightUnit) -> Int { self.unit == .mass && unit == .kg ? 2 : 1 }

    func unitLabel(_ unit: WeightUnit) -> String {
        switch self.unit {
        case .mass: unit.label
        case .percent: "%"
        case .length: "cm"
        }
    }

    func number(_ value: Double, unit: WeightUnit) -> String {
        Self.format(display(value, unit: unit), fraction: fraction(unit))
    }
    func text(_ value: Double, unit: WeightUnit) -> String { "\(number(value, unit: unit)) \(unitLabel(unit))" }

    /// 变化量，带正负号；四舍五入后为 0 显示「持平」
    func changeText(_ delta: Double, unit: WeightUnit) -> String {
        let shown = number(abs(delta), unit: unit)
        if shown == "0" { return tr("持平") }
        return "\(delta > 0 ? "+" : "−")\(shown) \(unitLabel(unit))"
    }

    /// 合理范围，用来挡住手误和单位选错
    var validRange: ClosedRange<Double> {
        switch self.unit {
        case .mass: 1...500
        case .percent: 1...80
        case .length: 5...300
        }
    }

    static func format(_ value: Double, fraction: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(0...fraction)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
}

enum BodyDate {
    /// 11/16
    static func short(_ date: Date, calendar: Calendar = .training) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 0)/\(c.day ?? 0)"
    }
    /// 2026/11/16，英文 Nov 16, 2026
    static func full(_ date: Date, calendar: Calendar = .training) -> String {
        if AppLanguage.current == .en { return date.formatted(.dateTime.year().month().day().locale(.app)) }
        return "\(calendar.component(.year, from: date))/\(short(date, calendar: calendar))"
    }
    /// 今天 / 昨天 / 11/16，跨年时带年份
    static func friendly(_ date: Date, now: Date = Date(), calendar: Calendar = .training) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return tr("今天") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return tr("昨天") }
        return calendar.isDate(date, equalTo: now, toGranularity: .year) ? short(date, calendar: calendar) : full(date, calendar: calendar)
    }
    static func days(from: Date, to: Date, calendar: Calendar = .training) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }
}
