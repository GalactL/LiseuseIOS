import Foundation

// MARK: - Canonical UTC Millisecond ISO-8601 Date Codec

enum SyncDateCodec {
    private final class FormatterBox: @unchecked Sendable {
        let lock = NSLock()
        let fractional: ISO8601DateFormatter
        let wholeSeconds: ISO8601DateFormatter

        init() {
            let f1 = ISO8601DateFormatter()
            f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            f1.timeZone = TimeZone(secondsFromGMT: 0)
            self.fractional = f1

            let f2 = ISO8601DateFormatter()
            f2.formatOptions = [.withInternetDateTime]
            f2.timeZone = TimeZone(secondsFromGMT: 0)
            self.wholeSeconds = f2
        }
    }

    private static let formatters = FormatterBox()

    /// Formats a `Date` as canonical UTC millisecond `YYYY-MM-DDTHH:MM:SS.sssZ`.
    static func format(_ date: Date) -> String {
        formatters.lock.lock()
        defer { formatters.lock.unlock() }
        return formatters.fractional.string(from: date)
    }

    /// Parses RFC 3339 / ISO-8601 timestamps with or without fractional seconds (and timezone offsets).
    static func parse(_ string: String) -> Date? {
        formatters.lock.lock()
        defer { formatters.lock.unlock() }

        if let parsed = formatters.fractional.date(from: string) {
            return parsed
        }
        if let parsed = formatters.wholeSeconds.date(from: string) {
            return parsed
        }
        if let normalized = normalizeArbitraryFractionalDigits(string),
           let parsed = formatters.fractional.date(from: normalized) {
            return parsed
        }
        return nil
    }

    /// Compares timestamps as parsed UTC instants with millisecond precision.
    static func millisecondsSinceEpoch(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }

    private static func normalizeArbitraryFractionalDigits(_ string: String) -> String? {
        guard let dotIndex = string.firstIndex(of: ".") else {
            return nil
        }
        let afterDot = string.index(after: dotIndex)
        var endDigits = afterDot
        while endDigits < string.endIndex, string[endDigits].isASCII, string[endDigits].isNumber {
            endDigits = string.index(after: endDigits)
        }
        guard endDigits > afterDot else {
            return nil
        }
        let fractionalDigits = String(string[afterDot..<endDigits])
        let threeDigits: String
        if fractionalDigits.count >= 3 {
            threeDigits = String(fractionalDigits.prefix(3))
        } else {
            threeDigits = fractionalDigits + String(repeating: "0", count: 3 - fractionalDigits.count)
        }
        return String(string[..<afterDot]) + threeDigits + String(string[endDigits...])
    }
}

enum SyncJSONCoding {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(SyncDateCodec.format(date))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = SyncDateCodec.parse(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date string: \(raw)"
                )
            }
            return date
        }
        return decoder
    }
}

// MARK: - Protocol Enums

enum SyncEntityType: String, Codable, CaseIterable, Hashable, Sendable {
    case book
    case shelf
    case bookmark
    case readingSession = "reading_session"
    case webSource = "web_source"
}

enum SyncBlobKind: String, Codable, Hashable, Sendable {
    case book
    case thumbnail
}

enum SyncStatus: Equatable, Sendable {
    case disabled
    case idle
    case syncing
    case error(String)

    var displayLabel: String {
        switch self {
        case .disabled:
            return "Désactivée"
        case .idle:
            return "Synchronisée"
        case .syncing:
            return "Synchronisation…"
        case .error:
            return "Erreur"
        }
    }
}

// MARK: - Wire API Models (/v1)

struct SyncKDFParams: Codable, Equatable, Sendable {
    let algorithm: String
    let iterations: Int
    let dkLen: Int

    static let `default` = SyncKDFParams(
        algorithm: SyncCrypto.kdfAlgorithm,
        iterations: SyncCrypto.defaultIterations,
        dkLen: SyncCrypto.dkLen
    )
}

struct SyncHealthResponse: Codable, Equatable, Sendable {
    let status: String
    let protocolVersion: Int
}

