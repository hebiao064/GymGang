import SwiftUI

/// 首页：手机上的训练、今日计划、快速开始、个人模板
struct HomeView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    @State private var restoring: WatchWorkout?

    var body: some View {
        @Bindable var training = training
        TimelineView(.everyMinute) { context in
            List {
                if store.needsUpdate {
                    Label(tr("手机上的 GymGang 版本更新，请先更新手表 App"), systemImage: "exclamationmark.arrow.circlepath").font(.footnote)
                }
                if let shared = training.shared {
                    // 真的发没发出去要看手机，这里只说谁来发
                    let isReceived = shared.isSubmitted && !store.isWaiting(for: shared.id)
                    Label(isReceived ? tr("手机会发到朋友圈") : tr("手机收到后，会发到朋友圈"), systemImage: "iphone").font(.footnote)
                }
                if let phone = store.phoneWorkout { phoneSection(phone) }
                planSection(context.date)
                Section {
                    NavigationLink { StartView(plan: nil) } label: { HomeRow(icon: "figure.strengthtraining.traditional", title: tr("自由训练"), detail: tr("边练边加动作")) }
                    NavigationLink { IntervalListView() } label: { HomeRow(icon: "timer", title: tr("间歇计时"), detail: tr("Tabata、HIIT")) }
                }
                if !store.library.routines.isEmpty {
                    Section(tr("个人模板")) {
                        ForEach(store.library.routines) { routine in
                            NavigationLink { StartView(plan: routine) } label: { PlanRow(plan: routine) }
                        }
                    }
                }
                status(context.date)
                if !store.discarded.isEmpty { discardedSection }
            }
        }
        .navigationTitle("GymGang")
        .confirmationDialog(tr("找回这次训练？"), isPresented: Binding { restoring != nil } set: { if !$0 { restoring = nil } }, titleVisibility: .visible, presenting: restoring) { workout in
            Button(tr("找回并保存")) { store.restore(workout) }
            Button(tr("取消"), role: .cancel) {}
        }
        .alert(tr("手机上的训练已结束"), isPresented: $training.phoneEnded) {
            Button(tr("好")) {}
        } message: {
            Text(tr("手表不再记录这次训练，可以在手机上查看。"))
        }
    }

    /// 7 天内放弃的，点错了从这里找回
    private var discardedSection: some View {
        Section(tr("放弃的训练")) {
            ForEach(store.discarded) { workout in
                Button { restoring = workout } label: {
                    HomeRow(icon: "arrow.uturn.backward", title: workout.displayName, detail: tr("\(workout.startedAt.formatted(.dateTime.month(.defaultDigits).day().hour().minute().locale(.app))) · \(workout.doneSets.count) 组，点按找回"))
                }
            }
        }
    }

    private func phoneSection(_ workout: WatchWorkout) -> some View {
        Section(tr("手机正在训练")) {
            Button { training.followPhone() } label: {
                HomeRow(icon: "iphone.gen3", title: workout.displayName, detail: tr("已完成 \(workout.doneSets.count)/\(workout.allSets.count) 组，点按继续"))
            }
        }
    }

    @ViewBuilder
    private func planSection(_ now: Date) -> some View {
        let plans = store.library.todayPlans(at: now, finished: store.finishedDays).filter { $0.id != store.phoneWorkout?.dayID }
        if !plans.isEmpty {
            Section(tr("今日计划")) {
                ForEach(plans) { plan in
                    NavigationLink { StartView(plan: plan) } label: { PlanRow(plan: plan, icon: "calendar") }
                }
            }
        } else if !store.hasLibrary {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("还没有同步")).font(.headline)
                    Text(tr("在手机上打开一次 GymGang，模板和计划会自动传过来。现在也可以先自由训练。")).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } else if let next = store.library.planDays.first(where: { ($0.date ?? .distantPast) > now && !store.finishedDays.contains($0.id) }) {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("今天没有安排")).font(.headline)
                    Text(tr("下一次：\(next.displayName) · \((next.date ?? now).formatted(.dateTime.month().day().weekday().locale(.app)))"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func status(_ now: Date) -> some View {
        let week = WatchGlance(trained: store.library.trained, unsynced: store.unsynced).week(at: now)
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("本周练了 \(week.count) 天")).font(.headline)
                WeekDots(week: week)
                if week.count > 0 {
                    Text(week.volumeKg > 0 ? "\(week.timeText) · \(store.unit.volume(week.volumeKg))" : week.timeText).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            if !store.unsynced.isEmpty {
                Label(tr("\(store.unsynced.count) 次训练等待同步到手机"), systemImage: "arrow.triangle.2.circlepath").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

private struct HomeRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(Color.brand).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(2)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
    }
}

private struct PlanRow: View {
    let plan: WatchPlan
    var icon = "list.bullet"

    var body: some View {
        HomeRow(icon: icon, title: plan.displayName, detail: tr("\(plan.items.count) 个动作 · \(plan.items.reduce(0) { $0 + $1.sets.count }) 组"))
    }
}

/// 周一到周日，练过的日子填满
private struct WeekDots: View {
    let week: WatchGlance.Week
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { i in
                Text(WeekdayText.letter(i + 2))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(week.days[i] ? Color.onTrained : i == week.today ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 18)
                    .background(week.days[i] ? AnyShapeStyle(Color.trained) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 6))
            }
        }
        .accessibilityHidden(true)
    }
}

/// 开始前确认：列出动作，避免误触
struct StartView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(TrainingEngine.self) private var training
    /// 为空就是自由训练
    let plan: WatchPlan?
    /// 手机上还有一场没练完的
    @State private var asksWhich = false

    var body: some View {
        List {
            Section {
                Button { if store.phoneWorkout == nil { training.start(plan) } else { asksWhich = true } } label: {
                    Label(tr("开始"), systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(Color.onBrand)
                .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(Color.brand))
            }
            if let plan {
                Section {
                    if !plan.subtitle.isEmpty { Text(plan.subtitle).font(.footnote).foregroundStyle(.secondary) }
                    ForEach(Array(plan.items.enumerated()), id: \.offset) { _, item in
                        if let exercise = store.library.exercise(item.key) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.displayName).font(.body).lineLimit(2)
                                Text(summary(item, exercise)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                Text(tr("开始后从动作列表里添加要练的动作。")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(plan?.displayName ?? tr("自由训练"))
        .confirmationDialog(tr("手机上还有一场没练完"), isPresented: $asksWhich, titleVisibility: .visible) {
            if let phone = store.phoneWorkout { Button(tr("接着练「\(phone.displayName)」")) { training.followPhone() } }
            Button(tr("另外开始")) { training.start(plan) }
            Button(tr("取消"), role: .cancel) {}
        }
    }

    private func summary(_ item: WatchPlan.Item, _ exercise: WatchExercise) -> String {
        let work = item.sets.filter { !$0.isWarmup }
        var text = tr("\(work.count) 组")
        if let first = work.first {
            if first.reps > 0 { text += " × \(first.reps)" } else if first.seconds > 0 { text += " × \(clockText(TimeInterval(first.seconds)))" }
        }
        if let last = exercise.last.first { text += tr(" · 上次 \(last.text(WatchMode(rawValue: exercise.mode) ?? .weightReps, unit: store.unit))") }
        return text
    }
}
