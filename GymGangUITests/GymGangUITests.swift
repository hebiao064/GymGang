import XCTest

/// 用内存里的演示数据跑真实点按流程
final class GymGangUITests: XCTestCase {
    private let wait: TimeInterval = 40

    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch(_ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        // 不受模拟器里上次选的语言影响；要测切换的用例自己传语言或不传
        let language = args.contains("-appLanguage") || args.contains("-keepLanguage") ? [] : ["-appLanguage", "zh"]
        app.launchArguments = ["-demo", "YES"] + language + args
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

    /// 锁屏卡片还在滑进来时点不到，等它停稳。
    /// 刚装完 App 时，系统会先画一遍所有小组件的预览图，十几秒内卡片不刷新；单独跑锁屏测试时，前面要先跑一个别的测试
    @MainActor
    private func tapCard(_ button: XCUIElement) {
        usleep(1_500_000)
        button.tap()
    }

    /// 改重量 → 打勾 → 休息计时 → 完成训练 → 再次开始时带出新重量
    @MainActor
    func testLogSetFinishAndPrefill() {
        let app = launch("-openWorkout", "YES")
        let weights = app.textFields.matching(NSPredicate(format: "label BEGINSWITH '重量'"))
        let third = weights.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: wait))
        third.tap()
        third.typeText("62.5")
        XCTAssertEqual(third.value as? String, "62.5")
        snap("keyboard")
        app.buttons["收起键盘"].tap()

