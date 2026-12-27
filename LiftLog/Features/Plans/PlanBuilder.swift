import Foundation

/// 智能定制的输入
struct PlanRequest: Hashable {
    enum Goal: String, CaseIterable, Identifiable {
        case muscle, strength, fatLoss, shape
        var id: String { rawValue }
        var title: String {
            switch self {
            case .muscle: tr("增肌")
            case .strength: tr("力量")
            case .fatLoss: tr("减脂")
            case .shape: tr("塑形")
            }
        }
        /// 分段控件里用，英文 Build muscle 放不下
        var shortTitle: String { self == .muscle ? tr("增肌", "short") : title }
        var detail: String {
            switch self {
            case .muscle: tr("复合动作 8 次左右，小肌群 12 次左右")
            case .strength: tr("主项次数少、重量大、休息长")
            case .fatLoss: tr("节奏更快，每次训练后加一段有氧")
            case .shape: tr("次数偏高，臀部安排更多")
            }
        }
    }
    enum Experience: Int, CaseIterable, Identifiable {
        case beginner, intermediate, advanced
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .beginner: tr("不到半年")
            case .intermediate: tr("半年到两年")
            case .advanced: tr("两年以上")
            }
        }
    }

    var goal = Goal.muscle
    var experience = Experience.beginner
    var daysPerWeek = 3
    var minutes = 60
    var equipment: Set<Equipment> = Self.gym
    var hasBar = true
    var focus: Set<Muscle> = []
    var excludedMuscles: Set<Muscle> = []
    var excludedKeys: Set<String> = []
    var weeks = 8
    /// 换一批动作时加一
    var seed = 0

    static let gym: Set<Equipment> = [.barbell, .dumbbell, .plateLoaded, .smith, .machine, .cable, .cardioMachine, .bodyweight]
    static let home: Set<Equipment> = [.dumbbell, .band, .bodyweight]
    static let focusOptions: [Muscle] = [.chest, .back, .shoulders, .legs, .glutes, .biceps, .triceps, .calves, .core]
}

/// 按规则生成训练安排：先定分化，再分配每个肌群的周组数，最后挑动作。同样的输入得到同样的结果。
enum PlanBuilder {
    static let maxDailySets = 25

    // MARK: 分化

    enum Split: Hashable {
        case full, upper, lower, push, pull, legs

        var title: String {
            switch self {
            case .full: trKey("全身")
            case .upper: trKey("上肢")
            case .lower: trKey("下肢")
            case .push: trKey("推")
            case .pull: trKey("拉")
            case .legs: trKey("腿")
            }
        }
        /// 决定这一天是否成立的肌群
        var main: [Muscle] {
            switch self {
            case .full: [.legs, .chest, .back, .shoulders]
            case .upper: [.chest, .back, .shoulders]
            case .lower, .legs: [.legs, .glutes]
            case .push: [.chest, .shoulders]
            case .pull: [.back]
            }
        }
        var muscles: [Muscle] {
            switch self {
            case .full: [.legs, .chest, .back, .shoulders, .glutes, .biceps, .triceps, .calves, .core]
            case .upper: [.chest, .back, .shoulders, .biceps, .triceps]
            case .lower, .legs: [.legs, .glutes, .calves, .core]
            case .push: [.chest, .shoulders, .triceps]
            case .pull: [.back, .shoulders, .biceps]
            }
        }
    }

    static func splits(for request: PlanRequest) -> [Split] {
        let standard: [Split] = switch request.daysPerWeek {
        case ...2: [.full, .full]
        case 3: request.experience == .beginner ? [.full, .full, .full] : [.upper, .lower, .full]
        case 4: [.upper, .lower, .upper, .lower]
        case 5: [.push, .pull, .legs, .upper, .lower]
        default: [.push, .pull, .legs, .push, .pull, .legs]
        }
        // 主要肌群全被排除的那天去掉，用剩下的补足天数
        let usable = standard.filter { !$0.main.allSatisfy(request.excludedMuscles.contains) }
        guard !usable.isEmpty else { return [] }
        return standard.indices.map { usable[$0 % usable.count] }
    }

    // MARK: 组数

    private static let major: Set<Muscle> = [.chest, .back, .legs, .shoulders]

