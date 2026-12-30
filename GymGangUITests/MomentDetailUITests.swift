import XCTest

/// 朋友圈点进一条动态，看得到每个动作每一组。要先在本机运行开发服务器（Server/README.md），没有就跳过
final class MomentDetailUITests: XCTestCase {
    private let wait: TimeInterval = 40
    private static let server = ProcessInfo.processInfo.environment["GYMGANG_SERVER"] ?? "http://localhost:8787"

    override func setUp() { continueAfterFailure = false }

    /// 直接调接口的用户
    private struct Person {
        var token = "", id = ""
        init(_ login: String, name: String) async throws {
            token = try await call("POST", "/v1/auth/dev", ["name": login, "device": "test"])["token"] as? String ?? ""
            id = (try await call("PUT", "/v1/moments/me", ["name": name])["profile"] as? [String: Any])?["id"] as? String ?? ""
        }
        @discardableResult
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: MomentDetailUITests.server + path)!)
            request.httpMethod = method
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(method) \(path) \(String(decoding: data, as: UTF8.self))")
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        func post(_ text: String, _ card: [String: Any]) async throws { try await call("PUT", "/v1/moments/posts/\(UUID().uuidString.lowercased())", ["text": text, "scope": "public", "card": card]) }
    }

    private static let summary: [String: Any] = ["name": "推日", "sets": 17, "seconds": 3720, "volumeKg": 5230, "lift": "杠铃卧推", "liftKey": "bench_press", "equipment": "barbell", "mode": "weightReps", "weightKg": 80, "reps": 5, "isPounds": false]
    private static var detailed: [String: Any] {
        func set(_ kg: Double, _ reps: Int, warmup: Bool = false, seconds: Int = 0, meters: Double = 0) -> [String: Any] { ["weightKg": kg, "reps": reps, "durationSeconds": seconds, "distanceMeters": meters, "isWarmup": warmup] }
        func exercise(_ key: String, _ name: String, _ equipment: String, _ mode: String, _ sets: [[String: Any]]) -> [String: Any] { ["key": key, "name": name, "equipment": equipment, "mode": mode, "sets": sets] }
        return summary.merging(["exercises": [
            exercise("bench_press", "杠铃卧推", "barbell", "weightReps", [set(20, 12, warmup: true), set(40, 8, warmup: true), set(60, 10), set(70, 8), set(80, 5)]),
            exercise("incline_db_bench", "上斜哑铃卧推", "dumbbell", "weightReps", [set(26, 10), set(26, 10), set(26, 10)]),
            exercise("", "阿哲自己编的绳索夹胸", "cable", "weightReps", [set(12.5, 15), set(12.5, 15), set(15, 12)]),
            exercise("pull_up", "引体向上", "bodyweight", "bodyweight", [set(0, 10), set(5, 8), set(5, 8)]),
            exercise("plank", "平板支撑", "bodyweight", "duration", [set(0, 0, seconds: 60), set(0, 0, seconds: 45)]),
            exercise("treadmill_run", "跑步机跑步", "cardioMachine", "cardio", [set(0, 0, seconds: 1200, meters: 3200)]),
        ]]) { $1 }
    }

    @MainActor
    private func launch(_ login: String, _ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-server", Self.server, "-devLogin", login, "-moments.tab", "plaza"] + (args.contains("-appLanguage") ? [] : ["-appLanguage", "zh"]) + args
        app.launch()
        return app
    }
    @MainActor
    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "detail-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
    @MainActor
    private func tap(_ button: XCUIElement, until next: XCUIElement, line: UInt = #line) {
        for _ in 0..<4 {
            if button.waitForExistence(timeout: 5) { button.tap() }
            if next.waitForExistence(timeout: wait / 4) { return }
        }
        XCTFail("点了没有反应", line: line)
    }
    @MainActor
    private func exercise(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'momentExercise' AND label CONTAINS %@", name)).firstMatch }

    private func needsServer() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
    }

    /// 朋友的动态：点卡片或文字进详情，看得到每一组；内置动作能点开，对方自己建的不能。以前的动态只有摘要
    @MainActor
    func testOpenSomeoneElsesWorkout() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        try await other.post("以前发的 \(id)", Self.summary)
        try await other.post("今天很顺 \(id)", Self.detailed)

        let app = launch("me-\(id)", "-tab", "2"), page = app.navigationBars["详情"], bench = exercise(app, "杠铃卧推"), card = app.buttons.matching(identifier: "momentCard").firstMatch
        XCTAssertTrue(app.staticTexts["今天很顺 \(id)"].waitForExistence(timeout: wait))
        XCTAssertFalse(bench.exists, "信息流里没有明细")
        for text in ["推日、17 组、62 分钟", "杠铃卧推 热身 2 组 + 3 组", "阿哲自己编的绳索夹胸 3 组", "跑步机跑步 1 组"] { XCTAssertTrue(card.label.contains(text), "\(text)：\(card.label)") }
        XCTAssertTrue((card.value as? String)?.contains("80 kg × 5") == true, "主项显示本次最重的一组")
        XCTAssertFalse(card.label.contains("26 kg"), "各组明细只在详情里：\(card.label)")
        snap("feed")
        tap(card, until: bench)
        XCTAssertTrue(page.exists)
        for text in ["20 kg × 12", "60 kg × 10", "70 kg × 8", "80 kg × 5", "热身 2 组 + 3 组"] { XCTAssertTrue(bench.label.contains(text), "\(text)：\(bench.label)") }
        XCTAssertTrue(exercise(app, "上斜哑铃卧推").label.contains("26 kg × 10、3 组"), exercise(app, "上斜哑铃卧推").label)
        snap("top")
        let own = exercise(app, "阿哲自己编的绳索夹胸")
        for _ in 0..<4 where !own.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertNotEqual(own.elementType, .button, "对方自己建的动作只看名称")
        own.tap()
        XCTAssertTrue(page.exists)
        snap("middle")
        let run = exercise(app, "跑步机跑步")
        for _ in 0..<4 where !run.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(run.label.contains("20:00 · 3.2 km"), run.label)
        XCTAssertTrue(exercise(app, "引体向上").label.contains("自重 + 5 kg × 8"), exercise(app, "引体向上").label)
        snap("bottom")
        tap(run, until: app.navigationBars.buttons.matching(NSPredicate(format: "label == '详情'")).firstMatch)
        XCTAssertTrue(page.waitForNonExistence(timeout: wait))
        snap("exercise")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(page.waitForExistence(timeout: wait))
        page.buttons.firstMatch.tap()

        // 点文字也能进；以前的动态没有明细，照旧是摘要
        let old = app.staticTexts["以前发的 \(id)"]
        for _ in 0..<4 where !(old.exists && old.isHittable) { app.swipeUp(velocity: .slow) }
        tap(old, until: page)
        XCTAssertTrue(app.staticTexts["以前发的 \(id)"].waitForExistence(timeout: wait))
        XCTAssertFalse(app.descendants(matching: .any)["momentExercise"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["重试"].exists)
        snap("old")
    }

    @MainActor
    func testSavePostAsTemplate() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "推日")
        _ = try await Person("me-\(id)", name: "练腿")
        try await other.post("存模板 \(id)", Self.detailed)
        let app = launch("me-\(id)", "-tab", "2")
        XCTAssertTrue(app.staticTexts["存模板 \(id)"].waitForExistence(timeout: wait))
        let button = app.buttons["momentTemplate"].firstMatch
        for _ in 0..<3 where !button.isHittable { app.swipeUp(velocity: 300) }
        tap(button, until: app.buttons["saveMomentRoutine"])
        XCTAssertFalse(app.navigationBars["详情"].exists)
        app.buttons["saveMomentRoutine"].tap()
        XCTAssertTrue(app.buttons["saveMomentRoutine"].waitForNonExistence(timeout: wait))
        tap(button, until: app.staticTexts.matching(NSPredicate(format: "label CONTAINS '已经存过了'")).firstMatch)
    }

    /// 动作有多有少，卡片都不占满一屏，点哪里都进详情。大字号、小屏也跑这一条看截图
    @MainActor
    func testFeedCards() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        let library = [("squat", "杠铃深蹲", "barbell"), ("bench_press", "杠铃卧推", "barbell"), ("incline_db_bench", "上斜哑铃卧推", "dumbbell"), ("barbell_row", "杠铃划船", "barbell"), ("", "自己编的绳索夹胸", "cable"), ("db_shoulder_press", "坐姿哑铃推举", "dumbbell"),
                       ("pull_up", "引体向上", "bodyweight"), ("bulgarian_split_squat", "保加利亚分腿蹲", "dumbbell"), ("leg_press", "倒蹬", "plateLoaded"), ("rear_delt_fly", "俯身哑铃飞鸟", "dumbbell"), ("plank", "平板支撑", "bodyweight"), ("db_row", "单臂哑铃划船", "dumbbell"), ("deadlift", "传统硬拉", "barbell")]
        func sets(_ n: Int, warmups: Int) -> [[String: Any]] { (0..<(n + warmups)).map { ["weightKg": 60, "reps": 8, "durationSeconds": 0, "distanceMeters": 0, "isWarmup": $0 < warmups] } }
        let counts = [1, 2, 3, 4, 5, 6, 7, 8, 13]
        for n in counts {
            let exercises = library.prefix(n).enumerated().map { i, item in ["key": item.0, "name": item.1, "equipment": item.2, "mode": "weightReps", "sets": sets(3 + i % 3, warmups: i < 2 ? 2 : 0)] as [String: Any] }
            let total = exercises.reduce(0) { $0 + ($1["sets"] as? [Any] ?? []).count }
            try await other.post("\(n) 个动作 \(id)", Self.summary.merging(["sets": total, "lift": "杠铃深蹲", "liftKey": "squat", "exercises": exercises]) { $1 })
        }
        let app = launch("me-\(id)", "-tab", "2", "-moments.tab", "plaza"), screen = app.windows.firstMatch.frame.height
        let isLarge = ProcessInfo.processInfo.environment["GYMGANG_LARGE_TEXT"] != nil
        for n in counts.reversed() {
            let words = app.staticTexts["\(n) 个动作 \(id)"], card = app.buttons.matching(NSPredicate(format: "identifier == 'momentCard' AND label CONTAINS %@", n == 1 ? "杠铃深蹲 热身 2 组 + 3 组" : "\(library[n == 13 ? 11 : n - 1].1) ")).firstMatch
            XCTAssertTrue(words.waitForExistence(timeout: wait) || app.wait(for: .runningForeground, timeout: 1))
            for _ in 0..<12 where !(words.exists && words.frame.minY < screen * 0.32) { app.swipeUp(velocity: 260) }
            XCTAssertTrue(words.exists, "\(n) 个动作")
            if !isLarge, card.exists { XCTAssertLessThan(card.frame.height, screen * 0.52, "\(n) 个动作的卡片太高") }
            if card.exists { XCTAssertLessThanOrEqual(card.frame.maxX, app.windows.firstMatch.frame.width, "\(n) 个动作的点按范围超出了屏幕") }
            sleep(1)
            snap("cards-\(n)")
        }
        // 点格子中间也进详情
        let two = try XCTUnwrap(app.buttons.matching(identifier: "momentCard").allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > screen * 0.13 })   // 滑到标题后面的那张点不到
        tap(two, until: exercise(app, "杠铃深蹲"))
        snap("cards-open")
        app.navigationBars["详情"].buttons.firstMatch.tap()
        // 个人页窄一些
        XCTAssertTrue(app.navigationBars["详情"].waitForNonExistence(timeout: wait))
        // 服务器上还有前几次跑出来的阿哲，要从这次发的动态里找；滑到标题栏后面的头像点了没反应，先往回滑到露出来
        let post = app.descendants(matching: .any).matching(identifier: "moment").containing(NSPredicate(format: "label == %@", "1 个动作 \(id)")).firstMatch
        let author = post.descendants(matching: .any)["看阿哲的朋友圈"].firstMatch
        for _ in 0..<4 where !(author.exists && author.frame.minY > 130) { app.swipeDown(velocity: .slow) }
        author.tap()
        // 个人页整行能点，里面的文字算按钮
        XCTAssertTrue(app.descendants(matching: .any)["13 个动作 \(id)"].firstMatch.waitForExistence(timeout: wait))
        snap("cards-person")
        app.swipeUp()
        snap("cards-person-2")
    }

    /// 轮着做的几个动作在卡片上连着，点进去放在一起；拆到两排、收进「+N」的也看截图。日间、夜间、大字号各一遍
    @MainActor
    func testSupersets() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        let library = [("bench_press", "杠铃卧推", "barbell"), ("incline_db_bench", "上斜哑铃卧推", "dumbbell"), ("db_fly", "哑铃飞鸟", "dumbbell"), ("triceps_pushdown", "绳索下压", "cable"), ("barbell_curl", "杠铃弯举", "barbell"), ("", "自己编的绳索夹胸", "cable"), ("lateral_raise", "哑铃侧平举", "dumbbell"),
                       ("face_pull", "面拉", "cable"), ("plank", "平板支撑", "bodyweight"), ("db_row", "单臂哑铃划船", "dumbbell"), ("deadlift", "传统硬拉", "barbell"), ("squat", "杠铃深蹲", "barbell"), ("pull_up", "引体向上", "bodyweight")]
        let cards: [(name: String, supersets: [Int])] = [("都是", [1, 1]), ("两对", [1, 1, 2, 2]), ("五个", [0, 1, 1, 0, 0]), ("拆成两排", [0, 0, 0, 1, 1, 0, 0, 0]), ("收进去", [0, 0, 0, 0, 1, 1, 2, 2, 0, 0, 0, 0, 0])]
        for (name, supersets) in cards {
            let exercises = zip(library, supersets).enumerated().map { i, item in
                ["key": item.0.0, "name": item.0.1, "equipment": item.0.2, "mode": "weightReps", "superset": item.1, "sets": (0..<(3 + i % 3)).map { ["weightKg": 40 + 5 * $0, "reps": 10, "durationSeconds": 0, "distanceMeters": 0, "isWarmup": i == 0 && $0 == 0] as [String: Any] }] as [String: Any]
            }
            try await other.post("\(name) \(id)", Self.summary.merging(["sets": exercises.reduce(0) { $0 + ($1["sets"] as? [Any] ?? []).count }, "exercises": exercises]) { $1 })
        }
        for (look, args) in [("night", ["-appearance", "dark"]), ("day", ["-appearance", "light"]), ("large", ["-appearance", "dark", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]), ("en", ["-appearance", "light", "-appLanguage", "en"])] {
            let app = XCUIApplication()
            app.launchArguments = ["-demo", "YES", "-server", Self.server, "-devLogin", "me-\(id)", "-tab", "2", "-moments.tab", "plaza"] + (look == "en" ? [] : ["-appLanguage", "zh"]) + args
            app.launch()
            let newest = app.staticTexts["收进去 \(id)"]
            XCTAssertTrue(newest.waitForExistence(timeout: wait))
            sleep(1)
            for i in 0..<5 {
                snap("superset-\(look)-\(i)")
                app.swipeUp(velocity: 500)
                sleep(1)
            }
            guard look != "en" else { continue }
            let height = app.windows.firstMatch.frame.height, card = app.buttons.matching(NSPredicate(format: "identifier == 'momentCard' AND label CONTAINS '超级组，上斜哑铃卧推 4 组和哑铃飞鸟 5 组、绳索下压'")).firstMatch, page = app.navigationBars["详情"], title = app.staticTexts["超级组，上斜哑铃卧推和哑铃飞鸟"]
            // 前面滑到底了，往回找；卡片中间不能压在标题栏或底部标签栏下面
            for _ in 0..<14 where !(card.exists && (height * 0.25...height * 0.7).contains(card.frame.midY)) { if card.exists, card.frame.midY > height * 0.7 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) } }
            tap(card, until: page)
            for _ in 0..<5 where !(title.exists && title.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(title.exists)
            XCTAssertTrue(exercise(app, "上斜哑铃卧推").label.contains("40 kg × 10"), "每组重量照旧")
            sleep(1)
            snap("superset-\(look)-detail")
        }
    }

    /// 卡片标题右边一组一根柱子，不压到字。看截图：普通的、名字很长组数很多的、不用重量的、只有一个动作的、以前发的
    @MainActor
    func testSetBars() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        func exercise(_ key: String, _ name: String, _ equipment: String, _ weights: [Double], warmups: Int = 0, superset: Int = 0, mode: String = "weightReps", seconds: Int = 0) -> [String: Any] {
            ["key": key, "name": name, "equipment": equipment, "mode": mode, "superset": superset, "sets": weights.enumerated().map { ["weightKg": $1, "reps": seconds > 0 ? 0 : 12 - $0, "durationSeconds": seconds, "distanceMeters": 0, "isWarmup": $0 < warmups] as [String: Any] }]
        }
        let push = [exercise("bench_press", "杠铃卧推", "barbell", [20, 40, 60, 70, 80], warmups: 2), exercise("incline_db_bench", "上斜哑铃卧推", "dumbbell", [26, 26, 24]), exercise("db_fly", "哑铃飞鸟", "dumbbell", [12, 12, 10], superset: 1), exercise("triceps_pushdown", "绳索下压", "cable", [25, 25, 22.5], superset: 1), exercise("lateral_raise", "哑铃侧平举", "dumbbell", [8, 8, 8])]
        let more = [exercise("deadlift", "传统硬拉", "barbell", [60, 80, 100, 120, 120], warmups: 2), exercise("squat", "杠铃深蹲", "barbell", [60, 90, 100, 100, 100], warmups: 1)] + push.dropFirst() + [exercise("face_pull", "面拉", "cable", [15, 15, 15, 15]), exercise("db_row", "单臂哑铃划船", "dumbbell", [30, 30, 32, 32])]
        let light = [exercise("pull_up", "引体向上", "bodyweight", [0, 0, 0], superset: 1, mode: "bodyweight"), exercise("plank", "平板支撑", "bodyweight", [0, 0], superset: 1, mode: "duration", seconds: 60)]
        let cards: [(String, String, [[String: Any]])] = [("以前的", "推日", []), ("一个", "只练卧推", [push[0]]), ("自重", "睡前", light), ("放不下", "胸肩三头大容量训练日 第三周 加量冲刺", more), ("很长", "胸肩三头大容量训练日 第三周", more), ("组多", "推日", more), ("普通", "推日", push)]
        for (text, name, exercises) in cards {
            try await other.post("\(text) \(id)", Self.summary.merging(["name": name, "sets": exercises.isEmpty ? 17 : exercises.reduce(0) { $0 + ($1["sets"] as? [Any] ?? []).count }].merging(exercises.isEmpty ? [:] : ["exercises": exercises]) { $1 }) { $1 })
        }
        for look in ["light", "dark"] {
            let app = launch("me-\(id)", "-tab", "2", "-appearance", look)
            XCTAssertTrue(app.staticTexts["普通 \(id)"].waitForExistence(timeout: wait))
            sleep(1)
            for i in 0..<6 {
                snap("bars-\(look)-\(i)")
                app.swipeUp(velocity: 400)
                sleep(1)
            }
        }
    }

    /// 自己练的：两个动作轮着做，总结页连在一起，发出去带着编号，卡片和详情都认得
    @MainActor
    func testPostMySuperset() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), login = "me-\(id)", me = try await Person(login, name: "小满")
        let app = launch(login, "-openWorkout", "YES"), chips = app.buttons.matching(identifier: "entryChip"), skip = app.buttons["跳过休息"], pair = app.buttons["pairEntries"], share = app.buttons["finishAndShare"], title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '超级组，'")).firstMatch
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
        tap(app.buttons["完成这一组"], until: skip)
        chips.element(boundBy: 1).tap()
        skip.tap()
        tap(app.buttons["完成这一组"], until: pair)
        pair.tap()
        XCTAssertTrue(pair.waitForNonExistence(timeout: wait))
        tap(app.buttons["完成训练"], until: share)
        for _ in 0..<4 where !(title.exists && title.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(title.exists, "总结页也连在一起")
        snap("superset-finish")
        share.tap()
        let named = app.alerts["用什么名字发？"]
        if named.waitForExistence(timeout: 3) { named.buttons["用这个名字"].tap() }
        var post: [String: Any]?
        for _ in 0..<20 where post == nil {
            try await Task.sleep(for: .seconds(1))
            post = (try await me.call("GET", "/v1/moments/feed?tab=friends")["posts"] as? [[String: Any]])?.first
        }
        let moves = try XCTUnwrap((post?["card"] as? [String: Any])?["moves"] as? [[String: Any]])
        XCTAssertEqual(moves.compactMap { $0["superset"] as? Int }, [1, 1])
        tap(app.dock.buttons["朋友圈"].firstMatch, until: app.buttons.matching(NSPredicate(format: "identifier == 'momentCard' AND label CONTAINS '超级组，'")).firstMatch)
        snap("superset-mine")
    }

    /// 自己发的：说明会带上什么，发出去的只有做完的组，点进去看得到
    @MainActor
    func testPostMyWorkout() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), login = "me-\(id)", me = try await Person(login, name: "小满"), words = "练完了 \(id)"
        var app = launch(login, "-screen", "compose")
        let text = app.descendants(matching: .any)["composeText"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts["点开能看到每组的重量和次数"].exists)
        text.tap()
        text.typeText(words)
        snap("compose")
        app.buttons["publish"].tap()
        var post: [String: Any]?
        for _ in 0..<20 where post == nil {
            try await Task.sleep(for: .seconds(1))
            post = (try await me.call("GET", "/v1/moments/feed?tab=friends")["posts"] as? [[String: Any]])?.first { $0["text"] as? String == words }
        }
        let postID = try XCTUnwrap(post?["id"] as? String), brief = try XCTUnwrap(post?["card"] as? [String: Any])
        XCTAssertNil(brief["exercises"])
        XCTAssertEqual(brief["hasExercises"] as? Bool, true)
        let full = try await me.call("GET", "/v1/moments/posts/\(postID)")["card"] as? [String: Any], exercises = full?["exercises"] as? [[String: Any]] ?? []
        XCTAssertFalse(exercises.isEmpty)
        XCTAssertEqual(exercises.reduce(0) { $0 + (($1["sets"] as? [Any])?.count ?? 0) }, brief["sets"] as? Int)

        app = launch(login, "-tab", "2")
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: wait))
        tap(app.buttons.matching(identifier: "momentCard").firstMatch, until: exercise(app, exercises[0]["name"] as? String ?? ""))
        snap("mine")
    }

    /// 英文和磅，配合模拟器的字号、小屏截图
    @MainActor
    func testEnglishInPounds() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "Alex")
        _ = try await Person("me-\(id)", name: "Sam")
        try await other.post("Felt good \(id)", Self.detailed)
        let app = launch("me-\(id)", "-tab", "2", "-appLanguage", "en", "-unit", "lb"), bench = exercise(app, "Bench Press")
        XCTAssertTrue(app.staticTexts["Felt good \(id)"].waitForExistence(timeout: wait))
        sleep(1)
        snap("en-feed")
        tap(app.buttons.matching(identifier: "momentCard").firstMatch, until: bench)
        XCTAssertTrue(bench.label.contains("135 lb × 10"), bench.label)
        snap("en-top")
        for _ in 0..<2 { app.swipeUp(velocity: .slow) }
        snap("en-middle")
        for _ in 0..<3 { app.swipeUp() }
        snap("en-bottom")
    }
}
