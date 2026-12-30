import SwiftData
import SwiftUI

struct WorkoutDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) private var app
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    let workout: Workout

    private enum Sheet: String, Identifiable { case edit, share; var id: String { rawValue } }
    @State private var sheet: Sheet?
    @State private var records: [HistoryRecord] = []
    /// 编辑后重新计算纪录
    @State private var version = 0
    @State private var isNaming = false
    @State private var routineName = ""
    @State private var hasActive = false
    @State private var confirmDelete = false
    @State private var notice: String?
    @State private var isLeaving = false
    @State private var isRemoved = false
    @State private var composing: MomentCompose?
    /// 这次训练在朋友圈里已经有一条了
    @State private var hasPosted = false

    var body: some View {
        // 删除后不能再读取训练对象
        if isRemoved || workout.isDeleted || workout.modelContext == nil {
            Color.page.ignoresSafeArea()
        } else {
            content
        }
    }

    private var content: some View {
        let session = HistorySession(workout)
        let marks = Dictionary(grouping: records.filter { $0.ref != nil }, by: \.ref!).mapValues { $0.map(\.kind.title) }
        return ScrollView {
            VStack(spacing: 16) {
                header(session)
                actions
                if canPost { post }
                if workout.feeling > 0 || !workout.note.isEmpty { feelings }
                if !records.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(tr("个人纪录"))
                        HistoryRecordList(records: records, showsDate: false)
                    }
                    .card()
                }
                let muscles = HistoryMath.muscleSets(session.lifts)
                if !muscles.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(tr("训练肌群"))
                        HistoryMuscleSection(sets: muscles, shade: HistoryMath.muscleSets(session.lifts, assist: 0.5))
                    }
                    .card()
                }
                ForEach(HistoryMath.grouped(workout.sortedEntries, id: \.supersetID), id: \.first?.persistentModelID) { entries in
                    entryCard(entries, marks: marks)
                }
                if workout.sortedEntries.isEmpty {
                    Text(tr("这次训练没有动作，点「编辑」可以添加")).font(.subheadline).foregroundStyle(.secondary).card()
                }
                Button(tr("删除训练"), role: .destructive) { confirmDelete = true }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .pageBackground()
        .navigationTitle(session.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: version) { await loadRecords() }
        // 手表心率可能晚到，打开详情时补上
        .task { HealthService.shared.updateHeartRate(workout) }
        .task(id: canPost) { await findPost() }
        .sheet(item: $composing, onDismiss: { hasPosted = hasPosted || WorkoutPosts.shared.hasPosted(workout.id) }) { MomentComposeView(compose: $0) }
        .sheet(item: $sheet, onDismiss: { version += 1 }) {
            switch $0 {
            case .edit: WorkoutEditorView(workout: workout)
            case .share: SharePosterView(workout: workout)
            }
        }
        .alert(tr("存为模板"), isPresented: $isNaming) {
            TextField(tr("模板名称"), text: $routineName)
            Button(tr("取消"), role: .cancel) {}
            Button(tr("保存")) {
                HistoryActions.saveRoutine(from: workout, name: routineName, in: context)
                notice = tr("已存为模板，在「训练」里能找到")
            }
        } message: {
            Text(tr("保存动作、组数、次数和休息时间；重量在开始训练时沿用上次的。"))
        }
        .alert(tr("有一次训练正在进行"), isPresented: $hasActive) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("打开当前训练")) { app.presented = context.activeWorkout }
        } message: {
            Text(tr("完成或放弃当前训练后，才能再练一次。"))
        }
        .alert(tr("删除这次训练？"), isPresented: $confirmDelete) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("删除"), role: .destructive) {
                isLeaving = true
                dismiss()
            }
        } message: {
            Text(HistoryActions.deleteMessage([workout]))
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button(tr("好")) {} }
        // 等页面退出后再删除，避免界面读取已删除的数据
        .onDisappear {
            guard isLeaving, !isRemoved else { return }
            isRemoved = true
            HistoryActions.delete([workout], in: context)
        }
    }

    // MARK: 顶部

    private func header(_ session: HistorySession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(HistoryText.fullDay(session.start)).font(.headline)
                Text([timeRange, sourceName].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            }
            // 只有四项时排成一行，有心率或消耗时每行三项
            let extra = workout.averageHeartRate > 0 || workout.calories > 0
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : extra ? 3 : 4), spacing: 16) {
                StatTile(value: durationText(session.duration), label: tr("时长"))
                StatTile(value: unit.volume(session.volumeKg), label: tr("容量"))
                StatTile(value: "\(session.setCount)", label: tr("组数"))
                StatTile(value: "\(session.lifts.count)", label: tr("动作"))
                if workout.averageHeartRate > 0 { StatTile(value: tr("\(Int(workout.averageHeartRate.rounded())) 次/分"), label: tr("平均心率")) }
                if workout.calories > 0 { StatTile(value: tr("\(Int(workout.calories.rounded())) 千卡"), label: tr("消耗")) }
            }
        }
        .card()
    }

    private var timeRange: String {
        let start = HistoryText.time(workout.startedAt)
        return workout.endedAt.map { "\(start) – \(HistoryText.time($0))" } ?? start
    }

    private var sourceName: String? {
        switch workout.source {
        case "watch": tr("来自 Apple Watch")
        case "health": tr("来自「健康」")
        default: nil
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            action(tr("再练一次"), "arrow.clockwise", repeatWorkout)
            action(tr("编辑"), "pencil") { sheet = .edit }
            action(tr("分享"), "square.and.arrow.up") { sheet = .share }
            action(tr("存为模板"), "square.on.square") {
                routineName = workout.displayName
                isNaming = true
            }
        }
        // 有一个字多排成两行时，四个一样高
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func action(_ title: String, _ image: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 6) {
                Image(systemName: image).font(.title3).frame(height: 24)
                Text(title).font(.caption).foregroundStyle(.primary).multilineTextAlignment(.center).lineLimit(typeSize > .xLarge ? 2 : 1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
            .surface(radius: 14)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
    }

    // MARK: 发到朋友圈

    /// 手表上练的、以前练的都可以补发。没登录就不显示
    private var canPost: Bool { AccountConfig.isAvailable && MomentStore.shared.isSignedIn && workout.endedAt != nil && !workout.completedSets.isEmpty }

    private var post: some View {
        Button { composing = MomentCompose(workout) } label: {
            HStack(spacing: 14) {
                Image(systemName: "camera.aperture").font(.title3).frame(width: 24).foregroundStyle(Color.link)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("发到朋友圈")).foregroundStyle(Color.ink)
                    if hasPosted { Text(tr("已经发过了，再发会多一条")).font(.footnote).foregroundStyle(Color.ink2) }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.sleeve)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 56)
            .surface(radius: 14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("postWorkout")
    }

    /// 在总结页或手表上发的，时间就是结束的时间：以前的版本没记下来，去自己的动态里找
    private func findPost() async {
        hasPosted = WorkoutPosts.shared.hasPosted(workout.id)
        guard canPost, !hasPosted, let end = workout.endedAt?.ms, let me = AccountStore.shared.profile?.id, let api = AccountStore.shared.signedIn else { return }
        let page = try? await api.posts(of: me, before: end + 1000)
        if page?.posts.contains(where: { $0.card != nil && abs($0.at - end) < 1000 }) == true { hasPosted = true }
    }

    private var feelings: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(tr("感受和心得"))
            if FeelingPicker.titles.indices.contains(workout.feeling - 1) {
                let text = FeelingPicker.titles[workout.feeling - 1]
                HStack(spacing: 5) {
                    ForEach(1...5, id: \.self) { i in
                        Circle().fill(i <= workout.feeling ? Color.accentColor : Color(.tertiarySystemFill)).frame(width: 10, height: 10)
                    }
                    Text(text).font(.subheadline.weight(.medium)).padding(.leading, 4)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("感受：\(text)"))
            }
            if !workout.note.isEmpty { Text(workout.note).font(.body).textSelection(.enabled) }
        }
        .card()
    }

    // MARK: 动作

    private func entryCard(_ entries: [WorkoutEntry], marks: [PersistentIdentifier: [String]]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if entries.count > 1 { SupersetTitle(members: entries.map(\.title)) }
            ForEach(entries) { entry in
                if entry !== entries.first { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    entryTitle(entry)
                    if !entry.note.isEmpty { Text(entry.note).font(.subheadline).foregroundStyle(.secondary) }
                    let sets = entry.sortedSets
                    let kinds = sets.map(\.kind)
                    ForEach(Array(sets.enumerated()), id: \.element.persistentModelID) { i, set in
                        setRow(set, number: SetKind.number(i, in: kinds), mode: entry.mode, marks: marks[set.persistentModelID] ?? [])
                    }
                }
            }
        }
        .card()
    }

    @ViewBuilder
    private func entryTitle(_ entry: WorkoutEntry) -> some View {
        let volume = (entry.sets ?? []).filter(\.isCompleted).map(\.record)
        let label = HStack(spacing: 12) {
            ExerciseThumb(exercise: entry.exercise, size: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.headline).multilineTextAlignment(.leading)
                let total = Stats.volume(volume)
                if total > 0 { Text(tr("容量 \(unit.volume(total))")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if entry.exercise != nil {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        if let exercise = entry.exercise {
            NavigationLink { ExerciseDetailView(exercise: exercise) } label: { label }.buttonStyle(.plain).accessibilityHint(tr("查看动作详情"))
        } else {
            label
        }
    }

    private func setRow(_ set: SetEntry, number: Int, mode: TrackingMode, marks: [String]) -> some View {
        let facts = HistorySet(weightKg: set.weightKg, reps: set.reps, seconds: set.durationSeconds, meters: set.distanceMeters)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(set.kind.mark(number))
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 24)
                .accessibilityLabel(set.kind.spoken(number))
            VStack(alignment: .leading, spacing: 2) {
                Text(HistoryText.set(facts, incline: set.incline, mode: mode, unit: unit))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(set.isCompleted ? .primary : .secondary)
                if !marks.isEmpty {
                    Label(marks.joined(separator: tr("、")), systemImage: "trophy.fill").font(.caption.weight(.medium)).foregroundStyle(Color.trophy)
                        .accessibilityLabel(tr("个人纪录：\(marks.joined(separator: tr("、")))"))
                }
            }
            Spacer(minLength: 0)
            if !set.isCompleted {
                Text(tr("未完成")).font(.caption).foregroundStyle(.secondary)
            } else if set.rpe > 0 {
                Text("RPE \(set.rpe.formatted(.number.precision(.fractionLength(0...1)).locale(.app)))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    // MARK: 操作

    private func loadRecords() async {
        guard !isLeaving else { return }
        if context.hasChanges { try? context.save() }
        let id = workout.id
        let exercises = (workout.entries ?? []).compactMap { $0.exercise?.id }
        guard !exercises.isEmpty else { return records = [] }
        let sessions = await HistoryLoader.past(context.container, exerciseIDs: exercises, until: workout.startedAt)
        guard !Task.isCancelled else { return }
        records = HistoryMath.records(sessions) { $0.id == id }
    }

    private func repeatWorkout() {
        guard context.activeWorkout == nil else { return hasActive = true }
        let planned = HistoryActions.planned(from: workout)
        guard !planned.isEmpty else { return notice = tr("这次训练里没有可以重复的动作") }
        app.start(.planned(workout.name, planned), in: context)
    }
}
