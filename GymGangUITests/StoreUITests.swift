import CryptoKit
import XCTest

/// 上架前补的几样：第一次评论前要同意用户协议、举报完可以拉黑、挡住的照片点一下再看、按商店地区收起的功能。
/// 前三个要先在本机运行开发服务器（Server/README.md），没有就跳过
final class StoreUITests: XCTestCase {
    private let wait: TimeInterval = 40
    private static let server = ProcessInfo.processInfo.environment["GYMGANG_SERVER"] ?? "http://localhost:8787"

    override func setUp() { continueAfterFailure = false }

    private struct Person {
        var token = "", id = ""
        init(_ login: String, name: String) async throws {
            token = try await call("POST", "/v1/auth/dev", ["name": login, "device": "test"])["token"] as? String ?? ""
            id = (try await call("PUT", "/v1/moments/me", ["name": name])["profile"] as? [String: Any])?["id"] as? String ?? ""
        }
        @discardableResult
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: StoreUITests.server + path)!)
            request.httpMethod = method
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "\(method) \(path) \(String(decoding: data, as: UTF8.self))")
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        func post(_ text: String) async throws -> String {
            let id = UUID().uuidString.lowercased()
            try await call("PUT", "/v1/moments/posts/\(id)", ["text": text, "scope": "public"])
            return id
        }
        func postPhoto(_ text: String) async throws {
            let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60)).jpegData(withCompressionQuality: 0.8) { UIColor.systemOrange.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 60, height: 60)) }
            let sha = SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined()
            var request = URLRequest(url: URL(string: StoreUITests.server + "/v1/blobs/\(sha)?kind=moment")!)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
            request.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
            let (_, response) = try await URLSession.shared.upload(for: request, from: jpeg)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            try await call("PUT", "/v1/moments/posts/\(UUID().uuidString.lowercased())", ["text": text, "scope": "public", "photos": [["sha": sha, "thumb": sha, "w": 180, "h": 180]]])
        }
        func comments(_ post: String) async throws -> [String] { (try await call("GET", "/v1/moments/posts/\(post)")["comments"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String } }
    }
    private func needsServer() async throws {
        guard let url = URL(string: Self.server + "/healthz"), (try? await URLSession.shared.data(from: url)) != nil else { throw XCTSkip("没有开发服务器") }
    }

    @MainActor
    private func launch(_ args: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-server", Self.server] + (args.contains("-appLanguage") ? [] : ["-appLanguage", "zh"]) + args
        app.launch()
        return app
    }
    @MainActor
    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "store-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
    @MainActor
    private func tap(_ button: XCUIElement, until next: XCUIElement, line: UInt = #line) {
        for _ in 0..<4 {
            if button.waitForExistence(timeout: 5) { button.tap() }
            if next.waitForExistence(timeout: wait / 4) { return }
        }
        XCTFail("点了没有反应", line: line)
    }

    /// 打字时模拟器可能收起键盘，输入条跟着往下移。停稳了再点，不然点到的是后面的动态
    @MainActor
    private func settle(_ element: XCUIElement) {
        var last = CGRect.null
        for _ in 0..<20 where element.frame != last {
            last = element.frame
            usleep(300_000)
        }
    }

    /// 没发过动态的人第一次评论：先问，取消了不发，写的字还在；同意后就发出去，下一条不再问
    @MainActor
    func testFirstCommentAsksToAgree() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        let post = try await other.post("今天很顺 \(id)")
        let app = launch("-devLogin", "me-\(id)", "-tab", "2", "-moments.tab", "plaza"), alert = app.alerts["发之前，请先同意用户协议"]
        let field = app.descendants(matching: .any)["commentField"].firstMatch, send = app.buttons["发送"].firstMatch
        XCTAssertTrue(app.staticTexts["今天很顺 \(id)"].waitForExistence(timeout: wait))
        tap(app.buttons["评论"].firstMatch, until: field)
        field.typeText("第一句")
        settle(send)
        tap(send, until: alert)
        XCTAssertTrue(alert.buttons["看用户协议"].exists)
        snap("agree-comment")
        alert.buttons["取消"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: wait))
        var said = try await other.comments(post)
        XCTAssertEqual(said, [], "没同意就不发")
        XCTAssertEqual(field.value as? String, "第一句")
        tap(send, until: alert)
        app.agreeToPost()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '第一句'")).firstMatch.waitForExistence(timeout: wait))

        tap(app.buttons["评论"].firstMatch, until: field)
        field.typeText("第二句")
        settle(send)
        send.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '第二句'")).firstMatch.waitForExistence(timeout: wait))
        XCTAssertFalse(alert.exists, "同意过就不再问")
        said = try await other.comments(post)
        XCTAssertEqual(said, ["第一句", "第二句"])
    }

    /// 举报完那一页可以直接拉黑，拉黑后马上看不到
    @MainActor
    func testReportThenBlock() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲\(id)")
        _ = try await Person("me-\(id)", name: "小满")
        _ = try await other.post("要举报的 \(id)")
        _ = try await other.post("另一条 \(id)")
        let app = launch("-devLogin", "me-\(id)", "-tab", "2", "-moments.tab", "plaza")
        XCTAssertTrue(app.staticTexts["另一条 \(id)"].waitForExistence(timeout: wait))
        tap(app.buttons["momentMore"].firstMatch, until: app.buttons["举报"].firstMatch)
        XCTAssertTrue(app.buttons["加入黑名单"].exists)
        snap("more")
        tap(app.buttons["举报"].firstMatch, until: app.buttons["提交"].firstMatch)
        snap("report")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '广告'")).firstMatch.tap()
        let block = app.buttons["blockAfterReport"]
        tap(app.buttons["提交"].firstMatch, until: block)
        sleep(2)
        XCTAssertTrue(block.exists, "这一页不能跟着那条动态一起消失")
        snap("reported")
        block.tap()
        XCTAssertTrue(block.waitForNonExistence(timeout: wait), "拉黑以后自己关上")
        XCTAssertTrue(app.staticTexts["要举报的 \(id)"].waitForNonExistence(timeout: wait))
        XCTAssertFalse(app.staticTexts["另一条 \(id)"].exists)
        snap("after-block")
    }

    /// 可能是敏感内容的照片先挡住：点一下只是露出来，再点才打开大图，大图也先挡住。正式版还没打开这个检查，这里用参数当成每张都是
    @MainActor
    func testCoveredPhoto() async throws {
        try await needsServer()
        let id = UUID().uuidString.prefix(6).lowercased(), other = try await Person("other-\(id)", name: "阿哲")
        _ = try await Person("me-\(id)", name: "小满")
        try await other.postPhoto("带照片的 \(id)")
        let app = launch("-devLogin", "me-\(id)", "-tab", "2", "-moments.tab", "plaza", "-coverPhotos", "YES")
        let photo = app.descendants(matching: .any).matching(identifier: "moment").containing(NSPredicate(format: "label == %@", "带照片的 \(id)")).firstMatch.descendants(matching: .any)["照片 1，共 1 张"].firstMatch
        let close = app.buttons["关闭"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: wait))
        sleep(2)
        snap("covered")
        photo.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 2), "只是露出来，没有打开大图")
        snap("uncovered")
        tap(photo, until: close)
        sleep(1)
        snap("viewer-covered")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(close.waitForNonExistence(timeout: 2), "点挡住的大图是露出来，不是关掉")
        snap("viewer")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: wait))
    }

    /// 大陆区：选过 Claude 的人看到的是「在手机上听懂」，没有别的可选；朋友圈照旧
    @MainActor
    func testMainlandHidesCloudVoice() {
        let app = launch("-storeRegion", "CHN", "-screen", "voiceProvider", "-voiceConsent.claude", "YES", "-voiceProvider", "claude")
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: wait))
        sleep(1)
        snap("mainland-voice")
        for name in ["Claude", "GPT"] { XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.exists, name) }
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        app.terminate()
        let about = launch("-storeRegion", "CHN", "-screen", "about")
        XCTAssertTrue(about.staticTexts.firstMatch.waitForExistence(timeout: wait))
        sleep(1)
        snap("mainland-about")
        XCTAssertFalse(about.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Anthropic'")).firstMatch.exists)
        XCTAssertTrue(about.dock.buttons["朋友圈"].firstMatch.exists || !about.dock.exists)
    }
}
