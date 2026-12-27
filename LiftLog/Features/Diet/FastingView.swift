import SwiftData
import SwiftUI

/// 首页上进行中的断食
struct FastingRow: View {
    let session: FastingSession
    var body: some View {
        // 先取值：计时刷新时不再碰模型，避免读到刚删除的记录
        let start = session.startedAt, hours = session.targetHours
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let s = FastingStatus(startedAt: start, targetHours: hours, now: timeline.date)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(tr("断食中")).font(.headline)
                    Spacer()
                    Text(s.isReached ? tr("已满 \(DietText.one(hours)) 小时") : tr("还剩 \(DietText.hours(s.remaining))"))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                }
                ProgressBar(progress: s.progress)
            }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 轻断食
struct FastingView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \FastingSession.startedAt, order: .reverse) private var sessions: [FastingSession]
    @AppStorage(DietPref.fastingHours) private var hours = 16.0
    @State private var isCustom = false
    @State private var confirmEnd = false
    @State private var editing: FastingSession?
    @State private var pendingDelete: FastingSession?

    private var active: FastingSession? { sessions.first { $0.endedAt == nil } }
    private var history: [FastingSession] { sessions.filter { $0.endedAt != nil } }

    var body: some View {
        List {
            if let active { activeSection(active) } else { startSection }
            Section {
                Label {
                    Text(tr("孕期或哺乳期、未成年、有进食障碍经历、患糖尿病或正在用药的人不适合断食，请先问医生。过程中感到头晕、心慌或乏力，请马上停止并进食。"))
                        .font(.footnote).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            if !history.isEmpty {
                Section(tr("统计")) { FastingStats(sessions: history) }
                Section(tr("历史")) {
                    ForEach(history.prefix(100)) { session in
                        Button { editing = session } label: { FastingHistoryRow(session: session) }.buttonStyle(.plain)
                    }
                    .onDelete { offsets in offsets.map { history[$0] }.forEach { DietService.delete($0, in: context) } }
                }
            }
        }
        .navigationTitle(tr("轻断食"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { isCustom = !FastingPlan.presets.contains(hours) }
        .sheet(item: $editing, onDismiss: deletePending) { session in
            FastingEditView(session: session, earliest: earliestStart(for: session)) { pendingDelete = session }
        }
    }

    // MARK: 进行中

    private func activeSection(_ session: FastingSession) -> some View {
        let start = session.startedAt, target = session.targetHours
        return Section {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let s = FastingStatus(startedAt: start, targetHours: target, now: timeline.date)
                VStack(spacing: 16) {
                    ProgressRing(progress: s.progress, lineWidth: 16) {
                        VStack(spacing: 4) {
                            Text(s.isReached ? tr("已超过目标") : tr("剩余")).font(.subheadline).foregroundStyle(.secondary)
                            Text(durationText(s.isReached ? s.overtime : s.remaining)).font(.largeTitle.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.4)
                            Text(tr("已断食 \(DietText.hours(s.elapsed))")).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                    .frame(width: 210, height: 210)
                    .accessibilityElement(children: .combine)
                    if s.elapsed > 24 * 3600 {
                        Text(tr("已经超过 24 小时，建议尽快进食。")).font(.subheadline).foregroundStyle(.orange)
                    } else if s.isReached {
                        Text(tr("目标达成，可以吃东西了。")).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Button { editing = session } label: {
                VStack(spacing: 10) {
                    timeRow(tr("开始"), session.startedAt)
                    timeRow(tr("目标 \(FastingPlan.title(session.targetHours))"), session.startedAt.addingTimeInterval(session.targetHours * 3600))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(tr("点按修改开始时间或目标"))
            Button { confirmEnd = true } label: { Text(tr("结束断食")).font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
                .buttonStyle(.borderedProminent)
                .listRowSeparator(.hidden)
                .confirmationDialog(tr("结束这次断食？"), isPresented: $confirmEnd, titleVisibility: .visible) {
                    Button(tr("结束并保存")) { DietService.endFast(session, in: context) }
                    Button(tr("放弃，不保存"), role: .destructive) { DietService.delete(session, in: context) }
                }
        } footer: {
            Text(tr("点开始时间可以修改。关掉 App 也会继续计时。"))
        }
    }

    private func timeRow(_ title: String, _ date: Date) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(Self.timeText(date)).monospacedDigit().foregroundStyle(Color.accentColor)
        }
        .frame(minHeight: 28)
    }

    static func timeText(_ date: Date) -> String {
        "\(date.formatted(.dateTime.month().day().locale(.app))) \(clockText(date))"
    }

    // MARK: 开始

    private var startSection: some View {
        Section {
            ChipPicker(options: FastingPlan.presets.map { (Optional($0), FastingPlan.title($0)) } + [(nil, tr("自定义"))],
                       selection: Binding(get: { isCustom ? nil : hours }, set: { value in
                           isCustom = value == nil
                           if let value { hours = value }
                       }))
            if isCustom {
                Stepper(value: $hours, in: FastingPlan.range, step: 1) {
                    Text(tr("断食 \(DietText.one(hours)) 小时")).monospacedDigit()
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(hours >= 24 ? tr("断食 24 小时") : tr("断食 \(DietText.one(hours)) 小时，进食窗口 \(DietText.one(24 - hours)) 小时"))
                Text(tr("现在开始，\(Self.timeText(Date().addingTimeInterval(hours * 3600))) 结束")).font(.caption).foregroundStyle(.secondary)
                if hours > 18 { Text(tr("时间较长，不建议经常做，也不适合新手。")).font(.caption).foregroundStyle(.orange) }
            }
            Button { DietService.startFast(hours: hours, in: context) } label: { Text(tr("开始断食")).font(.headline).frame(maxWidth: .infinity, minHeight: 36) }
                .buttonStyle(.borderedProminent)
        } header: {
            Text(tr("选择方案"))
        } footer: {
            if let last = history.first, let ended = last.endedAt,
               let end = FastingPlan.eatingWindowEnd(endedAt: ended, targetHours: last.targetHours, now: Date()) {
                Text(tr("进食窗口到 \(Self.timeText(end))。"))
            }
        }
    }

    /// 开始时间不能早于上一次结束
    private func earliestStart(for session: FastingSession) -> Date {
        let previousEnd = history.filter { $0 !== session && $0.startedAt < session.startedAt }.compactMap(\.endedAt).max() ?? .distantPast
        return min(session.startedAt, max(previousEnd, session.startedAt.addingTimeInterval(-3 * 86400)))
    }

    private func deletePending() {
        guard let session = pendingDelete else { return }
        pendingDelete = nil
        DietService.delete(session, in: context)
    }
}

private struct FastingStats: View {
    let sessions: [FastingSession]
    var body: some View {
        let durations = sessions.map { ($0.endedAt ?? $0.startedAt).timeIntervalSince($0.startedAt) }
        let done = zip(sessions, durations).filter { $1 >= $0.targetHours * 3600 }.count
        HStack {
            StatTile(value: "\(done) / \(sessions.count)", label: tr("达到目标"))
            StatTile(value: DietText.one(durations.reduce(0, +) / Double(max(1, durations.count)) / 3600), label: tr("平均小时"))
            StatTile(value: DietText.one((durations.max() ?? 0) / 3600), label: tr("最长小时"))
        }
    }
}

private struct FastingHistoryRow: View {
    let session: FastingSession
    var body: some View {
        let duration = (session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt)
        let reached = duration >= session.targetHours * 3600
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(DietText.hours(duration)).font(.headline)
                Text(tr("\(FastingView.timeText(session.startedAt)) 至 \(FastingView.timeText(session.endedAt ?? session.startedAt))"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(FastingPlan.title(session.targetHours)).font(.subheadline.monospacedDigit())
                Text(reached ? tr("已达成") : tr("未达成")).font(.caption).foregroundStyle(reached ? Color.accentColor : .secondary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 修改开始、结束时间和目标
private struct FastingEditView: View {
    let session: FastingSession
    let earliest: Date
    let onDelete: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var hours: Double
    private let isActive: Bool

    init(session: FastingSession, earliest: Date, onDelete: @escaping () -> Void) {
        self.session = session
        self.earliest = earliest
        self.onDelete = onDelete
        isActive = session.endedAt == nil
        _start = State(initialValue: session.startedAt)
        _end = State(initialValue: session.endedAt ?? Date())
        _hours = State(initialValue: session.targetHours)
    }

    /// 设备时间调早后，记录可能晚于现在，上界不能小于下界
    private var range: ClosedRange<Date> { earliest...max(earliest, Date.now) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(tr("开始"), selection: $start, in: range)
                    if !isActive { DatePicker(tr("结束"), selection: $end, in: range) }
                    Stepper(value: $hours, in: min(hours, FastingPlan.range.lowerBound)...FastingPlan.range.upperBound, step: 1) {
                        Text(tr("目标 \(DietText.one(hours)) 小时")).monospacedDigit()
                    }
                } footer: {
                    if !isActive, end <= start { Text(tr("结束时间要晚于开始时间。")).foregroundStyle(.orange) }
                    else { Text(tr("时长 \(DietText.hours((isActive ? Date() : end).timeIntervalSince(start)))")) }
                }
                Section { Button(tr("删除记录"), role: .destructive) { onDelete(); dismiss() } }
            }
            .navigationTitle(tr("修改断食"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("保存")) {
                        DietService.updateFast(session, startedAt: start, endedAt: isActive ? nil : end, targetHours: hours, in: context)
                        dismiss()
                    }
                    .disabled(!isActive && end <= start)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