struct SyncVaultPutRequest: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let vaultId: String
    let vaultSaltBase64: String
    let kdf: SyncKDFParams
    let sentinelCiphertextBase64: String
}

struct SyncVaultResponse: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let vaultId: String
    let vaultSaltBase64: String
    let kdf: SyncKDFParams
    let sentinelCiphertextBase64: String
    let createdAt: Date
}

struct SyncVaultResetResponse: Codable, Equatable, Sendable {
    let reset: Bool
}

struct SyncChangeUploadItem: Codable, Equatable, Sendable {
    let changeId: String
    let deviceId: String
    let entityType: SyncEntityType
    let entityId: String
    let ciphertextBase64: String
    let blobRefsAdd: [String]
    let blobRefsRemove: [String]

    init(
        changeId: String,
        deviceId: String,
        entityType: SyncEntityType,
        entityId: String,
        ciphertextBase64: String,
        blobRefsAdd: [String] = [],
        blobRefsRemove: [String] = []
    ) {
        self.changeId = changeId.lowercased()
        self.deviceId = deviceId.lowercased()
        self.entityType = entityType
        self.entityId = entityId.lowercased()
        self.ciphertextBase64 = ciphertextBase64
        self.blobRefsAdd = blobRefsAdd
        self.blobRefsRemove = blobRefsRemove
    }
}

struct SyncChangesPostRequest: Codable, Equatable, Sendable {
    let changes: [SyncChangeUploadItem]
}

struct SyncChangeAcceptedItem: Codable, Equatable, Sendable {
    let changeId: String
    let seq: Int64
}

struct SyncChangesPostResponse: Codable, Equatable, Sendable {
    let accepted: [SyncChangeAcceptedItem]
    let latestSeq: Int64
}

struct SyncChangeLogItem: Codable, Equatable, Sendable {
    let seq: Int64
    let changeId: String
    let deviceId: String
    let entityType: SyncEntityType
    let entityId: String
    let ciphertextBase64: String
    let createdAt: Date
}

struct SyncChangesGetResponse: Codable, Equatable, Sendable {
    let changes: [SyncChangeLogItem]
    let latestSeq: Int64
    let hasMore: Bool
}

struct SyncBlobPutResponse: Codable, Equatable, Sendable {
    let blobId: String
    let sizeBytes: Int64
    let ciphertextSha256: String
}

struct SyncErrorResponse: Codable, Equatable, Sendable {
    let error: String
    let message: String
    let missingBlobIds: [String]?
}

// MARK: - Encrypted Entity Payloads (schemaVersion: 1)

