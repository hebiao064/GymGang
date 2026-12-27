import SwiftData
import SwiftUI

struct StatsView: View {
    @Environment(Session.self) private var session
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @SceneStorage("stats.range") private var range = StatsRange.weeks4
    // 自定义区间的起止日，默认最近 30 天
    @SceneStorage("stats.from") private var from = Calendar.training.startOfDay(for: Date()).addingTimeInterval(-29 * 86400).timeIntervalSinceReferenceDate
    @SceneStorage("stats.to") private var to = Calendar.training.startOfDay(for: Date()).timeIntervalSinceReferenceDate

    @State private var data: StatsData?
    @State private var report: StatsReport?
    @State private var recovery: [MuscleRecovery] = []
    @State private var failed = false
    @State private var visible = false
    /// 数据库每保存一次就加 1，用来触发重新读取
    @State private var revision = 0

    private struct LoadKey: Equatable {
        let revision: Int
        let active: Bool
    }

    var body: some View {
        content
            .navigationTitle(tr("统计"))
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in revision += 1 }
            // 页面看不到或正在训练时不读，等回来再刷新
            .task(id: LoadKey(revision: revision, active: visible && session.presented == nil)) { await load() }
            .onChange(of: [range.rawValue, "\(from)", "\(to)"]) { rebuild() }
            // 恢复进度和「今天」随时间变化，从后台回来时重算
            .onChange(of: phase) { if phase == .active { rebuild() } }
    }

    @ViewBuilder private var content: some View {
        if let data, let report {
            if data.workouts.isEmpty { empty } else { dashboard(data, report) }
        } else if failed {
            ContentUnavailableView {
                Label(tr("读取失败"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(tr("训练数据没有受影响，可以再试一次"))
            } actions: {
                Button(tr("重试")) { revision += 1 }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(spacing: 16) {
                ContentUnavailableView(tr("还没有数据"), systemImage: "chart.bar", description: Text(tr("完成第一次训练后，这里会显示统计")))
                    .padding(.vertical, 40)
                StatsToolLinks(data: StatsData())
            }
            .padding()
        }
        .pageBackground()
    }

    private func dashboard(_ data: StatsData, _ report: StatsReport) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                rangePicker
                StatsOverviewCard(report: report, range: range)
                StatsToolLinks(data: data)
                StatsTrendCard(report: report)
                StatsMuscleCard(report: report)
                StatsRecoveryCard(items: recovery)
                KeyLiftsCard(data: data, report: report)
                StatsRankingCard(data: data, report: report)
                StatsCardioCard(report: report)
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .pageBackground()
    }

    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipPicker(options: StatsRange.allCases.map { ($0, $0.title) }, selection: $range)
            if range == .custom {
                VStack(spacing: 4) {
                    DatePicker(tr("开始"), selection: date($from), in: ...date($to).wrappedValue, displayedComponents: .date)
                    DatePicker(tr("结束"), selection: date($to), in: date($from).wrappedValue...Date(), displayedComponents: .date)
                }
                .card(padding: 12)
            }
        }
    }

    private func date(_ value: Binding<Double>) -> Binding<Date> {
        Binding {
            min(Date(), Date(timeIntervalSinceReferenceDate: value.wrappedValue))
        } set: {
            value.wrappedValue = $0.timeIntervalSinceReferenceDate
        }
    }

    private func load() async {
        guard visible, session.presented == nil else { return }
        // 连续保存时合并成一次读取
        if data != nil {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        if context.hasChanges { try? context.save() }
        let loaded = await StatsData.load(context.container)
        guard !Task.isCancelled else { return }
        failed = loaded == nil
        if let loaded {
            data = loaded
            rebuild()
        }
    }

    private func rebuild() {
        guard let data else { return }
        let period = StatsPeriod(range, firstWorkout: data.workouts.first?.start,
                                 from: date($from).wrappedValue, to: date($to).wrappedValue)
        report = StatsReport(data, period: period)
        recovery = MuscleRecovery.all(data)
    }
}

/// 与上一周期对比的概览
private struct StatsOverviewCard: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let report: StatsReport
    let range: StatsRange

    var body: some View {
        let t = report.totals
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(tr("概览")) {
                Text(StatsFormat.fullSpan(report.period)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 16) {
                tile(tr("训练次数"), tr("\(t.workouts) 次"), \.workoutCount)
                tile(tr("训练时长"), StatsFormat.duration(t.seconds), \.seconds)
                tile(tr("训练容量"), StatsFormat.volume(t.volumeKg, unit), \.volumeKg)
                tile(tr("完成组数"), tr("\(StatsFormat.compact(Double(t.sets))) 组"), \.setCount)
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var note: String {
        switch range {
        case .all: tr("容量和组数不含热身组。")
        case .year1: tr("与去年同期对比。容量和组数不含热身组。")
        default: tr("与之前等长的一段时间对比。容量和组数不含热身组。")
        }
    }

    private func tile(_ label: String, _ value: String, _ key: KeyPath<StatsReport.Totals, Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
            change(key)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func change(_ key: KeyPath<StatsReport.Totals, Double>) -> some View {
        if report.previous != nil {
            Group {
                if let ratio = report.change(key) {
                    let flat = abs(ratio) < 0.005
                    // 箭头已经表示方向，数字不再带正负号
                    let size = StatsFormat.change(abs(ratio)).replacingOccurrences(of: "+", with: "")
                    HStack(spacing: 2) {
                        Image(systemName: flat ? "equal" : ratio > 0 ? "arrow.up" : "arrow.down").imageScale(.small)
                        Text(flat ? tr("持平") : size)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(flat ? tr("与上期持平") : tr("较上期\(ratio > 0 ? tr("增加") : tr("减少")) \(size)"))
                } else {
                    Text(tr("上期无记录"))
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// 报告和计算工具的入口
private struct StatsToolLinks: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let data: StatsData

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            link(tr("月报年报"), "doc.text.image") { ReportsView() }
            link(tr("1RM 计算"), "function") { OneRepMaxView() }
            link(tr("三大项"), "trophy") { PowerliftingView(data: data) }
        }
    }

    private func link<Destination: View>(_ title: String, _ icon: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink { destination() } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3).foregroundStyle(Color.accentColor).frame(height: 24).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct StatsCardioCard: View {
    let report: StatsReport

    var body: some View {
        let c = report.cardio
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(tr("有氧"))
            if c.sessions == 0 {
                Text(tr("这段时间没有有氧记录")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack {
                    StatTile(value: tr("\(c.sessions) 次"), label: tr("次数", "workouts"))
                    StatTile(value: StatsFormat.duration(Double(c.seconds)), label: tr("总时长"))
                    StatTile(value: c.meters > 0 ? StatsFormat.distance(c.meters) : "—", label: tr("总距离"))
                }
            }
        }
        .card()
    }
}

/// 按 id 打开动作详情。统计数据是快照，动作可能已经不在了。
struct StatsExerciseDestination: View {
    @Query private var matches: [Exercise]
    init(id: UUID) { _matches = Query(filter: #Predicate<Exercise> { $0.id == id }) }

    var body: some View {
        if let exercise = matches.first {
            ExerciseDetailView(exercise: exercise)
        } else {
            ContentUnavailableView(tr("动作已不存在"), systemImage: "questionmark.circle")
        }
    }
}

/// 能找到动作时可点进详情，否则只显示内容
struct StatsExerciseLink<Label: View>: View {
    let id: UUID?
    @ViewBuilder var label: Label
    var body: some View {
        if let id {
            NavigationLink { StatsExerciseDestination(id: id) } label: { label }
        } else {
            label
        }
    }
}
