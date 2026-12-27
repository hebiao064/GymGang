import Foundation

/// 把其他 App 导出的英文动作名对应到内置动作；对不上时推测肌群和器材
enum ImportedExerciseNames {
    /// 词序、标点、大小写、单复数不影响匹配："Bench Press (Barbell)" 等同 "barbell bench press"
    static func normalize(_ name: String) -> String {
        words(name).sorted().joined(separator: " ")
    }

    private static func words(_ name: String) -> [String] {
        let joined = ["pullup": "pull up", "pushup": "push up", "chinup": "chin up", "situp": "sit up", "pulldown": "pull down", "pushdown": "push down",
                      "kickback": "kick back", "stepup": "step up", "skullcrusher": "skull crusher", "crossover": "cross over", "legpress": "leg press"]
        return name.lowercased().split { !$0.isLetter && !$0.isNumber }.flatMap { word -> [String] in
            var w = String(word)
            if w.hasSuffix("ches") { w.removeLast(2) } else if w.count > 2, w.hasSuffix("s"), !w.hasSuffix("ss") { w.removeLast() }
            return (joined[w] ?? w).split(separator: " ").map(String.init)
        }
    }

    static func seedKey(for name: String) -> String? { keys[normalize(name)] }

    /// key|英文名;英文名
    private static let keys: [String: String] = Dictionary(
        raw.split(separator: "\n").flatMap { line -> [(String, String)] in
            let parts = line.split(separator: "|")
            guard parts.count == 2 else { return [] }
            return parts[1].split(separator: ";").map { (normalize(String($0)), String(parts[0])) }
        }, uniquingKeysWith: { a, _ in a })

    static var allSeedKeys: Set<String> { Set(keys.values) }

    static func guess(_ name: String) -> (muscle: Muscle, equipment: Equipment) {
        let text = " " + words(name).joined(separator: " ") + " "
        func first<T>(_ rules: [(T, [String])]) -> T? { rules.first { $0.1.contains { text.contains(" \($0) ") } }?.0 }
        let equipment: Equipment = first([
            (.smith, ["smith"]), (.barbell, ["barbell", "ez bar", "trap bar"]), (.dumbbell, ["dumbbell", "db"]), (.kettlebell, ["kettlebell", "kb"]),
            (.cable, ["cable"]), (.band, ["band", "resistance"]), (.tBar, ["t bar"]), (.plateLoaded, ["plate loaded", "iso lateral"]), (.machine, ["machine", "lever"]),
            (.bodyweight, ["bodyweight", "push up", "pull up", "chin up", "sit up", "plank", "dip"]),
        ]) ?? .other
        let muscle: Muscle = first([
            (.cardio, ["running", "run", "treadmill", "cycling", "bike", "elliptical", "swimming", "swim", "walking", "walk", "hiking", "stair", "rowing", "jump rope", "cardio", "aerobic"]),
            (.forearms, ["wrist", "forearm", "grip"]), (.traps, ["shrug", "trap"]), (.calves, ["calf", "calve"]),
            (.triceps, ["tricep", "skull", "push down", "close grip bench"]),
            (.glutes, ["hip thrust", "glute", "abduction", "abductor"]),
            (.legs, ["squat", "lunge", "leg curl", "leg extension", "leg press", "hamstring", "quad", "adduction", "adductor", "step up", "romanian"]),
            (.biceps, ["bicep", "curl"]),
            (.core, ["crunch", "plank", "ab", "sit up", "leg raise", "knee raise", "twist", "oblique", "core", "woodchop"]),
            (.shoulders, ["shoulder", "overhead", "lateral raise", "front raise", "delt", "military", "arnold", "face pull", "upright"]),
            (.back, ["row", "pull down", "pull up", "chin up", "lat", "deadlift", "back", "pullover"]),
            (.chest, ["bench", "chest", "fly", "push up", "pec", "dip", "incline", "decline"]),
        ]) ?? .fullBody
        return (muscle, muscle == .cardio && equipment == .other ? .cardioMachine : equipment)
    }

