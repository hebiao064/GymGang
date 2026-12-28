import Charts
import SwiftUI
import WidgetKit

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "week", provider: SnapshotProvider()) { WeekWidgetView(entry: $0).widgetShell("stats") }
            .configurationDisplayName("本周训练")
            .description("本周练了几天、做了多少容量。")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

private struct WeekWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private struct Slot: Identifiable {
        let id: Int
        let symbol: String
        let date: Date
        let day: WidgetSnapshot.Day?
    }
    private var calendar: Calendar { .widget }
    private var summary: WidgetSnapshot.Summary { entry.snapshot.summary(.weekOfYear, containing: entry.date, calendar: calendar) }
    private var slots: [Slot] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: entry.date)?.start else { return [] }
        return WeekdayText.letters(firstWeekday: calendar.firstWeekday).enumerated().compactMap { i, symbol in
            calendar.date(byAdding: .day, value: i, to: start).map { Slot(id: i, symbol: symbol, date: $0, day: entry.snapshot.day(on: $0, calendar: calendar)) }
        }
    }

    var body: some View {
        let summary = summary
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(summary.count), in: 0...7) {
                Text(tr("本周"))
            } currentValueLabel: {
                VStack(spacing: -2) {
                    Text("\(summary.count)").font(.title2.bold().monospacedDigit())
                    Text(tr("本周")).font(.system(size: 9))
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(tr("本周训练 \(summary.count) 天"))
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("本周训练 \(summary.count) 天")).font(.headline).widgetAccentable()
                HStack(spacing: 5) { ForEach(slots) { dot($0, size: 14) } }
                Text(detail(summary)).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        case .systemMedium:
            HStack(spacing: 18) {
                overview(summary).frame(width: 118, alignment: .leading)
                chart(summary)
            }
        default:
            overview(summary)
        }
    }

    private func detail(_ summary: WidgetSnapshot.Summary) -> String {
        if summary.count == 0 { return tr("这周还没开始") }
        return summary.volumeKg > 0 ? entry.snapshot.volumeText(summary.volumeKg) : tr("\(WidgetSnapshot.compact(Double(summary.minutes))) 分钟")
    }

    private func overview(_ summary: WidgetSnapshot.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: tr("本周训练"), symbol: "dumbbell.fill")
            Spacer(minLength: 4)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(summary.count)").font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                Text(tr("天", summary.count == 1 ? "one" : "")).font(.headline).foregroundStyle(.secondary)
            }
            Text(detail(summary)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                ForEach(slots) { slot in
                    dot(slot, size: 15)
                    if slot.id < 6 { Spacer(minLength: 0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// 练过的日子是实心圆加对勾，没练的显示星期
    private func dot(_ slot: Slot, size: CGFloat) -> some View {
        let isToday = calendar.isDate(slot.date, inSameDayAs: entry.date)
        return ZStack {
            if slot.day != nil {
                Image(systemName: "checkmark.circle.fill").resizable().scaledToFit().foregroundStyle(Color.trained).widgetAccentable()
            } else {
                Circle().strokeBorder(isToday ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), lineWidth: 1)
                Text(slot.symbol).font(.system(size: size * 0.56)).foregroundStyle(isToday ? .primary : .secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(WeekdayText.short(calendar.component(.weekday, from: slot.date)) + (slot.day == nil ? "" : tr("，已训练")))
    }

    /// 一般看容量；本周只有有氧、没有容量时改看时长
    @ViewBuilder
    private func chart(_ summary: WidgetSnapshot.Summary) -> some View {
        let byVolume = summary.volumeKg > 0
        let slots = slots
        if summary.count == 0 {
            Text(tr("练完第一次，这里会显示每天的训练量")).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(byVolume ? tr("每日容量（\(entry.snapshot.unitLabel)）") : tr("每日时长（分钟）")).font(.caption2).foregroundStyle(.secondary)
                Chart(slots) { slot in
                    // 英文的星期字母有重复，用序号区分
                    BarMark(x: .value(tr("星期"), String(slot.id)),
                            y: .value(tr("数值"), byVolume ? entry.snapshot.volumeValue(slot.day?.volumeKg ?? 0) : Double(slot.day?.minutes ?? 0)),
                            width: .fixed(14))
                        .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
                        .foregroundStyle(Color.link)
                }
                .chartXScale(domain: slots.map { String($0.id) })
                .chartXAxis { AxisMarks { mark in AxisValueLabel { if let i = mark.as(String.self).flatMap(Int.init), slots.indices.contains(i) { Text(slots[i].symbol).font(.caption2) } } } }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisValueLabel { if let v = value.as(Double.self) { Text(WidgetSnapshot.compact(v)).font(.caption2) } }
                    }
                }
                .widgetAccentable()
            }
        }
    }
}
