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
                        output.append(scalars[i])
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
                    output.append(" ")
                } else if blockTagNames.contains(tagName) {
                    output.append(" ")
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
                            output.append(decodedScalar)
                        }
                        i = semiIndex + 1
                        continue
                    }
                }

                output.append("&")
                i += 1
                continue
            }

            output.append(scalar)
            i += 1
        }

        return collapseWhitespace(String(output))
    }

    static func searchPDF(
        pageCount: Int,
        query: String,
        maxResults: Int = defaultMaxResults,
        maxMatchesPerPage: Int = defaultMaxMatchesPerSection,
        pageTextProvider: @Sendable (Int) async -> String?
    ) async throws -> [BookSearchResult] {
        let normalizedQuery = normalizeQuery(query)
        guard !normalizedQuery.isEmpty,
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

            let nsText = rawPageText as NSString
            let textLength = nsText.length
            var searchLocation = 0
            var matchesOnPage = 0

            while searchLocation < textLength,
                  matchesOnPage < maxMatchesPerPage,
                  results.count < maxResults {
                let remainingRange = NSRange(
                    location: searchLocation,
                    length: textLength - searchLocation
                )
                let matchRange = nsText.range(
                    of: normalizedQuery,
                    options: searchOptions,
                    range: remainingRange
                )
                guard matchRange.location != NSNotFound,
                      matchRange.length > 0 else {
                    break
                }

                let snippet = buildSnippet(in: nsText, matchRange: matchRange)
                results.append(
                    BookSearchResult(
                        id: "pdf-\(pageIndex)-\(matchRange.location)-\(matchRange.length)",
                        locationLabel: "Page \(pageIndex + 1)",
                        excerptBefore: snippet.before,
                        matchedText: snippet.match,
                        excerptAfter: snippet.after,
                        target: .pdf(
                            pageIndex: pageIndex,
                            matchRangeLocation: matchRange.location,
                            matchRangeLength: matchRange.length
                        )
                    )
                )

                matchesOnPage += 1
                searchLocation = matchRange.location + max(1, matchRange.length)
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
        var updatedCache = cachedChapterTexts

        guard !normalizedQuery.isEmpty,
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

            let nsText = plainText as NSString
            let textLength = nsText.length
            var searchLocation = 0
            var occurrenceIndex = 0

            let locationLabel: String
            if let rawTitle = chapter.title?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawTitle.isEmpty {
                locationLabel = "Chapitre \(chapter.index + 1) · \(rawTitle)"
            } else {
                locationLabel = "Chapitre \(chapter.index + 1)"
            }

            while searchLocation < textLength,
                  occurrenceIndex < maxMatchesPerChapter,
                  results.count < maxResults {
                let remainingRange = NSRange(
                    location: searchLocation,
                    length: textLength - searchLocation
                )
                let matchRange = nsText.range(
                    of: normalizedQuery,
                    options: searchOptions,
                    range: remainingRange
                )
                guard matchRange.location != NSNotFound,
                      matchRange.length > 0 else {
                    break
                }

                let snippet = buildSnippet(in: nsText, matchRange: matchRange)
                results.append(
                    BookSearchResult(
                        id: "epub-\(chapter.index)-\(occurrenceIndex)-\(matchRange.location)",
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
                searchLocation = matchRange.location + max(1, matchRange.length)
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

    private static func collapseWhitespace(_ raw: String) -> String {
        raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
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

        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp", "thinsp", "ensp", "emsp": return " "
        case "rsquo": return "\u{2019}"
        case "lsquo": return "\u{2018}"
        case "ldquo": return "\u{201C}"
        case "rdquo": return "\u{201D}"
        case "laquo": return "\u{00AB}"
        case "raquo": return "\u{00BB}"
        case "mdash": return "\u{2014}"
        case "ndash": return "\u{2013}"
        case "hellip": return "\u{2026}"
        case "oelig": return "\u{0153}"
        case "OElig": return "\u{0152}"
        case "aelig": return "\u{00E6}"
        case "AElig": return "\u{00C6}"
        case "copy": return "\u{00A9}"
        case "shy": return ""
        default: return nil
        }
    }
}
