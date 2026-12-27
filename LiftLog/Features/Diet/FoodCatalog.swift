import Foundation
import SwiftData

/// 食物分类。rawValue 会写进数据库，不要改名。
enum FoodCategory: String, CaseIterable, Identifiable {
    case staple, meat, eggDairy, seafood, soy, vegetable, fruit, nut, snack, drink, condiment, homeDish, takeout, supplement, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .staple: tr("主食")
        case .meat: tr("肉类")
        case .eggDairy: tr("蛋奶")
        case .seafood: tr("水产")
        case .soy: tr("豆制品")
        case .vegetable: tr("蔬菜")
        case .fruit: tr("水果")
        case .nut: tr("坚果")
        case .snack: tr("零食")
        case .drink: tr("饮品")
        case .condiment: tr("调味油脂")
        case .homeDish: tr("家常菜")
        case .takeout: tr("外卖快餐")
        case .supplement: tr("健身补剂")
        case .other: tr("其他")
        }
    }
}

/// 内置食物，数据表见 FoodCatalogData.swift
enum FoodCatalog {
    struct Item {
        let key: String, name: String, aliases: [String]
        let category: FoodCategory
        let nutrition: Nutrition
        let fiber: Double, sodiumMg: Double
        let servingName: String, servingGrams: Double
    }

    /// 改动已有食物的数值后加 1，老用户下次启动会更新
    static let version = 1
    static let stateKey = "foodCatalogState"
    /// 版本、清单长度、库里的数量，任何一项变了都要重新补齐。取长度很快，不用解析清单。
    static func state(count: Int) -> String { "\(version)-\(raw.utf8.count)-\(count)" }

    static let items: [Item] = parse(raw)
    /// 表中顺序，用于分类里的排列
    static let order = Dictionary(items.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
    /// 内置食物的搜索索引；拼音转换较慢，只算一次
    static let searchKeys = Dictionary(items.map { ($0.key, FoodSearch.key(names: [$0.name] + $0.aliases + [AppLanguage.english[$0.name] ?? ""])) }, uniquingKeysWith: { a, _ in a })

    static func parse(_ text: String) -> [Item] {
        var category = FoodCategory.other
        return text.split(separator: "\n").compactMap { line in
            if line.hasPrefix("#") {
                category = FoodCategory(rawValue: String(line.dropFirst())) ?? .other
                return nil
            }
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 11, let kcal = Double(f[3]), let protein = Double(f[4]), let carbs = Double(f[5]), let fat = Double(f[6]),
                  let fiber = Double(f[7]), let sodium = Double(f[8]), let grams = Double(f[10]) else {
                assertionFailure("食物清单格式错误：\(line)")
                return nil
            }
            return Item(key: f[0], name: f[1], aliases: f[2].split(separator: ",").map(String.init), category: category,
                        nutrition: Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat),
                        fiber: fiber, sodiumMg: sodium, servingName: f[9], servingGrams: grams)
        }
    }

    /// 补齐内置食物，可重复执行。只写数值，不动收藏和使用次数。
    @MainActor static func seed(_ context: ModelContext) throws {
        let defaults = UserDefaults.standard
        let builtIn = FetchDescriptor<FoodItem>(predicate: #Predicate { $0.seedKey != "" })
        // 都对得上就不解析清单，保证启动速度
        let count = try context.fetchCount(builtIn)
        if count > 0, defaults.string(forKey: stateKey) == state(count: count) { return }

        let existing = Dictionary(try context.fetch(builtIn).map { ($0.seedKey, $0) }, uniquingKeysWith: { a, _ in a })
        for item in items {
            let food: FoodItem
            if let old = existing[item.key] { food = old } else {
                food = FoodItem(name: item.name)
                food.seedKey = item.key
                context.insert(food)
            }
            apply(item, to: food)
        }
        try context.save()
        defaults.set(state(count: try context.fetchCount(builtIn)), forKey: stateKey)
    }

    private static func apply(_ item: Item, to food: FoodItem) {
        if food.name != item.name { food.name = item.name }
        if food.category != item.category.rawValue { food.category = item.category.rawValue }
        if food.per100 != item.nutrition { food.per100 = item.nutrition }
        if food.fiber != item.fiber { food.fiber = item.fiber }
        if food.sodiumMg != item.sodiumMg { food.sodiumMg = item.sodiumMg }
        if food.servingName != item.servingName { food.servingName = item.servingName }
        if food.servingGrams != item.servingGrams { food.servingGrams = item.servingGrams }
    }
}

/// 食物搜索：中文名、英文名、别名、品牌、条码、全拼、拼音首字母
enum FoodSearch {
    struct Key {
        /// 名称在前，别名在后
        let names: [String]
        /// 与 names 一一对应的拼音音节
        let syllables: [[String]]
        let barcode: String
    }

    static func key(names: [String], barcode: String = "") -> Key {
        let names = names.filter { !$0.isEmpty }.map { $0.lowercased() }
        return Key(names: names, syllables: names.map(pinyin), barcode: barcode)
    }

    /// 「鸡胸肉」→ ["ji", "xiong", "rou"]
    static func pinyin(_ text: String) -> [String] {
        let s = NSMutableString(string: text)
        CFStringTransform(s, nil, kCFStringTransformMandarinLatin, false)
        CFStringTransform(s, nil, kCFStringTransformStripCombiningMarks, false)
        return (s as String).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// 匹配得分，越大越靠前；0 表示不匹配。空格分隔的多个词要全部命中。
    static func score(_ query: String, _ key: Key) -> Int {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return 0 }
        var total = 0
        for word in words {
            let s = wordScore(word, key)
            if s == 0 { return 0 }
            total += s
        }
        return total
    }

    private static func wordScore(_ word: String, _ key: Key) -> Int {
        if !key.barcode.isEmpty, word.count >= 6, key.barcode.contains(word) { return 100 }
        let isLatin = word.allSatisfy { $0.isASCII }
        var best = 0
        for (i, name) in key.names.enumerated() {
            var s = 0
            if name == word { s = 90 } else if name.hasPrefix(word) { s = 70 } else if name.contains(word) { s = 50 }
            // 名称越短越贴近要找的：搜「蛋」时鸡蛋排在鸡蛋灌饼前面
            if s > 0 { s += 9 * word.count / name.count }
            if s == 0, isLatin {
                s = pinyinScore(word, key.syllables[i])
                // 索引里 ü 去掉了两点，键盘上通常打 v，如 lvdou
                if s == 0, word.contains("v") { s = pinyinScore(word.replacingOccurrences(of: "v", with: "u"), key.syllables[i]) }
            }
            // 别名命中排在正名之后
            if s > 0, i > 0 { s -= 5 }
            best = max(best, s)
        }
        return best
    }

    private static func pinyinScore(_ word: String, _ syllables: [String]) -> Int {
        let initials = String(syllables.compactMap(\.first))
        if initials == word { return 60 }
        if initials.hasPrefix(word) { return 45 }
        // 全拼只从音节开头匹配，避免 "ang" 命中 "tang"
        for start in syllables.indices where syllables[start...].joined().hasPrefix(word) { return start == 0 ? 48 : 30 }
        if word.count >= 2, initials.contains(word) { return 25 }
        return 0
    }
}
