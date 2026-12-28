import SwiftUI

/// 重量输入框：内部存 kg，按用户选择的单位显示
struct WeightField: View {
    @Binding var kg: Double
    @AppStorage("unit") private var unit = WeightUnit.kg
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.decimalPad)
            .numberFieldStyle()
            .focused($focused)
            // 输入框四周的留白也能点
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .accessibilityLabel(tr("重量，单位 \(unit.label)"))
            .onAppear { text = unit.number(kg) }
            .onChange(of: text) { if focused, let value = unit.parse(text) { kg = value } }
            .onChange(of: kg) { if !focused { text = unit.number(kg) } }
            .onChange(of: unit) { text = unit.number(kg) }
            // 聚焦时清掉 0，方便直接输入
            .onChange(of: focused) { text = focused && kg == 0 ? "" : unit.number(kg) }
    }
}

struct RepsField: View {
    @Binding var reps: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.numberPad)
            .numberFieldStyle()
            .focused($focused)
            // 输入框四周的留白也能点
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .accessibilityLabel(tr("次数"))
            .onAppear { text = String(reps) }
            .onChange(of: text) {
                guard focused else { return }
                if text.isEmpty { reps = 0 } else if let v = Int(text), (0...999).contains(v) { reps = v }
            }
            .onChange(of: reps) { if !focused { text = String(reps) } }
            .onChange(of: focused) { text = focused && reps == 0 ? "" : String(reps) }
    }
}

extension View {
    func numberFieldStyle() -> some View {
        multilineTextAlignment(.center)
            .font(.body.monospacedDigit().weight(.medium))
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .fieldBox()
    }

    func fieldBox() -> some View {
        frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
    }
}

/// 时长：点开后用滚轮选时、分、秒
struct DurationField: View {
    @Binding var seconds: Int
    /// 不为 0 时是训练页上的大号数字，没有底框
    var size: CGFloat = 0
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            let text = Text(durationText(TimeInterval(seconds))).monospacedDigit().foregroundStyle(seconds == 0 ? .secondary : .primary)
            if size > 0 {
                text.font(.system(size: size, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5).contentShape(.rect)
            } else {
                text.font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.6).fieldBox()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("时长"))
        .accessibilityValue(durationText(TimeInterval(seconds)))
        .popover(isPresented: $picking) {
            HStack(spacing: 0) {
                wheel(tr("时"), 0..<24, unit: 3600)
                wheel(tr("分"), 0..<60, unit: 60)
                wheel(tr("秒"), 0..<60, unit: 1)
            }
            .frame(width: 280, height: 190)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func wheel(_ title: String, _ range: Range<Int>, unit: Int) -> some View {
        let size = unit == 3600 ? 24 : 60
        let part = Binding<Int>(
            get: { min(seconds / unit % size, range.upperBound - 1) },
            set: { seconds += ($0 - seconds / unit % size) * unit }
        )
        return Picker(title, selection: part) {
            ForEach(range, id: \.self) { Text("\($0) \(title)").tag($0) }
        }
        .pickerStyle(.wheel)
        .accessibilityLabel(title)
    }
}

/// 距离、坡度等带单位的小数
struct UnitDecimalField: View {
    let title: String
    let unit: String
    @Binding var value: Double
    var fraction = 1

    var body: some View {
        HStack(spacing: 4) {
            DecimalField(title: title, value: $value, fraction: fraction).fontWeight(.medium)
            Text(unit).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .fieldBox()
    }
}

/// 改训练、模板名称的输入框：显示翻译后的名称，没改动就保留原名
struct NameField: View {
    let title: String
    @Binding var name: String
    @State private var text: String

    init(_ title: String, name: Binding<String>) {
        self.title = title
        _name = name
        _text = State(initialValue: trName(name.wrappedValue))
    }

    var body: some View {
        TextField(title, text: $text)
            .onChange(of: text) { if text != trName(name) { name = text } }
            .onChange(of: name) { if name != text, trName(name) != text { text = trName(name) } }
    }
}

/// 训练感受 1...5，0 表示没填。再点一次已选中的可清除。
struct FeelingPicker: View {
    @Binding var feeling: Int
    static var titles: [String] { [tr("很累"), tr("偏累"), tr("一般"), tr("不错"), tr("很棒")] }
    private static let icons = ["battery.0percent", "battery.25percent", "battery.50percent", "battery.75percent", "battery.100percent"]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { value in
                let on = feeling == value
                Button { feeling = on ? 0 : value } label: {
                    VStack(spacing: 4) {
                        Image(systemName: Self.icons[value - 1]).font(.title3)
                        Text(Self.titles[value - 1]).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(on ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("感受：\(Self.titles[value - 1])"))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

enum TrainingKeyboard {
    @MainActor static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
