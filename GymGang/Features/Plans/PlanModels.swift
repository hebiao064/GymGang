import Foundation

// 计划模块的纯数据与纯计算，不依赖界面和数据库。

/// 计划里的一次训练
struct PlanDay: Hashable, Identifiable {
    var id = UUID()
    /// 中文原名，显示用 displayTitle
    var title: String
    var items: [PlannedExercise]
    var displayTitle: String { trName(title) }

    /// 不含热身组
    var workSets: Int { items.reduce(0) { $0 + $1.workSets } }

    /// 减量日：动作不变，组数约减三分之一
    func deloaded() -> PlanDay {
        var day = self
        day.title += trKey("（减量）")
        for i in day.items.indices { day.items[i].workSets = max(1, Int((Double(day.items[i].workSets) * 0.65).rounded())) }
        return day
    }
}

/// 逐周变化方式
enum Progression: Hashable {
    /// 每周相同，重量由使用者自己加
    case steady
    /// 三周一轮，每周每组多做 1 次
    case addReps
    /// 三周一轮，每周每组少做 1 次、重量加一点
    case addLoad
    /// 按 1RM 百分比安排的 9 周力量周期
    case strengthCycle(StrengthCycle.Maxes)
}

/// 启用前的计划。内置计划和智能定制最后都变成它。
struct PlanDraft: Hashable {
    var sourceKey = ""
    var name: String
    var summary: String
    var weeks: Int
    /// 一周的训练
    var base: [PlanDay]
    var progression = Progression.steady
    /// 每几周安排一次减量周；0 表示不安排
    var deloadEvery = 0

    var isStrengthCycle: Bool { if case .strengthCycle = progression { true } else { false } }

    func isDeload(week: Int) -> Bool { !isStrengthCycle && deloadEvery > 1 && week % deloadEvery == 0 }

    func days(week: Int) -> [PlanDay] {
        if case .strengthCycle(let maxes) = progression { return StrengthCycle.days(week: week, maxes: maxes) }
        if isDeload(week: week) { return base.map { $0.deloaded() } }
        let block = deloadEvery > 1 ? deloadEvery : 3
        let step = (week - 1) % block % 3
        guard step > 0, progression != .steady else { return base }
        return base.map { day in
            var day = day
            for i in day.items.indices {
                for j in day.items[i].sets.indices where day.items[i].sets[j].kind != .warmup && day.items[i].sets[j].reps > 0 {
                    let reps = day.items[i].sets[j].reps
                    day.items[i].sets[j].reps = progression == .addReps ? reps + step : max(3, reps - step)
                }
            }
            return day
        }
    }
}

// MARK: - 一个动作的整体读写

extension PlannedExercise {
    var workSets: Int {
        get { sets.count { $0.kind != .warmup } }
        set {
            let target = max(1, newValue)
            while workSets > target, let i = sets.lastIndex(where: { $0.kind != .warmup }) { sets.remove(at: i) }
            while workSets < target { sets.append(sets.last { $0.kind != .warmup } ?? PlannedSet()) }
        }
    }
    var warmupSets: Int {
        get { sets.count { $0.kind == .warmup } }
        set {
            let work = sets.filter { $0.kind != .warmup }
            var warm = sets.filter { $0.kind == .warmup }
            let target = max(0, newValue)
            while warm.count > target { warm.removeLast() }
            while warm.count < target {
                var set = warm.last ?? work.first ?? PlannedSet()
                // 不写重量，开始训练时按正式组推算；否则之后改了正式组，热身重量就对不上
                if warm.isEmpty { set.weightKg = 0 }
                set.kind = .warmup
                warm.append(set)
            }
            sets = warm + work
        }
    }
    private var firstWork: PlannedSet { sets.first { $0.kind != .warmup } ?? PlannedSet() }
    private mutating func updateWork(_ change: (inout PlannedSet) -> Void) {
        for i in sets.indices where sets[i].kind != .warmup { change(&sets[i]) }
    }
    var reps: Int { get { firstWork.reps } set { updateWork { $0.reps = newValue } } }
    var weightKg: Double { get { firstWork.weightKg } set { updateWork { $0.weightKg = newValue } } }
    var durationSeconds: Int { get { firstWork.durationSeconds } set { updateWork { $0.durationSeconds = newValue } } }
    var distanceMeters: Double { get { firstWork.distanceMeters } set { updateWork { $0.distanceMeters = newValue } } }
    /// 正式组是否都一样
    var isUniform: Bool { Set(sets.filter { $0.kind != .warmup }).count <= 1 }

