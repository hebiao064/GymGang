import SwiftUI

extension YearReport: Identifiable {
    var id: Int { year }
    /// 今年还没过完时注明统计到哪天
    var subtitle: String { period.isSamePeriod ? tr("截至 \(HistoryText.short(Date()))") : tr("全年") }
}

enum YearPage: Int, CaseIterable, Identifiable {
    case overview, heatmap, months, lifts, progress, summary
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .overview: tr("年度总览")
        case .heatmap: tr("训练日历")
        case .months: tr("最强的月份")
        case .lifts: tr("最常练的动作")
        case .progress: tr("力量进步")
        case .summary: tr("年度总结")
        }
    }
}

/// 可横向翻页的年度回顾
struct YearReviewView: View {
    let report: YearReport
    @Binding var page: YearPage

    var body: some View {
        TabView(selection: $page) {
            ForEach(YearPage.allCases) { item in
                ScrollView { YearPageContent(report: report, page: item).padding(20) }
                    .scrollBounceBehavior(.basedOnSize)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                    .clipShape(.rect(cornerRadius: 22))
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .padding(.bottom, 48)
                    .tag(item)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .id(report.year)
    }
}

/// 年报的一页。页面显示和生成图片共用。
struct YearPageContent: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let report: YearReport
    let page: YearPage
    var isInteractive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(String(report.year)) · \(report.subtitle)").font(.subheadline).foregroundStyle(.secondary)
                Text(page.title).font(.title.bold())
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            switch page {
            case .overview: overview
            case .heatmap: YearHeatmap(report: report, isInteractive: isInteractive)
            case .months: months
            case .lifts: lifts
            case .progress: progress
            case .summary: summary
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hero(_ value: String, _ unit: String = "", caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 56, weight: .bold)).lineLimit(1).minimumScaleFactor(0.4).foregroundStyle(Color.accentColor)
                if !unit.isEmpty { Text(unit).font(.title2.bold()) }
            }
            Text(caption).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 1 总览

    private var overview: some View {
        VStack(alignment: .leading, spacing: 24) {
            hero("\(report.totals.days)", tr("天", report.totals.days == 1 ? "one" : ""), caption: tr("这一年训练的天数"))
            HistoryTotalsGrid(totals: report.totals, previous: report.previous, previousName: report.period.isSamePeriod ? tr("去年同期") : tr("去年"), showsDays: false)
            Divider()
            HStack(alignment: .top) {
                StatTile(value: "\(report.liftCount)", label: tr("练过的动作"))
                StatTile(value: tr("\(report.streakWeeks) 周"), label: tr("最长连续"))
                StatTile(value: "\(report.recordCount)", label: tr("个人纪录"))
            }
        }
    }

    // MARK: 3 最强的月份

    @ViewBuilder
    private var months: some View {
        if let best = report.bestMonth {
            let totals = report.months[best].totals
            hero(AppLanguage.current == .zh ? "\(best + 1)" : MonthText.long(best + 1), AppLanguage.current == .zh ? "月" : "", // l10n: 英文直接写月份名
                 caption: totals.volumeKg > 0 ? tr("全年容量最高，共 \(unit.volume(totals.volumeKg))") : tr("全年训练时间最长，共 \(HistoryText.hours(totals.duration))"))
            HStack(alignment: .top) {
                StatTile(value: tr("\(totals.days) 天"), label: tr("训练天数"))
                StatTile(value: "\(totals.sets)", label: tr("完成组数"))
                StatTile(value: HistoryText.hours(totals.duration), label: tr("时长"))
            }
            ReportSpanChart(spans: report.months, axisName: tr("月"), highlighted: report.months[best].label, isInteractive: isInteractive)
        }
    }

    // MARK: 4 最常练

    @ViewBuilder
    private var lifts: some View {
        if let first = report.lifts.first {
            VStack(alignment: .leading, spacing: 4) {
                Text(first.name).font(.largeTitle.bold()).foregroundStyle(Color.accentColor).lineLimit(3).minimumScaleFactor(0.6)
                Text(tr("练了 \(first.sessions) 次，完成 \(first.sets) 组")).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 18) { ReportLiftRanking(lifts: report.lifts) }
        } else {
            Text(tr("这一年的训练里没有记录动作")).foregroundStyle(.secondary)
        }
        if report.cardio.sessions > 0 {
            Divider()
            Text(tr("有氧")).font(.headline)
            ReportCardioTiles(cardio: report.cardio)
        }
    }

