import SwiftUI

/// 配色。App、小组件和手表共用
/// 分享出去的图固定用一套颜色和字体，不跟着外观和字号走。画图时包在 `Sharing.$isOn.withValue(true)` 里
enum Sharing { @TaskLocal static var isOn = false }

extension Color {
    // 全 App 的颜色只写在这个文件里，页面里只用名字。
    // 每一行依次是日间、夜间、分享图。日间不是把夜间反过来：底色是白的，灰都是中性的、不带紫；
    // 卡片靠浅灰托盘、细描边和影子分出来。蓝、绿加深后放白字，橙、金深一档。动作人偶的灰在 MotionColors 里。
    // 改日间的颜色后要跑 PaletteTests：文字和背景至少 4.5:1，图形至少 3:1。

    // 每种颜色只有一个意思：蓝是能按的和现在这一组，绿是做完了，橙是练过的日子，金只给新纪录。
    // 只看颜色分不清的地方，旁边都要有字或形状。

    /// 实心按钮、正在做的一组、练到的肌肉。上面放 onBrand
    static let brand = tone(0x0B74D0, 0x5AB9F9, 0x5AB9F9)
    static let onBrand = tone(0xFFFFFF, 0x06213A, 0x06213A)
    /// 浅蓝底：选中的小按钮
    static let pale = tone(0xD6E9FC, 0x1D3E57, 0xCFE9FC)
    static let onPale = tone(0x0A4680, 0xBFE4FD, 0x0A4F84)
    /// 今天练什么、正在练什么的大卡片，和它后面的刻度盘。日间是最浅的蓝，夜间和别的卡片一样深紫
    static let stage = tone(0xE6F1FD, 0x262133, 0xE6F1FD)
    static let stageLine = tone(0xB7D3EE, 0x40384F, 0xB7D3EE)
    /// 浅蓝卡片上还没做的一格
    static let stageGhost = tone(0xB4CDE6, 0x4F4663, 0xB4CDE6)
    /// 浅蓝的小块：今天、选中的标签、圆按钮
    static let highlight = tone(0xE6F1FD, 0x1D3E57, 0xE6F1FD)
    /// 人名、文字按钮和图标
    static let link = tone(0x0959A2, 0x7CC7FB, 0x0A62A3)
    /// 做完了
    static let done = tone(0x1E8740, 0x71D769, 0x71D769)
    static let onDone = tone(0xFFFFFF, 0x0B2A0C, 0x0B2A0C)
    static let donePale = tone(0xD6F2DA, 0x233922, 0xD9F3D6)
    static let doneInk = tone(0x14632A, 0x8BE183, 0x1B7021)
    /// 练过的日子。trainedDot 是浅灰底上的小点，日间要深一点才看得清
    static let trained = tone(0xE57100, 0xFF9F2E, 0xFF9F2E)
    static let trainedDot = tone(0xDA6600, 0xFF9F2E, 0xFF9F2E)
    static let onTrained = tone(0x2A1300, 0x3A1D00, 0x3A1D00)
    /// 热身组，比正式组淡
    static let warmup = pick(Color(hex: 0xDA6600).opacity(0.55), Color(hex: 0xFF9F2E).opacity(0.45), Color(hex: 0xFF9F2E).opacity(0.45))
    /// 动态卡片标题右边的柱子，一组一根。和小点一个颜色，调淡了，不抢标题和动作图
    static let setBar = pick(Color(hex: 0xDA6600).opacity(0.45), Color(hex: 0xFF9F2E).opacity(0.55), Color(hex: 0xFF9F2E).opacity(0.55))
    static let setBarWarmup = pick(Color(hex: 0xDA6600).opacity(0.22), Color(hex: 0xFF9F2E).opacity(0.27), Color(hex: 0xFF9F2E).opacity(0.27))
    /// 新纪录
    static let gold = tone(0xB88200, 0xF2C94C, 0xF2C94C)
    static let onGold = tone(0x1C1300, 0x2E2200, 0x2E2200)
    /// 列表里的小奖牌：浅金底，深金字
    static let goldPale = tone(0xFFF1C6, 0x403214, 0xFFF1C6)
    static let goldInk = tone(0x7A5200, 0xF7D777, 0x7A5200)
    /// 破纪录那一行扫过的光。日间底色是白的，白光看不见，用金色
    static let goldShine = pick(Color(hex: 0xF2B90F).opacity(0.5), Color(hex: 0xFFE7A3).opacity(0.38), .clear)

    static let ink = tone(0x14171A, 0xF7F5FB, 0x15101F)
    static let ink2 = tone(0x474C52, 0xB4AFC1, 0x5D576D)
    static let ink3 = tone(0x5C6269, 0x9891AB, 0x6E677F)

