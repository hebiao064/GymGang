import Charts
import SwiftData
import SwiftUI

/// 上课统计。client 为空时统计全部学员。
struct CoachStatsView: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query private var allClients: [Client]
    let client: Client?
    @State private var range = CoachRange.month
    @State private var anchor = Date()
    @State private var from = Calendar.training.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var metric = CoachMetric.sessions
    @State private var poster: CoachPosterData?

    var body: some View {
        let lessons = (client.map { [$0] } ?? allClients).flatMap { $0.lessons ?? [] }
        let period = range.period(anchor: anchor, from: from, to: to)
        let stats = CoachStats(lessons.map { CoachLesson(date: $0.date, count: $0.count, sets: $0.setCount, volumeKg: $0.volumeKg) }, in: period)
        ScrollView {
            VStack(spacing: 16) {
                Picker(tr("时间范围"), selection: $range) { ForEach(CoachRange.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                if range == .custom {
                    VStack(spacing: 8) {
                        DatePicker(tr("开始"), selection: $from, in: ...to, displayedComponents: .date)
                        DatePicker(tr("结束"), selection: $to, in: from...max(from, Date()), displayedComponents: .date)
                    }
                    .card()
                } else {
                    let next = range.shift(anchor, by: 1)
                    HistoryPager(title: range.title(period), unit: range.title, canGoForward: range.period(anchor: next, from: from, to: to).start <= Date()) { anchor = range.shift(anchor, by: $0) }
                }
                CoachTotals(total: stats.total, unit: unit).card()
                VStack(alignment: .leading, spacing: 14) {
                    Picker(tr("统计项"), selection: $metric) { ForEach(CoachMetric.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    if stats.total.sessions == 0 {
                        ContentUnavailableView(tr("这段时间没有上课"), systemImage: "calendar").frame(height: 200)
                    } else {
                        CoachChart(stats: stats, metric: metric, unit: unit)
                    }
                }
                .card()
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(client.map { tr("\($0.name)的统计") } ?? tr("全部学员统计"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(tr("生成图片"), systemImage: "square.and.arrow.up") {
                poster = CoachPosterData(name: client?.name ?? tr("全部学员"), period: range.title(period), stats: stats, metric: metric, remaining: client?.remainingLessons)
            }
            .disabled(stats.total.sessions == 0)
        }
        .sheet(item: $poster) { CoachPosterSheet(data: $0, unit: unit) }
    }
}

enum CoachMetric: String, CaseIterable, Identifiable {
    case sessions, sets, volume
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sessions: tr("上课次数")
        case .sets: tr("组数")
        case .volume: tr("容量")
        }
    }
    func value(_ t: CoachStats.Total, unit: WeightUnit) -> Double {
        switch self {
        case .sessions: Double(t.sessions)
        case .sets: Double(t.sets)
        case .volume: unit.fromKg(t.volumeKg)
        }
    }
    func text(_ t: CoachStats.Total, unit: WeightUnit) -> String {
        switch self {
        case .sessions: tr("\(t.sessions) 次", "sessions")
        case .sets: tr("\(t.sets) 组")
        case .volume: unit.volume(t.volumeKg)
        }
    }
    func axisTitle(_ unit: WeightUnit) -> String { self == .volume ? tr("容量（\(unit.label)）") : title }
}

private struct CoachTotals: View {
    let total: CoachStats.Total
    let unit: WeightUnit
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
            StatTile(value: tr("\(total.sessions) 次", "sessions"), label: tr("上课次数"))
            StatTile(value: tr("\(total.lessons) 节"), label: tr("扣除课时"))
            StatTile(value: tr("\(total.sets) 组"), label: tr("总组数"))
            StatTile(value: StatsFormat.volume(total.volumeKg, unit), label: tr("总容量"))
        }
    }
}

private struct CoachChart: View {
    let stats: CoachStats
    let metric: CoachMetric
    let unit: WeightUnit
    var isInteractive = true
    @State private var selection: String?

    var body: some View {
        let selected = stats.bars.first { $0.label == selection }
        let labels = stats.bars.map(\.label)
        let top = stats.bars.map { metric.value($0.total, unit: unit) }.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            Text(metric.axisTitle(unit)).font(.caption).foregroundStyle(.secondary)
            Chart {
                ForEach(stats.bars) { bar in
                    BarMark(x: .value(tr("时间"), bar.label), y: .value(metric.title, metric.value(bar.total, unit: unit)), width: stats.bars.count > 14 ? .ratio(0.6) : .fixed(stats.bars.count > 7 ? 14 : 24))
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                        .foregroundStyle(Color.accentColor.opacity(selected == nil || selected?.id == bar.id ? 1 : 0.35))
                        .accessibilityLabel(bar.span)
                        .accessibilityValue(metric.text(bar.total, unit: unit))
                }
                if let selected {
                    RuleMark(x: .value(tr("时间"), selected.label))
                        .foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            ChartTip(title: selected.span, value: metric.text(selected.total, unit: unit))
                        }
                }
            }
            .chartXScale(domain: labels)
            // 全是 0 时也要有刻度
            .chartYScale(domain: 0...max(top * 1.1, 1))
            .chartXAxis { AxisMarks(values: CoachStats.axisLabels(labels)) { _ in AxisValueLabel().font(.caption2) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                    if let v = mark.as(Double.self), v == v.rounded() {
                        AxisGridLine()
                        AxisValueLabel { Text(HistoryText.compact(v, from: 10_000)).font(.caption2) }
                    }
                }
            }
            .modifier(TapSelection(isOn: isInteractive, selection: $selection))
            .frame(height: 200)
        }
        .onChange(of: labels) { selection = nil }
    }
}

