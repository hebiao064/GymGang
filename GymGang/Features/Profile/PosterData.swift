import Foundation

/// 海报要显示的内容，全是值，渲染时不再读数据库
struct PosterData: Equatable {
    struct Row: Equatable {
        var name: String
        var sets: Int
        /// 每组明细，相同的连续几组合并
        var detail: String
        /// 成绩最好的一组
        var best = ""
    }
    var title: String
    var date: Date
    var duration: TimeInterval
    var volumeKg: Double
    var sets: Int
    var rows: [Row]
    /// 0...1，练得越多越深
    var muscles: [Muscle: Double]

    init(_ session: HistorySession, unit: WeightUnit) {
        title = session.name
        date = session.start
        duration = session.duration
        volumeKg = session.volumeKg
        rows = session.lifts.map { lift in
            // 只做了热身的动作也要显示出来
            let sets = lift.workingSets.isEmpty ? lift.sets : lift.workingSets
            return Row(name: lift.name, sets: sets.count, detail: Self.detail(sets, mode: lift.mode, unit: unit),
                       best: Self.best(sets, mode: lift.mode).map { tr("最好 ") + HistoryText.set($0, mode: lift.mode, unit: unit) } ?? "")
        }
        sets = rows.reduce(0) { $0 + $1.sets }
        muscles = HistoryMath.intensity(HistoryMath.muscleSets(session.lifts, assist: 0.5))
        if muscles.isEmpty, session.lifts.contains(where: { $0.muscle == .cardio }) { muscles = [.cardio: 1] }
    }

    /// 「80 kg × 8（3 组）、82.5 kg × 6」
    static func detail(_ sets: [HistorySet], mode: TrackingMode, unit: WeightUnit) -> String {
        var groups: [(text: String, count: Int)] = []
        for set in sets {
            let text = HistoryText.set(set, mode: mode, unit: unit)
            if groups.last?.text == text { groups[groups.count - 1].count += 1 } else { groups.append((text, 1)) }
        }
        return groups.map { $0.count > 1 ? tr("\($0.text)（\($0.count) 组）") : $0.text }.joined(separator: tr("、"))
    }

    /// 有氧和计时看时长，辅助动作重量越小越好，其他先比重量再比次数
    static func best(_ sets: [HistorySet], mode: TrackingMode) -> HistorySet? {
        func score(_ s: HistorySet) -> (Double, Int) {
            switch mode {
            case .cardio, .duration: (Double(s.seconds), 0)
            case .assisted: (-s.weightKg, s.reps)
            case .weightReps, .bodyweight: (s.weightKg, s.reps)
            }
        }
        return sets.max { score($0) < score($1) }
    }

    /// 固定高度的版式放不下时，最后一行改成「还有 n 个」
    static func visibleCount(total: Int, capacity: Int) -> Int { total <= capacity ? total : max(0, capacity - 1) }
}

enum PosterLayout: String, CaseIterable, Identifiable {
    case long, card
    var id: String { rawValue }
    var title: String { self == .long ? tr("长图") : tr("竖版 3:4") }
}

struct PosterOptions: Equatable {
    var layout = PosterLayout.long
    var showsVolume = true
    var showsDuration = true
    var showsDetail = true
    var showsMuscles = true
    /// 显示在底部，空则不显示
    var nickname = ""
}
