import SwiftData
import XCTest
@testable import GymGang

/// 没在训练时说话：听错的字、没说全的名字、不该触发的话
@MainActor
final class HomeMenuTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
    }

    private func routine(_ name: String, _ keys: String...) throws {
        let byKey = context.exercisesByKey(), routine = Routine(name: name)
        routine.order = try context.fetchCount(FetchDescriptor<Routine>())
        context.insert(routine)
        for (i, key) in keys.enumerated() {
            let item = RoutineItem(order: i, exercise: try XCTUnwrap(byKey[key], key))
            context.insert(item)
            item.routine = routine
        }
        try context.save()
    }
    /// 主人的两个模板
    private func chestAndBack() throws {
        try routine("练胸日", "bench_press", "incline_db_bench")
        try routine("练背日", "pull_up", "barbell_row")
    }
    private var menu: HomeMenu { HomeMenu(VoiceInterpreter(workout: nil, current: nil, context: context), in: context) }

    /// 「✓ 练背日」是直接开始，「? 练背日」是问一句，「-」是没听懂
    private func text(_ reading: HomeReading?) -> String {
        func name(_ command: HomeCommand) -> String {
            switch command {
            case .start(.free): "自由"
            case .start(.exercise(let exercise)): exercise.seedKey
            case .start(.routine(let routine)): routine.name
            case .start(.day(let day)): "计划 \(day.title)"
            case .start: "其他"
            case .open(let tab, _): "打开 \(tab)"
            case .answer: "回答"
            }
        }
        switch reading {
        case .sure(let command)?: return "✓ " + name(command)
        case .ask(let choices)?: return "? " + choices.map { name($0.command) }.joined(separator: "/")
        case nil: return "-"
        }
    }
    private func check(_ expected: String, _ all: [String], line: UInt = #line) {
        let menu = menu
        for said in all { XCTAssertEqual(text(menu.read(said)), expected, "「\(said)」", line: line) }
    }

    /// 主人遇到的那句，和同一类听错、没说全、多说几个字的
    func testMisheardTemplates() throws {
        try chestAndBack()
        check("✓ 练背日", ["开启连背", "开启练背", "连背", "练被", "恋背", "链背", "练背", "背", "背日", "练背日", "连背日", "开启恋背日"])
        check("✓ 练背日", ["开始练背日", "开始练背", "启动练背日", "来个背", "来练背", "今天练背", "今天练背吧", "我想练背", "帮我开启练背", "现在开始练背训练", "练一下背", "开始练背可以吗", "开启练背模版", "开始今天的练背训练", "去练背"])
        check("✓ 练背日", ["开起连背", "开启连背训练", "开始背部训练", "练后背", "开启连连背", "开始恋被", "开启连北日", "开始，练背。", "开启 连背", "开始连背那什么"])
        // 平翘舌、前后鼻音、n 和 l
        check("✓ 练背日", ["开启年背", "开始亮背", "开启念背日"])
        check("✓ 练胸日", ["开启练凶", "练熊", "开始胸", "胸", "胸日", "练胸肌", "开启连胸", "那就练胸"])
        check("✓ 练背日", ["start back day", "let's do back", "Start back.", "begin my back workout"])
        check("✓ 练胸日", ["start chess day", "train chest", "chest day please"])
    }

    /// 不太有把握：问一句，不直接开始
    func testAsksWhenUnsure() throws {
        try chestAndBack()
        check("? 练背日", ["年背", "亮背", "被", "来杯", "打开练背日", "看看练背日", "开启练背离", "开始练背然后回家"])
        check("? bench_press", ["卧推", "开始先热热身做卧推"])
        check("? squat", ["开始声蹲"])
    }

    /// 聊天、抱怨、说别的时间，都不能开始训练
    func testDoesNotTrigger() throws {
        try chestAndBack()
        check("-", ["连续三天没练了", "背疼", "今天天气怎么样", "今天天气不错", "练背疼", "我昨天练背了", "练背了", "明天练背", "脸被晒黑了", "练背练得好累", "别练背", "不想练背", "放首歌", "我朋友想减肥", "背单词", "被子要洗了", "来杯水", "练完背了", "胸口疼", "背有点酸", "连续练了三天", "没被听懂", "我被连累了", "北京在哪里", "", "嗯", "那个"])
        check("-", ["how is the weather", "my back hurts", "I trained back yesterday", "don't start back day", "play some music", "I'm back home", "call me back"])
    }

    /// 两个名字听着一样时要问，不能乱选；字写对了就按字来
    func testAsksBetweenSimilarNames() throws {
        try routine("推日", "bench_press", "ohp")
        try routine("腿日", "squat", "leg_press")
        check("? 推日/腿日", ["退日", "开始退日"])
        check("✓ 推日", ["推日", "开始推日", "开始推", "push day", "start push"])
        check("✓ 腿日", ["腿日", "开始腿日", "练腿", "leg day", "start lag day"])
        try routine("练肩日", "ohp")
        try routine("练剑日", "lateral_raise")
        check("? 练肩日/练剑日", ["练见日", "开启连建"])
        check("✓ 练剑日", ["练剑"])
    }

    /// 只有腿日时听成「推日」：多半是腿日，但要问
    func testOtherWordIsNotTakenSilently() throws {
        try routine("腿日", "squat", "leg_press")
        check("? 腿日", ["开始推日", "推日", "练推日", "开始推"])
    }

    /// 名字里没有部位时，按主要练的部位找；分不出来就问
    func testFindsByMuscle() throws {
        try routine("周一", "pull_up", "barbell_row", "bench_press")
        try routine("周二", "bench_press", "incline_db_bench", "pull_up")
        check("✓ 周一", ["练背", "开启连背", "周一", "start back day"])
        check("✓ 周二", ["练胸", "开始胸部训练"])
        try routine("周三", "seated_row")
        check("? 周一/周三", ["练背", "开启连背"])
        check("-", ["练腿"])
    }

    func testPartOfName() throws {
        try routine("上肢 A", "bench_press")
        try routine("上肢 B", "pull_up")
        try routine("胸 + 三头", "bench_press", "triceps_pushdown")
        check("? 上肢 A/上肢 B", ["上肢", "开始上肢"])
        check("✓ 上肢 A", ["上肢A", "开始上肢 a", "伤肢A"])
        check("✓ 胸 + 三头", ["胸和三头", "练胸加三头", "开始胸三头"])
        try routine("第 1 天", "squat")
        check("✓ 第 1 天", ["第一天", "开始第1天", "开启第一天"])
        // 名字里带「没」「不」的也能说全名
        try routine("不练腿", "bench_press")
        check("✓ 不练腿", ["不练腿"])
    }

    func testPlanDaysComeFirst() throws {
        try chestAndBack()
        try routine("推日", "bench_press")
        let program = Program(name: "三分化", startDate: Date(), weeks: 2)
        context.insert(program)
        for (i, title) in ["推日", "拉日", "腿日", "推日", "拉日", "腿日"].enumerated() {
            let day = ProgramDay(order: i, week: i / 3 + 1, title: title, date: Calendar.training.day(Date(), offset: i), items: [PlannedExercise("bench_press", 4, 8)])
            context.insert(day)
            day.program = program
        }
        try context.save()
        check("✓ 计划 推日", ["推日", "开始推日", "开始训练", "开启训练", "开始吧", "开始", "来训练"])
        check("✓ 计划 拉日", ["开启拉日", "拉日"])
        check("✓ 练背日", ["开启连背"])
        check("✓ 回答", ["今天练什么", "明天练什么"])
        guard case .start(.day(let day))? = VoiceHome.understand("开启推日", VoiceInterpreter(workout: nil, current: nil, context: context)) else { return XCTFail("没听懂") }
        XCTAssertEqual(day.order, 0, "每周重复的取最近一次")
    }

    func testFreeWorkoutAndPages() throws {
        try chestAndBack()
        check("✓ 自由", ["自由训练", "字由训练", "开始训练", "开启训练", "随便练练", "start a free workout", "let's start training"])
        check("✓ bench_press", ["练卧推", "练我推", "开启卧推", "来个卧推", "let's do bench press"])
        check("✓ 打开 moments", ["打开朋友圈", "打开朋友全"])
        check("✓ 打开 library", ["看看动作库", "open library"])
    }

    /// 识别给的其他写法里有更像的就用它；第一种在说别的就不用
    func testUsesAlternatives() throws {
        try chestAndBack()
        XCTAssertEqual(text(menu.read(["开启连杯子", "开启练背"])), "✓ 练背日")
        XCTAssertEqual(text(menu.read(["背疼", "练背"])), "-")
    }

    /// 没听懂时给两三个最可能的
    func testNearestChoices() throws {
        try chestAndBack()
        let menu = menu
        XCTAssertEqual(menu.nearest(["开启背连"]).first?.name, "练背日")
        for said in ["开启连", "今天天气怎么样", "开始胸什么"] { XCTAssertTrue((2...3).contains(menu.nearest([said]).count), said) }
        XCTAssertEqual(menu.nearest(["开始胸什么"]).first?.name, "练胸日")
        XCTAssertEqual(menu.nearest(["讲个笑话"]).map(\.title), ["自由训练", "开始练胸日", "开始练背日"])
        XCTAssertTrue(menu.nearest(["练蛙推举"]).contains { $0.command.exerciseKey != nil }, "像动作名就给动作")
    }

    func testAnswers() throws {
        try chestAndBack()
        let menu = menu, back = try XCTUnwrap(menu.choice(named: "练背日")), chest = try XCTUnwrap(menu.choice(named: "练胸日"))
        func answer(_ text: String, _ choices: [HomeChoice]) -> String {
            switch menu.answer(text, to: choices) {
            case .pick(let choice): choice.name
            case .no: "不"
            case .other(let rest): "其他 \(rest)"
            }
        }
        for said in ["对", "对的", "队", "是", "好", "开始", "开始吧", "yes", "对，开始", "练背"] { XCTAssertEqual(answer(said, [back]), "练背日", said) }
        for said in ["不是", "不用", "算了", "no"] { XCTAssertEqual(answer(said, [back]), "不", said) }
        XCTAssertEqual(answer("不是，练胸", [back]), "其他 练胸")
        for (said, name) in [("第一个", "练胸日"), ("第二个", "练背日"), ("背", "练背日"), ("the second one", "练背日"), ("连背", "练背日")] { XCTAssertEqual(answer(said, [chest, back]), name, said) }
    }

    /// 模型挑的要真有；要开始的一律再问
    func testChecksModelPicks() throws {
        try chestAndBack()
        let menu = menu
        for (pick, expected) in [
            (HomePick(kind: .start, name: "练背日"), "? 练背日"), (.init(kind: .start, name: "自由训练"), "? 自由"), (.init(kind: .start, name: "杠铃卧推"), "? bench_press"), (.init(kind: .start, name: "练腿日"), "-"),
            (.init(kind: .last, name: "杠铃卧推"), "✓ 回答"), (.init(kind: .open, name: "朋友圈"), "✓ 打开 moments"), (.init(kind: .open, name: "银行"), "-"), (.init(kind: .none, name: "练背日"), "-"),
        ] { XCTAssertEqual(text(menu.check(pick)), expected, "\(pick)") }
    }

    /// 没在训练时模板名在最前面；训练中的顺序不变
    func testHints() throws {
        try chestAndBack()
        let home = VoiceInterpreter(workout: nil, current: nil, context: context), hints = VoiceLogger.hints(home, menu)
        XCTAssertEqual(Array(hints.prefix(8)), ["练胸日", "练背日", "练胸", "练背", "开始练胸日", "开始练胸", "开始练背日", "开始练背"])
        XCTAssertTrue(hints.contains("开启练背"))
        XCTAssertTrue(hints.contains("杠铃卧推"))
        XCTAssertEqual(Set(hints).count, hints.count)
        for i in 0..<40 { try routine("模板 \(i)", "squat") }
        let many = VoiceLogger.hints(home, menu)
        XCTAssertEqual(many.count, 100)
        XCTAssertTrue(many.contains { home.library.map(\.name).contains($0) }, "模板再多也留一些动作名")
        let workout = WorkoutService.start(with: try XCTUnwrap(context.exercisesByKey()["squat"]), in: context)
        let training = VoiceLogger.hints(VoiceInterpreter(workout: workout, current: nil, context: context), nil)
        XCTAssertEqual(Array(training.prefix(3)), ["公斤", "每边", "组"])
        XCTAssertFalse(training.contains("练背日"))
    }
}
private extension HomeCommand {
    var exerciseKey: String? { if case .start(.exercise(let exercise)) = self { exercise.seedKey } else { nil } }
}

