import XCTest

/// 设置里的外观：跟随系统、日间、夜间
final class AppearanceUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }
    @MainActor override func tearDown() { XCUIDevice.shared.appearance = .light }

    @MainActor
    private func launch(_ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-appLanguage", "zh"] + args
        app.launch()
        return app
    }
    @MainActor
    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "look-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 屏幕左边缘中间那一点的亮度：那里只有页面底色
    @MainActor
    private func brightness() -> Double {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return -1 }
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.draw(image, in: CGRect(x: -4, y: -Double(image.height) * 0.6, width: Double(image.width), height: Double(image.height)))
        return pixel[0..<3].reduce(0) { $0 + Double($1) } / 765
    }
    @MainActor
    private func check(isDay: Bool, _ name: String, line: UInt = #line) {
        let end = Date(timeIntervalSinceNow: 10)
        while (brightness() > 0.5) != isDay, Date() < end { usleep(300_000) }
        snap(name)
        let value = brightness()
        if isDay { XCTAssertGreaterThan(value, 0.95, name, line: line) } else { XCTAssertLessThan(value, 0.15, name, line: line) }
    }

    @MainActor private func row(_ app: XCUIApplication) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH '外观'")).firstMatch }
    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        app.dock.buttons["我的"].firstMatch.tap()
        // 上次停在设置里，切回来还在那一页
        if row(app).waitForExistence(timeout: 2) { return }
        XCTAssertTrue(app.buttons["identity"].waitForExistence(timeout: wait))
        let settings = app.buttons["设置"].firstMatch
        for _ in 0..<6 where !(settings.exists && settings.isHittable) { app.swipeUp() }
        settings.tap()
        XCTAssertTrue(row(app).waitForExistence(timeout: wait))
    }
    @MainActor
    private func choose(_ title: String, in app: XCUIApplication) {
        row(app).tap()
        let item = app.buttons[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: wait))
        item.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: wait) || row(app).waitForExistence(timeout: wait))
        XCTAssertTrue((row(app).label + (row(app).value as? String ?? "")).contains(title), title)
    }

    /// 选了马上变，回到训练页也变了；跟随系统时系统一换就跟着换
    @MainActor
    func testSwitchDayNightAndSystem() {
        XCUIDevice.shared.appearance = .light
        let app = launch("-tab", "4")
        openSettings(app)
        for (title, isDay) in [("夜间", false), ("日间", true)] {
            choose(title, in: app)
            check(isDay: isDay, "settings-\(title)")
            app.dock.buttons["训练"].firstMatch.tap()
            check(isDay: isDay, "today-\(title)")
            openSettings(app)
        }
        // 选了日间就不管系统
        XCUIDevice.shared.appearance = .dark
        check(isDay: true, "day-while-system-dark")
        choose("跟随系统", in: app)
        check(isDay: false, "settings-system-dark")
        app.dock.buttons["训练"].firstMatch.tap()
        check(isDay: false, "today-system-dark")
        XCUIDevice.shared.appearance = .light
        check(isDay: true, "today-system-light")
    }

    /// 训练到一半切换：还在这一组，填到一半的重量还在，休息也照样在数
    @MainActor
    func testSwitchDuringWorkout() {
        XCUIDevice.shared.appearance = .light
        let app = launch("-openWorkout", "YES")
        let title = app.staticTexts["setTitle"], weight = app.textFields.matching(NSPredicate(format: "label BEGINSWITH '重量'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        let before = title.label
        check(isDay: true, "workout-day")
        weight.tap()
        weight.typeText("62.5")
        XCUIDevice.shared.appearance = .dark
        check(isDay: false, "workout-night-typing")
        XCTAssertEqual(weight.value as? String, "62.5")
        app.hideKeyboard()
        XCTAssertEqual(title.label, before)
        XCUIDevice.shared.appearance = .light
        check(isDay: true, "workout-day-again")
        XCTAssertEqual(weight.value as? String, "62.5")

        app.buttons["完成这一组"].tap()
        let skip = app.buttons["跳过休息"]
        XCTAssertTrue(skip.waitForExistence(timeout: wait))
        snap("rest-day")
        XCUIDevice.shared.appearance = .dark
        check(isDay: false, "rest-night")
        XCTAssertTrue(skip.exists, "还在休息")
        XCUIDevice.shared.appearance = .light
        check(isDay: true, "rest-day-again")
        skip.tap()
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertNotEqual(title.label, before, "接着下一组")
    }
}
