import SwiftData
import SwiftUI

struct ExerciseDetailView: View {
    private enum Tab: CaseIterable, Identifiable {
        case guide, history, chart
        var id: Self { self }
        var title: String {
            switch self {
            case .guide: tr("要点")
            case .history: tr("历史")
            case .chart: tr("图表")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var exercise: Exercise
    @State private var tab = Tab.guide
    /// 从新到旧；nil 表示还没读取
    @State private var sessions: [ExerciseSession]?
    @State private var openedWorkout: Workout?
    @State private var editing = false
    @State private var confirmRemove = false
    /// 选动作时从列表点进来，底部显示「选择这个动作」
    private let onPick: (() -> Void)?

    init(exercise: Exercise, onPick: (() -> Void)? = nil) {
        self.exercise = exercise
        self.onPick = onPick
    }

    var body: some View {
        // 自定义动作可能在别的设备上删掉了
        if exercise.isAvailable { content } else { ContentUnavailableView(tr("动作已删除"), systemImage: "dumbbell") }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                Picker(tr("内容"), selection: $tab) { ForEach(Tab.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                switch tab {
                case .guide: ExerciseGuideSection(exercise: exercise)
                case .history:
                    if let sessions {
                        ExerciseHistorySection(sessions: sessions, mode: exercise.mode) { openedWorkout = ExerciseStore.workout(id: $0, in: context) }
                    } else { loading }
                case .chart:
                    if let sessions { ExerciseChartSection(sessions: sessions, mode: exercise.mode) } else { loading }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageBackground()
        .safeAreaInset(edge: .bottom) {
            if let onPick {
                Button(action: onPick) { Text(tr("选择这个动作")).font(.headline).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .navigationTitle(exercise.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(exercise.isFavorite ? tr("取消收藏") : tr("收藏"), systemImage: exercise.isFavorite ? "star.fill" : "star") { exercise.isFavorite.toggle() }
                Menu {
                    if exercise.isArchived {
                        // 从历史记录里可以点进已删除的动作
                        Button(tr("恢复动作"), systemImage: "arrow.uturn.backward") { exercise.isArchived = false }
                    } else if exercise.isCustom {
                        Button(tr("编辑动作"), systemImage: "pencil") { editing = true }
                        Button(tr("删除动作"), systemImage: "trash", role: .destructive) { confirmRemove = true }
                    } else if exercise.isHidden {
                        Button(tr("取消隐藏"), systemImage: "eye") { exercise.isHidden = false }
                    } else {
                        Button(tr("隐藏动作"), systemImage: "eye.slash") { confirmRemove = true }
                    }
                } label: {
                    Label(tr("更多"), systemImage: "ellipsis.circle")
                }
            }
        }
        .alert(exercise.isCustom ? tr("删除「\(exercise.displayName)」？") : tr("隐藏「\(exercise.displayName)」？"), isPresented: $confirmRemove) {
            Button(exercise.isCustom ? tr("删除") : tr("隐藏"), role: .destructive) {
                if exercise.isCustom { exercise.isArchived = true } else { exercise.isHidden = true }
                try? context.save()
                dismiss()
            }
            Button(tr("取消"), role: .cancel) {}
        } message: {
            Text(tr("动作库里不再显示，训练记录和已有计划不受影响。之后可以在「我的」里恢复。"))
        }
        .sheet(isPresented: $editing) { ExerciseEditorView(exercise: exercise) }
        .navigationDestination(item: $openedWorkout) { WorkoutDetailView(workout: $0) }
        // 从训练详情改完返回时会再执行一次
        .task {
            let id = exercise.id
            sessions = await ExerciseStore.background(context) { ExerciseStore.sessions(exerciseID: id, in: $0) }
        }
    }

    private var loading: some View { ProgressView().frame(maxWidth: .infinity, minHeight: 200) }

    private var header: some View {
        VStack(spacing: 14) {
            if let data = exercise.imageData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityLabel(tr("\(exercise.displayName)的图片"))
            }
            if let subject = MotionSubject(exercise) {
                ExerciseMotionView(subject: subject, name: exercise.displayName).frame(height: 300)
                Divider()
                MuscleMapView(exercise: exercise).frame(height: 170)
            } else {
                MuscleMapView(exercise: exercise).frame(height: exercise.imageData == nil ? 250 : 170)
            }
            tags
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private var tags: some View {
        FlowLayout(spacing: 8) {
            tag(exercise.subMuscle.map { "\(exercise.muscle.title) · \($0.title)" } ?? exercise.muscle.title, strong: true)
            ForEach(exercise.secondary) { tag(tr("辅助 \($0.title)", "muscle")) }
            tag(exercise.equipment.title)
            if exercise.mode != .weightReps { tag(exercise.mode.title) }
        }
    }

    private func tag(_ text: String, strong: Bool = false) -> some View {
        Text(text)
            .font(.footnote.weight(strong ? .semibold : .regular))
            .foregroundStyle(strong ? Color.accentColor : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(strong ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill), in: .capsule)
    }
}

/// 居中换行排列的标签
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for i in row.indices {
                let size = size(subviews[i], bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// 单个标签比整行还宽时压到行宽
    private func size(_ view: LayoutSubview, _ width: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        return ideal.width <= width ? ideal : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private func rows(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = size(subviews[i], width)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width { rows.append(Row()) }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

// MARK: - 要点

private struct ExerciseGuideSection: View {
    @Bindable var exercise: Exercise

    var body: some View {
        let guide = ExerciseGuide.guide(for: exercise.seedKey)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(tr("置顶备注"))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "pencil.line").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField(tr("座椅高度、握距、注意事项…"), text: $exercise.note, axis: .vertical)
                        .accessibilityLabel(tr("置顶备注"))
                }
                .frame(minHeight: 44)
                Text(tr("每次练这个动作时都会显示")).font(.caption).foregroundStyle(.secondary)
            }
            .card()

            if let guide {
                ExerciseStepsCard(steps: guide.steps)
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle(tr("常见错误"))
                    ForEach(guide.mistakes, id: \.self) { mistake in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).accessibilityHidden(true)
                            Text(trName(mistake)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .card()
            } else {
                Text(tr("自定义动作没有内置讲解，可以把动作要领写在置顶备注里。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .card()
            }

            let rest = RestPicker(seconds: $exercise.defaultRest, advice: exercise.restAdvice).labelsHidden().pickerStyle(.menu).fixedSize()
            // 英文带「（推荐）」时一行可能放不下，就换到下一行
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(tr("组间休息"))
                    Spacer()
                    rest
                }
                VStack(alignment: .trailing, spacing: 0) {
                    Text(tr("组间休息")).frame(maxWidth: .infinity, alignment: .leading)
                    rest
                }
            }
            .card(padding: 12)
        }
    }
}

struct ExerciseStepsCard: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(tr("动作步骤"))
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(i + 1)")
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 16)
                    Text(trName(step)).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }
}

// MARK: - 历史

private struct ExerciseHistorySection: View {
    let sessions: [ExerciseSession]
    let mode: TrackingMode
    let open: (UUID) -> Void
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg

    var body: some View {
        if sessions.isEmpty {
            ContentUnavailableView(tr("还没有训练记录"), systemImage: "clock", description: Text(tr("完成一次训练后，这里会列出每一组的数据")))
                .padding(.top, 24)
        } else {
            Text(tr("共 \(sessions.count) 次训练")).font(.subheadline).foregroundStyle(.secondary)
            ForEach(sessions) { session in
                Button { open(session.id) } label: { row(session) }
                    .buttonStyle(.plain)
                    .accessibilityHint(tr("查看这次训练"))
            }
        }
    }

    private func row(_ session: ExerciseSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(ExerciseProgress.fullDate(session.date)).font(.headline.monospacedDigit())
                Text(session.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(labeled(session.sets).enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 10) {
                        Text(item.badge)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 18)
                        Text(ExerciseProgress.text(item.set, mode: mode, unit: unit)).font(.subheadline.monospacedDigit())
                        if item.set.rpe > 0 {
                            Text("RPE \(ProgressMetric.decimal(item.set.rpe, 1))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !session.note.isEmpty { Text(session.note).font(.footnote).foregroundStyle(.secondary) }
            if let summary = summary(session) { Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .card()
        .contentShape(.rect)
    }

    /// 正式组标序号，其他标单字
    private func labeled(_ sets: [LoggedSet]) -> [(badge: String, set: LoggedSet)] {
        var n = 0
        return sets.map { set in
            if let badge = set.kind.badge { return (badge, set) }
            n += 1
            return (String(n), set)
        }
    }

    private func summary(_ session: ExerciseSession) -> String? {
        let metrics: [ProgressMetric] = switch mode {
        case .weightReps: [.volume, .oneRepMax]
        case .bodyweight, .assisted: [.totalReps, .volume]
        case .duration: [.totalTime]
        case .cardio: [.speed]
        }
        let parts = metrics.compactMap { m in m.value(session).map { "\(m.title) \(m.text($0, unit))" } }
        return parts.isEmpty ? nil : parts.joined(separator: tr("　"))
    }
}
