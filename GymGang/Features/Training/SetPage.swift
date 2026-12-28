import SwiftData
import SwiftUI

/// 正在做的一组：第几组、器械上装多少、多重、几个
struct SetPage: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(TrainingPref.recordRPE) private var recordRPE = false
    @AppStorage(TrainingPref.countdown) private var countdown = true
    @Environment(RestTimer.self) private var timer
    @Environment(\.modelContext) private var context
    @Bindable var set: SetEntry
    @Bindable var entry: WorkoutEntry
    let isFixing: Bool
    /// 小屏幕上把图和数字缩小，不用滚动就能看全
    let isShort: Bool
    let previous: SetValues?
    let superset: String?
    let onPick: (SetEntry) -> Void
    let onSettings: () -> Void
    let onDemo: () -> Void
    let onDelete: () -> Void
    let onUncheck: () -> Void
    let onUnit: () -> Void

    private var mode: TrackingMode { entry.mode }
    private var load: GearLoad { GearLoad(exercise: entry.exercise, kg: set.weightKg, unit: unit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(entry.title).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                if let superset {
                    Text(tr("超级组 \(superset)")).font(.caption.weight(.semibold)).foregroundStyle(Color.onPale).padding(.horizontal, 10).padding(.vertical, 4).background(Color.pale, in: .capsule)
                }
                Spacer(minLength: 0)
                menu
            }
            .frame(minHeight: 44)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(TrainingFlow.title(set, in: entry)).font(.system(size: 46, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text(TrainingFlow.total(set, in: entry)).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("setTitle")
            SetCells(entry: entry, current: set, isFixing: isFixing, onPick: onPick).padding(.top, 12)
            notes
            switch mode {
            case .weightReps, .bodyweight, .assisted:
                GearStage(load: load, height: isShort ? 76 : 112).padding(.top, isShort ? 14 : 24)
                numbers.padding(.top, isShort ? 4 : 14)
            case .duration: timed.padding(.top, 24)
            case .cardio: cardio.padding(.top, 24)
            }
            footer.padding(.top, 8)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var menu: some View {
        Menu {
            if entry.exercise.map({ MotionSubject($0) != nil }) == true { Button(tr("看动作示范"), systemImage: "play.circle", action: onDemo) }
            Button(tr("动作设置"), systemImage: "slider.horizontal.3", action: onSettings)
            Button(tr("加一组"), systemImage: "plus") { WorkoutService.addSet(to: entry, in: context) }
            Picker(tr("组类型"), systemImage: "tag", selection: $set.kind) { ForEach(SetKind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.menu)
            Picker(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : tr("记录 RPE"), systemImage: "gauge.with.needle", selection: $set.rpe) { RPEOptions() }.pickerStyle(.menu)
            if set.isCompleted { Button(tr("这组没做"), systemImage: "arrow.uturn.backward", action: onUncheck) }
            if (entry.sets ?? []).count > 1 { Button(tr("删除这组"), systemImage: "trash", role: .destructive, action: onDelete) }
        } label: {
            Image(systemName: "ellipsis").font(.title3.weight(.medium)).foregroundStyle(Color.ink).frame(width: 48, height: 44).contentShape(.rect)
        }
        .accessibilityLabel(tr("\(entry.title)设置"))
        .padding(.trailing, -12)
    }

    @ViewBuilder private var notes: some View {
        let lines = [entry.exercise?.note ?? "", entry.note].filter { !$0.isEmpty }
        if !lines.isEmpty {
            Button(action: onSettings) {
                Text(lines.joined(separator: "\n")).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .padding(.top, 10)
            .accessibilityLabel(tr("备注：\(lines.joined(separator: tr("、")))"))
        }
    }

    // MARK: 重量和次数

    private var numbers: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if mode != .weightReps, set.weightKg > 0 { Text(mode == .assisted ? "−" : "+").font(.largeTitle.weight(.semibold)).accessibilityHidden(true) }
                    BigWeightField(kg: Binding(get: { set.weightKg }, set: { TrainingFlow.setWeight($0, of: set) }), size: isShort ? 60 : 82)
                    Button(action: onUnit) {
                        HStack(spacing: 3) {
                            Text(unit.label)
                            Image(systemName: "arrow.left.arrow.right").font(.caption)
                        }
                        .foregroundStyle(Color.ink2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel(unit == .lb ? tr("换成公斤") : tr("换成磅"))
                }
                .frame(height: isShort ? 66 : 88, alignment: .bottomLeading)
                Stepper2(down: "−\(stepText)", up: "+\(stepText)", downLabel: tr("减少 \(stepText) \(unit.label)"), upLabel: tr("增加 \(stepText) \(unit.label)")) { move($0) }
            }
            .layoutPriority(1)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    BigRepsField(reps: $set.reps, size: isShort ? 60 : 82)
                    Text(tr("次", "reps unit")).foregroundStyle(Color.ink2).fixedSize()
                }
                .frame(height: isShort ? 66 : 88, alignment: .bottomLeading)
                Stepper2(down: "−1", up: "+1", downLabel: tr("少 1 次"), upLabel: tr("多 1 次")) { set.reps = min(999, max(0, set.reps + ($0 ? 1 : -1))) }
            }
            .frame(maxWidth: 156)
        }
        .id(set.persistentModelID)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var stepSize: Double { LoadStep.size(isPounds: unit == .lb, isJin: unit == .jin) }
    private var stepText: String { PlateRack.text(stepSize) }

    private func move(_ up: Bool) {
        let bar = load.kind == .barbell ? unit.fromKg(BarWeight.current(for: .barbell, unit: unit)) : 0
        let value = unit.fromKg(set.weightKg)
        // 杠铃从空杆开始加
        let next = up && value < bar - 0.01 ? bar : LoadStep.moved(value, up: up, step: stepSize, floor: bar)
        TrainingFlow.setWeight(unit.toKg(next), of: set)
    }

    // MARK: 计时和有氧

    private var timed: some View {
        let running = SetStopwatch.shared.set === set
        return VStack(alignment: .leading, spacing: 12) {
            if running {
                TimelineView(.periodic(from: SetStopwatch.shared.startedAt, by: 1)) { _ in
                    Text(durationText(TimeInterval(SetStopwatch.shared.displaySeconds()))).font(.system(size: 96, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }
            } else {
                DurationField(seconds: $set.durationSeconds, size: 96)
                Stepper2(down: tr("−5 秒"), up: tr("+5 秒"), downLabel: tr("少 5 秒"), upLabel: tr("多 5 秒")) { set.durationSeconds = max(0, set.durationSeconds + ($0 ? 5 : -5)) }.frame(maxWidth: 220)
                if !set.isCompleted {
                    SegmentPicker(title: tr("计时方式"), options: [(true, tr("倒计时")), (false, tr("正计时"))], selection: $countdown)
                }
                HStack {
                    Text(tr("负重")).foregroundStyle(Color.ink2)
                    WeightField(kg: $set.weightKg).frame(maxWidth: 120)
                    Text(unit.label).foregroundStyle(Color.ink2)
                    Spacer(minLength: 0)
                    if !set.isCompleted, set.durationSeconds > 0 {
                        Button(tr("直接记上")) { WorkoutService.setCompleted(set, true, timer: timer) }.buttonStyle(.pill)
                    }
                }
            }
        }
    }

    private var cardio: some View {
        VStack(alignment: .leading, spacing: 12) {
            DurationField(seconds: $set.durationSeconds, size: 82)
            HStack(spacing: 12) {
                field(tr("距离")) { UnitDecimalField(title: tr("距离，公里"), unit: "km", value: $set.values.distanceKm, fraction: 2) }
                field(tr("坡度/档位")) { UnitDecimalField(title: tr("坡度或档位"), unit: "", value: $set.incline) }
            }
        }
    }
    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Color.ink2).accessibilityHidden(true)
            content()
        }
    }

    // MARK: 上次和 RPE

    private var footer: some View {
        HStack(spacing: 12) {
            if let previous, !set.isCompleted {
                Button {
                    TrainingKeyboard.hide()
                    let kind = set.kind, rpe = set.rpe
                    set.values = previous
                    (set.kind, set.rpe) = (kind, rpe)
                } label: {
                    Text(tr("上次 \(previous.text(mode, unit: unit))")).font(.subheadline.monospacedDigit()).foregroundStyle(Color.ink2).frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityHint(tr("填入上次的数值"))
            }
            Spacer(minLength: 0)
            if recordRPE || set.rpe > 0 {
                Menu {
                    Picker("RPE", selection: $set.rpe) { RPEOptions() }.pickerStyle(.inline)
                } label: {
                    Text(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : "RPE —").font(.subheadline.monospacedDigit()).foregroundStyle(set.rpe > 0 ? Color.ink : .ink2).frame(minWidth: 60, minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel("RPE")
                .accessibilityValue(set.rpe > 0 ? SetValues.number(set.rpe) : tr("没填"))
            }
        }
        .buttonStyle(.plain)
    }
}

/// 一排是这个动作的全部组：做完的打勾，正在做的高亮
struct SetCells: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let entry: WorkoutEntry
    let current: SetEntry?
    let isFixing: Bool
    let onPick: (SetEntry) -> Void

    var body: some View {
        let sets = entry.sortedSets
        Group {
            if sets.count <= 5 { HStack(spacing: 8) { ForEach(sets) { cell($0) } } } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) { ForEach(sets) { cell($0).frame(width: 66).id($0.persistentModelID) } }.padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.horizontal, -20)
                    .onChange(of: current?.persistentModelID, initial: true) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func cell(_ set: SetEntry) -> some View {
        let isCurrent = set === current, n = "\(TrainingFlow.index(set, in: entry))"
        return Button { onPick(set) } label: {
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    if set.isCompleted { Image(systemName: "checkmark").font(.caption.bold()) }
                    Text(set.kind == .warmup ? tr("热\(n)") : set.kind == .normal ? n : "\(n)\(set.kind.badge ?? "")")
                }
                .font(.body.weight(.semibold))
                Text(isCurrent ? isFixing ? tr("在改") : tr("现在") : set.values.text(entry.mode, unit: unit)).font(.footnote).fontWeight(isCurrent ? .semibold : .regular)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(isCurrent ? Color.onPale : set.isCompleted ? .ink : .ink2)
            .background(isCurrent ? Color.pale : set.isCompleted ? .fill : .clear, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(isCurrent ? Color.brand : .hairline, lineWidth: isCurrent ? 2 : set.isCompleted ? 0 : 1.5) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(TrainingFlow.title(set, in: entry))\(tr("，"))\(set.values.text(entry.mode, unit: unit))\(set.isCompleted ? tr("，已完成") : "")")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// 休息：大号倒计时，下面是接下来的一组
struct RestPage: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(RestTimer.self) private var timer
    let step: TrainingFlow.Step?
    let isShort: Bool
    let isNewEntry: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let shown = timer.displaySeconds(at: context.date)
                VStack(alignment: .leading, spacing: isShort ? 10 : 18) {
                    Text(timer.isCountUp ? tr("已休息") : tr("休息")).font(.subheadline).foregroundStyle(Color.ink2)
                    Text(durationText(shown)).font(.system(size: isShort ? 84 : 112, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(countsDown: !timer.isCountUp))
                    GeometryReader { geo in
                        Capsule().fill(Color.fill)
                        Capsule().fill(Color.brand).frame(width: geo.size.width * min(1, max(0, timer.isCountUp ? shown / max(timer.total, 1) : 1 - shown / max(timer.total, 1))))
                    }
                    .frame(height: 6)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                Button(tr("−15 秒")) { timer.adjust(-15) }.accessibilityLabel(tr("减少 15 秒"))
                Button(tr("+15 秒")) { timer.adjust(15) }.accessibilityLabel(tr("增加 15 秒"))
            }
            .buttonStyle(.pill)
            .padding(.top, isShort ? 14 : 20)
            if let step {
                let values = SpokenSetWriter.summary([step.set.values], mode: step.entry.mode, unit: unit)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isNewEntry ? tr("接下来换动作") : tr("接下来")).font(.subheadline).foregroundStyle(Color.ink2)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(TrainingFlow.title(step.set, in: step.entry)).font(.system(size: 34, weight: .bold))
                        Text(TrainingFlow.total(step.set, in: step.entry)).foregroundStyle(Color.ink2)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    Text("\(step.entry.title)   \(values)").font(.body.weight(.medium)).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                .padding(.top, isShort ? 18 : 36)
                if step.entry.mode.usesReps {
                    GearStage(load: GearLoad(exercise: step.entry.exercise, kg: step.set.weightKg, unit: unit), height: isShort ? 56 : 84).padding(.top, 18)
                }
            }
        }
        .padding(.top, isShort ? 14 : 28)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// 全部动作：看进度、挑一个先做、加动作、调整顺序
struct WorkoutEntriesView: View {
    enum Action { case choose(WorkoutEntry), settings(WorkoutEntry), add, more, discard }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let workout: Workout
    let onAction: (Action) -> Void

    var body: some View {
        let entries = workout.sortedEntries, letters = SupersetRule.letters(entries.map(\.supersetID)), current = VoiceLogger.shared.current(in: workout)
        NavigationStack {
            List {
                ForEach(entries) { entry in
                    HStack(spacing: 0) {
                        Button { onAction(.choose(entry)) } label: {
                            let sets = entry.sortedSets, shown = TrainingFlow.pending(entry) ?? sets.last
                            PlainRow(title: entry.title, detail: [letters[entry.supersetID].map { tr("超级组 \($0)") }, tr("\(sets.filter(\.isCompleted).count) / \(sets.count) 组"), shown.map { SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit) }].compactMap { $0 }.joined(separator: " · "), height: 60) {
                                GearThumb(entry.exercise, kg: shown?.weightKg, unit: unit)
                            }
                        }
                        .accessibilityAddTraits(entry === current ? .isSelected : [])
                        Button { onAction(.settings(entry)) } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 48, height: 48).contentShape(.rect) }
                            .accessibilityLabel(tr("\(entry.title)设置"))
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    .listRowBackground(entry === current ? Color.pale.opacity(0.5) : .page)
                }
                .onMove {
                    var all = workout.sortedEntries
                    all.move(fromOffsets: $0, toOffset: $1)
                    WorkoutService.reorder(all)
                }
                Group {
                    Button { onAction(.add) } label: { PlainRow(title: tr("添加动作")) { Image(systemName: "plus").font(.title3).frame(width: 44) } }
                    Button { onAction(.more) } label: { PlainRow(title: tr("更多"), detail: tr("心得、感受、开始时间、存为模板")) { Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44) } }
                    DiscardButton { onAction(.discard) }.foregroundStyle(Color.danger).padding(.leading, 58)
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.page)
            }
            .listStyle(.plain)
            .pageBackground()
            .navigationTitle(tr("全部动作"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
        }
    }
}

// MARK: - 零件

/// 左减右加；按住会连续变
struct Stepper2: View {
    let down: String, up: String
    let downLabel: String, upLabel: String
    let action: (Bool) -> Void
    @State private var taps = 0

    var body: some View {
        HStack(spacing: 0) {
            button(down, downLabel, false)
            Color.ghost.frame(width: 1, height: 50)
            button(up, upLabel, true)
        }
        .frame(height: 50)
        .background(Color.fill, in: .capsule)
        .sensoryFeedback(.selection, trigger: taps)
    }
    private func button(_ title: String, _ label: String, _ isUp: Bool) -> some View {
        Button {
            TrainingKeyboard.hide()
            taps += 1
            action(isUp)
        } label: { Text(title).font(.body.weight(.medium).monospacedDigit()).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect) }
            .buttonStyle(.plain)
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(label)
    }
}

/// 点一下直接输入的大号重量
private struct BigWeightField: View {
    @Binding var kg: Double
    let size: CGFloat
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.decimalPad)
            .bigNumber(size, text)
            .focused($focused)
            .accessibilityLabel(tr("重量，单位 \(unit.label)"))
            .onAppear { text = unit.number(kg) }
            .onChange(of: text) { if focused, let value = unit.parse(text) { kg = value } }
            .onChange(of: kg) { if !focused { text = unit.number(kg) } }
            .onChange(of: unit) { text = unit.number(kg) }
            .onChange(of: focused) { text = focused && kg == 0 ? "" : unit.number(kg) }
    }
}
private struct BigRepsField: View {
    @Binding var reps: Int
    let size: CGFloat
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.numberPad)
            .bigNumber(size, text)
            .focused($focused)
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
private extension View {
    /// 位数多了自动变小，单位不会被挤掉
    func bigNumber(_ size: CGFloat, _ text: String) -> some View {
        let digits = CGFloat(text.filter(\.isNumber).count) + (text.contains(".") ? 0.5 : 0)
        return font(.system(size: digits <= 2 ? size : digits <= 3 ? size * 0.86 : digits <= 4 ? size * 0.68 : size * 0.52, weight: .semibold))
            .monospacedDigit()
            .kerning(-size * 0.03)
            .fixedSize()
            .contentShape(.rect)
    }
}

struct RPEOptions: View {
    var body: some View {
        Text(tr("不记录")).tag(0.0)
        ForEach(Array(stride(from: 10.0, through: 6.0, by: -0.5)), id: \.self) { Text(SetValues.number($0)).tag($0) }
    }
}
