import Foundation
#if canImport(UIKit)
import UIKit
#endif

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
    let outline: [ReaderOutlineItem]

    init(
        title: String?,
        author: String?,
        opfPath: String,
        chapters: [EPUBSpineChapter],
        manifestByPath: [String: EPUBManifestItem],
        outline: [ReaderOutlineItem] = []
    ) {
        self.title = title
        self.author = author
        self.opfPath = opfPath
        self.chapters = chapters
        self.manifestByPath = manifestByPath
        self.outline = outline
    }

    func chapterIndex(forArchivePath path: String) -> Int? {
        guard let normalized = ZIPArchiveReader.normalizeRelativePath(path) else {
            return nil
        }
        return chapters.first(where: { $0.archivePath == normalized })?.index
    }
}

enum EPUBPackageParser {
    private static let maxXMLBytes = 5 * 1024 * 1024
    private static let maxOutlineDepth = 12
    private static let maxOutlineNodes = 5_000

    static func parse(
        data: Data,
        skipFullValidation: Bool = false
    ) throws -> (package: EPUBPackage, archive: ZIPArchiveReader) {
        let validatedTitle: String?
        let validatedAuthor: String?
        if skipFullValidation {
            guard !data.isEmpty else {
                throw VaultError.emptyData
            }
            guard EPUBValidator.hasValidZIPHeader(data) else {
                throw VaultError.invalidEPUBArchive
            }
            validatedTitle = nil
            validatedAuthor = nil
        } else {
            let validated = try EPUBValidator.validate(data)
            validatedTitle = validated.title
            validatedAuthor = validated.author
        }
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

        let parsedTOC = extractTOCData(
            parsedOPF: parsedOPF,
            manifestByID: manifestByID,
            archive: archive
        )

        let metadataTitle = parsedOPF.title ?? validatedTitle

        var chapters: [EPUBSpineChapter] = []
        chapters.reserveCapacity(parsedOPF.spineIDRefs.count)

        for idRef in parsedOPF.spineIDRefs {
            guard let item = manifestByID[idRef],
                  archive.containsEntry(named: item.archivePath) else {
                continue
            }
            let mediaType = item.mediaType.isEmpty ? "application/xhtml+xml" : item.mediaType
            let resolvedTitle = resolveSpineChapterTitle(
                manifestItem: item,
                tocTitle: parsedTOC.chapterTitlesByPath[item.archivePath],
                metadataTitle: metadataTitle,
                archive: archive
            )
            let chapter = EPUBSpineChapter(
                index: chapters.count,
                idRef: idRef,
                archivePath: item.archivePath,
                mediaType: mediaType,
                title: resolvedTitle
            )
            chapters.append(chapter)
        }

        guard !chapters.isEmpty else {
            throw VaultError.emptyEPUBSpine
        }

        let outline = buildOutline(from: parsedTOC, chapters: chapters)

        let package = EPUBPackage(
            title: metadataTitle,
            author: parsedOPF.author ?? validatedAuthor,
            opfPath: opfPath,
            chapters: chapters,
            manifestByPath: manifestByPath,
            outline: outline
        )

        return (package: package, archive: archive)
    }

    static func extractFragment(from href: String) -> String? {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            return nil
        }
        let rawFragment = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawFragment.isEmpty, !rawFragment.contains("\0") else {
            return nil
        }
        let decoded = (rawFragment.removingPercentEncoding ?? rawFragment)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty, !decoded.contains("\0") else {
            return nil
        }
        return decoded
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

    private struct RawOutlineNode {
        let title: String
        let href: String?
        let children: [RawOutlineNode]
    }

    private struct ParsedTOCSource {
        let baseArchivePath: String
        let nodes: [RawOutlineNode]
    }

    private struct ParsedTOCData {
        let chapterTitlesByPath: [String: String]
        let epub3Nav: ParsedTOCSource?
        let epub2NCX: ParsedTOCSource?
    }

