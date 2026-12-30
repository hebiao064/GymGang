import SwiftUI

/// 训练中：左右滑动切换「控制」「记录」「动作」
struct TrainingView: View {
    @Environment(TrainingEngine.self) private var training
    @State private var page = Page.record

    enum Page { case controls, record, entries }

    var body: some View {
        if training.isFinishing, let workout = training.workout {
            FinishView(workout: workout, forgottenEnd: training.forgottenEnd, canDiscard: training.startedHere) { training.finish(at: $0, share: $1) } resume: { training.isFinishing = false } discard: { training.discard() }
        } else {
            TabView(selection: $page) {
                ControlsPage { page = .record }.tag(Page.controls)
                RecordPage(isVisible: page == .record).tag(Page.record)
                EntryListPage { page = .record }.tag(Page.entries)
            }
            .tabViewStyle(.page)
            .navigationTitle(page == .record && training.rest != nil && training.fixing == nil ? tr("休息") : training.workout?.displayName ?? "")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 控制

private struct ControlsPage: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    @Environment(HealthSession.self) private var health
    let showRecord: () -> Void
    @State private var picking = false
    @State private var confirmLeave = false
    @State private var confirmDiscard = false

    var body: some View {
        if let workout = training.workout {
            ScrollView {
                VStack(spacing: 8) {
                    Text(workout.startedAt, style: .timer)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    HStack {
                        metric(health.heartRate > 0 ? "\(Int(health.heartRate))" : "—", tr("心率"))
                        metric(health.calories > 0 ? "\(Int(health.calories))" : "—", tr("千卡"))
                        metric("\(workout.doneSets.count)/\(workout.allSets.count)", tr("组", "title"))
                    }
                    if let note = training.offlineNote { OfflineNote(text: note).font(.caption2).lineLimit(4) }
                    if workout.doneSets.isEmpty {
                        if training.startedHere {
                            Button(tr("放弃训练"), systemImage: "xmark", role: .destructive) { confirmDiscard = true }
                        }
                    } else {
                        Button(tr("结束训练"), systemImage: "checkmark") { training.isFinishing = true }.tint(.brand)
                    }
                    if training.canAddExercise { Button(tr("添加动作"), systemImage: "plus") { picking = true } }
                    if workout.isFromPhone { Button(tr("只在手机上继续"), systemImage: "iphone.gen3") { confirmLeave = true } }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .sheet(isPresented: $picking) { ExercisePicker { training.addExercise($0); showRecord() } }
            .confirmationDialog(tr("手表不再记录这次训练？"), isPresented: $confirmLeave, titleVisibility: .visible) {
                Button(tr("退出", "watch")) { training.leave() }
                Button(tr("取消"), role: .cancel) {}
            } message: { Text(tr("手机上的训练不受影响。")) }
            .confirmationDialog(tr("放弃这次训练？"), isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(tr("放弃"), role: .destructive) { training.discard() }
                Button(tr("继续训练"), role: .cancel) {}
            } message: { Text(tr("还没有做完的组，没有可以保存的。")) }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// 没连上手机时才出现
struct OfflineNote: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "iphone.slash").foregroundStyle(Color.ink2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
    }
}

// MARK: - 动作列表

private struct EntryListPage: View {
    @Environment(TrainingEngine.self) private var training
    let showRecord: () -> Void
    @State private var picking = false

    var body: some View {
        if let workout = training.workout {
            List {
                // 轮着做的几个圈成一段，段与段分开，两个超级组也分得清
                ForEach(blocks(workout), id: \.first?.id) { block in
                    if block.count > 1 {
                        Section {
                            ForEach(block) { row($0) }
                        } header: {
                            Label(tr("超级组"), systemImage: "arrow.left.arrow.right").foregroundStyle(Color.brand).accessibilityLabel(SupersetRule.spoken(block.map(\.displayName)))
                        }
                    } else { ForEach(block) { row($0) } }
                }
                if training.canAddExercise { Button(tr("添加动作"), systemImage: "plus") { picking = true } }
            }
            .sheet(isPresented: $picking) { ExercisePicker { training.addExercise($0); showRecord() } }
        }
    }

    private func blocks(_ workout: WatchWorkout) -> [[WatchEntry]] {
        let supersets = workout.supersets
        return workout.entries.reduce(into: []) { result, entry in
            if let last = result.last?.last, supersets.contains(entry.superset), last.superset == entry.superset { result[result.count - 1].append(entry) } else { result.append([entry]) }
        }
    }

    private func row(_ entry: WatchEntry) -> some View {
        Button {
            training.select(entry: entry.id)
            showRecord()
        } label: { label(entry, isCurrent: training.target?.entry == entry.id) }
            .swipeActions {
                Button(entry.isSkipped ? tr("恢复", "unskip") : tr("跳过"), systemImage: entry.isSkipped ? "arrow.uturn.backward" : "forward.fill") { training.toggleSkip(entry.id) }
                    .tint(.orange)
                // 和手机上长按动作一样：加进来和现在这个轮着做
                if let current = training.current(pairingWith: entry.id) {
                    Button(tr("和\(current.displayName)轮着做"), systemImage: "arrow.left.arrow.right") { training.pairWithCurrent(entry.id) }.tint(.brand)
                }
            }
            .accessibilityActions {
                Button(entry.isSkipped ? tr("恢复", "unskip") : tr("跳过")) { training.toggleSkip(entry.id) }
                if let current = training.current(pairingWith: entry.id) { Button(tr("和\(current.displayName)轮着做")) { training.pairWithCurrent(entry.id) } }
            }
    }

    private func label(_ entry: WatchEntry, isCurrent: Bool) -> some View {
        let done = entry.doneCount == entry.sets.count
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName).font(.headline).lineLimit(2)
                Text(entry.isSkipped ? tr("已跳过") : tr("\(entry.doneCount)/\(entry.sets.count) 组")).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel(tr("已完成"))
            } else if isCurrent {
                Image(systemName: "play.circle.fill").foregroundStyle(Color.brand).accessibilityLabel(tr("正在做"))
            }
        }
        .opacity(entry.isSkipped ? 0.5 : 1)
        .frame(minHeight: 44)
    }
}

// MARK: - 选动作

struct ExercisePicker: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onPick: (WatchExercise) -> Void

    var body: some View {
        let library = store.library
        let recent = library.recentKeys.compactMap(library.exercise)
        // 按出现顺序分组
        let muscles = library.exercises.reduce(into: [String]()) { if !$0.contains($1.muscle) { $0.append($1.muscle) } }
        NavigationStack {
            List {
                if library.exercises.isEmpty {
                    Text(tr("动作库还没有同步过来。在手机上打开一次 GymGang，再回来添加。")).font(.footnote).foregroundStyle(.secondary)
                }
                if !recent.isEmpty { Section(tr("最近练过")) { ForEach(recent, content: button) } }
                if !muscles.isEmpty {
                    Section(tr("按部位")) {
                        ForEach(muscles, id: \.self) { muscle in
                            NavigationLink(muscle) {
                                List(library.exercises.filter { $0.muscle == muscle }, rowContent: button).navigationTitle(muscle)
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("添加动作"))
        }
    }

    private func button(_ exercise: WatchExercise) -> some View {
        Button {
            dismiss()
            onPick(exercise)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.displayName).lineLimit(2)
                if let last = exercise.last.first {
                    Text(tr("上次 \(last.text(WatchMode(rawValue: exercise.mode) ?? .weightReps, unit: store.unit))")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
        }
    }
}
