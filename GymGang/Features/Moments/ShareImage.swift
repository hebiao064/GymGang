import SwiftUI

/// 练完要分享的那张成绩图
struct ShareImageSource: Equatable {
    var card: MomentCard, date: Date
    /// 发到广场的才有自己的网页
    var publicPostID: String?

    @MainActor func render(unit: WeightUnit) async -> UIImage? {
        var me = MomentStore.shared.me?.person ?? .init(id: "", name: "")
        // 还没确认公开名字的先用本机昵称，发之前自己看得到这张图
        if me.name.isEmpty { me.name = UserDefaults.standard.string(forKey: Pref.nickname) ?? "" }
        var avatar: UIImage?
        if let sha = me.avatar, let api = AccountStore.shared.signedIn { avatar = try? await MomentImage.load(sha) { [id = me.id] in try await api.avatar(id, sha) } }
        let link = AccountConfig.server.map { server in publicPostID.map { server.appending(path: "w/\($0)") } ?? server }
        var light = EnvironmentValues()
        (light.colorScheme, light.displayScale) = (.light, 3)
        let figure = await Sharing.$isOn.withValue(true) { await ExerciseFigure.image(MotionSubject(key: card.liftKey), width: 220, height: 190, environment: light) }
        return ImageExport.render(MomentPoster(card: card, person: me, date: date, avatar: avatar, link: link, unit: unit, figure: figure), dark: false)
    }
}

/// 没有接微信的 SDK，只能看手机上装没装微信，不能直接跳到选朋友或发朋友圈的页面
@MainActor
enum WeChat {
    static var isInstalled: Bool {
        #if DEBUG
        if UserDefaults.standard.object(forKey: "hasWeChat") != nil { return UserDefaults.standard.bool(forKey: "hasWeChat") }
        #endif
        return URL(string: "weixin://").map(UIApplication.shared.canOpenURL) ?? false
    }
}

/// 一排圆形图标：微信、微信朋友圈、存图、更多
struct ShareImageRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let source: ShareImageSource
    @State private var place: WeChatShareView.Place?
    @State private var shared: SharedItem?
    @State private var saver = ImageSaver()
    /// 正在画图的那个按钮
    @State private var busy: Action?
    private enum Action { case save, more }

    var body: some View {
        // 字很大时四个一排放不下，改成两排
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4)
        LazyVGrid(columns: columns, spacing: 14) {
            // 两个标志都是微信官方素材，不改色、不变形，出处见 Design/WeChat/README.md
            item(tr("微信"), Color(hex: 0x07C160)) { place = .friend } icon: { Image("WeChatLogo").resizable().interpolation(.high).scaledToFit().frame(width: 29) }
            item(tr("微信朋友圈"), .white) { place = .timeline } icon: { Image("WeChatMoments").resizable().interpolation(.high).scaledToFit().frame(width: 47) }
            item(saver.isSaved ? tr("已存入相册") : tr("存图"), .raised) { draw(.save) } icon: { symbol(saver.isSaved ? "checkmark" : "square.and.arrow.down", isBusy: busy == .save || saver.isSaving) }
            item(tr("更多"), .raised) { draw(.more) } icon: { symbol("ellipsis", isBusy: busy == .more) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("分享成绩图"))
        .onChange(of: source) { saver.reset() }
        .sheet(item: $place) { WeChatShareView(place: $0, source: source) }
        .sheet(item: $shared) { ShareSheet(items: [$0.value]).presentationDetents([.medium, .large]).ignoresSafeArea() }
        .reportsSaving(saver)
    }

    private func item(_ title: String, _ color: Color, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        let icon = icon()
        return Button(action: action) {
            VStack(spacing: 6) {
                Circle().fill(color).overlay { icon }.clipShape(.circle).frame(width: 48, height: 48)
                Text(title).font(.caption).foregroundStyle(Color.ink2).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func symbol(_ name: String, isBusy: Bool) -> some View {
        if isBusy { ProgressView() } else { Image(systemName: name).font(.system(size: 20, weight: .medium)).foregroundStyle(Color.ink) }
    }

    private func draw(_ action: Action) {
        guard busy == nil, !saver.isSaving, action == .more || !saver.isSaved else { return }
        busy = action
        Task {
            let image = await source.render(unit: unit)
            busy = nil
            if action == .save { saver.save(image) } else { shared = image.map { SharedItem(value: $0) } }
        }
    }
}

/// 预览要发到微信的图，再由系统分享面板打开微信
struct WeChatShareView: View {
    enum Place: String, Identifiable { case friend, timeline; var id: String { rawValue } }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let place: Place
    let source: ShareImageSource
    @State private var image: UIImage?
    @State private var shared: SharedItem?
    @State private var isInstalled = WeChat.isInstalled

    var body: some View {
        NavigationStack {
            ScrollView {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: MomentPoster.width)
                        .clipShape(.rect(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
                        .padding(28)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(tr("海报预览"))
                        .accessibilityIdentifier("poster")
                }
            }
            .pageBackground()
            .safeAreaInset(edge: .bottom) { bottom }
            .navigationTitle(place == .friend ? tr("分享给微信好友") : tr("分享到微信朋友圈"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
        }
        .task(id: unit) { image = await source.render(unit: unit) }
        .sheet(item: $shared) { ShareSheet(items: [$0.value]).presentationDetents([.medium, .large]).ignoresSafeArea() }
    }

    private var bottom: some View {
        VStack(spacing: 10) {
            Text(isInstalled ? place == .friend ? tr("在弹出的面板里点「微信」，再选发给谁。") : tr("在弹出的面板里点「微信」，再选朋友圈。") : tr("这台手机没装微信。可以先存下这张图，或用别的方式分享。"))
                .font(.footnote).foregroundStyle(Color.ink2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
            if isInstalled {
                Button(tr("去微信发送")) { shared = image.map { SharedItem(value: $0) } }.buttonStyle(.main).disabled(image == nil).padding(.horizontal, 20)
            } else {
                ImageShareBar(image: image, backdrop: AnyShapeStyle(.clear))
            }
        }
        .padding(.vertical, 12)
        .background { Color.page.ignoresSafeArea(edges: .bottom) }
    }
}