    private static func extractTOCData(
        parsedOPF: ParsedOPF,
        manifestByID: [String: EPUBManifestItem],
        archive: ZIPArchiveReader
    ) -> ParsedTOCData {
        var titlesByPath: [String: String] = [:]
        var epub3Nav: ParsedTOCSource?
        var epub2NCX: ParsedTOCSource?

        // 1. Prefer EPUB 3 Navigation Document (`properties` containing "nav")
        if let navItem = manifestByID.values.first(where: { item in
            guard let properties = item.properties else {
                return false
            }
            return properties.split(whereSeparator: \.isWhitespace).contains("nav")
        }),
           archive.containsEntry(named: navItem.archivePath),
           let navData = try? archive.extractEntry(named: navItem.archivePath, maxBytes: maxXMLBytes) {
            let navNodes = parseEPUB3NavTree(from: navData)
            if !navNodes.isEmpty {
                epub3Nav = ParsedTOCSource(baseArchivePath: navItem.archivePath, nodes: navNodes)
                collectChapterTitles(
                    from: navNodes,
                    relativeTo: navItem.archivePath,
                    into: &titlesByPath
                )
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
            let ncxNodes = parseNCXTree(from: ncxData)
            if !ncxNodes.isEmpty {
                epub2NCX = ParsedTOCSource(baseArchivePath: ncxItem.archivePath, nodes: ncxNodes)
                collectChapterTitles(
                    from: ncxNodes,
                    relativeTo: ncxItem.archivePath,
                    into: &titlesByPath
                )
            }
        }

        return ParsedTOCData(
            chapterTitlesByPath: titlesByPath,
            epub3Nav: epub3Nav,
            epub2NCX: epub2NCX
        )
    }

    private static func collectChapterTitles(
        from nodes: [RawOutlineNode],
        relativeTo baseArchivePath: String,
        into titlesByPath: inout [String: String]
    ) {
        for node in nodes {
            if let href = node.href,
               let resolvedPath = resolveRelativeArchivePath(href, relativeTo: baseArchivePath),
               let title = normalizedTitle(node.title),
               titlesByPath[resolvedPath] == nil {
                titlesByPath[resolvedPath] = title
            }
            if !node.children.isEmpty {
                collectChapterTitles(
                    from: node.children,
                    relativeTo: baseArchivePath,
                    into: &titlesByPath
                )
            }
        }
    }

    private static func buildOutline(
        from tocData: ParsedTOCData,
        chapters: [EPUBSpineChapter]
    ) -> [ReaderOutlineItem] {
        var chapterIndexByPath: [String: Int] = [:]
        chapterIndexByPath.reserveCapacity(chapters.count)
        for chapter in chapters where chapterIndexByPath[chapter.archivePath] == nil {
            chapterIndexByPath[chapter.archivePath] = chapter.index
        }

        if let epub3Nav = tocData.epub3Nav {
            var count = 0
            let items = buildOutlineItems(
                from: epub3Nav.nodes,
                relativeTo: epub3Nav.baseArchivePath,
                chapterIndexByPath: chapterIndexByPath,
                level: 0,
                pathPrefix: "nav",
                nodeCount: &count
            )
            if !items.isEmpty {
                return items
            }
        }

        if let epub2NCX = tocData.epub2NCX {
            var count = 0
            let items = buildOutlineItems(
                from: epub2NCX.nodes,
                relativeTo: epub2NCX.baseArchivePath,
                chapterIndexByPath: chapterIndexByPath,
                level: 0,
                pathPrefix: "ncx",
                nodeCount: &count
            )
            if !items.isEmpty {
                return items
            }
        }

        return buildSpineFallbackOutline(from: chapters)
    }

    private static let chapterHTMLTitleRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "<title\\b[^>]*?(?<!/)>(.*?)</title>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let chapterHTMLH1Regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "<h1\\b[^>]*?(?<!/)>(.*?)</h1>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let chapterHTMLH2Regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "<h2\\b[^>]*?(?<!/)>(.*?)</h2>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let epubTypeAttributeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "epub:type\\s*=\\s*[\"']([^\"']+)[\"']",
        options: [.caseInsensitive]
    )

    private static let maxExtractedSectionTitleLength = 120
    private static let maxChapterTitleExtractBytes = 512 * 1024
    private static let maxChapterHeaderInspectBytes = 65_536

    private static func isHTMLChapterMediaType(_ mediaType: String) -> Bool {
        let normalized = mediaType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty {
            return true
        }
        return normalized == "application/xhtml+xml"
            || normalized == "text/html"
            || normalized == "application/html"
    }

    private static func resolveSpineChapterTitle(
        manifestItem: EPUBManifestItem,
        tocTitle: String?,
        metadataTitle: String?,
        archive: ZIPArchiveReader
    ) -> String? {
        // 1. Prefer TOC title (zero extra XHTML reads when present)
        if let tocTitle, let normalized = normalizedTitle(tocTitle) {
            return normalized
        }

        // Skip extracting non-HTML spine items (e.g. SVG/image cover pages)
        guard isHTMLChapterMediaType(manifestItem.mediaType) else {
            return resolveSemanticSectionTitle(
                manifestItem: manifestItem,
                epubTypes: []
            )
        }

        // Load chapter XHTML once for heading / <title> / epub:type inspection
        let html = loadChapterHTML(at: manifestItem.archivePath, in: archive)

        // 2. HTML <h1> / <h2> heading
        if let html, let heading = extractChapterHeading(fromHTML: html) {
            return heading
        }

        // 3. HTML <title> (ignoring generic filenames and duplicates of the book's own metadata title)
        if let html, let htmlTitle = extractChapterHTMLTitle(
            fromHTML: html,
            archivePath: manifestItem.archivePath,
            metadataTitle: metadataTitle
        ) {
            return htmlTitle
        }

        // 4. Front/back-matter semantic fallback from OPF id, href basename, properties, or epub:type
        let epubTypes = html.map(extractEPUBTypes(fromHTML:)) ?? []
        if let semanticTitle = resolveSemanticSectionTitle(
            manifestItem: manifestItem,
            epubTypes: epubTypes
        ) {
            return semanticTitle
        }

        // 5. Otherwise nil
        return nil
    }

    private static func loadChapterHTML(
        at archivePath: String,
        in archive: ZIPArchiveReader
    ) -> String? {
        guard archive.containsEntry(named: archivePath),
              let data = try? archive.extractEntry(
                named: archivePath,
                maxBytes: maxChapterTitleExtractBytes
              ) else {
            return nil
        }
        return decodeChapterHeaderPrefix(from: data)
    }

    private static func decodeChapterHeaderPrefix(from data: Data) -> String? {
        let slice: Data
        if data.count <= maxChapterHeaderInspectBytes {
            slice = data
        } else {
            var end = data.index(data.startIndex, offsetBy: maxChapterHeaderInspectBytes)
            if (data[end] & 0xC0) == 0x80 {
                var steps = 0
                while steps < 4 && end > data.startIndex {
                    end = data.index(before: end)
                    steps += 1
                    if (data[end] & 0xC0) != 0x80 {
                        break
                    }
                }
            }
            slice = data[data.startIndex..<end]
        }
        return String(data: slice, encoding: .utf8)
            ?? String(data: slice, encoding: .isoLatin1)
    }

    private static func extractChapterHeading(fromHTML html: String) -> String? {
        let searchWindow = html.utf16.count <= 32_768 ? html : String(html.prefix(32_768))
        let nsWindow = searchWindow as NSString
        let searchRange = NSRange(location: 0, length: nsWindow.length)

        for regex in [chapterHTMLH1Regex, chapterHTMLH2Regex].compactMap({ $0 }) {
            var found: String?
            regex.enumerateMatches(in: searchWindow, options: [], range: searchRange) { match, _, stop in
                guard let match, match.numberOfRanges > 1 else {
                    return
                }
                let captureRange = match.range(at: 1)
                guard captureRange.location != NSNotFound, captureRange.length > 0 else {
                    return
                }
                let rawInner = nsWindow.substring(with: captureRange)
                let plain = BookSearchEngine.extractPlainText(fromHTML: rawInner)
                if let candidate = normalizedTitle(plain),
                   candidate.count <= maxExtractedSectionTitleLength {
                    found = candidate
                    stop.pointee = true
                }
            }
            if let found {
                return found
            }
        }
        return nil
    }

    private static func extractEPUBTypes(fromHTML html: String) -> [String] {
        guard let regex = epubTypeAttributeRegex else {
            return []
        }
        let searchWindow = html.utf16.count <= 16_384 ? html : String(html.prefix(16_384))
        let nsWindow = searchWindow as NSString
        let searchRange = NSRange(location: 0, length: nsWindow.length)
        let matches = regex.matches(in: searchWindow, options: [], range: searchRange)
        var values: [String] = []
        values.reserveCapacity(matches.count)
        for match in matches where match.numberOfRanges > 1 {
            let captureRange = match.range(at: 1)
            if captureRange.location != NSNotFound, captureRange.length > 0 {
                values.append(nsWindow.substring(with: captureRange))
            }
        }
        return values
    }

    private static func resolveSemanticSectionTitle(
        manifestItem: EPUBManifestItem,
        epubTypes: [String]
    ) -> String? {
        let lastComponent = (manifestItem.archivePath as NSString).lastPathComponent
        let hrefBasename = (lastComponent as NSString).deletingPathExtension

        var sources: [String] = [manifestItem.id, hrefBasename]
        if let properties = manifestItem.properties, !properties.isEmpty {
            sources.append(properties)
        }
        sources.append(contentsOf: epubTypes)

        let foldedSources = sources.map { source in
            source.folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
        }

        var tokens: [String] = []
        var adjacentPairs = Set<String>()
        for folded in foldedSources {
            let sourceTokens = folded
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { !$0.isEmpty }
            tokens.append(contentsOf: sourceTokens)
            if sourceTokens.count >= 2 {
                for idx in 0..<(sourceTokens.count - 1) {
                    adjacentPairs.insert("\(sourceTokens[idx])-\(sourceTokens[idx + 1])")
                }
            }
        }

        guard !tokens.isEmpty else {
            return nil
        }

        let tokenSet = Set(tokens)

        func hasToken(_ candidates: String...) -> Bool {
            candidates.contains(where: { tokenSet.contains($0) })
        }

        func hasTokenPrefix(_ prefixes: String...) -> Bool {
            tokens.contains { token in
                prefixes.contains(where: { token.hasPrefix($0) })
            }
        }

        func hasPair(_ pairs: String...) -> Bool {
            pairs.contains(where: { adjacentPairs.contains($0) })
        }

        if hasToken("cover", "couverture", "coverpage", "frontcover") {
            return "Couverture"
        }
        if hasToken("titlepage", "halftitle", "titre")
            || hasPair("title-page", "half-title") {
            return "Page de titre"
        }
        if hasToken("copyright", "colophon", "imprint", "legal", "mentions")
            || hasTokenPrefix("copyright", "colophon", "mention") {
            return "Mentions légales"
        }
        if hasToken("dedication", "dedicace") {
            return "Dédicace"
        }
        if hasToken("prologue") {
            return "Prologue"
        }
        if hasToken("introduction") {
            return "Introduction"
        }
        if hasToken("preface", "foreword", "avantpropos")
            || hasPair("avant-propos") {
            return "Préface"
        }
        if hasToken("epigraph", "exergue") {
            return "Exergue"
        }
        if hasToken("toc", "nav", "contents", "sommaire", "tableofcontents") {
            return "Sommaire"
        }
        if hasTokenPrefix("acknowledg", "remerciement") {
            return "Remerciements"
        }
        if hasToken("epilogue") {
            return "Épilogue"
        }
        if hasToken("postface", "afterword") {
            return "Postface"
        }
        if hasToken("appendix", "appendices", "annexe", "annexes") {
            return "Annexes"
        }
        if hasToken("glossary", "glossaire", "lexique") {
            return "Glossaire"
        }
        if hasToken("map", "maps", "carte", "cartes") {
            return "Carte"
        }

        return nil
    }

    private static func buildSpineFallbackOutline(
        from chapters: [EPUBSpineChapter]
    ) -> [ReaderOutlineItem] {
        chapters.enumerated().map { index, chapter in
            let resolvedTitle = chapter.title.flatMap(normalizedTitle) ?? "Section \(index + 1)"

            return ReaderOutlineItem(
                id: "epub-spine.\(index)",
                title: resolvedTitle,
                level: 0,
                destination: .epubChapter(chapterIndex: chapter.index, fragment: nil),
                pageNumberDisplay: nil,
                children: []
            )
        }
    }

    private static func extractChapterHTMLTitle(
        fromHTML html: String,
        archivePath: String,
        metadataTitle: String? = nil
    ) -> String? {
        guard let regex = chapterHTMLTitleRegex else {
            return nil
        }

        let headWindow = html.utf16.count <= 16_384 ? html : String(html.prefix(16_384))
        let nsWindow = headWindow as NSString
        let searchRange = NSRange(location: 0, length: nsWindow.length)
        guard let match = regex.firstMatch(in: headWindow, options: [], range: searchRange),
              match.numberOfRanges > 1 else {
            return nil
        }

        let captureRange = match.range(at: 1)
        guard captureRange.location != NSNotFound, captureRange.length > 0 else {
            return nil
        }

        let rawTitle = nsWindow.substring(with: captureRange)
        let decoded = BookSearchEngine.extractPlainText(fromHTML: rawTitle)
        guard let candidate = normalizedTitle(decoded),
              candidate.count <= maxExtractedSectionTitleLength,
              !isGenericFilenameTitle(candidate, archivePath: archivePath) else {
            return nil
        }

        if let metadataTitle,
           let normalizedBookTitle = normalizedTitle(metadataTitle),
           candidate.caseInsensitiveCompare(normalizedBookTitle) == .orderedSame {
            return nil
        }

        return candidate
    }

    private static func isGenericFilenameTitle(_ title: String, archivePath: String) -> Bool {
        let lower = title.lowercased()
        let filenameExtensions = [".xhtml", ".html", ".htm", ".xml"]
        if filenameExtensions.contains(where: { lower.hasSuffix($0) }) {
            return true
        }

        if !title.contains(" ") {
            let lastComponent = (archivePath as NSString).lastPathComponent.lowercased()
            let stem = (lastComponent as NSString).deletingPathExtension
            if lower == lastComponent
                || (!stem.isEmpty && lower == stem)
                || lower == "index"
                || lower == "untitled"
                || lower == "unknown" {
                return true
            }
        }

        return false
    }

    private static func buildOutlineItems(
        from rawNodes: [RawOutlineNode],
        relativeTo baseArchivePath: String,
        chapterIndexByPath: [String: Int],
        level: Int,
        pathPrefix: String,
        nodeCount: inout Int
    ) -> [ReaderOutlineItem] {
        guard level < maxOutlineDepth, nodeCount < maxOutlineNodes else {
            return []
        }

        var items: [ReaderOutlineItem] = []
        for (index, rawNode) in rawNodes.enumerated() {
            guard nodeCount < maxOutlineNodes else {
                break
            }

            let childPathPrefix = "\(pathPrefix).\(index)"
            let destination: ReaderOutlineDestination?
            if let href = rawNode.href,
               let resolvedPath = resolveRelativeArchivePath(href, relativeTo: baseArchivePath),
               let chapterIndex = chapterIndexByPath[resolvedPath] {
                destination = .epubChapter(
                    chapterIndex: chapterIndex,
                    fragment: extractFragment(from: href)
                )
            } else {
                destination = nil
            }

            guard let title = normalizedTitle(rawNode.title) else {
                if !rawNode.children.isEmpty {
                    let promoted = buildOutlineItems(
                        from: rawNode.children,
                        relativeTo: baseArchivePath,
                        chapterIndexByPath: chapterIndexByPath,
                        level: level,
                        pathPrefix: childPathPrefix,
                        nodeCount: &nodeCount
                    )
                    items.append(contentsOf: promoted)
                }
                continue
            }

            let countBeforeChildren = nodeCount
            // Reserve 1 slot for this node if we end up keeping it
            nodeCount += 1
            let children = buildOutlineItems(
                from: rawNode.children,
                relativeTo: baseArchivePath,
                chapterIndexByPath: chapterIndexByPath,
                level: level + 1,
                pathPrefix: childPathPrefix,
                nodeCount: &nodeCount
            )

            guard destination != nil || !children.isEmpty else {
                nodeCount = countBeforeChildren
                continue
            }

            items.append(
                ReaderOutlineItem(
                    id: "epub-\(childPathPrefix)",
                    title: title,
                    level: level,
                    destination: destination,
                    pageNumberDisplay: nil,
                    children: children
                )
            )
        }

        return items
    }

    private static func parseEPUB3NavTree(from data: Data) -> [RawOutlineNode] {
        let delegate = EPUB3NavXMLDelegate(
            maxDepth: maxOutlineDepth,
            maxNodes: maxOutlineNodes
        )
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return []
        }
        return delegate.tocRoots.isEmpty ? delegate.fallbackRoots : delegate.tocRoots
    }

