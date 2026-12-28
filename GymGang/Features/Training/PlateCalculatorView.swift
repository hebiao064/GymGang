import SwiftData
import SwiftUI

/// 每种器材各记一个杠重，单位分 kg 和 lb 两套
enum BarWeight {
    static func key(_ equipment: Equipment, isPounds: Bool) -> String { "training.bar.\(isPounds ? "lb" : "kg").\(equipment.rawValue)" }

    /// 挂片器械和史密斯的配重差别很大，默认按 0 算
    static func fallback(_ equipment: Equipment, isPounds: Bool) -> Double {
        equipment == .barbell ? (isPounds ? 45 : 20) : 0
    }

    static func common(isPounds: Bool) -> [Double] { isPounds ? [0, 25, 35, 45, 55] : [0, 7, 10, 15, 20, 25] }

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
        _missing = AppStorage(wrappedValue: PlateRack.usuallyMissing(isPounds: isPounds), PlateRack.key(isPounds: isPounds))
        _targetKg = State(initialValue: initial)
    }

    private var label: String { isPounds ? "lb" : "kg" }
    private var target: Double { isPounds ? WeightUnit.lb.fromKg(targetKg) : targetKg }

    var body: some View {
        let result = PlateCalculator.solve(target: target, bar: bar, plates: PlateRack.plates(isPounds: isPounds, missing: missing))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BarbellView(plates: result?.perSide ?? [], isPounds: isPounds).frame(height: 112).padding(.vertical, 12)
                Text(result.map { $0.perSide.isEmpty ? tr("不用加片") : tr("每边 \(PlateRack.summary($0.perSide))") } ?? tr("目标重量比杠还轻"))
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity)
                if let result, abs(result.total - target) > 0.01 {
                    Text(tr("现有的片最接近 \(SetValues.number(result.total)) \(label)")).font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity).padding(.top, 4)
                }
                SmallHeader(tr("目标重量"))
                HStack {
                    WeightField(kg: $targetKg)
                    Text(unit.label).foregroundStyle(Color.ink2)
                }
                if weights.count > 1 { ChipPicker(options: weights.map { ($0, unit.text($0)) }, selection: $targetKg).padding(.top, 8) }
                SmallHeader(tr("杠重"))
                HStack {
                    DecimalField(title: tr("杠重"), value: $bar, fraction: 2, alignment: .center).fontWeight(.medium).fieldBox()
                    Text(label).foregroundStyle(Color.ink2)
                }
                ChipPicker(options: BarWeight.common(isPounds: isPounds).map { ($0, "\(SetValues.number($0)) \(label)") }, selection: $bar).padding(.top, 8)
                SmallHeader(tr("有哪些片"))
                PlateRackGrid(missing: $missing, isPounds: isPounds)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .pageBackground()
        .navigationTitle(tr("杠铃片计算器"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }
}

/// 「我的 → 杠铃和片」：用磅还是公斤，杠多重，健身房有哪些片
struct GymEquipmentView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SegmentPicker(title: tr("重量单位"), options: WeightUnit.allCases.reversed().map { ($0, $0.title) }, selection: $unit).padding(.top, 14)
                RackForm(isPounds: unit == .lb).id(unit == .lb)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .pageBackground()
        .navigationTitle(tr("杠铃和片"))
        .navigationBarTitleDisplayMode(.inline)
        // 小组件和手表也按这个单位显示
        .onChange(of: unit) { old, new in UnitSwitch.changed(from: old, to: new, in: context) }
    }

    private struct RackForm: View {
        let isPounds: Bool
        @AppStorage private var bar: Double
        @AppStorage private var missing: String

        init(isPounds: Bool) {
            self.isPounds = isPounds
            _bar = AppStorage(wrappedValue: BarWeight.fallback(.barbell, isPounds: isPounds), BarWeight.key(.barbell, isPounds: isPounds))
            _missing = AppStorage(wrappedValue: PlateRack.usuallyMissing(isPounds: isPounds), PlateRack.key(isPounds: isPounds))
        }

        var body: some View {
            let label = isPounds ? "lb" : "kg", options = BarWeight.common(isPounds: isPounds).filter { $0 > 0 }
            VStack(alignment: .leading, spacing: 0) {
                Menu {
                    Picker(tr("杠铃杆"), selection: $bar) {
                        ForEach(options.contains(bar) ? options : (options + [bar]).sorted(), id: \.self) { Text("\(PlateRack.text($0)) \(label)").tag($0) }
                    }
                } label: {
                    PlainRow(title: tr("杠铃杆"), detail: twin) { EmptyView() } trailing: {
                        Text("\(PlateRack.text(bar)) \(label)").foregroundStyle(Color.ink2)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.ink2)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
                SmallHeader(tr("你的健身房有哪些片"))
                PlateRackGrid(missing: $missing, isPounds: isPounds)
                Text(tr("点一下就能去掉或加上。只用你有的片来配重。")).font(.subheadline).foregroundStyle(Color.ink2).padding(.top, 12)
            }
        }

        private var twin: String {
            isPounds ? (bar == 45 ? tr("约等于 20 kg") : tr("约等于 \(PlateRack.text((bar / 2.2046).rounded())) kg")) : (bar == 20 ? tr("约等于 45 lb") : tr("约等于 \(PlateRack.text((bar * 2.2046).rounded())) lb"))
        }
    }
}

/// 点一下去掉或加上的片，按真实大小画
private struct PlateRackGrid: View {
    @Binding var missing: String
    let isPounds: Bool

    var body: some View {
        let on = PlateRack.plates(isPounds: isPounds, missing: missing), label = isPounds ? "lb" : "kg"
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
            ForEach(PlateRack.all(isPounds: isPounds), id: \.self) { plate in
                let has = on.contains(plate)
                Button { missing = PlateRack.toggled(plate, in: missing) } label: {
                    VStack(spacing: 2) {
                        PlateDisc(plate: plate, isPounds: isPounds, isOn: has)
                        Text("\(PlateRack.text(plate)) \(label)").font(.footnote).foregroundStyle(Color.ink2)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(PlateRack.text(plate)) \(label)")
                .accessibilityAddTraits(has ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: missing)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// 正面看一片：大字是本单位，小字是对应的另一种。没有的画成虚线
struct PlateDisc: View {
    let plate: Double
    let isPounds: Bool
    var isOn = true
    private let side: CGFloat = 76

    var body: some View {
        let size = side * CGFloat(PlateRack.size(plate, isPounds: isPounds).diameter) - 2, isBig = size > side * 0.54
        ZStack {
            if isOn { Circle().fill(Color.plate) } else { Circle().strokeBorder(Color.sleeve, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])) }
            if isBig {
                if isOn { Circle().strokeBorder(Color.page.opacity(0.25), lineWidth: 1).padding(size * 0.07) }
                Circle().fill(isOn ? Color.page : .clear).strokeBorder(isOn ? Color.clear : .sleeve, lineWidth: 1).frame(width: 7, height: 7)
                Text(PlateRack.text(plate)).font(.system(size: size * 0.22, weight: .bold)).offset(y: -size * 0.24)
                Text("\(PlateRack.text(PlateRack.twin(plate, isPounds: isPounds))) \(isPounds ? "KG" : "LB")").font(.system(size: max(8.5, size * 0.12), weight: .semibold)).offset(y: size * 0.22)
            } else {
                Text(PlateRack.text(plate)).font(.system(size: max(9, size * 0.32), weight: .bold))
            }
        }
        .foregroundStyle(isOn ? Color.page : .ink2)
        .frame(width: size, height: size)
        .frame(width: side, height: side)
    }
}
