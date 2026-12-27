import Foundation

/// 一组的数据快照。历史页和图表只读快照，不直接碰数据库对象。
struct LoggedSet: Equatable {
    var kind = SetKind.normal
    /// 输入的重量（负重或辅助重量）
    var weightKg: Double = 0
    /// 实际负荷：自重动作含体重，辅助动作已减去辅助重量
    var loadKg: Double = 0
    /// 自重和辅助动作没有体重数据时为 false：负荷不完整，不能拿来估算 1RM
    var loadKnown = true
    var reps = 0
    var seconds = 0
    var meters: Double = 0
    var incline: Double = 0
    var rpe: Double = 0
}

/// 某个动作在一次训练里的记录
struct ExerciseSession: Identifiable {
    var id = UUID()
    var date: Date
    var title = ""
    var note = ""
    var sets: [LoggedSet]
    /// 不含热身组
    var workingSets: [LoggedSet] { sets.filter { $0.kind != .warmup } }
}

/// 图表可选的指标。数值统一用 kg、秒、米，展示时再换算。
enum ProgressMetric: String, CaseIterable, Identifiable {
    case oneRepMax, maxWeight, addedWeight, assistWeight, volume, maxReps, totalReps
    case longest, totalTime, distance, speed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneRepMax: tr("估算 1RM")
        case .maxWeight: tr("最大重量")
        case .addedWeight: tr("最大负重")
        case .assistWeight: tr("最小辅助")
        case .volume: tr("容量")
        case .maxReps: tr("单组次数")
        case .totalReps: tr("总次数")
        case .longest: tr("最长一组")
        case .totalTime: tr("总时长")
        case .distance: tr("距离")
        case .speed: tr("平均速度")
        }
    }

    static func options(for mode: TrackingMode) -> [ProgressMetric] {
        switch mode {
        case .weightReps: [.oneRepMax, .maxWeight, .volume, .totalReps]
        case .bodyweight: [.maxReps, .totalReps, .addedWeight, .oneRepMax, .volume]
        case .assisted: [.assistWeight, .maxReps, .totalReps, .oneRepMax, .volume]
        case .duration: [.longest, .totalTime, .addedWeight]
        case .cardio: [.distance, .totalTime, .speed]
        }
    }

    /// 这次训练没有对应数据时返回 nil，图上不画 0
    func value(_ session: ExerciseSession) -> Double? {
        let sets = session.workingSets
        let value: Double? = switch self {
        case .oneRepMax: sets.filter(\.loadKnown).map { Stats.oneRepMax(weightKg: $0.loadKg, reps: $0.reps) }.max()
        case .maxWeight: sets.filter { $0.reps > 0 }.map(\.loadKg).max()
        case .addedWeight: sets.map(\.weightKg).max()
        case .assistWeight: sets.filter { $0.reps > 0 }.map(\.weightKg).min()
        case .volume: sets.reduce(0) { $0 + $1.loadKg * Double($1.reps) }
        case .maxReps: sets.map { Double($0.reps) }.max()
        case .totalReps: sets.reduce(0) { $0 + Double($1.reps) }
        case .longest: sets.map { Double($0.seconds) }.max()
        case .totalTime: sets.reduce(0) { $0 + Double($1.seconds) }
        case .distance: sets.reduce(0) { $0 + $1.meters }
        case .speed: Self.speed(sets)
        }
        guard let value, value.isFinite else { return nil }
        // 辅助重量减到 0 是最好的成绩，要保留
        return value > 0 || (self == .assistWeight && !sets.isEmpty) ? value : nil
    }

    /// 米/秒；只算同时记了时长和距离的组
    static func speed(_ sets: [LoggedSet]) -> Double? {
        let valid = sets.filter { $0.seconds > 0 && $0.meters > 0 }
        guard !valid.isEmpty else { return nil }
        return valid.reduce(0) { $0 + $1.meters } / Double(valid.reduce(0) { $0 + $1.seconds })
    }

    func unitLabel(_ unit: WeightUnit) -> String {
        switch self {
        case .oneRepMax, .maxWeight, .addedWeight, .assistWeight, .volume: unit.label
        case .maxReps, .totalReps: tr("次")
        case .longest, .totalTime: tr("分钟")
        case .distance: "km"
        case .speed: "km/h"
        }
    }

    /// 图表 y 轴上的数值
    func plotValue(_ value: Double, _ unit: WeightUnit) -> Double {
        switch self {
        case .oneRepMax, .maxWeight, .addedWeight, .assistWeight, .volume: unit.fromKg(value)
        case .maxReps, .totalReps: value
        case .longest, .totalTime: value / 60
        case .distance: value / 1000
        case .speed: value * 3.6
        }
    }

    func text(_ value: Double, _ unit: WeightUnit) -> String {
        switch self {
        case .volume: unit.volume(value)
        case .longest, .totalTime: durationText(value)
        case .maxReps, .totalReps: tr("\(Int(value)) 次", "reps")
        case .oneRepMax: "\(Self.decimal(unit.fromKg(value), 1)) \(unit.label)"
        case .maxWeight, .addedWeight, .assistWeight: unit.text(value)
        case .distance: "\(Self.decimal(value / 1000, 2)) km"
        case .speed: "\(Self.decimal(value * 3.6, 1)) km/h"
        }
    }

    /// 「估算 1RM 趋势（kg）」
    func chartTitle(_ unit: WeightUnit) -> String {
        let space = title.last?.isASCII == true ? " " : ""
        return tr("\(title)\(space)趋势（\(unitLabel(unit))）")
    }

    static func decimal(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(0...digits)).locale(Locale(identifier: "en_US")))
    }
}

