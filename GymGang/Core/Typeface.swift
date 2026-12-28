import SwiftUI

// 全 App 的字体和字号。页面里照常写 .font(.body)、.din(…)，换字体只在这里处理。
// 没选过就是系统字体，和没有这个设置时一模一样。

/// 字体。除了默认，都放在 GymGang/Fonts，来历和做法见 Tools/Fonts/README.zh-CN.md
enum Typeface: String, CaseIterable, Identifiable {
    case standard, rounded, serif, slanted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: tr("默认")
        case .rounded: tr("圆体")
        case .serif: tr("宋体")
        case .slanted: tr("斜体")
        }
    }

    /// 字体文件的名字；默认没有
    func file(bold: Bool) -> String? {
        switch self {
        case .standard: nil
        case .rounded: bold ? "GymGangRounded-Bold" : "GymGangRounded-Regular"
        case .serif: bold ? "GymGangSerif-Bold" : "GymGangSerif-Regular"
        case .slanted: "GymGangSlanted-Regular"   // 只有一种粗细
        }
    }

    /// 斜体又窄又小，放大一点才和别的一样好认
    var textScale: CGFloat { self == .slanted ? 1.06 : 1 }

    /// 大数字原来用的是很窄的 DIN。圆体和宋体宽一些，斜体高一些，都缩小一点才放得下
    var numberFile: String { file(bold: true) ?? "DINAlternate-Bold" }
    var numberScale: CGFloat {
        switch self {
        case .standard: 1
        case .rounded: 0.88
        case .serif: 0.9
        case .slanted: 0.92
        }
    }
    /// 一个数字有多宽，是 DIN 的几倍
    var numberWidth: CGFloat {
        switch self {
        case .standard: 1
        case .slanted: 0.92
        case .rounded: 1.13
        case .serif: 1.12
        }
    }
}

/// 字体大小。选了具体一档就不再跟系统变
enum TypeSize: String, CaseIterable, Identifiable {
    case system, small, standard, large, extraLarge
    var id: String { rawValue }
    static let steps: [TypeSize] = [.small, .standard, .large, .extraLarge]
    var title: String {
        switch self {
        case .system: tr("跟随系统")
        case .small: tr("小")
        case .standard: tr("标准")
        case .large: tr("大")
        case .extraLarge: tr("特大")
        }
    }
    var category: UIContentSizeCategory? {
        switch self {
        case .system: nil
        case .small: .small
        case .standard: .large
        case .large: .extraLarge
        case .extraLarge: .extraExtraExtraLarge
        }
    }
    /// 训练页上写死大小的大数字也跟着变
    var scale: CGFloat {
        switch self {
        case .system, .standard: 1
        case .small: 0.88
        case .large: 1.1
        case .extraLarge: 1.2
        }
    }
}

/// 只存在这台手机上，不进备份，也不同步。界面里读到它的地方会自己重画
@Observable
final class TypeSettings: @unchecked Sendable {
    static let faceKey = "typeface", sizeKey = "typeSize"
    static let shared = TypeSettings()

    var face: Typeface { didSet { defaults.set(face.rawValue, forKey: Self.faceKey) } }
    var size: TypeSize { didSet { defaults.set(size.rawValue, forKey: Self.sizeKey) } }
    @ObservationIgnored private let defaults: UserDefaults

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        face = defaults.string(forKey: Self.faceKey).flatMap(Typeface.init) ?? .standard
        size = defaults.string(forKey: Self.sizeKey).flatMap(TypeSize.init) ?? .system
    }

    /// 分享出去的图不跟着换：画图时用 `asShared` 包起来
    @TaskLocal private static var isSharing = false
    @MainActor static func asShared<T>(_ draw: () -> T) -> T { $isSharing.withValue(true, operation: draw) }

    static var face: Typeface { isSharing ? .standard : shared.face }
    static var scale: CGFloat { isSharing ? 1 : shared.size.scale }
}

// MARK: - 字体

extension Font {
    // 和系统的名字一样，App 里写 .body 用的就是这里的
    static var largeTitle: Font { app(.largeTitle, 34) }
    static var title: Font { app(.title, 28) }
    static var title2: Font { app(.title2, 22) }
    static var title3: Font { app(.title3, 20) }
    static var headline: Font { app(.headline, 17, bold: true) }
    static var body: Font { app(.body, 17) }
    static var callout: Font { app(.callout, 16) }
    static var subheadline: Font { app(.subheadline, 15) }
    static var footnote: Font { app(.footnote, 13) }
    static var caption: Font { app(.caption, 12) }
    static var caption2: Font { app(.caption2, 11) }

    private static func app(_ style: TextStyle, _ size: CGFloat, bold: Bool = false) -> Font {
        let face = TypeSettings.face
        guard let file = face.file(bold: bold) else { return .system(style) }
        return .custom(file, size: size * face.textScale, relativeTo: style)
    }

    /// 数字用的窄体，跟着字号变
    static func din(_ size: CGFloat, relativeTo style: TextStyle = .body) -> Font {
        let face = TypeSettings.face
        return .custom(face.numberFile, size: size * face.numberScale, relativeTo: style)
    }
    /// 训练页的大数字：不跟系统字号变，只跟 App 里选的那一档
    static func din(fixed size: CGFloat) -> Font { number(size * TypeSettings.scale) }
    /// 位数多了自动变小，刚好放进 room 这么宽
    static func din(fixed size: CGFloat, fitting text: String, in room: CGFloat) -> Font {
        let digits = CGFloat(max(1, text.filter(\.isNumber).count)) * 0.56 + (text.contains(".") ? 0.3 : 0)
        return number(min(size * TypeSettings.scale, room / (digits * TypeSettings.face.numberWidth)))
    }
    private static func number(_ size: CGFloat) -> Font {
        let face = TypeSettings.face
        return .custom(face.numberFile, fixedSize: size * face.numberScale)
    }

