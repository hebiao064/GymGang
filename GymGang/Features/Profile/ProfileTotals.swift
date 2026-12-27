import Foundation

/// 「我的」顶部的累计数据
struct ProfileTotals: Equatable {
    var sessions = 0
    var days = 0
    var seconds = 0.0
    var volumeKg = 0.0
    /// 到目前为止没有中断的周数
    var streakWeeks = 0

    init() {}
    init(_ workouts: [StatsData.WorkoutRow], now: Date = Date(), calendar: Calendar = .training) {
        sessions = workouts.count
        days = Set(workouts.map { calendar.startOfDay(for: $0.start) }).count
        seconds = workouts.reduce(0) { $0 + $1.seconds }
        volumeKg = workouts.reduce(0) { $0 + $1.volumeKg }
        streakWeeks = Self.streak(workouts.map(\.start), now: now, calendar: calendar)
    }

    /// 本周还没练不算中断，从上周往前数
    static func streak(_ dates: [Date], now: Date = Date(), calendar: Calendar = .training) -> Int {
        let weeks = Set(dates.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start })
        guard var week = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        func previous(_ d: Date) -> Date { calendar.date(byAdding: .weekOfYear, value: -1, to: d) ?? .distantPast }
        if !weeks.contains(week) { week = previous(week) }
        var count = 0
        while weeks.contains(week) {
            count += 1
            week = previous(week)
        }
        return count
    }
}
