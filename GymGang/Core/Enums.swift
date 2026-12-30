import Foundation

// 注意：rawValue 会写进数据库，发布后不要改名，只能新增。

enum Muscle: String, CaseIterable, Identifiable, Codable {
    case chest, back, legs, shoulders, traps, biceps, triceps, forearms, glutes, calves, core, fullBody, cardio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chest: tr("胸")
        case .back: tr("背")
        case .legs: tr("腿")
        case .shoulders: tr("肩")
        case .traps: tr("斜方肌")
        case .biceps: tr("二头")
        case .triceps: tr("三头")
        case .forearms: tr("前臂")
        case .glutes: tr("臀")
        case .calves: tr("小腿")
        case .core: tr("核心")
        case .fullBody: tr("全身")
        case .cardio: tr("有氧")
        }
    }
    /// 动作库左栏的二级分类
    var subs: [SubMuscle] { SubMuscle.allCases.filter { $0.parent == self } }
}

enum SubMuscle: String, CaseIterable, Identifiable, Codable {
    case upperChest, midLowerChest
    case lats, upperBack, lowerBack
    case quads, hamstrings, adductors
    case frontDelt, sideDelt, rearDelt
    case gluteMax, gluteMed
    case gastrocnemius, soleus
    case abs, obliques
    var id: String { rawValue }
    var parent: Muscle {
        switch self {
        case .upperChest, .midLowerChest: .chest
        case .lats, .upperBack, .lowerBack: .back
        case .quads, .hamstrings, .adductors: .legs
        case .frontDelt, .sideDelt, .rearDelt: .shoulders
        case .gluteMax, .gluteMed: .glutes
        case .gastrocnemius, .soleus: .calves
        case .abs, .obliques: .core
        }
    }
    var title: String {
        switch self {
        case .upperChest: tr("上胸")
        case .midLowerChest: tr("中下胸")
        case .lats: tr("背阔肌")
        case .upperBack: tr("上背")
        case .lowerBack: tr("下背")
        case .quads: tr("股四头")
        case .hamstrings: tr("腘绳肌")
        case .adductors: tr("内收肌")
        case .frontDelt: tr("前束")
        case .sideDelt: tr("中束")
        case .rearDelt: tr("后束")
        case .gluteMax: tr("臀大肌")
        case .gluteMed: tr("臀中肌")
        case .gastrocnemius: tr("腓肠肌")
        case .soleus: tr("比目鱼肌")
        case .abs: tr("腹直肌")
        case .obliques: tr("腹斜肌")
        }
    }
}

enum Equipment: String, CaseIterable, Identifiable, Codable {
    case barbell, dumbbell, plateLoaded, smith, machine, tBar, cable, kettlebell, band, bodyweight, cardioMachine, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .barbell: tr("杠铃")
        case .dumbbell: tr("哑铃")
        case .plateLoaded: tr("挂片器械")
        case .smith: tr("史密斯")
        case .machine: tr("插片器械")
        case .tBar: tr("T 杠")
        case .cable: tr("绳索")
        case .kettlebell: tr("壶铃")
        case .band: tr("弹力带")
        case .bodyweight: tr("自重")
        case .cardioMachine: tr("有氧器械")
        case .other: tr("其他")
        }
    }
    /// 动作库右侧索引用的单字
    var indexTitle: String {
        switch self {
        case .barbell: tr("杠")
        case .dumbbell: tr("哑")
        case .plateLoaded: tr("挂")
        case .smith: tr("史")
        case .machine: tr("器")
        case .tBar: "T"
        case .cable: tr("绳")
        case .kettlebell: tr("壶")
        case .band: tr("弹")
        case .bodyweight: tr("自")
        case .cardioMachine: tr("氧")
        case .other: tr("其")
        }
    }
}

/// 一组该记录什么
enum TrackingMode: String, CaseIterable, Identifiable, Codable {
    /// 重量 × 次数
    case weightReps
    /// 自重动作；weightKg 是额外负重，可为 0
    case bodyweight
    /// 辅助动作；weightKg 是辅助重量，越大越轻松
    case assisted
    /// 计时（如平板支撑）；weightKg 可作负重
    case duration
    /// 有氧：时长、距离、坡度
    case cardio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weightReps: tr("重量 × 次数")
        case .bodyweight: tr("自重（可负重）")
        case .assisted: tr("辅助重量 × 次数")
        case .duration: tr("计时")
        case .cardio: tr("有氧（时长/距离）")
        }
    }
    var usesReps: Bool { self == .weightReps || self == .bodyweight || self == .assisted }
}

enum SetKind: String, CaseIterable, Identifiable, Codable {
    case normal, warmup, drop, failure
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: tr("正式组")
        case .warmup: tr("热身组")
        case .drop: tr("递减组")
        case .failure: tr("力竭组")
        }
    }
    /// 正式组显示序号，其余显示单字标记
    var badge: String? {
        switch self {
        case .normal: nil
        case .warmup: tr("热")
        case .drop: tr("减")
        case .failure: tr("竭")
        }
    }

    // 数法全 App 一样：热身单独数，正式、递减、力竭一起从 1 数起

    /// 这排组里的第 i 个是第几组
    static func number(_ i: Int, in kinds: [SetKind]) -> Int { kinds[...i].count { ($0 == .warmup) == (kinds[i] == .warmup) } }
    /// 小格子里写的：「热」「3」「4减」
    func mark(_ number: Int) -> String { self == .warmup ? badge ?? "" : "\(number)\(badge ?? "")" }
    /// 「第 3 组」「热身第 1 组」
    func name(_ number: Int) -> String { self == .warmup ? tr("热身第 \(number) 组") : tr("第 \(number) 组") }
    /// 读屏念的，递减和力竭也说出来：「第 4 组，递减组」
    func spoken(_ number: Int) -> String { name(number) + (self == .drop || self == .failure ? tr("，") + title : "") }
}

/// 身体数据项目
enum BodyMetricKind: String, CaseIterable, Identifiable, Codable {
    case weight, bodyFat, muscleMass
    case neck, shoulderWidth, chest, upperBust, lowerBust, waist, hip
    case leftArm, rightArm, leftForearm, rightForearm, leftThigh, rightThigh, leftCalf, rightCalf
    var id: String { rawValue }
    enum Unit { case mass, percent, length }
    var unit: Unit {
        switch self {
        case .weight, .muscleMass: .mass
        case .bodyFat: .percent
        default: .length
        }
    }
    var title: String {
        switch self {
        case .weight: tr("体重")
        case .bodyFat: tr("体脂率")
        case .muscleMass: tr("骨骼肌")
        case .neck: tr("颈围")
        case .shoulderWidth: tr("肩围")
        case .chest: tr("胸围")
        case .upperBust: tr("上胸围")
        case .lowerBust: tr("下胸围")
        case .waist: tr("腰围")
        case .hip: tr("臀围")
        case .leftArm: tr("左上臂")
        case .rightArm: tr("右上臂")
        case .leftForearm: tr("左前臂")
        case .rightForearm: tr("右前臂")
        case .leftThigh: tr("左大腿")
        case .rightThigh: tr("右大腿")
        case .leftCalf: tr("左小腿")
        case .rightCalf: tr("右小腿")
        }
    }
}

enum Gender: String, CaseIterable, Identifiable, Codable {
    case male, female
    var id: String { rawValue }
    var title: String { self == .male ? tr("男") : tr("女") }
}
