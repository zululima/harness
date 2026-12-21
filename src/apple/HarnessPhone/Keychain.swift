import Foundation
import Security

/// The tokens of the computers' services, kept in the iPhone's keychain: readable while the phone
/// is unlocked, and left out of backups and of other devices.
enum Keychain {
    private static let service = "io.github.zululima.harness.ios.token"

    private static func query(_ id: UUID?) -> [CFString: Any] {
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service]
        if let id { query[kSecAttrAccount] = id.uuidString }
        return query
    }

    static func token(for id: UUID) -> String {
        var query = query(id)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func set(_ token: String, for id: UUID) -> Bool {
        SecItemDelete(query(id) as CFDictionary)
        var item = query(id)
        item[kSecValueData] = Data(token.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// Nil removes every token.
    static func remove(_ id: UUID?) {
        SecItemDelete(query(id) as CFDictionary)
    }
}
