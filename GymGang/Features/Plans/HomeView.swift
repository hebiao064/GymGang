import SwiftData
import SwiftUI

/// 从训练库进来：内置计划 / 个人模板
struct PlansHomeView: View {
    enum Page { case library, routines }

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @State private var page: Page?
    @State private var editing: Routine?
    @State private var importing = false
    @State private var showBuilder = false
    @State private var sorting = false

    init(showing page: Page? = nil) { _page = State(initialValue: page) }

    var body: some View {
        Group {
            switch page {
            case .library: PlanLibraryView(showBuilder: $showBuilder)
            case .routines: RoutineListView(routines: routines, editing: $editing, sorting: $sorting, create: create)
            case nil: Color.clear
            }
        }
        .navigationTitle(tr("计划和模板"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(tr("计划和模板"), selection: Binding(get: { page ?? .library }, set: { page = $0 })) {
                    Text(tr("内置计划")).tag(Page.library)
                    Text(tr("个人模板")).tag(Page.routines)
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .sheet(item: $editing, onDismiss: removeEmptyDrafts) { RoutineEditorView(routine: $0) }
        .navigationDestination(isPresented: $showBuilder) { PlanBuilderView() }
        .routineImporter(isPresented: $importing) { page = .routines }
        .onAppear {
            // 有自己模板的人先看模板，新用户先看内置计划
            if page == nil { page = routines.isEmpty ? .library : .routines }
            ProgramService.sync(in: context)
        }
        .onChange(of: phase) { if phase == .active { ProgramService.sync(in: context) } }
    }

    private var menu: some View {
        Menu(tr("添加"), systemImage: "plus") {
            Button(tr("新建模板"), systemImage: "square.and.pencil", action: create)
            Button(tr("智能定制计划"), systemImage: "wand.and.stars") { showBuilder = true }
            Button(tr("从文件导入模板"), systemImage: "square.and.arrow.down") { importing = true }
            if !routines.isEmpty {
                Divider()
                if routines.count > 1 {
                    Button(sorting ? tr("结束排序") : tr("调整模板顺序"), systemImage: "arrow.up.arrow.down") {
                        page = .routines
                        withAnimation { sorting.toggle() }
                    }
                }
                RoutineExportLink(title: tr("导出全部模板"), routines: routines)
            }
        }
    }

    private func create() {
        page = .routines
        editing = RoutineService.create(name: trKey("新模板"), in: context)
    }

    /// 新建后什么都没填就关掉，不留下空模板
    private func removeEmptyDrafts() {
        for routine in routines where [trKey("新模板"), trKey("未命名模板")].contains(routine.name) && routine.note.isEmpty && routine.sortedItems.isEmpty { context.delete(routine) }
        ProgramService.commit(context)
    }
}

/// 启用中的计划入口
struct ActiveProgramCard: View {
    let program: Program

    var body: some View {
        let progress = program.progress
        NavigationLink { ActiveProgramView(program: program) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("进行中的计划")).font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                Text(program.displayName).font(.title3.bold()).multilineTextAlignment(.leading)
                ProgressView(value: progress.fraction).accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline) {
                    Text(tr("第 \(program.currentWeek) 周 · 已完成 \(progress.done)/\(progress.total) 次"))
                    Spacer(minLength: 8)
                    if let next = program.nextDay { Text(tr("\(next.isOverdue ? tr("已过期") : next.date.relativePlanText)：\(next.displayTitle)")).multilineTextAlignment(.trailing) } else { Text(tr("全部完成")) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .card()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // 卡片自己画了箭头，列表里不再重复显示
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 内置计划

private struct PlanLibraryView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @Query(filter: #Predicate<Program> { !$0.isActive }, sort: \Program.createdAt, order: .reverse) private var past: [Program]
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil }) private var running: [Workout]
    @AppStorage(Pref.gender) private var gender = Gender.male
    @State private var category: PlanTemplate.Category?
    @Binding var showBuilder: Bool

    private var columns: [GridItem] {
        typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)]
    }

    var body: some View {
        let selected = category ?? (gender == .female ? .muscleFemale : .muscleMale)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let workout = running.first { RunningWorkoutCard(workout: workout) } else if let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost) }
                if let program = programs.first { ActiveProgramCard(program: program) }
                HStack(alignment: .top, spacing: 12) {
                    Button { showBuilder = true } label: { tile(tr("智能定制"), tr("按目标和器材生成"), "wand.and.stars") }
                    NavigationLink { PlanGuideView() } label: { tile(tr("怎么选计划"), tr("三步找到合适的"), "questionmark.circle") }
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
                ChipPicker(options: PlanTemplate.Category.allCases.map { ($0, $0.title) }, selection: Binding(get: { selected }, set: { category = $0 }))
                ForEach(ProgramLibrary.templates(in: selected), id: \.level) { group in
                    SectionTitle(group.level.title).padding(.top, 4)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(group.items) { template in
                            NavigationLink { PlanTemplateView(template: template) } label: {
                                PlanCover(template: template, isActive: programs.first?.sourceKey == template.key)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !past.isEmpty {
                    NavigationLink { PastProgramsView() } label: {
                        HStack {
                            Label(tr("以前的计划"), systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Text("\(past.count)").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .card()
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .pageBackground()
    }

    private func tile(_ title: String, _ detail: String, _ image: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: image).font(.title2).foregroundStyle(Color.accentColor).accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .card(padding: 14)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
