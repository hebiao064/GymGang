import SwiftUI

// 全 App 共用的界面零件。颜色只用系统语义色 + accentColor，深浅色自动适配。

extension View {
    /// 白底圆角卡片
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
    }
    /// 页面底色
    func pageBackground() -> some View { background(Color(.systemGroupedBackground).ignoresSafeArea()) }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        HStack {
            Text(title).font(.title3.bold())
            Spacer()
            trailing
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// 横向滚动的单选胶囊
struct ChipPicker<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(options, id: \.value) { option in
                    let on = option.value == selection
                    Button { selection = option.value } label: {
                        Text(option.title)
                            .font(.subheadline.weight(on ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(on ? Color(.systemBackground) : Color.primary)
                            .background(on ? Color.primary : Color(.tertiarySystemFill), in: .capsule)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 图表选中时的浮层
struct ChartTip: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.bold().monospacedDigit()).foregroundStyle(.primary)
        }
        .padding(8)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
    }
}

/// 通用小数输入框（饮食、围度等）。重量请用 WeightField，它会换算单位。
struct DecimalField: View {
    let title: String
    @Binding var value: Double
    var fraction = 1
    var alignment = TextAlignment.trailing
    @State private var text = ""
    @FocusState private var focused: Bool

    private var formatted: String {
        value.formatted(.number.precision(.fractionLength(0...fraction)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(alignment)
            .monospacedDigit()
            .focused($focused)
            .accessibilityLabel(title)
            .onAppear { text = value == 0 ? "" : formatted }
            .onChange(of: text) {
                guard focused else { return }
                let s = text.replacingOccurrences(of: ",", with: ".")
                if s.isEmpty { value = 0 } else if let v = Double(s), v.isFinite, v >= 0 { value = v }
            }
            .onChange(of: value) { if !focused { text = value == 0 ? "" : formatted } }
            .onChange(of: focused) { if !focused { text = value == 0 ? "" : formatted } }
    }
}
