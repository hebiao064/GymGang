import Foundation

/// 1RM 估算公式。次数越多误差越大，只在 1–30 次内有意义。
enum OneRepMaxFormula: String, CaseIterable, Identifiable {
    case epley, brzycki, lombardi
    static let validReps = 1...30
    var id: String { rawValue }
    var title: String {
        switch self {
        case .epley: "Epley"
        case .brzycki: "Brzycki"
        case .lombardi: "Lombardi"
        }
    }
    var expression: String {
        switch self {
        case .epley: tr("重量 × (1 + 次数 ÷ 30)")
        case .brzycki: tr("重量 × 36 ÷ (37 − 次数)")
        case .lombardi: tr("重量 × 次数^0.1")
        }
    }

    /// 1RM 相对该次数最大重量的倍数；做 1 次就是 1RM 本身
    private func factor(_ reps: Int) -> Double {
        guard reps > 1 else { return 1 }
        let r = Double(reps)
        return switch self {
        case .epley: 1 + r / 30
        case .brzycki: 36 / (37 - r)
        case .lombardi: pow(r, 0.1)
        }
    }

    /// 超出适用次数返回 0
    func oneRepMax(weightKg: Double, reps: Int) -> Double {
        guard weightKg > 0, Self.validReps.contains(reps) else { return 0 }
        return weightKg * factor(reps)
    }

    /// 由 1RM 反推某个次数能做的最大重量
    func weight(oneRepMax: Double, reps: Int) -> Double {
        guard oneRepMax > 0, Self.validReps.contains(reps) else { return 0 }
        return oneRepMax / factor(reps)
    }
}

/// 1RM 计算结果。formula 为空时取三个公式的平均。
struct OneRepMaxEstimate {
    let weightKg: Double
    let reps: Int
    var formula: OneRepMaxFormula?

    private var formulas: [OneRepMaxFormula] { formula.map { [$0] } ?? OneRepMaxFormula.allCases }
    private func average(_ value: (OneRepMaxFormula) -> Double) -> Double {
        formulas.map(value).reduce(0, +) / Double(formulas.count)
    }

    var oneRepMax: Double { average { $0.oneRepMax(weightKg: weightKg, reps: reps) } }

    /// 某个次数能做的最大重量
    func weight(forReps r: Int) -> Double {
        average { $0.weight(oneRepMax: $0.oneRepMax(weightKg: weightKg, reps: reps), reps: r) }
    }

    /// 某个百分比大约能做几次；超过 30 次时返回 30
    func reps(atPercent percent: Int) -> Int {
        let target = oneRepMax * Double(percent) / 100
        // 留一点余量，避免浮点误差让 100% 变成 0 次
        return OneRepMaxFormula.validReps.last { weight(forReps: $0) >= target - 1e-6 } ?? 1
    }
}

/// DOTS：按性别和体重折算三大项总成绩，便于不同体重之间比较。
/// 系数与 OpenPowerlifting 采用的一致；体重超出范围时按边界计算。
enum Dots {
    static func score(totalKg: Double, bodyWeightKg: Double, gender: Gender) -> Double {
        guard totalKg > 0, bodyWeightKg > 0 else { return 0 }
        return totalKg * coefficient(bodyWeightKg: bodyWeightKg, gender: gender)
    }

    static func coefficient(bodyWeightKg: Double, gender: Gender) -> Double {
        // 从四次项到常数项
        let c: [Double]
        let x: Double
        switch gender {
        case .male:
            c = [-0.0000010930, 0.0007391293, -0.1918759221, 24.0900756, -307.75076]
            x = min(max(bodyWeightKg, 40), 210)
        case .female:
            c = [-0.0000010706, 0.0005158568, -0.1126655495, 13.6175032, -57.96288]
            x = min(max(bodyWeightKg, 40), 150)
        }
        return 500 / c.reduce(0) { $0 * x + $1 }
    }
}

/// 三大项。每项取几种竞赛允许的做法里最好的一个。
enum BigThree: String, CaseIterable, Identifiable {
    case squat, bench, deadlift
    var id: String { rawValue }
    var title: String {
        switch self {
        case .squat: tr("深蹲")
        case .bench: tr("卧推")
        case .deadlift: tr("硬拉")
        }
    }
    var seedKeys: Set<String> {
        switch self {
        case .squat: ["squat", "low_bar_squat", "paused_squat"]
        case .bench: ["bench_press", "paused_bench", "wide_bench"]
        case .deadlift: ["deadlift", "sumo_deadlift"]
        }
    }
    /// 一键添加重点动作时用的标准动作
    var defaultKey: String {
        switch self {
        case .squat: "squat"
        case .bench: "bench_press"
        case .deadlift: "deadlift"
        }
    }
}
