import SwiftUI
import WidgetKit

struct TodayPlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: SnapshotProvider()) { TodayPlanWidgetView(entry: $0).widgetShell("today") }
            .configurationDisplayName("今日计划")
            .description("今天该练什么。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct TodayPlanWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private var calendar: Calendar { .widget }
    private var plan: WidgetSnapshot.Plan? { entry.snapshot.plan(on: entry.date, calendar: calendar) }
    private var trained: WidgetSnapshot.Day? { entry.snapshot.day(on: entry.date, calendar: calendar) }

    var body: some View {
        if family == .systemMedium, let plan, !plan.items.isEmpty {
            HStack(alignment: .top, spacing: 16) {
                overview(showsItems: false).frame(width: 120, alignment: .leading)
                items(plan.items, limit: 5)
            }
        } else {
            overview(showsItems: true)
        }
    }

    private func overview(showsItems: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: tr("今日计划"), symbol: "bolt.fill")
            if let plan {
                Text(plan.title.isEmpty ? tr("训练日") : plan.title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                if showsItems, !plan.isDone { items(plan.items, limit: 3) }
                Spacer(minLength: 0)
                if plan.isDone {
                    status(tr("已完成"), "checkmark.circle.fill")
                } else if !showsItems {
                    status(tr("\(plan.items.count) 个动作"), "list.bullet")
                }
            } else if let trained {
                Text(tr("今天练过了")).font(.headline)
                Text(trained.title.replacingOccurrences(of: WidgetSnapshot.titleSeparator, with: tr("、"))).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
                status(tr("\(trained.minutes) 分钟"), "checkmark.circle.fill")
            } else if let next = entry.snapshot.nextPlan(after: entry.date, calendar: calendar) {
                Text(tr("今天休息")).font(.headline)
                Spacer(minLength: 0)
                Text(tr("下次 · \(dayText(next.date))")).font(.caption2).foregroundStyle(.secondary)
                Text(next.title.isEmpty ? tr("训练日") : next.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            } else {
                Text(tr("今天没有安排")).font(.headline).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(tr("点开选一个计划，或直接开始训练")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func status(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
    }

    private func items(_ items: [WidgetSnapshot.Plan.Item], limit: Int) -> some View {
        // 放不下时最后一行改成「还有 n 个」
        let shown = items.count > limit ? limit - 1 : items.count
        return VStack(alignment: .leading, spacing: family == .systemMedium ? 6 : 3) {
            ForEach(Array(items.prefix(shown).enumerated()), id: \.offset) { _, item in
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(tr("\(item.sets) 组")).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
            }
            if items.count > shown { Text(tr("还有 \(items.count - shown) 个动作")).foregroundStyle(.secondary) }
        }
        .font(family == .systemMedium ? .caption : .caption2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayText(_ date: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: entry.date), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 1: return tr("明天")
        case 2: return tr("后天")
        default: return date.formatted(.dateTime.month().day().locale(.app))
        }
    }
}
