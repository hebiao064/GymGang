import SwiftData
import XCTest
@testable import GymGang

/// 用语音新建、修改模板：拆句子、默认数、重名、没听懂的部分
@MainActor
final class TemplateTalkTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var library: [String: Exercise] = [:]

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        library = context.exercisesByKey()
        UserDefaults.standard.set("kg", forKey: Pref.unit)
    }
    override func tearDown() async throws { UserDefaults.standard.removeObject(forKey: Pref.unit) }

    private var interpreter: VoiceInterpreter { VoiceInterpreter(workout: nil, current: nil, context: context) }
    private var routines: [Routine] { (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))) ?? [] }
    @discardableResult private func routine(_ name: String, _ plans: PlannedExercise...) -> Routine { RoutineService.create(name: name, items: plans, in: context) }

    /// 说一句，返回草稿
    private func draft(_ text: String) -> TemplateDraft? {
        let talk = TemplateTalk(interpreter: interpreter)
        guard let opening = talk.opening(text, routines) else { return nil }
        var draft = opening.routines.first.map { TemplateDraft($0, among: routines) } ?? TemplateDraft(name: opening.name, among: routines)
        draft.apply(talk.steps(opening.rest))
        return draft
    }
    private func say(_ text: String, _ draft: inout TemplateDraft) { draft.apply(TemplateTalk(interpreter: interpreter).steps(text)) }
    /// 「推日：bench_press 5×8@60」
    private func text(_ draft: TemplateDraft?) -> String {
        guard let draft else { return "-" }
        func one(_ row: TemplateDraft.Row) -> String {
            let sets = row.plan.sets.filter { $0.kind != .warmup }
            func value(_ set: PlannedSet) -> String { (row.exercise.mode.usesReps ? "\(set.reps)" : "\(set.durationSeconds)s") + (set.distanceMeters > 0 ? "\(Int(set.distanceMeters))m" : "") + (set.weightKg > 0 ? "@\((set.weightKg * 100).rounded() / 100)".replacingOccurrences(of: ".0", with: "") : "") }
            let warm = row.plan.warmupSets > 0 ? "热\(row.plan.warmupSets)+" : ""
            return row.exercise.seedKey + " " + warm + (row.plan.isUniform ? "\(sets.count)×\(value(sets[0]))" : sets.map(value).joined(separator: ","))
        }
        return ([draft.name + "："] + [draft.rows.map(one).joined(separator: "；")] + draft.doubts.map { "?\($0.said)" } + draft.missed.map { "!\($0)" }).joined()
    }
    private func check(_ said: String, _ expected: String, line: UInt = #line) { XCTAssertEqual(text(draft(said)), expected, "「\(said)」", line: line) }

    // MARK: - 一句说完

    func testWholeSentence() {
        check("新建推日模版，卧推 5 组 60 公斤 8 次，再加上斜哑铃和侧平举", "推日：bench_press 5×8@60；incline_db_bench 5×10；lateral_raise 5×10")
        check("新建推日模板卧推5组60公斤8次侧平举4组12次", "推日：bench_press 5×8@60；lateral_raise 4×12")
        check("帮我新建一个腿日的模板，深蹲，5组，100公斤，5次，然后腿举4组", "腿日：squat 5×5@100；leg_press 4×10")
        check("新建模板，叫胸肩日，卧推四组八个，再加侧平举三组十五个", "胸肩日：bench_press 4×8；lateral_raise 3×15")
        check("新建一个叫周末的模板，5组卧推，4组深蹲", "周末：bench_press 5×10；squat 4×10")
        check("创建拉日模板 引体向上 4组 8次 杠铃划船 4组 60公斤 10次", "拉日：pull_up 4×8；barbell_row 4×10@60")
        check("新建模板推日，卧推", "推日：bench_press 5×10")
        check("建个推日模板，卧推60公斤", "推日：bench_press 5×10@60")
        check("新建推日模板，卧推 60 公斤 10 个，70 公斤 8 个，80 公斤 6 个", "推日：bench_press 10@60,8@70,6@80")
        check("新建练背日模板，高位下拉热身两组，正式四组十二次", "练背日：lat_pulldown 热2+4×12")
        check("新建核心模板，平板支撑3组60秒，跑步机跑步20分钟", "核心：plank 3×60s；treadmill_run 1×1200s")
    }

    func testEnglish() {
        check("create a push day template with bench press 5 sets of 8 at 60 kilos, then lateral raises", "Push day：bench_press 5×8@60；lateral_raise 5×10")
        check("new template called leg day, squat 5 sets of 5 at 100 kilos and leg press", "Leg day：squat 5×5@100；leg_press 5×10")
        check("make a new pull template, pull ups 4 sets of 8", "Pull：pull_up 4×8")
        check("new push day template, bench press 5 sets of 8 at 135 pounds, then lateral raises", "Push day：bench_press 5×8@61.23；lateral_raise 5×10")
        XCTAssertNil(draft("how do I create a template"))
        XCTAssertNil(draft("start my push template"))
    }

    /// 没说名字就按主要部位取；和现有的撞了就往后排
    func testNamesFromMuscles() {
        check("新建模板，卧推和上斜哑铃卧推", "练胸日：bench_press 5×10；incline_db_bench 5×10")
        check("新建模板，深蹲，腿举", "练腿日：squat 5×10；leg_press 5×10")
        check("新建模板，卧推，侧平举", "推日：bench_press 5×10；lateral_raise 5×10")
        check("新建模板，卧推，深蹲", "全身：bench_press 5×10；squat 5×10")
        routine("练胸日", .init("bench_press", 4, 8))
        check("新建模板，卧推", "练胸日 2：bench_press 5×10")
        check("新建模板", "新模板：")
    }

    /// 重量、次数和手动新建一样，照上次的来；说到的才改
    func testDefaultsMatchManual() throws {
        let bench = try XCTUnwrap(library["bench_press"]), workout = Workout(name: "上次", startedAt: Date(timeIntervalSinceNow: -86400))
        context.insert(workout)
        let entry = WorkoutService.add(bench, to: workout, sets: 3, in: context)
        for set in entry.sortedSets { (set.weightKg, set.reps, set.isCompleted, set.completedAt) = (62.5, 7, true, workout.startedAt) }
        workout.endedAt = workout.startedAt.addingTimeInterval(3600)
        try context.save()
        let made = try XCTUnwrap(draft("新建推日模板，卧推"))
        XCTAssertTrue(made.rows[0].plan.isSame(as: PlannedExercise(default: bench)))
        XCTAssertEqual(text(made), "推日：bench_press 5×7@62.5")
        check("新建推日模板，卧推4组", "推日：bench_press 4×7@62.5")
        check("新建推日模板，卧推8次", "推日：bench_press 5×8@62.5")
        check("新建推日模板，卧推加5公斤", "推日：bench_press 5×7@67.5")
    }

    func testUnits() {
        check("新建推日模板，卧推135磅8次", "推日：bench_press 5×8@61.23")
        check("新建推日模板，卧推120斤8次", "推日：bench_press 5×8@60")
        UserDefaults.standard.set("lb", forKey: Pref.unit)
        check("新建推日模板，卧推重量135，8次", "推日：bench_press 5×8@61.23")
        check("新建推日模板，卧推60公斤8次", "推日：bench_press 5×8@60")
        UserDefaults.standard.set("kg", forKey: Pref.unit)
        check("新建推日模板，卧推每边20公斤8次", "推日：bench_press 5×8@60")
        check("新建推日模板，上斜哑铃卧推每边20公斤8次", "推日：incline_db_bench 5×8@20")
    }

    /// 听错的同音字
    func testMisheard() {
        for said in ["新建推日模版，我推5组60公斤8次", "心建推日磨板，卧推5足60公斤8次", "新见推日模板，沃推五组六十公斤八次", "新建退日模板，卧推5组60公斤8次"] { check(said, "推日：bench_press 5×8@60") }
        check("新建退日模板，声蹲5组", "腿日：squat 5×10")
        check("新建连背日模板，引体向上", "练背日：pull_up 5×10")
        check("新建腿日模板，深蹲，因拉", "腿日：squat 5×10；deadlift 5×10")
    }

    // MARK: - 没听懂的部分

    /// 听懂的照样列出来，写明哪一段没听懂，不编动作
    func testPartlyUnderstood() throws {
        check("新建推日模板，卧推5组，叽里咕噜，侧平举4组", "推日：bench_press 5×10；lateral_raise 4×10!叽里咕噜")
        let odd = try XCTUnwrap(draft("新建推日模板，卧推5组，飞天卧推4组8次"))
        XCTAssertEqual(odd.rows.count + odd.doubts.count, 2, text(odd))
        XCTAssertFalse(library.values.contains { $0.isCustom }, "不会自动新建动作")
        // 数字离谱就不改，要说出来
        let wild = try XCTUnwrap(draft("新建推日模板，卧推500组"))
        XCTAssertEqual(text(wild), "推日：bench_press 5×10")
        XCTAssertFalse(wild.notes.isEmpty)
    }

    /// 名字对不上：给几个像的，选了才加，数字还在
    func testDoubts() throws {
        var made = try XCTUnwrap(draft("新建腿日模板，深蹲，怪兽深蹲4组6次，腿举"))
        guard let doubt = made.doubts.first else { return XCTFail(text(made)) }
        XCTAssertTrue((1...3).contains(doubt.options.count))
        XCTAssertFalse(made.isReady, "还没选好不能存")
        let pick = try XCTUnwrap(doubt.options.first { $0.seedKey != "squat" })
        made.settle(doubt, as: pick)
        XCTAssertEqual(made.rows.map(\.exercise.seedKey), ["squat", pick.seedKey, "leg_press"], "放在说到的位置")
        XCTAssertEqual(made.rows[1].plan.workSets, 4)
        XCTAssertEqual(made.rows[1].plan.reps, 6)
        XCTAssertTrue(made.isReady)
        var other = try XCTUnwrap(draft("新建腿日模板，深蹲，怪兽深蹲4组6次"))
        other.settle(try XCTUnwrap(other.doubts.first), as: nil)
        XCTAssertEqual(other.rows.count, 1)
        XCTAssertTrue(other.isReady)
    }

    /// 不是要新建模板
    func testNotCreating() {
        routine("推日", .init("bench_press", 4, 8))
        for said in ["怎么新建模板", "为什么不能新建模板", "我昨天新建了模板", "开始推日模板", "打开推日模板", "推日模板", "开始我新建的模板", "别新建模板", "新建一个训练", "练背", "开始推日", "上次卧推多少", "推日加油", "我的模板"] { XCTAssertNil(draft(said), said) }
    }

    /// 「加」有三个意思：加这个动作、多做几组、加重
    func testThreeKindsOfAdding() throws {
        var made = try XCTUnwrap(draft("新建腿日模板，加4组深蹲60公斤8次"))
        XCTAssertEqual(text(made), "腿日：squat 4×8@60")
        for (said, expected) in [
            ("加腿举4组", "squat 4×8@60；leg_press 4×10"), ("加两组深蹲", "squat 6×8@60；leg_press 4×10"), ("深蹲再加一组", "squat 7×8@60；leg_press 4×10"), ("深蹲加5公斤", "squat 7×8@65；leg_press 4×10"),
            ("加5公斤", "squat 7×8@70；leg_press 4×10"), ("加深蹲5组", "squat 5×8@70；leg_press 4×10"), ("加两组声蹲", "squat 7×8@70；leg_press 4×10"),
        ] {
            say(said, &made)
            XCTAssertEqual(text(made), "腿日：" + expected, said)
        }
    }

    // MARK: - 接着说

    func testStepByStep() throws {
        var made = try XCTUnwrap(draft("新建练腿模版"))
        XCTAssertEqual(text(made), "练腿：")
        say("加深蹲", &made)
        say("加腿举 4 组", &made)
        say("还有腿弯举，12 次", &made)
        XCTAssertEqual(text(made), "练腿：squat 5×10；leg_press 4×10；\(made.rows.last!.exercise.seedKey) 5×12")
        XCTAssertTrue(made.rows.last!.exercise.name.contains("腿弯举"))
        for said in ["好了", "好了。", "就这些", "存好", "保存", "done", "没有了"] {
            let steps = TemplateTalk(interpreter: interpreter).steps(said)
            guard steps.count == 1, case .done = steps[0] else { XCTFail(said); continue }
        }
        for said in ["算了", "不建了", "取消", "cancel"] {
            let steps = TemplateTalk(interpreter: interpreter).steps(said)
            guard steps.count == 1, case .cancel = steps[0] else { XCTFail(said); continue }
        }
    }

    func testCorrections() throws {
        var made = try XCTUnwrap(draft("新建推日模板，卧推5组60公斤8次，侧平举，哑铃飞鸟"))
        let fly = made.rows[2].exercise.seedKey
        for (said, expected) in [
            ("卧推改成4组", "推日：bench_press 4×8@60；lateral_raise 5×10；\(fly) 5×10"),
            ("6次", "推日：bench_press 4×6@60；lateral_raise 5×10；\(fly) 5×10"),
            ("去掉侧平举", "推日：bench_press 4×6@60；\(fly) 5×10"),
            ("把卧推换成上斜哑铃卧推", "推日：incline_db_bench 4×6；\(fly) 5×10"),
            ("名字叫周二", "周二：incline_db_bench 4×6；\(fly) 5×10"),
            ("全部3组", "周二：incline_db_bench 3×6；\(fly) 3×10"),
            ("再加两组上斜哑铃卧推", "周二：incline_db_bench 5×6；\(fly) 3×10"),
            ("把哑铃飞鸟去掉", "周二：incline_db_bench 5×6"),
            ("上斜哑铃卧推每组休息90秒", "周二：incline_db_bench 5×6"),
        ] {
            say(said, &made)
            XCTAssertEqual(text(made), expected, said)
        }
        XCTAssertEqual(made.rows[0].plan.restSeconds, 90)
        say("卧推去掉", &made)
        XCTAssertEqual(made.rows.count, 1)
        XCTAssertFalse(made.notes.isEmpty, "里面没有卧推，要说一声")
    }

    /// 重名：先问换个名字还是就这样叫，原来的不动
    func testSameName() throws {
        let old = routine("推日", .init("bench_press", 4, 8))
        var made = try XCTUnwrap(draft("新建推日模板，卧推，侧平举"))
        XCTAssertEqual(made.otherName, "推日 2")
        XCTAssertFalse(made.isReady)
        var renamed = made
        say("名字叫胸日", &renamed)
        XCTAssertNil(renamed.otherName)
        XCTAssertTrue(renamed.isReady)
        say("同名也行", &made)
        XCTAssertTrue(made.isReady)
        XCTAssertNotNil(made.save(in: context))
        XCTAssertEqual(routines.map(\.name), ["推日", "推日"])
        XCTAssertEqual(old.sortedItems.count, 1, "原来的一点没变")
        XCTAssertEqual(old.sortedItems[0].planned.workSets, 4)
    }

    // MARK: - 存和撤销

    func testSaveAndUndo() throws {
        let made = try XCTUnwrap(draft("新建推日模板，卧推5组60公斤8次，侧平举"))
        XCTAssertEqual(routines.count, 0, "没点存好之前不写进去")
        let undo = try XCTUnwrap(made.save(in: context)), saved = try XCTUnwrap(routines.first)
        XCTAssertEqual(saved.name, "推日")
        XCTAssertEqual(saved.sortedItems.map { $0.exercise?.seedKey }, ["bench_press", "lateral_raise"])
        XCTAssertEqual(saved.sortedItems[0].planned.sets, Array(repeating: PlannedSet(reps: 8, weightKg: 60), count: 5))
        XCTAssertEqual(undo(), .done)
        XCTAssertEqual(routines.count, 0)
        // 存好以后改过的，不能一撤销就没了
        let again = try XCTUnwrap(made.save(in: context)), item = try XCTUnwrap(routines.first?.sortedItems.first)
        item.take(PlannedExercise("bench_press", 3, 5))
        XCTAssertEqual(again(), .refused(.cannotUndo))
        XCTAssertEqual(routines.count, 1)
    }

    /// 给现有模板加、删动作：只列变化，确认才改，能撤销
    func testEditsExistingTemplate() throws {
        let push = routine("推日", .init("bench_press", 4, 8, rest: 150), .init("incline_db_bench", 3, 10)), before = push.sortedItems.map(\.planned)
        routine("拉日", .init("pull_up", 4, 8))
        for (said, expected) in [
            ("推日模版加上侧平举", "推日：bench_press 4×8；incline_db_bench 3×10；lateral_raise 5×10"), ("给推日模板加侧平举4组15次", "推日：bench_press 4×8；incline_db_bench 3×10；lateral_raise 4×15"), ("把侧平举加到推日模板里", "推日：bench_press 4×8；incline_db_bench 3×10；lateral_raise 5×10"),
            ("推日模板去掉上斜哑铃卧推", "推日：bench_press 4×8"), ("推日模板卧推改成5组", "推日：bench_press 5×8；incline_db_bench 3×10"), ("推日加侧平举", "推日：bench_press 4×8；incline_db_bench 3×10；lateral_raise 5×10"), ("退日模板加侧平举", "推日：bench_press 4×8；incline_db_bench 3×10；lateral_raise 5×10"),
        ] { check(said, expected) }
        let legs = routine("Leg day", .init("squat", 4, 8))
        check("add leg press to my leg day template", "Leg day：squat 4×8；leg_press 5×10")
        check("add 2 more sets of squat to the leg day template", "Leg day：squat 6×8")
        check("remove squat from leg day template and add leg press 4 sets", "Leg day：leg_press 4×10")
        RoutineService.delete(legs, in: context)
        XCTAssertEqual(push.sortedItems.count, 2, "没确认不改")

        let made = try XCTUnwrap(draft("推日模板加上侧平举，去掉上斜哑铃卧推，卧推改成5组"))
        XCTAssertEqual(made.changes.map { line in
            switch line {
            case .kept: "留"
            case .added(let row): "加 \(row.exercise.seedKey)"
            case .changed(let row, let old): "改 \(row.exercise.seedKey) \(old.plan.workSets)→\(row.plan.workSets)"
            case .removed(let row): "删 \(row.exercise.seedKey)"
            }
        }, ["改 bench_press 4→5", "加 lateral_raise", "删 incline_db_bench"])
        let undo = try XCTUnwrap(made.save(in: context))
        XCTAssertEqual(push.sortedItems.map { $0.exercise?.seedKey }, ["bench_press", "lateral_raise"])
        XCTAssertEqual(push.sortedItems[0].planned.restSeconds, 150, "没说到的不动")
        XCTAssertEqual(undo(), .done)
        XCTAssertTrue(push.sortedItems.map(\.planned).isSame(as: before))
        XCTAssertEqual(routines.count, 2)

        // 等确认的时候在别处改过，就不写
        let late = try XCTUnwrap(draft("推日模板加上侧平举"))
        push.sortedItems[0].take(PlannedExercise("bench_press", 3, 5))
        XCTAssertNil(late.save(in: context))
        XCTAssertEqual(push.sortedItems.count, 2)
    }

    // MARK: - 云端

    private func steps(_ answer: String, _ said: String) throws -> TemplateDraft {
        var made = TemplateDraft(name: "推日")
        made.apply(try TemplatePrompt.steps(answer, said: said, TemplateTalk(interpreter: interpreter)))
        return made
    }
    private func set(count: Double = -1, weight: Double = -1, unit: String = "none", reps: Double = -1) -> String { #"{"count":\#(count),"weight":\#(weight),"unit":"\#(unit)","perSide":false,"reps":\#(reps),"seconds":-1,"meters":-1}"# }
    private func step(_ kind: String, _ exercise: String, to: String = "", sets: [String] = [], said: String = "") -> String { #"{"do":"\#(kind)","exercise":"\#(exercise)","to":"\#(to)","sets":[\#(sets.joined(separator: ","))],"warmups":-1,"rest":-1,"said":"\#(said)"}"# }
    private func reply(_ steps: [String], unknown: String = "", name: String = "") -> String { #"{"name":"\#(name)","steps":[\#(steps.joined(separator: ","))],"unknown":[\#(unknown)]}"# }

    func testCloudSteps() throws {
        let said = "卧推五组一百三十五磅八次，再来侧平举，还有什么来着"
        XCTAssertEqual(text(try steps(reply([step("add", "杠铃卧推", sets: [set(count: 5, weight: 135, unit: "lb", reps: 8)]), step("add", "哑铃侧平举")], unknown: #""还有什么来着""#), said)), "推日：bench_press 5×8@61.23；lateral_raise 5×10!还有什么来着")
        // 没说过的数、动作库里没有的动作、没说过的名字，都不算
        XCTAssertEqual(text(try steps(reply([step("add", "杠铃卧推", sets: [set(count: 3, weight: 100, unit: "kg", reps: 12)])], name: "大师胸部轰炸"), "加卧推")), "推日：bench_press 5×10")
        let made = try steps(reply([step("add", "怪兽深蹲", said: "怪兽深蹲")]), "加怪兽深蹲")
        XCTAssertTrue(made.rows.isEmpty)
        XCTAssertEqual(made.doubts.count, 1)
        XCTAssertThrowsError(try TemplatePrompt.steps("不是 JSON", said: "", TemplateTalk(interpreter: interpreter)))
    }

    /// 只发说明里写的那几样
    func testCloudRequest() throws {
        routine("推日", .init("bench_press", sets: [PlannedSet(reps: 7, weightKg: 87.5)], note: "肩膀不舒服就停"))
        let menu = HomeMenu(interpreter, in: context), request = TemplatePrompt.request("卧推5组，侧平举", menu)
        XCTAssertTrue(request.user.contains("推日"))
        XCTAssertTrue(request.user.contains("卧推5组，侧平举"))
        XCTAssertTrue(request.system.contains("杠铃卧推"))
        for secret in ["87.5", "肩膀"] { XCTAssertFalse((request.user + request.system).contains(secret), secret) }
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(request.schema.utf8)) as? [String: Any])
        let talk = TemplateTalk(interpreter: interpreter)
        XCTAssertFalse(TemplatePrompt.isWorthAsking(talk.steps("加深蹲 4 组")), "说一个动作，本机就够了")
        XCTAssertTrue(TemplatePrompt.isWorthAsking(talk.steps("深蹲 4 组，腿举 3 组")))
        XCTAssertTrue(TemplatePrompt.isWorthAsking(talk.steps("加叽里咕噜")))
    }
}
