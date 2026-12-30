import SwiftUI

// 信息流里的训练卡片：练了哪些动作，各做了几组。每组多重、几次在详情里。

extension MomentMove {
    init(_ exercise: MomentExercise) {
        let warmups = exercise.sets.count(where: \.isWarmup)
        self.init(key: exercise.key, name: exercise.name, equipment: exercise.equipment, mode: exercise.mode, superset: exercise.superset, sets: exercise.sets.count - warmups, warmupSets: warmups)
    }
    var total: Int { sets + warmupSets }
    /// 给 SupersetRule 用，不是超级组的是空的
    var supersetID: String { superset.map { $0 > 0 ? "\($0)" : "" } ?? "" }
    /// 「热身 2 组 + 3 组」
    var setsText: String { warmupSets == 0 ? tr("\(sets) 组") : sets == 0 ? tr("热身 \(warmupSets) 组") : tr("热身 \(warmupSets) 组 + ") + tr("\(sets) 组") }
    /// 热身的暗一点
    var dots: [SetDots.Dot] { Array(repeating: .warmup, count: warmupSets) + Array(repeating: .past, count: sets) }
    /// 没有示范的动作画器械
    @MainActor var gear: GearLoad { GearLoad(mode: TrackingMode(rawValue: mode) ?? .weightReps, equipment: Equipment(rawValue: equipment) ?? .other, kg: nil, unit: .kg, isStandard: true) }
}

extension MomentCard {
    /// 练了哪些动作，一共几个。本机有明细就从明细数，没有就用列表带来的；都没有的是以前发的动态，或者服务器还没更新
    var listed: (moves: [MomentMove], count: Int)? {
        let all = exercises.map { zip($0, SetBars.levels($0)).map { exercise, bars in var move = MomentMove(exercise); move.bars = bars; return move } } ?? moves ?? []
        return all.isEmpty ? nil : (all, max(all.count, exercises == nil ? moveCount ?? 0 : 0))
    }
}

/// 卡片上的格子怎么排：每行都排满，前面的动作大一点，最多两行 8 格。放不下时最后一格写还有几个
struct MomentGrid: Equatable {
    /// 一行里挨着的同一个超级组，占第几格到第几格。startsBefore、continues 是上一行、下一行或「还有几个」里还有它的动作
    struct Superset: Equatable { var id: String, cells: ClosedRange<Int>, startsBefore = false, continues = false }
    var rows: [[MomentMove]], more: Int
    /// 和 rows 一一对应
    var supersets: [[Superset]] = []

    init(_ moves: [MomentMove], count: Int, limit: Int = 8, rows: (Int) -> [[Int]] = Self.rows) {
        let fits = count <= limit && moves.count >= count, shown = Array(fits ? moves : Array(moves.prefix(limit - 1)))
        more = count - shown.count
        // 能不把一个超级组拆到两行就不拆
        let ids = moves.map(\.supersetID), ways = rows(shown.count + (more > 0 ? 1 : 0))
        let way = ways.first { $0.count < 2 || $0[0] >= shown.count || ids[$0[0]].isEmpty || ids[$0[0]] != ids[$0[0] - 1] } ?? ways[0]
        let valid = SupersetRule.valid(ids)
        var start = 0
        self.rows = []
        for n in way {
            let end = min(start + n, shown.count)
            self.rows.append(Array(shown[start..<end]))
            supersets.append((start..<end).reduce(into: []) { found, i in
                guard valid.contains(ids[i]) else { return }
                if let last = found.last, last.id == ids[i], last.cells.upperBound == i - start - 1 { found[found.count - 1].cells = last.cells.lowerBound...(i - start) } else {
                    found.append(Superset(id: ids[i], cells: (i - start)...(i - start), startsBefore: i == start && i > 0 && ids[i - 1] == ids[i]))
                }
                found[found.count - 1].continues = i == end - 1 && end < ids.count && ids[end] == ids[i]
            })
            start = end
        }
    }
    /// 几格怎么分成两行，前面的优先
    static func rows(_ cells: Int) -> [[Int]] {
        switch cells {
        case ...4: [[cells]]
        case 5: [[2, 3], [3, 2]]
        case 6: [[3, 3], [2, 4], [4, 2]]
        case 7: [[3, 4], [4, 3]]
        default: [[4, 4]]
        }
    }
}

