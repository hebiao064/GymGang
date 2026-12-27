import Foundation

/// 内置动作清单。key 发布后不能改；新增动作直接加行。
/// 格式：key|名称|主要肌群|细分|器材|记录方式|辅助肌群
enum ExerciseCatalog {
    struct Item {
        let key: String, name: String
        let muscle: Muscle, sub: SubMuscle?
        let equipment: Equipment, mode: TrackingMode
        let secondary: [Muscle]
    }

    static let items: [Item] = raw.split(separator: "\n").compactMap { line in
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard f.count == 7, let muscle = Muscle(rawValue: f[2]), let equipment = Equipment(rawValue: f[4]) else {
            assertionFailure("动作清单格式错误：\(line)")
            return nil
        }
        return Item(key: f[0], name: f[1], muscle: muscle, sub: SubMuscle(rawValue: f[3]), equipment: equipment,
                    mode: TrackingMode(rawValue: f[5]) ?? .weightReps,
                    secondary: f[6].split(separator: ",").compactMap { Muscle(rawValue: String($0)) })
    }

    private static let raw = """
    bench_press|杠铃卧推|chest|midLowerChest|barbell||triceps,shoulders
    paused_bench|暂停卧推|chest|midLowerChest|barbell||triceps,shoulders
    wide_bench|宽距卧推|chest|midLowerChest|barbell||triceps,shoulders
    incline_bench|上斜杠铃卧推|chest|upperChest|barbell||triceps,shoulders
    decline_bench|下斜杠铃卧推|chest|midLowerChest|barbell||triceps
    floor_press|地板卧推|chest|midLowerChest|barbell||triceps
    db_bench|哑铃卧推|chest|midLowerChest|dumbbell||triceps,shoulders
    incline_db_bench|上斜哑铃卧推|chest|upperChest|dumbbell||triceps,shoulders
    decline_db_bench|下斜哑铃卧推|chest|midLowerChest|dumbbell||triceps
    neutral_db_bench|对握哑铃卧推|chest|midLowerChest|dumbbell||triceps
    db_fly|哑铃飞鸟|chest|midLowerChest|dumbbell||shoulders
    incline_db_fly|上斜哑铃飞鸟|chest|upperChest|dumbbell||shoulders
    db_pullover|哑铃仰卧上拉|chest|midLowerChest|dumbbell||back
    hammer_chest_press|挂片坐姿推胸|chest|midLowerChest|plateLoaded||triceps
    hammer_incline_press|挂片上斜推胸|chest|upperChest|plateLoaded||triceps,shoulders
    smith_bench|史密斯卧推|chest|midLowerChest|smith||triceps
    smith_incline_bench|史密斯上斜卧推|chest|upperChest|smith||triceps,shoulders
    chest_press_machine|坐姿推胸|chest|midLowerChest|machine||triceps
    pec_deck|蝴蝶机夹胸|chest|midLowerChest|machine||
    cable_crossover|绳索夹胸|chest|midLowerChest|cable||shoulders
    low_cable_fly|低位绳索夹胸|chest|upperChest|cable||shoulders
    high_cable_fly|高位绳索夹胸|chest|midLowerChest|cable||shoulders
    push_up|俯卧撑|chest|midLowerChest|bodyweight|bodyweight|triceps,core
    incline_push_up|上斜俯卧撑|chest|midLowerChest|bodyweight|bodyweight|triceps
    decline_push_up|下斜俯卧撑|chest|upperChest|bodyweight|bodyweight|triceps,shoulders
    chest_dip|双杠臂屈伸（胸）|chest|midLowerChest|bodyweight|bodyweight|triceps
    assisted_dip|辅助双杠臂屈伸|chest|midLowerChest|machine|assisted|triceps
    plate_squeeze|杠铃片夹胸|chest|midLowerChest|other||shoulders
    deadlift|传统硬拉|back|lowerBack|barbell||glutes,legs,traps,forearms
    rack_pull|架上硬拉|back|lowerBack|barbell||traps,glutes
    deficit_deadlift|垫高硬拉|back|lowerBack|barbell||glutes,legs
    barbell_row|杠铃划船|back|upperBack|barbell||biceps
    pendlay_row|潘德雷划船|back|upperBack|barbell||biceps
    underhand_row|反握杠铃划船|back|lats|barbell||biceps
    good_morning|早安式体前屈|back|lowerBack|barbell||legs,glutes
    db_row|单臂哑铃划船|back|lats|dumbbell||biceps
    chest_supported_row|俯卧哑铃划船|back|upperBack|dumbbell||biceps
    t_bar_row|T 杠划船|back|upperBack|tBar||biceps
    chest_supported_t_bar|胸托 T 杠划船|back|upperBack|tBar||biceps
    hammer_row|挂片划船|back|upperBack|plateLoaded||biceps
    hammer_pulldown|挂片高位下拉|back|lats|plateLoaded||biceps
    smith_row|史密斯划船|back|upperBack|smith||biceps
    machine_row|坐姿器械划船|back|upperBack|machine||biceps
    back_extension_machine|器械背伸|back|lowerBack|machine||glutes
    lat_pulldown|高位下拉|back|lats|cable||biceps
    close_grip_pulldown|窄距对握下拉|back|lats|cable||biceps
    reverse_grip_pulldown|反握下拉|back|lats|cable||biceps
    single_arm_pulldown|单臂下拉|back|lats|cable||biceps
    seated_row|坐姿绳索划船|back|upperBack|cable||biceps
    single_arm_cable_row|单臂绳索划船|back|lats|cable||biceps
    straight_arm_pulldown|直臂下压|back|lats|cable||triceps
    pull_up|引体向上|back|lats|bodyweight|bodyweight|biceps,forearms
    chin_up|反手引体向上|back|lats|bodyweight|bodyweight|biceps
    neutral_pull_up|对握引体向上|back|lats|bodyweight|bodyweight|biceps
    assisted_pull_up|辅助引体向上|back|lats|machine|assisted|biceps
    muscle_up|单杠双力臂|back|lats|bodyweight|bodyweight|chest,triceps
    inverted_row|反向划船|back|upperBack|bodyweight|bodyweight|biceps
    back_extension|山羊挺身|back|lowerBack|bodyweight|bodyweight|glutes,legs
    superman|俯卧两头起|back|lowerBack|bodyweight|bodyweight|glutes
    band_pull_down|弹力带下拉|back|lats|band||biceps
    squat|杠铃深蹲|legs|quads|barbell||glutes,core
    low_bar_squat|低杠深蹲|legs|quads|barbell||glutes,back
    paused_squat|暂停深蹲|legs|quads|barbell||glutes,core
    front_squat|颈前深蹲|legs|quads|barbell||glutes,core
    box_squat|箱式深蹲|legs|quads|barbell||glutes
    barbell_lunge|杠铃箭步蹲|legs|quads|barbell||glutes
    romanian_deadlift|罗马尼亚硬拉|legs|hamstrings|barbell||glutes,back
    stiff_leg_deadlift|直腿硬拉|legs|hamstrings|barbell||glutes,back
    goblet_squat|高脚杯深蹲|legs|quads|dumbbell||glutes,core
    db_squat|哑铃深蹲|legs|quads|dumbbell||glutes
    bulgarian_split_squat|保加利亚分腿蹲|legs|quads|dumbbell||glutes
    lunge|哑铃箭步蹲|legs|quads|dumbbell||glutes
    walking_lunge|行走箭步蹲|legs|quads|dumbbell||glutes
    db_step_up|哑铃登阶|legs|quads|dumbbell||glutes
    db_romanian_deadlift|哑铃罗马尼亚硬拉|legs|hamstrings|dumbbell||glutes,back
    leg_press|倒蹬|legs|quads|plateLoaded||glutes
    hack_squat|哈克深蹲|legs|quads|plateLoaded||glutes
    pendulum_squat|钟摆深蹲|legs|quads|plateLoaded||glutes
    belt_squat|腰带深蹲|legs|quads|plateLoaded||glutes
    smith_squat|史密斯深蹲|legs|quads|smith||glutes
    smith_split_squat|史密斯分腿蹲|legs|quads|smith||glutes
    seated_leg_press|坐姿蹬腿|legs|quads|machine||glutes
    leg_extension|坐姿腿屈伸|legs|quads|machine||
    leg_curl|俯卧腿弯举|legs|hamstrings|machine||calves
    seated_leg_curl|坐姿腿弯举|legs|hamstrings|machine||calves
    hip_adduction|坐姿髋内收|legs|adductors|machine||
    nordic_curl|北欧腿弯举|legs|hamstrings|bodyweight|bodyweight|glutes
    bodyweight_squat|徒手深蹲|legs|quads|bodyweight|bodyweight|glutes
    pistol_squat|单腿深蹲|legs|quads|bodyweight|bodyweight|glutes,core
    wall_sit|靠墙静蹲|legs|quads|bodyweight|duration|glutes
    sissy_squat|西西里深蹲|legs|quads|bodyweight|bodyweight|
    ohp|站姿杠铃推举|shoulders|frontDelt|barbell||triceps,core
    seated_ohp|坐姿杠铃推举|shoulders|frontDelt|barbell||triceps
    push_press|借力推举|shoulders|frontDelt|barbell||triceps,legs
    upright_row|杠铃提拉|shoulders|sideDelt|barbell||traps
    db_shoulder_press|坐姿哑铃推举|shoulders|frontDelt|dumbbell||triceps
    arnold_press|阿诺德推举|shoulders|frontDelt|dumbbell||triceps
    lateral_raise|哑铃侧平举|shoulders|sideDelt|dumbbell||traps
    seated_lateral_raise|坐姿侧平举|shoulders|sideDelt|dumbbell||
    front_raise|哑铃前平举|shoulders|frontDelt|dumbbell||
    rear_delt_fly|俯身哑铃飞鸟|shoulders|rearDelt|dumbbell||back
    hammer_shoulder_press|挂片推肩|shoulders|frontDelt|plateLoaded||triceps
    smith_shoulder_press|史密斯推肩|shoulders|frontDelt|smith||triceps
    shoulder_press_machine|器械推肩|shoulders|frontDelt|machine||triceps
    lateral_raise_machine|器械侧平举|shoulders|sideDelt|machine||
    reverse_pec_deck|反向蝴蝶机|shoulders|rearDelt|machine||back
    cable_lateral_raise|绳索侧平举|shoulders|sideDelt|cable||
    cable_front_raise|绳索前平举|shoulders|frontDelt|cable||
    cable_rear_delt_fly|绳索反向飞鸟|shoulders|rearDelt|cable||back
    face_pull|绳索面拉|shoulders|rearDelt|cable||traps,back
    handstand_push_up|倒立撑|shoulders|frontDelt|bodyweight|bodyweight|triceps,core
    pike_push_up|屈体俯卧撑|shoulders|frontDelt|bodyweight|bodyweight|triceps
    band_pull_apart|弹力带拉伸肩后束|shoulders|rearDelt|band||back
    barbell_shrug|杠铃耸肩|traps||barbell||forearms
    shrug|哑铃耸肩|traps||dumbbell||forearms
    hammer_shrug|挂片耸肩|traps||plateLoaded||
    smith_shrug|史密斯耸肩|traps||smith||
    cable_shrug|绳索耸肩|traps||cable||
    y_raise|俯身 Y 字举|traps||dumbbell||shoulders
    barbell_curl|杠铃弯举|biceps||barbell||forearms
    ez_curl|曲杆弯举|biceps||barbell||forearms
    preacher_curl|牧师凳弯举|biceps||barbell||
    drag_curl|拖拽弯举|biceps||barbell||
    db_curl|哑铃交替弯举|biceps||dumbbell||forearms
    incline_db_curl|上斜哑铃弯举|biceps||dumbbell||
    hammer_curl|锤式弯举|biceps||dumbbell||forearms
    concentration_curl|集中弯举|biceps||dumbbell||
    db_preacher_curl|哑铃牧师凳弯举|biceps||dumbbell||
    curl_machine|器械弯举|biceps||machine||
    cable_curl|绳索弯举|biceps||cable||forearms
    rope_hammer_curl|绳索锤式弯举|biceps||cable||forearms
    high_cable_curl|高位绳索弯举|biceps||cable||
    band_curl|弹力带弯举|biceps||band||
    close_grip_bench|窄距卧推|triceps||barbell||chest,shoulders
    skull_crusher|仰卧臂屈伸|triceps||barbell||
    jm_press|JM 卧推|triceps||barbell||chest
    overhead_extension|哑铃颈后臂屈伸|triceps||dumbbell||
    db_skull_crusher|哑铃仰卧臂屈伸|triceps||dumbbell||
    db_kickback|哑铃俯身臂屈伸|triceps||dumbbell||
    smith_close_grip_bench|史密斯窄距卧推|triceps||smith||chest
    triceps_machine|器械臂屈伸|triceps||machine||
    triceps_pushdown|绳索下压|triceps||cable||
    bar_pushdown|直杆下压|triceps||cable||
    overhead_cable_extension|绳索过顶臂屈伸|triceps||cable||
    single_arm_pushdown|单臂绳索下压|triceps||cable||
    bench_dip|凳上臂屈伸|triceps||bodyweight|bodyweight|chest
    triceps_dip|双杠臂屈伸（三头）|triceps||bodyweight|bodyweight|chest
    diamond_push_up|钻石俯卧撑|triceps||bodyweight|bodyweight|chest
    wrist_curl|杠铃腕弯举|forearms||barbell||
    reverse_wrist_curl|反握腕弯举|forearms||barbell||
    reverse_curl|反握弯举|forearms||barbell||biceps
    db_wrist_curl|哑铃腕弯举|forearms||dumbbell||
    farmer_walk|农夫行走|forearms||dumbbell|duration|traps,core
    dead_hang|悬垂|forearms||bodyweight|duration|back
    gripper|握力器|forearms||other||
    hip_thrust|杠铃臀推|glutes|gluteMax|barbell||legs
    sumo_deadlift|相扑硬拉|glutes|gluteMax|barbell||legs,back
    db_hip_thrust|哑铃臀推|glutes|gluteMax|dumbbell||legs
    db_sumo_squat|哑铃相扑深蹲|glutes|gluteMax|dumbbell||legs
    smith_hip_thrust|史密斯臀推|glutes|gluteMax|smith||legs
    hip_thrust_machine|器械臀推|glutes|gluteMax|machine||legs
    glute_kickback_machine|器械后踢腿|glutes|gluteMax|machine||
    hip_abduction|坐姿髋外展|glutes|gluteMed|machine||
    cable_kickback|绳索后踢腿|glutes|gluteMax|cable||
    cable_pull_through|绳索髋伸|glutes|gluteMax|cable||legs
    cable_hip_abduction|绳索髋外展|glutes|gluteMed|cable||
    glute_bridge|臀桥|glutes|gluteMax|bodyweight|bodyweight|legs
    single_leg_glute_bridge|单腿臀桥|glutes|gluteMax|bodyweight|bodyweight|legs
    donkey_kick|跪姿后抬腿|glutes|gluteMax|bodyweight|bodyweight|
    side_leg_raise|侧卧抬腿|glutes|gluteMed|bodyweight|bodyweight|
    clamshell|蚌式开合|glutes|gluteMed|band||
    band_walk|弹力带侧走|glutes|gluteMed|band||
    calf_raise|站姿提踵|calves|gastrocnemius|machine||
    seated_calf_raise|坐姿提踵|calves|soleus|plateLoaded||
    leg_press_calf_raise|倒蹬机提踵|calves|gastrocnemius|plateLoaded||
    smith_calf_raise|史密斯提踵|calves|gastrocnemius|smith||
    db_calf_raise|哑铃单腿提踵|calves|gastrocnemius|dumbbell||
    bodyweight_calf_raise|徒手提踵|calves|gastrocnemius|bodyweight|bodyweight|
    crunch|卷腹|core|abs|bodyweight|bodyweight|
    sit_up|仰卧起坐|core|abs|bodyweight|bodyweight|
    reverse_crunch|反向卷腹|core|abs|bodyweight|bodyweight|
    lying_leg_raise|仰卧举腿|core|abs|bodyweight|bodyweight|
    hanging_leg_raise|悬垂举腿|core|abs|bodyweight|bodyweight|forearms
    hanging_knee_raise|悬垂提膝|core|abs|bodyweight|bodyweight|
    bicycle_crunch|空中自行车|core|obliques|bodyweight|bodyweight|
    v_up|V 字两头起|core|abs|bodyweight|bodyweight|
    dead_bug|死虫式|core|abs|bodyweight|bodyweight|
    plank|平板支撑|core|abs|bodyweight|duration|shoulders
    side_plank|侧平板支撑|core|obliques|bodyweight|duration|
    hollow_hold|空心支撑|core|abs|bodyweight|duration|
    cable_crunch|绳索卷腹|core|abs|cable||
    cable_woodchop|绳索伐木|core|obliques|cable||
    pallof_press|帕洛夫推|core|obliques|cable||
    crunch_machine|器械卷腹|core|abs|machine||
    ab_wheel|健腹轮|core|abs|other|bodyweight|shoulders
    russian_twist|俄罗斯转体|core|obliques|other||
    db_side_bend|哑铃体侧屈|core|obliques|dumbbell||
    power_clean|高翻|fullBody||barbell||legs,back,traps
    clean_and_jerk|挺举|fullBody||barbell||legs,shoulders
    snatch|抓举|fullBody||barbell||legs,shoulders
    thruster|火箭推|fullBody||barbell||legs,shoulders
    kettlebell_swing|壶铃摇摆|fullBody||kettlebell||glutes,back
    kettlebell_clean_press|壶铃翻举|fullBody||kettlebell||shoulders,legs
    turkish_get_up|土耳其起立|fullBody||kettlebell||core,shoulders
    burpee|波比跳|fullBody||bodyweight|bodyweight|chest,legs
    mountain_climber|登山跑|fullBody||bodyweight|duration|core
    jumping_jack|开合跳|fullBody||bodyweight|duration|
    sled_push|推雪橇|fullBody||other|cardio|legs
    battle_rope|战绳|fullBody||other|duration|shoulders
    treadmill_run|跑步机跑步|cardio||cardioMachine|cardio|legs
    incline_walk|爬坡走|cardio||cardioMachine|cardio|glutes,calves
    outdoor_run|户外跑步|cardio||other|cardio|legs
    stationary_bike|动感单车|cardio||cardioMachine|cardio|legs
    elliptical|椭圆机|cardio||cardioMachine|cardio|legs
    rowing_machine|划船机|cardio||cardioMachine|cardio|back,legs
    stair_climber|爬楼机|cardio||cardioMachine|cardio|legs,glutes
    jump_rope|跳绳|cardio||other|duration|calves
    swimming|游泳|cardio||other|cardio|back,shoulders
    cycling|户外骑行|cardio||other|cardio|legs
    """
}
