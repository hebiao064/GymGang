import SwiftUI

/// 40、41 毫米的表盘上少放一行
@MainActor private var isLargeScreen: Bool { WKInterfaceDevice.current().screenBounds.height > 210 }
/// 45 毫米以上的表盘，数字放大一号
@MainActor private var isExtraLargeScreen: Bool { WKInterfaceDevice.current().screenBounds.height > 240 }

/// 当前这一组。休息和组内计时时换成对应的倒计时。
struct RecordPage: View {
    @Environment(TrainingEngine.self) private var training
    /// 滑到别的页时表冠用来滚动列表，不能继续改数值
    let isVisible: Bool
    @State private var picking = false
    @State private var showSets = false
    @State private var shownEntry = ""

    var body: some View {
        // 弹窗挂在外层：换组或开始休息时里面的内容会换掉，弹窗不受影响
        ZStack { content }
            .sheet(isPresented: $showSets) { EntrySetsView(entryID: shownEntry) }
    }

    @ViewBuilder private var content: some View {
        if let id = training.fixing, let workout = training.workout, let i = workout.entryIndex(ofSet: id), let set = workout.set(id) {
            panel(workout.entries[i], set, isFixing: true)
        } else if let rest = training.rest {
            RestPanel(rest: rest)
        } else if let timing = training.timing {
            TimingPanel(timing: timing)
        } else if let entry = training.entry, let set = training.set {
            panel(entry, set, isFixing: false)
        } else if let workout = training.workout {
            ScrollView { idle(workout).buttonStyle(.bordered).controlSize(.large) }
                .sheet(isPresented: $picking) { ExercisePicker { training.addExercise($0) } }
        }
    }

    private func panel(_ entry: WatchEntry, _ set: WatchSet, isFixing: Bool) -> some View {
        SetPanel(entry: entry, set: set, isFixing: isFixing, isActive: isVisible && !showSets) {
            shownEntry = entry.id
            showSets = true
        }
        // 换组时重建，表冠从新的数值开始
        .id(set.id)
    }

