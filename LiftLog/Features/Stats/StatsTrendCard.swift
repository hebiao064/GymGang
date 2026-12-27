import Charts
import SwiftUI

/// 训练趋势柱状图，四个指标切换，同一时间只画一个
struct StatsTrendCard: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var metric = Metric.volume
    @State private var selected: String?
    let report: StatsReport

    enum Metric: String, CaseIterable {
        case volume, workouts, duration, sets
        var title: String {
            switch self {
            case .volume: tr("容量")
            case .workouts: tr("次数", "workouts")
            case .duration: tr("时长")
            case .sets: tr("组数")
            }
        }
    }

    private struct Bar: Identifiable {
        /// 分类轴用序号做键，避免跨年时标签重名
        let id: String
        let label: String
        let span: String
        let value: Double
        let text: String
    }

    var body: some View {
        // 时长不多时用分钟，否则用小时
        let useHours = (report.buckets.map(\.totals.seconds).max() ?? 0) >= 3 * 3600
        let bars = makeBars(useHours: useHours)
        let top = bars.map(\.value).max() ?? 0
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(tr("训练趋势"))
                Text(tr("\(report.period.bucket.title)\(metric.title)（\(axisUnit(useHours: useHours))） · 平均每周 \(weeklyAverage)"))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Picker(tr("指标"), selection: $metric) {
                ForEach(Metric.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if top > 0 {
                chart(bars, top: top)
            } else {
                Text(report.totals.workouts == 0 ? tr("这段时间没有训练记录") : tr("这段时间没有\(metric.title)数据"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .card()
        .onChange(of: report.period) { selected = nil }
    }

    private func chart(_ bars: [Bar], top: Double) -> some View {
        let picked = bars.first { $0.id == selected }
        let labels = Dictionary(uniqueKeysWithValues: bars.map { ($0.id, $0.label) })
        // 柱子很细时圆角也收小，否则像胶囊
        let radius: CGFloat = bars.count > 16 ? 2 : 4
        return Chart {
            ForEach(bars) { bar in
                BarMark(x: .value(tr("时间"), bar.id), y: .value(metric.title, bar.value), width: bars.count <= 8 ? .fixed(22) : .ratio(0.7))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius))
                    .foregroundStyle(Color.accentColor.opacity(picked == nil || picked?.id == bar.id ? 1 : 0.4))
                    .accessibilityLabel(bar.span)
                    .accessibilityValue(bar.text)
            }
            if let picked {
                RuleMark(x: .value(tr("时间"), picked.id))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTip(title: picked.span, value: picked.text)
                    }
                    .accessibilityHidden(true)
            }
        }
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: axisKeys(bars)) { value in
                AxisValueLabel {
                    if let key = value.as(String.self) { Text(labels[key] ?? "").font(.caption2).fixedSize() }
                }
            }
        }
        .chartYAxis {
            // 次数和组数很少时只标整数
            let small = (metric == .workouts || metric == .sets) && top <= 4
            AxisMarks(values: small ? AxisMarkValues.stride(by: 1) : .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(StatsFormat.compact(v, fraction: 1)).font(.caption2) }
                }
            }
        }
        .frame(height: 200)
    }

    /// 从最新一根往前等距取标签，最多约 6 个，避免重叠
    private func axisKeys(_ bars: [Bar]) -> [String] {
        let limit = report.period.bucket == .month && bars.count > 12 ? 4 : 6
        let step = max(1, Int((Double(bars.count) / Double(limit)).rounded(.up)))
        return stride(from: bars.count - 1, through: 0, by: -step)
            // 柱子很密时，最左边的标签会超出图表
            .filter { $0 > 0 || bars.count <= 12 }
            .map { bars[$0].id }
            .reversed()
    }

    private func makeBars(useHours: Bool) -> [Bar] {
        let period = report.period
        let multiYear = report.buckets.count > 12
        return report.buckets.enumerated().map { i, b in
            let t = b.totals
            let (value, text): (Double, String) = switch metric {
            case .volume: (unit.fromKg(t.volumeKg), StatsFormat.volume(t.volumeKg, unit))
            case .workouts: (Double(t.workouts), tr("\(t.workouts) 次"))
            case .duration: (t.seconds / (useHours ? 3600 : 60), StatsFormat.duration(t.seconds))
            case .sets: (Double(t.sets), tr("\(t.sets) 组"))
            }
            return Bar(id: String(i), label: StatsFormat.axisLabel(b.start, bucket: period.bucket, multiYear: multiYear),
                       span: StatsFormat.span(b.start, b.end, bucket: period.bucket), value: value, text: text)
        }
    }

    private func axisUnit(useHours: Bool) -> String {
        switch metric {
        case .volume: unit.label
        case .workouts: tr("次", "workouts")
        case .duration: useHours ? tr("小时", "axis") : tr("分钟")
        case .sets: tr("组")
        }
    }

    private var weeklyAverage: String {
        let t = report.totals
        return switch metric {
        case .volume: StatsFormat.volume(t.volumeKg / report.weeks, unit)
        case .workouts: tr("\(StatsFormat.sets(Double(t.workouts) / report.weeks)) 次")
        case .duration: StatsFormat.duration(t.seconds / report.weeks)
        case .sets: tr("\(StatsFormat.sets(Double(t.sets) / report.weeks)) 组")
        }
    }
}
