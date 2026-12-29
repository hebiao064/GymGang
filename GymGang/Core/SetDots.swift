import SwiftUI

/// 一个点就是一组。全 App 都这样画：做完的绿，现在的蓝，以前练的橙（热身暗一点），新纪录金，还没做的灰
struct SetDots: View {
    enum Dot: Hashable { case done, now, past, warmup, record, left
        var color: Color {
            switch self {
            case .done: .done
            case .now: .brand
            case .past: .trainedDot
            case .warmup: .warmup
            case .record: .gold
            case .left: .ghost
            }
        }
    }
    /// 每个动作一段
    let groups: [[Dot]]
    var size: CGFloat = 7
    var spacing: CGFloat = 4
    /// 一段里的第几个点放多大。练完那一刻依次弹出来用，平时是原样
    var scale: ((Int) -> Double)?

    var body: some View {
        FlowRow(spacing: spacing * 2.2) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                HStack(spacing: spacing) {
                    ForEach(Array(group.enumerated()), id: \.offset) { index, dot in
                        RoundedRectangle(cornerRadius: size * 0.36).fill(dot.color).frame(width: size, height: size)
                            // 现在这一组多一个圈，不靠颜色也认得出
                            .overlay { if dot == .now { RoundedRectangle(cornerRadius: size * 0.55).strokeBorder(Color.brand, lineWidth: 1.5).padding(-3) } }
                            .scaleEffect(scale?(index) ?? 1)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// 一整次训练，按动作分段
    @MainActor static func groups(_ workout: Workout) -> [[Dot]] {
        let now = TrainingFlow.next(in: workout)?.set
        return workout.sortedEntries.map { groups($0, now: now) }
    }
    @MainActor static func groups(_ entry: WorkoutEntry, now: SetEntry?) -> [Dot] { entry.sortedSets.map { $0.isCompleted ? .done : $0 === now ? .now : .left } }
}

/// 一天练了多少：点从下往上堆，最多四行
struct DayDots: View {
    let dots: [SetDots.Dot]
    private static let rows = 4, limit = 20

    var body: some View {
        let shown = Array(dots.prefix(Self.limit)), columns = (shown.count + Self.rows - 1) / Self.rows
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<max(0, columns), id: \.self) { column in
                VStack(spacing: 2.5) {
                    ForEach(shown[(column * Self.rows)..<min(shown.count, (column + 1) * Self.rows)].reversed().enumerated().map { ($0.offset, $0.element) }, id: \.0) { _, dot in
                        RoundedRectangle(cornerRadius: 2.5).fill(dot.color).frame(width: 7, height: 7)
                    }
                }
            }
        }
        .frame(height: 36, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// 卡片后面的一片大杠铃片，露出一半
struct BigPlate: View {
    var body: some View {
        Canvas { c, size in
            let R = min(size.width, size.height) / 2, o = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: o.x - R * r, y: o.y - R * r, width: 2 * R * r, height: 2 * R * r)) }
            c.fill(circle(0.98), with: .color(.disc))
            for r in [0.9, 0.58] { c.stroke(circle(r), with: .color(.discGroove), lineWidth: R * 0.02) }
            // 三个抓手孔
            for turn in 0..<3 {
                let mid = Angle.degrees(Double(turn) * 120 - 90)
                var grip = Path()
                grip.addArc(center: o, radius: R * 0.75, startAngle: mid - .degrees(16), endAngle: mid + .degrees(16), clockwise: false)
                c.stroke(grip, with: .color(.discGroove), style: StrokeStyle(lineWidth: R * 0.12, lineCap: .round))
            }
            c.fill(circle(0.3), with: .color(.discGroove))
            c.fill(circle(0.11), with: .color(.fill2))
        }
        .accessibilityHidden(true)
    }
}
