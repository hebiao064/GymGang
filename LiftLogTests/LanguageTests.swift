import SwiftData
import XCTest
@testable import LiftLog

/// 中英文切换。用 scoped 临时换语言，不改动设置。
@MainActor
final class LanguageTests: XCTestCase {
    private func english<T>(_ work: () throws -> T) rethrows -> T { try AppLanguage.$scoped.withValue(.en, operation: work) }
    private func chinese<T>(_ work: () throws -> T) rethrows -> T { try AppLanguage.$scoped.withValue(.zh, operation: work) }
    private func emptyContainer() throws -> ModelContainer {
        try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    private func hasChinese(_ text: String) -> Bool { text.range(of: "\\p{Han}", options: .regularExpression) != nil }

    // MARK: 取译文

    func testFill() {
        XCTAssertEqual(L10n.fill("%@ {1|set|sets}", ["1"]), "1 set")
        XCTAssertEqual(L10n.fill("%@ {1|set|sets}", ["12"]), "12 sets")
        XCTAssertEqual(L10n.fill("%2$@ {2|day|days} in %1$@", ["Jun", "1"]), "1 day in Jun")
        // 插入的内容里有 % 或花括号也不会再被当成格式
        XCTAssertEqual(L10n.fill("%@ of %@", ["50%@", "{1|a|b}"]), "50%@ of {1|a|b}")
        XCTAssertEqual(L10n.fill("100%", []), "100%")
        XCTAssertEqual(L10n.fill("%@ and %@", ["a"]), "a and ")
    }

    func testDefaultsToChineseAndTranslates() {
        XCTAssertEqual(AppLanguage(rawValue: "xx"), nil)
        chinese {
            XCTAssertEqual(tr("历史"), "历史")
            XCTAssertEqual(tr("\(3) 组"), "3 组")
        }
        english {
            XCTAssertEqual(tr("历史"), "History")
            XCTAssertEqual(tr("\(1) 组"), "1 set")
            XCTAssertEqual(tr("\(3) 组"), "3 sets")
            XCTAssertEqual(tr("次数"), "Reps")
            XCTAssertEqual(tr("次数", "workouts"), "Workouts")
            // 没有单独译法的场合用默认译文
            XCTAssertEqual(tr("次数", "nowhere"), "Reps")
        }
    }

    func testChosenLanguageIsSavedAndRestored() {
        let before = AppLanguage.current, stored = AppLanguage.defaults.object(forKey: AppLanguage.key)
        defer {
            AppLanguage.set(before)
            AppLanguage.defaults.set(stored, forKey: AppLanguage.key)
        }
        AppLanguage.set(.en)
        XCTAssertEqual(AppLanguage.saved, .en)
        XCTAssertEqual(tr("历史"), "History")
        AppLanguage.set(.zh)
        AppLanguage.reload()
        XCTAssertEqual(tr("历史"), "历史")
        AppLanguage.defaults.removeObject(forKey: AppLanguage.key)
        XCTAssertEqual(AppLanguage.saved, .zh)
    }

    // MARK: 名称

    func testEveryBuiltInNameIsTranslatedAndUnique() throws {
        let container = try emptyContainer()
        try Seed.run(container.mainContext)
        let exercises = try container.mainContext.fetch(FetchDescriptor<Exercise>()), foods = try container.mainContext.fetch(FetchDescriptor<FoodItem>())
        XCTAssertGreaterThan(exercises.count, 200)
        XCTAssertGreaterThan(foods.count, 500)
        // 存的是中文原名
        XCTAssertTrue(exercises.contains { $0.name == "杠铃卧推" })
        english {
            for names in [exercises.map(\.displayName), foods.map(\.displayName), ProgramLibrary.all.map(\.displayName)] {
                XCTAssertEqual(names.filter(hasChinese), [])
                XCTAssertEqual(Dictionary(grouping: names) { $0 }.filter { $0.value.count > 1 }.map(\.key), [])
            }
            for t in ProgramLibrary.all {
                XCTAssertFalse(hasChinese(trName(t.glyph, "glyph")), t.key)
                XCTAssertFalse(hasChinese(trName(t.tagline)), t.key)
                for day in t.days { XCTAssertFalse(hasChinese(day.displayTitle), "\(t.key) \(day.title)") }
            }
            for food in foods { XCTAssertFalse(hasChinese(food.servingText ?? ""), food.name) }
            for (key, guide) in ExerciseGuide.all { for line in guide.steps + guide.mistakes { XCTAssertFalse(hasChinese(trName(line)), "\(key) \(line)") } }
        }
    }

    func testNamesWithSuffix() {
        english {
            XCTAssertEqual(trName("推日"), "Push day")
            XCTAssertEqual(trName("推日（减量）"), "Push day (deload)")
            XCTAssertEqual(trName("推日 2"), "Push day 2")
            XCTAssertEqual(trName("我自己的训练"), "我自己的训练")
            XCTAssertEqual(trName(""), "")
        }
        chinese { XCTAssertEqual(trName("推日 2"), "推日 2") }
    }

    /// 英文界面里确认的内置名称存回中文，切回中文后不会留下英文
    func testStoredNameGoesBackToChinese() {
        english {
            for name in ["推日", "推日 2", "推日（减量）", "杠铃卧推", trKey("自由训练")] {
                XCTAssertEqual(storedName(trName(name)), name)
                XCTAssertEqual(storedName(trName(name), original: name), name)
            }
            XCTAssertEqual(storedName("Leg Blaster", original: "推日"), "Leg Blaster")
            XCTAssertEqual(storedName("Leg Blaster 2"), "Leg Blaster 2")
        }
        chinese { XCTAssertEqual(storedName("Push day"), "Push day") }
    }

    func testStartedWorkoutKeepsChineseNameInDatabase() throws {
        let container = try emptyContainer(), context = container.mainContext
        try Seed.run(context)
        try english {
            for routine in try context.fetch(FetchDescriptor<Routine>()) {
                XCTAssertTrue(hasChinese(routine.name), routine.name)
                XCTAssertFalse(hasChinese(routine.displayName), routine.name)
                XCTAssertFalse(hasChinese(trName(routine.folder)), routine.folder)
            }
            let workout = Workout(name: trKey("自由训练"), startedAt: Date())
            XCTAssertTrue(hasChinese(workout.name))
            XCTAssertFalse(hasChinese(workout.displayName))
        }
    }

    // MARK: 日期和数字

    func testDatesAndNumbers() {
        let date = Calendar.training.date(from: DateComponents(year: 2026, month: 6, day: 5, hour: 15, minute: 5))!
        chinese {
            XCTAssertEqual(MonthText.short(6), "6月")
            XCTAssertEqual(MonthText.year(2026, 6), "2026年6月")
            XCTAssertEqual(WeekdayText.letters(firstWeekday: 2).joined(), "一二三四五六日")
            XCTAssertEqual(WeekdayText.short(6), "周五")
            XCTAssertEqual(clockText(date), "15:05")
            XCTAssertEqual(WidgetSnapshot.compact(123_456), "12.3万")
            XCTAssertEqual(BodyDate.full(date), "2026/6/5")
            XCTAssertEqual(HistoryText.dayOfMonth(date), "5日 周五")
        }
        english {
            XCTAssertEqual(MonthText.short(6), "Jun")
            XCTAssertEqual(MonthText.long(6), "June")
            XCTAssertTrue(clockText(date).hasSuffix(":05") || clockText(date).hasPrefix("3:05"), clockText(date))
            XCTAssertEqual(MonthText.year(2026, 6), "Jun 2026")
            XCTAssertEqual(WeekdayText.letters(firstWeekday: 2).joined(), "MTWTFSS")
            XCTAssertEqual(WeekdayText.short(6), "Fri")
            XCTAssertEqual(WidgetSnapshot.compact(1234), "1,234")
            XCTAssertEqual(WidgetSnapshot.compact(123_456), "123K")
            XCTAssertEqual(L10n.short(12_345), "12.3K")
            XCTAssertEqual(L10n.short(1_234_567), "1.2M")
            XCTAssertEqual(L10n.short(999_900), "1M")
            XCTAssertEqual(BodyDate.full(date), "Jun 5, 2026")
        }
    }

    // MARK: 搜索

    func testSearchWorksInBothLanguages() throws {
        let container = try emptyContainer()
        try Seed.run(container.mainContext)
        let bench = try XCTUnwrap(try container.mainContext.fetch(FetchDescriptor<Exercise>()).first { $0.name == "杠铃卧推" })
        for language in AppLanguage.allCases {
            AppLanguage.$scoped.withValue(language) {
                for query in ["杠铃卧推", "卧推", "bench", "Barbell Bench"] { XCTAssertTrue(ExerciseSearch.matches(bench, query), "\(language) \(query)") }
                XCTAssertFalse(ExerciseSearch.matches(bench, "deadlift"))
            }
        }
    }

    // MARK: CSV

    /// 一种语言导出、另一种语言导入，内容和分类不变，也不会多建动作
    func testCSVMovesBetweenLanguages() throws {
        for (from, to) in [(AppLanguage.en, AppLanguage.zh), (.zh, .en), (.en, .en)] {
            let source = try emptyContainer()
            try Seed.run(source.mainContext)
            let all = try source.mainContext.fetch(FetchDescriptor<Exercise>()).filter { !$0.isCustom }
            let start = Date(timeIntervalSince1970: 1_780_000_000)
            let workout = Workout(name: "推日", startedAt: start)
            workout.endedAt = start.addingTimeInterval(3600)
            source.mainContext.insert(workout)
            for (n, exercise) in all.enumerated() {
                let entry = WorkoutEntry(order: n, exercise: exercise)
                source.mainContext.insert(entry)
                entry.workout = workout
                let set = SetEntry(order: 0, weightKg: 60, reps: 8, kind: n % 2 == 0 ? .warmup : .drop)
                (set.isCompleted, set.completedAt) = (true, start)
                source.mainContext.insert(set)
                set.entry = entry
            }
            try source.mainContext.save()
            let data = try AppLanguage.$scoped.withValue(from) { WorkoutCSV.encode(try WorkoutCSVStore.workouts(in: source.mainContext), unit: .kg) }

            let target = try emptyContainer()
            try Seed.run(target.mainContext)
            try AppLanguage.$scoped.withValue(to) {
                let file = try WorkoutCSV.parse(data)
                XCTAssertEqual(file.source, .own)
                XCTAssertEqual(file.skippedRows, 0)
                XCTAssertFalse(file.isUnitAssumed)
                XCTAssertEqual(file.workouts.map(\.name), ["推日"])
                XCTAssertEqual(file.workouts[0].end.timeIntervalSince(start), 3600)
                XCTAssertEqual(file.workouts[0].exercises.map(\.muscle), all.map(\.muscle))
                XCTAssertEqual(file.workouts[0].exercises.map(\.equipment), all.map(\.equipment))
                XCTAssertEqual(file.workouts[0].exercises.map(\.mode), all.map(\.mode))
                XCTAssertEqual(file.workouts[0].exercises.map { $0.sets[0].kind }, all.indices.map { $0 % 2 == 0 ? .warmup : .drop })
                let preview = try WorkoutCSVStore.preview(file, in: target.mainContext)
                XCTAssertEqual(preview.matches.filter { $0.exerciseID == nil }.map(\.name), [], "\(from) → \(to)")
                XCTAssertEqual(try WorkoutCSVStore.insert(preview.new, matches: preview.matches, in: target.mainContext), 0)
            }
            let entries = try target.mainContext.fetch(FetchDescriptor<WorkoutEntry>(sortBy: [SortDescriptor(\.order)]))
            XCTAssertEqual(entries.map { $0.exercise?.name ?? "" }, all.map(\.name))
        }
    }

    // MARK: 手表

    func testWatchLibraryCarriesLanguageAndChineseNames() throws {
        let container = try emptyContainer()
        try Seed.run(container.mainContext)
        let library = english { WatchLibraryBuilder.make(in: container.mainContext) }
        XCTAssertEqual(library.language, "en")
        XCTAssertTrue(library.exercises.contains { $0.name == "杠铃卧推" })
        english { XCTAssertEqual(library.exercises.map(\.displayName).filter(hasChinese), []) }
        // 旧版手机发来的资料没有语言字段
        var old = library
        old.language = nil
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"language\""))
        XCTAssertNil(try JSONDecoder().decode(WatchLibrary.self, from: data).language)
    }
}
