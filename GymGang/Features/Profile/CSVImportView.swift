import SwiftData
import SwiftUI

/// CSV 导入前的预览：统计、单位、动作对应关系
struct CSVImportView: View {
    private enum Phase { case loading, preview(WorkoutCSVStore.Preview), working, done([String]), failed(String) }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var appUnit = WeightUnit.kg
    let data: Data
    @State private var phase = Phase.loading
    /// 文件没写单位时由用户选择
    @State private var unit: WeightUnit?
    /// 用户手动指定的对应动作，换单位重新解析后仍然有效
    @State private var chosen: [String: WorkoutCSVStore.Match] = [:]
    @State private var picking: WorkoutCSVStore.Match?

    private var assumedUnit: WeightUnit { unit ?? (appUnit == .lb ? .lb : .kg) }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .loading: ProgressView(tr("正在解析"))
                case .preview(let preview): form(preview)
                case .working: ProgressView(tr("正在导入")).controlSize(.large)
                case .done(let lines): JobResultView(title: tr("导入完成"), lines: lines)
                case .failed(let text): JobResultView(title: tr("没有导入"), lines: [text], isFailed: true)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pageBackground()
            .navigationTitle(tr("导入训练"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(isWorking)
        .task(id: assumedUnit) { await load() }
        .sheet(item: $picking) { match in
            NavigationStack {
                ExerciseListView { exercise in
                    set(WorkoutCSVStore.Match(name: match.name, exerciseID: exercise.id, exerciseName: exercise.displayName, sets: match.sets))
                }
            }
        }
    }

    private var isWorking: Bool { if case .working = phase { true } else { false } }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        switch phase {
        case .loading, .preview: ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
        case .done, .failed: ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } }
        case .working: ToolbarItem(placement: .principal) { Text(tr("导入训练")).font(.headline) }
        }
        if case .preview(let preview) = phase {
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("导入")) { start(preview) }.disabled(preview.new.isEmpty).fontWeight(.semibold)
            }
        }
    }

    private func form(_ preview: WorkoutCSVStore.Preview) -> some View {
        PageForm {
            Section {
                LabeledContent(tr("来源"), value: preview.file.source.title)
                LabeledContent(tr("将导入"), value: tr("\(preview.new.count) 次训练，\(preview.setCount) 组"))
                if let first = preview.new.first, let last = preview.new.last {
                    LabeledContent(tr("日期"), value: BackupText.span(first.start, last.start))
                }
                if preview.duplicates > 0 { LabeledContent(tr("已有，跳过"), value: tr("\(preview.duplicates) 次训练")) }
                if preview.file.skippedRows > 0 { LabeledContent(tr("无法识别或没有内容"), value: tr("\(preview.file.skippedRows) 行")) }
            } footer: {
                if preview.new.isEmpty { Text(tr("文件里的训练本机都已经有了。")) } else { Text(tr("开始时间在同一分钟的视为同一次训练。")) }
            }

            if preview.file.isUnitAssumed {
                Section {
                    Picker(tr("重量单位"), selection: Binding { assumedUnit } set: { unit = $0 }) {
                        Text(tr("公斤")).tag(WeightUnit.kg)
                        Text(tr("磅")).tag(WeightUnit.lb)
                    }
                    .pickerStyle(.segmented)
                } header: { Text(tr("文件里的重量单位")) } footer: { Text(tr("这份文件没有写明单位，请选择导出时使用的单位。")) }
            }

            let new = preview.matches.filter { $0.exerciseID == nil }, matched = preview.matches.filter { $0.exerciseID != nil }
            if !new.isEmpty {
                Section {
                    ForEach(new) { row($0) }
                } header: { Text(tr("将新建的动作（\(new.count)）")) } footer: { Text(tr("动作库里没有同名的动作。点一下可以改为对应到已有动作。")) }
            }
            if !matched.isEmpty {
                Section(tr("已对应的动作（\(matched.count)）")) { ForEach(matched) { row($0) } }
            }
            if !preview.new.isEmpty {
                Section(tr("最近的训练")) {
                    ForEach(Array(preview.new.suffix(5).reversed().enumerated()), id: \.offset) { _, w in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(w.name).lineLimit(1)
                            Text(tr("\(BackupText.time(w.start)) · \(w.setCount) 组")).font(.caption).foregroundStyle(.secondary)
                            Text(w.exercises.map(\.name).joined(separator: tr("、"))).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func row(_ match: WorkoutCSVStore.Match) -> some View {
        Menu {
            Button(tr("选择已有动作"), systemImage: "magnifyingglass") { picking = match }
            if match.exerciseID != nil {
                Button(tr("改为新建动作"), systemImage: "plus") { set(WorkoutCSVStore.Match(name: match.name, sets: match.sets)) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(match.exerciseID == nil ? match.name : match.exerciseName).foregroundStyle(Color.primary)
                    if match.exerciseID != nil, match.name != match.exerciseName { Text(match.name).font(.caption).foregroundStyle(Color.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer()
                Text(tr("\(match.sets) 组")).font(.subheadline).foregroundStyle(Color.secondary)
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Color(.tertiaryLabel)).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
    }

    private func set(_ match: WorkoutCSVStore.Match) {
        chosen[match.name] = match
        if case .preview(let preview) = phase { phase = .preview(applyingChoices(preview)) }
    }

    private func applyingChoices(_ preview: WorkoutCSVStore.Preview) -> WorkoutCSVStore.Preview {
        var p = preview
        p.matches = p.matches.map { m in
            guard var c = chosen[m.name] else { return m }
            c.sets = m.sets
            return c
        }
        return p
    }

    private func load() async {
        // 导入开始后不再重新解析
        switch phase {
        case .loading, .preview: break
        default: return
        }
        do {
            let preview = try await BackupActions.previewCSV(data, assuming: assumedUnit, in: context)
            if !Task.isCancelled { phase = .preview(applyingChoices(preview)) }
        } catch {
            if !Task.isCancelled { phase = .failed(error.localizedDescription) }
        }
    }

    private func start(_ preview: WorkoutCSVStore.Preview) {
        phase = .working
        Task {
            do {
                let created = try await BackupActions.importCSV(preview, in: context)
                var lines = [tr("新增 \(preview.new.count) 次训练，\(preview.setCount) 组")]
                if created > 0 { lines.append(tr("新建 \(created) 个自定义动作，可以在动作库里修改分类")) }
                phase = .done(lines)
            } catch {
                phase = .failed(tr("\(error.localizedDescription)\n现有数据没有变化。"))
            }
        }
    }
}
