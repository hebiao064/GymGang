import SwiftUI

/// 用按钮改数值前先收起键盘，否则 DecimalField 聚焦时不会刷新文字
@MainActor func dietEndEditing() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// 圆环进度。goal 为 0 时只画底环。
struct ProgressRing<Center: View>: View {
    let progress: Double
    var lineWidth: CGFloat = 12
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(progress > 1.1 ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center.padding(lineWidth + 4)
        }
        .padding(lineWidth / 2)
        .animation(.snappy, value: progress)
    }
}

struct ProgressBar: View {
    let progress: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule()
                    .fill(progress > 1.2 ? Color.orange : Color.accentColor)
                    .frame(width: progress <= 0 ? 0 : max(6, geo.size.width * min(1, progress)))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// 三大营养素的一行小字
struct MacroLine: View {
    let nutrition: Nutrition
    var body: some View {
        Text(tr("蛋白质 \(DietText.one(nutrition.protein)) · 碳水 \(DietText.one(nutrition.carbs)) · 脂肪 \(DietText.one(nutrition.fat))"))
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }
}

/// 热量 + 三大营养素
struct NutritionTiles: View {
    let nutrition: Nutrition
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { tiles }
            Grid(horizontalSpacing: 8, verticalSpacing: 12) {
                GridRow { kcal; protein }
                GridRow { carbs; fat }
            }
        }
    }
    @ViewBuilder private var tiles: some View { kcal; protein; carbs; fat }
    private var kcal: some View { StatTile(value: DietText.int(nutrition.kcal), label: tr("千卡")) }
    private var protein: some View { StatTile(value: DietText.one(nutrition.protein), label: tr("蛋白质 克")) }
    private var carbs: some View { StatTile(value: DietText.one(nutrition.carbs), label: tr("碳水 克")) }
    private var fat: some View { StatTile(value: DietText.one(nutrition.fat), label: tr("脂肪 克")) }
}

/// 表单里的「标题 —— 数字 单位」
struct NumberRow: View {
    let title: String
    var unit = ""
    @Binding var value: Double
    var fraction = 1

    var body: some View {
        HStack {
            Text(title)
            DecimalField(title: unit.isEmpty ? title : tr("\(title)，单位\(unit)"), value: $value, fraction: fraction)
                .frame(minWidth: 60)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
        .frame(minHeight: 32)
    }
}

/// 份量输入：选单位、填数量、快捷值。对外只暴露克数。
struct PortionInput: View {
    let units: [PortionUnit]
    @Binding var grams: Double
    @State private var unit: PortionUnit
    @State private var amount: Double

    init(units: [PortionUnit], grams: Binding<Double>) {
        self.units = units
        _grams = grams
        // 刚好是常用份量的 1/4 倍数时按份显示，否则按克
        let serving = units.first(where: \.isServing)
        let ratio = serving.map { grams.wrappedValue / $0.grams } ?? 0
        let useServing = ratio > 0 && ratio <= 20 && abs(ratio * 4 - (ratio * 4).rounded()) < 0.001
        _unit = State(initialValue: useServing ? serving! : units[0])
        _amount = State(initialValue: useServing ? ratio : grams.wrappedValue)
    }

    private var isBase: Bool { unit.grams == 1 }
    private var step: Double { isBase ? 10 : 0.5 }
    private var quick: [Double] { isBase ? [50, 100, 150, 200, 250] : [0.5, 1, 1.5, 2, 3] }

    var body: some View {
        VStack(spacing: 14) {
            ChipPicker(options: units.map { ($0, $0.grams == 1 ? $0.title : "\($0.title) \(DietText.one($0.grams)) \(units[0].title)") }, selection: $unit)
            HStack(spacing: 12) {
                stepButton("minus", tr("减少")) { set(max(0, amount - step)) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    DecimalField(title: tr("份量，单位\(unit.title)"), value: $amount, fraction: 2)
                        .font(.title.bold())
                        .minimumScaleFactor(0.5)
                    Text(unit.title).font(.headline).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                stepButton("plus", tr("增加")) { set(amount + step) }
            }
            HStack(spacing: 8) {
                ForEach(quick, id: \.self) { value in
                    Button { set(value) } label: {
                        Text(DietText.one(value))
                            .font(.subheadline.monospacedDigit().weight(amount == value ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(DietText.one(value)) \(unit.title)")
                    .accessibilityAddTraits(amount == value ? .isSelected : [])
                }
            }
        }
        .onChange(of: amount) { grams = amount * unit.grams }
        // 换单位时保持总克数不变
        .onChange(of: unit) { set((grams / unit.grams * 100).rounded() / 100) }
    }

    private func set(_ value: Double) {
        dietEndEditing()
        amount = value
    }

    private func stepButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline).frame(width: 48, height: 48).background(Color(.tertiarySystemFill), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 食物数值的统一说明
var foodReferenceNote: String { tr("营养数值为常见参考值，实际会因品种、产地和做法不同而有差异。") }