/// 点按选中一根柱子，再点一次取消
private struct TapSelection: ViewModifier {
    let isOn: Bool
    @Binding var selection: String?

    func body(content: Content) -> some View {
        if isOn {
            content.chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(.rect).onTapGesture { location in
                        guard let plot = proxy.plotFrame else { return }
                        let value = proxy.value(atX: location.x - geo[plot].minX, as: String.self)
                        selection = value == selection ? nil : value
                    }
                }
            }
        } else { content }
    }
}

// MARK: - 分享图片

struct CoachPosterData: Identifiable {
    let id = UUID()
    var name: String
    var period: String
    var stats: CoachStats
    var metric: CoachMetric
    /// 全部学员时为空
    var remaining: Int?
}

private struct CoachPosterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let data: CoachPosterData
    let unit: WeightUnit
    @State private var showsRemaining = true
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 420)
                            .clipShape(.rect(cornerRadius: 14)).shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                            .padding(20).frame(maxWidth: .infinity)
                            .accessibilityLabel(tr("统计图片预览"))
                    }
                }
                if data.remaining != nil { Toggle(tr("显示剩余课时"), isOn: $showsRemaining).padding(.horizontal).padding(.vertical, 8).background(.bar) }
                ImageShareBar(image: image)
            }
            .pageBackground()
            .navigationTitle(tr("分享统计"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } } }
            .task(id: showsRemaining) {
                image = ImageExport.render(CoachPoster(data: data, unit: unit, showsRemaining: showsRemaining), dark: scheme == .dark)
            }
        }
    }
}

struct CoachPoster: View {
    let data: CoachPosterData
    let unit: WeightUnit
    let showsRemaining: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(data.period).font(.subheadline).foregroundStyle(.secondary)
                Text(tr("\(data.name) · 上课统计")).font(.title2.bold()).lineLimit(2)
            }
            CoachTotals(total: data.stats.total, unit: unit).card()
            CoachChart(stats: data.stats, metric: data.metric, unit: unit, isInteractive: false).card()
            HStack {
                if showsRemaining, let remaining = data.remaining { Text(tr("剩余课时 \(remaining) 节")) }
                Spacer()
                Text(AboutView.appName)
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 390)
        .background(Color(.systemGroupedBackground))
    }
}