    private static func parseNCXTree(from data: Data) -> [RawOutlineNode] {
        let delegate = EPUB2NCXXMLDelegate(
            maxDepth: maxOutlineDepth,
            maxNodes: maxOutlineNodes
        )
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            return []
        }
        return delegate.roots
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
        private enum LabelCollectionMode {
            case anchor(depth: Int)
            case span(depth: Int)
        }

        private struct LIFrame {
            var title: String?
            var href: String?
            var children: [RawOutlineNode] = []
            let isRecorded: Bool
        }

        private(set) var tocRoots: [RawOutlineNode] = []
        private(set) var fallbackRoots: [RawOutlineNode] = []

        private let maxDepth: Int
        private let maxNodes: Int

        private var navDepth = 0
        private var tocNavDepth = 0
        private var isCollectingFallbackNav = false
        private var hasSeenFallbackNav = false
        private var totalCreatedNodes = 0

        private var liStack: [LIFrame] = []
        private var labelMode: LabelCollectionMode?
        private var activeHref: String?
        private var activeTitleBuffer = ""

        init(maxDepth: Int, maxNodes: Int) {
            self.maxDepth = maxDepth
            self.maxNodes = maxNodes
        }

        private var isInActiveNav: Bool {
            tocNavDepth > 0 || isCollectingFallbackNav
        }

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

