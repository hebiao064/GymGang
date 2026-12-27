import AVFoundation
import CoreTransferable
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// 视频文件的存放和清理
enum LiftFiles {
    static var folder: URL { .documentsDirectory.appending(path: "LiftVideos", directoryHint: .isDirectory) }

    static func url(_ fileName: String) -> URL { folder.appending(path: fileName) }

    /// 只认视频目录里的文件。记录可能来自导入的备份，文件名为空或 ".." 时会指向目录，绝不能当成视频去删。
    static func exists(_ fileName: String) -> Bool {
        var isDirectory: ObjCBool = false
        return !fileName.contains("/") && FileManager.default.fileExists(atPath: url(fileName).path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    /// 选中的视频先放临时目录，确认保存后再移到 Documents
    static func temporary(like source: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LiftImport", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension.lowercased()
        return folder.appending(path: "\(UUID().uuidString).\(ext)")
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

/// 从相册取出的视频文件
struct LiftPickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // 系统给的文件随后就会被删除，必须马上复制
            let url = try LiftFiles.temporary(like: received.file)
            try FileManager.default.copyItem(at: received.file, to: url)
            return LiftPickedMovie(url: url)
        }
    }
}

@MainActor
enum LiftVideoService {
    static let untitled = trKey("未命名动作")

    /// 把临时文件移进 Documents/LiftVideos 并新建记录
    static func create(from file: URL, name: String, weightKg: Double, date: Date, in context: ModelContext) throws -> LiftVideo {
        try FileManager.default.createDirectory(at: LiftFiles.folder, withIntermediateDirectories: true)
        let target = LiftFiles.url(file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: target)
        let video = LiftVideo(date: date, exerciseName: cleaned(name), fileName: target.lastPathComponent)
        video.weightKg = weightKg
        context.insert(video)
        do { try context.save() } catch {
            context.delete(video)
            try? FileManager.default.moveItem(at: target, to: file)   // 放回去，用户可以重试
            throw error
        }
        return video
    }

    static func cleaned(_ name: String, original: String = "") -> String {
        let s = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? untitled : storedName(s, original: original)
    }

    static func save(_ analysis: LiftAnalysis, to video: LiftVideo, in context: ModelContext) throws {
        let old = video.resultData
        video.resultData = try JSONEncoder().encode(analysis)
        do { try context.save() } catch {
            video.resultData = old
            throw error
        }
    }

    /// 先删记录，成功后再删视频文件
    static func delete(_ video: LiftVideo, in context: ModelContext) throws {
        let fileName = video.fileName
        try context.save()   // 先存好其他改动，下面失败时才能只撤销这次删除
        context.delete(video)
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
        if LiftFiles.exists(fileName) { LiftFiles.remove(LiftFiles.url(fileName)) }
    }
}

enum LiftFormat {
    /// 1:07.3
    static func clock(_ t: Double) -> String {
        let tenths = Int((max(0, t) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
    static func speed(_ v: Double) -> String { String(format: "%.2f", v) }
    static func seconds(_ t: Double?) -> String { t.map { String(format: "%.1f", $0) } ?? "—" }
    static func cm(_ meters: Double) -> String { String(format: "%.1f", meters * 100) }
    static func percent(_ p: Double?) -> String { p.map { String(format: "%.0f%%", $0) } ?? "—" }
    static func date(_ d: Date) -> String { d.formatted(.dateTime.year().month(.defaultDigits).day().locale(.app)) }
}

extension View {
    /// 处理视频期间不自动锁屏，结束后恢复原来的设置
    func keepsAwake(_ isOn: Bool) -> some View { modifier(KeepsAwake(isOn: isOn)) }
}

private struct KeepsAwake: ViewModifier {
    let isOn: Bool
    @State private var previous = false
    func body(content: Content) -> some View {
        content
            .onChange(of: isOn) {
                if isOn { previous = UIApplication.shared.isIdleTimerDisabled }
                UIApplication.shared.isIdleTimerDisabled = isOn ? true : previous
            }
            .onDisappear { if isOn { UIApplication.shared.isIdleTimerDisabled = previous } }
    }
}

/// 视频缩略图，按文件名缓存
struct LiftThumbnail: View {
    let fileName: String
    @State private var image: UIImage?
    @State private var isMissing = false

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 100
        return c
    }()

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: isMissing ? "video.slash" : "video").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: fileName) { await load() }
    }

    private func load() async {
        if let hit = Self.cache.object(forKey: fileName as NSString) { image = hit; return }
        guard LiftFiles.exists(fileName), let info = try? await LiftVideoInfo.load(LiftFiles.url(fileName)),
              let frame = try? await info.image(at: 0, maxSide: 360) else {
            isMissing = !Task.isCancelled
            return
        }
        let result = UIImage(cgImage: frame)
        Self.cache.setObject(result, forKey: fileName as NSString)
        image = result
    }
}

/// 系统相机，只录视频
struct LiftVideoCamera: UIViewControllerRepresentable {
    enum Outcome {
        /// 已移到我们自己的临时目录
        case video(URL)
        case cancelled, failed
    }
    let onFinish: (Outcome) -> Void

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
            && UIImagePickerController.availableMediaTypes(for: .camera)?.contains(UTType.movie.identifier) == true
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = 300
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Outcome) -> Void
        init(onFinish: @escaping (Outcome) -> Void) { self.onFinish = onFinish }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let source = info[.mediaURL] as? URL, let target = try? LiftFiles.temporary(like: source),
                  (try? FileManager.default.moveItem(at: source, to: target)) != nil else { return onFinish(.failed) }
            onFinish(.video(target))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(.cancelled) }
    }
}