/// 列表和分享预览共用这张卡片。组数、时长和柱图在上，动作在下；重量和次数只在详情显示。
struct MomentMovesCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let card: MomentCard, moves: [MomentMove], count: Int
    /// 写动态时右上角有个叉，要让开
    var isCompact = false, leavesCorner = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !moves.isEmpty {
                if typeSize.isAccessibilitySize { list } else {
                    let grid = MomentGrid(moves, count: count)
                    VStack(spacing: 8) {
                        ForEach(Array(grid.rows.enumerated()), id: \.offset) { i, row in
                            line(row, grid.supersets[i], more: i == grid.rows.count - 1 ? grid.more : 0, isOnly: grid.rows.count == 1)
                                .padding(.top, i > 0 && !grid.supersets[i].isEmpty ? 3 : 0)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { Surface(color: .fill2, radius: 18) }
        .contentShape([.interaction, .accessibility], .rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(card.spoken(moves, count: count))
    }

    private var header: some View {
        let title = Text(trName(card.name)).font(.callout.weight(.semibold)).foregroundStyle(Color.ink)
        let stats = Text(.numerals("\(tr("\(card.sets) 组")) · \(PlanText.seconds(max(60, card.seconds / 60 * 60)))", size: 17, unit: .footnote))
        let one = HStack(alignment: .firstTextBaseline, spacing: 10) { title; stats }.lineLimit(1), two = VStack(alignment: .leading, spacing: 1) { title; stats }
        // 字很大时不画柱子
        let bars = typeSize.isAccessibilitySize ? 0 : SetBars.narrowest(SetBars.levels(moves, total: card.sets))
        // 写成一行就放不下柱子的，写成两行；两行也放不下就不画
        return ViewThatFits(in: .horizontal) {
            beside(one, bars)
            beside(two, bars)
            beside(one, 0)
            beside(two, 0)
        }
        .padding(.leading, 2)
        .padding(.trailing, leavesCorner ? 28 : 0)
    }

    /// 柱子只用字右边剩下的地方，立在下面动作图的上沿，不撑高这一行
    private func beside(_ text: some View, _ bars: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: bars > 0 ? 12 : 0) {
            text.layoutPriority(1)
            Color.clear.frame(minWidth: bars, idealWidth: bars, maxWidth: .infinity).frame(height: 0).overlay(alignment: .bottom) {
                if bars > 0 { SetBarsView(moves, total: card.sets, compact: true).frame(height: 36).offset(y: moves.isEmpty ? 0 : 10) }
            }
        }
    }

    // MARK: 格子

    private func line(_ row: [MomentMove], _ supersets: [MomentGrid.Superset], more: Int, isOnly: Bool) -> some View {
        let columns = row.count + (more > 0 ? 1 : 0), size = figure(columns, isOnly: isOnly), most = row.max { $0.total < $1.total }
        // 名称放不下就把长的断成两行，先断最长的；还放不下这一行就都不写，只留图和组数
        return VStack(spacing: 0) {
            EqualColumns {
                ForEach(Array(row.enumerated()), id: \.offset) { _, move in tile(move, size, most: most ?? move, top: supersets.isEmpty ? 5 : 10) }
                if more > 0 { rest(more) }
            }
            .background { SupersetLinks(supersets: supersets, columns: columns, isFill: true) }
            .overlay { SupersetLinks(supersets: supersets, columns: columns) }
            ViewThatFits(in: .horizontal) {
                names(row, columns) { $0 }
                names(row, columns) { Self.length($0) > 8 ? Self.twoLines($0) : $0 }
                names(row, columns) { Self.length($0) > 6 ? Self.twoLines($0) : $0 }
                names(row, columns) { Self.twoLines($0) }
                names(row, columns) { Self.twoLines($0, over: 3) }
                Color.clear.frame(height: 0)
            }
        }
    }

    /// 点多大、画不画，都按这一行组数最多的 most 来，免得有的格子有点有的没有。有超级组的一行图往下挪一点，给边上的字让开
    private func tile(_ move: MomentMove, _ size: CGSize, most: MomentMove, top: CGFloat) -> some View {
        VStack(spacing: 2) {
            ExerciseFigure(MotionSubject(key: move.key), load: move.gear, width: size.width, height: size.height).frame(minWidth: 0, maxWidth: .infinity)
            ViewThatFits(in: .horizontal) {
                ZStack { strip(most, dot: 5, spacing: 2.5).hidden(); strip(move, dot: 5, spacing: 2.5) }
                ZStack { strip(most, dot: 4, spacing: 1.5).hidden(); strip(move, dot: 4, spacing: 1.5) }
                ZStack { strip(most, dot: 3.5, spacing: 1.2).hidden(); strip(move, dot: 3.5, spacing: 1.2) }
                sets(move)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, top).padding(.bottom, 6).padding(.horizontal, 7)
        .background(Color.well, in: .rect(cornerRadius: 12))
    }
    private func strip(_ move: MomentMove, dot: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: 4) {
            sets(move)
            Spacer(minLength: 0)
            SetDots(groups: [Array(move.dots.prefix(8))], size: dot, spacing: spacing).fixedSize()
        }
    }
    private func sets(_ move: MomentMove) -> some View { Text(.numerals(tr("\(move.total) 组"), size: 16, unit: .caption2)).lineLimit(1).fixedSize() }

    /// 剩下的动作
    private func rest(_ more: Int) -> some View {
        Text("+\(more)").font(.din(24, relativeTo: .title2)).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.well.opacity(0.5), in: .rect(cornerRadius: 12))
    }

    private func names(_ row: [MomentMove], _ columns: Int, _ split: @escaping (String) -> String) -> some View {
        EqualColumns {
            ForEach(Array(row.enumerated()), id: \.offset) { _, move in Text(split(trName(move.name))).fixedSize() }
            if columns > row.count { Color.clear.frame(height: 0) }
        }
        .font(columns > 3 ? .caption2 : .caption)
        .foregroundStyle(Color.ink)
        .multilineTextAlignment(.center)
        .padding(.top, 5)
    }

    /// 大约几个汉字宽
    private static func length(_ name: String) -> Double { name.reduce(0) { $0 + ($1.isASCII ? 0.55 : 1) } }
    /// 从中间断成两行，尽量一样长。有空格的只在空格处断，单独一个英文词不断；四个字的平时不断，小屏上字又大时才断
    static func twoLines(_ name: String, over limit: Int = 4) -> String {
        let words = name.split(separator: " ")
        guard words.count > 1 else { return name.count > limit && name.contains(where: { !$0.isASCII }) ? "\(name.prefix((name.count + 1) / 2))\n\(name.dropFirst((name.count + 1) / 2))" : name }
        let halves = (1..<words.count).map { (words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")) }
        return halves.min { max($0.0.count, $0.1.count) < max($1.0.count, $1.1.count) }.map { "\($0.0)\n\($0.1)" } ?? name
    }

    /// 只有一行时图大一点
    private func figure(_ columns: Int, isOnly: Bool) -> CGSize {
        let (width, height): (CGFloat, CGFloat) = switch columns {
        case ...2: isOnly ? (140, 96) : (110, 72)
        case 3: isOnly ? (100, 76) : (84, 62)
        default: isOnly ? (70, 56) : (64, 50)
        }
        return isCompact ? CGSize(width: width * 0.8, height: height * 0.8) : CGSize(width: width, height: height)
    }

    // MARK: 字很大时

    /// 格子里写不下，一行一个，最多 3 行，免得一条就占满一屏
    private var list: some View {
        let grid = MomentGrid(moves, count: count, limit: 3) { [[$0]] }, valid = SupersetRule.valid(moves.map(\.supersetID))
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(grid.rows.joined().enumerated()), id: \.offset) { i, move in
                HStack(spacing: 12) {
                    ExerciseFigure(MotionSubject(key: move.key), load: move.gear, width: 64, height: 50).padding(.vertical, 5).background(Color.well, in: .rect(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(trName(move.name)).font(.footnote).foregroundStyle(Color.ink)
                        Text(.numerals(tr("\(move.total) 组"), size: 16, unit: .caption2))
                        if valid.contains(move.supersetID) { Text(tr("超级组")).font(.caption2.weight(.semibold)).foregroundStyle(Color.onPale) }
                    }
                }
                // 同一个超级组的左边连成一条竖线
                .padding(.leading, grid.supersets[0].isEmpty ? 0 : 12)
                .overlay(alignment: .leading) {
                    if let superset = grid.supersets[0].first(where: { $0.cells.contains(i) }) {
                        Rectangle().fill(SupersetLinks.line).frame(width: 3).padding(.bottom, i < superset.cells.upperBound || superset.continues ? -10 : 0)
                    }
                }
            }
            if grid.more > 0 { Text(tr("还有 \(grid.more) 个动作")).font(.footnote).foregroundStyle(Color.ink2) }
        }
    }
}

extension MomentCard {
    /// 读屏念的：训练、总数，再逐个念动作和组数，轮着做的几个放在一起念
    func spoken(_ moves: [MomentMove], count: Int) -> String {
        let groups = HistoryMath.grouped(moves, id: \.supersetID).map { group in
            let members = group.map { "\(trName($0.name)) \($0.setsText)" }
            return group.count > 1 ? SupersetRule.spoken(members) : members[0]
        }
        return ([trName(name), tr("\(sets) 组"), PlanText.seconds(max(60, seconds / 60 * 60))] + groups + (count > moves.count ? [tr("还有 \(count - moves.count) 个动作")] : []))
            .filter { !$0.isEmpty }.joined(separator: tr("、"))
    }
}

extension AttributedString {
    /// 「80 kg × 5」：数字大，单位和字小
    static func numerals(_ text: String, size: CGFloat, unit: Font, color: Color = .ink) -> AttributedString {
        text.reduce(into: AttributedString()) { result, character in
            var piece = AttributedString(String(character))
            let isNumber = character.isNumber || ".:+−×".contains(character)
            piece.font = isNumber ? .din(size, relativeTo: size < 18 ? .callout : .title3) : unit
            piece.foregroundColor = isNumber ? color : .ink2
            result += piece
        }
    }
}

/// 把一行里同一个超级组的格子连成一块，外面一圈描边，边上写「超级组」。拆到下一行或收进「+N」的那一边不封口，线伸到边上
private struct SupersetLinks: View {
    static let line = Color.onPale.opacity(0.55)
    let supersets: [MomentGrid.Superset], columns: Int
    /// 垫在格子下面、填满中间空隙的那一层
    var isFill = false
    private let gap: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            let width = (proxy.size.width - gap * CGFloat(columns - 1)) / CGFloat(max(1, columns))
            ForEach(Array(supersets.enumerated()), id: \.offset) { _, superset in
                let cells = superset.cells, x = (width + gap) * CGFloat(cells.lowerBound), span = (width + gap) * CGFloat(cells.count) - gap
                // 伸到旁边「+N」的格子，或者卡片的边上
                let left: CGFloat = superset.startsBefore ? 12 : 0, right: CGFloat = superset.continues ? cells.upperBound == columns - 1 ? 12 : gap : 0
                let shape = SupersetRing(opensLeft: superset.startsBefore, opensRight: superset.continues)
                Group { if !isFill { shape.stroke(Self.line, lineWidth: 1.5) } else if superset.startsBefore, superset.continues { Color.well } else { shape.fill(Color.well) } }
                    .frame(width: span + left + right, height: proxy.size.height)
                    .offset(x: x - left)
                // 两格以上的写在第一条缝上，不挡人偶。大半在格子里，少挡上面立着的柱子
                if !isFill { SupersetTag().frame(width: cells.count > 1 ? nil : width).position(x: cells.count > 1 ? x + width + gap / 2 : x + width / 2, y: 2) }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 圆角框，可以有一边不封口
private struct SupersetRing: Shape {
    var opensLeft = false, opensRight = false
    func path(in rect: CGRect) -> Path {
        let r = min(12, rect.height / 2)
        guard opensLeft || opensRight else { return Path(roundedRect: rect, cornerRadius: r) }
        var path = Path()
        if opensLeft, opensRight {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY)); path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY)); path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            return path
        }
        // 从开口那边的上角画到下角
        let (open, closed) = opensLeft ? (rect.minX, rect.maxX) : (rect.maxX, rect.minX)
        path.move(to: CGPoint(x: open, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: closed, y: rect.minY), tangent2End: CGPoint(x: closed, y: rect.maxY), radius: r)
        path.addArc(tangent1End: CGPoint(x: closed, y: rect.maxY), tangent2End: CGPoint(x: open, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: open, y: rect.maxY))
        return path
    }
}

