import SwiftData
import SwiftUI

/// 正在做的一组：第几组、器械上装多少、多重、几个
struct SetPage: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @AppStorage(TrainingPref.recordRPE) private var recordRPE = false
    @AppStorage(TrainingPref.countdown) private var countdown = true
    @StepSizes private var stepSizes
    @Environment(RestTimer.self) private var timer
    @Bindable var set: SetEntry
    @Bindable var entry: WorkoutEntry
    let isFixing: Bool
    /// 小屏幕上把图和数字缩小，不用滚动就能看全
    let isShort: Bool
    let width: CGFloat
    let previous: SetValues?
    /// 和哪几个动作轮着做，连它自己；没有是空的
    let superset: [String]
    let rested: Rested
    /// 再加一组热身会填多少
    let nextWarmup: () -> SetValues
    /// 正在直接输入重量
    @Binding var typesWeight: Bool
    /// 打开了选刻度的面板
    @Binding var picksStep: Bool
    let onPick: (SetEntry) -> Void
    let onSettings: () -> Void
    let onDemo: () -> Void
    let onDelete: () -> Void
    let onUncheck: () -> Void
    let onUnit: () -> Void
    let onSets: (Bool) -> Void
    let onKind: (SetKind) -> Void
    let onWarmup: () -> Void

    private var mode: TrackingMode { entry.mode }
    private var load: GearLoad { GearLoad(exercise: entry.exercise, kg: set.weightKg, unit: unit) }

    var body: some View {
        VStack(spacing: 0) {
            stage
            VStack(alignment: .leading, spacing: 0) {
                SetCells(entry: entry, current: set, isFixing: isFixing, from: rested.last, rested: rested, onPick: onPick)
                note
                switch mode {
                case .weightReps, .bodyweight, .assisted:
                    GearStage(load: load, height: isShort ? 52 : 80).padding(.horizontal, 12).padding(.vertical, isShort ? 8 : 14)
                    numbers
                case .duration: timed.padding(.top, 16)
                case .cardio: cardio.padding(.top, 16)
                }
                footer
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            // 托盘盖住人偶的脚，看着在前面
            .background { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).fill(Color.tray).shadow(color: .panelShadow, radius: 16, y: -8).overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).strokeBorder(LinearGradient(colors: [.rim, .rim.opacity(0)], startPoint: .top, endPoint: .init(x: 0.5, y: 0.1))) } }
        }
        // 屏幕矮时字再大，动作名就要折行，把加减组的按钮挤到下面去
        .dynamicTypeSize(...(isShort ? DynamicTypeSize.xxxLarge : .accessibility1))
    }

    /// 第几组，后面是动作示范
    private var stage: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                BigPlate().opacity(0.55).frame(width: 380, height: 380).position(x: geo.size.width * 0.78, y: geo.size.height * 0.6)
                    // 上沿淡出，不在标题栏下面切出一条线
                    .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.3)], startPoint: .top, endPoint: .bottom).padding(.bottom, -40) }
                if let subject = entry.exercise.flatMap({ MotionSubject($0) }) {
                    let height = geo.size.height + 22, width = min(geo.size.width * 0.8, height * 1.35)
                    MotionLoop(subject: subject).frame(width: width, height: height).position(x: geo.size.width - width / 2 + 6, y: height / 2)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 8) {
                    Text(entry.title).font(.body).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.8).frame(maxWidth: width * 0.62, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.top, 11)
                    Spacer(minLength: 0)
                    menu
                }
                // 屏幕矮时类型放在右边，不多占一行
                let layout = isShort ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        bigTitle.font(.title.weight(.semibold)).lineLimit(1)
                        Text(TrainingFlow.total(entry)).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(1).rolls(Double((entry.sets ?? []).count))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(TrainingFlow.title(set, in: entry)) \(TrainingFlow.total(entry))")
                    .accessibilityAddTraits([.isHeader, .isStaticText])
                    .accessibilityIdentifier("setTitle")
                    SetKindKey(kind: set.kind, mode: mode, next: nextWarmup, onChange: onKind, onWarmup: onWarmup)
                }
                if !superset.isEmpty {
                    Text(tr("超级组")).font(.caption.weight(.semibold)).foregroundStyle(Color.onPale).padding(.horizontal, 8).padding(.vertical, 3).background(Color.pale, in: .rect(cornerRadius: 7)).padding(.top, 6).accessibilityLabel(SupersetRule.spoken(superset)).accessibilityIdentifier("supersetTag")
                }
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
        }
        .frame(minHeight: isShort ? 128 : 176, maxHeight: .infinity)
    }

    /// 「第 3 组」，数字大一号
    private var bigTitle: Text {
        let title = TrainingFlow.title(set, in: entry), number = "\(TrainingFlow.index(set, in: entry))"
        guard let range = title.range(of: number) else { return Text(title) }
        return Text("\(title[..<range.lowerBound])\(Text(number).font(.din(42, relativeTo: .title)))\(title[range.upperBound...])")
    }

    private var menu: some View {
        Menu {
            if entry.exercise.map({ MotionSubject($0) != nil }) == true { Button(tr("看动作示范"), systemImage: "play.circle", action: onDemo) }
            Button(tr("动作设置"), systemImage: "slider.horizontal.3", action: onSettings)
            Picker(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : tr("记录 RPE"), systemImage: "gauge.with.needle", selection: $set.rpe) { RPEOptions() }.pickerStyle(.menu)
            if set.isCompleted { Button(tr("这组没做"), systemImage: "arrow.uturn.backward", action: onUncheck) }
            if (entry.sets ?? []).count > 1 { Button(tr("删除这组"), systemImage: "trash", role: .destructive, action: onDelete) }
        } label: {
            SquareKey(symbol: "ellipsis")
        }
        .accessibilityLabel(tr("\(entry.title)设置"))
    }

    /// 官方计划自带的说明，例如「1RM 的 75%」
    @ViewBuilder private var note: some View {
        let text = PlanNote.official(entry.note)
        if !text.isEmpty {
            Text(text).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading).padding(.top, 10)
        }
    }

    // MARK: 重量和次数

    /// 次数那格固定宽，剩下的都给重量
    private static let repsWidth: CGFloat = 136
    private var numbers: some View {
        let height: CGFloat = isShort ? 62 : 98, room = max(120, width - 28 - 8 - Self.repsWidth)
        return HStack(spacing: 8) {
            VStack(spacing: 0) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if mode != .weightReps, set.weightKg > 0 { Text(mode == .assisted ? "−" : "+").font(.din(fixed: isShort ? 32 : 44)).accessibilityHidden(true) }
                    BigWeightField(kg: Binding(get: { set.weightKg }, set: { TrainingFlow.setWeight($0, of: set) }), size: height, room: room - 16 - 44 - (mode == .weightReps ? 0 : 22), isTyping: $typesWeight)
                    Button(action: onUnit) {
                        HStack(spacing: 2) {
                            Text(unit.label)
                            Image(systemName: "arrow.left.arrow.right").font(.caption2)
                        }
                        .font(.subheadline)
                        .foregroundStyle(Color.ink2)
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel(unit == .lb ? tr("换成公斤") : tr("换成磅"))
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                Stepper2(step: stepText, downLabel: tr("减少 \(stepText) \(unit.label)"), upLabel: tr("增加 \(stepText) \(unit.label)"), onStep: entry.exercise == nil ? nil : { pickStep() }) { move($0) }
            }
            .padding(8)
            .well()
            VStack(spacing: 0) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    BigRepsField(reps: $set.reps, size: height, room: Self.repsWidth - 16 - 24)
                    Text(tr("次", "reps unit")).font(.subheadline).foregroundStyle(Color.ink2).fixedSize()
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                Stepper2(step: "1", downLabel: tr("少 1 次"), upLabel: tr("多 1 次")) { set.reps = min(999, max(0, set.reps + ($0 ? 1 : -1))) }
            }
            .padding(8)
            .frame(width: Self.repsWidth)
            .well()
        }
        .id(set.persistentModelID)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var stepText: String { PlateRack.text(stepSizes(entry.exercise, unit)) }

    private func move(_ up: Bool) {
        picksStep = false
        TrainingFlow.setWeight(TrainingFlow.nudged(set.weightKg, up: up, entry.exercise, unit: unit, step: stepSizes(entry.exercise, unit)), of: set)
    }
    private func pickStep() {
        TrainingKeyboard.hide()
        picksStep.toggle()
    }

    // MARK: 计时和有氧

    private var timed: some View {
        let running = SetStopwatch.shared.set === set
        return VStack(alignment: .leading, spacing: 12) {
            if running {
                TimelineView(.periodic(from: SetStopwatch.shared.startedAt, by: 1)) { _ in
                    Text(durationText(TimeInterval(SetStopwatch.shared.displaySeconds()))).font(.din(fixed: 96)).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity).padding(8).well()
                }
            } else {
                DurationField(seconds: $set.durationSeconds, size: isShort ? 64 : 88).frame(maxWidth: .infinity).padding(8).well()
                Stepper2(step: tr("5 秒"), downLabel: tr("少 5 秒"), upLabel: tr("多 5 秒")) { set.durationSeconds = max(0, set.durationSeconds + ($0 ? 5 : -5)) }.frame(maxWidth: 220)
                if !set.isCompleted {
                    SegmentPicker(title: tr("计时方式"), options: [(true, tr("倒计时")), (false, tr("正计时"))], selection: $countdown)
                }
                HStack {
                    Text(tr("负重")).foregroundStyle(Color.ink2)
                    WeightField(kg: $set.weightKg).frame(maxWidth: 120)
                    Text(unit.label).foregroundStyle(Color.ink2)
                    Spacer(minLength: 0)
                    if !set.isCompleted, set.durationSeconds > 0 {
                        Button(tr("直接记上")) {
                            WorkoutService.setCompleted(set, true, timer: timer)
                            TrainingFlow.announce(set, unit: unit)
                        }.buttonStyle(.pill)
                    }
                }
            }
        }
    }

    private var cardio: some View {
        VStack(alignment: .leading, spacing: 12) {
            DurationField(seconds: $set.durationSeconds, size: isShort ? 60 : 82).frame(maxWidth: .infinity).padding(8).well()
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

    // MARK: 上次、RPE 和加减组

    private var footer: some View {
        HStack(spacing: 8) {
            if let previous, !set.isCompleted {
                Button {
                    TrainingKeyboard.hide()
                    let kind = set.kind, rpe = set.rpe
                    set.values = previous
                    (set.kind, set.rpe) = (kind, rpe)
                } label: {
                    Text(tr("上次 \(previous.text(mode, unit: unit))")).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading).padding(.leading, 8).frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityHint(tr("填入上次的数值"))
            }
            Spacer(minLength: 0)
            if recordRPE || set.rpe > 0 {
                Menu {
                    Picker("RPE", selection: $set.rpe) { RPEOptions() }.pickerStyle(.inline)
                } label: {
                    Text(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : "RPE —").font(.subheadline.monospacedDigit()).foregroundStyle(set.rpe > 0 ? Color.ink : .ink2).lineLimit(1).fixedSize().frame(minWidth: 52, minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel("RPE")
                .accessibilityValue(set.rpe > 0 ? SetValues.number(set.rpe) : tr("没填"))
            }
            SetCountKey(entry: entry, onChange: onSets)
        }
        .buttonStyle(.plain)
        .padding(.top, isShort ? 4 : 10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// 这一组是正式组还是热身组，点开就能换。只换类型，重量、次数和组数都不动。
/// 练到一半才想起来热身，也在这里加：正式组一组不少，前面多一组热身，右边写着会填多少
struct SetKindKey: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let kind: SetKind
    let mode: TrackingMode
    let next: () -> SetValues
    let onChange: (SetKind) -> Void
    let onWarmup: () -> Void

    var body: some View {
        Menu {
            Picker(tr("组类型"), selection: Binding { kind } set: { onChange($0) }) { ForEach(SetKind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            Divider()
            Button(tr("加一组热身") + preview, systemImage: "plus", action: onWarmup)
        } label: {
            HStack(spacing: 6) {
                Text(kind.title).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Color.ink2)
            }
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background { KeyCap(radius: 12) }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(kind.title)
        .accessibilityHint(tr("更改组类型，或者加一组热身"))
        .accessibilityIdentifier("setKind")
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// 「40×8」。推算不出来的不写
    private var preview: String {
        let values = next()
        return values.isFilled(mode) && (mode != .weightReps || values.weightKg > 0) ? "\u{2003}" + values.text(mode, unit: unit) : ""
    }
}

/// 训练页和休息页之间交接。改它不用重画
final class Rested {
    /// 刚做完、正在休息的是哪一组。休息完回来，蓝色那块从它滑到下一组；用过就清掉
    var last: PersistentIdentifier?
    /// 现在这组的格子在屏幕哪里。按完「完成」，它从这里飞到表盘中间
    var cell: CGPoint?
}

/// 一排是这个动作的全部组：做完的打勾，正在做的高亮。换到下一组时，蓝色那块滑过去
struct SetCells: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let entry: WorkoutEntry
    let current: SetEntry?
    let isFixing: Bool
    let rested: Rested?
    let onPick: (SetEntry) -> Void
    /// 刚从休息页回来：蓝色那块先停在做完的那组上，再滑到现在这组
    @State private var from: PersistentIdentifier?
    private static let gap: CGFloat = 6

    init(entry: WorkoutEntry, current: SetEntry?, isFixing: Bool, from: PersistentIdentifier? = nil, rested: Rested? = nil, onPick: @escaping (SetEntry) -> Void) {
        (self.entry, self.current, self.isFixing, self.rested, self.onPick) = (entry, current, isFixing, rested, onPick)
        _from = State(initialValue: Moves.isOff ? nil : from)
    }

    var body: some View {
        let sets = entry.sortedSets, now = sets.first { $0.persistentModelID == from } ?? current
        Group {
            if sets.count <= 5 { row(sets, now) } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        row(sets, now, width: 66).padding(.horizontal, 14).padding(.bottom, 3).answersTouchesAtOnce()
                    }
                    .scrollIndicators(.hidden)
                    .padding(.horizontal, -14)
                    // 加减了组也要滚回来，现在这组始终看得见
                    .onChange(of: [current?.persistentModelID] + sets.map(\.persistentModelID), initial: true) { _, ids in if let id = ids[0] { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
        }
        .animation(Moves.slide, value: now?.persistentModelID)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .onAppear { from = nil }
    }

    /// 三层：底下是每组的颜色，中间是滑来滑去的蓝色，上面是字
    private func row(_ sets: [SetEntry], _ now: SetEntry?, width: CGFloat? = nil) -> some View {
        HStack(spacing: Self.gap) { ForEach(sets) { cell($0, isCurrent: $0 === now).frame(width: width).id($0.persistentModelID) } }
            .background(alignment: .leading) {
                GeometryReader { geo in
                    if let i = sets.firstIndex(where: { $0 === now }) {
                        let each = (geo.size.width - Self.gap * CGFloat(sets.count - 1)) / CGFloat(sets.count)
                        KeyCap(fill: .brand, edge: .brandEdge, radius: 14).frame(width: max(0, each), height: geo.size.height)
                            .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { rested?.cell = $0 }
                            .offset(x: CGFloat(i) * (each + Self.gap))
                            .transition(.opacity)
                    }
                }
            }
            .background { HStack(spacing: Self.gap) { ForEach(sets) { ground($0).frame(width: width) } } }
    }

    /// 热身组只描一圈边，不填颜色，和模板里的一样。做完了也分得开
    @ViewBuilder private func ground(_ set: SetEntry) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        if set.kind == .warmup { shape.strokeBorder(set.isCompleted ? Color.doneInk.opacity(0.5) : .ghost, lineWidth: 1.5) } else { shape.fill(set.isCompleted ? Color.donePale : .well) }
    }

    private func cell(_ set: SetEntry, isCurrent: Bool) -> some View {
        Button { onPick(set) } label: {
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    if set.isCompleted, !isCurrent { Image(systemName: "checkmark").font(.subheadline.bold()).transition(DrawnIn()) } else if set.kind != .warmup {
                        Text("\(TrainingFlow.index(set, in: entry))").font(.din(18, relativeTo: .body))
                    }
                    // 热身不写第几组，正式组从 1 数起
                    if let badge = set.kind.badge { Text(badge).font(set.kind == .warmup ? .subheadline.weight(.semibold) : .caption.weight(.semibold)) }
                }
                .frame(height: 20)
                Text(isCurrent ? isFixing ? tr("在改") : tr("现在") : set.values.text(entry.mode, unit: unit)).font(isCurrent ? .caption.weight(.semibold) : .din(13, relativeTo: .caption))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(isCurrent ? Color.onBrand : set.isCompleted ? .doneInk : .ink2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(set.kind.spoken(TrainingFlow.index(set, in: entry)))\(tr("，"))\(set.values.text(entry.mode, unit: unit))\(set.isCompleted ? tr("，已完成") : "")")
        .accessibilityAddTraits(set === current ? .isSelected : [])
    }
}

/// 「− 5 组 +」：加一组、减一组，数的是全部组，热身也算。只减没做的，没有可减的就变灰
struct SetCountKey: View {
    let entry: WorkoutEntry
    let onChange: (Bool) -> Void

    var body: some View {
        let count = (entry.sets ?? []).count
        Stepper2(step: tr("\(count) 组"), count: count, downLabel: tr("减一组"), upLabel: tr("加一组"), canGoDown: TrainingFlow.removable(entry) != nil, repeats: false, action: onChange)
            .frame(width: 152)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// 休息：一圈刻度一格一格熄灭，下面是接下来的一组
struct RestPage: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(RestTimer.self) private var timer
    let step: TrainingFlow.Step?
    let last: SetEntry?
    let isShort: Bool
    let isNewEntry: Bool
    /// 刚才换过来之前做的动作；有的话问要不要两个轮着做
    let partner: String?
    let rested: Rested
    /// 再加一组热身会填多少
    let nextWarmup: () -> SetValues
    let onFix: (SetEntry) -> Void
    let onPair: () -> Void
    let onKind: (SetKind) -> Void
    let onWarmup: () -> Void
    /// 刚按完「完成」进来的，表盘张开、下面的卡片托上来，做完的那组同时从格子飞到表盘中间。第一帧就都看得见，不等动画
    private var isFresh: Bool { TrainingFlow.isJustDone(last) }
    private var dial: CGFloat { isShort ? 200 : 284 }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let shown = timer.displaySeconds(at: context.date), part = min(1, max(0, shown / max(timer.total, 1)))
                RestDial(part: part).frame(width: dial, height: dial).enters(isFresh, scale: 0.9)
                    .overlay {
                        // 小屏上圈小，往里收一点，绿色那块的角才不碰到刻度
                        VStack(spacing: isShort ? -5 : 0) {
                            VStack(spacing: isShort ? 0 : 2) {
                                Text(timer.isCountUp ? tr("已休息") : tr("休息")).font(.subheadline).foregroundStyle(Color.ink2)
                                Text(durationText(shown)).font(.din(fixed: dial * (isShort ? 0.27 : 0.295))).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(countsDown: !timer.isCountUp))
                            }
                            .accessibilityElement(children: .combine)
                            if let last, let entry = last.entry { done(last, entry) }
                        }
                        .padding(.horizontal, dial * (isShort ? 0.18 : 0.15))
                    }
            }
            HStack(spacing: 10) {
                Button("−15") { timer.adjust(-15) }.accessibilityLabel(tr("减少 15 秒"))
                Button("+15") { timer.adjust(15) }.accessibilityLabel(tr("增加 15 秒"))
            }
            .font(.din(17))
            .buttonStyle(MainButtonStyle(.quiet, height: 42))
            .frame(width: 170)
            .padding(.top, isShort ? 6 : 14)
            Spacer(minLength: isShort ? 10 : 18)
            if let step { next(step).enters(isFresh, dy: 24) }
        }
        .padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 刚做完的那一组，和训练页上面打了勾的格子一个样子，点它就能改
    private func done(_ set: SetEntry, _ entry: WorkoutEntry) -> some View {
        let title = TrainingFlow.title(set, in: entry), value = set.values.text(entry.mode, unit: unit)
        return Button { onFix(set) } label: {
            Label { Text("\(title) \(value)") } icon: { Image(systemName: "checkmark").drawsIn() }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.doneInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, isShort ? 8 : 12)
                .frame(minHeight: isShort ? 28 : 32)
                .background { if set.kind == .warmup { RoundedRectangle(cornerRadius: 11).strokeBorder(Color.doneInk.opacity(0.5), lineWidth: 1.5) } else { RoundedRectangle(cornerRadius: 11).fill(Color.donePale) } }
                .enters(isFresh, from: rested.cell)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title)\(tr("，"))\(title)\(tr("，"))\(value)\(tr("，已完成"))")
        .accessibilityHint(tr("改这一组"))
        .accessibilityIdentifier("lastDone")
    }

    private func next(_ step: TrainingFlow.Step) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(isNewEntry ? tr("接下来换动作") : tr("接下来")).font(.footnote).foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                // 休息时也能换类型、加热身，倒计时照走
                SetKindKey(kind: step.set.kind, mode: step.entry.mode, next: nextWarmup, onChange: onKind, onWarmup: onWarmup).padding(.vertical, -6)
            }
            .padding(.leading, 10).padding(.top, 4)
            HStack(spacing: 10) {
                ExerciseFigure(step.entry.exercise, load: GearLoad(exercise: step.entry.exercise, kg: step.set.weightKg, unit: unit), width: isShort ? 88 : 122, height: isShort ? 70 : 104).padding(.top, isShort ? 0 : -22)
                VStack(alignment: .leading, spacing: 2) {
                    let title = Text(TrainingFlow.title(step.set, in: step.entry)).font(.title3.weight(.semibold)), total = Text(TrainingFlow.total(step.entry)).font(.footnote).foregroundStyle(Color.ink2)
                    // 有热身时后面那句长，放不下就换行
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { title; total }
                        VStack(alignment: .leading, spacing: 0) { title; total }
                    }
                    .lineLimit(1)
                    Text(step.entry.title).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2)
                    Text(SpokenSetWriter.summary([step.set.values], mode: step.entry.mode, unit: unit)).font(.din(22, relativeTo: .title3)).lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer(minLength: 0)
            }
            .card(padding: 10)
            .accessibilityElement(children: .combine)
            if let partner {
                Button(action: onPair) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(Color.link)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tr("和\(partner)轮着做")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.8)
                            Text(tr("一个动作一组，练完一轮再休息")).font(.caption).foregroundStyle(Color.ink2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pairEntries")
            }
        }
        .tray()
    }
}

/// 90 格刻度，part 是还亮着的比例
private struct RestDial: View {
    let part: Double
    var body: some View {
        Canvas { c, size in
            let o = CGPoint(x: size.width / 2, y: size.height / 2), R = min(size.width, size.height) / 2, lit = Int((part * 90).rounded(.up))
            for i in 0..<90 {
                let a = Double(i) * 4 * .pi / 180 - .pi / 2
                var tick = Path()
                tick.move(to: CGPoint(x: o.x + cos(a) * R * 0.86, y: o.y + sin(a) * R * 0.86))
                tick.addLine(to: CGPoint(x: o.x + cos(a) * R * 0.985, y: o.y + sin(a) * R * 0.985))
                c.stroke(tick, with: .color(i < lit ? .brand : .hairline), style: StrokeStyle(lineWidth: max(2.5, R * 0.027), lineCap: .round))
            }
        }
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
        let entries = workout.sortedEntries, current = VoiceLogger.shared.current(in: workout)
        NavigationStack {
            PageList {
                ForEach(entries) { entry in
                    let superset = TrainingFlow.superset(entry), sets = entry.sortedSets, shown = TrainingFlow.pending(entry) ?? sets.last
                    let facts = [tr("\(sets.filter(\.isCompleted).count) / \(sets.count) 组")] + (shown.map { [SpokenSetWriter.summary([$0.values], mode: entry.mode, unit: unit)] } ?? [])
                    HStack(spacing: 0) {
                        Button { onAction(.choose(entry)) } label: {
                            PlainRow(title: entry.title, detail: ((superset.isEmpty ? [] : [tr("超级组")]) + facts).joined(separator: " · "), height: 60) {
                                ExerciseThumb(exercise: entry.exercise, size: 46)
                            }
                        }
                        .accessibilityLabel(([entry.title] + (superset.isEmpty ? [] : [SupersetRule.spoken(superset.map(\.title))]) + facts).joined(separator: tr("，")))
                        .accessibilityAddTraits(entry === current ? .isSelected : [])
                        Button { onAction(.settings(entry)) } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 48, height: 48).contentShape(.rect) }
                            .accessibilityLabel(tr("\(entry.title)设置"))
                    }
                    .buttonStyle(.plain)
                    // 轮着做的几个左边连成一条竖线，两个超级组挨着也分得开
                    .overlay(alignment: .leading) {
                        if !superset.isEmpty { Rectangle().fill(Color.link).frame(width: 3).padding(.top, entry === superset.first ? 8 : 0).padding(.bottom, entry === superset.last ? 8 : 0).offset(x: -10).accessibilityHidden(true) }
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 8))
                    .listRowSeparator(.hidden)
                    .listRowBackground(entry === current ? Color.pale : .page)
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

/// 左减右加，中间写每次变多少；按住会连续变
struct Stepper2: View {
    let step: String
    /// 中间写的是现在有多少，会跟着变
    var count: Int?
    let downLabel: String, upLabel: String
    var canGoDown = true
    /// 加减组一下只变一组，按久了也不连着变
    var repeats = true
    /// 点中间的数，换一个刻度
    var onStep: (() -> Void)?
    let action: (Bool) -> Void
    @State private var taps = 0

    var body: some View {
        HStack(spacing: 0) {
            button("minus", downLabel, false)
            Text(step).font(.din(onStep == nil ? 14 : 17, relativeTo: .footnote)).foregroundStyle(onStep == nil ? Color.ink2 : .link).lineLimit(1).fixedSize().rolls(Double(count ?? 0)).accessibilityHidden(true)
            button("plus", upLabel, true)
        }
        .frame(height: 46)
        // 盖在中间，加减号还在原来的位置，不变小
        .overlay {
            if let onStep {
                Button(action: onStep) { Color.clear.frame(width: 46).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("每次加减 \(step)"))
                    .accessibilityHint(tr("换一个刻度"))
                    .accessibilityIdentifier("weightStep")
            }
        }
        .background { KeyCap(radius: 14) }
        .padding(.bottom, 3)
        .sensoryFeedback(.selection, trigger: taps)
    }
    private func button(_ symbol: String, _ label: String, _ isUp: Bool) -> some View {
        Button {
            TrainingKeyboard.hide()
            taps += 1
            action(isUp)
        } label: { Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Color.ink).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect) }
            .buttonStyle(StepKeyStyle())
            .buttonRepeatBehavior(repeats ? .enabled : .disabled)
            .opacity(isUp || canGoDown ? 1 : 0.3)
            .disabled(!isUp && !canGoDown)
            .accessibilityLabel(label)
            // 「加一组，5 组」
            .accessibilityValue(repeats ? "" : step)
    }
}

/// 点一下直接输入的大号重量
private struct BigWeightField: View {
    @Binding var kg: Double
    let size: CGFloat, room: CGFloat
    @Binding var isTyping: Bool
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.decimalPad)
            .bigNumber(size, room, focused ? text : unit.number(kg), value: unit.fromKg(kg))
            .focused($focused)
            .accessibilityLabel(tr("重量，单位 \(unit.label)"))
            .onAppear { text = unit.number(kg) }
            .onChange(of: text) { if focused, let value = unit.parse(text) { kg = value } }
            .onChange(of: kg) { if !focused { text = unit.number(kg) } }
            .onChange(of: unit) { text = unit.number(kg) }
            .onChange(of: focused) {
                text = focused && kg == 0 ? "" : unit.number(kg)
                isTyping = focused
            }
    }
}
private struct BigRepsField: View {
    @Binding var reps: Int
    let size: CGFloat, room: CGFloat
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("0", text: $text)
            .keyboardType(.numberPad)
            .bigNumber(size, room, focused ? text : String(reps), value: Double(reps))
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
    /// 位数多了自动变小，刚好放进格子，单位不会被挤掉。
    /// 输入框里的字不会滚，所以把它藏起来只留光标，上面盖一层一样大的数字。没在输入时直接写现在的数，不等输入框跟上
    func bigNumber(_ size: CGFloat, _ room: CGFloat, _ text: String, value: Double) -> some View {
        let font = Font.din(fixed: size, fitting: text, in: room)
        return self.font(font)
            .foregroundStyle(.clear)
            .fixedSize()
            .overlay { Text(text).font(font).foregroundStyle(Color.ink).fixedSize().rolls(value).allowsHitTesting(false).accessibilityHidden(true) }
            .contentShape(.rect)
    }
}

struct RPEOptions: View {
    var body: some View {
        Text(tr("不记录")).tag(0.0)
        ForEach(Array(stride(from: 10.0, through: 6.0, by: -0.5)), id: \.self) { Text(SetValues.number($0)).tag($0) }
    }
}
