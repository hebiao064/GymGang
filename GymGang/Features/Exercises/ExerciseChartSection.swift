import Charts
import SwiftUI

/// 详情页「图表」：趋势、个人纪录、1–12RM
struct ExerciseChartSection: View {
    let sessions: [ExerciseSession]
    let mode: TrackingMode
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var metric: ProgressMetric
    @State private var range = ProgressRange.half

    init(sessions: [ExerciseSession], mode: TrackingMode) {
        self.sessions = sessions
        self.mode = mode
        let options = ProgressMetric.options(for: mode)
        // 自重动作常常没有负重数据，默认打开第一个有数据的指标
        _metric = State(initialValue: options.first { m in sessions.contains { m.value($0) != nil } } ?? options[0])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            trend
            records
            if mode.usesReps { repMaxTable }
        }
    }

    // MARK: 趋势

    /// 负荷要加上体重才完整的动作
    private var usesBodyWeight: Bool { mode == .bodyweight || mode == .assisted }

    private var emptyHint: String {
        if sessions.isEmpty { return tr("完成训练后就能看到变化") }
        if metric == .oneRepMax, usesBodyWeight { return tr("这个指标要用到体重，先记录体重，之后的训练就会算进来") }
        return tr("换个时间范围试试")
    }

    private var trend: some View {
        let points = ExerciseProgress.points(sessions, metric: metric, since: range.start())
        return VStack(alignment: .leading, spacing: 14) {
            ChipPicker(options: ProgressMetric.options(for: mode).map { ($0, $0.title) }, selection: $metric)
            Text(metric.chartTitle(unit)).font(.headline).accessibilityAddTraits(.isHeader)
            Group {
                if points.isEmpty {
                    ContentUnavailableView(tr("这段时间没有数据"), systemImage: "chart.xyaxis.line", description: Text(emptyHint))
                } else {
                    // 换指标或范围时重建，清掉之前的选中
                    ProgressChart(points: points, metric: metric, unit: unit).id("\(metric.rawValue)-\(range.rawValue)")
                }
            }
            .frame(height: 220)
            Picker(tr("时间范围"), selection: $range) { ForEach(ProgressRange.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented)
            if metric == .oneRepMax {
                Text(tr("按 Epley 公式由每组重量和次数推算，次数越多误差越大，仅供参考。\(usesBodyWeight ? tr("重量已计入训练当天的体重。") : "")"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    // MARK: 纪录

    private var records: some View {
        let items = ExerciseProgress.records(sessions, mode: mode, unit: unit)
        return VStack(alignment: .leading, spacing: 4) {
            SectionTitle(tr("个人纪录")).padding(.bottom, 6)
            if items.isEmpty { Text(tr("还没有训练记录")).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(items) { item in
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title)
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(item.value).font(.body.bold().monospacedDigit()).multilineTextAlignment(.trailing)
                        Text(ExerciseProgress.fullDate(item.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                if item.id != items.last?.id { Divider() }
            }
        }
        .card()
    }

    @ViewBuilder private var repMaxTable: some View {
        let items = ExerciseProgress.grouped(ExerciseProgress.repMaxes(sessions))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(tr("各次数最好成绩"))
                Text(usesBodyWeight ? tr("实测做到该次数或更多次的最大重量，已计入体重；没有体重数据的训练不参与比较") : tr("实测做到该次数或更多次的最大重量"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    ForEach(items, id: \.label) { item in
                        GridRow {
                            Text(item.label).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                            Text("\(unit.text(item.best.weightKg)) × \(item.best.actualReps)").font(.subheadline.bold().monospacedDigit())
                            Text(ExerciseProgress.fullDate(item.best.date))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        if item.label != items.last?.label { Divider() }
                    }
                }
            }
            .card()
        }
    }
}

private struct ProgressChart: View {
    let points: [ExerciseProgress.Point]
    let metric: ProgressMetric
    let unit: WeightUnit
    /// 放在图表自己这里，拖动选点时不用重算下面的纪录
    @State private var selectedDate: Date?

    var body: some View {
        let first = points[0].date, last = points[points.count - 1].date
        // 只有一天的数据时左右各留一天，点落在中间
        let single = last.timeIntervalSince(first) < 60
        let domain = single ? first.addingTimeInterval(-86400)...first.addingTimeInterval(86400) : first...last
        let span = last.timeIntervalSince(first)
        let ticks = single ? [first] : ExerciseProgress.ticks(from: first, to: last)
        let selected = selectedDate.flatMap { d in points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) } }

        Chart {
            ForEach(points) { p in
                LineMark(x: .value(tr("日期"), p.date), y: .value(metric.title, metric.plotValue(p.value, unit)))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityLabel(ExerciseProgress.fullDate(p.date))
                    .accessibilityValue(metric.text(p.value, unit))
                if points.count <= 24 {
                    PointMark(x: .value(tr("日期"), p.date), y: .value(metric.title, metric.plotValue(p.value, unit)))
                        .symbolSize(36)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            if let selected {
                RuleMark(x: .value(tr("日期"), selected.date))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTip(title: ExerciseProgress.fullDate(selected.date), value: metric.text(selected.value, unit))
                    }
                PointMark(x: .value(tr("日期"), selected.date), y: .value(metric.title, metric.plotValue(selected.value, unit)))
                    .symbolSize(90)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: domain, range: .plotDimension(padding: 24))
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisGridLine()
                AxisValueLabel(anchor: .top) {
                    if let date = value.as(Date.self) { Text(ExerciseProgress.dayLabel(date, span: span)).font(.caption2.monospacedDigit()) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let y = value.as(Double.self) { Text(Self.axisText(y)).font(.caption2.monospacedDigit()) }
                }
            }
        }
        .chartXSelection(value: $selectedDate)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)   // 再大刻度文字会互相重叠
    }

    /// 上下留白；所有数值相同时也要有高度
    private var yDomain: ClosedRange<Double> {
        let values = points.map { metric.plotValue($0.value, unit) }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let pad = max((high - low) * 0.2, high * 0.05, 0.5)
        return max(0, low - pad)...(high + pad)
    }

    private static func axisText(_ y: Double) -> String {
        y >= 10000 ? y.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(.app)) : ProgressMetric.decimal(y, 1)
    }
}