    /// 换成别的动作。记录方式变了（比如次数换成计时）就改用新动作的默认安排；fresh 是新动作的默认安排。
    func replaced(by fresh: PlannedExercise, from old: TrackingMode, to new: TrackingMode) -> PlannedExercise {
        var item = self
        item.exerciseKey = fresh.exerciseKey
        // 原动作的重量对新动作没有意义
        for i in item.sets.indices { item.sets[i].weightKg = 0 }
        guard new.usesReps != old.usesReps || (new == .cardio) != (old == .cardio) else { return item }
        if new == .cardio || old == .cardio { item.sets = fresh.sets } else {
            // 组数留着，每组照新动作的同一组，不够就照最后一组
            item.sets = (0..<max(1, workSets)).map { $0 < fresh.sets.count ? fresh.sets[$0] : fresh.sets.last ?? PlannedSet() }
        }
        item.restSeconds = fresh.restSeconds
        item.note = ""
        return item
    }
}

// MARK: - 日期安排

enum PlanSchedule {
    /// 从 start 当天起，依次落在选中的星期几上（1 = 周日 … 7 = 周六）
    static func dates(from start: Date, weekdays: Set<Int>, count: Int, calendar: Calendar = .training) -> [Date] {
        let valid = weekdays.intersection(1...7)
        guard !valid.isEmpty, count > 0 else { return [] }
        var result: [Date] = []
        var day = calendar.startOfDay(for: start)
        while result.count < count {
            if valid.contains(calendar.component(.weekday, from: day)) { result.append(day) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return result
    }

    static func defaultWeekdays(_ count: Int) -> Set<Int> {
        switch count {
        case ...1: [2]
        case 2: [2, 5]
        case 3: [2, 4, 6]
        case 4: [2, 3, 5, 6]
        case 5: [2, 3, 4, 6, 7]
        case 6: [2, 3, 4, 5, 6, 7]
        default: Set(1...7)
        }
    }

    /// 最早一次过期的训练距今几天；没有过期返回 0
    static func overdueDays(_ pending: [Date], today: Date, calendar: Calendar = .training) -> Int {
        guard let first = pending.min() else { return 0 }
        return max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: today)).day ?? 0)
    }

    /// 自动顺延：有过期未练的日子时，所有未练的日子整体后移，让最早的一次落在今天，间隔不变
    static func postponed(_ pending: [Date], today: Date, calendar: Calendar = .training) -> [Date] {
        let days = overdueDays(pending, today: today, calendar: calendar)
        return days == 0 ? pending : pending.map { shift($0, days: days, calendar: calendar) }
    }

    static func shift(_ date: Date, days: Int, calendar: Calendar = .training) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: date) ?? date)
    }
}

// MARK: - 加重

enum PlanLoad {
    /// 按比例加重并向上取到方便配重的整数；辅助动作则减少辅助重量
    static func increased(_ kg: Double, by ratio: Double, assisted: Bool = false, unit: WeightUnit = .kg) -> Double {
        guard kg > 0, ratio > 0 else { return kg }
        let value = unit.fromKg(kg)
        let step: Double = switch unit {
        case .kg: kg < 20 ? 0.5 : kg < 50 ? 1 : 2.5
        case .jin: kg < 20 ? 1 : kg < 50 ? 2 : 5
        case .lb: kg < 20 ? 1 : kg < 50 ? 2.5 : 5
        }
        // 减去极小值，避免 105.00000000000001 被取整到 107.5
        let result = assisted ? max(0, (value * (1 - ratio) / step + 1e-6).rounded(.down) * step) : (value * (1 + ratio) / step - 1e-6).rounded(.up) * step
        return unit.toKg(result)
    }

