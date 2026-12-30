import XCTest

/// 自由训练：加动作 → 默认五组 → 加减组 → 做完接着加动作 → 结束
final class FreeWorkoutUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-openWorkout", "YES"] + (args.contains("-appLanguage") ? [] : ["-appLanguage", "zh"]) + args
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

    /// 在动作库里搜一个动作，点它加进训练
    @MainActor
    private func pick(_ name: String, in app: XCUIApplication, from button: XCUIElement) {
        let search = app.searchFields.firstMatch, row = app.staticTexts[name].firstMatch
        tap(button, until: search)
        search.tap()
        search.typeText(name)
        XCTAssertTrue(row.waitForExistence(timeout: wait), name)
        row.tap()
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
    }

    /// 加减组按钮中间写着几组
    @MainActor
    private func count(_ text: String, _ app: XCUIApplication, isEnglish: Bool = false) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", isEnglish ? "Add set" : "加一组", text)).firstMatch
    }

    /// 等「第几组，共几组」变成要的样子
    @MainActor
    private func expect(_ prefix: String, _ app: XCUIApplication, line: UInt = #line) {
        let title = app.staticTexts.matching(NSPredicate(format: "identifier == 'setTitle' AND label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait), "\(prefix)，现在是 \(app.staticTexts["setTitle"].label)", line: line)
    }

    @MainActor
    func testFiveSetsThenAnotherExercise() {
        let app = launch("-free", "YES")
        let done = app.buttons["完成这一组"], skip = app.buttons["跳过休息"], more = app.buttons["加一组"], less = app.buttons["减一组"], add = app.buttons["加动作"], end = app.buttons["结束训练"]
        pick("杠铃卧推", in: app, from: app.buttons["添加动作"])

        // 默认五组；加一组、减一组都在这一页，一次点击就生效
        XCTAssertTrue(count("5 组", app).waitForExistence(timeout: wait))
        snap("five-sets")
        tap(more, until: count("6 组", app))
        tap(less, until: count("5 组", app))
        tap(less, until: count("4 组", app))

        for i in 1...4 {
            expect("第 \(i) 组", app)
            if i < 4 { tap(done, until: skip); tap(skip, until: done) }
        }
        // 平时的节奏是在同一个位置 完成 → 跳过休息。做完最后一组再点一下，不能把训练结束了
        let frame = done.frame, spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        tap(done, until: add)
        XCTAssertTrue(end.exists)
        XCTAssertFalse(skip.exists)
        XCTAssertFalse(app.buttons["finishWorkout"].exists)
        XCTAssertFalse(less.isEnabled, "做完的组不能减")
        snap("all-done")
        spot.tap()
        XCTAssertFalse(app.buttons["finishWorkout"].waitForExistence(timeout: 3))
        let search = app.searchFields.firstMatch
        if !search.exists { tap(add, until: search) }
        search.tap()
        search.typeText("杠铃深蹲")
        let squat = app.staticTexts["杠铃深蹲"].firstMatch
        XCTAssertTrue(squat.waitForExistence(timeout: wait))
        squat.tap()

        // 接着练第二个动作，只做两组就结束
        expect("第 1 组", app)
        XCTAssertTrue(count("5 组", app).exists)
        XCTAssertEqual(app.buttons.matching(identifier: "entryChip").count, 2)
        snap("second")
        tap(done, until: skip)
        tap(skip, until: done)
        expect("第 2 组", app)
        tap(done, until: skip)
        tap(app.buttons["完成训练"], until: app.buttons["finishWorkout"])
        snap("summary")
        tap(app.buttons["finishWorkout"], until: app.staticTexts["todayTitle"])

        // 记录里只有做了的：4 组卧推、2 组深蹲
        tap(app.dock.buttons["我的"].firstMatch, until: app.buttons["identity"])
        let history = app.buttons["allHistory"]
        for _ in 0..<4 where !(history.exists && history.isHittable) { app.swipeUp() }
        history.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '自由训练' AND label CONTAINS '6 组'")).firstMatch
        for _ in 0..<4 where !(row.waitForExistence(timeout: 5) && row.isHittable) { app.swipeUp() }
        row.tap()
        let sets = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '第 [0-9]+ 组.*'"))
        XCTAssertTrue(sets.firstMatch.waitForExistence(timeout: wait))
        snap("record")
        XCTAssertTrue(app.staticTexts["杠铃卧推"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["未完成"].exists)
    }

    /// 从模板开始的训练做完也停着，能加动作，也能结束
    @MainActor
    func testRoutineStopsWhenAllDone() {
        let app = launch()
        let done = app.buttons["完成这一组"], skip = app.buttons["跳过休息"], less = app.buttons["减一组"], end = app.buttons["结束训练"], chips = app.buttons.matching(identifier: "entryChip")
        XCTAssertTrue(done.waitForExistence(timeout: wait))
        // 每个动作减到只剩一组，做掉
        for _ in 0..<12 where !end.exists {
            for _ in 0..<8 where less.exists && less.isEnabled { less.tap() }
            if done.exists { done.tap() }
            if skip.waitForExistence(timeout: 4) { tap(skip, until: done) }
        }
        XCTAssertTrue(end.waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["加动作"].exists)
        XCTAssertFalse(app.buttons["finishWorkout"].exists)
        snap("routine-all-done")
        let count = chips.count
        pick("杠铃深蹲", in: app, from: app.buttons["加动作"])
        expect("第 1 组", app)
        XCTAssertEqual(chips.count, count + 1)
        for _ in 0..<4 where less.isEnabled { less.tap() }
        tap(done, until: end)
        tap(end, until: app.buttons["finishWorkout"])
    }

    /// 说「完成」走到最后一组：和手动一样停着，再说一次也不结束；锁屏上写都做完了
    @MainActor
    func testVoiceAndLockScreenStayOpen() {
        let app = launch("-left", "2", "-say", "完成", "-undoSeconds", "1")
        let mic = app.buttons["说一组"], skip = app.buttons["跳过休息"], end = app.buttons["结束训练"]
        XCTAssertTrue(mic.waitForExistence(timeout: wait))
        tap(mic, until: skip)
        tap(skip, until: app.buttons["完成这一组"])
        tap(mic, until: end)
        XCTAssertTrue(app.buttons["加动作"].exists)
        let hint = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '后面没有动作了'")).firstMatch
        XCTAssertTrue(hint.waitForNonExistence(timeout: 10))
        tap(mic, until: hint)
        snap("voice-all-done")
        XCTAssertFalse(app.buttons["finishWorkout"].waitForExistence(timeout: 4))
        XCTAssertTrue(end.exists)
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let card = XCUIApplication(bundleIdentifier: "com.apple.springboard").descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '都做完了'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: wait))
        usleep(1_500_000)
        snap("lock-all-done")
        app.activate()
        XCTAssertTrue(end.waitForExistence(timeout: wait))
    }

    /// 组很多时上面一排能横着滑，现在这组看得见；英文、大字号各看一眼
    @MainActor
    func testManySets() {
        for (name, args) in [("zh", []), ("en-large", ["-appLanguage", "en", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])] as [(String, [String])] {
            let app = XCUIApplication(), isEnglish = name != "zh"
            app.launchArguments = ["-demo", "YES", "-openWorkout", "YES"] + (args.isEmpty ? ["-appLanguage", "zh"] : args)
            app.launch()
            let more = app.buttons[isEnglish ? "Add set" : "加一组"], full = count(isEnglish ? "12 sets" : "12 组", app, isEnglish: isEnglish)
            XCTAssertTrue(more.waitForExistence(timeout: wait))
            for _ in 0..<16 where !full.exists { more.tap() }
            XCTAssertTrue(full.exists)
            snap("many-\(name)")
            func cell(_ n: Int) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", isEnglish ? "Set \(n)," : "第 \(n) 组，")).firstMatch }
            func isVisible(_ n: Int) -> Bool { cell(n).exists && cell(n).frame.minX >= 0 && cell(n).frame.maxX <= app.frame.maxX }
            XCTAssertTrue(isVisible(3), "加了很多组，现在这组还看得见")
            // 往左滑能看到最后一组；这时再加一组，会滚回现在这组
            for n in [5, 8, 10] where !isVisible(12) { cell(n).swipeLeft() }
            XCTAssertTrue(isVisible(12))
            XCTAssertFalse(isVisible(3))
            tap(more, until: count(isEnglish ? "13 sets" : "13 组", app, isEnglish: isEnglish))
            sleep(1)
            XCTAssertTrue(isVisible(3))
            snap("many-last-\(name)")
            app.terminate()
        }
    }
}
