import Foundation

// 每个动作推荐的组间休息。整个 App 只在这里定义：训练、模板、内置计划和发给手表的资料都从这里取。
//
// 默认休息的先后：这个动作单独设过的 > 设置里统一设的 > 推荐值 > 通用的 90 秒，见 Exercise.effectiveRest。
// 界面上标「（推荐）」用 RestAdvice.label；某个动作推荐多少秒用 exercise.recommendedRest。
//
// 依据（美国运动医学会 ACSM、美国体能协会 NSCA 和系统综述）：
// - 大重量主项 3–5 分钟，其他大动作至少 2–3 分钟，辅助动作 1–2 分钟：ACSM 2009，doi.org/10.1249/MSS.0b013e3181915670
// - 近极限重量下，卧推歇 3–5 分钟、夹胸歇 2 分钟次数才稳得住：Senna 2016，doi.org/10.1519/JSC.0000000000001142
// - 有训练经验的人歇 2 分钟以上力量涨得更多：Grgic 2018，doi.org/10.1007/s40279-017-0788-x
// - 增肌歇 60 秒以上略好，超过 90 秒看不出差别：Singer 2024，doi.org/10.3389/fspor.2024.1429789
// - 每组 10–15 次的肌耐力训练歇 1 分钟以内：ACSM 2009
// - 弯举、提踵这类单关节动作 1–2 分钟：NSCA PTQ 10.1.3，nsca.com/education/articles/ptq/manipulate-rest-intervals-to-maximize-strength-training
// - 壶铃和负重行走 90 秒到 3 分钟：没有专门的对照研究，参考 barbend.com/kettlebell-strength-circuit

/// 休息分档，原始值是秒数
enum RestTier: Int, CaseIterable {
    /// 深蹲、卧推、硬拉，以及重量或行程不输给它们的做法
    case mainLift = 180
    /// 其他大重量杠铃动作，包括要减重量做的三大项变式和奥林匹克举
    case heavy = 150
    /// 哑铃、挂片、史密斯的多关节动作，引体和双杠
    case compound = 120
    /// 插片器械和绳索的多关节动作、较轻的徒手动作、大肌群的单关节动作
    case supported = 90
    /// 小肌群单关节动作、负重或悬垂的核心动作
    case small = 60
    /// 徒手核心、臀部激活、原地心肺
    case light = 45

    var seconds: Int { rawValue }
}

enum RestAdvice: Equatable {
    case recommended(RestTier)
    /// 一直做到结束的有氧，没有组间休息
    case notApplicable
    /// 自建动作的信息不够，不猜
    case unknown

    /// 没有推荐也没有自己设过时用的时长
    static let fallback = 90

    var seconds: Int? { if case .recommended(let tier) = self { tier.seconds } else { nil } }

    /// 没有自己设过时用多久
    var defaultSeconds: Int {
        switch self {
        case .recommended(let tier): tier.seconds
        case .notApplicable: 0
        case .unknown: Self.fallback
        }
    }

    // MARK: 内置动作

    static func builtIn(_ key: String) -> RestAdvice { catalog[key] ?? .unknown }

    static let catalog: [String: RestAdvice] = {
        var result: [String: RestAdvice] = [:]
        func add(_ keys: String, _ advice: RestAdvice) {
            for key in keys.split(whereSeparator: \.isWhitespace) {
                assert(result[String(key)] == nil, "动作重复归档：\(key)")   // l10n: 只给开发看
                result[String(key)] = advice
            }
        }
        for (tier, keys) in tiers { add(keys, .recommended(tier)) }
        add(continuous, .notApplicable)
        return result
    }()