struct BookSyncRecord: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let title: String
    let author: String?
    let sha256: String
    let fileSizeBytes: Int64
    let format: BookFormat
    let pageCount: Int
    let currentPageIndex: Int
    let currentChapterIndex: Int
    let chapterProgressFraction: Double
    let status: ReadingStatus
    let isFavorite: Bool
    let shelfIDs: [String]
    let addedAt: Date
    let lastOpenedAt: Date?
    let hasThumbnail: Bool
    let blobId: String
    let thumbnailBlobId: String?
    let isIntentionalDuplicate: Bool
    let progressRevision: Int
    let progressBaseRevision: Int
    let progressUpdatedAt: Date
    let progressDeviceId: String
    let progressDeviceName: String
    let metadataUpdatedAt: Date
    let deletedAt: Date?
    let mergedIntoBookId: String?

    init(
        schemaVersion: Int = 1,
        id: String,
        title: String,
        author: String? = nil,
        sha256: String,
        fileSizeBytes: Int64,
        format: BookFormat,
        pageCount: Int,
        currentPageIndex: Int,
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        status: ReadingStatus,
        isFavorite: Bool,
        shelfIDs: [String],
        addedAt: Date,
        lastOpenedAt: Date? = nil,
        hasThumbnail: Bool,
        blobId: String,
        thumbnailBlobId: String? = nil,
        isIntentionalDuplicate: Bool = false,
        progressRevision: Int,
        progressBaseRevision: Int,
        progressUpdatedAt: Date,
        progressDeviceId: String,
        progressDeviceName: String,
        metadataUpdatedAt: Date,
        deletedAt: Date? = nil,
        mergedIntoBookId: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id.lowercased()
        self.title = title
        self.author = author
        self.sha256 = sha256.lowercased()
        self.fileSizeBytes = max(0, fileSizeBytes)
        self.format = format
        self.pageCount = max(0, pageCount)
        self.currentPageIndex = max(0, currentPageIndex)
        self.currentChapterIndex = max(0, currentChapterIndex)
        self.chapterProgressFraction = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0
        self.status = status
        self.isFavorite = isFavorite
        self.shelfIDs = shelfIDs.map { $0.lowercased() }
        self.addedAt = addedAt
        self.lastOpenedAt = lastOpenedAt
        self.hasThumbnail = hasThumbnail
        self.blobId = blobId.lowercased()
        self.thumbnailBlobId = thumbnailBlobId?.lowercased()
        self.isIntentionalDuplicate = isIntentionalDuplicate
        self.progressRevision = max(0, progressRevision)
        self.progressBaseRevision = max(0, progressBaseRevision)
        self.progressUpdatedAt = progressUpdatedAt
        self.progressDeviceId = progressDeviceId.lowercased()
        self.progressDeviceName = progressDeviceName
        self.metadataUpdatedAt = metadataUpdatedAt
        self.deletedAt = deletedAt
        self.mergedIntoBookId = mergedIntoBookId?.lowercased()
    }
}

struct ShelfSyncRecord: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let name: String
    let createdAt: Date
    let sortOrder: Int
    let updatedAt: Date
    let deletedAt: Date?

    init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        createdAt: Date,
        sortOrder: Int,
        updatedAt: Date,
        deletedAt: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id.lowercased()
        self.name = name
        self.createdAt = createdAt
        self.sortOrder = sortOrder
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

struct BookmarkSyncRecord: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let bookID: String
    let pageIndex: Int
    let excerpt: String?
    let createdAt: Date
    let chapterProgressFraction: Double?
    let chapterTitle: String?
    let updatedAt: Date
    let deletedAt: Date?

    init(
        schemaVersion: Int = 1,
        id: String,
        bookID: String,
        pageIndex: Int,
        excerpt: String? = nil,
        createdAt: Date,
        chapterProgressFraction: Double? = nil,
        chapterTitle: String? = nil,
        updatedAt: Date,
        deletedAt: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id.lowercased()
        self.bookID = bookID.lowercased()
        self.pageIndex = max(0, pageIndex)
        self.excerpt = excerpt
        self.createdAt = createdAt
        self.chapterProgressFraction = chapterProgressFraction.flatMap {
            $0.isFinite ? min(max($0, 0.0), 1.0) : nil
        }
        self.chapterTitle = chapterTitle
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

struct ReadingSessionSyncRecord: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let bookID: String
    let startedAt: Date
    let endedAt: Date
    let activeDurationSeconds: Double

    init(
        schemaVersion: Int = 1,
        id: String,
        bookID: String,
        startedAt: Date,
        endedAt: Date,
        activeDurationSeconds: Double
    ) {
        self.schemaVersion = schemaVersion
        self.id = id.lowercased()
        self.bookID = bookID.lowercased()
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.activeDurationSeconds = activeDurationSeconds.isFinite ? max(0.0, activeDurationSeconds) : 0.0
    }
}

struct WebSourceSyncRecord: Codable, Equatable, Sendable {
    let schemaVersion: Int
    let id: String
    let name: String
    let baseURLString: String
    let allowedHosts: [String]
    let isEnabled: Bool
    let isBuiltIn: Bool
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        baseURLString: String,
        allowedHosts: [String],
        isEnabled: Bool,
        isBuiltIn: Bool = false,
        createdAt: Date,
        updatedAt: Date,
        deletedAt: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id.lowercased()
        self.name = name
        self.baseURLString = baseURLString
        self.allowedHosts = allowedHosts
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }
}

