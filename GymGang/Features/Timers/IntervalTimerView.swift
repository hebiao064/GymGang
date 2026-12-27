import SwiftUI

/// HIIT / Tabata 间歇计时：选方案、调参数，然后全屏计时
struct IntervalTimerView: View {
    private let store = IntervalPlanStore()
    @State private var saved: [IntervalPlan] = []
    @State private var draft = IntervalPlan.builtIn[0]
    @State private var running: IntervalEngine?
    @State private var naming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    private var all: [IntervalPlan] { IntervalPlan.builtIn + saved }
    private var isChanged: Bool { all.first { $0.id == draft.id } != draft }
    private var selection: Binding<String> {
        Binding { draft.id } set: { id in
            if let plan = all.first(where: { $0.id == id }) { draft = plan }
        }
    }

    var body: some View {
        Form {
            Section {
                ChipPicker(options: all.map { ($0.id, $0.displayName) }, selection: selection)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                VStack(spacing: 6) {
                    Text(durationText(TimeInterval(draft.totalSeconds)))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                    Text(draft.summary).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("总时长\(spokenDuration(draft.totalSeconds))，\(draft.summary)"))
            }
            Section {
                stepper(tr("运动"), $draft.work, 5...900, step: 5, text: seconds)
                stepper(tr("休息"), $draft.rest, 0...600, step: 5, text: seconds)
                stepper(tr("轮数"), $draft.rounds, 1...99) { tr("\($0) 轮") }
            }
            Section {
                stepper(tr("准备"), $draft.prepare, 0...60, step: 5, text: seconds)
                stepper(tr("组数"), $draft.sets, 1...20) { tr("\($0) 组") }
                if draft.sets > 1 { stepper(tr("组间休息"), $draft.setRest, 0...600, step: 5, text: seconds) }
            } footer: {
                Text(tr("每组最后一轮结束后直接进入组间休息。计时期间屏幕保持常亮。"))
            }
        }
        .navigationTitle(tr("间歇计时"))
        .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        .safeAreaInset(edge: .bottom) {
            Button(action: start) {
                Label(tr("开始"), systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.bar)
        }
        .onAppear(perform: load)
        .fullScreenCover(item: $running) { IntervalRunView(engine: $0) }
        .alert(tr("存为新方案"), isPresented: $naming) {
            TextField(tr("方案名称"), text: $newName)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存"), action: saveAsNew)
        }
        .confirmationDialog(tr("删除「\(draft.displayName)」？"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(tr("删除方案"), role: .destructive, action: deletePlan)
        } message: {
            Text(tr("已经记录的训练不受影响。"))
        }
    }

    private var menu: some View {
        Menu {
            if isChanged {
                if draft.isBuiltIn {
                    Button(tr("恢复默认参数"), systemImage: "arrow.uturn.backward") { selection.wrappedValue = draft.id }
                } else {
                    Button(tr("保存修改"), systemImage: "checkmark", action: saveChanges)
                }
            }
            Button(tr("存为新方案"), systemImage: "plus") {
                newName = ""
                naming = true
            }
            if !draft.isBuiltIn {
                Button(tr("删除方案"), systemImage: "trash", role: .destructive) { confirmDelete = true }
            }
        } label: {
            Label(tr("方案选项"), systemImage: "ellipsis.circle")
        }
    }

    private func seconds(_ value: Int) -> String {
        value == 0 ? tr("无") : spokenDuration(value).trimmingCharacters(in: .whitespaces)
    }

    private func stepper(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int = 1, text: @escaping (Int) -> String) -> some View {
        Stepper(value: value, in: range, step: step) {
            LabeledContent(title) { Text(text(value.wrappedValue)).monospacedDigit().foregroundStyle(.primary) }
        }
        .accessibilityLabel(title)
        .accessibilityValue(text(value.wrappedValue))
    }

    private func load() {
        saved = store.load()
        // 上次用的方案可能已被删除，那就从第一个开始
        if let last = store.last, all.contains(where: { $0.id == last.id }) { draft = last }
    }

    private func start() {
        store.saveLast(draft)
        RestTimer.requestPermission()
        running = IntervalEngine(plan: draft)
    }

    private func saveAsNew() {
        let name = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        draft.id = UUID().uuidString
        draft.name = name.isEmpty ? tr("方案 \(saved.count + 1)") : name
        saved.append(draft)
        commit()
    }

    private func saveChanges() {
        guard let i = saved.firstIndex(where: { $0.id == draft.id }) else { return }
        saved[i] = draft
        commit()
    }

    private func deletePlan() {
        saved.removeAll { $0.id == draft.id }
        draft = IntervalPlan.builtIn[0]
        commit()
    }

    private func commit() {
        store.save(saved)
        store.saveLast(draft)
    }
}
