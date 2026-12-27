import Charts
import SwiftData
import SwiftUI

/// 单项身体数据：趋势图 + 历史列表
struct BodyMetricDetailView: View {
    let kind: BodyMetricKind
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.modelContext) private var context
    @Query private var metrics: [BodyMetric]
    @State private var editing: BodyMetric?
    @State private var isAdding = false
    /// 等编辑页关闭后再删，避免界面读取已删除的数据
    @State private var pendingDelete: BodyMetric?

    init(kind: BodyMetricKind) {
        self.kind = kind
        let raw = kind.rawValue
        _metrics = Query(filter: #Predicate<BodyMetric> { $0.kindRaw == raw }, sort: \.date, order: .reverse)
    }

    var body: some View {
        Group {
            if metrics.isEmpty {
                ContentUnavailableView {
                    Label(tr("还没有\(inline(kind.title))记录"), systemImage: "chart.xyaxis.line")
                } description: {
                    Text(tr("记录两次以上就能看到变化趋势"))
                } actions: {
                    Button(tr("添加记录")) { isAdding = true }.buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    Section { BodyTrendSection(kind: kind, unit: unit, metrics: metrics) }
                    Section(tr("历史记录（\(metrics.count)）")) {
                        ForEach(metrics) { m in
                            Button { editing = m } label: { row(m) }
                                .buttonStyle(.plain)
                                .swipeActions(allowsFullSwipe: false) {
                                    Button(tr("删除"), role: .destructive) { BodyStore.delete(m, in: context) }
                                }
                        }
                    }
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button(tr("添加记录"), systemImage: "plus") { isAdding = true } }
        .sheet(isPresented: $isAdding) { BodyMetricEditor(kind: kind, metric: nil) }
        .sheet(item: $editing, onDismiss: deletePending) { m in
            BodyMetricEditor(kind: kind, metric: m) { pendingDelete = m }
        }
    }

    private func deletePending() {
        guard let metric = pendingDelete else { return }
        pendingDelete = nil
        BodyStore.delete(metric, in: context)
    }

    private func row(_ m: BodyMetric) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(BodyDate.friendly(m.date))
                if m.source == "health" { Text(tr("来自 Apple 健康")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text(kind.text(m.value, unit: unit)).font(.body.weight(.medium).monospacedDigit())
        }
        .frame(minHeight: 32)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("编辑"))
    }
}

@MainActor
enum BodyStore {
    static func add(_ kind: BodyMetricKind, value: Double, date: Date, in context: ModelContext) {
        let metric = BodyMetric(date: date, kind: kind, value: value)
        context.insert(metric)
        try? context.save()
        HealthService.shared.save(metric)
    }

    static func update(_ metric: BodyMetric, value: Double, date: Date, in context: ModelContext) {
        metric.value = value
        metric.date = date
        // 先当作没写过：如果同步关着，之后补写时能带上这次修改，旧样本会被替换
        if !metric.isImported { metric.healthKitID = "" }
        try? context.save()
        HealthService.shared.save(metric)
    }

    static func delete(_ metric: BodyMetric, in context: ModelContext) {
        // 导入的样本属于其他 App，只删本机这一份。写入时用的就是 healthKey，不依赖 healthKitID 是否已写回
        if !metric.isImported { HealthService.shared.remove(healthKitID: metric.healthKey) }
        context.delete(metric)
        try? context.save()
    }
}

private struct BodyTrendSection: View {
    let kind: BodyMetricKind
    let unit: WeightUnit
    let metrics: [BodyMetric]
    @State private var range = Span.quarter

    private enum Span: Int, CaseIterable, Identifiable {
        case month = 30, quarter = 90, year = 365, all = 0
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .month: tr("1 个月")
            case .quarter: tr("3 个月")
            case .year: tr("1 年")
            case .all: tr("全部")
            }
        }
    }

    /// 围度通常几周才量一次，移动平均没有意义
    private var showsAverage: Bool { kind.unit != .length }

    var body: some View {
        let all = BodyMath.daily(metrics.map { ($0.date, kind.display($0.value, unit: unit)) })
        let start = range == .all ? all.first?.date ?? Date() : Calendar.training.date(byAdding: .day, value: -range.rawValue, to: Date()) ?? Date()
        let points = all.filter { $0.date >= start }
        VStack(alignment: .leading, spacing: 14) {
            Picker(tr("时间范围"), selection: $range) {
                ForEach(Span.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if let first = points.first, let last = points.last {
                HStack(alignment: .top) {
                    StatTile(value: change(last.value - first.value), label: tr("期间变化"))
                    StatTile(value: format(points.map(\.value).max() ?? 0), label: tr("最高"))
                    StatTile(value: format(points.map(\.value).min() ?? 0), label: tr("最低"))
                }
                BodyTrendChart(points: BodyMath.thin(points), showsAverage: showsAverage,
                               domain: min(start, last.date.addingTimeInterval(-86400))...max(Date(), last.date),
                               unitLabel: kind.unitLabel(unit), format: format)
                if showsAverage { legend }
            } else {
                ContentUnavailableView(tr("这段时间没有记录"), systemImage: "chart.xyaxis.line", description: Text(tr("换个更长的范围看看")))
                    .frame(height: 240)
            }
        }
        .padding(.vertical, 8)
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(.secondary).frame(width: 6, height: 6)
                Text(tr("每日记录"))
            }
            HStack(spacing: 6) {
                Capsule().fill(Color.accentColor).frame(width: 16, height: 2)
                Text(tr("7 日平均"))
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    // 这里的数值已经换算成显示单位
    private func format(_ v: Double) -> String { BodyMetricKind.format(v, fraction: kind.fraction(unit)) }
    private func change(_ v: Double) -> String {
        let text = format(abs(v))
        return text == "0" ? tr("持平") : (v > 0 ? "+" : "−") + text
    }
}

/// 选中状态放在图表内部，拖动时不会连带重算整个页面
private struct BodyTrendChart: View {
    let points: [BodyMath.Point]
    let showsAverage: Bool
    let domain: ClosedRange<Date>
    let unitLabel: String
    let format: (Double) -> String
    @State private var selectedDate: Date?

    private var longRange: Bool { domain.upperBound.timeIntervalSince(domain.lowerBound) > 366 * 86400 }

    var body: some View {
        let selected = selectedDate.flatMap { BodyMath.nearest(points, to: $0) }
        Chart {
            ForEach(points) { p in
                if showsAverage {
                    PointMark(x: .value(tr("日期"), p.date), y: .value(tr("记录", "axis"), p.value))
                        .symbolSize(points.count > 100 ? 8 : 18)
                        .foregroundStyle(Color.secondary.opacity(0.6))
                        .accessibilityLabel(BodyDate.full(p.date))
                        .accessibilityValue(tr("\(format(p.value)) \(unitLabel)，7 日平均 \(format(p.average))"))
                    LineMark(x: .value(tr("日期"), p.date), y: .value(tr("7 日平均"), p.average))
                        .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                } else {
                    LineMark(x: .value(tr("日期"), p.date), y: .value(tr("记录", "axis"), p.value))
                        .lineStyle(.init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(BodyDate.full(p.date))
                        .accessibilityValue("\(format(p.value)) \(unitLabel)")
                    if points.count <= 40 {
                        PointMark(x: .value(tr("日期"), p.date), y: .value(tr("记录", "axis"), p.value))
                            .symbolSize(36)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }
            }
            if showsAverage, points.count == 1, let p = points.first {
                PointMark(x: .value(tr("日期"), p.date), y: .value(tr("记录", "axis"), p.value)).symbolSize(50).foregroundStyle(Color.accentColor)
            }
            if let selected {
                RuleMark(x: .value(tr("日期"), selected.date))
                    .lineStyle(.init(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartTip(title: BodyDate.full(selected.date), value: tip(selected))
                    }
                PointMark(x: .value(tr("日期"), selected.date), y: .value(tr("记录", "axis"), selected.value))
                    .symbolSize(70)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .chartXScale(domain: domain, range: .plotDimension(padding: 6))
        .chartYScale(domain: BodyMath.yDomain(points.flatMap { showsAverage ? [$0.value, $0.average] : [$0.value] }))
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: BodyMath.ticks(in: domain)) { v in
                if let d = v.as(Date.self) {
                    AxisValueLabel { Text(label(d)).font(.caption2).lineLimit(1).fixedSize() }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine()
                if let n = v.as(Double.self) { AxisValueLabel { Text(BodyMetricKind.format(n, fraction: 2)).font(.caption2) } }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 220)
    }

    private func tip(_ p: BodyMath.Point) -> String {
        "\(format(p.value)) \(unitLabel)" + (showsAverage ? tr(" · 7 日平均 \(format(p.average))") : "")
    }

    private func label(_ date: Date) -> String {
        guard longRange else { return BodyDate.short(date) }
        let c = Calendar.training.dateComponents([.year, .month], from: date)
        return "\(c.year ?? 0)/\(c.month ?? 0)"
    }
}
