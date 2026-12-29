import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// 锁屏和灵动岛：休息倒计时 / 正计时，或本次训练已用时间
struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            let _ = AppLanguage.reload()
            RestLockScreenView(context: context)
                .widgetURL(URL(string: "gymgang://workout"))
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
                    TrainingStatus(context: context)
                }
            } compactLeading: {
                if context.state.voice?.phase == .listening {
                    Image(systemName: "waveform").foregroundStyle(Color.brand).accessibilityLabel(tr("正在听…"))
                } else {
                    Image(systemName: status.symbol).foregroundStyle(Color.brand).accessibilityLabel(status.title)
                }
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
            .widgetURL(URL(string: "gymgang://workout"))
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

/// 休息状态和语音记组，锁屏和展开的灵动岛共用
struct TrainingStatus: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        if let voice = context.state.voice, voice.phase != .logged, voice.phase != .answer {
            VoiceStatusRow(voice: voice)
        } else {
            HStack(spacing: 10) {
                RestStatusRow(context: context)
                if let voice = context.state.voice, voice.phase == .logged { UndoButton(until: voice.until) } else { VoiceButton(command: .record, prominent: true) }
            }
        }
    }
}

/// 正在听、没听懂、要再问一句
private struct VoiceStatusRow: View {
    let voice: RestActivityAttributes.Voice
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Color.brand).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.text.isEmpty ? tr("正在听…") : voice.text).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            VoiceButton(command: .cancel)
            VoiceButton(command: voice.phase == .listening ? .finish : .record, prominent: true)
        }
        // 和休息状态一样高，切换时卡片不跳
        .frame(minHeight: 56)
    }
    private var symbol: String {
        switch voice.phase {
        case .listening: "waveform"
        case .question: "questionmark.circle.fill"
        case .confirm: "calendar.badge.clock"
        default: "exclamationmark.circle.fill"
        }
    }
    private var hint: String {
        switch voice.phase {
        case .question: tr("点麦克风回答")
        case .confirm: tr("改长期计划：点卡片打开 App 确认")
        default: VoiceExample.text
        }
    }
}

/// 手机锁着时，系统要先认出面容或指纹才会执行按钮
private struct VoiceButton: View {
    let command: VoiceCommand
    var prominent = false
    var body: some View {
        Group {
            if command == .record {
                Button(intent: RecordSetIntent()) { label }
            } else {
                Button(intent: VoiceActionIntent(command)) { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
    private var label: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(prominent ? Color.onBrand : Color.primary)
            .frame(width: 44, height: 44)
            .background(prominent ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.quaternary), in: .circle)
    }
    private var symbol: String {
        switch command {
        case .record: "mic.fill"
        case .finish: "checkmark"
        case .cancel: "xmark"
        case .undo: "arrow.uturn.backward"
        }
    }
    private var title: String {
        switch command {
        case .record: tr("说一组")
        case .finish: tr("说完了")
        case .cancel: tr("取消")
        case .undo: tr("撤销")
        }
    }
}

/// 做好之后的几秒里代替麦克风，圆圈走完就收起
private struct UndoButton: View {
    let until: Date?
    var body: some View {
        Button(intent: VoiceActionIntent(.undo)) {
            HStack(spacing: 6) {
                if let until, until > .now {
                    ProgressView(timerInterval: .now...until, countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                        .progressViewStyle(.circular)
                        .tint(Color.onBrand)
                        .frame(width: 18, height: 18)
                }
                Text(tr("撤销")).font(.subheadline.weight(.semibold)).fixedSize()
            }
            .foregroundStyle(Color.onBrand)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color.brand, in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("撤销"))
    }
}

/// 控制中心、锁屏底部和操作按钮里的「说一组」
struct RecordSetControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "RecordSet") {
            ControlWidgetButton(action: RecordSetIntent()) {
                Label { Text(LocalizedStringResource("说一组")) } icon: { Image(systemName: "mic.fill") }
            }
        }
        .displayName(LocalizedStringResource("说一组"))
        .description(LocalizedStringResource("说出重量和次数，先填好正要做的那一组；说「做完了」就打勾。"))
    }
}

/// 动作名 + 大号时间 + 进度条
struct RestStatusRow: View {
    let context: ActivityViewContext<RestActivityAttributes>
    var body: some View {
        let status = RestStatus(context)
        VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let logged = context.state.voice {
                        Text(logged.exercise.flatMap { $0.isEmpty ? nil : $0 } ?? context.attributes.workoutName).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                        HStack(spacing: 4) {
                            if logged.isFilled == true { Image(systemName: "pencil").foregroundStyle(Color.brand).accessibilityHidden(true) } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.done).accessibilityLabel(tr("完成")) }
                            Text(logged.text).lineLimit(2).minimumScaleFactor(0.6)
                        }
                        .font(.subheadline.weight(.semibold))
                    } else {
                        Text(headline(status)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    if context.state.voice == nil, !context.state.detail.isEmpty {
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                RestTimeText(status: status)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .frame(maxWidth: 96, alignment: .trailing)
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
            TrainingStatus(context: context)
        }
        .padding()
        .environment(\.locale, .app)
    }
}
