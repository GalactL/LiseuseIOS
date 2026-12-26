import Foundation

extension ReadingTheme: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let theme = ReadingTheme(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Cannot initialize ReadingTheme from invalid String value \(rawValue)"
            )
        }
        self = theme
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum BookFormat: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case pdf
    case epub

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pdf:
            return "PDF"
        case .epub:
            return "EPUB"
        }
    }

    var fileExtension: String {
        switch self {
        case .pdf:
            return "pdf"
        case .epub:
            return "epub"
        }
    }
}

struct Book: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var title: String
    var author: String?
    let sha256: String
    let fileSizeBytes: Int64
    let format: BookFormat
    let pageCount: Int
    var currentPageIndex: Int
    var currentChapterIndex: Int
    var chapterProgressFraction: Double
    var status: ReadingStatus
    var isFavorite: Bool
    var shelfIDs: [UUID]
    let addedAt: Date
    var lastOpenedAt: Date?
    var hasThumbnail: Bool
    var preferredTheme: ReadingTheme?
    var autoCropMargins: Bool
    var prefersReflowMode: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case author
        case sha256
        case fileSizeBytes
        case format
        case pageCount
        case currentPageIndex
        case currentChapterIndex
        case chapterProgressFraction
        case status
        case isFavorite
        case shelfIDs
        case addedAt
        case lastOpenedAt
        case hasThumbnail
        case preferredTheme
        case autoCropMargins
        case prefersReflowMode
    }

    init(
        id: UUID = UUID(),
        title: String,
        author: String? = nil,
        sha256: String,
        fileSizeBytes: Int64,
        format: BookFormat = .pdf,
        pageCount: Int,
        currentPageIndex: Int = 0,
        currentChapterIndex: Int = 0,
        chapterProgressFraction: Double = 0.0,
        status: ReadingStatus = .toRead,
        isFavorite: Bool = false,
        shelfIDs: [UUID] = [],
        addedAt: Date = Date(),
        lastOpenedAt: Date? = nil,
        hasThumbnail: Bool = false,
        preferredTheme: ReadingTheme? = nil,
        autoCropMargins: Bool = false,
        prefersReflowMode: Bool = false
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.sha256 = sha256
        self.fileSizeBytes = fileSizeBytes
        self.format = format
        self.pageCount = pageCount
        self.currentPageIndex = currentPageIndex
        self.currentChapterIndex = currentChapterIndex
        self.chapterProgressFraction = chapterProgressFraction
        self.status = status
        self.isFavorite = isFavorite
        self.shelfIDs = shelfIDs
        self.addedAt = addedAt
        self.lastOpenedAt = lastOpenedAt
        self.hasThumbnail = hasThumbnail
        self.preferredTheme = preferredTheme
        self.autoCropMargins = autoCropMargins
        self.prefersReflowMode = prefersReflowMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        author = try container.decodeIfPresent(String.self, forKey: .author)
        sha256 = try container.decode(String.self, forKey: .sha256)
        fileSizeBytes = try container.decode(Int64.self, forKey: .fileSizeBytes)
        format = try container.decodeIfPresent(BookFormat.self, forKey: .format) ?? .pdf
        pageCount = try container.decode(Int.self, forKey: .pageCount)
        currentPageIndex = try container.decode(Int.self, forKey: .currentPageIndex)
        currentChapterIndex = try container.decodeIfPresent(Int.self, forKey: .currentChapterIndex) ?? 0
        chapterProgressFraction = try container.decodeIfPresent(Double.self, forKey: .chapterProgressFraction) ?? 0.0
        status = try container.decode(ReadingStatus.self, forKey: .status)
        isFavorite = try container.decode(Bool.self, forKey: .isFavorite)
        shelfIDs = try container.decode([UUID].self, forKey: .shelfIDs)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        lastOpenedAt = try container.decodeIfPresent(Date.self, forKey: .lastOpenedAt)
        hasThumbnail = try container.decode(Bool.self, forKey: .hasThumbnail)
        preferredTheme = try container.decodeIfPresent(ReadingTheme.self, forKey: .preferredTheme)
        autoCropMargins = try container.decode(Bool.self, forKey: .autoCropMargins)
        prefersReflowMode = try container.decode(Bool.self, forKey: .prefersReflowMode)
    }

    /// Reading progress in `0.0...1.0`.
    /// For PDFs, based on 0-indexed `currentPageIndex` (`0` -> `0.0`, `pageCount - 1` -> `1.0`).
    /// For EPUBs, based on 0-indexed `currentChapterIndex` and `chapterProgressFraction` across `pageCount` chapters.
    var progressFraction: Double {
        switch format {
        case .pdf:
            guard pageCount > 0 else {
                return 0.0
            }
            if status == .finished {
                return 1.0
            }
            if pageCount == 1 {
                return currentPageIndex > 0 ? 1.0 : 0.0
            }
            let clamped = min(max(currentPageIndex, 0), pageCount - 1)
            return Double(clamped) / Double(pageCount - 1)
        case .epub:
            if status == .finished {
                return 1.0
            }
            let clampedChapterProgress = chapterProgressFraction.isFinite
                ? min(max(chapterProgressFraction, 0.0), 1.0)
                : 0.0
            if pageCount <= 0 {
                return clampedChapterProgress
            }
            let clampedChapter = min(max(currentChapterIndex, 0), pageCount - 1)
            return min(1.0, max(0.0, (Double(clampedChapter) + clampedChapterProgress) / Double(pageCount)))
        }
    }
}

struct Shelf: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    let createdAt: Date
    var sortOrder: Int

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.sortOrder = sortOrder
    }
}

