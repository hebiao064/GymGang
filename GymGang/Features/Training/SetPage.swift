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
    /// 这一页不用滚动能放多高
    let room: CGFloat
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
    let onPlates: () -> Void
    let onDelete: () -> Void
    let onUncheck: () -> Void
    let onUnit: () -> Void
    let onSets: (Bool) -> Void
    let onKind: (SetKind) -> Void
    let onWarmup: () -> Void

    private var mode: TrackingMode { entry.mode }
    private var load: GearLoad { GearLoad(exercise: entry.exercise, kg: set.weightKg, unit: unit) }

    var body: some View {
        StageRoom(room: room - (isShort ? 2 : 7), least: isShort ? 118 : 150, most: max(194, width * 0.536)) {
            SetStage(title: entry.title, headline: TrainingFlow.title(set, in: entry), number: TrainingFlow.index(set, in: entry), detail: TrainingFlow.total(entry), exercise: entry.exercise, superset: superset, isShort: isShort)
                .overlay(alignment: .topTrailing) { menu.padding(.top, 4).padding(.trailing, 6) }
            VStack(spacing: 0) {
                SetStations(entry: entry, current: set, isFixing: isFixing, width: width, from: rested.last, rested: rested, onPick: onPick).padding(.top, isShort ? 5 : 13)
                note
                switch mode {
                case .weightReps, .bodyweight, .assisted:
                    gear
                    Spacer(minLength: isShort ? 2 : 6)
                    // 屏幕高的手机上，多出来的地方先给它
                    numbers.layoutPriority(1)
                case .duration:
                    Spacer(minLength: 14)
                    timed
                case .cardio:
                    Spacer(minLength: 14)
                    cardio
                }
                Spacer(minLength: 0)
                footer
            }
        }
        .padding(.top, isShort ? 2 : 7)
        // 屏幕矮时字再大，动作名就要折行，把加减组的按钮挤到下面去
        .dynamicTypeSize(...(isShort ? DynamicTypeSize.xxxLarge : .accessibility1))
    }

    private var menu: some View {
        Menu {
            if entry.exercise.map({ MotionSubject($0) != nil }) == true { Button(tr("看动作示范"), systemImage: "play.circle", action: onDemo) }
            Button(tr("动作设置"), systemImage: "slider.horizontal.3", action: onSettings)
            Picker(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : tr("记录 RPE"), systemImage: "gauge.with.needle", selection: $set.rpe) { RPEOptions() }.pickerStyle(.menu)
            if set.isCompleted { Button(tr("这组没做"), systemImage: "arrow.uturn.backward", action: onUncheck) }
            if (entry.sets ?? []).count > 1 { Button(tr("删除这组"), systemImage: "trash", role: .destructive, action: onDelete) }
        } label: {
            RoundKey(symbol: "ellipsis", kind: .clear)
        }
        .accessibilityLabel(tr("\(entry.title)设置"))
    }

    /// 官方计划自带的说明，例如「1RM 的 75%」
    @ViewBuilder private var note: some View {
        let text = PlanNote.official(entry.note)
        if !text.isEmpty {
            Text(text).sized(14, as: .subheadline).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
        }
    }

    // MARK: 器械

    /// 左边画着装了多少，中间写每边挂哪几片，点开能改杠重和有哪些片
    private var gear: some View {
        let height: CGFloat = isShort ? 44 : 55, load = load
        return Button(action: onPlates) {
            HStack(spacing: 11) {
                GearView(load: load, height: isShort ? 34 : 42).frame(width: 114)
                caption(load).sized(15, as: .subheadline).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.link).opacity(load.usesPlates ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .frame(height: height)
            .overlay(alignment: .top) { Color.hairline.frame(height: 1) }
            .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(load.usesPlates)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityLabel(load.caption.isEmpty ? entry.exercise?.equipment.title ?? "" : load.caption)
        .accessibilityHint(load.usesPlates ? tr("杠铃片计算器") : "")
        .accessibilityRemoveTraits(load.usesPlates ? [] : .isButton)
        .accessibilityIdentifier("plates")
    }
    /// 「每边 **20 + 5 + 2.5** kg」；不挂片的写用什么器械。
    /// 一段一段接成 Text，不用 AttributedString：系统第一次转换它要准备很久，正好卡在打开训练页的时候，点加减时每次又要重转
    private func caption(_ load: GearLoad) -> Text {
        let text = load.caption
        guard !text.isEmpty else { return Text(entry.exercise?.equipment.title ?? "") }
        func isNumber(_ character: Character) -> Bool { character.isNumber || ".+×".contains(character) }
        var rest = (text.contains(where: \.isNumber) ? "\(text)\u{a0}\(load.isPounds ? "lb" : "kg")" : text)[...], result = LocalizedStringKey.StringInterpolation(literalCapacity: 0, interpolationCount: 9)
        while let first = rest.first {
            let bold = isNumber(first), piece = rest.prefix { isNumber($0) == bold }
            result.appendInterpolation(Text(String(piece)).fontWeight(bold ? .semibold : nil).foregroundStyle(bold ? Color.ink : .ink2))
            rest = rest[piece.endIndex...]
        }
        return Text(LocalizedStringKey(stringInterpolation: result))
    }

    // MARK: 重量和次数

    /// 重量宽一些，次数窄一些
    private static let share: CGFloat = 1.42 / 2.42, gap: CGFloat = 14
    private var numbers: some View {
        let height: CGFloat = isShort ? 64 : 103, size: CGFloat = isShort ? 58 : 86, wide = (width - Self.gap) * Self.share, narrow = width - Self.gap - wide
        return HStack(spacing: Self.gap) {
            VStack(spacing: 0) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    if mode != .weightReps, set.weightKg > 0 { Text(mode == .assisted ? "−" : "+").font(.big(isShort ? 28 : 38)).accessibilityHidden(true) }
                    BigWeightField(kg: Binding(get: { set.weightKg }, set: { TrainingFlow.setWeight($0, of: set) }), size: size, room: wide - 62 - (mode == .weightReps ? 0 : 26), isTyping: $typesWeight)
                    Button(action: onUnit) {
                        HStack(spacing: 4) {
                            Text(unit.label)
                            Image(systemName: "arrow.left.arrow.right").imageScale(.small).font(.fixed(12))
                        }
                        .sized(16, .semibold, as: .callout)
                        .foregroundStyle(Color.link)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel(unit == .lb ? tr("换成公斤") : tr("换成磅"))
                }
                .frame(width: wide).frame(minHeight: height, idealHeight: height, maxHeight: isShort ? height : height + 32)
                Stepper2(step: stepText, downLabel: tr("减少 \(stepText) \(unit.label)"), upLabel: tr("增加 \(stepText) \(unit.label)"), height: isShort ? 46 : 50, onStep: entry.exercise == nil ? nil : { pickStep() }) { move($0) }
            }
            .frame(width: wide)
            VStack(spacing: 0) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    BigRepsField(reps: $set.reps, size: size, room: narrow - 26)
                    Text(tr("次", "reps unit")).sized(16, as: .callout).foregroundStyle(Color.ink2).fixedSize()
                }
                .frame(width: narrow).frame(minHeight: height, idealHeight: height, maxHeight: isShort ? height : height + 32)
                Stepper2(step: "1", downLabel: tr("少 1 次"), upLabel: tr("多 1 次"), height: isShort ? 46 : 50) { set.reps = min(999, max(0, set.reps + ($0 ? 1 : -1))) }
            }
            .frame(width: narrow)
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
                    Text(durationText(TimeInterval(SetStopwatch.shared.displaySeconds()))).font(.big(86)).tracking(-2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, minHeight: isShort ? 80 : 120)
                }
            } else {
                DurationField(seconds: $set.durationSeconds, size: isShort ? 64 : 88).frame(maxWidth: .infinity)
                Stepper2(step: tr("5 秒"), downLabel: tr("少 5 秒"), upLabel: tr("多 5 秒")) { set.durationSeconds = max(0, set.durationSeconds + ($0 ? 5 : -5)) }.frame(maxWidth: 220).frame(maxWidth: .infinity)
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
            DurationField(seconds: $set.durationSeconds, size: isShort ? 60 : 82).frame(maxWidth: .infinity)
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

    // MARK: 类型、上次、RPE 和加减组

    private var footer: some View {
        HStack(spacing: 8) {
            SetKindKey(kind: set.kind, mode: mode, next: nextWarmup, onChange: onKind, onWarmup: onWarmup)
            reference.frame(maxWidth: .infinity)
            if recordRPE || set.rpe > 0 {
                Menu {
                    Picker("RPE", selection: $set.rpe) { RPEOptions() }.pickerStyle(.inline)
                } label: {
                    Text(set.rpe > 0 ? "RPE \(SetValues.number(set.rpe))" : "RPE —").sized(14, .medium, as: .footnote).monospacedDigit().foregroundStyle(set.rpe > 0 ? Color.ink : .ink2).lineLimit(1).fixedSize().frame(minWidth: 48, minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel("RPE")
                .accessibilityValue(set.rpe > 0 ? SetValues.number(set.rpe) : tr("没填"))
            }
            SetCountKey(entry: entry, onChange: onSets)
        }
        .buttonStyle(.plain)
        .frame(minHeight: isShort ? 52 : 60)
        .overlay(alignment: .bottom) { Color.hairline.frame(height: 1) }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// 正式组写上次做了多少，点一下照填；热身写后面的正式组多重，好知道离它还差多少
    @ViewBuilder private var reference: some View {
        if let previous, !set.isCompleted {
            Button {
                TrainingKeyboard.hide()
                let kind = set.kind, rpe = set.rpe
                set.values = previous
                (set.kind, set.rpe) = (kind, rpe)
            } label: { beside(tr("上次"), previous) }
                .accessibilityLabel(tr("上次 \(previous.text(mode, unit: unit))"))
                .accessibilityHint(tr("填入上次的数值"))
        } else if set.kind == .warmup, let work = entry.sortedSets.first(where: { $0.kind != .warmup }), work.values.isFilled(mode) {
            beside(tr("正式组"), work.values).accessibilityElement(children: .combine)
        }
    }
    private func beside(_ title: String, _ values: SetValues) -> some View {
        Text("\(Text(title).foregroundStyle(Color.ink2)) \(Text(values.text(mode, unit: unit)).fontWeight(.semibold).foregroundStyle(Color.ink))")
            .sized(15, as: .subheadline).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center).frame(minHeight: 44).contentShape(.rect)
    }
}

/// 上面是大卡片，下面是别的。小屏幕上卡片让出地方，一页放得下就不用滚；大屏幕上长到 most 为止，剩下的留给下面
struct StageRoom: Layout {
    let room: CGFloat, least: CGFloat, most: CGFloat

    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> (stage: CGFloat, rest: CGFloat) {
        let rest = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height, stage = min(most, max(least, room - rest))
        return (stage, max(rest, room - stage))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let parts = heights(proposal.width, subviews)
        return CGSize(width: proposal.width ?? 0, height: parts.stage + parts.rest)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let parts = heights(bounds.width, subviews)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: parts.stage))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + parts.stage), proposal: ProposedViewSize(width: bounds.width, height: parts.rest))
    }
}

