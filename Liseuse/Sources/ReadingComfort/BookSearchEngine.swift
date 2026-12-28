import Foundation

enum BookSearchTarget: Equatable, Hashable, Sendable {
    case pdf(pageIndex: Int, matchRangeLocation: Int, matchRangeLength: Int)
    case epub(chapterIndex: Int, occurrenceIndexInChapter: Int, query: String)
}

struct BookSearchResult: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let locationLabel: String
    let excerptBefore: String
    let matchedText: String
    let excerptAfter: String
    let target: BookSearchTarget
}

enum BookSearchEngine {
    static let defaultMaxResults = 200
    static let defaultMaxMatchesPerSection = 30

    private static let snippetBeforeCharLimit = 45
    private static let snippetAfterCharLimit = 55
    private static let rawWindowBeforeUTF16 = 96
    private static let rawWindowAfterUTF16 = 112

    private static let blockTagNames: Set<String> = [
        "address", "article", "aside", "blockquote", "body", "br", "caption",
        "dd", "div", "dl", "dt", "figcaption", "figure", "footer",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li", "main",
        "nav", "ol", "p", "pre", "section", "table", "tbody", "td", "tfoot",
        "th", "thead", "title", "tr", "ul"
    ]

    private static let rawTextBlockTags: Set<String> = [
        "head", "script", "style"
    ]

    static func normalizeQuery(_ rawQuery: String) -> String {
        collapseWhitespace(rawQuery)
    }

