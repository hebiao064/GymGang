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

    /// 点一下，等下一步出现。电脑很忙时模拟器会丢掉点击，没反应就再点；重试了几次会写在日志里
    @MainActor
    private func tap(_ button: XCUIElement, until next: XCUIElement, line: UInt = #line) {
        for again in 0..<4 {
            if again > 0 { print("没反应，第 \(again) 次重试（第 \(line) 行）") }
            if button.waitForExistence(timeout: 5) { button.tap() }
            if next.waitForExistence(timeout: wait / 4) { return }
        }
        XCTFail("点了没有反应", line: line)
    }

    /// 锁屏卡片还在滑进来时点不到，等它停稳。
    /// 刚装完 App 时，系统会先画一遍所有小组件的预览图，十几秒内卡片不刷新；单独跑锁屏测试时，前面要先跑一个别的测试
    @MainActor
    private func tapCard(_ button: XCUIElement) {
        usleep(1_500_000)
        button.tap()
    }

    /// 改重量 → 完成 → 休息 → 结束 → 总结 → 再次开始时带出新重量
    @MainActor
    func testLogSetFinishAndPrefill() {
        let app = launch("-openWorkout", "YES")
        let title = app.staticTexts["setTitle"], weight = app.textFields.matching(NSPredicate(format: "label BEGINSWITH '重量'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(title.label.hasPrefix("第 3 组"), title.label)
        snap("set")
        weight.tap()
        weight.typeText("62.5")
        XCTAssertEqual(weight.value as? String, "62.5")
        snap("keyboard")
        app.hideKeyboard()
        // 加减各按一次，回到原来的重量
        app.buttons["增加 5 kg"].tap()
        XCTAssertEqual(weight.value as? String, "67.5")
        app.buttons["减少 5 kg"].tap()
        XCTAssertEqual(weight.value as? String, "62.5")

        app.buttons["完成这一组"].tap()
        XCTAssertTrue(app.buttons["跳过休息"].waitForExistence(timeout: wait))
        snap("rest")
        app.buttons["跳过休息"].tap()
        XCTAssertTrue(app.buttons["跳过休息"].waitForNonExistence(timeout: wait))
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(title.label.hasPrefix("第 4 组"), title.label)

        app.buttons["完成训练"].tap()
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait))
        snap("summary")
        // 还没练完，回去接着练
        app.buttons["接着练"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        app.buttons["完成训练"].tap()
        app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        snap("done")

        // 模板先看一眼再开始
        let push = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '推日' AND label CONTAINS '个动作'")).firstMatch
        for _ in 0..<4 where !(push.waitForExistence(timeout: 2) && push.isHittable) { app.swipeUp() }
        push.tap()
        XCTAssertTrue(app.buttons["开始推日"].firstMatch.waitForExistence(timeout: wait))
        snap("template")
        app.buttons["开始推日"].firstMatch.tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 5) { permission.buttons.element(boundBy: 1).tap() }
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '第 3 组，62.5'")).firstMatch.waitForExistence(timeout: wait))
    }

    /// 点麦克风 → 听 → 记下 → 撤销，再从锁屏卡片上记一次
    @MainActor
    func testVoiceLogsFromAppAndLockScreen() {
        let app = launch("-openWorkout", "YES", "-say", "每边20公斤做了8个", "-undoSeconds", "12")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let microphone = app.buttons["说一组"]
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        // 每记一组，做完的格子多一个
        let done = app.buttons.matching(NSPredicate(format: "label ENDSWITH '已完成'"))
        let before = done.count
        microphone.tap()
        XCTAssertTrue(app.buttons["确定"].waitForExistence(timeout: wait))
        snap("voice-listening")
        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 12))
        snap("voice-logged")
        XCTAssertTrue(app.buttons["跳过休息"].exists, "记上了就开始休息")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        XCTAssertTrue(app.buttons["跳过休息"].waitForNonExistence(timeout: wait))
        XCTAssertEqual(done.count, before)

        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let lockButton = springboard.buttons["说一组"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: wait))
        snap("voice-lock-idle")
        tapCard(lockButton)
        XCTAssertTrue(springboard.buttons["确定"].waitForExistence(timeout: 10))
        snap("voice-lock-listening")
        let lockUndo = springboard.buttons["撤销"]
        XCTAssertTrue(lockUndo.waitForExistence(timeout: 15))
        snap("voice-lock-logged")
        XCTAssertTrue(lockUndo.waitForNonExistence(timeout: 20), "几秒后不再问")
        XCTAssertTrue(lockButton.exists)
        snap("voice-lock-after")
        app.activate()
        if app.buttons["跳过休息"].waitForExistence(timeout: 5) { app.buttons["跳过休息"].tap() }
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
        XCTAssertEqual(done.count, before + 1)
    }

    /// 说完一组，面板升起来时，「接下来」整块在它上面，不会只露半行字；面板收起来又回到底下
    @MainActor
    func testVoicePanelKeepsNextClear() {
        for (language, words, undo) in [("zh", "80公斤8个，做完了", "撤销"), ("en", "80 kilos 8 reps, done", "Undo")] {
            let app = launch("-openWorkout", "YES", "-appLanguage", language, "-say", words, "-undoSeconds", "5")
            XCTAssertTrue(app.buttons["mic"].firstMatch.waitForExistence(timeout: wait))
            app.buttons["mic"].firstMatch.tap()
            XCTAssertTrue(app.buttons[undo].waitForExistence(timeout: 15), language)
            usleep(600_000)
            snap("voice-next-\(language)")
            let next = app.descendants(matching: .any)["upNext"].firstMatch, panel = app.descendants(matching: .any)["voicePanel"].firstMatch
            XCTAssertTrue(next.exists, language)
            let lifted = next.frame
            XCTAssertLessThanOrEqual(lifted.maxY, panel.frame.minY, "\(language)：面板压在「接下来」上")
            XCTAssertTrue(app.buttons[undo].waitForNonExistence(timeout: 12))
            usleep(600_000)
            snap("voice-next-\(language)-after")
            XCTAssertGreaterThan(next.frame.minY, lifted.minY, language)
        }
    }

    /// 「确定」连点两下只算一下：同一个位置换成「撤销」以后，第二下不能把刚记的撤掉
    @MainActor
    func testDoubleTapOnDoneKeepsTheSet() {
        let app = launch("-openWorkout", "YES", "-say", "卧推每边20公斤做了8个", "-undoSeconds", "10")
        let microphone = app.buttons["说一组"], sure = app.buttons["确定"], undo = app.buttons["撤销"]
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        let done = app.buttons.matching(NSPredicate(format: "label ENDSWITH '已完成'")), before = done.count
        microphone.tap()
        XCTAssertTrue(sure.waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["取消"].exists)
        // 整个对话框会换，直接点屏幕上的这个位置
        let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: sure.frame.midX, dy: sure.frame.midY))
        usleep(500_000)
        spot.doubleTap()
        XCTAssertTrue(undo.waitForExistence(timeout: 12))
        sleep(2)
        XCTAssertTrue(undo.exists, "还没撤掉")
        XCTAssertTrue(app.buttons["跳过休息"].exists, "记上了就开始休息")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        XCTAssertTrue(app.buttons["跳过休息"].waitForNonExistence(timeout: wait))
        XCTAssertEqual(done.count, before, "过一会儿再点就撤销")
    }

    /// 只说重量和次数：数字马上变，不打勾、不休息，能撤销；锁屏上也一样。说了「做完了」才算
    @MainActor
    func testVoiceFillsWithoutTicking() {
        let app = launch("-openWorkout", "YES", "-unit", "lb", "-say", "35磅10个|35磅10个|做完了", "-undoSeconds", "10")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let microphone = app.buttons["说一组"], undo = app.buttons["撤销"], rest = app.buttons["跳过休息"]
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        let done = app.buttons.matching(NSPredicate(format: "label ENDSWITH '已完成'")), before = done.count
        let filled = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '组改成 35 lb × 10'")).firstMatch
        microphone.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 12))
        XCTAssertTrue(filled.exists)
        usleep(700_000)
        snap("voice-fill")
        XCTAssertFalse(rest.exists, "没做完就不休息")
        XCTAssertEqual(done.count, before)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))

        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        usleep(1_500_000)
        XCUIDevice.shared.press(.home)
        let lockButton = springboard.buttons["说一组"], lockUndo = springboard.buttons["撤销"]
        XCTAssertTrue(lockButton.waitForExistence(timeout: wait))
        tapCard(lockButton)
        XCTAssertTrue(lockUndo.waitForExistence(timeout: 15))
        snap("voice-lock-fill")
        XCTAssertTrue(lockUndo.waitForNonExistence(timeout: 20))
        app.activate()
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        XCTAssertFalse(rest.exists)
        XCTAssertEqual(done.count, before)
        microphone.tap()
        XCTAssertTrue(rest.waitForExistence(timeout: 12), "说了做完了才开始休息")
        XCTAssertTrue(undo.waitForNonExistence(timeout: 20))
        rest.tap()   // 休息页盖着各组的格子，跳过了才数得到
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
        XCTAssertEqual(done.count, before + 1)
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
        usleep(500_000)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        usleep(5_500_000)
        XCTAssertTrue(microphone.exists, "撤销后接着练")
        microphone.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertTrue(microphone.waitForNonExistence(timeout: 12))
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait))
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
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait))
    }

    /// 一句话里又记组又改以后的计划：今天的直接记，计划先看改前改后
    @MainActor
    func testVoiceChangesPlanAfterConfirming() {
        let reply = #"{"actions":[{"do":"log","exercise":"","to":"","day":"","sets":[{"weight":-1,"unit":"none","perSide":false,"reps":8,"seconds":-1,"meters":-1}],"number":-1,"note":""},"#
            + #"{"do":"plan.set","exercise":"杠铃卧推","to":"","day":"全部","sets":[],"number":6,"note":""}]}"#
        let app = launch("-openWorkout", "YES", "-say", "做了8个，以后卧推都做6组", "-undoSeconds", "12", "-cloudReply", Data(reply.utf8).base64EncodedString())
        let microphone = app.buttons["说一组"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        let done = app.buttons.matching(NSPredicate(format: "label ENDSWITH '已完成'"))
        let before = done.count
        microphone.tap()
        let keep = app.buttons["不改"], change = app.buttons["改计划"], undo = app.buttons["撤销"]
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        usleep(800_000)
        snap("voice-plan-confirm")
        XCTAssertTrue(app.buttons["跳过休息"].exists, "今天的已经记上")
        keep.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: wait), "计划不改，今天的还能撤销")
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: wait))
        XCTAssertTrue(app.buttons["跳过休息"].waitForNonExistence(timeout: wait))
        XCTAssertEqual(done.count, before)

        microphone.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        // 刚换出来的一瞬间不收点按，免得「确定」连点两下就改了计划
        usleep(500_000)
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
    func testDiscardWorkout() { discard(launch("-openWorkout", "YES")) }

    /// 做过几组再放弃：先问要不要结束，写清楚会删几组；真放弃了，在「记录」里能找回来
    @MainActor
    func testDiscardedWorkoutComesBack() {
        let app = launch("-openWorkout", "YES")
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '推日，训练时长'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        title.tap()
        let discard = app.buttons["放弃本次训练"]
        for _ in 0..<6 where !(discard.waitForExistence(timeout: 2) && discard.isHittable) { app.swipeUp() }
        discard.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '做完的' AND label ENDSWITH '组会删掉'")).firstMatch.waitForExistence(timeout: wait))
        snap("discard-asks")
        app.buttons["结束训练"].firstMatch.tap()
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait), "去总结页结束，不会删掉")
        app.buttons["接着练"].firstMatch.tap()
        self.discard(app)

        tap(app.buttons["训练日历"].firstMatch, until: app.navigationBars["记录"])
        let restore = app.buttons["找回推日"]
        for _ in 0..<4 where !(restore.waitForExistence(timeout: 2) && restore.isHittable) { app.swipeUp() }
        snap("discarded-row")
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: wait))
        snap("discarded-restored")
    }

    /// 放弃演示数据里没练完的那场
    @MainActor
    private func discard(_ app: XCUIApplication, _ name: String = "推日") {
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '\(name)，训练时长'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        title.tap()
        XCTAssertTrue(app.navigationBars["更多"].waitForExistence(timeout: wait))
        let discard = app.buttons["放弃本次训练"]
        for _ in 0..<6 where !(discard.waitForExistence(timeout: 2) && discard.isHittable) { app.swipeUp() }
        snap("more")
        discard.tap()
        let confirm = app.buttons["放弃训练"]
        XCTAssertTrue(confirm.waitForExistence(timeout: wait))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["继续：\(name)"].waitForNonExistence(timeout: wait))
    }

    /// 不按顺序练：点一下换动作，两个动作各做一组后可以轮着做
    @MainActor
    func testSwitchAndAlternateExercises() {
        let app = launch("-openWorkout", "YES")
        let title = app.staticTexts["setTitle"], chips = app.buttons.matching(identifier: "entryChip"), pair = app.buttons["pairEntries"], skip = app.buttons["跳过休息"]
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        let first = chips.element(boundBy: 0), second = chips.element(boundBy: 1)
        XCTAssertTrue(first.isSelected)
        // 卧推做一组，休息时直接点第二个动作
        app.buttons["完成这一组"].tap()
        XCTAssertTrue(skip.waitForExistence(timeout: wait))
        XCTAssertFalse(pair.exists, "只做了一个动作，还谈不上轮着做")
        second.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isSelected == YES"), evaluatedWith: second)], timeout: wait), .completed)
        snap("switched-resting")
        skip.tap()
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(second.isSelected)
        XCTAssertTrue(title.label.hasPrefix("第 1 组"), title.label)
        snap("switched")
        app.buttons["完成这一组"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: wait))
        snap("offer")
        pair.tap()
        XCTAssertTrue(pair.waitForNonExistence(timeout: wait))
        snap("paired")
        // 之后自动轮到另一个
        skip.tap()
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        XCTAssertTrue(first.isSelected)
        app.buttons["完成这一组"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isSelected == YES"), evaluatedWith: second)], timeout: wait), .completed)
        snap("alternated")
    }

    /// 点完成以后不弹提示、不问要不要改。要改就点打了勾的那一组：休息时、接着做时、换了动作以后都点得到
    @MainActor
    func testFixSetWithoutPrompt() {
        let app = launch("-openWorkout", "YES")
        let done = app.buttons["完成这一组"], skip = app.buttons["跳过休息"], save = app.buttons["改好了"], less = app.buttons["减一组"], last = app.buttons["lastDone"]
        let chips = app.buttons.matching(identifier: "entryChip"), first = chips.element(boundBy: 0), second = chips.element(boundBy: 1)
        func title(_ prefix: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "identifier == 'setTitle' AND label BEGINSWITH %@", prefix)).firstMatch }
        /// 上面那排打了勾的第几组
        func cell(_ n: Int) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH '第 \(n) 组' AND label ENDSWITH '已完成'")).firstMatch }
        XCTAssertTrue(title("第 3 组").waitForExistence(timeout: wait))

        // 休息页
        tap(done, until: skip)
        expectNoPrompt(app)
        snap("rest")
        tap(last, until: title("第 3 组"))
        app.buttons["增加 5 kg"].tap()
        snap("fix-from-rest")
        tap(save, until: skip)
        XCTAssertTrue(last.label.contains("80"), last.label)

        // 接着做同一个动作
        tap(skip, until: title("第 4 组"))
        expectNoPrompt(app)
        tap(cell(3), until: title("第 3 组"))
        app.buttons["减少 5 kg"].tap()
        tap(save, until: title("第 4 组"))
        XCTAssertTrue(cell(3).label.contains("75"), cell(3).label)

        // 做完这个动作，休息完换下一个。休息时点回来就是刚做完的那组
        for _ in 0..<8 where less.value as? String != "4 组" { less.tap() }
        XCTAssertTrue(title("第 4 组，共 4 组").exists || title("第 4 组 共 4 组").exists)
        tap(done, until: skip)
        expectNoPrompt(app)
        snap("rest-next-exercise")
        tap(first, until: title("第 4 组"))
        tap(save, until: skip)
        XCTAssertTrue(second.isSelected, "接下来做什么没有变")
        tap(skip, until: title("第 1 组"))
        expectNoPrompt(app)
        snap("next-exercise")
        // 已经在做下一个了，点回上一个动作也能改
        tap(first, until: cell(4))
        snap("back-to-done")
        tap(cell(4), until: title("第 4 组"))
        tap(save, until: cell(4))
        tap(second, until: title("第 1 组"))
    }

    /// 整场最后一组做完，也不弹提示，点打了勾的那一组就能改
    @MainActor
    func testFixLastSetWithoutPrompt() {
        let app = launch("-openWorkout", "YES", "-left", "1")
        let end = app.buttons["结束训练"], title = app.staticTexts["setTitle"], save = app.buttons["改好了"]
        tap(app.buttons["完成这一组"], until: end)
        expectNoPrompt(app)
        snap("all-done")
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH '已完成'")).firstMatch, until: title)
        XCTAssertTrue(save.exists)
        tap(save, until: end)
    }

    /// 提示条以前是马上弹出来、停 4 秒
    @MainActor
    private func expectNoPrompt(_ app: XCUIApplication, line: UInt = #line) {
        let prompt = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '记上了'")).firstMatch
        XCTAssertFalse(prompt.waitForExistence(timeout: 1.5), "不该再弹提示", line: line)
    }

    /// 没在训练时按话筒问一句、再说开始
    @MainActor
    func testVoiceOnToday() {
        let app = launch("-tab", "1", "-say", "上次卧推多少")
        let microphone = app.buttons["mic"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        microphone.tap()
        let answer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '卧推' AND label CONTAINS 'kg'")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: wait))
        snap("voice-answer")
    }

    /// 听成「开启连背」也直接开始练背日；拿不准时问一句，自己接着听，说「对」就开始
    @MainActor
    func testVoiceStartsMisheardTemplate() {
        var app = launch("-idle", "YES", "-say", "开启连背")
        let microphone = app.buttons["mic"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        microphone.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == '开启连背'")).firstMatch.waitForExistence(timeout: 10) || app.staticTexts["setTitle"].exists)
        snap("home-misheard")
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '练背日，训练时长'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        usleep(1_500_000)
        snap("home-started")

        app.terminate()
        app = launch("-idle", "YES", "-say", "年背|对")
        XCTAssertTrue(app.buttons["mic"].firstMatch.waitForExistence(timeout: wait))
        app.buttons["mic"].firstMatch.tap()
        XCTAssertTrue(app.buttons["开始练背日"].firstMatch.waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts["开始「练背日」？"].exists)
        snap("home-ask")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '练背日，训练时长'")).firstMatch.waitForExistence(timeout: wait))
    }

    /// 没听懂：写出听成了什么，点下面的一个就开始
    @MainActor
    func testVoiceMissOffersChoices() {
        let app = launch("-idle", "YES", "-noModel", "YES", "-say", "开启背连")
        let microphone = app.buttons["mic"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        microphone.tap()
        let choices = app.buttons.matching(identifier: "voiceChoice")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '没听懂「开启背连」'")).firstMatch.exists)
        XCTAssertTrue((2...3).contains(choices.count))
        usleep(800_000)
        snap("home-choices")
        let back = app.buttons["开始练背日"].firstMatch
        back.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '练背日，训练时长'")).firstMatch.waitForExistence(timeout: wait))
    }

    /// 说一句新建模板 → 看列表 → 存好 → 训练页能看到。没点存好之前不写进去
    @MainActor
    func testVoiceCreatesTemplate() {
        let app = launch("-idle", "YES", "-undoSeconds", "12", "-say", "新建推日模版，卧推5组60公斤8次，再加上斜哑铃和侧平举|卧推改成4组")
        let microphone = app.buttons["mic"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: wait))
        microphone.tap()
        let save = app.buttons["saveDraft"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: wait))
        let bench = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '杠铃卧推' AND label CONTAINS '5 组' AND label CONTAINS '60 kg'")).firstMatch
        XCTAssertTrue(bench.waitForExistence(timeout: 10))
        for name in ["上斜哑铃卧推", "哑铃侧平举"] { XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.exists, name) }
        usleep(800_000)
        snap("template-list")
        // 接着说一句改。底栏的话筒也叫「说话」，这时按不了，要找对话框里的
        app.descendants(matching: .any)["voicePanel"].firstMatch.buttons["说话"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '杠铃卧推' AND label CONTAINS '4 组'")).firstMatch.waitForExistence(timeout: wait))
        // 也能点进编辑页，回来还没有存
        app.buttons["editDraft"].firstMatch.tap()
        let back = app.buttons["改好了"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: wait))
        snap("template-editor")
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: wait))
        XCTAssertTrue(save.waitForExistence(timeout: wait))
        save.tap()
        XCTAssertTrue(app.buttons["撤销"].waitForExistence(timeout: wait))
        let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS '推日' AND label CONTAINS '3 个动作'")).firstMatch
        XCTAssertTrue(app.buttons["撤销"].waitForNonExistence(timeout: 30))
        for _ in 0..<4 where !(tile.waitForExistence(timeout: 5) && tile.isHittable) { app.swipeUp() }
        tile.tap()
        XCTAssertTrue(app.buttons["开始推日"].waitForExistence(timeout: wait))
        usleep(800_000)
        snap("template-saved")
    }

    @MainActor
    func testEditRoutine() {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日' AND label CONTAINS '个动作'")).firstMatch
        for _ in 0..<4 where !(row.waitForExistence(timeout: 2) && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["编辑"].waitForExistence(timeout: wait))
        app.buttons["编辑"].tap()
        XCTAssertTrue(app.navigationBars["编辑模板"].waitForExistence(timeout: wait))
        snap("editor")
        let add = app.buttons["添加动作"]
        for _ in 0..<8 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        let pick = app.staticTexts["俯卧撑"]
        XCTAssertTrue(pick.waitForExistence(timeout: wait))
        // 电脑很忙时，刚滚过去的那一下会被当成停住滚动
        for _ in 0..<3 where app.navigationBars["选择动作"].exists {
            pick.tap()
            _ = app.navigationBars["选择动作"].waitForNonExistence(timeout: 5)
        }
        XCTAssertFalse(app.navigationBars["选择动作"].exists)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日' AND label CONTAINS '6 个动作'")).firstMatch.waitForExistence(timeout: wait))
    }

    /// 编辑页里按住一个动作直接拖：旁边的让位，松手落下。只按不动、点格子、上下滑、「⋯」菜单都照旧
    @MainActor
    func testDragToReorder() {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日' AND label CONTAINS '个动作'")).firstMatch
        func openEditor() {
            for _ in 0..<4 where !(row.waitForExistence(timeout: 2) && row.isHittable) { app.swipeUp() }
            tap(row, until: app.buttons["编辑"])
            tap(app.buttons["编辑"], until: app.navigationBars["编辑模板"])
        }
        let menus = app.buttons.matching(NSPredicate(format: "label ENDSWITH '选项' AND NOT label BEGINSWITH '第 ' AND NOT label BEGINSWITH '热身'"))
        func order() -> [String] { menus.allElementsBoundByIndex.map { ($0.label, $0.frame.minY) }.sorted { $0.1 < $1.1 }.map(\.0) }
        func head(_ name: String) -> XCUICoordinate { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 130, dy: app.buttons[name].frame.midY)) }
        let cell = app.textFields.matching(NSPredicate(format: "label BEGINSWITH '第 1 组，重量'")).firstMatch

        openEditor()
        XCTAssertTrue(cell.waitForExistence(timeout: wait), "第一个动作是展开的")
        let names = order()
        XCTAssertGreaterThan(names.count, 3)

        head(names[0]).press(forDuration: 0.7)
        XCTAssertTrue(cell.waitForExistence(timeout: wait), "按住又松手，不算点了收起")
        XCTAssertEqual(order(), names)

        // 展开的第一个拖到第三个后面。拖起来以后都收成一行，每行七八十高
        head(names[0]).press(forDuration: 0.7, thenDragTo: head(names[0]).withOffset(CGVector(dx: 0, dy: 190)), withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(cell.waitForExistence(timeout: wait), "松手又展开")
        let moved = order()
        XCTAssertEqual(moved.sorted(), names.sorted())
        XCTAssertGreaterThan(moved.firstIndex(of: names[0]) ?? 0, 0, "\(moved)")
        snap("dragged")

        cell.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: wait), "格子照样能点")
        app.buttons["完成"].firstMatch.tap()

        openEditor()
        XCTAssertTrue(cell.waitForExistence(timeout: wait))
        XCTAssertEqual(order(), moved, "顺序存下来了")
        let top = app.buttons[moved[0]].frame.minY
        head(moved[1]).press(forDuration: 0.02, thenDragTo: head(moved[1]).withOffset(CGVector(dx: 0, dy: -200)))
        XCTAssertLessThan(app.buttons[moved[0]].frame.minY, top - 40, "从动作上开始滑，页面照样滚")
        XCTAssertEqual(order(), moved)
        let menu = menus.allElementsBoundByIndex.first(where: \.isHittable)
        menu?.tap()
        XCTAssertTrue(app.buttons["移除动作"].waitForExistence(timeout: wait))
    }

    /// 训练中的「全部动作」用的是系统列表，按住就能拖
    @MainActor
    func testDragInEntriesList() {
        let app = launch("-openWorkout", "YES")
        tap(app.buttons["allEntries"], until: app.navigationBars["全部动作"])
        let top = app.navigationBars["全部动作"].frame.maxY, keys = app.buttons.matching(NSPredicate(format: "label ENDSWITH '设置' AND label != '设置'"))
        /// 从上到下都有谁。每行右边有个「……设置」
        func rows() -> [(name: String, y: CGFloat)] {
            var all: [(name: String, y: CGFloat)] = []
            for key in keys.allElementsBoundByIndex where key.frame.minX > 250 && key.frame.minY > top { all.append((key.label, key.frame.midY)) }
            return all.sorted { $0.y < $1.y }
        }
        let before = rows(), origin = app.coordinate(withNormalizedOffset: .zero)
        XCTAssertGreaterThan(before.count, 2)
        origin.withOffset(CGVector(dx: 130, dy: before[2].y)).press(forDuration: 0.8, thenDragTo: origin.withOffset(CGVector(dx: 130, dy: before[1].y - 20)), withVelocity: .default, thenHoldForDuration: 0.4)
        sleep(1)
        snap("entries-dragged")
        XCTAssertEqual(rows().prefix(3).map(\.name), [before[0].name, before[2].name, before[1].name])
    }

    /// 从模板弹窗里直接开始：训练页盖在弹窗上面。最小化和放弃都要回到首页，不露出弹窗；还有一场没练完时先问；放弃以后不留下东西
    @MainActor
    func testStartOverTemplateSheet() {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日' AND label CONTAINS '个动作'")).firstMatch
        func openTemplate() {
            for _ in 0..<4 where !(row.waitForExistence(timeout: 2) && row.isHittable) { app.swipeUp() }
            tap(row, until: app.buttons["开始拉日"].firstMatch)
        }
        // 演示数据里有一场推日没练完：不能开始，弹窗收起来再问
        openTemplate()
        app.buttons["开始拉日"].firstMatch.tap()
        let running = app.alerts["还有一次训练没结束"]
        XCTAssertTrue(running.waitForExistence(timeout: wait))
        XCTAssertFalse(app.buttons["开始拉日"].exists)
        running.buttons["继续训练"].tap()
        discard(app)

        openTemplate()
        app.buttons["开始拉日"].firstMatch.tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 5) { permission.buttons.element(boundBy: 1).tap() }
        let title = app.staticTexts["setTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        snap("over-sheet")
        // 不最小化，直接放弃：两层一起收走，下次能照常开始，不会说还有一场没结束
        discard(app, "拉日")
        XCTAssertFalse(app.buttons["开始拉日"].exists)
        openTemplate()
        app.buttons["开始拉日"].firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        app.buttons["最小化"].tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        XCTAssertFalse(app.buttons["开始拉日"].exists)
        snap("minimized")
        for _ in 0..<4 where !app.buttons["继续：拉日"].isHittable { app.swipeDown() }
        tap(app.buttons["继续：拉日"], until: title)
        discard(app, "拉日")
        XCTAssertFalse(app.buttons["开始拉日"].exists)
    }

    /// 右上角的加号 → 新建模板 → 每组填不同的重量和次数 → 预览里看得出来 → 开始训练，一组一组带出来
    @MainActor
    func testEachSetHasItsOwnWeight() {
        let app = launch("-openWorkout", "YES")
        // 演示数据里有一场没练完的，先放弃
        discard(app)
        let new = app.buttons["new"], create = app.buttons["新建模板"], editor = app.navigationBars["编辑模板"]
        XCTAssertTrue(new.waitForExistence(timeout: wait))
        let window = app.windows.firstMatch.frame, mic = app.buttons["mic"].firstMatch
        // ＋ 在右上角；话筒在右下角，和五个标签排成一条，一样高
        let tabs = app.dock
        XCTAssertGreaterThan(new.frame.midX, window.midX)
        XCTAssertLessThan(new.frame.maxY, window.height / 4)
        XCTAssertGreaterThanOrEqual(min(new.frame.width, new.frame.height), 44)
        XCTAssertEqual(tabs.frame.midY, mic.frame.midY, accuracy: 1)
        XCTAssertEqual(tabs.frame.height, mic.frame.height, accuracy: 2)
        XCTAssertLessThan(tabs.frame.maxX, mic.frame.minX)
        XCTAssertEqual(tabs.frame.minX - window.minX, window.maxX - mic.frame.maxX, accuracy: 1, "左右一样宽")
        snap("home")
        tap(new, until: create)
        tap(create, until: editor)
        let bench = app.staticTexts["杠铃卧推"].firstMatch
        tap(app.buttons["添加动作"], until: app.navigationBars["选择动作"])
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("杠铃卧推")
        XCTAssertTrue(bench.waitForExistence(timeout: wait))
        for _ in 0..<3 where app.navigationBars["选择动作"].exists {
            bench.tap()
            _ = app.navigationBars["选择动作"].waitForNonExistence(timeout: 5)
        }
        // 直接点哪一格改哪一格，改完「确认」收起键盘
        let first = app.textFields["第 1 组，重量，单位 kg"], sure = app.buttons["hideKeyboard"]
        XCTAssertTrue(first.waitForExistence(timeout: wait))
        // 新加的力量动作默认 5 组，上次练过的重量带出来；没有备注框
        let fifth = app.textFields["第 5 组，重量，单位 kg"]
        XCTAssertTrue(fifth.exists)
        XCTAssertFalse(app.textFields["第 6 组，重量，单位 kg"].exists)
        XCTAssertGreaterThan(Double(fifth.value as? String ?? "") ?? 0, 0)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '备注' OR placeholderValue CONTAINS '备注'")).firstMatch.exists)
        snap("editor-new")
        for i in [5, 4] {
            app.buttons["删掉第 \(i) 组"].tap()
            XCTAssertTrue(app.textFields["第 \(i) 组，重量，单位 kg"].waitForNonExistence(timeout: wait))
        }
        for (i, value) in ["60", "10", "70", "8", "80", "5"].enumerated() {
            let cell = app.textFields["第 \(i / 2 + 1) 组，" + (i % 2 == 0 ? "重量，单位 kg" : "次数")]
            if i == 0 { tap(cell, until: sure) } else { cell.tap() }
            cell.typeText(value)
            XCTAssertEqual(cell.value as? String, value, "点进去整个选中，直接打新的")
            XCTAssertEqual(sure.label, "确认", "每一格都是")
            XCTAssertLessThan(cell.frame.maxY, app.keyboards.firstMatch.frame.minY, "键盘不挡住正在改的那一行")
            if i == 4 {
                app.keyboardKey()
                snap("typing")
                // 卧推两边加片，一下 5 kg，和训练中一样
                app.buttons["加 5"].tap()
                XCTAssertEqual(cell.value as? String, "85")
                app.buttons["减 5"].tap()
                XCTAssertEqual(cell.value as? String, "80")
            }
            // 第一格点「确认」：收起键盘，不跳到别的格，打的数留着
            if i == 0 {
                app.hideKeyboard()
                XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait), "收起键盘")
                XCTAssertEqual(cell.value as? String, value)
            }
        }
        app.hideKeyboard()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: wait), "收起键盘")
        // 加一组照抄上一组，再删掉
        app.buttons["addSet"].tap()
        XCTAssertEqual(app.textFields["第 4 组，重量，单位 kg"].value as? String, "80")
        app.buttons["删掉第 4 组"].tap()
        XCTAssertTrue(app.textFields["第 4 组，重量，单位 kg"].waitForNonExistence(timeout: wait))
        snap("editor-each")
        editor.buttons["完成"].tap()

        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '新模板'")).firstMatch, start = app.buttons["开始新模板"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["new"].firstMatch.waitForExistence(timeout: wait))
        // 今天有计划时，新模板排在屏幕外面，要先滚到它
        for _ in 0..<8 where !(tile.waitForExistence(timeout: 2) && tile.isHittable) { app.swipeUp() }
        XCTAssertTrue(tile.isHittable, "滚到新模板")
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertLessThanOrEqual(tile.frame.maxY, app.buttons["mic"].firstMatch.frame.minY, "拉到底，最后一行在底栏上面")
        snap("home-bottom")
        for _ in 0..<8 where !(tile.exists && tile.isHittable) { app.swipeDown(velocity: 500) }
        tap(tile, until: start)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '60×10 · 70×8 · 80×5 kg'")).firstMatch.exists, "预览里一组一组写")
        snap("preview-each")
        start.tap()
        let permission = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if permission.waitForExistence(timeout: 5) { permission.buttons.element(boundBy: 1).tap() }
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
        for set in ["第 1 组，60", "第 2 组，70", "第 3 组，80"] { XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", set)).firstMatch.exists, set) }
        snap("started-each")
    }

    /// 动作库打开就是全部动作，点一下就进详情
    @MainActor
    func testExerciseDetail() {
        let app = launch("-tab", "1")
        XCTAssertTrue(card(app, "杠铃卧推").waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["全部"].isSelected)
        let chest = app.buttons["胸"], back = app.buttons["背"]
        XCTAssertLessThanOrEqual(chest.frame.maxX, card(app, "杠铃卧推").frame.minX, "部位固定在动作列表左边")
        XCTAssertLessThan(chest.frame.midY, back.frame.midY, "部位从上往下排")
        XCTAssertTrue(app.buttons["libraryEquipment"].isSelected)
        snap("library")
        tap(card(app, "杠铃卧推"), until: app.buttons["图表"])
        app.buttons["图表"].tap()
        XCTAssertTrue(app.staticTexts["个人纪录"].waitForExistence(timeout: wait))
        XCTAssertTrue(app.staticTexts["估算 1RM 趋势（kg）"].exists)
        snap("detail")
    }

    /// 动作库里的一张动作卡片
    @MainActor
    private func card(_ app: XCUIApplication, _ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch }

    /// 动作图自己在动：打开就动，从详情回来、搜索出来的也动；点开、长按照常
    @MainActor
    func testLibraryFiguresMove() {
        let app = launch("-tab", "1"), bench = card(app, "杠铃卧推")
        XCTAssertTrue(bench.waitForExistence(timeout: wait))
        XCTAssertTrue(moves(bench), "打开就动")
        tap(bench, until: app.buttons["图表"])
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(bench.waitForExistence(timeout: wait))
        XCTAssertTrue(moves(bench), "从详情回来接着动")
        let search = app.textFields["librarySearch"]
        search.tap()
        search.typeText("shendun")
        let squat = card(app, "杠铃深蹲")
        XCTAssertTrue(squat.waitForExistence(timeout: wait))
        XCTAssertTrue(moves(squat), "搜索结果也动")
        squat.press(forDuration: 1.2)
        XCTAssertTrue(app.collectionViews.buttons["收藏"].firstMatch.waitForExistence(timeout: wait), "动着也能长按")
        snap("library-menu")
    }

    /// 训练中「加动作」的列表也动，打开搜索框以后也动
    @MainActor
    func testPickerFiguresMove() {
        let app = launch("-openWorkout", "YES", "-free", "YES"), search = app.searchFields.firstMatch, bench = card(app, "杠铃卧推"), squat = card(app, "杠铃深蹲")
        tap(app.buttons["添加动作"], until: search)
        XCTAssertTrue(bench.waitForExistence(timeout: wait))
        XCTAssertTrue(moves(bench))
        snap("picker")
        search.tap()
        search.typeText("杠铃深蹲")
        XCTAssertTrue(bench.waitForNonExistence(timeout: wait))
        XCTAssertTrue(squat.waitForExistence(timeout: wait))
        XCTAssertTrue(moves(squat), "搜索结果也动")
        snap("picker-search")
        squat.tap()
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
    }

    /// 几秒之内看到三个不同的画面：封面图刚贴上那一下不算动
    @MainActor
    private func moves(_ element: XCUIElement) -> Bool {
        var seen: Set<Data> = []
        for _ in 0..<16 where seen.count < 3 {
            seen.insert(element.screenshot().pngRepresentation)
            usleep(300_000)
        }
        return seen.count == 3
    }

    /// 滚到最后一个动作，不被话筒和标签栏挡住；筛选菜单里的索引能跳
    @MainActor
    func testLibraryScrollsToTheEnd() {
        let app = launch("-tab", "1")
        XCTAssertTrue(card(app, "杠铃卧推").waitForExistence(timeout: wait))
        app.buttons["libraryFilter"].tap()
        XCTAssertTrue(app.buttons["跳到其他"].firstMatch.waitForExistence(timeout: wait))
        app.buttons["跳到其他"].firstMatch.tap()
        let last = app.buttons.matching(NSPredicate(format: "label CONTAINS '战绳'")).firstMatch
        for _ in 0..<6 where !last.exists { app.swipeUp() }
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        snap("library-end")
        let cards = app.buttons.matching(NSPredicate(format: "identifier == 'exerciseCard'")).allElementsBoundByIndex.map(\.frame)
        let bottom = cards.map(\.maxY).max() ?? 0
        XCTAssertGreaterThan(cards.count, 0)
        XCTAssertLessThanOrEqual(bottom, app.buttons["mic"].firstMatch.frame.minY, "最后一行在话筒上面")
    }

    /// 换部位、选器械、进详情再回来、搜索再清掉：选的和位置都不变
    @MainActor
    func testLibraryKeepsPlaceAndFilter() {
        let app = launch("-tab", "1")
        XCTAssertTrue(card(app, "杠铃卧推").waitForExistence(timeout: wait))
        tap(app.buttons["背"], until: app.buttons["背阔肌"])
        XCTAssertTrue(app.buttons["背"].isSelected)
        XCTAssertFalse(card(app, "杠铃卧推").exists)
        snap("library-back")
        app.buttons["libraryEquipment"].tap()
        app.buttons["哑铃"].firstMatch.tap()
        XCTAssertTrue(card(app, "哑铃划船").waitForExistence(timeout: wait))
        XCTAssertFalse(card(app, "杠铃划船").exists)
        snap("library-back-dumbbell")
        app.buttons["libraryEquipment"].tap()
        app.buttons["全部器械"].firstMatch.tap()
        XCTAssertTrue(card(app, "杠铃划船").waitForExistence(timeout: wait))

        app.swipeUp()
        sleep(1)
        let shown = app.buttons.matching(identifier: "exerciseCard").allElementsBoundByIndex.first { $0.isHittable && $0.frame.minY > 250 }
        guard let shown else { return XCTFail("没有动作") }
        let name = shown.label, frame = shown.frame, same = app.buttons.matching(NSPredicate(format: "identifier == 'exerciseCard' AND label == %@", name)).firstMatch
        tap(same, until: app.buttons["图表"])
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(same.waitForExistence(timeout: wait))
        sleep(1)
        XCTAssertEqual(same.frame.minY, frame.minY, accuracy: 1, "从详情回来还在原处")
        XCTAssertTrue(app.buttons["背"].isSelected)

        let search = app.textFields["librarySearch"]
        search.tap()
        search.typeText("wotui")
        XCTAssertTrue(card(app, "杠铃卧推").waitForExistence(timeout: wait), "搜索时不管选的部位")
        snap("library-search")
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(same.waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["背"].isSelected)
        sleep(1)
        XCTAssertEqual(same.frame.minY, frame.minY, accuracy: 1, "清掉搜索还在原处")
    }

    /// 长按收藏、常用、搜不到时新建
    @MainActor
    func testLibraryFavoriteRecentAndCreate() {
        let app = launch("-tab", "1")
        XCTAssertTrue(app.buttons["exerciseCard"].firstMatch.waitForExistence(timeout: wait))
        for _ in 0..<4 where !(card(app, "暂停卧推").exists && card(app, "暂停卧推").isHittable) { app.swipeUp(velocity: 300) }
        XCTAssertTrue(card(app, "暂停卧推").isHittable)
        card(app, "暂停卧推").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["收藏"].firstMatch.waitForExistence(timeout: wait))
        app.collectionViews.buttons["收藏"].firstMatch.tap()
        XCTAssertTrue(app.collectionViews.buttons["收藏"].firstMatch.waitForNonExistence(timeout: wait))
        app.buttons["收藏"].firstMatch.tap()
        XCTAssertTrue(card(app, "杠铃卧推").waitForNonExistence(timeout: wait))
        XCTAssertTrue(card(app, "暂停卧推").exists)
        app.buttons["常用"].tap()
        XCTAssertTrue(card(app, "练得最多").waitForExistence(timeout: wait))
        snap("library-recent")

        let search = app.textFields["librarySearch"]
        search.tap()
        search.typeText("qqq")
        let create = app.buttons["新建「qqq」"]
        XCTAssertTrue(create.waitForExistence(timeout: wait))
        snap("library-not-found")
        tap(create, until: app.navigationBars["新建动作"])
        app.navigationBars["新建动作"].buttons["保存"].tap()
        XCTAssertTrue(card(app, "qqq").waitForExistence(timeout: wait))
        XCTAssertTrue(app.buttons["胸"].isSelected, "新建完就在它的部位里")
        XCTAssertTrue(card(app, "qqq").isHittable)
        snap("library-created")
        app.buttons["全部"].tap()
        XCTAssertTrue(card(app, "杠铃卧推").waitForExistence(timeout: wait))
        sleep(1)
        XCTAssertTrue(card(app, "杠铃卧推").isHittable, "只滚过去一次，之后换部位都从头看")
    }

    /// 英文、大字号：不截断、不重叠，靠看截图
    @MainActor
    func testLibraryLooks() {
        for (name, args) in [("en", ["-appLanguage", "en"]), ("large", ["-appLanguage", "zh", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]), ("en-large", ["-appLanguage", "en", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])] {
            let app = XCUIApplication(), english = name.hasPrefix("en")
            app.launchArguments = ["-demo", "YES", "-tab", "1"] + args
            app.launch()
            XCTAssertTrue(app.buttons["exerciseCard"].firstMatch.waitForExistence(timeout: wait))
            sleep(2)
            snap("library-\(name)")
            let legs = app.buttons[english ? "Legs" : "腿"]
            if !legs.isHittable { app.buttons[english ? "All" : "全部"].swipeUp(velocity: 260) }
            legs.tap()
            XCTAssertTrue(app.buttons[english ? "Quads" : "股四头"].waitForExistence(timeout: wait))
            sleep(2)
            snap("library-\(name)-legs")
            if !app.buttons[english ? "Frequent" : "常用"].isHittable { legs.swipeDown() }
            app.buttons[english ? "Frequent" : "常用"].tap()
            sleep(2)
            snap("library-\(name)-recent")
        }
    }

    /// 内置计划 → 启用 → 替换正在进行的计划 → 进入新计划
    @MainActor
    func testActivatePlan() {
        let app = launch()
        let library = app.buttons["官方"]
        for _ in 0..<4 where !(library.waitForExistence(timeout: 2) && library.isHittable) { app.swipeUp() }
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

    /// 历史训练存为模板；有训练在进行时再练一次会先提醒
    @MainActor
    func testReuseHistoryWorkout() {
        let app = launch("-screen", "workoutDetail")
        XCTAssertTrue(app.buttons["存为模板"].waitForExistence(timeout: wait))
        app.buttons["存为模板"].tap()
        XCTAssertTrue(app.alerts.buttons["保存"].waitForExistence(timeout: wait))
        app.alerts.buttons["保存"].tap()
        XCTAssertTrue(app.alerts["已存为模板，在「训练」里能找到"].waitForExistence(timeout: wait))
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

    /// 训练中从动作的菜单看示范，关掉后回到训练
    @MainActor
    func testDemoDuringWorkout() {
        let app = launch("-openWorkout", "YES")
        let thumb = app.buttons.matching(NSPredicate(format: "label == '看动作示范'")).firstMatch
        let settings = app.buttons["杠铃卧推设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: wait))
        settings.tap()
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
            // 入口在最下面，要滚到能点的位置
            _ = app.buttons["identity"].waitForExistence(timeout: wait)
            for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            row.tap()
            let picker = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Language'")).firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: wait))
            picker.tap()
            app.buttons[title].firstMatch.tap()
        }
        // 上次中途失败时可能停在英文
        if app.dock.buttons["Profile"].firstMatch.waitForExistence(timeout: 5) { choose("简体中文", settings: "Settings") }
        XCTAssertTrue(app.dock.buttons["我的"].firstMatch.waitForExistence(timeout: wait))
        choose("English", settings: "设置")
        XCTAssertTrue(app.dock.buttons["Friends"].firstMatch.waitForExistence(timeout: wait))
        XCTAssertFalse(app.dock.buttons["朋友"].firstMatch.exists)
        snap("english")
        choose("简体中文", settings: "Settings")
        XCTAssertTrue(app.dock.buttons["朋友"].firstMatch.waitForExistence(timeout: wait))
    }

    /// 英文界面走一遍：开始训练、打勾、完成
    @MainActor
    func testEnglishWorkout() {
        let app = launch("-appLanguage", "en", "-openWorkout", "YES", "-nickname", "Alex")
        XCTAssertTrue(app.buttons["Finish workout"].firstMatch.waitForExistence(timeout: wait))
        snap("workout-en")
        let chinese = NSPredicate(format: "label MATCHES '.*[\\u4e00-\\u9fff].*'")
        // 演示数据里用户自己起的名字不翻译
        let own = ["在家练", "居家哑铃"]
        for query in [app.staticTexts, app.buttons] {
            XCTAssertEqual(query.matching(chinese).allElementsBoundByIndex.map(\.label).filter { label in !own.contains { label.contains($0) } }, [])
        }
        app.buttons["Finish workout"].firstMatch.tap()
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait))
        snap("summary-en")
        XCTAssertEqual(app.staticTexts.matching(chinese).allElementsBoundByIndex.map(\.label).filter { !own.contains($0) }, [])
        app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        for (index, name) in ["training", "library", "moments", "friends", "me"].enumerated() {
            let tab = app.dock.buttons.element(boundBy: index)
            tab.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "isSelected == YES"), evaluatedWith: tab)], timeout: wait), .completed, name)
            sleep(1)
            snap("\(name)-en")
            let left = app.staticTexts.matching(chinese).allElementsBoundByIndex.map(\.label).filter { label in !own.contains { label.contains($0) } }
            XCTAssertEqual(left, [], name)
        }
    }

    // MARK: 朋友圈，要先在本机运行开发服务器（Server/README.md），没有就跳过

    private static let server = ProcessInfo.processInfo.environment["GYMGANG_SERVER"] ?? "http://localhost:8787"

    /// 直接调接口的另一个用户
    private struct Person {
        var name = "", token = "", id = "", code = ""
        init(_ login: String, name: String) async throws {
            self.name = name
            token = try await call("POST", "/v1/auth/dev", ["name": login, "device": "test"])["token"] as? String ?? ""
            let profile = try await call("PUT", "/v1/moments/me", ["name": name])["profile"] as? [String: Any]
            (id, code) = (profile?["id"] as? String ?? "", profile?["code"] as? String ?? "")
        }
        @discardableResult
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: GymGangUITests.server + path)!)
            request.httpMethod = method
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(method) \(path) \(String(decoding: data, as: UTF8.self))")
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        func post(_ text: String, _ scope: String) async throws { try await call("PUT", "/v1/moments/posts/\(UUID().uuidString.lowercased())", ["text": text, "scope": scope]) }
    }

    /// 「我的」里每一页都能打开、能回来
    @MainActor
    func testOpenProfilePages() {
        let app = launch("-tab", "4")
        XCTAssertTrue(app.buttons["identity"].waitForExistence(timeout: wait))
        for title in ["朋友圈", "杠铃和片", "语音", "身体数据", "月报与年报", "Apple 健康", "间歇计时", "动作视频分析", "账号与备份", "设置"] {
            // 标签栏上也有「朋友圈」，后面没有说明文字
            let format = title == "朋友圈" ? "label BEGINSWITH %@ AND label != %@" : "label == %@ OR label BEGINSWITH %@"
            let row = app.buttons.matching(NSPredicate(format: format, title, title)).firstMatch
            for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }
            row.tap()
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 15), title)
            snap("page-\(title)")
            back.tap()
            XCTAssertTrue(back.waitForNonExistence(timeout: 15), title)
        }
    }

    /// 滚到底时，最后一行停在话筒上面，不被挡住；点进去的页面也一样
    @MainActor
    func testLastRowStaysAboveMic() {
        let app = launch("-tab", "4")
        func atBottom(_ title: String) -> XCUIElement {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch, mic = app.buttons["mic"].firstMatch
            XCTAssertTrue(mic.waitForExistence(timeout: wait))
            for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
            for _ in 0..<2 { app.swipeUp() }
            snap("bottom-\(title)")
            XCTAssertLessThanOrEqual(row.frame.maxY, mic.frame.minY, title)
            return row
        }
        tap(atBottom("设置"), until: app.navigationBars["设置"])
        XCTAssertTrue(atBottom("关于").exists)
        app.dock.buttons["训练"].firstMatch.tap()
        // 官方计划最长，拉到底最后一行也在底栏上面
        app.buttons["官方"].firstMatch.tap()
        XCTAssertTrue(atBottom("怎么选计划").exists)
        for tab in ["动作库", "朋友圈", "朋友"] {
            app.dock.buttons[tab].firstMatch.tap()
            for _ in 0..<3 { app.swipeUp() }
            snap("bottom-\(tab)")
        }
    }

    /// 对方申请 → 接受 → 看得到只给朋友的动态 → 权限 → 写一条选人看的 → 消息
    @MainActor
    func testFriends() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let id = UUID().uuidString.prefix(6).lowercased(), login = "me-\(id)"
        let me = try await Person(login, name: "测试员"), other = try await Person("other-\(id)", name: "小满\(id)")
        try await other.call("PUT", "/v1/moments/friends/\(me.id)")
        try await other.post("只给朋友看 \(id)", "friends")

        let app = launch("-tab", "3", "-server", Self.server, "-devLogin", login, "-moments.tab", "friends")
        XCTAssertTrue(app.buttons["接受"].waitForExistence(timeout: wait))
        snap("friends")
        tap(app.buttons["接受"], until: app.staticTexts["这一周"])
        snap("friends-week")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", other.name)).firstMatch, until: app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "只给朋友看 \(id)")).firstMatch)
        snap("person")
        tap(app.buttons["朋友权限"], until: app.switches["不让 TA 看我的朋友圈"].firstMatch)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '发到广场的，TA 还是能看到'")).firstMatch.exists)
        snap("permissions")

        tap(app.dock.buttons["朋友圈"].firstMatch, until: app.staticTexts["只给朋友看 \(id)"])
        snap("friends-feed")
        app.buttons["compose"].press(forDuration: 1.2)
        let text = app.descendants(matching: .any)["composeText"].firstMatch
        tap(app.buttons["只发文字"], until: text)
        text.tap()
        text.typeText("悄悄话 \(id)")
        let some = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '部分朋友可见'")).firstMatch, pick = app.navigationBars["部分朋友可见"]
        tap(app.buttons["scope"], until: some)
        snap("scope")
        tap(some, until: pick)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", other.name)).firstMatch.tap()
        snap("pick")
        tap(pick.buttons.firstMatch, until: app.navigationBars["谁可以看"])
        tap(app.navigationBars["谁可以看"].buttons.firstMatch, until: app.buttons["scope"])
        snap("compose")
        app.buttons["publish"].tap()
        app.agreeToPost()
        XCTAssertTrue(app.staticTexts["悄悄话 \(id)"].waitForExistence(timeout: wait))

        // 对方看得到，去点个赞、评论一句
        let feed = try await other.call("GET", "/v1/moments/feed?tab=friends"), posts = feed["posts"] as? [[String: Any]] ?? []
        let post = try XCTUnwrap(posts.first { $0["text"] as? String == "悄悄话 \(id)" }?["id"] as? String)
        try await other.call("PUT", "/v1/moments/posts/\(post)/like")
        try await other.call("PUT", "/v1/moments/posts/\(post)/comments/\(UUID().uuidString.lowercased())", ["text": "收到"])
        app.swipeDown()
        let notices = app.buttons["notices"]
        XCTAssertTrue(notices.waitForExistence(timeout: wait))
        tap(notices, until: app.buttons.matching(NSPredicate(format: "label CONTAINS '收到'")).firstMatch)
        snap("notices")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(notices.waitForNonExistence(timeout: wait), "看过就不再提醒")

        // 朋友说过话了，就不能再改成广场
        tap(app.buttons["momentMore"].firstMatch, until: app.buttons["编辑"])
        tap(app.buttons["编辑"].firstMatch, until: app.buttons["scope"])
        let plaza = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '广场' AND label CONTAINS '重新发一条'")).firstMatch
        tap(app.buttons["scope"], until: plaza)
        XCTAssertFalse(plaza.isEnabled)
        snap("scope-locked")
    }

    /// 登录后模板默认给朋友看 → 关掉一个、全部关掉 → 换成朋友的手机：看到、存成自己的、直接开练
    @MainActor
    func testShareRoutines() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let id = UUID().uuidString.prefix(6).lowercased(), login = "sharer-\(id)", friendLogin = "friend-\(id)"
        let me = try await Person(login, name: "阿哲\(id)"), friend = try await Person(friendLogin, name: "小满\(id)"), stranger = try await Person("stranger-\(id)", name: "路人")
        try await me.call("PUT", "/v1/moments/friends/\(friend.id)")
        try await friend.call("POST", "/v1/moments/friends/\(me.id)/accept")
        /// 朋友那边看到的模板名
        func seen(by person: Person, _ expected: Set<String>, line: UInt = #line) async throws {
            var names: Set<String> = []
            for _ in 0..<40 {
                names = Set((try await person.call("GET", "/v1/moments/people/\(me.id)/routines")["routines"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
                if names == expected { return }
                try await Task.sleep(for: .seconds(0.5))
            }
            XCTAssertEqual(names, expected, line: line)
        }

        var app = launch("-server", Self.server, "-devLogin", login)
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        try await seen(by: friend, ["推日", "拉日", "腿日", "居家哑铃"])
        try await seen(by: stranger, [])
        // 单个关掉
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '拉日'")).firstMatch, edit = app.navigationBars.buttons["编辑"], toggle = app.switches["shareRoutine"].firstMatch
        for _ in 0..<4 where !tile.isHittable { app.swipeUp() }
        tap(tile, until: edit)
        tap(edit, until: app.navigationBars["编辑模板"])
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        XCTAssertEqual(toggle.value as? String, "1", "默认给朋友看")
        snap("share-one")
        toggle.switches.firstMatch.tap()
        try await seen(by: friend, ["推日", "腿日", "居家哑铃"])
        tap(app.navigationBars["编辑模板"].buttons["完成"], until: app.staticTexts["仅自己"])
        snap("only-me")
        // 总开关
        app.dock.buttons["我的"].firstMatch.tap()
        let all = app.switches["shareRoutines"].firstMatch
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH '朋友圈' AND label != '朋友圈'")).firstMatch, until: all)
        XCTAssertEqual(all.value as? String, "1")
        snap("share-all")
        all.switches.firstMatch.tap()
        try await seen(by: friend, [])
        all.switches.firstMatch.tap()
        try await seen(by: friend, ["推日", "腿日", "居家哑铃"])
        app.terminate()

        // 朋友的手机
        app = launch("-openWorkout", "YES", "-server", Self.server, "-devLogin", friendLogin)
        // 演示数据里有一场没练完的，先放弃，才能开始新的
        discard(app)
        app.dock.buttons["朋友"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", me.name)).firstMatch, friendTile = app.buttons.matching(NSPredicate(format: "identifier == 'friendRoutine' AND label BEGINSWITH '腿日'")).firstMatch
        XCTAssertTrue(friendTile.waitForExistence(timeout: wait))
        snap("friends-page")
        tap(row, until: app.staticTexts["TA 的模板"])
        snap("friend-profile")
        let save = app.buttons["saveRoutine"], start = app.buttons["startFriendRoutine"]
        tap(friendTile, until: save)
        XCTAssertTrue(app.staticTexts["直接开练"].exists || start.exists)
        app.swipeUp()
        snap("three-buttons")
        // 演示数据里自己也有一样的，会认出来；登录后可能刚把自己的休息换成推荐值，就不一样了，先存一份
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已经放进'")).firstMatch
        if save.label == "存成我的" { tap(save, until: saved) }
        XCTAssertEqual(save.label, "已存成我的")
        tap(save, until: app.alerts.buttons["再存一份"])
        snap("save-again")
        app.alerts.buttons["再存一份"].tap()
        XCTAssertTrue(saved.waitForExistence(timeout: wait))
        snap("saved")
        tap(start, until: app.staticTexts["setTitle"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '深蹲'")).firstMatch.exists)
        snap("started")
    }

    /// 收藏：放进「训练 → 收藏」，朋友改了跟着变，关掉了就拿掉并说明，存成自己的还在；朋友自己建的动作能带过来。官方计划也能收藏
    @MainActor
    func testFavoriteFriendRoutine() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let id = UUID().uuidString.prefix(6).lowercased(), login = "fan-\(id)", routine = UUID().uuidString.lowercased()
        let me = try await Person(login, name: "小满"), friend = try await Person("coach-\(id)", name: "阿哲")
        try await me.call("PUT", "/v1/moments/friends/\(friend.id)")
        try await friend.call("POST", "/v1/moments/friends/\(me.id)/accept")
        let bench: [String: Any] = ["key": "bench_press", "name": "杠铃卧推", "muscle": "chest", "subMuscle": "", "secondary": ["triceps"], "equipment": "barbell", "mode": "weightReps", "sets": 4, "warmupSets": 1, "reps": 6, "weightsKg": [100, 100, 100, 100], "durationSeconds": 0, "distanceMeters": 0, "restSeconds": 180, "superset": 0]
        let own = bench.merging(["key": "", "name": "阿哲的绳索夹胸", "equipment": "cable", "warmupSets": 0, "reps": 15, "weightsKg": [Double](), "restSeconds": 60]) { $1 }
        func share(_ name: String) async throws { try await friend.call("PUT", "/v1/moments/routines/\(routine)", ["name": name, "items": [bench, own]]) }
        try await share("上胸")

        let app = launch("-server", Self.server, "-devLogin", login)
        // 底部标签也叫「我的」
        let mine = app.scrollViews.buttons["我的"].firstMatch, shelf = app.buttons["收藏"].firstMatch, friends = app.scrollViews.buttons["朋友"].firstMatch, favorite = app.buttons["favorite"], close = app.navigationBars.buttons["关闭"]
        func tile(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'friendRoutine' AND label BEGINSWITH %@", name)).firstMatch }
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        shelf.tap()
        snap("favorites-empty")
        tap(friends, until: tile("上胸"))
        XCTAssertTrue(tile("上胸").label.contains("阿哲"), "写明是谁的：\(tile("上胸").label)")
        for _ in 0..<4 where !tile("上胸").isHittable { app.swipeUp() }
        snap("friend-routines")
        tap(tile("上胸"), until: favorite)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '阿哲的绳索夹胸'")).firstMatch.exists)
        favorite.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'favorite' AND label == '已收藏'")).firstMatch.waitForExistence(timeout: wait))
        let save = app.buttons["saveRoutine"]
        XCTAssertEqual(save.label, "存成我的")
        app.swipeUp()
        snap("preview-new")
        tap(save, until: app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '已经放进'")).firstMatch)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: wait))

        // 朋友改了名字，收藏跟着变
        try await share("上胸 新版")
        tap(app.buttons["官方"].firstMatch, until: app.buttons.matching(NSPredicate(format: "label CONTAINS '每周'")).firstMatch)
        let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS '每周'")).firstMatch
        for _ in 0..<4 where !plan.isHittable { app.swipeUp() }
        let star = app.navigationBars.buttons["收藏"]
        tap(plan, until: app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'收藏', '取消收藏'}")).firstMatch)
        // 收藏存在设置里，上一次测试的可能还在
        if app.navigationBars.buttons["取消收藏"].exists { app.navigationBars.buttons["取消收藏"].tap() }
        tap(star, until: app.navigationBars.buttons["取消收藏"])
        app.navigationBars.buttons.firstMatch.tap()
        tap(shelf, until: tile("上胸 新版"))
        XCTAssertTrue(plan.exists, "官方的也在收藏里")
        snap("favorites")

        // 朋友关掉了：拿掉并说明，自己存的还在
        try await friend.call("PUT", "/v1/moments/routines/\(routine)", ["on": false])
        mine.tap()
        let gone = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '已从收藏里拿掉'")).firstMatch
        tap(shelf, until: gone)
        XCTAssertFalse(tile("上胸").exists)
        snap("favorites-gone")
        app.buttons["知道了"].tap()
        XCTAssertTrue(gone.waitForNonExistence(timeout: wait))
        tap(mine, until: app.buttons.matching(NSPredicate(format: "label BEGINSWITH '上胸'")).firstMatch)
        snap("mine")
    }

    /// 「训练 → 朋友」：没登录、没有朋友、朋友没有模板时各说一句话；有了就出现，写明是谁的，点开能直接练；对方删了好友就不见
    @MainActor
    func testFriendShelf() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let id = UUID().uuidString.prefix(6).lowercased(), login = "shelf-\(id)"
        let me = try await Person(login, name: "小满"), friends = [try await Person("a-\(id)", name: "阿哲"), try await Person("b-\(id)", name: "周周")]
        func item(_ key: String, _ name: String, _ equipment: String) -> [String: Any] {
            ["key": key, "name": name, "muscle": "chest", "subMuscle": "", "secondary": [String](), "equipment": equipment, "mode": "weightReps", "sets": 4, "warmupSets": 1, "reps": 6, "weightsKg": [60, 60, 60, 60], "durationSeconds": 0, "distanceMeters": 0, "restSeconds": 180, "superset": 0]
        }
        func share(_ person: Person, _ name: String, _ items: [String: Any]...) async throws { try await person.call("PUT", "/v1/moments/routines/\(UUID().uuidString.lowercased())", ["name": name, "items": items]) }
        var app = launch("-idle", "YES", "-server", Self.server)
        func shelf() -> XCUIElement { app.scrollViews.buttons["朋友"].firstMatch }
        func tile(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'friendRoutine' AND label BEGINSWITH %@", name)).firstMatch }
        /// 滑到能看见，再截图
        func see(_ element: XCUIElement, _ name: String) { for _ in 0..<4 where !element.isHittable { app.swipeUp() }; snap(name) }

        tap(shelf(), until: app.scrollViews.buttons["登录"])
        see(app.scrollViews.buttons["登录"], "shelf-signed-out")
        app.terminate()

        app = launch("-idle", "YES", "-server", Self.server, "-devLogin", login)
        let add = app.scrollViews.buttons["加朋友"].firstMatch
        tap(shelf(), until: add)
        see(add, "shelf-no-friends")
        add.tap()
        XCTAssertTrue(app.dock.buttons["朋友"].firstMatch.isSelected)

        for friend in friends {
            try await me.call("PUT", "/v1/moments/friends/\(friend.id)")
            try await friend.call("POST", "/v1/moments/friends/\(me.id)/accept")
        }
        tap(app.dock.buttons["训练"].firstMatch, until: app.staticTexts["朋友还没有模板。"])
        snap("shelf-no-templates")

        try await share(friends[0], "上胸", item("bench_press", "杠铃卧推", "barbell"))
        try await share(friends[1], "拉日", item("barbell_row", "杠铃划船", "barbell"), item("hammer_curl", "锤式弯举", "dumbbell"))
        try await share(friends[0], "腿日", item("squat", "深蹲", "barbell"))
        // 回到前台会再看一次
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(tile("腿日").waitForExistence(timeout: wait))
        XCTAssertTrue(tile("拉日").label.contains("周周"), tile("拉日").label)
        XCTAssertLessThan(tile("腿日").frame.minY, tile("拉日").frame.minY, "新改的在前")
        see(tile("上胸"), "shelf")
        tap(tile("拉日"), until: app.buttons["startFriendRoutine"])
        app.navigationBars.buttons["关闭"].tap()

        try await friends[1].call("DELETE", "/v1/moments/friends/\(me.id)")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(tile("拉日").waitForNonExistence(timeout: wait), "删了好友就看不到")
        XCTAssertTrue(tile("腿日").exists)
        tap(tile("腿日"), until: app.buttons["startFriendRoutine"])
        tap(app.buttons["startFriendRoutine"], until: app.staticTexts["setTitle"])
    }

    /// 练完默认发到广场 → 广场上看得到 → 赞、评论 → 删除
    @MainActor
    func testPostWorkoutToPlaza() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let name = "ui-\(UUID().uuidString.prefix(8))"
        let app = launch("-openWorkout", "YES", "-server", Self.server, "-devLogin", name, "-moments.tab", "plaza", "-nickname", "测试员")
        let title = app.staticTexts["setTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: wait))
        let finish = app.buttons["finishAndShare"]
        tap(app.buttons["完成训练"], until: finish)
        XCTAssertEqual(finish.label, "结束并分享")
        XCTAssertTrue(app.buttons["广场"].isSelected, "默认发到广场")
        XCTAssertTrue(app.staticTexts["发出后所有人能看到每组重量和次数"].isHittable, "不用滚动就看得到会带上什么")
        let caption = app.descendants(matching: .any)["momentText"].firstMatch, words = "第一次发 \(name)"
        caption.tap()
        caption.typeText(words)
        app.buttons["收起键盘"].tap()
        snap("summary-post")
        // 昵称可能是登录时带来的真名，第一次发之前要确认
        let named = app.alerts["用什么名字发？"]
        tap(finish, until: named)
        XCTAssertEqual(named.textFields.firstMatch.value as? String, "测试员")
        XCTAssertTrue(named.buttons["看用户协议"].exists, "第一次发之前还要同意用户协议")
        snap("name")
        tap(named.buttons["同意并继续"], until: app.staticTexts["todayTitle"])

        tap(app.dock.buttons["朋友圈"].firstMatch, until: app.staticTexts[words])
        snap("plaza")
        tap(app.buttons["赞"].firstMatch, until: app.buttons["取消赞"].firstMatch)
        snap("liked")
        let field = app.descendants(matching: .any)["commentField"].firstMatch
        tap(app.buttons["评论"].firstMatch, until: field)
        field.typeText("自己顶一下")
        snap("commenting")
        tap(app.buttons["发送"], until: app.staticTexts.matching(NSPredicate(format: "label CONTAINS '自己顶一下'")).firstMatch)
        snap("commented")
        // 评论后停在这条的底部，小屏上「更多」会滚到标题栏后面，那里是相机按钮
        let more = app.buttons["momentMore"].firstMatch, header = app.buttons["compose"].firstMatch.frame.maxY
        for _ in 0..<4 where more.frame.minY < header { app.swipeDown(velocity: .slow) }
        tap(more, until: app.buttons["删除"].firstMatch)
        tap(app.buttons["删除"].firstMatch, until: app.staticTexts["删除这条动态？"])
        snap("delete")
        app.buttons.matching(NSPredicate(format: "label == '删除'")).allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(app.staticTexts[words].waitForNonExistence(timeout: wait))
    }

    // MARK: 练完的两个按钮和分享图标

    /// 登录好、起过名字，停在总结页
    @MainActor
    private func summary(as login: String, _ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-appLanguage", "zh", "-openWorkout", "YES", "-server", Self.server, "-devLogin", login] + args
        app.launch()
        XCTAssertTrue(app.staticTexts["setTitle"].waitForExistence(timeout: wait))
        tap(app.buttons["完成训练"], until: app.buttons["finishAndShare"])
        return app
    }

    /// 练完那一刻：一出现就能写字、点按钮，不用等播完；破了纪录的一行有「新纪录」，接着练再回来还在
    @MainActor
    func testFinishWithNewRecord() {
        let app = launch("-openWorkout", "YES", "-left", "0", "-record", "YES")
        let end = app.buttons["结束训练"].firstMatch, text = app.descendants(matching: .any).matching(identifier: "momentText").firstMatch
        let record = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '杠铃卧推' AND label CONTAINS '新纪录' AND label CONTAINS '77.5'")).firstMatch
        XCTAssertTrue(end.waitForExistence(timeout: wait))
        end.tap()
        XCTAssertTrue(app.buttons["finishWorkout"].waitForExistence(timeout: wait))
        snap("celebration-start")
        app.swipeUp()
        text.tap()
        text.typeText("80")
        XCTAssertEqual(text.value as? String, "80")
        app.buttons["收起键盘"].tap()
        app.swipeDown()
        XCTAssertTrue(record.waitForExistence(timeout: wait))
        snap("celebration-end")
        tap(app.buttons["接着练"], until: end)
        tap(end, until: app.buttons["finishWorkout"])
        XCTAssertTrue(record.waitForExistence(timeout: wait))
        app.buttons["finishWorkout"].tap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
    }

    /// 「结束」不发，「结束并分享」照选的范围只发一条，连点也一样
    @MainActor
    func testFinishButtons() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let login = "ui-\(UUID().uuidString.prefix(8))", me = try await Person(login, name: "测试员")
        func posts() async throws -> [[String: Any]] { try await me.call("GET", "/v1/moments/people/\(me.id)/posts")["posts"] as? [[String: Any]] ?? [] }

        var app = summary(as: login)
        let save = app.buttons["finishWorkout"], share = app.buttons["finishAndShare"]
        XCTAssertEqual([save.label, share.label], ["结束", "结束并分享"])
        XCTAssertLessThan(save.frame.size.width, share.frame.size.width, "「结束并分享」宽一些")
        XCTAssertEqual(save.frame.size.height, share.frame.size.height, accuracy: 1)
        XCTAssertEqual(save.frame.minY, share.frame.minY, accuracy: 1, "并排")
        XCTAssertFalse(app.buttons["不发"].exists)
        // 发给谁和「结束并分享」是一组：同宽，紧挨在它上面，不碰「结束」和话筒
        let plaza = app.buttons["广场"].firstMatch, friends = app.buttons["朋友"].firstMatch, scope = plaza.frame.union(friends.frame)
        XCTAssertGreaterThan(scope.minX, save.frame.maxX)
        XCTAssertGreaterThanOrEqual(scope.minX, share.frame.minX)
        XCTAssertLessThanOrEqual(scope.maxX, share.frame.maxX)
        XCTAssertLessThan(share.frame.minY - scope.maxY, 40)
        XCTAssertFalse(app.buttons["mic"].firstMatch.frame.intersects(scope), "话筒不压住它")
        XCTAssertEqual(share.value as? String, "广场")
        snap("summary-two-buttons")
        // 来回选都只是选，不发
        tap(friends, until: app.staticTexts["发出后只有朋友能看到每组重量和次数"])
        XCTAssertEqual(share.value as? String, "朋友")
        tap(plaza, until: app.staticTexts["发出后所有人能看到每组重量和次数"])
        save.doubleTap()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        sleep(4)
        var seen = try await posts()
        XCTAssertEqual(seen.count, 0, "「结束」不发")

        app = summary(as: login)
        tap(app.buttons["朋友"].firstMatch, until: app.staticTexts["发出后只有朋友能看到每组重量和次数"])
        snap("summary-friends")
        app.buttons["finishAndShare"].doubleTap()
        app.agreeToPost()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        for _ in 0..<10 where seen.isEmpty { sleep(1); seen = try await posts() }
        sleep(3)
        seen = try await posts()
        XCTAssertEqual(seen.map { $0["scope"] as? String }, ["friends"], "只发一条，只给朋友")
    }

    /// 没点就离开：服务器上什么都没有；回来还在这一页，点了「结束并分享」才发到默认的范围
    @MainActor
    func testLeavingPostsNothing() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        let login = "ui-\(UUID().uuidString.prefix(8))", me = try await Person(login, name: "测试员")
        // 自己的动态里，排着还没公开的也会列出来
        func scopes() async throws -> [String] { (try await me.call("GET", "/v1/moments/people/\(me.id)/posts")["posts"] as? [[String: Any]] ?? []).compactMap { $0["scope"] as? String } }

        let app = summary(as: login, "-moments.autoPost", "YES", "-moments.autoScope", "friends")
        XCTAssertTrue(app.buttons["朋友"].firstMatch.isSelected, "先选好默认的")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '自动发'")).firstMatch.exists)
        snap("summary-default-friends")
        XCUIDevice.shared.press(.home)
        sleep(6)
        var seen = try await scopes()
        XCTAssertEqual(seen, [], "没点就不发，也不排队")
        app.activate()
        let share = app.buttons["finishAndShare"]
        XCTAssertTrue(share.waitForExistence(timeout: wait))
        share.tap()
        app.agreeToPost()
        XCTAssertTrue(app.staticTexts["todayTitle"].waitForExistence(timeout: wait))
        for _ in 0..<10 where seen.isEmpty { sleep(1); seen = try await scopes() }
        XCTAssertEqual(seen, ["friends"])
    }

    /// 「我的 → 朋友圈」：只剩默认分享给谁，没有自动发的开关
    @MainActor
    func testMomentSettings() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
        for (name, args, title) in [("zh", ["-appLanguage", "zh"], "默认分享给谁"), ("en", ["-appLanguage", "en"], "Default audience"), ("zh-large", ["-appLanguage", "zh", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"], "默认分享给谁")] {
            let app = XCUIApplication()
            app.launchArguments = ["-demo", "YES", "-screen", "momentSettings", "-server", Self.server, "-devLogin", "ui-layout"] + args
            app.launch()
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: wait))
            XCTAssertFalse(app.switches["autoPost"].exists)
            snap("moment-settings-\(name)")
        }
    }

    /// 没登录：「结束并分享」请人登录，不登录也能回来点「结束」
    @MainActor
    func testShareAsksToSignIn() {
        let app = launch("-openWorkout", "YES")
        let share = app.buttons["finishAndShare"]
        tap(app.buttons["完成训练"], until: share)
        snap("summary-signed-out")
        let account = app.navigationBars["账号"].firstMatch
        share.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '登录后'")).firstMatch.waitForExistence(timeout: wait) || account.exists)
        snap("summary-sign-in")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(share.waitForExistence(timeout: wait))
        tap(app.buttons["finishWorkout"], until: app.staticTexts["todayTitle"])
    }

    /// 一排分享图标：装了微信去系统分享面板，没装的说清楚，还能存图
    @MainActor
    func testShareIcons() {
        for (hasWeChat, language, titles) in [("YES", "zh", ["微信", "微信朋友圈", "存图", "更多"]), ("NO", "en", ["WeChat", "WeChat Moments", "Save image", "More"])] {
            let app = launch("-openWorkout", "YES", "-hasWeChat", hasWeChat, "-appLanguage", language)
            let chinese = language == "zh"
            tap(app.buttons[chinese ? "完成训练" : "Finish workout"].firstMatch, until: app.buttons["finishWorkout"])
            let icons = titles.map { app.buttons[$0].firstMatch }
            tap(app.buttons["shareImage"], until: icons[0])
            XCTAssertTrue(icons.allSatisfy(\.isHittable), "不用滚动就看得到")
            snap("share-icons-\(language)")
            XCTAssertEqual(Set(icons.map { Int($0.frame.minY) }).count, 1, "排成一行")
            let poster = app.images["poster"]
            tap(icons[1], until: poster)
            sleep(1)
            snap("share-moments-\(language)")
            if chinese {
                XCTAssertTrue(app.staticTexts["在弹出的面板里点「微信」，再选朋友圈。"].exists)
                app.buttons["去微信发送"].tap()
                sleep(3)
                snap("share-sheet")
                app.terminate()
            } else {
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'isn’t installed'")).firstMatch.exists)
                XCTAssertTrue(app.buttons["Save to Photos"].isEnabled)
                XCTAssertFalse(app.buttons["Send in WeChat"].exists)
            }
        }
    }

    /// 小屏、大字、浅色时不截断、不重叠
    @MainActor
    func testSummaryLayouts() {
        for (name, args) in [("zh-light", ["-appLanguage", "zh", "-appearance", "light"]), ("zh-large", ["-appLanguage", "zh", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]), ("en-large", ["-appLanguage", "en", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]), ("en-signed-in", ["-appLanguage", "en", "-server", Self.server, "-devLogin", "ui-layout"]), ("zh-large-signed-in", ["-appLanguage", "zh", "-server", Self.server, "-devLogin", "ui-layout", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])] {
            let app = XCUIApplication()
            app.launchArguments = ["-demo", "YES", "-openWorkout", "YES"] + args
            app.launch()
            let save = app.buttons["finishWorkout"], share = app.buttons["finishAndShare"]
            tap(app.buttons[name.hasPrefix("zh") ? "完成训练" : "Finish workout"].firstMatch, until: save)
            snap("layout-\(name)-top")
            XCTAssertFalse(save.frame.intersects(share.frame))
            for _ in 0..<3 { app.swipeUp() }
            snap("layout-\(name)-bottom")
        }
    }
}
