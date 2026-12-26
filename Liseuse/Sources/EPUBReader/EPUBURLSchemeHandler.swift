import Foundation
import WebKit

/// 100%-offline in-memory `WKURLSchemeHandler` serving EPUB chapters and manifest
/// resources directly from a `DecryptedEPUBSession` with zero disk or network I/O.
@MainActor
final class EPUBURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private(set) var session: DecryptedEPUBSession?
    private(set) var typography: EPUBTypographySettings

    private var knownChapterPaths: Set<String> = []
    private var allowedResourcePaths: Set<String> = []
    private var activeTaskIDs: Set<ObjectIdentifier> = []
    private var stoppedTaskIDs: Set<ObjectIdentifier> = []

    private static let svgForeignObjectRegex = try! NSRegularExpression(
        pattern: #"<foreignObject(?:\s[^>]*)?>[\s\S]*?</foreignObject\s*>"#,
        options: [.caseInsensitive]
    )

    private static let svgSelfClosingForeignObjectRegex = try! NSRegularExpression(
        pattern: #"<foreignObject(?:\s[^>]*)?/>"#,
        options: [.caseInsensitive]
    )

    private static let svgDoctypeRegex = try! NSRegularExpression(
        pattern: #"<!DOCTYPE\b(?:\[[\s\S]*?\]|[^>])*>"#,
        options: [.caseInsensitive]
    )

    private static let svgAnimationContainerRegex = try! NSRegularExpression(
        pattern: #"<(?:animate|animateTransform|animateMotion|set)(?:\s[^>]*)?>[\s\S]*?</(?:animate|animateTransform|animateMotion|set)\s*>"#,
        options: [.caseInsensitive]
    )

    private static let svgAnimationSelfClosingRegex = try! NSRegularExpression(
        pattern: #"<(?:animate|animateTransform|animateMotion|set)(?:\s[^>]*)?/?>"#,
        options: [.caseInsensitive]
    )

    private static let svgUnsafeHrefRegex = try! NSRegularExpression(
        pattern: #"\s+(?:xlink:)?href\s*=\s*(?:"[^"]*(?::|//|&)[^"]*"|'[^']*(?::|//|&)[^']*')"#,
        options: [.caseInsensitive]
    )

    init(
        session: DecryptedEPUBSession? = nil,
        typography: EPUBTypographySettings = EPUBTypographySettings()
    ) {
        self.typography = typography
        super.init()
        update(session: session, typography: typography)
    }

    func update(session: DecryptedEPUBSession?, typography: EPUBTypographySettings) {
        self.session = session
        self.typography = typography

        if let session, !session.isClosed, let package = session.package {
            let chapterPaths = Set(package.chapters.map(\.archivePath))
            self.knownChapterPaths = chapterPaths
            self.allowedResourcePaths = Set(package.manifestByPath.keys).union(chapterPaths)
        } else {
            self.knownChapterPaths = []
            self.allowedResourcePaths = []
        }
    }

    func updateTypography(_ typography: EPUBTypographySettings) {
        self.typography = typography
    }

    func detachSession() {
        self.session = nil
        self.knownChapterPaths = []
        self.allowedResourcePaths = []
    }

    // MARK: - WKURLSchemeHandler

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        stoppedTaskIDs.remove(taskID)
        activeTaskIDs.insert(taskID)
        defer {
            activeTaskIDs.remove(taskID)
            stoppedTaskIDs.remove(taskID)
        }

        guard let session,
              !session.isClosed,
              let package = session.package,
              let requestURL = urlSchemeTask.request.url else {
            failTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        let decision = EPUBResourceRequestPolicy.evaluateRequestURL(
            requestURL,
            expectedSessionToken: session.sessionToken,
            knownChapterPaths: knownChapterPaths
        )

        let targetArchivePath: String
        let isChapterRoute: Bool

        switch decision {
        case .blockExternal:
            failTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
            return
        case .navigateToChapter(let archivePath, _):
            targetArchivePath = archivePath
            isChapterRoute = true
        case .allowLocalResource(let archivePath):
            targetArchivePath = archivePath
            isChapterRoute = false
        }

        guard !targetArchivePath.lowercased().hasPrefix("meta-inf/"),
              allowedResourcePaths.contains(targetArchivePath) else {
            failTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        let rawData: Data
        do {
            rawData = try session.resourceData(at: targetArchivePath)
        } catch {
            VaultLogger.error("Failed to extract in-memory EPUB resource", code: "epub_scheme_read")
            failTask(urlSchemeTask, taskID: taskID, code: NSURLErrorFileDoesNotExist)
            return
        }

        let (responseData, contentType) = transformResource(
            rawData: rawData,
            archivePath: targetArchivePath,
            isChapterRoute: isChapterRoute,
            manifestMediaType: package.manifestByPath[targetArchivePath]?.mediaType,
            sessionToken: session.sessionToken
        )

        let headerFields: [String: String] = [
            "Content-Type": contentType,
            "Content-Length": "\(responseData.count)",
            "Cache-Control": "no-store",
            "Content-Security-Policy": EPUBContentSanitizer.strictContentSecurityPolicy
        ]

        guard let response = HTTPURLResponse(
            url: requestURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headerFields
        ) else {
            failTask(urlSchemeTask, taskID: taskID, code: NSURLErrorCannotDecodeRawData)
            return
        }

        guard isTaskActive(taskID) else {
            return
        }
        urlSchemeTask.didReceive(response)

        guard isTaskActive(taskID) else {
            return
        }
        urlSchemeTask.didReceive(responseData)

        guard isTaskActive(taskID) else {
            return
        }
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        if activeTaskIDs.remove(taskID) != nil {
            stoppedTaskIDs.insert(taskID)
        }
    }

    // MARK: - Content Transformation

    private func transformResource(
        rawData: Data,
        archivePath: String,
        isChapterRoute: Bool,
        manifestMediaType: String?,
        sessionToken: String
    ) -> (data: Data, contentType: String) {
        let pathExtension = (archivePath as NSString).pathExtension.lowercased()
        let lowerMediaType = manifestMediaType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""

        if isChapterRoute
            || pathExtension == "xhtml"
            || pathExtension == "html"
            || pathExtension == "htm"
            || lowerMediaType == "application/xhtml+xml"
            || lowerMediaType == "text/html" {
            let decoded = Self.decodeText(from: rawData)
            let sanitizedHTML = EPUBContentSanitizer.sanitizeChapterHTML(
                decoded,
                chapterArchivePath: archivePath,
                sessionToken: sessionToken,
                typography: typography
            )
            return (Data(sanitizedHTML.utf8), "text/html; charset=utf-8")
        }

        if pathExtension == "css" || lowerMediaType == "text/css" {
            let decoded = Self.decodeText(from: rawData)
            let sanitizedCSS = EPUBContentSanitizer.sanitizeCSS(decoded)
            return (Data(sanitizedCSS.utf8), "text/css; charset=utf-8")
        }

        if pathExtension == "svg" || lowerMediaType == "image/svg+xml" {
            let decoded = Self.decodeText(from: rawData)
            let sanitizedSVG = Self.sanitizeSVG(decoded, sessionToken: sessionToken)
            return (Data(sanitizedSVG.utf8), "image/svg+xml; charset=utf-8")
        }

        return (rawData, EPUBResourceRequestPolicy.mimeType(for: archivePath))
    }

    static func sanitizeSVG(_ rawSVG: String, sessionToken: String) -> String {
        let fallbackSVG = "<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>"

        var precleaned = replaceMatches(of: svgDoctypeRegex, in: rawSVG, with: "")
        precleaned = replaceMatches(of: svgForeignObjectRegex, in: precleaned, with: "")
        precleaned = replaceMatches(of: svgSelfClosingForeignObjectRegex, in: precleaned, with: "")
        precleaned = replaceMatches(of: svgAnimationContainerRegex, in: precleaned, with: "")
        precleaned = replaceMatches(of: svgAnimationSelfClosingRegex, in: precleaned, with: "")

        let wrapped = EPUBContentSanitizer.sanitizeChapterHTML(
            precleaned,
            chapterArchivePath: "asset.svg",
            sessionToken: sessionToken,
            typography: EPUBTypographySettings()
        )

        guard let bodyOpenRange = wrapped.range(of: "<body>", options: .caseInsensitive),
              let bodyCloseRange = wrapped.range(of: "</body>", options: [.caseInsensitive, .backwards]),
              bodyOpenRange.upperBound <= bodyCloseRange.lowerBound else {
            return fallbackSVG
        }

        var innerSVG = String(wrapped[bodyOpenRange.upperBound..<bodyCloseRange.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        innerSVG = replaceMatches(of: svgUnsafeHrefRegex, in: innerSVG, with: "")

        guard let svgOpenRange = innerSVG.range(of: "<svg", options: .caseInsensitive),
              let svgCloseRange = innerSVG.range(of: "</svg>", options: [.caseInsensitive, .backwards]),
              svgOpenRange.lowerBound < svgCloseRange.upperBound else {
            return fallbackSVG
        }

        return String(innerSVG[svgOpenRange.lowerBound..<svgCloseRange.upperBound])
    }

    // MARK: - Private Helpers

    private func isTaskActive(_ taskID: ObjectIdentifier) -> Bool {
        activeTaskIDs.contains(taskID) && !stoppedTaskIDs.contains(taskID)
    }

    private func failTask(
        _ urlSchemeTask: WKURLSchemeTask,
        taskID: ObjectIdentifier,
        code: Int
    ) {
        guard isTaskActive(taskID) else {
            return
        }
        let error = NSError(domain: NSURLErrorDomain, code: code)
        urlSchemeTask.didFailWithError(error)
    }

    private static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func replaceMatches(
        of regex: NSRegularExpression,
        in text: String,
        with template: String
    ) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
