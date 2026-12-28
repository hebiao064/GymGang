import Foundation

// 计划 key 发布后不要改，已启用的计划靠它找到来源。
extension ProgramLibrary {
    static let all: [PlanTemplate] = beginner + muscle + female + fatLoss + focus + strength

    // MARK: 新手

    private static let beginner: [PlanTemplate] = [
        PlanTemplate(
            key: "basic_full_3", name: "全身基础", glyph: "新", tagline: "3 练 · 器械为主，容易上手",
            categories: [.beginner, .muscleMale], level: .beginner, weeks: 8,
            days: parse("""
            全身 A: seated_leg_press 3x12, chest_press_machine 3x12, lat_pulldown 3x12, lateral_raise_machine 3x15/60, plank 3x30s/60
            全身 B: goblet_squat 3x12, shoulder_press_machine 3x12, machine_row 3x12, seated_leg_curl 3x12/60, crunch_machine 3x15/60
            全身 C: leg_press 3x12, chest_press_machine 3x10, seated_row 3x12, back_extension 3x12/60, curl_machine 2x12/60, triceps_pushdown 2x12/60
            """),
            equipment: "健身房器械",
            audience: "刚开始去健身房，或停练半年以上的人。动作以固定轨迹的器械为主，不需要先学会自由重量。",
            schedule: "每周 3 次，中间至少隔一天，比如周一、周三、周五。每次约 45 分钟，三次内容不同，都会练到全身。",
            notes: ["前两周用很轻的重量，把动作做稳比加重更重要。", "所有组都能做到目标次数后，下次加一小格重量。", "第一次用器械时，先调好座椅高度，并记在动作备注里。"]),
        PlanTemplate(
            key: "basic_twice", name: "每周两练", glyph: "两", tagline: "2 练 · 忙的时候也能坚持",
            categories: [.beginner, .fatLoss], level: .beginner, weeks: 8,
            days: parse("""
            全身 A: goblet_squat 3x10/120, db_bench 3x10, lat_pulldown 3x10, db_romanian_deadlift 3x10, lateral_raise 2x15/60, plank 3x40s/60
            全身 B: leg_press 3x12/120, db_shoulder_press 3x10, seated_row 3x10, hip_thrust_machine 3x12, push_up 2x10/60, dead_bug 3x10/60
            """),
            equipment: "哑铃、常见器械",
            audience: "每周只能抽出两天，想维持体能或慢慢增肌的人。",
            schedule: "每周 2 次，间隔 2–3 天，比如周一和周四。每次约 50 分钟，两次加起来覆盖全身。",
            notes: ["一周只有两次，尽量不要跳过；错过了就让计划自动顺延。", "其他日子可以多走路，恢复更好。"]),
        PlanTemplate(
            key: "home_bodyweight_3", name: "居家自重", glyph: "家", tagline: "3 练 · 不需要任何器材",
            categories: [.beginner, .fatLoss], level: .beginner, weeks: 6,
            days: parse("""
            全身 A: bodyweight_squat 4x15/60, incline_push_up 4x10/60, glute_bridge 3x15/60, superman 3x12/45, plank 3x30s/45
            全身 B: wall_sit 3x30s/60, push_up 4x8/60, single_leg_glute_bridge 3x10/60, side_plank 3x20s/45, mountain_climber 3x30s/60
            全身 C: bodyweight_squat 4x20/60, pike_push_up 3x8/60, donkey_kick 3x15/45, superman 3x15/45, bicycle_crunch 3x16/45, jumping_jack 3x40s/60
            """),
            equipment: "无器材（上斜俯卧撑需要一把稳固的椅子）",
            audience: "不方便去健身房，想在家养成训练习惯的人。",
            schedule: "每周 3 次，隔天练，每次约 35 分钟。",
            notes: ["俯卧撑做不满次数就把手垫高；太轻松就放慢下落。", "没有器材时背部练得偏少，有条件可以加弹力带下拉。", "椅子、桌子先确认不会滑动。"],
            progression: .addReps),
        PlanTemplate(
            key: "dumbbell_start_3", name: "哑铃入门", glyph: "哑", tagline: "3 练 · 一对哑铃练全身",
            categories: [.beginner, .muscleMale, .muscleFemale], level: .beginner, weeks: 8,
            days: parse("""
            全身 A: goblet_squat 3x12, db_bench 3x10, db_row 3x10, lateral_raise 3x15/60, crunch 3x15/45
            全身 B: db_romanian_deadlift 3x12, db_shoulder_press 3x10, chest_supported_row 3x12, db_curl 3x12/60, plank 3x40s/45
            全身 C: lunge 3x10, incline_db_bench 3x10, db_row 3x12, db_hip_thrust 3x12, overhead_extension 3x12/60, reverse_crunch 3x12/45
            """),
            equipment: "哑铃、可调凳",
            audience: "家里有哑铃，或健身房人多只想用哑铃区的新手。",
            schedule: "每周 3 次，隔天练，每次约 45 分钟。",
            notes: ["单侧动作（划船、箭步蹲）的次数是指每一侧。", "哑铃重量跳得大，先把次数加到 15 次再换更重的。"]),
    ]

