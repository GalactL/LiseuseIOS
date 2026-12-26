import Foundation
import ImageIO
import UIKit

struct ValidatedEPUB: Equatable, Sendable {
    let sha256: String
    let chapterCount: Int
    let title: String?
    let author: String?
    let coverImageData: Data?
    let fileSizeBytes: Int64
}

enum EPUBValidator {
    private static let zipSignatureBytes: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    private static let allowedFontObfuscationAlgorithms: Set<String> = [
        "http://www.idpf.org/2008/embedding",
        "http://ns.adobe.com/pdf/enc#RC"
    ]
    private static let allowedFontFileExtensions: Set<String> = [
        "ttf",
        "otf",
        "woff",
        "woff2",
        "eot",
        "ttc"
    ]
    private static let drmMarkerEntryPaths: [String] = [
        "META-INF/rights.xml",
        "META-INF/sinf.xml"
    ]
    private static let maxMimetypeBytes = 256
    private static let maxXMLBytes = 5 * 1024 * 1024
    private static let maxCoverImageBytes = 15 * 1024 * 1024
    private static let maxCoverPixelDimension: Int64 = 16_384
    private static let maxCoverPixelCount: Int64 = 40_000_000

    static func hasValidZIPHeader(_ data: Data) -> Bool {
        guard data.count >= zipSignatureBytes.count else {
            return false
        }
        return data.prefix(zipSignatureBytes.count).elementsEqual(zipSignatureBytes)
    }

    static func validate(_ data: Data) throws -> ValidatedEPUB {
        guard !data.isEmpty else {
            throw VaultError.emptyData
        }

        guard hasValidZIPHeader(data) else {
            throw VaultError.invalidEPUBArchive
        }

        let archive = try ZIPArchiveReader(data: data)

        if archive.containsEntry(named: "mimetype") {
            let mimetypeData = try archive.extractEntry(
                named: "mimetype",
                maxBytes: maxMimetypeBytes
            )
            guard let mimetypeString = String(data: mimetypeData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  mimetypeString == "application/epub+zip" else {
                throw VaultError.invalidEPUBArchive
            }
        }

        let containerEntryPath = "META-INF/container.xml"
        guard archive.containsEntry(named: containerEntryPath) else {
            throw VaultError.corruptedEPUB
        }
        let containerData = try archive.extractEntry(
            named: containerEntryPath,
            maxBytes: maxXMLBytes
        )
        guard let rawOPFPath = parseContainerOPFPath(from: containerData),
              let opfPath = resolveArchivePath(rawOPFPath, in: archive) else {
            throw VaultError.corruptedEPUB
        }

        for drmMarkerPath in drmMarkerEntryPaths {
            if archive.containsEntry(named: drmMarkerPath) {
                throw VaultError.drmProtectedEPUB
            }
        }

        let encryptionEntryPath = "META-INF/encryption.xml"
        if archive.containsEntry(named: encryptionEntryPath) {
            let encryptionData: Data
            do {
                encryptionData = try archive.extractEntry(
                    named: encryptionEntryPath,
                    maxBytes: maxXMLBytes
                )
            } catch {
                throw VaultError.drmProtectedEPUB
            }
            try validateEncryptionXML(encryptionData, in: archive)
        }

        let opfData = try archive.extractEntry(named: opfPath, maxBytes: maxXMLBytes)
        guard let parsedOPF = parseOPF(from: opfData) else {
            throw VaultError.corruptedEPUB
        }

        var validChapterCount = 0
        for idref in parsedOPF.spineIDRefs {
            guard let item = parsedOPF.manifestByID[idref],
                  resolveRelativeHref(item.href, relativeTo: opfPath, in: archive) != nil else {
                continue
            }
            validChapterCount += 1
        }

        guard validChapterCount > 0 else {
            throw VaultError.emptyEPUBSpine
        }

        var coverThumbnailData: Data?
        if let coverItem = resolveCoverManifestItem(in: parsedOPF),
           let coverPath = resolveRelativeHref(coverItem.href, relativeTo: opfPath, in: archive) {
            if let rawCoverData = try? archive.extractEntry(
                named: coverPath,
                maxBytes: maxCoverImageBytes
            ) {
                coverThumbnailData = renderThumbnail(from: rawCoverData, maxDimension: 360)
            }
        }

        return ValidatedEPUB(
            sha256: PDFValidator.sha256Hex(of: data),
            chapterCount: validChapterCount,
            title: parsedOPF.title,
            author: parsedOPF.author,
            coverImageData: coverThumbnailData,
            fileSizeBytes: Int64(data.count)
        )
    }

    static func renderThumbnail(from coverImageData: Data, maxDimension: CGFloat = 360) -> Data? {
        guard maxDimension.isFinite,
              maxDimension > 0,
              !coverImageData.isEmpty else {
            return nil
        }

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(
            coverImageData as CFData,
            sourceOptions as CFDictionary
        ) else {
            return nil
        }

        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let pixelWidthNumber = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let pixelHeightNumber = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            return nil
        }

        let pixelWidth = pixelWidthNumber.int64Value
        let pixelHeight = pixelHeightNumber.int64Value
        guard pixelWidth > 0,
              pixelHeight > 0,
              pixelWidth <= maxCoverPixelDimension,
              pixelHeight <= maxCoverPixelDimension,
              pixelWidth * pixelHeight <= maxCoverPixelCount else {
            return nil
        }

        let clampedMaxDimension = min(maxDimension, CGFloat(maxCoverPixelDimension))
        let maxPixelSize = max(1, Int(clampedMaxDimension.rounded()))
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            thumbnailOptions as CFDictionary
        ) else {
            return nil
        }