            guard isInActiveNav else {
                return
            }

            if name == "li" {
                let canRecord = liStack.count < maxDepth && totalCreatedNodes < maxNodes
                if canRecord {
                    totalCreatedNodes += 1
                }
                liStack.append(LIFrame(isRecorded: canRecord))
                return
            }

            if let mode = labelMode {
                switch mode {
                case .anchor(let depth) where name == "a":
                    labelMode = .anchor(depth: depth + 1)
                case .span(let depth) where name == "span":
                    labelMode = .span(depth: depth + 1)
                default:
                    break
                }
                return
            }

            guard let currentFrame = liStack.last,
                  currentFrame.isRecorded,
                  currentFrame.title == nil,
                  currentFrame.href == nil else {
                return
            }

            if name == "a" {
                if let href = EPUBPackageParser.attributeValue(named: "href", in: attributeDict)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !href.isEmpty {
                    activeHref = href
                    activeTitleBuffer = ""
                    labelMode = .anchor(depth: 1)
                }
            } else if name == "span" {
                activeHref = nil
                activeTitleBuffer = ""
                labelMode = .span(depth: 1)
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if labelMode != nil {
                activeTitleBuffer.append(string)
            }
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if labelMode != nil, let text = String(data: CDATABlock, encoding: .utf8) {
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

            if let mode = labelMode {
                switch mode {
                case .anchor(let depth) where name == "a":
                    if depth > 1 {
                        labelMode = .anchor(depth: depth - 1)
                    } else {
                        if !liStack.isEmpty {
                            let topIndex = liStack.count - 1
                            liStack[topIndex].href = activeHref
                            liStack[topIndex].title = activeTitleBuffer
                        }
                        activeHref = nil
                        activeTitleBuffer = ""
                        labelMode = nil
                    }
                    return
                case .span(let depth) where name == "span":
                    if depth > 1 {
                        labelMode = .span(depth: depth - 1)
                    } else {
                        if !liStack.isEmpty {
                            let topIndex = liStack.count - 1
                            liStack[topIndex].title = activeTitleBuffer
                        }
                        activeHref = nil
                        activeTitleBuffer = ""
                        labelMode = nil
                    }
                    return
                default:
                    break
                }
            }

            if name == "li", isInActiveNav, let frame = liStack.popLast() {
                if frame.isRecorded {
                    let node = RawOutlineNode(
                        title: frame.title ?? "",
                        href: frame.href,
                        children: frame.children
                    )
                    if !liStack.isEmpty {
                        liStack[liStack.count - 1].children.append(node)
                    } else if tocNavDepth > 0 {
                        tocRoots.append(node)
                    } else if isCollectingFallbackNav {
                        fallbackRoots.append(node)
                    }
                }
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
                    liStack.removeAll()
                    labelMode = nil
                    activeHref = nil
                    activeTitleBuffer = ""
                }
            }
        }
    }

    private final class EPUB2NCXXMLDelegate: NSObject, XMLParserDelegate {
        private struct NavPointState {
            var title: String?
            var src: String?
            var children: [RawOutlineNode] = []
            let isRecorded: Bool
        }

        private(set) var roots: [RawOutlineNode] = []

        private let maxDepth: Int
        private let maxNodes: Int

        private var navPointStack: [NavPointState] = []
        private var navLabelDepth = 0
        private var isInTextElement = false
        private var textBuffer = ""
        private var totalCreatedNodes = 0

        init(maxDepth: Int, maxNodes: Int) {
            self.maxDepth = maxDepth
            self.maxNodes = maxNodes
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
            case "navpoint":
                let canRecord = navPointStack.count < maxDepth && totalCreatedNodes < maxNodes
                if canRecord {
                    totalCreatedNodes += 1
                }
                navPointStack.append(NavPointState(isRecorded: canRecord))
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
                    }
                }
                isInTextElement = false
                textBuffer = ""
            case "navlabel" where navLabelDepth > 0:
                navLabelDepth -= 1
            case "navpoint":
                if let frame = navPointStack.popLast(), frame.isRecorded {
                    let node = RawOutlineNode(
                        title: frame.title ?? "",
                        href: frame.src,
                        children: frame.children
                    )
                    if !navPointStack.isEmpty {
                        navPointStack[navPointStack.count - 1].children.append(node)
                    } else {
                        roots.append(node)
                    }
                }
            default:
                break
            }
        }
    }
}

