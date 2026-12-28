import Foundation
import SwiftData
import UserNotifications

/// 只在饮食模块内使用的偏好键；目标类的键在 Pref 里
enum DietPref {
    static let meals = "dietMeals"             // Data，[Meal]
    static let rings = "dietRings"             // OrderedChoice<DietMetric>
    static let ringStyle = "dietRingStyle"     // Bool，true 表示营养素也用圆环
    static let shortcuts = "dietShortcuts"     // OrderedChoice<DietShortcut>
    static let cups = "dietCups"               // "200,250,350,500"
    static let activity = "dietActivity"       // ActivityLevel
    static let goalKind = "dietGoalKind"       // DietGoal
    static let goalWeight = "dietGoalWeightKg" // Double，没有体重记录时使用
    static let fastingHours = "fastingHours"   // Double，上次选的方案

    static let defaultCups = "200,250,350,500"
    /// 饮水单独有卡片，营养环里默认不显示
    static let ringsHiddenByDefault: [DietMetric] = [.water]

    static func cups(_ raw: String) -> [Double] {
        let list = raw.split(separator: ",").compactMap { Double($0) }.filter { (1...3000).contains($0) }
        return Array(Set(list)).sorted()
    }
}

extension FoodItem {
    var per100: Nutrition {
        get { Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat) }
        set { kcal = newValue.kcal; protein = newValue.protein; carbs = newValue.carbs; fat = newValue.fat }
    }
    func nutrition(grams: Double) -> Nutrition { per100 * (grams / 100) }
    var foodCategory: FoodCategory { FoodCategory(rawValue: category) ?? .other }
    var baseUnit: String { foodCategory == .drink ? tr("毫升") : tr("克") }
    var portionUnits: [PortionUnit] { PortionUnit.options(base: baseUnit, servingName: servingName, servingGrams: servingGrams) }
    /// 没吃过时的默认份量
    var defaultGrams: Double { servingGrams > 0 ? servingGrams : 100 }
    /// 「1 个 50 克」这样的说明
    var servingText: String? {
        servingGrams > 0 ? "1 \(trName(PortionUnit.cleanName(servingName))) \(DietText.one(servingGrams)) \(baseUnit)" : nil
    }
    var searchKey: FoodSearch.Key {
        FoodCatalog.searchKeys[seedKey] ?? FoodSearch.key(names: [name, brand], barcode: barcode)
    }
}

extension FoodLog {
    var nutrition: Nutrition {
        get { Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat) }
        set { kcal = newValue.kcal; protein = newValue.protein; carbs = newValue.carbs; fat = newValue.fat }
    }
}

/// 饮食、饮水、断食的数据操作。写入后统一保存、同步健康、刷新小组件。
@MainActor
enum DietService {
    /// 以前饮食一直有入口，后来改成默认不显示。记过饮食、饮水或断食、自己没设过开关的，照旧显示
    static func showIfUsed(in context: ModelContext, defaults: UserDefaults = .standard) {
        #if DEBUG
        if DemoData.isEnabled { return }
        #endif
        guard defaults.object(forKey: Pref.dietEnabled) == nil else { return }
        func has<T: PersistentModel>(_ type: T.Type) -> Bool { ((try? context.fetchCount(FetchDescriptor<T>())) ?? 0) > 0 }
        if has(FoodLog.self) || has(WaterLog.self) || has(FastingSession.self) { defaults.set(true, forKey: Pref.dietEnabled) }
    }

    // MARK: 时间

    /// 今天用当前时刻；补记其他日期时用该餐次的常见钟点
    static func timestamp(day: Date, meal: Meal? = nil, offset: Int = 0, now: Date = Date()) -> Date {
        let calendar = Calendar.training
        if calendar.isDate(day, inSameDayAs: now) { return now.addingTimeInterval(Double(offset) * 0.001) }
        let base = calendar.date(bySettingHour: meal?.defaultHour ?? 12, minute: 0, second: 0, of: day) ?? day
        return base.addingTimeInterval(Double(offset))
    }

