import SwiftUI

/// 底栏：五个标签一条，右边一个蓝色的话筒，一样高。
/// 系统的标签栏放不下第六个键，所以自己画；页面还是交给 TabView 管，切走再回来原样都在
struct Dock: View {
    @Environment(Session.self) private var session
    /// 底栏多高；离屏幕底边的安全区多远；页面底部一共要让出多少，最后一行才不会停在它下面
    static let height: CGFloat = 64, sink: CGFloat = 3, room: CGFloat = 74
    private var store: MomentStore { .shared }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                tab(.training, tr("训练", "tab"), "TabTraining")
                tab(.library, tr("动作库"), "TabLibrary")
                tab(.moments, tr("朋友圈"), "TabMoments", news: store.unread)
                tab(.friends, tr("朋友"), "TabFriends", news: store.me?.requests ?? 0)
                tab(.profile, tr("我的"), "TabProfile")
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: 420, minHeight: Self.height, maxHeight: Self.height)
            .background { Capsule().fill(Color.sheet).shadow(color: .popShadow.opacity(0.55), radius: 10, y: 5) }
            .overlay { Capsule().strokeBorder(Color.hairline) }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isTabBar)
            .accessibilityIdentifier("tabs")
            MicKey(size: Self.height - 1)
                .opacity(VoiceLogger.shared.isQuiet ? 1 : 0.35)
                .disabled(!VoiceLogger.shared.isQuiet)
                .accessibilityHidden(!VoiceLogger.shared.isQuiet)   // 对话框里也有「说话」，不念两个
                .background(Color.page, in: .circle)   // 变淡时不透出后面的字
        }
        .padding(.horizontal, 16)
    }

    private func tab(_ tab: AppTab, _ title: String, _ image: String, news: Int = 0) -> some View {
        let on = session.tab == tab
        return Button { if on { TabHost.shared.goBack() } else { session.tab = tab } } label: {
            VStack(spacing: 3) {
                Image(image).resizable().scaledToFit().frame(width: 23, height: 23)
                Text(title).font(.fixed(11, on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? Color.link : .ink2)
            .frame(maxWidth: .infinity, minHeight: 53, maxHeight: 53)
            .overlay(alignment: .top) { if news > 0 { Circle().fill(Color(hex: 0xF24D4B)).padding(1.8).background(Color.sheet, in: .circle).frame(width: 11.6, height: 11.6).offset(x: 12, y: 1) } }
            .background { if on { Capsule().fill(Color.highlight) } }
            .contentShape(.rect)
        }
        .buttonStyle(DockTabStyle())
        .accessibilityLabel(title)
        .accessibilityValue(news > 0 ? tr("\(news) 条新消息") : "")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(title, image: image) }
    }
}
private struct DockTabStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.pressed(configuration.isPressed) }
}

extension View {
    /// 底栏盖在五个页面上面，说话时的对话框在它上方
    func hasDock(_ isShown: Bool) -> some View {
        background { TabFinder().accessibilityHidden(true) }.overlay(alignment: .bottom) {
            if isShown {
                VStack(spacing: 4) {
                    VoicePanel()
                    DockSpot()
                }
                // 占满一整页再忽略键盘才有用：打字时底栏留在键盘后面，不跟着升上来
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.keyboard)
            }
        }
    }
}
/// 底栏放在哪、后面的渐变。没有安全区的手机，离屏幕边留 8 点
private struct DockSpot: View {
    @State private var safe: CGFloat = 34
    var body: some View {
        Dock()
            .padding(.top, 10)
            .padding(.bottom, safe > 0 ? -Dock.sink : 8)
            .frame(maxWidth: .infinity)
            .background { LinearGradient(stops: [.init(color: .page.opacity(0), location: 0), .init(color: .page, location: 0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false) }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safe = $0 }
    }
}

/// 五个页面外面的那个系统控制器：给每一页底部留出底栏的位置，再点一下选中的标签时回到最上面
@MainActor
final class TabHost {
    static let shared = TabHost()
    private weak var tabs: UITabBarController?

    fileprivate func find(from view: UIView) {
        guard let root = view.window?.rootViewController, let found = Self.search(root) else { return }
        tabs = found
        // 弹窗不在它里面，不受影响
        let bottom = Dock.room + (view.window?.safeAreaInsets.bottom ?? 0 > 0 ? 0 : 8)
        if found.additionalSafeAreaInsets.bottom != bottom { found.additionalSafeAreaInsets.bottom = bottom }
    }
    private static func search(_ controller: UIViewController) -> UITabBarController? {
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children { if let tabs = search(child) { return tabs } }
        return nil
    }

    /// 和系统标签栏一样：打开了下一页就退回来，已经在第一页就滚到最上面
    func goBack() {
        guard let page = tabs?.selectedViewController else { return }
        if let stack = Self.stack(page), stack.viewControllers.count > 1 { stack.popToRootViewController(animated: true); return }
        guard let list = Self.list(page.view) else { return }
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: true)
    }
    private static func stack(_ controller: UIViewController) -> UINavigationController? {
        if let stack = controller as? UINavigationController { return stack }
        for child in controller.children { if let stack = stack(child) { return stack } }
        return nil
    }
    /// 这一页里最大的、能上下滚的那块
    private static func list(_ view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func look(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0 else { return }
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height * 0.5, scroll.bounds.height > (best?.bounds.height ?? 200) { best = scroll }
            view.subviews.forEach(look)
        }
        look(view)
        return best
    }
}
private struct TabFinder: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); look() }
        override func layoutSubviews() { super.layoutSubviews(); look() }
        func look() { TabHost.shared.find(from: self) }
    }
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Probe, context: Context) { view.look() }
}
