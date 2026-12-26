import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import Security
import UIKit
import XCTest
@testable import Liseuse

internal final class InMemoryVaultKeyStore: VaultKeyProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var storedKeyData: Data?

    init(initialKey: SymmetricKey? = nil) {
        self.storedKeyData = initialKey?.withUnsafeBytes { Data($0) }
    }

    func loadKey() throws -> SymmetricKey? {
        lock.lock()
        defer { lock.unlock() }
        guard let storedKeyData else {
            return nil
        }
        return SymmetricKey(data: storedKeyData)
    }

    func saveKey(_ key: SymmetricKey) throws {
        let data = key.withUnsafeBytes { Data($0) }
        guard data.count == 32 else {
            throw VaultError.keyMismatch
        }
        lock.lock()
        defer { lock.unlock() }
        storedKeyData = data
    }

    func deleteKey() throws {
        lock.lock()
        defer { lock.unlock() }
        storedKeyData = nil
    }
}

internal enum PDFTestFixture {
    static func makeValidPDF(
        pageCount: Int = 2,
        title: String? = "Essai de lecture",
        author: String? = "Auteur Test",
        pageSize: CGSize = CGSize(width: 612, height: 792)
    ) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        var info: [String: Any] = [:]
        if let title {
            info[kCGPDFContextTitle as String] = title
        }
        if let author {
            info[kCGPDFContextAuthor as String] = author
        }
        format.documentInfo = info

        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)

        return renderer.pdfData { context in
            for pageIndex in 0..<max(1, pageCount) {
                context.beginPage()
                let text = "Page \(pageIndex + 1) — Document de test"
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 18),
                    .foregroundColor: UIColor.black
                ]
                text.draw(at: CGPoint(x: 48, y: 48), withAttributes: attributes)
            }
        }
    }

    static func makePasswordProtectedPDF(
        userPassword: String = "secret",
        ownerPassword: String = "owner"
    ) throws -> Data {
        let baseData = makeValidPDF(pageCount: 1, title: "Document verrouillé", author: "Test")
        guard let document = PDFDocument(data: baseData) else {
            throw VaultError.corruptedPDF
        }

        let inMemoryOptions: [AnyHashable: Any] = [
            PDFDocumentWriteOption.userPasswordOption: userPassword,
            PDFDocumentWriteOption.ownerPasswordOption: ownerPassword
        ]
        if let encryptedData = document.dataRepresentation(options: inMemoryOptions),
           PDFDocument(data: encryptedData)?.isLocked == true {
            return encryptedData
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-locked-\(UUID().uuidString).pdf")
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let writeOptions: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: userPassword,
            .ownerPasswordOption: ownerPassword
        ]
        guard document.write(to: tempURL, withOptions: writeOptions) else {
            throw VaultError.ioFailure
        }
        return try Data(contentsOf: tempURL)
    }
}

final class SecurityPrimitivesTests: XCTestCase {
    func testAESGCMRoundTripWithEmptyAndNonEmptyPayloadsAndAAD() throws {
        let key = KeychainMasterKeyStore.generateMasterKey()
        let aad = Data("book:1234:v1".utf8)
        let plaintext = Data("Texte confidentiel de la bibliothèque Liseuse.".utf8)

        let sealed = try AESGCMCipher.seal(plaintext, using: key, authenticating: aad)
        XCTAssertNotEqual(sealed, plaintext)
        XCTAssertEqual(sealed.count, 12 + plaintext.count + 16)

        let opened = try AESGCMCipher.open(sealed, using: key, authenticating: aad)
        XCTAssertEqual(opened, plaintext)

        let emptyPlaintext = Data()
        let sealedEmpty = try AESGCMCipher.seal(emptyPlaintext, using: key, authenticating: aad)
        let openedEmpty = try AESGCMCipher.open(sealedEmpty, using: key, authenticating: aad)
        XCTAssertEqual(openedEmpty, emptyPlaintext)

        let sealedEmptyNoAAD = try AESGCMCipher.seal(emptyPlaintext, using: key)
        let openedEmptyNoAAD = try AESGCMCipher.open(sealedEmptyNoAAD, using: key)
        XCTAssertEqual(openedEmptyNoAAD, emptyPlaintext)
    }

