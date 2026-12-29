import SwiftData
import SwiftUI

/// 新建和编辑个人模板。改动直接写进模板，点「完成」或下滑关闭都会保留。
struct RoutineEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Bindable var routine: Routine
    @State private var picking = false
    @State private var expanded: Set<PersistentIdentifier> = []
    @State private var sorting = false
    @State private var replacing: RoutineItem?
    /// 第一帧只排看得见的几行，下一帧再补上输入框和下面的图表。一次排完要两三百毫秒，点了会像没反应
    @State private var isWhole = false
    private static let firstRows = 4
    @FocusState private var cell: SetCell?

    /// 第一个动作先打开，一眼看到每组都能改。一开始就定好，不等页面出现以后再改：那样整页要排两遍
    init(routine: Routine) {
        self.routine = routine
        _expanded = State(initialValue: Set(routine.sortedItems.prefix(1).map(\.persistentModelID)))
    }

    var body: some View {
        let items = routine.sortedItems
        NavigationStack {
            Group { if sorting { sortList(items) } else { editor(items) } }
                .navigationTitle(tr("编辑模板"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if items.count > 1 { Button(sorting ? tr("排好了") : tr("排序")) { sort(!sorting) } }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button(tr("完成")) { dismiss() }.fontWeight(.semibold) }
                    SetKeyboard(focus: $cell, editing: editing(items), unit: unit)
                }
                .sheet(isPresented: $picking) { NextFrame(color: .page) { NavigationStack { ExerciseListView(onPick: add) } } }
                .sheet(item: $replacing) { item in
                    if let exercise = item.exercise {
                        NavigationStack {
                            ReplaceExerciseView(exercise: exercise, used: items.compactMap(\.exercise)) { new in
                                RoutineService.replace(item, with: new)
                                replacing = nil
                            }
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { replacing = nil } } }
                        }
                    }
                }
                .onAppear { SharedRoutineStore.shared.isEditing = true }
                .task {
                    await nextFrame()
                    isWhole = true
                }
                .onDisappear {
                    save()
                    SharedRoutineStore.shared.isEditing = false
                }
        }
    }

    private func editor(_ items: [RoutineItem]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        NameField(tr("模板名称"), name: $routine.name).font(.title3.weight(.semibold)).frame(minHeight: 48).accessibilityLabel(tr("模板名称"))
                        Divider()
                        TextField(tr("模板说明（可不填）"), text: $routine.note, axis: .vertical).font(.callout).padding(.vertical, 12).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4).surface().tray()
                    if !items.isEmpty {
                        SmallHeader(tr("动作"), tr("\(items.count) 个动作 · \(items.reduce(0) { $0 + $1.sets }) 组 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟"))
                        VStack(spacing: 6) {
                            ForEach(isWhole ? items : Array(items.prefix(Self.firstRows))) { item in
                                // 删除动画期间行可能再刷新一次，不能读写已删除的对象
                                if item.isAvailable { row(item, items) }
                            }
                        }
                        .tray()
                    }
                    Button { picking = true } label: { Label(tr("添加动作"), systemImage: "plus") }.buttonStyle(MainButtonStyle(items.isEmpty ? .main : .quiet)).padding(.top, 14)
                    Text(items.isEmpty ? tr("先加动作，再一组一组定重量和次数。") : tr("重量空着，就用上次练同一组的重量。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.top, 12)
                    if isWhole {
                        ShareRoutineSection(routine: routine)
                        if !items.isEmpty {
                            SmallHeader(tr("涉及肌群"))
                            MuscleSetsView(sets: PlanMath.muscleSets(routine.shares)).card().tray()
                        }
                    }
                }
                .padding(14)
            }
            .scrollDismissesKeyboard(.interactively)
            .selectsNumbers()
            // 正在改的那一行一直露在键盘上面
            .onChange(of: cell) { _, new in
                guard let new else { return }
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    withAnimation(.snappy) { scroll.scrollTo(SetCell(item: new.item, set: new.set, field: .weight), anchor: .center) }
                }
            }
        }
        .pageBackground()
    }

    private func row(_ item: RoutineItem, _ items: [RoutineItem]) -> some View {
        EditablePlanRow(id: item.persistentModelID, item: binding(item), exercise: item.exercise, isExpanded: expanded.contains(item.persistentModelID), hasFields: isWhole, canLink: item !== items.last, focus: $cell) {
            withAnimation(.snappy) { if expanded.remove(item.persistentModelID) == nil { expanded.insert(item.persistentModelID) } }
        } replace: {
            cell = nil
            replacing = item
        } link: {
            relink(item, Supersets.linked)
        } unlink: {
            relink(item, Supersets.unlinked)
        } remove: {
            cell = nil
            expanded.remove(item.persistentModelID)
            withAnimation { RoutineService.remove(item, from: routine, in: context) }
        }
        .padding(12).surface()
    }

    private func sortList(_ items: [RoutineItem]) -> some View {
        PageList {
            Section {
                ForEach(items) { item in
                    if item.isAvailable { PlannedRow(item: item.planned, exercise: item.exercise) }
                }
                .onMove { from, to in
                    var items = routine.sortedItems
                    items.move(fromOffsets: from, toOffset: to)
                    for (i, item) in items.enumerated() where item.order != i { item.order = i }
                    RoutineService.normalizeSupersets(routine)
                }
            } footer: { Text(tr("按住右边的横线拖动。")) }
        }
        .environment(\.editMode, .constant(.active))
    }

    private func binding(_ item: RoutineItem) -> Binding<PlannedExercise> { Binding { item.isAvailable ? item.planned : .init("", sets: []) } set: { if item.isAvailable { item.take($0) } } }
    private func editing(_ items: [RoutineItem]) -> (Binding<PlannedExercise>, Exercise?)? {
        cell.flatMap { cell in items.first { $0.isAvailable && AnyHashable($0.persistentModelID) == cell.item } }.map { (binding($0), $0.exercise) }
    }

    private func sort(_ on: Bool) {
        cell = nil
        withAnimation { sorting = on }
    }

    private func add(_ exercise: Exercise) {
        let item = RoutineService.add(exercise, PlannedExercise(default: exercise), to: routine, in: context)
        // 立刻保存，让新动作的标识固定下来，展开状态才不会丢
        try? context.save()
        expanded.insert(item.persistentModelID)
    }

    private func save() {
        guard routine.isAvailable else { return }
        if routine.name.trimmingCharacters(in: .whitespaces).isEmpty { routine.name = trKey("未命名模板") }
        ProgramService.commit(context)
    }

    private func relink(_ item: RoutineItem, _ change: ([String], Int) -> [String]) {
        let items = routine.sortedItems
        guard let i = items.firstIndex(where: { $0 === item }) else { return }
        withAnimation { RoutineService.apply(change(items.map(\.supersetID), i), to: routine) }
    }
}

