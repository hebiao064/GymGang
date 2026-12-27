import SwiftUI

/// 一行里各列的宽度，表头和数据共用
private enum SetColumns {
    static let spacing: CGFloat = 6
    static let badge: CGFloat = 36
    static let previous: CGFloat = 60
    static let rpe: CGFloat = 44
    static let check: CGFloat = 44

    /// 有氧和计时要填的东西多，大字号下一行也放不下，这些情况分两行
    static func isStacked(_ mode: TrackingMode, _ size: DynamicTypeSize) -> Bool {
        !mode.usesReps || size >= .xxxLarge
    }
    /// 「上次」和 RPE 都显示时一行很挤，收窄次数列，把位置让给重量
    static func repsWidth(crowded: Bool) -> CGFloat { crowded ? 44 : .infinity }
    static func weightTitle(_ mode: TrackingMode) -> String {
        switch mode {
        case .bodyweight, .duration: tr("负重", "header")
        case .assisted: tr("辅助", "weight")
        default: tr("重量")
        }
    }
}

struct SetColumnHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let mode: TrackingMode
    var showsPrevious = true
    var showsRPE = false
    var showsCheck = true

    var body: some View {
        if !SetColumns.isStacked(mode, typeSize) {
            HStack(spacing: SetColumns.spacing) {
                Text(tr("组", "header")).frame(width: SetColumns.badge)
                if showsPrevious { Text(tr("上次")).frame(width: SetColumns.previous) }
                Text("\(SetColumns.weightTitle(mode)) \(unit.label)").frame(maxWidth: .infinity)
                Text(tr("次数")).frame(maxWidth: SetColumns.repsWidth(crowded: showsPrevious && showsRPE))
                if showsRPE { Text("RPE").frame(width: SetColumns.rpe) }
                if showsCheck { Color.clear.frame(width: SetColumns.check, height: 1) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityHidden(true)
        }
    }
}

/// 一组的编辑行。trailing 放打勾按钮；编辑历史时为空。
struct SetRow<Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Binding var values: SetValues
    let mode: TrackingMode
    /// 第几个正式组
    let number: Int
    var showsPrevious = true
    var previous: SetValues?
    var showsRPE = false
    /// 训练中传入，计时动作会显示组内秒表
    var live: SetEntry?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Group {
            if SetColumns.isStacked(mode, typeSize) { stacked } else { compact }
        }
        .buttonStyle(.plain)
    }

    private var compact: some View {
        HStack(spacing: SetColumns.spacing) {
            badge
            if showsPrevious { previousButton.frame(width: SetColumns.previous) }
            WeightField(kg: $values.weightKg)
            RepsField(reps: $values.reps).frame(maxWidth: SetColumns.repsWidth(crowded: showsPrevious && showsRPE))
            if showsRPE { rpeMenu }
            trailing
        }
    }

    private var stacked: some View {
        VStack(spacing: 6) {
            HStack(spacing: SetColumns.spacing) {
                badge
                if showsPrevious { previousButton }
                Spacer(minLength: 0)
                if showsRPE { rpeMenu }
                trailing
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
            layout {
                switch mode {
                case .weightReps, .bodyweight, .assisted:
                    captioned("\(SetColumns.weightTitle(mode)) \(unit.label)") { WeightField(kg: $values.weightKg) }
                    captioned(tr("次数")) { RepsField(reps: $values.reps) }
                case .duration:
                    if let live { StopwatchButton(set: live) }
                    captioned(tr("时长")) { duration }
                    captioned(tr("负重 \(unit.label)")) { WeightField(kg: $values.weightKg) }
                case .cardio:
                    captioned(tr("时长")) { DurationField(seconds: $values.durationSeconds) }
                    captioned(tr("距离")) { UnitDecimalField(title: tr("距离，公里"), unit: "km", value: $values.distanceKm, fraction: 2) }
                    captioned(tr("坡度/档位")) { UnitDecimalField(title: tr("坡度或档位"), unit: "", value: $values.incline) }
                }
            }
        }
    }

    /// 秒表在走时显示实时读数
    @ViewBuilder private var duration: some View {
        if let live, SetStopwatch.shared.set === live {
            TimelineView(.periodic(from: SetStopwatch.shared.startedAt, by: 1)) { _ in
                Text(durationText(TimeInterval(SetStopwatch.shared.displaySeconds())))
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        } else {
            DurationField(seconds: $values.durationSeconds)
        }
    }

    private func captioned(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).accessibilityHidden(true)
            content()
        }
    }

    private var badge: some View {
        Menu {
            Picker(tr("组类型"), selection: $values.kind) {
                ForEach(SetKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Picker(values.rpe > 0 ? "RPE \(SetValues.number(values.rpe))" : tr("记录 RPE"), selection: $values.rpe) { rpeOptions }
                .pickerStyle(.menu)
        } label: {
            Text(values.kind.badge ?? "\(number)")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(values.kind == .normal ? Color.primary : Color.accentColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: SetColumns.badge, height: 44)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
        }
        .accessibilityLabel(values.kind == .normal ? tr("第 \(number) 组") : values.kind.title)
        .accessibilityHint(tr("更改组类型"))
    }

    private var previousButton: some View {
        Button {
            guard let previous else { return }
            TrainingKeyboard.hide()
            let kind = values.kind, rpe = values.rpe
            values = previous
            values.kind = kind
            values.rpe = rpe
        } label: {
            Text(previous.map { $0.text(mode, unit: unit) } ?? "—")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .disabled(previous == nil)
        .accessibilityLabel(previous.map { tr("上次 \($0.text(mode, unit: unit))") } ?? tr("没有上次成绩"))
        .accessibilityHint(previous == nil ? "" : tr("填入上次的数值"))
    }

    private var rpeMenu: some View {
        Menu {
            Picker("RPE", selection: $values.rpe) { rpeOptions }.pickerStyle(.inline)
        } label: {
            Text(values.rpe > 0 ? SetValues.number(values.rpe) : "—")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(values.rpe > 0 ? .primary : .secondary)
                .frame(width: SetColumns.rpe, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("RPE")
        .accessibilityValue(values.rpe > 0 ? SetValues.number(values.rpe) : tr("没填"))
    }

    @ViewBuilder private var rpeOptions: some View {
        Text(tr("不记录")).tag(0.0)
        ForEach(Array(stride(from: 10.0, through: 6.0, by: -0.5)), id: \.self) { Text(SetValues.number($0)).tag($0) }
    }
}
