import Charts
import SwiftUI

/// 速度曲线，与播放位置联动
struct LiftSpeedCard: View {
    let overlay: LiftOverlay
    let player: LiftPlayer?
    /// 没有视频时用来记住选中的时刻
    @State private var picked: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(tr("速度曲线")) { LiftSpeedReadout(curve: overlay.report.curve, player: player, picked: picked) }
            LiftSpeedChart(curve: overlay.report.curve, points: Self.thin(overlay.report.curve), reps: overlay.report.reps, player: player, picked: $picked)
                .frame(height: 190)
            Text(tr("向上为正，单位 m/s，色块是每次上升阶段。在曲线上点按或拖动，可以跳到那一刻。")).font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    /// 曲线点太多时抽稀，保证拖动流畅；每一小段保留最大和最小值，峰值不会丢
    static func thin(_ curve: [LiftMath.CurvePoint], limit: Int = 400) -> [LiftMath.CurvePoint] {
        guard curve.count > limit else { return curve }
        let size = Int((Double(curve.count) / Double(limit / 2)).rounded(.up))
        return stride(from: 0, to: curve.count, by: size).flatMap { start -> [LiftMath.CurvePoint] in
            let part = curve[start..<min(start + size, curve.count)]
            guard let low = part.min(by: { $0.v < $1.v }), let high = part.max(by: { $0.v < $1.v }) else { return [] }
            return low.t == high.t ? [low] : low.t < high.t ? [low, high] : [high, low]
        }
    }
}

private struct LiftSpeedReadout: View {
    let curve: [LiftMath.CurvePoint]
    let player: LiftPlayer?
    let picked: Double?

    var body: some View {
        if let t = player?.time ?? picked {
            let v = LiftMath.value(at: t, in: curve)?.v
            Text("\(LiftFormat.clock(t))  \(v.map(LiftFormat.speed) ?? "—") m/s").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

private struct LiftSpeedChart: View {
    /// 完整曲线，用来读数
    let curve: [LiftMath.CurvePoint]
    /// 抽稀后的曲线，用来画线
    let points: [LiftMath.CurvePoint]
    let reps: [LiftMath.Rep]
    let player: LiftPlayer?
    @Binding var picked: Double?
    @State private var selection: Double?

    var body: some View {
        let low = min(points.map(\.v).min() ?? 0, 0), high = max(points.map(\.v).max() ?? 1, 0.1)
        let pad = (high - low) * 0.12
        let step = [0.1, 0.2, 0.5, 1, 2].first { (high - low) / $0 <= 5 } ?? 5
        let start = points.first?.t ?? 0, end = max(points.last?.t ?? 1, start + 0.1)
        Chart {
            ForEach(reps) { rep in
                RectangleMark(xStart: .value(tr("开始"), rep.up.lowerBound), xEnd: .value(tr("结束"), rep.up.upperBound))
                    .foregroundStyle(rep.isIgnored ? Color.secondary.opacity(0.08) : Color.accentColor.opacity(0.14))
                    .accessibilityHidden(true)
            }
            RuleMark(y: .value(tr("速度"), 0)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(Color.secondary.opacity(0.5)).accessibilityHidden(true)
            ForEach(points) { p in
                LineMark(x: .value(tr("时间"), p.t), y: .value(tr("速度"), p.v), series: .value(tr("段", "series"), p.segment))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel(LiftFormat.clock(p.t))
                    .accessibilityValue(tr("\(LiftFormat.speed(p.v)) 米每秒"))
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...end)
        .chartYScale(domain: (low - pad)...(high + pad))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel { if let t = value.as(Double.self) { Text(Self.axisTime(t)).font(.caption2.monospacedDigit()) } }
            }
        }
        .chartYAxis {
            AxisMarks(values: .stride(by: step)) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text(String(format: "%.1f", v)).font(.caption2.monospacedDigit()) } }
            }
        }
        .chartXSelection(value: $selection)
        .chartOverlay { proxy in
            GeometryReader { geo in
                if let frame = proxy.plotFrame.map({ geo[$0] }) {
                    LiftPlayhead(curve: curve, player: player, picked: selection ?? picked, isSelecting: selection != nil, proxy: proxy, frame: frame)
                }
            }
            .allowsHitTesting(false)
        }
        .onChange(of: selection) {
            guard let t = selection.map({ min(max($0, start), end) }) else { return }
            picked = t
            player?.pause()
            player?.seek(to: t)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)   // 再大刻度文字会互相重叠
    }

    private static func axisTime(_ t: Double) -> String {
        t < 60 ? tr("\(t.formatted(.number.precision(.fractionLength(0...1)).locale(.app))) 秒") : String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }
}

/// 播放位置的竖线。单独读取播放时间，图表本身不用每帧重画。
private struct LiftPlayhead: View {
    let curve: [LiftMath.CurvePoint]
    let player: LiftPlayer?
    let picked: Double?
    let isSelecting: Bool
    let proxy: ChartProxy
    let frame: CGRect
    @State private var tipWidth: CGFloat = 0

    var body: some View {
        if let t = player?.time ?? picked, let x = proxy.position(forX: t), (-0.5...frame.width + 0.5).contains(x) {
            let point = LiftMath.value(at: t, in: curve)
            Rectangle()
                .fill(Color.primary.opacity(0.6))
                .frame(width: 1.5, height: frame.height)
                .position(x: frame.minX + x, y: frame.midY)
            if let point, let y = proxy.position(forY: point.v) {
                Circle()
                    .fill(Color.accentColor)
                    .stroke(Color(.secondarySystemGroupedBackground), lineWidth: 2)
                    .frame(width: 11, height: 11)
                    .position(x: frame.minX + x, y: frame.minY + y)
            }
            if isSelecting {
                // 放在竖线旁边，不挡住选中的点；右边放不下就放左边
                let half = tipWidth / 2 + 10, fitsRight = x + half * 2 < frame.width
                ChartTip(title: LiftFormat.clock(t), value: "\(point.map { LiftFormat.speed($0.v) } ?? "—") m/s")
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tipWidth = $0 }
                    .position(x: frame.minX + (fitsRight ? x + half : x - half), y: frame.minY + 22)
            }
        }
    }
}