    static func extractPlainText(fromHTML html: String) -> String {
        guard !html.isEmpty else {
            return ""
        }

        let scalars = Array(html.unicodeScalars)
        let count = scalars.count
        var output = String.UnicodeScalarView()
        output.reserveCapacity(count / 2)
        var pendingSpace = false
        var hasOutput = false

        func emitSpace() {
            if hasOutput {
                pendingSpace = true
            }
        }

        func emitScalar(_ scalar: Unicode.Scalar) {
            if isWhitespaceScalar(scalar) {
                if hasOutput {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.append(scalar)
                hasOutput = true
            }
        }

        var i = 0
        while i < count {
            let scalar = scalars[i]

            if scalar == "<" {
                if matchesASCII(scalars, at: i, literal: "<!--") {
                    i += 4
                    while i < count {
                        if matchesASCII(scalars, at: i, literal: "-->") {
                            i += 3
                            break
                        }
                        i += 1
                    }
                    continue
                }

                if matchesASCII(scalars, at: i, literal: "<![CDATA[") {
                    i += 9
                    while i < count {
                        if matchesASCII(scalars, at: i, literal: "]]>") {
                            i += 3
                            break
                        }
                        emitScalar(scalars[i])
                        i += 1
                    }
                    continue
                }

                var j = i + 1
                var isClosing = false
                if j < count && scalars[j] == "/" {
                    isClosing = true
                    j += 1
                }

                var tagNameScalars: [Unicode.Scalar] = []
                while j < count && isTagNameScalar(scalars[j]) {
                    tagNameScalars.append(lowercaseASCII(scalars[j]))
                    j += 1
                }
                let tagName = String(String.UnicodeScalarView(tagNameScalars))

                var quote: Unicode.Scalar?
                var lastNonSpaceBeforeClose: Unicode.Scalar?
                while j < count {
                    let current = scalars[j]
                    if let activeQuote = quote {
                        if current == activeQuote {
                            quote = nil
                        }
                    } else {
                        if current == "\"" || current == "'" {
                            quote = current
                        } else if current == ">" {
                            j += 1
                            break
                        } else if !isASCIIWhitespace(current) {
                            lastNonSpaceBeforeClose = current
                        }
                    }
                    j += 1
                }

                let isSelfClosing = (lastNonSpaceBeforeClose == "/")
                i = j

                if !isClosing && !isSelfClosing && rawTextBlockTags.contains(tagName) {
                    i = skipUntilClosingTag(named: tagName, in: scalars, from: i)
                    emitSpace()
                } else if blockTagNames.contains(tagName) {
                    emitSpace()
                }
                continue
            }

            if scalar == "&" {
                let maxEnd = min(count, i + 16)
                var semiIndex: Int?
                var k = i + 1
                while k < maxEnd {
                    let candidate = scalars[k]
                    if candidate == ";" {
                        semiIndex = k
                        break
                    }
                    if candidate == "&" || candidate == "<" || isASCIIWhitespace(candidate) {
                        break
                    }
                    k += 1
                }

                if let semiIndex, semiIndex > i + 1 {
                    let entity = String(String.UnicodeScalarView(scalars[(i + 1)..<semiIndex]))
                    if let decoded = decodeHTMLEntity(entity) {
                        for decodedScalar in decoded.unicodeScalars {
                            emitScalar(decodedScalar)
                        }
                        i = semiIndex + 1
                        continue
                    }
                }

                emitScalar("&")
                i += 1
                continue
            }

            emitScalar(scalar)
            i += 1
        }

        return String(output)
    }

    static func searchPDF(
        pageCount: Int,
        query: String,
        maxResults: Int = defaultMaxResults,
        maxMatchesPerPage: Int = defaultMaxMatchesPerSection,
        pageTextProvider: @Sendable (Int) async -> String?
    ) async throws -> [BookSearchResult] {
        let normalizedQuery = normalizeQuery(query)
        let searchableQuery = unfoldSearchLigatures(normalizedQuery)
        guard !searchableQuery.isEmpty,
              pageCount > 0,
              maxResults > 0,
              maxMatchesPerPage > 0 else {
            return []
        }

        var results: [BookSearchResult] = []
        let searchOptions: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        for pageIndex in 0..<pageCount {
            try Task.checkCancellation()
            await Task.yield()

            guard results.count < maxResults else {
                break
            }

            guard let rawPageText = await pageTextProvider(pageIndex),
                  !rawPageText.isEmpty else {
                continue
            }

            try Task.checkCancellation()

            let projection = buildSearchProjection(from: rawPageText)
            let searchableLength = projection.searchableNSString.length
            guard searchableLength > 0 else {
                continue
            }

            let rawLengthTotal = (rawPageText as NSString).length
            let collapsedLengthTotal = projection.collapsedNSString.length
            var searchLocation = 0
            var matchesOnPage = 0

            while searchLocation < searchableLength,
                  matchesOnPage < maxMatchesPerPage,
                  results.count < maxResults {
                let remainingRange = NSRange(
                    location: searchLocation,
                    length: searchableLength - searchLocation
                )
                let searchableMatchRange = projection.searchableNSString.range(
                    of: searchableQuery,
                    options: searchOptions,
                    range: remainingRange
                )
                guard searchableMatchRange.location != NSNotFound,
                      searchableMatchRange.length > 0 else {
                    break
                }

                let startIndex = searchableMatchRange.location
                let endIndex = startIndex + searchableMatchRange.length - 1
                guard startIndex >= 0,
                      endIndex < projection.rawStartOffsets.count,
                      endIndex < projection.rawEndOffsets.count,
                      endIndex < projection.collapsedStartOffsets.count,
                      endIndex < projection.collapsedEndOffsets.count else {
                    break
                }

                let rawLocation = projection.rawStartOffsets[startIndex]
                let rawEnd = projection.rawEndOffsets[endIndex]
                let rawLength = max(1, rawEnd - rawLocation)
                guard rawLocation >= 0,
                      rawLocation < rawLengthTotal,
                      rawLocation + rawLength <= rawLengthTotal else {
                    searchLocation = startIndex + max(1, searchableMatchRange.length)
                    continue
                }

                let collapsedLocation = projection.collapsedStartOffsets[startIndex]
                let collapsedEnd = projection.collapsedEndOffsets[endIndex]
                let collapsedLength = max(1, collapsedEnd - collapsedLocation)
                guard collapsedLocation >= 0,
                      collapsedLocation + collapsedLength <= collapsedLengthTotal else {
                    searchLocation = startIndex + max(1, searchableMatchRange.length)
                    continue
                }

                let collapsedMatchRange = NSRange(
                    location: collapsedLocation,
                    length: collapsedLength
                )
                let snippet = buildSnippet(
                    in: projection.collapsedNSString,
                    matchRange: collapsedMatchRange
                )
                results.append(
                    BookSearchResult(
                        id: "pdf-\(pageIndex)-\(rawLocation)-\(rawLength)",
                        locationLabel: "Page \(pageIndex + 1)",
                        excerptBefore: snippet.before,
                        matchedText: snippet.match,
                        excerptAfter: snippet.after,
                        target: .pdf(
                            pageIndex: pageIndex,
                            matchRangeLocation: rawLocation,
                            matchRangeLength: rawLength
                        )
                    )
                )

                matchesOnPage += 1
                searchLocation = startIndex + max(1, searchableMatchRange.length)
            }
        }

        return results
    }

    static func searchEPUB(
        session: DecryptedEPUBSession,
        query: String,
        maxResults: Int = defaultMaxResults,
        maxMatchesPerChapter: Int = defaultMaxMatchesPerSection,
        cachedChapterTexts: [Int: String] = [:]
    ) async throws -> (results: [BookSearchResult], chapterTexts: [Int: String]) {
        let normalizedQuery = normalizeQuery(query)
        let searchableQuery = unfoldSearchLigatures(normalizedQuery)
        var updatedCache = cachedChapterTexts

        guard !searchableQuery.isEmpty,
              maxResults > 0,
              maxMatchesPerChapter > 0,
              let package = session.package else {
            return ([], updatedCache)
        }

        var results: [BookSearchResult] = []
        let searchOptions: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

        for chapter in package.chapters {
            try Task.checkCancellation()
            await Task.yield()

            guard results.count < maxResults else {
                break
            }

            let plainText: String
            if let cached = updatedCache[chapter.index] {
                plainText = cached
            } else if let data = try? session.resourceData(at: chapter.archivePath),
                      let html = String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .isoLatin1) {
                let extracted = extractPlainText(fromHTML: html)
                updatedCache[chapter.index] = extracted
                plainText = extracted
            } else {
                continue
            }

            guard !plainText.isEmpty else {
                continue
            }

            let projection = buildSearchProjection(from: plainText)
            let searchableLength = projection.searchableNSString.length
            guard searchableLength > 0 else {
                continue
            }

            let collapsedLengthTotal = projection.collapsedNSString.length
            var searchLocation = 0
            var occurrenceIndex = 0

            let locationLabel: String
            if let rawTitle = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTitle.isEmpty {
                locationLabel = rawTitle
            } else {
                locationLabel = "Section \(chapter.index + 1)"
            }

            while searchLocation < searchableLength,
                  occurrenceIndex < maxMatchesPerChapter,
                  results.count < maxResults {
                let remainingRange = NSRange(
                    location: searchLocation,
                    length: searchableLength - searchLocation
                )
                let searchableMatchRange = projection.searchableNSString.range(
                    of: searchableQuery,
                    options: searchOptions,
                    range: remainingRange
                )
                guard searchableMatchRange.location != NSNotFound,
                      searchableMatchRange.length > 0 else {
                    break
                }

                let startIndex = searchableMatchRange.location
                let endIndex = startIndex + searchableMatchRange.length - 1
                guard startIndex >= 0,
                      endIndex < projection.collapsedStartOffsets.count,
                      endIndex < projection.collapsedEndOffsets.count else {
                    break
                }

                let collapsedLocation = projection.collapsedStartOffsets[startIndex]
                let collapsedEnd = projection.collapsedEndOffsets[endIndex]
                let collapsedLength = max(1, collapsedEnd - collapsedLocation)
                guard collapsedLocation >= 0,
                      collapsedLocation + collapsedLength <= collapsedLengthTotal else {
                    searchLocation = startIndex + max(1, searchableMatchRange.length)
                    continue
                }

                let collapsedMatchRange = NSRange(
                    location: collapsedLocation,
                    length: collapsedLength
                )
                let snippet = buildSnippet(
                    in: projection.collapsedNSString,
                    matchRange: collapsedMatchRange
                )
                results.append(
                    BookSearchResult(
                        id: "epub-\(chapter.index)-\(occurrenceIndex)-\(collapsedLocation)",
                        locationLabel: locationLabel,
                        excerptBefore: snippet.before,
                        matchedText: snippet.match,
                        excerptAfter: snippet.after,
                        target: .epub(
                            chapterIndex: chapter.index,
                            occurrenceIndexInChapter: occurrenceIndex,
                            query: normalizedQuery
                        )
                    )
                )

                occurrenceIndex += 1
                searchLocation = startIndex + max(1, searchableMatchRange.length)
            }
        }

        return (results: results, chapterTexts: updatedCache)
    }