// MARK: - Conflict, Revert & Local Sync State Models

struct ProgressSnapshot: Codable, Equatable, Hashable, Sendable {
    let currentPageIndex: Int
    let currentChapterIndex: Int
    let chapterProgressFraction: Double
    let progressPercent: Int
    let status: ReadingStatus
    let deviceId: String
    let deviceName: String
    let updatedAt: Date
    let revision: Int

    init(
        currentPageIndex: Int,
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        progressPercent: Int,
        status: ReadingStatus,
        deviceId: String,
        deviceName: String,
        updatedAt: Date,
        revision: Int
    ) {
        self.currentPageIndex = max(0, currentPageIndex)
        self.currentChapterIndex = max(0, currentChapterIndex)
        self.chapterProgressFraction = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0
        self.progressPercent = min(max(progressPercent, 0), 100)
        self.status = status
        self.deviceId = deviceId.lowercased()
        self.deviceName = deviceName
        self.updatedAt = updatedAt
        self.revision = max(0, revision)
    }
}

struct ReadingProgressConflict: Identifiable, Codable, Equatable, Hashable, Sendable {
    let bookId: String
    let local: ProgressSnapshot
    let remote: ProgressSnapshot

    var id: String { bookId }

    var bookUUID: UUID? {
        UUID(uuidString: bookId)
    }

    init(bookId: String, local: ProgressSnapshot, remote: ProgressSnapshot) {
        self.bookId = bookId.lowercased()
        self.local = local
        self.remote = remote
    }
}

struct PendingRemoteJumpRevert: Identifiable, Codable, Equatable, Hashable, Sendable {
    let bookID: UUID
    let previousPageIndex: Int
    let previousChapterIndex: Int
    let previousChapterProgressFraction: Double
    let previousStatus: ReadingStatus
    let remoteDeviceName: String
    let appliedRemoteRevision: Int

    var id: UUID { bookID }
}

struct BookSyncTrackingState: Codable, Equatable, Sendable {
    var progressRevision: Int
    var progressBaseRevision: Int
    var lastSyncedProgressRevision: Int
    var hasLocalUnsyncedProgress: Bool
    var progressUpdatedAt: Date
    var progressDeviceId: String
    var progressDeviceName: String
    var metadataUpdatedAt: Date
    var metadataChangeId: String?
    var isIntentionalDuplicate: Bool
    var hasLocalUnsyncedMetadata: Bool
    var blobId: String?
    var thumbnailBlobId: String?
    var pendingChangeId: String?
    var hasConfirmedRemoteBlob: Bool

    init(
        progressRevision: Int,
        progressBaseRevision: Int,
        lastSyncedProgressRevision: Int,
        hasLocalUnsyncedProgress: Bool,
        progressUpdatedAt: Date,
        progressDeviceId: String,
        progressDeviceName: String,
        metadataUpdatedAt: Date,
        metadataChangeId: String?,
        isIntentionalDuplicate: Bool,
        hasLocalUnsyncedMetadata: Bool,
        blobId: String?,
        thumbnailBlobId: String?,
        pendingChangeId: String?,
        hasConfirmedRemoteBlob: Bool = false
    ) {
        self.progressRevision = progressRevision
        self.progressBaseRevision = progressBaseRevision
        self.lastSyncedProgressRevision = lastSyncedProgressRevision
        self.hasLocalUnsyncedProgress = hasLocalUnsyncedProgress
        self.progressUpdatedAt = progressUpdatedAt
        self.progressDeviceId = progressDeviceId
        self.progressDeviceName = progressDeviceName
        self.metadataUpdatedAt = metadataUpdatedAt
        self.metadataChangeId = metadataChangeId
        self.isIntentionalDuplicate = isIntentionalDuplicate
        self.hasLocalUnsyncedMetadata = hasLocalUnsyncedMetadata
        self.blobId = blobId
        self.thumbnailBlobId = thumbnailBlobId
        self.pendingChangeId = pendingChangeId
        self.hasConfirmedRemoteBlob = hasConfirmedRemoteBlob
    }

