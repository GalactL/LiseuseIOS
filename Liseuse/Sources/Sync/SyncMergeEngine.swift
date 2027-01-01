import Foundation

struct SyncPullMergeResult: Equatable, Sendable {
    var catalog: LibraryCatalog
    var syncState: SyncStateSnapshot
    var booksToDeleteLocally: [UUID]
    var booksToDownloadBlobs: [BookSyncRecord]
    var thumbnailsToDownload: [(bookID: UUID, thumbnailBlobId: String)]
    var remappedLocalBookFiles: [(loserID: UUID, winnerID: UUID, format: BookFormat)]
    var appliedCount: Int
    var skippedEchoCount: Int
    var rejectedCount: Int

    static func == (lhs: SyncPullMergeResult, rhs: SyncPullMergeResult) -> Bool {
        lhs.catalog == rhs.catalog
            && lhs.syncState == rhs.syncState
            && lhs.booksToDeleteLocally == rhs.booksToDeleteLocally
            && lhs.booksToDownloadBlobs == rhs.booksToDownloadBlobs
            && lhs.thumbnailsToDownload.count == rhs.thumbnailsToDownload.count
            && lhs.remappedLocalBookFiles.count == rhs.remappedLocalBookFiles.count
            && lhs.appliedCount == rhs.appliedCount
            && lhs.skippedEchoCount == rhs.skippedEchoCount
            && lhs.rejectedCount == rhs.rejectedCount
    }
}

struct SyncRequiredBlobUpload: Equatable, Hashable, Sendable {
    let bookID: UUID
    let format: BookFormat
    let kind: SyncBlobKind
    let blobId: String
}

struct SyncPushBatchPlan: Equatable, Sendable {
    let uploadItems: [SyncChangeUploadItem]
    let requiredBlobs: [SyncRequiredBlobUpload]
    let pushedBookIDs: Set<String>
    let pushedShelfIDs: Set<String>
    let pushedBookmarkIDs: Set<String>
    let pushedSessionIDs: Set<String>
    let pushedWebSourceIDs: Set<String>
    let pushedTombstoneKeys: Set<String>
    let updatedSyncState: SyncStateSnapshot
}

/// Pure, deterministic sync merge engine implementing `sync-protocol/PROTOCOL.md` §6.
/// Strictly excludes local-only preferences (`preferredTheme`, `autoCropMargins`, `prefersReflowMode`,
/// `ReaderPreferences`, `AppAppearanceStore`, `EyeProtectionController`, `evictedBookIDs`).
enum SyncMergeEngine {
    // MARK: - Initial Zero-Loss Local Vault Seeding

