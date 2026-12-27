import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI

/// 杠铃轨迹与速度分析
struct LiftVideoHomeView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \LiftVideo.date, order: .reverse) private var videos: [LiftVideo]
    @State private var showsPicker = false
    @State private var showsCamera = false
    @State private var picked: PhotosPickerItem?
    @State private var loading: Task<Void, Never>?
    /// 等相机关闭后再弹信息页，两个弹层不能同时切换
    @State private var captured: LiftVideoCamera.Outcome?
    @State private var draft: LiftVideoDraft?
    /// 信息页保存后，等它收起再进入分析
    @State private var created: LiftVideo?
    @State private var opened: Opened?
    @State private var asksDelete: LiftVideo?
    /// 等详情页退出后再删，避免界面读取已删除的数据
    @State private var pendingDelete: LiftVideo?
    @State private var problem: Problem?

    private struct Opened: Hashable {
        let video: LiftVideo
        var startsAnalyzing = false
    }
    private enum Problem: Identifiable {
        case load, camera, record, delete
        var id: Self { self }
        var text: String {
            switch self {
            case .load: tr("无法读取这段视频，请换一段再试。如果视频在 iCloud 上，需要联网下载。")
            case .camera: tr("没有相机权限。请在系统「设置」中允许本 App 使用相机。")
            case .record: tr("视频没有保存下来，请检查设备剩余空间后重试。")
            case .delete: tr("删除没有保存成功，请检查设备剩余空间后重试。")
            }
        }
    }

    var body: some View {
        Group {
            if videos.isEmpty { empty } else { list }
        }
        .navigationTitle(tr("动作视频分析"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu(tr("新建分析"), systemImage: "plus") {
                    if LiftVideoCamera.isAvailable { Button(tr("拍摄视频"), systemImage: "video", action: openCamera) }
                    Button(tr("从相册选择"), systemImage: "photo.on.rectangle") { showsPicker = true }
                }
            }
        }
        .overlay { if loading != nil { loadingPanel } }
        .photosPicker(isPresented: $showsPicker, selection: $picked, matching: .videos, preferredItemEncoding: .current)
        .onChange(of: picked) { if let picked { importPicked(picked) } }
        .fullScreenCover(isPresented: $showsCamera, onDismiss: useCaptured) {
            LiftVideoCamera { outcome in
                captured = outcome
                showsCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(item: $draft, onDismiss: openCreated) { draft in
            LiftNewVideoSheet(draft: draft) { created = $0 }
        }
        .navigationDestination(item: $opened) { item in
            LiftVideoDetailView(video: item.video, startsAnalyzing: item.startsAnalyzing) { pendingDelete = item.video }
                .onDisappear(perform: deletePending)
        }
        .confirmationDialog(tr("删除这条分析？"), isPresented: Binding { asksDelete != nil } set: { if !$0 { asksDelete = nil } }, titleVisibility: .visible, presenting: asksDelete) { video in
            Button(tr("删除记录和视频"), role: .destructive) { delete(video) }
        } message: { _ in
            Text(tr("App 里保存的这段视频会一起删除，相册里的原视频不受影响。"))
        }
        .alert(tr("提示"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }, presenting: problem) { p in
            if p == .camera {
                Button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                Button(tr("取消"), role: .cancel) {}
            } else {
                Button(tr("好")) {}
            }
        } message: { Text($0.text) }
        .onDisappear {
            loading?.cancel()
            loading = nil
        }
        #if DEBUG
        .task { if DemoData.isEnabled, videos.isEmpty { await LiftVideoDemo.fill(context) } }
        #endif
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(tr("分析杠铃轨迹和速度"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
        } description: {
            Text(tr("手机固定在身体侧面，与杠铃片差不多高，整组都能看到完整的杠铃片。\n视频只在这台设备上处理，不会上传。"))
        } actions: {
            if LiftVideoCamera.isAvailable { Button(tr("拍摄视频"), action: openCamera).buttonStyle(.borderedProminent) }
            Button(tr("从相册选择")) { showsPicker = true }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(videos) { video in
                    Button { opened = Opened(video: video) } label: { LiftVideoRow(video: video) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            // 不用 destructive 角色：确认前这一行还不能消失
                            Button(tr("删除"), systemImage: "trash") { asksDelete = video }.tint(.red)
                        }
                        .contextMenu { Button(tr("删除"), systemImage: "trash", role: .destructive) { asksDelete = video } }
                }
            } footer: {
                Text(tr("视频只在这台设备上处理，不会上传。"))
            }
        }
    }

    private var loadingPanel: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(tr("正在读取视频")).font(.subheadline)
            Button { loading?.cancel(); loading = nil } label: { Text(tr("取消")).frame(minWidth: 88, minHeight: 44).contentShape(.rect) }
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 6)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
    }

    // MARK: 导入

    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: problem = .camera
        default: showsCamera = true
        }
    }

    private func useCaptured() {
        switch captured {
        case .video(let url): loading = Task { await prepare(url) }
        case .failed: problem = .record
        case .cancelled, nil: break
        }
        captured = nil
    }

    private func importPicked(_ item: PhotosPickerItem) {
        picked = nil
        loading = Task {
            // 等系统选择器收起后再弹信息页
            try? await Task.sleep(for: .milliseconds(500))
            let movie = try? await item.loadTransferable(type: LiftPickedMovie.self)
            if Task.isCancelled {
                if let movie { LiftFiles.remove(movie.url) }
                return
            }
            guard let movie else {
                loading = nil
                problem = .load
                return
            }
            await prepare(movie.url)
        }
    }

    private func prepare(_ url: URL) async {
        let result = try? await LiftVideoDraft.load(url)
        guard !Task.isCancelled else { return LiftFiles.remove(url) }
        loading = nil
        if let result { draft = result } else {
            LiftFiles.remove(url)
            problem = .load
        }
    }

    private func openCreated() {
        guard let video = created else { return }
        created = nil
        opened = Opened(video: video, startsAnalyzing: true)
    }

    // MARK: 删除

    private func deletePending() {
        guard let video = pendingDelete else { return }
        pendingDelete = nil
        delete(video)
    }

    private func delete(_ video: LiftVideo) {
        do { try LiftVideoService.delete(video, in: context) } catch { problem = .delete }
    }
}

private struct LiftVideoRow: View {
    let video: LiftVideo
    @AppStorage(Pref.unit) private var unit = WeightUnit.kg
    @State private var summary: LiftSummary?
    @State private var isLoaded = false

    var body: some View {
        HStack(spacing: 14) {
            LiftThumbnail(fileName: video.fileName)
                .frame(width: 60, height: 80)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(video.displayName).font(.headline).lineLimit(2)
                Text([video.weightKg > 0 ? unit.text(video.weightKg) : nil, LiftFormat.date(video.date)].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(status).font(.subheadline.monospacedDigit()).foregroundStyle(summary == nil ? .secondary : .primary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: video.resultData) {
            let data = video.resultData
            summary = await Task.detached { LiftAnalysis.summary(from: data) }.value
            isLoaded = true
        }
    }

    private var status: String {
        guard let summary else { return isLoaded ? tr("还没有分析") : " " }
        return summary.reps > 0 ? tr("\(summary.reps) 次 · 平均 \(LiftFormat.speed(summary.meanVelocity)) m/s") : tr("没有识别到完整的动作")
    }
}