    static func makePDFExcerpt(from pageText: String?, maxLength: Int = 120) -> String? {
        guard let pageText, maxLength > 0 else {
            return nil
        }
        let cleaned = collapseWhitespace(pageText)
        guard !cleaned.isEmpty else {
            return nil
        }
        return truncateTrailing(cleaned, maxLength: maxLength)
    }

    static func makeEPUBExcerpt(
        fromPlainText text: String?,
        progressFraction: Double,
        maxLength: Int = 120
    ) -> String? {
        guard let text, maxLength > 0 else {
            return nil
        }
        let cleaned = collapseWhitespace(text)
        guard !cleaned.isEmpty else {
            return nil
        }
        guard cleaned.count > maxLength else {
            return cleaned
        }

        let clampedFraction = progressFraction.isFinite
            ? min(max(progressFraction, 0.0), 1.0)
            : 0.0

        let characters = Array(cleaned)
        let totalCount = characters.count
        let maxStart = max(0, totalCount - maxLength)
        var startIndex = min(maxStart, Int((Double(maxStart) * clampedFraction).rounded()))

        if startIndex > 0 {
            if characters[startIndex - 1] != " " && characters[startIndex] != " " {
                var probe = startIndex
                let snapLimit = min(totalCount, startIndex + 20)
                while probe < snapLimit && characters[probe] != " " {
                    probe += 1
                }
                while probe < snapLimit && characters[probe] == " " {
                    probe += 1
                }
                if probe < totalCount {
                    startIndex = probe
                }
            } else {
                while startIndex < totalCount && characters[startIndex] == " " {
                    startIndex += 1
                }
            }
        }

        let hasLeadingEllipsis = startIndex > 0
        let remainingBudget = max(1, maxLength - (hasLeadingEllipsis ? 1 : 0))
        let tailText = String(characters[startIndex..<totalCount])
        let truncatedTail = truncateTrailing(tailText, maxLength: remainingBudget)
        return hasLeadingEllipsis ? "…\(truncatedTail)" : truncatedTail
    }

