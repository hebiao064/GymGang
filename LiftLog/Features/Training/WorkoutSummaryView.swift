import SwiftData
import SwiftUI

/// 训练完成后的总结
struct WorkoutSummaryView: View {
    @Environment(\.modelContext) private var context
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @Bindable var workout: Workout
    let finishDate: Date
    let onClose: () -> Void
    @State private var summary: WorkoutSummary?
    @State private var sharing = false

    var body: some View {
        // 用 ZStack 而不是 Group：内容切换时 task 不会重跑
        ZStack {
            if workout.endedAt != nil { content } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .pageBackground()
        .task {
            guard summary == nil else { return }
            // 在这里才真正结束训练：此时训练中页面已移除，不会再读取被删除的组
            if workout.endedAt == nil { WorkoutService.finish(workout, in: context, at: finishDate) }
            let loaded = await WorkoutSummary.load(workoutID: workout.id, container: context.container)
            withAnimation { summary = loaded }
        }
        .sheet(isPresented: $sharing) { SharePosterView(workout: workout) }
    }

    private var content: some View {
        let totals = WorkoutSummary.Totals(workout)
        return ScrollView {
            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 52)).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    Text(tr("训练完成")).font(.title.bold())
                    Text("\(workout.displayName) · \(clockText(workout.startedAt))–\(clockText(workout.endedAt ?? finishDate))")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(.vertical, 12)
                HStack(spacing: 8) {
                    StatTile(value: durationText(totals.duration), label: tr("时长"))
                    StatTile(value: unit.volume(totals.volumeKg), label: tr("容量"))
                    StatTile(value: "\(totals.sets)", label: tr("组数"))
                }
                .card()
                if let summary, !summary.records.isEmpty { records(summary.records) }
                if let last = summary?.last { comparison(totals, last: last) }
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(tr("训练感受"))
                    FeelingPicker(feeling: $workout.feeling)
                    TextField(tr("写点心得…"), text: $workout.note, axis: .vertical).lineLimit(1...6).frame(minHeight: 44)
                }
                .card()
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button { sharing = true } label: {
                    Label(tr("分享海报"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                Button(action: close) { Text(tr("返回首页")).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.borderedProminent)
            }
            .fontWeight(.semibold)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private func close() {
        TrainingKeyboard.hide()
        try? context.save()
        onClose()
    }

    private func records(_ records: [WorkoutSummary.Record]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(tr("个人纪录")) { Text(tr("\(records.count) 项")).font(.subheadline).foregroundStyle(.secondary) }
            ForEach(records) { record in
                HStack(spacing: 12) {
                    Image(systemName: "trophy.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.exercise).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text(record.pr.title).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(record.pr.text(record.pr.value, unit: unit)).font(.subheadline.bold().monospacedDigit())
                        Text(tr("之前 \(record.pr.text(record.pr.previous, unit: unit))")).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }

    private func comparison(_ now: WorkoutSummary.Totals, last: (date: Date, totals: WorkoutSummary.Totals)) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(tr("和上次相比")) {
                Text(last.date.formatted(.dateTime.month().day().locale(.app))).font(.subheadline).foregroundStyle(.secondary)
            }
            row(tr("容量"), now.volumeKg, last.totals.volumeKg) { unit.volume($0) }
            row(tr("组数"), Double(now.sets), Double(last.totals.sets)) { tr("\(Int($0)) 组") }
            row(tr("时长"), now.duration, last.totals.duration) { durationText($0) }
        }
        .card()
    }

    private func row(_ title: String, _ now: Double, _ last: Double, text: (Double) -> String) -> some View {
        let delta = now - last
        let same = text(abs(delta)) == text(0)
        return HStack {
            Text(title)
            Spacer()
            Text(tr("上次 \(text(last))")).foregroundStyle(.secondary)
            Text(same ? tr("持平") : "\(delta > 0 ? "+" : "−")\(text(abs(delta)))")
                .fontWeight(.semibold)
                .foregroundStyle(delta > 0 && !same ? Color.accentColor : .secondary)
                .frame(minWidth: 84, alignment: .trailing)
        }
        .font(.subheadline.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}
