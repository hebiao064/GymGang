import SwiftUI
import XCTest
@testable import GymGang

/// 训练首页：四个标签都看得见，模板的人偶会动，没有人偶的卡片是干净的底
@MainActor
final class TrainingHomeTests: XCTestCase {
    private var window: UIWindow!

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    private func show(_ view: some View, width: CGFloat, height: CGFloat = 400) async throws -> UIView {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first), controller = UIHostingController(rootView: view.frame(width: width))
        window?.isHidden = true
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        window.layoutIfNeeded()
        return controller.view
    }
    private func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] { (view as? T).map { [$0] } ?? view.subviews.flatMap { all(type, in: $0) } }

    /// 最窄的手机去掉两边留白是 331。放不下时最后一招是左右滑，这里不该用到
    func testFourTabsFit() async throws {
        for language in [AppLanguage.zh, .en] {
            let titles = AppLanguage.$scoped.withValue(language) { [tr("我的", "templates"), tr("收藏", "list"), tr("朋友"), tr("官方")] }
            for type in [DynamicTypeSize.large, .xxLarge, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
                let tabs = TextTabs(title: "", options: titles.map { ($0, $0) }, selection: .constant(titles[0])).dynamicTypeSize(type)
                let view = try await show(tabs, width: 331)
                XCTAssertTrue(all(UIScrollView.self, in: view).isEmpty, "\(language) \(type) 放不下：\(titles)")
            }
        }
        // 对照：真的太多时会改成左右滑
        let many = (0..<12).map { "很长的标签\($0)" }
        let view = try await show(TextTabs(title: "", options: many.map { ($0, $0) }, selection: .constant(many[0])), width: 331)
        XCTAssertEqual(all(UIScrollView.self, in: view).count, 1)
    }

    /// 模板卡片都用会动的格子；加载中的占位和真的卡片差不多高，内容到了不跳
    func testTilesMove() async throws {
        let owner = MomentPerson(id: "friend", name: "阿棠", relation: .friend), subject = try XCTUnwrap(MotionSubject(key: "bench_press"))
        let tile = FigureTile(title: "推日", detail: "3 个动作", subject: subject, owner: owner)
        let view = try await show(tile, width: 160)
        XCTAssertEqual(all(MotionTileView.self, in: view).count, 1)
        func height(_ view: some View) -> CGFloat { UIHostingController(rootView: view.frame(width: 160).fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: CGSize(width: 160, height: 1000)).height }
        XCTAssertEqual(height(tile), height(TilePlaceholder()), accuracy: 2)
        XCTAssertGreaterThan(height(tile), height(FigureTile(title: "推日", detail: "3 个动作", subject: subject)), "朋友的多一行名字")
    }
}
