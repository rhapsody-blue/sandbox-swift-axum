import Foundation
import Security
import Synchronization

/// Where the session survives app launches.
public protocol TokenStorage: Sendable {
    func load() -> StoredSession?
    func save(_ session: StoredSession)
    func clear()
}

/// Keeps the session in the Keychain (this device only, readable after the
/// first unlock so background refreshes work). Tokens never go to
/// `UserDefaults` or files.
public struct KeychainTokenStorage: TokenStorage {
    private let service: String
    private let account = "session"

    public init(service: String) {
        self.service = service
    }

    public func load() -> StoredSession? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return try? JSONCoding.decoder().decode(StoredSession.self, from: data)
    }

    public func save(_ session: StoredSession) {
        guard let data = try? JSONCoding.encoder().encode(session) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = baseQuery().merging(attributes) { _, new in new }
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    public func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// A `TokenStorage` that forgets everything when the app quits (UI tests, previews).
public final class InMemoryTokenStorage: TokenStorage {
    private let session: Mutex<StoredSession?>

    public init(_ session: StoredSession? = nil) {
        self.session = Mutex(session)
    }

    public func load() -> StoredSession? {
        session.withLock { $0 }
    }

    public func save(_ newValue: StoredSession) {
        session.withLock { $0 = newValue }
    }

    public func clear() {
        session.withLock { $0 = nil }
    }
}
