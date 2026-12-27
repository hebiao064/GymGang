import SwiftUI
import WidgetKit

@main
struct GymGangWidgetBundle: WidgetBundle {
    var body: some Widget {
        CalendarWidget()
        WeekWidget()
        TodayPlanWidget()
        DietWidget()
        FastingWidget()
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
    /// 现在、断食达标时刻、之后三天的零点。App 有新数据时会主动刷新，这里只管日期变化。
    func refreshDates(now: Date = .now) -> [Date] {
        let today = Calendar.widget.startOfDay(for: now)
        let midnights = (1...3).compactMap { Calendar.widget.date(byAdding: .day, value: $0, to: today) }
        return ([now] + midnights + [fastingEnd].compactMap { $0 }.filter { $0 > now }).sorted()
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
        s.dietDate = today
        (s.kcalEaten, s.kcalGoal, s.protein, s.proteinGoal) = (1460, 2200, 96, 140)
        (s.carbs, s.carbsGoal, s.fat, s.fatGoal, s.waterMl, s.waterGoalMl) = (170, 260, 42, 65, 1200, 2000)
        s.fastingStart = Date.now.addingTimeInterval(-9 * 3600)
        s.fastingTargetHours = 16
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

extension Color {
    /// 与 App 的强调色一致；小组件是独立的包，需要自己带一份
    static let brand = Color("AccentColor")
}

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
            .foregroundStyle(Color.brand)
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

/// 带文字的进度条；没设目标时只显示数值
struct WidgetBar: View {
    let title: String
    let value: Double
    let goal: Double
    let unit: String
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(goal > 0 ? "\(WidgetSnapshot.compact(value)) / \(WidgetSnapshot.compact(goal)) \(unit)" : "\(WidgetSnapshot.compact(value)) \(unit)")
                    .fontWeight(.semibold)
                    .monospacedDigit()
            }
            .font(.caption2)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            if goal > 0 {
                GeometryReader { geo in
                    Capsule().fill(Color.brand.opacity(0.2))
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.brand).frame(width: geo.size.width * min(1, max(0, value / goal))).widgetAccentable()
                        }
                }
                .frame(height: 5)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
