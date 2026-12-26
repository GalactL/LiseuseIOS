import CryptoKit
import Foundation
import Security

protocol VaultKeyProviding: Sendable {
    func loadKey() throws -> SymmetricKey?
    func saveKey(_ key: SymmetricKey) throws
    func deleteKey() throws
}

final class KeychainMasterKeyStore: VaultKeyProviding {
    private static let expectedKeyByteCount = 32

    let service: String
    let account: String

    init(
        service: String = "com.galactl.liseuse.vault",
        account: String = "master-key-v1"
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

    internal func saveAttributes(for keyData: Data) -> [String: Any] {
        var attributes = baseQuery()
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecValueData as String] = keyData
        return attributes
    }

    internal func updateAttributes(for keyData: Data) -> [String: Any] {
        [
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
    }

    func loadKey() throws -> SymmetricKey? {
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
            VaultLogger.error("Keychain master key lookup failed", code: "keychain_load_\(status)")
            throw VaultError.keychainFailure(status: status)
        }

        guard let keyData = result as? Data, keyData.count == Self.expectedKeyByteCount else {
            VaultLogger.error("Keychain master key has invalid length", code: "keychain_key_length")
            throw VaultError.keyMismatch
        }

        return SymmetricKey(data: keyData)
    }

    func saveKey(_ key: SymmetricKey) throws {
        let keyData = key.withUnsafeBytes { Data($0) }
        guard keyData.count == Self.expectedKeyByteCount else {
            VaultLogger.error("Attempted to store master key with invalid length", code: "keychain_save_length")
            throw VaultError.keyMismatch
        }

        let query = baseQuery() as CFDictionary
        let updates = updateAttributes(for: keyData) as CFDictionary
        let updateStatus = SecItemUpdate(query, updates)

        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            let addStatus = SecItemAdd(saveAttributes(for: keyData) as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }

            if addStatus == errSecDuplicateItem {
                let retryStatus = SecItemUpdate(query, updates)
                if retryStatus == errSecSuccess {
                    return
                }
                VaultLogger.error("Keychain master key save retry failed", code: "keychain_save_retry_\(retryStatus)")
                throw VaultError.keychainFailure(status: retryStatus)
            }

            VaultLogger.error("Keychain master key save failed", code: "keychain_save_\(addStatus)")
            throw VaultError.keychainFailure(status: addStatus)
        }

        VaultLogger.error("Keychain master key update failed", code: "keychain_update_\(updateStatus)")
        throw VaultError.keychainFailure(status: updateStatus)
    }

    func deleteKey() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            VaultLogger.error("Keychain master key deletion failed", code: "keychain_delete_\(status)")
            throw VaultError.keychainFailure(status: status)
        }
    }

    static func generateMasterKey() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }
}
