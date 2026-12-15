import Foundation
import Security
import CoreFoundation

protocol CredentialStoring {
    func load() throws -> ProviderCredentials?
    func save(_ credentials: ProviderCredentials) throws
    func delete() throws
}

enum CredentialStoreError: Error {
    case unavailable
    case invalidData
}

struct KeychainCredentialStore: CredentialStoring {
    private let service = "com.streamone.tv.xtream-credentials"
    private let account = "provider-login"

    func load() throws -> ProviderCredentials? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CredentialStoreError.unavailable
        }
        guard let credentials = try? JSONDecoder().decode(ProviderCredentials.self, from: data) else {
            throw CredentialStoreError.invalidData
        }
        return credentials
    }

    func save(_ credentials: ProviderCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let query = baseQuery
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw CredentialStoreError.unavailable }

        var addQuery = query
        attributes.forEach { addQuery[$0.key] = $0.value }
        guard SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess else {
            throw CredentialStoreError.unavailable
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.unavailable
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
