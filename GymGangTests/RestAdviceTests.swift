import SwiftData
import XCTest
@testable import GymGang

/// 组间休息的推荐值，以及它和用户自己设的、计划写明的之间谁优先
@MainActor
final class RestAdviceTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var saved: [String: Any?] = [:]

    override func setUp() async throws {
        for key in [Pref.defaultRest, Pref.autoRest, Pref.restCountUp] {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    override func tearDown() async throws {
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
    }

    private func exercise(_ key: String) throws -> Exercise { try XCTUnwrap(context.exercisesByKey()[key], key) }

    // MARK: - 推荐表

    func testEveryBuiltInExerciseIsClassified() {
        let keys = Set(ExerciseCatalog.items.map(\.key))
        XCTAssertEqual(keys.subtracting(RestAdvice.catalog.keys), [], "漏了的动作")
        XCTAssertEqual(Set(RestAdvice.catalog.keys).subtracting(keys), [], "动作库里没有的 key")
        XCTAssertFalse(RestAdvice.catalog.values.contains(.unknown))
        // 不适用的正好是一直做到结束的有氧；推雪橇按组做，有推荐
        let continuous = ExerciseCatalog.items.filter { $0.mode == .cardio && $0.key != "sled_push" }.map(\.key)
        XCTAssertEqual(Set(RestAdvice.catalog.filter { $0.value == .notApplicable }.keys), Set(continuous))
        for tier in RestTier.allCases { XCTAssertTrue(RestAdvice.catalog.values.contains(.recommended(tier)), "\(tier) 一个动作都没有") }
    }

    func testMainLiftsRestLongestAndSmallMusclesLeast() {
        for key in ["squat", "bench_press", "deadlift"] { XCTAssertEqual(RestAdvice.builtIn(key).seconds, 180, key) }
        XCTAssertEqual(RestAdvice.catalog.values.compactMap(\.seconds).max(), 180)
        // 变式按实际强度：要减重量做的低一档
        XCTAssertEqual(["incline_bench", "front_squat", "romanian_deadlift"].map { RestAdvice.builtIn($0).seconds }, [150, 150, 150])
        // 从杠铃、哑铃、绳索到单关节，越来越短
        XCTAssertEqual(["barbell_row", "db_row", "seated_row", "face_pull"].map { RestAdvice.builtIn($0).seconds }, [150, 120, 90, 60])
        for item in ExerciseCatalog.items where [.biceps, .forearms, .calves, .traps].contains(item.muscle) && item.key != "farmer_walk" {
            XCTAssertEqual(RestAdvice.builtIn(item.key).seconds, 60, item.key)
        }
        for item in ExerciseCatalog.items where item.muscle == .core { XCTAssertLessThanOrEqual(RestAdvice.builtIn(item.key).seconds ?? .max, 60, item.key) }
    }

    /// 每一档都是选择控件里本来就有的时长
    func testTiersArePresets() {
        for tier in RestTier.allCases { XCTAssertTrue(RestPicker.choices.contains(tier.seconds), "\(tier)") }
        XCTAssertEqual(RestAdvice.options([30, 60], including: 60, nil, 0, 75), [30, 60, 75])
    }

    func testLabel() {
        XCTAssertEqual(RestAdvice.label("3 分钟", 180, recommended: 180), "3 分钟（推荐）")
        XCTAssertEqual(RestAdvice.label("2 分钟", 120, recommended: 180), "2 分钟")
        XCTAssertEqual(RestAdvice.label("90 秒", 90, recommended: nil), "90 秒")
        AppLanguage.$scoped.withValue(.en) { XCTAssertEqual(RestAdvice.label("3 min", 180, recommended: 180), "3 min (recommended)") }
    }

    // MARK: - 没设过休息

    func testUnsetExercisesUseTheRecommendation() throws {
        let workout = WorkoutService.start(routine: nil, in: context)
        for e in context.exercisesByKey().values {
            let expected = e.recommendedRest ?? 0
            XCTAssertEqual(e.effectiveRest(), expected, e.name)
            XCTAssertEqual(PlannedExercise(default: e).restSeconds, expected, "\(e.name) 加进模板或计划")
        }
        for (key, seconds) in [("squat", 180), ("db_bench", 120), ("lateral_raise", 60), ("plank", 45), ("sled_push", 120), ("treadmill_run", 0)] {
            XCTAssertEqual(WorkoutService.add(try exercise(key), to: workout, in: context).restSeconds, seconds, key)
        }
    }

    func testCountdownUsesTheRecommendation() throws {
        let suite = "rest-advice-timer"
        let timer = RestTimer(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        defer {
            timer.stop()
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let workout = WorkoutService.start(routine: nil, in: context)
        for (key, seconds) in [("squat", 180), ("lateral_raise", 60)] {
            let entry = WorkoutService.add(try exercise(key), to: workout, in: context)
            WorkoutService.setCompleted(entry.sortedSets[0], true, timer: timer)
            XCTAssertEqual(timer.total, TimeInterval(seconds), accuracy: 0.01, key)
        }
    }

    func testWatchGetsTheSameValues() throws {
        try exercise("db_bench").defaultRest = 75
        try context.save()
        let suite = "rest-advice-watch", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        func rests() -> [String: Int] {
            Dictionary(uniqueKeysWithValues: WatchLibraryBuilder.make(in: context, defaults: defaults).exercises.map { ($0.key, $0.rest) })
        }
        let auto = rests()
        XCTAssertEqual(auto.count, ExerciseCatalog.items.count)
        for (key, rest) in auto where key != "db_bench" { XCTAssertEqual(rest, RestAdvice.builtIn(key).defaultSeconds, key) }
        XCTAssertEqual(auto["db_bench"], 75)
        defaults.set(100, forKey: Pref.defaultRest)
        let uniform = rests()
        XCTAssertEqual([uniform["squat"], uniform["db_bench"]], [100, 75])
    }

    // MARK: - 用户设过的

    func testUserSettingsWin() throws {
        let squat = try exercise("squat"), curl = try exercise("barbell_curl"), run = try exercise("treadmill_run")
        curl.defaultRest = 75
        XCTAssertEqual([squat, curl, run].map { $0.effectiveRest() }, [180, 75, 0])
        // 以前在设置里选过固定时长：继续用它
        UserDefaults.standard.set(90, forKey: Pref.defaultRest)
        XCTAssertEqual([squat, curl, run].map { $0.effectiveRest() }, [90, 75, 90])
        XCTAssertEqual(squat.recommendedRest, 180, "仍知道推荐哪一档")
        // 选回「按动作推荐」
        UserDefaults.standard.set(0, forKey: Pref.defaultRest)
        XCTAssertEqual([squat, curl, run].map { $0.effectiveRest() }, [180, 75, 0])
    }

    /// 已有的模板、计划和训练分不清 90 秒是自己设的还是旧默认值，一律不动
    func testExistingDataIsUntouched() throws {
        let squat = try exercise("squat"), row = try exercise("barbell_row")
        row.defaultRest = 200
        let routine = Routine(name: "旧模板")
        context.insert(routine)
        for (i, (e, rest)) in [(squat, 90), (row, 240)].enumerated() {
            let item = RoutineItem(order: i, exercise: e, restSeconds: rest)
            context.insert(item)
            item.routine = routine
        }
        let day = ProgramDay(order: 0, week: 1, title: "旧计划", date: Date(), items: [PlannedExercise("squat", 3, 5, rest: 90)])
        context.insert(day)
        let old = WorkoutEntry(order: 0, exercise: squat, restSeconds: 90)
        context.insert(old)
        try context.save()
        try Seed.run(context)

        XCTAssertEqual(row.defaultRest, 200)
        XCTAssertEqual(squat.defaultRest, 0, "推荐值不写进数据库")
        XCTAssertEqual(routine.sortedItems.map(\.restSeconds), [90, 240])
        XCTAssertEqual(day.items.map(\.restSeconds), [90])
        XCTAssertEqual(old.restSeconds, 90)
        XCTAssertEqual(WorkoutService.start(routine: routine, in: context).sortedEntries.map(\.restSeconds), [90, 240])
        XCTAssertEqual(WorkoutService.start(name: "旧计划", planned: day.items, in: context).sortedEntries.map(\.restSeconds), [90])
    }

    func testReplaceKeepsOnlyDeliberateRest() throws {
        let workout = WorkoutService.start(name: "推", planned: [PlannedExercise("squat", 3, 5, rest: 180), .init("bench_press", 3, 5, rest: 240), .init("db_curl", 3, 12, rest: 20)], in: context)
        let entries = workout.sortedEntries
        // 只是默认值：换成新动作的推荐值
        XCTAssertEqual(WorkoutService.replace(entries[0], with: try exercise("leg_extension"), in: workout, context: context).restSeconds, 90)
        // 改过的：照旧
        XCTAssertEqual(WorkoutService.replace(entries[1], with: try exercise("pec_deck"), in: workout, context: context).restSeconds, 240)
        // 新动作自己设过的：用它的
        let curl = try exercise("hammer_curl")
        curl.defaultRest = 50
        XCTAssertEqual(WorkoutService.replace(entries[2], with: curl, in: workout, context: context).restSeconds, 50)
        // 超级组一起休息：照旧
        let pair = ["triceps_pushdown", "cable_curl"].map { WorkoutService.add(try! exercise($0), to: workout, in: context) }
        WorkoutService.group(pair, in: workout)
        XCTAssertEqual(WorkoutService.replace(pair[0], with: try exercise("bar_pushdown"), in: workout, context: context).restSeconds, 60)
        XCTAssertEqual(WorkoutService.replace(pair[1], with: try exercise("pull_up"), in: workout, context: context).restSeconds, 60)
    }

    /// 用语音改长期计划：加的动作用推荐值；换动作和训练中一样处理，休息变了要在确认时写出来
    func testVoicePlanChangesUseTheRecommendation() throws {
        let program = Program(name: "语音", startDate: Date(), weeks: 1)
        context.insert(program)
        let tomorrow = Calendar.training.day(Date(), offset: 1)
        let day = ProgramDay(order: 0, week: 1, title: "腿日", date: tomorrow, items: [
            PlannedExercise("squat", 5, 5, rest: 180), .init("db_bench", 3, 10, rest: 75), .init("deadlift", 3, 5, rest: 180, supersetID: "A"), .init("leg_curl", 3, 12, rest: 180, supersetID: "A"),
        ])
        context.insert(day)
        day.program = program
        try context.save()
        let workout = WorkoutService.start(routine: nil, in: context)
        var editor = PlanEditor(program, resolver: CloudResolver(interpreter: VoiceInterpreter(workout: workout, current: nil, context: context), unit: .kg))
        func say(_ kind: CloudCommand.Kind, _ exercise: String, to: String = "") throws {
            try editor.apply(CloudCommand(kind: kind, exercise: exercise, to: to, day: CloudPrompt.weekday(tomorrow), sets: [], number: -1))
        }
        try say(.planReplace, "杠铃深蹲", to: "腿屈伸")
        try say(.planReplace, "哑铃卧推", to: "蝴蝶机夹胸")
        try say(.planReplace, "传统硬拉", to: "山羊挺身")
        try say(.planAdd, "哑铃侧平举")
        let change = try XCTUnwrap(editor.change)
        XCTAssertNotNil(change.apply(in: context))
        XCTAssertEqual(day.items.map(\.exerciseKey), ["leg_extension", "pec_deck", "back_extension", "leg_curl", "lateral_raise"])
        XCTAssertEqual(day.items.map(\.restSeconds), [90, 75, 180, 180, 60], "只是默认值的换掉；写明的和超级组的照旧；新加的用推荐值")
        XCTAssertEqual(change.rows[0].before, "杠铃深蹲 5 组 × 5 次 · 休息 3 分钟")
        XCTAssertEqual(change.rows[0].after, "腿屈伸 5 组 × 5 次 · 休息 1 分 30 秒")
        XCTAssertEqual(change.rows[1].after, "蝴蝶机夹胸 3 组 × 10 次", "休息没变就不提")
    }

    // MARK: - 自建动作

    func testCustomExercises() throws {
        func advice(_ muscle: Muscle, _ equipment: Equipment, _ secondary: [Muscle] = [], sub: SubMuscle? = nil, mode: TrackingMode = .weightReps) -> RestAdvice {
            .custom(muscle: muscle, sub: sub, secondary: secondary, equipment: equipment, mode: mode)
        }
        XCTAssertEqual(advice(.legs, .barbell, [.glutes]), .recommended(.heavy), "不会归进三大项那一档")
        XCTAssertEqual(advice(.chest, .dumbbell, [.triceps]), .recommended(.compound))
        XCTAssertEqual(advice(.chest, .dumbbell, [.shoulders]), .recommended(.supported), "飞鸟")
        XCTAssertEqual(advice(.back, .cable, [.biceps]), .recommended(.supported))
        XCTAssertEqual(advice(.biceps, .dumbbell), .recommended(.small))
        XCTAssertEqual(advice(.back, .bodyweight, [.biceps]), .recommended(.compound), "引体向上")
        XCTAssertEqual(advice(.triceps, .barbell, [.chest]), .recommended(.compound), "窄距卧推")
        XCTAssertEqual(advice(.triceps, .bodyweight, [.chest]), .recommended(.supported), "凳上臂屈伸")
        XCTAssertEqual(advice(.shoulders, .cable, sub: .sideDelt), .recommended(.small))
        XCTAssertEqual(advice(.core, .bodyweight, mode: .duration), .recommended(.light))
        XCTAssertEqual(advice(.core, .cable), .recommended(.small))
        XCTAssertEqual(advice(.cardio, .cardioMachine, mode: .cardio), .notApplicable)
        // 信息不够：大肌群没填辅助肌群、器材是「其他」、计时动作
        XCTAssertEqual(advice(.chest, .barbell), .unknown)
        XCTAssertEqual(advice(.legs, .other, [.glutes]), .unknown)
        XCTAssertEqual(advice(.legs, .bodyweight, [.glutes], mode: .duration), .unknown)
        XCTAssertEqual(ExerciseDraft().restAdvice, .unknown, "刚打开新建页，还什么都没填")

        let mine = Exercise(name: "我的动作", muscle: .chest, equipment: .barbell)
        context.insert(mine)
        XCTAssertNil(mine.recommendedRest)
        XCTAssertEqual(mine.effectiveRest(), 90)
        XCTAssertEqual(PlannedExercise(default: mine).restSeconds, 90)
        mine.secondary = [.triceps]
        XCTAssertEqual(mine.effectiveRest(), 150)
        mine.defaultRest = 70
        XCTAssertEqual(mine.effectiveRest(), 70)
    }

    /// 自建动作的规则拿内置动作来核对：和逐个定的结果相差不超过一档
    func testCustomRulesAgreeWithTheTable() {
        // 只看肌群和器材分不出来的：双力臂比引体向上难得多，俯卧两头起比山羊挺身轻得多
        let exceptions: Set = ["muscle_up", "superman"]
        let tiers = RestTier.allCases
        var known = 0
        for item in ExerciseCatalog.items {
            let guess = RestAdvice.custom(muscle: item.muscle, sub: item.sub, secondary: item.secondary, equipment: item.equipment, mode: item.mode)
            guard case .recommended(let a) = guess, case .recommended(let b) = RestAdvice.builtIn(item.key) else { continue }
            known += 1
            if exceptions.contains(item.key) { continue }
            XCTAssertLessThanOrEqual(abs(tiers.firstIndex(of: a)! - tiers.firstIndex(of: b)!), 1, "\(item.name)：规则 \(a.seconds) 秒，逐个定 \(b.seconds) 秒")
        }
        XCTAssertGreaterThan(known, 150)
    }

    // MARK: - 内置计划

    func testLibraryPlansUseTheRecommendationOnlyWhenUnspecified() {
        for t in ProgramLibrary.all {
            for day in t.days {
                for item in day.items {
                    let label = "\(t.name) \(day.title) \(item.exerciseKey)"
                    if item.followsDefaultRest { XCTAssertEqual(item.restSeconds, RestAdvice.builtIn(item.exerciseKey).seconds, label) }
                    if !item.supersetID.isEmpty { XCTAssertFalse(item.followsDefaultRest, "\(label) 超级组要写明休息") }
                }
            }
        }
        func rests(_ key: String, _ day: Int) -> [Int] { ProgramLibrary.template(key)!.days[day].items.map(\.restSeconds) }
        // 减脂循环、超级组和写明的休息都没变
        XCTAssertEqual(rests("cut_circuit_3", 0), [20, 20, 60, 20, 60, 0])
        XCTAssertEqual(rests("cut_strength_cardio_4", 0), [90, 90, 60, 60, 0])
        XCTAssertEqual(rests("focus_arms", 0), [150, 120, 90, 90, 60])
        XCTAssertEqual(rests("strength_wave_4", 0), [180, 150, 90, 60])
        // 没写明的换成推荐值：哑铃卧推、哑铃划船
        XCTAssertEqual(rests("dumbbell_start_3", 0), [120, 120, 120, 60, 45])
        XCTAssertEqual(rests("strength_9", 0), [180, 120, 90, 120, 60])
    }

    func testActivatedPlanRespectsUserSettings() throws {
        try exercise("db_bench").defaultRest = 200
        try exercise("squat").defaultRest = 300
        let draft = PlanDraft(name: "x", summary: "", weeks: 1, base: ProgramLibrary.parse("推: squat 3x5/150, db_bench 3x10, db_row 3x10"))
        let day = try XCTUnwrap(ProgramService.activate(draft, start: Date(), weekdays: [2], autoPostpone: false, in: context).sortedDays.first)
        // 写明的不动；没写明的先用自己设过的，再用推荐值
        XCTAssertEqual(day.items.map(\.restSeconds), [150, 200, 120])
        XCTAssertFalse(day.items.contains(where: \.followsDefaultRest))
    }

    /// 存进数据库和备份的格式没变
    func testPlannedExerciseFormatIsUnchanged() throws {
        var item = PlannedExercise("squat", 3, 5)
        item.followsDefaultRest = true
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["id", "exerciseKey", "sets", "restSeconds", "note", "supersetID"])
        let old = #"{"id":"6F0E0E6C-5B1B-4C53-9B5B-0C7F2B1C1A11","exerciseKey":"squat","sets":[],"restSeconds":90,"note":"","supersetID":""}"#
        XCTAssertEqual(try JSONDecoder().decode(PlannedExercise.self, from: Data(old.utf8)).restSeconds, 90)
    }
}
