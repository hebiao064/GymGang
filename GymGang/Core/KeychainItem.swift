import Foundation
import Security

/// 钥匙串里的一项密文：重启后解锁过一次才能读，不进 iCloud，也不随备份转到别的手机
struct KeychainItem {
    let service: String, account: String

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "\(Bundle.main.bundleIdentifier ?? "app").\(service)", kSecAttrAccount: account]
    }
    func read() -> String? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    func write(_ value: String) -> Bool {
        delete()
        let item = query.merging([kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    func delete() { SecItemDelete(query as CFDictionary) }
}