    /// 新增内置动作时要在这里归一档，测试会检查有没有漏
    private static let tiers: [(RestTier, String)] = [
        (.mainLift, """
            bench_press wide_bench
            squat low_bar_squat
            deadlift sumo_deadlift deficit_deadlift rack_pull
            """),
        (.heavy, """
            paused_bench incline_bench decline_bench floor_press close_grip_bench
            paused_squat front_squat box_squat
            romanian_deadlift stiff_leg_deadlift hip_thrust
            barbell_row pendlay_row underhand_row t_bar_row
            ohp seated_ohp push_press
            power_clean clean_and_jerk snatch thruster muscle_up
            """),
        (.compound, """
            db_bench incline_db_bench decline_db_bench neutral_db_bench
            hammer_chest_press hammer_incline_press smith_bench smith_incline_bench smith_close_grip_bench
            chest_dip triceps_dip
            db_row chest_supported_row chest_supported_t_bar hammer_row hammer_pulldown smith_row
            pull_up chin_up neutral_pull_up
            good_morning db_romanian_deadlift
            goblet_squat db_squat db_sumo_squat leg_press hack_squat pendulum_squat belt_squat smith_squat
            barbell_lunge lunge walking_lunge db_step_up bulgarian_split_squat smith_split_squat nordic_curl
            smith_hip_thrust
            db_shoulder_press arnold_press hammer_shoulder_press smith_shoulder_press handstand_push_up
            kettlebell_clean_press turkish_get_up sled_push
            """),
        (.supported, """
            chest_press_machine assisted_dip push_up incline_push_up decline_push_up
            db_fly incline_db_fly db_pullover pec_deck cable_crossover low_cable_fly high_cable_fly
            machine_row seated_row single_arm_cable_row inverted_row
            lat_pulldown close_grip_pulldown reverse_grip_pulldown single_arm_pulldown assisted_pull_up straight_arm_pulldown
            back_extension_machine back_extension
            seated_leg_press pistol_squat leg_extension leg_curl seated_leg_curl sissy_squat
            db_hip_thrust hip_thrust_machine cable_pull_through
            shoulder_press_machine pike_push_up upright_row
            jm_press bench_dip diamond_push_up
            farmer_walk kettlebell_swing
            """),
        (.small, """
            plate_squeeze
            lateral_raise seated_lateral_raise lateral_raise_machine cable_lateral_raise front_raise cable_front_raise
            rear_delt_fly reverse_pec_deck cable_rear_delt_fly face_pull
            barbell_shrug shrug hammer_shrug smith_shrug cable_shrug y_raise
            barbell_curl ez_curl preacher_curl drag_curl db_curl incline_db_curl hammer_curl concentration_curl db_preacher_curl
            curl_machine cable_curl rope_hammer_curl high_cable_curl band_curl
            skull_crusher overhead_extension db_skull_crusher db_kickback triceps_machine
            triceps_pushdown bar_pushdown overhead_cable_extension single_arm_pushdown
            wrist_curl reverse_wrist_curl reverse_curl db_wrist_curl dead_hang gripper
            calf_raise seated_calf_raise leg_press_calf_raise smith_calf_raise db_calf_raise bodyweight_calf_raise
            hip_adduction hip_abduction glute_kickback_machine cable_kickback cable_hip_abduction glute_bridge single_leg_glute_bridge
            bodyweight_squat wall_sit band_pull_down
            hanging_leg_raise hanging_knee_raise cable_crunch cable_woodchop pallof_press crunch_machine ab_wheel russian_twist db_side_bend
            burpee battle_rope
            """),
        (.light, """
            crunch sit_up reverse_crunch lying_leg_raise bicycle_crunch v_up dead_bug plank side_plank hollow_hold
            superman band_pull_apart
            donkey_kick side_leg_raise clamshell band_walk
            mountain_climber jumping_jack jump_rope
            """),
    ]
    private static let continuous = "treadmill_run incline_walk outdoor_run stationary_bike elliptical rowing_machine stair_climber swimming cycling"

    // MARK: 自建动作

