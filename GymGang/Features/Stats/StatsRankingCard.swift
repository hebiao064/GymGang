import SwiftUI

/// 动作表现前 5 名
struct StatsRankingCard: View {
    @State private var ranking = StatsReport.Ranking.volume
    let data: StatsData
    let report: StatsReport

    var body: some View {
        let list = report.ranked(by: ranking)
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(tr("动作排行")) {
                NavigationLink(tr("查看全部")) { StatsRankingView(data: data, report: report, ranking: ranking) }
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
            .padding(.top, -8)
            Picker(tr("排行依据"), selection: $ranking) {
                ForEach(StatsReport.Ranking.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if list.isEmpty {
                Text(ranking.emptyText).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
            }
            VStack(spacing: 0) {
                ForEach(Array(list.prefix(5).enumerated()), id: \.element.id) { i, stat in
                    if i > 0 { Divider() }
                    StatsExerciseLink(id: data.exercises[stat.id]?.id) {
                        RankingRow(rank: i + 1, stat: stat, ranking: ranking)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card()
    }
}

struct StatsRankingView: View {
    @State private var search = ""
    let data: StatsData
    let report: StatsReport
    @State var ranking: StatsReport.Ranking

    var body: some View {
        let all = Array(report.ranked(by: ranking).enumerated())
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? all : all.filter {
            $0.element.name.localizedCaseInsensitiveContains(query) || ($0.element.muscle?.title.contains(query) ?? false)
        }
        PageList {
            Section {
                ForEach(shown, id: \.element.id) { i, stat in
                    StatsExerciseLink(id: data.exercises[stat.id]?.id) {
                        RankingRow(rank: i + 1, stat: stat, ranking: ranking)
                    }
                }
            } header: {
                Picker(tr("排行依据"), selection: $ranking) {
                    ForEach(StatsReport.Ranking.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            } footer: {
                if !shown.isEmpty { Text(footer) }
            }
        }
        .overlay {
            if shown.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView(tr("暂无排行"), systemImage: "list.number", description: Text(ranking.emptyText))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .searchable(text: $search, prompt: tr("搜索动作或肌群"))
        .navigationTitle(tr("动作排行"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var footer: String {
        let span = tr("统计区间 \(StatsFormat.fullSpan(report.period))。")
        return switch ranking {
        case .volume: span + tr("容量 = 重量 × 次数，不含热身组。")
        case .sessions: span + tr("同一次训练里重复的动作只算一次。")
        case .gain: span + tr("用区间内最高的估算 1RM 减去第一次训练的估算 1RM，按提升比例排序。")
        }
    }
}

private extension StatsReport.Ranking {
    var emptyText: String {
        self == .gain ? tr("同一动作练过两次以上，并且估算 1RM 有提升后会显示在这里") : tr("这段时间没有相关记录")
    }
}

private struct RankingRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let rank: Int
    let stat: StatsReport.ExerciseStat
    let ranking: StatsReport.Ranking

    private var value: String {
        switch ranking {
        case .volume: StatsFormat.volume(stat.volumeKg, unit)
        case .sessions: tr("\(stat.sessions) 次")
        case .gain: "+\(StatsFormat.weight(stat.gainKg ?? 0, unit))"
        }
    }
    private var detail: String {
        switch ranking {
        case .volume: tr("\(stat.sets) 组")
        case .sessions: tr("\(stat.sets) 组")
        case .gain: StatsFormat.change(stat.gainRatio ?? 0)
        }
    }

    var body: some View {
        // 超大字号时数值移到名称下面，避免名称被截断
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(rank <= 3 ? Color.accentColor : .secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minWidth: 24)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stat.name).lineLimit(large ? 3 : 2)
                    if let muscle = stat.muscle { Text(muscle.title).font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: large ? .leading : .trailing, spacing: 2) {
                    Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 52)
        .contentShape(.rect)
        .accessibilityElement()
        .accessibilityLabel(tr("第 \(rank) 名，\(stat.name)，\(value)，\(detail)"))
    }
}
