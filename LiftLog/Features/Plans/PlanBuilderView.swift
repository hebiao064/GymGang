import SwiftData
import SwiftUI

/// 智能定制：填条件，按规则生成多周计划
struct PlanBuilderView: View {
    @State private var request = PlanRequest()
    @State private var preview: PlanRequest?

    private static var presets: [(String, Set<Equipment>, Bool)] { [(tr("健身房"), PlanRequest.gym, true), (tr("家里有哑铃"), PlanRequest.home, false), (tr("只用自重"), [.bodyweight], false)] }

    var body: some View {
        Form {
            Section {
                Picker(tr("目标"), selection: $request.goal) { ForEach(PlanRequest.Goal.allCases) { Text($0.shortTitle).tag($0) } }.pickerStyle(.segmented)
            } header: { Text(tr("目标")) } footer: { Text(request.goal.detail) }
            Section(tr("训练情况")) {
                Picker(tr("训练经验"), selection: $request.experience) { ForEach(PlanRequest.Experience.allCases) { Text($0.title).tag($0) } }
                Stepper(value: $request.daysPerWeek, in: 2...6) { LabeledContent(tr("每周天数"), value: tr("\(request.daysPerWeek) 天")) }
                Picker(tr("单次时长"), selection: $request.minutes) { ForEach([30, 45, 60, 75, 90], id: \.self) { Text(tr("\($0) 分钟")).tag($0) } }
                Stepper(value: $request.weeks, in: 4...16) { LabeledContent(tr("周数"), value: tr("\(request.weeks) 周")) }
            }
            Section {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.presets, id: \.0) { name, set, bar in
                            Button(name) {
                                request.equipment = set
                                request.hasBar = bar
                            }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: 44)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                NavigationLink { EquipmentPicker(selection: $request.equipment) } label: { LabeledContent(tr("可用器材"), value: equipmentText) }
                Toggle(tr("有单杠或双杠"), isOn: $request.hasBar)
            } header: { Text(tr("器材")) } footer: { Text(tr("只会安排这里有的器材，自重动作始终可用。")) }
            Section {
                NavigationLink { MusclePicker(title: tr("重点肌群"), footer: tr("会增加这些肌群的组数，建议不超过 2 个。"), selection: $request.focus, conflict: $request.excludedMuscles) } label: {
                    LabeledContent(tr("重点肌群"), value: names(request.focus))
                }
                NavigationLink { MusclePicker(title: tr("不练的部位"), footer: tr("完全不安排主要练到这些部位的动作。"), selection: $request.excludedMuscles, conflict: $request.focus) } label: {
                    LabeledContent(tr("不练的部位"), value: names(request.excludedMuscles))
                }
                NavigationLink { ExcludedExercises(keys: $request.excludedKeys) } label: { LabeledContent(tr("不练的动作"), value: request.excludedKeys.isEmpty ? tr("无") : tr("\(request.excludedKeys.count) 个")) }
            } header: { Text(tr("偏好")) }
        }
        .navigationTitle(tr("智能定制"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            WideButton(title: tr("生成计划"), systemImage: "wand.and.stars") {
                request.seed = 0
                preview = request
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
        }
        .navigationDestination(item: $preview) { PlanPreviewView(request: $0) }
    }

    private var equipmentText: String {
        let list = Equipment.allCases.filter { request.equipment.contains($0) && $0 != .bodyweight }.map(\.title)
        return list.isEmpty ? tr("只有自重") : list.count <= 3 ? list.joined(separator: tr("、")) : tr("\(list.count) 种")
    }
    private func names(_ set: Set<Muscle>) -> String {
        set.isEmpty ? tr("无") : PlanRequest.focusOptions.filter(set.contains).map(\.title).joined(separator: tr("、"))
    }
}

private struct EquipmentPicker: View {
    @Binding var selection: Set<Equipment>
    var body: some View {
        List(Equipment.allCases.filter { $0 != .bodyweight }) { e in
            CheckRow(title: e == .other ? tr("其他（跳绳、健腹轮等）") : e.title, isOn: selection.contains(e)) { selection.formSymmetricDifference([e]) }
        }
        .navigationTitle(tr("可用器材"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MusclePicker: View {
    let title: String
    let footer: String
    @Binding var selection: Set<Muscle>
    /// 同一个部位不能既是重点又不练
    @Binding var conflict: Set<Muscle>
    var body: some View {
        List {
            Section {
                ForEach(PlanRequest.focusOptions) { m in
                    CheckRow(title: m.title, isOn: selection.contains(m)) {
                        selection.formSymmetricDifference([m])
                        if selection.contains(m) { conflict.remove(m) }
                    }
                }
            } footer: { Text(footer) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ExcludedExercises: View {
    @Binding var keys: Set<String>
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var picking = false
    var body: some View {
        let shown = exercises.filter { keys.contains($0.refKey) }
        List {
            Section {
                ForEach(shown) { Text($0.displayName) }
                    .onDelete { offsets in for i in offsets { keys.remove(shown[i].refKey) } }
                Button(tr("添加动作"), systemImage: "plus") { picking = true }.frame(minHeight: 44)
            } footer: { Text(tr("生成时会避开这些动作，左滑可以移除。")) }
        }
        .navigationTitle(tr("不练的动作"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking) { NavigationStack { ExerciseListView { keys.insert($0.refKey) } } }
    }
}

private struct CheckRow: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Color.accentColor : .secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 生成结果：逐日预览，可换动作、重新生成，再启用
struct PlanPreviewView: View {
    private struct Target: Identifiable {
        let day: Int, item: Int
        var id: String { "\(day)-\(item)" }
    }

    @Query private var exercises: [Exercise]
    @State private var request: PlanRequest
    @State private var days: [PlanDay]
    @State private var edited = false
    @State private var week = 1
    @State private var picking: Target?
    @State private var confirmRegenerate = false
    @State private var activating = false
    @State private var activated: Program?

    init(request: PlanRequest) {
        _request = State(initialValue: request)
        _days = State(initialValue: PlanBuilder.build(request))
    }

    var body: some View {
        let byKey = Dictionary(exercises.map { ($0.refKey, $0) }, uniquingKeysWith: { a, _ in a })
        let draft = PlanBuilder.draft(request, days: days)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if days.isEmpty {
                    ContentUnavailableView(tr("没法生成计划"), systemImage: "exclamationmark.triangle", description: Text(PlanBuilder.warnings(request, days: days).first ?? ""))
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(draft.name).font(.title2.bold())
                        Text(tr("\(draft.summary)。\(progressionText)")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        ForEach(PlanBuilder.warnings(request, days: days), id: \.self) { text in
                            Label(text, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange)
                        }
                        MuscleSetsView(sets: PlanMath.muscleSets(days.flatMap { $0.items.shares(byKey) }))
                    }
                    .card()
                    ChipPicker(options: (1...request.weeks).map { ($0, draft.isDeload(week: $0) ? tr("第 \($0) 周 减量") : tr("第 \($0) 周")) }, selection: $week)
                    ForEach(Array(draft.days(week: week).enumerated()), id: \.offset) { d, day in dayCard(d, day, byKey) }
                }
            }
            .padding(16)
        }
        .pageBackground()
        .navigationTitle(tr("计划预览"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(tr("换一批动作"), systemImage: "arrow.triangle.2.circlepath") { if edited { confirmRegenerate = true } else { regenerate() } }
                    .disabled(days.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !days.isEmpty {
                WideButton(title: tr("启用计划")) { activating = true }.padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
            }
        }
        .alert(tr("重新生成？"), isPresented: $confirmRegenerate) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("重新生成"), role: .destructive, action: regenerate)
        } message: { Text(tr("你换过的动作会丢失。")) }
        .sheet(item: $picking) { target in
            NavigationStack { ExerciseListView { replace(target, with: $0) } }
        }
        .sheet(isPresented: $activating) { ActivatePlanView(draft: draft) { activated = $0 } }
        .navigationDestination(item: $activated) { ActiveProgramView(program: $0) }
    }

    private var progressionText: String {
        let deload = request.experience == .beginner ? "" : tr("，第 4 周起每 4 周减量一次")
        return (request.goal == .strength ? tr("三周一轮，次数逐周减少，重量自己逐周加一点") : tr("三周一轮，每周每组多做 1 次，下一轮再加重")) + deload + tr("。")
    }

    private func dayCard(_ d: Int, _ day: PlanDay, _ byKey: [String: Exercise]) -> some View {
        let used = days.indices.contains(d) ? Set(days[d].items.map(\.exerciseKey)) : []
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("第 \(d + 1) 天 · \(day.displayTitle)")).font(.headline)
                Text(tr("\(day.workSets) 组 · 约 \(PlanMath.minutes(day.items)) 分钟")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(day.items.enumerated()), id: \.offset) { i, item in
                let name = byKey[item.exerciseKey]?.displayName ?? tr("动作", "one")
                HStack(spacing: 4) {
                    PlannedRow(item: item, exercise: byKey[item.exerciseKey])
                    Menu {
                        Section(tr("换成")) {
                            ForEach(PlanBuilder.alternatives(to: item.exerciseKey, request: request, excluding: used).prefix(8), id: \.self) { key in
                                Button(byKey[key]?.displayName ?? key) { replace(Target(day: d, item: i), with: byKey[key]) }
                            }
                        }
                        Button(tr("从动作库选择…"), systemImage: "list.bullet") { picking = Target(day: d, item: i) }
                        if day.items.count > 1 {
                            Button(tr("去掉这个动作"), systemImage: "trash", role: .destructive) {
                                guard days.indices.contains(d), days[d].items.indices.contains(i) else { return }
                                days[d].items.remove(at: i)
                                edited = true
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(tr("更换\(name)"))
                }
            }
        }
        .card()
    }

    private func regenerate() {
        request.seed += 1
        edited = false
        withAnimation { days = PlanBuilder.build(request) }
    }

    private func replace(_ target: Target, with exercise: Exercise?) {
        guard days.indices.contains(target.day), days[target.day].items.indices.contains(target.item) else { return }
        guard let exercise else { return }
        let item = days[target.day].items[target.item]
        let old = exercises.first { $0.refKey == item.exerciseKey }?.mode ?? .weightReps
        days[target.day].items[target.item] = item.replaced(by: PlannedExercise(default: exercise), from: old, to: exercise.mode)
        edited = true
    }
}
