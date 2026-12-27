import SwiftData
import SwiftUI

/// 训练中的「更多」
struct WorkoutMoreView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Pref.autoRest) private var autoRest = true
    @AppStorage(TrainingPref.recordRPE) private var recordRPE = false
    @Bindable var workout: Workout
    let onDiscard: () -> Void
    @State private var namingTemplate = false
    @State private var templateName = ""
    @State private var templateMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("训练感受")) {
                    FeelingPicker(feeling: $workout.feeling).listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }
                Section {
                    DatePicker(tr("开始时间"), selection: $workout.startedAt, in: ...Date())
                    NavigationLink(tr("调整动作顺序")) {
                        ReorderView(items: Binding(get: { workout.sortedEntries }, set: { WorkoutService.reorder($0) })) { $0.title }
                    }
                    .disabled((workout.entries ?? []).count < 2)
                }
                Section {
                    Toggle(tr("打勾后自动开始休息"), isOn: $autoRest)
                    Toggle(tr("记录 RPE"), isOn: $recordRPE)
                } footer: {
                    Text(tr("RPE 是主观疲劳程度：10 表示再也做不了一次，8 表示还能做 2 次。"))
                }
                Section {
                    Button(tr("存为个人模板"), systemImage: "square.and.arrow.down") {
                        templateName = workout.displayName
                        namingTemplate = true
                    }
                    .disabled((workout.entries ?? []).isEmpty)
                    ContinueOnWatchButton()
                    if let templateMessage { Text(templateMessage).font(.footnote).foregroundStyle(.secondary) }
                } footer: {
                    Text(tr("保存动作、组数、次数和休息时间；重量每次都沿用最近一次。"))
                }
                Section { DiscardButton(action: onDiscard) }
            }
            .navigationTitle(tr("更多"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("好", "done")) { dismiss() } } }
            .alert(tr("存为个人模板"), isPresented: $namingTemplate) {
                TextField(tr("模板名称"), text: $templateName)
                Button(tr("取消"), role: .cancel) {}
                Button(tr("保存"), action: saveTemplate)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveTemplate() {
        let name = templateName.trimmingCharacters(in: .whitespaces)
        do {
            let routine = try WorkoutService.saveAsRoutine(workout, name: name.isEmpty ? trKey("我的模板") : storedName(name, original: workout.name), in: context)
            templateMessage = tr("已保存「\(routine.displayName)」，可以在「训练」页找到。")
        } catch {
            templateMessage = tr("没有保存成功：\(error.localizedDescription)")
        }
    }
}

struct DiscardButton: View {
    let action: () -> Void
    @State private var confirming = false
    var body: some View {
        Button(tr("放弃本次训练"), role: .destructive) { confirming = true }
            .frame(minHeight: 32)
            .confirmationDialog(tr("放弃后，本次记录会被删除"), isPresented: $confirming, titleVisibility: .visible) {
                Button(tr("放弃训练"), role: .destructive, action: action)
            }
    }
}

struct WorkoutNoteView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var note: String
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $note)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(12)
                .overlay(alignment: .topLeading) {
                    if note.isEmpty {
                        Text(tr("今天状态怎么样？哪些动作有进步，下次要注意什么？"))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 17)
                            .padding(.vertical, 20)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(tr("训练心得"))
                .pageBackground()
                .navigationTitle(tr("训练心得"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("好", "done")) { dismiss() } } }
        }
        .onAppear { focused = true }
    }
}
