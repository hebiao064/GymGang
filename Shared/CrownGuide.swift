import Foundation

/// 手表上第一次用时的引导：教人转表冠改数，边做边学。只记在手表本机，不同步，也不碰训练数据。
///
/// 先教转表冠；转过一格再教点重量；点了重量并转过，或者直接点「完成」，就结束，以后不再出现。
struct CrownGuide: Codable, Equatable {
    enum Step: String, Codable { case turn, weight, done }
    enum Hint: Equatable { case turn, tapWeight }

    /// 一直没转过表冠的，最多在这么多组里出现
    static let setLimit = 3
    static let finished = CrownGuide(step: .done, hasTurned: true)

    private(set) var step = Step.turn
    /// 用表冠改过数。改过一次就不用再提醒
    private(set) var hasTurned = false
    private(set) var seen: [String] = []

    /// 某一组显示在屏幕上
    mutating func appear(on set: String) {
        guard step == .turn, !seen.contains(set) else { return }
        if seen.count < Self.setLimit { seen.append(set) } else { step = .done }
    }

    /// 转表冠改了一格。返回 true 时夸一句
    mutating func turned(isWeight: Bool, hasWeight: Bool) -> Bool {
        hasTurned = true
        switch step {
        case .turn: step = isWeight || !hasWeight ? .done : .weight
        case .weight where isWeight: step = .done
        default: return false
        }
        return true
    }

    /// 点了「完成」
    mutating func completed() {
        if step == .weight || seen.count >= Self.setLimit { step = .done }
    }

    /// 现在该提示什么。没有重量的动作不教点重量
    func hint(isWeight: Bool, hasWeight: Bool) -> Hint? {
        switch step {
        case .turn: .turn
        case .weight: hasWeight ? (isWeight ? .turn : .tapWeight) : nil
        case .done: nil
        }
    }

    /// 引导过去了却一次都没转过：点了某一格又停住时，再提示一下
    var shouldRemind: Bool { step == .done && !hasTurned }
}
