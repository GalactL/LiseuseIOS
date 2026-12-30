import Foundation

extension ReaderFontFamily {
    var displayName: String {
        switch self {
        case .serif:
            return "Serif"
        case .sansSerif:
            return "Sans-serif"
        case .dyslexic:
            return "Lisible"
        }
    }

    var cssFontFamily: String {
        switch self {
        case .serif:
            return "\"Iowan Old Style\", \"Georgia\", \"Palatino\", serif"
        case .sansSerif:
            return "-apple-system, \"SF Pro Text\", \"Helvetica Neue\", sans-serif"
        case .dyslexic:
            return "\"Atkinson Hyperlegible\", \"Verdana\", \"Trebuchet MS\", -apple-system, sans-serif"
        }
    }

    var letterSpacingCSS: String {
        switch self {
        case .dyslexic:
            return "0.03em"
        case .serif, .sansSerif:
            return "normal"
        }
    }

    var wordSpacingCSS: String {
        switch self {
        case .dyslexic:
            return "0.08em"
        case .serif, .sansSerif:
            return "normal"
        }
    }
}

extension ReaderLineSpacing {
    var displayName: String {
        switch self {
        case .compact:
            return "Compact"
        case .normal:
            return "Normal"
        case .relaxed:
            return "Aéré"
        }
    }

    var cssMultiplier: Double {
        switch self {
        case .compact:
            return 1.28
        case .normal:
            return 1.58
        case .relaxed:
            return 1.90
        }
    }
}

enum EPUBTypographyLimits {
    static let minFontSizePoints: Double = 13.0
    static let maxFontSizePoints: Double = 32.0
    static let fontSizeStepPoints: Double = 1.5

    static func clampFontSize(_ value: Double) -> Double {
        guard value.isFinite else {
            return ReaderPreferences.default.fontSizePoints
        }
        return min(max(value, minFontSizePoints), maxFontSizePoints)
    }
}

enum EPUBPinchFontResizePolicy {
    static let userDefaultsKey = "liseuse.epub.pinchFontResizeEnabled"
    static let deadZoneScaleThreshold: Double = 0.08
    static let stepPoints: Double = 0.5
    static let pointsPerUnitScale: Double = 14.0

    static func isEnabled(in userDefaults: UserDefaults = .standard) -> Bool {
        if userDefaults.object(forKey: userDefaultsKey) == nil {
            return true
        }
        return userDefaults.bool(forKey: userDefaultsKey)
    }

    static func setEnabled(_ enabled: Bool, in userDefaults: UserDefaults = .standard) {
        userDefaults.set(enabled, forKey: userDefaultsKey)
    }

    /// Computes snapped target font size during a pinch gesture.
    /// Returns `nil` while scale stays inside the anti-false-gesture dead zone (`|scale - 1.0| < deadZoneScaleThreshold`)
    /// unless `hasExitedDeadZone` is already true.
    static func resolvedFontSize(
        startingAt baseFontSize: Double,
        pinchScale: Double,
        hasExitedDeadZone: Bool
    ) -> (fontSize: Double, exitedDeadZone: Bool)? {
        guard baseFontSize.isFinite, pinchScale.isFinite, pinchScale > 0 else {
            return nil
        }

        let scaleDelta = pinchScale - 1.0
        if !hasExitedDeadZone && abs(scaleDelta) < deadZoneScaleThreshold {
            return nil
        }

        let effectiveDelta: Double
        if scaleDelta > 0 {
            effectiveDelta = max(0.0, scaleDelta - deadZoneScaleThreshold)
        } else if scaleDelta < 0 {
            effectiveDelta = min(0.0, scaleDelta + deadZoneScaleThreshold)
        } else {
            effectiveDelta = 0.0
        }

        let rawSize = baseFontSize + (effectiveDelta * pointsPerUnitScale)
        let snapped = (rawSize / stepPoints).rounded() * stepPoints
        let clamped = EPUBTypographyLimits.clampFontSize(snapped)
        return (fontSize: clamped, exitedDeadZone: true)
    }
}

