import SwiftData
import SwiftUI

/// 编辑个人模板。改动直接写进模板，点「完成」或下滑关闭都会保留。
struct RoutineEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var routine: Routine
    @Query(sort: \Routine.order) private var routines: [Routine]
    @State private var picking = false
    @State private var expanded: PersistentIdentifier?
    @State private var editMode = EditMode.inactive
    @State private var askFolder = false
    @State private var folderName = ""

    private var folders: [String] { Array(Set(routines.map(\.folder)).union([routine.folder]).subtracting([""])).sorted() }

    var body: some View {
        let items = routine.sortedItems
        NavigationStack {
            PageList {
                Section {
                    NameField(tr("模板名称"), name: $routine.name).font(.headline).frame(minHeight: 44).accessibilityLabel(tr("模板名称"))
                    LabeledContent(tr("文件夹")) {
                        Menu {
                            Button(tr("不分组")) { routine.folder = "" }
                            ForEach(folders, id: \.self) { folder in Button(trName(folder)) { routine.folder = folder } }
                            Button(tr("新建文件夹…"), systemImage: "folder.badge.plus") {
                                folderName = ""
                                askFolder = true
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(routine.folder.isEmpty ? tr("不分组") : trName(routine.folder)).lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.caption)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                    TextField(tr("模板说明（可不填）"), text: $routine.note, axis: .vertical).frame(minHeight: 44)
                }
                Section {
                    ForEach(items) { item in
                        RoutineItemRow(item: item, isExpanded: expanded == item.persistentModelID, canLink: item !== items.last, toggle: { toggle(item) }) {
                            link(item)
                        } unlink: {
                            unlink(item)
                        } remove: {
                            remove(item)
                        }
                    }
                    .onDelete { offsets in offsets.map { items[$0] }.forEach(remove) }
                    .onMove(perform: move)
                    Button(tr("添加动作"), systemImage: "plus") { picking = true }.frame(minHeight: 44)
                } header: {
                    if items.isEmpty { Text(tr("动作")) } else {
                        Text(tr("\(items.count) 个动作 · \(items.reduce(0) { $0 + $1.sets }) 组 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟"))
                    }
                } footer: {
                    Text(tr("点动作展开设置，按住拖动可以排序。重量填 0 时沿用上次训练的重量。"))
                }
                ShareRoutineSection(routine: routine)
                if !items.isEmpty {
                    Section(tr("涉及肌群")) { MuscleSetsView(sets: PlanMath.muscleSets(routine.shares)).padding(.vertical, 8) }
                }
            }
            .environment(\.editMode, $editMode)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("编辑模板"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if items.count > 1 {
                        Button(editMode == .active ? tr("结束排序") : tr("排序")) {
                            withAnimation {
                                expanded = nil
                                editMode = editMode == .active ? .inactive : .active
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button(tr("完成")) { dismiss() }.fontWeight(.semibold) }
                KeyboardDismissToolbar()
            }
            .sheet(isPresented: $picking) {
                NavigationStack {
                    ExerciseListView { exercise in
                        RoutineService.add(exercise, PlannedExercise(default: exercise), to: routine, in: context)
                        // 立刻保存，让新动作的标识固定下来，展开状态才不会丢
                        try? context.save()
                    }
                }
            }
            .alert(tr("新建文件夹"), isPresented: $askFolder) {
                TextField(tr("文件夹名称"), text: $folderName)
                Button(tr("取消"), role: .cancel) {}
                Button(tr("移入")) {
                    let name = storedName(String(folderName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)))
                    if !name.isEmpty { routine.folder = name }
                }
            }
            .onAppear { SharedRoutineStore.shared.isEditing = true }
            .onDisappear {
                save()
                SharedRoutineStore.shared.isEditing = false
            }
        }
    }

    private func save() {
        guard routine.isAvailable else { return }
        if routine.name.trimmingCharacters(in: .whitespaces).isEmpty { routine.name = trKey("未命名模板") }
        ProgramService.commit(context)
    }

    private func toggle(_ item: RoutineItem) {
        withAnimation { expanded = expanded == item.persistentModelID ? nil : item.persistentModelID }
    }

    private func remove(_ item: RoutineItem) {
        if expanded == item.persistentModelID { expanded = nil }
        withAnimation { RoutineService.remove(item, from: routine, in: context) }
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var items = routine.sortedItems
        items.move(fromOffsets: from, toOffset: to)
        for (i, item) in items.enumerated() { item.order = i }
        RoutineService.normalizeSupersets(routine)
    }

    private func link(_ item: RoutineItem) {
        let items = routine.sortedItems
        guard let i = items.firstIndex(where: { $0 === item }) else { return }
        withAnimation { RoutineService.apply(Supersets.linked(items.map(\.supersetID), at: i), to: routine) }
    }

    private func unlink(_ item: RoutineItem) {
        let items = routine.sortedItems
        guard let i = items.firstIndex(where: { $0 === item }) else { return }
        withAnimation { RoutineService.apply(Supersets.unlinked(items.map(\.supersetID), at: i), to: routine) }
    }
}

private struct RoutineItemRow: View {
    let item: RoutineItem
    let isExpanded: Bool
    let canLink: Bool
    let toggle: () -> Void
    let link: () -> Void
    let unlink: () -> Void
    let remove: () -> Void

    var body: some View {
        // 删除动画期间行可能再刷新一次，不能读写已删除的对象
        if item.isAvailable {
            EditablePlanRow(item: Binding(get: { item.planned }, set: write), exercise: item.exercise, isExpanded: isExpanded, canLink: canLink,
                            toggle: toggle, link: link, unlink: unlink, remove: remove)
        }
    }

    private func write(_ plan: PlannedExercise) {
        guard item.isAvailable else { return }
        item.sets = plan.workSets
        item.warmupSets = plan.warmupSets
        item.reps = plan.reps
        item.weightKg = plan.weightKg
        item.durationSeconds = plan.durationSeconds
        item.distanceMeters = plan.distanceMeters
        item.restSeconds = plan.restSeconds
        item.note = plan.note
    }
}

/// 可展开编辑的动作行，模板和计划共用
struct EditablePlanRow: View {
    @Binding var item: PlannedExercise
    let exercise: Exercise?
    let isExpanded: Bool
    let canLink: Bool
    let toggle: () -> Void
    let link: () -> Void
    let unlink: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button(action: toggle) {
                    HStack {
                        PlannedRow(item: item, exercise: exercise, showsNote: !isExpanded)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0)).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? tr("收起设置") : tr("展开设置"))
                Menu {
                    if canLink { Button(tr("和下一个动作组成超级组"), systemImage: "link", action: link) }
                    if !item.supersetID.isEmpty { Button(tr("移出超级组"), systemImage: "minus.circle", action: unlink) }
                    Button(tr("移除动作"), systemImage: "trash", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel(tr("\(exercise?.displayName ?? tr("动作", "one"))选项"))
            }
            if isExpanded {
                Divider()
                PlanItemFields(exercise: exercise, item: $item)
            }
        }
        // 超级组左侧的竖条
        .overlay(alignment: .leading) {
            if !item.supersetID.isEmpty { Capsule().fill(Color.accentColor).frame(width: 3).offset(x: -10).accessibilityHidden(true) }
        }
    }
}
