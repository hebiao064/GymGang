import CryptoKit
import SwiftUI

/// 动态里的照片：缩小、去掉位置信息、上传和显示
enum MomentImage {
    struct Encoded: Sendable { var data: Data, sha: String, size: CGSize }
    static let fullPixels = 1800, thumbPixels = 480

    /// 重新编码会去掉原图里的位置和拍摄信息
    static func encode(_ data: Data, maxPixel: Int, quality: CGFloat = 0.78) -> Encoded? {
        guard let image = ProgressPhotoImage.downsample(data, maxPixel: maxPixel), let jpeg = image.jpegData(compressionQuality: quality) else { return nil }
        return Encoded(data: jpeg, sha: sha(jpeg), size: CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale))
    }
    static func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    // MARK: 缓存

    private static let folder = URL.cachesDirectory.appending(path: "Moments", directoryHint: .isDirectory)
    private static func file(_ sha: String) -> URL { folder.appending(path: sha) }
    static func cached(_ sha: String) -> Data? { try? Data(contentsOf: file(sha)) }
    static func store(_ data: Data, _ sha: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(sha), options: .atomic)
    }
    static func clearCache() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()
    static func inMemory(_ sha: String) -> UIImage? { memory.object(forKey: sha as NSString) }

    /// 服务器限制同一个人同时的请求数，图片排队下载
    private actor Gate {
        private var free = 6
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func run(_ work: @Sendable () async throws -> Data) async throws -> Data {
            if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
            defer { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
            // 排队时已经滑走的不再下载
            try Task.checkCancellation()
            return try await work()
        }
    }
    private static let gate = Gate()

    /// 内容由 sha 决定，下载一次就不会变
    static func load(_ sha: String, _ download: @Sendable () async throws -> Data) async throws -> UIImage {
        if let hit = inMemory(sha) { return hit }
        let data: Data
        if let saved = cached(sha) { data = saved } else {
            data = try await gate.run(download)
            store(data, sha)
        }
        let image = await Task.detached(priority: .userInitiated) { UIImage(data: data)?.preparingForDisplay() }.value
        guard let image else { throw AccountError.server }
        memory.setObject(image, forKey: sha as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4)
        return image
    }
}

/// 从服务器或缓存里取一张图；没取到时留一块灰底，点一下重试
struct MomentImageView: View {
    enum Source: Equatable { case photo(post: String, sha: String), avatar(user: String, sha: String), local(URL) }
    let source: Source
    var mode = ContentMode.fill
    var background = Color.fill
    @State private var image: UIImage?
    @State private var isFailed = false
    @State private var attempt = 0
    /// 可能是敏感内容，先挡住
    @State private var isCovered = false

    private struct Key: Equatable { var source: Source, attempt: Int }

    var body: some View {
        background
            .overlay {
                if image != nil, isCovered { SensitiveCover { isCovered = false } } else if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: mode) } else if isFailed {
                    Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise").font(.title3).foregroundStyle(Color.ink2).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(tr("重新加载"))
                }
            }
            .clipped()
            .task(id: Key(source: source, attempt: attempt)) { await load() }
    }

    private func load() async {
        isFailed = false
        do {
            switch source {
            case .local(let url): image = await Task.detached { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
            case let .photo(post, sha):
                guard let api = AccountStore.shared.signedIn else { throw AccountError.server }
                let loaded = try await MomentImage.load(sha) { try await api.photo(post, sha) }
                if MomentStore.shared.posts[post]?.author.relation != .me { isCovered = await PhotoSafety.isSensitive(loaded) }
                image = loaded
            case let .avatar(user, sha):
                guard let api = AccountStore.shared.signedIn else { throw AccountError.server }
                image = try await MomentImage.load(sha) { try await api.avatar(user, sha) }
            }
        } catch { if !Task.isCancelled { isFailed = true } }
    }
}

/// 深色方块加白色首字，每个人固定一种颜色；换了头像就显示照片
struct Avatar: View {
    let person: MomentPerson
    var size: CGFloat = 40

    static let colors: [UInt32] = [0x5B4B8A, 0x7A5236, 0x2F5F86, 0x8A3F5C, 0x3F6B57, 0x46588F, 0x6E5A2B, 0x744775, 0x4C5666]
    /// 用 id 算，换名字和重开 App 都不变
    static func color(_ id: String) -> Color { Color(hex: colors[id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % colors.count]) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.32)
        shape.fill(Self.color(person.id))
            .overlay {
                if let sha = person.avatar { MomentImageView(source: .avatar(user: person.id, sha: sha)) } else if let first = person.name.trimmingCharacters(in: .whitespaces).first {
                    Text(String(first).uppercased()).font(.fixed(size * 0.42, .semibold)).foregroundStyle(.white)
                } else {
                    Image(systemName: "person.fill").font(.system(size: size * 0.42)).foregroundStyle(.white)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0)], startPoint: .top, endPoint: .center)) }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