/// 可展开编辑的动作，模板和计划共用
struct EditablePlanRow: View {
    let id: AnyHashable
    @Binding var item: PlannedExercise
    let exercise: Exercise?
    let isExpanded: Bool
    /// 输入框还没排好时先空出地方，下面几行不跳
    var hasFields = true
    let canLink: Bool
    let focus: FocusState<SetCell?>.Binding
    let toggle: () -> Void
    let replace: () -> Void
    let link: () -> Void
    let unlink: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    HStack(spacing: 8) {
                        PlannedRow(item: item, exercise: exercise, isExpanded: isExpanded)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0)).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? tr("收起每一组") : tr("展开每一组"))
                Menu {
                    if !item.isUniform, let first = item.sets.firstIndex(where: { $0.kind != .warmup }) { Button(tr("每组都和第一组一样"), systemImage: "equal") { item.matchSets(to: first) } }
                    if exercise != nil { Button(tr("换动作"), systemImage: "arrow.left.arrow.right", action: replace) }
                    if canLink { Button(tr("和下一个动作组成超级组"), systemImage: "link", action: link) }
                    if !item.supersetID.isEmpty { Button(tr("移出超级组"), systemImage: "minus.circle", action: unlink) }
                    Button(tr("移除动作"), systemImage: "trash", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color.ink2).frame(width: 44, height: 44).contentShape(.rect)
                }
                .accessibilityLabel(tr("\(exercise?.displayName ?? tr("动作", "one"))选项"))
            }
            if isExpanded {
                if hasFields { PlanItemFields(id: id, exercise: exercise, item: $item, focus: focus) } else { Color.clear.frame(height: 116 + 50 * CGFloat(item.sets.count)) }
            }
        }
        // 超级组左侧的竖条
        .overlay(alignment: .leading) {
            if !item.supersetID.isEmpty { Capsule().fill(Color.accentColor).frame(width: 3).offset(x: -9).accessibilityHidden(true) }
        }
    }
}
