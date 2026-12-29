import XCTest

/// 从模板开始的训练练完后，问要不要更新模板。演示数据里那次已经都做完了，只差结束
final class TemplateUpdateUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ mode: String, _ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-openWorkout", "YES", "-fromTemplate", mode] + (args.contains("-appLanguage") ? [] : ["-appLanguage", "zh"]) + args
        app.launch()
        return app
    }

    @MainActor
    private func snap(_ name: String) {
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

    /// 结束训练，停在总结页或者问的那一页
    @MainActor
    private func finish(_ app: XCUIApplication, until next: XCUIElement) {
        tap(app.buttons["结束训练"], until: app.buttons["finishWorkout"])
        tap(app.buttons["finishWorkout"], until: next)
    }

    /// 从首页打开「练胸日」，等它的预览出来
    @MainActor
    private func openTemplate(_ app: XCUIApplication) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '练胸日' AND label CONTAINS '个动作'")).firstMatch
        for _ in 0..<4 where !(row.waitForExistence(timeout: 2) && row.isHittable) { app.swipeUp() }
        tap(row, until: app.buttons["开始练胸日"].firstMatch)
    }

    @MainActor
    private func has(_ text: String, in app: XCUIApplication) -> Bool { app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 5) }

    /// 三处不一样，去掉一处再更新 → 模板只改了两处 → 下次从它开始用的是新的
    @MainActor
    func testUpdateTwoOfThree() {
        let app = launch("changed")
        let changes = app.buttons.matching(identifier: "templateChange"), update = app.buttons["updateTemplate"], notice = app.staticTexts["模板已更新 2 处"]
        finish(app, until: update)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '更新模板「练胸日」'")).firstMatch.exists)
        XCTAssertEqual(changes.count, 3)
        XCTAssertEqual((0..<3).map { changes.element(boundBy: $0).label }, ["绳索下压，新加的动作，3 组", "杠铃卧推，组数，从 4 改成 5 组", "上斜哑铃卧推，重量，从 24 改成 26 kg"])
        XCTAssertTrue((0..<3).allSatisfy { changes.element(boundBy: $0).isSelected })
        XCTAssertEqual(update.label, "更新模板")
        snap("ask")
        let first = changes.element(boundBy: 0)
        for _ in 0..<4 where first.isSelected { first.tap() }
        XCTAssertFalse(first.isSelected)
        XCTAssertEqual(update.label, "更新 2 处")
        XCTAssertTrue(update.isHittable)
        snap("ask-two")
        tap(update, until: notice)
        XCTAssertTrue(app.buttons["undoTemplate"].isHittable)
        snap("updated")
        XCTAssertTrue(update.waitForNonExistence(timeout: wait))

        openTemplate(app)
        XCTAssertTrue(has("5 组", in: app))
        XCTAssertTrue(has("26 kg", in: app))
        XCTAssertFalse(app.staticTexts["绳索下压"].exists, "没选的不加")
        snap("template")
        app.buttons["开始练胸日"].firstMatch.tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 5) { permission.buttons.element(boundBy: 1).tap() }
        let title = app.staticTexts["setTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(title.label.contains("5 组"), title.label)
        let chip = app.buttons.matching(identifier: "entryChip").element(boundBy: 1)
        tap(chip, until: app.buttons.matching(NSPredicate(format: "label BEGINSWITH '第 1 组，26'")).firstMatch)
        snap("next-workout")
    }

    /// 照模板练完的直接回首页，不多一步
    @MainActor
    func testSameAsTemplateIsSilent() {
        let app = launch("same")
        finish(app, until: app.staticTexts["todayTitle"])
        XCTAssertFalse(app.buttons["updateTemplate"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["finishWorkout"].waitForNonExistence(timeout: wait))
    }

    /// 点「这次不改」：模板还是原来的样子。也可以说出来
    @MainActor
    func testKeepTemplate() {
        let app = launch("changed", "-noModel", "YES", "-say", "不改")
        let keep = app.buttons["keepTemplate"], home = app.staticTexts["todayTitle"]
        finish(app, until: keep)
        // 说「不改」和点它一样
        tap(app.buttons["templateMic"], until: home)
        XCTAssertTrue(keep.waitForNonExistence(timeout: wait))
        XCTAssertFalse(app.buttons["undoTemplate"].exists)
        openTemplate(app)
        XCTAssertTrue(has("4 组", in: app))
        XCTAssertTrue(has("24 kg", in: app))
        XCTAssertFalse(has("26 kg", in: app))

        app.terminate()
        app.launchArguments.removeAll { ["-say", "不改"].contains($0) }
        app.launch()
        finish(app, until: keep)
        tap(keep, until: home)
        XCTAssertTrue(keep.waitForNonExistence(timeout: wait))
        openTemplate(app)
        XCTAssertTrue(has("24 kg", in: app))
        XCTAssertFalse(app.staticTexts["绳索下压"].exists)
    }

    /// 在手表、锁屏或用语音结束的：打开 App 时在首页补问。往下划掉就是不改，不再问
    @MainActor
    func testAsksOnHomeAfterEndingElsewhere() {
        let app = launch("elsewhere")
        let update = app.buttons["updateTemplate"], home = app.staticTexts["todayTitle"]
        // 刚装完第一次打开偶尔会丢启动参数，首页没有演示数据，再开一次
        if !update.waitForExistence(timeout: wait / 2), app.buttons["官方"].isSelected { app.terminate(); app.launch() }
        XCTAssertTrue(update.waitForExistence(timeout: wait))
        XCTAssertFalse(app.buttons["finishWorkout"].exists)
        snap("ask-home")
        sleep(1)
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '更新模板「练胸日」'")).firstMatch
        title.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(update.waitForNonExistence(timeout: wait))
        XCTAssertTrue(home.exists)
        // 离开再回来，不再问
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(home.waitForExistence(timeout: wait))
        XCTAssertFalse(update.waitForExistence(timeout: 3))
        openTemplate(app)
        XCTAssertTrue(has("24 kg", in: app))
        XCTAssertFalse(app.staticTexts["绳索下压"].exists)
    }

    /// 更新以后撤销，模板改回去
    @MainActor
    func testUndoUpdate() {
        let app = launch("changed", "-appearance", "dark")
        finish(app, until: app.buttons["updateTemplate"])
        snap("ask-dark")
        tap(app.buttons["updateTemplate"], until: app.buttons["undoTemplate"])
        snap("updated-dark")
        app.buttons["undoTemplate"].tap()
        XCTAssertTrue(app.staticTexts["模板改回去了"].waitForExistence(timeout: wait))
        openTemplate(app)
        XCTAssertTrue(has("24 kg", in: app))
        XCTAssertFalse(app.staticTexts["绳索下压"].exists)
    }

    /// 字最大时：列表能滚，两个按钮都按得到；英文也放得下
    @MainActor
    func testLargestTypeInEnglish() {
        let app = launch("changed", "-appLanguage", "en", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        let update = app.buttons["updateTemplate"]
        for _ in 0..<4 where !app.buttons["finishWorkout"].exists { app.buttons["End workout"].firstMatch.tap(); _ = app.buttons["finishWorkout"].waitForExistence(timeout: 8) }
        tap(app.buttons["finishWorkout"], until: update)
        // 刚升起来的那半秒不接点击
        for button in [update, app.buttons["keepTemplate"], app.buttons["templateMic"]] {
            expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: button)
            waitForExpectations(timeout: wait)
        }
        snap("ask-large")
        XCTAssertLessThanOrEqual(update.frame.maxY, app.frame.maxY)
        tap(app.buttons["keepTemplate"], until: app.staticTexts["todayTitle"])
    }
}