struct EPUBTypographySettings: Equatable, Hashable, Sendable {
    var theme: ReadingTheme
    var fontFamily: ReaderFontFamily
    var fontSizePoints: Double
    var lineSpacing: ReaderLineSpacing
    var twoColumns: Bool

    init(
        theme: ReadingTheme = .papier,
        fontFamily: ReaderFontFamily = .serif,
        fontSizePoints: Double = ReaderPreferences.default.fontSizePoints,
        lineSpacing: ReaderLineSpacing = .normal,
        twoColumns: Bool = false
    ) {
        self.theme = theme
        self.fontFamily = fontFamily
        self.fontSizePoints = EPUBTypographyLimits.clampFontSize(fontSizePoints)
        self.lineSpacing = lineSpacing
        self.twoColumns = twoColumns
    }
}

struct EPUBReadingMetrics: Equatable, Sendable {
    let chapterIndex: Int
    let chapterCount: Int
    let chapterTitle: String?
    let chapterProgressFraction: Double
    let currentPageInChapter: Int
    let totalPagesInChapter: Int
    let globalProgressFraction: Double
    let globalPercentage: Int

    init(
        chapterIndex: Int,
        chapterCount: Int,
        chapterTitle: String? = nil,
        chapterProgressFraction: Double,
        currentPageInChapter: Int = 0,
        totalPagesInChapter: Int = 1
    ) {
        let safeChapterCount = max(0, chapterCount)
        let safeTotalPages = max(1, totalPagesInChapter)
        let clampedPageInChapter = min(max(currentPageInChapter, 0), safeTotalPages - 1)
        let clampedChapterProgress = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0

        self.chapterCount = safeChapterCount
        self.chapterTitle = chapterTitle
        self.totalPagesInChapter = safeTotalPages

        guard safeChapterCount > 0 else {
            self.chapterIndex = 0
            self.chapterProgressFraction = 0.0
            self.currentPageInChapter = 0
            self.globalProgressFraction = 0.0
            self.globalPercentage = 0
            return
        }

        let clampedChapter = min(max(chapterIndex, 0), safeChapterCount - 1)
        self.chapterIndex = clampedChapter
        self.chapterProgressFraction = clampedChapterProgress
        self.currentPageInChapter = clampedPageInChapter

        let isOnLastChapter = clampedChapter == safeChapterCount - 1
        let isOnLastPageOfMultiPageLastChapter = isOnLastChapter
            && safeTotalPages > 1
            && clampedPageInChapter >= safeTotalPages - 1

        let rawGlobal: Double
        if isOnLastChapter && (clampedChapterProgress >= 0.999 || isOnLastPageOfMultiPageLastChapter) {
            rawGlobal = 1.0
        } else {
            rawGlobal = (Double(clampedChapter) + clampedChapterProgress) / Double(safeChapterCount)
        }

        let clampedGlobal = min(max(rawGlobal, 0.0), 1.0)
        self.globalProgressFraction = clampedGlobal
        self.globalPercentage = min(max(Int((clampedGlobal * 100.0).rounded()), 0), 100)
    }

    var chapterIndicatorText: String {
        guard chapterCount > 0 else {
            return "Chapitre 0 / 0"
        }
        return "Chapitre \(chapterIndex + 1) / \(chapterCount)"
    }

    var sectionDisplayTitle: String {
        if let trimmed = chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty {
            return trimmed
        }
        guard chapterCount > 0 else {
            return "Section 0 / 0"
        }
        return "Section \(chapterIndex + 1) / \(chapterCount)"
    }

    var compactFooterLabel: String {
        if let trimmed = chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmed.isEmpty {
            return trimmed
        }
        guard chapterCount > 0 else {
            return "Section 0"
        }
        return "Section \(chapterIndex + 1)"
    }

    var chapterPageText: String {
        "Page \(currentPageInChapter + 1) / \(totalPagesInChapter)"
    }

    var percentageText: String {
        "\(globalPercentage) %"
    }

    static func automaticStatus(
        chapterIndex: Int,
        chapterCount: Int,
        chapterProgressFraction: Double,
        hasBeenOpened: Bool
    ) -> ReadingStatus {
        guard chapterCount > 0 else {
            return .toRead
        }
        let clampedChapter = min(max(chapterIndex, 0), chapterCount - 1)
        let clampedProgress = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0

        if clampedChapter >= chapterCount - 1 && clampedProgress >= 0.98 {
            return .finished
        }
        if hasBeenOpened || clampedChapter > 0 || clampedProgress > 0.001 {
            return .reading
        }
        return .toRead
    }
}