    /// 下一周期的训练内容。没写重量，或只在第一次写了重量的动作（上一轮生成的就是这样），第一次按实际练到的重量加，之后自然沿用；
    /// 多次写明重量的是用户自己排的，按比例整体加。
    static func nextCycle(_ days: [[PlannedExercise]], increase: Double, unit: WeightUnit = .kg, lastWeight: (String) -> Double, isAssisted: (String) -> Bool) -> [[PlannedExercise]] {
        var written: [String: Int] = [:]
        for item in days.joined() where item.sets.contains(where: { $0.weightKg > 0 }) { written[item.exerciseKey, default: 0] += 1 }
        var seen: Set<String> = []
        return days.map { items in
            items.map { item in
                var item = item
                let assisted = isAssisted(item.exerciseKey)
                let first = seen.insert(item.exerciseKey).inserted
                let hasWeight = item.sets.contains { $0.weightKg > 0 }
                let last = hasWeight && first && written[item.exerciseKey] == 1 && item.isUniform ? lastWeight(item.exerciseKey) : 0
                if last > 0 {
                    for i in item.sets.indices { item.sets[i].weightKg = 0 }
                    item.weightKg = increased(last, by: increase, assisted: assisted, unit: unit)
                } else if hasWeight {
                    for i in item.sets.indices { item.sets[i].weightKg = increased(item.sets[i].weightKg, by: increase, assisted: assisted, unit: unit) }
                } else if first, increase > 0 {
                    item.weightKg = increased(lastWeight(item.exerciseKey), by: increase, assisted: assisted, unit: unit)
                }
                return item
            }
        }
    }
}

// MARK: - 肌群与时长估算

struct MuscleShare {
    var muscle: Muscle
    var secondary: [Muscle]
    var sets: Int
}

enum PlanMath {
    static let catalog = Dictionary(ExerciseCatalog.items.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })

    /// 每个肌群的组数：主要肌群算 1 组，辅助肌群算半组
    static func muscleSets(_ shares: [MuscleShare]) -> [Muscle: Double] {
        var result: [Muscle: Double] = [:]
        for share in shares {
            result[share.muscle, default: 0] += Double(share.sets)
            for m in share.secondary where m != share.muscle { result[m, default: 0] += Double(share.sets) / 2 }
        }
        return result
    }

    /// 只算主要肌群
    static func primarySets(_ items: [PlannedExercise]) -> [Muscle: Int] {
        var result: [Muscle: Int] = [:]
        for item in items { if let e = catalog[item.exerciseKey] { result[e.muscle, default: 0] += item.workSets } }
        return result
    }

    /// 归一化到 0...1，给肌群图用
    static func intensity(_ sets: [Muscle: Double]) -> [Muscle: Double] {
        guard let top = sets.values.max(), top > 0 else { return [:] }
        return sets.mapValues { $0 / top }
    }

    static func ranked(_ sets: [Muscle: Double]) -> [(muscle: Muscle, sets: Double)] {
        sets.filter { $0.value > 0 }.map { ($0.key, $0.value) }
            .sorted { $0.1 == $1.1 ? order($0.0) < order($1.0) : $0.1 > $1.1 }
    }
    private static func order(_ m: Muscle) -> Int { Muscle.allCases.firstIndex(of: m) ?? 0 }

    /// 预计时长（分钟）：每次约 4 秒，加组间休息和换动作的时间
    static func minutes(_ items: [PlannedExercise]) -> Int {
        let seconds = items.reduce(0) { total, item in
            total + 60 + item.sets.reduce(0) { $0 + ($1.durationSeconds > 0 ? $1.durationSeconds : $1.reps * 4) + item.restSeconds }
        }
        return Int((Double(seconds) / 60).rounded(.up))
    }
}

// MARK: - 超级组

/// 操作一列超级组标识：相邻且相同的非空标识是一组
enum Supersets {
    /// 去掉只剩一个动作的组；同一标识被隔开时，后面的部分换新标识
    static func normalized(_ ids: [String]) -> [String] {
        var result = ids
        var used: Set<String> = []
        var i = 0
        while i < ids.count {
            var j = i + 1
            while j < ids.count, ids[j] == ids[i] { j += 1 }
            if !ids[i].isEmpty {
                let id = j - i < 2 ? "" : used.contains(ids[i]) ? UUID().uuidString : ids[i]
                for k in i..<j { result[k] = id }
                used.insert(ids[i])
            }
            i = j
        }
        return result
    }

    /// 把第 i 个和下一个合成一组（已有的组会并进来）
    static func linked(_ ids: [String], at i: Int) -> [String] {
        guard ids.indices.contains(i), ids.indices.contains(i + 1) else { return ids }
        var result = ids
        let (a, b) = (ids[i], ids[i + 1])
        let id = !a.isEmpty ? a : !b.isEmpty ? b : UUID().uuidString
        for k in ids.indices where k == i || k == i + 1 || (!a.isEmpty && ids[k] == a) || (!b.isEmpty && ids[k] == b) { result[k] = id }
        return result
    }

    static func unlinked(_ ids: [String], at i: Int) -> [String] {
        guard ids.indices.contains(i) else { return ids }
        var result = ids
        result[i] = ""
        return normalized(result)
    }
}
