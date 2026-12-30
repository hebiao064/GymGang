import Foundation

/// 手表上的小文件。写入是原子的，不会留下写了一半的文件。
enum LocalFiles {
    static let folder: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "Watch")
        for name in ["outbox", "discarded"] { try? FileManager.default.createDirectory(at: url.appending(path: name), withIntermediateDirectories: true) }
        return url
    }()

    static func save(_ value: some Encodable, to name: String) {
        #if DEBUG
        if WatchDemo.isEnabled { return }
        #endif
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: folder.appending(path: name), options: .atomic)
    }

    /// 读不懂的文件改名保留，不会被之后的写入覆盖
    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        let url = folder.appending(path: name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(type, from: data) { return value }
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("\(Int(Date().timeIntervalSince1970)).unreadable"))
        return nil
    }

    static func remove(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }

    static func names(in directory: String) -> [String] {
        // 用 URL 而不是字符串路径：path() 会把 Application Support 里的空格编码成 %20，读不到目录
        ((try? FileManager.default.contentsOfDirectory(at: folder.appending(path: directory), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .map { "\(directory)/\($0.lastPathComponent)" }
    }
}
