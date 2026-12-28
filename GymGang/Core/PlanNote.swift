import Foundation

/// 官方计划自带的动作说明，和用户以前写的备注存在同一个字段里。
/// 训练中和列表里只显示官方写的；用户写过的留在数据库里，备份和同步照旧带着，但不再显示。
enum PlanNote {
    static var warmup: String { tr("先做 2 组轻重量热身") }
    static var easyPace: String { tr("能完整说一句话的强度") }
    static var newMax: String { tr("请人保护。前一次轻松就再加 2.5 kg，动作变形就停") }
    static func percent(_ text: String) -> String { tr("1RM 的 \(text)") }
    static func steady(_ text: String) -> String { tr("1RM 的 \(text)，动作放稳") }

    /// 是官方写的就原样返回，不是就返回空。计划按启用时的语言存，所以中英文都认
    static func official(_ note: String) -> String {
        guard !note.isEmpty else { return "" }
        let number = note.range(of: "[0-9.]+%", options: .regularExpression).map { String(note[$0]) }
        let isOfficial = AppLanguage.allCases.contains { language in
            AppLanguage.$scoped.withValue(language) {
                [warmup, easyPace, newMax].contains(note) || number.map { [percent($0), steady($0)].contains(note) } == true
            }
        }
        return isOfficial ? note : ""
    }
}
