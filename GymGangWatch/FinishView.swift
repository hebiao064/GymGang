import SwiftUI

/// 完成页：「结束并分享」放最上面，不用滚动就能点到；「结束」只保存。
/// 只有点了才发：放着不管、退出 App 都不发。也不接双指互点手势，免得误发
struct FinishView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(HealthSession.self) private var health
    let workout: WatchWorkout
    /// 忘了结束时，可以按最后一组的时间结束
    var forgottenEnd: Date?
    /// 跟着手机练的，只能在手机上放弃
    var canDiscard = true
    /// 第二个值：发到哪里，点「结束」时为空
    let save: (Date, WatchShare?) -> Void
    /// 为空表示不能再继续（间歇计时已走完）
    var resume: (() -> Void)?
    let discard: () -> Void
    @State private var openedAt = Date()
    @State private var usesForgottenEnd = true
    @State private var confirmDiscard = false

    private var end: Date { workout.endedAt ?? (usesForgottenEnd ? forgottenEnd : nil) ?? openedAt }
    /// 手机没登录、还没同步过的，以及没有动作的间歇计时，只能保存
    private var share: WatchShare? { workout.doneSets.isEmpty ? nil : store.library.share }

    var body: some View {
        let done = workout.doneSets.count, pending = workout.allSets.count - done
        ScrollView {
            VStack(spacing: 6) {
                Text(summary).font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityLabel(tr("时长 \(clockText(end.timeIntervalSince(workout.startedAt)))，\(workout.doneSets.count) 组"))
                if let share {
                    VStack(spacing: 2) {
                        button(tr("结束并分享"), .main) { save(end, share) }
                        Text(share.explanation).font(.caption2).foregroundStyle(Color.ink2).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    button(tr("结束，只保存"), .quiet) { save(end, nil) }
                } else {
                    button(tr("结束", "finish"), .main) { save(end, nil) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if pending > 0 { Text(tr("还有 \(pending) 组没做，不会保存。")).foregroundStyle(Color.ink2) }
                    if let forgottenEnd, workout.endedAt == nil {
                        Toggle(tr("按最后一组的时间 \(clockText(forgottenEnd)) 结束"), isOn: $usesForgottenEnd).padding(.vertical, 4)
                    }
                    if !workout.entries.isEmpty { row(tr("容量"), store.unit.volume(workout.volumeKg)) }
                    if health.calories > 0 { row(tr("热量"), tr("\(Int(health.calories.rounded())) 千卡")) }
                    if health.averageHeartRate > 0 { row(tr("平均心率"), tr("\(Int(health.averageHeartRate.rounded())) 次/分")) }
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                if let resume { button(tr("继续训练"), .quiet, resume) }
                // 离上面几个远一点，不容易点错
                if canDiscard { button(tr("放弃"), .danger) { confirmDiscard = true }.padding(.top, 14) }
            }
        }
        .navigationTitle(workout.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(done > 0 ? tr("做完的 \(done) 组会删掉") : tr("放弃这次训练？"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(tr("结束并保存")) { save(end, nil) }
            Button(tr("放弃，不保存"), role: .destructive, action: discard)
            Button(tr("取消"), role: .cancel) {}
        } message: { Text(done > 0 ? tr("放弃了的，7 天内能在首页最下面找回。") : tr("记录会被删除，无法恢复。")) }
    }

    private var summary: String {
        let time = clockText(end.timeIntervalSince(workout.startedAt))
        return workout.entries.isEmpty ? time : "\(time) · \(tr("\(workout.doneSets.count) 组"))"
    }

    private enum Style { case main, quiet, danger }
    private func button(_ title: String, _ style: Style, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title)
                .font(style == .main ? .headline : .footnote.weight(.semibold))
                .foregroundStyle(style == .main ? Color.onBrand : style == .danger ? .red : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: style == .main ? 48 : 36)
                .background(style == .main ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.quaternary), in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}
