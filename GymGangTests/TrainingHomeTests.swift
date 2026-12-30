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

    /// 模板一行一个，左边的图会动；加载中的占位和真的一样高，内容到了不跳
    func testRowsMove() async throws {
        let owner = MomentPerson(id: "friend", name: "阿棠", relation: .friend), subject = try XCTUnwrap(MotionSubject(key: "bench_press"))
        let row = TemplateRow(title: "推日", detail: "3 个动作", subject: subject, owner: owner), mine = TemplateRow(title: "推日", detail: "3 个动作", subject: subject)
        let view = try await show(row, width: 335)
        XCTAssertEqual(all(MotionTileView.self, in: view).count, 1)
        func height(_ view: some View) -> CGFloat { UIHostingController(rootView: view.frame(width: 335).fixedSize(horizontal: false, vertical: true)).sizeThatFits(in: CGSize(width: 335, height: 1000)).height }
        XCTAssertEqual(height(row), height(TemplateRowPlaceholder()), accuracy: 2)
        XCTAssertEqual(height(mine), 80, accuracy: 1, "设计稿里一行 80 点")
        XCTAssertEqual(height(row), height(mine), accuracy: 1, "朋友的多一行名字，也一样高")
    }

    /// 进度条：格子不管多少都画得下，太多时排成两行
    func testRailKeepsEverySet() {
        func height(_ groups: [Int]) -> CGFloat {
            let rail = SetRail(groups: groups.map { Array(repeating: .left, count: $0) })
            return UIHostingController(rootView: rail.frame(width: 326)).sizeThatFits(in: CGSize(width: 326, height: 100)).height
        }
        XCTAssertEqual(height([4, 3, 3, 3, 3]), 6)
        XCTAssertEqual(height([12, 12, 12]), 6)
        XCTAssertEqual(height(Array(repeating: 5, count: 9)), 18)
        XCTAssertEqual(height([50]), 6, "只有一个动作时分不成两行")
    }
}
