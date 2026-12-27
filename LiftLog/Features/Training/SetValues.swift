import Foundation

/// 一组的可编辑数值。训练中直接读写 SetEntry，编辑历史时先写在草稿里，两边共用同一套输入界面。
struct SetValues: Equatable {
    var weightKg: Double = 0
    var reps = 0
    var durationSeconds = 0
    var distanceMeters: Double = 0
    var incline: Double = 0
    var rpe: Double = 0
    var kind = SetKind.normal

    var distanceKm: Double {
        get { distanceMeters / 1000 }
        set { distanceMeters = newValue * 1000 }
    }

    /// 填够了才算完成过一组
    func isFilled(_ mode: TrackingMode) -> Bool {
        switch mode {
        case .weightReps, .bodyweight, .assisted: reps > 0
        case .duration: durationSeconds > 0
        case .cardio: durationSeconds > 0 || distanceMeters > 0
        }
    }

    /// 「62.5×8」这样的一行摘要
    func text(_ mode: TrackingMode, unit: WeightUnit) -> String {
        switch mode {
        case .weightReps: return "\(unit.number(weightKg))×\(reps)"
        case .bodyweight: return weightKg > 0 ? "+\(unit.number(weightKg))×\(reps)" : tr("\(reps) 次", "reps")
        case .assisted: return "−\(unit.number(weightKg))×\(reps)"
        case .duration:
            let time = durationText(TimeInterval(durationSeconds))
            return weightKg > 0 ? "\(time) +\(unit.number(weightKg))" : time
        case .cardio:
            var parts: [String] = []
            if durationSeconds > 0 { parts.append(durationText(TimeInterval(durationSeconds))) }
            if distanceMeters > 0 { parts.append("\(Self.number(distanceKm)) km") }
            if incline > 0 { parts.append(tr("坡度 \(Self.number(incline))")) }
            return parts.isEmpty ? "—" : parts.joined(separator: " · ")
        }
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
}

extension SetEntry {
    var values: SetValues {
        get {
            SetValues(weightKg: weightKg, reps: reps, durationSeconds: durationSeconds, distanceMeters: distanceMeters, incline: incline, rpe: rpe, kind: kind)
        }
        set {
            // 只写有变化的字段，避免无关界面跟着刷新
            if weightKg != newValue.weightKg { weightKg = newValue.weightKg }
            if reps != newValue.reps { reps = newValue.reps }
            if durationSeconds != newValue.durationSeconds { durationSeconds = newValue.durationSeconds }
            if distanceMeters != newValue.distanceMeters { distanceMeters = newValue.distanceMeters }
            if incline != newValue.incline { incline = newValue.incline }
            if rpe != newValue.rpe { rpe = newValue.rpe }
            if kind != newValue.kind { kind = newValue.kind }
        }
    }
}
