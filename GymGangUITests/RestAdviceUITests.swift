import XCTest

/// 组间休息的「（推荐）」标注，以及训练时的倒计时用的就是推荐值
final class RestAdviceUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

    @MainActor func testChinese() throws { try run(.zh) }
    @MainActor func testEnglishDark() throws { try run(.en, "-appearance", "dark") }

    private struct Words {
        let language: String, squat: String, raise: String, squatRest: String, raiseRest: String, mark: String, byExercise: String
        let title: String, discard: String, confirmDiscard: String, more: String, close: String, start: String, add: String, done: String, resting: String, adjust: String, settings: (String) -> String
        static let zh = Words(language: "zh", squat: "杠铃深蹲", raise: "哑铃侧平举", squatRest: "3 分钟（推荐）", raiseRest: "1:00（推荐）", mark: "（推荐）", byExercise: "按动作推荐",
                              title: "推日，训练时长", discard: "放弃本次训练", confirmDiscard: "放弃训练", more: "换一个练", close: "好", start: "自由训练", add: "添加动作", done: "完成这一组", resting: "跳过休息", adjust: "动作设置", settings: { "\($0)设置" })
        static let en = Words(language: "en", squat: "Barbell Squat", raise: "Dumbbell Lateral Raise", squatRest: "3 min (recommended)", raiseRest: "1:00 (recommended)", mark: "(recommended)", byExercise: "Recommended",
                              title: "Push day, workout time", discard: "Discard workout", confirmDiscard: "Discard workout", more: "Train something else", close: "Done", start: "Free workout", add: "Add exercise", done: "Complete set", resting: "Skip rest", adjust: "Exercise settings", settings: { "\($0) settings" })
    }

    @MainActor
    private func run(_ w: Words, _ extra: String...) throws {
        let app = XCUIApplication()
        func launch(_ args: String...) {
            app.launchArguments = ["-demo", "YES", "-appLanguage", w.language] + extra + args
            app.launch()
        }
        func snap(_ name: String) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "rest-\(name)-\(w.language)"
            shot.lifetime = .keepAlways
            add(shot)
        }
        func reach(_ element: XCUIElement) {
            _ = element.waitForExistence(timeout: 10)
            for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        let marked = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", w.mark))

        // 动作详情：没设过时就停在推荐那一档；改成别的以后，菜单里仍标着推荐
        launch("-screen", "exercise", "-key", "squat")
        let detail = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", w.squatRest, w.squatRest)).firstMatch
        reach(detail)
        snap("detail")
        detail.tap()
        XCTAssertTrue(marked.firstMatch.waitForExistence(timeout: wait))
        snap("menu")
        // 文字最长的一档
        launch("-screen", "exercise", "-key", "front_squat")
        reach(marked.firstMatch)
        snap("detail-long")

        // 设置：默认按动作推荐
        launch("-screen", "settings")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", w.byExercise, w.byExercise)).firstMatch.waitForExistence(timeout: wait))
        snap("settings")

        // 模板编辑：展开一个动作
        launch("-screen", "routine")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", w.language == "zh" ? "上斜哑铃卧推" : "Incline Dumbbell")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait))
        row.tap()
        // 等展开动画停下，不然会点到旧位置
        usleep(1_500_000)
        let rest = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", w.language == "zh" ? "休息" : "Rest")).firstMatch
        reach(rest)
        rest.tap()
        XCTAssertTrue(marked.firstMatch.waitForExistence(timeout: wait))
        snap("routine")

        // 训练：深蹲倒数 3 分钟，侧平举 1 分钟
        for (name, prefix) in [(w.squat, "2:5"), (w.raise, "0:5")] {
            launch("-openWorkout", "YES")
            let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", w.title)).firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: wait))
            title.tap()
            let discard = app.buttons[w.discard]
            reach(discard)
            discard.tap()
            // 英文里两个按钮同名，点没被盖住的那个
            usleep(1_000_000)
            let confirm = app.buttons.matching(NSPredicate(format: "label == %@", w.confirmDiscard))
            try XCTUnwrap(confirm.allElementsBoundByIndex.last { $0.isHittable }).tap()
            XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
            app.buttons[w.more].firstMatch.tap()
            let start = app.buttons[w.start].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: wait))
            start.tap()
            let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if permission.waitForExistence(timeout: 5) { permission.buttons.element(boundBy: 1).tap() }
            let add = app.buttons[w.add].firstMatch, search = app.searchFields.firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: wait))
            add.tap()
            // 电脑很忙时第一下可能没点上
            if !search.waitForExistence(timeout: 8) { add.tap() }
            XCTAssertTrue(search.waitForExistence(timeout: wait))
            search.tap()
            search.typeText(name)
            app.staticTexts[name].firstMatch.tap()
            let settings = app.buttons[w.settings(name)]
            XCTAssertTrue(settings.waitForExistence(timeout: wait))
            if name == w.raise {
                settings.tap()
                app.buttons[w.adjust].tap()
                XCTAssertTrue(app.buttons[w.raiseRest].waitForExistence(timeout: wait))
                snap("training-chips")
                app.navigationBars.buttons[w.close].tap()
                XCTAssertTrue(app.buttons[w.raiseRest].waitForNonExistence(timeout: wait))
            }
            let done = app.buttons[w.done]
            XCTAssertTrue(done.waitForExistence(timeout: wait))
            done.tap()
            XCTAssertTrue(app.buttons[w.resting].waitForExistence(timeout: wait))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", prefix)).firstMatch.waitForExistence(timeout: 20), name)
            snap(name == w.squat ? "countdown-squat" : "countdown-raise")
        }
    }
}
