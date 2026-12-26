import Compression
import CryptoKit
import Foundation
import UIKit
import XCTest
@testable import Liseuse

internal enum EPUBTestFixture {
    struct ArchiveEntrySpec {
        let path: String
        let data: Data
        let compressionMethod: UInt16
        let crcOverride: UInt32?

        init(
            path: String,
            data: Data,
            compressionMethod: UInt16 = 0,
            crcOverride: UInt32? = nil
        ) {
            self.path = path
            self.data = data
            self.compressionMethod = compressionMethod
            self.crcOverride = crcOverride
        }
    }

    static func makeSamplePNG(width: Int = 120, height: Int = 180) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            UIColor(red: 0.18, green: 0.28, blue: 0.42, alpha: 1.0).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.92, green: 0.87, blue: 0.78, alpha: 1.0).setFill()
            context.fill(CGRect(x: 16, y: 24, width: width - 32, height: 24))
        }
        return image.pngData() ?? Data()
    }

    static func deflateRaw(_ data: Data) -> Data {
        if data.isEmpty {
            return Data([0x03, 0x00])
        }

        let destinationCapacity = max(64, data.count * 2 + 64)
        var output = Data(count: destinationCapacity)
        let encodedCount: Int = output.withUnsafeMutableBytes { dstRawBuffer in
            guard let dstBase = dstRawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                return 0
            }
            return data.withUnsafeBytes { srcRawBuffer in
                guard let srcBase = srcRawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_encode_buffer(
                    dstBase,
                    destinationCapacity,
                    srcBase,
                    data.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        output.count = encodedCount
        return output
    }

    static func makeZIP(entries: [ArchiveEntrySpec]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let nameData = Data(entry.path.utf8)
            let localHeaderOffset = UInt32(archive.count)
            let crc = entry.crcOverride ?? ZIPArchiveReader.crc32(of: entry.data)
            let payload: Data
            if entry.compressionMethod == 8 {
                payload = deflateRaw(entry.data)
            } else {
                payload = entry.data
            }

            // Local file header (30 bytes + file name)
            appendUInt32LE(0x04034b50, to: &archive)
            appendUInt16LE(20, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(entry.compressionMethod, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt16LE(0, to: &archive)
            appendUInt32LE(crc, to: &archive)
            appendUInt32LE(UInt32(payload.count), to: &archive)
            appendUInt32LE(UInt32(entry.data.count), to: &archive)
            appendUInt16LE(UInt16(nameData.count), to: &archive)
            appendUInt16LE(0, to: &archive)
            archive.append(nameData)
            archive.append(payload)

            // Central directory header (46 bytes + file name)
            appendUInt32LE(0x02014b50, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory)
            appendUInt16LE(20, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(entry.compressionMethod, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt32LE(crc, to: &centralDirectory)
            appendUInt32LE(UInt32(payload.count), to: &centralDirectory)
            appendUInt32LE(UInt32(entry.data.count), to: &centralDirectory)
            appendUInt16LE(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt16LE(0, to: &centralDirectory)
            appendUInt32LE(0, to: &centralDirectory)
            appendUInt32LE(localHeaderOffset, to: &centralDirectory)
            centralDirectory.append(nameData)
        }

        let centralDirectoryOffset = UInt32(archive.count)
        let centralDirectorySize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of Central Directory (22 bytes)
        appendUInt32LE(0x06054b50, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(0, to: &archive)
        appendUInt16LE(UInt16(entries.count), to: &archive)
        appendUInt16LE(UInt16(entries.count), to: &archive)
        appendUInt32LE(centralDirectorySize, to: &archive)
        appendUInt32LE(centralDirectoryOffset, to: &archive)
        appendUInt16LE(0, to: &archive)

        return archive
    }

    static func makeEPUB(
        title: String? = "Le Voyage Extraordinaire",
        author: String? = "Jules Verne",
        chapterCount: Int = 3,
        compressionMethod: UInt16 = 0,
        includeCover: Bool = true,
        useEPUB2CoverMeta: Bool = false,
        encryptionXML: String? = nil,
        includeMimetype: Bool = true,
        mimetypeOverride: String? = nil,
        includeContainerXML: Bool = true,
        includeOPF: Bool = true,
        extraEntries: [ArchiveEntrySpec] = []
    ) -> Data {
        var entries: [ArchiveEntrySpec] = []

        if includeMimetype {
            let mimeString = mimetypeOverride ?? "application/epub+zip"
            entries.append(
                ArchiveEntrySpec(
                    path: "mimetype",
                    data: Data(mimeString.utf8),
                    compressionMethod: 0
                )
            )
        }

        if includeContainerXML {
            let containerXML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
              <rootfiles>
                <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
              </rootfiles>
            </container>
            """
            entries.append(
                ArchiveEntrySpec(
                    path: "META-INF/container.xml",
                    data: Data(containerXML.utf8),
                    compressionMethod: compressionMethod
                )
            )
        }

        if let encryptionXML {
            entries.append(
                ArchiveEntrySpec(
                    path: "META-INF/encryption.xml",
                    data: Data(encryptionXML.utf8),
                    compressionMethod: compressionMethod
                )
            )
        }

        var manifestLines: [String] = []
        var spineLines: [String] = []

        if includeCover {
            let coverPNG = makeSamplePNG()
            entries.append(
                ArchiveEntrySpec(
                    path: "OEBPS/images/cover.png",
                    data: coverPNG,
                    compressionMethod: compressionMethod
                )
            )
            if useEPUB2CoverMeta {
                manifestLines.append(
                    #"    <item id="cover-img" href="images/cover.png" media-type="image/png"/>"#
                )
            } else {
                manifestLines.append(
                    #"    <item id="cover-item" href="images/cover.png" media-type="image/png" properties="cover-image"/>"#
                )
            }
        }

        for index in 0..<max(0, chapterCount) {
            let chapterNumber = index + 1
            let itemID = "chap\(chapterNumber)"
            let href = "text/chapter\(chapterNumber).xhtml"
            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml">
              <head><title>Chapitre \(chapterNumber)</title></head>
              <body><h1>Chapitre \(chapterNumber)</h1><p>Contenu de lecture du chapitre \(chapterNumber).</p></body>
            </html>
            """
            entries.append(
                ArchiveEntrySpec(
                    path: "OEBPS/\(href)",
                    data: Data(xhtml.utf8),
                    compressionMethod: compressionMethod
                )
            )
            manifestLines.append(
                #"    <item id="\#(itemID)" href="\#(href)" media-type="application/xhtml+xml"/>"#
            )
            spineLines.append(#"    <itemref idref="\#(itemID)"/>"#)
        }

        if includeOPF {
            var metadataLines: [String] = []
            if let title {
                metadataLines.append("    <dc:title>\(title)</dc:title>")
            }
            if let author {
                metadataLines.append("    <dc:creator>\(author)</dc:creator>")
            }
            if includeCover && useEPUB2CoverMeta {
                metadataLines.append(#"    <meta name="cover" content="cover-img"/>"#)
            }

            let opfVersion = useEPUB2CoverMeta ? "2.0" : "3.0"
            let opfXML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="\(opfVersion)" unique-identifier="bookid">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            \(metadataLines.joined(separator: "\n"))
              </metadata>
              <manifest>
            \(manifestLines.joined(separator: "\n"))
              </manifest>
              <spine>
            \(spineLines.joined(separator: "\n"))
              </spine>
            </package>
            """
            entries.append(
                ArchiveEntrySpec(
                    path: "OEBPS/content.opf",
                    data: Data(opfXML.utf8),
                    compressionMethod: compressionMethod
                )
            )
        }

        entries.append(contentsOf: extraEntries)
        return makeZIP(entries: entries)
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}

final class EPUBValidatorTests: XCTestCase {
    private static let zipSignatureBytes: [UInt8] = [0x50, 0x4B, 0x03, 0x04]

    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-epub-vault-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        try super.tearDownWithError()
    }

    // MARK: - ZIPArchiveReader Tests

    func testZIPArchiveReaderCRC32KnownVectorAndPathNormalization() {
        XCTAssertEqual(ZIPArchiveReader.crc32(of: Data()), 0x00000000)
        XCTAssertEqual(ZIPArchiveReader.crc32(of: Data("123456789".utf8)), 0xCBF43926)

        XCTAssertEqual(ZIPArchiveReader.normalizeRelativePath("OEBPS/content.opf"), "OEBPS/content.opf")
        XCTAssertEqual(ZIPArchiveReader.normalizeRelativePath("./OEBPS/content.opf"), "OEBPS/content.opf")
        XCTAssertEqual(
            ZIPArchiveReader.normalizeRelativePath("OEBPS/text/../images/cover.png"),
            "OEBPS/images/cover.png"
        )
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath(""))
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath("/etc/passwd"))
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath("../evil.xhtml"))
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath("OEBPS/../../evil.xhtml"))
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath("OEBPS\\file.xhtml"))
        XCTAssertNil(ZIPArchiveReader.normalizeRelativePath("OEBPS/file\0.xhtml"))
    }

    func testZIPArchiveReaderStoredDeflateEmptyCRCAndPathTraversal() throws {
        let storedPayload = Data("Stored entry content".utf8)
        let deflatePayload = Data(repeating: 0x41, count: 4_096)
        let zipData = EPUBTestFixture.makeZIP(entries: [
            .init(path: "stored.txt", data: storedPayload, compressionMethod: 0),
            .init(path: "deflated.txt", data: deflatePayload, compressionMethod: 8),
            .init(path: "empty-stored.txt", data: Data(), compressionMethod: 0),
            .init(path: "empty-deflate.txt", data: Data(), compressionMethod: 8)
        ])

        let reader = try ZIPArchiveReader(data: zipData)
        XCTAssertTrue(reader.containsEntry(named: "stored.txt"))
        XCTAssertTrue(reader.containsEntry(named: "deflated.txt"))
        XCTAssertFalse(reader.containsEntry(named: "missing.txt"))

        XCTAssertEqual(try reader.extractEntry(named: "stored.txt"), storedPayload)
        XCTAssertEqual(try reader.extractEntry(named: "deflated.txt"), deflatePayload)
        XCTAssertEqual(try reader.extractEntry(named: "empty-stored.txt"), Data())
        XCTAssertEqual(try reader.extractEntry(named: "empty-deflate.txt"), Data())

        XCTAssertThrowsError(try reader.extractEntry(named: "deflated.txt", maxBytes: 128)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let badCRCZip = EPUBTestFixture.makeZIP(entries: [
            .init(path: "broken.txt", data: Data("Payload".utf8), compressionMethod: 8, crcOverride: 0xDEADBEEF)
        ])
        let badCRCReader = try ZIPArchiveReader(data: badCRCZip)
        XCTAssertThrowsError(try badCRCReader.extractEntry(named: "broken.txt")) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let traversalZip = EPUBTestFixture.makeZIP(entries: [
            .init(path: "../evil.xhtml", data: Data("evil".utf8), compressionMethod: 0)
        ])
        XCTAssertThrowsError(try ZIPArchiveReader(data: traversalZip)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }
    }

    // MARK: - EPUBValidator Tests

    func testEPUBValidatorAcceptsStoredAndDeflateEPUB3AndEPUB2() throws {
        let storedEPUB = EPUBTestFixture.makeEPUB(
            title: "  Vingt Mille Lieues  ",
            author: "  Jules Verne  ",
            chapterCount: 3,
            compressionMethod: 0,
            includeCover: true,
            useEPUB2CoverMeta: false
        )

        let validatedStored = try EPUBValidator.validate(storedEPUB)
        XCTAssertEqual(validatedStored.title, "Vingt Mille Lieues")
        XCTAssertEqual(validatedStored.author, "Jules Verne")
        XCTAssertEqual(validatedStored.chapterCount, 3)
        XCTAssertEqual(validatedStored.fileSizeBytes, Int64(storedEPUB.count))
        XCTAssertEqual(validatedStored.sha256.count, 64)
        XCTAssertEqual(validatedStored.sha256, PDFValidator.sha256Hex(of: storedEPUB))
        let allowedHex = CharacterSet(charactersIn: "0123456789abcdef")
        XCTAssertTrue(validatedStored.sha256.unicodeScalars.allSatisfy { allowedHex.contains($0) })

        let storedCover = try XCTUnwrap(validatedStored.coverImageData)
        let storedCoverImage = try XCTUnwrap(UIImage(data: storedCover))
        XCTAssertGreaterThan(storedCoverImage.size.width, 0)
        XCTAssertLessThanOrEqual(max(storedCoverImage.size.width, storedCoverImage.size.height), 360)

        let deflateEPUB = EPUBTestFixture.makeEPUB(
            title: "L'Île Mystérieuse",
            author: "Jules Verne",
            chapterCount: 4,
            compressionMethod: 8,
            includeCover: true,
            useEPUB2CoverMeta: false
        )
        let validatedDeflate = try EPUBValidator.validate(deflateEPUB)
        XCTAssertEqual(validatedDeflate.title, "L'Île Mystérieuse")
        XCTAssertEqual(validatedDeflate.author, "Jules Verne")
        XCTAssertEqual(validatedDeflate.chapterCount, 4)
        XCTAssertNotNil(validatedDeflate.coverImageData)
        XCTAssertEqual(validatedDeflate.sha256, try EPUBValidator.validate(deflateEPUB).sha256)

        let epub2Data = EPUBTestFixture.makeEPUB(
            title: "Germinal",
            author: "Émile Zola",
            chapterCount: 2,
            compressionMethod: 8,
            includeCover: true,
            useEPUB2CoverMeta: true
        )
        let validatedEPUB2 = try EPUBValidator.validate(epub2Data)
        XCTAssertEqual(validatedEPUB2.title, "Germinal")
        XCTAssertEqual(validatedEPUB2.author, "Émile Zola")
        XCTAssertEqual(validatedEPUB2.chapterCount, 2)
        let epub2Cover = try XCTUnwrap(validatedEPUB2.coverImageData)
        XCTAssertNotNil(UIImage(data: epub2Cover))
    }

    func testEPUBValidatorRejectsEmptyNonZIPCorruptedCRCTraversalMissingMetadataAndEmptySpine() {
        XCTAssertThrowsError(try EPUBValidator.validate(Data())) { error in
            XCTAssertEqual(error as? VaultError, .emptyData)
        }

        let plainText = Data("Ce n'est pas un EPUB".utf8)
        XCTAssertFalse(EPUBValidator.hasValidZIPHeader(plainText))
        XCTAssertThrowsError(try EPUBValidator.validate(plainText)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce fichier n'est pas une archive EPUB valide."
            )
        }

        let wrongMimetype = EPUBTestFixture.makeEPUB(mimetypeOverride: "application/zip")
        XCTAssertThrowsError(try EPUBValidator.validate(wrongMimetype)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let corruptCRC = EPUBTestFixture.makeZIP(entries: [
            .init(path: "mimetype", data: Data("application/epub+zip".utf8), compressionMethod: 0, crcOverride: 0x12345678)
        ])
        XCTAssertThrowsError(try EPUBValidator.validate(corruptCRC)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let pathTraversalEPUB = EPUBTestFixture.makeEPUB(
            extraEntries: [
                .init(path: "../evil.xhtml", data: Data("<html/>".utf8), compressionMethod: 0)
            ]
        )
        XCTAssertThrowsError(try EPUBValidator.validate(pathTraversalEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let missingContainer = EPUBTestFixture.makeEPUB(includeContainerXML: false)
        XCTAssertThrowsError(try EPUBValidator.validate(missingContainer)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEPUB)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce livre EPUB est corrompu ou incomplet."
            )
        }

        let missingOPF = EPUBTestFixture.makeEPUB(includeOPF: false)
        XCTAssertThrowsError(try EPUBValidator.validate(missingOPF)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEPUB)
        }

        let emptySpine = EPUBTestFixture.makeEPUB(chapterCount: 0)
        XCTAssertThrowsError(try EPUBValidator.validate(emptySpine)) { error in
            XCTAssertEqual(error as? VaultError, .emptyEPUBSpine)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce livre EPUB ne contient aucun chapitre lisible."
            )
        }
    }

    func testEPUBValidatorDRMDetectionAndFontObfuscationAllowance() throws {
        let aesDRMXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/text/chapter1.xhtml"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let aesDRMEPUB = EPUBTestFixture.makeEPUB(encryptionXML: aesDRMXML)
        XCTAssertThrowsError(try EPUBValidator.validate(aesDRMEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce livre EPUB est protégé par un verrou anti-copie (DRM) et ne peut pas être importé."
            )
        }

        let unknownAlgorithmXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://example.invalid/custom-drm"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/fonts/serif.ttf"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let unknownAlgorithmEPUB = EPUBTestFixture.makeEPUB(encryptionXML: unknownAlgorithmXML)
        XCTAssertThrowsError(try EPUBValidator.validate(unknownAlgorithmEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let obfuscatedXHTMLXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/text/chapter1.xhtml"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let obfuscatedXHTMLEPUB = EPUBTestFixture.makeEPUB(encryptionXML: obfuscatedXHTMLXML)
        XCTAssertThrowsError(try EPUBValidator.validate(obfuscatedXHTMLEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let malformedEncryptionXML = "<encryption><enc:EncryptedData><broken"
        let malformedDRMEPUB = EPUBTestFixture.makeEPUB(encryptionXML: malformedEncryptionXML)
        XCTAssertThrowsError(try EPUBValidator.validate(malformedDRMEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let fontObfuscationXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/fonts/garamond.ttf"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let fontObfuscatedEPUB = EPUBTestFixture.makeEPUB(
            title: "Livre Police Embarquée",
            compressionMethod: 8,
            encryptionXML: fontObfuscationXML,
            extraEntries: [
                .init(path: "OEBPS/fonts/garamond.ttf", data: Data([0x00, 0x01, 0x00, 0x00]), compressionMethod: 0)
            ]
        )
        let validated = try EPUBValidator.validate(fontObfuscatedEPUB)
        XCTAssertEqual(validated.title, "Livre Police Embarquée")
        XCTAssertEqual(validated.chapterCount, 3)
    }

    func testEPUBValidatorRejectsDRMMarkersAndPercentEncodedFontURITricks() {
        let adobeRightsEPUB = EPUBTestFixture.makeEPUB(
            extraEntries: [
                .init(
                    path: "META-INF/rights.xml",
                    data: Data("<rights xmlns=\"http://ns.adobe.com/adept\"/>".utf8),
                    compressionMethod: 0
                )
            ]
        )
        XCTAssertThrowsError(try EPUBValidator.validate(adobeRightsEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let fairPlaySinfEPUB = EPUBTestFixture.makeEPUB(
            extraEntries: [
                .init(
                    path: "META-INF/sinf.xml",
                    data: Data("<fairplay/>".utf8),
                    compressionMethod: 0
                )
            ]
        )
        XCTAssertThrowsError(try EPUBValidator.validate(fairPlaySinfEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let percentEncodedFragmentXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/text/chapter1.xhtml%23x.ttf"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let percentEncodedFragmentEPUB = EPUBTestFixture.makeEPUB(
            encryptionXML: percentEncodedFragmentXML
        )
        XCTAssertThrowsError(try EPUBValidator.validate(percentEncodedFragmentEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let missingFontEntryXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/fonts/missing.ttf"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let missingFontEntryEPUB = EPUBTestFixture.makeEPUB(
            encryptionXML: missingFontEntryXML
        )
        XCTAssertThrowsError(try EPUBValidator.validate(missingFontEntryEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }
    }

    func testEPUBValidatorRenderThumbnailDownsamplingAndImageBombRejection() throws {
        let largeCover = EPUBTestFixture.makeSamplePNG(width: 800, height: 600)
        let thumbnailData = try XCTUnwrap(EPUBValidator.renderThumbnail(from: largeCover, maxDimension: 200))
        let thumbnailImage = try XCTUnwrap(UIImage(data: thumbnailData))
        XCTAssertGreaterThan(thumbnailImage.size.width, 0)
        XCTAssertGreaterThan(thumbnailImage.size.height, 0)
        XCTAssertLessThanOrEqual(max(thumbnailImage.size.width, thumbnailImage.size.height), 200)
        XCTAssertGreaterThan(thumbnailImage.size.width, thumbnailImage.size.height)

        XCTAssertNil(EPUBValidator.renderThumbnail(from: Data()))
        XCTAssertNil(EPUBValidator.renderThumbnail(from: Data("not an image".utf8)))
        XCTAssertNil(EPUBValidator.renderThumbnail(from: largeCover, maxDimension: 0))

        let oversizedPNGHeader = makeSyntheticPNGHeader(width: 20_000, height: 20_000)
        XCTAssertNil(EPUBValidator.renderThumbnail(from: oversizedPNGHeader, maxDimension: 360))
    }

    // MARK: - EncryptedVault EPUB & Catalog Tests

    func testEncryptedVaultEPUBRoundTripTamperDuplicateDeleteAndImportBookRouting() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let secretTitle = "Chroniques Confidentielles EPUB"
        let epubData = EPUBTestFixture.makeEPUB(
            title: secretTitle,
            author: "Auteure Secrète",
            chapterCount: 5,
            compressionMethod: 8,
            includeCover: true
        )

        let imported = try vault.importBook(data: epubData, fileExtension: "epub")
        XCTAssertEqual(imported.format, .epub)
        XCTAssertEqual(imported.title, secretTitle)
        XCTAssertEqual(imported.author, "Auteure Secrète")
        XCTAssertEqual(imported.pageCount, 5)
        XCTAssertTrue(imported.hasThumbnail)

        let epubsDir = tempRootDirectory.appendingPathComponent("epubs", isDirectory: true)
        let thumbnailsDir = tempRootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        let encryptedEPUBURL = epubsDir.appendingPathComponent("\(imported.id.uuidString).enc", isDirectory: false)
        let encryptedThumbURL = thumbnailsDir.appendingPathComponent("\(imported.id.uuidString).enc", isDirectory: false)

        XCTAssertTrue(FileManager.default.fileExists(atPath: encryptedEPUBURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: encryptedThumbURL.path))
        XCTAssertTrue(try isExcludedFromBackup(epubsDir))
        XCTAssertTrue(try isExcludedFromBackup(encryptedEPUBURL))
        XCTAssertTrue(try isExcludedFromBackup(encryptedThumbURL))

        try assertNoPlaintextZIPOrSecretBytesOnDisk(secretTitle: secretTitle, under: tempRootDirectory)

        let decryptedEPUB = try vault.loadEPUBData(bookID: imported.id)
        XCTAssertEqual(decryptedEPUB, epubData)

        let decryptedThumb = try XCTUnwrap(try vault.loadThumbnail(for: imported.id))
        XCTAssertNotNil(UIImage(data: decryptedThumb))

        // Duplicate SHA-256 rejection
        XCTAssertThrowsError(try vault.importEPUB(data: epubData)) { error in
            XCTAssertEqual(
                error as? VaultError,
                .duplicateBook(existingID: imported.id, sha256: imported.sha256)
            )
            XCTAssertEqual(
                error.localizedDescription,
                "Ce livre est déjà présent dans votre bibliothèque."
            )
        }

        // importBook also routes valid PDFs transparently
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "PDF Routé")
        let importedPDF = try vault.importBook(data: pdfData, fileExtension: "pdf")
        XCTAssertEqual(importedPDF.format, .pdf)
        XCTAssertEqual(importedPDF.pageCount, 2)
        try vault.deleteBook(id: importedPDF.id)

        // Unsupported format & empty data routing
        XCTAssertThrowsError(try vault.importBook(data: Data(), fileExtension: "epub")) { error in
            XCTAssertEqual(error as? VaultError, .emptyData)
        }
        XCTAssertThrowsError(try vault.importBook(data: Data("plain text".utf8), fileExtension: "txt")) { error in
            XCTAssertEqual(error as? VaultError, .unsupportedFileFormat)
            XCTAssertEqual(
                error.localizedDescription,
                "Ce format de fichier n'est pas pris en charge. Importez un fichier EPUB (sans DRM) ou PDF."
            )
        }
        XCTAssertThrowsError(try vault.importBook(data: Data("not a pdf".utf8), fileExtension: "pdf")) { error in
            XCTAssertEqual(error as? VaultError, .invalidPDFHeader)
        }
        XCTAssertThrowsError(try vault.importBook(data: Data("not an epub".utf8), fileExtension: "epub")) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        // Missing book ID throws .fileNotFound
        XCTAssertThrowsError(try vault.loadEPUBData(bookID: UUID())) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        // Tamper GCM tag on encrypted EPUB blob -> .corruptedEncryptedData
        var tamperedBlob = try Data(contentsOf: encryptedEPUBURL)
        tamperedBlob[tamperedBlob.count - 1] ^= 0xFF
        try tamperedBlob.write(to: encryptedEPUBURL, options: [.atomic])
        XCTAssertThrowsError(try vault.loadEPUBData(bookID: imported.id)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        // deleteBook removes epubs/<id>.enc, thumbnails/<id>.enc, and catalog entry
        try vault.deleteBook(id: imported.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: encryptedEPUBURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: encryptedThumbURL.path))
        XCTAssertTrue(try vault.loadCatalog().books.isEmpty)
    }

    func testEncryptedVaultAtomicCatalogAndShelfManagement() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let epubData = EPUBTestFixture.makeEPUB(title: "Livre Étagères", chapterCount: 4, compressionMethod: 0)
        var book = try vault.importEPUB(data: epubData)

        let shelfA = try vault.createShelf(name: "  Romans  ")
        let shelfB = try vault.createShelf(name: "Classiques")
        XCTAssertEqual(shelfA.name, "Romans")
        XCTAssertEqual(shelfA.sortOrder, 0)
        XCTAssertEqual(shelfB.sortOrder, 1)

        let renamedA = try vault.renameShelf(id: shelfA.id, name: "  Romans Français  ")
        XCTAssertEqual(renamedA.name, "Romans Français")

        XCTAssertThrowsError(try vault.renameShelf(id: UUID(), name: "Inexistante")) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        let nonexistentShelfID = UUID()
        let assignedBook = try vault.setShelves(
            [shelfB.id, nonexistentShelfID, shelfA.id, shelfB.id],
            forBook: book.id
        )
        XCTAssertEqual(assignedBook.shelfIDs, [shelfB.id, shelfA.id])

        XCTAssertThrowsError(try vault.setShelves([shelfA.id], forBook: UUID())) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        book = assignedBook
        book.currentChapterIndex = 2
        book.chapterProgressFraction = 0.6
        book.status = .reading
        try vault.updateBook(book)

        let unknownBook = Book(
            title: "Inconnu",
            sha256: String(repeating: "f", count: 64),
            fileSizeBytes: 100,
            format: .epub,
            pageCount: 1
        )
        XCTAssertThrowsError(try vault.updateBook(unknownBook)) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        try vault.deleteShelf(id: shelfB.id)

        let reopenedVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let persistedCatalog = try reopenedVault.loadCatalog()
        XCTAssertEqual(persistedCatalog.shelves.map(\.id), [shelfA.id])
        XCTAssertEqual(persistedCatalog.shelves.first?.name, "Romans Français")

        let persistedBook = try XCTUnwrap(persistedCatalog.books.first)
        XCTAssertEqual(persistedBook.id, book.id)
        XCTAssertEqual(persistedBook.shelfIDs, [shelfA.id])
        XCTAssertEqual(persistedBook.currentChapterIndex, 2)
        XCTAssertEqual(persistedBook.chapterProgressFraction, 0.6, accuracy: 0.0001)
        XCTAssertEqual(persistedBook.status, .reading)
    }

    // MARK: - Helpers

    private func makeSyntheticPNGHeader(width: UInt32, height: UInt32) -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        var ihdrBody = Data("IHDR".utf8)
        var bigEndianWidth = width.bigEndian
        var bigEndianHeight = height.bigEndian
        withUnsafeBytes(of: &bigEndianWidth) { ihdrBody.append(contentsOf: $0) }
        withUnsafeBytes(of: &bigEndianHeight) { ihdrBody.append(contentsOf: $0) }
        ihdrBody.append(contentsOf: [8, 2, 0, 0, 0])

        var ihdrLength = UInt32(13).bigEndian
        withUnsafeBytes(of: &ihdrLength) { data.append(contentsOf: $0) }
        data.append(ihdrBody)
        var ihdrCRC = ZIPArchiveReader.crc32(of: ihdrBody).bigEndian
        withUnsafeBytes(of: &ihdrCRC) { data.append(contentsOf: $0) }

        let iendBody = Data("IEND".utf8)
        var iendLength = UInt32(0).bigEndian
        withUnsafeBytes(of: &iendLength) { data.append(contentsOf: $0) }
        data.append(iendBody)
        var iendCRC = ZIPArchiveReader.crc32(of: iendBody).bigEndian
        withUnsafeBytes(of: &iendCRC) { data.append(contentsOf: $0) }

        return data
    }

    private func isExcludedFromBackup(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        return values.isExcludedFromBackup == true
    }

    private func assertNoPlaintextZIPOrSecretBytesOnDisk(
        secretTitle: String,
        under root: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return
        }

        let zipNeedle = Data(Self.zipSignatureBytes)
        let titleNeedle = Data(secretTitle.utf8)

        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else {
                continue
            }
            let contents = try Data(contentsOf: fileURL)
            XCTAssertNil(
                contents.range(of: zipNeedle),
                "Found plaintext ZIP signature PK\\x03\\x04 on disk in \(fileURL.lastPathComponent)",
                file: file,
                line: line
            )
            XCTAssertNil(
                contents.range(of: titleNeedle),
                "Found plaintext secret title on disk in \(fileURL.lastPathComponent)",
                file: file,
                line: line
            )
        }
    }
}
