import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI

/// 身体数据首页里的进度照片入口
struct ProgressPhotoCard: View {
    @Query(Self.recent) private var photos: [ProgressPhoto]

    private static var recent: FetchDescriptor<ProgressPhoto> {
        var d = FetchDescriptor<ProgressPhoto>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 4
        return d
    }

    var body: some View {
        NavigationLink { ProgressPhotosView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tr("进度照片")).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if photos.isEmpty {
                    Text(tr("定期拍正面、侧面、背面，左右对比变化。照片只存在这台设备上。"))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                } else {
                    HStack(spacing: 8) {
                        // 刚插入还没保存时，查询可能短暂多于 4 张
                        ForEach(photos.prefix(4)) { photo in
                            ProgressPhotoImageView(photo: photo)
                                .aspectRatio(3 / 4, contentMode: .fit)
                                .background(Color(.tertiarySystemFill))
                                .clipShape(.rect(cornerRadius: 10))
                        }
                        // 不足 4 张时保持缩略图大小一致
                        ForEach(min(photos.count, 4)..<4, id: \.self) { _ in Color.clear.aspectRatio(3 / 4, contentMode: .fit) }
                    }
                }
            }
            .contentShape(.rect)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photos.first.map { tr("进度照片，最近一次 \(BodyDate.friendly($0.date))") } ?? tr("进度照片，还没有照片"))
        .accessibilityAddTraits(.isButton)
    }
}

/// 待保存的照片
struct ProgressPhotoDraft: Identifiable {
    let id = UUID()
    let data: Data
    let preview: UIImage
    var pose: ProgressPhotoPose
}

private struct ProgressPhotoDraftBatch: Identifiable {
    let id = UUID()
    let drafts: [ProgressPhotoDraft]
    let date: Date
    /// 没能读取的张数
    let failed: Int
}