    private enum CodingKeys: String, CodingKey {
        case progressRevision
        case progressBaseRevision
        case lastSyncedProgressRevision
        case hasLocalUnsyncedProgress
        case progressUpdatedAt
        case progressDeviceId
        case progressDeviceName
        case metadataUpdatedAt
        case metadataChangeId
        case isIntentionalDuplicate
        case hasLocalUnsyncedMetadata
        case blobId
        case thumbnailBlobId
        case pendingChangeId
        case hasConfirmedRemoteBlob
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.progressRevision = try container.decode(Int.self, forKey: .progressRevision)
        self.progressBaseRevision = try container.decode(Int.self, forKey: .progressBaseRevision)
        self.lastSyncedProgressRevision = try container.decode(Int.self, forKey: .lastSyncedProgressRevision)
        self.hasLocalUnsyncedProgress = try container.decode(Bool.self, forKey: .hasLocalUnsyncedProgress)
        self.progressUpdatedAt = try container.decode(Date.self, forKey: .progressUpdatedAt)
        self.progressDeviceId = try container.decode(String.self, forKey: .progressDeviceId)
        self.progressDeviceName = try container.decode(String.self, forKey: .progressDeviceName)
        self.metadataUpdatedAt = try container.decode(Date.self, forKey: .metadataUpdatedAt)
        self.metadataChangeId = try container.decodeIfPresent(String.self, forKey: .metadataChangeId)
        self.isIntentionalDuplicate = try container.decode(Bool.self, forKey: .isIntentionalDuplicate)
        self.hasLocalUnsyncedMetadata = try container.decode(Bool.self, forKey: .hasLocalUnsyncedMetadata)
        self.blobId = try container.decodeIfPresent(String.self, forKey: .blobId)
        self.thumbnailBlobId = try container.decodeIfPresent(String.self, forKey: .thumbnailBlobId)
        self.pendingChangeId = try container.decodeIfPresent(String.self, forKey: .pendingChangeId)
        self.hasConfirmedRemoteBlob = try container.decodeIfPresent(Bool.self, forKey: .hasConfirmedRemoteBlob) ?? false
    }
}

struct EntityLWWTrackingState: Codable, Equatable, Sendable {
    var updatedAt: Date
    var lastChangeId: String?
    var hasLocalUnsyncedChange: Bool
    var pendingChangeId: String?
}

struct SessionSyncTrackingState: Codable, Equatable, Sendable {
    var hasLocalUnsyncedChange: Bool
    var pendingChangeId: String?
}

struct SyncTombstone: Codable, Equatable, Sendable {
    let entityType: SyncEntityType
    let entityId: String
    let deletedAt: Date
    let changeId: String
    let mergedIntoBookId: String?
    var pendingPush: Bool
    var blobRefsRemove: [String]
    var bookRecord: BookSyncRecord?
    var shelfRecord: ShelfSyncRecord?
    var bookmarkRecord: BookmarkSyncRecord?
    var webSourceRecord: WebSourceSyncRecord?

    init(
        entityType: SyncEntityType,
        entityId: String,
        deletedAt: Date,
        changeId: String,
        mergedIntoBookId: String? = nil,
        pendingPush: Bool,
        blobRefsRemove: [String] = [],
        bookRecord: BookSyncRecord? = nil,
        shelfRecord: ShelfSyncRecord? = nil,
        bookmarkRecord: BookmarkSyncRecord? = nil,
        webSourceRecord: WebSourceSyncRecord? = nil
    ) {
        self.entityType = entityType
        self.entityId = entityId.lowercased()
        self.deletedAt = deletedAt
        self.changeId = changeId.lowercased()
        self.mergedIntoBookId = mergedIntoBookId?.lowercased()
        self.pendingPush = pendingPush
        self.blobRefsRemove = blobRefsRemove
        self.bookRecord = bookRecord
        self.shelfRecord = shelfRecord
        self.bookmarkRecord = bookmarkRecord
        self.webSourceRecord = webSourceRecord
    }

