import Foundation

struct EPUBManifestItem: Equatable, Hashable, Sendable {
    let id: String
    let archivePath: String
    let mediaType: String
    let properties: String?
}

struct EPUBSpineChapter: Identifiable, Equatable, Hashable, Sendable {
    let index: Int
    let idRef: String
    let archivePath: String
    let mediaType: String
    let title: String?

    var id: Int { index }
}

struct EPUBPackage: Equatable, Sendable {
    let title: String?
    let author: String?
    let opfPath: String
    let chapters: [EPUBSpineChapter]
    let manifestByPath: [String: EPUBManifestItem]

    func chapterIndex(forArchivePath path: String) -> Int? {
        guard let normalized = ZIPArchiveReader.normalizeRelativePath(path) else {
            return nil
        }
        return chapters.first(where: { $0.archivePath == normalized })?.index
    }
}

enum EPUBPackageParser {
    private static let maxXMLBytes = 5 * 1024 * 1024

    static func parse(data: Data) throws -> (package: EPUBPackage, archive: ZIPArchiveReader) {
        let validated = try EPUBValidator.validate(data)
        let archive = try ZIPArchiveReader(data: data)

        let containerPath = "META-INF/container.xml"
        guard archive.containsEntry(named: containerPath) else {
            throw VaultError.corruptedEPUB
        }

        let containerData = try archive.extractEntry(named: containerPath, maxBytes: maxXMLBytes)
        guard let rawOPFPath = parseContainerOPFPath(from: containerData),
              let opfPath = resolveRootArchivePath(rawOPFPath, in: archive) else {
            throw VaultError.corruptedEPUB
        }

        let opfData = try archive.extractEntry(named: opfPath, maxBytes: maxXMLBytes)
        guard let parsedOPF = parseOPF(from: opfData) else {
            throw VaultError.corruptedEPUB
        }

        var manifestByID: [String: EPUBManifestItem] = [:]
        var manifestByPath: [String: EPUBManifestItem] = [:]
        manifestByID.reserveCapacity(parsedOPF.manifestItems.count)
        manifestByPath.reserveCapacity(parsedOPF.manifestItems.count)

        for rawItem in parsedOPF.manifestItems {
            guard let resolvedPath = resolveRelativeArchivePath(rawItem.href, relativeTo: opfPath) else {
                continue
            }
            let manifestItem = EPUBManifestItem(
                id: rawItem.id,
                archivePath: resolvedPath,
                mediaType: rawItem.mediaType,
                properties: rawItem.properties
            )
            if manifestByID[rawItem.id] == nil {
                manifestByID[rawItem.id] = manifestItem
            }
            if manifestByPath[resolvedPath] == nil {
                manifestByPath[resolvedPath] = manifestItem
            }
        }

        let chapterTitlesByPath = extractChapterTitles(
            parsedOPF: parsedOPF,
            manifestByID: manifestByID,
            archive: archive
        )

        var chapters: [EPUBSpineChapter] = []
        chapters.reserveCapacity(parsedOPF.spineIDRefs.count)

        for idRef in parsedOPF.spineIDRefs {
            guard let item = manifestByID[idRef],
                  archive.containsEntry(named: item.archivePath) else {
                continue
            }
            let mediaType = item.mediaType.isEmpty ? "application/xhtml+xml" : item.mediaType
            let chapter = EPUBSpineChapter(
                index: chapters.count,
                idRef: idRef,
                archivePath: item.archivePath,
                mediaType: mediaType,
                title: chapterTitlesByPath[item.archivePath]
            )
            chapters.append(chapter)
        }

        guard !chapters.isEmpty else {
            throw VaultError.emptyEPUBSpine
        }

        let package = EPUBPackage(
            title: parsedOPF.title ?? validated.title,
            author: parsedOPF.author ?? validated.author,
            opfPath: opfPath,
            chapters: chapters,
            manifestByPath: manifestByPath
        )

        return (package: package, archive: archive)
    }

    static func resolveRelativeArchivePath(_ href: String, relativeTo baseArchivePath: String) -> String? {
        let withoutFragment = href
            .split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? href
        let withoutQuery = withoutFragment
            .split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init) ?? withoutFragment
        let trimmed = withoutQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              !hasURIScheme(trimmed) else {
            return nil
        }

