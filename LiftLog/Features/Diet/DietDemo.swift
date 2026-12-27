#if DEBUG
import Foundation
import SwiftData

extension DemoData {
    /// 近 14 天示例饮食和饮水，今天只填到午餐
    static func fillDiet(_ context: ModelContext) throws {
        // 只注册默认值，不写进真实设置
        UserDefaults.standard.register(defaults: [Pref.kcalGoal: 2300.0, Pref.proteinGoal: 150.0, Pref.carbsGoal: 270.0, Pref.fatGoal: 68.0])

        let foods = Dictionary(try context.fetch(FetchDescriptor<FoodItem>(predicate: #Predicate { $0.seedKey != "" })).map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        let breakfasts: [[(String, Double)]] = [
            [("egg", 100), ("milk_whole", 250), ("oats_dry", 50), ("banana", 110)],
            [("pork_bun", 200), ("soy_milk", 300), ("tea_egg", 50)],
            [("whole_wheat_bread", 80), ("fried_egg", 100), ("latte", 350)],
        ]
        let lunches: [[(String, Double)]] = [
            [("rice_cooked", 200), ("kungpao_chicken", 200), ("garlic_broccoli", 150)],
            [("beef_noodle_soup", 650), ("sauced_beef", 60)],
            [("rice_cooked", 200), ("tomato_egg", 220), ("pepper_pork", 160)],
            [("chicken_salad", 350), ("sweet_potato", 220)],
        ]
        let dinners: [[(String, Double)]] = [
            [("rice_cooked", 150), ("steamed_fish", 200), ("stir_fried_greens", 200)],
            [("brown_rice_cooked", 180), ("chicken_breast_cooked", 160), ("mapo_tofu", 150)],
            [("rice_cooked", 180), ("beef_potato_stew", 300), ("smashed_cucumber", 150)],
        ]
        let snacks: [[(String, Double)]] = [[("whey_concentrate", 30), ("apple", 200)], [("greek_yogurt", 150), ("blueberry", 80)], [("mixed_nuts", 25), ("americano", 350)]]

        let calendar = Calendar.training
        let today = calendar.startOfDay(for: Date())
        for back in 0..<14 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
            // 中间留一天没记录，图表能看到空缺
            if back == 9 { continue }
            var plan: [(Meal, [(String, Double)])] = [
                (Meal.defaults[0], breakfasts[back % breakfasts.count]),
                (Meal.defaults[1], lunches[back % lunches.count]),
            ]
            if back > 0 {
                plan.append((Meal.defaults[2], dinners[back % dinners.count]))
                plan.append((Meal.defaults[3], snacks[back % snacks.count]))
            }
            for (meal, items) in plan {
                for (i, (key, grams)) in items.enumerated() {
                    guard let food = foods[key] else { continue }
                    let log = FoodLog(date: DietService.timestamp(day: day, meal: meal, offset: i), meal: meal.id, name: food.name)
                    log.foodID = food.id
                    log.grams = grams
                    log.nutrition = food.nutrition(grams: grams)
                    context.insert(log)
                    food.useCount += 1
                    food.lastUsedAt = max(food.lastUsedAt ?? .distantPast, log.date)
                }
            }
            for n in 0..<(back == 0 ? 3 : 6 + back % 4) {
                let date = back == 0 ? Date().addingTimeInterval(Double(n - 3) * 60) : day.addingTimeInterval(Double(8 + n) * 3600)
                context.insert(WaterLog(date: max(date, day), ml: n % 3 == 0 ? 350 : 250))
            }
        }
        for back in 1..<6 {
            let start = calendar.date(byAdding: .hour, value: 20 - 24 * (back + 1), to: today) ?? today
            let session = FastingSession(startedAt: start, targetHours: 16)
            session.endedAt = start.addingTimeInterval((back == 3 ? 13.5 : 16 + Double(back) * 0.2) * 3600)
            context.insert(session)
        }
        ["egg", "chicken_breast_cooked", "oats_dry"].forEach { foods[$0]?.isFavorite = true }

        let bar = FoodItem(name: "海盐焦糖蛋白棒")
        bar.brand = "自制"
        bar.category = FoodCategory.supplement.rawValue
        bar.barcode = "6901234567892"
        bar.per100 = Nutrition(kcal: 380, protein: 30, carbs: 40, fat: 11)
        bar.fiber = 6
        bar.servingName = "根"
        bar.servingGrams = 55
        context.insert(bar)
        try context.save()
    }
}
#endif
