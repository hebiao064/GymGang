import SwiftUI

/// 首页上的恢复摘要，点进去看全部
struct StatsRecoveryCard: View {
    let items: [MuscleRecovery]

    var body: some View {
        let tired = items.filter { $0.progress < 1 }
        NavigationLink { StatsRecoveryView(items: items) } label: {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(tr("肌群恢复")) {
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                if tired.isEmpty {
                    Label(tr("所有肌群都已恢复"), systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(tired.prefix(3)) { RecoveryRow(item: $0, showsDetail: false) }
                    Text(tired.count > 3 ? tr("还有 \(tired.count - 3) 个肌群在恢复中") : tr("其他肌群已恢复")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct StatsRecoveryView: View {
    let items: [MuscleRecovery]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 8) {
                    MuscleMapView(intensity: Dictionary(uniqueKeysWithValues: items.map { ($0.muscle, 1 - $0.progress) }))
                        .frame(maxWidth: .infinity)
                        .frame(height: 280)
                    Text(tr("颜色越深，恢复得越少")).font(.caption).foregroundStyle(.secondary)
                }
                .card()
                VStack(spacing: 16) {
                    ForEach(items) { RecoveryRow(item: $0, showsDetail: true) }
                }
                .card()
                Text(tr("仅为估算。一次训练后需要 24 小时，每个有效组再加 4 小时，最多 96 小时，期间按时间均匀恢复；多次训练叠加时，以恢复最慢的一次为准。睡眠、饮食和训练强度没有计入，请结合自己的感受安排训练。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle(tr("肌群恢复"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RecoveryRow: View {
    let item: MuscleRecovery
    let showsDetail: Bool

    /// 没到时间就不显示 100%
    private var percent: Int { item.progress >= 1 ? 100 : min(99, Int(item.progress * 100)) }

    private var detail: String {
        guard let last = item.lastTrained else { return tr("还没练过") }
        let base = tr("\(StatsFormat.ago(last))练了 \(StatsFormat.sets(item.lastSets)) 组")
        return item.readyAt.map { tr("\(base)，约\(StatsFormat.moment($0))恢复") } ?? base
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.muscle.title).font(.subheadline.weight(.medium))
                Spacer()
                Text(percent == 100 ? tr("已恢复") : "\(percent)%").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, item.progress)))
            if showsDetail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("\(item.muscle.title)，恢复 \(percent)%") + (showsDetail ? tr("，\(detail)") : ""))
    }
}
