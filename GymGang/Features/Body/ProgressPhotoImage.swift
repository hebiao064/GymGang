import ImageIO
import SwiftUI

enum ProgressPhotoPose: String, CaseIterable, Identifiable {
    case front, side, back
    var id: String { rawValue }
    var title: String {
        switch self {
        case .front: tr("正面")
        case .side: tr("侧面")
        case .back: tr("背面")
        }
    }
}

/// 进度照片的图片处理，可在后台线程调用
enum ProgressPhotoImage {
    /// 缩小并重新编码。重新编码会去掉原图里的位置等信息。
    static func compress(_ data: Data, maxPixel: Int = 1600, quality: CGFloat = 0.8) -> Data? {
        downsample(data, maxPixel: maxPixel)?.jpegData(compressionQuality: quality)
    }

    /// 按目标尺寸解码，不把整张原图读进内存
    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// 原图的拍摄时间
    static func takenDate(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        return parseExifDate(text)
    }

    static func parseExifDate(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.date(from: text)
    }
}

/// 异步加载并缓存缩略图
struct ProgressPhotoImageView: View {
    let photo: ProgressPhoto
    var maxPixel = 400
    var contentMode = ContentMode.fill
    @State private var image: UIImage?
    @State private var failed = false

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        // 大图一张约 8 MB，按占用内存限制，而不是只按张数
        c.totalCostLimit = 120 * 1024 * 1024
        return c
    }()

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").font(.title2).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .clipped()
            .task(id: photo.id) { await load() }
    }

    private func load() async {
        let key = "\(photo.id.uuidString)-\(maxPixel)" as NSString
        if let hit = Self.cache.object(forKey: key) { image = hit; return }
        image = nil
        failed = false
        guard let data = photo.imageData else { failed = true; return }
        let size = maxPixel
        let result = await Task.detached(priority: .userInitiated) { ProgressPhotoImage.downsample(data, maxPixel: size) }.value
        guard !Task.isCancelled else { return }
        guard let result else { failed = true; return }
        Self.cache.setObject(result, forKey: key, cost: result.cgImage.map { $0.bytesPerRow * $0.height } ?? 0)
        image = result
    }
}

/// 系统相机
struct ProgressPhotoCamera: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Data?) -> Void
        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
