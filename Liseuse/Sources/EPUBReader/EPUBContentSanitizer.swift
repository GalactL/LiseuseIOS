import Foundation

enum EPUBContentSanitizer {
    static let strictContentSecurityPolicy =
        "default-src 'none'; img-src liseuse-epub: data:; style-src liseuse-epub: 'unsafe-inline'; font-src liseuse-epub: data:; media-src 'none'; connect-src 'none'; script-src 'none'; frame-src 'none'; object-src 'none'; base-uri liseuse-epub:; form-action 'none';"

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    private static let forbiddenContainerTags: Set<String> = [
        "script", "iframe", "object", "applet"
    ]

    private static let forbiddenVoidTags: Set<String> = [
        "embed", "base"
    ]

    private static let allForbiddenTags: Set<String> = forbiddenContainerTags.union(forbiddenVoidTags)

    private static let htmlVoidElements: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr"
    ]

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

    private static let inlineStyleHTMLTagRegex = try! NSRegularExpression(
        pattern: #"<[^<>]*>"#,
        options: [.dotMatchesLineSeparators]
    )

    private static let cdataWrapperRegex = try! NSRegularExpression(
        pattern: #"/\*\s*<!\[CDATA\[\s*\*/|/\*\s*\]\]>\s*\*/|<!\[CDATA\[|\]\]>"#,
        options: []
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
        var current = css
        for _ in 0..<16 {
            var next = replaceMatches(of: externalImportRegex, in: current, with: "")
            next = replaceMatches(of: externalCSSURLRegex, in: next, with: "none")
            next = replaceMatches(of: cssExpressionRegex, in: next, with: "none")
            if next == current {
                return next
            }
            current = next
        }
        return ""
    }

    static func sanitizeChapterHTML(
        _ rawHTML: String,
        chapterArchivePath: String,
        sessionToken: String,
        typography: EPUBTypographySettings
    ) -> String {
        _ = (chapterArchivePath, sessionToken)

        let html = sanitizeHTMLTagsAndAttributes(in: rawHTML)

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

    private static func sanitizeInlineStyleBody(_ rawCSS: String) -> String {
        var current = replaceMatches(of: cdataWrapperRegex, in: rawCSS, with: "")
        current = sanitizeCSS(current)
        if current.contains("<") {
            var stabilized = false
            for _ in 0..<16 {
                let next = replaceMatches(of: inlineStyleHTMLTagRegex, in: current, with: "")
                if next == current {
                    stabilized = true
                    break
                }
                current = next
            }
            if !stabilized {
                return ""
            }
            current = sanitizeCSS(current)
            current = current.replacingOccurrences(of: "<", with: "\\3C ")
        }
        return current
    }

    private static func sanitizeHTMLTagsAndAttributes(in html: String) -> String {
        var current = html
        for _ in 0..<4 {
            let next = sanitizeHTMLTagsAndAttributesPass(in: current)
            if next == current {
                return next
            }
            current = next
        }
        return current.replacingOccurrences(of: "<", with: "&lt;")
    }

    private static func sanitizeHTMLTagsAndAttributesPass(in html: String) -> String {
        var output = String()
        output.reserveCapacity(html.count)

        let end = html.endIndex
        let lastGreaterThanIndex = html.lastIndex(of: ">")
        var knownFailingTagStarts: Set<String.Index> = []
        var cursor = html.startIndex

        while cursor < end {
            guard let tagStart = html[cursor..<end].firstIndex(of: "<") else {
                output.append(contentsOf: html[cursor..<end])
                break
            }

            if tagStart > cursor {
                output.append(contentsOf: html[cursor..<tagStart])
            }

            let nextIndex = html.index(after: tagStart)
            guard nextIndex < end else {
                output.append("&lt;")
                break
            }

            // 1. Drop HTML comments completely (<!-- ... --> or <!-- ... --!>; unclosed drops to EOF)
            if html[tagStart..<end].hasPrefix("<!--") {
                let bodyStart = html.index(tagStart, offsetBy: 4)
                if let afterComment = findCommentEnd(in: html, from: bodyStart) {
                    cursor = afterComment
                    continue
                } else {
                    break
                }
            }

            // 2. Drop XML declarations / processing instructions (<?...>) linearly
            if html[nextIndex] == "?" {
                let afterQuestion = html.index(after: nextIndex)
                if let piEnd = html[afterQuestion..<end].firstIndex(of: ">") {
                    cursor = html.index(after: piEnd)
                    continue
                } else {
                    break
                }
            }

            // 3. Declarations: preserve simple <!DOCTYPE ...>, drop all other <!...> fail-closed
            if html[nextIndex] == "!" {
                let afterBang = html.index(after: nextIndex)
                if let declEnd = html[afterBang..<end].firstIndex(of: ">") {
                    if let afterDoctype = matchASCIICaseInsensitivePrefix("doctype", in: html, at: afterBang),
                       afterDoctype <= declEnd,
                       (afterDoctype == declEnd || html[afterDoctype].isWhitespace),
                       !html[afterBang..<declEnd].contains("<") {
                        output.append(contentsOf: html[tagStart...declEnd])
                    }
                    cursor = html.index(after: declEnd)
                    continue
                } else {
                    break
                }
            }

            // 4. Closing tags (</tagName>)
            if html[nextIndex] == "/" {
                let nameStart = html.index(after: nextIndex)
                guard nameStart < end, isASCIILetter(html[nameStart]) else {
                    if let bogusEnd = html[nameStart..<end].firstIndex(of: ">") {
                        cursor = html.index(after: bogusEnd)
                        continue
                    } else {
                        output.append("&lt;")
                        cursor = nextIndex
                        continue
                    }
                }

                var nameEnd = nameStart
                while nameEnd < end,
                      !html[nameEnd].isWhitespace,
                      html[nameEnd] != ">",
                      html[nameEnd] != "/" {
                    nameEnd = html.index(after: nameEnd)
                }

                let closeName = String(html[nameStart..<nameEnd])
                guard isValidTagName(closeName) else {
                    output.append("&lt;")
                    cursor = nextIndex
                    continue
                }

                guard let tagEnd = findTagEnd(
                    in: html,
                    from: tagStart,
                    lastGreaterThanIndex: lastGreaterThanIndex,
                    knownFailingTagStarts: &knownFailingTagStarts
                ) else {
                    output.append("&lt;")
                    cursor = nextIndex
                    continue
                }

                let lowerCloseName = closeName.lowercased()
                if !allForbiddenTags.contains(lowerCloseName) {
                    output.append("</")
                    output.append(closeName)
                    output.append(">")
                }
                cursor = html.index(after: tagEnd)
                continue
            }

            // 5. Non-tag '<' (not followed by ASCII letter): fail closed by escaping to &lt;
            guard isASCIILetter(html[nextIndex]) else {
                output.append("&lt;")
                cursor = nextIndex
                continue
            }

            // 6. Opening tag: validate tag name before scanning attributes
            var nameEnd = nextIndex
            while nameEnd < end,
                  !html[nameEnd].isWhitespace,
                  html[nameEnd] != ">",
                  html[nameEnd] != "/" {
                nameEnd = html.index(after: nameEnd)
            }

            let openTagName = String(html[nextIndex..<nameEnd])
            guard isValidTagName(openTagName) else {
                output.append("&lt;")
                cursor = nextIndex
                continue
            }

            guard let tagEnd = findTagEnd(
                in: html,
                from: tagStart,
                lastGreaterThanIndex: lastGreaterThanIndex,
                knownFailingTagStarts: &knownFailingTagStarts
            ) else {
                output.append("&lt;")
                cursor = nextIndex
                continue
            }

            let rawTag = String(html[tagStart...tagEnd])
            let lowerTagName = openTagName.lowercased()
            let isSelfClosing = isSelfClosingTag(rawTag)
            let afterTagEnd = html.index(after: tagEnd)

            // 7. Forbidden container tags: skip linearly through matching closing tag (or EOF if unclosed)
            if forbiddenContainerTags.contains(lowerTagName) {
                if isSelfClosing {
                    cursor = afterTagEnd
                    continue
                }
                if let closeMatch = findClosingTag(named: lowerTagName, in: html, from: afterTagEnd) {
                    cursor = closeMatch.afterCloseTag
                    continue
                } else {
                    break
                }
            }

            // 8. Forbidden void/standalone tags (<embed>, <base>)
            if forbiddenVoidTags.contains(lowerTagName) {
                cursor = afterTagEnd
                continue
            }

            // 9. Inline <style> blocks: capture linearly, sanitize CSS, and emit sanitized <style>...</style>
            if lowerTagName == "style" {
                if isSelfClosing {
                    cursor = afterTagEnd
                    continue
                }
                let sanitizedOpen = sanitizeSingleTag(rawTag) ?? "<style>"
                if let closeMatch = findClosingTag(named: "style", in: html, from: afterTagEnd) {
                    let rawCSS = String(html[afterTagEnd..<closeMatch.bodyEnd])
                    output.append(sanitizedOpen)
                    output.append(sanitizeInlineStyleBody(rawCSS))
                    output.append("</style>")
                    cursor = closeMatch.afterCloseTag
                    continue
                } else {
                    let rawCSS = String(html[afterTagEnd..<end])
                    output.append(sanitizedOpen)
                    output.append(sanitizeInlineStyleBody(rawCSS))
                    output.append("</style>")
                    break
                }
            }

            // 10. Normal tags (including <meta> and <link> filtering)
            if let sanitizedTag = sanitizeSingleTag(rawTag) {
                output.append(sanitizedTag)
            }
            cursor = afterTagEnd
        }

        return output
    }

    private static func findCommentEnd(in html: String, from commentBodyStart: String.Index) -> String.Index? {
        let end = html.endIndex
        guard commentBodyStart < end else {
            return nil
        }

        // HTML5 abrupt-closing empty comments: <!--> and <!--->
        if html[commentBodyStart] == ">" {
            return html.index(after: commentBodyStart)
        }
        if html[commentBodyStart..<end].hasPrefix("->") {
            return html.index(commentBodyStart, offsetBy: 2)
        }

        var idx = commentBodyStart
        while idx < end {
            if html[idx] == "-" {
                let next1 = html.index(after: idx)
                if next1 < end, html[next1] == "-" {
                    let next2 = html.index(after: next1)
                    if next2 < end {
                        if html[next2] == ">" {
                            return html.index(after: next2)
                        }
                        if html[next2] == "!" {
                            let next3 = html.index(after: next2)
                            if next3 < end, html[next3] == ">" {
                                return html.index(after: next3)
                            }
                        }
                    }
                }
            }
            idx = html.index(after: idx)
        }
        return nil
    }

    private static func findClosingTag(
        named targetLowerName: String,
        in html: String,
        from start: String.Index
    ) -> (bodyEnd: String.Index, afterCloseTag: String.Index)? {
        let end = html.endIndex
        var idx = start

        while idx < end {
            guard let ltIndex = html[idx..<end].firstIndex(of: "<") else {
                return nil
            }
            let slashIndex = html.index(after: ltIndex)
            guard slashIndex < end else {
                return nil
            }
            if html[slashIndex] == "/" {
                let nameStart = html.index(after: slashIndex)
                if let afterName = matchASCIICaseInsensitivePrefix(targetLowerName, in: html, at: nameStart),
                   afterName < end {
                    let delim = html[afterName]
                    if delim == ">" {
                        return (bodyEnd: ltIndex, afterCloseTag: html.index(after: afterName))
                    }
                    if delim.isWhitespace || delim == "/" {
                        let afterDelim = html.index(after: afterName)
                        if let closeGT = html[afterDelim..<end].firstIndex(of: ">") {
                            return (bodyEnd: ltIndex, afterCloseTag: html.index(after: closeGT))
                        }
                        return nil
                    }
                }
            }
            idx = slashIndex
        }

        return nil
    }

    private static func findTagEnd(
        in html: String,
        from start: String.Index,
        lastGreaterThanIndex: String.Index?,
        knownFailingTagStarts: inout Set<String.Index>
    ) -> String.Index? {
        guard let lastGT = lastGreaterThanIndex, start < lastGT else {
            return nil
        }
        if knownFailingTagStarts.contains(start) {
            return nil
        }

        var index = html.index(after: start)
        var quote: Character? = nil
        var expectingAttributeValue = false
        var unquotedTagStarts: [String.Index] = [start]

        while index < html.endIndex {
            let ch = html[index]
            if let activeQuote = quote {
                if ch == activeQuote {
                    quote = nil
                }
            } else if expectingAttributeValue {
                if ch == "\"" || ch == "'" {
                    quote = ch
                    expectingAttributeValue = false
                } else if ch == ">" {
                    return index
                } else if !ch.isWhitespace {
                    expectingAttributeValue = false
                    if ch == "<" {
                        if knownFailingTagStarts.contains(index) {
                            for failed in unquotedTagStarts {
                                knownFailingTagStarts.insert(failed)
                            }
                            return nil
                        }
                        unquotedTagStarts.append(index)
                    }
                }
            } else {
                if ch == ">" {
                    return index
                } else if ch == "=" {
                    expectingAttributeValue = true
                } else if ch == "<" {
                    if knownFailingTagStarts.contains(index) {
                        for failed in unquotedTagStarts {
                            knownFailingTagStarts.insert(failed)
                        }
                        return nil
                    }
                    unquotedTagStarts.append(index)
                }
            }
            index = html.index(after: index)
        }

        for failed in unquotedTagStarts {
            knownFailingTagStarts.insert(failed)
        }
        return nil
    }

    private static func isSelfClosingTag(_ rawTag: String) -> Bool {
        guard rawTag.count >= 3, rawTag.first == "<", rawTag.last == ">" else {
            return false
        }
        let innerStart = rawTag.index(after: rawTag.startIndex)
        let innerEnd = rawTag.index(before: rawTag.endIndex)
        let trimmed = rawTag[innerStart..<innerEnd].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/")
    }

    private struct ParsedAttribute {
        let name: String
        let value: String?
    }

    private static func sanitizeSingleTag(_ rawTag: String) -> String? {
        guard rawTag.count >= 3, rawTag.first == "<", rawTag.last == ">" else {
            return nil
        }

        let innerStart = rawTag.index(after: rawTag.startIndex)
        let innerEnd = rawTag.index(before: rawTag.endIndex)
        let inner = rawTag[innerStart..<innerEnd]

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
        guard isValidTagName(tagName) else {
            return nil
        }
        let lowerTagName = tagName.lowercased()
        if allForbiddenTags.contains(lowerTagName) {
            return nil
        }

        let trimmedTrailing = inner[cursor..<inner.endIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        let isSelfClosing = trimmedTrailing.hasSuffix("/")
        var attrSlice = inner[cursor..<inner.endIndex]
        if isSelfClosing, let slashIndex = attrSlice.lastIndex(of: "/") {
            attrSlice = attrSlice[..<slashIndex]
        }

        let attributes = parseAttributes(from: attrSlice)

        // Drop <meta http-equiv="refresh|content-security-policy|set-cookie">
        if lowerTagName == "meta" {
            for attr in attributes where attr.name.lowercased() == "http-equiv" {
                if let value = attr.value {
                    let normalizedEquiv = normalizedURIForInspection(value)
                    if normalizedEquiv == "refresh"
                        || normalizedEquiv == "content-security-policy"
                        || normalizedEquiv == "set-cookie" {
                        return nil
                    }
                }
            }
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
            guard isValidAttributeName(attr.name) else {
                continue
            }
            let lowerName = attr.name.lowercased()

            // Strip all inline event handlers (onclick, onerror, onload, etc.) and srcdoc
            if isEventHandlerAttribute(lowerName) || lowerName == "srcdoc" {
                continue
            }

            if lowerName == "href" || lowerName == "xlink:href" {
                guard let value = attr.value else {
                    keptAttributes.append(attr)
                    continue
                }
                if isScriptURI(value) {
                    keptAttributes.append(ParsedAttribute(name: attr.name, value: "#"))
                    continue
                }
                // For non-anchor elements (e.g. SVG <image xlink:href="https://...">), block external network URIs
                if lowerTagName != "a", isDisallowedExternalOrScriptURI(value) {
                    continue
                }
                keptAttributes.append(attr)
                continue
            }

            if lowerName == "src"
                || lowerName == "poster"
                || lowerName == "data"
                || lowerName == "background"
                || lowerName == "formaction"
                || lowerName == "action"
                || lowerName == "ping" {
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
                            ParsedAttribute(name: attr.name, value: filtered)
                        )
                    }
                }
                continue
            }

            if lowerName == "style", let value = attr.value {
                let decodedStyle = decodeHTMLEntitiesToFixedPoint(value)
                let cleanedStyle = sanitizeCSS(decodedStyle)
                keptAttributes.append(
                    ParsedAttribute(name: attr.name, value: cleanedStyle)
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
                rebuilt.append("=\"")
                rebuilt.append(
                    escapeAttributeValue(value, escapeAmpersand: attr.name.lowercased() == "style")
                )
                rebuilt.append("\"")
            }
        }
        if isSelfClosing {
            if htmlVoidElements.contains(lowerTagName) {
                rebuilt.append(" />")
            } else {
                rebuilt.append("></")
                rebuilt.append(tagName)
                rebuilt.append(">")
            }
        } else {
            rebuilt.append(">")
        }
        return rebuilt
    }

    private static func escapeAttributeValue(_ value: String, escapeAmpersand: Bool = false) -> String {
        var escaped = String()
        escaped.reserveCapacity(value.count)
        for ch in value {
            switch ch {
            case "&" where escapeAmpersand:
                escaped.append("&amp;")
            case "\"":
                escaped.append("&quot;")
            case "<":
                escaped.append("&lt;")
            case ">":
                escaped.append("&gt;")
            default:
                escaped.append(ch)
            }
        }
        return escaped
    }

    private static func parseAttributes(from slice: Substring) -> [ParsedAttribute] {
        var attributes: [ParsedAttribute] = []
        var cursor = slice.startIndex
        let end = slice.endIndex

        while cursor < end {
            while cursor < end, slice[cursor].isWhitespace || slice[cursor] == "/" {
                cursor = slice.index(after: cursor)
            }
            guard cursor < end else {
                break
            }

            let nameStart = cursor
            while cursor < end,
                  !slice[cursor].isWhitespace,
                  slice[cursor] != "=",
                  slice[cursor] != "/" {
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
                attributes.append(ParsedAttribute(name: name, value: nil))
                continue
            }

            cursor = slice.index(after: cursor) // skip '='
            while cursor < end, slice[cursor].isWhitespace {
                cursor = slice.index(after: cursor)
            }

            guard cursor < end else {
                attributes.append(ParsedAttribute(name: name, value: ""))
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
                attributes.append(ParsedAttribute(name: name, value: value))
            } else {
                let valStart = cursor
                while cursor < end, !slice[cursor].isWhitespace {
                    cursor = slice.index(after: cursor)
                }
                let value = String(slice[valStart..<cursor])
                attributes.append(ParsedAttribute(name: name, value: value))
            }
        }

        return attributes
    }

    private static func isASCIILetter(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
            return false
        }
        return (scalar.value >= 65 && scalar.value <= 90)
            || (scalar.value >= 97 && scalar.value <= 122)
    }

    private static func asciiDecimalValue(_ ch: Character) -> UInt32? {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
            return nil
        }
        if scalar.value >= 48 && scalar.value <= 57 {
            return scalar.value - 48
        }
        return nil
    }

    private static func asciiHexValue(_ ch: Character) -> UInt32? {
        guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
            return nil
        }
        let v = scalar.value
        if v >= 48 && v <= 57 {
            return v - 48
        }
        if v >= 65 && v <= 70 {
            return v - 55
        }
        if v >= 97 && v <= 102 {
            return v - 87
        }
        return nil
    }

    private static func matchASCIICaseInsensitivePrefix(
        _ lowerASCIIPrefix: String,
        in text: String,
        at start: String.Index
    ) -> String.Index? {
        var textIndex = start
        for prefixScalar in lowerASCIIPrefix.unicodeScalars {
            guard textIndex < text.endIndex else {
                return nil
            }
            let ch = text[textIndex]
            guard ch.unicodeScalars.count == 1, let scalar = ch.unicodeScalars.first else {
                return nil
            }
            let lowerValue: UInt32 = (scalar.value >= 65 && scalar.value <= 90)
                ? (scalar.value + 32)
                : scalar.value
            guard lowerValue == prefixScalar.value else {
                return nil
            }
            textIndex = text.index(after: textIndex)
        }
        return textIndex
    }

    private static func isValidTagName(_ name: String) -> Bool {
        guard let first = name.first, isASCIILetter(first) else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 65 && v <= 90)
                || (v >= 97 && v <= 122)
                || (v >= 48 && v <= 57)
                || v == 45 // -
                || v == 58 // :
        }
    }

    private static func isValidAttributeName(_ name: String) -> Bool {
        guard let firstScalar = name.unicodeScalars.first,
              (firstScalar.value >= 65 && firstScalar.value <= 90)
                || (firstScalar.value >= 97 && firstScalar.value <= 122)
                || firstScalar.value == 95 else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 65 && v <= 90)
                || (v >= 97 && v <= 122)
                || (v >= 48 && v <= 57)
                || v == 45 // -
                || v == 95 // _
                || v == 58 // :
                || v == 46 // .
        }
    }

    private static func isEventHandlerAttribute(_ lowerName: String) -> Bool {
        guard lowerName.hasPrefix("on"), lowerName.count >= 3 else {
            return false
        }
        return lowerName.dropFirst(2).unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 97 && v <= 122)
                || (v >= 48 && v <= 57)
                || v == 45 // -
                || v == 95 // _
        }
    }

    private static func decodeNamedEntity(_ lowerName: String) -> Character? {
        switch lowerName {
        case "colon":
            return ":"
        case "tab":
            return "\t"
        case "newline":
            return "\n"
        case "amp":
            return "&"
        case "sol":
            return "/"
        case "quot":
            return "\""
        case "apos":
            return "'"
        case "lt":
            return "<"
        case "gt":
            return ">"
        case "nbsp":
            return " "
        default:
            return nil
        }
    }

    private static func decodeHTMLEntitiesToFixedPoint(_ input: String, maxPasses: Int = 8) -> String {
        var current = input
        for _ in 0..<maxPasses {
            let next = decodeHTMLEntities(current)
            if next == current {
                return next
            }
            current = next
        }
        return ""
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else {
            return input
        }

        var result = String()
        result.reserveCapacity(input.count)

        var cursor = input.startIndex
        let end = input.endIndex

        while cursor < end {
            let ch = input[cursor]
            guard ch == "&" else {
                result.append(ch)
                cursor = input.index(after: cursor)
                continue
            }

            let afterAmp = input.index(after: cursor)
            guard afterAmp < end else {
                result.append("&")
                break
            }

            if input[afterAmp] == "#" {
                let numStart = input.index(after: afterAmp)
                if numStart < end, input[numStart] == "x" || input[numStart] == "X" {
                    let hexStart = input.index(after: numStart)
                    var scan = hexStart
                    var value: UInt32 = 0
                    var hasDigits = false
                    var overflowed = false

                    while scan < end, let hexDigit = asciiHexValue(input[scan]) {
                        hasDigits = true
                        if !overflowed {
                            if value > 0x10FFFF {
                                overflowed = true
                            } else {
                                value = (value &* 16) &+ hexDigit
                                if value > 0x10FFFF {
                                    overflowed = true
                                }
                            }
                        }
                        scan = input.index(after: scan)
                    }

                    if hasDigits {
                        if scan < end, input[scan] == ";" {
                            scan = input.index(after: scan)
                        }
                        if !overflowed, let scalar = Unicode.Scalar(value) {
                            result.append(Character(scalar))
                        }
                        cursor = scan
                        continue
                    }
                } else {
                    var scan = numStart
                    var value: UInt32 = 0
                    var hasDigits = false
                    var overflowed = false

                    while scan < end, let decDigit = asciiDecimalValue(input[scan]) {
                        hasDigits = true
                        if !overflowed {
                            if value > 0x10FFFF {
                                overflowed = true
                            } else {
                                value = (value &* 10) &+ decDigit
                                if value > 0x10FFFF {
                                    overflowed = true
                                }
                            }
                        }
                        scan = input.index(after: scan)
                    }

                    if hasDigits {
                        if scan < end, input[scan] == ";" {
                            scan = input.index(after: scan)
                        }
                        if !overflowed, let scalar = Unicode.Scalar(value) {
                            result.append(Character(scalar))
                        }
                        cursor = scan
                        continue
                    }
                }
            } else {
                var scan = afterAmp
                while scan < end, isASCIILetter(input[scan]) {
                    scan = input.index(after: scan)
                }
                if scan > afterAmp, scan < end, input[scan] == ";" {
                    let entityName = input[afterAmp..<scan].lowercased()
                    if let decoded = decodeNamedEntity(entityName) {
                        result.append(decoded)
                        cursor = input.index(after: scan)
                        continue
                    }
                }
            }

            result.append("&")
            cursor = afterAmp
        }

        return result
    }

    private static func normalizedURIForInspection(_ value: String) -> String {
        let decoded = decodeHTMLEntities(value)
        let stripped = decoded.unicodeScalars.filter { scalar in
            scalar.value > 0x20
                && scalar.value != 0x7F
                && !CharacterSet.controlCharacters.contains(scalar)
                && !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        return String(String.UnicodeScalarView(stripped)).lowercased()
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
