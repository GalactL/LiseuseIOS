import CommonCrypto
import CryptoKit
import Foundation
import Security

enum SyncCryptoError: Error, LocalizedError, Equatable, Sendable {
    case invalidSecretKey
    case invalidIterations(Int)
    case invalidKDFAlgorithm(String)
    case invalidDKLen(Int)
    case invalidSaltLength(Int)
    case keyDerivationFailed(Int32)
    case encryptionFailed
    case decryptionFailed
    case invalidCiphertextLength
    case invalidBase64
    case invalidBase64URL
    case invalidSentinel
    case invalidPairingURI(String)
    case invalidServerURL(String)
    case invalidAccessToken
    case invalidHexString
    case invalidUUID(String)
    case checksumMismatch
    case entityIDMismatch
    case randomGenerationFailed

    var errorDescription: String? {
        switch self {
        case .invalidSecretKey:
            return "La clé secrète de synchronisation ne peut pas être vide."
        case .invalidIterations:
            return "Paramètres de dérivation de clé invalides sur le serveur."
        case .invalidKDFAlgorithm:
            return "Algorithme de dérivation de clé non pris en charge."
        case .invalidDKLen:
            return "Longueur de clé dérivée invalide."
        case .invalidSaltLength:
            return "Le sel cryptographique du coffre est invalide."
        case .keyDerivationFailed:
            return "Impossible de dériver la clé de chiffrement."
        case .encryptionFailed:
            return "Impossible de chiffrer les données de synchronisation."
        case .decryptionFailed:
            return "Impossible de déchiffrer les données reçues."
        case .invalidCiphertextLength:
            return "Les données chiffrées reçues sont tronquées ou invalides."
        case .invalidBase64, .invalidBase64URL:
            return "Le format encodé des données de synchronisation est invalide."
        case .invalidSentinel:
            return "Clé secrète incorrecte."
        case .invalidPairingURI(let detail):
            return "QR code d'appairage invalide (\(detail))."
        case .invalidServerURL(let detail):
            return "URL du serveur invalide : \(detail)"
        case .invalidAccessToken:
            return "Le jeton d'accès serveur contient des caractères non autorisés ou est vide."
        case .invalidHexString:
            return "Empreinte cryptographique invalide."
        case .invalidUUID:
            return "Identifiant canonique invalide."
        case .checksumMismatch:
            return "L'intégrité du fichier téléchargé n'a pas pu être vérifiée."
        case .entityIDMismatch:
            return "Incohérence d'identifiant détectée dans les données chiffrées."
        case .randomGenerationFailed:
            return "Impossible de générer des octets aléatoires sécurisés."
        }
    }
}

enum SyncServerURLValidator {
    private static let minLength = 9
    private static let maxLength = 2048

    /// Strict HTTPS server URL validation dedicated to sync.
    /// Rejects `http://`, embedded credentials (`@`), query strings (`?`), fragments (`#`),
    /// whitespace/control characters, and normalizes scheme/host to lowercase while stripping trailing `/`.
    /// Distinct from `WebSources`'s `URLSecurityValidator` so split-DNS / self-hosted HTTPS domains work.
    static func validate(_ raw: String) throws -> String {
        guard raw.count >= minLength, raw.count <= maxLength else {
            throw SyncCryptoError.invalidServerURL("l'adresse doit utiliser HTTPS (https://...).")
        }

        for scalar in raw.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F {
                throw SyncCryptoError.invalidServerURL("espaces ou caractères de contrôle interdits.")
            }
            if scalar == "@" || scalar == "?" || scalar == "#" {
                throw SyncCryptoError.invalidServerURL("caractères '@', '?' et '#' interdits.")
            }
        }

        guard let components = URLComponents(string: raw) else {
            throw SyncCryptoError.invalidServerURL("format d'URL incorrect.")
        }

        guard let scheme = components.scheme?.lowercased(), scheme == "https" else {
            throw SyncCryptoError.invalidServerURL("seul le protocole HTTPS est autorisé.")
        }