        let decoded = trimmed.removingPercentEncoding ?? trimmed
        guard !decoded.isEmpty,
              !decoded.hasPrefix("/"),
              !decoded.contains("\\"),
              !decoded.contains("\0"),
              !hasURIScheme(decoded) else {
            return nil
        }

        let parentDirectory: String
        if baseArchivePath.isEmpty {
            parentDirectory = ""
        } else {
            guard let normalizedBase = ZIPArchiveReader.normalizeRelativePath(baseArchivePath) else {
                return nil
            }
            if let lastSlash = normalizedBase.lastIndex(of: "/") {
                parentDirectory = String(normalizedBase[..<lastSlash])
            } else {
                parentDirectory = ""
            }
        }

        let combined = parentDirectory.isEmpty ? decoded : "\(parentDirectory)/\(decoded)"
        return ZIPArchiveReader.normalizeRelativePath(combined)
    }

    // MARK: - Private Helpers

    private static func hasURIScheme(_ path: String) -> Bool {
        let firstSegment = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard let colonIndex = firstSegment.firstIndex(of: ":") else {
            return false
        }
        let schemeCandidate = firstSegment[..<colonIndex]
        guard let firstScalar = schemeCandidate.unicodeScalars.first,
              CharacterSet.letters.contains(firstScalar) else {
            return false
        }
        let schemeAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "+-."))
        return schemeCandidate.unicodeScalars.allSatisfy { schemeAllowed.contains($0) }
    }

    private static func resolveRootArchivePath(_ rawPath: String, in archive: ZIPArchiveReader) -> String? {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains("\\"),
              !trimmed.contains("\0"),
              !hasURIScheme(trimmed) else {
            return nil
        }

        if let decoded = trimmed.removingPercentEncoding,
           !hasURIScheme(decoded),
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

    private static func normalizedTitle(_ raw: String) -> String? {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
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

    private static func extractChapterTitles(
        parsedOPF: ParsedOPF,
        manifestByID: [String: EPUBManifestItem],
        archive: ZIPArchiveReader
    ) -> [String: String] {
        var titlesByPath: [String: String] = [:]

        // 1. Prefer EPUB 3 Navigation Document (`properties` containing "nav")
        if let navItem = manifestByID.values.first(where: { item in
            guard let properties = item.properties else {
                return false
            }
            return properties.split(whereSeparator: \.isWhitespace).contains("nav")
        }),
           archive.containsEntry(named: navItem.archivePath),
           let navData = try? archive.extractEntry(named: navItem.archivePath, maxBytes: maxXMLBytes) {
            let navEntries = parseEPUB3NavEntries(from: navData)
            for entry in navEntries {
                guard let resolvedPath = resolveRelativeArchivePath(entry.href, relativeTo: navItem.archivePath),
                      let title = normalizedTitle(entry.title),
                      titlesByPath[resolvedPath] == nil else {
                    continue
                }
                titlesByPath[resolvedPath] = title
            }
        }

        // 2. Fallback / supplement with EPUB 2 NCX (`spine toc="..."` or `application/x-dtbncx+xml`)
        let ncxItem: EPUBManifestItem?
        if let tocID = parsedOPF.spineTOCID, let matched = manifestByID[tocID] {
            ncxItem = matched
        } else {
            ncxItem = manifestByID.values.first {
                $0.mediaType.lowercased() == "application/x-dtbncx+xml"
            }
        }

        if let ncxItem,
           archive.containsEntry(named: ncxItem.archivePath),
           let ncxData = try? archive.extractEntry(named: ncxItem.archivePath, maxBytes: maxXMLBytes) {
            let ncxEntries = parseNCXEntries(from: ncxData)
            for entry in ncxEntries {
                guard let resolvedPath = resolveRelativeArchivePath(entry.href, relativeTo: ncxItem.archivePath),
                      let title = normalizedTitle(entry.title),
                      titlesByPath[resolvedPath] == nil else {
                    continue
                }
                titlesByPath[resolvedPath] = title
            }
        }

        return titlesByPath
    }

    private static func parseEPUB3NavEntries(from data: Data) -> [(href: String, title: String)] {
        let delegate = EPUB3NavXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return []
        }
        return delegate.tocEntries.isEmpty ? delegate.fallbackEntries : delegate.tocEntries
    }

    private static func parseNCXEntries(from data: Data) -> [(href: String, title: String)] {
        let delegate = EPUB2NCXXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return []
        }
        return delegate.entries
    }

    // MARK: - Internal Models & XML Delegates

    private struct RawManifestItem {
        let id: String
        let href: String
        let mediaType: String
        let properties: String?
    }

    private struct ParsedOPF {
        let title: String?
        let author: String?
        let manifestItems: [RawManifestItem]
        let spineIDRefs: [String]
        let spineTOCID: String?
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
            guard EPUBPackageParser.localName(of: elementName) == "rootfile" else {
                return
            }
            guard let fullPath = EPUBPackageParser.attributeValue(named: "full-path", in: attributeDict)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !fullPath.isEmpty else {
                return
            }
            let mediaType = EPUBPackageParser.attributeValue(named: "media-type", in: attributeDict)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if mediaType == "application/oebps-package+xml", preferredOPFPath == nil {
                preferredOPFPath = fullPath
            } else if fallbackOPFPath == nil {
                fallbackOPFPath = fullPath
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
        private var manifestItems: [RawManifestItem] = []
        private var spineIDRefs: [String] = []
        private var spineTOCID: String?

        func result() -> ParsedOPF {
            ParsedOPF(
                title: title,
                author: author,
                manifestItems: manifestItems,
                spineIDRefs: spineIDRefs,
                spineTOCID: spineTOCID
            )
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let name = EPUBPackageParser.localName(of: elementName)

            switch name {
            case "metadata":
                metadataDepth += 1
            case "manifest":
                manifestDepth += 1
            case "spine":
                spineDepth += 1
                if spineTOCID == nil,
                   let toc = EPUBPackageParser.attributeValue(named: "toc", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !toc.isEmpty {
                    spineTOCID = toc
                }
            case "title" where metadataDepth > 0 && title == nil:
                activeTextField = .title
                textBuffer = ""
            case "creator" where metadataDepth > 0 && author == nil:
                activeTextField = .author
                textBuffer = ""
            case "item" where manifestDepth > 0:
                if let id = EPUBPackageParser.attributeValue(named: "id", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !id.isEmpty,
                   let href = EPUBPackageParser.attributeValue(named: "href", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !href.isEmpty {
                    let mediaType = EPUBPackageParser.attributeValue(named: "media-type", in: attributeDict)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let properties = EPUBPackageParser.attributeValue(named: "properties", in: attributeDict)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    manifestItems.append(
                        RawManifestItem(
                            id: id,
                            href: href,
                            mediaType: mediaType,
                            properties: properties
                        )
                    )
                }
            case "itemref" where spineDepth > 0:
                if let idRef = EPUBPackageParser.attributeValue(named: "idref", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !idRef.isEmpty {
                    spineIDRefs.append(idRef)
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
            let name = EPUBPackageParser.localName(of: elementName)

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

    private final class EPUB3NavXMLDelegate: NSObject, XMLParserDelegate {
        private(set) var tocEntries: [(href: String, title: String)] = []
        private(set) var fallbackEntries: [(href: String, title: String)] = []

        private var navDepth = 0
        private var tocNavDepth = 0
        private var activeHref: String?
        private var activeTitleBuffer = ""
        private var isCollectingFallbackNav = false
        private var hasSeenFallbackNav = false

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let name = EPUBPackageParser.localName(of: elementName)

            if name == "nav" {
                navDepth += 1
                let epubType = EPUBPackageParser.attributeValue(named: "type", in: attributeDict)?
                    .lowercased() ?? ""
                let tokens = epubType.split(whereSeparator: \.isWhitespace)
                if tokens.contains("toc") {
                    tocNavDepth += 1
                } else if !hasSeenFallbackNav {
                    hasSeenFallbackNav = true
                    isCollectingFallbackNav = true
                }
                return
            }

            if name == "a", (tocNavDepth > 0 || isCollectingFallbackNav), activeHref == nil {
                if let href = EPUBPackageParser.attributeValue(named: "href", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !href.isEmpty {
                    activeHref = href
                    activeTitleBuffer = ""
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if activeHref != nil {
                activeTitleBuffer.append(string)
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if activeHref != nil, let text = String(data: CDATABlock, encoding: .utf8) {
                activeTitleBuffer.append(text)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = EPUBPackageParser.localName(of: elementName)

            if name == "a", let href = activeHref {
                if tocNavDepth > 0 {
                    tocEntries.append((href: href, title: activeTitleBuffer))
                } else if isCollectingFallbackNav {
                    fallbackEntries.append((href: href, title: activeTitleBuffer))
                }
                activeHref = nil
                activeTitleBuffer = ""
                return
            }

            if name == "nav" {
                if tocNavDepth > 0 {
                    tocNavDepth -= 1
                }
                if navDepth > 0 {
                    navDepth -= 1
                }
                if navDepth == 0 {
                    isCollectingFallbackNav = false
                }
            }
        }
    }

    private final class EPUB2NCXXMLDelegate: NSObject, XMLParserDelegate {
        private struct NavPointState {
            var title: String?
            var src: String?
            var didEmit = false
        }

        private(set) var entries: [(href: String, title: String)] = []

        private var navPointStack: [NavPointState] = []
        private var navLabelDepth = 0
        private var isInTextElement = false
        private var textBuffer = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String]
        ) {
            let name = EPUBPackageParser.localName(of: elementName)

            switch name {
            case "navpoint":
                navPointStack.append(NavPointState())
            case "navlabel":
                navLabelDepth += 1
            case "text" where navLabelDepth > 0 && !navPointStack.isEmpty:
                isInTextElement = true
                textBuffer = ""
            case "content" where !navPointStack.isEmpty:
                if let src = EPUBPackageParser.attributeValue(named: "src", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !src.isEmpty {
                    let topIndex = navPointStack.count - 1
                    if navPointStack[topIndex].src == nil {
                        navPointStack[topIndex].src = src
                        emitTopIfReady()
                    }
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if isInTextElement {
                textBuffer.append(string)
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if isInTextElement, let text = String(data: CDATABlock, encoding: .utf8) {
                textBuffer.append(text)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let name = EPUBPackageParser.localName(of: elementName)

            switch name {
            case "text" where isInTextElement:
                if !navPointStack.isEmpty {
                    let topIndex = navPointStack.count - 1
                    if navPointStack[topIndex].title == nil {
                        navPointStack[topIndex].title = textBuffer
                        emitTopIfReady()
                    }
                }
                isInTextElement = false
                textBuffer = ""
            case "navlabel" where navLabelDepth > 0:
                navLabelDepth -= 1
            case "navpoint":
                _ = navPointStack.popLast()
            default:
                break
            }
        }

        private func emitTopIfReady() {
            guard !navPointStack.isEmpty else {
                return
            }
            let topIndex = navPointStack.count - 1
            guard !navPointStack[topIndex].didEmit,
                  let title = navPointStack[topIndex].title,
                  let src = navPointStack[topIndex].src else {
                return
            }
            navPointStack[topIndex].didEmit = true
            entries.append((href: src, title: title))
        }
    }
}

final class DecryptedEPUBSession: @unchecked Sendable {
    let bookID: UUID
    let sessionToken: String

    private let lock = NSLock()
    private var _package: EPUBPackage?
    private var _archive: ZIPArchiveReader?
    private var _isClosed = false

    init(bookID: UUID, data: Data) throws {
        let parsed = try EPUBPackageParser.parse(data: data)
        self.bookID = bookID
        self.sessionToken = UUID().uuidString.lowercased()
        self._package = parsed.package
        self._archive = parsed.archive
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isClosed
    }

    var package: EPUBPackage? {
        lock.lock()
        defer { lock.unlock() }
        return _isClosed ? nil : _package
    }

    func resourceData(at archivePath: String, maxBytes: Int = 15 * 1024 * 1024) throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        guard !_isClosed, let archive = _archive else {
            throw VaultError.fileNotFound
        }

        guard let normalized = ZIPArchiveReader.normalizeRelativePath(archivePath),
              archive.containsEntry(named: normalized) else {
            throw VaultError.fileNotFound
        }

        return try archive.extractEntry(named: normalized, maxBytes: maxBytes)
    }

    func close() {
        lock.lock()
        _isClosed = true
        _package = nil
        _archive = nil
        lock.unlock()
    }

    deinit {
        close()
    }
}