    var key: String {
        Self.makeKey(entityType: entityType, entityId: entityId)
    }

    static func makeKey(entityType: SyncEntityType, entityId: String) -> String {
        "\(entityType.rawValue):\(entityId.lowercased())"
    }
}

struct SyncStateSnapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version: Int
    var lastSyncedSeq: Int64
    var lastSyncedAt: Date?
    var pushedChangeIds: Set<String>
    var evictedBookIDs: Set<UUID>
    var bookTracking: [String: BookSyncTrackingState]
    var shelfTracking: [String: EntityLWWTrackingState]
    var bookmarkTracking: [String: EntityLWWTrackingState]
    var sessionTracking: [String: SessionSyncTrackingState]
    var webSourceTracking: [String: EntityLWWTrackingState]
    var deletedEntities: [String: SyncTombstone]
    var pendingRemoteJumpReverts: [String: PendingRemoteJumpRevert]
    var readingConflicts: [String: ReadingProgressConflict]

    init(
        version: Int = SyncStateSnapshot.currentVersion,
        lastSyncedSeq: Int64 = 0,
        lastSyncedAt: Date? = nil,
        pushedChangeIds: Set<String> = [],
        evictedBookIDs: Set<UUID> = [],
        bookTracking: [String: BookSyncTrackingState] = [:],
        shelfTracking: [String: EntityLWWTrackingState] = [:],
        bookmarkTracking: [String: EntityLWWTrackingState] = [:],
        sessionTracking: [String: SessionSyncTrackingState] = [:],
        webSourceTracking: [String: EntityLWWTrackingState] = [:],
        deletedEntities: [String: SyncTombstone] = [:],
        pendingRemoteJumpReverts: [String: PendingRemoteJumpRevert] = [:],
        readingConflicts: [String: ReadingProgressConflict] = [:]
    ) {
        self.version = version
        self.lastSyncedSeq = lastSyncedSeq
        self.lastSyncedAt = lastSyncedAt
        self.pushedChangeIds = pushedChangeIds
        self.evictedBookIDs = evictedBookIDs
        self.bookTracking = bookTracking
        self.shelfTracking = shelfTracking
        self.bookmarkTracking = bookmarkTracking
        self.sessionTracking = sessionTracking
        self.webSourceTracking = webSourceTracking
        self.deletedEntities = deletedEntities
        self.pendingRemoteJumpReverts = pendingRemoteJumpReverts
        self.readingConflicts = readingConflicts
    }

    static let empty = SyncStateSnapshot()

    func pendingRevertsByUUID() -> [UUID: PendingRemoteJumpRevert] {
        var result: [UUID: PendingRemoteJumpRevert] = [:]
        for (_, revert) in pendingRemoteJumpReverts {
            result[revert.bookID] = revert
        }
        return result
    }

    func conflictsByUUID() -> [UUID: ReadingProgressConflict] {
        var result: [UUID: ReadingProgressConflict] = [:]
        for (_, conflict) in readingConflicts {
            if let uuid = conflict.bookUUID {
                result[uuid] = conflict
            }
        }
        return result
    }

    func confirmedRemoteBlobBookIDs() -> Set<UUID> {
        var result = Set<UUID>()
        for (key, tracking) in bookTracking where tracking.hasConfirmedRemoteBlob {
            if let uuid = UUID(uuidString: key) {
                result.insert(uuid)
            }
        }
        return result
    }
}

enum SyncableLocalMutation: Equatable, Sendable {
    case bookImported(bookID: UUID, isIntentionalDuplicate: Bool)
    case bookMetadataUpdated(bookID: UUID)
    case bookProgressUpdated(bookID: UUID)
    case shelfChanged(shelfID: UUID)
    case shelfDeleted(shelf: Shelf)
    case bookmarkChanged(bookmarkID: UUID)
    case bookmarkDeleted(bookmark: Bookmark)
    case readingSessionRecorded(sessionID: UUID)
    case webSourceChanged(sourceID: UUID)
    case webSourceDeleted(source: WebSource)
}