    @ViewBuilder
    private func idle(_ workout: WatchWorkout) -> some View {
        VStack(spacing: 8) {
            if workout.entries.isEmpty {
                Image(systemName: "dumbbell.fill").font(.title).foregroundStyle(Color.brand).accessibilityHidden(true)
                Text(tr("还没有动作")).font(.headline)
                if training.canAddExercise { Button(tr("添加动作"), systemImage: "plus") { picking = true }.tint(.brand) } else { Text(tr("请在手机上添加")).font(.footnote).foregroundStyle(.secondary) }
            } else {
                Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green).accessibilityHidden(true)
                Text(workout.hasPending ? tr("「\(training.entry?.displayName ?? "")」做完了") : tr("全部做完了")).font(.headline).multilineTextAlignment(.center)
                if workout.hasPending {
                    Button(tr("下一个动作"), systemImage: "arrow.right") { training.goNext() }.tint(.brand)
                } else if !workout.doneSets.isEmpty {
                    Button(tr("结束训练"), systemImage: "checkmark") { training.isFinishing = true }.tint(.brand)
                }
                if let entry = training.entry { Button(tr("再加一组"), systemImage: "plus") { training.addSet(to: entry.id) } }
                if training.canAddExercise { Button(tr("添加动作"), systemImage: "plus.square.on.square") { picking = true } }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 记录一组

private struct SetPanel: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    @Environment(HealthSession.self) private var health
    let entry: WatchEntry
    let set: WatchSet
    /// 在改已经做完的一组
    let isFixing: Bool
    let isActive: Bool
    let showSets: () -> Void
    @FocusState private var focus: SetField?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let coach = CrownCoach.shared
    /// 这一组里出现过引导，位置就一直留着，格子和「完成」不会忽然挪动
    @State private var keepsGuide = false
    private var isGuiding: Bool { line != nil || keepsGuide }

    private var field: SetField { focus ?? defaultField ?? .reps }
    private var hasWeight: Bool { SetField.fields(for: entry.trackingMode).contains(.weight) }
    private var line: CrownCoach.Line? { isActive ? coach.line(isWeight: field == .weight, hasWeight: hasWeight) : nil }

    /// 多数时候重量沿用上次，次数更常改
    private var defaultField: SetField? { entry.trackingMode.usesReps ? .reps : SetField.fields(for: entry.trackingMode).first }

    var body: some View {
        let mode = entry.trackingMode
        // 40 毫米的表盘上，有引导时上面几行压紧一点
        let isTight = !isLargeScreen && isGuiding
        VStack(spacing: isTight ? 3 : 5) {
            Button(action: showSets) { header(mode, minHeight: isTight ? 32 : 36) }
                .buttonStyle(.plain)
                .accessibilityHint(tr("查看和调整所有组"))
            HStack(spacing: 5) {
                ForEach(SetField.fields(for: mode), id: \.self) { field in
                    ValueTile(field: field, mode: mode, unit: store.unit, weightStep: store.library.exercise(entry.key)?.step, values: set.values, minHeight: isExtraLargeScreen ? 58 : isTight ? 44 : 48,
                              isActive: isActive, isCalling: field == .weight && line == .tapWeight, focus: $focus, onTap: coach.tapped) { value in
                        var v = set.values
                        field.write(value, to: &v, unit: store.unit)
                        training.setValues(v, forSet: set.id)
                        coach.turned(isWeight: field == .weight, hasWeight: hasWeight)
                    }
                }
            }
            // 两边收一点，给箭头留位置，不压数字格
            .padding(.horizontal, isGuiding ? CrownArrow.width + 3 : 0)
            .overlay(alignment: CrownArrow.edge) { if line == .turn { CrownArrow() } }
            if isGuiding { guideRow.frame(height: isExtraLargeScreen ? 18 : 15) }
            HStack(spacing: 5) {
                if !mode.usesReps, !isFixing {
                    Button { training.startTiming() } label: {
                        Image(systemName: "stopwatch").font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).background(.quaternary, in: .capsule)
                    }
                    .accessibilityLabel(tr("开始计时"))
                }
                Button {
                    coach.completed()
                    if isFixing { training.fix(nil) } else { training.complete() }
                } label: {
                    Group { if isFixing { Text(tr("改好了")) } else { Label(tr("完成"), systemImage: "checkmark") } }
                        .font(.headline)
                        .foregroundStyle(isFixing ? Color.onBrand : Color.onDone)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isFixing ? Color.brand : Color.done, in: .capsule)
                }
                .disabled(!set.values.isFilled(mode))
                .opacity(set.values.isFilled(mode) ? 1 : 0.4)
                .accessibilityLabel(isFixing ? tr("改好了") : tr("完成这一组"))
            }
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: line)
        .onAppear { if isActive, !isFixing { coach.appear(on: set.id) } }
        .onChange(of: line, initial: true) { if line != nil { keepsGuide = true } }
        .onDisappear { coach.stop() }
        .task { if isActive { focus = defaultField } }
        .onChange(of: isActive) {
            focus = isActive ? defaultField : nil
            if isActive, !isFixing { coach.appear(on: set.id) } else { coach.stop() }
        }
    }

    /// 第一次用时的引导，放在数字和「完成」之间
    @ViewBuilder private var guideRow: some View {
        let text = switch line {
        case .turn: field.crownHint
        case .praise: tr("对，就这样")
        case .tapWeight: field.tapHint(entry.trackingMode)
        case nil: ""
        }
        HStack(spacing: 4) {
            if line == .praise { Image(systemName: "checkmark") }
            Text(text)
        }
        .font((isExtraLargeScreen ? Font.footnote : .caption2).weight(line == .praise ? .bold : .medium))
        .foregroundStyle(line == .praise ? Color.done : Color.brand)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(line == nil)
        .id(text)
        .transition(.opacity)
        .task(id: text) {
            // 刚换页时读屏会先念标题，稍等一下
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled, !text.isEmpty { coach.speak(text) }
        }
    }

    private func header(_ mode: WatchMode, minHeight: CGFloat) -> some View {
        let last = previous(mode)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if isFixing { Image(systemName: "checkmark.circle.fill").font(.footnote).foregroundStyle(Color.done).accessibilityLabel(tr("已完成")) }
                // 英文的「热身第 1 组」长，放不下时省掉「共几组」，第几组要看得见
                if set.values.isWarmup {
                    ViewThatFits(in: .horizontal) {
                        titleAndTotal
                        title(spoken: tr("，") + entry.total(of: set))
                    }
                    .layoutPriority(1)
                } else { titleAndTotal }
                Spacer(minLength: 0)
                if health.heartRate > 0 {
                    Label("\(Int(health.heartRate))", systemImage: "heart.fill").labelStyle(HeartLabel()).font(.caption2).foregroundStyle(.red).fixedSize().accessibilityLabel(tr("心率 \(Int(health.heartRate))"))
                }
            }
            HStack(spacing: 4) {
                SupersetMark(entry: entry)
                Text(entry.displayName)
                if let last { Text(tr("上次 \(last)")).foregroundStyle(Color.ink2).layoutPriority(1) }
                Spacer(minLength: 0)
            }
            .font(.caption2)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
    }

    private var titleAndTotal: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            title()
            Text(entry.total(of: set)).font(.caption2).foregroundStyle(Color.ink2)
        }
    }
    /// spoken 是省掉没写、只念出来的
    private func title(spoken: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(entry.title(of: set)).font(.title3.bold()).accessibilityLabel(entry.title(of: set) + spoken)
            if let kind = set.values.kindTitle { Text(kind).font(.caption2.bold()).padding(.horizontal, 5).background(Color.pale, in: .capsule).layoutPriority(1) }
        }
    }

    /// 上次同一序号的正式组
    private func previous(_ mode: WatchMode) -> String? {
        guard !set.values.isWarmup, let last = store.library.exercise(entry.key)?.last, !last.isEmpty else { return nil }
        let index = entry.sets.prefix { $0.id != set.id }.filter { !$0.values.isWarmup }.count
        return index < last.count ? last[index].text(mode, unit: store.unit) : nil
    }
}

