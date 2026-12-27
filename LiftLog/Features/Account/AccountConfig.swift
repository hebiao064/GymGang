import Foundation

/// 账号功能的设置。没填服务器地址时，正式版里不会出现登录入口，App 照常离线使用。
/// 服务器地址和 Google 客户端 ID 写在 Config/local.json，由 Config/generate_project.py 放进 Info.plist
enum AccountConfig {
    /// Google Cloud 里创建的 iOS 客户端 ID，形如 123-abc.apps.googleusercontent.com。留空则不显示 Google 登录
    static let googleClientID = info("GymGangGoogleClientID")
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
    static var isAvailable: Bool { server != nil && (allowsApple || allowsDevLogin || !googleClientID.isEmpty) }

    /// 由服务器提供，内容在 Server/src/pages.ts
    static var privacyPolicy: URL? { page("privacy") }
    static var terms: URL? { page("terms") }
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

/// 登录凭证存在钥匙串：重启后解锁过一次才能读，不随备份转到别的手机
enum AccountKeychain {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "\(Bundle.main.bundleIdentifier ?? "app").account", kSecAttrAccount: "token"]
    }
    static func read() -> String? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func write(_ token: String) -> Bool {
        delete()
        let item = query.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func delete() { SecItemDelete(query as CFDictionary) }
}

/// 账号相关的文件：Application Support/Account
enum AccountFiles {
    static let folder = URL.applicationSupportDirectory.appending(path: "Account", directoryHint: .isDirectory)
    static let profile = "account.json", sync = "sync.json"

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: folder.appending(path: name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func write(_ value: some Encodable, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: name).path) }
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
}