final class DecryptedEPUBSession: @unchecked Sendable {
    struct PreparedChapterResource: Equatable, Sendable {
        let data: Data
        let contentType: String
    }

    private struct PreparedChapterCacheKey: Hashable {
        let archivePath: String
        let typography: EPUBTypographySettings
    }

    private static let maxPreparedChapterCacheEntries = 6

    let bookID: UUID
    let sessionToken: String

    private let lock = NSLock()
    private var _package: EPUBPackage?
    private var _archive: ZIPArchiveReader?
    private var _isClosed = false
    private var _preparedChapterCache: [PreparedChapterCacheKey: PreparedChapterResource] = [:]
    private var _preparedChapterCacheOrder: [PreparedChapterCacheKey] = []
    private var _memoryWarningObserver: NSObjectProtocol?

    init(bookID: UUID, data: Data, skipFullValidation: Bool = false) throws {
        let parsed = try EPUBPackageParser.parse(
            data: data,
            skipFullValidation: skipFullValidation
        )
        self.bookID = bookID
        self.sessionToken = UUID().uuidString.lowercased()
        self._package = parsed.package
        self._archive = parsed.archive

        #if canImport(UIKit)
        self._memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearPreparedChapterCache()
        }
        #endif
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
        let archive: ZIPArchiveReader
        lock.lock()
        guard !_isClosed, let activeArchive = _archive else {
            lock.unlock()
            throw VaultError.fileNotFound
        }
        archive = activeArchive
        lock.unlock()

