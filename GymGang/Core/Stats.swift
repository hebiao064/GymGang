import Foundation

struct SetRecord: Equatable {
    var weightKg: Double
    var reps: Int
    var isWarmup = false
}

/// 纯计算，不依赖数据库，便于测试
enum Stats {
    /// Epley 公式：w × (1 + r / 30)。次数越高误差越大，仅供参考。
    static func oneRepMax(weightKg: Double, reps: Int) -> Double {
        guard weightKg > 0, reps > 0 else { return 0 }
        return reps == 1 ? weightKg : weightKg * (1 + Double(reps) / 30)
    }

    /// 训练容量 = Σ 重量 × 次数，不含热身组
    static func volume(_ sets: [SetRecord]) -> Double {
        sets.filter { !$0.isWarmup }.reduce(0) { $0 + $1.weightKg * Double($1.reps) }
    }

    static func bestOneRepMax(_ sets: [SetRecord]) -> Double {
        sets.filter { !$0.isWarmup }.map { oneRepMax(weightKg: $0.weightKg, reps: $0.reps) }.max() ?? 0
    }

    struct WeekPoint: Identifiable {
        let start: Date
        var volumeKg: Double
        var id: Date { start }
    }

    /// 最近 count 周的每周容量，没有训练的周补 0
    static func weekly(_ items: [(date: Date, volumeKg: Double)], count: Int, now: Date = Date(), calendar: Calendar = .training) -> [WeekPoint] {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        var points = (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek).map { WeekPoint(start: $0, volumeKg: 0) }
        }
        for item in items {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: item.date)?.start,
                  let i = points.firstIndex(where: { $0.start == start }) else { continue }
            points[i].volumeKg += item.volumeKg
        }
        return points
    }
}

extension Calendar {
    /// 一周从周一开始
    static var training: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = .app
        c.firstWeekday = 2
        return c
    }
}

enum WeightUnit: String, CaseIterable, Identifiable {
    case kg, jin, lb
    var id: String { rawValue }
    var label: String { self == .jin ? tr("斤") : rawValue }
    var title: String {
        switch self {
        case .kg: tr("公斤 (kg)")
        case .jin: tr("斤")
        case .lb: tr("磅 (lb)")
        }
    }
    private var perKg: Double {
        switch self {
        case .kg: 1
        case .jin: 2
        case .lb: 2.2046226218
        }
    }
    func fromKg(_ kg: Double) -> Double { kg * perKg }
    func toKg(_ value: Double) -> Double { value / perKg }
    /// 最多两位小数，去掉多余的 0
    func number(_ kg: Double) -> String {
        fromKg(kg).formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
    /// 杠铃、哑铃的重量。按公斤记的换成磅会带零头（75 kg = 165.35 lb），没有这样的片，显示整数
    func load(_ kg: Double) -> String {
        let value = fromKg(kg), quarter = value * 4
        return self == .lb && abs(quarter - quarter.rounded()) > 0.02 ? "\(Int(value.rounded()))" : number(kg)
    }
    func text(_ kg: Double) -> String { "\(number(kg)) \(label)" }
    func volume(_ kg: Double) -> String {
        "\(fromKg(kg).formatted(.number.precision(.fractionLength(0)).locale(.app))) \(label)"
    }
    /// 解析输入框文字；空白视为 0，非法返回 nil
    func parse(_ text: String) -> Double? {
        let s = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if s.isEmpty { return 0 }
        guard let v = Double(s), v.isFinite, v >= 0, v < 10000 else { return nil }
        return toKg(v)
    }
}

func durationText(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
