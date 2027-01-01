import Foundation
import Security

struct SyncCredentials: Codable, Equatable, Sendable {
    var serverUrl: String
    var accessToken: String
    var syncSecretKey: String
    var deviceId: String
    var vaultId: String?
    var vaultSaltBase64: String?
    var kdfIterations: Int?

    init(
        serverUrl: String,
        accessToken: String,
        syncSecretKey: String,
        deviceId: String = UUID().uuidString.lowercased(),
        vaultId: String? = nil,
        vaultSaltBase64: String? = nil,
        kdfIterations: Int? = nil
    ) {
        self.serverUrl = serverUrl
        self.accessToken = accessToken
        self.syncSecretKey = syncSecretKey
        self.deviceId = deviceId.lowercased()
        self.vaultId = vaultId?.lowercased()
        self.vaultSaltBase64 = vaultSaltBase64
        self.kdfIterations = kdfIterations
    }
}

protocol SyncCredentialsProviding: Sendable {
    func loadCredentials() throws -> SyncCredentials?
    func saveCredentials(_ credentials: SyncCredentials) throws
    func deleteCredentials() throws
}

/// Keychain storage for E2EE sync credentials under dedicated service `"com.galactl.liseuse.sync"`,
/// strictly separated from `LiseuseVault`'s local master key (`"com.galactl.liseuse.vault"`).
final class KeychainSyncCredentialsStore: SyncCredentialsProviding {
    static let defaultService = "com.galactl.liseuse.sync"
    static let defaultAccount = "sync-credentials-v1"

    let service: String
    let account: String

    init(
        service: String = KeychainSyncCredentialsStore.defaultService,
        account: String = KeychainSyncCredentialsStore.defaultAccount
    ) {
        self.service = service
        self.account = account
    }

    internal func baseQuery() -> [String: Any] {
        let synchronizableDisabled: CFBoolean = kCFBooleanFalse
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: synchronizableDisabled
        ]
    }

    internal func saveAttributes(for data: Data) -> [String: Any] {
        var attributes = baseQuery()
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecValueData as String] = data
        return attributes
    }

    internal func updateAttributes(for data: Data) -> [String: Any] {
        [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }

    func loadCredentials() throws -> SyncCredentials? {
        let returnDataEnabled: CFBoolean = kCFBooleanTrue
        var query = baseQuery()
        query[kSecReturnData as String] = returnDataEnabled
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }

        guard status == errSecSuccess else {
            VaultLogger.error("Keychain sync credentials lookup failed", code: "sync_kc_load_\(status)")
            throw VaultError.keychainFailure(status: status)
        }

        guard let data = result as? Data else {
            throw VaultError.corruptedEncryptedData
        }

        do {
            return try JSONDecoder().decode(SyncCredentials.self, from: data)
        } catch {
            VaultLogger.error("Keychain sync credentials decoding failed", code: "sync_kc_decode")
            throw VaultError.corruptedEncryptedData
        }
    }

    func saveCredentials(_ credentials: SyncCredentials) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(credentials)
        } catch {
            throw VaultError.catalogEncodingFailure
        }

        let query = baseQuery() as CFDictionary
        let updates = updateAttributes(for: data) as CFDictionary
        let updateStatus = SecItemUpdate(query, updates)

        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            let addStatus = SecItemAdd(saveAttributes(for: data) as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }
            if addStatus == errSecDuplicateItem {
                let retryStatus = SecItemUpdate(query, updates)
                if retryStatus == errSecSuccess {
                    return
                }
                VaultLogger.error("Keychain sync credentials retry failed", code: "sync_kc_retry_\(retryStatus)")
                throw VaultError.keychainFailure(status: retryStatus)
            }
            VaultLogger.error("Keychain sync credentials save failed", code: "sync_kc_save_\(addStatus)")
            throw VaultError.keychainFailure(status: addStatus)
        }

        VaultLogger.error("Keychain sync credentials update failed", code: "sync_kc_update_\(updateStatus)")
        throw VaultError.keychainFailure(status: updateStatus)
    }

    func deleteCredentials() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            VaultLogger.error("Keychain sync credentials delete failed", code: "sync_kc_delete_\(status)")
            throw VaultError.keychainFailure(status: status)
        }
    }
}

final class InMemorySyncCredentialsStore: SyncCredentialsProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SyncCredentials?

    init(initialCredentials: SyncCredentials? = nil) {
        self.stored = initialCredentials
    }

    func loadCredentials() throws -> SyncCredentials? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func saveCredentials(_ credentials: SyncCredentials) throws {
        lock.lock()
        defer { lock.unlock() }
        stored = credentials
    }

    func deleteCredentials() throws {
        lock.lock()
        defer { lock.unlock() }
        stored = nil
    }
}
