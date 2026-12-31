import SwiftUI

// 全 App 共用的界面零件。配色见 Shared/Palette.swift，字体见 Typeface.swift。每页最多一个彩色按钮，其他按钮用灰底。

/// 滚动页面里的按钮一碰就有按下的样子。系统默认先等 150 毫秒，看手指是不是要滚动，点得快就像没点到。
/// 真的滚起来时系统会取消按下。加在滚动内容上，只用在以按钮为主的页面：输入框和开关上会变得滚不动
private struct AnswersTouches: UIViewRepresentable {
    let isOn: Bool
    final class Finder: UIView {
        var isOn = true { didSet { apply() } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }
        private func apply() {
            guard window != nil else { return }
            var view = superview
            while let v = view, !(v is UIScrollView) { view = v.superview }
            (view as? UIScrollView)?.delaysContentTouches = !isOn
        }
    }
    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Finder, context: Context) { if view.isOn != isOn { view.isOn = isOn } }
}
extension View {
    func answersTouchesAtOnce(_ isOn: Bool = true) -> some View { background { AnswersTouches(isOn: isOn).accessibilityHidden(true) } }
}

/// 让刚才的改动先显示出来，再做下面的重活。
/// 不能只睡 20 毫秒：主线程正忙时，画面还没更新就醒了，重活又排到前面去
@MainActor func nextFrame() async {
    await withCheckedContinuation { done in FrameClock.wait { done.resume() } }
}
@MainActor private final class FrameClock: NSObject {
    private var ticks = 0, done: (() -> Void)?, link: CADisplayLink?

    static func wait(_ done: @escaping () -> Void) {
        let clock = FrameClock()
        clock.done = done
        clock.link = CADisplayLink(target: clock, selector: #selector(tick))
        clock.link?.add(to: .main, forMode: .common)
        // 在后台时屏幕不刷新，不能一直等下去
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { clock.finish() }
    }
    /// 第一下时这一轮的改动可能还没交出去，第二下才肯定画过
    @objc private func tick() {
        ticks += 1
        if ticks == 2 { finish() }
    }
    private func finish() {
        link?.invalidate()
        link = nil
        done?()
        done = nil
    }
}

extension View {
    /// 弹窗里原地换了一页，没有重新打开，要告诉读屏。加在新的一页上：等它自己出来了再说，已经离开就不说
    func announcesScreen(_ isOn: Bool = true) -> some View {
        task {
            guard isOn else { return }
            await nextFrame()
            if !Task.isCancelled { AccessibilityNotification.ScreenChanged().post() }
        }
    }
}

/// 页面第一次打开时，屏幕外的和很重的部分晚一帧再排。不然点了要等整页排完，画面才开始动。
/// 弹窗和全屏页的底色还没有，用 color 先铺上。推进来的一页要写标题，和那一页自己的一样，它会跟着先滑进来
struct NextFrame<Content: View>: View {
    var color = Color.clear
    var title: String?
    var titleMode = NavigationBarItem.TitleDisplayMode.inline
    @State private var isReady = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        if isReady { content() } else {
            empty.task {
                await nextFrame()
                isReady = true
            }
        }
    }
    @ViewBuilder private var empty: some View {
        let color = color.ignoresSafeArea()
        if let title { color.navigationTitle(title).navigationBarTitleDisplayMode(titleMode) } else { color }
    }
}

extension View {
    /// 推进来的一页：先带着标题滑进来，内容下一帧再排
    func pushed(_ title: String, _ mode: NavigationBarItem.TitleDisplayMode = .inline) -> some View { NextFrame(color: .page, title: title, titleMode: mode) { self } }
}

extension View {
    /// 浮起来的卡片，上沿有一线亮光
    func card(padding: CGFloat = 16, radius: CGFloat = 18) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(radius: radius)
    }
    func surface(_ color: Color = .fill2, radius: CGFloat = 18) -> some View { background { Surface(color: color, radius: radius) } }
    /// 装卡片的托盘。里面的卡片圆角比它小 6，正好套住
    func tray(padding: CGFloat = 6) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tray, in: .rect(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Color.hairline.opacity(0.6)) }
    }
    /// 往下凹的格子
    func well(radius: CGFloat = 20) -> some View { background(Color.well.shadow(.inner(color: .wellShadow, radius: 3, y: 2)), in: .rect(cornerRadius: radius)) }
    /// 页面底色。底部给底栏留的空见 TabHost
    func pageBackground() -> some View { background(Color.page.ignoresSafeArea()) }
}