        app.buttons["完成这一组"].firstMatch.tap()
        XCTAssertTrue(app.buttons["跳过"].waitForExistence(timeout: wait))
        snap("rest")
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.buttons["跳过"].waitForNonExistence(timeout: wait))

        app.buttons["完成训练"].tap()
        app.alerts.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["返回首页"].waitForExistence(timeout: wait))
        snap("summary")
        app.buttons["返回首页"].tap()
        XCTAssertTrue(app.buttons["开始自由训练"].waitForExistence(timeout: wait))

        app.buttons["开始"].firstMatch.tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 8) { permission.buttons.element(boundBy: 1).tap() }
        XCTAssertTrue(app.staticTexts["已完成 0 组"].waitForExistence(timeout: wait))
        XCTAssertEqual(weights.element(boundBy: 2).value as? String, "62.5")
    }

    /// 点麦克风 → 听 → 记下 → 撤销，再从锁屏卡片上记一次
    @MainActor
    func testVoiceLogsFromAppAndLockScreen() {
        let app = launch("-openWorkout", "YES", "-say", "每边20公斤做了8个", "-undoSeconds", "12")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let microphone = app.buttons["说一组"]
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已完成'")).firstMatch
        let before = done.label
        microphone.tap()
        XCTAssertTrue(app.buttons["说完了"].waitForExistence(timeout: wait))
        snap("voice-listening")
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 12))
        snap("voice-logged")
        XCTAssertNotEqual(done.label, before)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        XCTAssertEqual(done.label, before)

        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let lockButton = springboard.buttons["说一组"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: wait))
        snap("voice-lock-idle")
        tapCard(lockButton)
        XCTAssertTrue(springboard.buttons["说完了"].waitForExistence(timeout: 10))
        snap("voice-lock-listening")
        let lockUndo = springboard.buttons["撤销"]
        XCTAssertTrue(lockUndo.waitForExistence(timeout: 15))
        snap("voice-lock-logged")
        XCTAssertTrue(lockUndo.waitForNonExistence(timeout: 20), "几秒后不再问")
        XCTAssertTrue(lockButton.exists)
        snap("voice-lock-after")
        app.activate()
        XCTAssertNotEqual(done.label, before)
    }

    /// 训练页开着时说「结束训练」：等几秒，然后换成总结页
    @MainActor
    func testVoiceFinishesWorkout() {
        let app = launch("-openWorkout", "YES", "-say", "结束训练", "-undoSeconds", "5")
        let microphone = app.buttons["说一组"]
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        microphone.tap()
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        usleep(5_500_000)
        XCTAssertTrue(microphone.exists, "撤销后接着练")
        microphone.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(microphone.waitForNonExistence(timeout: 12))
        XCTAssertTrue(app.buttons["分享海报"].waitForExistence(timeout: wait))
        snap("voice-finished")
    }

    /// 锁着屏说「结束训练」，卡片几秒后收起，回到 App 是总结页
    @MainActor
    func testVoiceFinishesFromLockScreen() {
        let app = launch("-openWorkout", "YES", "-say", "结束训练", "-undoSeconds", "5")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertTrue(app.buttons["说一组"].waitForExistence(timeout: wait))
        // 演示训练没有实时活动，先说一次再取消，让卡片出现
        app.buttons["说一组"].tap()
        XCTAssertTrue(app.buttons["撤销"].waitForExistence(timeout: 10))
        app.buttons["撤销"].tap()
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let lockButton = springboard.buttons["说一组"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: wait))
        tapCard(lockButton)
        XCTAssertTrue(springboard.buttons["撤销"].waitForExistence(timeout: 15))
        snap("voice-lock-finish")
        XCTAssertTrue(springboard.buttons["撤销"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(lockButton.waitForNonExistence(timeout: 10), "训练结束后卡片要收起")
        app.activate()
        XCTAssertTrue(app.buttons["分享海报"].waitForExistence(timeout: wait))
    }

    /// 一句话里又记组又改以后的计划：今天的直接记，计划先看改前改后
    @MainActor
    func testVoiceChangesPlanAfterConfirming() {
        let reply = #"{"actions":[{"do":"log","exercise":"","to":"","day":"","sets":[{"weight":-1,"unit":"none","perSide":false,"reps":8,"seconds":-1,"meters":-1}],"number":-1,"note":""},"#
            + #"{"do":"plan.set","exercise":"杠铃卧推","to":"","day":"全部","sets":[],"number":6,"note":""}]}"#
        let app = launch("-openWorkout", "YES", "-say", "做了8个，以后卧推都做6组", "-undoSeconds", "12", "-cloudReply", Data(reply.utf8).base64EncodedString())
        let microphone = app.buttons["说一组"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        let done = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已完成'")).firstMatch
        let before = done.label
        microphone.tap()
        let keep = app.buttons["不改"], change = app.buttons["改计划"], undo = app.buttons["撤销"]
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        usleep(800_000)
        snap("voice-plan-confirm")
        XCTAssertNotEqual(done.label, before)
        keep.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: wait), "计划不改，今天的还能撤销")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        XCTAssertEqual(done.label, before)

        microphone.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        change.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: wait))
        snap("voice-plan-changed")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))

        // 锁屏上只显示摘要，要回 App 确认
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let lockButton = springboard.buttons["说一组"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: wait))
        tapCard(lockButton)
        XCTAssertTrue(springboard.staticTexts["改长期计划：点卡片打开 App 确认"].waitForExistence(timeout: 20) || springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS '打开 App 确认'")).firstMatch.exists)
        snap("voice-plan-lock")
    }

    /// 选 Claude 要先同意，再填 key；没填之前仍由本机判断
    @MainActor
    func testVoiceProviderNeedsConsent() {
        let app = launch("-screen", "voiceProvider", "-voiceConsent.claude", "NO", "-voiceProvider", "onDevice")
        let claude = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Claude'")).firstMatch
        XCTAssertTrue(claude.waitForExistence(timeout: wait))
        snap("voice-provider")
        claude.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: wait))
        snap("voice-provider-consent")
        app.alerts.buttons["取消"].tap()
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)

        app.terminate()
        let chosen = launch("-screen", "voiceProvider", "-voiceConsent.claude", "YES", "-voiceProvider", "claude")
        XCTAssertTrue(chosen.secureTextFields.firstMatch.waitForExistence(timeout: wait))
        XCTAssertFalse(chosen.buttons["保存并测试"].isEnabled)
        snap("voice-provider-claude")
        chosen.swipeUp()
        usleep(800_000)
        snap("voice-provider-models")
    }

    @MainActor
    func testDiscardWorkout() {
        let app = launch("-openWorkout", "YES")
        XCTAssertTrue(app.buttons["完成训练"].waitForExistence(timeout: wait))
        let discard = app.buttons["放弃本次训练"]
        for _ in 0..<12 where !(discard.exists && discard.isHittable) { app.swipeUp() }
        discard.tap()
        let confirm = app.buttons["放弃训练"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait))
        confirm.tap()
        XCTAssertTrue(app.buttons["开始自由训练"].waitForExistence(timeout: wait))
    }

    @MainActor
    func testEditRoutine() {
        let app = launch("-tab", "0")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: wait))
        row.tap()
        XCTAssertTrue(app.navigationBars["编辑计划"].waitForExistence(timeout: wait))
        snap("editor")
        let add = app.buttons["添加动作"]
        for _ in 0..<8 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        let pick = app.staticTexts["俯卧撑"]
        XCTAssertTrue(pick.waitForExistence(timeout: wait))
        pick.tap()
        XCTAssertTrue(app.navigationBars["选择动作"].waitForNonExistence(timeout: wait))
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日' AND label CONTAINS '俯卧撑'")).firstMatch.waitForExistence(timeout: wait))
    }

    @MainActor
    func testExerciseDetail() {
        let app = launch("-tab", "1")
        let row = app.staticTexts["杠铃卧推"]
        XCTAssertTrue(row.waitForExistence(timeout: wait))
        row.tap()
        XCTAssertTrue(app.buttons["图表"].waitForExistence(timeout: wait))
        app.buttons["图表"].tap()
        XCTAssertTrue(app.staticTexts["个人纪录"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts["估算 1RM 趋势（kg）"].exists)
        snap("detail")
    }

    /// 内置计划 → 启用 → 替换正在进行的计划 → 进入新计划
    @MainActor
    func testActivatePlan() {
        let app = launch("-tab", "0")
        let library = app.buttons["内置计划"]
        XCTAssertTrue(library.waitForExistence(timeout: wait))
        library.tap()
        let cover = app.buttons.matching(NSPredicate(format: "label CONTAINS '全身三练'")).firstMatch
        for _ in 0..<8 where !(cover.waitForExistence(timeout: 2) && cover.isHittable) { app.swipeUp() }
        cover.tap()
        let start = app.buttons["启用计划"]
        XCTAssertTrue(start.waitForExistence(timeout: wait))
        snap("plan")
        start.tap()
        let confirm = app.navigationBars["启用计划"].buttons["启用"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait))
        snap("activate")
        confirm.tap()
        XCTAssertTrue(app.alerts.buttons["替换"].waitForExistence(timeout: wait))
        app.alerts.buttons["替换"].tap()
        XCTAssertTrue(app.staticTexts["已跳过"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.navigationBars["全身三练"].exists)
        snap("program")
    }

    /// 搜索食物 → 选中 → 加到早餐 → 出现在当天记录里
    @MainActor
    func testLogFood() {
        let app = launch("-screen", "diet")
        let add = app.buttons["添加食物"].firstMatch
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: wait))
        for _ in 0..<8 where !(add.waitForExistence(timeout: 2) && add.isHittable) { app.swipeUp() }
        add.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: wait))
        search.tap()
        search.typeText("豆浆")
        let pick = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '选择' AND label CONTAINS '豆浆'")).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: wait))
        let name = String(pick.label.dropFirst(2))
        pick.tap()
        let commit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '加到'")).firstMatch
        XCTAssertTrue(commit.waitForExistence(timeout: wait))
        snap("food")
        commit.tap()
        XCTAssertTrue(commit.waitForNonExistence(timeout: wait))
        let logged = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(logged.waitForExistence(timeout: wait))
        snap("logged")
    }

    @MainActor
    func testAddWater() {
        let app = launch("-screen", "water")
        let left = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '还差'")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: wait))
        let before = left.label
        app.buttons["喝了 250 毫升"].tap()
        XCTAssertTrue(app.staticTexts[before].waitForNonExistence(timeout: wait))
        let ml = { (text: String) in Int(text.filter(\.isNumber)) ?? 0 }
        XCTAssertEqual(ml(before) - ml(left.label), 250)
    }

    /// 历史训练存为模板；有训练在进行时再练一次会先提醒
    @MainActor
    func testReuseHistoryWorkout() {
        let app = launch("-screen", "workoutDetail")
        XCTAssertTrue(app.buttons["存为模板"].waitForExistence(timeout: wait))
        app.buttons["存为模板"].tap()
        XCTAssertTrue(app.alerts.buttons["保存"].waitForExistence(timeout: wait))
        app.alerts.buttons["保存"].tap()
        XCTAssertTrue(app.alerts["已存为模板，可以在「训练」页找到"].waitForExistence(timeout: wait))
        app.alerts.buttons["好"].tap()
        app.buttons["再练一次"].tap()
        XCTAssertTrue(app.alerts.buttons["打开当前训练"].waitForExistence(timeout: wait))
    }

    /// 动作示范：自动播放、点按暂停、拖动转角度（不会误触发返回）、双击复位
    @MainActor
    func testMotionGestures() {
        let app = launch("-screen", "exercise", "-key", "bench_press")
        let demo = app.descendants(matching: .any)["杠铃卧推动作示范"].firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: wait))
        func become(_ value: String) {
            let done = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: demo)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: wait), .completed)
        }
        func picture() -> Data { demo.screenshot().pngRepresentation }
        func drag(_ from: CGFloat, _ to: CGFloat) {
            demo.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5)).press(forDuration: 0.05, thenDragTo: demo.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
        }
        become("播放中")
        demo.tap()
        become("已暂停")
        sleep(1)
        let start = picture()
        XCTAssertEqual(start, picture(), "暂停后画面不应该再动")
        drag(0.2, 0.7)
        sleep(1)
        XCTAssertTrue(demo.exists, "右滑转角度时不应该返回上一页")
        let turned = picture()
        XCTAssertNotEqual(start, turned, "拖动后应该换了角度")
        snap("turned")
        demo.doubleTap()
        sleep(1)
        XCTAssertEqual(demo.value as? String, "已暂停", "双击只复位角度，不应该切换播放")
        XCTAssertNotEqual(turned, picture(), "双击后应该转回默认角度")
        demo.tap()
        become("播放中")
        drag(0.2, 0.7)
        snap("turned-playing")
        XCTAssertEqual(demo.value as? String, "播放中")
    }

    /// 训练中点动作图看示范，关掉后回到训练
    @MainActor
    func testDemoDuringWorkout() {
        let app = launch("-openWorkout", "YES")
        let thumb = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '看' AND label ENDSWITH '的动作示范'")).firstMatch
        XCTAssertTrue(thumb.waitForExistence(timeout: wait))
        thumb.tap()
        let demo = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH '动作示范' AND value == '播放中'")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: wait))
        sleep(1)
        snap("demo")
        app.navigationBars.buttons["完成"].tap()
        XCTAssertTrue(demo.waitForNonExistence(timeout: wait))
        XCTAssertTrue(app.buttons["完成训练"].exists)
    }

    /// 设置里切换语言后马上生效，再切回来
    @MainActor
    func testSwitchLanguage() {
        let app = launch("-keepLanguage", "YES", "-tab", "4")
        func choose(_ title: String, settings: String) {
            let row = app.buttons[settings].firstMatch
            // 入口在列表靠下，要滚到能点的位置
            _ = app.cells.firstMatch.waitForExistence(timeout: wait)
            for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            row.tap()
            let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Language'")).firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: wait))
            picker.tap()
            app.buttons[title].firstMatch.tap()
        }
        // 上次中途失败时可能停在英文
        if app.tabBars.buttons["Profile"].waitForExistence(timeout: 5) { choose("简体中文", settings: "Settings") }
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: wait))
        choose("English", settings: "设置")
        XCTAssertTrue(app.tabBars.buttons["History"].waitForExistence(timeout: wait))
        XCTAssertFalse(app.tabBars.buttons["历史"].exists)
        snap("english")
        choose("简体中文", settings: "Settings")
        XCTAssertTrue(app.tabBars.buttons["历史"].waitForExistence(timeout: wait))
    }

    /// 英文界面走一遍：开始训练、打勾、完成
    @MainActor
    func testEnglishWorkout() {
        let app = launch("-appLanguage", "en", "-openWorkout", "YES")
        XCTAssertTrue(app.buttons["Finish workout"].firstMatch.waitForExistence(timeout: wait))
        snap("workout-en")
        let chinese = NSPredicate(format: "label MATCHES '.*[\\u4e00-\\u9fff].*'")
        // 演示数据里用户自己起的名字不翻译
        let own = ["在家练", "居家哑铃"]
        for query in [app.staticTexts, app.buttons] {
            XCTAssertEqual(query.matching(chinese).allElementsBoundByIndex.map(\.label).filter { label in !own.contains { label.contains($0) } }, [])
        }
        app.buttons["Finish workout"].firstMatch.tap()
        app.alerts.buttons["Finish"].tap()
        XCTAssertTrue(app.buttons["Back to home"].waitForExistence(timeout: wait))
        snap("summary-en")
    }
}
