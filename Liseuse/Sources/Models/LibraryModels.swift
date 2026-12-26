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

struct Book: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var title: String
    var author: String?
    let sha256: String
    let fileSizeBytes: Int64
    let pageCount: Int
    var currentPageIndex: Int
    var status: ReadingStatus
    var isFavorite: Bool
    var shelfIDs: [UUID]
    let addedAt: Date
    var lastOpenedAt: Date?
    var hasThumbnail: Bool
    var preferredTheme: ReadingTheme?
    var autoCropMargins: Bool
    var prefersReflowMode: Bool

    init(
        id: UUID = UUID(),
        title: String,
        author: String? = nil,
        sha256: String,
        fileSizeBytes: Int64,
        pageCount: Int,
        currentPageIndex: Int = 0,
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
        self.pageCount = pageCount
        self.currentPageIndex = currentPageIndex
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

    /// Reading progress in `0.0...1.0` based on 0-indexed `currentPageIndex`.
    /// Page `0` yields `0.0` and the last page (`pageCount - 1`) yields `1.0`,
    /// with out-of-bounds indices clamped safely to `0...(pageCount - 1)`.
    var progressFraction: Double {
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

    init(
        id: UUID = UUID(),
        bookID: UUID,
        pageIndex: Int,
        excerpt: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.pageIndex = pageIndex
        self.excerpt = excerpt
        self.createdAt = createdAt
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

    init(
        theme: ReadingTheme = .papier,
        pageTransition: PageTransitionStyle = .slide,
        autoCropMargins: Bool = false,
        twoPageSpreadOnPadLandscape: Bool = true,
        fontFamily: ReaderFontFamily = .serif,
        fontSizePoints: Double = 18.0,
        lineSpacing: ReaderLineSpacing = .normal
    ) {
        self.theme = theme
        self.pageTransition = pageTransition
        self.autoCropMargins = autoCropMargins
        self.twoPageSpreadOnPadLandscape = twoPageSpreadOnPadLandscape
        self.fontFamily = fontFamily
        self.fontSizePoints = fontSizePoints
        self.lineSpacing = lineSpacing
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
