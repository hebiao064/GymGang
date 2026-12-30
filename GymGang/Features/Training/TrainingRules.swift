import Foundation

// 训练相关的纯计算，不依赖界面和数据库。

/// 热身组：正式重量的 40% / 60% / 80%，次数递减
enum WarmupPlan {
    /// stepKg 是最小加重幅度，minKg 是起始重量（空杠）
    static func sets(workKg: Double, stepKg: Double = 2.5, minKg: Double = 0) -> [PlannedSet] {
        guard workKg > 0, stepKg > 0 else { return [] }
        var result: [PlannedSet] = []
        for (ratio, reps) in [(0.4, 10), (0.6, 6), (0.8, 3)] {
            let kg = max(minKg, (workKg * ratio / stepKg).rounded() * stepKg)
            // 重量很轻时几档会重合，只留递增的
            guard kg > (result.last?.weightKg ?? 0), kg < workKg else { continue }
            result.append(PlannedSet(reps: reps, weightKg: kg, kind: .warmup))
        }
        return result
    }

    /// 一组一组加热身时填多少：五成 8 个、八成 5 个，往后不超过正式组的九成、3 个。接在 before 后面，一组比一组重。
    /// stepKg 是这个动作好挂的一档，minKg 是空杠。推算不出来是 nil
    static func next(after before: [SetValues], workKg: Double, stepKg: Double = 5, fineKg: Double = 2.5, minKg: Double = 0) -> SetValues? {
        guard workKg > 0, stepKg > 0 else { return nil }
        // 和正式组一样重或更重的热身不参考，多半是整组改成热身、重量没动的
        let last = before.last { $0.weightKg > 0 && $0.weightKg < workKg - 0.01 }, top = workKg * 0.9
        func snap(_ kg: Double, _ step: Double, _ rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Double { max(minKg, minKg + ((kg - minKg) / step + (rule == .down ? 0.001 : 0)).rounded(rule) * step) }
        func isHeavier(_ kg: Double) -> Bool { kg > (last?.weightKg ?? 0) + 0.01 && kg < workKg - 0.01 }
        for (ratio, reps) in [(0.5, 8), (0.8, 5), (0.9, 3)] {
            let near = snap(workKg * ratio, stepKg), kg = near > top ? snap(top, stepKg, .down) : near
            if isHeavier(kg) { return SetValues(weightKg: kg, reps: reps, kind: .warmup) }
        }
        // 好挂的都用过了，再细一档；还是没有就停在前一组
        let kg = snap(top, min(stepKg, fineKg), .down)
        return isHeavier(kg) || (last?.weightKg ?? 0) > top && kg < workKg - 0.01 ? SetValues(weightKg: kg, reps: 3, kind: .warmup) : last
    }

    /// 模板和计划里的热身组没写重量时按正式重量推算：只有一组取一半，多组在 40%–80% 之间均匀递增
    static func weight(workKg: Double, index: Int, count: Int, stepKg: Double = 2.5, minKg: Double = 0) -> Double {
        guard workKg > 0, stepKg > 0, count > 0 else { return 0 }
        let ratio = count == 1 ? 0.5 : 0.4 + 0.4 * Double(index) / Double(count - 1)
        return min(workKg, max(minKg, (workKg * ratio / stepKg).rounded() * stepKg))
    }

    /// 常用的最小加重幅度：2.5 kg 或 5 lb
    static func stepKg(_ unit: WeightUnit) -> Double { unit == .lb ? unit.toKg(5) : 2.5 }
}

enum SupersetRule {
    struct Progress {
        var done: Int
        var total: Int
    }

    /// 刚做完一组后，这一轮是否所有动作都做到了。组数少的动作做完就不再等它。
    static func roundFinished(current: Progress, others: [Progress]) -> Bool {
        others.allSatisfy { $0.done >= min(current.done, $0.total) }
    }

