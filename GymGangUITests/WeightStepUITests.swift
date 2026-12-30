import XCTest

/// 训练中选每次加减多少：点重量 → 选刻度 → 加减 → 换动作再回来还记得 → 恢复默认
final class WeightStepUITests: XCTestCase {
    private let wait: TimeInterval = 40
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ language: String = "zh", _ args: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-openWorkout", "YES", "-unit", "lb", "-appLanguage", language] + args
        app.launch()
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
    }

    @MainActor
    private func snap(_ name: String) {
        // 等面板和键盘停稳
        usleep(700_000)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 点一下，等下一步出现。电脑很忙时模拟器会丢掉点击，没反应就再点
    @MainActor
    private func tap(_ button: XCUIElement, until next: XCUIElement, line: UInt = #line) {
        for again in 0..<4 {
            if again > 0 { print("没反应，第 \(again) 次重试（第 \(line) 行）") }
            if button.waitForExistence(timeout: 5) { button.tap() }
            if next.waitForExistence(timeout: wait / 4) { return }
        }
        XCTFail("点了没有反应", line: line)
    }

    private var weight: XCUIElement { app.textFields.matching(NSPredicate(format: "label BEGINSWITH '重量' OR label BEGINSWITH 'Weight'")).firstMatch }
    /// 加减号中间写着的刻度
    private func step(_ text: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'weightStep' AND label ENDSWITH %@", " " + text)).firstMatch }
    private func number() -> Double { Double(weight.value as? String ?? "") ?? -1 }

    /// 以前跑到一半停下来，可能还留着上次选的
    @MainActor
    private func reset() {
        tap(app.buttons["weightStep"], until: app.buttons["step-10"])
        if app.buttons["resetStep"].exists { app.buttons["resetStep"].tap() } else { app.buttons["关闭"].tap() }
        XCTAssertTrue(app.buttons["step-10"].waitForNonExistence(timeout: wait))
    }

    @MainActor
    func testChooseStepAndComeBack() {
        launch()
        let chips = app.buttons.matching(identifier: "entryChip"), plus = app.buttons["增加 10 lb"], minus = app.buttons["减少 10 lb"], ten = app.buttons["step-10"]
        // 杠铃卧推两边加片，默认就是 10；换到第二个动作（哑铃），默认 5
        reset()
        XCTAssertTrue(step("10").exists)
        tap(chips.element(boundBy: 1), until: step("5"))
        reset()
        XCTAssertTrue(step("5").waitForExistence(timeout: wait))

        // 点重量：能直接输入，也能选刻度
        tap(weight, until: ten)
        weight.typeText("72.5")
        XCTAssertEqual(number(), 72.5)
        snap("panel")
        tap(ten, until: plus)
        XCTAssertTrue(ten.waitForNonExistence(timeout: wait), "选完就收起来")
        plus.tap()
        XCTAssertEqual(number(), 82.5, "不凑整")
        snap("chosen")
        minus.tap()
        minus.tap()
        XCTAssertEqual(number(), 62.5)

        // 换到别的动作再回来
        tap(chips.element(boundBy: 2), until: step("5"))
        tap(chips.element(boundBy: 1), until: step("10"))

        // 点中间的数，同一个面板。自己填一个
        tap(step("10"), until: app.buttons["typeStep"])
        XCTAssertFalse(app.keyboards.firstMatch.exists, "只是选刻度，不用弹键盘")
        snap("panel-only")
        let field = app.textFields["customStep"]
        tap(app.buttons["typeStep"], until: field)
        field.typeText("7.5")
        snap("custom")
        tap(app.buttons["saveStep"], until: step("7.5"))
        app.buttons["增加 7.5 lb"].tap()
        XCTAssertEqual(number(), 70)

        // 一键恢复默认
        tap(step("7.5"), until: app.buttons["resetStep"])
        snap("custom-chosen")
        tap(app.buttons["resetStep"], until: step("5"))
        // 减不到负数
        tap(weight, until: ten)
        weight.typeText("3")
        app.hideKeyboard()
        XCTAssertTrue(ten.waitForNonExistence(timeout: wait))
        app.buttons["减少 5 lb"].tap()
        XCTAssertEqual(number(), 0)
        // 次数的键盘上面没有刻度
        app.textFields["次数"].tap()
        XCTAssertTrue(app.buttons["hideKeyboard"].waitForExistence(timeout: wait))
        XCTAssertFalse(ten.exists)
    }

    /// 英文、大字号、设置里换过字体，刻度面板和休息页各看一眼
    @MainActor
    func testLooks() {
        let normal = "UICTContentSizeCategoryL", large = "UICTContentSizeCategoryAccessibilityXL"
        for (name, language, size, face) in [("en", "en", normal, "standard"), ("en-large", "en", large, "standard"), ("zh-large", "zh", large, "standard"), ("zh-serif", "zh", normal, "serif"), ("en-rounded", "en", normal, "rounded")] {
            launch(language, "-UIPreferredContentSizeCategoryName", size, "-typeface", face, "-typeSize", face == "standard" ? "system" : "extraLarge")
            let ten = app.buttons["step-10"]
            snap("page-\(name)")
            tap(app.buttons["weightStep"], until: ten)
            tap(app.buttons["step-20"], until: step("20"))
            tap(weight, until: ten)
            snap("panel-\(name)")
            for button in [ten, app.buttons["step-45"], app.buttons["typeStep"], app.buttons["resetStep"]] { XCTAssertTrue(button.isHittable, name) }
            tap(app.buttons["typeStep"], until: app.textFields["customStep"])
            app.textFields["customStep"].typeText("12.5")
            snap("custom-\(name)")
            tap(app.buttons["resetStep"], until: step("10"))
            let last = app.buttons["lastDone"]
            tap(app.buttons[language == "zh" ? "完成这一组" : "Complete set"], until: last)
            XCTAssertTrue(last.isHittable, name)
            snap("rest-\(name)")
            app.terminate()
        }
    }
}
