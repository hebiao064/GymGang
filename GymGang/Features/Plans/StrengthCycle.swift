import Foundation

/// 通用 9 周力量周期：积累 3 周 → 减量 → 强化 3 周 → 减量 → 测试。
/// 每周 3 练：深蹲日、卧推日、硬拉日。重量 = 1RM × 百分比。
enum StrengthCycle {
    static let key = "strength_9"
    static let weeks = 9

    struct Maxes: Hashable {
        var squat: Double = 0
        var bench: Double = 0
        var deadlift: Double = 0
        /// 配重的最小间隔（kg）
        var step: Double = 2.5
        var isComplete: Bool { squat > 0 && bench > 0 && deadlift > 0 }
    }

    struct Scheme: Equatable {
        var percent: Double
        var sets: Int
        var reps: Int
    }

    static func phase(week: Int) -> String {
        switch week {
        case 1...3: tr("积累")
        case 4, 8: tr("减量")
        case 5...7: tr("强化")
        default: tr("测试")
        }
    }

    /// 主项
    static func heavy(week: Int) -> Scheme {
        switch week {
        case 1: Scheme(percent: 0.70, sets: 4, reps: 6)
        case 2: Scheme(percent: 0.725, sets: 4, reps: 6)
        case 3: Scheme(percent: 0.75, sets: 5, reps: 5)
        case 4: Scheme(percent: 0.60, sets: 3, reps: 5)
        case 5: Scheme(percent: 0.80, sets: 4, reps: 4)
        case 6: Scheme(percent: 0.825, sets: 4, reps: 3)
        case 7: Scheme(percent: 0.875, sets: 4, reps: 2)
        default: Scheme(percent: 0.65, sets: 3, reps: 3)
        }
    }

    /// 同一周内的第二次，重量轻、次数多
    static func light(week: Int) -> Scheme {
        switch week {
        case 1: Scheme(percent: 0.60, sets: 3, reps: 8)
        case 2: Scheme(percent: 0.625, sets: 3, reps: 8)
        case 3: Scheme(percent: 0.65, sets: 3, reps: 8)
        case 4: Scheme(percent: 0.50, sets: 2, reps: 8)
        case 5: Scheme(percent: 0.675, sets: 3, reps: 6)
        case 6: Scheme(percent: 0.70, sets: 3, reps: 5)
        case 7: Scheme(percent: 0.725, sets: 3, reps: 4)
        default: Scheme(percent: 0.55, sets: 2, reps: 5)
        }
    }

    /// 取到 step 的整数倍；没填 1RM 时为 0
    static func weight(_ max: Double, _ percent: Double, step: Double = 2.5) -> Double {
        guard max > 0, step > 0 else { return 0 }
        return Swift.max(step, (max * percent / step).rounded() * step)
    }

    /// 热身重量不低于空杠（20 kg / 45 lb），也不超过正式重量
    static func warmup(_ max: Double, _ percent: Double, work: Double, step: Double = 2.5) -> Double {
        let bar = step > 0 ? (20 / step).rounded(.up) * step : 0
        return Swift.max(weight(max, percent, step: step), Swift.min(bar, work))
    }

    /// 磅制按 5 lb 配重
    static func step(for unit: WeightUnit) -> Double { unit == .lb ? unit.toKg(5) : 2.5 }

    static func days(week: Int, maxes: Maxes) -> [PlanDay] {
        let step = maxes.step
        guard week < weeks else {
            return [test(trKey("测试深蹲"), "squat", maxes.squat, step), test(trKey("测试卧推"), "bench_press", maxes.bench, step), test(trKey("测试硬拉"), "deadlift", maxes.deadlift, step)]
        }
        let easy = [4, 8].contains(week)
        let (h, l) = (heavy(week: week), light(week: week))
        /// 没写明休息的用动作的推荐值
        func extra(_ key: String, _ reps: Int, rest: Int? = nil) -> PlannedExercise {
            var item = PlannedExercise(key, easy ? 2 : 3, reps, rest: rest ?? RestAdvice.builtIn(key).defaultSeconds)
            item.followsDefaultRest = rest == nil
            return item
        }
        var plank = extra("plank", 0, rest: 60)
        plank.durationSeconds = 45
        return [
            PlanDay(title: trKey("深蹲日"), items: [main("squat", maxes.squat, h, step), volume("bench_press", maxes.bench, l, step), extra("leg_curl", 10), extra("chest_supported_row", 10), plank]),
            PlanDay(title: trKey("卧推日"), items: [main("bench_press", maxes.bench, h, step), extra("barbell_row", 8, rest: 120), extra("db_shoulder_press", 10), extra("face_pull", 15, rest: 60), extra("triceps_pushdown", 12, rest: 60)]),
            PlanDay(title: trKey("硬拉日"), items: [main("deadlift", maxes.deadlift, h, step), volume("squat", maxes.squat, l, step), extra("lat_pulldown", 10), extra("db_curl", 12, rest: 60), extra("back_extension", 12, rest: 60)]),
        ]
    }

    private static func percentText(_ p: Double) -> String { "\((p * 100).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US"))))%" }

    private static func main(_ key: String, _ max: Double, _ s: Scheme, _ step: Double) -> PlannedExercise {
        let kg = weight(max, s.percent, step: step)
        let warmups = [(0.4, 5), (0.55, 3)].map { PlannedSet(reps: $0.1, weightKg: warmup(max, $0.0, work: kg, step: step), kind: .warmup) }
        let work = Array(repeating: PlannedSet(reps: s.reps, weightKg: kg), count: s.sets)
        return PlannedExercise(key, sets: warmups + work, rest: 180, note: tr("1RM 的 \(percentText(s.percent))"))
    }
    private static func volume(_ key: String, _ max: Double, _ s: Scheme, _ step: Double) -> PlannedExercise {
        PlannedExercise(key, sets: Array(repeating: PlannedSet(reps: s.reps, weightKg: weight(max, s.percent, step: step)), count: s.sets), rest: 120, note: tr("1RM 的 \(percentText(s.percent))，动作放稳"))
    }
    /// 第 9 周：逐步加到新的单次最大重量
    private static func test(_ name: String, _ key: String, _ max: Double, _ step: Double) -> PlanDay {
        let opener = weight(max, 0.95, step: step), current = weight(max, 1, step: step)
        // 重量轻时 102.5% 取整后可能还是原来的 1RM，至少要多一档才算突破
        let record = max > 0 ? Swift.max(weight(max, 1.025, step: step), current + step) : 0
        let warmups = [(0.5, 5), (0.7, 3), (0.85, 1)].map { PlannedSet(reps: $0.1, weightKg: warmup(max, $0.0, work: opener, step: step), kind: .warmup) }
        let sets = warmups + [opener, current, record].map { PlannedSet(reps: 1, weightKg: $0) }
        return PlanDay(title: name, items: [PlannedExercise(key, sets: sets, rest: 240, note: tr("请人保护。前一次轻松就再加 2.5 kg，动作变形就停"))])
    }
}
