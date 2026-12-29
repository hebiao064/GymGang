import SwiftData
import SwiftUI

/// 修改历史训练。以 sheet 弹出，自带 NavigationStack。
struct WorkoutEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TrainingPref.recordRPE) private var recordRPE = false
    private let workout: Workout
    /// 必须是 @State：外层刷新会重新执行 init，重建的草稿 id 不同，会被误判为有修改
    @State private var original: WorkoutDraft
    @State private var draft: WorkoutDraft
    @State private var picking = false
    @State private var reordering = false
    @State private var confirmCancel = false
    @State private var problem: String?

    init(workout: Workout) {
        self.workout = workout
        let draft = WorkoutDraft(workout)
        _original = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            PageForm {
                basics
                ForEach(draft.entries) { entrySection($0) }
                Section {
                    Button(tr("添加动作"), systemImage: "plus") { picking = true }
                    if draft.entries.count > 1 {
                        Button(tr("调整顺序"), systemImage: "arrow.up.arrow.down") { reordering = true }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("编辑训练"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("取消")) { if isChanged { confirmCancel = true } else { dismiss() } }
                        .confirmationDialog(tr("放弃刚才的修改？"), isPresented: $confirmCancel, titleVisibility: .visible) {
                            Button(tr("放弃修改"), role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save) }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(tr("收起键盘")) { TrainingKeyboard.hide() }
                }
            }
            .alert(tr("还不能保存"), isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button(tr("好"), role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(isPresented: $picking) {
                NavigationStack {
                    ExerciseListView { draft.add($0, last: WorkoutService.lastSets($0).map(\.values)) }
                }
            }
            .sheet(isPresented: $reordering) {
                NavigationStack {
                    ReorderView(items: $draft.entries) { $0.title }
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("好", "done")) { reordering = false } } }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .interactiveDismissDisabled(isChanged)
    }

    private var isChanged: Bool { draft != original }

    private var basics: some View {
        Group {
            Section {
                NameField(tr("训练名称"), name: $draft.name).font(.headline)
                DatePicker(tr("开始时间"), selection: Binding(get: { draft.startedAt }, set: { draft.moveStart(to: $0) }), in: ...Date())
                DatePicker(tr("结束时间"), selection: $draft.endedAt, in: draft.startedAt...)
                LabeledContent(tr("时长"), value: durationText(draft.endedAt.timeIntervalSince(draft.startedAt)))
                if draft.entries.contains(where: { $0.mode == .bodyweight || $0.mode == .assisted }) {
                    LabeledContent(tr("当时体重")) { BodyWeightField(kg: $draft.bodyWeightKg) }
                }
            }
            Section(tr("训练感受")) {
                FeelingPicker(feeling: $draft.feeling).listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            }
            Section(tr("心得")) {
                TextField(tr("写点心得…"), text: $draft.note, axis: .vertical).lineLimit(1...8)
            }
        }
    }

    private func entrySection(_ entry: WorkoutDraft.EntryDraft) -> some View {
        let showsRPE = recordRPE || entry.sets.contains { $0.values.rpe > 0 }
        return Section {
            HStack(spacing: 12) {
                ExerciseThumb(exercise: entry.exercise, size: 44)
                Text(entry.title).font(.headline).lineLimit(2)
                Spacer(minLength: 0)
                Button(tr("移除\(entry.title)"), systemImage: "trash") {
                    TrainingKeyboard.hide()
                    withAnimation { draft.entries.removeAll { $0.id == entry.id } }
                }
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.bad)
                .buttonStyle(.borderless)
                .frame(width: 44, height: 44)
            }
            SetColumnHeader(mode: entry.mode, showsPrevious: false, showsRPE: showsRPE, showsCheck: false)
                .listRowInsets(rowInsets)
            ForEach(entry.sets) { set in
                SetRow(values: $draft[entry: entry.id, set: set.id], mode: entry.mode, number: number(of: set, in: entry.sets), showsPrevious: false, showsRPE: showsRPE) {}
                    .listRowInsets(rowInsets)
                    .swipeActions(allowsFullSwipe: false) {
                        if entry.sets.count > 1 {
                            Button(tr("删除"), role: .destructive) {
                                TrainingKeyboard.hide()
                                draft.removeSet(set.id, from: entry.id)
                            }
                        }
                    }
            }
            Button(tr("加一组"), systemImage: "plus") { draft.addSet(to: entry.id) }.font(.subheadline)
            // 以前写过备注的还能改和删，没写过的不再出现输入框
            if let old = entry.source?.note, !old.isEmpty, PlanNote.official(old).isEmpty {
                TextField(tr("动作备注"), text: $draft[noteOf: entry.id], axis: .vertical).font(.subheadline).lineLimit(1...5)
            }
        }
        .listRowSeparator(.hidden)
    }

    private var rowInsets: EdgeInsets { EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12) }

    private func number(of set: WorkoutDraft.SetDraft, in sets: [WorkoutDraft.SetDraft]) -> Int {
        let end = sets.firstIndex { $0.id == set.id } ?? 0
        return sets[...end].filter { $0.values.kind == .normal }.count
    }

    private func save() {
        TrainingKeyboard.hide()
        if let reason = draft.problem {
            problem = reason
            return
        }
        guard isChanged else { return dismiss() }
        guard workout.isAvailable else {
            problem = tr("这次训练已经在别的设备上删除了，改动没法保存。")
            return
        }
        draft.apply(to: workout, in: context)
        do {
            try context.save()
            // 已写进健康的训练，时间改了要同步更新
            if !workout.healthKitID.isEmpty { HealthService.shared.save(workout, in: context) }
            AppEvents.refresh(in: context)
            dismiss()
        } catch {
            // 撤回内存里的改动，否则之后点取消仍会被自动保存
            context.rollback()
            problem = tr("写入失败：\(error.localizedDescription)")
        }
    }
}

private struct BodyWeightField: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Binding var kg: Double
    var body: some View {
        HStack {
            WeightField(kg: $kg).frame(width: 90)
            Text(unit.label)
        }
    }
}
