import SwiftData
import SwiftUI

/// 全部个人模板：排序、导入导出
struct RoutinesHomeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @State private var editing: Routine?
    @State private var importing = false
    @State private var sorting = false

    var body: some View {
        RoutineListView(routines: routines, editing: $editing, sorting: $sorting, create: create)
            .navigationTitle(tr("我的模板", "list"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
            .sheet(item: $editing, onDismiss: { RoutineService.removeEmptyDrafts(in: context) }) { routine in NextFrame(color: .page) { RoutineEditorView(routine: routine) } }
            .routineImporter(isPresented: $importing) {}
    }

    private var menu: some View {
        Menu(tr("添加"), systemImage: "plus") {
            Button(tr("新建模板"), systemImage: "square.and.pencil", action: create)
            Button(tr("从文件导入模板"), systemImage: "square.and.arrow.down") { importing = true }
            if !routines.isEmpty {
                Divider()
                if routines.count > 1 { Button(sorting ? tr("结束排序") : tr("调整模板顺序"), systemImage: "arrow.up.arrow.down") { withAnimation { sorting.toggle() } } }
                RoutineExportLink(title: tr("导出全部模板"), routines: routines)
            }
        }
    }

    private func create() { editing = RoutineService.create(name: trKey("新模板"), in: context) }
}

extension RoutineService {
    /// 新建后什么都没填就关掉，不留下空模板
    static func removeEmptyDrafts(in context: ModelContext) {
        let names = [trKey("新模板"), trKey("未命名模板")]
        for routine in (try? context.fetch(FetchDescriptor<Routine>())) ?? [] where names.contains(routine.name) && routine.note.isEmpty && routine.sortedItems.isEmpty { context.delete(routine) }
        ProgramService.commit(context)
    }
}

/// 开始之前先看一眼里面有什么。自己的和朋友的模板共用
struct RoutinePage<Bar: View, Leading: View, Trailing: View>: View {
    let title: String
    /// 朋友的模板写明是谁的
    var source: MomentPerson?
    let items: [(plan: PlannedExercise, exercise: Exercise?)]
    @ViewBuilder let bar: Bar
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    private var hasWeights: Bool { items.contains { $0.plan.sets.contains { $0.weightKg > 0 } } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        if let source { Avatar(person: source, size: 28) }
                        let summary = tr("\(items.count) 个动作，约 \(PlanMath.minutes(items.map(\.plan))) 分钟")
                        Text(source.map { tr("\($0.shownName)的模板，\(summary)") } ?? summary).font(.subheadline).foregroundStyle(Color.ink2)
                    }
                    .padding(.horizontal, 8).padding(.bottom, 10)
                    VStack(spacing: 6) { ForEach(Array(items.enumerated()), id: \.offset) { _, item in PlannedRow(item: item.plan, exercise: item.exercise).padding(.vertical, 3) } }.card(padding: 12).tray()
                    if source != nil { Text((hasWeights ? tr("这是 TA 的重量。") : "") + tr("你练的时候，重量按自己上次的来，没练过的先空着。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.top, 10) }
                }
                .padding(14)
            }
            .pageBackground()
            .bottomBar { bar }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { leading }
                ToolbarItem(placement: .primaryAction) { trailing }
            }
        }
    }
}

/// 点模板打开的弹窗：先看里面有什么，点「编辑」就在原地换成编辑页。
/// 不能关掉预览再开一个新的：要等旧的收完、新的升起来，多花一秒
struct RoutineSheet: View {
    let routine: Routine
    /// 还有一场没练完，不能开始
    let onBusy: (StartRequest) -> Void
    let onEdit: () -> Void
    @State private var request: StartRequest?
    @State private var isEditing = false
    @State private var height = PresentationDetent.medium