/// 动作名前面的双箭头：和别的动作轮着做
private struct SupersetMark: View {
    @Environment(TrainingEngine.self) private var training
    let entry: WatchEntry
    var body: some View {
        if let mates = training.workout?.mates(entry), !mates.isEmpty {
            Image(systemName: "arrow.left.arrow.right").imageScale(.small).fontWeight(.bold).foregroundStyle(Color.brand).accessibilityLabel(SupersetRule.spoken(mates.map(\.displayName)))
        }
    }
}

private struct HeartLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon
            configuration.title
        }
    }
}

/// 一个可以用数码表冠调节的数值
private struct ValueTile: View {
    let field: SetField
    let mode: WatchMode
    let unit: WatchUnit
    let weightStep: Double?
    let values: WatchValues
    let minHeight: CGFloat
    let isActive: Bool
    /// 引导正请人点这一格
    let isCalling: Bool
    let focus: FocusState<SetField?>.Binding
    let onTap: () -> Void
    let onChange: (Double) -> Void
    /// 表冠转到第几格。系统的灵敏度是按「转过一个整数」算的，直接交给它重量的话，一格 5 磅要转的就是一次的五倍。
    /// 所以一格永远是一个整数：一格是 1 次、5 磅还是 60 秒，转起来都一样
    @State private var crown = 0.0
    /// 表冠刚把数字改到的那一格。转得快时，数字跟上来的那一刻表冠已经又往前走了，不能把它拉回来
    @State private var turned: Double?

    private var value: Double { field.value(values, unit: unit) }
    private var step: Double { field.step(mode, unit: unit, weightStep: weightStep) }
    /// 表冠从哪个数往上一格一格数。重量和手机一样在原来的数上直接加减：72.5 一格 10，上下是 82.5 和 62.5，最下面是 0
    private var origin: Double {
        guard field == .weight else { return 0 }
        let rest = ((value * 100).rounded() / 100).truncatingRemainder(dividingBy: step)
        return rest < 0.005 || step - rest < 0.005 ? 0 : rest - step
    }
    /// 现在的数在第几格。时长这些不一定正好在格子上，会带小数
    private var position: Double { (value - origin) / step }

