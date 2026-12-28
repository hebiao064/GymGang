import SwiftUI

/// 配色。App、小组件和手表共用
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

    // 每种颜色只有一个意思：蓝是能按的和现在这一组，绿是做完了，橙是练过的日子，金只给新纪录。
    // 只看颜色分不清的地方，旁边都要有字或形状。

    /// 实心按钮、正在做的一组、练到的肌肉。深浅色都一样，上面放 onBrand
    static let brand = Color(hex: 0x5AB9F9)
    static let brandEdge = Color(hex: 0x3397DB)
    static let onBrand = Color(hex: 0x06213A)
    /// 浅蓝底：选中的小按钮
    static let pale = pair(0xCFE9FC, 0x1D3E57)
    static let onPale = pair(0x0A4F84, 0xBFE4FD)
    /// 人名、文字按钮和图标
    static let link = pair(0x0A62A3, 0x7CC7FB)
    /// 做完了
    static let done = Color(hex: 0x71D769)
    static let doneEdge = Color(hex: 0x4CAB45)
    static let onDone = Color(hex: 0x0B2A0C)
    static let donePale = pair(0xD9F3D6, 0x233922)
    static let doneInk = pair(0x1B7021, 0x8BE183)
    /// 练过的日子
    static let trained = Color(hex: 0xFF9F2E)
    static let onTrained = Color(hex: 0x3A1D00)
    /// 新纪录
    static let gold = Color(hex: 0xF2C94C)
    static let onGold = Color(hex: 0x2E2200)

    static let ink = pair(0x15101F, 0xF7F5FB)
    static let ink2 = pair(0x5D576D, 0xB4AFC1)
    static let ink3 = pair(0x6E677F, 0x9891AB)

    // 从后到前四层：页面、托盘、卡片、能按的；well 是往下凹的格子
    static let page = pair(0xE9E8F1, 0x0E0A18)
    static let tray = pair(0xF4F3F9, 0x191524)
    /// 卡片和输入框
    static let fill2 = pair(0xFFFFFF, 0x262133)
    static let raised = pair(0xFFFFFF, 0x3A3349)
    static let well = pair(0xE4E2EC, 0x120E1C)
    /// 灰底按钮和气泡
    static let fill = pair(0xDCD9E6, 0x3A3349)
    static let hairline = pair(0xDAD7E4, 0x2F2A3E)
    /// 卡片上沿的一线亮光、按钮下面的厚度
    static let rim = pair(0xFFFFFF, 0x3B354B)
    static let lip = pair(0xC9C5D6, 0x0B0813)
    /// 卡片后面的大杠铃片
    static let disc = pair(0xF0EEF6, 0x2E283D)
    static let discGroove = pair(0xE1DEEB, 0x211C2E)
    /// 分段选择里浮起来的那块
    static let segment = pair(0xFFFFFF, 0x4A4260)
    /// 杠铃片、杠和没用到的配重片
    static let plate = pair(0x2B2639, 0xE8E4F0)
    static let sleeve = pair(0xA9A3BA, 0x6B6183)
    static let ghost = pair(0xCFCBDB, 0x453D57)
    /// 只用于删除
    static let danger = pair(0xC62828, 0xFF7A70)
}
