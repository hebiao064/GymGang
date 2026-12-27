import Charts
import SwiftUI

/// 每周或每月的柱状图，可切换看容量、次数、时长
struct ReportSpanChart: View {
    enum Metric: String, CaseIterable, Identifiable {
        case volume, sessions, duration
        var id: String { rawValue }
        var title: String {
            switch self {
            case .volume: tr("容量")
            case .sessions: tr("次数", "workouts")
            case .duration: tr("时长")
            }
        }
    }

    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let spans: [ReportSpan]
    let axisName: String
    /// 默认突出显示的一根（年报里是最强的月份）
    var highlighted: String?
    /// 分享图里不需要切换控件
    var isInteractive = true
    @State private var metric: Metric
    @State private var selection: String?
    /// 用不透明的浅色，避免网格线从柱子里透出来
    private static let dimmed = Color.accentColor.mix(with: Color(.secondarySystemGroupedBackground), by: 0.65)

    init(spans: [ReportSpan], axisName: String, highlighted: String? = nil, isInteractive: Bool = true) {
        self.spans = spans
        self.axisName = axisName
        self.highlighted = highlighted
        self.isInteractive = isInteractive
        // 只有有氧时容量全为 0，直接看时长
        _metric = State(initialValue: spans.contains { $0.totals.volumeKg > 0 } ? .volume : .duration)
    }

    var body: some View {
        let selected = spans.first { $0.label == selection }
        let focus = selection ?? highlighted
        VStack(alignment: .leading, spacing: 14) {
            if isInteractive {
                Picker(tr("统计项"), selection: $metric) { ForEach(Metric.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            }
            Text(axisTitle).font(.caption).foregroundStyle(.secondary)
            Chart {
                ForEach(spans) { span in
                    BarMark(x: .value(axisName, span.label), y: .value(metric.title, value(span)), width: .fixed(spans.count > 8 ? 14 : 24))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .foregroundStyle(focus == nil || focus == span.label ? Color.accentColor : Self.dimmed)
                        .accessibilityLabel(span.title)
                        .accessibilityValue(text(span))
                }
                if let selected {
                    RuleMark(x: .value(axisName, selected.label))
                        .foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            ChartTip(title: selected.title, value: text(selected))
                        }
                }
            }
            .chartXScale(domain: spans.map(\.label))
            .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.caption2) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine()
                    // 次数少时刻度会有 0.5，次数没有半次
                    AxisValueLabel {
                        if let v = mark.as(Double.self), metric != .sessions || v == v.rounded() { Text(HistoryText.compact(v, from: 10_000)).font(.caption2) }
                    }
                }
            }
            .chartTapSelection($selection)
            .frame(height: 200)
        }
    }

    private var axisTitle: String {
        switch metric {
        case .volume: tr("每\(axisName)容量（\(unit.label)）")
        case .sessions: tr("每\(axisName)训练次数")
        case .duration: tr("每\(axisName)时长（分钟）")
        }
    }
    private func value(_ span: ReportSpan) -> Double {
        switch metric {
        case .volume: unit.fromKg(span.totals.volumeKg)
        case .sessions: Double(span.totals.sessions)
        case .duration: (span.totals.duration / 60).rounded()
        }
    }
    private func text(_ span: ReportSpan) -> String {
        switch metric {
        case .volume: unit.volume(span.totals.volumeKg)
        case .sessions: tr("\(span.totals.sessions) 次")
        case .duration: HistoryText.hours(span.totals.duration)
        }
    }
}

/// 一个动作的估算 1RM 走势
struct ReportProgressChart: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let progress: ReportProgress
    @State private var selection: Date?

    var body: some View {
        let selected = selection.flatMap { date in progress.points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("估算 1RM（\(unit.label)）")).font(.caption).foregroundStyle(.secondary)
            Chart {
                ForEach(progress.points) { point in
                    LineMark(x: .value(tr("日期"), point.date), y: .value(tr("估算 1RM"), unit.fromKg(point.kg)))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let last = selected ?? progress.points.last {
                    PointMark(x: .value(tr("日期"), last.date), y: .value(tr("估算 1RM"), unit.fromKg(last.kg))).symbolSize(70)
                }
                if let selected {
                    RuleMark(x: .value(tr("日期"), selected.date))
                        .foregroundStyle(.tertiary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            ChartTip(title: HistoryText.short(selected.date), value: HistoryRecordKind.oneRepMax.text(selected.kg, unit: unit))
                        }
                }
            }
            .foregroundStyle(Color.accentColor)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                    AxisValueLabel(collisionResolution: .greedy) { if let d = mark.as(Date.self) { Text(HistoryText.short(d)).font(.caption2) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    AxisGridLine()
                    AxisValueLabel { if let v = mark.as(Double.self) { Text(HistoryText.compact(v, from: 10_000)).font(.caption2) } }
                }
            }
            .chartTapSelection($selection)
            .frame(height: 180)
        }
    }
}

private extension View {
    /// 点按选中一个横坐标；柱状图再点一次同一根取消。
    /// 不用 chartXSelection：它的拖动手势会抢走年报的左右翻页。
    func chartTapSelection<Value: Plottable & Equatable>(_ selection: Binding<Value?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(.rect).onTapGesture { location in
                    guard let plot = proxy.plotFrame else { return }
                    let value = proxy.value(atX: location.x - geo[plot].minX, as: Value.self)
                    selection.wrappedValue = value == selection.wrappedValue ? nil : value
                }
            }
        }
    }
}