    var body: some View {
        VStack(spacing: -5) {
            Text(field.text(values, unit: unit))
                .font(.system(isExtraLargeScreen ? .title : .title2, design: .rounded, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(field.label(mode, unit: unit)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .offset(y: -3) // 数字上方自带空白，往上挪一点，「kg」的尾巴才不会压在边框上
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: 72)
        .background(.quaternary, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(focus.wrappedValue == field ? Color.brand : .clear, lineWidth: 2) }
        .overlay { if isCalling { CallingBorder() } }
        .contentShape(.rect)
        .focusable(isActive)
        .digitalCrownRotation($crown, from: 0, through: ((field.maximum - origin) / step).rounded(.down), by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .focused(focus, equals: field)
        .focusEffectDisabled()
        .onTapGesture {
            focus.wrappedValue = field
            onTap()
        }
        .onAppear { crown = position }
        .onChange(of: crown) {
            // 差距超过半格才算转动过表冠
            guard abs(crown - position) > 0.6 else { return }
            turned = crown.rounded()
            onChange(max(0, origin + crown.rounded() * step))
        }
        .onChange(of: position) {
            // 数字是别处改的（换了一组、手机上改了），表冠才跟过去
            if let turned, abs(position - turned) < 0.01 { return }
            turned = nil
            if abs(crown - position) > 0.6 { crown = position }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(field.spokenName(mode))
        .accessibilityValue(field.text(values, unit: unit))
        .accessibilityAdjustableAction { direction in
            let next = value + (direction == .increment ? step : -step)
            onChange(min(field.maximum, max(0, next)))
        }
    }
}

// MARK: - 休息

private struct RestPanel: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    let rest: TrainingEngine.Rest
    /// 多了「轮着做」这一行：收起进度条，倒计时和刚做完的那一组排在一起
    private var hasPairRow: Bool { training.partner != nil || training.justPaired }
    /// 45 毫米以下再紧一点，「接下来」也并成一行
    private var isTight: Bool { hasPairRow && !isExtraLargeScreen }
    private var isStacked: Bool { isLargeScreen && !hasPairRow }

    var body: some View {
        VStack(spacing: 4) {
            // 小表盘少一行的位置，倒计时和刚做完的那一组排在一起
            if isStacked {
                lastDone
                clock(44)
            } else {
                HStack(spacing: 5) {
                    clock(isTight ? 32 : 36)
                    lastDone.layoutPriority(1)
                }
                .padding(.top, hasPairRow && isExtraLargeScreen ? 4 : 0) // 右上角是标题「休息」，别挨着
            }
            if store.isOffline, !hasPairRow, let note = training.offlineNote {
                // 占的地方和进度条一样，小表盘上也不会把上面的标题盖住
                OfflineNote(text: note).font(.system(size: isLargeScreen ? 13 : 11)).imageScale(.small).lineLimit(1).frame(height: isLargeScreen ? 14 : 11)
            } else if !hasPairRow {
                ProgressView(timerInterval: rest.start...max(rest.end, rest.start), countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .tint(.brand)
                    .accessibilityHidden(true)
            }
            if let entry = training.entry, let set = training.set {
                let what = "\(entry.displayName) \(set.values.text(entry.trackingMode, unit: store.unit))"
                VStack(spacing: 0) {
                    if !isTight { Text(tr("接下来\(entry.title(of: set))，\(entry.total(of: set))")).font(.caption.weight(.semibold)) }
                    HStack(spacing: 4) {
                        SupersetMark(entry: entry)
                        // 英文放不下时先省掉「接下来」，重量要看得见
                        if isTight {
                            ViewThatFits(in: .horizontal) {
                                Text(tr("接下来\(what)"))
                                Text(what).accessibilityLabel(tr("接下来\(what)"))
                            }
                            .foregroundStyle(Color.ink2)
                        } else { Text(what).foregroundStyle(Color.ink2) }
                    }
                    .font(.caption2)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
            }
            if !isTight { Spacer(minLength: 0) }
            superset
            HStack(spacing: 5) {
                button("−15", label: tr("减少 15 秒")) { training.adjustRest(-15) }
                button(tr("跳过"), label: tr("跳过休息"), prominent: true) { training.stopRest() }
                button("+15", label: tr("增加 15 秒")) { training.adjustRest(15) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 换了动作做完一组：问要不要两个轮着做。点了就在原地标上「超级组」，点错了能马上拆开
    @ViewBuilder private var superset: some View {
        if let partner = training.partner {
            Button { training.pairWithPartner() } label: {
                Label(tr("和\(partner.displayName)轮着做"), systemImage: "arrow.left.arrow.right")
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: isTight ? 36 : 44)
                    .background(Color.pale, in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else if training.justPaired {
            HStack(spacing: 5) {
                Text(tr("超级组")).font(.caption.weight(.semibold)).foregroundStyle(Color.brand).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity)
                    .onAppear { AccessibilityNotification.Announcement(tr("超级组")).post() }
                Button { training.undoPairing() } label: {
                    Text(tr("拆开")).font(.caption.weight(.semibold)).fixedSize().padding(.horizontal, isLargeScreen ? 14 : 10).frame(minHeight: isTight ? 36 : 44).background(.quaternary, in: .rect(cornerRadius: 12)).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("拆开超级组"))
            }
        }
    }

    private func clock(_ size: CGFloat) -> some View {
        Text(timerInterval: rest.start...max(rest.end, rest.start), countsDown: true)
            .font(.system(size: size, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            // 旁边那块写得再长，也不能把倒计时挤没了
            .frame(minWidth: size * 1.7, maxWidth: .infinity)
    }

    /// 刚做完的那一组，点它就能改
    @ViewBuilder private var lastDone: some View {
        if let workout = training.workout, let set = workout.lastDone, let i = workout.entryIndex(ofSet: set.id) { done(set, workout.entries[i]) }
    }

    private func done(_ set: WatchSet, _ entry: WatchEntry) -> some View {
        let value = set.values.text(entry.trackingMode, unit: store.unit)
        return Button { training.fix(set.id) } label: {
            Group {
                if isStacked {
                    Label("\(entry.title(of: set)) \(value)", systemImage: "checkmark").padding(.horizontal, 10).frame(minHeight: 30)
                } else {
                    VStack(spacing: 0) {
                        // 小表盘上英文的「热身第 1 组」放不下勾，绿色已经看得出做完了
                        if set.values.isWarmup, !isLargeScreen { Text(entry.title(of: set)).font(.caption2) } else { Label(entry.title(of: set), systemImage: "checkmark").font(.caption2) }
                        Text(value)
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 40)
                }
            }
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(Color.done)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .background(.quaternary, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.displayName)\(tr("，"))\(entry.title(of: set))\(tr("，"))\(value)")
        .accessibilityHint(tr("改这一组"))
    }

    private func button(_ title: String, label: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(prominent ? Color.onBrand : Color.primary)
                .frame(maxWidth: .infinity, minHeight: isTight ? 40 : 44)
                .background(prominent ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.quaternary), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 组内计时

private struct TimingPanel: View {
    @Environment(TrainingEngine.self) private var training
    let timing: TrainingEngine.Timing

    var body: some View {
        VStack(spacing: 6) {
            Text(training.entry?.displayName ?? "").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Group {
                if let end = timing.end {
                    Text(timerInterval: timing.start...end, countsDown: true)
                } else {
                    Text(timing.start, style: .timer)
                }
            }
            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Button { training.stopTiming() } label: {
                    Image(systemName: "xmark").font(.headline).frame(maxWidth: .infinity, minHeight: 44).background(.quaternary, in: .capsule)
                }
                .accessibilityLabel(tr("取消计时"))
                Button { training.finishTiming() } label: {
                    Text(tr("停止并完成")).font(.headline).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(Color.onDone)
                        .frame(maxWidth: .infinity, minHeight: 44).background(Color.done, in: .capsule)
                }
                .layoutPriority(1)
            }
            .buttonStyle(.plain)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

// MARK: - 一个动作的所有组

private struct EntrySetsView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    @Environment(\.dismiss) private var dismiss
    let entryID: String

    var body: some View {
        NavigationStack {
            if let entry = training.workout?.entry(entryID) {
                List {
                    // 官方计划自带的说明；用户自己写的备注手机不会发过来
                    if !entry.note.isEmpty { Text(entry.note).font(.footnote).foregroundStyle(.secondary) }
                    Section {
                        ForEach(entry.sets) { set in row(set, in: entry) }
                        Button(tr("加一组"), systemImage: "plus") { training.addSet(to: entryID) }
                        if entry.sets.count > 1, let last = entry.sets.last, !last.isDone {
                            Button(tr("减一组"), systemImage: "minus") { training.removeSet(last.id) }
                        }
                    } header: {
                        if let total = entry.totalText { Text(total) }
                    }
                    Section {
                        let count = training.supersetCount(entryID)
                        if count > 0 {
                            Button(count > 2 ? tr("移出超级组") : tr("拆开超级组"), systemImage: "arrow.left.arrow.right") {
                                training.leaveSuperset(entryID)
                                dismiss()
                            }
                        }
                        Button(tr("跳过这个动作"), systemImage: "forward.fill") {
                            training.toggleSkip(entryID)
                            dismiss()
                        }
                    }
                }
                .navigationTitle(entry.displayName)
            }
        }
    }

    private func row(_ set: WatchSet, in entry: WatchEntry) -> some View {
        Button {
            if set.isDone { training.fix(set.id) } else { training.select(entry: entry.id, set: set.id) }
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text([entry.title(of: set), set.values.kindTitle].compactMap { $0 }.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                    Text(set.values.text(entry.trackingMode, unit: store.unit)).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                Image(systemName: set.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(set.isDone ? Color.green : Color.secondary)
                    .accessibilityLabel(set.isDone ? tr("已完成") : tr("未完成"))
            }
            .frame(minHeight: 44)
        }
        .accessibilityHint(set.isDone ? tr("改这一组") : tr("从这一组继续"))
        .swipeActions {
            if entry.sets.count > 1 { Button(tr("删除"), systemImage: "trash", role: .destructive) { training.removeSet(set.id) } }
            if set.isDone {
                Button(tr("这组没做"), systemImage: "arrow.uturn.backward") {
                    training.reopen(set.id)
                    dismiss()
                }
                .tint(.orange)
            }
        }
    }
}
