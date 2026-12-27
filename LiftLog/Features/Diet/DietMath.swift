import Foundation

// 饮食模块的纯计算，不依赖界面和数据库。

struct Nutrition: Equatable {
    var kcal: Double = 0
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0

    /// 按 4/4/9 折算的热量
    var macroKcal: Double { protein * 4 + carbs * 4 + fat * 9 }
    /// 没填热量时按营养素折算
    var fillingKcal: Nutrition { kcal > 0 ? self : Nutrition(kcal: macroKcal.rounded(), protein: protein, carbs: carbs, fat: fat) }

    static func + (a: Nutrition, b: Nutrition) -> Nutrition {
        Nutrition(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }
    static func * (a: Nutrition, k: Double) -> Nutrition {
        Nutrition(kcal: a.kcal * k, protein: a.protein * k, carbs: a.carbs * k, fat: a.fat * k)
    }
}

extension Sequence where Element == Nutrition {
    func sum() -> Nutrition { reduce(Nutrition(), +) }
}

enum DietText {
    /// 整数，带千分位
    static func int(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0)).locale(.app)) }
    /// 最多一位小数
    static func one(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1)).locale(.app)) }
    static func hours(_ t: TimeInterval) -> String {
        let minutes = max(0, Int(t / 60))
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return tr("\(m) 分钟") }
        return m == 0 ? tr("\(h) 小时") : tr("\(h) 小时 \(m) 分")
    }
}

// MARK: - 可自定义的项目

/// 营养环里的项目
enum DietMetric: String, CaseIterable, Identifiable {
    case kcal, protein, carbs, fat, water
    var id: String { rawValue }
    var title: String {
        switch self {
        case .kcal: tr("热量")
        case .protein: tr("蛋白质")
        case .carbs: tr("碳水")
        case .fat: tr("脂肪")
        case .water: tr("饮水")
        }
    }
    var unit: String {
        switch self {
        case .kcal: tr("千卡")
        case .water: tr("毫升")
        default: tr("克")
        }
    }
    func value(_ n: Nutrition, waterMl: Double) -> Double {
        switch self {
        case .kcal: n.kcal
        case .protein: n.protein
        case .carbs: n.carbs
        case .fat: n.fat
        case .water: waterMl
        }
    }
    /// 当天算不算达标。热量看是否接近目标，蛋白质和饮水看是否够量。
    func isReached(_ value: Double, goal: Double) -> Bool {
        guard goal > 0, value > 0 else { return false }
        switch self {
        case .kcal: return (0.9...1.1).contains(value / goal)
        case .protein: return value / goal >= 0.9
        case .carbs, .fat: return (0.8...1.2).contains(value / goal)
        case .water: return value >= goal
        }
    }
    var reachedRule: String {
        switch self {
        case .kcal: tr("在目标的 90%–110% 之间算达标")
        case .protein: tr("达到目标的 90% 算达标")
        case .carbs, .fat: tr("在目标的 80%–120% 之间算达标")
        case .water: tr("喝够目标量算达标")
        }
    }
}

/// 首页快捷入口
enum DietShortcut: String, CaseIterable, Identifiable {
    case search, scan, quick, water, fasting
    var id: String { rawValue }
    var title: String {
        switch self {
        case .search: tr("搜索")
        case .scan: tr("扫码")
        case .quick: tr("记热量")
        case .water: tr("饮水")
        case .fasting: tr("断食")
        }
    }
    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .scan: "barcode.viewfinder"
        case .quick: "flame"
        case .water: "drop"
        case .fasting: "timer"
        }
    }
}

/// 可排序、可隐藏的列表，存成 "kcal,protein,-water"，减号表示隐藏
struct OrderedChoice<Item: RawRepresentable & CaseIterable & Identifiable & Equatable>: Identifiable where Item.RawValue == String {
    let item: Item
    var isOn: Bool
    var id: Item.ID { item.id }

    /// 忽略不认识的项目，补上新增的项目
    static func decode(_ raw: String, hiddenByDefault: [Item] = []) -> [OrderedChoice] {
        var result: [OrderedChoice] = []
        for part in raw.split(separator: ",") {
            let off = part.hasPrefix("-")
            guard let item = Item(rawValue: String(off ? part.dropFirst() : part)), !result.contains(where: { $0.item == item }) else { continue }
            result.append(OrderedChoice(item: item, isOn: !off))
        }
        for item in Item.allCases where !result.contains(where: { $0.item == item }) {
            result.append(OrderedChoice(item: item, isOn: !hiddenByDefault.contains(item)))
        }
        return result
    }
    static func encode(_ list: [OrderedChoice]) -> String {
        list.map { ($0.isOn ? "" : "-") + $0.item.rawValue }.joined(separator: ",")
    }
}