struct Surface: View {
    let color: Color, radius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        // 亮光是一圈往下变淡的边：先铺渐变，里面缩进 1 点再盖上卡片色。不用渐变去描边：那样每张卡片都要由主线程逐点画一张大图，滚动会丢帧
        // 影子会给每一层各画一次，所以只加在最底下那层和描边上
        shape.fill(LinearGradient(colors: [.rim, color], startPoint: .top, endPoint: .center)).shadow(color: .cardShadow, radius: 8, y: 5)
            .overlay { shape.inset(by: 1).fill(color) }
            .overlay { shape.strokeBorder(Color.cardLine).shadow(color: .cardShadow, radius: 8, y: 5) }
    }
}

extension Text {
    /// 一行字里数字和别的字样子不同。一段一段接起来，不用 AttributedString：系统转换它很慢，打开训练页、点加减、滚动朋友圈时都要等
    static func pieces(_ text: String, isNumber: (Character) -> Bool, style: (Text, Bool) -> Text) -> Text {
        var rest = text[...], result = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: 8)
        while let first = rest.first {
            let isBig = isNumber(first), piece = rest.prefix { isNumber($0) == isBig }
            result.appendInterpolation(style(Text(String(piece)), isBig))
            rest = rest[piece.endIndex...]
        }
        return Text(LocalizedStringKey(stringInterpolation: result))
    }
}

/// 按键的底：平的一块颜色。按下去整个键缩一点、变淡，见 `pressed`
struct KeyCap: View {
    var fill = Color.key
    var radius: CGFloat = 16
    var body: some View { RoundedRectangle(cornerRadius: radius).fill(fill) }
}
extension View {
    func pressed(_ isPressed: Bool) -> some View { scaleEffect(isPressed ? 0.965 : 1).opacity(isPressed ? 0.82 : 1) }
}

/// 一页里最重要的那个按钮
struct MainButtonStyle: ButtonStyle {
    enum Kind { case main, done, quiet }
    var kind = Kind.main
    var height: CGFloat = 56
    @Environment(\.isEnabled) private var isEnabled

    init(isQuiet: Bool = false, height: CGFloat = 56) { (kind, self.height) = (isQuiet ? .quiet : .main, height) }
    init(_ kind: Kind, height: CGFloat = 56) { (self.kind, self.height) = (kind, height) }

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed && isEnabled
        if kind == .done { key(configuration.label, isPressed).sinks(isPressed) } else { key(configuration.label, isPressed) }
    }
    private func key(_ label: some View, _ isPressed: Bool) -> some View {
        label
            .sized(height > 60 ? 21 : height > 46 ? 18 : 15, .semibold)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: height)
            .foregroundStyle(kind == .main ? Color.onBrand : kind == .done ? .onDone : .ink)
            .background { KeyCap(fill: kind == .main ? .brand : kind == .done ? .done : .key, radius: height > 46 ? 18 : 14) }
            .pressed(isPressed)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect(cornerRadius: 18))
    }
}

/// 小按钮；选中时浅蓝
struct PillButtonStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isOn ? .subheadline.weight(.semibold) : .subheadline)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .foregroundStyle(isOn ? Color.onPale : .ink)
            .background { KeyCap(fill: isOn ? .pale : .key, radius: 14) }
            .pressed(configuration.isPressed)
            .padding(.vertical, 2)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}

/// 和主按钮一样，但只有文字那么宽。空页面和列表里用
struct KeyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed && isEnabled
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.onBrand)
            .padding(.horizontal, 18)
            .frame(minHeight: 46)
            .background { KeyCap(fill: .brand, radius: 14) }
            .pressed(isPressed)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}
extension ButtonStyle where Self == KeyButtonStyle { static var key: KeyButtonStyle { KeyButtonStyle() } }

extension ButtonStyle where Self == MainButtonStyle {
    static var main: MainButtonStyle { MainButtonStyle() }
    static var quiet: MainButtonStyle { MainButtonStyle(.quiet) }
    /// 绿色，只用来「完成」一组
    static var go: MainButtonStyle { MainButtonStyle(.done) }
}
extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static func pill(on: Bool) -> PillButtonStyle { PillButtonStyle(isOn: on) }
}

