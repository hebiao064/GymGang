import SwiftData
import SwiftUI

extension IntervalEngine: Identifiable {}

private extension IntervalPhase.Kind {
    var color: Color {
        switch self {
        case .prepare: .orange
        case .work: .green
        case .rest: .blue
        case .setRest: .purple
        }
    }
    var symbol: String {
        switch self {
        case .prepare: "figure.walk"
        case .work: "flame.fill"
        case .rest: "lungs.fill"
        case .setRest: "cup.and.saucer.fill"
        }
    }
}

/// 全屏计时
struct IntervalRunView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let engine: IntervalEngine
    @State private var confirmEnd = false
    @State private var confirmRestart = false
    @State private var idleDisabledBefore = false

    var body: some View {
        NavigationStack {
            Group {
                if let position = engine.position {
                    running(position)
                } else {
                    IntervalResultView(engine: engine)
                }
            }
            .navigationTitle(engine.plan.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if engine.state != .finished {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(tr("结束")) {
                            // 还在准备阶段，没什么可保存的
                            if engine.position?.phase.kind == .prepare { dismiss() } else { confirmEnd = true }
                        }
                        .confirmationDialog(tr("提前结束？"), isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button(tr("结束训练"), role: .destructive) { engine.finishNow() }
                            Button(tr("继续训练"), role: .cancel) {}
                        }
                    }
                }
            }
        }
        .onAppear {
            idleDisabledBefore = UIApplication.shared.isIdleTimerDisabled
            engine.restart()
            keepAwake()
        }
        .onDisappear {
            engine.tearDown()
            UIApplication.shared.isIdleTimerDisabled = idleDisabledBefore
        }
        .onChange(of: engine.state) { keepAwake() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: engine.scheduleNotifications()
            case .active: IntervalEngine.removeNotifications()
            default: break
            }
        }
    }

    /// 暂停和结束后允许锁屏，免得忘了关一直耗电
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = engine.state == .running || idleDisabledBefore
    }

    private func running(_ position: IntervalPosition) -> some View {
        let phase = position.phase
        return VStack(spacing: 20) {
            HStack(spacing: 24) {
                Text(tr("第 \(phase.round) / \(engine.plan.rounds) 轮"))
                if engine.plan.sets > 1 { Text(tr("第 \(phase.set) / \(engine.plan.sets) 组")) }
            }
            .font(.title3.weight(.semibold).monospacedDigit())

            ring(position)
                .frame(maxWidth: 340, maxHeight: .infinity)

            Text(next(after: position.index)).font(.headline).foregroundStyle(.secondary)

            HStack(alignment: .bottom, spacing: 28) {
                control(tr("重来"), "arrow.counterclockwise") {
                    // 按钮挨着暂停，已经练了一会儿就先确认，免得误触丢掉进度
                    if position.phase.kind == .prepare { engine.restart() } else { confirmRestart = true }
                }
                .confirmationDialog(tr("从头开始？"), isPresented: $confirmRestart, titleVisibility: .visible) {
                    Button(tr("重新开始"), role: .destructive) { engine.restart() }
                    Button(tr("取消"), role: .cancel) {}
                } message: {
                    Text(tr("这次已经完成的部分不会保留。"))
                }
                control(engine.state == .running ? tr("暂停") : tr("继续"), engine.state == .running ? "pause.fill" : "play.fill", large: true) {
                    engine.state == .running ? engine.pause() : engine.resume()
                }
                control(tr("跳过"), "forward.end.fill") { engine.skip() }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(phase.kind.color.opacity(0.14).ignoresSafeArea())
        .animation(.easeOut(duration: 0.25), value: phase.kind)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func ring(_ position: IntervalPosition) -> some View {
        let phase = position.phase
        return ZStack {
            Circle().stroke(phase.kind.color.opacity(0.22), lineWidth: 16)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: engine.state != .running)) { timeline in
                let now = IntervalMath.position(in: engine.phases, elapsed: engine.elapsed(at: timeline.date))
                Circle()
                    .trim(from: 0, to: 1 - (now?.progress ?? 1))
                    .stroke(phase.kind.color, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 2) {
                Label { Text(phase.title) } icon: { Image(systemName: phase.kind.symbol).foregroundStyle(phase.kind.color) }
                    .font(.title.bold())
                Text(position.secondsLeft < 60 ? "\(position.secondsLeft)" : durationText(TimeInterval(position.secondsLeft)))
                    .font(.system(size: 110, weight: .bold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                Text(tr("共剩 \(durationText(engine.total - TimeInterval(phase.end) + TimeInterval(position.secondsLeft)))"))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(34)
        }
        .padding(8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("\(phase.title)，剩余\(spokenDuration(position.secondsLeft))"))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func next(after index: Int) -> String {
        guard engine.phases.indices.contains(index + 1) else { return tr("最后一段，坚持住") }
        let phase = engine.phases[index + 1]
        return tr("接下来：\(phase.title)\(spokenDuration(phase.seconds))")
    }

    private func control(_ title: String, _ symbol: String, large: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(large ? .largeTitle : .title2)
                    .frame(width: large ? 88 : 64, height: large ? 88 : 64)
                    .foregroundStyle(large ? Color(.systemBackground) : Color.primary)
                    .background(large ? Color.primary : Color(.secondarySystemFill), in: .circle)
                Text(title).font(.subheadline)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 结束后的小结，可选记为一次训练
private struct IntervalResultView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let engine: IntervalEngine
    @State private var recorded = false

    var body: some View {
        let isComplete = engine.completedRounds >= engine.totalRounds
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: isComplete ? "checkmark.circle.fill" : "flag.checkered")
                    .font(.system(size: 64))
                    .foregroundStyle(isComplete ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
                Text(isComplete ? tr("全部完成") : tr("训练结束")).font(.title.bold())
                HStack {
                    StatTile(value: durationText(engine.activeSeconds), label: tr("实际用时"))
                    StatTile(value: "\(engine.completedRounds)/\(engine.totalRounds)", label: tr("完成轮数"))
                }
                .card()
                Text(engine.plan.summary).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
            .padding(.top, 40)
        }
        .pageBackground()
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button {
                    engine.record(in: context)
                    recorded = true
                } label: {
                    Label(recorded ? tr("已记入训练历史") : tr("记为一次训练"), systemImage: recorded ? "checkmark" : "square.and.pencil")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .disabled(recorded || engine.activeSeconds < 1)
                Button { recorded = false; engine.restart() } label: { Text(tr("再来一次")).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
            .padding()
            .background(.bar)
        }
        .sensoryFeedback(.success, trigger: recorded) { _, done in done }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(tr("关闭")) { dismiss() } } }
    }
}
