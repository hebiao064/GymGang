import SwiftUI

// 「进度线」：一格就是一组，从首页到练完页都画成同一条线。设计稿见 docs 里的进度线说明，尺寸按它量。

extension View {
    /// 设计稿里量出来的字号，跟着系统字号变，也跟着设置里选的字体变
    func sized(_ size: CGFloat, _ weight: Font.Weight = .regular, as style: Font.TextStyle = .body) -> some View { modifier(SizedFont(size: size, weight: weight, style: style)) }
}
private struct SizedFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(size: CGFloat, weight: Font.Weight, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.fixed(size, weight)) }
}

/// 一格一组，每个动作一段。全部格子一样宽；组数太多时排成两行，不会细到看不清
struct SetRail: View {
    let groups: [[SetDots.Dot]]
    var height: CGFloat = 6
    /// 没做的格子。浅蓝卡片上用 stageGhost，要深一点才看得清
    var ghost = Color.key
    /// 第几格画多宽。练完那一刻依次出来用，平时是原样
    var scale: ((Int) -> Double)?
    private static let gap: CGFloat = 3, groupGap: CGFloat = 10, most = 36

    private var rows: [[[SetDots.Dot]]] {
        let groups = groups.filter { !$0.isEmpty }, total = groups.reduce(0) { $0 + $1.count }
        guard total > Self.most, groups.count > 1 else { return [groups] }
        var seen = 0
        let split = groups.firstIndex { seen += $0.count; return seen * 2 >= total }.map { min(groups.count - 1, $0 + 1) } ?? groups.count
        return [Array(groups[..<split]), Array(groups[split...])]
    }

    var body: some View {
        let rows = rows
        // 两行的格子也一样宽
        let count = rows.map { $0.reduce(0) { $0 + $1.count } }.max() ?? 0, breaks = rows.map { $0.count - 1 }.max() ?? 0
        Canvas { c, size in
            guard count > 0 else { return }
            let groupGap = min(Self.groupGap, size.width / CGFloat(count) * 0.5), gap = min(Self.gap, size.width / CGFloat(count) * 0.2)
            let cell = (size.width - groupGap * CGFloat(breaks) - gap * CGFloat(count - 1 - breaks)) / CGFloat(count)
            var index = 0
            for (line, groups) in rows.enumerated() {
                var x: CGFloat = 0
                let y = CGFloat(line) * (height + 6)
                for group in groups {
                    for dot in group {
                        let color = dot == .left ? ghost : dot.color, part = scale.map { max(0, min(1.15, $0(index))) } ?? 1
                        if part < 1 { c.fill(Path(roundedRect: CGRect(x: x, y: y, width: cell, height: height), cornerRadius: height / 2), with: .color(ghost)) }
                        if part > 0 {
                            let w = cell * part, h = height * min(1.3, max(1, part))
                            c.fill(Path(roundedRect: CGRect(x: x + (cell - w) / 2, y: y + (height - h) / 2, width: w, height: h), cornerRadius: h / 2), with: .color(color))
                        }
                        x += cell + gap
                        index += 1
                    }
                    x += groupGap - gap
                }
            }
        }
        .frame(height: CGFloat(rows.count) * (height + 6) - 6)
        .accessibilityHidden(true)
    }
}