struct Bookmark: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    let bookID: UUID
    let pageIndex: Int
    var excerpt: String?
    let createdAt: Date
    var chapterProgressFraction: Double?
    var chapterTitle: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case bookID
        case pageIndex
        case excerpt
        case createdAt
        case chapterProgressFraction
        case chapterTitle
    }

    init(
        id: UUID = UUID(),
        bookID: UUID,
        pageIndex: Int,
        excerpt: String? = nil,
        createdAt: Date = Date(),
        chapterProgressFraction: Double? = nil,
        chapterTitle: String? = nil
    ) {
        self.id = id
        self.bookID = bookID
        self.pageIndex = pageIndex
        self.excerpt = excerpt
        self.createdAt = createdAt
        self.chapterProgressFraction = chapterProgressFraction
        self.chapterTitle = chapterTitle
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        bookID = try container.decode(UUID.self, forKey: .bookID)
        pageIndex = try container.decode(Int.self, forKey: .pageIndex)
        excerpt = try container.decodeIfPresent(String.self, forKey: .excerpt)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        chapterProgressFraction = try container.decodeIfPresent(Double.self, forKey: .chapterProgressFraction)
        chapterTitle = try container.decodeIfPresent(String.self, forKey: .chapterTitle)
    }

    var isEPUBBookmark: Bool {
        chapterProgressFraction != nil || chapterTitle != nil
    }
}

struct ReadingSession: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    let bookID: UUID
    let startedAt: Date
    let endedAt: Date
    let activeDurationSeconds: TimeInterval

    init(
        id: UUID = UUID(),
        bookID: UUID,
        startedAt: Date,
        endedAt: Date,
        activeDurationSeconds: TimeInterval
    ) {
        self.id = id
        self.bookID = bookID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeDurationSeconds = activeDurationSeconds
    }
}

struct WebSource: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var baseURLString: String
    var allowedHosts: [String]
    var isEnabled: Bool
    let isBuiltIn: Bool
    let createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        baseURLString: String,
        allowedHosts: [String] = [],
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.baseURLString = baseURLString
        self.allowedHosts = allowedHosts
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
    }
}

enum PageTransitionStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case slide
    case curl

    var id: String { rawValue }
}

enum ReaderFontFamily: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case serif
    case sansSerif
    case dyslexic

    var id: String { rawValue }
}

enum ReaderLineSpacing: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case compact
    case normal
    case relaxed

    var id: String { rawValue }
}

struct ReaderPreferences: Codable, Equatable, Hashable, Sendable {
    var theme: ReadingTheme
    var pageTransition: PageTransitionStyle
    var autoCropMargins: Bool
    var twoPageSpreadOnPadLandscape: Bool
    var fontFamily: ReaderFontFamily
    var fontSizePoints: Double
    var lineSpacing: ReaderLineSpacing
    var isInternetArchiveEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case theme
        case pageTransition
        case autoCropMargins
        case twoPageSpreadOnPadLandscape
        case fontFamily
        case fontSizePoints
        case lineSpacing
        case isInternetArchiveEnabled
    }

    init(
        theme: ReadingTheme = .papier,
        pageTransition: PageTransitionStyle = .slide,
        autoCropMargins: Bool = false,
        twoPageSpreadOnPadLandscape: Bool = true,
        fontFamily: ReaderFontFamily = .serif,
        fontSizePoints: Double = 18.0,
        lineSpacing: ReaderLineSpacing = .normal,
        isInternetArchiveEnabled: Bool = true
    ) {
        self.theme = theme
        self.pageTransition = pageTransition
        self.autoCropMargins = autoCropMargins
        self.twoPageSpreadOnPadLandscape = twoPageSpreadOnPadLandscape
        self.fontFamily = fontFamily
        self.fontSizePoints = fontSizePoints
        self.lineSpacing = lineSpacing
        self.isInternetArchiveEnabled = isInternetArchiveEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        theme = try container.decode(ReadingTheme.self, forKey: .theme)
        pageTransition = try container.decode(PageTransitionStyle.self, forKey: .pageTransition)
        autoCropMargins = try container.decode(Bool.self, forKey: .autoCropMargins)
        twoPageSpreadOnPadLandscape = try container.decode(Bool.self, forKey: .twoPageSpreadOnPadLandscape)
        fontFamily = try container.decode(ReaderFontFamily.self, forKey: .fontFamily)
        fontSizePoints = try container.decode(Double.self, forKey: .fontSizePoints)
        lineSpacing = try container.decode(ReaderLineSpacing.self, forKey: .lineSpacing)
        isInternetArchiveEnabled = try container.decodeIfPresent(Bool.self, forKey: .isInternetArchiveEnabled) ?? true
    }

    static let `default` = ReaderPreferences()
}

struct LibraryCatalog: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var books: [Book]
    var shelves: [Shelf]
    var bookmarks: [Bookmark]
    var readingSessions: [ReadingSession]
    var webSources: [WebSource]
    var readerPreferences: ReaderPreferences

    init(
        schemaVersion: Int = LibraryCatalog.currentSchemaVersion,
        books: [Book] = [],
        shelves: [Shelf] = [],
        bookmarks: [Bookmark] = [],
        readingSessions: [ReadingSession] = [],
        webSources: [WebSource] = [],
        readerPreferences: ReaderPreferences = .default
    ) {
        self.schemaVersion = schemaVersion
        self.books = books
        self.shelves = shelves
        self.bookmarks = bookmarks
        self.readingSessions = readingSessions
        self.webSources = webSources
        self.readerPreferences = readerPreferences
    }

    static let empty = LibraryCatalog()
}