/// 浅蓝大卡片：动作名、第几组，右边是动作示范，后面露出大半个刻度盘，盘跟着卡片变大变小
struct SetStage: View {
    let title: String, headline: String
    /// 大字里这个数字再大一号
    var number: Int?
    let detail: String
    let exercise: Exercise?
    var superset: [String] = []
    var rail: [[SetDots.Dot]] = []
    let isShort: Bool
    @ScaledMetric(relativeTo: .title2) private var wordSize: CGFloat = 24
    @ScaledMetric(relativeTo: .title2) private var numberSize: CGFloat = 53

    var body: some View {
        GeometryReader { geo in
            if let subject = exercise.flatMap({ MotionSubject($0) }) {
                let height = geo.size.height * 0.88, width = min(geo.size.width * 0.56, height * 1.11)
                MotionLoop(subject: subject).frame(width: width, height: height).position(x: geo.size.width - 14 - width / 2, y: geo.size.height * 0.52)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).sized(title.count > 5 ? 20 : 23, .bold, as: .title3).tracking(-0.5).lineLimit(2).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true).padding(.trailing, exercise == nil ? 44 : 0)
                if !superset.isEmpty {
                    Label(tr("超级组"), systemImage: "arrow.left.arrow.right").sized(13, .semibold, as: .footnote).labelStyle(TagLabel()).foregroundStyle(Color.link).padding(.top, 4).accessibilityElement(children: .ignore).accessibilityLabel(SupersetRule.spoken(superset)).accessibilityAddTraits(.isStaticText).accessibilityIdentifier("supersetTag")
                }
                Spacer(minLength: 2)
                VStack(alignment: .leading, spacing: isShort ? 0 : 5) {
                    big.lineLimit(1).minimumScaleFactor(0.6)
                    Text(detail).sized(15, as: .subheadline).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.7).rolls(Double(detail.filter(\.isNumber)) ?? 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(headline) \(detail)")
                .accessibilityAddTraits([.isHeader, .isStaticText])
                .accessibilityIdentifier("setTitle")
                if !rail.isEmpty { SetRail(groups: rail, height: 8, ghost: .stageGhost).padding(.top, 10) }
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: geo.size.width * (rail.isEmpty ? 0.55 : 0.6), maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, 17)
            .padding(.top, isShort ? 12 : 20)
            .padding(.bottom, isShort ? 10 : 17)
        }
        .frame(minHeight: isShort ? 118 : 150, idealHeight: 194, maxHeight: .infinity)
        .background { GeometryReader { geo in StagePlate(radius: 28, dial: geo.size.height * 1.28, offset: CGSize(width: geo.size.height * 0.12, height: geo.size.height * -0.18)) } }
    }

    /// 「第 3 组」，数字大一号
    private var big: Text {
        let words = Font.fixed(wordSize, .bold), scale = isShort ? 0.75 : 1
        guard let number, let range = headline.range(of: "\(number)") else { return Text(headline).font(.fixed(wordSize * 1.25, .bold)) }
        return Text("\(Text(headline[..<range.lowerBound]).font(words))\(Text("\(number)").font(.fixed(numberSize * scale, .bold)))\(Text(headline[range.upperBound...]).font(words))")
    }
}
private struct TagLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 4) { configuration.icon.imageScale(.small); configuration.title } }
}

