import SwiftUI

/// 配色。只有一种颜色：蓝，其余是黑白灰。App、小组件和手表共用
extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        #if os(watchOS)
        return Color(hex: dark)
        #else
        let l = UIColor(Color(hex: light)), d = UIColor(Color(hex: dark))
        return Color(UIColor { $0.userInterfaceStyle == .dark ? d : l })
        #endif
    }
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }

    /// 实心按钮、选中圈、进度条。深浅色都一样，上面放白字
    static let brand = Color(hex: 0x2C6BED)
    /// 浅蓝底：话筒、练过的日子、正在做的一组
    static let pale = pair(0xD2DFFB, 0x23365F)
    static let onPale = pair(0x1851B4, 0xD2DFFB)
    /// 人名、文字按钮和图标
    static let link = pair(0x1851B4, 0x8FB1F7)
    static let ink = pair(0x1B1B1B, 0xF0F0F0)
    static let ink2 = pair(0x5E5E5E, 0xB9B9B9)
    static let page = pair(0xFFFFFF, 0x121212)
    /// 灰底按钮和气泡
    static let fill = pair(0xE9E9E9, 0x2E2E2E)
    /// 卡片和输入框
    static let fill2 = pair(0xF6F6F6, 0x1F1F1F)
    static let hairline = pair(0xE9E9E9, 0x2E2E2E)
    /// 分段选择里浮起来的那块
    static let segment = pair(0xFFFFFF, 0x4A4A4A)
    /// 杠铃片、杠和没用到的配重片
    static let plate = pair(0x1B1B1B, 0xF0F0F0)
    static let sleeve = pair(0xB9B9B9, 0x5E5E5E)
    static let ghost = pair(0xDEDEDE, 0x3B3B3B)
    /// 只用于删除
    static let danger = pair(0xC62828, 0xFF7A70)
}