    // MARK: 5 力量进步

    @ViewBuilder
    private var progress: some View {
        if let top = report.progress.first {
            VStack(alignment: .leading, spacing: 4) {
                Text(top.name).font(.headline).lineLimit(2)
                hero("+\(number(top.gain))", unit.label, caption: tr("估算 1RM 从 \(oneRepMax(top.first)) 提高到 \(oneRepMax(top.best))"))
            }
            if top.points.count > 2 { ReportProgressChart(progress: top) }
            if report.progress.count > 1 {
                Divider()
                Text(tr("其他进步")).font(.headline)
                ForEach(report.progress.dropFirst()) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1)
                            Text("\(oneRepMax(item.first)) → \(oneRepMax(item.best))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text("+\(number(item.gain)) \(unit.label)").font(.subheadline.bold())
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            Text(tr("同一个负重动作练过两次以上、成绩有提升时，这里会显示进步最大的动作。")).foregroundStyle(.secondary)
        }
    }

    private func number(_ kg: Double) -> String {
        unit.fromKg(kg).formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(.app))
    }
    private func oneRepMax(_ kg: Double) -> String { HistoryRecordKind.oneRepMax.text(kg, unit: unit) }

    // MARK: 6 总结

    private var summary: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(report.summaryLines(unit: unit), id: \.text) { line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Image(systemName: line.icon).foregroundStyle(Color.accentColor).frame(width: 26).accessibilityHidden(true)
                    Text(line.text).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// 12 个小月历组成的热力图
private struct YearHeatmap: View {
    let report: YearReport
    let isInteractive: Bool
    @State private var selected: Int?
    private let cal = Calendar.training

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 12) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: 8) { ForEach(row * 3..<row * 3 + 3, id: \.self) { month($0) } }
                }
            }
            HStack(spacing: 12) {
                ForEach(Array([tr("30 分内"), "30–60", "60–90", tr("90 以上")].enumerated()), id: \.offset) { i, name in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3).fill(Self.color(i + 1)).frame(width: 12, height: 12)
                        Text(name).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("颜色越深，当天训练时间越长"))
            let span = selected.map { report.months[$0] }
            Text(span.map { tr("\($0.title)：\($0.totals.days) 天，\($0.totals.sessions) 次，\(HistoryText.hours($0.totals.duration))") }
                 ?? tr("全年 \(report.totals.days) 天") + (isInteractive ? tr("，点月份看详情") : ""))
                .font(.subheadline.weight(.medium))
        }
    }

    static func color(_ level: Int) -> Color {
        level == 0 ? Color(.tertiarySystemFill) : Color.accentColor.opacity([0.28, 0.5, 0.75, 1][min(level, 4) - 1])
    }

    private func month(_ index: Int) -> some View {
        let span = report.months[index]
        let first = cal.date(from: DateComponents(year: report.year, month: index + 1, day: 1)) ?? report.period.interval.start
        let days = HistoryMath.grid(for: first)
        // 一次画完一个月，避免几百个小视图
        return VStack(alignment: .leading, spacing: 4) {
            Text(span.title).font(.caption.weight(.medium)).foregroundStyle(selected == index ? Color.accentColor : Color.secondary)
            Canvas { context, size in
                let step = size.width / 7
                for (i, day) in days.enumerated() where cal.component(.month, from: day) == index + 1 {
                    let rect = CGRect(x: CGFloat(i % 7) * step, y: CGFloat(i / 7) * step, width: step - 2, height: step - 2)
                    let level = ReportMath.heatLevel(minutes: report.minutes[day] ?? 0)
                    context.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(Self.color(level)))
                }
            }
            .aspectRatio(7.0 / 6.0, contentMode: .fit)
        }
        .padding(6)
        .background(selected == index ? Color.accentColor.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onTapGesture { selected = selected == index ? nil : index }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(span.title)，训练 \(span.totals.days) 天"))
        .accessibilityAddTraits(.isButton)
    }
}
