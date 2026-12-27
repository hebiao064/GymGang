import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 个人模板列表，按文件夹分组
struct RoutineListView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Workout> { $0.endedAt == nil }) private var running: [Workout]
    @Query(filter: #Predicate<Program> { $0.isActive }, sort: \Program.createdAt, order: .reverse) private var programs: [Program]
    let routines: [Routine]
    @Binding var editing: Routine?
    @Binding var sorting: Bool
    let create: () -> Void

    @State private var request: StartRequest?
    @State private var deleting: Routine?
    @State private var collapsed: Set<String> = []
    @State private var movingToNewFolder: Routine?
    @State private var renamingFolder: String?
    @State private var folderName = ""

    /// 没分组的在最前，文件夹按其中第一个模板的顺序排
    private var groups: [(folder: String, items: [Routine])] {
        var folders: [String] = []
        for r in routines where !folders.contains(r.folder) { folders.append(r.folder) }
        return (folders.filter(\.isEmpty) + folders.filter { !$0.isEmpty }).map { f in (f, routines.filter { $0.folder == f }) }
    }
    private var folders: [String] { groups.map(\.folder).filter { !$0.isEmpty } }

    var body: some View {
        List {
            Section {
                if let workout = running.first {
                    RunningWorkoutCard(workout: workout)
                } else {
                    if let lost = AccountStore.shared.lostWorkout { LostWorkoutCard(lost: lost) }
                    WideButton(title: tr("开始自由训练"), systemImage: "play.fill") { request = .free }
                }
                if let program = programs.first { ActiveProgramCard(program: program) }
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if routines.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(tr("还没有模板")).font(.headline)
                        Text(tr("把常练的动作存成模板，下次一点就能开始。也可以从内置计划里存一天过来。"))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(tr("新建模板"), action: create).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            }
            ForEach(groups, id: \.folder) { group in
                Section {
                    if !collapsed.contains(group.folder) {
                        ForEach(group.items) { routine in
                            row(routine)
                        }
                        .onMove { move(group.items, $0, $1) }
                    }
                } header: { header(group.folder, count: group.items.count) }
            }
        }
        .listSectionSpacing(12)
        .contentMargins(.top, 12, for: .scrollContent)
        .environment(\.editMode, .constant(sorting ? .active : .inactive))
        .safeAreaInset(edge: .bottom) {
            if sorting {
                WideButton(title: tr("排好了")) { withAnimation { sorting = false } }.padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
            }
        }
        .startsTraining($request)
        .alert(tr("删除「\(deleting?.displayName ?? "")」？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { routine in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除"), role: .destructive) { RoutineService.delete(routine, in: context) }
        } message: { _ in Text(tr("训练历史不受影响，模板删除后无法恢复。")) }
        .alert(tr("新建文件夹"), isPresented: Binding(get: { movingToNewFolder != nil }, set: { if !$0 { movingToNewFolder = nil } }), presenting: movingToNewFolder) { routine in
            TextField(tr("文件夹名称"), text: $folderName)
            Button(tr("取消"), role: .cancel) {}
            // 没填名字就不动，不能当成移出文件夹
            Button(tr("移入")) { if !trimmedFolder.isEmpty { setFolder(trimmedFolder, for: [routine]) } }
        }
        .alert(tr("重命名文件夹"), isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } }), presenting: renamingFolder) { folder in
            TextField(tr("文件夹名称"), text: $folderName)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存")) { if !trimmedFolder.isEmpty { setFolder(trimmedFolder, for: routines.filter { $0.folder == folder }) } }
        }
    }

    private var trimmedFolder: String { storedName(String(folderName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)), original: renamingFolder ?? "") }

    // MARK: 行

    private func row(_ routine: Routine) -> some View {
        let items = routine.sortedItems
        let names = items.compactMap { $0.exercise?.displayName }
        let muscles = PlanMath.muscleSets(routine.shares)
        let muscleNames = PlanMath.ranked(muscles).prefix(4).map(\.muscle.title).joined(separator: tr("、"))
        return HStack(spacing: 12) {
            Button { editing = routine } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(routine.displayName).font(.headline)
                    MuscleLine(sets: muscles)
                    Text(names.isEmpty ? tr("还没有动作") : names.joined(separator: tr("、"))).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if !items.isEmpty {
                        Text(tr("\(items.count) 个动作 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("\(routine.displayName)，\(names.isEmpty ? tr("还没有动作") : tr("练\(muscleNames)，\(names.joined(separator: tr("、")))"))"))
            .accessibilityHint(tr("编辑模板"))
            if !sorting {
                Button { request = .routine(routine) } label: { Text(tr("开始")).frame(minHeight: 30) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .fixedSize()
                    .disabled(names.isEmpty)
            }
        }
        .contextMenu { actions(routine) }
        .swipeActions(edge: .trailing) {
            Button(tr("删除"), systemImage: "trash") { deleting = routine }.tint(.red)
            Button(tr("复制", "duplicate"), systemImage: "plus.square.on.square") { RoutineService.duplicate(routine, in: context) }.tint(.indigo)
        }
        .accessibilityAction(named: tr("复制", "duplicate")) { RoutineService.duplicate(routine, in: context) }
        .accessibilityAction(named: tr("删除")) { deleting = routine }
    }

    @ViewBuilder
    private func actions(_ routine: Routine) -> some View {
        Button(tr("编辑"), systemImage: "pencil") { editing = routine }
        Button(tr("复制", "duplicate"), systemImage: "plus.square.on.square") { RoutineService.duplicate(routine, in: context) }
        Menu(tr("移到文件夹"), systemImage: "folder") {
            if !routine.folder.isEmpty { Button(tr("移出文件夹")) { setFolder("", for: [routine]) } }
            ForEach(folders.filter { $0 != routine.folder }, id: \.self) { folder in
                Button(trName(folder)) { setFolder(folder, for: [routine]) }
            }
            Button(tr("新建文件夹…"), systemImage: "folder.badge.plus") {
                folderName = ""
                movingToNewFolder = routine
            }
        }
        if !routine.sortedItems.isEmpty {
            RoutineTextLink(routine: routine)
            RoutineExportLink(title: tr("导出文件"), routines: [routine])
        }
        Divider()
        Button(tr("删除"), systemImage: "trash", role: .destructive) { deleting = routine }
    }

    @ViewBuilder
    private func header(_ folder: String, count: Int) -> some View {
        if folder.isEmpty {
            Text(tr("我的模板", "list")).font(.headline).foregroundStyle(.primary).textCase(nil)
        } else {
            HStack {
                Button {
                    withAnimation { if collapsed.remove(folder) == nil { collapsed.insert(folder) } }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                        Text(trName(folder)).font(.headline).foregroundStyle(.primary)
                        Text("\(count)").font(.subheadline).foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(collapsed.contains(folder) ? -90 : 0)).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("文件夹\(trName(folder))，\(count) 个模板"))
                .accessibilityHint(collapsed.contains(folder) ? tr("展开") : tr("收起"))
                Spacer()
                Menu(tr("文件夹选项"), systemImage: "ellipsis") {
                    Button(tr("重命名"), systemImage: "pencil") {
                        folderName = trName(folder)
                        renamingFolder = folder
                    }
                    Button(tr("取消分组"), systemImage: "folder.badge.minus") { setFolder("", for: routines.filter { $0.folder == folder }) }
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
            }
            .textCase(nil)
        }
    }

    // MARK: 操作

    private func setFolder(_ folder: String, for items: [Routine]) {
        for r in items { r.folder = folder }
        try? context.save()
    }

    /// 只在同一文件夹内移动，再给全部模板重新编号
    private func move(_ items: [Routine], _ from: IndexSet, _ to: Int) {
        var items = items
        items.move(fromOffsets: from, toOffset: to)
        let folder = items.first?.folder
        var order = 0
        for group in groups {
            for r in group.folder == folder ? items : group.items {
                r.order = order
                order += 1
            }
        }
        ProgramService.commit(context)
    }
}

// MARK: - 导出

// 单独成视图，菜单打开时才读取和拼接内容
private struct RoutineTextLink: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let routine: Routine
    var body: some View {
        ShareLink(item: RoutineTransfer.text(routine, unit: unit)) { Label(tr("分享文字"), systemImage: "text.alignleft") }
    }
}

struct RoutineExportLink: View {
    let title: String
    let routines: [Routine]
    var body: some View {
        let file = RoutineExport(routines)
        ShareLink(item: file, preview: SharePreview(file.name)) { Label(title, systemImage: "square.and.arrow.up") }
    }
}

// MARK: - 导入

private struct RoutineImporter: ViewModifier {
    @Environment(\.modelContext) private var context
    @Binding var isPresented: Bool
    let onImport: () -> Void
    @State private var pending: [RoutineTransfer.Template] = []
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    pending = try RoutineTransfer.decode(Data(contentsOf: url))
                } catch let error as RoutineTransfer.ImportError {
                    message = error.localizedDescription
                } catch {
                    message = tr("读取文件失败，请确认文件可以打开。")
                }
            }
            .alert(tr("导入 \(pending.count) 个模板？"), isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }), presenting: pending) { templates in
                Button(tr("取消"), role: .cancel) {}
                Button(tr("导入")) {
                    let created = RoutineTransfer.insert(templates, in: context)
                    onImport()
                    guard !created.isEmpty else { return }
                    let names = created.prefix(5).joined(separator: tr("、"))
                    Task {
                        // 等上一个提示框收起再弹
                        try? await Task.sleep(for: .seconds(0.5))
                        message = tr("动作库里没有「\(names)」\(created.count > 5 ? tr("等 \(created.count) 个动作") : "")，已新建为自定义动作。")
                    }
                }
            } message: { templates in
                Text(templates.prefix(6).map { tr("\(trName($0.name))（\($0.items.count) 个动作）") }.joined(separator: "\n") + tr("\n会新增到个人模板，不影响已有内容。"))
            }
            .alert(tr("模板导入"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } }), presenting: message) { _ in
                Button(tr("好")) {}
            } message: { Text($0) }
    }
}

extension View {
    func routineImporter(isPresented: Binding<Bool>, onImport: @escaping () -> Void) -> some View {
        modifier(RoutineImporter(isPresented: isPresented, onImport: onImport))
    }
}
