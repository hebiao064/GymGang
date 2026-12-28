import Charts
import SwiftData
import SwiftUI

struct KeyLiftsCard: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Exercise> { $0.isKeyLift && !$0.isArchived }, sort: [SortDescriptor(\Exercise.keyLiftOrder), SortDescriptor(\Exercise.name)]) private var lifts: [Exercise]
    @State private var managing = false
    @State private var picking = false
    let data: StatsData
    let report: StatsReport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(tr("重点动作")) {
                if !lifts.isEmpty { Button(tr("管理")) { managing = true }.font(.subheadline).frame(minWidth: 44, minHeight: 44, alignment: .trailing) }
            }
            .padding(.top, lifts.isEmpty ? 0 : -8)
            if lifts.isEmpty {
                Text(tr("选几个最在意的动作，在这里跟踪估算 1RM 的变化。")).font(.subheadline).foregroundStyle(.secondary)
                // 字号很大时改为上下排列
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { addButtons }
                    VStack(alignment: .leading, spacing: 12) { addButtons }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .padding(.top, 4)
            } else {
                VStack(spacing: 0) {
                    ForEach(lifts) { lift in
                        if lift !== lifts.first { Divider() }
                        NavigationLink { ExerciseDetailView(exercise: lift) } label: {
                            KeyLiftRow(name: lift.displayName, trend: KeyLiftTrend(entries: report.entries[lift.id.uuidString] ?? [], mode: lift.mode, data: data))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(tr("数值取最近一次训练的最好一组，变化是和区间内第一次相比。")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
        .sheet(isPresented: $managing) { KeyLiftsEditor() }
        .sheet(isPresented: $picking) {
            NavigationStack { ExerciseListView(onPick: { KeyLifts.add([$0], in: context) }) }
        }
    }

    @ViewBuilder private var addButtons: some View {
        Button(tr("添加三大项")) { KeyLifts.addBigThree(in: context) }
        Button(tr("选择动作")) { picking = true }
    }
}

private struct KeyLiftRow: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Environment(\.dynamicTypeSize) private var typeSize
    let name: String
    let trend: KeyLiftTrend

    private func text(_ v: Double) -> String {
        switch trend.metric {
        case .oneRepMax: StatsFormat.weight(v, unit)
        case .reps: tr("\(Int(v)) 次", "reps")
        case .seconds: durationText(v)
        case .meters: StatsFormat.distance(v)
        }
    }
    private var caption: String {
        switch trend.metric {
        case .oneRepMax: tr("估算 1RM")
        case .reps: tr("单组次数")
        case .seconds: tr("时长")
        case .meters: tr("距离")
        }
    }

    var body: some View {
        // 超大字号时一行放不下，数值移到名称下面，省去迷你图
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).lineLimit(large ? 3 : 2)
                    Text(trend.points.isEmpty ? tr("这段时间没有记录") : caption).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if trend.points.count >= 2, !large { sparkline }
                if let current = trend.current {
                    VStack(alignment: large ? .leading : .trailing, spacing: 2) {
                        Text(text(current)).font(.subheadline.weight(.semibold).monospacedDigit())
                        if let change = trend.change { changeView(change) }
                    }
                    .frame(minWidth: 76, alignment: large ? .leading : .trailing)
                }
            }
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 60)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func changeView(_ change: Double) -> some View {
        // 小于显示精度的变化算持平
        let flat = abs(change) < 0.05
        return HStack(spacing: 2) {
            if !flat { Image(systemName: change > 0 ? "arrow.up" : "arrow.down").imageScale(.small).accessibilityHidden(true) }
            Text(flat ? tr("持平") : text(abs(change)))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement()
        .accessibilityLabel(flat ? tr("持平") : "\(change > 0 ? tr("提高") : tr("降低")) \(text(abs(change)))")
    }

    private var sparkline: some View {
        Chart(trend.points) { p in
            LineMark(x: .value(tr("日期"), p.date), y: .value(caption, p.value))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(Color.accentColor)
            if p.id == trend.points.last?.id {
                PointMark(x: .value(tr("日期"), p.date), y: .value(caption, p.value)).symbolSize(30).foregroundStyle(Color.accentColor)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXScale(range: .plotDimension(padding: 4))
        .chartYScale(domain: .automatic(includesZero: false), range: .plotDimension(padding: 4))
        .frame(width: 72, height: 32)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct KeyLiftsEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Exercise> { $0.isKeyLift && !$0.isArchived }, sort: [SortDescriptor(\Exercise.keyLiftOrder), SortDescriptor(\Exercise.name)]) private var lifts: [Exercise]
    @State private var picking = false

    var body: some View {
        NavigationStack {
            PageList {
                Section {
                    ForEach(lifts) { Text($0.displayName) }
                        .onDelete { offsets in offsets.map { lifts[$0] }.forEach { KeyLifts.remove($0, in: context) } }
                        .onMove { from, to in
                            var list = lifts
                            list.move(fromOffsets: from, toOffset: to)
                            KeyLifts.reorder(list, in: context)
                        }
                } footer: {
                    Text(tr("从这里移除只是不再重点跟踪，不影响动作和训练记录。"))
                }
                Button(tr("添加动作"), systemImage: "plus") { picking = true }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("重点动作"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } } }
            .sheet(isPresented: $picking) {
                NavigationStack { ExerciseListView(onPick: { KeyLifts.add([$0], in: context) }) }
            }
        }
    }
}
