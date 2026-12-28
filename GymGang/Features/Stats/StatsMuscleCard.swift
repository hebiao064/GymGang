import Charts
import SwiftUI

/// 肌群分布：肌群图 + 每周平均有效组数
struct StatsMuscleCard: View {
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .subheadline) private var valueWidth: CGFloat = 44
    let report: StatsReport

    var body: some View {
        let muscles = report.muscles
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                SectionTitle(tr("肌群分布"))
                Text(tr("平均每周有效组数")).font(.caption).foregroundStyle(.secondary)
            }
            if muscles.isEmpty {
                Text(tr("这段时间没有力量训练记录")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                MuscleMapView(intensity: intensity)
                    .frame(maxWidth: .infinity)
                    .frame(height: 240)
                bars(muscles)
                if !untrained.isEmpty {
                    Text(tr("没练到：\(untrained.map(\.title).joined(separator: tr("、")))")).font(.subheadline).foregroundStyle(.secondary)
                }
                Text(tr("主要肌群每组计 1 组，辅助肌群计 0.5 组，不含热身组。灰色区域是常用的参考区间：每周 10–20 组。点肌群查看贡献最多的动作。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private var untrained: [Muscle] {
        let trained = Set(report.muscles.map(\.muscle))
        return StatsReport.bodyMuscles.filter { !trained.contains($0) }
    }

    /// 每周 20 组为最深
    private var intensity: [Muscle: Double] {
        Dictionary(uniqueKeysWithValues: report.muscles.filter { $0.muscle != .fullBody }.map { ($0.muscle, min(1, $0.weekly / StatsReport.weeklyTarget.upperBound)) })
    }

    /// 每行是一个独立可点的条，各行共用同一个横轴范围，参考区间上下连成一片
    private func bars(_ muscles: [StatsReport.MuscleLoad]) -> some View {
        let top = max(24, (muscles.first?.weekly ?? 0) * 1.05)
        return VStack(spacing: 0) {
            ForEach(muscles) { item in
                NavigationLink { StatsMuscleView(report: report, load: item) } label: {
                    HStack(spacing: 8) {
                        Text(item.muscle.title).font(.subheadline).lineLimit(1).frame(width: labelWidth, alignment: .leading)
                        bar(item, top: top)
                        Text(StatsFormat.sets(item.weekly))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: valueWidth, alignment: .trailing)
                        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .accessibilityElement()
                    .accessibilityLabel(accessibilityText(item))
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("查看贡献最多的动作"))
            }
        }
    }

    private func accessibilityText(_ item: StatsReport.MuscleLoad) -> String {
        let base = tr("\(item.muscle.title)，平均每周 \(StatsFormat.sets(item.weekly)) 组")
        return item.muscle == .fullBody ? base : tr("\(base)，\(StatsMuscleView.assessment(item.weekly))")
    }

    private func bar(_ item: StatsReport.MuscleLoad, top: Double) -> some View {
        Chart {
            RectangleMark(xStart: .value(tr("参考下限"), StatsReport.weeklyTarget.lowerBound), xEnd: .value(tr("参考上限"), StatsReport.weeklyTarget.upperBound))
                .foregroundStyle(Color(.tertiarySystemFill))
            BarMark(x: .value(tr("组数"), item.weekly), y: .value(tr("肌群"), item.muscle.title), height: .fixed(16))
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(Color.accentColor)
        }
        .chartXScale(domain: 0...top)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 44)
        .allowsHitTesting(false)
    }
}

/// 某个肌群由哪些动作练到
struct StatsMuscleView: View {
    let report: StatsReport
    let load: StatsReport.MuscleLoad

    static func assessment(_ weekly: Double) -> String {
        let target = StatsReport.weeklyTarget
        if weekly < target.lowerBound { return tr("低于参考区间") }
        return weekly > target.upperBound ? tr("高于参考区间") : tr("在参考区间内")
    }

    var body: some View {
        let primary = load.contributions.filter(\.isPrimary).reduce(0) { $0 + $1.sets }
        PageList {
            Section {
                HStack {
                    StatTile(value: StatsFormat.sets(load.weekly), label: tr("每周平均组数"))
                    StatTile(value: StatsFormat.sets(primary), label: tr("主要训练"))
                    StatTile(value: StatsFormat.sets(load.sets - primary), label: tr("辅助带到"))
                }
                .padding(.vertical, 4)
            } footer: {
                Text(load.muscle == .fullBody
                    ? tr("全身动作按主要肌群单独计组，不套用参考区间。")
                    : tr("\(Self.assessment(load.weekly))（每周 10–20 组）。参考区间因人而异，新手和减脂期可以更少。"))
            }
            Section(tr("贡献最多的动作")) {
                ForEach(load.contributions) { item in
                    StatsExerciseLink(id: UUID(uuidString: item.exercise)) { row(item) }
                }
            }
        }
        .navigationTitle(load.muscle.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ item: StatsReport.Contribution) -> some View {
        let share = load.sets > 0 ? item.sets / load.sets : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).lineLimit(2)
                if !item.isPrimary {
                    Text(tr("辅助")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(tr("\(StatsFormat.sets(item.sets)) 组")).monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, share)))
        }
        .padding(.vertical, 4)
        .accessibilityElement()
        .accessibilityLabel(tr("\(item.name)，\(item.isPrimary ? tr("主要") : tr("辅助"))，\(StatsFormat.sets(item.sets)) 组，占 \(Int((share * 100).rounded()))%"))
    }
}
