import XCTest

/// 训练中的动作页上换组类型：两下就换好，总组数、重量、次数都不动
final class SetKindUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ args: String..., size: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-openWorkout", "YES"] + (args.contains("-appLanguage") ? [] : ["-appLanguage", "zh"]) + args
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        XCTAssertTrue(args.contains("-free") || app.buttons["setKind"].waitForExistence(timeout: wait))
        return app
    }

    @MainActor
    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 电脑很忙时模拟器会丢掉点击，没反应就再点
    @MainActor
    private func tap(_ button: XCUIElement, until next: XCUIElement, line: UInt = #line) {
        for _ in 0..<4 {
            if button.waitForExistence(timeout: 5) { button.tap() }
            if next.waitForExistence(timeout: wait / 4) { return }
        }
        XCTFail("点了没有反应", line: line)
    }

    @MainActor
    private func title(_ text: String, _ app: XCUIApplication) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "identifier == 'setTitle' AND label == %@", text)).firstMatch }
    @MainActor
    private func kind(_ text: String, _ app: XCUIApplication) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'setKind' AND label == %@", text)).firstMatch }
    @MainActor
    private func starts(_ text: String, _ app: XCUIApplication) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch }

    /// 点按钮，选一个类型
    @MainActor
    private func change(to name: String, _ app: XCUIApplication, line: UInt = #line) {
        let choice = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'setKind'", name)).firstMatch
        tap(app.buttons["setKind"], until: choice, line: line)
        choice.tap()
        XCTAssertTrue(kind(name, app).waitForExistence(timeout: wait), "\(name)，现在是 \(app.buttons["setKind"].label)", line: line)
    }

    /// 自由训练：第一组之前就能把前两组定成热身，一共还是五组；做完的组也能改回来
    @MainActor
    func testWarmupsFromTheStart() {
        let app = launch("-free", "YES")
        let search = app.searchFields.firstMatch, row = app.staticTexts["杠铃卧推"].firstMatch, done = app.buttons["完成这一组"], skip = app.buttons["跳过休息"]
        tap(app.buttons["添加动作"], until: search)
        search.tap()
        search.typeText("杠铃卧推")
        XCTAssertTrue(row.waitForExistence(timeout: wait))
        row.tap()
        XCTAssertTrue(title("第 1 组 共 5 组", app).waitForExistence(timeout: wait))
        XCTAssertTrue(kind("正式组", app).exists)

        let before = starts("第 1 组，", app).label
        change(to: "热身组", app)
        snap("warmup-1")
        XCTAssertTrue(title("第 1 组 共 5 组", app).exists, "总组数不变")
        XCTAssertEqual(app.buttons["加一组"].value as? String, "5 组")
        XCTAssertEqual(starts("第 1 组，热身组，", app).label, before.replacingOccurrences(of: "第 1 组，", with: "第 1 组，热身组，"), "重量和次数不变")

        tap(done, until: skip)
        snap("rest")
        tap(skip, until: done)
        XCTAssertTrue(title("第 2 组 共 5 组", app).waitForExistence(timeout: wait))
        XCTAssertTrue(kind("正式组", app).exists, "下一组还是正式组")
        change(to: "热身组", app)
        snap("warmup-2")
        tap(done, until: skip)
        tap(skip, until: done)
        XCTAssertTrue(title("第 3 组 共 5 组", app).waitForExistence(timeout: wait))
        snap("work")

        // 做完的组点开也能换
        tap(starts("第 2 组，热身组，", app), until: app.buttons["改好了"])
        change(to: "正式组", app)
        tap(app.buttons["改好了"], until: done)
        XCTAssertFalse(starts("第 2 组，热身组，", app).exists)
        XCTAssertTrue(starts("第 1 组，热身组，", app).exists)

        // 减到底：热身也算在里面，做完的不减
        let less = app.buttons["减一组"]
        for _ in 0..<8 where less.isEnabled { less.tap() }
        XCTAssertTrue(app.staticTexts["setTitle"].waitForNonExistence(timeout: wait) || app.buttons["加一组"].value as? String == "2 组")
    }

    /// 四种都能选；「···」里不再有第二个
    @MainActor
    func testEveryKindInOnePlace() {
        let app = launch()
        for name in ["递减组", "力竭组", "热身组", "正式组"] {
            change(to: name, app)
            snap("kind-\(name)")
            XCTAssertTrue(title("第 3 组 共 4 组", app).exists)
        }
        let more = app.buttons["杠铃卧推设置"].firstMatch
        tap(more, until: app.buttons["动作设置"])
        XCTAssertFalse(starts("组类型", app).exists)
        snap("menu")
    }

    /// 英文加最大的字：按钮在屏幕里、点得到，不和小块、「···」叠在一起
    @MainActor
    func testFitsLargestTextInEnglish() {
        let app = launch("-appLanguage", "en", size: "UICTContentSizeCategoryAccessibilityXXXL")
        change(to: "Warm-up set", app)
        snap("en-largest")
        let key = app.buttons["setKind"], cell = starts("Set 1, ", app), window = app.windows.firstMatch.frame
        XCTAssertTrue(key.isHittable)
        XCTAssertGreaterThanOrEqual(key.frame.height, 44)
        XCTAssertTrue(window.contains(key.frame), "\(key.frame)")
        XCTAssertTrue(cell.exists)
        XCTAssertFalse(key.frame.intersects(cell.frame), "\(key.frame) \(cell.frame)")
        XCTAssertFalse(key.frame.intersects(app.staticTexts["setTitle"].frame.insetBy(dx: 0, dy: 4)), "\(key.frame) \(app.staticTexts["setTitle"].frame)")
    }
}