/// 这一组是正式组还是热身组，点开就能换。只换类型，重量、次数和组数都不动。
/// 练到一半才想起来热身，也在这里加：正式组一组不少，前面多一组热身，右边写着会填多少
struct SetKindKey: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let kind: SetKind
    let mode: TrackingMode
    /// 地方不够，只放一个图标
    var isTight = false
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
                if isTight { Image(systemName: "ellipsis").frame(width: 18) } else {
                    Text(kind.title)
                    Image(systemName: "chevron.down").imageScale(.small)
                }
            }
            .sized(15, .semibold, as: .subheadline)
            .foregroundStyle(Color.link)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(Color.highlight, in: .rect(cornerRadius: 15))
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

/// 全部动作：看进度、挑一个先做、加动作、调整顺序
struct WorkoutEntriesView: View {
    enum Action { case choose(WorkoutEntry), settings(WorkoutEntry), add, more, finish, discard }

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
                    DiscardButton(done: workout.completedSets.count, finish: { onAction(.finish) }) { onAction(.discard) }.foregroundStyle(Color.danger).padding(.leading, 58)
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
    var height: CGFloat = 50
    /// 点中间的数，换一个刻度
    var onStep: (() -> Void)?
    let action: (Bool) -> Void
    @State private var taps = 0