/// 压在描边上的小字，窄的格子里只画图标
private struct SupersetTag: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(tr("超级组")).padding(.horizontal, 5)
            Image(systemName: "link").padding(.horizontal, 5)
        }
        .font(.caption2.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(Color.onPale)
        .padding(.vertical, 1)
        .background(Color.pale, in: .rect(cornerRadius: 6))
        // 一圈卡片的底色，和柱子、描边隔开
        .padding(1.5)
        .background(Color.fill2, in: .rect(cornerRadius: 7.5))
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// 一行里每个一样宽。理想宽度按最宽的那个算，ViewThatFits 才知道每一格的字都放得下
private struct EqualColumns: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let n = CGFloat(subviews.count), width = proposal.width ?? (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0) * n + spacing * (n - 1)
        return CGSize(width: width, height: height(subviews, column(width, n)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = column(bounds.width, CGFloat(subviews.count))
        for (i, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + (width + spacing) * CGFloat(i) + width / 2, y: bounds.minY), anchor: .top, proposal: .init(width: width, height: bounds.height))
        }
    }
    private func column(_ width: CGFloat, _ n: CGFloat) -> CGFloat { max(0, (width - spacing * (n - 1)) / max(1, n)) }
    private func height(_ subviews: Subviews, _ width: CGFloat) -> CGFloat { subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }.max() ?? 0 }
}