    // MARK: 增肌（男）

    private static let muscle: [PlanTemplate] = [
        PlanTemplate(
            key: "full_3", name: "全身三练", glyph: "全", tagline: "3 练 · 自由重量，高效增肌",
            categories: [.muscleMale], level: .intermediate, weeks: 8,
            days: parse("""
            全身 A: squat 4x6/180, bench_press 4x6/150, barbell_row 4x8/120, lateral_raise 3x15/60, cable_crunch 3x12/60
            全身 B: romanian_deadlift 4x8/150, ohp 4x6/150, pull_up 4x6/120, bulgarian_split_squat 3x10, hammer_curl 3x12/60
            全身 C: front_squat 3x8/150, incline_db_bench 4x8/120, seated_row 4x10, leg_curl 3x12/60, overhead_cable_extension 3x12/60, face_pull 3x15/60
            """),
            equipment: "杠铃、哑铃、绳索、腿弯举机",
            audience: "会做深蹲、卧推、硬拉，每周只有三天，但希望每个肌群一周练到多次的人。",
            schedule: "每周 3 次，隔天练。每次先做大重量复合动作，再补小肌群，加上热身约 60 分钟。",
            notes: ["复合动作前做 2–3 组热身，从空杆开始逐步加重。", "每组留 1–2 次余力，不要每组都做到力竭。"]),
        PlanTemplate(
            key: "upper_lower_4", name: "上下肢四练", glyph: "上", tagline: "4 练 · 每个肌群一周两次",
            categories: [.muscleMale], level: .intermediate, weeks: 10,
            days: parse("""
            上肢 A: bench_press 4x6/150, barbell_row 4x8/120, db_shoulder_press 3x10, lat_pulldown 3x10, lateral_raise 3x15/60, triceps_pushdown 3x12/60, barbell_curl 3x10/60
            下肢 A: squat 4x6/180, romanian_deadlift 3x8/150, leg_press 3x12/120, leg_curl 3x12/60, calf_raise 4x12/60, cable_crunch 3x12/60
            上肢 B: incline_db_bench 4x8/120, pull_up 4x8/120, chest_press_machine 3x12, seated_row 3x12, face_pull 3x15/60, incline_db_curl 3x12/60, overhead_cable_extension 3x12/60
            下肢 B: hack_squat 4x8/150, hip_thrust 3x10/120, bulgarian_split_squat 3x10, seated_leg_curl 3x12/60, seated_calf_raise 4x15/60, hanging_knee_raise 3x12/60
            """),
            equipment: "健身房",
            audience: "练了半年以上，动作基本稳定，想兼顾训练量和恢复的人。",
            schedule: "周一上肢、周二下肢、周四上肢、周五下肢，其余休息。加上热身，每次约 65 分钟。",
            notes: ["A 日偏重量，B 日偏次数，两天用的重量不一样是正常的。", "赶时间时先保住前四个动作。"]),
        PlanTemplate(
            key: "ppl_3", name: "推拉腿三练", glyph: "推", tagline: "3 练 · 分工清楚，好记好练",
            categories: [.muscleMale], level: .intermediate, weeks: 8,
            days: parse("""
            推日: bench_press 4x8/150, incline_db_bench 3x10, db_shoulder_press 3x10, cable_crossover 3x12/60, lateral_raise 4x15/60, triceps_pushdown 3x12/60
            拉日: pull_up 4x8/120, barbell_row 4x8/120, seated_row 3x10, straight_arm_pulldown 3x12/60, face_pull 3x15/60, barbell_curl 3x10/60
            腿日: squat 4x6/180, romanian_deadlift 3x8/120, leg_press 3x10/120, leg_curl 3x12/60, calf_raise 4x15/60, hanging_leg_raise 3x12/60
            """),
            equipment: "健身房",
            audience: "每周练三天，喜欢一次集中练几个肌群的人。",
            schedule: "推、拉、腿各一天，隔天进行。加上热身，每次约 60 分钟。",
            notes: ["每个肌群一周只练一次，组数要认真做满。", "恢复得好、时间也多时，可以换成推拉腿六练。"]),
        PlanTemplate(
            key: "ppl_6", name: "推拉腿六练", glyph: "六", tagline: "6 练 · 高频率高容量",
            categories: [.muscleMale], level: .advanced, weeks: 10,
            days: parse("""
            推 A: bench_press 4x6/150, incline_db_bench 3x10, ohp 3x8/120, lateral_raise 4x15/60, triceps_pushdown 3x12/60
            拉 A: barbell_row 4x6/150, pull_up 4x8/120, chest_supported_row 3x10, reverse_pec_deck 3x15/60, barbell_curl 3x10/60
            腿 A: squat 4x6/180, romanian_deadlift 3x8/150, leg_extension 3x12/60, leg_curl 3x12/60, calf_raise 4x12/60
            推 B: incline_bench 4x8/120, chest_press_machine 3x12, db_shoulder_press 3x10, cable_lateral_raise 4x15/60, cable_crossover 3x15/60, overhead_cable_extension 3x12/60
            拉 B: lat_pulldown 4x10, seated_row 4x10, single_arm_cable_row 3x12/60, face_pull 3x15/60, incline_db_curl 3x12/60, hammer_curl 2x12/60
            腿 B: front_squat 4x8/150, hip_thrust 3x10/120, walking_lunge 3x12, seated_leg_curl 3x15/60, seated_calf_raise 4x15/60, cable_crunch 3x15/60
            """),
            equipment: "健身房",
            audience: "训练两年左右，睡眠和饮食都跟得上，每周能练六天的人。",
            schedule: "推、拉、腿连续两轮，周日休息。加上热身，每次约 60 分钟。",
            notes: ["训练量不小，连续两次力量下降就提前安排减量周。", "只能练四五天时，用上下肢四练或高频五日更合适。"]),
        PlanTemplate(
            key: "split_4", name: "四分化", glyph: "四", tagline: "4 练 · 大肌群搭小肌群",
            categories: [.muscleMale], level: .intermediate, weeks: 8,
            days: parse("""
            胸 + 三头: bench_press 4x8/150, incline_db_bench 4x10, cable_crossover 3x12/60, chest_dip 3x10, triceps_pushdown 3x12/60, overhead_extension 3x12/60
            背 + 二头: pull_up 4x8/120, barbell_row 4x8/120, close_grip_pulldown 3x10, seated_row 3x12, barbell_curl 3x10/60, hammer_curl 3x12/60
            腿 + 小腿: squat 4x8/180, leg_press 4x10/120, romanian_deadlift 3x10/120, leg_extension 3x15/60, leg_curl 3x12/60, calf_raise 4x15/60
            肩 + 核心: seated_ohp 4x8/120, arnold_press 3x10, lateral_raise 4x15/60, rear_delt_fly 4x15/60, shrug 3x12/60, cable_crunch 3x15/60, side_plank 2x40s/45
            """),
            equipment: "健身房",
            audience: "想把每个肌群练透、每次训练都有明确主题的人。",
            schedule: "一周四天，胸背之间、腿肩之间可以连练，其他日子休息。加上热身，每次约 65 分钟。",
            notes: ["肩日离胸日至少隔两天，避免前束没恢复。", "三头、二头已经在胸背动作里出过力，不必追求大重量。"]),
        PlanTemplate(
            key: "split_5", name: "五分化", glyph: "五", tagline: "5 练 · 每天专注一个部位",
            categories: [.muscleMale], level: .advanced, weeks: 8,
            days: parse("""
            胸: bench_press 4x8/150, incline_db_bench 4x10/120, hammer_chest_press 3x10, cable_crossover 4x12/60, push_up 2x15/60
            背: pull_up 4x8/120, barbell_row 4x8/150, lat_pulldown 3x10, chest_supported_t_bar 3x10, straight_arm_pulldown 3x15/60
            腿: squat 5x6/180, leg_press 4x12/120, romanian_deadlift 4x8/150, leg_extension 3x15/60, seated_leg_curl 3x12/60, calf_raise 4x15/60
            肩: ohp 4x6/150, db_shoulder_press 3x10, lateral_raise 5x15/60, reverse_pec_deck 4x15/60, barbell_shrug 3x12/60
            手臂 + 核心: close_grip_bench 4x8/120, ez_curl 4x10, overhead_cable_extension 3x12/60*A, incline_db_curl 3x12/60*A, triceps_pushdown 3x15/45*B, rope_hammer_curl 3x15/45*B, hanging_leg_raise 3x12/60
            """),
            equipment: "健身房",
            audience: "有两年以上经验、喜欢单次大容量训练的人。",
            schedule: "周一到周三连练三天，周四休息，周五、周六再练两天。加上热身，每次约 65 分钟。",
            notes: ["每个部位一周只练一次，如果某个部位长期没进步，换成一周两次的安排。", "手臂日用超级组：两个动作来回做，再休息。"]),
        PlanTemplate(
            key: "frequency_5", name: "高频五日", glyph: "频", tagline: "5 练 · 天天全身，单次不累",
            categories: [.muscleMale], level: .advanced, weeks: 6,
            days: parse("""
            全身 1: squat 4x5/180, bench_press 3x8/120, seated_row 3x10, lateral_raise 3x15/60
            全身 2: pull_up 4x6/120, db_shoulder_press 3x10, leg_curl 3x12/60, barbell_curl 3x12/60, plank 3x45s/45
            全身 3: romanian_deadlift 4x6/150, incline_db_bench 3x10, lat_pulldown 3x12, triceps_pushdown 3x15/60
            全身 4: bench_press 4x5/150, leg_press 3x12/120, chest_supported_row 3x12, calf_raise 3x15/60
            全身 5: hack_squat 3x10/120, barbell_row 4x8/120, cable_crossover 3x15/60, face_pull 3x15/60, hammer_curl 2x15/60
            """),
            equipment: "健身房",
            audience: "每天都想练、但每次不超过 45 分钟的人；需要熟悉主要复合动作。",
            schedule: "每周 5 次，每次 4–5 个动作，每个肌群隔天就会再练到。",
            notes: ["单次组数少，千万别临时加练，否则第二天恢复不过来。", "重的动作轮流出现，连续两天不会重复同一个大重量动作。"]),
        PlanTemplate(
            key: "dumbbell_4", name: "哑铃四练", glyph: "铃", tagline: "4 练 · 哑铃也能完整增肌",
            categories: [.muscleMale, .muscleFemale], level: .intermediate, weeks: 8,
            days: parse("""
            上肢 A: db_bench 4x8/120, db_row 4x10, db_shoulder_press 3x10, incline_db_fly 3x12/60, lateral_raise 3x15/60, db_curl 3x12/60
            下肢 A: bulgarian_split_squat 4x10/120, db_romanian_deadlift 4x10/120, goblet_squat 3x15, db_calf_raise 4x15/60, db_side_bend 3x15/45
            上肢 B: incline_db_bench 4x10/120, chest_supported_row 4x10, arnold_press 3x10, rear_delt_fly 3x15/60, hammer_curl 3x12/60*A, overhead_extension 3x12/60*A
            下肢 B: db_squat 4x12/120, db_hip_thrust 4x12, walking_lunge 3x12, db_calf_raise 4x15/60, lying_leg_raise 3x12/45
            """),
            equipment: "哑铃、可调凳",
            audience: "有一定基础，主要用哑铃训练的人，男女都适用。",
            schedule: "上肢、下肢交替，一周四天。加上热身，每次约 55 分钟。",
            notes: ["单侧动作的次数是每一侧。", "哑铃不够重时，把下放放慢到 3 秒，或在最低点停 1 秒。"]),
    ]