    /// 按实际填了什么推断记录方式
    static func guessMode(_ sets: [CSVSet], muscle: Muscle, equipment: Equipment) -> TrackingMode {
        if muscle == .cardio || sets.contains(where: { $0.meters > 0 }) { return .cardio }
        if !sets.contains(where: { $0.reps > 0 }) { return .duration }
        if equipment == .bodyweight, !sets.contains(where: { $0.weightKg > 0 }) { return .bodyweight }
        return .weightReps
    }

    private static let raw = """
    bench_press|Bench Press (Barbell);Bench Press;Flat Barbell Bench Press
    paused_bench|Paused Bench Press (Barbell);Bench Press Paused
    wide_bench|Bench Press - Wide Grip (Barbell);Wide Grip Bench Press
    incline_bench|Incline Bench Press (Barbell);Incline Bench Press
    decline_bench|Decline Bench Press (Barbell);Decline Bench Press
    floor_press|Floor Press (Barbell);Floor Press
    db_bench|Bench Press (Dumbbell)
    incline_db_bench|Incline Bench Press (Dumbbell);Incline Dumbbell Press
    decline_db_bench|Decline Bench Press (Dumbbell)
    db_fly|Chest Fly (Dumbbell);Dumbbell Fly
    incline_db_fly|Incline Chest Fly (Dumbbell);Incline Fly (Dumbbell)
    db_pullover|Pullover (Dumbbell)
    hammer_chest_press|Iso-Lateral Chest Press (Machine);Chest Press (Plate Loaded)
    hammer_incline_press|Incline Chest Press (Machine)
    smith_bench|Bench Press (Smith Machine)
    smith_incline_bench|Incline Bench Press (Smith Machine)
    chest_press_machine|Chest Press (Machine);Seated Chest Press (Machine)
    pec_deck|Pec Deck;Chest Fly (Machine);Butterfly (Pec Deck);Pec Deck (Machine);Chest Fly
    cable_crossover|Cable Crossover;Cable Fly Crossovers;Chest Fly (Cable);Seated Chest Flys (Cable);Cable Fly
    low_cable_fly|Low Cable Fly Crossovers;Low Cable Fly
    push_up|Push Up;Push Up (Bodyweight);Push Up (Weighted)
    incline_push_up|Incline Push Ups;Incline Push Up
    decline_push_up|Decline Push Up;Decline Push Up (Weighted)
    chest_dip|Chest Dip;Chest Dip (Weighted);Chest Dip (Bodyweight)
    assisted_dip|Chest Dip (Assisted);Triceps Dip (Assisted);Dip (Assisted)
    deadlift|Deadlift (Barbell);Deadlift
    rack_pull|Rack Pull (Barbell);Rack Pull
    deficit_deadlift|Deficit Deadlift (Barbell);Deficit Deadlift
    barbell_row|Bent Over Row (Barbell);Barbell Row;Bent Over Row
    pendlay_row|Pendlay Row (Barbell);Pendlay Row
    underhand_row|Bent Over Row - Underhand (Barbell);Reverse Grip Bent Over Row (Barbell)
    good_morning|Good Morning (Barbell);Good Morning
    db_row|Bent Over One Arm Row (Dumbbell);Dumbbell Row;One Arm Row (Dumbbell);Bent Over Row (Dumbbell);Single Arm Row (Dumbbell)
    chest_supported_row|Chest Supported Incline Row (Dumbbell);Incline Row (Dumbbell);Chest Supported Row (Dumbbell)
    t_bar_row|T Bar Row
    hammer_row|Iso-Lateral Row (Machine);Iso-Lateral High Row (Machine);Iso-Lateral Low Row
    machine_row|Seated Row (Machine);Row (Machine)
    back_extension_machine|Back Extension (Machine)
    lat_pulldown|Lat Pulldown (Cable);Lat Pulldown;Lat Pulldown (Machine)
    close_grip_pulldown|Lat Pulldown - Close Grip (Cable)
    reverse_grip_pulldown|Lat Pulldown - Underhand (Cable);Reverse Grip Lat Pulldown (Cable)
    single_arm_pulldown|Lat Pulldown (Single Arm);Single Arm Lat Pulldown;Lat Pulldown - Single Arm (Cable)
    seated_row|Seated Row (Cable);Seated Cable Row;Seated Cable Row - V Grip (Cable);Seated Cable Row - Bar Grip
    single_arm_cable_row|Single Arm Cable Row
    straight_arm_pulldown|Straight Arm Lat Pulldown (Cable);Straight Arm Pulldown
    pull_up|Pull Up;Pull Up (Weighted);Pull Up (Bodyweight)
    chin_up|Chin Up;Chin Up (Weighted);Chin Up (Bodyweight)
    neutral_pull_up|Neutral Grip Pull Up;Pull Up - Neutral Grip
    assisted_pull_up|Pull Up (Assisted);Chin Up (Assisted)
    muscle_up|Muscle Up;Bar Muscle Up
    inverted_row|Inverted Row;Inverted Row (Bodyweight)
    back_extension|Back Extension;Back Extension (Hyperextension);Hyperextension;Back Extension (Weighted Hyperextension)
    superman|Superman
    squat|Squat (Barbell);Squat;Back Squat;High Bar Squat
    low_bar_squat|Low Bar Squat
    paused_squat|Pause Squat (Barbell);Paused Squat
    front_squat|Front Squat (Barbell);Front Squat
    box_squat|Box Squat (Barbell);Box Squat
    barbell_lunge|Lunge (Barbell)
    romanian_deadlift|Romanian Deadlift (Barbell);Romanian Deadlift;RDL
    stiff_leg_deadlift|Stiff Leg Deadlift (Barbell);Straight Leg Deadlift
    goblet_squat|Goblet Squat;Goblet Squat (Dumbbell);Goblet Squat (Kettlebell)
    db_squat|Squat (Dumbbell)
    bulgarian_split_squat|Bulgarian Split Squat;Bulgarian Split Squat (Dumbbell)
    lunge|Lunge (Dumbbell);Lunge
    walking_lunge|Walking Lunge (Dumbbell);Walking Lunge
    db_step_up|Dumbbell Step Up;Step Up
    db_romanian_deadlift|Romanian Deadlift (Dumbbell)
    leg_press|Leg Press;Leg Press (Plate Loaded);Leg Press (Machine)
    hack_squat|Hack Squat;Hack Squat (Machine)
    pendulum_squat|Pendulum Squat (Machine);Pendulum Squat
    belt_squat|Belt Squat (Machine);Belt Squat
    smith_squat|Squat (Smith Machine)
    seated_leg_press|Seated Leg Press (Machine);Leg Press Horizontal (Machine);Seated Leg Press
    leg_extension|Leg Extension (Machine);Leg Extension
    leg_curl|Lying Leg Curl (Machine);Lying Leg Curl;Leg Curl
    seated_leg_curl|Seated Leg Curl (Machine);Seated Leg Curl
    hip_adduction|Hip Adduction (Machine);Hip Adductor (Machine)
    nordic_curl|Nordic Hamstrings Curls;Nordic Curl
    bodyweight_squat|Squat (Bodyweight);Air Squat;Bodyweight Squat
    pistol_squat|Pistol Squat
    wall_sit|Wall Sit
    ohp|Overhead Press (Barbell);Standing Military Press (Barbell);Overhead Press;Military Press;Shoulder Press (Barbell)
    seated_ohp|Seated Overhead Press (Barbell);Seated Shoulder Press (Barbell)
    push_press|Push Press;Push Press (Barbell)
    upright_row|Upright Row (Barbell);Upright Row
    db_shoulder_press|Shoulder Press (Dumbbell);Seated Overhead Press (Dumbbell);Overhead Press (Dumbbell);Seated Shoulder Press (Dumbbell)
    arnold_press|Arnold Press (Dumbbell);Arnold Press
    lateral_raise|Lateral Raise (Dumbbell);Lateral Raise;Side Lateral Raise
    seated_lateral_raise|Seated Lateral Raise (Dumbbell)
    front_raise|Front Raise (Dumbbell);Front Raise
    rear_delt_fly|Rear Delt Reverse Fly (Dumbbell);Reverse Fly (Dumbbell);Rear Delt Fly (Dumbbell);Rear Delt Fly
    smith_shoulder_press|Overhead Press (Smith Machine);Shoulder Press (Smith Machine)
    shoulder_press_machine|Shoulder Press (Machine);Seated Shoulder Press (Machine);Shoulder Press (Machine Plates)
    lateral_raise_machine|Lateral Raise (Machine)
    reverse_pec_deck|Reverse Fly (Machine);Rear Delt Reverse Fly (Machine);Reverse Pec Deck
    cable_lateral_raise|Lateral Raise (Cable);Single Arm Lateral Raise (Cable)
    cable_front_raise|Front Raise (Cable)
    cable_rear_delt_fly|Reverse Fly (Cable);Rear Delt Reverse Fly (Cable)
    face_pull|Face Pull (Cable);Face Pull
    handstand_push_up|Handstand Push Up
    pike_push_up|Pike Pushup;Pike Push Up
    band_pull_apart|Band Pullaparts;Pull Apart (Band);Band Pull Apart
    barbell_shrug|Shrug (Barbell)
    shrug|Shrug (Dumbbell);Shrug
    smith_shrug|Shrug (Smith Machine)
    cable_shrug|Shrug (Cable)
    barbell_curl|Bicep Curl (Barbell);Barbell Curl
    ez_curl|EZ Bar Biceps Curl;Bicep Curl (EZ Bar)
    preacher_curl|Preacher Curl (Barbell);Preacher Curl
    drag_curl|Drag Curl
    db_curl|Bicep Curl (Dumbbell);Bicep Curl;Dumbbell Curl
    incline_db_curl|Seated Incline Curl (Dumbbell);Incline Curl (Dumbbell)
    hammer_curl|Hammer Curl (Dumbbell);Hammer Curl
    concentration_curl|Concentration Curl (Dumbbell);Concentration Curl
    db_preacher_curl|Preacher Curl (Dumbbell)
    curl_machine|Bicep Curl (Machine);Preacher Curl (Machine)
    cable_curl|Bicep Curl (Cable)
    rope_hammer_curl|Hammer Curl (Cable);Rope Cable Curl
    close_grip_bench|Bench Press - Close Grip (Barbell);Close Grip Bench Press
    skull_crusher|Skullcrusher (Barbell);Skullcrusher;Lying Triceps Extension (Barbell)
    jm_press|JM Press (Barbell);JM Press
    overhead_extension|Triceps Extension (Dumbbell);Overhead Triceps Extension (Dumbbell)
    db_skull_crusher|Skullcrusher (Dumbbell)
    db_kickback|Triceps Kickback (Dumbbell);Triceps Kickback
    triceps_machine|Triceps Extension (Machine)
    triceps_pushdown|Triceps Pushdown;Triceps Pushdown (Cable);Triceps Rope Pushdown
    bar_pushdown|Triceps Pushdown (Cable - Straight Bar);Triceps Pushdown (Straight Bar)
    single_arm_pushdown|Single Arm Triceps Pushdown (Cable)
    overhead_cable_extension|Triceps Extension (Cable);Overhead Triceps Extension (Cable)
    bench_dip|Bench Dip
    triceps_dip|Triceps Dip;Triceps Dip (Weighted);Triceps Dip (Bodyweight)
    diamond_push_up|Diamond Push Up
    wrist_curl|Seated Palms Up Wrist Curl;Wrist Curl (Barbell);Wrist Curl
    reverse_curl|Reverse Curl (Barbell);Reverse Curl
    farmer_walk|Farmers Walk
    dead_hang|Dead Hang
    hip_thrust|Hip Thrust (Barbell);Hip Thrust
    sumo_deadlift|Sumo Deadlift (Barbell);Sumo Deadlift
    smith_hip_thrust|Hip Thrust (Smith Machine)
    hip_thrust_machine|Hip Thrust (Machine)
    glute_kickback_machine|Glute Kickback (Machine);Rear Kick (Machine)
    hip_abduction|Hip Abduction (Machine);Hip Abductor (Machine)
    cable_kickback|Standing Cable Glute Kickbacks;Glute Kickback (Cable);Cable Kickback
    cable_pull_through|Cable Pull Through;Pull Through (Cable)
    glute_bridge|Glute Bridge
    single_leg_glute_bridge|Single Leg Glute Bridge
    clamshell|Clamshell
    calf_raise|Standing Calf Raise (Barbell);Standing Calf Raise (Machine);Standing Calf Raise
    seated_calf_raise|Seated Calf Raise;Seated Calf Raise (Plate Loaded);Seated Calf Raise (Machine)
    leg_press_calf_raise|Calf Press (Machine);Calf Press on Leg Press;Calf Press on Seated Leg Press
    smith_calf_raise|Standing Calf Raise (Smith Machine);Standing Calf Raise (Smith)
    db_calf_raise|Standing Calf Raise (Dumbbell);Single Leg Standing Calf Raise (Dumbbell)
    bodyweight_calf_raise|Standing Calf Raise (Bodyweight)
    crunch|Crunch;Crunch (Weighted)
    sit_up|Sit Up;Sit Up (Weighted)
    reverse_crunch|Reverse Crunch
    lying_leg_raise|Lying Leg Raise
    hanging_leg_raise|Hanging Leg Raise
    hanging_knee_raise|Hanging Knee Raise;Knee Raise (Captain's Chair);Knee Raise Parallel Bars
    bicycle_crunch|Bicycle Crunch
    v_up|V Up
    dead_bug|Dead Bug
    plank|Plank
    side_plank|Side Plank
    hollow_hold|Hollow Hold
    cable_crunch|Cable Crunch;Crunch (Cable)
    cable_woodchop|Cable Twist (Up to Down);Woodchop (Cable)
    pallof_press|Cable Core Palloff Press;Pallof Press
    crunch_machine|Crunch (Machine)
    ab_wheel|Ab Wheel
    russian_twist|Russian Twist;Russian Twist (Weighted);Russian Twist (Bodyweight)
    db_side_bend|Side Bend (Dumbbell);Side Bend
    power_clean|Power Clean
    clean_and_jerk|Clean and Jerk;Clean and Jerk (Barbell)
    snatch|Snatch (Barbell);Snatch
    thruster|Thruster (Barbell);Thruster
    kettlebell_swing|Kettlebell Swing
    turkish_get_up|Turkish Get Up;Kettlebell Turkish Get Up
    burpee|Burpee
    mountain_climber|Mountain Climber
    jumping_jack|Jumping Jack
    sled_push|Sled Push
    battle_rope|Battle Ropes
    treadmill_run|Treadmill;Running (Treadmill)
    outdoor_run|Running;Running (Outdoor)
    stationary_bike|Cycling (Indoor);Spinning;Stationary Bike;Air Bike
    elliptical|Elliptical Trainer;Elliptical Machine
    rowing_machine|Rowing (Machine);Rowing Machine
    stair_climber|Stair Machine;Climbing (Stair Machine);Stair Machine (Steps);Stair Machine (Floors)
    jump_rope|Jump Rope
    swimming|Swimming
    cycling|Cycling;Cycling (Outdoor)
    """
}