        guard let normalized = ZIPArchiveReader.normalizeRelativePath(archivePath),
              archive.containsEntry(named: normalized) else {
            throw VaultError.fileNotFound
        }

        return try archive.extractEntry(named: normalized, maxBytes: maxBytes)
    }

    func cachedPreparedChapter(
        at archivePath: String,
        typography: EPUBTypographySettings
    ) -> PreparedChapterResource? {
        guard let normalized = ZIPArchiveReader.normalizeRelativePath(archivePath) else {
            return nil
        }
        let key = PreparedChapterCacheKey(archivePath: normalized, typography: typography)
        lock.lock()
        defer { lock.unlock() }
        guard !_isClosed else {
            return nil
        }
        return _preparedChapterCache[key]
    }

    func storePreparedChapter(
        _ resource: PreparedChapterResource,
        at archivePath: String,
        typography: EPUBTypographySettings
    ) {
        guard let normalized = ZIPArchiveReader.normalizeRelativePath(archivePath) else {
            return
        }
        let key = PreparedChapterCacheKey(archivePath: normalized, typography: typography)
        lock.lock()
        defer { lock.unlock() }
        guard !_isClosed else {
            return
        }
        if _preparedChapterCache[key] == nil {
            if _preparedChapterCacheOrder.count >= Self.maxPreparedChapterCacheEntries {
                let oldest = _preparedChapterCacheOrder.removeFirst()
                _preparedChapterCache.removeValue(forKey: oldest)
            }
            _preparedChapterCacheOrder.append(key)
        }
        _preparedChapterCache[key] = resource
    }

    func clearPreparedChapterCache() {
        lock.lock()
        _preparedChapterCache.removeAll()
        _preparedChapterCacheOrder.removeAll()
        lock.unlock()
    }

    internal var preparedChapterCacheCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _preparedChapterCache.count
    }

    func close() {
        let observerToRemove: NSObjectProtocol?
        lock.lock()
        _isClosed = true
        _package = nil
        _archive = nil
        _preparedChapterCache.removeAll()
        _preparedChapterCacheOrder.removeAll()
        observerToRemove = _memoryWarningObserver
        _memoryWarningObserver = nil
        lock.unlock()

        if let observerToRemove {
            NotificationCenter.default.removeObserver(observerToRemove)
        }
    }

    deinit {
        close()
    }
}
