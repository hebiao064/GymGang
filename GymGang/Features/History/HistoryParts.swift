import SwiftData
import SwiftUI

// 历史模块内共用的界面零件

/// 「< 2026年6月 >」翻页条
struct HistoryPager: View {
    let title: String
    /// 读屏用，如「月」「年」
    let unit: String
    var canGoBack = true
    var canGoForward = true
    let shift: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", tr("上一\(unit)"), enabled: canGoBack) { shift(-1) }
            Text(title).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            arrow("chevron.right", tr("下一\(unit)"), enabled: canGoForward) { shift(1) }
        }
    }

    private func arrow(_ image: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// 次数、天数、时长、容量，以及和上一段时间的对比
struct HistoryTotalsGrid: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let totals: HistoryTotals
    let previous: HistoryTotals
    /// 如「上月同期」
    let previousName: String
    /// 天数已经在别处突出显示时，这一格改放组数
    var showsDays = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 16) {
                tile(tr("训练次数"), tr("\(totals.sessions) 次"), Double(totals.sessions), Double(previous.sessions), percent: false)
                if showsDays {
                    tile(tr("训练天数"), tr("\(totals.days) 天"), Double(totals.days), Double(previous.days), percent: false)
                } else {
                    tile(tr("完成组数"), tr("\(totals.sets) 组"), Double(totals.sets), Double(previous.sets), percent: true)
                }
                tile(tr("总时长"), HistoryText.hours(totals.duration), totals.duration, previous.duration, percent: true)
                tile(tr("总容量"), unit.volume(totals.volumeKg), totals.volumeKg, previous.volumeKg, percent: true)
            }
            Text(previous.sessions == 0 ? tr("\(previousName)没有训练记录") : tr("对比\(previousName)"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func tile(_ label: String, _ value: String, _ now: Double, _ before: Double, percent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.5)
            if let delta = HistoryText.delta(now, before, percent: percent) {
                Text(delta).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// 一次训练的列表行
struct HistoryRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let session: HistorySession
    /// 列表已按月分组时显示几号，否则显示几点
    var showsDate = false

    var body: some View {
        // 字很大时总重量放到下面，不和名字抢地方
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                if !session.lifts.isEmpty {
                    Text(session.lifts.map(\.name).joined(separator: tr("、"))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.volumeKg > 0 {
                Text(unit.volume(session.volumeKg)).font(.subheadline.weight(.semibold)).layoutPriority(1)
            }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var detail: String {
        [showsDate ? HistoryText.dayOfMonth(session.start) : HistoryText.time(session.start), HistoryText.hours(session.duration), tr("\(session.setCount) 组")].joined(separator: " · ")
    }
}

/// 按 id 打开训练详情。列表只持有值，不会碰到已删除的对象。
struct HistoryWorkoutPage: View {
    @Query private var found: [Workout]
    init(id: UUID) { _found = Query(filter: #Predicate<Workout> { $0.id == id }) }

    var body: some View {
        if let workout = found.first {
            WorkoutDetailView(workout: workout)
        } else {
            ContentUnavailableView(tr("这次训练已删除"), systemImage: "trash")
        }
    }
}

/// 按 id 打开计划里的一天，可以在那里调整或直接开始
struct HistoryPlanPage: View {
    @Query private var found: [ProgramDay]
    init(id: UUID) { _found = Query(filter: #Predicate<ProgramDay> { $0.id == id }) }

    var body: some View {
        if let day = found.first {
            ProgramDayView(day: day)
        } else {
            ContentUnavailableView(tr("这次计划已删除"), systemImage: "trash")
        }
    }
}

/// 排行里的一行：名称、数值、按比例的细条
struct HistoryRankRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let rank: Int
    let name: String
    let value: String
    let fraction: Double

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(rank)").font(.subheadline.bold().monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 18)
            VStack(alignment: .leading, spacing: 6) {
                NameValueRow(isStacked: typeSize.isAccessibilitySize, spacing: 8, gap: 2) {
                    Text(name).font(.subheadline.weight(.medium))
                    Color.clear.frame(width: 0, height: 0)
                    Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                GeometryReader { geo in
                    Capsule().fill(Color.accentColor).frame(width: max(6, geo.size.width * min(1, max(0, fraction))))
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 个人纪录列表，同一个动作的几项合在一起
struct HistoryRecordList: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let records: [HistoryRecord]
    var showsDate = true
    /// 超过这个动作数先折叠
    var limit = 6
    @State private var isExpanded = false

    var body: some View {
        let groups = HistoryMath.grouped(records, id: \.key)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(isExpanded ? groups : Array(groups.prefix(limit)), id: \.first?.key) { group in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "trophy.fill").foregroundStyle(Color.trophy).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(group.first?.name ?? "").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                            if showsDate, let date = group.first?.date {
                                Text(HistoryText.short(date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(group) { record in
                            // 换行时数和单位不分开
                            let (old, new) = (record.kind.text(record.previous, unit: unit), record.kind.text(record.score, unit: unit))
                            NameValueRow(isStacked: typeSize.isAccessibilitySize, spacing: 8, gap: 0) {
                                Text(record.kind.title).font(.caption).foregroundStyle(.secondary)
                                Color.clear.frame(width: 0, height: 0)
                                Text(old.unbroken + " → ").font(.caption).foregroundStyle(.secondary) + Text(new.unbroken).font(.subheadline.bold())
                            }
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if groups.count > limit {
                Button(isExpanded ? tr("收起", "list") : tr("显示全部 \(groups.count) 个动作")) { withAnimation { isExpanded.toggle() } }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// 肌群图加组数条形图
struct HistoryMuscleSection: View {
    /// 主要肌群的正式组数
    let sets: [Muscle: Double]
    /// 辅助肌群按半组折算，用于着色
    let shade: [Muscle: Double]
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth = 52

    private var ranked: [(muscle: Muscle, sets: Int)] {
        Muscle.allCases.compactMap { m in sets[m].map { (m, Int($0)) } }.sorted { $0.1 > $1.1 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MuscleMapView(intensity: HistoryMath.intensity(shade)).frame(height: 230).frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            let top = Double(ranked.first?.sets ?? 1)
            ForEach(ranked, id: \.muscle) { item in
                HStack(spacing: 10) {
                    Text(item.muscle.title).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7).frame(width: labelWidth, alignment: .leading)
                    GeometryReader { geo in
                        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                            .fill(Color.accentColor).frame(width: max(4, geo.size.width * Double(item.sets) / top))
                    }
                    .frame(height: 12)
                    Text(tr("\(item.sets) 组")).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 52, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("\(item.muscle.title)，\(item.sets) 组"))
            }
            Text(tr("按正式组数统计；图中辅助肌群按半组着色")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension View {
    /// 数据库保存后重新加载。页面不在屏幕上时忽略：训练中每次打勾都会保存，不该让别的标签页反复读全部历史；
    /// 回到页面时各页的 task 会重新读一次。
    func onDataSaved(_ action: @escaping () -> Void) -> some View { modifier(DataSavedModifier(action: action)) }
}

private struct DataSavedModifier: ViewModifier {
    let action: () -> Void
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in if isVisible { action() } }
    }
}
