import CryptoKit
import Foundation
import Security
import XCTest
@testable import Liseuse

// MARK: - In-Memory Mock Sync Transport

private final class MockSyncTransport: SyncTransportProtocol, @unchecked Sendable {
    private let lock = NSLock()

    var vault: SyncVaultResponse?
    var changes: [SyncChangeLogItem] = []
    var blobs: [String: (data: Data, sha256: String)] = [:]
    var nextSeq: Int64 = 1
    var postChangesCount: Int = 0
    var putBlobCount: Int = 0
    var postedChangeBatches: [[SyncChangeUploadItem]] = []
    var simulatedMissingBlobOnce: Set<String> = []
    var failNextNetworkCalls: Bool = false

    func checkHealth(serverUrl: String) async throws -> SyncHealthResponse {
        try checkOnline()
        return SyncHealthResponse(status: "ok", protocolVersion: 1)
    }

    func getVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResponse? {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        return vault
    }

    func putVault(
        _ request: SyncVaultPutRequest,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncVaultResponse {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        if vault != nil {
            throw SyncHTTPError.vaultAlreadyInitialized
        }
        let created = SyncVaultResponse(
            protocolVersion: request.protocolVersion,
            vaultId: request.vaultId,
            vaultSaltBase64: request.vaultSaltBase64,
            kdf: request.kdf,
            sentinelCiphertextBase64: request.sentinelCiphertextBase64,
            createdAt: Date()
        )
        vault = created
        return created
    }

    func deleteVault(serverUrl: String, accessToken: String) async throws -> SyncVaultResetResponse {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        vault = nil
        changes.removeAll()
        blobs.removeAll()
        nextSeq = 1
        return SyncVaultResetResponse(reset: true)
    }

    func getChanges(
        since: Int64,
        limit: Int,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncChangesGetResponse {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        let matching = changes.filter { $0.seq > since }.sorted { $0.seq < $1.seq }
        let page = Array(matching.prefix(limit))
        let latest = changes.map(\.seq).max() ?? 0
        return SyncChangesGetResponse(
            changes: page,
            latestSeq: latest,
            hasMore: matching.count > page.count
        )
    }

    func postChanges(
        _ request: SyncChangesPostRequest,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncChangesPostResponse {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        postChangesCount += 1
        postedChangeBatches.append(request.changes)

        // Simulate 409 missing_blob if configured
        var missing: [String] = []
        for item in request.changes {
            for blobId in item.blobRefsAdd {
                if simulatedMissingBlobOnce.contains(blobId) {
                    missing.append(blobId)
                }
            }
        }
        if !missing.isEmpty {
            for m in missing {
                simulatedMissingBlobOnce.remove(m)
                blobs.removeValue(forKey: m)
            }
            throw SyncHTTPError.missingBlobs(missing)
        }

        // Verify all referenced blobs exist
        var absent: [String] = []
        for item in request.changes {
            for blobId in item.blobRefsAdd where blobs[blobId] == nil {
                if !absent.contains(blobId) {
                    absent.append(blobId)
                }
            }
        }
        if !absent.isEmpty {
            throw SyncHTTPError.missingBlobs(absent)
        }

        var accepted: [SyncChangeAcceptedItem] = []
        for item in request.changes {
            if let existing = changes.first(where: { $0.changeId == item.changeId }) {
                accepted.append(SyncChangeAcceptedItem(changeId: existing.changeId, seq: existing.seq))
            } else {
                let seq = nextSeq
                nextSeq += 1
                changes.append(
                    SyncChangeLogItem(
                        seq: seq,
                        changeId: item.changeId,
                        deviceId: item.deviceId,
                        entityType: item.entityType,
                        entityId: item.entityId,
                        ciphertextBase64: item.ciphertextBase64,
                        createdAt: Date()
                    )
                )
                accepted.append(SyncChangeAcceptedItem(changeId: item.changeId, seq: seq))
            }
        }

        let latest = changes.map(\.seq).max() ?? 0
        return SyncChangesPostResponse(accepted: accepted, latestSeq: latest)
    }

    func headBlob(
        blobId: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobMetadata? {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        if simulatedMissingBlobOnce.contains(blobId) {
            // Pretend blob exists on HEAD so POST /v1/changes triggers 409 missing_blob!
            return SyncBlobMetadata(contentLength: 32, ciphertextSHA256: nil)
        }
        guard let stored = blobs[blobId] else {
            return nil
        }
        return SyncBlobMetadata(contentLength: Int64(stored.data.count), ciphertextSHA256: stored.sha256)
    }

    func putBlob(
        blobId: String,
        data: Data,
        ciphertextSHA256: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobPutResponse {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        let computed = SyncHex.sha256Hex(of: data)
        guard computed == ciphertextSHA256.lowercased() else {
            throw SyncHTTPError.checksumMismatch
        }
        putBlobCount += 1
        blobs[blobId] = (data, computed)
        return SyncBlobPutResponse(
            blobId: blobId,
            sizeBytes: Int64(data.count),
            ciphertextSha256: computed
        )
    }

    func getBlob(
        blobId: String,
        serverUrl: String,
        accessToken: String
    ) async throws -> SyncBlobDownload {
        try checkOnline()
        lock.lock()
        defer { lock.unlock() }
        guard let stored = blobs[blobId] else {
            throw SyncHTTPError.notFound
        }
        return SyncBlobDownload(data: stored.data, ciphertextSHA256: stored.sha256)
    }

    private func checkOnline() throws {
        lock.lock()
        let offline = failNextNetworkCalls
        lock.unlock()
        if offline {
            throw SyncHTTPError.networkUnavailable("offline")
        }
    }
}

// MARK: - Golden Crypto Vectors & Merge Engine Tests

final class SyncCryptoAndMergeTests: XCTestCase {
    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-sync-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory, FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        try super.tearDownWithError()
    }

    // MARK: - 1. Golden Crypto Vectors (sync-protocol/test-vectors/crypto-v1.json)

    func testGoldenPBKDF2FastAndUnicodeNFCNormalization() throws {
        let salt = try SyncHex.decode("00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f")
        XCTAssertEqual(salt.base64EncodedString(), "ABEiM0RVZneImaq7zN3u/xAhMkNUZXaHmKm6y9zt/g8=")

        // pbkdf2.fast
        let fastMasterKey = try SyncCrypto.deriveMasterKeyInternal(
            secretKey: "liseuse-v1-test-secret-key-9f3a7c2e1b8d4065",
            salt: salt,
            iterations: 1000
        )
        XCTAssertEqual(
            SyncHex.encode(fastMasterKey),
            "0e897715c951f6af9361e27987cc860510db1f068388acb35078daea749bb08e"
        )

        // pbkdf2.unicodeFast (NFC input)
        let unicodeNFCKey = try SyncCrypto.deriveMasterKeyInternal(
            secretKey: "Liseuse-Été-2027-Clé-Secrète!",
            salt: salt,
            iterations: 1000
        )
        XCTAssertEqual(
            SyncHex.encode(unicodeNFCKey),
            "0be2a5cb4d43f3ca7a366cf24c64facf21eb74bbee9fe4fc08f964118d51173e"
        )

        // pbkdf2.unicodeFast (NFD + ASCII whitespace input — verifies trim + NFC + utf8.count)
        let unicodeNFDWithWhitespace = "  \tLiseuse-E\u{0301}te\u{0301}-2027-Cle\u{0301}-Secre\u{0300}te!\r\n "
        let unicodeNFDKey = try SyncCrypto.deriveMasterKeyInternal(
            secretKey: unicodeNFDWithWhitespace,
            salt: salt,
            iterations: 1000
        )
        XCTAssertEqual(
            SyncHex.encode(unicodeNFDKey),
            "0be2a5cb4d43f3ca7a366cf24c64facf21eb74bbee9fe4fc08f964118d51173e"
        )
    }

    func testPBKDF2ProductionIterationBoundsEnforced() throws {
        let salt = try SyncHex.decode("00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f")

        XCTAssertThrowsError(
            try SyncCrypto.deriveMasterKey(
                secretKey: "liseuse-v1-test-secret-key-9f3a7c2e1b8d4065",
                salt: salt,
                iterations: 599_999
            )
        ) { error in
            XCTAssertEqual(error as? SyncCryptoError, .invalidIterations(599_999))
        }

        XCTAssertThrowsError(
            try SyncCrypto.deriveMasterKey(
                secretKey: "liseuse-v1-test-secret-key-9f3a7c2e1b8d4065",
                salt: salt,
                iterations: 10_000_001
            )
        ) { error in
            XCTAssertEqual(error as? SyncCryptoError, .invalidIterations(10_000_001))
        }

        let lowIterHeader = SyncVaultResponse(
            protocolVersion: 1,
            vaultId: "550e8400-e29b-41d4-a716-446655440000",
            vaultSaltBase64: "ABEiM0RVZneImaq7zN3u/xAhMkNUZXaHmKm6y9zt/g8=",
            kdf: SyncKDFParams(algorithm: "pbkdf2-hmac-sha256", iterations: 1000, dkLen: 32),
            sentinelCiphertextBase64: "ESIzRFVmd4iZAKq7r1ngOf5EfCgiqZKEFFEr9dxvpabTBdToeooYkj2gFuSJDvIQMwpaCLiHXp0rWy4YZxCKhBEE/Q==",
            createdAt: Date()
        )
        XCTAssertThrowsError(try SyncCrypto.validateVaultHeader(lowIterHeader)) { error in
            XCTAssertEqual(error as? SyncCryptoError, .invalidIterations(1000))
        }
    }

    func testGoldenHKDFSubkeysFastAndProduction() throws {
        let salt = try SyncHex.decode("00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f")

        // hkdf.fromFastMasterKey
        let fastMaster = try SyncHex.decode("0e897715c951f6af9361e27987cc860510db1f068388acb35078daea749bb08e")
        let fastKeys = try SyncCrypto.deriveSubkeys(masterKeyData: fastMaster, salt: salt)
        XCTAssertEqual(
            SyncHex.encode(fastKeys.sentinelKey.withUnsafeBytes { Data($0) }),
            "d8d81ce9c222952fe53ecc42b995af775f1b14eb8a23cda7c93478f2205bf866"
        )
        XCTAssertEqual(
            SyncHex.encode(fastKeys.recordKey.withUnsafeBytes { Data($0) }),
            "173e352fe4eb0f932a533016b505563c5969fc21b29fc73c992ac3add03dea18"
        )
        XCTAssertEqual(
            SyncHex.encode(fastKeys.blobKey.withUnsafeBytes { Data($0) }),
            "646ebb55b94379060dd5b5695dc6f27f9de8c34f214186267664583923dc4ea7"
        )
        XCTAssertEqual(
            SyncHex.encode(fastKeys.blobIdKey.withUnsafeBytes { Data($0) }),
            "75e3c33faf269595e658f0dde9e43c7941e34a72bc185c932930b6026279a89b"
        )

        // hkdf.fromProductionMasterKey
        let prodMaster = try SyncHex.decode("beb4a765d753222c5ce05449f4a210582e3f53c6fd22d297235793ac7bad0aa6")
        let prodKeys = try SyncCrypto.deriveSubkeys(masterKeyData: prodMaster, salt: salt)
        XCTAssertEqual(
            SyncHex.encode(prodKeys.sentinelKey.withUnsafeBytes { Data($0) }),
            "03293489ab6c2ea0ddcb8fd494e7816eac426958267b53caf3c0e68c07a8e8d7"
        )
        XCTAssertEqual(
            SyncHex.encode(prodKeys.recordKey.withUnsafeBytes { Data($0) }),
            "258996f2dd0c6c541d1d02b7796987678acc1c09648883d4311c6cd797b95c41"
        )
        XCTAssertEqual(
            SyncHex.encode(prodKeys.blobKey.withUnsafeBytes { Data($0) }),
            "55207f67a2ce4239dbf795c611d37c3abb6fb69b11743059764ba6103ba523b1"
        )
        XCTAssertEqual(
            SyncHex.encode(prodKeys.blobIdKey.withUnsafeBytes { Data($0) }),
            "e564c4aaea010c333eca53cff653e87ea29bcbc1d6cf13304be44b1d03bd5594"
        )
    }

    func testGoldenHMACBlobIDs() throws {
        let blobIdKeyData = try SyncHex.decode("75e3c33faf269595e658f0dde9e43c7941e34a72bc185c932930b6026279a89b")
        let blobIdKey = SymmetricKey(data: blobIdKeyData)

        let bookBlobId = try SyncCrypto.deriveBlobID(
            kind: .book,
            plaintextSHA256Hex: "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16",
            blobIdKey: blobIdKey
        )
        XCTAssertEqual(bookBlobId, "651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418")

        let thumbBlobId = try SyncCrypto.deriveBlobID(
            kind: .thumbnail,
            plaintextSHA256Hex: "d20f6ffd523b78a86cd2f916fa34af5d1918d75f7b142237c752ad6b254213ab",
            blobIdKey: blobIdKey
        )
        XCTAssertEqual(thumbBlobId, "0e357e91a409a3951be470d8d9eaa1063d5bb6dd66e30bbed31c07aa5529bcb1")
    }

    func testGoldenAEADSentinelRecordAndBlobWithNegativeCases() throws {
        // 1. Sentinel
        let sentinelKey = SymmetricKey(data: try SyncHex.decode("d8d81ce9c222952fe53ecc42b995af775f1b14eb8a23cda7c93478f2205bf866"))
        let wrongSentinelKey = SymmetricKey(data: try SyncHex.decode("27d81ce9c222952fe53ecc42b995af775f1b14eb8a23cda7c93478f2205bf866"))
        let sentinelNonce = try AES.GCM.Nonce(data: try SyncHex.decode("11223344556677889900aabb"))
        let expectedSentinelBase64 = "ESIzRFVmd4iZAKq7r1ngOf5EfCgiqZKEFFEr9dxvpabTBdToeooYkj2gFuSJDvIQMwpaCLiHXp0rWy4YZxCKhBEE/Q=="
        let expectedSentinelHex = "11223344556677889900aabbaf59e039fe447c2822a9928414512bf5dc6fa5a6d305d4e87a8a18923da016e4890ef210330a5a08b8875e9d2b5b2e1867108a841104fd"

        let sealedSentinelBase64 = try SyncCrypto.sealSentinel(using: sentinelKey, nonce: sentinelNonce)
        XCTAssertEqual(sealedSentinelBase64, expectedSentinelBase64)
        XCTAssertEqual(SyncHex.encode(try SyncBase64.decodeStrictStandard(sealedSentinelBase64)), expectedSentinelHex)
        try SyncCrypto.verifySentinel(ciphertextBase64: expectedSentinelBase64, using: sentinelKey)
        XCTAssertThrowsError(try SyncCrypto.verifySentinel(ciphertextBase64: expectedSentinelBase64, using: wrongSentinelKey)) { error in
            XCTAssertEqual(error as? SyncCryptoError, .invalidSentinel)
        }

        // 2. Record
        let recordKey = SymmetricKey(data: try SyncHex.decode("173e352fe4eb0f932a533016b505563c5969fc21b29fc73c992ac3add03dea18"))
        let wrongRecordKey = SymmetricKey(data: try SyncHex.decode("e83e352fe4eb0f932a533016b505563c5969fc21b29fc73c992ac3add03dea18"))
        let recordNonce = try AES.GCM.Nonce(data: try SyncHex.decode("a1b2c3d4e5f60718293a4b5c"))
        let recordAAD = try SyncCrypto.recordAAD(
            entityType: .book,
            entityId: "22222222-3333-4444-8555-666666666666",
            changeId: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        )
        XCTAssertEqual(
            String(decoding: recordAAD, as: UTF8.self),
            "liseuse:sync:v1:record:book:22222222-3333-4444-8555-666666666666:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        )
        let recordPlaintext = Data("{\"schemaVersion\":1,\"id\":\"22222222-3333-4444-8555-666666666666\",\"title\":\"Les Misérables\",\"author\":\"Victor Hugo\",\"sha256\":\"97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16\",\"fileSizeBytes\":43,\"format\":\"pdf\",\"pageCount\":1200,\"currentPageIndex\":42,\"currentChapterIndex\":0,\"chapterProgressFraction\":0,\"status\":\"reading\",\"isFavorite\":true,\"shelfIDs\":[\"11111111-2222-4333-8444-555555555555\"],\"addedAt\":\"2027-01-01T10:00:00.000Z\",\"lastOpenedAt\":\"2027-01-01T12:30:00.000Z\",\"hasThumbnail\":true,\"blobId\":\"651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418\",\"thumbnailBlobId\":\"0e357e91a409a3951be470d8d9eaa1063d5bb6dd66e30bbed31c07aa5529bcb1\",\"isIntentionalDuplicate\":false,\"progressRevision\":3,\"progressBaseRevision\":2,\"progressUpdatedAt\":\"2027-01-01T12:30:00.000Z\",\"progressDeviceId\":\"99999999-8888-4777-8666-555555555555\",\"progressDeviceName\":\"iPhone de Robin\",\"metadataUpdatedAt\":\"2027-01-01T10:05:00.000Z\",\"deletedAt\":null,\"mergedIntoBookId\":null}".utf8)
        let expectedRecordBase64 = "obLD1OX2BxgpOktcKDxlN7jmHcXfnsZ8eOd0NG8Ak8uWVgFsvRoxENl94rLSpz/ZYLuFogTQ7ETfgWK1a+lTQIw4oVHO7F8OdqeNWOHvnBdFm+aboiAxvkeBHL0AYr3UAP4PUnSv89yrUjZsl0+r7uicCokFDB5MuAUN1qovvSlj8HIuCnoICC6eW7iolh//8kNXHYZF6rEZpF0wNrKcpc9LXa8/Yv/4CiVyoVN11G2wGKACP8164tBFb19WMQFdod5kJ4MP3dM6Hw9ggaLxulbCvxPewj+ryWZbS4PT4/N55dalT28Gy/vTDijPkwq2Rzm6yYyi8l0wdfnYYwFOBaEsTTF9HMaFRfVh7uDvYrkH9dWcrQRuHaBDd5RN3pE2PIM5Nq7DWLKiGNTlQQozmojeCrVLlc1dbdiFNNWOh5pu7xhr9AO2YkW0w3MP3CU6W25E0p93EO6QCyfkz/zxuIh2yi1Q/O+QejvxJ/SenJ5GJo3avO/HT+hl2AwTTiGPAJhUC3MRKsaUZGb4Ntzz0jdam6DAwA9tUuGEd6441NiWlRhBvRc3e98PHUScPdiwB/ecPPWqJ1naMMv2ml5Rj0GOWqowAjYp/ZWbp6d8Psr6FGxl7kL3kAmcdTsrBVNPiJFhQ31hYjHF64/PNk3QUvrODfEBPuPawGX0UxesH4sZ7H+q2bXxwKuNOIQcMoZ3gkmafFJ60yEsc0ZTdFw+r2gC6jxiswEL37U8zIiPHzitNJeeJxXw7yzLE4ja9W6eXA4nuQN4iTDx4dicqcHcJ2Te4NR93wyiw5sh2prwbTow656xpgXMa/G76z/fnnxXSjsPAhWw9kcvQefZWXPasVeywEGGEYgQsExBaZYwXwxVmHTtESof732G0Goelln98oR98Y5cSgtIceOseNQYxQXR4jftmZr5LxuNMSbRvCNuaCnkL0PSnDw/rQBt8LzP9+6cDrLMrbO12VSvsj/9iBhaID8gJdwIL/huPc0UCi8FfG3HIe1iD6hDAysFhjTe4NTuVehpqkgQ2Br2UNJ3ZbexXKTgtuK/AbSjUTlNXL058sv6YqvhjX86GROyFx/ucrAhG+ZiH6aOdPtUwLO+0IpHxzU4r+wlN7C6IBmo3WB/RG2a5I6jyLgPZ72+xPpS1g96sziDOrJ+fKk5yRIM2kFv1p3C6+T5pGO2XaELWoRK5xU2uJs8iaYTr4bYUuYe1kGXE3kAHD2qM4S/4v+wpuq43tJk7m0gpydm07aNu1AqY0hSnp7FFnKuD2/Ks/AqLomV2wESYIIHXaNLm8t4fXkZzFzFn965aJtOOVwmrqNlcbyB147i"
        let tamperedTagBase64 = "obLD1OX2BxgpOktcKDxlN7jmHcXfnsZ8eOd0NG8Ak8uWVgFsvRoxENl94rLSpz/ZYLuFogTQ7ETfgWK1a+lTQIw4oVHO7F8OdqeNWOHvnBdFm+aboiAxvkeBHL0AYr3UAP4PUnSv89yrUjZsl0+r7uicCokFDB5MuAUN1qovvSlj8HIuCnoICC6eW7iolh//8kNXHYZF6rEZpF0wNrKcpc9LXa8/Yv/4CiVyoVN11G2wGKACP8164tBFb19WMQFdod5kJ4MP3dM6Hw9ggaLxulbCvxPewj+ryWZbS4PT4/N55dalT28Gy/vTDijPkwq2Rzm6yYyi8l0wdfnYYwFOBaEsTTF9HMaFRfVh7uDvYrkH9dWcrQRuHaBDd5RN3pE2PIM5Nq7DWLKiGNTlQQozmojeCrVLlc1dbdiFNNWOh5pu7xhr9AO2YkW0w3MP3CU6W25E0p93EO6QCyfkz/zxuIh2yi1Q/O+QejvxJ/SenJ5GJo3avO/HT+hl2AwTTiGPAJhUC3MRKsaUZGb4Ntzz0jdam6DAwA9tUuGEd6441NiWlRhBvRc3e98PHUScPdiwB/ecPPWqJ1naMMv2ml5Rj0GOWqowAjYp/ZWbp6d8Psr6FGxl7kL3kAmcdTsrBVNPiJFhQ31hYjHF64/PNk3QUvrODfEBPuPawGX0UxesH4sZ7H+q2bXxwKuNOIQcMoZ3gkmafFJ60yEsc0ZTdFw+r2gC6jxiswEL37U8zIiPHzitNJeeJxXw7yzLE4ja9W6eXA4nuQN4iTDx4dicqcHcJ2Te4NR93wyiw5sh2prwbTow656xpgXMa/G76z/fnnxXSjsPAhWw9kcvQefZWXPasVeywEGGEYgQsExBaZYwXwxVmHTtESof732G0Goelln98oR98Y5cSgtIceOseNQYxQXR4jftmZr5LxuNMSbRvCNuaCnkL0PSnDw/rQBt8LzP9+6cDrLMrbO12VSvsj/9iBhaID8gJdwIL/huPc0UCi8FfG3HIe1iD6hDAysFhjTe4NTuVehpqkgQ2Br2UNJ3ZbexXKTgtuK/AbSjUTlNXL058sv6YqvhjX86GROyFx/ucrAhG+ZiH6aOdPtUwLO+0IpHxzU4r+wlN7C6IBmo3WB/RG2a5I6jyLgPZ72+xPpS1g96sziDOrJ+fKk5yRIM2kFv1p3C6+T5pGO2XaELWoRK5xU2uJs8iaYTr4bYUuYe1kGXE3kAHD2qM4S/4v+wpuq43tJk7m0gpydm07aNu1AqY0hSnp7FFnKuD2/Ks/AqLomV2wESYIIHXaNLm8t4fXkZzFzFn965aJtOOVwmrqNlcbyB147j"
        let tamperedRecordAAD = Data("liseuse:sync:v1:record:book:22222222-3333-4444-8555-666666666666:aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeef".utf8)

        let sealedRecord = try SyncCrypto.seal(recordPlaintext, using: recordKey, aad: recordAAD, nonce: recordNonce)
        XCTAssertEqual(sealedRecord.base64EncodedString(), expectedRecordBase64)

        let openedRecordData = try SyncCrypto.open(sealedRecord, using: recordKey, aad: recordAAD)
        XCTAssertEqual(openedRecordData, recordPlaintext)
        let decodedRecord = try SyncJSONCoding.makeDecoder().decode(BookSyncRecord.self, from: openedRecordData)
        XCTAssertEqual(decodedRecord.title, "Les Misérables")
        XCTAssertEqual(decodedRecord.id, "22222222-3333-4444-8555-666666666666")
        XCTAssertEqual(decodedRecord.currentPageIndex, 42)
        XCTAssertNil(decodedRecord.deletedAt)

        XCTAssertThrowsError(try SyncCrypto.open(sealedRecord, using: wrongRecordKey, aad: recordAAD))
        XCTAssertThrowsError(try SyncCrypto.open(sealedRecord, using: recordKey, aad: tamperedRecordAAD))
        XCTAssertThrowsError(try SyncCrypto.open(try SyncBase64.decodeStrictStandard(tamperedTagBase64), using: recordKey, aad: recordAAD))

        // 3. Blob
        let blobKey = SymmetricKey(data: try SyncHex.decode("646ebb55b94379060dd5b5695dc6f27f9de8c34f214186267664583923dc4ea7"))
        let wrongBlobKey = SymmetricKey(data: try SyncHex.decode("9b6ebb55b94379060dd5b5695dc6f27f9de8c34f214186267664583923dc4ea7"))
        let blobNonce = try AES.GCM.Nonce(data: try SyncHex.decode("0f1e2d3c4b5a69788796a5b4"))
        let blobId = "651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418"
        let blobAAD = try SyncCrypto.blobAAD(blobId: blobId)
        let tamperedBlobAAD = Data("liseuse:sync:v1:blob:0000000000000000000000000000000000000000000000000000000000000000".utf8)
        let blobPlaintext = Data("%PDF-1.4\n%Liseuse-E2EE-Golden-Vector\n%%EOF\n".utf8)
        XCTAssertEqual(SyncHex.sha256Hex(of: blobPlaintext), "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16")

        let sealedBlob = try SyncCrypto.seal(blobPlaintext, using: blobKey, aad: blobAAD, nonce: blobNonce)
        XCTAssertEqual(
            SyncHex.encode(sealedBlob),
            "0f1e2d3c4b5a69788796a5b40e30648472b03db915fc67c2c237454fb6c285c1a9f201eb3155c1d9dc68abbebb294c9d2cd69600fabcdad55299d191f5875f28a55d2c9c751b95"
        )
        XCTAssertEqual(
            sealedBlob.base64EncodedString(),
            "Dx4tPEtaaXiHlqW0DjBkhHKwPbkV/GfCwjdFT7bChcGp8gHrMVXB2dxoq767KUydLNaWAPq82tVSmdGR9YdfKKVdLJx1G5U="
        )
        XCTAssertEqual(
            SyncHex.sha256Hex(of: sealedBlob),
            "7928a66fae656611fd9b2fa9ef83bad094fe0cedf0b73132a717f2d258c6da79"
        )
        XCTAssertEqual(try SyncCrypto.open(sealedBlob, using: blobKey, aad: blobAAD), blobPlaintext)
        XCTAssertThrowsError(try SyncCrypto.open(sealedBlob, using: wrongBlobKey, aad: blobAAD))
        XCTAssertThrowsError(try SyncCrypto.open(sealedBlob, using: blobKey, aad: tamperedBlobAAD))
    }

    func testGoldenPairingURIEncodeDecodeAndAllInvalidURIsRejected() throws {
        let expectedBundle = SyncPairingBundle(
            v: 1,
            serverUrl: "https://sync.liseuse.example",
            accessToken: "tok_test_9b4e1a8f3c2d7056a1e4f8c9b2d30714",
            syncSecretKey: "liseuse-v1-test-secret-key-9f3a7c2e1b8d4065"
        )
        let expectedURI = "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMubGlzZXVzZS5leGFtcGxlIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"

        let encoded = try SyncCrypto.encodePairingURI(expectedBundle)
        XCTAssertEqual(encoded, expectedURI)

        let decoded = try SyncCrypto.decodePairingURI(expectedURI)
        XCTAssertEqual(decoded, expectedBundle)

        let invalidURIs: [(String, String)] = [
            ("plaintext_http_rejected", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwOi8vc3luYy5saXNldXNlLmV4YW1wbGUiLCJhY2Nlc3NUb2tlbiI6InRva190ZXN0XzliNGUxYThmM2MyZDcwNTZhMWU0ZjhjOWIyZDMwNzE0Iiwic3luY1NlY3JldEtleSI6Imxpc2V1c2UtdjEtdGVzdC1zZWNyZXQta2V5LTlmM2E3YzJlMWI4ZDQwNjUifQ"),
            ("wrong_scheme", "https://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMubGlzZXVzZS5leGFtcGxlIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"),
            ("unsupported_version", "liseuse-sync://pair?v=2&payload=eyJ2IjoyLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMubGlzZXVzZS5leGFtcGxlIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"),
            ("embedded_userinfo_rejected", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3VzZXI6cGFzc0BzeW5jLmxpc2V1c2UuZXhhbXBsZSIsImFjY2Vzc1Rva2VuIjoidG9rX3Rlc3RfOWI0ZTFhOGYzYzJkNzA1NmExZTRmOGM5YjJkMzA3MTQiLCJzeW5jU2VjcmV0S2V5IjoibGlzZXVzZS12MS10ZXN0LXNlY3JldC1rZXktOWYzYTdjMmUxYjhkNDA2NSJ9"),
            ("missing_secret_key", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMubGlzZXVzZS5leGFtcGxlIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCJ9"),
            ("empty_userinfo_at_rejected", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL0BzeW5jLmV4YW1wbGUuY29tIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"),
            ("empty_query_question_mark_rejected", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMuZXhhbXBsZS5jb20_IiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"),
            ("empty_fragment_hash_rejected", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMuZXhhbXBsZS5jb20jIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNCIsInN5bmNTZWNyZXRLZXkiOiJsaXNldXNlLXYxLXRlc3Qtc2VjcmV0LWtleS05ZjNhN2MyZTFiOGQ0MDY1In0"),
            ("impossible_base64url_length_mod4_eq_1", "liseuse-sync://pair?v=1&payload=eyJ2IjoxLCJzZXJ2ZXJVcmwiOiJodHRwczovL3N5bmMubGlzZXVzZS5leGFtcGxlIiwiYWNjZXNzVG9rZW4iOiJ0b2tfdGVzdF85YjRlMWE4ZjNjMmQ3MDU2YTFlNGY4YzliMmQzMDcxNDQiLCJzeW5jU2VjcmV0S2V5IjoibGlzZXVzZS12MS10ZXN0LXNlY3JldC1rZXktOWYzYTdjMmUxYjhkNDA2NSJ9A")
        ]

        for (reason, uri) in invalidURIs {
            XCTAssertThrowsError(try SyncCrypto.decodePairingURI(uri), "Expected rejection for \(reason)")
        }
    }

    func testSyncServerURLValidatorAndDateCodecAndKeychainSeparation() throws {
        // Split-DNS & trailing slash normalization
        XCTAssertEqual(try SyncServerURLValidator.validate("https://SYNC.LOCAL.LAN:8443/v1-sync///"), "https://sync.local.lan:8443/v1-sync")
        XCTAssertEqual(try SyncServerURLValidator.validate("https://192.168.1.50/"), "https://192.168.1.50")
        XCTAssertThrowsError(try SyncServerURLValidator.validate("http://sync.example.com"))
        XCTAssertThrowsError(try SyncServerURLValidator.validate("https://@sync.example.com"))
        XCTAssertThrowsError(try SyncServerURLValidator.validate("https://sync.example.com?"))
        XCTAssertThrowsError(try SyncServerURLValidator.validate("https://sync.example.com#"))

        // ISO-8601 dual decoding & canonical millisecond formatting
        let withMillis = try XCTUnwrap(SyncDateCodec.parse("2027-01-01T12:30:45.123Z"))
        let withoutMillis = try XCTUnwrap(SyncDateCodec.parse("2027-01-01T12:30:45Z"))
        let withMicros = try XCTUnwrap(SyncDateCodec.parse("2027-01-01T12:30:45.123456Z"))
        XCTAssertEqual(SyncDateCodec.format(withMillis), "2027-01-01T12:30:45.123Z")
        XCTAssertEqual(SyncDateCodec.format(withoutMillis), "2027-01-01T12:30:45.000Z")
        XCTAssertEqual(SyncDateCodec.millisecondsSinceEpoch(withMicros), SyncDateCodec.millisecondsSinceEpoch(withMillis))

        // Omitted optional keys vs explicit null
        let omittedJSON = Data("{\"schemaVersion\":1,\"id\":\"22222222-3333-4444-8555-666666666666\",\"title\":\"Test\",\"sha256\":\"97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16\",\"fileSizeBytes\":10,\"format\":\"pdf\",\"pageCount\":5,\"currentPageIndex\":0,\"currentChapterIndex\":0,\"chapterProgressFraction\":0,\"status\":\"toRead\",\"isFavorite\":false,\"shelfIDs\":[],\"addedAt\":\"2027-01-01T10:00:00.000Z\",\"hasThumbnail\":false,\"blobId\":\"651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418\",\"isIntentionalDuplicate\":false,\"progressRevision\":0,\"progressBaseRevision\":0,\"progressUpdatedAt\":\"2027-01-01T10:00:00.000Z\",\"progressDeviceId\":\"99999999-8888-4777-8666-555555555555\",\"progressDeviceName\":\"PC\",\"metadataUpdatedAt\":\"2027-01-01T10:00:00.000Z\"}".utf8)
        let decodedOmitted = try SyncJSONCoding.makeDecoder().decode(BookSyncRecord.self, from: omittedJSON)
        XCTAssertNil(decodedOmitted.author)
        XCTAssertNil(decodedOmitted.lastOpenedAt)
        XCTAssertNil(decodedOmitted.thumbnailBlobId)
        XCTAssertNil(decodedOmitted.deletedAt)
        XCTAssertNil(decodedOmitted.mergedIntoBookId)

        // Separate Keychain service from LiseuseVault
        let syncKC = KeychainSyncCredentialsStore()
        let vaultKC = KeychainMasterKeyStore()
        XCTAssertEqual(syncKC.service, "com.galactl.liseuse.sync")
        XCTAssertNotEqual(syncKC.service, vaultKC.service)
        let query = syncKC.baseQuery()
        XCTAssertEqual((query[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue, false)
    }

    // MARK: - 2. SyncMergeEngine Unit Tests

    private func makeFastTestKeys() throws -> SyncDerivedKeys {
        let salt = try SyncHex.decode("00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f")
        let master = try SyncHex.decode("0e897715c951f6af9361e27987cc860510db1f068388acb35078daea749bb08e")
        return try SyncCrypto.deriveSubkeys(masterKeyData: master, salt: salt)
    }

    private func sealChangeLogItem<T: Encodable>(
        seq: Int64,
        changeId: String = UUID().uuidString.lowercased(),
        deviceId: String,
        entityType: SyncEntityType,
        entityId: String,
        record: T,
        keys: SyncDerivedKeys
    ) throws -> SyncChangeLogItem {
        let payload = try SyncJSONCoding.makeEncoder().encode(record)
        let aad = try SyncCrypto.recordAAD(
            entityType: entityType,
            entityId: entityId.lowercased(),
            changeId: changeId.lowercased()
        )
        let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)
        return SyncChangeLogItem(
            seq: seq,
            changeId: changeId.lowercased(),
            deviceId: deviceId.lowercased(),
            entityType: entityType,
            entityId: entityId.lowercased(),
            ciphertextBase64: sealed.base64EncodedString(),
            createdAt: Date()
        )
    }

    func testOfflineSameSHA256CanonicalMergeAndRemapping() throws {
        let keys = try makeFastTestKeys()
        let sharedSHA = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"
        let blobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: sharedSHA, blobIdKey: keys.blobIdKey)

        let localShelfID = UUID()
        let remoteShelfID = UUID()
        let earlierDate = Date(timeIntervalSince1970: 1_700_000_000)
        let laterDate = Date(timeIntervalSince1970: 1_700_001_000)

        // Local book added LATER -> should lose to remote book added EARLIER
        let localBookID = UUID()
        let remoteBookID = UUID()

        let localBook = Book(
            id: localBookID,
            title: "Roman Local",
            author: "Auteur",
            sha256: sharedSHA,
            fileSizeBytes: 500,
            format: .pdf,
            pageCount: 100,
            currentPageIndex: 12,
            status: .reading,
            isFavorite: true,
            shelfIDs: [localShelfID],
            addedAt: laterDate,
            lastOpenedAt: laterDate,
            hasThumbnail: false,
            preferredTheme: .sepia,
            autoCropMargins: true,
            prefersReflowMode: true
        )
        let localBookmark = Bookmark(bookID: localBookID, pageIndex: 12, excerpt: "Passage", createdAt: laterDate)
        let localSession = ReadingSession(
            bookID: localBookID,
            startedAt: laterDate,
            endedAt: laterDate.addingTimeInterval(600),
            activeDurationSeconds: 600
        )

        let catalog = LibraryCatalog(
            books: [localBook],
            shelves: [Shelf(id: localShelfID, name: "Favoris")],
            bookmarks: [localBookmark],
            readingSessions: [localSession]
        )

        var syncState = SyncStateSnapshot.empty
        SyncMergeEngine.seedTrackingForExistingCatalog(
            catalog,
            syncState: &syncState,
            deviceId: "11111111-1111-4111-8111-111111111111",
            deviceName: "iPhone",
            now: laterDate
        )

        let remoteRecord = BookSyncRecord(
            id: remoteBookID.uuidString.lowercased(),
            title: "Roman Distant",
            author: "Auteur",
            sha256: sharedSHA,
            fileSizeBytes: 500,
            format: .pdf,
            pageCount: 100,
            currentPageIndex: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .toRead,
            isFavorite: false,
            shelfIDs: [remoteShelfID.uuidString.lowercased()],
            addedAt: earlierDate,
            lastOpenedAt: earlierDate,
            hasThumbnail: false,
            blobId: blobId,
            thumbnailBlobId: nil,
            isIntentionalDuplicate: false,
            progressRevision: 1,
            progressBaseRevision: 0,
            progressUpdatedAt: earlierDate,
            progressDeviceId: "22222222-2222-4222-8222-222222222222",
            progressDeviceName: "PC Windows",
            metadataUpdatedAt: earlierDate
        )

        let item = try sealChangeLogItem(
            seq: 1,
            deviceId: "22222222-2222-4222-8222-222222222222",
            entityType: .book,
            entityId: remoteRecord.id,
            record: remoteRecord,
            keys: keys
        )

        let result = SyncMergeEngine.applyPulledChanges(
            items: [item],
            catalog: catalog,
            syncState: syncState,
            keys: keys,
            localDeviceId: "11111111-1111-4111-8111-111111111111",
            localDeviceName: "iPhone",
            hasLocalBookFile: { id, _ in id == localBookID },
            now: laterDate.addingTimeInterval(60)
        )

        // Canonical winner is remoteBookID (earlier addedAt)
        XCTAssertEqual(result.catalog.books.count, 1)
        let winner = try XCTUnwrap(result.catalog.books.first)
        XCTAssertEqual(winner.id, remoteBookID)
        XCTAssertTrue(winner.isFavorite)
        XCTAssertEqual(Set(winner.shelfIDs), Set([localShelfID, remoteShelfID]))
        // Non-trivial local progress adopted over trivial remote progress
        XCTAssertEqual(winner.currentPageIndex, 12)
        XCTAssertEqual(winner.status, .reading)
        // Local-only comfort preferences preserved!
        XCTAssertEqual(winner.preferredTheme, .sepia)
        XCTAssertTrue(winner.autoCropMargins)
        XCTAssertTrue(winner.prefersReflowMode)

        // Bookmark & ReadingSession remapped to winnerID with immutable timing preserved
        XCTAssertEqual(result.catalog.bookmarks.first?.bookID, remoteBookID)
        XCTAssertEqual(result.catalog.readingSessions.first?.bookID, remoteBookID)
        XCTAssertEqual(result.catalog.readingSessions.first?.activeDurationSeconds, 600)
        XCTAssertEqual(result.remappedLocalBookFiles.first?.loserID, localBookID)
        XCTAssertEqual(result.remappedLocalBookFiles.first?.winnerID, remoteBookID)

        // Atomic push batch emits canonical winner (blobRefsAdd) BEFORE tombstoned loser (blobRefsRemove)
        let pushPlan = try SyncMergeEngine.buildPendingPushBatch(
            catalog: result.catalog,
            syncState: result.syncState,
            keys: keys,
            deviceId: "11111111-1111-4111-8111-111111111111",
            deviceName: "iPhone",
            thumbnailSHA256Provider: { _ in nil },
            hasLocalBookFile: { _, _ in true }
        )

        let winnerIndex = try XCTUnwrap(pushPlan.uploadItems.firstIndex { $0.entityId == remoteBookID.uuidString.lowercased() })
        let loserIndex = try XCTUnwrap(pushPlan.uploadItems.firstIndex { $0.entityId == localBookID.uuidString.lowercased() })
        XCTAssertLessThan(winnerIndex, loserIndex)
        XCTAssertEqual(pushPlan.uploadItems[winnerIndex].blobRefsAdd, [blobId])
        XCTAssertEqual(pushPlan.uploadItems[loserIndex].blobRefsRemove, [blobId])
    }

    func testCausalDescentForwardBackwardJumpAndRevenirRevisionBump() throws {
        let keys = try makeFastTestKeys()
        let bookID = UUID()
        let sha = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"
        let blobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: sha, blobIdKey: keys.blobIdKey)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let localBook = Book(
            id: bookID,
            title: "Essai",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 200,
            currentPageIndex: 120,
            status: .reading,
            addedAt: t0,
            preferredTheme: .nuit
        )
        var syncState = SyncStateSnapshot.empty
        let bookKey = bookID.uuidString.lowercased()
        syncState.bookTracking[bookKey] = BookSyncTrackingState(
            progressRevision: 2,
            progressBaseRevision: 1,
            lastSyncedProgressRevision: 2,
            hasLocalUnsyncedProgress: false,
            progressUpdatedAt: t0,
            progressDeviceId: "11111111-1111-4111-8111-111111111111",
            progressDeviceName: "iPhone",
            metadataUpdatedAt: t0,
            metadataChangeId: nil,
            isIntentionalDuplicate: false,
            hasLocalUnsyncedMetadata: false,
            blobId: blobId,
            thumbnailBlobId: nil,
            pendingChangeId: nil
        )

        // Intentional backward jump on Windows: page 120 -> page 10 (rev 3, base 2)
        let remoteBackward = BookSyncRecord(
            id: bookKey,
            title: "Essai",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 200,
            currentPageIndex: 10,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .paused,
            isFavorite: false,
            shelfIDs: [],
            addedAt: t0,
            hasThumbnail: false,
            blobId: blobId,
            progressRevision: 3,
            progressBaseRevision: 2,
            progressUpdatedAt: t0.addingTimeInterval(60),
            progressDeviceId: "22222222-2222-4222-8222-222222222222",
            progressDeviceName: "PC Windows",
            metadataUpdatedAt: t0
        )

        let item = try sealChangeLogItem(
            seq: 5,
            deviceId: "22222222-2222-4222-8222-222222222222",
            entityType: .book,
            entityId: bookKey,
            record: remoteBackward,
            keys: keys
        )

        var merged = SyncMergeEngine.applyPulledChanges(
            items: [item],
            catalog: LibraryCatalog(books: [localBook]),
            syncState: syncState,
            keys: keys,
            localDeviceId: "11111111-1111-4111-8111-111111111111",
            localDeviceName: "iPhone",
            hasLocalBookFile: { _, _ in true },
            now: t0.addingTimeInterval(120)
        )

        XCTAssertEqual(merged.catalog.books.first?.currentPageIndex, 10)
        XCTAssertEqual(merged.catalog.books.first?.status, .paused)
        // Local theme untouched
        XCTAssertEqual(merged.catalog.books.first?.preferredTheme, .nuit)

        let pendingRevert = try XCTUnwrap(merged.syncState.pendingRemoteJumpReverts[bookKey])
        XCTAssertEqual(pendingRevert.previousPageIndex, 120)
        XCTAssertEqual(pendingRevert.previousStatus, .reading)
        XCTAssertEqual(pendingRevert.remoteDeviceName, "PC Windows")
        XCTAssertEqual(pendingRevert.appliedRemoteRevision, 3)

        // Clicking "Revenir" restores page 120 + .reading and bumps revision to 4 with base 3
        let reverted = SyncMergeEngine.applyRevertRemoteJump(
            bookID: bookID,
            catalog: &merged.catalog,
            syncState: &merged.syncState,
            deviceId: "11111111-1111-4111-8111-111111111111",
            deviceName: "iPhone",
            now: t0.addingTimeInterval(180)
        )
        XCTAssertEqual(reverted?.currentPageIndex, 120)
        XCTAssertEqual(reverted?.status, .reading)
        XCTAssertNil(merged.syncState.pendingRemoteJumpReverts[bookKey])
        XCTAssertEqual(merged.syncState.bookTracking[bookKey]?.progressBaseRevision, 3)
        XCTAssertEqual(merged.syncState.bookTracking[bookKey]?.progressRevision, 4)
        XCTAssertEqual(merged.syncState.bookTracking[bookKey]?.hasLocalUnsyncedProgress, true)
    }

    func testPrePushAndPostPushConcurrentDivergenceConflictAndResolution() throws {
        let keys = try makeFastTestKeys()
        let bookID = UUID()
        let bookKey = bookID.uuidString.lowercased()
        let sha = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"
        let blobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: sha, blobIdKey: keys.blobIdKey)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Scenario A: Pre-push local divergence (local has unsynced edit to page 45, remote advanced to finished)
        let localBook = Book(
            id: bookID,
            title: "Divergence",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 100,
            currentPageIndex: 45,
            status: .reading,
            addedAt: t0
        )
        var syncState = SyncStateSnapshot.empty
        syncState.bookTracking[bookKey] = BookSyncTrackingState(
            progressRevision: 2,
            progressBaseRevision: 1,
            lastSyncedProgressRevision: 1,
            hasLocalUnsyncedProgress: true,
            progressUpdatedAt: t0.addingTimeInterval(30),
            progressDeviceId: "11111111-1111-4111-8111-111111111111",
            progressDeviceName: "iPhone",
            metadataUpdatedAt: t0,
            metadataChangeId: nil,
            isIntentionalDuplicate: false,
            hasLocalUnsyncedMetadata: false,
            blobId: blobId,
            thumbnailBlobId: nil,
            pendingChangeId: nil
        )

        let remoteFinished = BookSyncRecord(
            id: bookKey,
            title: "Divergence",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 100,
            currentPageIndex: 99,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .finished,
            isFavorite: false,
            shelfIDs: [],
            addedAt: t0,
            hasThumbnail: false,
            blobId: blobId,
            progressRevision: 2,
            progressBaseRevision: 1,
            progressUpdatedAt: t0.addingTimeInterval(45),
            progressDeviceId: "22222222-2222-4222-8222-222222222222",
            progressDeviceName: "Windows",
            metadataUpdatedAt: t0
        )

        let item = try sealChangeLogItem(
            seq: 2,
            deviceId: "22222222-2222-4222-8222-222222222222",
            entityType: .book,
            entityId: bookKey,
            record: remoteFinished,
            keys: keys
        )

        var merged = SyncMergeEngine.applyPulledChanges(
            items: [item],
            catalog: LibraryCatalog(books: [localBook]),
            syncState: syncState,
            keys: keys,
            localDeviceId: "11111111-1111-4111-8111-111111111111",
            localDeviceName: "iPhone",
            hasLocalBookFile: { _, _ in true }
        )

        // Local position NOT overwritten; conflict recorded
        XCTAssertEqual(merged.catalog.books.first?.currentPageIndex, 45)
        let conflict = try XCTUnwrap(merged.syncState.readingConflicts[bookKey])
        XCTAssertEqual(conflict.local.currentPageIndex, 45)
        XCTAssertEqual(conflict.remote.status, .finished)

        // Resolve choosing remote -> sets progressBaseRevision = max(2, 2) = 2, progressRevision = 3
        let resolved = SyncMergeEngine.resolveProgressConflict(
            bookID: bookID,
            chooseRemote: true,
            catalog: &merged.catalog,
            syncState: &merged.syncState,
            deviceId: "11111111-1111-4111-8111-111111111111",
            deviceName: "iPhone",
            now: t0.addingTimeInterval(100)
        )
        XCTAssertEqual(resolved?.status, .finished)
        XCTAssertEqual(resolved?.currentPageIndex, 99)
        XCTAssertNil(merged.syncState.readingConflicts[bookKey])
        XCTAssertEqual(merged.syncState.bookTracking[bookKey]?.progressBaseRevision, 2)
        XCTAssertEqual(merged.syncState.bookTracking[bookKey]?.progressRevision, 3)

        // Scenario B: Post-push concurrent race (`!hasLocalUnsyncedProgress`, both pushed from base 1)
        var postPushState = SyncStateSnapshot.empty
        postPushState.bookTracking[bookKey] = BookSyncTrackingState(
            progressRevision: 2,
            progressBaseRevision: 1,
            lastSyncedProgressRevision: 2,
            hasLocalUnsyncedProgress: false,
            progressUpdatedAt: t0.addingTimeInterval(30),
            progressDeviceId: "11111111-1111-4111-8111-111111111111",
            progressDeviceName: "iPhone",
            metadataUpdatedAt: t0,
            metadataChangeId: nil,
            isIntentionalDuplicate: false,
            hasLocalUnsyncedMetadata: false,
            blobId: blobId,
            thumbnailBlobId: nil,
            pendingChangeId: nil
        )
        let postPushMerged = SyncMergeEngine.applyPulledChanges(
            items: [item],
            catalog: LibraryCatalog(books: [localBook]),
            syncState: postPushState,
            keys: keys,
            localDeviceId: "11111111-1111-4111-8111-111111111111",
            localDeviceName: "iPhone",
            hasLocalBookFile: { _, _ in true }
        )
        XCTAssertNotNil(postPushMerged.syncState.readingConflicts[bookKey])
    }

    func testPersistentTombstonesPreventZombieResurrectionAndRejectEntityIDMismatch() throws {
        let keys = try makeFastTestKeys()
        let bookID = UUID()
        let bookKey = bookID.uuidString.lowercased()
        let sha = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"
        let blobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: sha, blobIdKey: keys.blobIdKey)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        let tombstoneRecord = BookSyncRecord(
            id: bookKey,
            title: "Supprimé",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 10,
            currentPageIndex: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .toRead,
            isFavorite: false,
            shelfIDs: [],
            addedAt: t0,
            hasThumbnail: false,
            blobId: blobId,
            progressRevision: 2,
            progressBaseRevision: 1,
            progressUpdatedAt: t0.addingTimeInterval(20),
            progressDeviceId: "22222222-2222-4222-8222-222222222222",
            progressDeviceName: "Windows",
            metadataUpdatedAt: t0.addingTimeInterval(20),
            deletedAt: t0.addingTimeInterval(20)
        )
        let delayedNonTombstone = BookSyncRecord(
            id: bookKey,
            title: "Zombie",
            sha256: sha,
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 10,
            currentPageIndex: 5,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .reading,
            isFavorite: false,
            shelfIDs: [],
            addedAt: t0,
            hasThumbnail: false,
            blobId: blobId,
            progressRevision: 3,
            progressBaseRevision: 2,
            progressUpdatedAt: t0.addingTimeInterval(60),
            progressDeviceId: "22222222-2222-4222-8222-222222222222",
            progressDeviceName: "Windows",
            metadataUpdatedAt: t0.addingTimeInterval(60),
            deletedAt: nil
        )

        // Also forge a record where outer envelope entityId != inner record.id
        let mismatchedOuterID = UUID().uuidString.lowercased()
        let mismatchedItem = try sealChangeLogItem(
            seq: 3,
            deviceId: "22222222-2222-4222-8222-222222222222",
            entityType: .book,
            entityId: mismatchedOuterID,
            record: delayedNonTombstone,
            keys: keys
        )

        let item1 = try sealChangeLogItem(seq: 1, deviceId: "22222222-2222-4222-8222-222222222222", entityType: .book, entityId: bookKey, record: tombstoneRecord, keys: keys)
        let item2 = try sealChangeLogItem(seq: 2, deviceId: "22222222-2222-4222-8222-222222222222", entityType: .book, entityId: bookKey, record: delayedNonTombstone, keys: keys)

        let session = ReadingSession(bookID: bookID, startedAt: t0, endedAt: t0.addingTimeInterval(300), activeDurationSeconds: 300)
        let result = SyncMergeEngine.applyPulledChanges(
            items: [item1, item2, mismatchedItem],
            catalog: LibraryCatalog(books: [], readingSessions: [session]),
            syncState: .empty,
            keys: keys,
            localDeviceId: "11111111-1111-4111-8111-111111111111",
            localDeviceName: "iPhone",
            hasLocalBookFile: { _, _ in false }
        )

        XCTAssertTrue(result.catalog.books.isEmpty, "Tombstoned book must never resurrect")
        XCTAssertEqual(result.catalog.readingSessions.count, 1, "ReadingSession must survive global deletion")
        XCTAssertEqual(result.rejectedCount, 1, "Mismatched inner record.id != envelope.entityId must be rejected")
    }

    // MARK: - 3. SyncStore End-to-End Integration Tests (Migration, Eviction, 409 Retry, Wrong Key)

    @MainActor
    func testZeroLossMigrationEvictionDeletePreservingSessionsAnd409Retry() async throws {
        let vaultDir = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        let stateFile = tempRootDirectory.appendingPathComponent("sync-state.json")
        let vaultKeyStore = InMemoryVaultKeyStore()
        let defaultsSuite = "liseuse.sync.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        let libraryStore = LibraryStore(
            vaultFactory: { try EncryptedVault(rootDirectory: vaultDir, keyStore: vaultKeyStore) },
            vaultResetter: { try EncryptedVault.resetVault(at: vaultDir, keyStore: vaultKeyStore) },
            userDefaults: defaults
        )

        // Pre-populate existing iOS vault before enabling sync
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 4, title: "Livre Existant", author: "Auteur")
        let importedBook = try XCTUnwrap(libraryStore.importData(pdfData, fileExtension: "pdf", suggestedTitle: "Livre Existant"))
        let shelf = try XCTUnwrap(libraryStore.createShelf(name: "Classiques"))
        libraryStore.setShelves([shelf.id], forBook: importedBook.id)
        _ = libraryStore.togglePDFBookmark(bookID: importedBook.id, pageIndex: 2, excerpt: "Extrait")
        let session = try XCTUnwrap(
            libraryStore.recordReadingSession(
                bookID: importedBook.id,
                startedAt: Date().addingTimeInterval(-600),
                endedAt: Date(),
                activeDurationSeconds: 600
            )
        )
        // Set local-only comfort preference
        libraryStore.savePDFReadingState(
            bookID: importedBook.id,
            currentPageIndex: 2,
            preferredTheme: .sepia,
            autoCropMargins: true,
            didAdvancePosition: true
        )
        libraryStore.flushPendingReadingStateSaves()

        let transport = MockSyncTransport()
        let credsStore = InMemorySyncCredentialsStore()
        let syncStore = SyncStore(
            libraryStore: libraryStore,
            credentialsStore: credsStore,
            transport: transport,
            stateFileURL: stateFile,
            deviceName: "iPhone de Test",
            allowFastKDFForTesting: true,
            testKDFIterations: 1000
        )

        // Enable sync -> zero-loss migration uploads existing book, shelf, bookmark, session
        try await syncStore.setupNewVaultOrConnect(
            serverUrl: "https://sync.example.com/",
            accessToken: "tok_secret_123",
            syncSecretKey: "my-secret-passphrase"
        )

        XCTAssertTrue(syncStore.isConfigured)
        XCTAssertEqual(syncStore.serverUrl, "https://sync.example.com")
        XCTAssertEqual(libraryStore.books.count, 1)
        XCTAssertGreaterThanOrEqual(transport.changes.count, 4) // book + shelf + bookmark + session
        XCTAssertGreaterThanOrEqual(transport.putBlobCount, 1)

        // Verify wrong-key sentinel rejection on a second device without mutating its local data
        let secondVaultDir = tempRootDirectory.appendingPathComponent("vault2", isDirectory: true)
        let secondLibrary = LibraryStore(
            vaultFactory: { try EncryptedVault(rootDirectory: secondVaultDir, keyStore: InMemoryVaultKeyStore()) },
            vaultResetter: { try EncryptedVault.resetVault(at: secondVaultDir, keyStore: InMemoryVaultKeyStore()) },
            userDefaults: defaults
        )
        let secondSync = SyncStore(
            libraryStore: secondLibrary,
            credentialsStore: InMemorySyncCredentialsStore(),
            transport: transport,
            stateFileURL: tempRootDirectory.appendingPathComponent("sync-state-2.json"),
            deviceName: "iPad de Test",
            allowFastKDFForTesting: true,
            testKDFIterations: 1000
        )
        do {
            try await secondSync.setupNewVaultOrConnect(
                serverUrl: "https://sync.example.com",
                accessToken: "tok_secret_123",
                syncSecretKey: "wrong-passphrase"
            )
            XCTFail("Expected wrong secret key to be rejected by sentinel check")
        } catch let error as SyncCryptoError {
            XCTAssertEqual(error, .invalidSentinel)
        }
        XCTAssertFalse(secondSync.isConfigured)
        XCTAssertTrue(secondLibrary.books.isEmpty)

        // Test local eviction: removes .enc, keeps catalog + thumbnail, skips auto-download on sync
        syncStore.evictBookLocally(id: importedBook.id)
        XCTAssertTrue(libraryStore.isBookEvicted(importedBook.id))
        XCTAssertEqual(libraryStore.books.count, 1)
        XCTAssertFalse(try XCTUnwrap(libraryStore.sharedVault).hasLocalBookFile(bookID: importedBook.id, format: .pdf))

        await syncStore.syncNow()
        XCTAssertFalse(
            try XCTUnwrap(libraryStore.sharedVault).hasLocalBookFile(bookID: importedBook.id, format: .pdf),
            "Evicted book must NOT auto-download during background sync"
        )

        // On-demand download restores .enc and clears evictedBookIDs
        try await syncStore.downloadEvictedBookOnDemand(importedBook)
        XCTAssertFalse(libraryStore.isBookEvicted(importedBook.id))
        XCTAssertTrue(try XCTUnwrap(libraryStore.sharedVault).hasLocalBookFile(bookID: importedBook.id, format: .pdf))

        // Test 409 missing_blob upload-and-retry on POST /v1/changes with same changeId
        let pdfData2 = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Retry 409", author: "Auteur 2")
        let book2 = try XCTUnwrap(libraryStore.importData(pdfData2, fileExtension: "pdf", suggestedTitle: "Livre Retry 409"))
        let vaultResp = try XCTUnwrap(transport.vault)
        let salt = try SyncBase64.decodeStrictStandard(vaultResp.vaultSaltBase64)
        let master = try SyncCrypto.deriveMasterKeyInternal(secretKey: "my-secret-passphrase", salt: salt, iterations: 1000)
        let keys = try SyncCrypto.deriveSubkeys(masterKeyData: master, salt: salt)
        let book2BlobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: book2.sha256, blobIdKey: keys.blobIdKey)
        transport.simulatedMissingBlobOnce.insert(book2BlobId)
        let postsBefore = transport.postChangesCount

        await syncStore.syncNow()
        XCTAssertEqual(transport.postChangesCount, postsBefore + 2, "Must retry POST /v1/changes after 409 missing_blob")
        let retryBatches = transport.postedChangeBatches.suffix(2)
        XCTAssertEqual(
            retryBatches.first?.map(\.changeId),
            retryBatches.last?.map(\.changeId),
            "Retry after 409 missing_blob must reuse exact same changeIds"
        )

        // Test "Supprimer partout" preserves ReadingSessions for stats/streaks
        syncStore.deleteBookEverywhere(id: importedBook.id)
        XCTAssertFalse(libraryStore.books.contains { $0.id == importedBook.id })
        XCTAssertTrue(
            libraryStore.readingSessions.contains { $0.id == session.id },
            "Global deletion must preserve historical ReadingSession records"
        )
        let stats = ReadingStatisticsCalculator.summarize(
            sessions: libraryStore.readingSessions,
            books: libraryStore.books
        )
        XCTAssertGreaterThanOrEqual(stats.totalDurationSeconds, 600)
        XCTAssertFalse(stats.perBookStats.contains { $0.bookID == importedBook.id })

        // Test disconnect preserves remaining local books
        syncStore.disconnect()
        XCTAssertFalse(syncStore.isConfigured)
        XCTAssertEqual(syncStore.status, .disabled)
        XCTAssertTrue(libraryStore.books.contains { $0.id == book2.id })
    }

    // MARK: - 4. Regression Tests (Eviction Guard, In-Flight Mutations, §6.1 Child Re-Emit)

    @MainActor
    func testCanEvictBookLocallyRequiresConfirmedRemoteBlobAndRejectsUnsyncedEviction() async throws {
        let vaultDir = tempRootDirectory.appendingPathComponent("vault-evict-guard", isDirectory: true)
        let stateFile = tempRootDirectory.appendingPathComponent("sync-state-evict-guard.json")
        let vaultKeyStore = InMemoryVaultKeyStore()
        let defaultsSuite = "liseuse.sync.tests.evict.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsSuite)!
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }

        let libraryStore = LibraryStore(
            vaultFactory: { try EncryptedVault(rootDirectory: vaultDir, keyStore: vaultKeyStore) },
            vaultResetter: { try EncryptedVault.resetVault(at: vaultDir, keyStore: vaultKeyStore) },
            userDefaults: defaults
        )
        let transport = MockSyncTransport()
        let credsStore = InMemorySyncCredentialsStore()
        let syncStore = SyncStore(
            libraryStore: libraryStore,
            credentialsStore: credsStore,
            transport: transport,
            stateFileURL: stateFile,
            deviceName: "iPhone Evict Guard",
            allowFastKDFForTesting: true,
            testKDFIterations: 1000
        )

        // Configure sync with an empty vault first.
        try await syncStore.setupNewVaultOrConnect(
            serverUrl: "https://sync.example.com",
            accessToken: "tok_evict_guard",
            syncSecretKey: "evict-guard-secret"
        )
        XCTAssertTrue(syncStore.isConfigured)

        // Go offline and import a brand-new book whose blob has never been uploaded.
        transport.failNextNetworkCalls = true
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Hors Ligne", author: "Auteur")
        let offlineBook = try XCTUnwrap(
            libraryStore.importData(pdfData, fileExtension: "pdf", suggestedTitle: "Hors Ligne")
        )

        XCTAssertFalse(
            syncStore.canEvictBookLocally(offlineBook.id),
            "Unsynced book must not be eligible for local eviction before its blob is confirmed on remote"
        )
        let evictedBeforeSync = syncStore.evictBookLocally(id: offlineBook.id)
        XCTAssertFalse(evictedBeforeSync)
        XCTAssertFalse(libraryStore.isBookEvicted(offlineBook.id))
        XCTAssertTrue(
            try XCTUnwrap(libraryStore.sharedVault).hasLocalBookFile(bookID: offlineBook.id, format: .pdf),
            "Refused eviction must keep the local encrypted .enc file intact"
        )

        // Reconnect and sync -> markPushBatchAccepted sets hasConfirmedRemoteBlob = true.
        transport.failNextNetworkCalls = false
        await syncStore.syncNow()

        XCTAssertTrue(
            syncStore.canEvictBookLocally(offlineBook.id),
            "Book must become eligible for local eviction once its push is accepted"
        )
        let evictedAfterSync = syncStore.evictBookLocally(id: offlineBook.id)
        XCTAssertTrue(evictedAfterSync)
        XCTAssertTrue(libraryStore.isBookEvicted(offlineBook.id))
        XCTAssertFalse(syncStore.canEvictBookLocally(offlineBook.id))
        XCTAssertFalse(
            try XCTUnwrap(libraryStore.sharedVault).hasLocalBookFile(bookID: offlineBook.id, format: .pdf)
        )

        // Backward-compatibility: legacy BookSyncTrackingState JSON without hasConfirmedRemoteBlob decodes as false.
        let legacyJSON = Data("""
        {
            "progressRevision": 1,
            "progressBaseRevision": 0,
            "lastSyncedProgressRevision": 1,
            "hasLocalUnsyncedProgress": false,
            "progressUpdatedAt": "2027-01-01T10:00:00.000Z",
            "progressDeviceId": "11111111-1111-4111-8111-111111111111",
            "progressDeviceName": "iPhone",
            "metadataUpdatedAt": "2027-01-01T10:00:00.000Z",
            "metadataChangeId": null,
            "isIntentionalDuplicate": false,
            "hasLocalUnsyncedMetadata": false,
            "blobId": null,
            "thumbnailBlobId": null,
            "pendingChangeId": null
        }
        """.utf8)
        let decodedLegacy = try SyncJSONCoding.makeDecoder().decode(BookSyncTrackingState.self, from: legacyJSON)
        XCTAssertFalse(decodedLegacy.hasConfirmedRemoteBlob)
    }

    func testInFlightLocalMutationsArePreservedAcrossMarkPushBatchAccepted() throws {
        let keys = try makeFastTestKeys()
        let deviceId = "11111111-1111-4111-8111-111111111111"
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let sha = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"

        let bookID = UUID()
        let shelfID = UUID()
        let bookmarkID = UUID()
        let webSourceID = UUID()

        var book = Book(
            id: bookID,
            title: "Titre Initial",
            sha256: sha,
            fileSizeBytes: 256,
            format: .pdf,
            pageCount: 100,
            currentPageIndex: 10,
            status: .reading,
            addedAt: t0
        )
        var shelf = Shelf(id: shelfID, name: "Initial", createdAt: t0, sortOrder: 0)
        var bookmark = Bookmark(id: bookmarkID, bookID: bookID, pageIndex: 10, excerpt: "A", createdAt: t0)
        let webSource = WebSource(
            id: webSourceID,
            name: "Source A",
            baseURLString: "https://example.org",
            allowedHosts: ["example.org"],
            isEnabled: true,
            isBuiltIn: false,
            createdAt: t0
        )

        var catalog = LibraryCatalog(
            books: [book],
            shelves: [shelf],
            bookmarks: [bookmark],
            webSources: [webSource]
        )
        var syncState = SyncStateSnapshot.empty
        SyncMergeEngine.seedTrackingForExistingCatalog(
            catalog,
            syncState: &syncState,
            deviceId: deviceId,
            deviceName: "iPhone",
            now: t0
        )

        // Build push plan (assigns pendingChangeId for every dirty entity).
        let plan = try SyncMergeEngine.buildPendingPushBatch(
            catalog: catalog,
            syncState: syncState,
            keys: keys,
            deviceId: deviceId,
            deviceName: "iPhone",
            thumbnailSHA256Provider: { _ in nil },
            hasLocalBookFile: { _, _ in true },
            now: t0.addingTimeInterval(5)
        )
        syncState = plan.updatedSyncState

        // Simulate concurrent in-flight edits arriving while upload/POST is awaiting network I/O.
        book.currentPageIndex = 25
        book.title = "Titre Modifié En Vol"
        shelf.name = "Modifié En Vol"
        bookmark = Bookmark(id: bookmarkID, bookID: bookID, pageIndex: 25, excerpt: "B", createdAt: t0)
        catalog = LibraryCatalog(
            books: [book],
            shelves: [shelf],
            bookmarks: [bookmark],
            webSources: [webSource]
        )

        SyncMergeEngine.recordLocalMutation(
            .bookProgressUpdated(bookID: bookID),
            catalog: catalog,
            syncState: &syncState,
            deviceId: deviceId,
            deviceName: "iPhone",
            now: t0.addingTimeInterval(10)
        )
        SyncMergeEngine.recordLocalMutation(
            .bookMetadataUpdated(bookID: bookID),
            catalog: catalog,
            syncState: &syncState,
            deviceId: deviceId,
            deviceName: "iPhone",
            now: t0.addingTimeInterval(11)
        )
        SyncMergeEngine.recordLocalMutation(
            .shelfChanged(shelfID: shelfID),
            catalog: catalog,
            syncState: &syncState,
            deviceId: deviceId,
            deviceName: "iPhone",
            now: t0.addingTimeInterval(12)
        )
        SyncMergeEngine.recordLocalMutation(
            .bookmarkChanged(bookmarkID: bookmarkID),
            catalog: catalog,
            syncState: &syncState,
            deviceId: deviceId,
            deviceName: "iPhone",
            now: t0.addingTimeInterval(13)
        )
        // Note: webSource was NOT mutated in flight, so it MUST be marked clean!

        let accepted = plan.uploadItems.enumerated().map { idx, item in
            SyncChangeAcceptedItem(changeId: item.changeId, seq: Int64(idx + 1))
        }
        SyncMergeEngine.markPushBatchAccepted(
            plan: plan,
            accepted: accepted,
            latestSeq: Int64(accepted.count),
            syncState: &syncState
        )

        let bookKey = bookID.uuidString.lowercased()
        let bookTracking = try XCTUnwrap(syncState.bookTracking[bookKey])
        XCTAssertTrue(bookTracking.hasConfirmedRemoteBlob, "Accepted book push must confirm remote blob even when edited in flight")
        XCTAssertTrue(bookTracking.hasLocalUnsyncedProgress, "In-flight progress mutation must stay dirty")
        XCTAssertTrue(bookTracking.hasLocalUnsyncedMetadata, "In-flight metadata mutation must stay dirty")
        XCTAssertEqual(bookTracking.lastSyncedProgressRevision, 1)
        XCTAssertEqual(bookTracking.progressBaseRevision, 1, "Follow-up progress must re-anchor base revision to lastSyncedProgressRevision")
        XCTAssertEqual(bookTracking.progressRevision, 2, "Follow-up progress revision must advance above lastSyncedProgressRevision")

        XCTAssertEqual(syncState.shelfTracking[shelfID.uuidString.lowercased()]?.hasLocalUnsyncedChange, true)
        XCTAssertEqual(syncState.bookmarkTracking[bookmarkID.uuidString.lowercased()]?.hasLocalUnsyncedChange, true)
        XCTAssertEqual(
            syncState.webSourceTracking[webSourceID.uuidString.lowercased()]?.hasLocalUnsyncedChange,
            false,
            "Unmodified entity in the same batch must be marked clean"
        )

        // Follow-up push batch must emit book (rev 2, base 1), shelf, and bookmark — and NOT the already-clean webSource.
        let followUpPlan = try SyncMergeEngine.buildPendingPushBatch(
            catalog: catalog,
            syncState: syncState,
            keys: keys,
            deviceId: deviceId,
            deviceName: "iPhone",
            thumbnailSHA256Provider: { _ in nil },
            hasLocalBookFile: { _, _ in true },
            now: t0.addingTimeInterval(20)
        )
        XCTAssertEqual(followUpPlan.pushedBookIDs, [bookKey])
        XCTAssertEqual(followUpPlan.pushedShelfIDs, [shelfID.uuidString.lowercased()])
        XCTAssertEqual(followUpPlan.pushedBookmarkIDs, [bookmarkID.uuidString.lowercased()])
        XCTAssertTrue(followUpPlan.pushedWebSourceIDs.isEmpty)

        let pushedBookItem = try XCTUnwrap(followUpPlan.uploadItems.first { $0.entityType == .book })
        let bookAAD = try SyncCrypto.recordAAD(
            entityType: .book,
            entityId: pushedBookItem.entityId,
            changeId: pushedBookItem.changeId
        )
        let decryptedBook = try SyncJSONCoding.makeDecoder().decode(
            BookSyncRecord.self,
            from: try SyncCrypto.open(
                try SyncBase64.decodeStrictStandard(pushedBookItem.ciphertextBase64),
                using: keys.recordKey,
                aad: bookAAD
            )
        )
        XCTAssertEqual(decryptedBook.title, "Titre Modifié En Vol")
        XCTAssertEqual(decryptedBook.currentPageIndex, 25)
        XCTAssertEqual(decryptedBook.progressBaseRevision, 1)
        XCTAssertEqual(decryptedBook.progressRevision, 2)
    }

    func testCanonicalMergeReEmitsRemappedChildrenWhenLoserBookPrecedesItsBookmarksAndSessions() throws {
        let keys = try makeFastTestKeys()
        let localDeviceId = "11111111-1111-4111-8111-111111111111"
        let remoteDeviceId = "22222222-2222-4222-8222-222222222222"
        let sharedSHA = "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16"
        let blobId = try SyncCrypto.deriveBlobID(kind: .book, plaintextSHA256Hex: sharedSHA, blobIdKey: keys.blobIdKey)

        let earlierDate = Date(timeIntervalSince1970: 1_700_000_000)
        let laterDate = Date(timeIntervalSince1970: 1_700_001_000)
        let mergeNow = Date(timeIntervalSince1970: 1_700_002_000)

        // Device A holds earlier canonical winner Book W.
        let winnerBookID = UUID()
        let winnerBookKey = winnerBookID.uuidString.lowercased()
        let winnerBook = Book(
            id: winnerBookID,
            title: "Winner W",
            sha256: sharedSHA,
            fileSizeBytes: 512,
            format: .pdf,
            pageCount: 150,
            currentPageIndex: 0,
            status: .toRead,
            addedAt: earlierDate
        )
        var initialSyncState = SyncStateSnapshot.empty
        SyncMergeEngine.seedTrackingForExistingCatalog(
            LibraryCatalog(books: [winnerBook]),
            syncState: &initialSyncState,
            deviceId: localDeviceId,
            deviceName: "iPhone",
            now: earlierDate
        )

        // Device B previously pushed Book L (seq=1), Bookmark(L) (seq=2), and ReadingSession(L) (seq=3).
        let loserBookID = UUID()
        let loserBookKey = loserBookID.uuidString.lowercased()
        let remoteBookmarkID = UUID()
        let remoteBookmarkKey = remoteBookmarkID.uuidString.lowercased()
        let remoteSessionID = UUID()
        let remoteSessionKey = remoteSessionID.uuidString.lowercased()

        let loserBookRecord = BookSyncRecord(
            id: loserBookKey,
            title: "Loser L",
            sha256: sharedSHA,
            fileSizeBytes: 512,
            format: .pdf,
            pageCount: 150,
            currentPageIndex: 20,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .reading,
            isFavorite: false,
            shelfIDs: [],
            addedAt: laterDate,
            lastOpenedAt: laterDate,
            hasThumbnail: false,
            blobId: blobId,
            progressRevision: 1,
            progressBaseRevision: 0,
            progressUpdatedAt: laterDate,
            progressDeviceId: remoteDeviceId,
            progressDeviceName: "PC Windows",
            metadataUpdatedAt: laterDate
        )
        let remoteBookmarkRecord = BookmarkSyncRecord(
            id: remoteBookmarkKey,
            bookID: loserBookKey,
            pageIndex: 20,
            excerpt: "Note sur L",
            createdAt: laterDate,
            updatedAt: laterDate
        )
        let remoteSessionRecord = ReadingSessionSyncRecord(
            id: remoteSessionKey,
            bookID: loserBookKey,
            startedAt: laterDate,
            endedAt: laterDate.addingTimeInterval(420),
            activeDurationSeconds: 420
        )

        let seq1 = try sealChangeLogItem(
            seq: 1,
            deviceId: remoteDeviceId,
            entityType: .book,
            entityId: loserBookKey,
            record: loserBookRecord,
            keys: keys
        )
        let seq2 = try sealChangeLogItem(
            seq: 2,
            deviceId: remoteDeviceId,
            entityType: .bookmark,
            entityId: remoteBookmarkKey,
            record: remoteBookmarkRecord,
            keys: keys
        )
        let seq3 = try sealChangeLogItem(
            seq: 3,
            deviceId: remoteDeviceId,
            entityType: .readingSession,
            entityId: remoteSessionKey,
            record: remoteSessionRecord,
            keys: keys
        )

        let merged = SyncMergeEngine.applyPulledChanges(
            items: [seq1, seq2, seq3],
            catalog: LibraryCatalog(books: [winnerBook]),
            syncState: initialSyncState,
            keys: keys,
            localDeviceId: localDeviceId,
            localDeviceName: "iPhone",
            hasLocalBookFile: { _, _ in true },
            now: mergeNow
        )

        // Locally remapped to winnerBookID and marked dirty for §6.1 Step 3 re-emission!
        XCTAssertEqual(merged.catalog.books.map(\.id), [winnerBookID])
        XCTAssertEqual(merged.catalog.bookmarks.first?.id, remoteBookmarkID)
        XCTAssertEqual(merged.catalog.bookmarks.first?.bookID, winnerBookID)
        XCTAssertEqual(merged.catalog.readingSessions.first?.id, remoteSessionID)
        XCTAssertEqual(merged.catalog.readingSessions.first?.bookID, winnerBookID)
        XCTAssertEqual(merged.syncState.bookmarkTracking[remoteBookmarkKey]?.hasLocalUnsyncedChange, true)
        XCTAssertEqual(merged.syncState.bookmarkTracking[remoteBookmarkKey]?.updatedAt, mergeNow)
        XCTAssertEqual(merged.syncState.sessionTracking[remoteSessionKey]?.hasLocalUnsyncedChange, true)

        // Build push batch -> MUST emit Book W, remapped Bookmark(W), remapped ReadingSession(W), and Tombstone(L).
        let pushPlan = try SyncMergeEngine.buildPendingPushBatch(
            catalog: merged.catalog,
            syncState: merged.syncState,
            keys: keys,
            deviceId: localDeviceId,
            deviceName: "iPhone",
            thumbnailSHA256Provider: { _ in nil },
            hasLocalBookFile: { _, _ in true },
            now: mergeNow
        )

        XCTAssertTrue(pushPlan.pushedBookIDs.contains(winnerBookKey))
        XCTAssertTrue(pushPlan.pushedBookmarkIDs.contains(remoteBookmarkKey))
        XCTAssertTrue(pushPlan.pushedSessionIDs.contains(remoteSessionKey))
        XCTAssertTrue(pushPlan.pushedTombstoneKeys.contains("book:\(loserBookKey)"))

        let bmUpload = try XCTUnwrap(pushPlan.uploadItems.first { $0.entityType == .bookmark && $0.entityId == remoteBookmarkKey })
        let bmPlaintext = try SyncCrypto.open(
            try SyncBase64.decodeStrictStandard(bmUpload.ciphertextBase64),
            using: keys.recordKey,
            aad: try SyncCrypto.recordAAD(entityType: .bookmark, entityId: bmUpload.entityId, changeId: bmUpload.changeId)
        )
        let decodedBM = try SyncJSONCoding.makeDecoder().decode(BookmarkSyncRecord.self, from: bmPlaintext)
        XCTAssertEqual(decodedBM.bookID, winnerBookKey)

        let rsUpload = try XCTUnwrap(pushPlan.uploadItems.first { $0.entityType == .readingSession && $0.entityId == remoteSessionKey })
        let rsPlaintext = try SyncCrypto.open(
            try SyncBase64.decodeStrictStandard(rsUpload.ciphertextBase64),
            using: keys.recordKey,
            aad: try SyncCrypto.recordAAD(entityType: .readingSession, entityId: rsUpload.entityId, changeId: rsUpload.changeId)
        )
        let decodedRS = try SyncJSONCoding.makeDecoder().decode(ReadingSessionSyncRecord.self, from: rsPlaintext)
        XCTAssertEqual(decodedRS.bookID, winnerBookKey)

        // Also verify peer receiving L's mergedIntoBookId tombstone remaps already-synced local bookmarks (onlyUnsyncedBookmarks: false).
        let peerBookmark = Bookmark(id: remoteBookmarkID, bookID: loserBookID, pageIndex: 20, excerpt: "Synced BM", createdAt: laterDate)
        var peerState = SyncStateSnapshot.empty
        peerState.bookmarkTracking[remoteBookmarkKey] = EntityLWWTrackingState(
            updatedAt: laterDate,
            lastChangeId: seq2.changeId,
            hasLocalUnsyncedChange: false,
            pendingChangeId: nil
        )
        let tombstoneUpload = try XCTUnwrap(pushPlan.uploadItems.first { $0.entityType == .book && $0.entityId == loserBookKey })
        let peerPullItem = SyncChangeLogItem(
            seq: 10,
            changeId: tombstoneUpload.changeId,
            deviceId: localDeviceId,
            entityType: .book,
            entityId: loserBookKey,
            ciphertextBase64: tombstoneUpload.ciphertextBase64,
            createdAt: mergeNow
        )
        let peerMerged = SyncMergeEngine.applyPulledChanges(
            items: [peerPullItem],
            catalog: LibraryCatalog(books: [winnerBook], bookmarks: [peerBookmark]),
            syncState: peerState,
            keys: keys,
            localDeviceId: remoteDeviceId,
            localDeviceName: "PC Windows",
            hasLocalBookFile: { _, _ in true },
            now: mergeNow
        )
        XCTAssertEqual(
            peerMerged.catalog.bookmarks.first?.bookID,
            winnerBookID,
            "Peer applying mergedIntoBookId tombstone must remap already-synced local bookmarks to winner W"
        )
    }
}