    // MARK: - Private Helpers

    private struct SearchTextProjection {
        let collapsedNSString: NSString
        let searchableNSString: NSString
        let rawStartOffsets: [Int]
        let rawEndOffsets: [Int]
        let collapsedStartOffsets: [Int]
        let collapsedEndOffsets: [Int]
    }

    private static func buildSearchProjection(from rawText: String) -> SearchTextProjection {
        let rawNSString = rawText as NSString
        let rawLength = rawNSString.length

        var collapsedUnits: [UInt16] = []
        collapsedUnits.reserveCapacity(rawLength)

        var searchableUnits: [UInt16] = []
        searchableUnits.reserveCapacity(rawLength)

        var rawStartOffsets: [Int] = []
        rawStartOffsets.reserveCapacity(rawLength)

        var rawEndOffsets: [Int] = []
        rawEndOffsets.reserveCapacity(rawLength)

        var collapsedStartOffsets: [Int] = []
        collapsedStartOffsets.reserveCapacity(rawLength)

        var collapsedEndOffsets: [Int] = []
        collapsedEndOffsets.reserveCapacity(rawLength)

        var i = 0
        while i < rawLength {
            let unit = rawNSString.character(at: i)
            if isUTF16Whitespace(unit) {
                let runStart = i
                var runEnd = i + 1
                while runEnd < rawLength && isUTF16Whitespace(rawNSString.character(at: runEnd)) {
                    runEnd += 1
                }
                let collapsedIndex = collapsedUnits.count
                collapsedUnits.append(0x0020)
                searchableUnits.append(0x0020)
                rawStartOffsets.append(runStart)
                rawEndOffsets.append(runEnd)
                collapsedStartOffsets.append(collapsedIndex)
                collapsedEndOffsets.append(collapsedIndex + 1)
                i = runEnd
            } else {
                let collapsedIndex = collapsedUnits.count
                collapsedUnits.append(unit)
                if let (first, second) = unfoldedLigatureUnits(for: unit) {
                    searchableUnits.append(first)
                    searchableUnits.append(second)
                    rawStartOffsets.append(i)
                    rawStartOffsets.append(i)
                    rawEndOffsets.append(i + 1)
                    rawEndOffsets.append(i + 1)
                    collapsedStartOffsets.append(collapsedIndex)
                    collapsedStartOffsets.append(collapsedIndex)
                    collapsedEndOffsets.append(collapsedIndex + 1)
                    collapsedEndOffsets.append(collapsedIndex + 1)
                } else {
                    searchableUnits.append(unit)
                    rawStartOffsets.append(i)
                    rawEndOffsets.append(i + 1)
                    collapsedStartOffsets.append(collapsedIndex)
                    collapsedEndOffsets.append(collapsedIndex + 1)
                }
                i += 1
            }
        }

        let collapsedNSString = String(utf16CodeUnits: collapsedUnits, count: collapsedUnits.count) as NSString
        let searchableNSString = String(utf16CodeUnits: searchableUnits, count: searchableUnits.count) as NSString

        return SearchTextProjection(
            collapsedNSString: collapsedNSString,
            searchableNSString: searchableNSString,
            rawStartOffsets: rawStartOffsets,
            rawEndOffsets: rawEndOffsets,
            collapsedStartOffsets: collapsedStartOffsets,
            collapsedEndOffsets: collapsedEndOffsets
        )
    }

