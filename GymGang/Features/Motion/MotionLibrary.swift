import simd

/// 内置动作的示范。每组一个文件，放在 Library/ 里
enum MotionLibrary {
    static func motion(for seedKey: String) -> Motion? {
        for group in [chest, back, legs, shoulders, traps, biceps, triceps, forearms, glutes, calves, core, fullBody, cardio] {
            if let motion = group(seedKey) { return motion }
        }
        return nil
    }
    static func hasMotion(_ seedKey: String) -> Bool { available.contains(seedKey) }
    /// 列表里每个格子都要问一次，算好存着
    private static let available = Set(ExerciseCatalog.items.map(\.key).filter { motion(for: $0) != nil })
}

extension MuscleID {
    /// 对应动作库里的肌群和细分
    var muscle: (Muscle, SubMuscle?)? {
        switch self {
        case .none: nil
        case .upperChest: (.chest, .upperChest)
        case .midLowerChest: (.chest, .midLowerChest)
        case .lats: (.back, .lats)
        case .upperBack: (.back, .upperBack)
        case .lowerBack: (.back, .lowerBack)
        case .quads: (.legs, .quads)
        case .hamstrings: (.legs, .hamstrings)
        case .adductors: (.legs, .adductors)
        case .frontDelt: (.shoulders, .frontDelt)
        case .sideDelt: (.shoulders, .sideDelt)
        case .rearDelt: (.shoulders, .rearDelt)
        case .gluteMax: (.glutes, .gluteMax)
        case .gluteMed: (.glutes, .gluteMed)
        case .gastrocnemius: (.calves, .gastrocnemius)
        case .soleus: (.calves, .soleus)
        case .abs: (.core, .abs)
        case .obliques: (.core, .obliques)
        case .traps: (.traps, nil)
        case .biceps: (.biceps, nil)
        case .triceps: (.triceps, nil)
        case .forearms: (.forearms, nil)
        }
    }

    /// 在示范里怎么上色：x 主要、y 辅助。主要肌群里没被强调的部分按辅助处理，和肌群图一致；
    /// 「全身」「有氧」本身不对应某块肌肉，用它们的辅助肌群当主要。
    func highlight(_ primary: Muscle, focus: SubMuscle?, secondary: [Muscle]) -> SIMD2<Float> {
        guard let (own, sub) = muscle else { return .zero }
        if primary == .fullBody || primary == .cardio { return secondary.contains(own) ? SIMD2(1, 0) : .zero }
        if own == primary { return focus == nil || sub == nil || sub == focus ? SIMD2(1, 0) : SIMD2(0, 1) }
        return secondary.contains(own) ? SIMD2(0, 1) : .zero
    }
}
