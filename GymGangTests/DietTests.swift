import SwiftData
import XCTest
@testable import GymGang

@MainActor
final class DietTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let breakfast = Meal.defaults[0], lunch = Meal.defaults[1]

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try FoodCatalog.seed(context)
    }

    private func food(_ key: String) throws -> FoodItem {
        try XCTUnwrap(context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.seedKey == key })).first)
    }

    // MARK: 入口

    /// 记过的人升级后还找得到；自己关掉的不再打开
    func testShowsUpForThoseWhoUsedIt() throws {
        let name = "diet-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        DietService.showIfUsed(in: context, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: Pref.dietEnabled), "没记过的不显示")
        context.insert(WaterLog(date: Date(), ml: 250))
        DietService.showIfUsed(in: context, defaults: defaults)
        XCTAssertTrue(defaults.bool(forKey: Pref.dietEnabled))
        defaults.set(false, forKey: Pref.dietEnabled)
        DietService.showIfUsed(in: context, defaults: defaults)
        XCTAssertFalse(defaults.bool(forKey: Pref.dietEnabled))
    }

    // MARK: 食物表

    func testCatalogIsConsistent() {
        let items = FoodCatalog.items
        XCTAssertGreaterThanOrEqual(items.count, 260)
        XCTAssertEqual(Set(items.map(\.key)).count, items.count)
        XCTAssertEqual(Set(items.map(\.name)).count, items.count)
        XCTAssertEqual(Set(items.map(\.category)), Set(FoodCategory.allCases).subtracting([.other]))
        // 酒精每克 7 千卡，不在三大营养素里
        let alcohol: Set = ["beer", "red_wine", "baijiu", "whisky", "cocktail"]
        for item in items {
            let n = item.nutrition
            // 膳食纤维按每克 2 千卡
            let energy = n.macroKcal - item.fiber * 2
            if !alcohol.contains(item.key) {
                XCTAssertEqual(energy, n.kcal, accuracy: max(6, n.kcal * 0.06), item.name)
            }
            XCTAssertLessThanOrEqual(n.protein + n.carbs + n.fat, 101, item.name)
            XCTAssertLessThanOrEqual(item.fiber, n.carbs + 0.001, item.name)
            XCTAssertGreaterThan(item.servingGrams, 0, item.name)
            XCTAssertFalse(item.servingName.isEmpty, item.name)
        }
    }

    func testSeedKeepsUserDataAndFillsMissing() throws {
        let egg = try food("egg")
        egg.isFavorite = true
        egg.useCount = 7
        context.delete(try food("apple"))
        try context.save()

        try FoodCatalog.seed(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodItem>()), FoodCatalog.items.count)
        XCTAssertEqual(try food("apple").name, "苹果")
        XCTAssertTrue(try food("egg").isFavorite)
        XCTAssertEqual(try food("egg").useCount, 7)

        try FoodCatalog.seed(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodItem>()), FoodCatalog.items.count)
    }

    func testSeedAddsFoodsFromLongerTable() throws {
        // 模拟旧版本：清单里还没有苹果，版本号和现在相同
        context.delete(try food("apple"))
        try context.save()
        let count = try context.fetchCount(FetchDescriptor<FoodItem>())
        UserDefaults.standard.set("\(FoodCatalog.version)-\(FoodCatalog.raw.utf8.count - 40)-\(count)", forKey: FoodCatalog.stateKey)
        try FoodCatalog.seed(context)
        XCTAssertEqual(try food("apple").name, "苹果")
        XCTAssertEqual(UserDefaults.standard.string(forKey: FoodCatalog.stateKey), FoodCatalog.state(count: count + 1))
    }

    // MARK: 搜索

    func testSearchAcceptsVForU() {
        let mungBean = FoodSearch.key(names: ["绿豆（干）"])
        for q in ["lvdou", "ludou", "ld"] { XCTAssertGreaterThan(FoodSearch.score(q, mungBean), 0, q) }
        XCTAssertEqual(FoodSearch.score("lvrou", mungBean), 0)
    }

    func testSearch() {
        let chicken = FoodSearch.key(names: ["鸡胸肉（生）", "鸡脯肉"])
        XCTAssertEqual(FoodSearch.pinyin("鸡胸肉"), ["ji", "xiong", "rou"])
        for q in ["鸡胸", "jxr", "JXR", "jixiong", "xiongrou", "鸡脯", "鸡 肉"] { XCTAssertGreaterThan(FoodSearch.score(q, chicken), 0, q) }
        for q in ["牛肉", "iong", "xj", "", " "] { XCTAssertEqual(FoodSearch.score(q, chicken), 0, q) }

        // 正名优先于别名，完全相同优先于包含
        let tomato = FoodSearch.key(names: ["番茄", "西红柿"]), dish = FoodSearch.key(names: ["番茄炒蛋", "西红柿炒鸡蛋"])
        XCTAssertGreaterThan(FoodSearch.score("番茄", tomato), FoodSearch.score("番茄", dish))
        XCTAssertGreaterThan(FoodSearch.score("番茄", tomato), FoodSearch.score("西红柿", tomato))

        XCTAssertGreaterThan(FoodSearch.score("蛋", FoodSearch.key(names: ["鸡蛋"])), FoodSearch.score("蛋", FoodSearch.key(names: ["火腿鸡蛋三明治"])))

        let snack = FoodSearch.key(names: ["饼干", "某品牌"], barcode: "6901234567892")
        XCTAssertGreaterThan(FoodSearch.score("6901234567892", snack), 0)
    }

    // MARK: 份量、标签换算、条码

    func testPortionUnits() {
        let egg = PortionUnit.options(base: "克", servingName: "1 个", servingGrams: 50)
        XCTAssertEqual(egg.map(\.title), ["克", "个", "两"])
        XCTAssertEqual(egg.first(where: \.isServing)?.grams, 50)
        XCTAssertEqual(PortionUnit.options(base: "毫升", servingName: "", servingGrams: 0).map(\.title), ["毫升"])
        XCTAssertEqual(PortionUnit.cleanName("10片装"), "10片装")
        XCTAssertEqual(PortionUnit.cleanName(" "), "份")
    }

    func testFoodDraftConversion() throws {
        var draft = FoodDraft()
        draft.energy = 836.8
        draft.isKilojoule = true
        draft.isPerServing = true
        draft.protein = 5
        draft.carbs = 30
        draft.fat = 6
        XCTAssertNil(draft.per100, "按每份填写但没有份量时不能换算")
        draft.servingGrams = 50
        let n = try XCTUnwrap(draft.per100)
        XCTAssertEqual(n.kcal, 400, accuracy: 0.001)
        XCTAssertEqual(n.protein, 10)
        XCTAssertNil(draft.warning)
        // 把千焦当成千卡填会提醒
        draft.isKilojoule = false
        XCTAssertNotNil(draft.warning)
    }

    func testBarcode() throws {
        XCTAssertEqual(Barcode.isChecksumValid("6901234567892"), true)
        XCTAssertEqual(Barcode.isChecksumValid("6901234567890"), false)
        XCTAssertNil(Barcode.isChecksumValid("12345"))
        XCTAssertEqual(Barcode.clean(" 690-123 "), "690123")

        let bar = FoodItem(name: "蛋白棒")
        bar.barcode = "012345678905"
        context.insert(bar)
        try context.save()
        XCTAssertTrue(DietService.food(barcode: "0012345678905", in: context) === bar)
        XCTAssertNil(DietService.food(barcode: "6901234567892", in: context))
        DietService.archive(bar, in: context)
        XCTAssertNil(DietService.food(barcode: "012345678905", in: context))
        XCTAssertNil(DietService.food(barcode: "", in: context))
    }

    // MARK: 目标

    func testGoalPlan() throws {
        var input = GoalInput(gender: .male, age: 30, heightCm: 180, weightKg: 80, activity: .moderate, goal: .cut)
        let cut = try XCTUnwrap(GoalCalculator.plan(input))
        XCTAssertEqual(cut.bmr, 1780, accuracy: 0.001)
        XCTAssertEqual(cut.tdee, 2759, accuracy: 0.001)
        XCTAssertEqual(cut.target.kcal, 2260)
        XCTAssertEqual(cut.target.macroKcal, 2260, accuracy: 10)
        XCTAssertTrue(cut.notes.isEmpty)
        input.goal = .bulk
        XCTAssertGreaterThan(try XCTUnwrap(GoalCalculator.plan(input)).target.kcal, cut.tdee)
        input.heightCm = 0
        XCTAssertNil(GoalCalculator.plan(input))
    }

    func testGoalSafety() throws {
        // 低于下限时抬到下限并说明
        let small = try XCTUnwrap(GoalCalculator.plan(GoalInput(gender: .female, age: 45, heightCm: 155, weightKg: 52, activity: .sedentary, goal: .cut)))
        XCTAssertEqual(small.target.kcal, 1200)
        XCTAssertEqual(small.notes.count, 1)
        // 未成年或偏瘦不给减脂方案
        for input in [GoalInput(gender: .male, age: 16, heightCm: 175, weightKg: 70, activity: .light, goal: .cut),
                      GoalInput(gender: .female, age: 25, heightCm: 170, weightKg: 50, activity: .light, goal: .cut)] {
            let plan = try XCTUnwrap(GoalCalculator.plan(input))
            XCTAssertEqual(plan.target.kcal, plan.tdee, accuracy: 5)
            XCTAssertFalse(plan.notes.isEmpty)
        }
    }

    // MARK: 自定义项

    func testOrderedChoice() {
        let list = OrderedChoice<DietMetric>.decode("protein,-kcal,unknown,protein", hiddenByDefault: [.water])
        XCTAssertEqual(list.map(\.item), [.protein, .kcal, .carbs, .fat, .water])
        XCTAssertEqual(list.map(\.isOn), [true, false, true, true, false])
        XCTAssertEqual(OrderedChoice.encode(list), "protein,-kcal,carbs,fat,-water")
    }

    func testMeals() {
        XCTAssertEqual(Meal.decode(Data("坏数据".utf8)), Meal.defaults)
        let custom = Meal.new(named: "练后餐", existing: Meal.defaults)
        let list = Meal.defaults + [custom]
        XCTAssertEqual(Meal.decode(Meal.encode(list)), list)
        XCTAssertNotEqual(Meal.new(named: "练后餐", existing: list).id, custom.id)
        XCTAssertEqual(Meal.title("lunch", in: [custom]), "午餐")
        XCTAssertEqual(Meal.suggested(hour: 8, in: list).id, "breakfast")
        XCTAssertEqual(Meal.suggested(hour: 8, in: [custom]), custom)
    }

    func testMealOptionsKeepDeletedMeal() {
        let old = Meal(id: "练后餐", name: "练后餐")
        XCTAssertEqual(Meal.options(Meal.defaults, including: old), Meal.defaults + [old])
        // 改过名的餐次按 id 认，不重复出现
        XCTAssertEqual(Meal.options(Meal.defaults, including: Meal(id: "lunch", name: "正餐")), Meal.defaults)
    }

    func testFillingKcal() {
        XCTAssertEqual(Nutrition(protein: 10, carbs: 20, fat: 5).fillingKcal.kcal, 165)
        XCTAssertEqual(Nutrition(kcal: 300, protein: 10).fillingKcal.kcal, 300)
        XCTAssertEqual(Nutrition().fillingKcal, Nutrition())
    }

    func testCups() {
        XCTAssertEqual(DietPref.cups("500,250,abc,-5,250"), [250, 500])
    }

    // MARK: 断食和趋势

    func testFasting() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let mid = FastingStatus(startedAt: start, targetHours: 16, now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(mid.progress, 0.25)
        XCTAssertEqual(mid.remaining, 12 * 3600)
        let over = FastingStatus(startedAt: start, targetHours: 16, now: start.addingTimeInterval(17 * 3600))
        XCTAssertTrue(over.isReached)
        XCTAssertEqual(over.overtime, 3600)
        XCTAssertEqual(FastingPlan.title(16), "16:8")
        XCTAssertEqual(FastingPlan.eatingWindowEnd(endedAt: start, targetHours: 16, now: start), start.addingTimeInterval(8 * 3600))
        XCTAssertNil(FastingPlan.eatingWindowEnd(endedAt: start, targetHours: 16, now: start.addingTimeInterval(9 * 3600)))
    }

    func testTrend() {
        let calendar = Calendar.training
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 20))!
        let days = DietTrend.days(count: 3, now: now,
                                  foods: [(now, Nutrition(kcal: 1900, protein: 100)), (now.addingTimeInterval(-3600), Nutrition(kcal: 100, protein: 50)),
                                          (now.addingTimeInterval(-2 * 86400), Nutrition(kcal: 1000)), (now.addingTimeInterval(-9 * 86400), Nutrition(kcal: 9999))],
                                  water: [(now, 2100)], calendar: calendar)
        XCTAssertEqual(days.map(\.label), ["2/28", "3/1", "3/2"])
        XCTAssertEqual(days.map(\.nutrition.kcal), [1000, 0, 2000])
        XCTAssertEqual(DietTrend.average(.kcal, days), 1500, "没记录的日子不参与平均")
        XCTAssertEqual(DietTrend.reached(.kcal, goal: 2000, days), 1)
        XCTAssertEqual(DietTrend.reached(.water, goal: 2000, days), 1)
        XCTAssertEqual(DietTrend.reached(.kcal, goal: 0, days), 0)
    }

    /// 有的地区夏令时从零点开始，当天的第一刻是 1:00
    func testTrendAcrossSkippedMidnight() throws {
        var calendar = Calendar.training
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Havana"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        let yesterday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let days = DietTrend.days(count: 2, now: now, foods: [(yesterday, Nutrition(kcal: 500)), (now, Nutrition(kcal: 700))], water: [], calendar: calendar)
        XCTAssertEqual(days.map(\.nutrition.kcal), [500, 700])
        XCTAssertEqual(calendar.day(calendar.startOfDay(for: now), offset: 1), calendar.date(from: DateComponents(year: 2026, month: 3, day: 9)))
    }

    // MARK: 数据操作

    func testAddCopyUpdateDelete() throws {
        let today = Calendar.training.startOfDay(for: Date())
        let yesterday = try XCTUnwrap(Calendar.training.date(byAdding: .day, value: -1, to: today))
        let egg = try food("egg"), milk = try food("milk_whole")

        let logs = DietService.add([(egg, 100), (milk, 250), (egg, 0)], meal: breakfast, day: yesterday, in: context)
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(logs[0].kcal, 144, accuracy: 0.001)
        XCTAssertEqual(egg.useCount, 1)
        XCTAssertEqual(DietService.lastGrams(egg, in: context), 100)
        XCTAssertEqual(DietService.logs(on: yesterday, meal: "breakfast", in: context).map(\.name), ["鸡蛋", "全脂牛奶"])
        XCTAssertTrue(DietService.logs(on: today, in: context).isEmpty)

        // 食物后来改了，历史和复制出来的记录都不变
        egg.kcal = 999
        let copies = DietService.copy(logs, to: today, meal: lunch, in: context)
        XCTAssertEqual(copies.map(\.meal), ["lunch", "lunch"])
        XCTAssertEqual(copies[0].kcal, 144, accuracy: 0.001)
        XCTAssertEqual(DietService.logs(on: yesterday, in: context).count, 2)

        DietService.update(copies[0], name: "鸡蛋", grams: 50, nutrition: copies[0].nutrition * 0.5, meal: "snack", date: Date(), in: context)
        XCTAssertEqual(DietService.logs(on: today, meal: "snack", in: context).first?.kcal ?? 0, 72, accuracy: 0.001)

        DietService.delete(copies, in: context)
        XCTAssertTrue(DietService.logs(on: today, in: context).isEmpty)
        XCTAssertEqual(DietService.logs(on: yesterday, in: context).count, 2)
    }

    func testTimestampStaysInDay() {
        let calendar = Calendar.training
        for back in 0..<3 {
            let day = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: Date()))!
            for meal in Meal.defaults {
                XCTAssertTrue(calendar.isDate(DietService.timestamp(day: day, meal: meal, offset: 30), inSameDayAs: day))
            }
        }
    }

    func testOnlyOneActiveFast() throws {
        // 开始时间放在很久以前，避免测试时弹出通知授权
        DietService.startFast(hours: 16, at: Date().addingTimeInterval(-20 * 3600), in: context)
        DietService.startFast(hours: 18, at: Date().addingTimeInterval(-20 * 3600), in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FastingSession>()), 1)
        let active = try XCTUnwrap(DietService.activeFast(in: context))
        XCTAssertEqual(active.targetHours, 16)
        DietService.endFast(active, in: context)
        XCTAssertNil(DietService.activeFast(in: context))
    }
}
