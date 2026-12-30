import XCTest

extension XCUIApplication {
    /// 底栏是自己画的，界面测试不把它当成系统的标签栏，按名字找
    @MainActor var dock: XCUIElement { descendants(matching: .any).matching(identifier: "tabs").firstMatch }

    /// 点键盘上面的「确认」，收起键盘。
    /// typeText 打字时模拟器会先把键盘收下去，打完再升回来，按钮跟着上下移。它升到一半时按旧位置点，点到的是键盘的删除键，刚打的 100 就成了 10。
    /// 所以等键盘升到位、按钮停住再点。屏幕上一直没有键盘（连着硬件键盘）就不多等
    @MainActor
    func hideKeyboard() {
        keyboardKey().tap()
    }

    /// 等键盘升到位，返回它上面的「确认」
    @MainActor @discardableResult
    func keyboardKey() -> XCUIElement {
        let button = buttons["hideKeyboard"].firstMatch, keyboard = keyboards.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 40))
        let deadline = Date().addingTimeInterval(6)
        var last = CGRect.null
        while Date() < deadline {
            let now = button.frame
            if now == last, keyboard.exists, keyboard.frame.maxY <= frame.maxY + 1, now.maxY <= keyboard.frame.minY + 1 { break }
            last = now
            usleep(150_000)
        }
        return button
    }
}

extension XCUIApplication {
    /// 每个账号发第一条动态或评论之前都会问一次。本机还没读到名字时，标题问的是名字
    @MainActor
    func agreeToPost(line: UInt = #line) {
        let agree = alerts.buttons["同意并继续"].firstMatch
        XCTAssertTrue(agree.waitForExistence(timeout: 20), "发第一条之前要同意用户协议", line: line)
        agree.tap()
    }
}
