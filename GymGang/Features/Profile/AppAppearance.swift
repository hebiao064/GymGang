import SwiftUI

/// 外观设置
enum AppAppearance: String, CaseIterable, Identifiable {
    static let key = "appearance"
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: tr("跟随系统")
        case .light: tr("日间")
        case .dark: tr("夜间")
        }
    }
    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// 让整个 App 跟随外观设置，放在根视图上
    func followsAppearanceSetting() -> some View { modifier(AppearanceModifier()) }
}

private struct AppearanceModifier: ViewModifier {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system
    @Environment(\.scenePhase) private var phase
    /// 跟随系统时，系统自己切换也要重新算一次
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .onAppear {
                UIStepper.appearance().keepsSoftTrack = true
                apply()
            }
            .onChange(of: appearance) { apply() }
            .onChange(of: scheme) { apply() }
            .onChange(of: phase) { if phase == .active { apply() } }
    }

    /// 直接设在窗口上：preferredColorScheme 改回「跟随系统」时，已经打开的弹窗不会跟着变
    private func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = appearance.style
                // 系统的灰字在浅底上只有 3.4:1，日间改用系统自带的高对比一档。夜间照旧，跟着系统的开关走
                if window.traitCollection.userInterfaceStyle == .light { window.traitOverrides.accessibilityContrast = .high } else { window.traitOverrides.remove(UITraitAccessibilityContrast.self) }
                // 高对比一档会把底栏的液态玻璃变得几乎不透，所以底栏单独留在普通档。主人自己打开了「增强对比度」的照系统的来
                let isGlass = !UIAccessibility.isDarkerSystemColorsEnabled
                for bar in window.rootViewController?.tabBars ?? [] { if isGlass { bar.traitOverrides.accessibilityContrast = .normal } else { bar.traitOverrides.remove(UITraitAccessibilityContrast.self) } }
            }
        }
    }
}

private extension UIViewController {
    var tabBars: [UITabBar] { ((self as? UITabBarController).map { [$0.tabBar] } ?? []) + children.flatMap(\.tabBars) }
}

private extension UIStepper {
    /// 高对比一档会把加减按钮画成一整块深灰，像是不能按，所以单独留在普通档
    @objc dynamic var keepsSoftTrack: Bool {
        get { traitOverrides.contains(UITraitAccessibilityContrast.self) }
        set { if newValue, !keepsSoftTrack { traitOverrides.accessibilityContrast = .normal } }
    }
}
