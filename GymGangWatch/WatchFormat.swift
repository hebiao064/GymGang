import SwiftUI

/// 重量单位，换算与手机一致
enum WatchUnit: String {
    case kg, jin, lb

    init(_ raw: String) { self = WatchUnit(rawValue: raw) ?? .kg }

    var label: String { self == .jin ? tr("斤") : rawValue }
    private var perKg: Double {
        switch self {
        case .kg: 1
        case .jin: 2
        case .lb: 2.2046226218
        }
    }
    /// 表冠转一格的重量
    var step: Double { self == .kg ? 0.5 : 1 }
    func fromKg(_ kg: Double) -> Double { kg * perKg }
    func toKg(_ value: Double) -> Double { value / perKg }
    func number(_ kg: Double) -> String { plainNumber(fromKg(kg)) }
    /// 12345 → "1.2万 kg"
    func volume(_ kg: Double) -> String { "\(WidgetSnapshot.compact(fromKg(kg))) \(label)" }
}

extension WatchLibrary {
    /// 单侧要挂的片。不是杠铃动作或还没到杆重时为空
    func plates(_ key: String, kg: Double) -> [Double]? {
        guard let bar = exercise(key)?.bar else { return nil }
        let isPounds = unit == WatchUnit.lb.rawValue, scale = isPounds ? WatchUnit.lb : .kg
        return PlateCalculator.solve(target: scale.fromKg(kg), bar: scale.fromKg(bar), plates: PlateRack.plates(isPounds: isPounds, missing: missingPlates))?.perSide ?? []
    }
}

/// 最多两位小数，去掉多余的 0
func plainNumber(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
}

func clockText(_ seconds: TimeInterval) -> String {
    let s = max(0, Int(seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

extension WatchValues {
    /// 「62.5×8」这样的一行摘要
    func text(_ mode: WatchMode, unit: WatchUnit) -> String {
        switch mode {
        case .weightReps: return "\(unit.number(weightKg))×\(reps)"
        case .bodyweight: return weightKg > 0 ? "+\(unit.number(weightKg))×\(reps)" : tr("\(reps) 次", "reps")
        case .assisted: return "−\(unit.number(weightKg))×\(reps)"
        case .duration:
            let time = clockText(TimeInterval(seconds))
            return weightKg > 0 ? "\(time) +\(unit.number(weightKg))" : time
        case .cardio:
            var parts: [String] = []
            if seconds > 0 { parts.append(clockText(TimeInterval(seconds))) }
            if meters > 0 { parts.append("\(plainNumber(meters / 1000)) km") }
            return parts.isEmpty ? "—" : parts.joined(separator: " · ")
        }
    }

    var kindTitle: String? {
        switch kind {
        case "warmup": tr("热身组")
        case "drop": tr("递减组")
        case "failure": tr("力竭组")
        default: nil
        }
    }
}

extension WatchEntry {
    /// 「第 2 组」「热身组」；序号只数正式组
    func title(of set: WatchSet) -> String {
        if let title = set.values.kindTitle { return title }
        let index = sets.firstIndex { $0.id == set.id } ?? 0
        return tr("第 \(sets.prefix(index + 1).filter { $0.values.kindTitle == nil }.count) 组")
    }

    /// 「第 2 组」和「共 4 组」；热身组和其他组分开数
    func position(of set: WatchSet) -> (title: String, total: String) {
        let same = sets.filter { $0.values.isWarmup == set.values.isWarmup }
        let n = (same.firstIndex { $0.id == set.id } ?? 0) + 1
        return set.values.isWarmup ? (tr("热身 \(n)"), tr("共 \(same.count) 组热身")) : (tr("第 \(n) 组"), tr("共 \(same.count) 组"))
    }
}

/// 一组里能用表冠调的数值
enum SetField: Hashable, CaseIterable {
    case weight, reps, seconds, distance, incline

    static func fields(for mode: WatchMode) -> [SetField] {
        switch mode {
        case .weightReps, .bodyweight, .assisted: [.weight, .reps]
        case .duration: [.seconds, .weight]
        case .cardio: [.seconds, .distance, .incline]
        }
    }

    func label(_ mode: WatchMode, unit: WatchUnit) -> String {
        switch self {
        case .weight:
            switch mode {
            case .weightReps: unit.label
            case .assisted: tr("辅助 \(unit.label)")
            default: tr("负重 \(unit.label)")
            }
        case .reps: tr("次")
        case .seconds: tr("时长")
        case .distance: "km"
        case .incline: tr("坡度")
        }
    }

    /// 读屏用的完整名称
    func spokenName(_ mode: WatchMode) -> String {
        switch self {
        case .weight: mode == .assisted ? tr("辅助重量") : mode == .weightReps ? tr("重量") : tr("负重")
        case .reps: tr("次数")
        case .seconds: tr("时长")
        case .distance: tr("距离，公里")
        case .incline: tr("坡度或档位")
        }
    }

    func step(_ mode: WatchMode, unit: WatchUnit, isBarbell: Bool = false) -> Double {
        switch self {
        // 杠铃两边一起加片，和手机上的加减一样大
        case .weight: isBarbell ? LoadStep.size(isPounds: unit == .lb, isJin: unit == .jin) : unit.step
        case .reps: 1
        case .seconds: mode == .cardio ? 60 : 5
        case .distance: 0.1
        case .incline: 0.5
        }
    }

    var maximum: Double {
        switch self {
        case .weight: 1500
        case .reps: 999
        case .seconds: 6 * 3600
        case .distance: 200
        case .incline: 40
        }
    }

    func value(_ v: WatchValues, unit: WatchUnit) -> Double {
        switch self {
        case .weight: unit.fromKg(v.weightKg)
        case .reps: Double(v.reps)
        case .seconds: Double(v.seconds)
        case .distance: v.meters / 1000
        case .incline: v.incline
        }
    }

    func write(_ value: Double, to v: inout WatchValues, unit: WatchUnit) {
        switch self {
        case .weight: v.weightKg = unit.toKg(value)
        case .reps: v.reps = Int(value.rounded())
        case .seconds: v.seconds = Int(value.rounded())
        case .distance: v.meters = (value * 1000).rounded()
        case .incline: v.incline = value
        }
    }

    func text(_ v: WatchValues, unit: WatchUnit) -> String {
        self == .seconds ? clockText(TimeInterval(v.seconds)) : plainNumber(value(v, unit: unit))
    }
}