    /// 每个肌群一周的目标组数
    static func weeklyTarget(_ muscle: Muscle, _ request: PlanRequest) -> Int {
        guard !request.excludedMuscles.contains(muscle) else { return 0 }
        let e = request.experience.rawValue
        var base: Double = switch muscle {
        case .chest, .back, .legs, .shoulders: [10, 13, 16][e]
        case .glutes: request.goal == .shape ? [9, 12, 15][e] : [3, 4, 6][e]
        case .biceps, .triceps: [4, 6, 9][e]
        case .calves: [3, 5, 6][e]
        case .core: [4, 6, 6][e]
        default: 0
        }
        if request.goal == .strength { base *= 0.85 }
        if request.goal == .fatLoss { base *= 0.8 }
        if request.focus.contains(muscle) { base = max(base * 1.4, 8) }
        return min(22, Int(base.rounded()))
    }

    /// 单日组数上限，由时长和目标决定，不超过 25
    static func dailyCap(_ request: PlanRequest) -> Int {
        let secondsPerSet: Double = switch request.goal {
        case .strength: 170
        case .muscle: 135
        case .shape: 110
        case .fatLoss: 95
        }
        let usable = Double(request.minutes - 5) - (hasCardio(request) ? Double(cardioMinutes(request)) : 0)
        let cap = Int(usable * 60 / secondsPerSet)
        return min(maxDailySets - (hasCardio(request) ? 3 : 0), max(8, cap))
    }

    private static func hasCardio(_ request: PlanRequest) -> Bool { request.goal == .fatLoss && !request.excludedMuscles.contains(.cardio) }
    private static func cardioMinutes(_ request: PlanRequest) -> Int { request.minutes <= 30 ? 8 : request.minutes <= 45 ? 12 : 20 }

    /// 每天每个肌群做几组
    static func allocate(_ splits: [Split], _ request: PlanRequest) -> [[Muscle: Int]] {
        var days = splits.map { _ in [Muscle: Int]() }
        for (n, muscle) in PlanRequest.focusOptions.enumerated() {
            let target = weeklyTarget(muscle, request)
            let candidates = splits.indices.filter { splits[$0].muscles.contains(muscle) }
            guard target > 0, !candidates.isEmpty else { continue }
            // 每次至少 3 组才值得练；组数少的小肌群错开放在不同的日子
            let count = min(candidates.count, max(1, target / 3))
            for i in 0..<count {
                let day = count == candidates.count ? candidates[i] : candidates[(n + i * candidates.count / count) % candidates.count]
                days[day][muscle, default: 0] += target / count + (i < target % count ? 1 : 0)
            }
        }
        return days.map { trimmed($0, cap: dailyCap(request), focus: request.focus) }
    }

    /// 超出上限时先减小肌群，再减大肌群，最后才动重点肌群
    private static func trimmed(_ day: [Muscle: Int], cap: Int, focus: Set<Muscle>) -> [Muscle: Int] {
        var day = day
        // 单次一个肌群最多 10 组，再多意义不大
        for (m, n) in day { day[m] = min(n, 10) }
        func tier(_ m: Muscle) -> Int { focus.contains(m) ? 2 : major.contains(m) ? 1 : 0 }
        let stages: [(tier: Int, floor: Int)] = [(0, 2), (1, 4), (0, 0), (1, 3), (2, 4), (1, 2), (2, 2)]
        for stage in stages {
            while day.values.reduce(0, +) > cap {
                let pool = PlanRequest.focusOptions.filter { tier($0) == stage.tier && (day[$0] ?? 0) > stage.floor }
                // 同样多时先减排在后面的
                guard let m = pool.reversed().max(by: { day[$0]! < day[$1]! }) else { break }
                let next = day[m]! - 1
                day[m] = next < 2 ? nil : next
            }
        }
        return day
    }

    // MARK: 动作

    /// 同一类动作，按推荐程度从前到后排
    struct Pattern {
        var isCompound: Bool
        var keys: [String]
        init(_ keys: String, compound: Bool = false) {
            self.keys = keys.split(separator: " ").map(String.init)
            isCompound = compound
        }
    }

