import SwiftData
import SwiftUI

/// 计划里的一天：编辑动作、改日期、跳过、标记完成、开始训练
struct ProgramDayView: View {
    @Environment(\.modelContext) private var context
    @Query private var exercises: [Exercise]
    @Query private var linked: [Workout]
    let day: ProgramDay

    private static let noWorkout = UUID()
    @State private var items: [PlannedExercise]
    @State private var expanded: UUID?
    @State private var edited = false
    @State private var picking = false
    @State private var changingDate = false
    @State private var confirmApply = false
    @State private var request: StartRequest?
    @State private var replacing: PlannedExercise?
    @FocusState private var cell: SetCell?
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    init(day: ProgramDay) {
        self.day = day
        _items = State(initialValue: day.items)
        let id = day.workoutID ?? Self.noWorkout
        _linked = Query(filter: #Predicate<Workout> { $0.id == id })
    }

    private var isActive: Bool { day.program?.isActive ?? false }
    private var isEditable: Bool { isActive && day.status == .pending }
    private var laterDays: [ProgramDay] {
        (day.program?.sortedDays ?? []).filter { $0.order > day.order && $0.title == day.title && $0.status == .pending }
    }

    var body: some View {
        if day.isAvailable { content } else { ContentUnavailableView(tr("计划已删除"), systemImage: "calendar.badge.minus") }
    }

    private var content: some View {
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        return PageList {
            Section {
                LabeledContent(tr("日期"), value: day.date.formatted(.dateTime.year().month().day().weekday().locale(.app)))
                LabeledContent(tr("计划"), value: tr("第 \(day.week) 周"))
                LabeledContent(tr("状态"), value: day.status == .done ? tr("已完成") : day.status == .skipped ? tr("已跳过") : tr("未练"))
                if let workout = linked.first, workout.endedAt != nil {
                    NavigationLink(tr("查看训练记录")) { WorkoutDetailView(workout: workout) }
                }
            }
            Section {
                if isEditable {
                    ForEach(items) { item in
                        EditablePlanRow(id: item.id, item: binding(item), exercise: byKey[item.exerciseKey], isExpanded: expanded == item.id, canLink: item.id != items.last?.id, focus: $cell) {
                            withAnimation { expanded = expanded == item.id ? nil : item.id }
                        } replace: {
                            cell = nil
                            replacing = item
                        } link: {
                            relink { Supersets.linked($0, at: $1) } at: { item.id }
                        } unlink: {
                            relink { Supersets.unlinked($0, at: $1) } at: { item.id }
                        } remove: {
                            remove(item.id)
                        }
                    }
                    .onDelete { offsets in offsets.map { items[$0].id }.forEach(remove) }
                    .onMove { from, to in
                        items.move(fromOffsets: from, toOffset: to)
                        setSupersets(Supersets.normalized(items.map(\.supersetID)))
                    }
                    Button(tr("添加动作"), systemImage: "plus") { picking = true }.frame(minHeight: 44)
                    if edited, day.program?.sourceKey != StrengthCycle.key, !laterDays.isEmpty {
                        Button(tr("之后的「\(day.displayTitle)」也这样练"), systemImage: "arrow.right.doc.on.clipboard") { confirmApply = true }.frame(minHeight: 44)
                    }
                } else {
                    ForEach(items) { PlannedRow(item: $0, exercise: byKey[$0.exerciseKey]) }
                }
            } header: {
                Text(tr("\(items.count) 个动作 · \(items.reduce(0) { $0 + $1.workSets }) 组 · 约 \(PlanMath.minutes(items)) 分钟"))
            } footer: {
                if isEditable { Text(tr("点动作展开每一组，按住拖动可以排序。重量空着，就用上次练同一组的重量。")) }
            }
            if !items.isEmpty {
                Section(tr("涉及肌群")) { MuscleSetsView(sets: PlanMath.muscleSets(items.shares(byKey))).padding(.vertical, 8) }
            }
            if isActive { Section { actions } }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(day.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { SetKeyboard(focus: $cell, editing: cell.flatMap { cell in items.first { AnyHashable($0.id) == cell.item } }.map { (binding($0), byKey[$0.exerciseKey]) }, unit: unit) }
        .selectsNumbers()
        .sheet(item: $replacing) { item in
            if let old = byKey[item.exerciseKey] {
                NavigationStack {
                    ReplaceExerciseView(exercise: old, used: items.compactMap { byKey[$0.exerciseKey] }) { new in
                        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = items[i].replacing(old, with: new) }
                        replacing = nil
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { replacing = nil } } }
                }
            }
        }
        .bottomBar { if isEditable { Button(tr("开始训练")) { request = .day(day) }.disabled(items.isEmpty) } }
        .startsTraining($request)
        .onChange(of: items) {
            day.items = items
            edited = true
        }
        .onDisappear { if edited, day.isAvailable { ProgramService.commit(context) } }
        .sheet(isPresented: $picking) {
            NavigationStack { ExerciseListView { items.append(PlannedExercise(default: $0)) } }
        }
        .sheet(isPresented: $changingDate) { ChangeDateView(day: day) }
        .alert(tr("替换之后的安排？"), isPresented: $confirmApply) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("替换"), role: .destructive) {
                for other in laterDays { other.items = items }
                edited = false
                ProgramService.commit(context)
            }
        } message: { Text(tr("之后 \(laterDays.count) 次「\(day.displayTitle)」的动作、组数和次数都会换成现在这样，包括逐周的次数变化。减量周不受影响。")) }
    }

    @ViewBuilder
    private var actions: some View {
        switch day.status {
        case .pending:
            Button(tr("改日期"), systemImage: "calendar") { changingDate = true }.frame(minHeight: 44)
            Button(tr("标记为已完成"), systemImage: "checkmark.circle") { ProgramService.setStatus(.done, for: day, in: context) }.frame(minHeight: 44)
            Button(tr("跳过这次"), systemImage: "forward") { ProgramService.setStatus(.skipped, for: day, in: context) }.frame(minHeight: 44)
        case .done, .skipped:
            Button(tr("恢复为未练"), systemImage: "arrow.uturn.backward") { ProgramService.setStatus(.pending, for: day, in: context) }.frame(minHeight: 44)
        }
    }

    /// 按标识找动作。删除正在输入的一行时输入框还会读写一次，用下标会越界
    private func binding(_ item: PlannedExercise) -> Binding<PlannedExercise> {
        Binding { items.first { $0.id == item.id } ?? item } set: { new in
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = new }
        }
    }

    private func remove(_ id: UUID) {
        withAnimation { items.removeAll { $0.id == id } }
        setSupersets(Supersets.normalized(items.map(\.supersetID)))
    }

    private func relink(_ change: ([String], Int) -> [String], at id: () -> UUID) {
        let target = id()
        guard let i = items.firstIndex(where: { $0.id == target }) else { return }
        setSupersets(change(items.map(\.supersetID), i))
    }

    private func setSupersets(_ ids: [String]) {
        for (i, id) in ids.enumerated() where items[i].supersetID != id { items[i].supersetID = id }
    }
}

private struct ChangeDateView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let day: ProgramDay
    @State private var date: Date
    @State private var moveFollowing = false

    init(day: ProgramDay) {
        self.day = day
        _date = State(initialValue: max(day.date, Calendar.training.startOfDay(for: Date())))
    }

    var body: some View {
        NavigationStack {
            PageForm {
                DatePicker(tr("日期"), selection: $date, in: Calendar.training.startOfDay(for: Date())..., displayedComponents: .date).datePickerStyle(.graphical)
                Section {
                    Toggle(tr("后面的训练一起移动"), isOn: $moveFollowing)
                } footer: { Text(tr("打开后，之后没练的训练会移动同样的天数。")) }
            }
            .navigationTitle(tr("改日期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) {
                        ProgramService.move(day, to: date, withFollowing: moveFollowing, in: context)
                        dismiss()
                    }
                }
            }
        }
    }
}