    // MARK: 增肌（女）

    private static let female: [PlanTemplate] = [
        PlanTemplate(
            key: "women_full_3", name: "女生全身三练", glyph: "启", tagline: "3 练 · 从零开始练出线条",
            categories: [.muscleFemale, .beginner], level: .beginner, weeks: 8,
            days: parse("""
            全身 A: goblet_squat 3x12, lat_pulldown 3x12, chest_press_machine 3x12, hip_thrust_machine 3x12, dead_bug 3x10/45
            全身 B: seated_leg_press 3x15, seated_row 3x12, shoulder_press_machine 3x12, seated_leg_curl 3x12/60, hip_abduction 3x15/45
            全身 C: db_romanian_deadlift 3x12, incline_db_bench 3x12, glute_bridge 3x15/60, cable_lateral_raise 3x15/45, plank 3x30s/45
            """),
            equipment: "常见器械、哑铃",
            audience: "没有训练基础，想增加力量、改善体态的女生。",
            schedule: "每周 3 次，隔天练，每次约 45 分钟。",
            notes: ["不用担心练得太壮，肌肉增长很慢，先把重量练上去。", "经期不舒服时可以减轻重量或跳过，计划会自动顺延。"]),
        PlanTemplate(
            key: "women_split_3", name: "女生三分化", glyph: "三", tagline: "3 练 · 臀腿、上肢、臀核心",
            categories: [.muscleFemale], level: .intermediate, weeks: 8,
            days: parse("""
            臀腿: hip_thrust 4x10/120, squat 4x8/150, romanian_deadlift 3x10/120, leg_extension 3x15/60, hip_abduction 3x20/45
            上肢: lat_pulldown 4x10, incline_db_bench 3x10, seated_row 3x12, db_shoulder_press 3x10, lateral_raise 4x15/45, triceps_pushdown 3x12/60
            臀 + 核心: sumo_deadlift 3x8/150, bulgarian_split_squat 3x10, cable_kickback 3x15/45, seated_leg_curl 3x12/60, cable_crunch 3x15/60, side_plank 3x30s/45
            """),
            equipment: "健身房",
            audience: "练过两三个月，希望以臀腿为主、上肢匀称的女生。",
            schedule: "每周 3 次，两次臀腿之间安排上肢日。加上热身，每次约 60 分钟。",
            notes: ["臀推在最高点停 1 秒，感受臀部发力而不是腰。", "深蹲和硬拉请先学会收紧核心，再加重量。"]),
        PlanTemplate(
            key: "women_glute_4", name: "臀腿优先四练", glyph: "臀", tagline: "4 练 · 两天臀腿两天上肢",
            categories: [.muscleFemale], level: .intermediate, weeks: 10,
            days: parse("""
            臀腿 A: hip_thrust 5x8/150, squat 3x10/150, leg_press 3x12/120, cable_kickback 3x15/45, hip_abduction 3x20/45
            上肢 A: db_bench 3x10, lat_pulldown 4x10, seated_row 3x12, lateral_raise 4x15/45, db_curl 3x12/60, plank 3x40s/45
            臀腿 B: romanian_deadlift 4x8/150, bulgarian_split_squat 3x10/120, smith_hip_thrust 3x12/120, seated_leg_curl 3x12/60, cable_hip_abduction 3x15/45
            上肢 B: db_shoulder_press 4x10, chest_supported_row 3x12, low_cable_fly 3x15/60, face_pull 3x15/60, triceps_pushdown 3x12/60, hanging_knee_raise 3x12/60
            """),
            equipment: "健身房",
            audience: "有半年左右基础，把臀腿放在第一位的女生。",
            schedule: "臀腿和上肢交替，一周四天。加上热身，每次约 60 分钟。",
            notes: ["臀腿日之间至少隔两天。", "增肌需要吃够，长期节食时臀围很难增长。"]),
    ]