    // 从后到前四层：页面、托盘、卡片、能按的；well 是往下凹的格子
    static let page = tone(0xFFFFFF, 0x0E0A18, 0xE9E8F1)
    static let tray = tone(0xF5F6F7, 0x191524, 0xF4F3F9)
    /// 卡片。日间和页面一样是白的，要配描边或影子（`Surface` 已经带了）
    static let fill2 = tone(0xFFFFFF, 0x262133, 0xFFFFFF)
    /// 从下面升起来、浮在变暗的页面上的一页
    static let sheet = tone(0xFFFFFF, 0x191524, 0xFFFFFF)
    /// 直接铺在页面底色上、没有描边的：设置和表单里的行、输入框、未读消息。日间要用浅灰才看得出边界
    static let row = tone(0xF3F4F6, 0x262133, 0xFFFFFF)
    static let raised = tone(0xFFFFFF, 0x3A3349, 0xFFFFFF)
    static let well = tone(0xEBEDEF, 0x120E1C, 0xE4E2EC)
    /// 灰的按键，和进度条上还没做的一格
    static let key = tone(0xEEF0F3, 0x332D44, 0xE4E2EC)
    /// 气泡、输入框这类灰底
    static let fill = tone(0xE3E6E9, 0x3A3349, 0xDCD9E6)
    static let hairline = tone(0xDEE1E4, 0x2F2A3E, 0xDAD7E4)
    /// 卡片上沿的一线亮光
    static let rim = tone(0xFFFFFF, 0x3B354B, 0xFFFFFF)
    /// 卡片后面的大杠铃片
    static let disc = tone(0xF1F2F4, 0x2E283D, 0xF0EEF6)
    static let discGroove = tone(0xE2E5E8, 0x211C2E, 0xE1DEEB)
    /// 分段选择里浮起来的那块
    static let segment = tone(0xFFFFFF, 0x4A4260, 0xFFFFFF)
    /// 杠铃片、杠和没用到的配重片
    static let plate = tone(0x22262B, 0xE8E4F0, 0x2B2639)
    static let sleeve = tone(0x757C84, 0x6B6183, 0xA9A3BA)
    static let ghost = tone(0xBAC0C7, 0x453D57, 0xCFCBDB)
    /// 肌群图：身体、没练到的肌肉、垫在强调色下面的底（浅蓝才干净，不发灰）
    static let bodySkin = pick(Color(hex: 0xD5D8DC), generic(0.23, 0.20, 0.31), generic(0.85, 0.84, 0.89))
    static let bodyMuscle = pick(Color(hex: 0xB8BDC4), generic(0.30, 0.275, 0.39), generic(0.775, 0.76, 0.835))
    static let bodyBacking = pick(.white, generic(0.15, 0.13, 0.2), .white)
    /// 只用于删除
    static let danger = tone(0xB3261E, 0xFF7A70, 0xC62828)

    // 影子和描边。日间的影子更淡，另加一圈细线，白卡片、白按键放在白底上要靠它分开
    /// 卡片下面
    static let cardShadow = shade(0x000000, 0.09, night: 0.16)
    /// 凹进去的格子上沿
    static let wellShadow = shade(0x000000, 0.14, night: 0.28)
    /// 弹出一页时，后面的页面变暗
    static let scrim = shade(0x000000, 0.34, night: 0.5)
    /// 从底下升起来的面板
    static let panelShadow = shade(0x000000, 0.13, night: 0.45)
    /// 弹出的小面板、底栏和分段选择里浮起来的那块
    static let popShadow = shade(0x000000, 0.18, night: 0.2)
    /// 日间才有的细描边：卡片
    static let cardLine = shade(0x000000, 0.1, night: 0)

    #if !os(watchOS)
    // 状态和计时阶段。夜间用系统的颜色，日间换成深一档的
    static let good = system(0x14632A, .systemGreen)
    static let warn = system(0xA34A00, .systemOrange)
    static let bad = system(0xB3261E, .systemRed)
    /// 历史和详情里新纪录的奖杯
    static let trophy = system(0x725000, .systemOrange)
    static let phasePrepare = system(0xDA6600, .systemOrange)
    static let phaseWork = system(0x1E8740, .systemGreen)
    static let phaseRest = system(0x0B74D0, .systemBlue)
    static let phaseSetRest = system(0x6D42B8, .systemPurple)
    #endif
    /// 正在走的秒表上的停止键，上面放白字。日夜一样
    static let stop = Color(hex: 0xB3261E)

    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }

    /// 肌群图夜间和分享图的颜色是按「通用 RGB」定的，换成十六进制会差一点
    private static func generic(_ red: Double, _ green: Double, _ blue: Double) -> Color { Color(cgColor: CGColor(red: red, green: green, blue: blue, alpha: 1)) }

    #if os(watchOS)
    // 手表一直是黑底，只用夜间那一列
    private static func pick(_ day: Color, _ night: Color, _ share: Color) -> Color { night }
    private static func tone(_ day: UInt32, _ night: UInt32, _ share: UInt32) -> Color { Color(hex: night) }
    private static func shade(_ day: UInt32, _ alpha: Double, night: Double) -> Color { .black.opacity(night) }
    #else
    private static func pick(_ day: Color, _ night: Color, _ share: Color) -> Color {
        let (day, night, share) = (UIColor(day), UIColor(night), UIColor(share))
        return Color(UIColor { $0.userInterfaceStyle == .dark ? night : Sharing.isOn ? share : day })
    }
    private static func tone(_ day: UInt32, _ night: UInt32, _ share: UInt32) -> Color { pick(Color(hex: day), Color(hex: night), Color(hex: share)) }
    private static func shade(_ day: UInt32, _ alpha: Double, night: Double) -> Color { pick(Color(hex: day).opacity(alpha), .black.opacity(night), .black.opacity(night)) }
    private static func system(_ day: UInt32, _ night: UIColor) -> Color {
        let color = UIColor(Color(hex: day))
        return Color(UIColor { $0.userInterfaceStyle == .dark || Sharing.isOn ? night.resolvedColor(with: $0) : color })
    }
    #endif
}
