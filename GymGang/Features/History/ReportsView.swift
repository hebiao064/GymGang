import SwiftData
import SwiftUI

/// 月报 / 年报
struct ReportsView: View {
    private enum Report { case month(MonthReport), year(YearReport) }
    private struct Request: Equatable { var generation: Int; var isYear: Bool; var date: Date }

    @Environment(\.modelContext) private var context
    @State private var sessions: [HistorySession]?
    @State private var report: Report?
    @State private var isYear = false
    @State private var date = Date()
    /// 数据保存后加一，触发重新读取
    @State private var version = 0
    /// 读取完成后加一，触发重新计算
    @State private var generation = 0
    @State private var yearPage = YearPage.overview
    @State private var sharing: YearReport?

    private let cal = Calendar.training
    private var component: Calendar.Component { isYear ? .year : .month }

    var body: some View {
        VStack(spacing: 0) {
            header
            if sessions?.isEmpty == true {
                ContentUnavailableView(tr("还没有训练记录"), systemImage: "chart.bar.doc.horizontal", description: Text(tr("完成第一次训练后，这里会生成月报和年报")))
            } else {
                switch report {
                case .month(let report): month(report)
                case .year(let report): year(report)
                case nil: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .pageBackground()
        .navigationTitle(tr("训练报告"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: version) {
            if context.hasChanges { try? context.save() }
            let loaded = await HistoryLoader.sessions(context.container)
            guard !Task.isCancelled else { return }
            sessions = loaded
            generation += 1
        }
        .task(id: Request(generation: generation, isYear: isYear, date: date)) { await compute() }
        .onDataSaved { version += 1 }
        .sheet(item: $sharing) { YearShareSheet(report: $0, page: yearPage) }
    }

    /// 判断个人纪录要扫一遍全部历史，放到后台算
    private func compute() async {
        guard let sessions else { return }
        let isYear = isYear, date = date
        let result = await Task.detached(priority: .userInitiated) { () -> Report in
            isYear ? .year(ReportMath.year(date, sessions: sessions)) : .month(ReportMath.month(date, sessions: sessions))
        }.value
        if !Task.isCancelled { report = result }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Picker(tr("报告类型"), selection: $isYear) {
                Text(tr("月报")).tag(false)
                Text(tr("年报")).tag(true)
            }
            .pickerStyle(.segmented)
            HistoryPager(title: isYear ? tr("\(cal.component(.year, from: date))年") : HistoryText.month(date), unit: isYear ? tr("年") : tr("月"),
                         canGoBack: canShift(-1), canGoForward: canShift(1)) { shift($0) }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .onChange(of: isYear) { yearPage = .overview }
    }

    /// 只能翻到有记录的最早一期和当前这一期之间
    private func canShift(_ value: Int) -> Bool {
        guard let target = cal.date(byAdding: component, value: value, to: date) else { return false }
        if value > 0 { return cal.compare(target, to: Date(), toGranularity: component) != .orderedDescending }
        guard let first = sessions?.first?.start else { return false }
        return cal.compare(target, to: first, toGranularity: component) != .orderedAscending
    }

    private func shift(_ value: Int) {
        guard let target = cal.date(byAdding: component, value: value, to: date) else { return }
        date = target
        yearPage = .overview
    }

    @ViewBuilder
    private func month(_ report: MonthReport) -> some View {
        if report.totals.sessions == 0 {
            ContentUnavailableView(tr("这个月没有训练"), systemImage: "calendar", description: Text(tr("换个月份看看")))
        } else {
            MonthReportView(report: report).id(report.period.interval)
        }
    }

    @ViewBuilder
    private func year(_ report: YearReport) -> some View {
        if report.totals.sessions == 0 {
            ContentUnavailableView(tr("这一年没有训练"), systemImage: "calendar", description: Text(tr("换个年份看看")))
        } else {
            YearReviewView(report: report, page: $yearPage)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(tr("分享年报"), systemImage: "square.and.arrow.up") { sharing = report }
                    }
                }
        }
    }
}

struct MonthReportView: View {
    let report: MonthReport

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(tr("概览"))
                    HistoryTotalsGrid(totals: report.totals, previous: report.previous, previousName: report.period.isSamePeriod ? tr("上月同期") : tr("上月"))
                }
                .card()
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(tr("每周分布"))
                    ReportSpanChart(spans: report.weeks, axisName: tr("周"))
                }
                .card()
                if !report.muscles.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(tr("肌群分布"))
                        HistoryMuscleSection(sets: report.muscles, shade: report.shade)
                    }
                    .card()
                }
                if !report.lifts.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(tr("最常练的动作"))
                        ReportLiftRanking(lifts: report.lifts)
                    }
                    .card()
                }
                records
                if report.cardio.sessions > 0 {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(tr("有氧"))
                        ReportCardioTiles(cardio: report.cardio)
                    }
                    .card()
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(tr("新增个人纪录")) {
                if !report.records.isEmpty { Text(tr("\(report.records.count) 项")).font(.subheadline).foregroundStyle(.secondary) }
            }
            if report.records.isEmpty {
                Text(tr("这个月没有刷新纪录")).font(.subheadline).foregroundStyle(.secondary)
            }
            HistoryRecordList(records: report.records)
        }
        .card()
    }
}

struct ReportLiftRanking: View {
    let lifts: [ReportLift]
    var body: some View {
        let top = Double(lifts.first?.sessions ?? 1)
        ForEach(Array(lifts.enumerated()), id: \.element.id) { i, lift in
            HistoryRankRow(rank: i + 1, name: lift.name, value: tr("\(lift.sessions) 次 · \(lift.sets) 组"), fraction: Double(lift.sessions) / top)
        }
    }
}

struct ReportCardioTiles: View {
    let cardio: ReportCardio
    var body: some View {
        HStack(alignment: .top) {
            StatTile(value: tr("\(cardio.sessions) 次"), label: tr("次数", "workouts"))
            StatTile(value: HistoryText.hours(TimeInterval(cardio.seconds)), label: tr("时长"))
            if cardio.meters > 0 { StatTile(value: HistoryText.distance(cardio.meters), label: tr("距离")) }
        }
    }
}