    // MARK: 减脂塑形

    private static let fatLoss: [PlanTemplate] = [
        PlanTemplate(
            key: "cut_strength_cardio_4", name: "力量加有氧", glyph: "燃", tagline: "4 练 · 保住肌肉，稳步减脂",
            categories: [.fatLoss], level: .intermediate, weeks: 8,
            days: parse("""
            上肢 + 有氧: bench_press 4x8/90, barbell_row 4x8/90, db_shoulder_press 3x10/60, lat_pulldown 3x12/60, incline_walk 1x25m/0
            下肢 + 有氧: squat 4x8/120, romanian_deadlift 3x10/90, walking_lunge 3x12/60, cable_crunch 3x15/45, stationary_bike 1x20m/0
            全身循环: goblet_squat 3x15/30*A, push_up 3x12/30*A, seated_row 3x12/30*B, kettlebell_swing 3x15/60*B, mountain_climber 3x40s/45, rowing_machine 1x15m/0
            上下肢混合: hip_thrust 3x10/90, incline_db_bench 3x10/90, chest_supported_row 3x12/60, lateral_raise 3x15/45, plank 3x45s/45, elliptical 1x25m/0
            """),
            equipment: "健身房、有氧器械",
            audience: "想减脂，同时不希望力量明显下降的人。",
            schedule: "每周 4 次，先力量后有氧，加上热身，每次约 65 分钟。",
            notes: ["减脂主要靠饮食，把热量缺口控制在每天 300–500 千卡。", "力量下降超过一成时，先减少有氧，不要减重量。", "有氧强度以能完整说一句话为准。"]),
        PlanTemplate(
            key: "cut_circuit_3", name: "全身循环三练", glyph: "环", tagline: "3 练 · 节奏快，35 分钟搞定",
            categories: [.fatLoss], level: .beginner, weeks: 6,
            days: parse("""
            循环 A: goblet_squat 3x15/20*A, incline_push_up 3x10/20*A, seated_row 3x15/60*A, glute_bridge 3x15/20*B, crunch 3x15/60*B, incline_walk 1x12m/0
            循环 B: seated_leg_press 3x15/20*A, shoulder_press_machine 3x12/20*A, lat_pulldown 3x15/60*A, jumping_jack 3x40s/20*B, plank 3x30s/60*B, stationary_bike 1x12m/0
            循环 C: lunge 3x12/20*A, chest_press_machine 3x15/20*A, machine_row 3x15/60*A, mountain_climber 3x30s/20*B, dead_bug 3x10/60*B, elliptical 1x12m/0
            """),
            equipment: "哑铃、常见器械、有氧器械",
            audience: "时间少、想减脂的新手。",
            schedule: "每周 3 次，隔天练。同一组超级组里的动作依次做完再休息。",
            notes: ["重量选轻一些，做完一轮微微喘即可。", "心慌、头晕就停下来休息，补水后再决定是否继续。"]),
        PlanTemplate(
            key: "home_shape_4", name: "居家塑形", glyph: "形", tagline: "4 练 · 弹力带加自重",
            categories: [.fatLoss, .muscleFemale], level: .beginner, weeks: 6,
            days: parse("""
            臀腿: bodyweight_squat 4x20/45, single_leg_glute_bridge 3x12/45, clamshell 3x20/30, band_walk 3x20/45, bodyweight_calf_raise 3x20/30
            上肢: incline_push_up 4x10/60, band_pull_down 4x15/45, band_pull_apart 3x20/30, band_curl 3x15/45, bench_dip 3x10/60
            核心 + 心率: dead_bug 3x12/30, side_plank 3x25s/30, reverse_crunch 3x15/30, jumping_jack 4x40s/30, mountain_climber 4x30s/30
            全身: glute_bridge 4x20/45, push_up 3x8/60, band_pull_down 3x15/45, wall_sit 3x40s/45, donkey_kick 3x15/30, plank 3x40s/30
            """),
            equipment: "弹力带、稳固的椅子",
            audience: "在家训练，想紧致臀腿和手臂的人。",
            schedule: "每周 4 次，每次约 35 分钟，可以连练两天再休息。",
            notes: ["弹力带固定在关紧的门上，拉之前先检查有没有裂口。", "搭配每天 7000 步以上，效果更明显。"],
            progression: .addReps),
    ]

