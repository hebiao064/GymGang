import SwiftUI

struct IntervalListView: View {
    @Environment(PhoneStore.self) private var store

    var body: some View {
        List(store.library.intervals.isEmpty ? WatchInterval.presets : store.library.intervals) { plan in
            NavigationLink { IntervalSetupView(plan: plan) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.displayName).font(.headline).lineLimit(2)
                    Text(plan.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(minHeight: 44)
            }
        }
        .navigationTitle(tr("间歇计时"))
    }
}

/// 开始前可以临时调整；要保存方案请在手机上改
private struct IntervalSetupView: View {
    @Environment(IntervalRunner.self) private var interval
    @State var plan: WatchInterval

    var body: some View {
        List {
            Section {
                Button { interval.start(plan) } label: {
                    Label(tr("开始"), systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .foregroundStyle(.white)
                .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(Color.brand))
            } footer: {
                Text(tr("共 \(clockText(TimeInterval(plan.phases.last?.end ?? 0)))"))
            }
            Section {
                stepper(tr("准备"), $plan.prepare, 0...60, step: 5, text: seconds)
                stepper(tr("运动"), $plan.work, 5...600, step: 5, text: seconds)
                stepper(tr("休息"), $plan.rest, 0...600, step: 5, text: seconds)
                stepper(tr("轮数"), $plan.rounds, 1...60, step: 1, text: { tr("\($0) 轮") })
                stepper(tr("组数"), $plan.sets, 1...20, step: 1, text: { tr("\($0) 组") })
                if plan.sets > 1 { stepper(tr("组间休息"), $plan.setRest, 0...600, step: 10, text: seconds) }
            }
        }
        .navigationTitle(plan.displayName)
    }

    private func seconds(_ n: Int) -> String { tr("\(n) 秒") }

    private func stepper(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int, text: (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Stepper(value: value, in: range, step: step) {
                Text(text(value.wrappedValue)).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            }
            .accessibilityLabel(title)
        }
    }
}

struct IntervalRunView: View {
    @Environment(IntervalRunner.self) private var interval
    @Environment(HealthSession.self) private var health
    @State private var confirmStop = false

    var body: some View {
        if let record = interval.record {
            FinishView(workout: record) { _ in interval.keep() } discard: { interval.discard() }
        } else if let run = interval.run, let position = interval.position {
            let phase = position.phase
            VStack(spacing: 4) {
                Text(phase.title).font(.title3.bold()).foregroundStyle(color(phase.kind))
                time(run, position)
                    .font(.system(size: 56, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Text(tr("第 \(phase.round)/\(run.plan.rounds) 轮") + (run.plan.sets > 1 ? tr(" · \(phase.set)/\(run.plan.sets) 组") : ""))
                    if health.heartRate > 0 { Label("\(Int(health.heartRate))", systemImage: "heart.fill").foregroundStyle(.red).accessibilityLabel(tr("心率 \(Int(health.heartRate))")) }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    button("stop.fill", tr("提前结束")) { confirmStop = true }
                    button(run.isPaused ? "play.fill" : "pause.fill", run.isPaused ? tr("继续") : tr("暂停"), prominent: true) { interval.togglePause() }
                    button("forward.end.fill", tr("跳到下一阶段")) { interval.skip() }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .navigationTitle(run.plan.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(tr("提前结束？"), isPresented: $confirmStop, titleVisibility: .visible) {
                Button(tr("结束")) { interval.stop() }
                Button(tr("继续"), role: .cancel) {}
            }
        } else {
            ProgressView()
        }
    }

    /// 走时交给系统刷新，屏幕变暗时也准
    @ViewBuilder
    private func time(_ run: WatchIntervalRun, _ position: WatchIntervalRun.Position) -> some View {
        if let anchor = run.anchor {
            Text(timerInterval: anchor.addingTimeInterval(TimeInterval(position.phase.start))...anchor.addingTimeInterval(TimeInterval(position.phase.end)), countsDown: true)
        } else {
            Text(clockText(TimeInterval(position.secondsLeft)))
        }
    }

    private func color(_ kind: WatchInterval.Phase.Kind) -> Color {
        switch kind {
        case .prepare: .yellow
        case .work: .green
        case .rest, .setRest: .brand
        }
    }

    private func button(_ icon: String, _ label: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(prominent ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