    /// 按肌群、器材和记录方式归档。拿不准就不推荐，也不会归进三大项那一档。
    static func custom(muscle: Muscle, sub: SubMuscle?, secondary: [Muscle], equipment: Equipment, mode: TrackingMode) -> RestAdvice {
        if muscle == .cardio || equipment == .cardioMachine || mode == .cardio { return .notApplicable }
        if muscle == .core { return .recommended(mode == .weightReps ? .small : .light) }
        // 计时的可能是静力支撑、搬运，也可能是拉伸
        if mode == .duration { return .unknown }
        switch muscle {
        case .biceps, .triceps, .forearms, .calves, .traps:
            // 手臂动作带上胸背才算多关节，用杠铃时重量大，像窄距卧推
            guard secondary.contains(where: [.chest, .back].contains) else { return .recommended(.small) }
            return .recommended([.barbell, .smith].contains(equipment) ? .compound : .supported)
        default: break
        }
        if let sub, [.sideDelt, .rearDelt, .gluteMed, .adductors].contains(sub) { return .recommended(.small) }
        // 大肌群没填辅助肌群时，分不出是推、拉、蹲还是飞鸟、腿屈伸
        guard !secondary.isEmpty else { return .unknown }
        let partners: [Muscle] = switch muscle {
        case .chest, .shoulders: [.triceps]
        case .back: [.biceps, .legs, .glutes]
        case .legs: [.glutes, .back]
        case .glutes: [.legs, .back]
        default: secondary
        }
        guard secondary.contains(where: partners.contains) else { return .recommended(.supported) }
        if mode == .assisted { return .recommended(.supported) }
        return switch equipment {
        case .barbell: .recommended(.heavy)
        case .dumbbell, .plateLoaded, .smith, .tBar, .kettlebell: .recommended(.compound)
        // 徒手练背还带二头的多半是引体向上
        case .bodyweight where muscle == .back && secondary.contains(.biceps): .recommended(.compound)
        case .machine, .cable, .bodyweight: .recommended(.supported)
        case .band: .recommended(.small)
        case .cardioMachine, .other: .unknown
        }
    }

    // MARK: 显示

    /// 可选的时长，加上推荐的和当前的（以前可能存过不在列表里的）
    static func options(_ presets: [Int], including extra: Int?...) -> [Int] {
        Set(presets + extra.compactMap { $0 }.filter { $0 > 0 }).sorted()
    }

    /// 「3 分钟（推荐）」。text 是这一档平时的文字
    static func label(_ text: String, _ seconds: Int, recommended: Int?) -> String {
        seconds == recommended ? tr("\(text)（推荐）") : text
    }
}

extension Exercise {
    var restAdvice: RestAdvice {
        isCustom ? .custom(muscle: muscle, sub: subMuscle, secondary: secondary, equipment: equipment, mode: mode) : .builtIn(seedKey)
    }

    /// 推荐的组间休息秒数；不适用或信息不够时为 nil
    var recommendedRest: Int? { restAdvice.seconds }

    /// 新加入训练、模板或计划时用的组间休息。用户设过的优先，0 表示不计时。
    func effectiveRest(_ defaults: UserDefaults = .standard) -> Int {
        if defaultRest > 0 { return defaultRest }
        let uniform = defaults.integer(forKey: Pref.defaultRest)
        return uniform > 0 ? uniform : restAdvice.defaultSeconds
    }

    /// 用它换掉 old 时休息多久。原来的只是 old 的默认值时，换成自己的默认值；计划写明的、用户改过的和超级组的照旧。
    func rest(replacing old: Exercise?, _ seconds: Int, inSuperset: Bool) -> Int {
        defaultRest > 0 || (!inSuperset && seconds == old?.effectiveRest()) ? effectiveRest() : seconds
    }
}

extension PlannedExercise {
    /// 计划没写明休息的，换成用户自己设过的时长；没设过就是推荐值。写明的不动。
    func resolvingRest(_ byKey: [String: Exercise]) -> PlannedExercise {
        guard followsDefaultRest else { return self }
        var item = self
        if let exercise = byKey[exerciseKey] { item.restSeconds = exercise.effectiveRest() }
        item.followsDefaultRest = false
        return item
    }
}