        let image = UIImage(cgImage: thumbnail)
        return image.jpegData(compressionQuality: 0.82) ?? image.pngData()
    }

    // MARK: - Private XML Parsing Helpers

    private static func localName(of name: String) -> String {
        if let colonIndex = name.lastIndex(of: ":") {
            return String(name[name.index(after: colonIndex)...]).lowercased()
        }
        return name.lowercased()
    }

    private static func attributeValue(
        named targetLocalName: String,
        in attributes: [String: String]
    ) -> String? {
        let lowerTarget = targetLocalName.lowercased()
        if let direct = attributes[targetLocalName] {
            return direct
        }
        for (key, value) in attributes where localName(of: key) == lowerTarget {
            return value
        }
        return nil
    }

    private static func parseContainerOPFPath(from data: Data) -> String? {
        let delegate = ContainerXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return nil
        }
        return delegate.resolvedOPFPath
    }

    private static func validateEncryptionXML(_ data: Data, in archive: ZIPArchiveReader) throws {
        let delegate = EncryptionXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate

        guard parser.parse() else {
            throw VaultError.drmProtectedEPUB
        }

        for entry in delegate.entries {
            guard let algorithm = entry.algorithm?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !algorithm.isEmpty,
                  allowedFontObfuscationAlgorithms.contains(algorithm) else {
                throw VaultError.drmProtectedEPUB
            }

            guard let uri = entry.cipherReferenceURI?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !uri.isEmpty,
                  isAllowedFontURI(uri, in: archive) else {
                throw VaultError.drmProtectedEPUB
            }
        }
    }

    private static func isAllowedFontURI(_ uri: String, in archive: ZIPArchiveReader) -> Bool {
        guard let decoded = uri.removingPercentEncoding,
              !decoded.isEmpty,
              !decoded.contains("#"),
              !decoded.contains("?"),
              !decoded.contains("\\"),
              !decoded.contains(".."),
              let normalized = ZIPArchiveReader.normalizeRelativePath(decoded),
              archive.containsEntry(named: normalized) else {
            return false
        }

        let ext = (normalized as NSString).pathExtension.lowercased()
        return allowedFontFileExtensions.contains(ext)
    }

    private static func parseOPF(from data: Data) -> ParsedOPF? {
        let delegate = OPFXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return nil
        }
        return delegate.result()
    }

    private static func resolveArchivePath(_ rawPath: String, in archive: ZIPArchiveReader) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        if let decoded = trimmed.removingPercentEncoding,
           let normalizedDecoded = ZIPArchiveReader.normalizeRelativePath(decoded),
           archive.containsEntry(named: normalizedDecoded) {
            return normalizedDecoded
        }
        if let normalizedRaw = ZIPArchiveReader.normalizeRelativePath(trimmed),
           archive.containsEntry(named: normalizedRaw) {
            return normalizedRaw
        }
        return nil
    }

    private static func resolveRelativeHref(
        _ href: String,
        relativeTo baseFilePath: String,
        in archive: ZIPArchiveReader
    ) -> String? {
        let withoutFragment = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? href
        let withoutQuery = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? withoutFragment
        let trimmed = withoutQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let parentDirectory: String
        if let lastSlash = baseFilePath.lastIndex(of: "/") {
            parentDirectory = String(baseFilePath[..<lastSlash])
        } else {
            parentDirectory = ""
        }

        let candidates: [String]
        if let decoded = trimmed.removingPercentEncoding, decoded != trimmed {
            candidates = [decoded, trimmed]
        } else {
            candidates = [trimmed]
        }

        for candidate in candidates {
            let combined = parentDirectory.isEmpty ? candidate : "\(parentDirectory)/\(candidate)"
            if let normalized = ZIPArchiveReader.normalizeRelativePath(combined),
               archive.containsEntry(named: normalized) {
                return normalized
            }
        }
        return nil
    }

    private static func resolveCoverManifestItem(in opf: ParsedOPF) -> ManifestItem? {
        if let epub3Cover = opf.manifestItems.first(where: { item in
            guard let properties = item.properties else {
                return false
            }
            return properties.split(whereSeparator: \.isWhitespace).contains("cover-image")
        }) {
            return epub3Cover
        }

        if let coverID = opf.epub2CoverID,
           let epub2Cover = opf.manifestByID[coverID] {
            return epub2Cover
        }

        return opf.manifestItems.first { item in
            let lowerID = item.id.lowercased()
            return (lowerID == "cover-image" || lowerID == "cover")
                && item.mediaType.lowercased().hasPrefix("image/")
        }
    }

    // MARK: - XML Delegates

    private struct ManifestItem {
        let id: String
        let href: String
        let mediaType: String
        let properties: String?
    }

    private struct ParsedOPF {
        let title: String?
        let author: String?
        let manifestItems: [ManifestItem]
        let manifestByID: [String: ManifestItem]
        let epub2CoverID: String?
        let spineIDRefs: [String]
    }

    private struct EncryptedEntry {
        var algorithm: String?
        var cipherReferenceURI: String?
    }

    private final class ContainerXMLDelegate: NSObject, XMLParserDelegate {
        private var preferredOPFPath: String?
        private var fallbackOPFPath: String?

        var resolvedOPFPath: String? {
            preferredOPFPath ?? fallbackOPFPath
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            guard EPUBValidator.localName(of: elementName) == "rootfile" else {
                return
            }
            guard let fullPath = EPUBValidator.attributeValue(named: "full-path", in: attributeDict)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !fullPath.isEmpty else {
                return
            }
            let mediaType = EPUBValidator.attributeValue(named: "media-type", in: attributeDict)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if mediaType == "application/oebps-package+xml", preferredOPFPath == nil {
                preferredOPFPath = fullPath
            } else if fallbackOPFPath == nil {
                fallbackOPFPath = fullPath
            }
        }
    }

    private final class EncryptionXMLDelegate: NSObject, XMLParserDelegate {
        private(set) var entries: [EncryptedEntry] = []
        private var entryStack: [EncryptedEntry] = []

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let name = EPUBValidator.localName(of: elementName)
            if name == "encrypteddata" {
                entryStack.append(EncryptedEntry())
                return
            }

            guard !entryStack.isEmpty else {
                return
            }

            let topIndex = entryStack.count - 1
            if name == "encryptionmethod" {
                if entryStack[topIndex].algorithm == nil {
                    entryStack[topIndex].algorithm = EPUBValidator.attributeValue(
                        named: "Algorithm",
                        in: attributeDict
                    )
                }
            } else if name == "cipherreference" {
                if entryStack[topIndex].cipherReferenceURI == nil {
                    entryStack[topIndex].cipherReferenceURI = EPUBValidator.attributeValue(
                        named: "URI",
                        in: attributeDict
                    )
                }
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = EPUBValidator.localName(of: elementName)
            if name == "encrypteddata", let completed = entryStack.popLast() {
                entries.append(completed)
            }
        }
    }

    private final class OPFXMLDelegate: NSObject, XMLParserDelegate {
        private enum MetadataTextField {
            case title
            case author
        }

        private var metadataDepth = 0
        private var manifestDepth = 0
        private var spineDepth = 0

        private var activeTextField: MetadataTextField?
        private var textBuffer = ""

        private var title: String?
        private var author: String?
        private var epub2CoverID: String?
        private var manifestItems: [ManifestItem] = []
        private var manifestByID: [String: ManifestItem] = [:]
        private var spineIDRefs: [String] = []

        func result() -> ParsedOPF {
            ParsedOPF(
                title: title,
                author: author,
                manifestItems: manifestItems,
                manifestByID: manifestByID,
                epub2CoverID: epub2CoverID,
                spineIDRefs: spineIDRefs
            )
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let name = EPUBValidator.localName(of: elementName)

            switch name {
            case "metadata":
                metadataDepth += 1
            case "manifest":
                manifestDepth += 1
            case "spine":
                spineDepth += 1
            case "title" where metadataDepth > 0 && title == nil:
                activeTextField = .title
                textBuffer = ""
            case "creator" where metadataDepth > 0 && author == nil:
                activeTextField = .author
                textBuffer = ""
            case "meta" where metadataDepth > 0 && epub2CoverID == nil:
                if let metaName = EPUBValidator.attributeValue(named: "name", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased(),
                   metaName == "cover",
                   let content = EPUBValidator.attributeValue(named: "content", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !content.isEmpty {
                    epub2CoverID = content
                }
            case "item" where manifestDepth > 0:
                if let id = EPUBValidator.attributeValue(named: "id", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !id.isEmpty,
                   let href = EPUBValidator.attributeValue(named: "href", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !href.isEmpty {
                    let mediaType = EPUBValidator.attributeValue(named: "media-type", in: attributeDict)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let properties = EPUBValidator.attributeValue(named: "properties", in: attributeDict)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let item = ManifestItem(
                        id: id,
                        href: href,
                        mediaType: mediaType,
                        properties: properties
                    )
                    manifestItems.append(item)
                    if manifestByID[id] == nil {
                        manifestByID[id] = item
                    }
                }
            case "itemref" where spineDepth > 0:
                if let idref = EPUBValidator.attributeValue(named: "idref", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !idref.isEmpty {
                    spineIDRefs.append(idref)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if activeTextField != nil {
                textBuffer.append(string)
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if activeTextField != nil, let text = String(data: CDATABlock, encoding: .utf8) {
                textBuffer.append(text)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = EPUBValidator.localName(of: elementName)

            switch name {
            case "metadata" where metadataDepth > 0:
                metadataDepth -= 1
            case "manifest" where manifestDepth > 0:
                manifestDepth -= 1
            case "spine" where spineDepth > 0:
                spineDepth -= 1
            case "title" where activeTextField == .title:
                let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    title = trimmed
                }
                activeTextField = nil
                textBuffer = ""
            case "creator" where activeTextField == .author:
                let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    author = trimmed
                }
                activeTextField = nil
                textBuffer = ""
            default:
                break
            }
        }
    }
}
