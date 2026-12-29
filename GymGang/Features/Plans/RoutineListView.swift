import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 个人模板列表
struct RoutineListView: View {
    @Environment(\.modelContext) private var context
    let routines: [Routine]
    @Binding var editing: Routine?
    @Binding var sorting: Bool
    let create: () -> Void

    @State private var request: StartRequest?
    @State private var deleting: Routine?

    var body: some View {
        PageList {
            if routines.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(tr("还没有模板")).font(.headline)
                        Text(tr("把常练的动作存成模板，下次一点就能开始。也可以从内置计划里存一天过来。"))
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(tr("新建模板"), action: create).buttonStyle(.main)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            }
            if !routines.isEmpty { Section { ForEach(routines) { row($0) }.onMove(perform: move) } }
        }
        .listSectionSpacing(12)
        .contentMargins(.top, 12, for: .scrollContent)
        .environment(\.editMode, .constant(sorting ? .active : .inactive))
        .figuresMove(!sorting)
        .bottomBar { if sorting { Button(tr("排好了")) { withAnimation { sorting = false } } } }
        .startsTraining($request)
        .alert(tr("删除「\(deleting?.displayName ?? "")」？"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { routine in
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除"), role: .destructive) { RoutineService.delete(routine, in: context) }
        } message: { _ in Text(tr("训练历史不受影响，模板删除后无法恢复。")) }
    }

    // MARK: 行

    private func row(_ routine: Routine) -> some View {
        let items = routine.sortedItems
        let names = items.compactMap { $0.exercise?.displayName }
        let muscles = PlanMath.muscleSets(routine.shares)
        let muscleNames = PlanMath.ranked(muscles).prefix(4).map(\.muscle.title).joined(separator: tr("、"))
        return HStack(spacing: 12) {
            Button { editing = routine } label: {
                HStack(spacing: 12) {
                    ExerciseThumb(exercise: items.lazy.compactMap(\.exercise).first { MotionSubject($0) != nil } ?? items.first?.exercise, size: 64, moves: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(routine.displayName).font(.headline)
                        MuscleLine(sets: muscles)
                        Text(names.isEmpty ? tr("还没有动作") : names.joined(separator: tr("、"))).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        if !items.isEmpty {
                            Text(tr("\(items.count) 个动作 · 约 \(PlanMath.minutes(items.map(\.planned))) 分钟")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("\(routine.displayName)，\(names.isEmpty ? tr("还没有动作") : tr("练\(muscleNames)，\(names.joined(separator: tr("、")))"))"))
            .accessibilityHint(tr("编辑模板"))
            if !sorting {
                Button(tr("开始")) { request = .routine(routine) }
                    .buttonStyle(MainButtonStyle(height: 38))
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
        if !routine.sortedItems.isEmpty {
            RoutineTextLink(routine: routine)
            RoutineExportLink(title: tr("导出文件"), routines: [routine])
        }
        Divider()
        Button(tr("删除"), systemImage: "trash", role: .destructive) { deleting = routine }
    }

    // MARK: 操作

    private func move(_ from: IndexSet, _ to: Int) {
        var items = routines
        items.move(fromOffsets: from, toOffset: to)
        for (i, routine) in items.enumerated() where routine.order != i { routine.order = i }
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
