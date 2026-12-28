import Foundation
import Observation
import UIKit

/// 等着发出去的动态和照片。没网时留在手机里，联网后自动发。
@MainActor @Observable
final class MomentOutbox {
    struct Item: Codable, Equatable, Identifiable {
        var id = UUID()
        var userID = ""
        var text = "", card: MomentCard?
        var scope = MomentScope.everyone, people: [String] = [], mentions: [MomentPerson] = []
        var photos: [MomentPhoto] = []
        var at = Date()
        /// 只有旧版存下的才有：没点按钮就离开，到这个时间自动公开
        var publishAt: Date?
        var isDeletion = false
        /// 改改才能发的错误；断网不算，会自己重试
        var failure: String?
        var postID: String { id.uuidString.lowercased() }
        var isEmpty: Bool { text.isEmpty && card == nil && photos.isEmpty }
    }

    private(set) var items: [Item] = []
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRound = false
    @ObservationIgnored private let file: String
    /// 现在登录的人
    @ObservationIgnored var userID = { AccountStore.shared.profile?.id ?? "" }
    @ObservationIgnored var api = { AccountStore.shared.signedIn }
    /// 成功后更新页面
    @ObservationIgnored var published: ((MomentPost) -> Void)?

    init(file: String = "moments-outbox.json") {
        self.file = file
        let saved = AccountFiles.read([Item].self, file) ?? []
        items = saved.compactMap { Self.withoutAutomatic($0) }
        if items != saved { save() }
    }

    /// 旧版排着自动发的不再发。没到时间的可能已经传上去了，去撤回来；过了时间的要么已经公开，要么没传上去，都不用管。
    /// 自己在朋友圈里改过文字、照片或名单的，是点过「发表」的，照发
    private static func withoutAutomatic(_ item: Item) -> Item? {
        guard let publishAt = item.publishAt else { return item }
        var item = item
        item.publishAt = nil
        if !item.text.isEmpty || !item.photos.isEmpty || !item.people.isEmpty || !item.mentions.isEmpty { return item }
        return publishAt > Date() ? Item(id: item.id, userID: item.userID, isDeletion: true) : nil
    }

    func item(_ postID: String) -> Item? { items.first { $0.postID == postID && !$0.isDeletion } }

    /// 同一条动态只留最新的样子
    func add(_ item: Item) {
        var item = item
        if item.userID.isEmpty { item.userID = userID() }
        guard !item.userID.isEmpty else { return }
        item.failure = nil
        items.removeAll { $0.id == item.id }
        items.append(item)
        save()
        send()
    }

    /// 可能已经传上去了，所以总要告诉服务器删掉
    func remove(_ id: UUID) {
        let old = items.first { $0.id == id }
        add(Item(id: id, userID: old?.userID ?? "", isDeletion: true))
        old.map { dropFiles($0.photos) }
    }

    func retry(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].failure = nil
        send()
    }

    func clear() {
        running?.cancel()
        items.forEach { dropFiles($0.photos) }
        items = []
        AccountFiles.delete(file)
    }

    private func save() { AccountFiles.write(items, file) }

    // MARK: 发送

    func send() {
        guard running == nil else { needsAnotherRound = true; return }
        let user = userID()
        guard !user.isEmpty, let api = api(), items.contains(where: { $0.userID == user && $0.failure == nil }) else { return }
        // 刚锁屏时也要把手上的发完
        let background = UIApplication.shared.beginBackgroundTask()
        running = Task {
            repeat {
                needsAnotherRound = false
                await sendAll(user, api)
            } while needsAnotherRound && !Task.isCancelled
            running = nil
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    private func sendAll(_ user: String, _ api: AccountAPI) async {
        for item in items where item.userID == user && item.failure == nil {
            do {
                if item.isDeletion { try await api.deletePost(item.postID) } else {
                    for sha in item.photos.flatMap({ [$0.sha, $0.thumb] }) {
                        if let data = Self.localPhoto(sha) { try await api.uploadMoment(data, sha: sha) }
                    }
                    let post = try await api.publish(item.postID, .init(text: item.text, card: item.card, scope: item.scope, people: item.people, mentions: item.mentions.map(\.id), photos: item.photos, at: item.at.ms))
                    // 发的过程中又改了，这次的结果就不算数
                    if items.contains(item) { published?(post) }
                }
                guard items.contains(item) else { needsAnotherRound = true; continue }
                items.removeAll { $0 == item }
                save()
                if !item.isDeletion { dropFiles(item.photos) }
            } catch is CancellationError {
                return
            } catch let error as AccountError where error.code == "not_found" && !item.isDeletion {
                // 服务器版本太旧，更新之后会自己发出去
                return
            } catch let error as AccountError where ["offline", "server", "rate_limited", "signed_out", "internal"].contains(error.code) {
                return
            } catch {
                if let i = items.firstIndex(of: item) {
                    // 要删的已经不在了，也算删好了；在别的设备上删掉的，这边晚到的也不用再发
                    if item.isDeletion || (error as? AccountError)?.code == "deleted" { items.remove(at: i) } else { items[i].failure = (error as? AccountError)?.code ?? "server" }
                    save()
                }
            }
        }
    }

    // MARK: 照片

    private nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Moments", directoryHint: .isDirectory)
    nonisolated static func photoFile(_ sha: String) -> URL? {
        let url = folder.appending(path: "\(sha).jpg")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
    private static func localPhoto(_ sha: String) -> Data? { photoFile(sha).flatMap { try? Data(contentsOf: $0) } }

    /// 选好照片时就缩小存好，之后离线也能发
    nonisolated static func prepare(_ data: Data) async -> MomentPhoto? {
        await Task.detached(priority: .userInitiated) {
            guard let full = MomentImage.encode(data, maxPixel: MomentImage.fullPixels), let thumb = MomentImage.encode(data, maxPixel: MomentImage.thumbPixels, quality: 0.7) else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                for image in [full, thumb] { try image.data.write(to: folder.appending(path: "\(image.sha).jpg"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
            } catch { return nil }
            return MomentPhoto(sha: full.sha, thumb: thumb.sha, w: Int(full.size.width), h: Int(full.size.height))
        }.value
    }

    /// 别的还没发的动态、开着的总结页也在用的留着；发出去的转进缓存，自己看时不用再下载
    func dropFiles(_ photos: [MomentPhoto]) {
        let used = Set((items.flatMap(\.photos) + (FinishFlow.shared.draft?.photos ?? [])).flatMap { [$0.sha, $0.thumb] })
        for sha in photos.flatMap({ [$0.sha, $0.thumb] }) where !used.contains(sha) {
            guard let file = Self.photoFile(sha) else { continue }
            if let data = try? Data(contentsOf: file) { MomentImage.store(data, sha) }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
