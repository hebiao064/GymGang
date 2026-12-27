import Foundation

/// App 写、小组件读的数据快照
struct WidgetSnapshot: Codable, Equatable {
    /// 一天练了几次时，Day.title 里各次名称之间的分隔
    static let titleSeparator = "\n"
    struct Day: Codable, Equatable { var date: Date; var volumeKg: Double; var title: String; var minutes: Int }
    /// 计划里的一天
    struct Plan: Codable, Equatable {
        struct Item: Codable, Equatable { var name: String; var sets: Int }
        var date: Date
        var title: String
        var items: [Item] = []
        var isDone = false
    }
    /// 最近约 100 天内有训练的日子，一天一条
    var days: [Day] = []
    /// 今日计划名，空表示没有
    var todayPlan = ""
    /// 今天起两周内的计划，按日期排序
    var plans: [Plan] = []
    var unit = "kg"
    // 以下饮食数据只属于 dietDate 当天，跨天后按 0 显示（见 diet(on:)）
    var dietDate = Date.distantPast
    var kcalEaten: Double = 0
    var kcalGoal: Double = 0
    var protein: Double = 0
    var proteinGoal: Double = 0
    var carbs: Double = 0
    var carbsGoal: Double = 0
    var fat: Double = 0
    var fatGoal: Double = 0
    var waterMl: Double = 0
    var waterGoalMl: Double = 0
    var fastingStart: Date?
    var fastingTargetHours: Double = 0
    var updatedAt = Date()

    #if LOCAL_BUILD
    static let appGroup = "group.com.hebiao.gymgang.local"
    #else
    static let appGroup = "group.com.hebiao.gymgang"
    #endif
    private static let key = "widgetSnapshot"
    private static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    static func load() -> WidgetSnapshot {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) } ?? WidgetSnapshot()
    }
    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.defaults.set(data, forKey: Self.key)
    }
}

extension WidgetSnapshot {
    /// 逐字段读取，缺字段或某个字段格式变了都用默认值，兼容旧版本写下的数据
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        days = read(.days, days)
        todayPlan = read(.todayPlan, todayPlan)
        plans = read(.plans, plans)
        unit = read(.unit, unit)
        updatedAt = read(.updatedAt, updatedAt)
        dietDate = read(.dietDate, updatedAt)
        kcalEaten = read(.kcalEaten, 0)
        kcalGoal = read(.kcalGoal, 0)
        protein = read(.protein, 0)
        proteinGoal = read(.proteinGoal, 0)
        carbs = read(.carbs, 0)
        carbsGoal = read(.carbsGoal, 0)
        fat = read(.fat, 0)
        fatGoal = read(.fatGoal, 0)
        waterMl = read(.waterMl, 0)
        waterGoalMl = read(.waterGoalMl, 0)
        fastingStart = (try? c.decodeIfPresent(Date.self, forKey: .fastingStart)) ?? nil
        fastingTargetHours = read(.fastingTargetHours, 0)
    }

    struct Summary: Equatable { var count = 0; var volumeKg: Double = 0; var minutes = 0 }

    /// 某个月或某一周的汇总
    func summary(_ component: Calendar.Component, containing date: Date, calendar: Calendar) -> Summary {
        guard let range = calendar.dateInterval(of: component, for: date) else { return Summary() }
        return days.reduce(into: Summary()) { sum, day in
            guard day.date >= range.start, day.date < range.end else { return }
            sum.count += 1
            sum.volumeKg += day.volumeKg
            sum.minutes += day.minutes
        }
    }

    func day(on date: Date, calendar: Calendar) -> Day? { days.first { calendar.isDate($0.date, inSameDayAs: date) } }
    func plan(on date: Date, calendar: Calendar) -> Plan? { plans.first { calendar.isDate($0.date, inSameDayAs: date) } }
    func nextPlan(after date: Date, calendar: Calendar) -> Plan? {
        plans.first { !$0.isDone && $0.date > date && !calendar.isDate($0.date, inSameDayAs: date) }
    }

    /// 跨天后还没打开过 App 时，昨天的摄入不能算到今天
    func diet(on date: Date, calendar: Calendar) -> WidgetSnapshot {
        if calendar.isDate(dietDate, inSameDayAs: date) { return self }
        var s = self
        (s.kcalEaten, s.protein, s.carbs, s.fat, s.waterMl) = (0, 0, 0, 0, 0)
        return s
    }

    /// 断食达标时刻；没在断食则为 nil
    var fastingEnd: Date? { fastingStart.map { $0.addingTimeInterval(max(0, fastingTargetHours) * 3600) } }

    /// 一个月的日历格子：按每周首日补齐前后空格，长度是 7 的倍数（4–6 行）
    static func monthCells(containing date: Date, calendar: Calendar) -> [Date?] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let count = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        let leading = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        var cells = [Date?](repeating: nil, count: leading) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month.start) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    // 单位换算与 App 里的 WeightUnit 一致；小组件不包含 App 的代码，这里只做展示需要的部分
    var unitLabel: String { unit == "jin" ? tr("斤") : unit }
    func volumeValue(_ kg: Double) -> Double { kg * (unit == "jin" ? 2 : unit == "lb" ? 2.2046226218 : 1) }
    func volumeText(_ kg: Double) -> String { "\(Self.compact(volumeValue(kg))) \(unitLabel)" }

    /// 1234 → "1,234"，123456 → "12.3万"，英文是 "123K"
    static func compact(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if abs(value) < 9999.5 { return value.formatted(.number.precision(.fractionLength(0)).locale(.app)) }
        if AppLanguage.current == .en { return L10n.short(value) }
        let (scaled, suffix) = abs(value) < 99_995_000 ? (value / 10000, "万") : (value / 100_000_000, "亿")   // l10n: 英文在上面一行
        return scaled.formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(.app)) + suffix
    }
}