/// 餐次。id 写进 FoodLog.meal，改名只改 name，历史记录不受影响。
struct Meal: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var displayName: String { trName(name) }

    static let defaults = [Meal(id: "breakfast", name: trKey("早餐")), Meal(id: "lunch", name: trKey("午餐")), Meal(id: "dinner", name: trKey("晚餐")), Meal(id: "snack", name: trKey("加餐"))]

    static func decode(_ data: Data) -> [Meal] {
        let list = (try? JSONDecoder().decode([Meal].self, from: data)) ?? []
        return list.isEmpty ? defaults : list
    }
    static func encode(_ meals: [Meal]) -> Data { (try? JSONEncoder().encode(meals)) ?? Data() }

    /// 新餐次用名称作 id，重名时加序号
    static func new(named name: String, existing: [Meal]) -> Meal {
        let used = Set((existing + defaults).map(\.id))
        var id = name, n = 2
        while used.contains(id) { id = "\(name) \(n)"; n += 1 }
        return Meal(id: id, name: name)
    }

    /// 记录里的餐次已被删除时，用内置名或原 id 显示
    static func title(_ id: String, in meals: [Meal]) -> String {
        (meals + defaults).first { $0.id == id }?.displayName ?? id
    }

    /// 供选择的餐次；current 已从设置里删掉时补在最后
    static func options(_ meals: [Meal], including current: Meal) -> [Meal] {
        meals.contains { $0.id == current.id } ? meals : meals + [current]
    }

    /// 按时间猜当前餐次
    static func suggested(hour: Int, in meals: [Meal]) -> Meal {
        let id = switch hour {
        case 4..<10: "breakfast"
        case 10..<15: "lunch"
        case 17..<21: "dinner"
        default: "snack"
        }
        return meals.first { $0.id == id } ?? meals.first ?? defaults[0]
    }

    /// 补记其他日期时用的钟点
    var defaultHour: Int {
        switch id {
        case "breakfast": 8
        case "lunch": 12
        case "dinner": 18
        case "snack": 15
        default: 12
        }
    }
}

// MARK: - 份量

struct PortionUnit: Hashable, Identifiable {
    let title: String
    let grams: Double
    /// 食物自带的常用份量
    var isServing = false
    var id: String { title }

    /// 基本单位（克 / 毫升）+ 常用份量 + 两（英文是盎司）
    static func options(base: String, servingName: String, servingGrams: Double) -> [PortionUnit] {
        var list = [PortionUnit(title: base, grams: 1)]
        if servingGrams > 0 {
            let name = trName(cleanName(servingName))
            if name != base { list.append(PortionUnit(title: name, grams: servingGrams, isServing: true)) }
        }
        // 中文常用两，英文常用盎司
        let small = AppLanguage.current == .zh ? PortionUnit(title: "两", grams: 50) : PortionUnit(title: "oz", grams: 28.35)   // l10n: 两种语言用不同单位
        if base == tr("克"), !list.contains(where: { $0.title == small.title }) { list.append(small) }
        return list
    }

    /// 用户可能写成「1 个」，去掉前面的 1
    static func cleanName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("1"), !s.dropFirst().hasPrefix("0"), s.count > 1 { s = s.dropFirst().trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? trKey("份") : s
    }
}

/// 自定义食物表单：包装上可能按每份、按千焦标注，统一换算成每 100 g 千卡
struct FoodDraft: Equatable {
    var energy: Double = 0
    var isKilojoule = false
    var isPerServing = false
    var protein: Double = 0
    var carbs: Double = 0
    var fat: Double = 0
    var fiber: Double = 0
    var sodiumMg: Double = 0
    var servingGrams: Double = 0

    static let kjPerKcal = 4.184

