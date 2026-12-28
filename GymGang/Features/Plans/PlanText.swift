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
            let (lo, hi) = (work.map(\.durationSeconds).min() ?? 0, work.map(\.durationSeconds).max() ?? 0)
            let time = lo == hi ? PlanText.seconds(lo) : "\(PlanText.seconds(lo))–\(PlanText.seconds(hi))"
            head += work.count == 1 ? time : tr("\(work.count) 组 × \(time)")
        }
        parts.append(head)
        if let hi = work.map(\.distanceMeters).max(), hi > 0, let lo = work.map(\.distanceMeters).min() { parts.append(lo == hi ? PlanText.distance(hi) : "\(PlanText.distance(lo))–\(PlanText.distance(hi))") }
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

    /// 只说几组：热身 2 组 + 3 组 · 休息 2 分钟
    func countText(rest: Bool = false) -> String {
        let head = (warmupSets > 0 ? tr("热身 \(warmupSets) 组 + ") : "") + tr("\(workSets) 组")
        return rest && restSeconds > 0 ? head + " · " + tr("休息 \(PlanText.seconds(restSeconds))") : head
    }

    /// 一组一组写出来：60×10 · 70×8 · 80×5 kg。每组都一样时返回 nil，一句 summary 就说清了
    func setsText(mode: TrackingMode, unit: WeightUnit) -> String? {
        let warmups = sets.filter { $0.kind == .warmup }, work = sets.filter { $0.kind != .warmup }, warmupWeights = warmups.contains { $0.weightKg > 0 }
        guard !isUniform || warmupWeights else { return nil }
        let hasWeight = sets.contains { $0.weightKg > 0 }
        func one(_ set: PlannedSet) -> String {
            let weight = set.weightKg > 0 ? unit.number(set.weightKg) : ""
            switch mode {
            // 没写重量的那组沿用上次
            case .weightReps, .assisted: return !hasWeight ? "\(set.reps)" : "\(weight.isEmpty ? tr("上次", "weight") : weight)×\(set.reps)"
            case .bodyweight: return weight.isEmpty ? "\(set.reps)" : "+\(weight)×\(set.reps)"
            case .duration: return (weight.isEmpty ? "" : "+\(weight) \(unit.label) ") + PlanText.seconds(set.durationSeconds)
            case .cardio: return [set.durationSeconds > 0 ? PlanText.seconds(set.durationSeconds) : "", set.distanceMeters > 0 ? PlanText.distance(set.distanceMeters) : ""].filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        let list = (warmupWeights ? tr("热身 \(warmups.map(one).joined(separator: " · "))") + tr("，") : "") + work.map(one).joined(separator: " · ")
        guard mode.usesReps else { return list }
        return hasWeight ? "\(list) \(unit.label)" : tr("\(list) 次", "reps")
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
