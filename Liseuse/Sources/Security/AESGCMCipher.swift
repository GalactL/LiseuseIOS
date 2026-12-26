import CryptoKit
import Foundation
import Security

enum AESGCMCipher {
    private static let requiredKeyBitCount = 256
    private static let keyCheckDomainPrefix = Data("liseuse:v1:key-check:".utf8)

    static func seal(
        _ plaintext: Data,
        using key: SymmetricKey,
        authenticating aad: Data = Data()
    ) throws -> Data {
        guard key.bitCount == requiredKeyBitCount else {
            VaultLogger.error("AES-GCM seal rejected non-256-bit key", code: "aes_seal_key_bits")
            throw VaultError.keyMismatch
        }

        do {
            let sealedBox = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
            guard let combined = sealedBox.combined else {
                VaultLogger.error("AES-GCM combined representation unavailable", code: "aes_combined_nil")
                throw VaultError.ioFailure
            }
            return combined
        } catch let error as VaultError {
            throw error
        } catch {
            VaultLogger.error("AES-GCM seal failed", code: "aes_seal_error")
            throw VaultError.ioFailure
        }
    }

    static func open(
        _ combined: Data,
        using key: SymmetricKey,
        authenticating aad: Data = Data()
    ) throws -> Data {
        guard key.bitCount == requiredKeyBitCount else {
            VaultLogger.error("AES-GCM open rejected non-256-bit key", code: "aes_open_key_bits")
            throw VaultError.keyMismatch
        }

        do {
            let sealedBox = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(sealedBox, using: key, authenticating: aad)
        } catch {
            VaultLogger.warning("AES-GCM decryption or authentication failed")
            throw VaultError.corruptedEncryptedData
        }
    }

    static func generateRandomSalt(byteCount: Int = 32) throws -> Data {
        guard byteCount > 0 else {
            throw VaultError.ioFailure
        }

        var data = Data(count: byteCount)
        let status = data.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, byteCount, baseAddress)
        }

        guard status == errSecSuccess else {
            VaultLogger.error("Secure random generation failed", code: "sec_random_\(status)")
            throw VaultError.ioFailure
        }

        return data
    }

    static func keyFingerprint(for key: SymmetricKey, salt: Data) -> Data {
        guard key.bitCount == requiredKeyBitCount else {
            VaultLogger.error("Key fingerprint rejected non-256-bit key", code: "key_fingerprint_bits")
            return Data()
        }

        let subkey = deriveFingerprintSubkey(from: key, salt: salt)
        let mac = HMAC<SHA256>.authenticationCode(for: salt, using: subkey)
        return Data(mac)
    }

    static func verifyKeyFingerprint(_ expected: Data, for key: SymmetricKey, salt: Data) -> Bool {
        guard key.bitCount == requiredKeyBitCount else {
            return false
        }

        let subkey = deriveFingerprintSubkey(from: key, salt: salt)
        return HMAC<SHA256>.isValidAuthenticationCode(expected, authenticating: salt, using: subkey)
    }

    private static func deriveFingerprintSubkey(from key: SymmetricKey, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: key,
            salt: salt,
            info: keyCheckDomainPrefix,
            outputByteCount: 32
        )
    }
}
