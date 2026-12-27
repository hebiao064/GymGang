import SwiftUI
import WidgetKit

struct FastingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "fasting", provider: SnapshotProvider()) { FastingWidgetView(entry: $0).widgetShell("diet") }
            .configurationDisplayName("轻断食")
            .description("离断食目标还有多久。")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

private struct FastingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private enum Phase {
        case idle
        case running(ClosedRange<Date>)
        /// 已达标，从开始时刻继续正计时
        case reached(Date)
    }
    private var phase: Phase {
        guard let start = entry.snapshot.fastingStart, let end = entry.snapshot.fastingEnd else { return .idle }
        return entry.date < end && start < end ? .running(start...end) : .reached(start)
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        default: small
        }
    }

    @ViewBuilder
    private var circular: some View {
        switch phase {
        case .idle:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "fork.knife").font(.headline)
                    Text(tr("未断食")).font(.system(size: 10))
                }
            }
            .accessibilityElement(children: .combine)
        case .running(let range):
            ProgressView(timerInterval: range, countsDown: false) {
                Text(tr("断食"))
            } currentValueLabel: {
                Text(timerInterval: range, countsDown: true).font(.system(size: 12, weight: .semibold).monospacedDigit()).multilineTextAlignment(.center).minimumScaleFactor(0.6)
            }
            .progressViewStyle(.circular)
        case .reached:
            Gauge(value: 1) { Text(tr("断食")) } currentValueLabel: { Image(systemName: "checkmark") }
                .gaugeStyle(.accessoryCircularCapacity)
                .accessibilityLabel(tr("断食已达标"))
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch phase {
            case .idle:
                Label(tr("轻断食"), systemImage: "fork.knife").font(.headline).widgetAccentable()
                Text(tr("现在没有在断食")).font(.caption)
            case .running(let range):
                Label(tr("断食中"), systemImage: "fork.knife").font(.headline).widgetAccentable()
                Text(timerInterval: range, countsDown: true).font(.title3.weight(.semibold).monospacedDigit())
                ProgressView(timerInterval: range, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
            case .reached(let start):
                Label(tr("断食已达标"), systemImage: "checkmark.circle.fill").font(.headline).widgetAccentable()
                Text(start, style: .timer).font(.title3.weight(.semibold).monospacedDigit())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHeader(title: tr("轻断食"), symbol: "fork.knife")
            Spacer(minLength: 0)
            switch phase {
            case .idle:
                Text(tr("没有在断食")).font(.headline)
                Text(tr("点开开始一次")).font(.caption).foregroundStyle(.secondary)
            case .running(let range):
                Text(tr("还剩")).font(.caption).foregroundStyle(.secondary)
                timer(Text(timerInterval: range, countsDown: true))
                ProgressView(timerInterval: range, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .tint(.brand)
                    .widgetAccentable()
                Text(tr("\(clock(range.upperBound)) 达标 · 共 \(hours) 小时")).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            case .reached(let start):
                Label(tr("已达标"), systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold))
                timer(Text(start, style: .timer))
                Text(tr("目标 \(hours) 小时")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func timer(_ text: Text) -> some View {
        text.font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
    }

    private var hours: String { entry.snapshot.fastingTargetHours.formatted(.number.precision(.fractionLength(0...1)).locale(.app)) }

    private func clock(_ date: Date) -> String {
        let calendar = Calendar.widget
        let time = clockText(date)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: entry.date), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return time
        case 1: return tr("明天 \(time)")
        default: return "\(date.formatted(.dateTime.month().day().locale(.app))) \(time)"
        }
    }
}