    static func patterns(_ muscle: Muscle, in split: Split) -> [Pattern] {
        let all = pool[muscle] ?? []
        guard muscle == .shoulders, all.count == 3 else { return all }
        switch split {
        case .push: return [all[0], all[1]]
        case .pull: return [all[2]]
        default: return all
        }
    }

    static let pool: [Muscle: [Pattern]] = [
        .chest: [
            Pattern("bench_press db_bench smith_bench hammer_chest_press chest_press_machine push_up assisted_dip floor_press", compound: true),
            Pattern("incline_db_bench incline_bench smith_incline_bench hammer_incline_press decline_push_up", compound: true),
            Pattern("cable_crossover pec_deck db_fly low_cable_fly incline_db_fly incline_push_up"),
        ],
        .back: [
            Pattern("lat_pulldown pull_up close_grip_pulldown neutral_pull_up hammer_pulldown assisted_pull_up chin_up band_pull_down single_arm_pulldown straight_arm_pulldown", compound: true),
            Pattern("barbell_row seated_row db_row chest_supported_row machine_row hammer_row t_bar_row smith_row single_arm_cable_row inverted_row superman", compound: true),
        ],
        .legs: [
            Pattern("squat leg_press hack_squat goblet_squat front_squat smith_squat seated_leg_press db_squat bodyweight_squat", compound: true),
            Pattern("romanian_deadlift db_romanian_deadlift stiff_leg_deadlift seated_leg_curl leg_curl nordic_curl", compound: true),
            Pattern("bulgarian_split_squat walking_lunge lunge smith_split_squat barbell_lunge db_step_up pistol_squat wall_sit", compound: true),
            Pattern("leg_extension leg_curl seated_leg_curl hip_adduction sissy_squat wall_sit"),
        ],
        .shoulders: [
            Pattern("db_shoulder_press ohp shoulder_press_machine seated_ohp smith_shoulder_press hammer_shoulder_press arnold_press pike_push_up handstand_push_up", compound: true),
            Pattern("lateral_raise cable_lateral_raise lateral_raise_machine seated_lateral_raise upright_row"),
            Pattern("face_pull reverse_pec_deck rear_delt_fly cable_rear_delt_fly band_pull_apart"),
        ],
        .glutes: [
            Pattern("hip_thrust smith_hip_thrust hip_thrust_machine db_hip_thrust single_leg_glute_bridge glute_bridge", compound: true),
            Pattern("cable_kickback hip_abduction glute_kickback_machine cable_hip_abduction band_walk clamshell side_leg_raise donkey_kick"),
            Pattern("sumo_deadlift db_sumo_squat cable_pull_through glute_bridge", compound: true),
        ],
        .biceps: [
            Pattern("barbell_curl db_curl ez_curl cable_curl curl_machine band_curl"),
            Pattern("hammer_curl incline_db_curl rope_hammer_curl preacher_curl db_preacher_curl concentration_curl"),
        ],
        .triceps: [
            Pattern("triceps_pushdown bar_pushdown triceps_machine close_grip_bench smith_close_grip_bench diamond_push_up bench_dip"),
            Pattern("overhead_cable_extension overhead_extension skull_crusher db_skull_crusher db_kickback single_arm_pushdown triceps_dip"),
        ],
        .calves: [Pattern("calf_raise seated_calf_raise leg_press_calf_raise smith_calf_raise db_calf_raise bodyweight_calf_raise")],
        .core: [
            Pattern("plank dead_bug side_plank hollow_hold pallof_press"),
            Pattern("cable_crunch hanging_knee_raise reverse_crunch crunch_machine ab_wheel lying_leg_raise hanging_leg_raise crunch bicycle_crunch"),
        ],
    ]
    /// 需要单杠或双杠
    static let needsBar: Set<String> = ["pull_up", "chin_up", "neutral_pull_up", "inverted_row", "hanging_knee_raise", "hanging_leg_raise", "triceps_dip", "chest_dip", "muscle_up", "dead_hang"]
    /// 新手先不安排，除非没有别的可选
    static let hard: Set<String> = ["pull_up", "chin_up", "neutral_pull_up", "nordic_curl", "pistol_squat", "handstand_push_up", "sissy_squat", "front_squat", "sumo_deadlift", "skull_crusher", "ab_wheel", "hanging_leg_raise", "upright_row", "triceps_dip"]