    /// 按出现顺序给超级组编号 A、B、C…；只剩一个动作的不算
    static func letters(_ ids: [String]) -> [String: String] {
        var result: [String: String] = [:]
        for id in ids where !id.isEmpty && result[id] == nil && ids.filter({ $0 == id }).count > 1 {
            result[id] = String(UnicodeScalar(UInt8(65 + result.count % 26)))
        }
        return result
    }

    /// 总结页、历史和动态里都用它：「超级组 A · 2 个动作」
    static func title(_ letter: String, count: Int) -> String { tr("超级组 \(letter) · \(count) 个动作") }

    /// 新的排列顺序：把同组动作集中到组内第一个动作之后，其余相对顺序不变
    static func gathered(_ ids: [String], group: String) -> [Int] {
        let members = ids.indices.filter { ids[$0] == group }
        guard let first = members.first, !group.isEmpty else { return Array(ids.indices) }
        let others = ids.indices.filter { ids[$0] != group }
        return others.filter { $0 < first } + members + others.filter { $0 > first }
    }
}

/// 一项个人纪录
struct WorkoutPR: Equatable {
    enum Kind: String { case weight, oneRepMax, addedWeight, assist, reps, duration, distance }
    var kind: Kind
    var value: Double
    var previous: Double

    var title: String {
        switch kind {
        case .weight: tr("最大重量")
        case .oneRepMax: tr("估算 1RM")
        case .addedWeight: tr("最大负重")
        case .assist: tr("最小辅助重量")
        case .reps: tr("单组最多次数")
        case .duration: tr("最长时间")
        case .distance: tr("最远距离")
        }
    }

    func text(_ value: Double, unit: WeightUnit) -> String {
        switch kind {
        case .weight, .addedWeight, .assist: unit.text(value)
        case .oneRepMax: "\(unit.fromKg(value).formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(.app))) \(unit.label)"
        case .reps: tr("\(Int(value)) 次", "reps")
        case .duration: durationText(value)
        case .distance: "\(SetValues.number(value / 1000)) km"
        }
    }

    /// 对比这个动作本次和以往的成绩。第一次练没有可比对象，不算破纪录；热身组不参与。
    static func detect(mode: TrackingMode, current: [SetValues], history: [SetValues]) -> [WorkoutPR] {
        let now = current.filter { $0.kind != .warmup && $0.isFilled(mode) }
        let past = history.filter { $0.kind != .warmup && $0.isFilled(mode) }
        guard !now.isEmpty, !past.isEmpty else { return [] }

        // 单位换算会带来微小误差，差距要超过 0.01 才算
        func higher(_ kind: Kind, _ value: (SetValues) -> Double) -> WorkoutPR? {
            let new = now.map(value).max() ?? 0, old = past.map(value).max() ?? 0
            return new > old + 0.01 ? WorkoutPR(kind: kind, value: new, previous: old) : nil
        }
        switch mode {
        case .weightReps:
            // 弹力带等不记重量的动作比次数
            if (now + past).allSatisfy({ $0.weightKg == 0 }) { return [higher(.reps) { Double($0.reps) }].compactMap { $0 } }
            return [higher(.weight, \.weightKg), higher(.oneRepMax) { Stats.oneRepMax(weightKg: $0.weightKg, reps: $0.reps) }].compactMap { $0 }
        case .bodyweight:
            return [higher(.addedWeight, \.weightKg), higher(.reps) { Double($0.reps) }].compactMap { $0 }
        case .assisted:
            let new = now.map(\.weightKg).min() ?? 0, old = past.map(\.weightKg).min() ?? 0
            return new < old - 0.01 ? [WorkoutPR(kind: .assist, value: new, previous: old)] : []
        case .duration:
            return [higher(.duration) { Double($0.durationSeconds) }, higher(.addedWeight, \.weightKg)].compactMap { $0 }
        case .cardio:
            return [higher(.distance, \.distanceMeters), higher(.duration) { Double($0.durationSeconds) }].compactMap { $0 }
        }
    }
}
