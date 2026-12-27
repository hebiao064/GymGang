import SwiftUI
import WidgetKit

/// 本周训练：天数、时长、每天一个点
struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "week", provider: GlanceProvider()) { WeekView(week: $0.glance.week(at: $0.date)).containerBackground(.clear, for: .widget) }
            .configurationDisplayName("本周训练")
            .description("这周练了几天、多长时间。")
            .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

private struct WeekView: View {
    @Environment(\.widgetFamily) private var family
    let week: WatchGlance.Week

    private var spoken: String { week.count == 0 ? tr("本周还没训练") : tr("本周练了 \(week.count) 天，共 \(week.timeText)") }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(week.count), in: 0...7) {
                Text(tr("本周"))
            } currentValueLabel: {
                Text("\(week.count)")
            } minimumValueLabel: {
                Text("")
            } maximumValueLabel: {
                Text(tr("天"))
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        case .accessoryCorner:
            Text(tr("\(week.count) 天"))
                .font(.title3.weight(.semibold))
                .minimumScaleFactor(0.6)
                .widgetAccentable()
                .widgetLabel { Gauge(value: Double(week.count), in: 0...7) { Text(tr("本周")) } }
                .accessibilityLabel(spoken)
        case .accessoryInline:
            Text(week.count == 0 ? tr("本周还没训练") : tr("本周 \(week.count) 天 · \(week.timeText)"))
        default:
            VStack(alignment: .leading, spacing: 3) {
                Label(tr("本周练了 \(week.count) 天"), systemImage: "dumbbell.fill").font(.headline).widgetAccentable().lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 3) { ForEach(0..<7, id: \.self, content: dot) }
                Text(week.count == 0 ? tr("这周还没开始") : week.timeText).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        }
    }

    /// 练过的日子是实心圆加对勾，没练的显示星期；今天描边加亮
    private func dot(_ i: Int) -> some View {
        ZStack {
            if week.days[i] {
                Image(systemName: "checkmark.circle.fill").resizable().scaledToFit().widgetAccentable()
            } else {
                Circle().strokeBorder(i == week.today ? AnyShapeStyle(.primary) : AnyShapeStyle(.quaternary), lineWidth: 1)
                Text(WeekdayText.letter(i + 2)).font(.system(size: 9)).foregroundStyle(i == week.today ? .primary : .secondary)
            }
        }
        .frame(maxWidth: 18, maxHeight: 18)
    }
}