    /// 写死大小的文字。默认时用系统字体；design 只管默认时的样子
    static func fixed(_ size: CGFloat, _ weight: Weight = .regular, design: Design? = nil) -> Font {
        guard let file = TypeSettings.face.file(bold: weight.isBold) else { return .system(size: size, weight: weight, design: design) }
        return .custom(file, fixedSize: size)
    }
    /// 写死大小的大数字，跟 App 里选的那一档变
    static func big(_ size: CGFloat, _ weight: Weight = .bold, design: Design? = nil) -> Font {
        fixed(size * TypeSettings.scale * TypeSettings.face.numberScale, weight, design: design)
    }
    /// 圆角的大号数字
    static var roundedLargeTitle: Font {
        TypeSettings.face == .standard ? .system(.largeTitle, design: .rounded, weight: .bold) : app(.largeTitle, 34, bold: true)
    }
}
private extension Font.Weight {
    var isBold: Bool { [.semibold, .bold, .heavy, .black].contains(self) }
}

// MARK: - 应用到整个 App

extension View {
    /// 让整个 App 跟随字体和大小设置，放在根视图上
    func followsTypeSettings() -> some View { modifier(TypeModifier()) }
}

private struct TypeModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    private var settings: TypeSettings { .shared }

    func body(content: Content) -> some View {
        content
            // 没写 .font 的文字也要换
            .font(settings.face == .standard ? nil : .body)
            .onAppear(perform: apply)
            .onChange(of: settings.size) { apply() }
            .onChange(of: settings.face) { apply() }
            .onChange(of: phase) { if phase == .active { apply() } }
    }

    private func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { TypeBars.apply(settings, to: scene) }
    }
}

/// 系统画的部分：字号设在整个场景上，弹窗和系统控件也跟着变；导航栏、标签栏和分段选择的字体要单独设
@MainActor
enum TypeBars {
    static func apply(_ settings: TypeSettings, to scene: UIWindowScene) {
        if let category = settings.size.category { scene.traitOverrides.preferredContentSizeCategory = category } else if scene.traitOverrides.contains(UITraitPreferredContentSizeCategory.self) {
            scene.traitOverrides.remove(UITraitPreferredContentSizeCategory.self)
        }
        let title = attributes(settings.face, 17), large = attributes(settings.face, 34), tab = attributes(settings.face, 10)
        // 一直没换过就不碰
        guard title != nil || UINavigationBar.appearance().titleTextAttributes != nil else { return }
        UINavigationBar.appearance().titleTextAttributes = title
        UINavigationBar.appearance().largeTitleTextAttributes = large
        UISegmentedControl.appearance().setTitleTextAttributes(attributes(settings.face, 13), for: .normal)
        for state in [UIControl.State.normal, .selected] { UITabBarItem.appearance().setTitleTextAttributes(tab, for: state) }
        // 上面只管以后新出现的，已经在屏幕上的逐个改
        for window in scene.windows { update(window, title, large, tab) }
    }

    private static func attributes(_ face: Typeface, _ size: CGFloat) -> [NSAttributedString.Key: Any]? {
        face.file(bold: true).flatMap { UIFont(name: $0, size: size * face.textScale) }.map { [.font: $0] }
    }
    private static func update(_ view: UIView, _ title: [NSAttributedString.Key: Any]?, _ large: [NSAttributedString.Key: Any]?, _ tab: [NSAttributedString.Key: Any]?) {
        if let bar = view as? UINavigationBar { (bar.titleTextAttributes, bar.largeTitleTextAttributes) = (title, large) }
        if let bar = view as? UITabBar { for item in bar.items ?? [] { for state in [UIControl.State.normal, .selected] { item.setTitleTextAttributes(tab, for: state) } } }
        if let picker = view as? UISegmentedControl { picker.setTitleTextAttributes(attributes(TypeSettings.shared.face, 13), for: .normal) }
        for child in view.subviews { update(child, title, large, tab) }
    }
}

// MARK: - 设置页的说明

/// 和系统的 Section 用法一样。最外层给没写字体的文字换了字体，系统会把下面的说明也放大成正文，这里换回小字
struct Section<Base: View>: View {
    let body: Base

    init<C: View>(@ViewBuilder content: () -> C) where Base == SwiftUI.Section<EmptyView, C, EmptyView> { body = .init(content: content) }
    init<C: View>(_ title: String, @ViewBuilder content: () -> C) where Base == SwiftUI.Section<Text, C, EmptyView> { body = .init(title, content: content) }
    init<C: View, H: View>(@ViewBuilder content: () -> C, @ViewBuilder header: () -> H) where Base == SwiftUI.Section<H, C, EmptyView> { body = .init(content: content, header: header) }
    init<C: View, F: View>(@ViewBuilder content: () -> C, @ViewBuilder footer: () -> F) where Base == SwiftUI.Section<EmptyView, C, SectionFooter<F>> {
        body = .init(content: content) { SectionFooter(content: footer()) }
    }
    init<C: View, H: View, F: View>(@ViewBuilder content: () -> C, @ViewBuilder header: () -> H, @ViewBuilder footer: () -> F) where Base == SwiftUI.Section<H, C, SectionFooter<F>> {
        body = .init(content: content, header: header) { SectionFooter(content: footer()) }
    }
}
struct SectionFooter<Content: View>: View {
    let content: Content
    var body: some View {
        // 默认字体时不动，保持系统的样子
        let font = TypeSettings.face == .standard ? nil : Font.footnote
        content.transformEnvironment(\.font) { if let font { $0 = font } }
    }
}
