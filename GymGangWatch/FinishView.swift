import SwiftUI

/// 完成页：核对数据，保存或放弃
struct FinishView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(HealthSession.self) private var health
    let workout: WatchWorkout
    /// 忘了结束时，可以按最后一组的时间结束
    var forgottenEnd: Date?
    let save: (Date) -> Void
    /// 为空表示不能再继续（间歇计时已走完）
    var resume: (() -> Void)?
    let discard: () -> Void
    @State private var openedAt = Date()
    @State private var usesForgottenEnd = true
    @State private var confirmDiscard = false

    private var end: Date { workout.endedAt ?? (usesForgottenEnd ? forgottenEnd : nil) ?? openedAt }

    var body: some View {
        let pending = workout.allSets.count - workout.doneSets.count
        List {
            Section {
                row(tr("时长"), clockText(end.timeIntervalSince(workout.startedAt)))
                if !workout.entries.isEmpty {
                    row(tr("组数"), tr("\(workout.doneSets.count) 组"))
                    row(tr("容量"), store.unit.volume(workout.volumeKg))
                }
                row(tr("热量"), health.calories > 0 ? tr("\(Int(health.calories.rounded())) 千卡") : "—")
                row(tr("平均心率"), health.averageHeartRate > 0 ? tr("\(Int(health.averageHeartRate.rounded())) 次/分") : "—")
            } footer: {
                if pending > 0 { Text(tr("还有 \(pending) 组没做，不会保存。")) }
            }
            if let forgottenEnd, workout.endedAt == nil {
                Toggle(tr("按最后一组的时间 \(clockText(forgottenEnd)) 结束"), isOn: $usesForgottenEnd).font(.footnote)
            }
            Section {
                Button { save(end) } label: {
                    Text(workout.isFromPhone ? tr("结束并保存到手机") : tr("保存")).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(Color.onBrand)
                .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(Color.brand))
                if let resume { Button(tr("继续训练"), action: resume).frame(maxWidth: .infinity, minHeight: 36) }
                if !workout.isFromPhone { Button(tr("放弃"), role: .destructive) { confirmDiscard = true }.frame(maxWidth: .infinity, minHeight: 36) }
            }
        }
        .navigationTitle(workout.displayName)
        .confirmationDialog(tr("放弃这次训练？"), isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button(tr("放弃，不保存"), role: .destructive, action: discard)
            Button(tr("取消"), role: .cancel) {}
        } message: { Text(tr("记录会被删除，无法恢复。")) }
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