/// 从开口到开始训练的全过程：问一句、点一下、说「对」、问模型
@MainActor
final class VoiceHomeFlowTests: XCTestCase {
    private final class FakeSpeech: SpeechSource {
        var onEvent: (@MainActor (SpeechEvent) -> Void)?
        var results: [String] = [], starts = 0
        func start(hints: [String], onEvent: @escaping @MainActor (SpeechEvent) -> Void) async throws { starts += 1; results = []; self.onEvent = onEvent }
        func finish() async -> [String] { results }
        func close(_ tone: CuePlayer.Tone?) { onEvent = nil }
    }
    private final class FakeCloud: CloudVoice {
        let provider = VoiceProvider.gpt
        var reply: Result<String, CloudError> = .failure(.offline)
        var requests: [CloudRequest] = []
        func commands(_ prompt: CloudPrompt) async throws -> [CloudCommand] { throw CloudError.badAnswer }
        func answer(_ request: CloudRequest) async throws -> String { requests.append(request); return try reply.get() }
    }
    private final class FakeAssistant: VoiceAssistant {
        var pick: HomePick?, asked: [String] = []
        func prepare() {}
        func intent(of text: String) async -> VoiceIntent? { nil }
        func pick(_ text: String, from menu: HomeMenu) async -> HomePick? { asked.append(text); return pick }
    }

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var speech: FakeSpeech!, logger: VoiceLogger!, cloud: FakeCloud!, assistant: FakeAssistant!
    private var started: [String] = []

