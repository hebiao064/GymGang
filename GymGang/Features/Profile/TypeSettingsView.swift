import SwiftUI

/// 「字体大小」和「字体」：上面是训练页的一小块，点了下面马上变
struct TypeSettingsView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    private var settings: TypeSettings { .shared }

    var body: some View {
        VStack(spacing: 0) {
            preview.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SmallHeader(tr("字体大小"))
                    sizes.card(padding: 12).tray()
                    SmallHeader(tr("字体"))
                    faces.tray()
                    Text(tr("只改这台手机上的 App。锁屏、小组件、手表和分享出去的成绩图不变。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.top, 14)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
        }
        .pageBackground()
        .navigationTitle(tr("字体和大小"))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: settings.face)
        .sensoryFeedback(.selection, trigger: settings.size)
    }

    // MARK: 预览

    private var preview: some View {
        let weight = unit == .lb ? "135" : unit.number(60), side = unit == .lb ? "45" : unit.number(20)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(trName("杠铃卧推")).font(.title3.weight(.semibold)).foregroundStyle(Color.ink) // l10n: 内置动作名
                Spacer(minLength: 0)
                Text(tr("第 \(3) 组")).font(.subheadline).foregroundStyle(Color.ink2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            HStack(spacing: 8) {
                number(weight, unit.label)
                number("10", tr("次", "reps unit"))
            }
            Text(tr("每边 \(side) \(unit.label)，做完休息 2 分钟")).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.8)
        }
        .card(padding: 14)
        .tray()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("typePreview")
    }
    private func number(_ value: String, _ label: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 4) {
            Text(value).font(.din(fixed: 52)).foregroundStyle(Color.ink)
            Text(label).font(.subheadline).foregroundStyle(Color.ink2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .frame(height: 64)
        .well(radius: 16)
    }

    // MARK: 大小

    private var sizes: some View {
        VStack(spacing: 10) {
            Toggle(tr("跟随系统", "type size"), isOn: Binding { settings.size == .system } set: { settings.size = $0 ? .system : .nearest(to: UIApplication.shared.preferredContentSizeCategory) })
                .tint(Color.brand)
                .foregroundStyle(Color.ink)
                .frame(minHeight: 40)
                .padding(.horizontal, 4)
            HStack(spacing: 8) {
                ForEach(TypeSize.steps) { step in
                    let on = settings.size == step
                    Button { settings.size = step } label: {
                        VStack(spacing: 2) {
                            Text(tr("字")).font(.fixed(step.sample, .semibold)).frame(height: 30)
                            Text(step.title).font(.footnote).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .padding(4)
                        .frame(maxWidth: .infinity, minHeight: 62)
                        .foregroundStyle(on ? Color.onPale : .ink)
                        .background { KeyCap(fill: on ? .pale : .raised, radius: 14) }
                        .overlay { if on { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.brand, lineWidth: 2) } }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(step.title)
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.bottom, 3)
        }
    }

    // MARK: 字体

    private var faces: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
            ForEach(Typeface.allCases) { face in
                let on = settings.face == face
                Button { settings.face = face } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("卧推 60")).font(face.sample(26, bold: true)).foregroundStyle(Color.ink)
                        HStack(spacing: 4) {
                            Text(face.title).font(face.sample(15, bold: false)).foregroundStyle(on ? Color.onPale : .ink2)
                            Spacer(minLength: 0)
                            if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Color.brand) }
                        }
                        .frame(height: 22)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surface()
                    .overlay { if on { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.brand, lineWidth: 2) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(face.title)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

private extension TypeSize {
    /// 按钮上那个字的大小，差别画得比实际大一点
    var sample: CGFloat {
        switch self {
        case .system, .standard: 19
        case .small: 15
        case .large: 23
        case .extraLarge: 28
        }
    }
    /// 关掉「跟随系统」时，选最接近现在的一档
    static func nearest(to category: UIContentSizeCategory) -> TypeSize {
        if category <= .small { return .small }
        if category <= .large { return .standard }
        return category <= .extraExtraLarge ? .large : .extraLarge
    }
}

private extension Typeface {
    /// 每张卡片用自己的字体写，不跟着当前选的变
    func sample(_ size: CGFloat, bold: Bool) -> Font {
        file(bold: bold).map { .custom($0, fixedSize: size) } ?? .system(size: size, weight: bold ? .semibold : .regular)
    }
}
