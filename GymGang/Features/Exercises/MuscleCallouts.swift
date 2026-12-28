import SwiftUI

/// 人体图加引线：练得最多的几个部位，写上名字和组数
struct MuscleCallouts: View {
    let sets: [Muscle: Double]
    var height: CGFloat = 236
    /// 最多写几个
    var limit = 3

    private struct Spot { let back: Bool, x: Double, y: Double }
    /// 引线落在哪里，用 BodyFigure 的坐标，x 从身体中线往外
    private static let spots: [Muscle: Spot] = [
        .chest: Spot(back: false, x: 11, y: 56), .shoulders: Spot(back: false, x: 25, y: 50), .biceps: Spot(back: false, x: 28.5, y: 72), .forearms: Spot(back: false, x: 37, y: 95), .core: Spot(back: false, x: 5, y: 84), .legs: Spot(back: false, x: 12, y: 125),
        .back: Spot(back: true, x: 12, y: 64), .traps: Spot(back: true, x: 6, y: 38), .triceps: Spot(back: true, x: 29, y: 66), .glutes: Spot(back: true, x: 9, y: 108), .calves: Spot(back: true, x: 11, y: 160),
    ]
    private struct Label: Identifiable { let muscle: Muscle, sets: Double, back: Bool, tip: CGPoint; var y: CGFloat; var id: String { muscle.rawValue } }

    var body: some View {
        GeometryReader { geo in
            let figure = height * BodyFigure.size.width / BodyFigure.size.height, gap = min(28, geo.size.width * 0.07), left = (geo.size.width - 2 * figure - gap) / 2
            let labels = labels(width: geo.size.width, figure: figure, gap: gap, left: left)
            ZStack(alignment: .topLeading) {
                MuscleHalf(side: .front, sets: sets).frame(width: figure, height: height).offset(x: left)
                MuscleHalf(side: .back, sets: sets).frame(width: figure, height: height).offset(x: left + figure + gap)
                Canvas { c, size in
                    for label in labels {
                        let edge = label.back ? size.width : 0, turn = label.tip.x + (label.back ? 1 : -1) * min(34, abs(edge - label.tip.x) * 0.35)
                        var line = Path()
                        line.addLines([CGPoint(x: edge, y: label.y), CGPoint(x: turn, y: label.y), label.tip])
                        c.stroke(line, with: .color(.ink3), lineWidth: 1)
                        c.fill(Path(ellipseIn: CGRect(x: label.tip.x - 4.5, y: label.tip.y - 4.5, width: 9, height: 9)), with: .color(.fill2))
                        c.fill(Path(ellipseIn: CGRect(x: label.tip.x - 3, y: label.tip.y - 3, width: 6, height: 6)), with: .color(.ink))
                    }
                }
                ForEach(labels) { label in
                    VStack(alignment: label.back ? .trailing : .leading, spacing: 0) {
                        Text(label.muscle.title).font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                        Text(tr("\(label.sets.formatted(.number.precision(.fractionLength(0...1)).locale(.app))) 组")).font(.caption).foregroundStyle(Color.ink2)
                    }
                    .fixedSize()
                    .frame(width: geo.size.width, alignment: label.back ? .trailing : .leading)
                    .offset(y: label.y + 4)
                }
            }
        }
        .frame(height: height)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("肌群图"))
        .accessibilityValue(PlanMath.ranked(sets).prefix(6).map { "\($0.muscle.title) \(tr("\(Int($0.sets.rounded())) 组"))" }.joined(separator: tr("、")))
    }

    private func labels(width: CGFloat, figure: CGFloat, gap: CGFloat, left: CGFloat) -> [Label] {
        let scale = height / BodyFigure.size.height
        var result: [Label] = PlanMath.ranked(sets).filter { Self.spots[$0.muscle] != nil && $0.sets >= 1 }.prefix(limit).map { item in
            let spot = Self.spots[item.muscle]!, center = spot.back ? left + figure * 1.5 + gap : left + figure / 2
            let tip = CGPoint(x: center + (spot.back ? 1 : -1) * spot.x * scale, y: spot.y * scale)
            return Label(muscle: item.muscle, sets: item.sets, back: spot.back, tip: tip, y: tip.y)
        }
        // 同一边的标签至少隔开 44，不够就往下挪
        for back in [false, true] {
            var floor: CGFloat = 0
            for i in result.indices.filter({ result[$0].back == back }).sorted(by: { result[$0].tip.y < result[$1].tip.y }) {
                result[i].y = min(max(result[i].y, floor), height - 38)
                floor = result[i].y + 44
            }
        }
        return result
    }
}

private struct MuscleHalf: View {
    let side: BodyFigure.Side
    let sets: [Muscle: Double]
    @Environment(\.self) private var environment
    var body: some View {
        let colors = BodyFigure.Colors(environment), shading = MuscleShading(intensity: PlanMath.intensity(sets))
        Canvas { context, size in context.withCGContext { BodyFigure.draw(side, in: CGRect(origin: .zero, size: size), colors: colors, shading: shading, cg: $0) } }
    }
}
