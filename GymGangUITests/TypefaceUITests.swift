import XCTest

/// 设置里的字体和字体大小
final class TypefaceUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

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
        shot.name = "type-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 我的 → 设置 → 字体；`字体大小` 和 `字体` 两行进的是同一页
    @MainActor
    private func openPage(_ app: XCUIApplication, row: String) {
        XCTAssertTrue(app.buttons["identity"].waitForExistence(timeout: wait))
        let settings = app.buttons["设置"].firstMatch
        for _ in 0..<6 where !(settings.exists && settings.isHittable) { app.swipeUp() }
        settings.tap()
        let button = self.row(app, row)
        XCTAssertTrue(button.waitForExistence(timeout: wait))
        button.tap()
        XCTAssertTrue(preview(app).waitForExistence(timeout: wait))
    }
    /// 系统把标题和当前的值连着读：中文「字体、默认」，英文「Font, Default」
    @MainActor private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label MATCHES %@", title + "([、,，].*)?")).firstMatch }
    @MainActor private func preview(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["typePreview"].firstMatch }
    @MainActor private func value(_ app: XCUIApplication, _ title: String) -> String { let row = row(app, title); return row.label + (row.value as? String ?? "") }

    /// 选了马上变，回到别的页也变了，重开 App 还在；改回默认就和没设过一样
    @MainActor
    func testChooseKeepAndReset() {
        var app = launch("-tab", "4")
        openPage(app, row: "字体")
        let face = app.buttons["圆体"].firstMatch, size = app.buttons["特大"].firstMatch, follow = app.switches["跟随系统"].firstMatch
        // 上次中途失败时可能留着别的选择
        if !app.buttons["默认"].firstMatch.isSelected { app.buttons["默认"].firstMatch.tap() }
        if follow.value as? String == "0" { follow.switches.firstMatch.tap() }
        let before = preview(app).frame.height
        snap("default")
        face.tap()
        XCTAssertTrue(face.isSelected)
        size.tap()
        XCTAssertTrue(size.isSelected)
        XCTAssertEqual(follow.value as? String, "0", "选了具体一档就不再跟随系统")
        XCTAssertGreaterThan(preview(app).frame.height, before + 6, "预览马上变大")
        snap("rounded-large")
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(row(app, "字体大小").waitForExistence(timeout: wait))
        XCTAssertTrue(value(app, "字体").contains("圆体") && value(app, "字体大小").contains("特大"))
        snap("settings")

        app.terminate()
        app = launch("-tab", "4")
        openPage(app, row: "字体大小")
        XCTAssertTrue(app.buttons["圆体"].firstMatch.isSelected && app.buttons["特大"].firstMatch.isSelected, "重开还在")
        app.buttons["默认"].firstMatch.tap()
        app.switches["跟随系统"].firstMatch.switches.firstMatch.tap()
        XCTAssertTrue(app.buttons["默认"].firstMatch.isSelected)
        XCTAssertEqual(app.switches["跟随系统"].firstMatch.value as? String, "1")
        XCTAssertFalse(app.buttons["特大"].firstMatch.isSelected)
        XCTAssertEqual(preview(app).frame.height, before, accuracy: 0.5, "和没设过一样")
    }

    /// 跟随系统时系统多大就多大，辅助功能大字号也算；选了一档就不管系统
    @MainActor
    func testFollowSystemOrStayFixed() {
        func height(_ system: String, _ size: String) -> CGFloat {
            let app = launch("-screen", "type", "-typeface", "standard", "-typeSize", size, "-UIPreferredContentSizeCategoryName", system)
            XCTAssertTrue(preview(app).waitForExistence(timeout: wait))
            defer { snap("\(system.suffix(4))-\(size)") }
            return preview(app).frame.height
        }
        let normal = "UICTContentSizeCategoryL", huge = "UICTContentSizeCategoryAccessibilityL"
        let standard = height(normal, "system")
        XCTAssertGreaterThan(height(huge, "system"), standard + 20)
        XCTAssertEqual(height(huge, "standard"), standard, accuracy: 0.5)
        XCTAssertLessThan(height(huge, "small"), standard)
    }

    /// 每种字体的最小、最大一档：重量和次数放得下，不压到单位；加一次宽度不变
    @MainActor
    func testBigNumbersInEveryFont() {
        for face in ["standard", "rounded", "serif", "slanted"] {
            for size in ["small", "extraLarge"] {
                let app = launch("-openWorkout", "YES", "-typeface", face, "-typeSize", size), name = "\(face)-\(size)"
                let weight = app.textFields.matching(NSPredicate(format: "label BEGINSWITH '重量'")).firstMatch, reps = app.textFields["次数"].firstMatch, unit = app.buttons["换成磅"].firstMatch
                XCTAssertTrue(weight.waitForExistence(timeout: wait), name)
                weight.tap()
                weight.typeText("227.5")
                app.buttons["收起键盘"].tap()
                reps.tap()
                reps.typeText("100")
                app.buttons["收起键盘"].tap()
                XCTAssertTrue(app.buttons["完成这一组"].waitForExistence(timeout: wait), name)
                XCTAssertEqual(weight.value as? String, "227.5", name)
                XCTAssertEqual(reps.value as? String, "100", name)
                XCTAssertLessThanOrEqual(weight.frame.maxX, unit.frame.minX + 1, "\(name) 重量压到单位")
                XCTAssertLessThanOrEqual(unit.frame.maxX, reps.frame.minX, "\(name) 单位压到次数")
                XCTAssertGreaterThanOrEqual(weight.frame.minX, app.frame.minX + 14, name)
                XCTAssertLessThanOrEqual(reps.frame.maxX, app.frame.maxX - 14 - 8 - 12, "\(name) 次数放不下")
                let width = reps.frame.width
                app.buttons["多 1 次"].firstMatch.tap()
                XCTAssertEqual(reps.value as? String, "101", name)
                XCTAssertEqual(reps.frame.width, width, accuracy: 0.5, "\(name) 数字变了，宽度不变")
                snap("numbers-\(name)")
                app.buttons["完成这一组"].tap()
                XCTAssertTrue(app.buttons["跳过休息"].waitForExistence(timeout: wait), name)
                snap("rest-\(name)")
                app.terminate()
            }
        }
    }
}