    // MARK: 部位专攻

    private static let focus: [PlanTemplate] = [
        PlanTemplate(
            key: "focus_chest", name: "胸部专攻", glyph: "胸", tagline: "4 练 · 两天练胸，其他维持",
            categories: [.focus], level: .intermediate, weeks: 6,
            days: parse("""
            胸 · 重量: bench_press 5x5/180, incline_db_bench 4x8/120, chest_dip 3x8/120, cable_crossover 3x15/60, triceps_pushdown 2x12/60
            背 + 二头: pull_up 4x8/120, barbell_row 4x8/120, seated_row 2x12, barbell_curl 3x10/60
            胸 · 容量: incline_bench 4x8/120, chest_press_machine 4x12, low_cable_fly 3x15/60, pec_deck 3x15/60, lateral_raise 3x15/60
            腿: squat 4x6/180, romanian_deadlift 3x8/120, leg_extension 2x15/60, leg_curl 2x12/60, calf_raise 3x15/60
            """),
            equipment: "健身房",
            audience: "胸部明显落后，或卧推停滞的人。",
            schedule: "两次胸日之间至少隔两天，背和腿各一天维持。",
            notes: ["专攻期其他部位只求维持，不要额外加练。", "六周后换回常规计划，让肩肘休息。"]),
        PlanTemplate(
            key: "focus_back", name: "背部专攻", glyph: "背", tagline: "4 练 · 宽度厚度都照顾",
            categories: [.focus], level: .intermediate, weeks: 6,
            days: parse("""
            背 · 宽度: pull_up 5x6/150, lat_pulldown 4x10, single_arm_pulldown 3x12/60, straight_arm_pulldown 3x15/60, hammer_curl 2x12/60
            推: bench_press 4x6/150, db_shoulder_press 3x10, lateral_raise 3x15/60, triceps_pushdown 3x12/60
            背 · 厚度: barbell_row 5x6/150, chest_supported_t_bar 4x8/120, seated_row 3x12, face_pull 3x15/60, incline_db_curl 2x12/60
            腿: squat 4x6/180, leg_press 3x12/120, leg_curl 3x12/60, back_extension 3x12/60, calf_raise 3x15/60
            """),
            equipment: "健身房",
            audience: "背部薄、引体做不多，或含胸比较明显的人。",
            schedule: "宽度日和厚度日之间安排推日，腿放在周末。",
            notes: ["引体做不满次数时，用辅助引体补足。", "划船时先收肩胛再拉，避免全靠手臂。"]),
        PlanTemplate(
            key: "focus_shoulder", name: "肩部专攻", glyph: "肩", tagline: "4 练 · 前中后三束均衡",
            categories: [.focus], level: .intermediate, weeks: 6,
            days: parse("""
            肩 · 推举: ohp 5x5/180, db_shoulder_press 3x10, lateral_raise 4x15/60, reverse_pec_deck 4x15/60
            腿: squat 4x6/180, romanian_deadlift 3x8/120, leg_press 3x12/120, calf_raise 3x15/60, cable_crunch 3x15/60
            肩 · 侧后束: cable_lateral_raise 5x12/60, rear_delt_fly 4x15/60, arnold_press 3x10, face_pull 3x15/60, upright_row 2x12/60
            胸 + 背: bench_press 4x6/150, pull_up 4x8/120, incline_db_bench 3x10, seated_row 3x10, barbell_curl 2x12/60
            """),
            equipment: "健身房",
            audience: "想让肩更宽，或后束偏弱的人。",
            schedule: "两次肩日隔两天，卧推放在离推举最远的一天。",
            notes: ["侧平举宁轻勿重，手肘带动，不要耸肩。", "肩前侧有刺痛时，停掉提拉和颈前推举。"]),
        PlanTemplate(
            key: "focus_arms", name: "手臂专攻", glyph: "臂", tagline: "4 练 · 二头三头超级组",
            categories: [.focus], level: .intermediate, weeks: 6,
            days: parse("""
            手臂 · 重量: close_grip_bench 4x6/150, barbell_curl 4x8/120, skull_crusher 3x10/90*A, preacher_curl 3x10/90*A, reverse_curl 3x12/60
            下肢: squat 4x6/180, romanian_deadlift 3x8/120, leg_extension 2x15/60, leg_curl 2x12/60, calf_raise 3x15/60
            手臂 · 容量: overhead_cable_extension 4x12/60*A, incline_db_curl 4x12/60*A, triceps_pushdown 3x15/45*B, cable_curl 3x15/45*B, hammer_curl 3x12/60
            胸背肩: bench_press 4x8/120, barbell_row 4x8/120, lat_pulldown 3x10, lateral_raise 4x15/60
            """),
            equipment: "健身房",
            audience: "手臂围度停滞，愿意花六周优先练手臂的人。",
            schedule: "两次手臂日隔两天，躯干和腿各保留一天。",
            notes: ["超级组的两个动作来回做，做完一对再休息。", "手肘不舒服时，把仰卧臂屈伸换成绳索下压。"]),
        PlanTemplate(
            key: "focus_glute", name: "臀腿专攻", glyph: "腿", tagline: "4 练 · 三天臀腿一天上肢",
            categories: [.focus, .muscleFemale], level: .advanced, weeks: 6,
            days: parse("""
            臀 · 重量: hip_thrust 5x6/180, romanian_deadlift 4x8/150, cable_kickback 3x12/60, hip_abduction 3x15/45
            股四头: squat 4x8/180, leg_press 3x12/120, bulgarian_split_squat 3x10, leg_extension 3x15/60, calf_raise 3x15/60
            上肢维持: lat_pulldown 3x10, db_bench 3x10, seated_row 3x10, db_shoulder_press 3x10, lateral_raise 3x15/60
            臀 · 容量: smith_hip_thrust 4x12/120, db_sumo_squat 3x15, seated_leg_curl 4x12/60, cable_pull_through 3x15/60, cable_hip_abduction 3x20/45
            """),
            equipment: "健身房",
            audience: "臀腿训练半年以上，想集中突破的人。",
            schedule: "三次臀腿分别侧重重量、股四头和容量，中间插入上肢日。",
            notes: ["臀推前用弹力带做两组激活，找到臀部发力。", "下背酸痛明显时，把罗马尼亚硬拉的重量降两成。"]),
        PlanTemplate(
            key: "focus_core", name: "核心专项", glyph: "核", tagline: "3 练 · 每次 25 分钟，可搭配其他运动",
            categories: [.focus, .fatLoss], level: .beginner, weeks: 6,
            days: parse("""
            稳定: dead_bug 3x10/45, plank 3x40s/45, side_plank 3x25s/45, superman 3x12/45
            屈曲: reverse_crunch 3x12/45, crunch 3x15/45, bicycle_crunch 3x16/45, hollow_hold 3x20s/45
            综合: lying_leg_raise 3x12/45, side_plank 3x30s/45, mountain_climber 3x30s/45, glute_bridge 3x15/45
            """),
            equipment: "一张垫子",
            audience: "想加强核心，或平时跑步、骑行，缺少力量训练的人。",
            schedule: "每周 3 次，可以放在有氧之后，也可以单独练。",
            notes: ["练核心不等于瘦肚子，减腰围还是要控制饮食。", "腰部离开地面时就停下，缩小动作幅度。"],
            progression: .addReps),
    ]

