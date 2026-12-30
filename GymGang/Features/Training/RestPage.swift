import SwiftUI

/// 休息：一圈蓝线慢慢变短，下面是刚做完的那组和接下来的一组
struct RestPage: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(RestTimer.self) private var timer
    let step: TrainingFlow.Step?
    let last: SetEntry?
    /// 这一页能用的大小，表盘跟着它变，小屏幕上也不用滚
    let size: CGSize
    /// 说话的面板升起来，盖住了这一页底下多少
    let covered: CGFloat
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
    /// 「接下来」那张卡比平时高出多少：英文动作名常要写两行
    @State private var extra: CGFloat = 0
    /// 刚按完「完成」进来的，表盘张开、下面的卡片托上来，做完的那组同时从圆点飞下来。第一帧就都看得见，不等动画
    private var isFresh: Bool { TrainingFlow.isJustDone(last) }
    private var isShort: Bool { size.height < 500 }
    /// 除了表盘，别的一共多高
    private var others: CGFloat { (isShort ? 200 : 278) + (last == nil ? -50 : 0) + extra }
    /// 没有面板时的表盘
    private var full: CGFloat { min(max(size.height - others - (partner == nil ? 0 : 62), 176), size.width * 0.82, 340) }
    /// 面板升起来时，「接下来」整块让到它上面，表盘小一点。实在放不下就先收起来，不能只露半行字
    private var room: CGFloat { size.height - covered - others }
    private var showsNext: Bool { covered == 0 || room >= 150 }
    private var dial: CGFloat { covered == 0 ? full : min(full, max(150, showsNext ? room : room + extra + (isShort ? 78 : 112))) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            clock.scaleEffect(dial / full).frame(width: dial, height: dial).enters(isFresh, scale: 0.9).padding(.top, isShort ? 0 : 6)
            if let last, let entry = last.entry { done(last, entry).padding(.top, isShort ? 6 : 15) }
            HStack(spacing: 18) {
                adjust(tr("−15 秒"), tr("减少 15 秒")) { timer.adjust(-15) }
                adjust(tr("+15 秒"), tr("增加 15 秒")) { timer.adjust(15) }
            }
            .padding(.top, isShort ? 8 : 21)
            Spacer(minLength: isShort ? 10 : 20)
            if let step, showsNext {
                VStack(spacing: 8) {
                    next(step)
                    if let partner, covered == 0 { offer(partner) }
                }
                .enters(isFresh, dy: 24)
            }
        }
        .padding(.bottom, 4 + covered)
        .animation(Moves.slide, value: covered)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let shown = timer.displaySeconds(at: context.date), left = timer.isCountUp ? shown : timer.endDate?.timeIntervalSince(context.date) ?? shown, part = min(1, max(0, left / max(timer.total, 1)))
            ZStack {
                Circle().trim(from: 0, to: part).stroke(Color.brand, style: StrokeStyle(lineWidth: full * 0.016, lineCap: .round)).rotationEffect(.degrees(-90)).padding(full * 0.045)
                    .animation(Moves.extra(.snappy(duration: 0.3)), value: timer.total)
                VStack(spacing: isShort ? 0 : 4) {
                    Text(timer.isCountUp ? tr("已休息") : tr("组间休息")).sized(17, .medium, as: .body).foregroundStyle(Color.ink2)
                    Text(durationText(shown)).font(.big(full * 0.257)).tracking(-full * 0.006).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(countsDown: !timer.isCountUp))
                }
                .padding(.horizontal, full * 0.13)
                .offset(y: -full * 0.02)
                .accessibilityElement(children: .combine)
            }
            .frame(width: full, height: full)
        }
        // 刻度不会变，不跟着每半秒重画
        .background { DialRings(color: .ink3, isHollow: true) }
    }

    private func adjust(_ text: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).sized(17, .semibold, as: .body).monospacedDigit().foregroundStyle(Color.link).lineLimit(1).fixedSize() }
            .buttonStyle(SoftKeyStyle(height: isShort ? 44 : 49))
            .accessibilityLabel(label)
    }

    /// 刚做完的那一组，绿色的一条，点它就能改
    private func done(_ set: SetEntry, _ entry: WorkoutEntry) -> some View {
        let title = TrainingFlow.title(set, in: entry), value = set.values.text(entry.mode, unit: unit)
        return Button { onFix(set) } label: {
            HStack(spacing: 9) {
                Image(systemName: "checkmark").imageScale(.small).fontWeight(.bold).drawsIn()
                Text(title)
                Text(value).monospacedDigit().padding(.leading, 5)
                Image(systemName: "pencil").imageScale(.small)
            }
            .sized(16, .semibold, as: .callout)
            .foregroundStyle(Color.doneInk)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            // 热身的只描边，和进度线上一样分得开
            .background { if set.kind == .warmup { Capsule().strokeBorder(Color.doneInk.opacity(0.5), lineWidth: 1.5) } else { Capsule().fill(Color.donePale) } }
            .enters(isFresh, from: rested.cell)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title)\(tr("，"))\(title)\(tr("，"))\(value)\(tr("，已完成"))")
        .accessibilityHint(tr("改这一组"))
        .accessibilityIdentifier("lastDone")
    }

    private func next(_ step: TrainingFlow.Step) -> some View {
        let title = TrainingFlow.title(step.set, in: step.entry), figure = isShort ? CGSize(width: 58, height: 52) : CGSize(width: 73, height: 68)
        let name = Text(step.entry.title).sized(17, .semibold, as: .body), value = Text(SpokenSetWriter.summary([step.set.values], mode: step.entry.mode, unit: unit)).sized(17, .semibold, as: .body).monospacedDigit()
        // 从上往下挑第一个放得下的：名字和重量写一行、分两行；还放不下就把右边的键缩成一个图标，重量总要写全
        func card(isTight: Bool, @ViewBuilder _ texts: () -> some View) -> some View {
            HStack(spacing: 10) {
                HStack(spacing: 14) {
                    ExerciseFigure(step.entry.exercise, load: GearLoad(exercise: step.entry.exercise, kg: step.set.weightKg, unit: unit), width: figure.width, height: figure.height)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(isNewEntry ? tr("接下来换动作") : tr("接下来")) · \(title)").sized(14, as: .subheadline).foregroundStyle(Color.ink2).lineLimit(2).minimumScaleFactor(0.85)
                            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                        texts().foregroundStyle(Color.ink)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([isNewEntry ? tr("接下来换动作") : tr("接下来"), title, TrainingFlow.total(step.entry), step.entry.title, SpokenSetWriter.summary([step.set.values], mode: step.entry.mode, unit: unit)].joined(separator: tr("，")))
                .accessibilityIdentifier("upNext")
                // 休息时也能换类型、加热身，倒计时照走
                SetKindKey(kind: step.set.kind, mode: step.entry.mode, isTight: isTight, next: nextWarmup, onChange: onKind, onWarmup: onWarmup)
            }
        }
        return ViewThatFits(in: .horizontal) {
            card(isTight: false) { HStack(spacing: 14) { name; value }.lineLimit(1) }
            card(isTight: false) { VStack(alignment: .leading, spacing: 1) { name; value }.lineLimit(1) }
            card(isTight: true) { VStack(alignment: .leading, spacing: 1) { name.lineLimit(2).minimumScaleFactor(0.85); value.lineLimit(1).minimumScaleFactor(0.7) } }
        }
        .padding(.vertical, isShort ? 8 : 12)
        .padding(.horizontal, 14)
        .background(Color.row, in: .rect(cornerRadius: 21))
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { extra = max(0, $0 - (isShort ? 68 : 92)) }
    }

    private func offer(_ partner: String) -> some View {
        Button(action: onPair) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.left.arrow.right").font(.callout.weight(.semibold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(tr("和\(partner)轮着做")).sized(16, .semibold, as: .callout).lineLimit(1).minimumScaleFactor(0.8)
                    Text(tr("一个动作一组，练完一轮再休息")).sized(13, as: .footnote).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.link)
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
            .background(Color.highlight, in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pairEntries")
    }
}

/// 浅蓝的小按键，圆头
struct SoftKeyStyle: ButtonStyle {
    var height: CGFloat = 49
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 18).frame(minWidth: 104, minHeight: height).background(Color.highlight, in: .capsule).pressed(configuration.isPressed).contentShape(.capsule)
    }
}