        guard let rawHost = components.host, !rawHost.isEmpty else {
            throw SyncCryptoError.invalidServerURL("nom d'hôte manquant.")
        }

        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw SyncCryptoError.invalidServerURL("identifiants, paramètres ou fragments interdits.")
        }

        if let port = components.port, !(1...65535).contains(port) {
            throw SyncCryptoError.invalidServerURL("numéro de port invalide.")
        }

        let normalizedHost = rawHost.lowercased()
        var normalizedPath = components.percentEncodedPath
        while normalizedPath.hasSuffix("/") {
            normalizedPath.removeLast()
        }

        var result = "https://\(normalizedHost)"
        if let port = components.port {
            result += ":\(port)"
        }
        result += normalizedPath
        return result
    }

    static func validateUserInput(_ raw: String) throws -> String {
        let trimmed = SyncCrypto.trimASCIIWhitespace(raw)
        return try validate(trimmed)
    }

    static func validateAccessToken(_ token: String) throws -> String {
        guard !token.isEmpty, token.count <= 1024 else {
            throw SyncCryptoError.invalidAccessToken
        }
        for scalar in token.unicodeScalars {
            if scalar.value <= 0x20 || scalar.value == 0x7F {
                throw SyncCryptoError.invalidAccessToken
            }
        }
        return token
    }
}

enum SyncBase64 {
    /// Decodes strict RFC 4648 standard Base64 in valid 4-character quanta (no whitespace, no missing padding).
    static func decodeStrictStandard(_ string: String) throws -> Data {
        let count = string.utf8.count
        guard count >= 4, count % 4 == 0 else {
            throw SyncCryptoError.invalidBase64
        }

        let bytes = Array(string.utf8)
        var paddingCount = 0
        for (index, byte) in bytes.enumerated() {
            let isAlphaNumPlusSlash =
                (byte >= 0x41 && byte <= 0x5A) // A-Z
                || (byte >= 0x61 && byte <= 0x7A) // a-z
                || (byte >= 0x30 && byte <= 0x39) // 0-9
                || byte == 0x2B // +
                || byte == 0x2F // /
            if byte == 0x3D { // =
                guard index >= count - 2 else {
                    throw SyncCryptoError.invalidBase64
                }
                paddingCount += 1
            } else if isAlphaNumPlusSlash {
                guard paddingCount == 0 else {
                    throw SyncCryptoError.invalidBase64
                }
            } else {
                throw SyncCryptoError.invalidBase64
            }
        }

        guard paddingCount <= 2,
              let decoded = Data(base64Encoded: string) else {
            throw SyncCryptoError.invalidBase64
        }
        return decoded
    }

    /// Encodes bytes as RFC 4648 §5 unpadded Base64url.
    static func encodeBase64URLNoPad(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decodes RFC 4648 §5 unpadded Base64url, rejecting `length % 4 == 1` and restoring `=` padding.
    static func decodeBase64URLNoPad(_ string: String) throws -> Data {
        let count = string.utf8.count
        guard count > 0, count % 4 != 1 else {
            throw SyncCryptoError.invalidBase64URL
        }

        for byte in string.utf8 {
            let isValid =
                (byte >= 0x41 && byte <= 0x5A) // A-Z
                || (byte >= 0x61 && byte <= 0x7A) // a-z
                || (byte >= 0x30 && byte <= 0x39) // 0-9
                || byte == 0x2D // -
                || byte == 0x5F // _
            guard isValid else {
                throw SyncCryptoError.invalidBase64URL
            }
        }

        let remainder = count % 4
        let paddingLength = remainder == 0 ? 0 : (4 - remainder)
        let standard = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: paddingLength)

        guard let decoded = Data(base64Encoded: standard) else {
            throw SyncCryptoError.invalidBase64URL
        }
        return decoded
    }
}

enum SyncHex {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    static func encode(_ data: Data) -> String {
        var out = [UInt8]()
        out.reserveCapacity(data.count * 2)
        for byte in data {
            out.append(hexDigits[Int(byte >> 4)])
            out.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func decode(_ hex: String) throws -> Data {
        let bytes = Array(hex.utf8)
        guard bytes.count % 2 == 0 else {
            throw SyncCryptoError.invalidHexString
        }
        var data = Data(capacity: bytes.count / 2)
        var index = 0
        while index < bytes.count {
            guard let hi = nibble(bytes[index]),
                  let lo = nibble(bytes[index + 1]) else {
                throw SyncCryptoError.invalidHexString
            }
            data.append((hi << 4) | lo)
            index += 2
        }
        return data
    }

    static func isValidLowercaseHex64(_ value: String) -> Bool {
        let utf8 = value.utf8
        guard utf8.count == 64 else {
            return false
        }
        return utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
        }
    }

