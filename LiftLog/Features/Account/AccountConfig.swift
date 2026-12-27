import Foundation

/// 账号功能的设置。服务器地址或隐私政策留空时，正式版里不会出现登录入口，App 照常离线使用
enum AccountConfig {
    /// 自己的服务器，如 https://api.example.com。部署方法见 Server/README.md
    private static let productionServer = ""
    /// Google Cloud 里创建的 iOS 客户端 ID，形如 123-abc.apps.googleusercontent.com。留空则不显示 Google 登录
    static let googleClientID = ""
    /// 上架必填，登录页会显示
    static let privacyPolicy = ""
    static let terms = ""

    static let server: URL? = {
        #if DEBUG
        // 调试版默认连本机的开发服务器，可用启动参数 -server 换地址
        if let custom = UserDefaults.standard.string(forKey: "server") { return URL(string: custom) }
        if productionServer.isEmpty { return URL(string: "http://localhost:8787") }
        #endif
        return productionServer.isEmpty ? nil : URL(string: productionServer)
    }()
    static var isAvailable: Bool {
        #if DEBUG
        server != nil
        #else
        // 收集数据却没有隐私政策，不能上架
        server != nil && !privacyPolicy.isEmpty
        #endif
    }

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
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
}
