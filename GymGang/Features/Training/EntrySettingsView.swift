import SwiftData
import SwiftUI

/// 动作卡片上齿轮按钮打开的设置
struct EntrySettingsView: View {
    /// 会删除当前记录的操作，由外面在 sheet 关闭后执行
    enum Action { case replace(Exercise), remove }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Bindable var entry: WorkoutEntry
    let workout: Workout
    let onAction: (Action) -> Void
    @State private var confirmRemove = false
    @State private var warmupMessage: String?

    private var isBarbellLike: Bool {
        [.barbell, .smith, .tBar, .plateLoaded].contains(entry.exercise?.equipment) && entry.mode == .weightReps
    }

    var body: some View {
        let entries = workout.sortedEntries
        let position = entries.firstIndex { $0 === entry } ?? 0
        NavigationStack {
            PageForm {
                Section(tr("组间休息")) {
                    ScrollViewReader { proxy in
                        ChipPicker(options: [(0, tr("不休息"))] + RestAdvice.options([30, 45, 60, 90, 120, 150, 180, 240, 300], including: entry.restSeconds, recommendedRest).map {
                                       ($0, RestAdvice.label(durationText(TimeInterval($0)), $0, recommended: recommendedRest))
                                   },
                                   selection: Binding(get: { entry.restSeconds }, set: setRest))
                            // 当前的时长可能排在右边，打开时先滚到它
                            .onAppear { proxy.scrollTo(entry.restSeconds, anchor: .center) }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 0))
                    if let exercise = entry.exercise, exercise.effectiveRest() != entry.restSeconds, entry.restSeconds > 0 {
                        Button(tr("以后练这个动作都休息 \(durationText(TimeInterval(entry.restSeconds)))")) { exercise.defaultRest = entry.restSeconds }
                    }
                }
                Section(tr("备注")) {
                    TextField(tr("本次备注，只记在这次训练里"), text: $entry.note, axis: .vertical).lineLimit(1...5)
                    if let exercise = entry.exercise { PinnedNoteField(exercise: exercise) }
                }
                Section(tr("辅助", "tools")) {
                    if entry.mode == .weightReps {
                        Button(tr("生成热身组"), systemImage: "flame", action: makeWarmups)
                        if let warmupMessage { Text(warmupMessage).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if isBarbellLike {
                        NavigationLink {
                            PlateCalculatorView(equipment: entry.exercise?.equipment ?? .barbell, weights: entry.sortedSets.map(\.weightKg), initial: nextWeight)
                        } label: { Label(tr("杠铃片计算器"), systemImage: "circle.circle") }
                    }
                    if let exercise = entry.exercise {
                        NavigationLink { ExerciseDetailView(exercise: exercise) } label: { Label(tr("动作详情与历史"), systemImage: "chart.xyaxis.line") }
                    }
                }
                Section(tr("顺序")) {
                    HStack {
                        Text(tr("第 \(position + 1) 个，共 \(entries.count) 个"))
                        Spacer()
                        Button(tr("上移"), systemImage: "arrow.up") { move(-1) }.disabled(position == 0)
                        Button(tr("下移"), systemImage: "arrow.down") { move(1) }.disabled(position >= entries.count - 1)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(StepButtonStyle())
                    NavigationLink(tr("拖动排序")) {
                        ReorderView(items: Binding(get: { workout.sortedEntries }, set: { WorkoutService.reorder($0) })) { $0.title }
                    }
                }
                Section {
                    NavigationLink(entry.supersetID.isEmpty ? tr("组成超级组") : tr("修改超级组")) { SupersetPicker(entry: entry, workout: workout) }
                        .disabled(entries.count < 2)
                    if !entry.supersetID.isEmpty {
                        Button(tr("拆开超级组")) { WorkoutService.ungroup(entry.supersetID, in: workout) }
                    }
                } header: {
                    Text(tr("超级组"))
                } footer: {
                    Text(tr("组内动作轮流做，每轮都做完后才开始休息。"))
                }
                Section {
                    if let exercise = entry.exercise {
                        NavigationLink(tr("替换动作")) {
                            ReplaceExerciseView(exercise: exercise, used: entries.compactMap(\.exercise)) { onAction(.replace($0)) }
                        }
                    }
                    Button(tr("移除动作"), role: .destructive) {
                        if (entry.sets ?? []).contains(where: \.isCompleted) { confirmRemove = true } else { onAction(.remove) }
                    }
                    .confirmationDialog(tr("已完成的组也会一起删除"), isPresented: $confirmRemove, titleVisibility: .visible) {
                        Button(tr("移除动作"), role: .destructive) { onAction(.remove) }
                    }
                } footer: {
                    Text(tr("替换时，已完成的组仍记在原动作下。"))
                }
            }
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("好", "done")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    /// 超级组一轮后统一休息，按组里需要最久的动作推荐
    private var recommendedRest: Int? {
        let group = entry.supersetID.isEmpty ? [entry] : (workout.entries ?? []).filter { $0.supersetID == entry.supersetID }
        return group.compactMap { $0.exercise?.recommendedRest }.max()
    }

    /// 超级组一轮后统一休息，所以组内一起改
    private func setRest(_ seconds: Int) {
        entry.restSeconds = seconds
        guard !entry.supersetID.isEmpty else { return }
        for other in workout.entries ?? [] where other.supersetID == entry.supersetID { other.restSeconds = seconds }
    }

    private func move(_ delta: Int) {
        var all = workout.sortedEntries
        guard let i = all.firstIndex(where: { $0 === entry }), all.indices.contains(i + delta) else { return }
        all.swapAt(i, i + delta)
        WorkoutService.reorder(all)
    }

    private var nextWeight: Double {
        let sets = entry.sortedSets
        return (sets.first { !$0.isCompleted && $0.kind != .warmup } ?? sets.first { $0.kind != .warmup } ?? sets.first)?.weightKg ?? 0
    }

    private func makeWarmups() {
        guard let work = entry.sortedSets.first(where: { $0.kind != .warmup }), work.weightKg > 0 else {
            warmupMessage = tr("先填好第一个正式组的重量，再来生成。")
            return
        }
        let bar = entry.exercise?.equipment == .barbell ? BarWeight.current(for: .barbell, unit: unit) : 0
        let warmups = WarmupPlan.sets(workKg: work.weightKg, stepKg: WarmupPlan.stepKg(unit), minKg: bar)
        WorkoutService.insertWarmups(warmups, into: entry, in: context)
        warmupMessage = warmups.isEmpty ? tr("重量较轻，不需要单独的热身组。")
            : tr("已加上 ") + warmups.map { "\(unit.number($0.weightKg))×\($0.reps)" }.joined(separator: tr("、")) + tr("（\(unit.label)）")
    }
}

private struct StepButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(enabled ? Color.accentColor : Color(.tertiaryLabel))
            .frame(width: 48, height: 44)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct PinnedNoteField: View {
    @Bindable var exercise: Exercise
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(tr("置顶备注，每次练都会显示"), text: $exercise.note, axis: .vertical).lineLimit(1...5)
        }
    }
}

/// 勾选要和当前动作编在一起的其他动作
private struct SupersetPicker: View {
    @Environment(\.dismiss) private var dismiss
    let entry: WorkoutEntry
    let workout: Workout
    @State private var selected: Set<PersistentIdentifier> = []

    var body: some View {
        PageList {
            Section(tr("和「\(entry.title)」一起做")) {
                ForEach(workout.sortedEntries.filter { $0 !== entry }) { other in
                    let on = selected.contains(other.persistentModelID)
                    Button {
                        if on { selected.remove(other.persistentModelID) } else { selected.insert(other.persistentModelID) }
                    } label: {
                        HStack(spacing: 12) {
                            ExerciseThumb(exercise: other.exercise, size: 44)
                            Text(other.title)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? Color.accentColor : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .navigationTitle(tr("超级组"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("确定")) {
                    WorkoutService.ungroup(entry.supersetID, in: workout)
                    WorkoutService.group(workout.sortedEntries.filter { $0 === entry || selected.contains($0.persistentModelID) }, in: workout)
                    dismiss()
                }
                .disabled(selected.isEmpty && entry.supersetID.isEmpty)
            }
        }
        .onAppear {
            guard !entry.supersetID.isEmpty else { return }
            selected = Set((workout.entries ?? []).filter { $0.supersetID == entry.supersetID && $0 !== entry }.map(\.persistentModelID))
        }
    }
}

private struct ReplaceExerciseView: View {
    @Query(filter: #Predicate<Exercise> { !$0.isArchived && !$0.isHidden }) private var exercises: [Exercise]
    let exercise: Exercise
    let used: [Exercise]
    let onPick: (Exercise) -> Void
    @State private var browsing = false
    @State private var picked: Exercise?

    var body: some View {
        let candidates = WorkoutService.replacements(for: exercise, in: exercises, excluding: used)
        PageList {
            Section {
                Button(tr("从动作库选"), systemImage: "books.vertical") { browsing = true }
            }
            Section(tr("推荐 · \(exercise.subMuscle?.title ?? exercise.muscle.title)")) {
                if candidates.isEmpty { Text(tr("没有同肌群的其他动作")).foregroundStyle(.secondary) }
                ForEach(candidates.prefix(20)) { candidate in
                    Button { onPick(candidate) } label: {
                        HStack(spacing: 12) {
                            ExerciseThumb(exercise: candidate, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.displayName)
                                Text([candidate.subMuscle?.title ?? candidate.muscle.title, candidate.equipment.title].joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(tr("替换动作"))
        .navigationBarTitleDisplayMode(.inline)
        // 等动作库关掉再通知外面，避免两层 sheet 同时关闭
        .sheet(isPresented: $browsing, onDismiss: { if let picked { onPick(picked) } }) {
            NavigationStack { ExerciseListView { picked = $0 } }
        }
    }
}

/// 拖动排序，训练中和编辑历史共用
struct ReorderView<Item: Identifiable>: View {
    @Binding var items: [Item]
    let title: (Item) -> String

    var body: some View {
        PageList {
            ForEach(items) { Text(title($0)) }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(tr("调整顺序"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
