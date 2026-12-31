import Foundation

/// 账号功能的设置。没填服务器地址时，正式版里不会出现登录入口，App 照常离线使用。
/// 服务器地址和 Google 客户端 ID 写在 Config/local.json，由 Config/generate_project.py 放进 Info.plist
enum AccountConfig {
    /// Google Cloud 里创建的 iOS 客户端 ID，形如 123-abc.apps.googleusercontent.com。留空则不显示 Google 登录
    static let googleClientID = info("GymGangGoogleClientID")
    static var allowsGoogle: Bool { !googleClientID.isEmpty && StoreRegion.allowsGoogle }
    #if LOCAL_BUILD
    /// 免费的个人团队不能用 Apple 登录
    static let allowsApple = false
    #else
    static let allowsApple = true
    #endif

    static let server: URL? = {
        #if DEBUG
        // 调试版总是连本机的开发服务器，免得测试数据进到正式服务器；可用启动参数 -server 换地址
        URL(string: UserDefaults.standard.string(forKey: "server") ?? "http://localhost:8787")
        #else
        URL(string: info("GymGangServer")).flatMap { $0.scheme == "https" ? $0 : nil }
        #endif
    }()
    static var isAvailable: Bool { server != nil && (allowsApple || allowsDevLogin || allowsGoogle) }

    /// 由服务器提供，内容在 Server/src/pages.ts
    static var privacyPolicy: URL? { page("privacy") }
    static var terms: URL? { page("terms") }
    /// 联系方式也由服务器提供，App 里不写
    static var support: URL? { page("support") }
    private static func page(_ name: String) -> URL? {
        server?.appending(path: name).appending(queryItems: [URLQueryItem(name: "lang", value: AppLanguage.current == .zh ? "zh" : "en")])
    }
    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    /// 开发服务器才有的免验证登录
    static var allowsDevLogin: Bool {
        #if DEBUG
        ["localhost", "127.0.0.1"].contains(server?.host() ?? "")
        #else
        false
        #endif
    }
}

/// 登录凭证
enum AccountKeychain {
    private static let item = KeychainItem(service: "account", account: "token")
    static func read() -> String? { item.read() }
    static func write(_ token: String) -> Bool { item.write(token) }
    static func delete() { item.delete() }
}

/// 账号相关的文件：Application Support/Account
enum AccountFiles {
    static let folder = URL.applicationSupportDirectory.appending(path: "Account", directoryHint: .isDirectory)
    static let profile = "account.json", sync = "sync.json"

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    @discardableResult
    static func write(_ value: some Encodable, _ name: String) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil
    }
    /// 同步进度。读不出来和没有是两回事：没有才是新手机，可以从头合并
    enum Progress: Equatable { case none, saved(SyncState), unreadable }
    static func progress() -> Progress {
        guard exists(sync) else { return .none }
        return read(SyncState.self, sync).map(Progress.saved) ?? .unreadable
    }
    /// 读不出来的那份换个名字留着，之后从头合并
    static func setProgressAside() -> Bool {
        let aside = folder.appending(path: "sync-unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        return (try? FileManager.default.moveItem(at: folder.appending(path: sync), to: aside)) != nil
    }
    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: name).path) }
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
}