    /// 每 100 g 的换算系数；按每份填写但没有份量时无法换算
    var factor: Double? {
        guard isPerServing else { return 1 }
        return servingGrams > 0 ? 100 / servingGrams : nil
    }
    var per100: Nutrition? {
        guard let factor else { return nil }
        return Nutrition(kcal: isKilojoule ? energy / Self.kjPerKcal : energy, protein: protein, carbs: carbs, fat: fat) * factor
    }
    /// 需要提醒用户核对的地方，不阻止保存
    var warning: String? {
        guard let n = per100 else { return nil }
        if n.protein + n.carbs + n.fat > 101 { return tr("蛋白质、碳水和脂肪加起来超过了食物本身的重量，请核对") }
        if n.kcal > 902 { return tr("每 100 克超过 900 千卡，请核对数值或单位") }
        // 酒精、膳食纤维会让两者不一致，留足余量
        if n.macroKcal > 0, abs(n.macroKcal - n.kcal) > max(40, n.kcal * 0.3) {
            return tr("热量与营养素折算值（约 \(DietText.int(n.macroKcal)) 千卡）相差较大，请核对")
        }
        return nil
    }
}

// MARK: - 条码

enum Barcode {
    static let minLength = 6
    static func clean(_ text: String) -> String { text.filter { $0.isASCII && $0.isNumber } }

    /// UPC-A 与带前导 0 的 EAN-13 是同一个码
    static func variants(_ code: String) -> [String] {
        if code.count == 13, code.hasPrefix("0") { return [code, String(code.dropFirst())] }
        if code.count == 12 { return [code, "0" + code] }
        return [code]
    }

    /// EAN-8 / UPC-A / EAN-13 校验位；其他长度返回 nil
    static func isChecksumValid(_ code: String) -> Bool? {
        guard [8, 12, 13].contains(code.count) else { return nil }
        let digits = code.compactMap(\.wholeNumberValue)
        guard digits.count == code.count, let check = digits.last else { return nil }
        let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10 == check
    }
}

// MARK: - 目标

enum ActivityLevel: String, CaseIterable, Identifiable {
    case sedentary, light, moderate, active, veryActive
    var id: String { rawValue }
    var factor: Double {
        switch self {
        case .sedentary: 1.2
        case .light: 1.375
        case .moderate: 1.55
        case .active: 1.725
        case .veryActive: 1.9
        }
    }
    var title: String {
        switch self {
        case .sedentary: tr("久坐")
        case .light: tr("轻度活动")
        case .moderate: tr("中度活动")
        case .active: tr("高度活动")
        case .veryActive: tr("非常活跃")
        }
    }
    var detail: String {
        switch self {
        case .sedentary: tr("几乎不运动")
        case .light: tr("每周运动 1–3 天")
        case .moderate: tr("每周运动 3–5 天")
        case .active: tr("每周运动 6–7 天")
        case .veryActive: tr("体力劳动或一天两练")
        }
    }
}

enum DietGoal: String, CaseIterable, Identifiable {
    case cut, maintain, bulk
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cut: tr("减脂")
        case .maintain: tr("维持")
        case .bulk: tr("增肌")
        }
    }
}

struct GoalInput: Equatable {
    var gender: Gender
    var age: Int
    var heightCm: Double
    var weightKg: Double
    var activity: ActivityLevel
    var goal: DietGoal

    var isValid: Bool { (10...100).contains(age) && (100...250).contains(heightCm) && (25...350).contains(weightKg) }
    var bmi: Double { weightKg / pow(heightCm / 100, 2) }
}

struct GoalPlan: Equatable {
    var bmr: Double
    /// 每日总消耗
    var tdee: Double
    var target: Nutrition
    var notes: [String]
}

enum GoalCalculator {
    /// 不建议低于这个热量
    static func floor(for gender: Gender) -> Double { gender == .male ? 1500 : 1200 }

    /// Mifflin-St Jeor 公式
    static func bmr(gender: Gender, age: Int, heightCm: Double, weightKg: Double) -> Double {
        10 * weightKg + 6.25 * heightCm - 5 * Double(age) + (gender == .male ? 5 : -161)
    }

