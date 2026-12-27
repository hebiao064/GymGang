import Photos
import SwiftUI

/// 导出带轨迹和数据的视频
struct LiftExportSheet: View {
    let fileName: String
    let overlay: LiftOverlay
    let title: String
    let detail: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var options = LiftExporter.Options()
    @State private var stage = Stage.options
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @State private var duration = 0.0
    @State private var saving = Saving.none
    @State private var problem: Problem?
    /// 每次打开用一个独立的临时目录，关闭时整个删掉
    @State private var folder = FileManager.default.temporaryDirectory.appending(path: "LiftExport-\(UUID().uuidString)", directoryHint: .isDirectory)

    private enum Stage: Equatable { case options, exporting, done(URL) }
    private enum Saving { case none, running, saved }
    private enum Problem: Identifiable {
        case export(String), save(String), permission
        var id: String { message }
        var title: String { if case .export = self { tr("导出失败") } else { tr("没有存到相册") } }
        var message: String {
            switch self {
            case .export(let m), .save(let m): m
            case .permission: tr("没有存入相册的权限。请在系统「设置」中允许本 App 添加照片，或用分享保存。")
            }
        }
    }

    private var hasPose: Bool { !overlay.analysis.poses.isEmpty }
    /// 标定时是否只选了一段
    private var isTrimmed: Bool {
        let c = overlay.analysis.calibration
        return duration > 0 && (c.start > 0.3 || (c.end > 0 && c.end < duration - 0.3))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .options: form
                case .exporting: exporting
                case .done(let url): done(url)
                }
            }
            .navigationTitle(tr("导出视频"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if stage != .exporting {
                    ToolbarItem(placement: .cancellationAction) { Button(stage == .options ? tr("取消") : tr("完成")) { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(stage != .options)
        .task {
            guard let info = try? await LiftVideoInfo.load(LiftFiles.url(fileName)) else { return }
            duration = info.duration
            options.onlyAnalyzed = isTrimmed
        }
        .onChange(of: phase) {
            if phase == .background, stage == .exporting {
                task?.cancel()
                stage = .options
                problem = .export(LiftVideoError.interrupted.localizedDescription)
            }
        }
        .keepsAwake(stage == .exporting)
        .onDisappear {
            task?.cancel()
            LiftFiles.remove(folder)
        }
        .alert(problem?.title ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }, presenting: problem) { p in
            if case .permission = p {
                Button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                Button(tr("取消"), role: .cancel) {}
            } else {
                Button(tr("好")) {}
            }
        } message: { Text($0.message) }
    }

    private var form: some View {
        Form {
            Section(tr("叠加内容")) {
                Toggle(tr("杠铃轨迹"), isOn: $options.overlay.path)
                Toggle(tr("实时速度"), isOn: $options.overlay.speed)
                if hasPose {
                    Toggle(tr("人体骨架"), isOn: $options.overlay.skeleton)
                    Toggle(tr("关节角度"), isOn: $options.overlay.angles)
                }
            }
            Section {
                Toggle(tr("片尾加整组总结"), isOn: $options.includesSummary)
                Toggle(tr("保留原声"), isOn: $options.keepsAudio)
                if isTrimmed { Toggle(tr("只导出分析的片段"), isOn: $options.onlyAnalyzed) }
            } footer: {
                Text(tr("导出为 MP4，长边最大 1920 像素。原视频不会改动。"))
            }
            Section {
                Button(action: start) { Text(tr("开始导出")).font(.headline).frame(maxWidth: .infinity, minHeight: 32) }
            }
        }
    }

    private var exporting: some View {
        VStack(spacing: 18) {
            Text("\(Int(progress * 100))%").font(.largeTitle.bold().monospacedDigit())
            ProgressView(value: progress).accessibilityLabel(tr("导出进度"))
            Text(tr("请让 App 保持在前台")).font(.footnote).foregroundStyle(.secondary)
            Button {
                task?.cancel()
                stage = .options
            } label: { Text(tr("取消")).frame(minWidth: 120, minHeight: 44).contentShape(.rect) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func done(_ url: URL) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green).accessibilityHidden(true)
            Text(tr("导出完成")).font(.title2.bold())
            VStack(spacing: 12) {
                Button { save(url) } label: {
                    Label(saving == .saved ? tr("已存到相册") : saving == .running ? tr("正在保存") : tr("存到相册"), systemImage: saving == .saved ? "checkmark" : "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving != .none)
                ShareLink(item: url) { Label(tr("分享"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.bordered)
                Button {
                    saving = .none
                    stage = .options
                } label: { Text(tr("换个设置再导出")).frame(minHeight: 44).contentShape(.rect) }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() {
        progress = 0
        saving = .none
        stage = .exporting
        var options = options
        options.title = title
        options.detail = detail
        let source = LiftFiles.url(fileName), overlay = overlay, folder = folder
        let target = folder.appending(path: Self.safeName(title) + ".mp4")
        task = Task {
            let work = Task.detached(priority: .userInitiated) { [options] in
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let info = try await LiftVideoInfo.load(source)
                try await LiftExporter.export(info, overlay: overlay, options: options, to: target) { value in
                    Task { @MainActor in progress = value }
                }
            }
            do {
                try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                if !Task.isCancelled { stage = .done(target) }
            } catch {
                guard !Task.isCancelled else { return }
                stage = .options
                problem = .export(error.localizedDescription)
            }
        }
    }

    private func save(_ url: URL) {
        saving = .running
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                saving = .none
                problem = .permission
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
                }
                saving = .saved
            } catch {
                saving = .none
                problem = .save(error.localizedDescription)
            }
        }
    }

    /// 动作名里可能有不能当文件名的字符
    static func safeName(_ name: String) -> String {
        let s = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? tr("训练视频") : String(s.prefix(40))
    }
}