    static func dayRange(_ day: Date) -> (start: Date, end: Date) {
        let start = Calendar.training.startOfDay(for: day)
        return (start, Calendar.training.day(start, offset: 1))
    }

    static func logs(on day: Date, meal: String? = nil, in context: ModelContext) -> [FoodLog] {
        let (start, end) = dayRange(day)
        let all = (try? context.fetch(FetchDescriptor<FoodLog>(predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]))) ?? []
        return meal == nil ? all : all.filter { $0.meal == meal }
    }

    // MARK: 食物记录

    @discardableResult
    static func add(_ items: [(food: FoodItem, grams: Double)], meal: Meal, day: Date, in context: ModelContext) -> [FoodLog] {
        let start = logs(on: day, meal: meal.id, in: context).count
        let logs = items.filter { $0.grams > 0 }.enumerated().map { i, item in
            let log = FoodLog(date: timestamp(day: day, meal: meal, offset: start + i), meal: meal.id, name: item.food.name)
            log.foodID = item.food.id
            log.grams = item.grams
            log.nutrition = item.food.nutrition(grams: item.grams)
            item.food.useCount += 1
            item.food.lastUsedAt = Date()
            context.insert(log)
            return log
        }
        finishAdding(logs, in: context)
        return logs
    }

    @discardableResult
    static func quickAdd(name: String, nutrition: Nutrition, meal: Meal, day: Date, in context: ModelContext) -> FoodLog {
        let start = logs(on: day, meal: meal.id, in: context).count
        let log = FoodLog(date: timestamp(day: day, meal: meal, offset: start), meal: meal.id, name: name.isEmpty ? trKey("快速记录") : name)
        log.nutrition = nutrition
        context.insert(log)
        finishAdding([log], in: context)
        return log
    }

    /// 复制到另一天，只追加，不影响那天已有的记录
    @discardableResult
    static func copy(_ source: [FoodLog], to day: Date, meal: Meal, in context: ModelContext) -> [FoodLog] {
        let start = logs(on: day, meal: meal.id, in: context).count
        let copies = source.enumerated().map { i, old in
            let log = FoodLog(date: timestamp(day: day, meal: meal, offset: start + i), meal: meal.id, name: old.name)
            log.foodID = old.foodID
            log.grams = old.grams
            log.nutrition = old.nutrition
            context.insert(log)
            return log
        }
        finishAdding(copies, in: context)
        return copies
    }

    private static func finishAdding(_ logs: [FoodLog], in context: ModelContext) {
        guard !logs.isEmpty else { return }
        try? context.save()
        logs.forEach { HealthService.shared.save($0) }
        AppEvents.dietChanged(in: context)
    }

    /// 改名称、数值、餐次或时间。健康里的旧样本先删再写，避免重复。
    static func update(_ log: FoodLog, name: String, grams: Double, nutrition: Nutrition, meal: String, date: Date, in context: ModelContext) {
        let old = log.healthKitID
        log.name = name
        log.grams = grams
        log.nutrition = nutrition
        log.meal = meal
        log.date = date
        log.healthKitID = ""
        try? context.save()
        if !old.isEmpty { HealthService.shared.remove(healthKitID: old) }
        HealthService.shared.save(log)
        AppEvents.dietChanged(in: context)
    }

    static func delete(_ logs: [FoodLog], in context: ModelContext) {
        let ids = logs.map(\.healthKey)
        logs.forEach(context.delete)
        try? context.save()
        ids.forEach { HealthService.shared.remove(healthKitID: $0) }
        AppEvents.dietChanged(in: context)
    }

    static func food(id: UUID?, in context: ModelContext) -> FoodItem? {
        guard let id else { return nil }
        return try? context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.id == id })).first
    }

    /// 上次记录这个食物用的份量
    static func lastGrams(_ food: FoodItem, in context: ModelContext) -> Double? {
        guard food.lastUsedAt != nil else { return nil }
        let id: UUID? = food.id
        var d = FetchDescriptor<FoodLog>(predicate: #Predicate { $0.foodID == id && $0.grams > 0 }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first?.grams
    }

    // MARK: 食物库

    /// 本地条码查找，自定义食物优先
    static func food(barcode: String, in context: ModelContext) -> FoodItem? {
        let code = Barcode.clean(barcode)
        guard !code.isEmpty else { return nil }
        let codes = Barcode.variants(code)
        let found = (try? context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { codes.contains($0.barcode) && !$0.isArchived }))) ?? []
        return found.first(where: \.isCustom) ?? found.first
    }

    /// 自定义食物只归档：历史记录改份量时还要用到它的常用份量
    static func archive(_ food: FoodItem, in context: ModelContext) {
        food.isArchived = true
        food.isFavorite = false
        food.barcode = ""
        food.imageData = nil
        try? context.save()
    }

    // MARK: 饮水

    static func addWater(_ ml: Double, day: Date, in context: ModelContext) {
        guard ml > 0 else { return }
        let log = WaterLog(date: timestamp(day: day), ml: ml)
        context.insert(log)
        try? context.save()
        HealthService.shared.save(log)
        AppEvents.dietChanged(in: context)
    }

    static func delete(_ logs: [WaterLog], in context: ModelContext) {
        let ids = logs.map(\.healthKey)
        logs.forEach(context.delete)
        try? context.save()
        ids.forEach { HealthService.shared.remove(healthKitID: $0) }
        AppEvents.dietChanged(in: context)
    }

    // MARK: 断食

    /// 进行中的断食；万一有多条，以最近开始的为准
    static func activeFast(in context: ModelContext) -> FastingSession? {
        var d = FetchDescriptor<FastingSession>(predicate: #Predicate { $0.endedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    static func startFast(hours: Double, at date: Date = Date(), in context: ModelContext) {
        guard activeFast(in: context) == nil else { return }
        let session = FastingSession(startedAt: min(date, Date()), targetHours: min(max(hours, 1), FastingPlan.range.upperBound))
        context.insert(session)
        saveFast(session, in: context)
    }

    static func updateFast(_ session: FastingSession, startedAt: Date, endedAt: Date?, targetHours: Double, in context: ModelContext) {
        session.startedAt = startedAt
        session.endedAt = endedAt
        session.targetHours = targetHours
        saveFast(session, in: context)
    }

    static func endFast(_ session: FastingSession, at date: Date = Date(), in context: ModelContext) {
        session.endedAt = max(date, session.startedAt)
        saveFast(session, in: context)
    }

    static func delete(_ session: FastingSession, in context: ModelContext) {
        if session.endedAt == nil { cancelReminder() }
        context.delete(session)
        try? context.save()
        AppEvents.refresh(in: context)
    }

    private static func saveFast(_ session: FastingSession, in context: ModelContext) {
        try? context.save()
        if session.endedAt == nil { scheduleReminder(for: session) } else if activeFast(in: context) == nil { cancelReminder() }
        AppEvents.refresh(in: context)
    }

    private static let reminderID = "fasting-target"

    private static func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
    }

    /// 到达目标时本地提醒；用户没授权就安静跳过
    private static func scheduleReminder(for session: FastingSession) {
        cancelReminder()
        let interval = session.startedAt.addingTimeInterval(session.targetHours * 3600).timeIntervalSinceNow
        let hours = DietText.one(session.targetHours)
        let id = session.id
        guard interval > 1 else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true, reminderIsCurrent(id, session) else { return }
            let content = UNMutableNotificationContent()
            content.title = tr("断食时间到了")
            content.body = tr("已经满 \(hours) 小时，可以吃东西了")
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: reminderID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)))
        }
    }

    /// 等待授权期间用户可能已经结束或删除了这次断食
    private static func reminderIsCurrent(_ id: UUID, _ session: FastingSession) -> Bool {
        guard session.modelContext != nil, !session.isDeleted else { return false }
        return session.id == id && session.endedAt == nil
    }
}
