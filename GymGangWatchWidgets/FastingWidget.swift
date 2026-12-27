import SwiftUI
import WidgetKit

/// 轻断食倒计时；达标后从开始时刻继续正计时
struct FastingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "fasting", provider: GlanceProvider()) { FastingView(entry: $0).containerBackground(.clear, for: .widget) }
            .configurationDisplayName("轻断食")
            .description("离断食目标还有多久。")
            .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

private struct FastingView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    private var fasting: WatchFasting? { entry.glance.fasting }
    /// 还在倒计时的区间
    private var running: ClosedRange<Date>? {
        guard let fasting, entry.date < fasting.end, fasting.start < fasting.end else { return nil }
        return fasting.start...fasting.end
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryCorner: corner
        case .accessoryInline: inline
        default: rectangular
        }
    }

    @ViewBuilder private var circular: some View {
        if let running {
            ProgressView(timerInterval: running, countsDown: false) {
                Text(tr("断食"))
            } currentValueLabel: {
                countdown(running).font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .progressViewStyle(.circular)
            .widgetAccentable()
            .accessibilityLabel(tr("断食还剩"))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: fasting == nil ? "fork.knife" : "checkmark").font(.headline).widgetAccentable()
                    Text(fasting == nil ? tr("未断食") : tr("已达标")).font(.system(size: 9))
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var corner: some View {
        if let running {
            Image(systemName: "fork.knife").font(.title3).widgetAccentable().widgetLabel {
                ProgressView(timerInterval: running, countsDown: false) { Text(tr("断食")) } currentValueLabel: { countdown(running) }
            }
            .accessibilityLabel(tr("断食中"))
        } else {
            Image(systemName: fasting == nil ? "fork.knife" : "checkmark").font(.title3).widgetAccentable()
                .widgetLabel(fasting == nil ? tr("未断食") : tr("断食已达标"))
        }
    }

    @ViewBuilder private var inline: some View {
        if let running {
            // 行内样式一次只能放一段文字
            Text("\(tr("断食还剩")) \(Text(timerInterval: running, countsDown: true))")
        } else {
            Text(fasting == nil ? tr("没有在断食") : tr("断食已达标"))
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let running {
                Label(tr("断食中"), systemImage: "fork.knife").font(.headline).widgetAccentable()
                countdown(running).font(.title3.weight(.semibold).monospacedDigit())
                ProgressView(timerInterval: running, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }).widgetAccentable()
            } else if let fasting {
                Label(tr("断食已达标"), systemImage: "checkmark.circle.fill").font(.headline).widgetAccentable()
                Text(fasting.start, style: .timer).font(.title3.weight(.semibold).monospacedDigit())
            } else {
                Label(tr("轻断食"), systemImage: "fork.knife").font(.headline).widgetAccentable()
                Text(tr("现在没有在断食")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func countdown(_ range: ClosedRange<Date>) -> some View {
        Text(timerInterval: range, countsDown: true).multilineTextAlignment(.center).minimumScaleFactor(0.6)
    }
}
