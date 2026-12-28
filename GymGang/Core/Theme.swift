import SwiftUI

// 全 App 共用的界面零件。配色见 Shared/Palette.swift。每页最多一个实心按钮，其他按钮用灰底。

extension View {
    /// 浅灰圆角卡片
    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.fill2, in: .rect(cornerRadius: 18))
    }
    /// 页面底色
    func pageBackground() -> some View { background(Color.page.ignoresSafeArea()) }
}

/// 一页里最重要的那个按钮
struct MainButtonStyle: ButtonStyle {
    /// 灰底：不是这一页的重点，例如「跳过休息」
    var isQuiet = false
    var height: CGFloat = 58
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(height > 50 ? .title3.weight(.semibold) : .body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(isQuiet ? Color.ink : .white)
            .background(isQuiet ? Color.fill : .brand, in: .capsule)
            .opacity(isEnabled ? configuration.isPressed ? 0.75 : 1 : 0.4)
            .contentShape(.capsule)
    }
}

/// 灰底小胶囊；选中时浅蓝
struct PillButtonStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isOn ? .callout.weight(.semibold) : .callout)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(isOn ? Color.onPale : .ink)
            .background(isOn ? Color.pale : .fill, in: .capsule)
            .opacity(isEnabled ? configuration.isPressed ? 0.6 : 1 : 0.4)
            .contentShape(.capsule)
    }
}

extension ButtonStyle where Self == MainButtonStyle {
    static var main: MainButtonStyle { MainButtonStyle() }
    static var quiet: MainButtonStyle { MainButtonStyle(isQuiet: true) }
}
extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(on: Bool) -> PillButtonStyle { PillButtonStyle(isOn: on) }
}

/// 分段选择：灰底，选中的一段浮起来
struct SegmentPicker<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { withAnimation(.snappy(duration: 0.2)) { selection = option.value } } label: {
                    Text(option.title)
                        .font(on ? .body.weight(.semibold) : .body)
                        .foregroundStyle(on ? Color.ink : .ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if on { Capsule().fill(Color.segment).shadow(color: .black.opacity(0.14), radius: 2, y: 1).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.fill, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// 列表里的一行：左边图，中间标题和说明
struct PlainRow<Icon: View, Trailing: View>: View {
    let title: String
    var detail = ""
    var height: CGFloat = 58
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(2).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.vertical, 6)
        .frame(minHeight: height)
        .contentShape(.rect)
    }
}
extension PlainRow where Trailing == EmptyView {
    init(title: String, detail: String = "", height: CGFloat = 58, @ViewBuilder icon: () -> Icon) {
        self.init(title: title, detail: detail, height: height, icon: icon) { EmptyView() }
    }
}

/// 页面顶部的大标题，代替系统导航栏
struct PageTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 52)
    }
}

/// 只有图标的按钮，点按范围 48
struct IconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) { (self.title, self.symbol, self.action) = (title, symbol, action) }
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(Color.ink).frame(width: 48, height: 48).contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }
}

/// 灰色的小节标题
struct SmallHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2).padding(.top, 22).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
    }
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
                            .foregroundStyle(on ? Color.onPale : .ink)
                            .background(on ? Color.pale : .fill, in: .capsule)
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
