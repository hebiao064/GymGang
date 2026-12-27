import SwiftUI

/// 每种器材各记一个杠重，单位分 kg 和 lb 两套
enum BarWeight {
    static func key(_ equipment: Equipment, isPounds: Bool) -> String { "training.bar.\(isPounds ? "lb" : "kg").\(equipment.rawValue)" }

    /// 挂片器械和史密斯的配重差别很大，默认按 0 算
    static func fallback(_ equipment: Equipment, isPounds: Bool) -> Double {
        equipment == .barbell ? (isPounds ? 45 : 20) : 0
    }

    static func current(for equipment: Equipment, unit: WeightUnit) -> Double {
        let pounds = unit == .lb
        let value = UserDefaults.standard.object(forKey: key(equipment, isPounds: pounds)) as? Double ?? fallback(equipment, isPounds: pounds)
        return pounds ? WeightUnit.lb.toKg(value) : value
    }
}

struct PlateCalculatorView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let equipment: Equipment
    /// 本动作各组的重量，作为快捷选项
    let weights: [Double]
    let initial: Double

    var body: some View {
        // 换单位后杠重和可用片是另一套，重建整个表单
        PlateCalculatorForm(isPounds: unit == .lb, equipment: equipment, weights: weights, initial: initial).id(unit == .lb)
    }
}

private struct PlateCalculatorForm: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage private var bar: Double
    /// 用户没有的片，逗号分隔
    @AppStorage private var missing: String
    @State private var targetKg: Double
    private let isPounds: Bool
    private let weights: [Double]

    init(isPounds: Bool, equipment: Equipment, weights: [Double], initial: Double) {
        self.isPounds = isPounds
        self.weights = Array(Set(weights.filter { $0 > 0 })).sorted()
        _bar = AppStorage(wrappedValue: BarWeight.fallback(equipment, isPounds: isPounds), BarWeight.key(equipment, isPounds: isPounds))
        _missing = AppStorage(wrappedValue: "", "training.missingPlates.\(isPounds ? "lb" : "kg")")
        _targetKg = State(initialValue: initial)
    }

    private var label: String { isPounds ? "lb" : "kg" }
    private var allPlates: [Double] { isPounds ? PlateCalculator.lbPlates : PlateCalculator.kgPlates }
    private var missingSet: Set<String> { Set(missing.split(separator: ",").map(String.init)) }
    private var plates: [Double] { allPlates.filter { !missingSet.contains(SetValues.number($0)) } }
    private var target: Double { isPounds ? WeightUnit.lb.fromKg(targetKg) : targetKg }

    var body: some View {
        let result = PlateCalculator.solve(target: target, bar: bar, plates: plates)
        Form {
            Section {
                VStack(spacing: 12) {
                    if let result {
                        BarbellSide(plates: result.perSide)
                        Text(result.perSide.isEmpty ? tr("不用加片") : tr("每侧 ") + summary(result.perSide))
                            .font(.headline)
                            .multilineTextAlignment(.center)
                        if abs(result.total - target) > 0.01 {
                            Text(tr("现有的片最接近 \(SetValues.number(result.total)) \(label)")).font(.subheadline).foregroundStyle(.orange)
                        }
                    } else {
                        Text(tr("目标重量比杠还轻")).foregroundStyle(.secondary).frame(minHeight: 80)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section(tr("目标重量")) {
                HStack {
                    WeightField(kg: $targetKg)
                    Text(unit.label).foregroundStyle(.secondary)
                }
                .listRowSeparator(.hidden)
                if weights.count > 1 {
                    ChipPicker(options: weights.map { ($0, unit.text($0)) }, selection: $targetKg)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 0))
                }
            }
            Section(tr("杠重")) {
                HStack {
                    DecimalField(title: tr("杠重"), value: $bar, fraction: 2, alignment: .center).fontWeight(.medium).fieldBox()
                    Text(label).foregroundStyle(.secondary)
                }
                .listRowSeparator(.hidden)
                ChipPicker(options: (isPounds ? [0, 25, 35, 45, 55] : [0, 7, 10, 15, 20, 25]).map { ($0, "\(SetValues.number($0)) \(label)") }, selection: $bar)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 0))
            }
            Section(tr("可用的片（\(label)）")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                    ForEach(allPlates, id: \.self) { plate in
                        let on = plates.contains(plate)
                        Button { toggle(plate) } label: {
                            Text(SetValues.number(plate))
                                .font(.body.monospacedDigit().weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? Color.accentColor : .secondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(on ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle(tr("杠铃片计算器"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    /// 「20×2 + 5」
    private func summary(_ plates: [Double]) -> String {
        Set(plates).sorted(by: >).map { size in
            let n = plates.filter { $0 == size }.count
            return SetValues.number(size) + (n > 1 ? "×\(n)" : "")
        }
        .joined(separator: " + ") + " \(label)"
    }

    private func toggle(_ plate: Double) {
        var set = missingSet
        let key = SetValues.number(plate)
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        missing = set.sorted().joined(separator: ",")
    }
}

/// 杠铃一侧的示意图，从里到外由大到小
private struct BarbellSide: View {
    let plates: [Double]

    var body: some View {
        let largest = max(plates.first ?? 1, 1)
        HStack(spacing: 2) {
            Capsule().fill(Color(.systemGray3)).frame(width: 40, height: 10)
            RoundedRectangle(cornerRadius: 2).fill(Color(.systemGray)).frame(width: 8, height: 26)
            // 片特别多时只画前 10 片，数量以文字为准
            ForEach(Array(plates.prefix(10).enumerated()), id: \.offset) { _, plate in
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.accentColor.opacity(0.45 + 0.55 * plate / largest))
                    .frame(width: 18, height: 36 + 54 * plate / largest)
            }
            Capsule().fill(Color(.systemGray3)).frame(width: 28, height: 10)
        }
        .frame(height: 92)
        .accessibilityHidden(true)
    }
}
