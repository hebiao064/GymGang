import SwiftUI

// 加减重量，一下变多少。整个 App 只在这里定：训练页、模板、语音和发给手表的资料都从这里取。
//
// 先后：用户给这个动作选过的 > 按动作和器材定的默认值 > 通用的 5 磅 / 2.5 公斤。
// 磅和公斤各定各的、各记各的，从不互相换算，所以不会出现 4.54 这样的数。

struct WeightStep: Equatable {
    var lb: Double, kg: Double

    // MARK: 默认值

    /// 没有特别规定的：绳索、哑铃、T 杠（只挂一头）、自重加重、弹力带
    static let standard = WeightStep(lb: LoadStep.standard(isPounds: true), kg: LoadStep.standard(isPounds: false))
    /// 两边一起加片，每边 5 磅 / 2.5 公斤
    static let bothSides = WeightStep(lb: 10, kg: 5)
    /// 插片器械的一片多半是 10 磅 / 5 公斤
    static let stack = WeightStep(lb: 10, kg: 5)
    /// 壶铃一号差 5 磅，公斤的差 4 公斤
    static let kettlebell = WeightStep(lb: 5, kg: 4)

    static func preset(_ equipment: Equipment, muscle: Muscle, secondary: [Muscle]) -> WeightStep {
        switch equipment {
        case .plateLoaded: bothSides
        case .barbell, .smith: isLight(muscle, secondary) ? standard : bothSides
        case .machine: isLight(muscle, secondary) ? standard : stack
        case .kettlebell: kettlebell
        case .dumbbell, .tBar, .cable, .band, .bodyweight, .cardioMachine, .other: standard
        }
    }
    /// 推举、弯举、侧平举这类肩和手臂的动作用得轻，一下 10 磅太多。带上胸的（窄距卧推）和卧推一样重，不算
    private static func isLight(_ muscle: Muscle, _ secondary: [Muscle]) -> Bool {
        [.shoulders, .biceps, .triceps, .forearms].contains(muscle) && !secondary.contains(.chest)
    }

    // MARK: 可选的

    static func options(isPounds: Bool) -> [Double] { isPounds ? [1, 2.5, 5, 10, 20, 25, 45] : [0.5, 1, 1.25, 2.5, 5, 10, 20] }
    /// 面板上的七档。默认值不在常用档里（壶铃的 4 公斤）时加进来，去掉最小的
    static func options(_ unit: WeightUnit, including preset: Double) -> [Double] {
        let all = options(isPounds: unit == .lb).map { shown($0, unit) }
        return Array(Set(all + [preset]).sorted().suffix(all.count))
    }

    /// 自己填的数。空的、0 和大得离谱的不要
    static func parse(_ text: String) -> Double? {
        guard let value = WeightUnit.kg.parse(text).map({ ($0 * 100).rounded() / 100 }), value >= 0.1, value <= 200 else { return nil }
        return value
    }

    // MARK: 用户选过的

    /// 一个单位一份：「bench_press:10,squat:20」。斤用公斤那份
    static func key(isPounds: Bool) -> String { "training.steps.\(isPounds ? "lb" : "kg")" }

    static func read(_ book: String) -> [String: Double] {
        Dictionary(book.split(separator: ",").compactMap { item in
            let parts = item.split(separator: ":")
            guard parts.count == 2, let value = Double(parts[1]), value > 0 else { return nil }
            return (String(parts[0]), value)
        }, uniquingKeysWith: { $1 })
    }

    /// step 为空就是恢复默认
    static func choose(_ step: Double?, for exercise: Exercise, unit: WeightUnit, in defaults: UserDefaults = .standard) {
        let key = key(isPounds: unit == .lb)
        var book = read(defaults.string(forKey: key) ?? "")
        book[exercise.refKey] = step.map { unit == .jin ? $0 / 2 : $0 }
        defaults.set(book.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","), forKey: key)
    }

    /// 1 公斤就是 2 斤，正好是整数，不用另记一份
    fileprivate static func shown(_ kg: Double, _ unit: WeightUnit) -> Double { unit == .jin ? kg * 2 : kg }
}

extension Exercise {
    /// 没选过时加减一下变多少，按显示的单位
    func presetStep(_ unit: WeightUnit) -> Double {
        let preset = WeightStep.preset(equipment, muscle: muscle, secondary: secondary)
        return unit == .lb ? preset.lb : WeightStep.shown(preset.kg, unit)
    }
    /// 加减一下变多少，按显示的单位
    func step(_ unit: WeightUnit, _ defaults: UserDefaults = .standard) -> Double {
        step(unit, chosen: defaults.string(forKey: WeightStep.key(isPounds: unit == .lb)) ?? "")
    }
    fileprivate func step(_ unit: WeightUnit, chosen book: String) -> Double {
        WeightStep.read(book)[refKey].map { WeightStep.shown($0, unit) } ?? presetStep(unit)
    }
}

/// 界面里用：选了新的刻度，画面马上跟着变
@propertyWrapper
struct StepSizes: DynamicProperty {
    @AppStorage(WeightStep.key(isPounds: true)) private var lb = ""
    @AppStorage(WeightStep.key(isPounds: false)) private var kg = ""

    var wrappedValue: (Exercise?, WeightUnit) -> Double {
        let (lb, kg) = (lb, kg)
        return { exercise, unit in exercise?.step(unit, chosen: unit == .lb ? lb : kg) ?? LoadStep.standard(isPounds: unit == .lb, isJin: unit == .jin) }
    }
}