enum ProgressRange: String, CaseIterable, Identifiable {
    case month, quarter, half, year, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .month: tr("1 个月")
        case .quarter: tr("3 个月")
        case .half: tr("6 个月")
        case .year: tr("1 年")
        case .all: tr("全部")
        }
    }
    func start(now: Date = Date()) -> Date {
        let months = switch self {
        case .month: 1
        case .quarter: 3
        case .half: 6
        case .year: 12
        case .all: 0
        }
        guard months > 0 else { return .distantPast }
        // 从那天零点算起，否则当天早些时候的训练会被漏掉
        return Calendar.training.date(byAdding: .month, value: -months, to: Calendar.training.startOfDay(for: now)) ?? .distantPast
    }
}

enum ExerciseProgress {
    struct Point: Identifiable, Equatable {
        let id: UUID
        let date: Date
        let value: Double
    }

    /// 从旧到新
    static func points(_ sessions: [ExerciseSession], metric: ProgressMetric, since start: Date) -> [Point] {
        sessions.filter { $0.date >= start }
            .compactMap { s in metric.value(s).map { Point(id: s.id, date: s.date, value: $0) } }
            .sorted { $0.date < $1.date }
    }

    struct Record: Identifiable, Equatable {
        let title: String
        let value: String
        let date: Date
        var id: String { title }
    }

    /// 历史最好的一次；辅助重量是越小越好
    static func best(_ sessions: [ExerciseSession], metric: ProgressMetric) -> Point? {
        let all = points(sessions, metric: metric, since: .distantPast)
        // 成绩相同取最早那次，那天才是破纪录的日子
        return all.reduce(nil) { best, p in
            guard let best else { return p }
            return (metric == .assistWeight ? p.value < best.value : p.value > best.value) ? p : best
        }
    }

    static func records(_ sessions: [ExerciseSession], mode: TrackingMode, unit: WeightUnit) -> [Record] {
        ProgressMetric.options(for: mode).compactMap { metric in
            best(sessions, metric: metric).map {
                Record(title: sumMetrics.contains(metric) ? tr("单次训练\(metric.title)") : metric.title, value: metric.text($0.value, unit), date: $0.date)
            }
        }
    }

    /// 把一次训练的各组加起来的指标
    private static let sumMetrics: Set<ProgressMetric> = [.volume, .totalReps, .totalTime, .distance]

    struct RepMax: Identifiable, Equatable {
        /// 目标次数
        let reps: Int
        let weightKg: Double
        /// 实际做到的次数，可能比目标多
        let actualReps: Int
        let date: Date
        var id: Int { reps }
    }

