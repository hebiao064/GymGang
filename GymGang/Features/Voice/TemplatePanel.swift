import SwiftData
import SwiftUI

/// 说话面板里的模板：新建的列出全部动作，改现有的列改前改后
struct TemplateDraftCard: View {
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let draft: TemplateDraft
    let edit: () -> Void
    private var logger: VoiceLogger { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: edit) {
                HStack(spacing: 10) {
                    Text(title).font(.headline).foregroundStyle(Color.ink).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text(tr("编辑")).font(.subheadline).foregroundStyle(Color.link)
                }
                .frame(minHeight: 44)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(tr("改名字、动作和每一组"))
            .accessibilityIdentifier("editDraft")
            if !lines.isEmpty || !draft.doubts.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(lines) { line($0) }
                        ForEach(draft.doubts) { doubt($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 230)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let other = draft.otherName { sameName(other) }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .background(Color.fill, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("templateDraft")
    }

    private var title: String {
        let name = trName(draft.name)
        if let rename = draft.rename { return tr("「\(trName(rename.old))」改名叫「\(name)」") }
        return draft.isNew ? tr("新模板「\(name)」") : tr("「\(name)」这样改？")
    }
    private var lines: [TemplateDraft.Line] { draft.isNew ? draft.rows.map { .kept($0) } : draft.changes }

    @ViewBuilder private func line(_ line: TemplateDraft.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch line {
            case .kept(let row): name(row); numbers(row.detail(unit))
            case .added(let row): name(row); numbers(tr("加上 \(row.detail(unit))"))
            case .removed(let row): Text(row.exercise.displayName).strikethrough().foregroundStyle(Color.ink2).accessibilityLabel(tr("去掉 \(row.exercise.displayName)"))
            case .changed(let row, let old):
                let showsRest = row.plan.restSeconds != old.plan.restSeconds
                if row.exercise !== old.exercise { before(old.exercise.displayName) }
                name(row)
                before(old.detail(unit, rest: showsRest))
                numbers(row.detail(unit, rest: showsRest)).fontWeight(.semibold).foregroundStyle(Color.ink).accessibilityLabel(tr("改后：\(row.detail(unit, rest: showsRest))"))
            }
        }
        .accessibilityElement(children: .combine)
    }
    private func name(_ row: TemplateDraft.Row) -> some View { Text(row.exercise.displayName).fontWeight(.semibold).foregroundStyle(Color.ink) }
    private func numbers(_ text: String) -> Text { Text(text).font(.subheadline.monospacedDigit()).foregroundStyle(Color.ink2) }
    private func before(_ text: String) -> some View { Text(text).font(.subheadline.monospacedDigit()).strikethrough().foregroundStyle(Color.ink2).accessibilityLabel(tr("改前：\(text)")) }

    /// 名字对不上：点一个像的，不会自己新建动作
    private func doubt(_ doubt: TemplateDraft.Doubt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("「\(doubt.said)」是哪个动作？")).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: 8) {
                ForEach(doubt.options) { exercise in chip(exercise.displayName) { logger.edit { $0.settle(doubt, as: exercise) } }.accessibilityIdentifier("draftOption") }
                chip(tr("都不是")) { logger.edit { $0.settle(doubt, as: nil) } }
            }
        }
    }

    private func sameName(_ other: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("已经有「\(trName(draft.name))」了，原来的不会动。")).font(.subheadline).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: 8) {
                chip(tr("改叫「\(trName(other))」")) { logger.edit { $0.givenName = other } }
                chip(tr("同名也行")) { logger.edit { $0.keepsName = true } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sameName")
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline).foregroundStyle(Color.ink).padding(.horizontal, 14).frame(minHeight: 44)
                .overlay { Capsule().strokeBorder(Color.ghost, lineWidth: 1.5) }.contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// 存之前在这里慢慢改：名字、动作、每一组。点「改好了」或下滑都回到说话面板，还没有存
struct TemplateDraftEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State var draft: TemplateDraft
    let onChange: (TemplateDraft) -> Void
    @State private var expanded: Set<UUID> = []
    @State private var picking = false
    @State private var replacing: TemplateDraft.Row?
    @FocusState private var cell: SetCell?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    NameField(tr("模板名称"), name: Binding { draft.name } set: { (draft.givenName, draft.keepsName) = ($0, false) })
                        .font(.title3.weight(.semibold)).frame(minHeight: 48).accessibilityLabel(tr("模板名称"))
                        .padding(.horizontal, 16).padding(.vertical, 4).surface().tray()
                    if !draft.rows.isEmpty {
                        SmallHeader(tr("动作"), tr("\(draft.rows.count) 个动作 · \(draft.rows.reduce(0) { $0 + $1.plan.workSets }) 组 · 约 \(PlanMath.minutes(draft.rows.map(\.plan))) 分钟"))
                        VStack(spacing: 6) { ForEach(draft.rows) { row($0) } }.tray()
                    }
                    Button { picking = true } label: { Label(tr("添加动作"), systemImage: "plus") }.buttonStyle(.quiet).padding(.top, 14)
                    Text(tr("重量空着，就用上次练同一组的重量。")).font(.footnote).foregroundStyle(Color.ink2).padding(.horizontal, 8).padding(.top, 12)
                }
                .padding(14)
            }
            .scrollDismissesKeyboard(.interactively)
            .selectsNumbers()
            .pageBackground()
            .navigationTitle(draft.isNew ? tr("新模板") : tr("编辑模板"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(tr("改好了")) { dismiss() }.fontWeight(.semibold) }
                SetKeyboard(focus: $cell, editing: draft.rows.first { AnyHashable($0.id) == cell?.item }.map { (binding($0), $0.exercise) }, unit: unit)
            }
            .sheet(isPresented: $picking) { NavigationStack { ExerciseListView(onPick: add) } }
            .sheet(item: $replacing) { row in
                NavigationStack {
                    ReplaceExerciseView(exercise: row.exercise, used: draft.rows.map(\.exercise)) { new in
                        if let i = draft.rows.firstIndex(where: { $0.id == row.id }) {
                            draft.rows[i].plan = row.plan.replacing(row.exercise, with: new)
                            draft.rows[i].exercise = new
                        }
                        replacing = nil
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { replacing = nil } } }
                }
            }
        }
        .onDisappear { onChange(draft) }
    }

    private func row(_ row: TemplateDraft.Row) -> some View {
        EditablePlanRow(id: row.id, item: binding(row), exercise: row.exercise, isExpanded: expanded.contains(row.id), canLink: row.id != draft.rows.last?.id, focus: $cell) {
            withAnimation(.snappy) { if expanded.remove(row.id) == nil { expanded.insert(row.id) } }
        } replace: {
            cell = nil
            replacing = row
        } link: {
            relink(row.id, Supersets.linked)
        } unlink: {
            relink(row.id, Supersets.unlinked)
        } remove: {
            cell = nil
            withAnimation { draft.remove(row.id) }
        }
        .padding(12).surface()
    }

    /// 按标识找。删除正在输入的一行时输入框还会读写一次
    private func binding(_ row: TemplateDraft.Row) -> Binding<PlannedExercise> {
        Binding { draft.rows.first { $0.id == row.id }?.plan ?? row.plan } set: { new in
            if let i = draft.rows.firstIndex(where: { $0.id == row.id }) { draft.rows[i].plan = new }
        }
    }
    private func add(_ exercise: Exercise) {
        let row = TemplateDraft.Row(exercise: exercise, plan: PlannedExercise(default: exercise))
        draft.rows.append(row)
        expanded.insert(row.id)
    }
    private func relink(_ id: UUID, _ change: ([String], Int) -> [String]) {
        guard let i = draft.rows.firstIndex(where: { $0.id == id }) else { return }
        for (j, superset) in change(draft.rows.map(\.plan.supersetID), i).enumerated() { draft.rows[j].plan.supersetID = superset }
    }
}
