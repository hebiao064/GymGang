import SwiftData
import SwiftUI

/// 标定 → 追踪 → 保存。旧的分析结果只在新的成功后才替换。
struct LiftAnalyzeView: View {
    let video: LiftVideo
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var info: LiftVideoInfo?
    @State private var calibration = LiftCalibration()
    /// 沿用已有的圆圈位置，不自动套用候选
    @State private var keepsCircle = false
    @State private var withPose = true
    @State private var stage = Stage.loading
    @State private var progress: LiftTracker.Progress?
    @State private var task: Task<Void, Never>?
    /// 丢失前已追踪的部分，从丢失处继续时会接上
    @State private var partial: LiftAnalysis?
    @State private var problem: String?

    private enum Stage: Equatable { case loading, calibrating, tracking, lost, unsaved, unreadable }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if stage != .tracking {
                        ToolbarItem(placement: .cancellationAction) {
                            // 重新对准时退回上一步，已追踪的部分还在
                            Button(tr("取消")) { if stage == .calibrating, partial != nil { stage = .lost } else { dismiss() } }
                        }
                    }
                }
        }
        .task { await load() }
        .onChange(of: phase) {
            // 切到后台后系统会停掉视频解码，提前结束并说明原因
            if phase == .background, stage == .tracking {
                task?.cancel()
                fail(LiftVideoError.interrupted)
            }
        }
        .keepsAwake(stage == .tracking)
        .onDisappear { task?.cancel() }
        .alert(tr("分析没有完成"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }, presenting: problem) { _ in
            Button(tr("好")) {}
        } message: { Text($0) }
    }

    private var title: String {
        switch stage {
        case .loading, .unreadable: tr("分析")
        case .calibrating: partial == nil ? tr("对准杠铃片") : tr("重新对准")
        case .tracking: tr("正在分析")
        case .lost: tr("追踪中断")
        case .unsaved: tr("没有保存")
        }
    }

    @ViewBuilder private var content: some View {
        switch stage {
        case .loading:
            ProgressView(tr("正在读取视频")).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unreadable:
            ContentUnavailableView(tr("无法读取这段视频"), systemImage: "video.slash", description: Text(tr("文件可能已损坏，或不在这台设备上。")))
        case .calibrating:
            if let info {
                LiftCalibrationView(info: info, calibration: $calibration, withPose: $withPose, isResuming: partial != nil, keepsCircle: keepsCircle, onStart: start)
                    .id(partial == nil)
            }
        case .tracking:
            if let info { LiftTrackingProgress(info: info, calibration: calibration, progress: progress, onCancel: cancel) }
        case .lost:
            if let partial { lost(partial) }
        case .unsaved:
            ContentUnavailableView {
                Label(tr("分析完成，但没有保存成功"), systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text(tr("请检查设备剩余空间，然后再试一次。"))
            } actions: {
                Button(tr("再保存一次")) { if let partial { finish(partial) } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private func lost(_ partial: LiftAnalysis) -> some View {
        let at = partial.lostAt ?? 0
        return ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "viewfinder.trianglebadge.exclamationmark").font(.system(size: 52)).foregroundStyle(.orange).accessibilityHidden(true)
                Text(tr("在 \(LiftFormat.clock(at)) 之后找不到杠铃片了")).font(.title3.bold()).multilineTextAlignment(.center)
                Text(tr("可能是被挡住、出了画面，或者移动太快变模糊。\(partial.summary.reps > 0 ? tr("在这之前识别到 \(partial.summary.reps) 次动作。") : tr("在这之前还没有识别到完整的动作。"))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 12) {
                    Button { resume(partial) } label: { Text(tr("从这一刻重新对准，继续追踪")).frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.borderedProminent)
                    Button { restart() } label: { Text(tr("从头重新标定")).frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.bordered)
                    Button { finish(partial) } label: { Text(tr("只保存已追踪的部分")).frame(maxWidth: .infinity, minHeight: 32) }
                        .buttonStyle(.bordered)
                }
                .padding(.top, 8)
            }
            .padding(24)
        }
        .pageBackground()
    }

    // MARK: 流程

    private func load() async {
        guard stage == .loading else { return }
        guard let loaded = try? await LiftVideoInfo.load(LiftFiles.url(video.fileName)) else { stage = .unreadable; return }
        info = loaded
        if let old = LiftAnalysis.decode(video.resultData) {
            calibration = old.calibration
            keepsCircle = true
        }
        stage = .calibrating
    }

    private func start() {
        guard let info else { return }
        progress = nil
        stage = .tracking
        let calibration = calibration, previous = partial, withPose = withPose
        task = Task {
            let work = Task.detached(priority: .userInitiated) {
                try LiftTracker.run(info, calibration: calibration, continuing: previous, withPose: withPose) { p in
                    Task { @MainActor in progress = p }
                }
            }
            do {
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard !Task.isCancelled else { return }
                if result.lostAt != nil {
                    partial = result
                    stage = .lost
                } else { finish(result) }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
    }

    private func cancel() {
        task?.cancel()
        keepsCircle = true
        stage = .calibrating
    }

    private func fail(_ error: Error) {
        keepsCircle = true
        stage = .calibrating
        problem = error.localizedDescription
    }

    private func resume(_ partial: LiftAnalysis) {
        guard let info else { return }
        calibration = partial.resumeCalibration(duration: info.duration)
        keepsCircle = false
        stage = .calibrating
    }

    private func restart() {
        if let partial { calibration = partial.calibration }
        partial = nil
        keepsCircle = true
        stage = .calibrating
    }

    private func finish(_ result: LiftAnalysis) {
        do {
            try LiftVideoService.save(result, to: video, in: context)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch {
            partial = result
            stage = .unsaved
        }
    }
}

private struct LiftTrackingProgress: View {
    let info: LiftVideoInfo
    let calibration: LiftCalibration
    let progress: LiftTracker.Progress?
    let onCancel: () -> Void

    var body: some View {
        let fraction = progress?.fraction ?? 0
        VStack(spacing: 20) {
            ZStack {
                Color.black
                if let p = progress, let image = p.preview {
                    Image(decorative: image, scale: 1).resizable()
                    GeometryReader { geo in
                        Circle()
                            .stroke(Color.accentColor, lineWidth: 3)
                            .frame(width: p.radius * 2 * geo.size.width, height: p.radius * 2 * geo.size.width)
                            .position(x: p.point.x * geo.size.width, y: p.point.y * geo.size.height)
                    }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .aspectRatio(info.aspect, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                ProgressView(value: fraction).accessibilityLabel(tr("分析进度"))
                HStack {
                    Text("\(Int(fraction * 100))%").font(.headline.monospacedDigit())
                    Spacer()
                    Text("\(LiftFormat.clock(progress?.time ?? calibration.start)) / \(LiftFormat.clock(calibration.end > 0 ? min(calibration.end, info.duration) : info.duration))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(tr("请让 App 保持在前台")).font(.footnote).foregroundStyle(.secondary)
            }
            Button(action: onCancel) { Text(tr("取消")).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
        }
        .padding()
        .pageBackground()
    }
}
