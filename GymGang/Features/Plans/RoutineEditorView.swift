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
    /// 按住一个动作拖着换顺序
    @State private var mover = RowMover(spacing: 6)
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
                    _ = mover.drop(cancelled: true)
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
                        SmallHeader(tr("动作"), tr("\(items.count) 个动作 · \(items.reduce(0) { $0 + $1.sets }) 组 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟")).padding(.top, mover.gapAbove)
                        VStack(spacing: 6) {
                            ForEach(Array((isWhole ? items : Array(items.prefix(Self.firstRows))).enumerated()), id: \.element.persistentModelID) { i, item in
                                // 删除动画期间行可能再刷新一次，不能读写已删除的对象
                                if item.isAvailable {
                                    row(item, at: i, in: items).movable(item.persistentModelID, at: i, by: mover, canMove: isWhole && items.count > 1) { move($0) }
                                }
                            }
                        }
                        .moves(mover)
                        .tray()
                        .padding(.bottom, mover.gapBelow)
                        .onChange(of: items.map(\.persistentModelID), initial: true) { mover.ids = $1 }
                        .onChange(of: mover.lifted == nil) { if !$1 { cell = nil } }
                    }
                    Button { picking = true } label: { Label(tr("添加动作"), systemImage: "plus") }.buttonStyle(MainButtonStyle(items.isEmpty ? .main : .quiet)).padding(.top, 14)
                    Text(items.isEmpty ? tr("先加动作，再一组一组定重量和次数。") : items.count > 1 ? tr("重量空着，就用上次练同一组的重量。按住动作可以拖着换顺序。") : tr("重量空着，就用上次练同一组的重量。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.top, 12)
                    if isWhole {
                        ShareRoutineSection(routine: routine)
                        if !items.isEmpty {
                            SmallHeader(tr("涉及肌群"))
                            MusclesAfter(sets: PlanMath.muscleSets(routine.shares)).card().tray()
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

    private func row(_ item: RoutineItem, at i: Int, in items: [RoutineItem]) -> some View {
        EditablePlanRow(id: item.persistentModelID, item: binding(item), exercise: item.exercise, isExpanded: expanded.contains(item.persistentModelID), hasFields: isWhole, isMoving: mover.lifted != nil, canLink: item !== items.last, focus: $cell) {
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
        .onHeadHeight { mover.short[item.persistentModelID] = $0 + 24 }
        .onMove(up: i > 0 ? { stepped(item, from: i, to: i - 1) } : nil, down: i < items.count - 1 ? { stepped(item, from: i, to: i + 1) } : nil)
        // 裁在卡片里：收起、展开时每一组不会叠到下面的卡片上
        .padding(12).clipShape(.rect(cornerRadius: 18)).surface(mover.lifted == AnyHashable(item.persistentModelID) ? .raised : .fill2)
    }

    private func move(_ move: (from: Int, to: Int)) {
        if move.from != move.to { RoutineService.move(routine, from: [move.from], to: move.to > move.from ? move.to + 1 : move.to) }
    }
    /// 读屏里的「上移」「下移」
    private func stepped(_ item: RoutineItem, from: Int, to: Int) {
        withAnimation(Moves.slide) { move((from, to)) }
        AccessibilityNotification.Announcement(tr("现在排第 \(to + 1)")).post()
    }

    private func sortList(_ items: [RoutineItem]) -> some View {
        PageList {
            Section {
                ForEach(items) { item in
                    if item.isAvailable { PlannedRow(item: item.planned, exercise: item.exercise) }
                }
                .onMove { RoutineService.move(routine, from: $0, to: $1) }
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

/// 人体图和图表重画一次不便宜。加减组时让那一组先动，滑完了这里再跟上，连着点只画最后一次；收起、展开动作时不重画
private struct MusclesAfter: View {
    let sets: [Muscle: Double]
    @State private var shown: [Muscle: Double]?

    var body: some View {
        MuscleSetsView(sets: shown ?? sets)
            .task(id: sets) {
                if shown != nil {
                    try? await Task.sleep(for: .milliseconds(250))
                    if Task.isCancelled { return }
                }
                withAnimation(.snappy(duration: 0.2)) { shown = sets }
            }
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
    /// 正在拖着排顺序：都收成一行
    var isMoving = false
    let canLink: Bool
    let focus: FocusState<SetCell?>.Binding
    let toggle: () -> Void
    let replace: () -> Void
    let link: () -> Void
    let unlink: () -> Void
    let remove: () -> Void
    private var headHeight: ((CGFloat) -> Void)?
    private var moveUp: (() -> Void)?, moveDown: (() -> Void)?

    init(id: AnyHashable, item: Binding<PlannedExercise>, exercise: Exercise?, isExpanded: Bool, hasFields: Bool = true, isMoving: Bool = false, canLink: Bool, focus: FocusState<SetCell?>.Binding,
         toggle: @escaping () -> Void, replace: @escaping () -> Void, link: @escaping () -> Void, unlink: @escaping () -> Void, remove: @escaping () -> Void) {
        (self.id, _item, self.exercise, self.isExpanded, self.hasFields, self.isMoving, self.canLink, self.focus) = (id, item, exercise, isExpanded, hasFields, isMoving, canLink, focus)
        (self.toggle, self.replace, self.link, self.unlink, self.remove) = (toggle, replace, link, unlink, remove)
    }

    /// 收成一行有多高
    func onHeadHeight(_ action: @escaping (CGFloat) -> Void) -> Self {
        var row = self
        row.headHeight = action
        return row
    }
    /// 读屏里可以上移、下移；nil 表示已经到头
    func onMove(up: (() -> Void)?, down: (() -> Void)?) -> Self {
        var row = self
        (row.moveUp, row.moveDown) = (up, down)
        return row
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    HStack(spacing: 8) {
                        PlannedRow(item: item, exercise: exercise, isExpanded: isExpanded)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                            .rotationEffect(.degrees(isExpanded && !isMoving ? 180 : 0)).accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? tr("收起每一组") : tr("展开每一组"))
                .accessibilityActions {
                    if let moveUp { Button(tr("上移"), action: moveUp) }
                    if let moveDown { Button(tr("下移"), action: moveDown) }
                }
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
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headHeight?($0) }
            if isExpanded, !isMoving {
                if hasFields { PlanItemFields(id: id, exercise: exercise, item: $item, focus: focus) } else { Color.clear.frame(height: 116 + 50 * CGFloat(item.sets.count)) }
            }
        }
        // 超级组左侧的竖条
        .overlay(alignment: .leading) {
            if !item.supersetID.isEmpty { Capsule().fill(Color.accentColor).frame(width: 3).offset(x: -9).accessibilityHidden(true) }
        }
    }
}