    /// Marks all existing local catalog entities as unsynced (without overwriting already-tracked entries)
    /// so enabling sync on an existing iOS vault performs a zero-loss initial merge & upload.
    static func seedTrackingForExistingCatalog(
        _ catalog: LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        deviceId: String,
        deviceName: String,
        now: Date = Date()
    ) {
        let lowerDeviceId = deviceId.lowercased()

        for book in catalog.books {
            let key = book.id.uuidString.lowercased()
            if syncState.bookTracking[key] == nil {
                let hasProgress = hasNonTrivialProgress(book)
                syncState.bookTracking[key] = BookSyncTrackingState(
                    progressRevision: hasProgress ? 1 : 0,
                    progressBaseRevision: 0,
                    lastSyncedProgressRevision: 0,
                    hasLocalUnsyncedProgress: hasProgress,
                    progressUpdatedAt: book.lastOpenedAt ?? book.addedAt,
                    progressDeviceId: lowerDeviceId,
                    progressDeviceName: deviceName,
                    metadataUpdatedAt: book.addedAt,
                    metadataChangeId: nil,
                    isIntentionalDuplicate: false,
                    hasLocalUnsyncedMetadata: true,
                    blobId: nil,
                    thumbnailBlobId: nil,
                    pendingChangeId: nil
                )
            }
        }

        for shelf in catalog.shelves {
            let key = shelf.id.uuidString.lowercased()
            if syncState.shelfTracking[key] == nil {
                syncState.shelfTracking[key] = EntityLWWTrackingState(
                    updatedAt: shelf.createdAt,
                    lastChangeId: nil,
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }

        for bookmark in catalog.bookmarks {
            let key = bookmark.id.uuidString.lowercased()
            if syncState.bookmarkTracking[key] == nil {
                syncState.bookmarkTracking[key] = EntityLWWTrackingState(
                    updatedAt: bookmark.createdAt,
                    lastChangeId: nil,
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }

        for session in catalog.readingSessions {
            let key = session.id.uuidString.lowercased()
            if syncState.sessionTracking[key] == nil {
                syncState.sessionTracking[key] = SessionSyncTrackingState(
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }

        for source in catalog.webSources where !source.isBuiltIn {
            let key = source.id.uuidString.lowercased()
            if syncState.webSourceTracking[key] == nil {
                syncState.webSourceTracking[key] = EntityLWWTrackingState(
                    updatedAt: source.createdAt,
                    lastChangeId: nil,
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }
    }

    // MARK: - Local Mutation Recording

    static func recordLocalMutation(
        _ mutation: SyncableLocalMutation,
        catalog: LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        deviceId: String,
        deviceName: String,
        now: Date = Date()
    ) {
        let lowerDeviceId = deviceId.lowercased()

        switch mutation {
        case .bookImported(let bookID, let isIntentionalDuplicate):
            let key = bookID.uuidString.lowercased()
            let book = catalog.books.first { $0.id == bookID }
            syncState.evictedBookIDs.remove(bookID)
            syncState.bookTracking[key] = BookSyncTrackingState(
                progressRevision: 0,
                progressBaseRevision: 0,
                lastSyncedProgressRevision: 0,
                hasLocalUnsyncedProgress: false,
                progressUpdatedAt: book?.addedAt ?? now,
                progressDeviceId: lowerDeviceId,
                progressDeviceName: deviceName,
                metadataUpdatedAt: now,
                metadataChangeId: nil,
                isIntentionalDuplicate: isIntentionalDuplicate,
                hasLocalUnsyncedMetadata: true,
                blobId: nil,
                thumbnailBlobId: nil,
                pendingChangeId: nil
            )

        case .bookMetadataUpdated(let bookID):
            let key = bookID.uuidString.lowercased()
            var tracking = syncState.bookTracking[key] ?? defaultBookTracking(
                deviceId: lowerDeviceId,
                deviceName: deviceName,
                now: now
            )
            tracking.metadataUpdatedAt = now
            tracking.hasLocalUnsyncedMetadata = true
            tracking.pendingChangeId = nil
            syncState.bookTracking[key] = tracking

        case .bookProgressUpdated(let bookID):
            let key = bookID.uuidString.lowercased()
            var tracking = syncState.bookTracking[key] ?? defaultBookTracking(
                deviceId: lowerDeviceId,
                deviceName: deviceName,
                now: now
            )
            if !tracking.hasLocalUnsyncedProgress {
                tracking.progressBaseRevision = tracking.lastSyncedProgressRevision
                tracking.progressRevision = tracking.lastSyncedProgressRevision + 1
                tracking.hasLocalUnsyncedProgress = true
            } else {
                tracking.progressBaseRevision = tracking.lastSyncedProgressRevision
                tracking.progressRevision = max(
                    tracking.progressRevision,
                    tracking.lastSyncedProgressRevision + 1
                )
            }
            tracking.progressUpdatedAt = now
            tracking.progressDeviceId = lowerDeviceId
            tracking.progressDeviceName = deviceName
            tracking.pendingChangeId = nil
            syncState.bookTracking[key] = tracking

        case .shelfChanged(let shelfID):
            let key = shelfID.uuidString.lowercased()
            syncState.shelfTracking[key] = EntityLWWTrackingState(
                updatedAt: now,
                lastChangeId: nil,
                hasLocalUnsyncedChange: true,
                pendingChangeId: nil
            )

        case .shelfDeleted(let shelf):
            let key = shelf.id.uuidString.lowercased()
            let changeId = UUID().uuidString.lowercased()
            let record = ShelfSyncRecord(
                id: key,
                name: shelf.name,
                createdAt: shelf.createdAt,
                sortOrder: shelf.sortOrder,
                updatedAt: now,
                deletedAt: now
            )
            let tombstone = SyncTombstone(
                entityType: .shelf,
                entityId: key,
                deletedAt: now,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: true,
                blobRefsRemove: [],
                shelfRecord: record
            )
            syncState.deletedEntities[tombstone.key] = tombstone
            syncState.shelfTracking.removeValue(forKey: key)

        case .bookmarkChanged(let bookmarkID):
            let key = bookmarkID.uuidString.lowercased()
            syncState.bookmarkTracking[key] = EntityLWWTrackingState(
                updatedAt: now,
                lastChangeId: nil,
                hasLocalUnsyncedChange: true,
                pendingChangeId: nil
            )

        case .bookmarkDeleted(let bookmark):
            let key = bookmark.id.uuidString.lowercased()
            let changeId = UUID().uuidString.lowercased()
            let record = BookmarkSyncRecord(
                id: key,
                bookID: bookmark.bookID.uuidString.lowercased(),
                pageIndex: bookmark.pageIndex,
                excerpt: bookmark.excerpt,
                createdAt: bookmark.createdAt,
                chapterProgressFraction: bookmark.chapterProgressFraction,
                chapterTitle: bookmark.chapterTitle,
                updatedAt: now,
                deletedAt: now
            )
            let tombstone = SyncTombstone(
                entityType: .bookmark,
                entityId: key,
                deletedAt: now,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: true,
                blobRefsRemove: [],
                bookmarkRecord: record
            )
            syncState.deletedEntities[tombstone.key] = tombstone
            syncState.bookmarkTracking.removeValue(forKey: key)

        case .readingSessionRecorded(let sessionID):
            let key = sessionID.uuidString.lowercased()
            syncState.sessionTracking[key] = SessionSyncTrackingState(
                hasLocalUnsyncedChange: true,
                pendingChangeId: nil
            )

        case .webSourceChanged(let sourceID):
            guard let source = catalog.webSources.first(where: { $0.id == sourceID }),
                  !source.isBuiltIn else {
                return
            }
            let key = sourceID.uuidString.lowercased()
            syncState.webSourceTracking[key] = EntityLWWTrackingState(
                updatedAt: now,
                lastChangeId: nil,
                hasLocalUnsyncedChange: true,
                pendingChangeId: nil
            )

        case .webSourceDeleted(let source):
            guard !source.isBuiltIn else {
                return
            }
            let key = source.id.uuidString.lowercased()
            let changeId = UUID().uuidString.lowercased()
            let record = WebSourceSyncRecord(
                id: key,
                name: source.name,
                baseURLString: source.baseURLString,
                allowedHosts: source.allowedHosts,
                isEnabled: source.isEnabled,
                isBuiltIn: false,
                createdAt: source.createdAt,
                updatedAt: now,
                deletedAt: now
            )
            let tombstone = SyncTombstone(
                entityType: .webSource,
                entityId: key,
                deletedAt: now,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: true,
                blobRefsRemove: [],
                webSourceRecord: record
            )
            syncState.deletedEntities[tombstone.key] = tombstone
            syncState.webSourceTracking.removeValue(forKey: key)
        }
    }

    /// Records a global deletion ("Supprimer partout") tombstone for a book and its bookmarks,
    /// preserving all `ReadingSession` rows so stats and streaks remain accurate (§6.5).
    static func recordGlobalBookDeletion(
        book: Book,
        bookmarks: [Bookmark],
        keys: SyncDerivedKeys?,
        syncState: inout SyncStateSnapshot,
        deviceId: String,
        deviceName: String,
        now: Date = Date()
    ) {
        let bookKey = book.id.uuidString.lowercased()
        let lowerDeviceId = deviceId.lowercased()
        let tracking = syncState.bookTracking[bookKey]

        let resolvedBlobId: String
        if let existingBlobId = tracking?.blobId {
            resolvedBlobId = existingBlobId
        } else if let keys,
                  let derived = try? SyncCrypto.deriveBlobID(
                      kind: .book,
                      plaintextSHA256Hex: book.sha256,
                      blobIdKey: keys.blobIdKey
                  ) {
            resolvedBlobId = derived
        } else {
            resolvedBlobId = book.sha256.lowercased()
        }

        let resolvedThumbBlobId = tracking?.thumbnailBlobId
        var blobRefsRemove: [String] = []
        if SyncHex.isValidLowercaseHex64(resolvedBlobId) {
            blobRefsRemove.append(resolvedBlobId)
        }
        if let resolvedThumbBlobId,
           SyncHex.isValidLowercaseHex64(resolvedThumbBlobId),
           !blobRefsRemove.contains(resolvedThumbBlobId) {
            blobRefsRemove.append(resolvedThumbBlobId)
        }

        let record = BookSyncRecord(
            id: bookKey,
            title: book.title,
            author: book.author,
            sha256: book.sha256,
            fileSizeBytes: book.fileSizeBytes,
            format: book.format,
            pageCount: book.pageCount,
            currentPageIndex: book.currentPageIndex,
            currentChapterIndex: book.currentChapterIndex,
            chapterProgressFraction: book.chapterProgressFraction,
            status: book.status,
            isFavorite: book.isFavorite,
            shelfIDs: book.shelfIDs.map { $0.uuidString.lowercased() },
            addedAt: book.addedAt,
            lastOpenedAt: book.lastOpenedAt,
            hasThumbnail: book.hasThumbnail,
            blobId: resolvedBlobId,
            thumbnailBlobId: resolvedThumbBlobId,
            isIntentionalDuplicate: tracking?.isIntentionalDuplicate ?? false,
            progressRevision: (tracking?.progressRevision ?? 0) + 1,
            progressBaseRevision: tracking?.progressRevision ?? 0,
            progressUpdatedAt: now,
            progressDeviceId: lowerDeviceId,
            progressDeviceName: deviceName,
            metadataUpdatedAt: now,
            deletedAt: now,
            mergedIntoBookId: nil
        )

        let tombstone = SyncTombstone(
            entityType: .book,
            entityId: bookKey,
            deletedAt: now,
            changeId: UUID().uuidString.lowercased(),
            mergedIntoBookId: nil,
            pendingPush: true,
            blobRefsRemove: blobRefsRemove,
            bookRecord: record
        )
        syncState.deletedEntities[tombstone.key] = tombstone
        syncState.bookTracking.removeValue(forKey: bookKey)
        syncState.evictedBookIDs.remove(book.id)
        syncState.pendingRemoteJumpReverts.removeValue(forKey: bookKey)
        syncState.readingConflicts.removeValue(forKey: bookKey)

        // Tombstone bookmarks belonging to the deleted book (never readingSessions!).
        for bookmark in bookmarks where bookmark.bookID == book.id {
            recordLocalMutation(
                .bookmarkDeleted(bookmark: bookmark),
                catalog: .empty,
                syncState: &syncState,
                deviceId: lowerDeviceId,
                deviceName: deviceName,
                now: now
            )
        }
    }

    // MARK: - Pull & Merge (§6.1 – §6.5)

    static func applyPulledChanges(
        items: [SyncChangeLogItem],
        catalog initialCatalog: LibraryCatalog,
        syncState initialSyncState: SyncStateSnapshot,
        keys: SyncDerivedKeys,
        localDeviceId: String,
        localDeviceName: String,
        hasLocalBookFile: (UUID, BookFormat) -> Bool,
        now: Date = Date()
    ) -> SyncPullMergeResult {
        var catalog = initialCatalog
        var syncState = initialSyncState
        var booksToDeleteLocally: [UUID] = []
        var booksToDownloadBlobsByID: [UUID: BookSyncRecord] = [:]
        var thumbnailsToDownloadByID: [UUID: String] = [:]
        var remappedLocalBookFiles: [(loserID: UUID, winnerID: UUID, format: BookFormat)] = []
        var appliedCount = 0
        var skippedEchoCount = 0
        var rejectedCount = 0

        let lowerLocalDeviceId = localDeviceId.lowercased()
        let decoder = SyncJSONCoding.makeDecoder()
        let sortedItems = items.sorted { $0.seq < $1.seq }

        for item in sortedItems {
            let normalizedChangeId = item.changeId.lowercased()
            let normalizedEntityId = item.entityId.lowercased()

            // Advance cursor for every processed seq
            if item.seq > syncState.lastSyncedSeq {
                syncState.lastSyncedSeq = item.seq
            }

            // §6 Echo filtering strictly by persisted `pushedChangeIds` (NEVER by outer `deviceId`).
            if syncState.pushedChangeIds.contains(normalizedChangeId) {
                skippedEchoCount += 1
                continue
            }

            guard SyncHex.isValidLowercaseUUID(normalizedEntityId),
                  SyncHex.isValidLowercaseUUID(normalizedChangeId) else {
                rejectedCount += 1
                continue
            }

            // Authenticate & decrypt with exact record AAD.
            let plaintext: Data
            do {
                let aad = try SyncCrypto.recordAAD(
                    entityType: item.entityType,
                    entityId: normalizedEntityId,
                    changeId: normalizedChangeId
                )
                let combined = try SyncBase64.decodeStrictStandard(item.ciphertextBase64)
                plaintext = try SyncCrypto.open(combined, using: keys.recordKey, aad: aad)
            } catch {
                rejectedCount += 1
                continue
            }

            switch item.entityType {
            case .book:
                guard let record = try? decoder.decode(BookSyncRecord.self, from: plaintext),
                      record.schemaVersion == 1,
                      record.id == normalizedEntityId,
                      let bookUUID = UUID(uuidString: record.id) else {
                    rejectedCount += 1
                    continue
                }

                applyBookRecord(
                    record,
                    bookUUID: bookUUID,
                    changeId: normalizedChangeId,
                    catalog: &catalog,
                    syncState: &syncState,
                    keys: keys,
                    localDeviceId: lowerLocalDeviceId,
                    localDeviceName: localDeviceName,
                    hasLocalBookFile: hasLocalBookFile,
                    booksToDeleteLocally: &booksToDeleteLocally,
                    booksToDownloadBlobsByID: &booksToDownloadBlobsByID,
                    thumbnailsToDownloadByID: &thumbnailsToDownloadByID,
                    remappedLocalBookFiles: &remappedLocalBookFiles,
                    now: now
                )
                appliedCount += 1

            case .shelf:
                guard let record = try? decoder.decode(ShelfSyncRecord.self, from: plaintext),
                      record.schemaVersion == 1,
                      record.id == normalizedEntityId,
                      let shelfUUID = UUID(uuidString: record.id) else {
                    rejectedCount += 1
                    continue
                }

                applyShelfRecord(
                    record,
                    shelfUUID: shelfUUID,
                    changeId: normalizedChangeId,
                    catalog: &catalog,
                    syncState: &syncState
                )
                appliedCount += 1

            case .bookmark:
                guard let record = try? decoder.decode(BookmarkSyncRecord.self, from: plaintext),
                      record.schemaVersion == 1,
                      record.id == normalizedEntityId,
                      let bookmarkUUID = UUID(uuidString: record.id),
                      let rawBookUUID = UUID(uuidString: record.bookID) else {
                    rejectedCount += 1
                    continue
                }

                applyBookmarkRecord(
                    record,
                    bookmarkUUID: bookmarkUUID,
                    rawBookUUID: rawBookUUID,
                    changeId: normalizedChangeId,
                    catalog: &catalog,
                    syncState: &syncState,
                    now: now
                )
                appliedCount += 1

            case .readingSession:
                guard let record = try? decoder.decode(ReadingSessionSyncRecord.self, from: plaintext),
                      record.schemaVersion == 1,
                      record.id == normalizedEntityId,
                      let sessionUUID = UUID(uuidString: record.id),
                      let rawBookUUID = UUID(uuidString: record.bookID) else {
                    rejectedCount += 1
                    continue
                }

                applyReadingSessionRecord(
                    record,
                    sessionUUID: sessionUUID,
                    rawBookUUID: rawBookUUID,
                    catalog: &catalog,
                    syncState: &syncState
                )
                appliedCount += 1

            case .webSource:
                guard let record = try? decoder.decode(WebSourceSyncRecord.self, from: plaintext),
                      record.schemaVersion == 1,
                      record.id == normalizedEntityId,
                      let sourceUUID = UUID(uuidString: record.id) else {
                    rejectedCount += 1
                    continue
                }

                if !record.isBuiltIn {
                    applyWebSourceRecord(
                        record,
                        sourceUUID: sourceUUID,
                        changeId: normalizedChangeId,
                        catalog: &catalog,
                        syncState: &syncState
                    )
                }
                appliedCount += 1
            }
        }

        // Remove any download requests for books that ended up tombstoned or evicted during the batch.
        let activeBookIDs = Set(catalog.books.map(\.id))
        let finalDownloads = booksToDownloadBlobsByID.values.filter { record in
            guard let uuid = UUID(uuidString: record.id) else { return false }
            return activeBookIDs.contains(uuid)
                && !syncState.evictedBookIDs.contains(uuid)
                && !hasLocalBookFile(uuid, record.format)
        }
        let finalThumbnails: [(bookID: UUID, thumbnailBlobId: String)] = thumbnailsToDownloadByID.compactMap { id, blobId in
            activeBookIDs.contains(id) ? (bookID: id, thumbnailBlobId: blobId) : nil
        }

        return SyncPullMergeResult(
            catalog: catalog,
            syncState: syncState,
            booksToDeleteLocally: booksToDeleteLocally,
            booksToDownloadBlobs: Array(finalDownloads),
            thumbnailsToDownload: finalThumbnails,
            remappedLocalBookFiles: remappedLocalBookFiles,
            appliedCount: appliedCount,
            skippedEchoCount: skippedEchoCount,
            rejectedCount: rejectedCount
        )
    }

    // MARK: - User Actions ("Revenir" & Conflict Resolution)

    /// §6.2: Restores the prior local reading position & status, bumps `progressRevision` above
    /// `max(current, appliedRemoteRevision)` with `progressBaseRevision = max(...)`, and marks dirty
    /// so sync propagates the reverted position cleanly.
    static func applyRevertRemoteJump(
        bookID: UUID,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        deviceId: String,
        deviceName: String,
        now: Date = Date()
    ) -> Book? {
        let key = bookID.uuidString.lowercased()
        guard let pending = syncState.pendingRemoteJumpReverts.removeValue(forKey: key),
              let bookIndex = catalog.books.firstIndex(where: { $0.id == bookID }) else {
            return nil
        }

        var book = catalog.books[bookIndex]
        book.currentPageIndex = pending.previousPageIndex
        book.currentChapterIndex = pending.previousChapterIndex
        book.chapterProgressFraction = pending.previousChapterProgressFraction
        book.status = pending.previousStatus
        catalog.books[bookIndex] = book

        var tracking = syncState.bookTracking[key] ?? defaultBookTracking(
            deviceId: deviceId.lowercased(),
            deviceName: deviceName,
            now: now
        )
        let baseRev = max(tracking.progressRevision, pending.appliedRemoteRevision)
        tracking.progressBaseRevision = baseRev
        tracking.progressRevision = baseRev + 1
        tracking.lastSyncedProgressRevision = baseRev
        tracking.hasLocalUnsyncedProgress = true
        tracking.progressUpdatedAt = now
        tracking.progressDeviceId = deviceId.lowercased()
        tracking.progressDeviceName = deviceName
        tracking.pendingChangeId = nil
        syncState.bookTracking[key] = tracking

        return book
    }

    /// §6.3: Applies the user's chosen side of an offline `ReadingProgressConflict` and bumps
    /// `progressBaseRevision = max(local.revision, remote.revision)` and `progressRevision = max + 1`.
    static func resolveProgressConflict(
        bookID: UUID,
        chooseRemote: Bool,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        deviceId: String,
        deviceName: String,
        now: Date = Date()
    ) -> Book? {
        let key = bookID.uuidString.lowercased()
        guard let conflict = syncState.readingConflicts.removeValue(forKey: key),
              let bookIndex = catalog.books.firstIndex(where: { $0.id == bookID }) else {
            return nil
        }

        let chosen = chooseRemote ? conflict.remote : conflict.local
        var book = catalog.books[bookIndex]
        book.currentPageIndex = chosen.currentPageIndex
        book.currentChapterIndex = chosen.currentChapterIndex
        book.chapterProgressFraction = chosen.chapterProgressFraction
        book.status = chosen.status
        catalog.books[bookIndex] = book

        var tracking = syncState.bookTracking[key] ?? defaultBookTracking(
            deviceId: deviceId.lowercased(),
            deviceName: deviceName,
            now: now
        )
        let maxRev = max(conflict.local.revision, conflict.remote.revision)
        tracking.progressBaseRevision = maxRev
        tracking.progressRevision = maxRev + 1
        tracking.lastSyncedProgressRevision = maxRev
        tracking.hasLocalUnsyncedProgress = true
        tracking.progressUpdatedAt = now
        tracking.progressDeviceId = deviceId.lowercased()
        tracking.progressDeviceName = deviceName
        tracking.pendingChangeId = nil
        syncState.bookTracking[key] = tracking
        syncState.pendingRemoteJumpReverts.removeValue(forKey: key)

        return book
    }

    // MARK: - Push Batch Builder

    /// Builds an atomic push batch of encrypted `SyncChangeUploadItem`s.
    /// Guarantees active canonical books (with `blobRefsAdd`) precede tombstoned books (with `blobRefsRemove`)
    /// so §6.1 deduplication never drops a blob reference count to 0.
    static func buildPendingPushBatch(
        catalog: LibraryCatalog,
        syncState initialSyncState: SyncStateSnapshot,
        keys: SyncDerivedKeys,
        deviceId: String,
        deviceName: String,
        thumbnailSHA256Provider: (UUID) -> String?,
        hasLocalBookFile: (UUID, BookFormat) -> Bool,
        now: Date = Date()
    ) throws -> SyncPushBatchPlan {
        var syncState = initialSyncState
        let lowerDeviceId = deviceId.lowercased()
        let encoder = SyncJSONCoding.makeEncoder()

        var uploadItems: [SyncChangeUploadItem] = []
        var requiredBlobs: [SyncRequiredBlobUpload] = []
        var seenRequiredBlobs = Set<SyncRequiredBlobUpload>()

        var pushedBookIDs = Set<String>()
        var pushedShelfIDs = Set<String>()
        var pushedBookmarkIDs = Set<String>()
        var pushedSessionIDs = Set<String>()
        var pushedWebSourceIDs = Set<String>()
        var pushedTombstoneKeys = Set<String>()

        // 1. Active books first (so canonical merge winners add blob refs BEFORE losers remove them).
        for book in catalog.books {
            let key = book.id.uuidString.lowercased()
            var tracking = syncState.bookTracking[key] ?? defaultBookTracking(
                deviceId: lowerDeviceId,
                deviceName: deviceName,
                now: now
            )
            guard tracking.hasLocalUnsyncedMetadata || tracking.hasLocalUnsyncedProgress else {
                continue
            }

            let blobId = try SyncCrypto.deriveBlobID(
                kind: .book,
                plaintextSHA256Hex: book.sha256,
                blobIdKey: keys.blobIdKey
            )
            tracking.blobId = blobId

            var thumbBlobId = tracking.thumbnailBlobId
            if book.hasThumbnail, let thumbSHA = thumbnailSHA256Provider(book.id) {
                thumbBlobId = try SyncCrypto.deriveBlobID(
                    kind: .thumbnail,
                    plaintextSHA256Hex: thumbSHA,
                    blobIdKey: keys.blobIdKey
                )
                tracking.thumbnailBlobId = thumbBlobId
            }

            let changeId = tracking.pendingChangeId ?? UUID().uuidString.lowercased()
            tracking.pendingChangeId = changeId
            syncState.bookTracking[key] = tracking

            let record = BookSyncRecord(
                id: key,
                title: book.title,
                author: book.author,
                sha256: book.sha256,
                fileSizeBytes: book.fileSizeBytes,
                format: book.format,
                pageCount: book.pageCount,
                currentPageIndex: book.currentPageIndex,
                currentChapterIndex: book.currentChapterIndex,
                chapterProgressFraction: book.chapterProgressFraction,
                status: book.status,
                isFavorite: book.isFavorite,
                shelfIDs: book.shelfIDs.map { $0.uuidString.lowercased() },
                addedAt: book.addedAt,
                lastOpenedAt: book.lastOpenedAt,
                hasThumbnail: book.hasThumbnail,
                blobId: blobId,
                thumbnailBlobId: thumbBlobId,
                isIntentionalDuplicate: tracking.isIntentionalDuplicate,
                progressRevision: tracking.progressRevision,
                progressBaseRevision: tracking.progressBaseRevision,
                progressUpdatedAt: tracking.progressUpdatedAt,
                progressDeviceId: tracking.progressDeviceId,
                progressDeviceName: tracking.progressDeviceName,
                metadataUpdatedAt: tracking.metadataUpdatedAt,
                deletedAt: nil,
                mergedIntoBookId: nil
            )

            let payload = try encoder.encode(record)
            let aad = try SyncCrypto.recordAAD(entityType: .book, entityId: key, changeId: changeId)
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            var blobRefsAdd = [blobId]
            if hasLocalBookFile(book.id, book.format) {
                let req = SyncRequiredBlobUpload(bookID: book.id, format: book.format, kind: .book, blobId: blobId)
                if seenRequiredBlobs.insert(req).inserted {
                    requiredBlobs.append(req)
                }
            }
            if let thumbBlobId, book.hasThumbnail {
                if !blobRefsAdd.contains(thumbBlobId) {
                    blobRefsAdd.append(thumbBlobId)
                }
                if thumbnailSHA256Provider(book.id) != nil {
                    let req = SyncRequiredBlobUpload(bookID: book.id, format: book.format, kind: .thumbnail, blobId: thumbBlobId)
                    if seenRequiredBlobs.insert(req).inserted {
                        requiredBlobs.append(req)
                    }
                }
            }

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: changeId,
                    deviceId: lowerDeviceId,
                    entityType: .book,
                    entityId: key,
                    ciphertextBase64: sealed.base64EncodedString(),
                    blobRefsAdd: blobRefsAdd,
                    blobRefsRemove: []
                )
            )
            pushedBookIDs.insert(key)
        }

        // 2. Active shelves
        for shelf in catalog.shelves {
            let key = shelf.id.uuidString.lowercased()
            guard var tracking = syncState.shelfTracking[key],
                  tracking.hasLocalUnsyncedChange else {
                continue
            }
            let changeId = tracking.pendingChangeId ?? UUID().uuidString.lowercased()
            tracking.pendingChangeId = changeId
            syncState.shelfTracking[key] = tracking

            let record = ShelfSyncRecord(
                id: key,
                name: shelf.name,
                createdAt: shelf.createdAt,
                sortOrder: shelf.sortOrder,
                updatedAt: tracking.updatedAt,
                deletedAt: nil
            )
            let payload = try encoder.encode(record)
            let aad = try SyncCrypto.recordAAD(entityType: .shelf, entityId: key, changeId: changeId)
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: changeId,
                    deviceId: lowerDeviceId,
                    entityType: .shelf,
                    entityId: key,
                    ciphertextBase64: sealed.base64EncodedString()
                )
            )
            pushedShelfIDs.insert(key)
        }

        // 3. Active bookmarks
        for bookmark in catalog.bookmarks {
            let key = bookmark.id.uuidString.lowercased()
            guard var tracking = syncState.bookmarkTracking[key],
                  tracking.hasLocalUnsyncedChange else {
                continue
            }
            let changeId = tracking.pendingChangeId ?? UUID().uuidString.lowercased()
            tracking.pendingChangeId = changeId
            syncState.bookmarkTracking[key] = tracking

            let record = BookmarkSyncRecord(
                id: key,
                bookID: bookmark.bookID.uuidString.lowercased(),
                pageIndex: bookmark.pageIndex,
                excerpt: bookmark.excerpt,
                createdAt: bookmark.createdAt,
                chapterProgressFraction: bookmark.chapterProgressFraction,
                chapterTitle: bookmark.chapterTitle,
                updatedAt: tracking.updatedAt,
                deletedAt: nil
            )
            let payload = try encoder.encode(record)
            let aad = try SyncCrypto.recordAAD(entityType: .bookmark, entityId: key, changeId: changeId)
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: changeId,
                    deviceId: lowerDeviceId,
                    entityType: .bookmark,
                    entityId: key,
                    ciphertextBase64: sealed.base64EncodedString()
                )
            )
            pushedBookmarkIDs.insert(key)
        }

        // 4. Reading sessions (immutable timing; may be remapped bookID from §6.1)
        for session in catalog.readingSessions {
            let key = session.id.uuidString.lowercased()
            guard var tracking = syncState.sessionTracking[key],
                  tracking.hasLocalUnsyncedChange else {
                continue
            }
            let changeId = tracking.pendingChangeId ?? UUID().uuidString.lowercased()
            tracking.pendingChangeId = changeId
            syncState.sessionTracking[key] = tracking

            let record = ReadingSessionSyncRecord(
                id: key,
                bookID: session.bookID.uuidString.lowercased(),
                startedAt: session.startedAt,
                endedAt: session.endedAt,
                activeDurationSeconds: session.activeDurationSeconds
            )
            let payload = try encoder.encode(record)
            let aad = try SyncCrypto.recordAAD(entityType: .readingSession, entityId: key, changeId: changeId)
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: changeId,
                    deviceId: lowerDeviceId,
                    entityType: .readingSession,
                    entityId: key,
                    ciphertextBase64: sealed.base64EncodedString()
                )
            )
            pushedSessionIDs.insert(key)
        }

        // 5. Custom WebSources (`isBuiltIn == false` only)
        for source in catalog.webSources where !source.isBuiltIn {
            let key = source.id.uuidString.lowercased()
            guard var tracking = syncState.webSourceTracking[key],
                  tracking.hasLocalUnsyncedChange else {
                continue
            }
            let changeId = tracking.pendingChangeId ?? UUID().uuidString.lowercased()
            tracking.pendingChangeId = changeId
            syncState.webSourceTracking[key] = tracking

            let record = WebSourceSyncRecord(
                id: key,
                name: source.name,
                baseURLString: source.baseURLString,
                allowedHosts: source.allowedHosts,
                isEnabled: source.isEnabled,
                isBuiltIn: false,
                createdAt: source.createdAt,
                updatedAt: tracking.updatedAt,
                deletedAt: nil
            )
            let payload = try encoder.encode(record)
            let aad = try SyncCrypto.recordAAD(entityType: .webSource, entityId: key, changeId: changeId)
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: changeId,
                    deviceId: lowerDeviceId,
                    entityType: .webSource,
                    entityId: key,
                    ciphertextBase64: sealed.base64EncodedString()
                )
            )
            pushedWebSourceIDs.insert(key)
        }

        // 6. Pending tombstones LAST (after canonical winners & remapped children).
        for (tombstoneKey, tombstone) in syncState.deletedEntities where tombstone.pendingPush {
            let payload: Data
            switch tombstone.entityType {
            case .book:
                guard let record = tombstone.bookRecord else { continue }
                payload = try encoder.encode(record)
            case .shelf:
                guard let record = tombstone.shelfRecord else { continue }
                payload = try encoder.encode(record)
            case .bookmark:
                guard let record = tombstone.bookmarkRecord else { continue }
                payload = try encoder.encode(record)
            case .webSource:
                guard let record = tombstone.webSourceRecord else { continue }
                payload = try encoder.encode(record)
            case .readingSession:
                continue
            }

            let aad = try SyncCrypto.recordAAD(
                entityType: tombstone.entityType,
                entityId: tombstone.entityId,
                changeId: tombstone.changeId
            )
            let sealed = try SyncCrypto.seal(payload, using: keys.recordKey, aad: aad)

            uploadItems.append(
                SyncChangeUploadItem(
                    changeId: tombstone.changeId,
                    deviceId: lowerDeviceId,
                    entityType: tombstone.entityType,
                    entityId: tombstone.entityId,
                    ciphertextBase64: sealed.base64EncodedString(),
                    blobRefsAdd: [],
                    blobRefsRemove: tombstone.blobRefsRemove
                )
            )
            pushedTombstoneKeys.insert(tombstoneKey)
        }

        return SyncPushBatchPlan(
            uploadItems: uploadItems,
            requiredBlobs: requiredBlobs,
            pushedBookIDs: pushedBookIDs,
            pushedShelfIDs: pushedShelfIDs,
            pushedBookmarkIDs: pushedBookmarkIDs,
            pushedSessionIDs: pushedSessionIDs,
            pushedWebSourceIDs: pushedWebSourceIDs,
            pushedTombstoneKeys: pushedTombstoneKeys,
            updatedSyncState: syncState
        )
    }

    /// Marks a push batch as accepted on the server, recording `pushedChangeIds` for echo filtering
    /// and clearing unsynced flags while retaining persistent tombstones.
    static func markPushBatchAccepted(
        plan: SyncPushBatchPlan,
        accepted: [SyncChangeAcceptedItem],
        latestSeq: Int64,
        syncState: inout SyncStateSnapshot
    ) {
        let acceptedIds = Set(accepted.map { $0.changeId.lowercased() })
        for item in plan.uploadItems {
            let cid = item.changeId.lowercased()
            if acceptedIds.contains(cid) || accepted.isEmpty {
                syncState.pushedChangeIds.insert(cid)
            }
        }

        for bookKey in plan.pushedBookIDs {
            let planBookTracking = plan.updatedSyncState.bookTracking[bookKey]
            let planPendingChangeId = planBookTracking?.pendingChangeId
            if var tracking = syncState.bookTracking[bookKey] {
                let pushedProgressRevision = planBookTracking?.progressRevision ?? tracking.progressRevision
                tracking.lastSyncedProgressRevision = max(
                    tracking.lastSyncedProgressRevision,
                    pushedProgressRevision
                )
                tracking.hasConfirmedRemoteBlob = true
                if tracking.blobId == nil {
                    tracking.blobId = planBookTracking?.blobId
                }

                if let planPendingChangeId,
                   tracking.pendingChangeId == planPendingChangeId {
                    tracking.hasLocalUnsyncedProgress = false
                    tracking.hasLocalUnsyncedMetadata = false
                    tracking.metadataChangeId = planPendingChangeId
                    tracking.pendingChangeId = nil
                } else if tracking.pendingChangeId == nil && tracking.hasLocalUnsyncedProgress {
                    tracking.progressBaseRevision = tracking.lastSyncedProgressRevision
                    tracking.progressRevision = max(
                        tracking.progressRevision,
                        tracking.lastSyncedProgressRevision + 1
                    )
                }
                syncState.bookTracking[bookKey] = tracking
            }
        }

        for shelfKey in plan.pushedShelfIDs {
            let planPendingChangeId = plan.updatedSyncState.shelfTracking[shelfKey]?.pendingChangeId
            if var tracking = syncState.shelfTracking[shelfKey],
               let planPendingChangeId,
               tracking.pendingChangeId == planPendingChangeId {
                tracking.hasLocalUnsyncedChange = false
                tracking.lastChangeId = planPendingChangeId
                tracking.pendingChangeId = nil
                syncState.shelfTracking[shelfKey] = tracking
            }
        }

        for bookmarkKey in plan.pushedBookmarkIDs {
            let planPendingChangeId = plan.updatedSyncState.bookmarkTracking[bookmarkKey]?.pendingChangeId
            if var tracking = syncState.bookmarkTracking[bookmarkKey],
               let planPendingChangeId,
               tracking.pendingChangeId == planPendingChangeId {
                tracking.hasLocalUnsyncedChange = false
                tracking.lastChangeId = planPendingChangeId
                tracking.pendingChangeId = nil
                syncState.bookmarkTracking[bookmarkKey] = tracking
            }
        }

        for sessionKey in plan.pushedSessionIDs {
            let planPendingChangeId = plan.updatedSyncState.sessionTracking[sessionKey]?.pendingChangeId
            if var tracking = syncState.sessionTracking[sessionKey],
               let planPendingChangeId,
               tracking.pendingChangeId == planPendingChangeId {
                tracking.hasLocalUnsyncedChange = false
                tracking.pendingChangeId = nil
                syncState.sessionTracking[sessionKey] = tracking
            }
        }

        for sourceKey in plan.pushedWebSourceIDs {
            let planPendingChangeId = plan.updatedSyncState.webSourceTracking[sourceKey]?.pendingChangeId
            if var tracking = syncState.webSourceTracking[sourceKey],
               let planPendingChangeId,
               tracking.pendingChangeId == planPendingChangeId {
                tracking.hasLocalUnsyncedChange = false
                tracking.lastChangeId = planPendingChangeId
                tracking.pendingChangeId = nil
                syncState.webSourceTracking[sourceKey] = tracking
            }
        }

        for tombstoneKey in plan.pushedTombstoneKeys {
            let planChangeId = plan.updatedSyncState.deletedEntities[tombstoneKey]?.changeId
            if var tombstone = syncState.deletedEntities[tombstoneKey],
               planChangeId == nil || tombstone.changeId == planChangeId {
                tombstone.pendingPush = false
                tombstone.bookRecord = nil
                tombstone.shelfRecord = nil
                tombstone.bookmarkRecord = nil
                tombstone.webSourceRecord = nil
                syncState.deletedEntities[tombstoneKey] = tombstone
            }
        }

        if latestSeq > syncState.lastSyncedSeq {
            // Do not skip unpulled remote seqs if another device pushed concurrently between our pull and push:
            // only advance if every accepted item's seq is contiguous from our previous lastSyncedSeq.
            let sortedAcceptedSeqs = accepted.map(\.seq).sorted()
            var expectedNext = syncState.lastSyncedSeq + 1
            var contiguous = !sortedAcceptedSeqs.isEmpty
            for seq in sortedAcceptedSeqs {
                if seq == expectedNext {
                    expectedNext += 1
                } else {
                    contiguous = false
                    break
                }
            }
            if contiguous, let maxAccepted = sortedAcceptedSeqs.last, maxAccepted == latestSeq {
                syncState.lastSyncedSeq = latestSeq
            }
        }
    }

    // MARK: - Private Entity Application Helpers

    private static func applyBookRecord(
        _ record: BookSyncRecord,
        bookUUID: UUID,
        changeId: String,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        keys: SyncDerivedKeys,
        localDeviceId: String,
        localDeviceName: String,
        hasLocalBookFile: (UUID, BookFormat) -> Bool,
        booksToDeleteLocally: inout [UUID],
        booksToDownloadBlobsByID: inout [UUID: BookSyncRecord],
        thumbnailsToDownloadByID: inout [UUID: String],
        remappedLocalBookFiles: inout [(loserID: UUID, winnerID: UUID, format: BookFormat)],
        now: Date
    ) {
        let tombstoneKey = SyncTombstone.makeKey(entityType: .book, entityId: record.id)

        // Handle tombstone (§6.1 & §6.4)
        if let deletedAt = record.deletedAt {
            let existingTombstone = syncState.deletedEntities[tombstoneKey]
            let shouldUpdateTombstone = existingTombstone == nil
                || (existingTombstone?.mergedIntoBookId == nil && record.mergedIntoBookId != nil)
            if shouldUpdateTombstone {
                syncState.deletedEntities[tombstoneKey] = SyncTombstone(
                    entityType: .book,
                    entityId: record.id,
                    deletedAt: deletedAt,
                    changeId: changeId,
                    mergedIntoBookId: record.mergedIntoBookId,
                    pendingPush: false,
                    blobRefsRemove: []
                )
            }

            // If merged into a canonical winner, remap local ReadingSessions & Bookmarks.
            if let winnerIdString = record.mergedIntoBookId,
               let winnerUUID = UUID(uuidString: winnerIdString),
               winnerUUID != bookUUID {
                remapChildren(
                    fromLoserBookID: bookUUID,
                    toWinnerBookID: winnerUUID,
                    onlyUnsyncedBookmarks: false,
                    catalog: &catalog,
                    syncState: &syncState,
                    markUnsynced: false,
                    now: now
                )
            } else {
                // Global delete removes active bookmarks for the book while preserving ReadingSessions!
                catalog.bookmarks.removeAll { $0.bookID == bookUUID }
            }

            if catalog.books.contains(where: { $0.id == bookUUID }) {
                catalog.books.removeAll { $0.id == bookUUID }
                booksToDeleteLocally.append(bookUUID)
            }
            syncState.bookTracking.removeValue(forKey: record.id)
            syncState.evictedBookIDs.remove(bookUUID)
            syncState.pendingRemoteJumpReverts.removeValue(forKey: record.id)
            syncState.readingConflicts.removeValue(forKey: record.id)
            booksToDownloadBlobsByID.removeValue(forKey: bookUUID)
            thumbnailsToDownloadByID.removeValue(forKey: bookUUID)
            return
        }

        // §6.4: Tombstone is terminal for that book.id — ignore delayed/out-of-order non-tombstone records.
        if syncState.deletedEntities[tombstoneKey] != nil {
            return
        }

        // Case 1: Book already exists locally with matching UUID
        if let localIndex = catalog.books.firstIndex(where: { $0.id == bookUUID }) {
            var localBook = catalog.books[localIndex]
            var tracking = syncState.bookTracking[record.id] ?? defaultBookTracking(
                deviceId: localDeviceId,
                deviceName: localDeviceName,
                now: localBook.addedAt
            )

            // Metadata LWW by `metadataUpdatedAt` (tie-break: lexicographically higher `changeId`)
            if isIncomingNewer(
                incomingDate: record.metadataUpdatedAt,
                incomingChangeId: changeId,
                existingDate: tracking.metadataUpdatedAt,
                existingChangeId: tracking.metadataChangeId
            ) {
                localBook.title = record.title
                localBook.author = record.author
                localBook.isFavorite = record.isFavorite
                localBook.shelfIDs = deduplicatedUUIDs(from: record.shelfIDs)
                localBook.hasThumbnail = record.hasThumbnail
                tracking.metadataUpdatedAt = record.metadataUpdatedAt
                tracking.metadataChangeId = changeId
                tracking.hasLocalUnsyncedMetadata = false
                if let thumbBlob = record.thumbnailBlobId, record.hasThumbnail {
                    if tracking.thumbnailBlobId != thumbBlob {
                        thumbnailsToDownloadByID[bookUUID] = thumbBlob
                    }
                    tracking.thumbnailBlobId = thumbBlob
                }
            }

            tracking.blobId = record.blobId
            tracking.hasConfirmedRemoteBlob = true
            if let remoteLastOpened = record.lastOpenedAt {
                if let localLastOpened = localBook.lastOpenedAt {
                    if SyncDateCodec.millisecondsSinceEpoch(remoteLastOpened) > SyncDateCodec.millisecondsSinceEpoch(localLastOpened) {
                        localBook.lastOpenedAt = remoteLastOpened
                    }
                } else {
                    localBook.lastOpenedAt = remoteLastOpened
                }
            }

            // Progress merge (§6.2 & §6.3)
            mergeBookProgress(
                remote: record,
                into: &localBook,
                tracking: &tracking,
                syncState: &syncState,
                localDeviceId: localDeviceId,
                localDeviceName: localDeviceName
            )

            catalog.books[localIndex] = localBook
            syncState.bookTracking[record.id] = tracking

            if !syncState.evictedBookIDs.contains(bookUUID) && !hasLocalBookFile(bookUUID, localBook.format) {
                booksToDownloadBlobsByID[bookUUID] = record
            }
            return
        }

        // Case 2: §6.1 Offline same-`sha256` canonical Book.id merge (non-intentional-duplicate)
        if !record.isIntentionalDuplicate,
           let localMatchIndex = catalog.books.firstIndex(where: { candidate in
               let candidateKey = candidate.id.uuidString.lowercased()
               let isIntentional = syncState.bookTracking[candidateKey]?.isIntentionalDuplicate ?? false
               return !isIntentional && candidate.sha256.lowercased() == record.sha256.lowercased()
           }) {
            let localBook = catalog.books[localMatchIndex]
            let localKey = localBook.id.uuidString.lowercased()
            let localTracking = syncState.bookTracking[localKey] ?? defaultBookTracking(
                deviceId: localDeviceId,
                deviceName: localDeviceName,
                now: localBook.addedAt
            )

            let localWins = doesFirstWinCanonicalMerge(
                firstAddedAt: localBook.addedAt,
                firstID: localKey,
                secondAddedAt: record.addedAt,
                secondID: record.id
            )

            let winnerID: UUID = localWins ? localBook.id : bookUUID
            let winnerKey: String = localWins ? localKey : record.id
            let loserID: UUID = localWins ? bookUUID : localBook.id
            let loserKey: String = localWins ? record.id : localKey

            // Union shelfIDs, OR isFavorite, latest lastOpenedAt
            let remoteShelfUUIDs = deduplicatedUUIDs(from: record.shelfIDs)
            var mergedShelves: [UUID] = localWins ? localBook.shelfIDs : remoteShelfUUIDs
            for sid in (localWins ? remoteShelfUUIDs : localBook.shelfIDs) where !mergedShelves.contains(sid) {
                mergedShelves.append(sid)
            }
            let mergedFavorite = localBook.isFavorite || record.isFavorite
            let mergedLastOpened = latestDate(localBook.lastOpenedAt, record.lastOpenedAt)

            // Metadata from newer `metadataUpdatedAt` (tie-break: winner)
            let localMetaMs = SyncDateCodec.millisecondsSinceEpoch(localTracking.metadataUpdatedAt)
            let remoteMetaMs = SyncDateCodec.millisecondsSinceEpoch(record.metadataUpdatedAt)
            let takeLocalMeta = localWins ? (localMetaMs >= remoteMetaMs) : (localMetaMs > remoteMetaMs)

            let mergedTitle = takeLocalMeta ? localBook.title : record.title
            let mergedAuthor = takeLocalMeta ? localBook.author : record.author
            let mergedHasThumbnail = takeLocalMeta ? localBook.hasThumbnail : record.hasThumbnail
            let mergedThumbBlobId = takeLocalMeta ? localTracking.thumbnailBlobId : record.thumbnailBlobId
            let mergedMetaUpdatedAt = max(localTracking.metadataUpdatedAt, record.metadataUpdatedAt)

            // Progress resolution on canonical merge (§6.1 step 2)
            let localNonTrivial = hasNonTrivialProgress(localBook)
            let remoteNonTrivial = hasNonTrivialProgress(record)

            var mergedPage = localWins ? localBook.currentPageIndex : record.currentPageIndex
            var mergedChapter = localWins ? localBook.currentChapterIndex : record.currentChapterIndex
            var mergedFraction = localWins ? localBook.chapterProgressFraction : record.chapterProgressFraction
            var mergedStatus = localWins ? localBook.status : record.status
            var mergedProgressRev = max(localTracking.progressRevision, record.progressRevision) + 1
            var mergedProgressBaseRev = max(localTracking.progressRevision, record.progressRevision)

            if localNonTrivial && remoteNonTrivial && progressDiffers(localBook, record) {
                // Keep local reading position for now and attach a ProgressConflict on winner
                mergedPage = localBook.currentPageIndex
                mergedChapter = localBook.currentChapterIndex
                mergedFraction = localBook.chapterProgressFraction
                mergedStatus = localBook.status
                mergedProgressRev = localTracking.progressRevision
                mergedProgressBaseRev = localTracking.progressBaseRevision

                let localSnap = makeProgressSnapshot(
                    book: localBook,
                    deviceId: localTracking.progressDeviceId,
                    deviceName: localTracking.progressDeviceName,
                    updatedAt: localTracking.progressUpdatedAt,
                    revision: localTracking.progressRevision
                )
                let remoteSnap = makeProgressSnapshot(
                    record: record,
                    pageCount: max(localBook.pageCount, record.pageCount)
                )
                syncState.readingConflicts[winnerKey] = ReadingProgressConflict(
                    bookId: winnerKey,
                    local: localSnap,
                    remote: remoteSnap
                )
            } else if remoteNonTrivial && !localNonTrivial {
                mergedPage = record.currentPageIndex
                mergedChapter = record.currentChapterIndex
                mergedFraction = record.chapterProgressFraction
                mergedStatus = record.status
            } else if localNonTrivial && !remoteNonTrivial {
                mergedPage = localBook.currentPageIndex
                mergedChapter = localBook.currentChapterIndex
                mergedFraction = localBook.chapterProgressFraction
                mergedStatus = localBook.status
            }

            let mergedBook = Book(
                id: winnerID,
                title: mergedTitle,
                author: mergedAuthor,
                sha256: localBook.sha256.lowercased(),
                fileSizeBytes: localBook.fileSizeBytes,
                format: localBook.format,
                pageCount: max(localBook.pageCount, record.pageCount),
                currentPageIndex: mergedPage,
                currentChapterIndex: mergedChapter,
                chapterProgressFraction: mergedFraction,
                status: mergedStatus,
                isFavorite: mergedFavorite,
                shelfIDs: mergedShelves,
                addedAt: localWins ? localBook.addedAt : record.addedAt,
                lastOpenedAt: mergedLastOpened,
                hasThumbnail: mergedHasThumbnail,
                // Preserve local-only comfort overrides!
                preferredTheme: localBook.preferredTheme,
                autoCropMargins: localBook.autoCropMargins,
                prefersReflowMode: localBook.prefersReflowMode
            )

            catalog.books[localMatchIndex] = mergedBook

            if !localWins {
                // Local book file needs to be re-keyed under winnerID
                if hasLocalBookFile(localBook.id, localBook.format) {
                    remappedLocalBookFiles.append((loserID: localBook.id, winnerID: winnerID, format: localBook.format))
                } else if !syncState.evictedBookIDs.contains(winnerID) {
                    booksToDownloadBlobsByID[winnerID] = record
                }
                if syncState.evictedBookIDs.remove(localBook.id) != nil {
                    syncState.evictedBookIDs.insert(winnerID)
                }
            }

            // Remap all Bookmarks & ReadingSessions from L -> W and mark them unsynced to propagate (§6.1 step 3)
            remapChildren(
                fromLoserBookID: loserID,
                toWinnerBookID: winnerID,
                onlyUnsyncedBookmarks: false,
                catalog: &catalog,
                syncState: &syncState,
                markUnsynced: true,
                now: now
            )

            // Update winner tracking so winner is pushed FIRST with `blobRefsAdd`
            let derivedBlobId = (try? SyncCrypto.deriveBlobID(
                kind: .book,
                plaintextSHA256Hex: mergedBook.sha256,
                blobIdKey: keys.blobIdKey
            )) ?? record.blobId

            syncState.bookTracking.removeValue(forKey: loserKey)
            syncState.bookTracking[winnerKey] = BookSyncTrackingState(
                progressRevision: mergedProgressRev,
                progressBaseRevision: mergedProgressBaseRev,
                lastSyncedProgressRevision: mergedProgressBaseRev,
                hasLocalUnsyncedProgress: syncState.readingConflicts[winnerKey] == nil,
                progressUpdatedAt: now,
                progressDeviceId: localDeviceId,
                progressDeviceName: localDeviceName,
                metadataUpdatedAt: max(mergedMetaUpdatedAt, now),
                metadataChangeId: nil,
                isIntentionalDuplicate: false,
                hasLocalUnsyncedMetadata: true,
                blobId: derivedBlobId,
                thumbnailBlobId: mergedThumbBlobId,
                pendingChangeId: nil,
                hasConfirmedRemoteBlob: derivedBlobId == record.blobId
            )

            // Tombstone loser `L` with `mergedIntoBookId = W.id` and `blobRefsRemove`
            var loserBlobRefsRemove: [String] = []
            let loserBlobId = localWins ? record.blobId : (localTracking.blobId ?? derivedBlobId)
            if SyncHex.isValidLowercaseHex64(loserBlobId) {
                loserBlobRefsRemove.append(loserBlobId)
            }
            let loserThumbBlobId = localWins ? record.thumbnailBlobId : localTracking.thumbnailBlobId
            if let loserThumbBlobId,
               SyncHex.isValidLowercaseHex64(loserThumbBlobId),
               !loserBlobRefsRemove.contains(loserThumbBlobId) {
                loserBlobRefsRemove.append(loserThumbBlobId)
            }

            let loserTombstoneRecord = BookSyncRecord(
                id: loserKey,
                title: localWins ? record.title : localBook.title,
                author: localWins ? record.author : localBook.author,
                sha256: mergedBook.sha256,
                fileSizeBytes: mergedBook.fileSizeBytes,
                format: mergedBook.format,
                pageCount: mergedBook.pageCount,
                currentPageIndex: 0,
                currentChapterIndex: 0,
                chapterProgressFraction: 0.0,
                status: .toRead,
                isFavorite: false,
                shelfIDs: [],
                addedAt: localWins ? record.addedAt : localBook.addedAt,
                lastOpenedAt: nil,
                hasThumbnail: false,
                blobId: loserBlobId,
                thumbnailBlobId: loserThumbBlobId,
                isIntentionalDuplicate: false,
                progressRevision: (localWins ? record.progressRevision : localTracking.progressRevision) + 1,
                progressBaseRevision: localWins ? record.progressRevision : localTracking.progressRevision,
                progressUpdatedAt: now,
                progressDeviceId: localDeviceId,
                progressDeviceName: localDeviceName,
                metadataUpdatedAt: now,
                deletedAt: now,
                mergedIntoBookId: winnerKey
            )

            let loserTombstone = SyncTombstone(
                entityType: .book,
                entityId: loserKey,
                deletedAt: now,
                changeId: UUID().uuidString.lowercased(),
                mergedIntoBookId: winnerKey,
                pendingPush: true,
                blobRefsRemove: loserBlobRefsRemove,
                bookRecord: loserTombstoneRecord
            )
            syncState.deletedEntities[loserTombstone.key] = loserTombstone
            return
        }

        // Case 3: Truly new remote book
        let newBook = Book(
            id: bookUUID,
            title: record.title,
            author: record.author,
            sha256: record.sha256.lowercased(),
            fileSizeBytes: record.fileSizeBytes,
            format: record.format,
            pageCount: record.pageCount,
            currentPageIndex: record.currentPageIndex,
            currentChapterIndex: record.currentChapterIndex,
            chapterProgressFraction: record.chapterProgressFraction,
            status: record.status,
            isFavorite: record.isFavorite,
            shelfIDs: deduplicatedUUIDs(from: record.shelfIDs),
            addedAt: record.addedAt,
            lastOpenedAt: record.lastOpenedAt,
            hasThumbnail: record.hasThumbnail,
            preferredTheme: nil,
            autoCropMargins: false,
            prefersReflowMode: false
        )
        catalog.books.append(newBook)

        syncState.bookTracking[record.id] = BookSyncTrackingState(
            progressRevision: record.progressRevision,
            progressBaseRevision: record.progressBaseRevision,
            lastSyncedProgressRevision: record.progressRevision,
            hasLocalUnsyncedProgress: false,
            progressUpdatedAt: record.progressUpdatedAt,
            progressDeviceId: record.progressDeviceId,
            progressDeviceName: record.progressDeviceName,
            metadataUpdatedAt: record.metadataUpdatedAt,
            metadataChangeId: changeId,
            isIntentionalDuplicate: record.isIntentionalDuplicate,
            hasLocalUnsyncedMetadata: false,
            blobId: record.blobId,
            thumbnailBlobId: record.thumbnailBlobId,
            pendingChangeId: nil,
            hasConfirmedRemoteBlob: true
        )

        // §6.5: Auto-download unless book is locally evicted
        if !syncState.evictedBookIDs.contains(bookUUID) && !hasLocalBookFile(bookUUID, newBook.format) {
            booksToDownloadBlobsByID[bookUUID] = record
        }
        if record.hasThumbnail, let thumbBlobId = record.thumbnailBlobId {
            thumbnailsToDownloadByID[bookUUID] = thumbBlobId
        }
    }

    private static func mergeBookProgress(
        remote: BookSyncRecord,
        into localBook: inout Book,
        tracking: inout BookSyncTrackingState,
        syncState: inout SyncStateSnapshot,
        localDeviceId: String,
        localDeviceName: String
    ) {
        let bookKey = remote.id

        // If an open conflict exists, check if remote causally supersedes both sides (§6.2).
        if let existingConflict = syncState.readingConflicts[bookKey] {
            let maxConflictRev = max(existingConflict.local.revision, existingConflict.remote.revision)
            if remote.progressBaseRevision >= maxConflictRev && remote.progressRevision > maxConflictRev {
                syncState.readingConflicts.removeValue(forKey: bookKey)
                applyCausalRemoteProgress(
                    remote: remote,
                    into: &localBook,
                    tracking: &tracking,
                    syncState: &syncState
                )
            } else if remote.progressDeviceId != localDeviceId && remote.progressRevision > existingConflict.remote.revision {
                let updatedRemoteSnap = makeProgressSnapshot(record: remote, pageCount: max(localBook.pageCount, remote.pageCount))
                syncState.readingConflicts[bookKey] = ReadingProgressConflict(
                    bookId: bookKey,
                    local: existingConflict.local,
                    remote: updatedRemoteSnap
                )
            }
            return
        }

        // §6.2 Causal descent check
        if !tracking.hasLocalUnsyncedProgress
            && remote.progressBaseRevision >= tracking.progressRevision
            && remote.progressRevision > tracking.progressRevision {
            applyCausalRemoteProgress(
                remote: remote,
                into: &localBook,
                tracking: &tracking,
                syncState: &syncState
            )
            return
        }

        // If remote came from our own device ID (rare non-echo recovery), don't open self-conflict.
        guard remote.progressDeviceId != localDeviceId else {
            return
        }

        let differs = progressDiffers(localBook, remote)

        // §6.3 Pre-push local divergence OR Post-push concurrent race
        let isPrePushDivergence = tracking.hasLocalUnsyncedProgress
            && (remote.progressRevision > tracking.lastSyncedProgressRevision
                || (remote.progressRevision == tracking.lastSyncedProgressRevision && differs))

        let isPostPushConcurrentRace = !tracking.hasLocalUnsyncedProgress
            && ((remote.progressBaseRevision < tracking.progressRevision
                 && (remote.progressRevision >= tracking.progressRevision || remote.progressRevision > remote.progressBaseRevision))
                || (remote.progressRevision == tracking.progressRevision && differs))

        // Exclude strictly older superseded ancestors (`!hasLocalUnsyncedProgress && R.rev <= B.baseRev && R.rev < B.rev`)
        let isSupersededAncestor = !tracking.hasLocalUnsyncedProgress
            && remote.progressRevision <= tracking.progressBaseRevision
            && remote.progressRevision < tracking.progressRevision

        guard !isSupersededAncestor && (isPrePushDivergence || isPostPushConcurrentRace) else {
            return
        }

        if !differs {
            // Silent convergence when both devices reached the exact same position & status
            tracking.progressRevision = max(tracking.progressRevision, remote.progressRevision)
            tracking.progressBaseRevision = max(tracking.progressBaseRevision, remote.progressBaseRevision)
            tracking.lastSyncedProgressRevision = max(tracking.lastSyncedProgressRevision, remote.progressRevision)
            return
        }

        // Do NOT overwrite local position; persist `ReadingProgressConflict`
        let localSnapshot = makeProgressSnapshot(
            book: localBook,
            deviceId: localDeviceId,
            deviceName: localDeviceName,
            updatedAt: tracking.progressUpdatedAt,
            revision: tracking.progressRevision
        )
        let remoteSnapshot = makeProgressSnapshot(
            record: remote,
            pageCount: max(localBook.pageCount, remote.pageCount)
        )
        syncState.readingConflicts[bookKey] = ReadingProgressConflict(
            bookId: bookKey,
            local: localSnapshot,
            remote: remoteSnapshot
        )
    }

    private static func applyCausalRemoteProgress(
        remote: BookSyncRecord,
        into localBook: inout Book,
        tracking: inout BookSyncTrackingState,
        syncState: inout SyncStateSnapshot
    ) {
        if progressDiffers(localBook, remote) {
            let revert = PendingRemoteJumpRevert(
                bookID: localBook.id,
                previousPageIndex: localBook.currentPageIndex,
                previousChapterIndex: localBook.currentChapterIndex,
                previousChapterProgressFraction: localBook.chapterProgressFraction,
                previousStatus: localBook.status,
                remoteDeviceName: remote.progressDeviceName,
                appliedRemoteRevision: remote.progressRevision
            )
            syncState.pendingRemoteJumpReverts[remote.id] = revert
        }

        localBook.currentPageIndex = remote.currentPageIndex
        localBook.currentChapterIndex = remote.currentChapterIndex
        localBook.chapterProgressFraction = remote.chapterProgressFraction
        localBook.status = remote.status

        tracking.progressRevision = remote.progressRevision
        tracking.progressBaseRevision = remote.progressBaseRevision
        tracking.lastSyncedProgressRevision = remote.progressRevision
        tracking.hasLocalUnsyncedProgress = false
        tracking.progressUpdatedAt = remote.progressUpdatedAt
        tracking.progressDeviceId = remote.progressDeviceId
        tracking.progressDeviceName = remote.progressDeviceName
    }

    private static func applyShelfRecord(
        _ record: ShelfSyncRecord,
        shelfUUID: UUID,
        changeId: String,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot
    ) {
        let tombstoneKey = SyncTombstone.makeKey(entityType: .shelf, entityId: record.id)
        if let existingTombstone = syncState.deletedEntities[tombstoneKey],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTombstone.deletedAt,
               existingChangeId: existingTombstone.changeId
           ) {
            return
        }

        if let existingTracking = syncState.shelfTracking[record.id],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTracking.updatedAt,
               existingChangeId: existingTracking.lastChangeId
           ) {
            return
        }

        if let deletedAt = record.deletedAt {
            syncState.deletedEntities[tombstoneKey] = SyncTombstone(
                entityType: .shelf,
                entityId: record.id,
                deletedAt: deletedAt,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: false,
                blobRefsRemove: []
            )
            syncState.shelfTracking.removeValue(forKey: record.id)
            catalog.shelves.removeAll { $0.id == shelfUUID }
            for index in catalog.books.indices {
                catalog.books[index].shelfIDs.removeAll { $0 == shelfUUID }
            }
            return
        }

        syncState.deletedEntities.removeValue(forKey: tombstoneKey)
        let shelf = Shelf(
            id: shelfUUID,
            name: record.name,
            createdAt: record.createdAt,
            sortOrder: record.sortOrder
        )
        if let index = catalog.shelves.firstIndex(where: { $0.id == shelfUUID }) {
            catalog.shelves[index] = shelf
        } else {
            catalog.shelves.append(shelf)
        }
        syncState.shelfTracking[record.id] = EntityLWWTrackingState(
            updatedAt: record.updatedAt,
            lastChangeId: changeId,
            hasLocalUnsyncedChange: false,
            pendingChangeId: nil
        )
    }

    private static func applyBookmarkRecord(
        _ record: BookmarkSyncRecord,
        bookmarkUUID: UUID,
        rawBookUUID: UUID,
        changeId: String,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        now: Date
    ) {
        let tombstoneKey = SyncTombstone.makeKey(entityType: .bookmark, entityId: record.id)
        if let existingTombstone = syncState.deletedEntities[tombstoneKey],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTombstone.deletedAt,
               existingChangeId: existingTombstone.changeId
           ) {
            return
        }

        if let existingTracking = syncState.bookmarkTracking[record.id],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTracking.updatedAt,
               existingChangeId: existingTracking.lastChangeId
           ) {
            return
        }

        if let deletedAt = record.deletedAt {
            syncState.deletedEntities[tombstoneKey] = SyncTombstone(
                entityType: .bookmark,
                entityId: record.id,
                deletedAt: deletedAt,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: false,
                blobRefsRemove: []
            )
            syncState.bookmarkTracking.removeValue(forKey: record.id)
            catalog.bookmarks.removeAll { $0.id == bookmarkUUID }
            return
        }

        let resolvedBookUUID = resolveMergedBookUUID(rawBookUUID, syncState: syncState)
        let bookTombstoneKey = SyncTombstone.makeKey(
            entityType: .book,
            entityId: resolvedBookUUID.uuidString.lowercased()
        )
        if let bookTombstone = syncState.deletedEntities[bookTombstoneKey],
           bookTombstone.mergedIntoBookId == nil {
            // Book was deleted globally; do not resurrect dangling bookmark.
            return
        }

        let rawBookTombstoneKey = SyncTombstone.makeKey(
            entityType: .book,
            entityId: rawBookUUID.uuidString.lowercased()
        )
        let needsRemappedReEmit = resolvedBookUUID != rawBookUUID
            && syncState.deletedEntities[rawBookTombstoneKey]?.pendingPush == true

        syncState.deletedEntities.removeValue(forKey: tombstoneKey)
        let bookmark = Bookmark(
            id: bookmarkUUID,
            bookID: resolvedBookUUID,
            pageIndex: record.pageIndex,
            excerpt: record.excerpt,
            createdAt: record.createdAt,
            chapterProgressFraction: record.chapterProgressFraction,
            chapterTitle: record.chapterTitle
        )
        if let index = catalog.bookmarks.firstIndex(where: { $0.id == bookmarkUUID }) {
            catalog.bookmarks[index] = bookmark
        } else {
            catalog.bookmarks.append(bookmark)
        }
        syncState.bookmarkTracking[record.id] = EntityLWWTrackingState(
            updatedAt: needsRemappedReEmit ? max(record.updatedAt, now) : record.updatedAt,
            lastChangeId: needsRemappedReEmit ? nil : changeId,
            hasLocalUnsyncedChange: needsRemappedReEmit,
            pendingChangeId: nil
        )
    }

    private static func applyReadingSessionRecord(
        _ record: ReadingSessionSyncRecord,
        sessionUUID: UUID,
        rawBookUUID: UUID,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot
    ) {
        let resolvedBookUUID = resolveMergedBookUUID(rawBookUUID, syncState: syncState)
        let rawBookTombstoneKey = SyncTombstone.makeKey(
            entityType: .book,
            entityId: rawBookUUID.uuidString.lowercased()
        )
        let needsRemappedReEmit = resolvedBookUUID != rawBookUUID
            && syncState.deletedEntities[rawBookTombstoneKey]?.pendingPush == true

        if let index = catalog.readingSessions.firstIndex(where: { $0.id == sessionUUID }) {
            let existing = catalog.readingSessions[index]
            // Preserve immutable timing fields; permit only bookID remapping from canonical book merge.
            if existing.bookID != resolvedBookUUID {
                catalog.readingSessions[index] = ReadingSession(
                    id: existing.id,
                    bookID: resolvedBookUUID,
                    startedAt: existing.startedAt,
                    endedAt: existing.endedAt,
                    activeDurationSeconds: existing.activeDurationSeconds
                )
            }
        } else {
            catalog.readingSessions.append(
                ReadingSession(
                    id: sessionUUID,
                    bookID: resolvedBookUUID,
                    startedAt: record.startedAt,
                    endedAt: record.endedAt,
                    activeDurationSeconds: record.activeDurationSeconds
                )
            )
        }

        syncState.sessionTracking[record.id] = SessionSyncTrackingState(
            hasLocalUnsyncedChange: needsRemappedReEmit,
            pendingChangeId: nil
        )
    }

    private static func applyWebSourceRecord(
        _ record: WebSourceSyncRecord,
        sourceUUID: UUID,
        changeId: String,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot
    ) {
        let tombstoneKey = SyncTombstone.makeKey(entityType: .webSource, entityId: record.id)
        if let existingTombstone = syncState.deletedEntities[tombstoneKey],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTombstone.deletedAt,
               existingChangeId: existingTombstone.changeId
           ) {
            return
        }

        if let existingTracking = syncState.webSourceTracking[record.id],
           !isIncomingNewer(
               incomingDate: record.updatedAt,
               incomingChangeId: changeId,
               existingDate: existingTracking.updatedAt,
               existingChangeId: existingTracking.lastChangeId
           ) {
            return
        }

        if let deletedAt = record.deletedAt {
            syncState.deletedEntities[tombstoneKey] = SyncTombstone(
                entityType: .webSource,
                entityId: record.id,
                deletedAt: deletedAt,
                changeId: changeId,
                mergedIntoBookId: nil,
                pendingPush: false,
                blobRefsRemove: []
            )
            syncState.webSourceTracking.removeValue(forKey: record.id)
            catalog.webSources.removeAll { $0.id == sourceUUID }
            return
        }

        syncState.deletedEntities.removeValue(forKey: tombstoneKey)
        let source = WebSource(
            id: sourceUUID,
            name: record.name,
            baseURLString: record.baseURLString,
            allowedHosts: record.allowedHosts,
            isEnabled: record.isEnabled,
            isBuiltIn: false,
            createdAt: record.createdAt
        )
        if let index = catalog.webSources.firstIndex(where: { $0.id == sourceUUID }) {
            catalog.webSources[index] = source
        } else {
            catalog.webSources.append(source)
        }
        syncState.webSourceTracking[record.id] = EntityLWWTrackingState(
            updatedAt: record.updatedAt,
            lastChangeId: changeId,
            hasLocalUnsyncedChange: false,
            pendingChangeId: nil
        )
    }

    // MARK: - Utilities

    private static func remapChildren(
        fromLoserBookID loserID: UUID,
        toWinnerBookID winnerID: UUID,
        onlyUnsyncedBookmarks: Bool,
        catalog: inout LibraryCatalog,
        syncState: inout SyncStateSnapshot,
        markUnsynced: Bool,
        now: Date
    ) {
        for index in catalog.bookmarks.indices where catalog.bookmarks[index].bookID == loserID {
            let bm = catalog.bookmarks[index]
            let bmKey = bm.id.uuidString.lowercased()
            if onlyUnsyncedBookmarks {
                guard syncState.bookmarkTracking[bmKey]?.hasLocalUnsyncedChange == true else {
                    continue
                }
            }
            catalog.bookmarks[index] = Bookmark(
                id: bm.id,
                bookID: winnerID,
                pageIndex: bm.pageIndex,
                excerpt: bm.excerpt,
                createdAt: bm.createdAt,
                chapterProgressFraction: bm.chapterProgressFraction,
                chapterTitle: bm.chapterTitle
            )
            if markUnsynced {
                syncState.bookmarkTracking[bmKey] = EntityLWWTrackingState(
                    updatedAt: now,
                    lastChangeId: nil,
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }

        for index in catalog.readingSessions.indices where catalog.readingSessions[index].bookID == loserID {
            let session = catalog.readingSessions[index]
            let sessionKey = session.id.uuidString.lowercased()
            catalog.readingSessions[index] = ReadingSession(
                id: session.id,
                bookID: winnerID,
                startedAt: session.startedAt,
                endedAt: session.endedAt,
                activeDurationSeconds: session.activeDurationSeconds
            )
            if markUnsynced {
                syncState.sessionTracking[sessionKey] = SessionSyncTrackingState(
                    hasLocalUnsyncedChange: true,
                    pendingChangeId: nil
                )
            }
        }
    }

    private static func resolveMergedBookUUID(_ bookID: UUID, syncState: SyncStateSnapshot) -> UUID {
        var current = bookID
        var visited = Set<UUID>()
        while visited.insert(current).inserted {
            let key = SyncTombstone.makeKey(entityType: .book, entityId: current.uuidString.lowercased())
            guard let merged = syncState.deletedEntities[key]?.mergedIntoBookId,
                  let nextUUID = UUID(uuidString: merged) else {
                break
            }
            current = nextUUID
        }
        return current
    }

    private static func doesFirstWinCanonicalMerge(
        firstAddedAt: Date,
        firstID: String,
        secondAddedAt: Date,
        secondID: String
    ) -> Bool {
        let firstMs = SyncDateCodec.millisecondsSinceEpoch(firstAddedAt)
        let secondMs = SyncDateCodec.millisecondsSinceEpoch(secondAddedAt)
        if firstMs != secondMs {
            return firstMs < secondMs
        }
        return firstID.lowercased() <= secondID.lowercased()
    }

    private static func isIncomingNewer(
        incomingDate: Date,
        incomingChangeId: String,
        existingDate: Date,
        existingChangeId: String?
    ) -> Bool {
        let incomingMs = SyncDateCodec.millisecondsSinceEpoch(incomingDate)
        let existingMs = SyncDateCodec.millisecondsSinceEpoch(existingDate)
        if incomingMs != existingMs {
            return incomingMs > existingMs
        }
        let existingCid = existingChangeId?.lowercased() ?? ""
        return incomingChangeId.lowercased() > existingCid
    }

    private static func progressDiffers(_ book: Book, _ remote: BookSyncRecord) -> Bool {
        if book.status != remote.status {
            return true
        }
        if book.currentPageIndex != remote.currentPageIndex {
            return true
        }
        if book.currentChapterIndex != remote.currentChapterIndex {
            return true
        }
        return abs(book.chapterProgressFraction - remote.chapterProgressFraction) > 0.0005
    }

    private static func hasNonTrivialProgress(_ book: Book) -> Bool {
        book.currentPageIndex > 0
            || book.currentChapterIndex > 0
            || book.chapterProgressFraction > 0.001
            || book.status != .toRead
    }

    private static func hasNonTrivialProgress(_ record: BookSyncRecord) -> Bool {
        record.currentPageIndex > 0
            || record.currentChapterIndex > 0
            || record.chapterProgressFraction > 0.001
            || record.status != .toRead
    }

    private static func makeProgressSnapshot(
        book: Book,
        deviceId: String,
        deviceName: String,
        updatedAt: Date,
        revision: Int
    ) -> ProgressSnapshot {
        let pct = Int((min(max(book.progressFraction, 0.0), 1.0) * 100.0).rounded())
        return ProgressSnapshot(
            currentPageIndex: book.currentPageIndex,
            currentChapterIndex: book.currentChapterIndex,
            chapterProgressFraction: book.chapterProgressFraction,
            progressPercent: pct,
            status: book.status,
            deviceId: deviceId,
            deviceName: deviceName,
            updatedAt: updatedAt,
            revision: revision
        )
    }

    private static func makeProgressSnapshot(
        record: BookSyncRecord,
        pageCount: Int
    ) -> ProgressSnapshot {
        let tempBook = Book(
            title: record.title,
            sha256: record.sha256,
            fileSizeBytes: record.fileSizeBytes,
            format: record.format,
            pageCount: pageCount,
            currentPageIndex: record.currentPageIndex,
            currentChapterIndex: record.currentChapterIndex,
            chapterProgressFraction: record.chapterProgressFraction,
            status: record.status
        )
        let pct = Int((min(max(tempBook.progressFraction, 0.0), 1.0) * 100.0).rounded())
        return ProgressSnapshot(
            currentPageIndex: record.currentPageIndex,
            currentChapterIndex: record.currentChapterIndex,
            chapterProgressFraction: record.chapterProgressFraction,
            progressPercent: pct,
            status: record.status,
            deviceId: record.progressDeviceId,
            deviceName: record.progressDeviceName,
            updatedAt: record.progressUpdatedAt,
            revision: record.progressRevision
        )
    }

    private static func deduplicatedUUIDs(from strings: [String]) -> [UUID] {
        var seen = Set<UUID>()
        var result: [UUID] = []
        for s in strings {
            if let uuid = UUID(uuidString: s), seen.insert(uuid).inserted {
                result.append(uuid)
            }
        }
        return result
    }

    private static func latestDate(_ lhs: Date?, _ rhs: Date?) -> Date? {
        switch (lhs, rhs) {
        case (nil, nil):
            return nil
        case (let l?, nil):
            return l
        case (nil, let r?):
            return r
        case (let l?, let r?):
            return SyncDateCodec.millisecondsSinceEpoch(l) >= SyncDateCodec.millisecondsSinceEpoch(r) ? l : r
        }
    }

    private static func defaultBookTracking(
        deviceId: String,
        deviceName: String,
        now: Date
    ) -> BookSyncTrackingState {
        BookSyncTrackingState(
            progressRevision: 0,
            progressBaseRevision: 0,
            lastSyncedProgressRevision: 0,
            hasLocalUnsyncedProgress: false,
            progressUpdatedAt: now,
            progressDeviceId: deviceId,
            progressDeviceName: deviceName,
            metadataUpdatedAt: now,
            metadataChangeId: nil,
            isIntentionalDuplicate: false,
            hasLocalUnsyncedMetadata: false,
            blobId: nil,
            thumbnailBlobId: nil,
            pendingChangeId: nil
        )
    }
}
