import Foundation

enum PlanText {
    /// 45 秒 / 20 分钟 / 1 分 30 秒
    static func seconds(_ seconds: Int) -> String {
        let (m, s) = (seconds / 60, seconds % 60)
        return m == 0 ? tr("\(s) 秒") : s == 0 ? tr("\(m) 分钟") : tr("\(m) 分 \(s) 秒")
    }

    static func distance(_ meters: Double) -> String {
        meters < 1000 ? tr("\(Int(meters)) 米") : "\((meters / 1000).formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")))) km"
    }

}

extension PlannedExercise {
    /// 例：热身 2 组 + 4 组 × 8 次 · 60 kg
    func summary(mode: TrackingMode, unit: WeightUnit, rest: Bool = false) -> String {
        let work = sets.filter { $0.kind != .warmup }
        var head = warmupSets > 0 ? tr("热身 \(warmupSets) 组 + ") : ""
        var parts: [String] = []
        if mode.usesReps {
            let (lo, hi) = (work.map(\.reps).min() ?? 0, work.map(\.reps).max() ?? 0)
            head += lo == hi ? tr("\(work.count) 组 × \(lo) 次") : tr("\(work.count) 组 · \(lo)–\(hi) 次")
        } else {
            head += work.count == 1 ? PlanText.seconds(durationSeconds) : tr("\(work.count) 组 × \(PlanText.seconds(durationSeconds))")
        }
        parts.append(head)
        if distanceMeters > 0 { parts.append(PlanText.distance(distanceMeters)) }
        // 没写重量的组沿用上次，不是 0 公斤
        let weights = work.map(\.weightKg).filter { $0 > 0 }
        if let hi = weights.max(), let lo = weights.min() {
            let text = lo == hi ? unit.text(hi) : "\(unit.number(lo))–\(unit.text(hi))"
            let load = mode == .bodyweight ? tr("负重 \(text)") : mode == .assisted ? tr("辅助 \(text)") : text
            parts.append(weights.count < work.count ? tr("部分组 \(load)") : load)
        }
        if rest, restSeconds > 0 { parts.append(tr("休息 \(PlanText.seconds(restSeconds))")) }
        return parts.joined(separator: " · ")
    }
}

extension Date {
    /// 1/5 周一 / Mon 1/5
    var planDayText: String {
        let c = Calendar.training.dateComponents([.month, .day], from: self)
        let date = "\(c.month ?? 0)/\(c.day ?? 0)"
        return AppLanguage.current == .zh ? "\(date) \(planWeekdayText)" : "\(planWeekdayText) \(date)"
    }
    var planWeekdayText: String { WeekdayText.short(Calendar.training.component(.weekday, from: self)) }
    /// 今天 / 明天 / 1/5 周一
    var relativePlanText: String {
        let cal = Calendar.training
        if cal.isDateInToday(self) { return tr("今天") }
        if cal.isDateInTomorrow(self) { return tr("明天") }
        if cal.isDateInYesterday(self) { return tr("昨天") }
        return planDayText
    }
}
