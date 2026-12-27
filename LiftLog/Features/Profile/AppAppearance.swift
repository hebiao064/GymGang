import SwiftUI

/// 外观设置
enum AppAppearance: String, CaseIterable, Identifiable {
    static let key = "appearance"
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: tr("跟随系统")
        case .light: tr("浅色")
        case .dark: tr("深色")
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

    func body(content: Content) -> some View {
        content
            .onAppear(perform: apply)
            .onChange(of: appearance) { apply() }
            .onChange(of: phase) { if phase == .active { apply() } }
    }

    /// 直接设在窗口上：preferredColorScheme 改回「跟随系统」时，已经打开的弹窗不会跟着变
    private func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = appearance.style }
        }
    }
}