    var body: some View {
        HStack(spacing: 0) {
            button("minus", downLabel, false)
            Text(step).sized(16, .semibold, as: .callout).monospacedDigit().foregroundStyle(onStep == nil ? Color.ink : .link).lineLimit(1).fixedSize().rolls(Double(count ?? 0)).accessibilityHidden(true)
            button("plus", upLabel, true)
        }
        .frame(height: height)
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
        .background { KeyCap(fill: .row, radius: height > 46 ? 16 : 15) }
        .sensoryFeedback(.selection, trigger: taps)
    }
    private func button(_ symbol: String, _ label: String, _ isUp: Bool) -> some View {
        Button {
            TrainingKeyboard.hide()
            taps += 1
            action(isUp)
        } label: { Image(systemName: symbol).font(.fixed(height > 46 ? 20 : 17, .medium)).foregroundStyle(Color.link).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect) }
            .buttonStyle(StepKeyStyle())
            .buttonRepeatBehavior(repeats ? .enabled : .disabled)
            .opacity(isUp || canGoDown ? 1 : 0.3)
            .disabled(!isUp && !canGoDown)
            .accessibilityLabel(label)
            // 「加一组，5 组」
            .accessibilityValue(repeats ? "" : step)
    }
}

/// 点一下直接输入的大号重量。没在输入时，框里直接是现在的数，不靠变化通知去跟：一帧里连改好几次，通知会漏，读屏就念成旧的数
private struct BigWeightField: View {
    @Binding var kg: Double
    let size: CGFloat, room: CGFloat
    @Binding var isTyping: Bool
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    /// 正在输入的字，还没动过是空的
    @State private var typed: String?
    @FocusState private var focused: Bool