    static func isAllowed(_ key: String, _ request: PlanRequest) -> Bool {
        guard let item = PlanMath.catalog[key], !request.excludedKeys.contains(key), !request.excludedMuscles.contains(item.muscle) else { return false }
        return (item.equipment == .bodyweight || request.equipment.contains(item.equipment)) && (request.hasBar || !needsBar.contains(key))
    }

    /// 可以替换成的同肌群动作，同类的排前面
    static func alternatives(to key: String, request: PlanRequest, excluding used: Set<String>) -> [String] {
        guard let item = PlanMath.catalog[key] else { return [] }
        let groups = (pool[item.muscle] ?? []).map(\.keys)
        let same = groups.filter { $0.contains(key) }.flatMap { $0 }
        var seen: Set<String> = [key]
        return (same + groups.flatMap { $0 }).filter { isAllowed($0, request) && !used.contains($0) && seen.insert($0).inserted }
    }

    private struct Pick { var key: String, muscle: Muscle, isCompound: Bool, sets: Int }

    static func build(_ request: PlanRequest) -> [PlanDay] {
        let splits = splits(for: request)
        let allocation = allocate(splits, request)
        var random = PlanRandom(seed: UInt64(bitPattern: Int64(request.seed)))
        var usedThisWeek: Set<String> = []
        var occurrence: [Muscle: Int] = [:]
        let duplicated = Dictionary(grouping: splits, by: { $0 }).filter { $0.value.count > 1 }.keys
        var letters: [Split: Int] = [:]

        return splits.indices.compactMap { d in
            let split = splits[d]
            var picks: [Pick] = []
            for muscle in split.muscles {
                guard let sets = allocation[d][muscle] else { continue }
                let patterns = patterns(muscle, in: split)
                let start = occurrence[muscle, default: 0]
                occurrence[muscle] = start + 1
                for (j, count) in chunks(sets).enumerated() {
                    let today = Set(picks.map(\.key))
                    // 轮换动作类别；这一类没有可用动作时换下一类
                    let ordered = patterns.indices.map { patterns[(start + j + $0) % patterns.count] }
                    var choice: (key: String, compound: Bool)?
                    // 新手宁可重复简单动作，也不先排高难度动作
                    let passes: [(hard: Bool, again: Bool)] = request.experience == .beginner ? [(false, false), (false, true), (true, true)] : [(true, false), (true, true)]
                    for pass in passes where choice == nil {
                        for pattern in ordered where choice == nil {
                            let keys = pattern.keys.filter {
                                isAllowed($0, request) && !today.contains($0) && (pass.hard || !hard.contains($0)) && (pass.again || !usedThisWeek.contains($0))
                            }
                            // 第一次生成取最推荐的，换一批时在前几名里随机
                            if let key = request.seed == 0 ? keys.first : keys.prefix(4).randomElement(using: &random) { choice = (key, pattern.isCompound) }
                        }
                    }
                    if let choice {
                        usedThisWeek.insert(choice.key)
                        picks.append(Pick(key: choice.key, muscle: muscle, isCompound: choice.compound, sets: count))
                    } else if let last = picks.lastIndex(where: { $0.muscle == muscle }) {
                        // 没有更多动作可选，把组数加到已有动作上，最多 5 组
                        picks[last].sets = min(5, picks[last].sets + count)
                    }
                }
            }
            guard !picks.isEmpty else { return nil }
            var items = picks.enumerated().sorted { a, b in
                let (x, y) = (rank(a.element, request), rank(b.element, request))
                return x == y ? a.offset < b.offset : x < y
            }.map { planned($0.element, request) }
            if PlanMath.catalog[items[0].exerciseKey]?.mode == .weightReps { items[0].note = tr("先做 2 组轻重量热身") }
            if hasCardio(request), let cardio = cardio(day: d, request) { items.append(cardio) }
            var title = split.title
            if duplicated.contains(split) {
                title += " " + String(UnicodeScalar(UInt8(65 + letters[split, default: 0])))
                letters[split, default: 0] += 1
            }
            return PlanDay(title: title, items: items)
        }
    }

