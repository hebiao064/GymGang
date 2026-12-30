import SwiftData
import SwiftUI

/// 训练页和休息页之间交接。改它不用重画
final class Rested {
    /// 刚做完、正在休息的是哪一组。休息完回来，蓝色那圈从它滑到下一组；用过就清掉
    var last: PersistentIdentifier?
    /// 现在这组的圆点在屏幕哪里。按完「完成」，它从这里飞到休息页的绿色那条
    var cell: CGPoint?
}

/// 组的进度线：一站一组，做完的打绿勾、连成绿线，正在做的蓝色加一圈，没做的灰。热身是方的，正式组是圆的、从 1 数起。
/// 换到下一组时，蓝色那圈沿着线滑过去
struct SetStations: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let entry: WorkoutEntry
    let current: SetEntry?
    let isFixing: Bool
    /// 这条线有多宽。两边还能各伸出 20，左右滑时不会在页面里面断开
    let width: CGFloat
    let rested: Rested?
    let onPick: (SetEntry) -> Void
    /// 刚从休息页回来：蓝色那圈先停在做完的那组上，再滑到现在这组
    @State private var from: PersistentIdentifier?
    private static let dot: CGFloat = 29, middle: CGFloat = 19, height: CGFloat = 63

    init(entry: WorkoutEntry, current: SetEntry?, isFixing: Bool, width: CGFloat, from: PersistentIdentifier? = nil, rested: Rested? = nil, onPick: @escaping (SetEntry) -> Void) {
        (self.entry, self.current, self.isFixing, self.width, self.rested, self.onPick) = (entry, current, isFixing, width, rested, onPick)
        _from = State(initialValue: Moves.isOff ? nil : from)
    }

    var body: some View {
        let sets = entry.sortedSets, now = sets.first { $0.persistentModelID == from } ?? current
        let texts = sets.map { $0.values.text(entry.mode, unit: unit) }, each = Self.each(texts, in: width)
        Group {
            if each * CGFloat(sets.count) <= width + 0.5 { row(sets, texts, now, each).padding(.top, 3).padding(.bottom, 4) } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        row(sets, texts, now, each).padding(.top, 3).padding(.bottom, 4).padding(.horizontal, 20).answersTouchesAtOnce()
                    }
                    .scrollIndicators(.hidden)
                    .padding(.horizontal, -20)
                    // 加减了组也要滚回来，现在这组始终看得见
                    .onChange(of: [current?.persistentModelID] + sets.map(\.persistentModelID), initial: true) { _, ids in if let id = ids[0] { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                }
            }
        }
        .animation(Moves.slide, value: now?.persistentModelID)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .onAppear { from = nil }
    }

    /// 一站多宽。7 组以内尽量排满一行；太挤就固定宽度左右滑，露出半站看得出后面还有
    static func each(_ texts: [String], in width: CGFloat) -> CGFloat {
        let longest = texts.map(\.count).max() ?? 0, least: CGFloat = longest > 6 ? 62 : 47, even = width / CGFloat(max(1, texts.count))
        return texts.count <= 7 && even >= least ? even : max(56, least)
    }

    /// 三层：底下是线和每一站的颜色，中间是滑来滑去的蓝色，上面是字
    private func row(_ sets: [SetEntry], _ texts: [String], _ now: SetEntry?, _ each: CGFloat) -> some View {
        HStack(spacing: 0) { ForEach(Array(sets.enumerated()), id: \.element.persistentModelID) { i, set in cell(set, texts[i], isCurrent: set === now).frame(width: each).id(set.persistentModelID) } }
            .background(alignment: .topLeading) {
                if let i = sets.firstIndex(where: { $0 === now }) {
                    let radius = corner(sets[i])
                    RoundedRectangle(cornerRadius: radius).fill(Color.brand).frame(width: Self.dot, height: Self.dot)
                        .padding(3).background(Color.page, in: .rect(cornerRadius: radius + 3))
                        .padding(2).background(Color.brand, in: .rect(cornerRadius: radius + 5))
                        .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { rested?.cell = $0 }
                        .offset(x: each * (CGFloat(i) + 0.5) - Self.dot / 2 - 5, y: Self.middle - Self.dot / 2 - 5)
                        .transition(.opacity)
                }
            }
            .background(alignment: .topLeading) {
                HStack(spacing: 0) { ForEach(Array(sets.enumerated()), id: \.element.persistentModelID) { i, set in ground(set, isLast: i == sets.count - 1, each).frame(width: each) } }.accessibilityHidden(true)
            }
    }
    private func corner(_ set: SetEntry) -> CGFloat { set.kind == .warmup ? 9 : Self.dot / 2 }

    /// 一站的底色，和到下一站的那段线。后一站盖在前一段线上，周围空出一圈
    private func ground(_ set: SetEntry, isLast: Bool, _ each: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: corner(set)).fill(set.isCompleted ? Color.done : .key).frame(width: Self.dot, height: Self.dot)
            .padding(4).background(Color.page, in: .rect(cornerRadius: corner(set) + 4))
            .frame(width: each)
            .background { if !isLast { Rectangle().fill(set.isCompleted ? Color.done : .key).frame(width: each, height: 3).offset(x: each / 2) } }
            .frame(height: Self.middle * 2)
    }

    private func cell(_ set: SetEntry, _ text: String, isCurrent: Bool) -> some View {
        let number = TrainingFlow.index(set, in: entry), isDone = set.isCompleted && !isCurrent
        return Button { onPick(set) } label: {
            VStack(spacing: 7) {
                ZStack {
                    if isDone, set.kind != .warmup { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).transition(DrawnIn()) } else {
                        // 热身不写第几组，正式组从 1 数起
                        Text(set.kind == .warmup ? set.kind.badge ?? "" : "\(number)").sized(15, .semibold, as: .subheadline).monospacedDigit()
                    }
                }
                .foregroundStyle(isCurrent ? Color.onBrand : isDone ? .onDone : .ink2)
                .frame(width: Self.dot, height: Self.dot)
                .overlay(alignment: .topTrailing) { corner(set, isDone: isDone).offset(x: 6, y: -5) }
                Text(isCurrent ? isFixing ? tr("在改") : tr("当前组") : text).sized(14, isCurrent ? .bold : .semibold, as: .footnote).monospacedDigit()
                    .foregroundStyle(isCurrent ? Color.link : isDone ? .doneInk : .ink2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 2)
            .padding(.top, Self.middle - Self.dot / 2)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .top)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(set.kind.spoken(number))\(tr("，"))\(text)\(set.isCompleted ? tr("，已完成") : "")")
        .accessibilityAddTraits(set === current ? .isSelected : [])
    }

    /// 右上角的小字：递减、力竭写出来；做完的热身保留「热」字，在这里打勾
    @ViewBuilder private func corner(_ set: SetEntry, isDone: Bool) -> some View {
        if set.kind == .warmup {
            if isDone { mark { Image(systemName: "checkmark").font(.system(size: 7.5, weight: .heavy)) }.foregroundStyle(Color.doneInk) }
        } else if let badge = set.kind.badge { mark { Text(badge).font(.fixed(9, .bold)) }.foregroundStyle(isDone ? Color.doneInk : .ink2) }
    }
    private func mark(@ViewBuilder _ content: () -> some View) -> some View {
        content().frame(width: 14, height: 14).background(Color.page, in: .circle).overlay { Circle().strokeBorder(lineWidth: 1.2) }.background { Circle().fill(Color.page).padding(-1.5) }
    }
}

/// 「− 5 组 +」：加一组、减一组，数的是全部组，热身也算。只减没做的，没有可减的就变灰
struct SetCountKey: View {
    let entry: WorkoutEntry
    let onChange: (Bool) -> Void

    var body: some View {
        let count = (entry.sets ?? []).count
        Stepper2(step: tr("\(count) 组"), count: count, downLabel: tr("减一组"), upLabel: tr("加一组"), canGoDown: TrainingFlow.removable(entry) != nil, repeats: false, height: 44, action: onChange)
            .frame(width: 128)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