struct ProgressPhotosView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]
    @State private var pose: ProgressPhotoPose?
    @State private var showsPicker = false
    @State private var showsCamera = false
    /// 等相机关闭后再弹确认页，两个弹层不能同时切换
    @State private var captured: Data?
    @State private var picked: [PhotosPickerItem] = []
    @State private var isLoading = false
    @State private var batch: ProgressPhotoDraftBatch?
    @State private var opened: ProgressPhoto?
    /// 等大图页关闭后再删，避免界面读取已删除的数据
    @State private var pendingDelete: ProgressPhoto?
    @State private var problem: Problem?

    private enum Problem: Identifiable {
        case load, camera
        var id: Self { self }
        var text: String {
            switch self {
            case .load: tr("有照片无法读取，请换一张再试")
            case .camera: tr("没有相机权限。请在系统「设置」中允许本 App 使用相机。")
            }
        }
    }

    private var shown: [ProgressPhoto] { pose.map { p in photos.filter { $0.pose == p.rawValue } } ?? photos }

    private var days: [(day: Date, photos: [ProgressPhoto])] {
        Dictionary(grouping: shown) { Calendar.training.startOfDay(for: $0.date) }
            .map { ($0.key, $0.value.sorted { poseOrder($0) < poseOrder($1) }) }
            .sorted { $0.day > $1.day }
    }
    private func poseOrder(_ p: ProgressPhoto) -> Int { ProgressPhotoPose.allCases.firstIndex { $0.rawValue == p.pose } ?? 9 }

    var body: some View {
        Group {
            if photos.isEmpty {
                ContentUnavailableView {
                    Label(tr("还没有进度照片"), systemImage: "person.crop.rectangle.stack")
                } description: {
                    Text(tr("在相同的光线、距离和姿势下拍摄，对比会更准。\n照片只保存在这台设备上，不会上传。"))
                } actions: {
                    if ProgressPhotoCamera.isAvailable { Button(tr("拍照"), action: openCamera).buttonStyle(.borderedProminent) }
                    Button(tr("从相册选择")) { showsPicker = true }
                }
            } else {
                grid
            }
        }
        .navigationTitle(tr("进度照片"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if photos.count > 1 {
                ToolbarItem { NavigationLink(tr("对比")) { ProgressPhotoCompareView() } }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu(tr("添加照片"), systemImage: "plus") {
                    if ProgressPhotoCamera.isAvailable { Button(tr("拍照"), systemImage: "camera", action: openCamera) }
                    Button(tr("从相册选择"), systemImage: "photo.on.rectangle") { showsPicker = true }
                }
            }
        }
        .overlay {
            if isLoading { ProgressView(tr("正在读取照片")).padding(20).background(.regularMaterial, in: .rect(cornerRadius: 14)) }
        }
        .photosPicker(isPresented: $showsPicker, selection: $picked, maxSelectionCount: 6, matching: .images)
        .onChange(of: picked) { if !picked.isEmpty { loadPicked() } }
        .fullScreenCover(isPresented: $showsCamera, onDismiss: useCaptured) {
            ProgressPhotoCamera { data in
                captured = data
                showsCamera = false
            }
            .ignoresSafeArea()
        }
        .sheet(item: $batch) { ProgressPhotoSaveSheet(drafts: $0.drafts, date: $0.date, failed: $0.failed) }
        .fullScreenCover(item: $opened, onDismiss: deletePending) { photo in
            ProgressPhotoViewer(photos: shown, current: photo.id) { pendingDelete = $0 }
        }
        .alert(tr("提示"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }, presenting: problem) { p in
            if p == .camera {
                Button(tr("去设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
                Button(tr("取消"), role: .cancel) {}
            } else {
                Button(tr("好")) {}
            }
        } message: { Text($0.text) }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ChipPicker(options: [(nil, tr("全部"))] + ProgressPhotoPose.allCases.map { ($0, $0.title) }, selection: $pose)
                if shown.isEmpty {
                    ContentUnavailableView(tr("没有\(pose?.title ?? "")照片"), systemImage: "photo").padding(.top, 60)
                }
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(days, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(BodyDate.friendly(group.day)).font(.headline).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                ForEach(group.photos) { cell($0) }
                            }
                        }
                    }
                }
                Text(tr("照片只保存在这台设备上，不会上传。")).font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .pageBackground()
    }

    private func cell(_ photo: ProgressPhoto) -> some View {
        let title = ProgressPhotoPose(rawValue: photo.pose)?.title ?? tr("其他")
        return Button { opened = photo } label: {
            ProgressPhotoImageView(photo: photo)
                .aspectRatio(3 / 4, contentMode: .fit)
                .background(Color(.tertiarySystemFill))
                .overlay(alignment: .bottomLeading) {
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.regularMaterial, in: .capsule)
                        .padding(6)
                }
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("\(BodyDate.friendly(photo.date))，\(title)照片"))
    }

    private func openCamera() {
        // 已经决定过时会立即返回结果，不会重复弹窗
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { showsCamera = true } else { problem = .camera }
        }
    }

    private func useCaptured() {
        guard let data = captured else { return }
        captured = nil
        Task { confirm([await process(data)], useTakenDate: false) }
    }

    private func loadPicked() {
        let items = picked
        picked = []
        isLoading = true
        Task {
            // 等系统选择器收起后再弹确认页
            try? await Task.sleep(for: .milliseconds(500))
            // 逐张读取并压缩，原图（RAW 可达几十 MB）不会同时留在内存里
            var results: [Processed?] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) { results.append(await process(data)) } else { results.append(nil) }
            }
            isLoading = false
            confirm(results, useTakenDate: true)
        }
    }

    private struct Processed: Sendable {
        let data: Data
        let preview: UIImage
        let taken: Date?
    }

    private func process(_ original: Data) async -> Processed? {
        await Task.detached(priority: .userInitiated) {
            guard let small = ProgressPhotoImage.compress(original), let preview = ProgressPhotoImage.downsample(small, maxPixel: 600) else { return nil }
            return Processed(data: small, preview: preview, taken: ProgressPhotoImage.takenDate(original))
        }.value
    }

    /// 进入确认页；姿势按正、侧、背依次预填。部分失败时在确认页里说明，提示框和弹层不能同时出现。
    private func confirm(_ results: [Processed?], useTakenDate: Bool) {
        let ready = results.compactMap { $0 }
        guard !ready.isEmpty else {
            problem = .load
            return
        }
        let drafts = ready.enumerated().map { i, r in
            ProgressPhotoDraft(data: r.data, preview: r.preview, pose: results.count == 1 ? pose ?? .front : ProgressPhotoPose.allCases[i % 3])
        }
        let taken = useTakenDate ? ready.compactMap(\.taken).first : nil
        batch = ProgressPhotoDraftBatch(drafts: drafts, date: min(taken ?? Date(), Date()), failed: results.count - ready.count)
    }

    private func deletePending() {
        guard let photo = pendingDelete else { return }
        pendingDelete = nil
        context.delete(photo)
        try? context.save()
    }
}

