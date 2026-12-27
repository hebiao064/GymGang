import ActivityKit
import SwiftUI
import WidgetKit

/// 锁屏和灵动岛：休息倒计时 / 正计时，或本次训练已用时间
struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            let _ = AppLanguage.reload()
            RestLockScreenView(context: context)
                .widgetURL(URL(string: "liftlog://workout"))
        } dynamicIsland: { context in
            AppLanguage.reload()
            let status = RestStatus(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.workoutName, systemImage: "dumbbell.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(status.title).font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RestStatusRow(context: context)
                }
            } compactLeading: {
                Image(systemName: status.symbol).foregroundStyle(Color.brand).accessibilityLabel(status.title)
            } compactTrailing: {
                // 系统计时文字会占满可用宽度，需要限宽
                RestTimeText(status: status).font(.body.weight(.semibold)).frame(maxWidth: 52)
            } minimal: {
                switch status {
                case .countdown(let range):
                    ProgressView(timerInterval: range, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.circular)
                        .tint(.brand)
                default:
                    Image(systemName: status.symbol).foregroundStyle(Color.brand).accessibilityLabel(status.title)
                }
            }
            .widgetURL(URL(string: "liftlog://workout"))
            .keylineTint(.brand)
        }
    }
}

enum RestStatus {
    case countdown(ClosedRange<Date>)
    /// 倒计时到点，但 App 还没回到前台更新状态
    case over
    case countUp(Date)
    /// 正在做组，显示训练已用时间
    case training(Date)

    init(_ context: ActivityViewContext<RestActivityAttributes>) {
        let state = context.state
        if let range = state.countdown {
            self = context.isStale || range.upperBound <= .now ? .over : .countdown(range)
        } else if let start = state.restStart {
            self = .countUp(start)
        } else {
            self = .training(context.attributes.startedAt)
        }
    }
    var title: String {
        switch self {
        case .countdown: tr("休息中")
        case .over: tr("休息结束")
        case .countUp: tr("已休息")
        case .training: tr("训练中")
        }
    }
    var symbol: String {
        switch self {
        case .countdown, .countUp: "timer"
        case .over: "bell.fill"
        case .training: "dumbbell.fill"
        }
    }
}

struct RestTimeText: View {
    let status: RestStatus
    var body: some View {
        Group {
            switch status {
            case .countdown(let range): Text(timerInterval: range, countsDown: true)
            case .over: Text("0:00")
            case .countUp(let start), .training(let start): Text(start, style: .timer)
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// 动作名 + 大号时间 + 进度条，锁屏和展开的灵动岛共用
struct RestStatusRow: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        let status = RestStatus(context)
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline(status)).font(.headline).lineLimit(1)
                    if !context.state.detail.isEmpty {
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                RestTimeText(status: status)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .frame(maxWidth: 130, alignment: .trailing)
            }
            if case .countdown(let range) = status {
                ProgressView(timerInterval: range, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .tint(.brand)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func headline(_ status: RestStatus) -> String {
        if case .over = status { return tr("开始下一组") }
        if !context.state.exercise.isEmpty { return context.state.exercise }
        // 右上角已经写了「训练中」，这里不重复
        if case .training = status { return tr("已用时间") }
        return status.title
    }
}

private struct RestLockScreenView: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        let status = RestStatus(context)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(context.attributes.workoutName, systemImage: "dumbbell.fill").lineLimit(1)
                Spacer(minLength: 8)
                Text(status.title).fixedSize()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            RestStatusRow(context: context)
        }
        .padding()
        .environment(\.locale, .app)
    }
}
