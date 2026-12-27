import SwiftUI
import WidgetKit

@main
struct GymGangWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeekWidget()
        FastingWidget()
        IconWidget()
    }
}

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: WatchGlance
}

/// 数据由手表 App 收到后主动刷新；这里只安排跨天和断食达标这两个会自己变化的时刻
struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry {
        AppLanguage.reload()
        return GlanceEntry(date: .now, glance: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        AppLanguage.reload()
        completion(GlanceEntry(date: .now, glance: context.isPreview ? .sample : .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        AppLanguage.reload()
        let now = Date(), glance = WatchGlance.load(), calendar = WatchWire.calendar
        let today = calendar.startOfDay(for: now)
        var dates = [now] + (1...3).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        if let end = glance.fasting?.end, end > now { dates.append(end) }
        completion(Timeline(entries: dates.sorted().map { GlanceEntry(date: $0, glance: glance) }, policy: .atEnd))
    }
}

private extension WatchGlance {
    /// 选表盘组件时的预览
    static var sample: WatchGlance {
        let calendar = WatchWire.calendar
        let monday = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        let days = [0, 1, 3].compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
        return WatchGlance(trained: days.map { WatchDay(date: $0, minutes: 55) }, fasting: WatchFasting(start: .now.addingTimeInterval(-10 * 3600), targetHours: 16))
    }
}

/// 仅图标，点按打开 App
struct IconWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "icon", provider: GlanceProvider()) { _ in IconView().containerBackground(.clear, for: .widget) }
            .configurationDisplayName("GymGang")
            .description("点按打开 GymGang。")
            .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

private struct IconView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "dumbbell.fill").font(.title3.weight(.semibold)).widgetAccentable()
        }
        .accessibilityElement()
        .accessibilityLabel(tr("打开 GymGang"))
    }
}
