import SwiftUI
import WidgetKit

@main
struct GymGangWidgetBundle: WidgetBundle {
    var body: some Widget {
        CalendarWidget()
        WeekWidget()
        TodayPlanWidget()
        RestLiveActivity()
        RecordSetControl()
    }
}

struct SnapshotEntry: TimelineEntry { let date: Date; let snapshot: WidgetSnapshot }

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        AppLanguage.reload()
        return SnapshotEntry(date: .now, snapshot: .preview)
    }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        AppLanguage.reload()
        completion(SnapshotEntry(date: .now, snapshot: .forGallery(context.isPreview)))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        AppLanguage.reload()
        let snapshot = WidgetSnapshot.load()
        completion(Timeline(entries: snapshot.refreshDates().map { SnapshotEntry(date: $0, snapshot: snapshot) }, policy: .atEnd))
    }
}

extension WidgetSnapshot {
    /// 现在、之后三天的零点。App 有新数据时会主动刷新，这里只管日期变化。
    func refreshDates(now: Date = .now) -> [Date] {
        let today = Calendar.widget.startOfDay(for: now)
        let midnights = (1...3).compactMap { Calendar.widget.date(byAdding: .day, value: $0, to: today) }
        return [now] + midnights
    }

    /// 在「添加小组件」列表里，还没有记录的用户看到的是示例；已添加的小组件只显示真实数据
    static func forGallery(_ isPreview: Bool) -> WidgetSnapshot {
        let real = load()
        return isPreview && real.days.isEmpty ? preview : real
    }

    static var preview: WidgetSnapshot {
        let calendar = Calendar.widget, today = calendar.startOfDay(for: .now)
        var s = WidgetSnapshot()
        s.days = (0..<24).reversed().map { n in
            Day(date: calendar.date(byAdding: .day, value: -n * 2, to: today) ?? today, volumeKg: 6200 + Double(n % 5) * 640, title: [tr("推日"), tr("拉日"), tr("腿日")][n % 3], minutes: 55 + n % 4 * 5)
        }
        s.plans = [Plan(date: today, title: tr("推日"), items: [.init(name: tr("杠铃卧推"), sets: 4), .init(name: tr("上斜哑铃卧推"), sets: 3), .init(name: tr("哑铃侧平举"), sets: 4)])]
        return s
    }
}

extension Calendar {
    static var widget: Calendar { widget(firstWeekday: 2) }
    static func widget(firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = .app
        c.firstWeekday = firstWeekday
        return c
    }
}

// MARK: - 共用零件

extension View {
    /// 所有主屏和锁屏小组件的外壳。link 告诉 App 点开后该去哪一页。
    func widgetShell(_ link: String) -> some View {
        environment(\.locale, .app)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .widgetURL(URL(string: "gymgang://\(link)"))
            .containerBackground(.background, for: .widget)
    }
}

struct WidgetHeader: View {
    let title: String
    let symbol: String
    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.link)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .widgetAccentable()
    }
}

/// 数值 + 说明，左对齐
struct WidgetStat: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
