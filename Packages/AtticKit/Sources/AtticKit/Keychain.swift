import Foundation
import Security

/// Generic passwords in the Keychain group the app and its extensions share.
public struct Keychain: Sendable {
    public let service: String

    public init(service: String = AppGroup.keychainService) {
        self.service = service
    }

    public enum Failure: Error, Equatable {
        case status(OSStatus)
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: self.service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    public func string(for account: String) -> String? {
        try? self.read(account)
    }

    /// The stored value, or nil when there is none. Any other failure, such as a Keychain
    /// that can't be read right now, throws: it doesn't mean the value is gone.
    public func read(_ account: String) throws -> String? {
        var query = self.query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.status(status) }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(self.query(account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = self.query(account)
            add[kSecValueData as String] = data
            // Readable by the File Provider after the first unlock, while the Mac is locked.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.status(status) }
    }

    public func remove(_ account: String) {
        SecItemDelete(self.query(account) as CFDictionary)
    }
}