    var body: some View {
        ZStack {
            if isEditing { RoutineEditorView(routine: routine).transition(.opacity) } else {
                NextFrame { RoutinePreview(routine: routine, onStart: { request = .routine(routine) }, onEdit: edit) }.transition(.opacity)
            }
        }
        .presentationDetents(isEditing ? [.large] : [.medium, .large], selection: $height)
        .presentationBackground(Color.page)
        .startsTrainingOverSheet($request, busy: onBusy)
    }

    /// 弹窗先升上去，手指一抬就有反应；里面的内容下一帧再换
    private func edit() {
        height = .large
        onEdit()
        Task {
            await nextFrame()
            withAnimation(.easeOut(duration: 0.15)) { isEditing = true }
            AccessibilityNotification.ScreenChanged().post()
        }
    }
}

struct RoutinePreview: View {
    @Environment(\.dismiss) private var dismiss
    let routine: Routine
    let onStart: () -> Void
    let onEdit: () -> Void

    var body: some View {
        let items = routine.sortedItems
        RoutinePage(title: routine.displayName, items: items.map { ($0.planned, $0.exercise) }) {
            Button(tr("开始"), action: onStart).buttonStyle(.main).disabled(items.isEmpty).accessibilityLabel(tr("开始\(routine.displayName)"))
        } leading: { Button(tr("取消")) { dismiss() } } trailing: { Button(tr("编辑"), action: onEdit) }
    }
}

/// 进行中的计划：第几周，还剩几次
struct ProgramProgressLabel: View {
    let program: Program
    var body: some View {
        let progress = program.progress
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(program.displayName).font(.headline).multilineTextAlignment(.leading)
                    Text(tr("第 \(program.currentWeek) 周，已完成 \(progress.done) / \(progress.total) 次")).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3).accessibilityHidden(true)
            }
            ProgressView(value: progress.fraction).tint(.done).accessibilityHidden(true)
        }
        .foregroundStyle(Color.ink)
        .card()
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 训练页的「官方」：内置计划。页面都用值跳转，见 TrainingRoute
struct PlanShelf: View {
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @Query(filter: #Predicate<Program> { !$0.isActive }) private var past: [Program]
    @AppStorage(Pref.gender) private var gender = Gender.male
    @State private var category: PlanTemplate.Category?
    @Binding var building: Bool

    var body: some View {
        let selected = category ?? (gender == .female ? .muscleFemale : .muscleMale)
        VStack(alignment: .leading, spacing: 0) {
            if let program = programs.first { NavigationLink(value: TrainingRoute.program(program)) { ProgramProgressLabel(program: program) }.buttonStyle(.plain).tray().padding(.bottom, 12) }
            ChipPicker(options: PlanTemplate.Category.allCases.map { ($0, $0.title) }, selection: Binding(get: { selected }, set: { category = $0 })).padding(.horizontal, 2)
            ForEach(ProgramLibrary.templates(in: selected), id: \.level) { group in
                SmallHeader(group.level.title)
                TileTray {
                    ForEach(group.items) { template in
                        NavigationLink(value: TrainingRoute.template(template)) { PlanCover(template: template, isActive: programs.first?.sourceKey == template.key) }.buttonStyle(.plain)
                    }
                }
            }
            VStack(spacing: 0) {
                Button { building = true } label: { row(tr("智能定制"), tr("按目标和器材生成"), "wand.and.stars") }
                Divider()
                NavigationLink(value: TrainingRoute.guide) { row(tr("怎么选计划"), tr("三步找到合适的"), "questionmark.circle") }
                if !past.isEmpty {
                    Divider()
                    NavigationLink(value: TrainingRoute.past) { row(tr("以前的计划"), "\(past.count)", "clock.arrow.circlepath") }
                }
            }
            .buttonStyle(.plain)
            .card(padding: 12)
            .tray()
            .padding(.top, 16)
        }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String) -> some View {
        PlainRow(title: title, detail: detail) { Image(systemName: symbol).font(.title3).foregroundStyle(Color.link).frame(width: 36) } trailing: {
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3).accessibilityHidden(true)
        }
    }
}
