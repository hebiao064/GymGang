import AppIntents
import SwiftUI
import WidgetKit

enum WeekStart: String, AppEnum {
    case monday, sunday, saturday
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "每周第一天"
    static var caseDisplayRepresentations: [WeekStart: DisplayRepresentation] = [.monday: "周一", .sunday: "周日", .saturday: "周六"]
    var weekday: Int {
        switch self {
        case .sunday: 1
        case .monday: 2
        case .saturday: 7
        }
    }
}

struct CalendarOptions: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "训练日历"
    static var description = IntentDescription("在月历上标出练过的日子。")
    @Parameter(title: "每周第一天", default: .monday) var weekStart: WeekStart
}

struct CalendarEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var firstWeekday = 2
}

struct CalendarProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CalendarEntry {
        AppLanguage.reload()
        return CalendarEntry(date: .now, snapshot: .preview)
    }
    func snapshot(for options: CalendarOptions, in context: Context) async -> CalendarEntry {
        AppLanguage.reload()
        return CalendarEntry(date: .now, snapshot: .forGallery(context.isPreview), firstWeekday: options.weekStart.weekday)
    }
    func timeline(for options: CalendarOptions, in context: Context) async -> Timeline<CalendarEntry> {
        AppLanguage.reload()
        let snapshot = WidgetSnapshot.load()
        let entries = snapshot.refreshDates().map { CalendarEntry(date: $0, snapshot: snapshot, firstWeekday: options.weekStart.weekday) }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

struct CalendarWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "calendar", intent: CalendarOptions.self, provider: CalendarProvider()) { entry in
            CalendarWidgetView(entry: entry).widgetShell("history")
        }
        .configurationDisplayName("训练日历")
        .description("本月练了哪几天，一眼看清。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // 小尺寸要放下 7 列两位数日期，自己控制边距
        .contentMarginsDisabled()
    }
}

private struct CalendarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendarEntry

    private var calendar: Calendar { .widget(firstWeekday: entry.firstWeekday) }
    private var summary: WidgetSnapshot.Summary { entry.snapshot.summary(.month, containing: entry.date, calendar: calendar) }
    private var month: String { MonthText.short(calendar.component(.month, from: entry.date)) }

    var body: some View {
        switch family {
        case .systemSmall:
            VStack(spacing: 4) {
                HStack {
                    WidgetHeader(title: month, symbol: "calendar")
                    Spacer(minLength: 4)
                    Text(tr("\(summary.count) 天")).font(.caption.weight(.semibold).monospacedDigit())
                }
                grid()
            }
            .padding(12)
        case .systemMedium:
            HStack(spacing: 18) {
                grid()
                VStack(alignment: .leading, spacing: 2) {
                    WidgetHeader(title: tr("\(month)训练"), symbol: "calendar")
                    Spacer(minLength: 0)
                    WidgetStat(value: tr("\(summary.count) 天"), label: tr("训练天数"))
                    WidgetStat(value: entry.snapshot.volumeText(summary.volumeKg), label: tr("总容量"))
                    WidgetStat(value: tr("\(WidgetSnapshot.compact(Double(summary.minutes))) 分钟"), label: tr("总时长"))
                }
                .frame(width: 104, alignment: .leading)
            }
            .padding(14)
        default:
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    WidgetHeader(title: MonthText.year(calendar.component(.year, from: entry.date), calendar.component(.month, from: entry.date)), symbol: "calendar")
                    Spacer()
                }
                HStack(spacing: 12) {
                    WidgetStat(value: tr("\(summary.count) 天"), label: tr("训练天数")).frame(maxWidth: .infinity, alignment: .leading)
                    WidgetStat(value: entry.snapshot.volumeText(summary.volumeKg), label: tr("总容量")).frame(maxWidth: .infinity, alignment: .leading)
                    WidgetStat(value: tr("\(WidgetSnapshot.compact(Double(summary.minutes))) 分钟"), label: tr("总时长")).frame(maxWidth: .infinity, alignment: .leading)
                }
                grid(showsTitles: true)
            }
            .padding(16)
        }
    }

    private func grid(showsTitles: Bool = false) -> some View {
        MonthGrid(snapshot: entry.snapshot, date: entry.date, calendar: calendar, showsTitles: showsTitles)
    }
}

/// 月历。格子大小按可用空间平分，4–6 行都能放下。
private struct MonthGrid: View {
    @Environment(\.widgetRenderingMode) private var mode
    let snapshot: WidgetSnapshot
    let date: Date
    let calendar: Calendar
    let showsTitles: Bool

    var body: some View {
        let cells = WidgetSnapshot.monthCells(containing: date, calendar: calendar)
        let rows = max(1, cells.count / 7)
        let trained = Dictionary(snapshot.days.map { (calendar.startOfDay(for: $0.date), $0) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(Array(WeekdayText.letters(firstWeekday: calendar.firstWeekday).enumerated()), id: \.offset) {
                    Text($0.element).font(.system(size: 9)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            GeometryReader { geo in
                let size = CGSize(width: geo.size.width / 7, height: geo.size.height / CGFloat(rows))
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                let day = cells[row * 7 + column]
                                cell(day, trained: day.flatMap { trained[$0] }, size: size).frame(width: size.width, height: size.height)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(cells.compactMap { $0 }.filter { trained[$0] != nil }))
    }

    @ViewBuilder
    private func cell(_ day: Date?, trained: WidgetSnapshot.Day?, size: CGSize) -> some View {
        if let day {
            let isToday = calendar.isDate(day, inSameDayAs: date)
            let diameter = min(size.width, showsTitles ? size.height - 14 : size.height, 28) - 1
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: max(7, diameter * 0.56), weight: trained != nil || isToday ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(trained != nil && mode == .fullColor ? Color.onTrained : day > date ? .secondary : .primary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: diameter, height: diameter)
                    .background {
                        // 着色模式只保留透明度，实心圆会盖住数字，所以调淡
                        if trained != nil { RoundedRectangle(cornerRadius: diameter * 0.3).fill(Color.trained.opacity(mode == .fullColor ? 1 : 0.35)).widgetAccentable() }
                    }
                    .overlay { if isToday { RoundedRectangle(cornerRadius: diameter * 0.3).strokeBorder(.primary, lineWidth: 1.5) } }
                if showsTitles {
                    // 一天多次训练时只写第一次的名字
                    Text(trained?.title.components(separatedBy: WidgetSnapshot.titleSeparator).first ?? "")
                        .font(.system(size: 9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: size.width - 3, height: 12)
                }
            }
        } else {
            Color.clear  // 占住空格，否则首尾两行会居中错位
        }
    }

    private func accessibilityText(_ days: [Date]) -> String {
        let month = MonthText.short(calendar.component(.month, from: date))
        guard !days.isEmpty else { return tr("\(month)还没有训练") }
        return tr("\(month)训练了 \(days.count) 天：") + days.map { tr("\(calendar.component(.day, from: $0)) 日") }.joined(separator: tr("、"))
    }
}