    static func plan(_ input: GoalInput) -> GoalPlan? {
        guard input.isValid else { return nil }
        var notes: [String] = []
        var goal = input.goal
        if goal == .cut, input.age < 18 {
            goal = .maintain
            notes.append(tr("未成年人正在长身体，不建议自行控制热量，这里按维持给出。需要减重请先咨询医生。"))
        } else if goal == .cut, input.bmi < 18.5 {
            goal = .maintain
            notes.append(tr("当前体重已经偏轻，不建议继续减脂，这里按维持给出。"))
        }
        let bmr = bmr(gender: input.gender, age: input.age, heightCm: input.heightCm, weightKg: input.weightKg)
        let tdee = bmr * input.activity.factor
        var kcal = switch goal {
        case .cut: tdee - min(tdee * 0.2, 500)
        case .maintain: tdee
        case .bulk: tdee + min(tdee * 0.1, 300)
        }
        kcal = (kcal / 10).rounded() * 10
        let floor = floor(for: input.gender)
        if kcal < floor {
            notes.append(tr("按公式算出 \(DietText.int(kcal)) 千卡，低于建议下限，已调整为 \(DietText.int(floor)) 千卡。"))
            kcal = floor
        }
        let perKg: Double = switch goal {
        case .cut: 2
        case .maintain: 1.6
        case .bulk: 1.8
        }
        // 体重很大时按千克算会偏高，封顶在总热量的 35%
        let protein = min(perKg * input.weightKg, kcal * 0.35 / 4).rounded()
        let fat = (kcal * 0.27 / 9).rounded()
        let carbs = max(0, (kcal - protein * 4 - fat * 9) / 4).rounded()
        return GoalPlan(bmr: bmr, tdee: tdee, target: Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat), notes: notes)
    }
}

// MARK: - 断食

struct FastingStatus: Equatable {
    let elapsed: TimeInterval
    let target: TimeInterval

    init(startedAt: Date, targetHours: Double, now: Date) {
        elapsed = max(0, now.timeIntervalSince(startedAt))
        target = max(1, targetHours * 3600)
    }
    var progress: Double { min(1, elapsed / target) }
    var isReached: Bool { elapsed >= target }
    var remaining: TimeInterval { max(0, target - elapsed) }
    var overtime: TimeInterval { max(0, elapsed - target) }
}

enum FastingPlan {
    static let presets: [Double] = [14, 16, 18]
    static let range: ClosedRange<Double> = 10...24
    static func title(_ hours: Double) -> String {
        hours >= 24 ? tr("24 小时") : "\(DietText.one(hours)):\(DietText.one(24 - hours))"
    }
    /// 上一次断食结束后的进食窗口截止时间；窗口已过或没有窗口时返回 nil
    static func eatingWindowEnd(endedAt: Date, targetHours: Double, now: Date) -> Date? {
        let end = endedAt.addingTimeInterval((24 - targetHours) * 3600)
        return targetHours < 24 && end > now ? end : nil
    }
}

// MARK: - 趋势

extension Calendar {
    /// 前后第 n 天的零点。有的地区夏令时会跳过零点，加减天数后要重新取当天的开始。
    func day(_ date: Date, offset: Int) -> Date {
        startOfDay(for: self.date(byAdding: .day, value: offset, to: date) ?? date.addingTimeInterval(Double(offset) * 86400))
    }
}

struct DietDay: Identifiable, Equatable {
    let date: Date
    /// 图表横轴用的短日期，如 "11/16"
    let label: String
    var nutrition = Nutrition()
    var waterMl: Double = 0
    var hasFood = false
    var id: Date { date }

    func value(_ metric: DietMetric) -> Double { metric.value(nutrition, waterMl: waterMl) }
    func isRecorded(_ metric: DietMetric) -> Bool { metric == .water ? waterMl > 0 : hasFood }
}

enum DietTrend {
    /// 最近 count 天（含今天），没有记录的日子补 0
    static func days(count: Int, now: Date = Date(), foods: [(date: Date, nutrition: Nutrition)], water: [(date: Date, ml: Double)], calendar: Calendar = .training) -> [DietDay] {
        let today = calendar.startOfDay(for: now)
        var days = (0..<count).reversed().compactMap { back -> DietDay? in
            let date = calendar.day(today, offset: -back)
            let c = calendar.dateComponents([.month, .day], from: date)
            return DietDay(date: date, label: "\(c.month ?? 0)/\(c.day ?? 0)")
        }
        let index = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1.date, $0) })
        for food in foods {
            guard let i = index[calendar.startOfDay(for: food.date)] else { continue }
            days[i].nutrition = days[i].nutrition + food.nutrition
            days[i].hasFood = true
        }
        for w in water {
            guard let i = index[calendar.startOfDay(for: w.date)] else { continue }
            days[i].waterMl += w.ml
        }
        return days
    }

    /// 只对有记录的日子求平均
    static func average(_ metric: DietMetric, _ days: [DietDay]) -> Double {
        let values = days.filter { $0.isRecorded(metric) }.map { $0.value(metric) }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
    static func reached(_ metric: DietMetric, goal: Double, _ days: [DietDay]) -> Int {
        days.filter { $0.isRecorded(metric) && metric.isReached($0.value(metric), goal: goal) }.count
    }
}
