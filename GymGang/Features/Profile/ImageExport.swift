import Photos
import SwiftUI

/// 系统分享面板，微信、AirDrop、存储到文件都在里面
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// 等待分享的内容
struct SharedItem: Identifiable {
    let id = UUID()
    var value: Any
}

enum ImageExport {
    enum SaveError: LocalizedError {
        case denied, failed
        var errorDescription: String? { self == .denied ? tr("没有存入相册的权限，请在系统设置里允许「仅添加照片」。") : tr("没能存入相册，请重试。") }
    }

    /// 只申请写入权限，不读取用户的照片
    static func saveToPhotos(_ image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.denied }
        // 直接存 UIImage 会被压成 JPEG，文字边缘会糊
        guard let data = image.pngData() else { throw SaveError.failed }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
        } catch { throw SaveError.failed }
    }

    /// 渲染成图片。内容很高时降低倍率，避免超出系统能处理的尺寸。
    @MainActor
    static func render(_ view: some View, dark: Bool, scale: CGFloat = 3) -> UIImage? {
        let content = view
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.locale, .app)
            .environment(\.dynamicTypeSize, .large)
            // 文字的高度按这个取整。不写死的话，量的时候和画的时候倍率不同，高度就对不上
            .environment(\.displayScale, scale)
        return TypeSettings.asShared {
            var size = CGSize.zero
            ImageRenderer(content: content).render { full, _ in size = full }
            // 内容的高度常常不是整数，直接输出会在上下边缘留一条黑线，所以切掉不到一点的零头
            let height = size.height.rounded(.down)
            let renderer = ImageRenderer(content: content.fixedSize().frame(width: size.width.rounded(.down), height: height))
            renderer.isOpaque = true
            renderer.scale = min(scale, 12_000 / max(1, height))
            return renderer.uiImage
        }
    }
}

/// 存入相册，记住存没存好。几处的存图按钮共用
@MainActor @Observable
final class ImageSaver {
    private(set) var isSaving = false
    private(set) var saved: UIImage?
    var error: ImageExport.SaveError?
    var isSaved: Bool { saved != nil }

    func save(_ image: UIImage?) {
        guard !isSaving else { return }
        guard let image else { return error = .failed }
        isSaving = true
        Task {
            do {
                try await ImageExport.saveToPhotos(image)
                saved = image
            } catch { self.error = error as? ImageExport.SaveError ?? .failed }
            isSaving = false
        }
    }
    func reset() { saved = nil }
}

extension View {
    /// 存好了震一下，没存上弹说明
    func reportsSaving(_ saver: ImageSaver) -> some View { modifier(SavingReport(saver: saver)) }
}

private struct SavingReport: ViewModifier {
    @Bindable var saver: ImageSaver
    @Environment(\.openURL) private var openURL
    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.success, trigger: saver.saved) { _, new in new != nil }
            .alert(tr("没有存入相册"), isPresented: Binding { saver.error != nil } set: { if !$0 { saver.error = nil } }, presenting: saver.error) { error in
                if error == .denied { Button(tr("打开设置")) { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } } }
                Button(tr("好"), role: .cancel) {}
            } message: { Text($0.localizedDescription) }
    }
}

/// 底部的「存入相册」和「分享」
struct ImageShareBar: View {
    let image: UIImage?
    var backdrop = AnyShapeStyle(.bar)
    @State private var shared: SharedItem?
    @State private var saver = ImageSaver()

    private var isSaved: Bool { image != nil && saver.saved === image }

    var body: some View {
        HStack(spacing: 12) {
            Button { saver.save(image) } label: {
                Label(isSaved ? tr("已存入相册") : tr("存入相册"), systemImage: isSaved ? "checkmark" : "square.and.arrow.down").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .disabled(saver.isSaving || isSaved)
            Button { shared = image.map { SharedItem(value: $0) } } label: {
                Label(tr("分享"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.key)
        }
        .controlSize(.regular)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .disabled(image == nil)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(backdrop)
        .sheet(item: $shared) { ShareSheet(items: [$0.value]).presentationDetents([.medium, .large]).ignoresSafeArea() }
        .reportsSaving(saver)
    }
}