    private var shown: String { focused ? typed ?? unit.number(kg) : unit.number(kg) }

    var body: some View {
        TextField("0", text: Binding { shown } set: { new in
            guard focused, new != shown else { return }
            typed = new
            if let value = unit.parse(new) { kg = value }
        })
            .keyboardType(.decimalPad)
            .bigNumber(size, room, shown, value: unit.fromKg(kg))
            .focused($focused)
            .accessibilityLabel(tr("重量，单位 \(unit.label)"))
            .onChange(of: unit) { typed = nil }
            .onChange(of: focused) {
                // 0 不用先删掉
                typed = focused && kg == 0 ? "" : nil
                isTyping = focused
            }
    }
}
private struct BigRepsField: View {
    @Binding var reps: Int
    let size: CGFloat, room: CGFloat
    @State private var typed: String?
    @FocusState private var focused: Bool

    private var shown: String { focused ? typed ?? String(reps) : String(reps) }

    var body: some View {
        TextField("0", text: Binding { shown } set: { new in
            guard focused, new != shown else { return }
            typed = new
            if new.isEmpty { reps = 0 } else if let value = Int(new), (0...999).contains(value) { reps = value }
        })
            .keyboardType(.numberPad)
            .bigNumber(size, room, shown, value: Double(reps))
            .focused($focused)
            .accessibilityLabel(tr("次数"))
            .onChange(of: focused) { typed = focused && reps == 0 ? "" : nil }
    }
}
private extension View {
    /// 位数多了自动变小，刚好放进格子，单位不会被挤掉。
    /// 输入框里的字不会滚，所以把它藏起来只留光标，上面盖一层一样大的数字。没在输入时直接写现在的数，不等输入框跟上
    func bigNumber(_ size: CGFloat, _ room: CGFloat, _ text: String, value: Double) -> some View {
        let digits = CGFloat(max(1, text.filter(\.isNumber).count)) * 0.63 + (text.contains(".") ? 0.3 : 0)
        let font = Font.fixed(min(size * TypeSettings.scale, room / digits), .bold).monospacedDigit()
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