    /// 1–12RM 实测最好：至少做到 n 次的最大重量。没有数据的次数不返回。
    static func repMaxes(_ sessions: [ExerciseSession], upTo limit: Int = 12) -> [RepMax] {
        let sets = sessions.sorted { $0.date < $1.date }.flatMap { s in s.workingSets.map { (set: $0, date: s.date) } }
        return (1...limit).compactMap { n in
            var best: RepMax?
            for (set, date) in sets where set.reps >= n && set.loadKg > 0 && set.loadKnown {
                if let b = best, (set.loadKg, set.reps) <= (b.weightKg, b.actualReps) { continue }
                best = RepMax(reps: n, weightKg: set.loadKg, actualReps: set.reps, date: date)
            }
            return best
        }
    }

    /// 合并来自同一组的相邻次数：一组 60 kg × 8 是最好成绩时，1–8RM 只占一行
    static func grouped(_ items: [RepMax]) -> [(label: String, best: RepMax)] {
        var runs: [(first: Int, last: Int, best: RepMax)] = []
        for item in items {
            if let run = runs.last, run.last + 1 == item.reps, run.best.weightKg == item.weightKg, run.best.actualReps == item.actualReps, run.best.date == item.date {
                runs[runs.count - 1].last = item.reps
            } else {
                runs.append((item.reps, item.reps, item))
            }
        }
        return runs.map { ($0.first == $0.last ? "\($0.first)RM" : "\($0.first)–\($0.last)RM", $0.best) }
    }

    /// 横轴刻度：在首尾之间均匀取几天，标签相同的只留一个
    static func ticks(from first: Date, to last: Date, count: Int = 4) -> [Date] {
        let span = last.timeIntervalSince(first)
        guard span > 0, count > 1 else { return [first] }
        var seen = Set<String>()
        return (0..<count).map { first.addingTimeInterval(span * Double($0) / Double(count - 1)) }
            .filter { seen.insert(dayLabel($0, span: span)).inserted }
    }

    /// 一年以内 "11/16"，更长 "2026/11"
    static func dayLabel(_ date: Date, span: TimeInterval) -> String {
        let c = Calendar.training.dateComponents([.year, .month, .day], from: date)
        return span > 366 * 86400 ? "\(c.year ?? 0)/\(c.month ?? 0)" : "\(c.month ?? 0)/\(c.day ?? 0)"
    }

    /// 完整日期 "2026/11/16"
    static func fullDate(_ date: Date) -> String {
        if AppLanguage.current == .en { return date.formatted(.dateTime.year().month().day().locale(.app)) }
        let c = Calendar.training.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)/\(c.month ?? 0)/\(c.day ?? 0)"
    }

    /// 一组怎么显示，如 "60 kg × 8"、"+10 kg × 8"、"5.2 km · 30:00"
    static func text(_ set: LoggedSet, mode: TrackingMode, unit: WeightUnit) -> String {
        switch mode {
        case .weightReps: return "\(unit.text(set.weightKg)) × \(set.reps)"
        case .bodyweight: return set.weightKg > 0 ? "+\(unit.text(set.weightKg)) × \(set.reps)" : tr("\(set.reps) 次", "reps")
        case .assisted: return set.weightKg > 0 ? tr("辅助 \(unit.text(set.weightKg)) × \(set.reps)") : tr("\(set.reps) 次", "reps")
        case .duration: return durationText(TimeInterval(set.seconds)) + (set.weightKg > 0 ? " · \(unit.text(set.weightKg))" : "")
        case .cardio:
            var parts: [String] = []
            if set.meters > 0 { parts.append("\(ProgressMetric.decimal(set.meters / 1000, 2)) km") }
            if set.seconds > 0 || set.meters <= 0 { parts.append(durationText(TimeInterval(set.seconds))) }
            if set.incline > 0 { parts.append(tr("坡度 \(ProgressMetric.decimal(set.incline, 1))")) }
            return parts.joined(separator: " · ")
        }
    }
}