    static func isValidLowercaseUUID(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 36 else {
            return false
        }
        for (idx, byte) in bytes.enumerated() {
            if idx == 8 || idx == 13 || idx == 18 || idx == 23 {
                guard byte == 0x2D else { return false }
            } else {
                let isHex = (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66)
                guard isHex else { return false }
            }
        }
        return true
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return encode(Data(digest))
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39:
            return byte - 0x30
        case 0x61...0x66:
            return byte - 0x61 + 10
        case 0x41...0x46:
            return byte - 0x41 + 10
        default:
            return nil
        }
    }
}

struct SyncDerivedKeys: Sendable {
    let masterKeyData: Data
    let sentinelKey: SymmetricKey
    let recordKey: SymmetricKey
    let blobKey: SymmetricKey
    let blobIdKey: SymmetricKey
}

struct SyncSentinelPlaintext: Codable, Equatable, Sendable {
    let v: Int
    let magic: String
}

struct SyncPairingBundle: Codable, Equatable, Sendable {
    let v: Int
    let serverUrl: String
    let accessToken: String
    let syncSecretKey: String
}

enum SyncCrypto {
    static let protocolVersion = 1
    static let kdfAlgorithm = "pbkdf2-hmac-sha256"
    static let defaultIterations = 600_000
    static let minIterations = 600_000
    static let maxIterations = 10_000_000
    static let dkLen = 32
    static let saltByteCount = 32
    static let minCombinedAEADBytes = 28

    static let sentinelMagic = "liseuse-sync-vault-v1"
    static let sentinelInfo = "liseuse:sync:v1:sentinel"
    static let recordInfo = "liseuse:sync:v1:record"
    static let blobInfo = "liseuse:sync:v1:blob"
    static let blobIdInfo = "liseuse:sync:v1:blob-id"

    private static let canonicalSentinelPlaintextBytes = Data(
        "{\"v\":1,\"magic\":\"liseuse-sync-vault-v1\"}".utf8
    )

    static func trimASCIIWhitespace(_ value: String) -> String {
        let asciiWhitespace: Set<Unicode.Scalar> = [
            Unicode.Scalar(0x20)!, // space
            Unicode.Scalar(0x09)!, // \t
            Unicode.Scalar(0x0A)!, // \n
            Unicode.Scalar(0x0C)!, // \f
            Unicode.Scalar(0x0D)!  // \r
        ]
        var scalars = value.unicodeScalars[...]
        while let first = scalars.first, asciiWhitespace.contains(first) {
            scalars.removeFirst()
        }
        while let last = scalars.last, asciiWhitespace.contains(last) {
            scalars.removeLast()
        }
        return String(scalars)
    }

    static func normalizeSecretKey(_ secretKey: String) -> String {
        trimASCIIWhitespace(secretKey).precomposedStringWithCanonicalMapping
    }