/// 保存前确认姿势和日期
private struct ProgressPhotoSaveSheet: View {
    @State var drafts: [ProgressPhotoDraft]
    @State var date: Date
    var failed = 0
    @State private var note = ""
    @State private var saveFailed = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach($drafts) { $draft in
                        HStack(spacing: 12) {
                            Image(uiImage: draft.preview)
                                .resizable().scaledToFill()
                                .frame(width: 72, height: 96)
                                .clipShape(.rect(cornerRadius: 8))
                                .accessibilityHidden(true)
                            Picker(tr("姿势"), selection: $draft.pose) {
                                ForEach(ProgressPhotoPose.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }
                    .onDelete { drafts.remove(atOffsets: $0) }
                } footer: {
                    if failed > 0 { Text(tr("另有 \(failed) 张照片无法读取，没有添加。")) }
                }
                Section {
                    DatePicker(tr("拍摄日期"), selection: $date, in: ...Date(), displayedComponents: .date)
                    TextField(tr("备注（可选）"), text: $note, axis: .vertical)
                } footer: {
                    Text(tr("照片只保存在这台设备上，不会上传。"))
                }
            }
            .navigationTitle(tr("保存照片"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("保存"), action: save).disabled(drafts.isEmpty) }
            }
            .alert(tr("保存失败"), isPresented: $saveFailed) {
                Button(tr("好")) {}
            } message: { Text(tr("请检查设备剩余空间后重试。")) }
        }
    }

    private func save() {
        let photos = drafts.map { ProgressPhoto(date: date, pose: $0.pose.rawValue, imageData: $0.data) }
        for photo in photos {
            photo.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(photo)
        }
        do {
            try context.save()
            dismiss()
        } catch {
            photos.forEach(context.delete)
            saveFailed = true
        }
    }
}

/// 全屏查看，左右滑动切换
private struct ProgressPhotoViewer: View {
    let onDelete: (ProgressPhoto) -> Void
    /// 只取打开时的顺序，编辑日期后不会跳页
    @State private var snapshot: [ProgressPhoto]
    @State private var current: UUID
    @State private var isEditing = false
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    init(photos: [ProgressPhoto], current: UUID, onDelete: @escaping (ProgressPhoto) -> Void) {
        _snapshot = State(initialValue: photos)
        _current = State(initialValue: current)
        self.onDelete = onDelete
    }

    private var photo: ProgressPhoto? { snapshot.first { $0.id == current } }

    var body: some View {
        NavigationStack {
            TabView(selection: $current) {
                ForEach(snapshot) { p in
                    ProgressPhotoZoomable { ProgressPhotoImageView(photo: p, maxPixel: 1600, contentMode: .fit) }
                        .tag(p.id)
                        .accessibilityElement()
                        .accessibilityLabel(tr("\(BodyDate.friendly(p.date))，\(ProgressPhotoPose(rawValue: p.pose)?.title ?? "")照片"))
                        .accessibilityAddTraits(.isImage)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(.black)
            .safeAreaInset(edge: .bottom) {
                if let photo, !photo.note.isEmpty {
                    Text(photo.note).font(.subheadline).lineLimit(4).padding().frame(maxWidth: .infinity).background(.bar)
                }
            }
            .navigationTitle(photo.map { "\(BodyDate.friendly($0.date)) · \(ProgressPhotoPose(rawValue: $0.pose)?.title ?? "")" } ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar, .bottomBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("关闭")) { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(tr("编辑"), systemImage: "pencil") { isEditing = true }
                    Spacer()
                    Button(tr("删除"), systemImage: "trash", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog(tr("删除这张照片？删除后无法恢复。"), isPresented: $confirmsDelete, titleVisibility: .visible) {
                            Button(tr("删除"), role: .destructive) {
                                if let photo { onDelete(photo) }
                                dismiss()
                            }
                        }
                }
            }
            .sheet(isPresented: $isEditing) { if let photo { ProgressPhotoEditSheet(photo: photo) } }
        }
    }
}

/// 双指放大，松手复原
private struct ProgressPhotoZoomable<Content: View>: View {
    @ViewBuilder var content: Content
    @GestureState private var scale: (value: CGFloat, anchor: UnitPoint) = (1, .center)
    var body: some View {
        content
            .scaleEffect(scale.value, anchor: scale.anchor)
            .animation(.snappy, value: scale.value)
            .gesture(MagnifyGesture().updating($scale) { v, state, _ in state = (min(max(v.magnification, 1), 5), v.startAnchor) })
    }
}

private struct ProgressPhotoEditSheet: View {
    @Bindable var photo: ProgressPhoto
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker(tr("姿势"), selection: $photo.pose) {
                    ForEach(ProgressPhotoPose.allCases) { Text($0.title).tag($0.rawValue) }
                }
                DatePicker(tr("拍摄日期"), selection: $photo.date, in: ...max(Date(), photo.date), displayedComponents: .date)
                TextField(tr("备注"), text: $photo.note, axis: .vertical)
            }
            .navigationTitle(tr("编辑照片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("完成")) { dismiss() } } }
            .onDisappear { try? context.save() }
        }
        .presentationDetents([.medium])
    }
}
