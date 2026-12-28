import SwiftData
import SwiftUI

/// 选加减一下变多少，选完马上生效。点大号重量时它在键盘上面，点加减号中间的数时单独出来，是同一个面板
struct StepPanel: View {
    let exercise: Exercise
    let unit: WeightUnit
    /// 键盘开着
    let isTyping: Bool
    /// 正在自己填一个数
    @Binding var isCustom: Bool
    let onClose: () -> Void
    @Environment(\.modelContext) private var context
    @StepSizes private var sizes
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let step = sizes(exercise, unit), preset = exercise.presetStep(unit), options = WeightStep.options(unit, including: preset)
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(tr("每次加减多少 \(unit.label)")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if step != preset { Button(tr("恢复默认 \(PlateRack.text(preset))")) { choose(nil) }.buttonStyle(.pill).fixedSize().accessibilityIdentifier("resetStep") }
                if isCustom { Button(tr("确定")) { onClose() }.buttonStyle(.pill(on: true)).fixedSize().accessibilityIdentifier("saveStep") } else {
                    Button(action: onClose) { SquareKey(symbol: isTyping ? "keyboard.chevron.compact.down" : "xmark") }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isTyping ? tr("收起键盘") : tr("关闭"))
                }
            }
            .frame(minHeight: 48)
            HStack(spacing: 8) { ForEach(options.prefix(4), id: \.self) { key($0, step, preset) } }
            HStack(spacing: 8) {
                ForEach(options.dropFirst(4), id: \.self) { key($0, step, preset) }
                custom(options.contains(step) ? nil : step)
            }
        }
        .padding(.horizontal, 14)
        .sensoryFeedback(.selection, trigger: step)
        .onChange(of: focused) { if !focused, isCustom { finish() } }
        .onDisappear { if isCustom { finish() } }
    }

    /// 浮在训练页上面的一层，后面的内容看着是被它盖住的
    struct Backdrop: View {
        var body: some View {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
            shape.fill(Color.fill2)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.rim, .rim.opacity(0)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.2))) }
                .shadow(color: .black.opacity(0.45), radius: 14, y: -6)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func key(_ value: Double, _ step: Double, _ preset: Double) -> some View {
        Button { choose(value) } label: { cap(PlateRack.text(value), value == preset ? tr("默认") : "", isOn: value == step) }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("每次加减 \(PlateRack.text(value))") + " \(unit.label)" + (value == preset ? tr("，") + tr("默认") : ""))
            .accessibilityAddTraits(value == step ? .isSelected : [])
            .accessibilityIdentifier("step-\(PlateRack.text(value))")
    }

    /// 最后一格自己填。填过不常用的数时写着那个数
    @ViewBuilder private func custom(_ chosen: Double?) -> some View {
        if isCustom {
            TextField(tr("自己填"), text: $text, prompt: Text(verbatim: "0").foregroundStyle(Color.ink3))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.center)
                .font(.din(20, relativeTo: .body))
                .foregroundStyle(Color.ink)
                .focused($focused)
                .frame(maxWidth: .infinity, minHeight: 46)
                .well(radius: 13)
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Color.brand, lineWidth: 2) }
                .padding(.bottom, 3)
                .accessibilityLabel(tr("每次加减多少 \(unit.label)"))
                .accessibilityIdentifier("customStep")
                .onAppear { (text, focused) = ("", true) }
        } else {
            Button { isCustom = true } label: { cap(chosen.map(PlateRack.text) ?? tr("自己填"), chosen == nil ? "" : tr("自己填"), isOn: chosen != nil) }
                .buttonStyle(.plain)
                .accessibilityLabel(chosen.map { tr("自己填") + tr("，") + PlateRack.text($0) } ?? tr("自己填"))
                .accessibilityAddTraits(chosen == nil ? [] : .isSelected)
                .accessibilityIdentifier("typeStep")
        }
    }

    private func cap(_ title: String, _ detail: String, isOn: Bool) -> some View {
        VStack(spacing: -1) {
            Text(title).font(title.contains(where: \.isNumber) ? .din(20, relativeTo: .body) : .subheadline.weight(.medium))
            if !detail.isEmpty { Text(detail).font(.caption2).opacity(0.8) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 46)
        .foregroundStyle(isOn ? Color.onPale : .ink)
        .background { KeyCap(fill: isOn ? .pale : .raised, radius: 13) }
        .padding(.bottom, 3)
        .contentShape(.rect)
    }

    private func choose(_ step: Double?) {
        // 正在填的不要了，不然收键盘时又把它存回去
        (text, isCustom) = ("", false)
        save(step)
        onClose()
    }
    private func finish() {
        let value = WeightStep.parse(text)
        (text, isCustom) = ("", false)
        if let value { save(value) }
        onClose()
    }
    private func save(_ step: Double?) {
        WeightStep.choose(step, for: exercise, unit: unit)
        WatchBridge.shared.push(in: context)
    }
}
