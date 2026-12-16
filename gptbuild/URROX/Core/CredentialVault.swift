import Foundation
import Security

struct AccountCollection: Codable {
    var accounts: [Account] = []
    var selectedID: String?
}

enum CredentialVault {
    private static let service = "com.urrox.gptbuild.test.account"
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }
    private static func data(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
    static func load() -> AccountCollection {
        if let value = data("accounts"), let collection = try? JSONDecoder().decode(AccountCollection.self, from: value) {
            return collection
        }
        // Migrate the first GPTBuild development version without losing its selected account.
        if let value = data("current"), let account = try? JSONDecoder().decode(Account.self, from: value) {
            let collection = AccountCollection(accounts: [account], selectedID: account.id)
            if (try? save(collection)) != nil { SecItemDelete(query("current") as CFDictionary) }
            return collection
        }
        return AccountCollection()
    }
    static func save(_ collection: AccountCollection) throws {
        let value = try JSONEncoder().encode(collection)
        let attrs: [String: Any] = [kSecValueData as String: value]
        var status = SecItemUpdate(query("accounts") as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query("accounts")
            q[kSecValueData as String] = value
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError.saveFailed }
    }
    enum VaultError: LocalizedError {
        case saveFailed
        var errorDescription: String? { String(localized: "Could not securely save account.") }
    }
}