/// 卡片后面的刻度盘，休息页的大圆也是它
struct DialRings: View {
    var color = Color.stageLine
    /// 里面几圈要不要画。休息页里面放倒计时，只要外圈和刻度
    var isHollow = false
    var body: some View {
        Canvas { c, size in
            let k = min(size.width, size.height) / 240, o = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: o.x - r * k, y: o.y - r * k, width: 2 * r * k, height: 2 * r * k)) }
            c.stroke(circle(119), with: .color(color.opacity(0.55)), lineWidth: k)
            if !isHollow {
                c.stroke(circle(95), with: .color(color), lineWidth: 1.4 * k)
                c.stroke(circle(70), with: .color(color.opacity(0.38)), lineWidth: 22 * k)
                c.stroke(circle(48), with: .color(color), lineWidth: k)
            }
            var long = Path(), short = Path()
            for i in 0..<96 {
                let angle = Double(i) * 3.75 * .pi / 180, isLong = i % 4 == 0, inner = isLong ? 103.0 : 109.0
                let from = CGPoint(x: o.x + sin(angle) * 113 * k, y: o.y - cos(angle) * 113 * k), to = CGPoint(x: o.x + sin(angle) * inner * k, y: o.y - cos(angle) * inner * k)
                if isLong { long.move(to: from); long.addLine(to: to) } else { short.move(to: from); short.addLine(to: to) }
            }
            c.stroke(long, with: .color(color), lineWidth: (isHollow ? 1.3 : 2) * k)
            c.stroke(short, with: .color(color), lineWidth: (isHollow ? 1.3 : 1) * k)
        }
        .accessibilityHidden(true)
    }
}

/// 大卡片的底：一块浅蓝，右上角露出大半个刻度盘
struct StagePlate: View {
    var radius: CGFloat = 28
    var dial: CGFloat = 235
    /// 刻度盘往右上角推出去多少
    var offset = CGSize(width: 30, height: -58)
    var body: some View {
        RoundedRectangle(cornerRadius: radius).fill(Color.stage)
            .overlay(alignment: .topTrailing) { if dial > 0 { DialRings().frame(width: dial, height: dial).offset(offset) } }
            .clipShape(.rect(cornerRadius: radius))
    }
}

/// 列表一行左边的动作图，会动。自己加的动作放自己的图片，没有图片就画练哪里
struct FigureThumb: View {
    var subject: MotionSubject?
    var load: GearLoad?
    var exercise: Exercise?
    var size = CGSize(width: 79, height: 66)
    var moves = true
    @Environment(\.self) private var environment

    init(_ subject: MotionSubject?, load: GearLoad? = nil, width: CGFloat = 79, height: CGFloat = 66, moves: Bool = true) {
        (self.subject, self.load, size, self.moves) = (subject, load ?? GearLoad(kind: .barbell, kg: nil, unit: .kg), CGSize(width: width, height: height), moves)
    }
    init(_ exercise: Exercise?, load: GearLoad? = nil, width: CGFloat = 79, height: CGFloat = 66, moves: Bool = true) {
        self.init(exercise.flatMap { $0.imageData == nil ? MotionSubject($0) : nil }, load: load, width: width, height: height, moves: moves)
        self.exercise = exercise
    }

    var body: some View {
        Group {
            if subject == nil, let exercise, let image = ThumbCache.image(for: exercise, size: max(size.width, size.height), environment: environment) {
                Image(uiImage: image).resizable().scaledToFill()
            } else { ExerciseFigure(subject, load: load, width: size.width - 8, height: size.height - 6, moves: moves) }
        }
        .frame(width: size.width, height: size.height)
        .background(Color.row)
        .clipShape(.rect(cornerRadius: 17))
        .accessibilityHidden(true)
    }
}

/// 22 点的小节标题，右边可以放一个文字按钮
struct SectionHead<Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        // 字很大时一行放不下，按钮放到标题下面
        let isLarge = typeSize.isAccessibilitySize, layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(title).sized(22, .bold, as: .title2).tracking(-0.4).foregroundStyle(Color.ink).lineLimit(isLarge ? 2 : 1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            if !isLarge { Spacer(minLength: 4) }
            trailing
        }
        .frame(minHeight: 46)
    }
}

/// 小节标题右边、标签右边的文字按钮：图标加几个字
struct LinkLabel: View {
    let title: String
    var symbol = ""
    /// 点了会去下一页的，后面有个小箭头
    var goes = false
    var body: some View {
        HStack(spacing: 4) {
            if !symbol.isEmpty { Image(systemName: symbol).imageScale(.medium).accessibilityHidden(true) }
            Text(title).lineLimit(1)
            if goes { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).accessibilityHidden(true) }
        }
        .sized(14, .medium, as: .subheadline)
        .foregroundStyle(Color.link)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(.rect)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