enum EPUBResourceRequestPolicy {
    static let scheme = "liseuse-epub"

    enum Decision: Equatable, Sendable {
        case allowLocalResource(archivePath: String)
        case navigateToChapter(archivePath: String, fragment: String?)
        case blockExternal
    }

    private static let pathSegmentAllowedCharacters: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/")
        return set
    }()

    private static let tokenAllowedCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-"
    )

    static func makeResourceURL(sessionToken: String, archivePath: String) -> URL? {
        let normalizedToken = sessionToken
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalizedToken.isEmpty,
              normalizedToken.unicodeScalars.allSatisfy({ tokenAllowedCharacters.contains($0) }) else {
            return nil
        }

        guard let normalizedPath = ZIPArchiveReader.normalizeRelativePath(archivePath) else {
            return nil
        }

        let encodedSegments = normalizedPath.split(separator: "/", omittingEmptySubsequences: true).compactMap {
            String($0).addingPercentEncoding(withAllowedCharacters: pathSegmentAllowedCharacters)
        }
        guard !encodedSegments.isEmpty else {
            return nil
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = normalizedToken
        components.percentEncodedPath = "/" + encodedSegments.joined(separator: "/")
        return components.url
    }

    static func evaluateRequestURL(
        _ url: URL?,
        expectedSessionToken: String,
        knownChapterPaths: Set<String>
    ) -> Decision {
        guard let url else {
            return .blockExternal
        }

        guard let urlScheme = url.scheme?.lowercased(),
              urlScheme == scheme else {
            return .blockExternal
        }

        guard url.user == nil, url.password == nil else {
            return .blockExternal
        }

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.user == nil,
              components.password == nil,
              components.port == nil else {
            return .blockExternal
        }

        let normalizedExpectedToken = expectedSessionToken
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalizedExpectedToken.isEmpty,
              let host = components.host?.lowercased(),
              host == normalizedExpectedToken else {
            return .blockExternal
        }

        let rawEncodedPath = components.percentEncodedPath
        let lowerRawEncoded = rawEncodedPath.lowercased()
        if rawEncodedPath.contains("..")
            || rawEncodedPath.contains("\\")
            || rawEncodedPath.contains("\0")
            || lowerRawEncoded.contains("%2e%2e")
            || lowerRawEncoded.contains("%5c")
            || lowerRawEncoded.contains("%00") {
            return .blockExternal
        }

        let decodedPath = components.path
        if decodedPath.contains("..")
            || decodedPath.contains("\\")
            || decodedPath.contains("\0") {
            return .blockExternal
        }

        guard decodedPath.hasPrefix("/") else {
            return .blockExternal
        }
        let relativePath = String(decodedPath.dropFirst())
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            return .blockExternal
        }

        guard let normalizedPath = ZIPArchiveReader.normalizeRelativePath(relativePath) else {
            return .blockExternal
        }

        if knownChapterPaths.contains(normalizedPath) {
            let fragment = components.fragment.flatMap { $0.isEmpty ? nil : $0 }
            return .navigateToChapter(archivePath: normalizedPath, fragment: fragment)
        }

        return .allowLocalResource(archivePath: normalizedPath)
    }

    static func mimeType(for archivePath: String) -> String {
        switch (archivePath as NSString).pathExtension.lowercased() {
        case "xhtml", "html", "htm":
            return "text/html; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "jpg", "jpeg":
            return "image/jpeg"
        case "png":
            return "image/png"
        case "gif":
            return "image/gif"
        case "webp":
            return "image/webp"
        case "svg":
            return "image/svg+xml"
        case "ttf":
            return "font/ttf"
        case "otf":
            return "font/otf"
        case "woff":
            return "font/woff"
        case "woff2":
            return "font/woff2"
        case "xml", "ncx", "opf":
            return "application/xml; charset=utf-8"
        default:
            return "application/octet-stream"
        }
    }
}
