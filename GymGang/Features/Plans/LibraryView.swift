import SwiftData
import SwiftUI

private enum LibraryRoute: Hashable { case search, muscle(Muscle), routines, plans, program(Program) }

/// 「训练库」：找动作、模板和计划
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Query(sort: [SortDescriptor(\Routine.order), SortDescriptor(\Routine.createdAt)]) private var routines: [Routine]
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    @Query(filter: #Predicate<Exercise> { !$0.isArchived && !$0.isHidden }) private var exercises: [Exercise]
    @State private var group = MuscleGroup.chest
    @State private var editing: Routine?
    @State private var creatingExercise = false
    @State private var building = false
    @State private var importing = false
    @State private var request: StartRequest?

    /// 训练的人习惯的五个部位
    private enum MuscleGroup: String, CaseIterable, Identifiable {
        case chest, back, legs, shoulders, arms
        var id: String { rawValue }
        var title: String {
            switch self {
            case .chest: Muscle.chest.title
            case .back: Muscle.back.title
            case .legs: Muscle.legs.title
            case .shoulders: Muscle.shoulders.title
            case .arms: tr("手臂")
            }
        }
        var muscles: [Muscle] {
            switch self {
            case .chest: [.chest]
            case .back: [.back, .traps]
            case .legs: [.legs, .glutes, .calves]
            case .shoulders: [.shoulders]
            case .arms: [.biceps, .triceps, .forearms]
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(tr("训练库")) { addMenu }
                NavigationLink(value: LibraryRoute.search) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").accessibilityHidden(true)
                        Text(tr("搜动作、肌群、器材"))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.ink2)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Color.fill, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(MuscleGroup.allCases) { item in
                            Button(item.title) { withAnimation(.snappy(duration: 0.2)) { group = item } }.buttonStyle(.pill(on: item == group)).accessibilityAddTraits(item == group ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -20)
                .padding(.top, 14)
                NavigationLink(value: LibraryRoute.muscle(group.muscles[0])) {
                    VStack(spacing: 6) {
                        MuscleMapView(primary: group.muscles).frame(height: 230)
                        Text(tr("看\(group.title)的 \(exercises.filter { group.muscles.contains($0.muscle) }.count) 个动作")).font(.callout.weight(.semibold)).foregroundStyle(Color.link).frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.top, 14)

                SmallHeader(tr("我的模板", "list"))
                ForEach(routines.prefix(6)) { routine in
                    HStack(spacing: 0) {
                        Button { editing = routine } label: { row(routine) }.buttonStyle(.plain).accessibilityHint(tr("编辑模板"))
                        Button { request = .routine(routine) } label: { Image(systemName: "play.fill").font(.body).foregroundStyle(Color.ink).frame(width: 48, height: 48).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .disabled(routine.sortedItems.isEmpty)
                            .accessibilityLabel(tr("开始\(routine.displayName)"))
                            .padding(.trailing, -12)
                    }
                }
                if routines.isEmpty { Text(tr("把常练的动作存成模板，下次一点就能开始。")).font(.subheadline).foregroundStyle(Color.ink2).padding(.vertical, 6) }
                NavigationLink(value: LibraryRoute.routines) { more(routines.isEmpty ? tr("新建模板") : tr("管理全部模板"), "square.stack") }.buttonStyle(.plain)

                SmallHeader(tr("计划"))
                if let program = programs.first {
                    let progress = program.progress
                    NavigationLink(value: LibraryRoute.program(program)) {
                        PlainRow(title: program.displayName, detail: tr("第 \(program.currentWeek) 周，已完成 \(progress.done) / \(progress.total) 次")) {
                            Image(systemName: "calendar").font(.title3).foregroundStyle(Color.ink).frame(width: 44)
                        }
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: LibraryRoute.plans) { more(programs.isEmpty ? tr("选一个计划") : tr("看别的计划"), "list.bullet.rectangle") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .pageBackground()
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle(tr("训练库"))
        .startsTraining($request)
        .sheet(item: $editing, onDismiss: removeEmptyDrafts) { RoutineEditorView(routine: $0) }
        .sheet(isPresented: $creatingExercise) { ExerciseEditorView(draft: ExerciseDraft(muscle: group.muscles[0])) { _ in } }
        .navigationDestination(isPresented: $building) { PlanBuilderView() }
        // 不用 NavigationLink { 页面 }：那样打开的页面如果自己还会再打开下一页，会不停重画
        .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .search: ExerciseListView(muscle: nil, searches: true)
            case .muscle(let muscle): ExerciseListView(muscle: muscle)
            case .routines: PlansHomeView(showing: .routines)
            case .plans: PlansHomeView(showing: .library)
            case .program(let program): ActiveProgramView(program: program)
            }
        }
        .routineImporter(isPresented: $importing) {}
        .onAppear { ProgramService.sync(in: context) }
    }

    private var addMenu: some View {
        Menu {
            Button(tr("新建动作"), systemImage: "dumbbell") { creatingExercise = true }
            Button(tr("新建模板"), systemImage: "square.and.pencil") { editing = RoutineService.create(name: trKey("新模板"), in: context) }
            Button(tr("智能定制计划"), systemImage: "wand.and.stars") { building = true }
            Button(tr("从文件导入模板"), systemImage: "square.and.arrow.down") { importing = true }
        } label: { Image(systemName: "plus").font(.title2.weight(.medium)).foregroundStyle(Color.ink).frame(width: 48, height: 48).contentShape(.rect) }
            .accessibilityLabel(tr("新建"))
            .padding(.trailing, -12)
    }

    private func row(_ routine: Routine) -> some View {
        let items = routine.sortedItems, first = items.first
        return PlainRow(title: routine.displayName, detail: items.isEmpty ? tr("还没有动作") : tr("\(items.count) 个动作 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟")) {
            GearThumb(first?.exercise, kg: first.flatMap { $0.weightKg > 0 ? $0.weightKg : nil }, unit: unit)
        }
    }
    private func more(_ title: String, _ symbol: String) -> some View {
        PlainRow(title: title, height: 54) { Image(systemName: symbol).font(.title3).foregroundStyle(Color.ink).frame(width: 44) }
    }

    /// 新建后什么都没填就关掉，不留下空模板
    private func removeEmptyDrafts() {
        for routine in routines where [trKey("新模板"), trKey("未命名模板")].contains(routine.name) && routine.note.isEmpty && routine.sortedItems.isEmpty { context.delete(routine) }
        ProgramService.commit(context)
    }
}