    // MARK: 力量

    private static let strength: [PlanTemplate] = [
        PlanTemplate(
            key: "strength_base_3", name: "力量打底", glyph: "力", tagline: "3 练 · 反复练熟大动作",
            categories: [.strength, .beginner], level: .beginner, weeks: 8,
            days: parse("""
            深蹲 + 卧推: squat 4x5/180, bench_press 4x5/150, seated_row 3x10, plank 3x40s/60
            硬拉 + 推举: deadlift 3x5/180, ohp 4x5/150, lat_pulldown 3x10, dead_bug 3x10/60
            深蹲 + 划船: squat 3x8/150, bench_press 3x8/120, barbell_row 4x8/120, back_extension 3x12/60
            """),
            equipment: "杠铃、深蹲架、绳索",
            audience: "想学会深蹲、卧推、硬拉、推举，并稳步加重的新手。",
            schedule: "每周 3 次，隔天练，加上热身，每次约 55 分钟。",
            notes: ["从能轻松做 8 次的重量开始，每次全部完成后加 2.5 kg。", "连续两次做不满次数，就减一成重量重新往上加。", "深蹲和卧推请设好保护杠。"]),
        PlanTemplate(
            key: "strength_wave_4", name: "力量四练", glyph: "重", tagline: "4 练 · 每天一个主项",
            categories: [.strength], level: .intermediate, weeks: 8,
            days: parse("""
            深蹲日: squat 5x5/180, paused_squat 3x5/150, leg_curl 3x10, cable_crunch 3x12/60
            卧推日: bench_press 5x5/180, close_grip_bench 3x6/150, barbell_row 4x8/120, face_pull 3x15/60
            硬拉日: deadlift 5x5/180, front_squat 3x6/150, back_extension 3x12/60, hanging_leg_raise 3x10/60
            推举日: ohp 5x5/180, paused_bench 3x5/150, pull_up 4x6/120, lateral_raise 3x15/60, barbell_curl 3x10/60
            """),
            equipment: "杠铃、深蹲架、哑铃、绳索、腿弯举机",
            audience: "会做四个主项，想继续提高力量，但不想测 1RM 的人。",
            schedule: "每周 4 次，一天一个主项加一个变式。三周一轮：每组次数逐周减少，重量逐周加一点；每轮之后减量一周。",
            notes: ["主项每组留 1 次余力，不要在平时训练里冲极限。", "一轮结束后，用比上一轮重 2.5 kg 的重量重新开始。"],
            progression: .addLoad),
        PlanTemplate(
            key: StrengthCycle.key, name: "通用 9 周力量周期", glyph: "九", tagline: "3 练 · 按 1RM 逐周生成重量",
            categories: [.strength], level: .advanced, weeks: StrengthCycle.weeks,
            days: StrengthCycle.days(week: 1, maxes: .init()),
            equipment: "杠铃、深蹲架、哑铃、绳索、腿弯举机",
            audience: "清楚自己的深蹲、卧推、硬拉水平，想用一个完整周期突破 1RM 的人。",
            schedule: "每周 3 次：深蹲日、卧推日、硬拉日。1–3 周积累，第 4 周减量，5–7 周强化，第 8 周减量，第 9 周测试新的 1RM。",
            notes: ["1RM 填保守一点：填最近真实做到的重量，不填理想值。", "某天状态差，可以把当天重量整体降 5%。", "测试周一定要有人保护，并充分热身。", "周期结束后先轻松练一周，再用新的 1RM 开始下一轮。"],
            progression: .strengthCycle(.init())),
    ]
}
