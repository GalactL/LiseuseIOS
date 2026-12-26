import Foundation

enum EPUBContentSanitizer {
    static let strictContentSecurityPolicy =
        "default-src 'none'; img-src liseuse-epub: data:; style-src liseuse-epub: 'unsafe-inline'; font-src liseuse-epub: data:; media-src 'none'; connect-src 'none'; script-src 'none'; frame-src 'none'; object-src 'none'; base-uri liseuse-epub:;"

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    private static let externalImportRegex = try! NSRegularExpression(
        pattern: #"@import\s+(?:url\(\s*)?["']?\s*(?:https?:|//|javascript:|vbscript:|file:|ftp:)[^;]*;?"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let externalCSSURLRegex = try! NSRegularExpression(
        pattern: #"url\(\s*["']?\s*(?:https?:|//|javascript:|vbscript:|file:|ftp:)[^)]*\)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let cssExpressionRegex = try! NSRegularExpression(
        pattern: #"expression\s*\([^)]*\)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let xmlDeclarationRegex = try! NSRegularExpression(
        pattern: #"<\?xml\b[^>]*\?>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let strippedBlockElementRegexes: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"<script\b[^>]*>.*?</script\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<script\b[^>]*/>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<script\b[^>]*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<iframe\b[^>]*>.*?</iframe\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<iframe\b[^>]*/>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<iframe\b[^>]*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<object\b[^>]*>.*?</object\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<object\b[^>]*/>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<applet\b[^>]*>.*?</applet\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<applet\b[^>]*/>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<embed\b[^>]*/?>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(pattern: #"<base\b[^>]*/?>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]),
        try! NSRegularExpression(
            pattern: #"<meta\b[^>]*\bhttp-equiv\s*=\s*(?:"\s*(?:refresh|content-security-policy)\s*"|'\s*(?:refresh|content-security-policy)\s*'|(?:refresh|content-security-policy))[^>]*/?>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
    ]

    private static let inlineStyleBlockRegex = try! NSRegularExpression(
        pattern: #"(<style\b[^>]*>)(.*?)(</style\s*>)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let openHeadTagRegex = try! NSRegularExpression(
        pattern: #"<head(?:\s[^>]*)?>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let selfClosingHeadTagRegex = try! NSRegularExpression(
        pattern: #"<head(?:\s[^>]*)?/>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let closeHeadTagRegex = try! NSRegularExpression(
        pattern: #"</head\s*>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    private static let openHTMLTagRegex = try! NSRegularExpression(
        pattern: #"<html(?:\s[^>]*)?>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    static func sanitizeCSS(_ css: String) -> String {
        var result = replaceMatches(of: externalImportRegex, in: css, with: "")
        result = replaceMatches(of: externalCSSURLRegex, in: result, with: "none")
        result = replaceMatches(of: cssExpressionRegex, in: result, with: "none")
        return result
    }

    static func sanitizeChapterHTML(
        _ rawHTML: String,
        chapterArchivePath: String,
        sessionToken: String,
        typography: EPUBTypographySettings
    ) -> String {
        _ = (chapterArchivePath, sessionToken)

        var html = replaceMatches(of: xmlDeclarationRegex, in: rawHTML, with: "")

        for regex in strippedBlockElementRegexes {
            html = replaceMatches(of: regex, in: html, with: "")
        }

        html = sanitizeInlineStyleBlocks(in: html)
        html = sanitizeHTMLTagsAndAttributes(in: html)

        let headMetaBlock = """
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(strictContentSecurityPolicy)">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        """

        let styleBlock = """
        <style id="liseuse-reader-style">
        \(buildReaderCSS(typography))
        </style>
        """

        return injectHeadContent(
            metaBlock: headMetaBlock,
            styleBlock: styleBlock,
            into: html
        )
    }

    static func buildReaderCSS(_ typography: EPUBTypographySettings) -> String {
        let clampedFontSize = EPUBTypographyLimits.clampFontSize(typography.fontSizePoints)
        let fontSizeCSS = String(format: "%.1f", locale: posixLocale, clampedFontSize)
        let lineHeightCSS = String(format: "%.2f", locale: posixLocale, typography.lineSpacing.cssMultiplier)

        let backgroundHex = typography.theme.backgroundHex
        let foregroundHex = typography.theme.foregroundHex
        let fontFamily = typography.fontFamily.cssFontFamily
        let letterSpacing = typography.fontFamily.letterSpacingCSS
        let wordSpacing = typography.fontFamily.wordSpacingCSS

        let linkHex: String
        let borderHex: String
        let mediaOpacityRule: String

        switch typography.theme {
        case .papier:
            linkHex = "#3D4F63"
            borderHex = EditorialPalette.bordureHex
            mediaOpacityRule = ""
        case .sepia:
            linkHex = "#5A4434"
            borderHex = "#DDD2BA"
            mediaOpacityRule = ""
        case .nuit:
            linkHex = "#A7BDD4"
            borderHex = "#2E2D2A"
            mediaOpacityRule = "\n  opacity: 0.92;"
        }

        let horizontalPadding = typography.twoColumns ? "28px" : "22px"

        return """
        html, body {
          background-color: \(backgroundHex) !important;
          color: \(foregroundHex) !important;
          font-family: \(fontFamily) !important;
          font-size: \(fontSizeCSS)px !important;
          line-height: \(lineHeightCSS) !important;
          letter-spacing: \(letterSpacing);
          word-spacing: \(wordSpacing);
          margin: 0;
          padding: 0;
          -webkit-text-size-adjust: 100%;
          -webkit-hyphens: auto;
          hyphens: auto;
          overflow-wrap: break-word;
          word-wrap: break-word;
        }
        body {
          box-sizing: border-box;
          padding: 24px \(horizontalPadding);
        }
        p, div, span, li, blockquote, dd, dt, td, th, section, article {
          color: inherit !important;
          background-color: transparent !important;
          font-family: inherit !important;
          line-height: inherit !important;
        }
        h1, h2, h3, h4, h5, h6 {
          color: \(foregroundHex) !important;
          font-family: inherit !important;
          break-after: avoid;
          -webkit-column-break-after: avoid;
        }
        a, a:visited {
          color: \(linkHex) !important;
        }
        hr {
          border: none;
          border-top: 1px solid \(borderHex);
        }
        img, figure, svg {
          break-inside: avoid;
          -webkit-column-break-inside: avoid;
          max-width: 100%;
          max-height: 85vh;
          height: auto;\(mediaOpacityRule)
        }
        """
    }

    // MARK: - Private Helpers

    private static func replaceMatches(
        of regex: NSRegularExpression,
        in text: String,
        with template: String
    ) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func sanitizeInlineStyleBlocks(in html: String) -> String {
        let nsHTML = html as NSString
        let matches = inlineStyleBlockRegex.matches(
            in: html,
            options: [],
            range: NSRange(location: 0, length: nsHTML.length)
        )
        guard !matches.isEmpty else {
            return html
        }

        var result = html
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result),
                  let openRange = Range(match.range(at: 1), in: result),
                  let bodyRange = Range(match.range(at: 2), in: result),
                  let closeRange = Range(match.range(at: 3), in: result) else {
                continue
            }
            let openTag = String(result[openRange])
            let sanitizedCSS = sanitizeCSS(String(result[bodyRange]))
            let closeTag = String(result[closeRange])
            result.replaceSubrange(fullRange, with: openTag + sanitizedCSS + closeTag)
        }
        return result
    }

    private static func sanitizeHTMLTagsAndAttributes(in html: String) -> String {
        var output = String()
        output.reserveCapacity(html.count)

        var cursor = html.startIndex
        let end = html.endIndex

        while cursor < end {
            guard let tagStart = html[cursor...].firstIndex(of: "<") else {
                output.append(contentsOf: html[cursor..<end])
                break
            }

            if tagStart > cursor {
                output.append(contentsOf: html[cursor..<tagStart])
            }

            // Preserve HTML comments intact
            if html[tagStart...].hasPrefix("<!--") {
                if let commentEnd = html.range(of: "-->", range: tagStart..<end) {
                    output.append(contentsOf: html[tagStart..<commentEnd.upperBound])
                    cursor = commentEnd.upperBound
                    continue
                } else {
                    output.append(contentsOf: html[tagStart..<end])
                    break
                }
            }

            // Only scan genuine HTML opening tags (<tagName...>); leave closing tags, declarations, and literal '<' untouched
            let nextIndex = html.index(after: tagStart)
            guard nextIndex < end,
                  let nextScalar = html[nextIndex].unicodeScalars.first,
                  ((nextScalar.value >= 65 && nextScalar.value <= 90)
                    || (nextScalar.value >= 97 && nextScalar.value <= 122)) else {
                output.append("<")
                cursor = nextIndex
                continue
            }

            // Find matching tag closing '>' respecting quoted attribute values
            guard let tagEnd = findTagEnd(in: html, from: tagStart) else {
                output.append(contentsOf: html[tagStart..<end])
                break
            }

            let rawTag = String(html[tagStart...tagEnd])
            if let sanitizedTag = sanitizeSingleTag(rawTag) {
                output.append(sanitizedTag)
            }
            cursor = html.index(after: tagEnd)
        }

        return output
    }

    private static func findTagEnd(in html: String, from start: String.Index) -> String.Index? {
        var index = html.index(after: start)
        var quote: Character? = nil

        while index < html.endIndex {
            let ch = html[index]
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                }
            } else {
                if ch == "\"" || ch == "'" {
                    quote = ch
                } else if ch == ">" {
                    return index
                }
            }
            index = html.index(after: index)
        }
        return nil
    }

    private struct ParsedAttribute {
        let name: String
        let value: String?
        let quote: Character?
    }

    private static func sanitizeSingleTag(_ rawTag: String) -> String? {
        guard rawTag.count >= 3, rawTag.first == "<", rawTag.last == ">" else {
            return rawTag
        }

        let innerStart = rawTag.index(after: rawTag.startIndex)
        let innerEnd = rawTag.index(before: rawTag.endIndex)
        let inner = rawTag[innerStart..<innerEnd]

        guard let firstChar = inner.first else {
            return rawTag
        }

        // Preserve closing tags (</p>), DOCTYPE/declarations (<!DOCTYPE html>), and PIs
        if firstChar == "/" || firstChar == "!" || firstChar == "?" {
            return rawTag
        }

        var cursor = inner.startIndex
        while cursor < inner.endIndex, inner[cursor].isWhitespace {
            cursor = inner.index(after: cursor)
        }

        let nameStart = cursor
        while cursor < inner.endIndex,
              !inner[cursor].isWhitespace,
              inner[cursor] != "/" {
            cursor = inner.index(after: cursor)
        }

        let tagName = String(inner[nameStart..<cursor])
        guard !tagName.isEmpty else {
            return rawTag
        }
        let lowerTagName = tagName.lowercased()

        let trimmedTrailing = inner[cursor..<inner.endIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let isSelfClosing = trimmedTrailing.hasSuffix("/")
        var attrSlice = inner[cursor..<inner.endIndex]
        if isSelfClosing, let slashIndex = attrSlice.lastIndex(of: "/") {
            attrSlice = attrSlice[..<slashIndex]
        }

        let attributes = parseAttributes(from: attrSlice)
        if attributes.isEmpty {
            return rawTag
        }

        // Drop <link> elements pointing to external/script resources
        if lowerTagName == "link" {
            for attr in attributes where attr.name.lowercased() == "href" {
                if let value = attr.value, isDisallowedExternalOrScriptURI(value) {
                    return nil
                }
            }
        }

        var keptAttributes: [ParsedAttribute] = []
        keptAttributes.reserveCapacity(attributes.count)

        for attr in attributes {
            let lowerName = attr.name.lowercased()

            // Strip all inline event handlers (onclick, onerror, onload, etc.)
            if isEventHandlerAttribute(lowerName) {
                continue
            }

            if lowerName == "href" || lowerName == "xlink:href" {
                guard let value = attr.value else {
                    keptAttributes.append(attr)
                    continue
                }
                if isScriptURI(value) {
                    keptAttributes.append(ParsedAttribute(name: attr.name, value: "#", quote: attr.quote ?? "\""))
                    continue
                }
                // For non-anchor elements (e.g. SVG <image xlink:href="https://...">), block external network URIs
                if lowerTagName != "a", isDisallowedExternalOrScriptURI(value) {
                    continue
                }
                keptAttributes.append(attr)
                continue
            }

            if lowerName == "src" || lowerName == "poster" || lowerName == "data" {
                if let value = attr.value, isDisallowedExternalOrScriptURI(value) {
                    continue
                }
                keptAttributes.append(attr)
                continue
            }

            if lowerName == "srcset" {
                if let value = attr.value {
                    let filtered = sanitizeSrcset(value)
                    if !filtered.isEmpty {
                        keptAttributes.append(
                            ParsedAttribute(name: attr.name, value: filtered, quote: attr.quote ?? "\"")
                        )
                    }
                }
                continue
            }

            if lowerName == "style", let value = attr.value {
                let cleanedStyle = sanitizeCSS(value)
                keptAttributes.append(
                    ParsedAttribute(name: attr.name, value: cleanedStyle, quote: attr.quote ?? "\"")
                )
                continue
            }

            keptAttributes.append(attr)
        }

        var rebuilt = "<\(tagName)"
        for attr in keptAttributes {
            rebuilt.append(" ")
            rebuilt.append(attr.name)
            if let value = attr.value {
                let quoteChar = attr.quote ?? "\""
                rebuilt.append("=")
                rebuilt.append(quoteChar)
                rebuilt.append(value)
                rebuilt.append(quoteChar)
            }
        }
        if isSelfClosing {
            rebuilt.append(" /")
        }
        rebuilt.append(">")
        return rebuilt
    }

    private static func parseAttributes(from slice: Substring) -> [ParsedAttribute] {
        var attributes: [ParsedAttribute] = []
        var cursor = slice.startIndex
        let end = slice.endIndex

        while cursor < end {
            while cursor < end, slice[cursor].isWhitespace {
                cursor = slice.index(after: cursor)
            }
            guard cursor < end else {
                break
            }

            let nameStart = cursor
            while cursor < end,
                  !slice[cursor].isWhitespace,
                  slice[cursor] != "=" {
                cursor = slice.index(after: cursor)
            }
            let name = String(slice[nameStart..<cursor])
            guard !name.isEmpty else {
                cursor = slice.index(after: cursor)
                continue
            }

            while cursor < end, slice[cursor].isWhitespace {
                cursor = slice.index(after: cursor)
            }

            guard cursor < end, slice[cursor] == "=" else {
                attributes.append(ParsedAttribute(name: name, value: nil, quote: nil))
                continue
            }

            cursor = slice.index(after: cursor) // skip '='
            while cursor < end, slice[cursor].isWhitespace {
                cursor = slice.index(after: cursor)
            }

            guard cursor < end else {
                attributes.append(ParsedAttribute(name: name, value: "", quote: "\""))
                break
            }

            let ch = slice[cursor]
            if ch == "\"" || ch == "'" {
                let quote = ch
                cursor = slice.index(after: cursor)
                let valStart = cursor
                while cursor < end, slice[cursor] != quote {
                    cursor = slice.index(after: cursor)
                }
                let value = String(slice[valStart..<cursor])
                if cursor < end {
                    cursor = slice.index(after: cursor)
                }
                attributes.append(ParsedAttribute(name: name, value: value, quote: quote))
            } else {
                let valStart = cursor
                while cursor < end, !slice[cursor].isWhitespace {
                    cursor = slice.index(after: cursor)
                }
                let value = String(slice[valStart..<cursor])
                attributes.append(ParsedAttribute(name: name, value: value, quote: nil))
            }
        }

        return attributes
    }

    private static func isEventHandlerAttribute(_ lowerName: String) -> Bool {
        guard lowerName.hasPrefix("on"), lowerName.count >= 3 else {
            return false
        }
        return lowerName.dropFirst(2).unicodeScalars.allSatisfy {
            ($0.value >= 97 && $0.value <= 122)
        }
    }

    private static func normalizedURIForInspection(_ value: String) -> String {
        let stripped = value.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
        }
        return String(String.UnicodeScalarView(stripped))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private static func isScriptURI(_ value: String) -> Bool {
        let normalized = normalizedURIForInspection(value)
        return normalized.hasPrefix("javascript:") || normalized.hasPrefix("vbscript:")
    }

    private static func isDisallowedExternalOrScriptURI(_ value: String) -> Bool {
        let normalized = normalizedURIForInspection(value)
        return normalized.hasPrefix("http://")
            || normalized.hasPrefix("https://")
            || normalized.hasPrefix("//")
            || normalized.hasPrefix("javascript:")
            || normalized.hasPrefix("vbscript:")
            || normalized.hasPrefix("file:")
            || normalized.hasPrefix("ftp:")
    }

    private static func sanitizeSrcset(_ srcset: String) -> String {
        let kept = srcset
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { entry in
                guard let urlPart = entry.split(whereSeparator: \.isWhitespace).first else {
                    return false
                }
                return !isDisallowedExternalOrScriptURI(String(urlPart))
            }
        return kept.joined(separator: ", ")
    }

    private static func injectHeadContent(
        metaBlock: String,
        styleBlock: String,
        into html: String
    ) -> String {
        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)

        // Handle self-closing <head/>
        if let selfClosingMatch = selfClosingHeadTagRegex.firstMatch(in: html, options: [], range: fullRange),
           let matchRange = Range(selfClosingMatch.range, in: html) {
            var updated = html
            updated.replaceSubrange(
                matchRange,
                with: "<head>\n\(metaBlock)\n\(styleBlock)\n</head>"
            )
            return updated
        }

        // Handle standard <head>...</head>: CSP/viewport at start of <head>, reader CSS at end of <head>
        if let openHeadMatch = openHeadTagRegex.firstMatch(in: html, options: [], range: fullRange),
           let closeHeadMatch = closeHeadTagRegex.firstMatch(in: html, options: [], range: fullRange),
           openHeadMatch.range.location + openHeadMatch.range.length <= closeHeadMatch.range.location {
            var updated = html
            if let closeRange = Range(closeHeadMatch.range, in: updated) {
                updated.insert(contentsOf: "\n\(styleBlock)\n", at: closeRange.lowerBound)
            }
            let updatedRange = NSRange(updated.startIndex..<updated.endIndex, in: updated)
            if let refreshedOpenMatch = openHeadTagRegex.firstMatch(in: updated, options: [], range: updatedRange),
               let openRange = Range(refreshedOpenMatch.range, in: updated) {
                updated.insert(contentsOf: "\n\(metaBlock)\n", at: openRange.upperBound)
            }
            return updated
        }

        // If <html> is present without <head>, inject a clean <head> right after <html>
        if let openHTMLMatch = openHTMLTagRegex.firstMatch(in: html, options: [], range: fullRange),
           let htmlRange = Range(openHTMLMatch.range, in: html) {
            var updated = html
            updated.insert(
                contentsOf: "\n<head>\n\(metaBlock)\n\(styleBlock)\n</head>\n",
                at: htmlRange.upperBound
            )
            return updated
        }

        // Wrap raw body fragment in a clean HTML5 document
        return """
        <!DOCTYPE html>
        <html>
        <head>
        \(metaBlock)
        \(styleBlock)
        </head>
        <body>
        \(html)
        </body>
        </html>
        """
    }
}