/// 一行文字标签，选中的下面有一道短蓝线
struct TextTabs<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    @Namespace private var space

    var body: some View {
        // 一行都看得见：放不下先收紧，再把字缩小一档一档试，最后才左右滑
        ViewThatFits(in: .horizontal) {
            row(24)
            row(14)
            row(14).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            row(14).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            row(14).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            row(12).dynamicTypeSize(...DynamicTypeSize.large)
            ScrollView(.horizontal) { row(24) }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func row(_ spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { withAnimation(.snappy(duration: 0.2)) { selection = option.value } } label: {
                    Text(option.title)
                        .font(.callout.weight(on ? .bold : .medium))
                        .foregroundStyle(on ? Color.ink : .ink2)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.vertical, 8)
                        .frame(minWidth: 34, minHeight: 45)
                        .overlay(alignment: .bottom) { if on { Capsule().fill(Color.brand).frame(width: 21, height: 3).padding(.bottom, 1).matchedGeometryEffect(id: "line", in: space) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .answersTouchesAtOnce()
    }
}

/// 分段选择：灰底，选中的一段浮起来
struct SegmentPicker<Value: Hashable>: View {
    let title: String
    let options: [(value: Value, title: String)]
    /// 字前面的小图标，没有就只有字
    var symbols: [Value: String] = [:]
    @Binding var selection: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { withAnimation(.snappy(duration: 0.2)) { selection = option.value } } label: {
                    HStack(spacing: 5) {
                        if let symbol = symbols[option.value] { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                        Text(option.title).lineLimit(1).minimumScaleFactor(0.7)
                    }
                        .font(on ? .subheadline.weight(.semibold) : .subheadline)
                        .foregroundStyle(on ? Color.ink : .ink2)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background { if on { RoundedRectangle(cornerRadius: 11).fill(Color.segment).shadow(color: .popShadow, radius: 3, y: 2).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .well(radius: 15)
        // 夜间直接放在页面上时，槽和页面几乎一个颜色，靠这道边看出来
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Color.hairline) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// 列表里的一行：左边图，中间标题和说明
struct PlainRow<Icon: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    var detail = ""
    var height: CGFloat = 58
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium)).foregroundStyle(Color.ink).lineLimit(typeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                if !detail.isEmpty { Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(typeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading) }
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
    /// 标题旁边的总数，动作库用
    var count: Int?
    /// 标题前面放 App 的标志，只有第一页有
    var showsMark = false
    @ViewBuilder var trailing: Trailing
    init(_ title: String, count: Int? = nil, showsMark: Bool = false, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        (self.title, self.count, self.showsMark) = (title, count, showsMark)
        self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 10) {
            if showsMark { Image("Mark").resizable().frame(width: 35, height: 35).clipShape(.rect(cornerRadius: 11)).accessibilityHidden(true) }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).sized(30, .bold, as: .title).tracking(-0.6).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                if let count { Text("\(count)").font(.body.weight(.medium).monospacedDigit()).foregroundStyle(Color.ink2) }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 64)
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

/// 方形的小按钮，关闭弹窗这类地方用。菜单也用它当外观
struct SquareKey: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol).font(.callout.weight(.semibold)).foregroundStyle(Color.ink).frame(width: 36, height: 36)
            .background { KeyCap(radius: 12) }
            .frame(width: 48, height: 48)
            .contentShape(.rect)
    }
}
/// 44 点的圆按钮，放在页面标题右边。菜单也用它当外观
struct RoundKey: View {
    enum Kind { case gray, blue, clear }
    let symbol: String
    var kind = Kind.gray
    var body: some View {
        Image(systemName: symbol).font(.fixed(19, .medium)).foregroundStyle(kind == .blue ? Color.link : .ink).frame(width: 44, height: 44)
            .background { if kind != .clear { Circle().fill(kind == .blue ? Color.highlight : .key) } }
            .contentShape(.circle)
    }
}

/// 小节标题，右边可以放一句说明
struct SmallHeader: View {
    let title: String
    var detail = ""
    init(_ title: String, _ detail: String = "") { (self.title, self.detail) = (title, detail) }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
            Spacer(minLength: 8)
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.ink3) }
        }
        .padding(.horizontal, 8).padding(.top, 20).padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
            Text(title).font(.headline)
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
                            .background { KeyCap(fill: on ? .pale : .key, radius: 18) }
                            .frame(minHeight: 46)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .answersTouchesAtOnce()
        }
        .scrollIndicators(.hidden)
    }
}

struct StatTile: View {
    let value: String
    let label: String
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.din(22, relativeTo: .title3)).lineLimit(1).minimumScaleFactor(0.6)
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

/// 通用小数输入框（杠重、围度等）。重量请用 WeightField，它会换算单位。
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

/// 几行叠成的一张卡片，行自己带左右边距
struct RowGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 0) { content }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).surface() }
}

/// 设置和表单页：底色、行的颜色和别的页面一致
struct PageForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { Form { Group { content }.listRowBackground(Color.row) }.scrollContentBackground(.hidden).pageBackground() }
}
struct PageList<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { List { Group { content }.listRowBackground(Color.row) }.scrollContentBackground(.hidden).pageBackground() }
}