    func testAESGCMNonceUniqueness() throws {
        let key = KeychainMasterKeyStore.generateMasterKey()
        let plaintext = Data("Même contenu chiffré deux fois".utf8)
        let aad = Data("catalog:v1".utf8)

        let firstSealed = try AESGCMCipher.seal(plaintext, using: key, authenticating: aad)
        let secondSealed = try AESGCMCipher.seal(plaintext, using: key, authenticating: aad)

        XCTAssertNotEqual(firstSealed, secondSealed)
        XCTAssertNotEqual(firstSealed.prefix(12), secondSealed.prefix(12))
        XCTAssertEqual(try AESGCMCipher.open(firstSealed, using: key, authenticating: aad), plaintext)
        XCTAssertEqual(try AESGCMCipher.open(secondSealed, using: key, authenticating: aad), plaintext)
    }

    func testAESGCMRejectsTamperedCiphertextTagTruncationWrongAADAndWrongKey() throws {
        let key = KeychainMasterKeyStore.generateMasterKey()
        let wrongKey = KeychainMasterKeyStore.generateMasterKey()
        let aad = Data("book:aad".utf8)
        let wrongAAD = Data("book:other".utf8)
        let plaintext = Data("Contenu protégé par AES-256-GCM".utf8)

        let sealed = try AESGCMCipher.seal(plaintext, using: key, authenticating: aad)

        var tamperedCiphertext = sealed
        tamperedCiphertext[14] ^= 0xFF
        XCTAssertThrowsError(try AESGCMCipher.open(tamperedCiphertext, using: key, authenticating: aad)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        var tamperedTag = sealed
        tamperedTag[tamperedTag.count - 1] ^= 0x01
        XCTAssertThrowsError(try AESGCMCipher.open(tamperedTag, using: key, authenticating: aad)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        let truncated = Data(sealed.prefix(10))
        XCTAssertThrowsError(try AESGCMCipher.open(truncated, using: key, authenticating: aad)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        XCTAssertThrowsError(try AESGCMCipher.open(Data(), using: key, authenticating: aad)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        XCTAssertThrowsError(try AESGCMCipher.open(sealed, using: key, authenticating: wrongAAD)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        XCTAssertThrowsError(try AESGCMCipher.open(sealed, using: wrongKey, authenticating: aad)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }
    }

    func testAESGCMRejectsNon256BitKeys() throws {
        let validKey = KeychainMasterKeyStore.generateMasterKey()
        let shortKey = SymmetricKey(size: .bits128)
        let mediumKey = SymmetricKey(size: .bits192)
        let plaintext = Data("Contenu protégé par AES-256-GCM".utf8)
        let aad = Data("book:key-size".utf8)
        let salt = try AESGCMCipher.generateRandomSalt()

        let sealed = try AESGCMCipher.seal(plaintext, using: validKey, authenticating: aad)
        let validFingerprint = AESGCMCipher.keyFingerprint(for: validKey, salt: salt)

        for invalidKey in [shortKey, mediumKey] {
            XCTAssertThrowsError(try AESGCMCipher.seal(plaintext, using: invalidKey, authenticating: aad)) { error in
                XCTAssertEqual(error as? VaultError, .keyMismatch)
            }

            XCTAssertThrowsError(try AESGCMCipher.open(sealed, using: invalidKey, authenticating: aad)) { error in
                XCTAssertEqual(error as? VaultError, .keyMismatch)
            }

            let rejectedFingerprint = AESGCMCipher.keyFingerprint(for: invalidKey, salt: salt)
            XCTAssertTrue(rejectedFingerprint.isEmpty)
            XCTAssertFalse(AESGCMCipher.verifyKeyFingerprint(validFingerprint, for: invalidKey, salt: salt))
            XCTAssertFalse(AESGCMCipher.verifyKeyFingerprint(rejectedFingerprint, for: invalidKey, salt: salt))
        }
    }

    func testKeyFingerprintAndRandomSalt() throws {
        let key = KeychainMasterKeyStore.generateMasterKey()
        let otherKey = KeychainMasterKeyStore.generateMasterKey()

        let salt1 = try AESGCMCipher.generateRandomSalt()
        let salt2 = try AESGCMCipher.generateRandomSalt()
        XCTAssertEqual(salt1.count, 32)
        XCTAssertEqual(salt2.count, 32)
        XCTAssertNotEqual(salt1, salt2)

        let fingerprint = AESGCMCipher.keyFingerprint(for: key, salt: salt1)
        XCTAssertEqual(fingerprint.count, 32)
        XCTAssertTrue(AESGCMCipher.verifyKeyFingerprint(fingerprint, for: key, salt: salt1))
        XCTAssertFalse(AESGCMCipher.verifyKeyFingerprint(fingerprint, for: otherKey, salt: salt1))
        XCTAssertFalse(AESGCMCipher.verifyKeyFingerprint(fingerprint, for: key, salt: salt2))

        var alteredFingerprint = fingerprint
        alteredFingerprint[0] ^= 0x80
        XCTAssertFalse(AESGCMCipher.verifyKeyFingerprint(alteredFingerprint, for: key, salt: salt1))
    }

    func testKeychainMasterKeyStoreQueryAttributes() {
        let store = KeychainMasterKeyStore()
        let baseQuery = store.baseQuery()

        XCTAssertEqual(baseQuery[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(baseQuery[kSecAttrService as String] as? String, "com.galactl.liseuse.vault")
        XCTAssertEqual(baseQuery[kSecAttrAccount as String] as? String, "master-key-v1")
        XCTAssertEqual((baseQuery[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue, false)

        let rawKey = KeychainMasterKeyStore.generateMasterKey().withUnsafeBytes { Data($0) }
        XCTAssertEqual(rawKey.count, 32)

        let saveAttributes = store.saveAttributes(for: rawKey)
        XCTAssertEqual((saveAttributes[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue, false)
        XCTAssertEqual(
            saveAttributes[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
        XCTAssertEqual(saveAttributes[kSecValueData as String] as? Data, rawKey)
    }

    func testKeychainMasterKeyStoreUpdateAttributes() {
        let store = KeychainMasterKeyStore()
        let rawKey = KeychainMasterKeyStore.generateMasterKey().withUnsafeBytes { Data($0) }

        let updateAttributes = store.updateAttributes(for: rawKey)
        XCTAssertEqual(
            updateAttributes[kSecAttrAccessible as String] as? String,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String
        )
        XCTAssertEqual(updateAttributes[kSecValueData as String] as? Data, rawKey)
        XCTAssertNil(updateAttributes[kSecClass as String])
        XCTAssertNil(updateAttributes[kSecAttrSynchronizable as String])
    }

    func testKeychainMasterKeyStoreRoundTrip() throws {
        let store = KeychainMasterKeyStore(
            service: "com.galactl.liseuse.tests.\(UUID().uuidString)",
            account: "master-key-test"
        )
        defer {
            try? store.deleteKey()
        }

        let firstKey = KeychainMasterKeyStore.generateMasterKey()
        let secondKey = KeychainMasterKeyStore.generateMasterKey()

        do {
            try store.saveKey(firstKey)
        } catch let VaultError.keychainFailure(status) where status == errSecMissingEntitlement {
            throw XCTSkip("Keychain entitlements unavailable on unsigned Simulator runner")
        }

        let loadedFirst = try XCTUnwrap(try store.loadKey())
        XCTAssertEqual(
            loadedFirst.withUnsafeBytes { Data($0) },
            firstKey.withUnsafeBytes { Data($0) }
        )

        try store.saveKey(secondKey)
        let loadedSecond = try XCTUnwrap(try store.loadKey())
        XCTAssertEqual(
            loadedSecond.withUnsafeBytes { Data($0) },
            secondKey.withUnsafeBytes { Data($0) }
        )

        try store.deleteKey()
        XCTAssertNil(try store.loadKey())
    }

    func testInMemoryVaultKeyStoreLifecycle() throws {
        let store = InMemoryVaultKeyStore()
        XCTAssertNil(try store.loadKey())

        let key = KeychainMasterKeyStore.generateMasterKey()
        try store.saveKey(key)

        let loaded = try XCTUnwrap(try store.loadKey())
        XCTAssertEqual(
            loaded.withUnsafeBytes { Data($0) },
            key.withUnsafeBytes { Data($0) }
        )

        try store.deleteKey()
        XCTAssertNil(try store.loadKey())
    }

    func testPDFValidatorAcceptsValidPDFAndProducesDeterministicSHA256() throws {
        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 3,
            title: "  Essai de lecture  ",
            author: "  Camille Auteur  "
        )

        let validated = try PDFValidator.validate(pdfData)
        XCTAssertEqual(validated.pageCount, 3)
        XCTAssertEqual(validated.title, "Essai de lecture")
        XCTAssertEqual(validated.author, "Camille Auteur")
        XCTAssertEqual(validated.fileSizeBytes, Int64(pdfData.count))
        XCTAssertEqual(validated.sha256.count, 64)

        let allowedHexCharacters = CharacterSet(charactersIn: "0123456789abcdef")
        XCTAssertTrue(
            validated.sha256.unicodeScalars.allSatisfy { allowedHexCharacters.contains($0) },
            "SHA-256 hash must be 64 lowercase hexadecimal characters"
        )

        let secondValidation = try PDFValidator.validate(pdfData)
        XCTAssertEqual(validated.sha256, secondValidation.sha256)
        XCTAssertEqual(validated.sha256, PDFValidator.sha256Hex(of: pdfData))

        let blankMetadataPDF = PDFTestFixture.makeValidPDF(pageCount: 1, title: "   ", author: "\n\t")
        let blankValidated = try PDFValidator.validate(blankMetadataPDF)
        XCTAssertNil(blankValidated.title)
        XCTAssertNil(blankValidated.author)
    }

    func testPDFValidatorSHA256KnownAnswerVector() {
        XCTAssertEqual(
            PDFValidator.sha256Hex(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testPDFValidatorRejectsEmptyNonPDFCorruptedAndLockedPDFs() throws {
        XCTAssertThrowsError(try PDFValidator.validate(Data())) { error in
            XCTAssertEqual(error as? VaultError, .emptyData)
            XCTAssertEqual(
                error.localizedDescription,
                "Le fichier est vide et ne peut pas être importé."
            )
        }

        let plainText = Data("Hello world".utf8)
        XCTAssertFalse(PDFValidator.hasValidPDFHeader(plainText))
        XCTAssertThrowsError(try PDFValidator.validate(plainText)) { error in
            XCTAssertEqual(error as? VaultError, .invalidPDFHeader)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce fichier n'est pas un document PDF valide."
            )
        }

        let fakePDF = Data("%PDF-1.7\ngarbage".utf8)
        XCTAssertTrue(PDFValidator.hasValidPDFHeader(fakePDF))
        XCTAssertThrowsError(try PDFValidator.validate(fakePDF)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedPDF)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce fichier PDF est corrompu ou illisible."
            )
        }

        let lockedPDF = try PDFTestFixture.makePasswordProtectedPDF()
        XCTAssertEqual(PDFDocument(data: lockedPDF)?.isLocked, true)
        XCTAssertThrowsError(try PDFValidator.validate(lockedPDF)) { error in
            XCTAssertEqual(error as? VaultError, .passwordProtectedPDF)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce PDF est protégé par un mot de passe et ne peut pas être importé."
            )
        }
    }

    func testPDFValidatorRenderThumbnail() throws {
        let validPDF = PDFTestFixture.makeValidPDF(pageCount: 1)
        let thumbnailData = try XCTUnwrap(PDFValidator.renderThumbnail(from: validPDF, maxDimension: 240))
        XCTAssertFalse(thumbnailData.isEmpty)

        let image = try XCTUnwrap(UIImage(data: thumbnailData))
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
        XCTAssertGreaterThan(image.size.height, image.size.width)

        XCTAssertNil(PDFValidator.renderThumbnail(from: Data()))
        XCTAssertNil(PDFValidator.renderThumbnail(from: Data("not a pdf".utf8)))

        let lockedPDF = try PDFTestFixture.makePasswordProtectedPDF()
        XCTAssertNil(PDFValidator.renderThumbnail(from: lockedPDF))
    }

    func testVaultErrorFrenchDescriptionsAndLoggerSmoke() {
        let sampleID = UUID()
        let allErrors: [VaultError] = [
            .emptyData,
            .invalidPDFHeader,
            .corruptedPDF,
            .passwordProtectedPDF,
            .emptyPDFPages,
            .duplicateBook(existingID: sampleID, sha256: String(repeating: "a", count: 64)),
            .keyMismatch,
            .corruptedEncryptedData,
            .keychainFailure(status: -34018),
            .fileNotFound,
            .ioFailure,
            .catalogEncodingFailure,
            .catalogDecodingFailure
        ]

        for vaultError in allErrors {
            let description = vaultError.errorDescription
            XCTAssertNotNil(description)
            XCTAssertFalse(description?.isEmpty ?? true)
            XCTAssertEqual(vaultError.localizedDescription, description)
        }

        VaultLogger.info("Vault security primitives smoke check")
        VaultLogger.warning("Vault warning smoke check")
        VaultLogger.error("Vault error smoke check", code: "smoke_test")
    }
}
