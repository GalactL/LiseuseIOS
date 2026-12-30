import Foundation
import WebKit

private struct SchemeTaskBox: @unchecked Sendable {
    let task: any WKURLSchemeTask
    let id: ObjectIdentifier
}

/// 100%-offline in-memory `WKURLSchemeHandler` serving EPUB chapters and manifest
/// resources directly from a `DecryptedEPUBSession` with background ZIP extraction
/// and sanitization plus an in-memory per-session adjacent chapter cache.
@MainActor
final class EPUBURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private(set) var session: DecryptedEPUBSession?
    private(set) var typography: EPUBTypographySettings

    private(set) var knownChapterPaths: Set<String> = []
    private var allowedResourcePaths: Set<String> = []
    private var activeTaskIDs: Set<ObjectIdentifier> = []
    private var stoppedTaskIDs: Set<ObjectIdentifier> = []

    nonisolated private static let workerQueue = DispatchQueue(
        label: "com.galactl.liseuse.epub.scheme-worker",
        qos: .userInitiated,
        attributes: .concurrent
    )

    nonisolated private static let prefetchQueue = DispatchQueue(
        label: "com.galactl.liseuse.epub.chapter-prefetch",
        qos: .utility,
        attributes: .concurrent
    )

    nonisolated private static let svgForeignObjectRegex = try! NSRegularExpression(
        pattern: #"<foreignObject(?:\s[^>]*)?>[\s\S]*?</foreignObject\s*>"#,
        options: [.caseInsensitive]
    )

    nonisolated private static let svgSelfClosingForeignObjectRegex = try! NSRegularExpression(
        pattern: #"<foreignObject(?:\s[^>]*)?/>"#,
        options: [.caseInsensitive]
    )

    nonisolated private static let svgDoctypeRegex = try! NSRegularExpression(
        pattern: #"<!DOCTYPE\b(?:\[[\s\S]*?\]|[^>])*>"#,
        options: [.caseInsensitive]
    )

    nonisolated private static let svgAnimationContainerRegex = try! NSRegularExpression(
        pattern: #"<(?:animate|animateTransform|animateMotion|set)(?:\s[^>]*)?>[\s\S]*?</(?:animate|animateTransform|animateMotion|set)\s*>"#,
        options: [.caseInsensitive]
    )

    nonisolated private static let svgAnimationSelfClosingRegex = try! NSRegularExpression(
        pattern: #"<(?:animate|animateTransform|animateMotion|set)(?:\s[^>]*)?/?>"#,
        options: [.caseInsensitive]
    )

    nonisolated private static let svgUnsafeHrefRegex = try! NSRegularExpression(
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
        let typographyChanged = self.typography != typography
        let sessionChanged = self.session !== session
        self.session = session
        self.typography = typography

        if let session, !session.isClosed, let package = session.package {
            if sessionChanged || (knownChapterPaths.isEmpty && !package.chapters.isEmpty) {
                let chapterPaths = Set(package.chapters.map(\.archivePath))
                self.knownChapterPaths = chapterPaths
                self.allowedResourcePaths = Set(package.manifestByPath.keys).union(chapterPaths)
            }
            if typographyChanged && !sessionChanged {
                session.clearPreparedChapterCache()
            }
        } else {
            self.knownChapterPaths = []
            self.allowedResourcePaths = []
        }
    }

    func updateTypography(_ typography: EPUBTypographySettings) {
        if self.typography != typography {
            self.typography = typography
            session?.clearPreparedChapterCache()
        }
    }

    func detachSession() {
        self.session = nil
        self.knownChapterPaths = []
        self.allowedResourcePaths = []
    }

    /// Pre-extracts and sanitizes adjacent chapters (`N+1`, `N-1`) off `@MainActor`
    /// into the session's bounded in-memory cache so chapter crossings render immediately.
    func prefetchAdjacentChapters(around chapterIndex: Int) {
        guard let session,
              !session.isClosed,
              let package = session.package else {
            return
        }

        let currentTypography = typography
        let sessionToken = session.sessionToken
        let candidateIndices = [chapterIndex + 1, chapterIndex - 1]

        for candidateIndex in candidateIndices where package.chapters.indices.contains(candidateIndex) {
            let chapter = package.chapters[candidateIndex]
            let archivePath = chapter.archivePath
            guard !archivePath.lowercased().hasPrefix("meta-inf/"),
                  allowedResourcePaths.contains(archivePath),
                  session.cachedPreparedChapter(at: archivePath, typography: currentTypography) == nil else {
                continue
            }

            let manifestMediaType = package.manifestByPath[archivePath]?.mediaType ?? chapter.mediaType
            Self.prefetchQueue.async {
                guard !session.isClosed else {
                    return
                }
                if session.cachedPreparedChapter(at: archivePath, typography: currentTypography) != nil {
                    return
                }
                guard let rawData = try? session.resourceData(at: archivePath) else {
                    return
                }
                guard !session.isClosed else {
                    return
                }
                let transformed = Self.transformResource(
                    rawData: rawData,
                    archivePath: archivePath,
                    isChapterRoute: true,
                    manifestMediaType: manifestMediaType,
                    sessionToken: sessionToken,
                    typography: currentTypography
                )
                session.storePreparedChapter(
                    DecryptedEPUBSession.PreparedChapterResource(
                        data: transformed.data,
                        contentType: transformed.contentType
                    ),
                    at: archivePath,
                    typography: currentTypography
                )
            }
        }
    }

    // MARK: - WKURLSchemeHandler

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        stoppedTaskIDs.remove(taskID)
        activeTaskIDs.insert(taskID)

        guard let session,
              !session.isClosed,
              let package = session.package,
              let requestURL = urlSchemeTask.request.url else {
            failAndCleanupTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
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
            failAndCleanupTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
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
            failAndCleanupTask(urlSchemeTask, taskID: taskID, code: NSURLErrorNoPermissionsToReadFile)
            return
        }

        let currentTypography = typography
        if isChapterRoute,
           let cached = session.cachedPreparedChapter(
               at: targetArchivePath,
               typography: currentTypography
           ) {
            deliverResponseAndCleanup(
                urlSchemeTask,
                taskID: taskID,
                requestURL: requestURL,
                responseData: cached.data,
                contentType: cached.contentType
            )
            return
        }

        let taskBox = SchemeTaskBox(task: urlSchemeTask, id: taskID)
        let manifestMediaType = package.manifestByPath[targetArchivePath]?.mediaType
        let sessionToken = session.sessionToken

        Self.workerQueue.async { [weak self] in
            let outcome: Result<(data: Data, contentType: String), Error>
            do {
                let rawData = try session.resourceData(at: targetArchivePath)
                let transformed = Self.transformResource(
                    rawData: rawData,
                    archivePath: targetArchivePath,
                    isChapterRoute: isChapterRoute,
                    manifestMediaType: manifestMediaType,
                    sessionToken: sessionToken,
                    typography: currentTypography
                )
                if isChapterRoute {
                    session.storePreparedChapter(
                        DecryptedEPUBSession.PreparedChapterResource(
                            data: transformed.data,
                            contentType: transformed.contentType
                        ),
                        at: targetArchivePath,
                        typography: currentTypography
                    )
                }
                outcome = .success(transformed)
            } catch {
                outcome = .failure(error)
            }

            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else {
                        return
                    }
                    guard self.session === session, !session.isClosed else {
                        self.failAndCleanupTask(
                            taskBox.task,
                            taskID: taskBox.id,
                            code: NSURLErrorCancelled
                        )
                        return
                    }
                    switch outcome {
                    case .success(let transformed):
                        self.deliverResponseAndCleanup(
                            taskBox.task,
                            taskID: taskBox.id,
                            requestURL: requestURL,
                            responseData: transformed.data,
                            contentType: transformed.contentType
                        )
                    case .failure:
                        VaultLogger.error("Failed to extract in-memory EPUB resource", code: "epub_scheme_read")
                        self.failAndCleanupTask(
                            taskBox.task,
                            taskID: taskBox.id,
                            code: NSURLErrorFileDoesNotExist
                        )
                    }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        let taskID = ObjectIdentifier(urlSchemeTask)
        if activeTaskIDs.remove(taskID) != nil {
            stoppedTaskIDs.insert(taskID)
        }
    }

    // MARK: - Content Transformation

    nonisolated private static func transformResource(
        rawData: Data,
        archivePath: String,
        isChapterRoute: Bool,
        manifestMediaType: String?,
        sessionToken: String,
        typography: EPUBTypographySettings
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

    nonisolated static func sanitizeSVG(_ rawSVG: String, sessionToken: String) -> String {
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

    private func deliverResponseAndCleanup(
        _ urlSchemeTask: WKURLSchemeTask,
        taskID: ObjectIdentifier,
        requestURL: URL,
        responseData: Data,
        contentType: String
    ) {
        defer {
            activeTaskIDs.remove(taskID)
            stoppedTaskIDs.remove(taskID)
        }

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

    private func failAndCleanupTask(
        _ urlSchemeTask: WKURLSchemeTask,
        taskID: ObjectIdentifier,
        code: Int
    ) {
        defer {
            activeTaskIDs.remove(taskID)
            stoppedTaskIDs.remove(taskID)
        }
        failTask(urlSchemeTask, taskID: taskID, code: code)
    }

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

    nonisolated private static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated private static func replaceMatches(
        of regex: NSRegularExpression,
        in text: String,
        with template: String
    ) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