    override func setUp() async throws {
        UserDefaults.standard.removeObject(forKey: Pref.voiceHomeConsent + "gpt")
        container = try ModelContainer(for: AppSchema.schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try Seed.run(context)
        let byKey = context.exercisesByKey()
        for (i, (name, key)) in [("练胸日", "bench_press"), ("练背日", "pull_up")].enumerated() {
            let routine = Routine(name: name), item = RoutineItem(order: 0, exercise: try XCTUnwrap(byKey[key]))
            routine.order = i
            context.insert(routine)
            context.insert(item)
            item.routine = routine
        }
        try context.save()
        (speech, cloud, assistant) = (FakeSpeech(), FakeCloud(), FakeAssistant())
        logger = VoiceLogger(source: speech, timer: RestTimer(defaults: UserDefaults(suiteName: "voice-home-tests")!))
        logger.activate(container)
        logger.assistant = assistant
        logger.cloud = { nil }
        logger.pauses = (complete: 0.05, phrase: 0.1, partial: 0.3, silence: 0.3, longest: 5)
        started = []
        logger.home = { [weak self] command in
            switch command {
            case .start(.routine(let routine)): self?.started.append(routine.name)
            case .start(.free): self?.started.append("自由")
            default: self?.started.append("其他")
            }
        }
    }
    override func tearDown() async throws {
        logger.dismiss()
        VoiceLogger.shared.activate(container)
        UserDefaults.standard.removeObject(forKey: Pref.voiceHomeConsent + "gpt")
        UserDefaults.standard.removeObject(forKey: Pref.voiceProblem)
        UserDefaults(suiteName: "voice-home-tests")?.removePersistentDomain(forName: "voice-home-tests")
    }

    private var question: String? { if case .question(let text) = logger.phase { text } else { nil } }
    private var isIdle: Bool { if case .idle = logger.phase { true } else { false } }
    private var isListening: Bool { if case .listening = logger.phase { true } else { false } }
    private func waitUntil(_ condition: () -> Bool) async { for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) } }
    private func say(_ text: String) async throws {
        try await logger.record()
        speech.results = [text]
        speech.onEvent?(.text(text))
        await logger.finish()
    }

    func testMisheardStartsDirectly() async throws {
        try await logger.record()
        speech.results = ["开启连背"]
        speech.onEvent?(.text("开启连背"))
        await waitUntil { !started.isEmpty }
        XCTAssertEqual(started, ["练背日"])
        XCTAssertTrue(isIdle)
        XCTAssertEqual(assistant.asked, [], "规则听懂了就不问模型")
    }

    /// 问完自己接着听，说「对」就开始
    func testAsksThenHearsYes() async throws {
        try await say("年背")
        XCTAssertEqual(question, "开始「练背日」？")
        XCTAssertEqual(logger.choices.map(\.title), ["开始练背日"])
        XCTAssertEqual(started, [])
        await waitUntil { isListening }
        XCTAssertEqual(speech.starts, 2)
        XCTAssertEqual(logger.choices.count, 1, "听的时候选项还在")
        speech.results = ["对"]
        speech.onEvent?(.text("对"))
        await waitUntil { !started.isEmpty }
        XCTAssertEqual(started, ["练背日"])
        XCTAssertTrue(logger.choices.isEmpty)
    }

    /// 等回答时没出声：问题留着，还能点；不会一直自己听下去
    func testSilentAnswerKeepsQuestion() async throws {
        try await say("年背")
        await waitUntil { isListening }
        await waitUntil { question != nil }
        XCTAssertEqual(question, "开始「练背日」？")
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(speech.starts, 2)
        logger.pick(logger.choices[0])
        XCTAssertEqual(started, ["练背日"])
    }

    func testSaysNoOrSomethingElse() async throws {
        logger.listensForAnswer = false
        try await say("年背")
        try await say("不是")
        XCTAssertTrue(isIdle)
        XCTAssertEqual(started, [])
        try await say("年背")
        try await say("不是，练胸")
        XCTAssertEqual(started, ["练胸日"])
        try await say("年背")
        try await say("呜啦啦")
        XCTAssertEqual(question, "开始「练背日」？", "没听懂就还问这句")
    }

    /// 没听懂：写出听成了什么，下面有能点的
    func testMissOffersChoices() async throws {
        try await say("今天天气怎么样")
        guard case .failed(.notUnderstood("今天天气怎么样")) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(logger.choices.count, 3)
        XCTAssertEqual(started, [])
        XCTAssertEqual(assistant.asked, [], "明显在说别的，不用问模型")
        logger.pick(try XCTUnwrap(logger.choices.first { $0.name == "练背日" }))
        XCTAssertEqual(started, ["练背日"])
        XCTAssertTrue(isIdle)
        // 再开口时旧的选项要收起来
        try await say("呜啦啦")
        XCTAssertFalse(logger.choices.isEmpty)
        try await logger.record()
        XCTAssertTrue(logger.choices.isEmpty)
    }

    func testOnDeviceModelPicks() async throws {
        logger.listensForAnswer = false
        assistant.pick = .init(kind: .start, name: "练背日")
        try await say("今天想把后面虐一下")
        XCTAssertEqual(assistant.asked, ["今天想把后面虐一下"])
        XCTAssertEqual(question, "开始「练背日」？", "模型挑的要再问一句")
        assistant.pick = .init(kind: .start, name: "编出来的")
        logger.dismiss()
        try await say("呜啦啦")
        guard case .failed(.notUnderstood) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(started, [])
    }

    /// 以前只同意过训练中的：没在训练时先问，同意了才发；发的只有这几样
    func testAsksBeforeSendingTemplateNames() async throws {
        logger.listensForAnswer = false
        logger.cloud = { [cloud] in cloud }
        cloud.reply = .success(#"{"do":"start","name":"练背日"}"#)
        try await say("开启连背")
        XCTAssertEqual(started, ["练背日"])
        XCTAssertTrue(cloud.requests.isEmpty, "手机能听懂的不发")
        try await say("今天想把后面虐一下")
        XCTAssertEqual(logger.consent, .gpt)
        XCTAssertTrue(cloud.requests.isEmpty, "没同意就不发")
        await logger.allowHome(true)
        XCTAssertEqual(question, "开始「练背日」？")
        XCTAssertNil(logger.consent)
        let request = try XCTUnwrap(cloud.requests.first)
        XCTAssertTrue(request.user.contains("练胸日\n练背日") && request.user.hasSuffix("用户说：今天想把后面虐一下"), request.user)
        XCTAssertFalse(request.system.contains("练背日"), "会变的不放进缓存的那段")
        XCTAssertEqual(assistant.asked, [])
        logger.dismiss()
        try await say("今天想把后面虐一下")
        XCTAssertEqual(cloud.requests.count, 2, "同意过就不再问")
    }

    func testDeclinedUsesPhone() async throws {
        logger.listensForAnswer = false
        logger.cloud = { [cloud] in cloud }
        try await say("今天想把后面虐一下")
        await logger.allowHome(false)
        XCTAssertTrue(cloud.requests.isEmpty)
        XCTAssertEqual(assistant.asked, ["今天想把后面虐一下"])
        XCTAssertEqual(VoiceProvider.gpt.sendsHome, false)
        logger.dismiss()
        try await say("呜啦啦")
        XCTAssertNil(logger.consent, "拒绝过就不再问")
    }

    func testCloudProblemFallsBack() async throws {
        logger.listensForAnswer = false
        VoiceProvider.gpt.sendsHome = true
        logger.cloud = { [cloud] in cloud }
        assistant.pick = .init(kind: .start, name: "练背日")
        for reply in [Result<String, CloudError>.failure(.offline), .success("不是 JSON")] {
            cloud.reply = reply
            try await say("今天想把后面虐一下")
            XCTAssertEqual(question, "开始「练背日」？")
            XCTAssertTrue(logger.homeNote?.hasSuffix("这次由本机判断") == true)
            logger.dismiss()
        }
    }

    /// 训练中的请求一个字都不能变，成绩是照它测的
    func testTrainingRequestUnchanged() throws {
        let prompt = CloudPrompt("80公斤8个", interpreter: VoiceInterpreter(workout: nil, current: nil, context: context), program: nil, rest: nil, unit: .kg)
        for (provider, tail) in [(VoiceProvider.claude, #""output_config":{"effort":"low","format":{"type":"json_schema","schema":\#(CloudPrompt.schema)}}}"#), (.gpt, #""text":{"format":{"type":"json_schema","name":"actions","strict":true,"schema":\#(CloudPrompt.schema)}}}"#)] {
            XCTAssertTrue(CloudAPI(provider: provider, model: try XCTUnwrap(provider.model), key: "k").body(prompt).hasSuffix(tail))
        }
    }

    // MARK: - 新建模板

    private var routines: [Routine] { (try? context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.order)]))) ?? [] }
    private var isListed: Bool { if case .template = logger.phase { true } else { false } }

    /// 说一句 → 列出来 → 存好 → 撤销
    func testCreatesTemplateAfterSaving() async throws {
        try await say("新建推日模版，卧推 5 组 60 公斤 8 次，再加上斜哑铃和侧平举")
        XCTAssertTrue(isListed)
        XCTAssertEqual(logger.draft?.rows.count, 3)
        XCTAssertEqual(logger.draft?.isBuilding, false)
        XCTAssertEqual(routines.count, 2, "没点存好就没写进去")
        XCTAssertEqual(speech.starts, 1, "要确认时不自己接着听")
        try await say("卧推改成4组")
        XCTAssertEqual(logger.draft?.rows.first?.plan.workSets, 4)
        logger.saveDraft()
        XCTAssertNil(logger.draft)
        XCTAssertEqual(routines.map(\.name), ["练胸日", "练背日", "推日"])
        guard case .logged(let note) = logger.phase else { return XCTFail("\(logger.phase)") }
        XCTAssertEqual(note.text, "推日 · 存好了，3 个动作")
        XCTAssertEqual(started, ["其他"], "换到训练页")
        logger.undo()
        XCTAssertEqual(routines.count, 2)
        XCTAssertTrue(isIdle)
    }

    /// 先建空的，一个一个加，说「好了」到确认，再说「存好」
    func testCreatesTemplateStepByStep() async throws {
        try await say("新建练腿模版")
        XCTAssertEqual(logger.draft?.isBuilding, true)
        for (n, said) in ["加深蹲", "加腿举 4 组"].enumerated() {
            await waitUntil { isListening }
            speech.results = [said]
            speech.onEvent?(.text(said))
            await waitUntil { logger.draft?.rows.count == n + 1 && isListed }
        }
        XCTAssertEqual(logger.draft?.rows.map(\.plan.workSets), [5, 4])
        await waitUntil { isListening }
        // 没出声：列好的还在，也不会一直听下去
        await waitUntil { isListed }
        XCTAssertEqual(logger.draft?.rows.count, 2)
        try await say("好了")
        XCTAssertEqual(logger.draft?.isBuilding, false)
        XCTAssertEqual(routines.count, 2)
        try await say("存好")
        XCTAssertEqual(routines.last?.name, "练腿")
        XCTAssertEqual(routines.last?.sortedItems.count, 2)
        // 撤销的时间过了，说「撤销」也行
        logger.dismiss()
        try await say("撤销")
        XCTAssertEqual(routines.count, 2)
    }

    func testDiscardsDraft() async throws {
        try await say("新建推日模板，卧推")
        logger.cancel()
        XCTAssertNotNil(logger.draft, "只是不说了，列好的还在")
        try await say("不建了")
        XCTAssertNil(logger.draft)
        XCTAssertTrue(isIdle)
        XCTAssertEqual(routines.count, 2)
    }

    /// 名字撞了：选好之前存不了，原来的不动
    func testSameNameNeedsAnswer() async throws {
        try await say("新建练背日模板，高位下拉")
        XCTAssertEqual(logger.draft?.otherName, "练背日 2")
        logger.saveDraft()
        XCTAssertEqual(routines.count, 2)
        logger.edit { $0.givenName = $0.otherName ?? "" }
        logger.saveDraft()
        XCTAssertEqual(routines.map(\.name), ["练胸日", "练背日", "练背日 2"])
        XCTAssertEqual(routines[1].sortedItems.compactMap { $0.exercise?.seedKey }, ["pull_up"])
    }

    func testEditsTemplateByVoice() async throws {
        try await say("练胸日模版加上侧平举")
        XCTAssertEqual(logger.draft?.changes.count, 1)
        XCTAssertEqual(routines[0].sortedItems.count, 1)
        logger.saveDraft()
        XCTAssertEqual(routines[0].sortedItems.compactMap { $0.exercise?.seedKey }, ["bench_press", "lateral_raise"])
        logger.undo()
        XCTAssertEqual(routines[0].sortedItems.compactMap { $0.exercise?.seedKey }, ["bench_press"])
        // 只说了模板，没说改什么
        try await say("练胸日模板改一下")
        XCTAssertNil(logger.draft)
    }

    /// 长句让云端拆；没同意先问；连不上由本机拆，要说一声
    func testCloudSplitsLongSentences() async throws {
        logger.cloud = { [cloud] in cloud }
        let said = "新建推日模板，卧推5组60公斤8次，侧平举4组"
        let row = #""weight":-1,"unit":"none","perSide":false,"reps":-1,"seconds":-1,"meters":-1"#
        cloud.reply = .success(#"{"name":"","steps":[{"do":"add","exercise":"杠铃卧推","to":"","sets":[{"count":5,"weight":60,"unit":"kg","perSide":false,"reps":8,"seconds":-1,"meters":-1}],"warmups":-1,"rest":-1,"said":"卧推"},{"do":"add","exercise":"哑铃侧平举","to":"","sets":[{"count":4,\#(row)}],"warmups":-1,"rest":-1,"said":"侧平举"}],"unknown":[]}"#)
        try await say(said)
        XCTAssertEqual(logger.consent, .gpt)
        XCTAssertTrue(cloud.requests.isEmpty)
        await logger.allowHome(true)
        XCTAssertEqual(cloud.requests.first?.name, "template")
        XCTAssertEqual(logger.draft?.rows.map(\.plan.workSets), [5, 4])
        XCTAssertEqual(logger.draft?.name, "推日")
        XCTAssertNil(logger.homeNote)
        try await say("加飞鸟")
        XCTAssertEqual(cloud.requests.count, 1, "说一个动作不用联网")
        logger.dismiss()
        cloud.reply = .failure(.offline)
        try await say(said)
        XCTAssertEqual(logger.draft?.rows.map(\.plan.workSets), [5, 4])
        XCTAssertTrue(logger.homeNote?.hasSuffix("这次由本机判断") == true)
    }

    // MARK: - 训练中的读音

    private func workout(_ keys: String...) throws -> Workout {
        let workout = Workout(name: "测试")
        context.insert(workout)
        for key in keys {
            let entry = WorkoutService.add(try XCTUnwrap(context.exercisesByKey()[key], key), to: workout, sets: 3, in: context)
            for set in entry.sortedSets { (set.weightKg, set.reps) = (60, 10) }
        }
        try context.save()
        return workout
    }
    private func log(_ text: String) async -> String { (try? await logger.handle(text).text) ?? "没听懂" }

    func testNearSoundsWhileTraining() async throws {
        logger.assistant = nil
        let workout = try workout("bench_press", "squat")
        for (said, expected) in [("声蹲100公斤5个", "杠铃深蹲 · 100 kg × 5"), ("声蹲再加一组", "杠铃深蹲 · 再加 1 组"), ("加因拉", "传统硬拉 · 加进训练"), ("上次声蹲做了多少", "杠铃深蹲 · 还没有记录")] {
            let result = await log(said)
            XCTAssertEqual(result, expected, said)
            logger.undo()
        }
        XCTAssertEqual(workout.sortedEntries.count, 2)
    }

    /// 放宽读音不能把组记到别处：动作不在训练里、话里还有别的、只是碰巧同音，都照原来的规则记
    func testNearSoundsNeverMoveSets() async throws {
        logger.assistant = nil
        let workout = try workout("bench_press", "squat")
        for (said, expected) in [
            ("因拉100公斤5个", "杠铃卧推 · 100 kg × 5"), ("80公斤8个", "杠铃卧推 · 80 kg × 8"), ("声蹲那边的人说80公斤8个", "杠铃卧推 · 80 kg × 8"), ("我推60公斤8个", "杠铃卧推 · 60 kg × 8"), ("深蹲100公斤5个", "杠铃深蹲 · 100 kg × 5"),
        ] {
            let result = await log(said)
            XCTAssertEqual(result, expected, said)
            logger.undo()
            XCTAssertEqual(workout.sortedEntries.count, 2, said)
        }
    }
}