    private static func unfoldedLigatureUnits(for unit: UInt16) -> (UInt16, UInt16)? {
        switch unit {
        case 0x0153: return (0x006F, 0x0065) // œ -> oe
        case 0x0152: return (0x004F, 0x0045) // Œ -> OE
        case 0x00E6: return (0x0061, 0x0065) // æ -> ae
        case 0x00C6: return (0x0041, 0x0045) // Æ -> AE
        default: return nil
        }
    }

    private static func isUTF16Whitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x0009...0x000D, // \t, \n, \v, \f, \r
             0x0020,          // space
             0x0085,          // NEXT LINE
             0x00A0,          // NO-BREAK SPACE
             0x1680,          // OGHAM SPACE MARK
             0x2000...0x200A, // EN QUAD .. HAIR SPACE
             0x2028,          // LINE SEPARATOR
             0x2029,          // PARAGRAPH SEPARATOR
             0x202F,          // NARROW NO-BREAK SPACE
             0x205F,          // MEDIUM MATHEMATICAL SPACE
             0x3000:          // IDEOGRAPHIC SPACE
            return true
        default:
            return false
        }
    }

    private static func unfoldSearchLigatures(_ text: String) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(text.utf16.count)
        for unit in text.utf16 {
            if let (first, second) = unfoldedLigatureUnits(for: unit) {
                units.append(first)
                units.append(second)
            } else {
                units.append(unit)
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    private static func buildSnippet(
        in nsText: NSString,
        matchRange: NSRange
    ) -> (before: String, match: String, after: String) {
        let textLength = nsText.length
        let matchEnd = NSMaxRange(matchRange)

        let rawMatch = nsText.substring(with: matchRange)
        let normalizedMatch = collapseWhitespace(rawMatch)

        // Before context
        let rawBeforeStart = max(0, matchRange.location - rawWindowBeforeUTF16)
        let safeBeforeStart: Int
        if rawBeforeStart > 0 && rawBeforeStart < textLength {
            safeBeforeStart = nsText.rangeOfComposedCharacterSequence(at: rawBeforeStart).location
        } else {
            safeBeforeStart = rawBeforeStart
        }
        let beforeLength = max(0, matchRange.location - safeBeforeStart)
        let rawBefore = beforeLength > 0
            ? nsText.substring(with: NSRange(location: safeBeforeStart, length: beforeLength))
            : ""
        let beforeHadTrailingSpace = rawBefore.last?.isWhitespace == true
        let collapsedBefore = collapseWhitespace(rawBefore)
        let truncatedBefore = trimLeadingContext(
            collapsedBefore,
            maxLength: snippetBeforeCharLimit,
            wasTruncatedBeforeWindow: safeBeforeStart > 0
        )
        let finalBefore: String
        if truncatedBefore.isEmpty {
            finalBefore = ""
        } else if beforeHadTrailingSpace {
            finalBefore = truncatedBefore + " "
        } else {
            finalBefore = truncatedBefore
        }

        // After context
        let rawAfterEnd = min(textLength, matchEnd + rawWindowAfterUTF16)
        let safeAfterEnd: Int
        if rawAfterEnd < textLength && rawAfterEnd > matchEnd {
            let seq = nsText.rangeOfComposedCharacterSequence(at: rawAfterEnd - 1)
            safeAfterEnd = min(textLength, NSMaxRange(seq))
        } else {
            safeAfterEnd = rawAfterEnd
        }
        let afterLength = max(0, safeAfterEnd - matchEnd)
        let rawAfter = afterLength > 0
            ? nsText.substring(with: NSRange(location: matchEnd, length: afterLength))
            : ""
        let afterHadLeadingSpace = rawAfter.first?.isWhitespace == true
        let collapsedAfter = collapseWhitespace(rawAfter)
        let truncatedAfter = trimTrailingContext(
            collapsedAfter,
            maxLength: snippetAfterCharLimit,
            wasTruncatedAfterWindow: safeAfterEnd < textLength
        )
        let finalAfter: String
        if truncatedAfter.isEmpty {
            finalAfter = ""
        } else if afterHadLeadingSpace {
            finalAfter = " " + truncatedAfter
        } else {
            finalAfter = truncatedAfter
        }

        return (before: finalBefore, match: normalizedMatch, after: finalAfter)
    }

    private static func trimLeadingContext(
        _ text: String,
        maxLength: Int,
        wasTruncatedBeforeWindow: Bool
    ) -> String {
        guard !text.isEmpty else {
            return ""
        }
        if text.count <= maxLength {
            return wasTruncatedBeforeWindow ? "…\(text)" : text
        }
        var slice = String(text.suffix(maxLength))
        if let firstSpace = slice.firstIndex(of: " "),
           slice.distance(from: slice.startIndex, to: firstSpace) <= 14 {
            let afterSpace = slice.index(after: firstSpace)
            if afterSpace < slice.endIndex {
                slice = String(slice[afterSpace...])
            }
        }
        return "…\(slice)"
    }

    private static func trimTrailingContext(
        _ text: String,
        maxLength: Int,
        wasTruncatedAfterWindow: Bool
    ) -> String {
        guard !text.isEmpty else {
            return ""
        }
        if text.count <= maxLength {
            return wasTruncatedAfterWindow ? "\(text)…" : text
        }
        var slice = String(text.prefix(maxLength))
        if let lastSpace = slice.lastIndex(of: " "),
           slice.distance(from: lastSpace, to: slice.endIndex) <= 14,
           lastSpace > slice.startIndex {
            slice = String(slice[..<lastSpace])
        }
        slice = slice.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(slice)…"
    }

    private static func truncateTrailing(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else {
            return text
        }
        guard maxLength > 1 else {
            return String(text.prefix(maxLength))
        }
        var slice = String(text.prefix(maxLength - 1))
        if let lastSpace = slice.lastIndex(of: " "),
           slice.distance(from: lastSpace, to: slice.endIndex) <= 16,
           lastSpace > slice.startIndex {
            slice = String(slice[..<lastSpace])
        }
        slice = slice.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(slice)…"
    }

    private static func isWhitespaceScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            let v = scalar.value
            return v == 0x20 || (v >= 0x09 && v <= 0x0D)
        }
        return scalar.properties.isWhitespace
    }

    private static func collapseWhitespace(_ raw: String) -> String {
        guard !raw.isEmpty else {
            return ""
        }
        var output = String.UnicodeScalarView()
        output.reserveCapacity(raw.unicodeScalars.count)
        var pendingSpace = false
        var hasOutput = false

        for scalar in raw.unicodeScalars {
            if isWhitespaceScalar(scalar) {
                if hasOutput {
                    pendingSpace = true
                }
            } else {
                if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.append(scalar)
                hasOutput = true
            }
        }
        return String(output)
    }

    private static func matchesASCII(
        _ scalars: [Unicode.Scalar],
        at index: Int,
        literal: String
    ) -> Bool {
        let target = Array(literal.unicodeScalars)
        guard index + target.count <= scalars.count else {
            return false
        }
        for offset in 0..<target.count {
            if scalars[index + offset] != target[offset] {
                return false
            }
        }
        return true
    }

    private static func isTagNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (v >= 0x41 && v <= 0x5A) // A-Z
            || (v >= 0x61 && v <= 0x7A) // a-z
            || (v >= 0x30 && v <= 0x39) // 0-9
            || v == 0x2D // -
            || v == 0x3A // :
    }

    private static func lowercaseASCII(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        let v = scalar.value
        if v >= 0x41 && v <= 0x5A, let lower = Unicode.Scalar(v + 32) {
            return lower
        }
        return scalar
    }

    private static func isASCIIWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return v == 0x20 || v == 0x09 || v == 0x0A || v == 0x0D || v == 0x0C
    }

    private static func skipUntilClosingTag(
        named tagName: String,
        in scalars: [Unicode.Scalar],
        from startIndex: Int
    ) -> Int {
        let count = scalars.count
        let targetScalars = Array(tagName.unicodeScalars)
        var i = startIndex
        while i < count {
            if scalars[i] == "<", i + 1 < count, scalars[i + 1] == "/" {
                let nameStart = i + 2
                if nameStart + targetScalars.count <= count {
                    var matched = true
                    for offset in 0..<targetScalars.count {
                        if lowercaseASCII(scalars[nameStart + offset]) != targetScalars[offset] {
                            matched = false
                            break
                        }
                    }
                    if matched {
                        var j = nameStart + targetScalars.count
                        while j < count && isASCIIWhitespace(scalars[j]) {
                            j += 1
                        }
                        if j < count && scalars[j] == ">" {
                            return j + 1
                        }
                    }
                }
            }
            i += 1
        }
        return count
    }

    private static let namedHTMLEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "thinsp": " ",
        "ensp": " ",
        "emsp": " ",
        "rsquo": "\u{2019}",
        "lsquo": "\u{2018}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "mdash": "\u{2014}",
        "ndash": "\u{2013}",
        "hellip": "\u{2026}",
        "bull": "\u{2022}",
        "euro": "\u{20AC}",
        "middot": "\u{00B7}",
        "times": "\u{00D7}",
        "deg": "\u{00B0}",
        "copy": "\u{00A9}",
        "reg": "\u{00AE}",
        "trade": "\u{2122}",
        "sect": "\u{00A7}",
        "para": "\u{00B6}",
        "frac12": "\u{00BD}",
        "frac14": "\u{00BC}",
        "frac34": "\u{00BE}",
        "shy": "",
        "oelig": "\u{0153}",
        "OElig": "\u{0152}",
        "aelig": "\u{00E6}",
        "AElig": "\u{00C6}",
        "ccedil": "\u{00E7}",
        "Ccedil": "\u{00C7}",
        "ntilde": "\u{00F1}",
        "Ntilde": "\u{00D1}",
        "szlig": "\u{00DF}",
        "aacute": "\u{00E1}",
        "Aacute": "\u{00C1}",
        "agrave": "\u{00E0}",
        "Agrave": "\u{00C0}",
        "acirc": "\u{00E2}",
        "Acirc": "\u{00C2}",
        "auml": "\u{00E4}",
        "Auml": "\u{00C4}",
        "atilde": "\u{00E3}",
        "Atilde": "\u{00C3}",
        "aring": "\u{00E5}",
        "Aring": "\u{00C5}",
        "eacute": "\u{00E9}",
        "Eacute": "\u{00C9}",
        "egrave": "\u{00E8}",
        "Egrave": "\u{00C8}",
        "ecirc": "\u{00EA}",
        "Ecirc": "\u{00CA}",
        "euml": "\u{00EB}",
        "Euml": "\u{00CB}",
        "iacute": "\u{00ED}",
        "Iacute": "\u{00CD}",
        "igrave": "\u{00EC}",
        "Igrave": "\u{00CC}",
        "icirc": "\u{00EE}",
        "Icirc": "\u{00CE}",
        "iuml": "\u{00EF}",
        "Iuml": "\u{00CF}",
        "oacute": "\u{00F3}",
        "Oacute": "\u{00D3}",
        "ograve": "\u{00F2}",
        "Ograve": "\u{00D2}",
        "ocirc": "\u{00F4}",
        "Ocirc": "\u{00D4}",
        "ouml": "\u{00F6}",
        "Ouml": "\u{00D6}",
        "otilde": "\u{00F5}",
        "Otilde": "\u{00D5}",
        "oslash": "\u{00F8}",
        "Oslash": "\u{00D8}",
        "uacute": "\u{00FA}",
        "Uacute": "\u{00DA}",
        "ugrave": "\u{00F9}",
        "Ugrave": "\u{00D9}",
        "ucirc": "\u{00FB}",
        "Ucirc": "\u{00DB}",
        "uuml": "\u{00FC}",
        "Uuml": "\u{00DC}",
        "yacute": "\u{00FD}",
        "Yacute": "\u{00DD}",
        "yuml": "\u{00FF}",
        "Yuml": "\u{0178}"
    ]

    private static func decodeHTMLEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#") {
            let numberPart = entity.dropFirst()
            if numberPart.hasPrefix("x") || numberPart.hasPrefix("X") {
                if let codePoint = UInt32(numberPart.dropFirst(), radix: 16),
                   codePoint > 0,
                   let scalar = Unicode.Scalar(codePoint) {
                    return String(scalar)
                }
                return nil
            } else {
                if let codePoint = UInt32(numberPart, radix: 10),
                   codePoint > 0,
                   let scalar = Unicode.Scalar(codePoint) {
                    return String(scalar)
                }
                return nil
            }
        }

        return namedHTMLEntities[entity]
    }
}