    static func draft(_ request: PlanRequest, days: [PlanDay]) -> PlanDraft {
        let focus = PlanRequest.focusOptions.filter(request.focus.contains).map(\.title).joined(separator: tr("、"))
        // 写实际排出来的时长：组数到量后就不再加，选 90 分钟也不一定排满
        let minutes = days.map { PlanMath.minutes($0.items) }
        let (shortest, longest) = (minutes.min() ?? 0, minutes.max() ?? 0)
        return PlanDraft(name: tr("\(request.goal.title) · 每周 \(days.count) 练"),
                         summary: tr("单次约 ") + (shortest == longest ? "" : "\(shortest)–") + tr("\(longest) 分钟") + (focus.isEmpty ? "" : tr("，重点练\(focus)")),
                         weeks: request.weeks, base: days,
                         progression: request.goal == .strength ? .addLoad : .addReps,
                         deloadEvery: request.experience == .beginner ? 0 : 4)
    }

    /// 说明哪些肌群因条件限制练得偏少
    static func warnings(_ request: PlanRequest, days: [PlanDay]) -> [String] {
        guard !days.isEmpty else { return [tr("能练的部位太少，请至少保留一个大肌群。")] }
        var sets: [Muscle: Int] = [:]
        for day in days { for (m, n) in PlanMath.primarySets(day.items) { sets[m, default: 0] += n } }
        let few = PlanRequest.focusOptions.filter { (major.contains($0) || request.focus.contains($0)) && !request.excludedMuscles.contains($0) && sets[$0, default: 0] < 6 }
        guard !few.isEmpty else { return [] }
        return [tr("\(few.map(\.title).joined(separator: tr("、")))的训练量偏少。增加天数、时长或可用器材后会更均衡。")]
    }

    // MARK: 细节

    /// 把组数拆到几个动作上，每个动作 2–4 组
    static func chunks(_ sets: Int) -> [Int] {
        guard sets > 0 else { return [] }
        let n = (sets + 3) / 4
        return (0..<n).map { sets / n + ($0 < sets % n ? 1 : 0) }
    }

    private static func rank(_ pick: Pick, _ request: PlanRequest) -> Int {
        switch pick.muscle {
        case .core: 5
        case .calves: 4
        default: (pick.isCompound ? 0 : 2) + (request.focus.contains(pick.muscle) ? 0 : 1)
        }
    }

    private static func planned(_ pick: Pick, _ request: PlanRequest) -> PlannedExercise {
        let mode = PlanMath.catalog[pick.key]?.mode ?? .weightReps
        var (reps, rest): (Int, Int) = switch (request.goal, pick.isCompound) {
        case (.muscle, true): (8, 120)
        case (.muscle, false): (12, 75)
        case (.strength, true): (5, 180)
        case (.strength, false): (10, 90)
        case (.fatLoss, true): (10, 75)
        case (.fatLoss, false): (15, 45)
        case (.shape, true): (12, 90)
        case (.shape, false): (15, 60)
        }
        if pick.muscle == .calves || pick.muscle == .core { (reps, rest) = (15, 60) }
        if mode == .bodyweight { reps = max(reps, 10) }
        let set = mode == .duration ? PlannedSet(reps: 0, durationSeconds: [30, 45, 60][request.experience.rawValue]) : PlannedSet(reps: reps)
        return PlannedExercise(pick.key, sets: Array(repeating: set, count: pick.sets), rest: rest)
    }

    private static func cardio(day: Int, _ request: PlanRequest) -> PlannedExercise? {
        let steady = ["incline_walk", "stationary_bike", "elliptical", "rowing_machine", "outdoor_run"].filter { isAllowed($0, request) }
        if !steady.isEmpty {
            return PlannedExercise(steady[day % steady.count], sets: [PlannedSet(reps: 0, durationSeconds: cardioMinutes(request) * 60)], rest: 0, note: tr("能完整说一句话的强度"))
        }
        let quick = ["jump_rope", "jumping_jack", "mountain_climber"].filter { isAllowed($0, request) }
        guard !quick.isEmpty else { return nil }
        return PlannedExercise(quick[day % quick.count], sets: Array(repeating: PlannedSet(reps: 0, durationSeconds: 40), count: 3), rest: 30)
    }
}

/// SplitMix64，可复现的随机数
struct PlanRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