    static func generateRandomBytes(count: Int) throws -> Data {
        guard count > 0 else {
            throw SyncCryptoError.randomGenerationFailed
        }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw SyncCryptoError.randomGenerationFailed
        }
        return data
    }

    static func generateSyncSecretKey() throws -> String {
        let bytes = try generateRandomBytes(count: 32)
        return SyncBase64.encodeBase64URLNoPad(bytes)
    }

    static func validateKDFParams(_ kdf: SyncKDFParams) throws {
        guard kdf.algorithm == kdfAlgorithm else {
            throw SyncCryptoError.invalidKDFAlgorithm(kdf.algorithm)
        }
        guard kdf.dkLen == dkLen else {
            throw SyncCryptoError.invalidDKLen(kdf.dkLen)
        }
        guard kdf.iterations >= minIterations && kdf.iterations <= maxIterations else {
            throw SyncCryptoError.invalidIterations(kdf.iterations)
        }
    }

    /// Derives the 32-byte `syncMasterKey` using PBKDF2-HMAC-SHA256 via `CommonCrypto`.
    /// Unconditionally trims ASCII whitespace, applies Unicode NFC normalization,
    /// and passes UTF-8 byte length (`passwordData.count`, never `String.count`).
    static func deriveMasterKey(
        secretKey: String,
        salt: Data,
        iterations: Int = defaultIterations
    ) throws -> Data {
        guard iterations >= minIterations && iterations <= maxIterations else {
            throw SyncCryptoError.invalidIterations(iterations)
        }
        return try deriveMasterKeyInternal(
            secretKey: secretKey,
            salt: salt,
            iterations: iterations
        )
    }

    /// Internal derivation entry point allowing lower iteration counts solely for fast deterministic golden vector tests.
    internal static func deriveMasterKeyInternal(
        secretKey: String,
        salt: Data,
        iterations: Int
    ) throws -> Data {
        guard iterations > 0 && iterations <= maxIterations else {
            throw SyncCryptoError.invalidIterations(iterations)
        }
        guard salt.count == saltByteCount else {
            throw SyncCryptoError.invalidSaltLength(salt.count)
        }

        let normalized = normalizeSecretKey(secretKey)
        guard !normalized.isEmpty else {
            throw SyncCryptoError.invalidSecretKey
        }

        let passwordData = Data(normalized.utf8)
        var derivedKey = Data(count: dkLen)

        let status: CCCryptorStatus = derivedKey.withUnsafeMutableBytes { derivedBuffer in
            guard let derivedPtr = derivedBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return CCCryptorStatus(kCCParamError)
            }
            return passwordData.withUnsafeBytes { passwordBuffer in
                guard let passwordPtr = passwordBuffer.baseAddress?.assumingMemoryBound(to: Int8.self) else {
                    return CCCryptorStatus(kCCParamError)
                }
                return salt.withUnsafeBytes { saltBuffer in
                    guard let saltPtr = saltBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return CCCryptorStatus(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordPtr,
                        passwordData.count,
                        saltPtr,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedPtr,
                        dkLen
                    )
                }
            }
        }

        guard status == CCCryptorStatus(kCCSuccess) else {
            throw SyncCryptoError.keyDerivationFailed(status)
        }
        return derivedKey
    }

    /// Derives the 4 domain-separated 32-byte subkeys via RFC 5869 HKDF-SHA256.
    static func deriveSubkeys(masterKeyData: Data, salt: Data) throws -> SyncDerivedKeys {
        guard masterKeyData.count == dkLen else {
            throw SyncCryptoError.invalidDKLen(masterKeyData.count)
        }
        guard salt.count == saltByteCount else {
            throw SyncCryptoError.invalidSaltLength(salt.count)
        }

        let ikm = SymmetricKey(data: masterKeyData)
        let sentinelKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(sentinelInfo.utf8),
            outputByteCount: dkLen
        )
        let recordKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(recordInfo.utf8),
            outputByteCount: dkLen
        )
        let blobKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(blobInfo.utf8),
            outputByteCount: dkLen
        )
        let blobIdKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(blobIdInfo.utf8),
            outputByteCount: dkLen
        )

        return SyncDerivedKeys(
            masterKeyData: masterKeyData,
            sentinelKey: sentinelKey,
            recordKey: recordKey,
            blobKey: blobKey,
            blobIdKey: blobIdKey
        )
    }

    static func deriveAllKeys(
        secretKey: String,
        salt: Data,
        iterations: Int = defaultIterations
    ) throws -> SyncDerivedKeys {
        let masterKey = try deriveMasterKey(
            secretKey: secretKey,
            salt: salt,
            iterations: iterations
        )
        return try deriveSubkeys(masterKeyData: masterKey, salt: salt)
    }

    /// Derives a server-opaque 64-char lowercase hex `blobId` via HMAC-SHA256.
    static func deriveBlobID(
        kind: SyncBlobKind,
        plaintextSHA256Hex: String,
        blobIdKey: SymmetricKey
    ) throws -> String {
        let lowered = plaintextSHA256Hex.lowercased()
        guard SyncHex.isValidLowercaseHex64(lowered) else {
            throw SyncCryptoError.invalidHexString
        }
        let message = Data("\(kind.rawValue):\(lowered)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: blobIdKey)
        return SyncHex.encode(Data(mac))
    }

    // MARK: - AAD Builders

    static func sentinelAAD() -> Data {
        Data(sentinelInfo.utf8)
    }

    static func recordAAD(
        entityType: SyncEntityType,
        entityId: String,
        changeId: String
    ) throws -> Data {
        guard SyncHex.isValidLowercaseUUID(entityId) else {
            throw SyncCryptoError.invalidUUID(entityId)
        }
        guard SyncHex.isValidLowercaseUUID(changeId) else {
            throw SyncCryptoError.invalidUUID(changeId)
        }
        return Data("liseuse:sync:v1:record:\(entityType.rawValue):\(entityId):\(changeId)".utf8)
    }

    static func blobAAD(blobId: String) throws -> Data {
        guard SyncHex.isValidLowercaseHex64(blobId) else {
            throw SyncCryptoError.invalidHexString
        }
        return Data("liseuse:sync:v1:blob:\(blobId)".utf8)
    }

    // MARK: - AEAD (AES-256-GCM)

    static func seal(
        _ plaintext: Data,
        using key: SymmetricKey,
        aad: Data,
        nonce: AES.GCM.Nonce? = nil
    ) throws -> Data {
        guard key.bitCount == 256 else {
            throw SyncCryptoError.encryptionFailed
        }
        do {
            let sealedBox: AES.GCM.SealedBox
            if let nonce {
                sealedBox = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
            } else {
                sealedBox = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
            }
            guard let combined = sealedBox.combined else {
                throw SyncCryptoError.encryptionFailed
            }
            return combined
        } catch let error as SyncCryptoError {
            throw error
        } catch {
            throw SyncCryptoError.encryptionFailed
        }
    }

    static func open(
        _ combined: Data,
        using key: SymmetricKey,
        aad: Data
    ) throws -> Data {
        guard key.bitCount == 256 else {
            throw SyncCryptoError.decryptionFailed
        }
        guard combined.count >= minCombinedAEADBytes else {
            throw SyncCryptoError.invalidCiphertextLength
        }
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(sealedBox, using: key, authenticating: aad)
        } catch {
            throw SyncCryptoError.decryptionFailed
        }
    }

    // MARK: - Sentinel

    static func sealSentinel(
        using sentinelKey: SymmetricKey,
        nonce: AES.GCM.Nonce? = nil
    ) throws -> String {
        let combined = try seal(
            canonicalSentinelPlaintextBytes,
            using: sentinelKey,
            aad: sentinelAAD(),
            nonce: nonce
        )
        return combined.base64EncodedString()
    }

    static func verifySentinel(
        ciphertextBase64: String,
        using sentinelKey: SymmetricKey
    ) throws {
        let combined = try SyncBase64.decodeStrictStandard(ciphertextBase64)
        let plaintext: Data
        do {
            plaintext = try open(combined, using: sentinelKey, aad: sentinelAAD())
        } catch {
            throw SyncCryptoError.invalidSentinel
        }

        let decoded: SyncSentinelPlaintext
        do {
            decoded = try JSONDecoder().decode(SyncSentinelPlaintext.self, from: plaintext)
        } catch {
            throw SyncCryptoError.invalidSentinel
        }

        guard decoded.v == protocolVersion && decoded.magic == sentinelMagic else {
            throw SyncCryptoError.invalidSentinel
        }
    }

    /// Validates a `GET /v1/vault` response header BEFORE running PBKDF2.
    static func validateVaultHeader(_ header: SyncVaultResponse) throws -> Data {
        guard header.protocolVersion == protocolVersion else {
            throw SyncCryptoError.invalidSentinel
        }
        guard SyncHex.isValidLowercaseUUID(header.vaultId) else {
            throw SyncCryptoError.invalidUUID(header.vaultId)
        }
        try validateKDFParams(header.kdf)
        let salt = try SyncBase64.decodeStrictStandard(header.vaultSaltBase64)
        guard salt.count == saltByteCount else {
            throw SyncCryptoError.invalidSaltLength(salt.count)
        }
        let sentinelCombined = try SyncBase64.decodeStrictStandard(header.sentinelCiphertextBase64)
        guard sentinelCombined.count >= minCombinedAEADBytes else {
            throw SyncCryptoError.invalidCiphertextLength
        }
        return salt
    }

    // MARK: - Pairing URI (`liseuse-sync://pair?v=1&payload=...`)

    static func encodePairingURI(_ bundle: SyncPairingBundle) throws -> String {
        guard bundle.v == protocolVersion else {
            throw SyncCryptoError.invalidPairingURI("version non prise en charge")
        }
        let normalizedURL = try SyncServerURLValidator.validate(bundle.serverUrl)
        let validToken = try SyncServerURLValidator.validateAccessToken(bundle.accessToken)
        guard !bundle.syncSecretKey.isEmpty,
              bundle.syncSecretKey.count <= 1024,
              !normalizeSecretKey(bundle.syncSecretKey).isEmpty else {
            throw SyncCryptoError.invalidSecretKey
        }

        // Serialize with deterministic canonical key order matching `sync-protocol/test-vectors/crypto-v1.json`
        // (`v`, `serverUrl`, `accessToken`, `syncSecretKey`) without escaping forward slashes.
        let payloadJSON = "{\"v\":\(protocolVersion),\"serverUrl\":\(jsonStringLiteral(normalizedURL)),\"accessToken\":\(jsonStringLiteral(validToken)),\"syncSecretKey\":\(jsonStringLiteral(bundle.syncSecretKey))}"
        let payloadData = Data(payloadJSON.utf8)
        let encodedPayload = SyncBase64.encodeBase64URLNoPad(payloadData)
        return "liseuse-sync://pair?v=1&payload=\(encodedPayload)"
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: result += "\\\""
            case 0x5C: result += "\\\\"
            case 0x08: result += "\\b"
            case 0x0C: result += "\\f"
            case 0x0A: result += "\\n"
            case 0x0D: result += "\\r"
            case 0x09: result += "\\t"
            case 0x00..<0x20:
                result += String(format: "\\u%04x", scalar.value)
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        result += "\""
        return result
    }

    static func decodePairingURI(_ uriString: String) throws -> SyncPairingBundle {
        let trimmed = trimASCIIWhitespace(uriString)
        guard let components = URLComponents(string: trimmed) else {
            throw SyncCryptoError.invalidPairingURI("URI malformée")
        }
        guard components.scheme?.lowercased() == "liseuse-sync" else {
            throw SyncCryptoError.invalidPairingURI("schéma attendu liseuse-sync")
        }
        guard components.host?.lowercased() == "pair",
              components.path.isEmpty else {
            throw SyncCryptoError.invalidPairingURI("hôte attendu pair")
        }

        let queryItems = components.queryItems ?? []
        guard let versionParam = queryItems.first(where: { $0.name == "v" })?.value,
              versionParam == "1" else {
            throw SyncCryptoError.invalidPairingURI("version de protocole non prise en charge")
        }

        guard let payloadParam = queryItems.first(where: { $0.name == "payload" })?.value,
              !payloadParam.isEmpty else {
            throw SyncCryptoError.invalidPairingURI("charge utile manquante")
        }

        let payloadData = try SyncBase64.decodeBase64URLNoPad(payloadParam)

        let bundle: SyncPairingBundle
        do {
            bundle = try JSONDecoder().decode(SyncPairingBundle.self, from: payloadData)
        } catch {
            throw SyncCryptoError.invalidPairingURI("JSON d'appairage invalide")
        }

        guard bundle.v == protocolVersion else {
            throw SyncCryptoError.invalidPairingURI("version JSON non prise en charge")
        }

        let normalizedURL = try SyncServerURLValidator.validate(bundle.serverUrl)
        let validToken = try SyncServerURLValidator.validateAccessToken(bundle.accessToken)
        guard !bundle.syncSecretKey.isEmpty,
              bundle.syncSecretKey.count <= 1024,
              !normalizeSecretKey(bundle.syncSecretKey).isEmpty else {
            throw SyncCryptoError.invalidSecretKey
        }

        return SyncPairingBundle(
            v: protocolVersion,
            serverUrl: normalizedURL,
            accessToken: validToken,
            syncSecretKey: bundle.syncSecretKey
        )
    }
}
