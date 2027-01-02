import CryptoKit
import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class SyncStore {
    nonisolated static let defaultStateFileName = "sync-state.json"
    static let defaultAutoSyncDebounceSeconds: TimeInterval = 1.2
    static let defaultPeriodicReaderSyncIntervalSeconds: TimeInterval = 60.0
    static let offlineEvictedBookMessage = "Ce livre n'est pas téléchargé sur cet appareil — connecte-toi à internet pour le récupérer."

    private(set) var status: SyncStatus = .disabled
    private(set) var isConfigured: Bool = false
    private(set) var serverUrl: String = ""
    private(set) var lastSyncedAt: Date? = nil
    private(set) var lastErrorMessage: String? = nil
    private(set) var deviceId: String = ""
    private(set) var deviceName: String
    private(set) var isDownloadingBookIDs: Set<UUID> = []
    private(set) var confirmedRemoteBlobBookIDs: Set<UUID> = []

    @ObservationIgnored private let libraryStore: LibraryStore
    @ObservationIgnored private weak var webSourcesStore: WebSourcesStore?
    @ObservationIgnored private let credentialsStore: SyncCredentialsProviding
    @ObservationIgnored private let transport: SyncTransportProtocol
    @ObservationIgnored private let stateFileURL: URL
    @ObservationIgnored private let protection: FileProtectionApplying
    @ObservationIgnored private let nowProvider: () -> Date
    @ObservationIgnored private let allowFastKDFForTesting: Bool
    @ObservationIgnored private let testKDFIterations: Int?

    @ObservationIgnored private var syncState: SyncStateSnapshot = .empty
    @ObservationIgnored private var cachedKeys: SyncDerivedKeys? = nil
    @ObservationIgnored private var cachedKeyFingerprint: String? = nil
    @ObservationIgnored private var isSyncInProgress: Bool = false
    @ObservationIgnored private var needsFollowUpSync: Bool = false
    @ObservationIgnored private var debouncedSyncTask: Task<Void, Never>? = nil
    @ObservationIgnored private var activeSyncTask: Task<Void, Never>? = nil

    internal var currentSyncState: SyncStateSnapshot {
        syncState
    }

    nonisolated static func defaultStateFileURL(fileManager: FileManager = .default) -> URL {
        let base: URL
        if let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            base = appSupport.appendingPathComponent("LiseuseSync", isDirectory: true)
        } else {
            base = fileManager.temporaryDirectory.appendingPathComponent("LiseuseSync", isDirectory: true)
        }
        return base.appendingPathComponent(defaultStateFileName, isDirectory: false)
    }

    init(
        libraryStore: LibraryStore,
        webSourcesStore: WebSourcesStore? = nil,
        credentialsStore: SyncCredentialsProviding = KeychainSyncCredentialsStore(),
        transport: SyncTransportProtocol = SyncHTTPClient(),
        stateFileURL: URL = SyncStore.defaultStateFileURL(),
        protection: FileProtectionApplying = SystemFileProtection(),
        deviceName: String? = nil,
        nowProvider: @escaping () -> Date = { Date() },
        allowFastKDFForTesting: Bool = false,
        testKDFIterations: Int? = nil
    ) {
        self.libraryStore = libraryStore
        self.webSourcesStore = webSourcesStore
        self.credentialsStore = credentialsStore
        self.transport = transport
        self.stateFileURL = stateFileURL
        self.protection = protection
        let resolvedName = (deviceName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? UIDevice.current.name
        self.deviceName = resolvedName.isEmpty ? "iPhone" : resolvedName
        self.nowProvider = nowProvider
        self.allowFastKDFForTesting = allowFastKDFForTesting
        self.testKDFIterations = testKDFIterations

        loadPersistedState()
        loadInitialCredentials()
        installMutationHooks()
    }

    // MARK: - Setup, Pairing & Disconnect

    func setupNewVaultOrConnect(
        serverUrl rawServerUrl: String,
        accessToken rawAccessToken: String,
        syncSecretKey rawSecretKey: String
    ) async throws {
        let normalizedUrl = try SyncServerURLValidator.validateUserInput(rawServerUrl)
        let trimmedToken = SyncCrypto.trimASCIIWhitespace(rawAccessToken)
        let validToken = try SyncServerURLValidator.validateAccessToken(trimmedToken)
        let normalizedSecret = SyncCrypto.normalizeSecretKey(rawSecretKey)
        guard !normalizedSecret.isEmpty else {
            throw SyncCryptoError.invalidSecretKey
        }

        let existingDeviceId = ((try? credentialsStore.loadCredentials()) ?? nil)?.deviceId
            ?? (deviceId.isEmpty ? UUID().uuidString.lowercased() : deviceId)

        let vaultResponse: SyncVaultResponse
        let derivedKeys: SyncDerivedKeys

        if let remoteVault = try await transport.getVault(serverUrl: normalizedUrl, accessToken: validToken) {
            let salt = try validateVaultHeader(remoteVault)
            let keys = try deriveKeys(
                secretKey: rawSecretKey,
                salt: salt,
                iterations: remoteVault.kdf.iterations
            )
            // Wrong-key check: abort cleanly without mutating local state!
            try SyncCrypto.verifySentinel(
                ciphertextBase64: remoteVault.sentinelCiphertextBase64,
                using: keys.sentinelKey
            )
            vaultResponse = remoteVault
            derivedKeys = keys
        } else {
            let vaultId = UUID().uuidString.lowercased()
            let salt = try SyncCrypto.generateRandomBytes(count: SyncCrypto.saltByteCount)
            let iterations = resolvedNewVaultIterations()
            let keys = try deriveKeys(
                secretKey: rawSecretKey,
                salt: salt,
                iterations: iterations
            )
            let sentinelBase64 = try SyncCrypto.sealSentinel(using: keys.sentinelKey)
            let putRequest = SyncVaultPutRequest(
                protocolVersion: SyncCrypto.protocolVersion,
                vaultId: vaultId,
                vaultSaltBase64: salt.base64EncodedString(),
                kdf: SyncKDFParams(
                    algorithm: SyncCrypto.kdfAlgorithm,
                    iterations: iterations,
                    dkLen: SyncCrypto.dkLen
                ),
                sentinelCiphertextBase64: sentinelBase64
            )
            vaultResponse = try await transport.putVault(
                putRequest,
                serverUrl: normalizedUrl,
                accessToken: validToken
            )
            derivedKeys = keys
        }

        let credentials = SyncCredentials(
            serverUrl: normalizedUrl,
            accessToken: validToken,
            syncSecretKey: rawSecretKey,
            deviceId: existingDeviceId,
            vaultId: vaultResponse.vaultId,
            vaultSaltBase64: vaultResponse.vaultSaltBase64,
            kdfIterations: vaultResponse.kdf.iterations
        )
        try credentialsStore.saveCredentials(credentials)
        cacheKeys(derivedKeys, for: credentials)

        isConfigured = true
        serverUrl = normalizedUrl
        deviceId = credentials.deviceId
        lastErrorMessage = nil
        status = .idle

        // Zero-loss migration: seed tracking for all pre-existing local entities.
        if let vault = libraryStore.sharedVault,
           let catalog = try? vault.loadCatalog() {
            SyncMergeEngine.seedTrackingForExistingCatalog(
                catalog,
                syncState: &syncState,
                deviceId: credentials.deviceId,
                deviceName: deviceName,
                now: nowProvider()
            )
            savePersistedState()
            mirrorStateToLibraryStore()
        }

        await syncNow()
    }

    func pairFromURI(_ uriString: String) async throws {
        let bundle = try SyncCrypto.decodePairingURI(uriString)
        try await setupNewVaultOrConnect(
            serverUrl: bundle.serverUrl,
            accessToken: bundle.accessToken,
            syncSecretKey: bundle.syncSecretKey
        )
    }

    func makePairingURI() throws -> String {
        guard let creds = try credentialsStore.loadCredentials() else {
            throw SyncCryptoError.invalidPairingURI("synchronisation non configurée")
        }
        let bundle = SyncPairingBundle(
            v: SyncCrypto.protocolVersion,
            serverUrl: creds.serverUrl,
            accessToken: creds.accessToken,
            syncSecretKey: creds.syncSecretKey
        )
        return try SyncCrypto.encodePairingURI(bundle)
    }

    func loadStoredSecretKey() throws -> String? {
        try credentialsStore.loadCredentials()?.syncSecretKey
    }

    /// Disables sync and removes Keychain credentials while leaving ALL local books & vault intact.
    func disconnect() {
        debouncedSyncTask?.cancel()
        debouncedSyncTask = nil
        activeSyncTask?.cancel()
        activeSyncTask = nil

        try? credentialsStore.deleteCredentials()
        cachedKeys = nil
        cachedKeyFingerprint = nil
        isConfigured = false
        serverUrl = ""
        lastErrorMessage = nil
        status = .disabled
    }

    /// Explicitly wipes the remote VPS vault (`DELETE /v1/vault` with `X-Liseuse-Confirm-Reset: true`),
    /// re-initializes with a fresh salt (and optional new key), and re-uploads the local library.
    func resetRemoteVaultAndResync(newSecretKey: String? = nil) async throws {
        guard let existingCreds = try credentialsStore.loadCredentials() else {
            throw SyncHTTPError.vaultNotInitialized
        }

        let effectiveSecretKey = newSecretKey.flatMap {
            SyncCrypto.normalizeSecretKey($0).isEmpty ? nil : $0
        } ?? existingCreds.syncSecretKey

        _ = try await transport.deleteVault(
            serverUrl: existingCreds.serverUrl,
            accessToken: existingCreds.accessToken
        )

        // Reset sync tracking state while preserving local evictedBookIDs.
        let preservedEvicted = syncState.evictedBookIDs
        syncState = SyncStateSnapshot(evictedBookIDs: preservedEvicted)
        cachedKeys = nil
        cachedKeyFingerprint = nil
        savePersistedState()
        mirrorStateToLibraryStore()

        try await setupNewVaultOrConnect(
            serverUrl: existingCreds.serverUrl,
            accessToken: existingCreds.accessToken,
            syncSecretKey: effectiveSecretKey
        )
    }

    // MARK: - Sync Triggers & Execution

    func triggerAutomaticSync() {
        guard isConfigured else {
            return
        }
        debouncedSyncTask?.cancel()
        debouncedSyncTask = nil
        Task { @MainActor [weak self] in
            await self?.syncNow()
        }
    }

    func scheduleDebouncedSync() {
        guard isConfigured else {
            return
        }
        debouncedSyncTask?.cancel()
        debouncedSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(
                nanoseconds: UInt64(Self.defaultAutoSyncDebounceSeconds * 1_000_000_000)
            )
            guard !Task.isCancelled else {
                return
            }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard isConfigured else {
            return
        }
        if isSyncInProgress {
            needsFollowUpSync = true
            return
        }

        isSyncInProgress = true
        status = .syncing
        defer {
            isSyncInProgress = false
        }

        repeat {
            needsFollowUpSync = false
            do {
                try await performSingleSyncPass()
                let now = nowProvider()
                syncState.lastSyncedAt = now
                lastSyncedAt = now
                lastErrorMessage = nil
                status = .idle
                savePersistedState()
            } catch is CancellationError {
                status = isConfigured ? .idle : .disabled
                return
            } catch {
                let message = Self.localizedSyncError(error)
                lastErrorMessage = message
                status = .error(message)
                VaultLogger.error("Sync pass failed", code: "sync_pass_error")
                break
            }
        } while needsFollowUpSync && isConfigured
    }

    // MARK: - Eviction, On-Demand Download & Global Deletion

    func hasConfirmedRemoteBlob(for bookID: UUID) -> Bool {
        _ = confirmedRemoteBlobBookIDs
        let key = bookID.uuidString.lowercased()
        return syncState.bookTracking[key]?.hasConfirmedRemoteBlob == true
    }

    func canEvictBookLocally(_ bookID: UUID) -> Bool {
        isConfigured
            && !libraryStore.isBookEvicted(bookID)
            && hasConfirmedRemoteBlob(for: bookID)
    }

    @discardableResult
    func evictBookLocally(id: UUID) -> Bool {
        guard canEvictBookLocally(id) else {
            VaultLogger.warning("Refused local eviction for book without confirmed remote blob")
            return false
        }
        libraryStore.evictBookFile(id: id)
        syncState.evictedBookIDs.insert(id)
        savePersistedState()
        mirrorStateToLibraryStore()
        return true
    }

    func deleteBookEverywhere(id: UUID) {
        guard let book = libraryStore.books.first(where: { $0.id == id }) else {
            return
        }
        let bookBookmarks = libraryStore.bookmarks.filter { $0.bookID == id }
        let keys = cachedKeys
        SyncMergeEngine.recordGlobalBookDeletion(
            book: book,
            bookmarks: bookBookmarks,
            keys: keys,
            syncState: &syncState,
            deviceId: deviceId.isEmpty ? UUID().uuidString.lowercased() : deviceId,
            deviceName: deviceName,
            now: nowProvider()
        )
        savePersistedState()
        libraryStore.deleteBookEverywhere(id: id)
        mirrorStateToLibraryStore()
        triggerAutomaticSync()
    }

    func downloadEvictedBookOnDemand(_ book: Book) async throws {
        guard isConfigured,
              let creds = try credentialsStore.loadCredentials(),
              let vault = libraryStore.sharedVault else {
            throw SyncHTTPError.networkUnavailable(Self.offlineEvictedBookMessage)
        }

        isDownloadingBookIDs.insert(book.id)
        defer { isDownloadingBookIDs.remove(book.id) }

        let keys = try await resolveDerivedKeys(for: creds)
        let bookKey = book.id.uuidString.lowercased()
        let blobId: String
        if let tracked = syncState.bookTracking[bookKey]?.blobId,
           SyncHex.isValidLowercaseHex64(tracked) {
            blobId = tracked
        } else {
            blobId = try SyncCrypto.deriveBlobID(
                kind: .book,
                plaintextSHA256Hex: book.sha256,
                blobIdKey: keys.blobIdKey
            )
        }

        let download = try await transport.getBlob(
            blobId: blobId,
            serverUrl: creds.serverUrl,
            accessToken: creds.accessToken
        )
        let aad = try SyncCrypto.blobAAD(blobId: blobId)
        let plaintext = try SyncCrypto.open(download.data, using: keys.blobKey, aad: aad)
        let computedSHA256 = SyncHex.sha256Hex(of: plaintext)
        guard computedSHA256 == book.sha256.lowercased() else {
            throw SyncCryptoError.checksumMismatch
        }

        try vault.restoreEvictedBookFile(bookID: book.id, format: book.format, data: plaintext)
        syncState.evictedBookIDs.remove(book.id)
        syncState.bookTracking[bookKey]?.hasConfirmedRemoteBlob = true
        savePersistedState()
        mirrorStateToLibraryStore()
    }

    // MARK: - Reader "Revenir" & Conflict Resolution Actions

    @discardableResult
    func revertRemoteJump(for bookID: UUID) -> Book? {
        libraryStore.flushPendingReadingStateSaves()
        guard let vault = libraryStore.sharedVault,
              var catalog = try? vault.loadCatalog() else {
            return nil
        }

        guard let updatedBook = SyncMergeEngine.applyRevertRemoteJump(
            bookID: bookID,
            catalog: &catalog,
            syncState: &syncState,
            deviceId: deviceId.isEmpty ? UUID().uuidString.lowercased() : deviceId,
            deviceName: deviceName,
            now: nowProvider()
        ) else {
            return nil
        }

        do {
            try libraryStore.applySyncedCatalogUpdate(
                catalog,
                evictedBookIDs: syncState.evictedBookIDs,
                pendingReverts: syncState.pendingRevertsByUUID(),
                conflicts: syncState.conflictsByUUID()
            )
            savePersistedState()
            triggerAutomaticSync()
            return updatedBook
        } catch {
            VaultLogger.error("Failed to persist reverted remote jump", code: "sync_revert_jump")
            return nil
        }
    }

    func dismissRemoteJumpRevert(for bookID: UUID) {
        let key = bookID.uuidString.lowercased()
        if syncState.pendingRemoteJumpReverts.removeValue(forKey: key) != nil {
            savePersistedState()
            mirrorStateToLibraryStore()
        }
    }

    @discardableResult
    func resolveConflict(for bookID: UUID, chooseRemote: Bool) -> Book? {
        libraryStore.flushPendingReadingStateSaves()
        guard let vault = libraryStore.sharedVault,
              var catalog = try? vault.loadCatalog() else {
            return nil
        }

        guard let updatedBook = SyncMergeEngine.resolveProgressConflict(
            bookID: bookID,
            chooseRemote: chooseRemote,
            catalog: &catalog,
            syncState: &syncState,
            deviceId: deviceId.isEmpty ? UUID().uuidString.lowercased() : deviceId,
            deviceName: deviceName,
            now: nowProvider()
        ) else {
            return nil
        }

        do {
            try libraryStore.applySyncedCatalogUpdate(
                catalog,
                evictedBookIDs: syncState.evictedBookIDs,
                pendingReverts: syncState.pendingRevertsByUUID(),
                conflicts: syncState.conflictsByUUID()
            )
            savePersistedState()
            triggerAutomaticSync()
            return updatedBook
        } catch {
            VaultLogger.error("Failed to persist conflict resolution", code: "sync_resolve_conflict")
            return nil
        }
    }

    // MARK: - Core Sync Pass Implementation

    private func performSingleSyncPass() async throws {
        guard let creds = try credentialsStore.loadCredentials() else {
            isConfigured = false
            status = .disabled
            return
        }
        guard let vault = libraryStore.sharedVault else {
            throw VaultError.ioFailure
        }

        let keys = try await resolveDerivedKeys(for: creds)
        libraryStore.flushPendingReadingStateSaves()

        // 1. Pull ALL remote pages until `hasMore == false` BEFORE pushing.
        var pulledItems: [SyncChangeLogItem] = []
        var cursor = syncState.lastSyncedSeq
        var hasMore = true
        while hasMore {
            let page = try await transport.getChanges(
                since: cursor,
                limit: 200,
                serverUrl: creds.serverUrl,
                accessToken: creds.accessToken
            )
            pulledItems.append(contentsOf: page.changes)
            if let lastPageSeq = page.changes.last?.seq {
                cursor = max(cursor, lastPageSeq)
            } else {
                cursor = max(cursor, page.latestSeq)
            }
            hasMore = page.hasMore && !page.changes.isEmpty
        }

        // 2. Apply pulled changes deterministically.
        // Flush any 0.5s-debounced reading state saves triggered while GET /v1/changes was in flight.
        libraryStore.flushPendingReadingStateSaves()
        let currentCatalog = try vault.loadCatalog()
        let mergeResult = SyncMergeEngine.applyPulledChanges(
            items: pulledItems,
            catalog: currentCatalog,
            syncState: syncState,
            keys: keys,
            localDeviceId: creds.deviceId,
            localDeviceName: deviceName,
            hasLocalBookFile: { bookID, format in
                vault.hasLocalBookFile(bookID: bookID, format: format)
            },
            now: nowProvider()
        )
        syncState = mergeResult.syncState

        // Re-key local files when offline same-sha256 canonical merge chose the remote book UUID.
        for remap in mergeResult.remappedLocalBookFiles {
            if let rawBook = try? vault.loadRawBookPlaintextData(bookID: remap.loserID, format: remap.format) {
                try? vault.restoreEvictedBookFile(bookID: remap.winnerID, format: remap.format, data: rawBook)
            }
            if let rawThumb = (try? vault.loadRawThumbnailData(bookID: remap.loserID)) ?? nil {
                try? vault.saveThumbnail(rawThumb, for: remap.winnerID)
            }
            try? vault.deleteBookPreservingSessions(id: remap.loserID)
        }

        // Remove locally deleted books (preserving ReadingSessions).
        for deletedBookID in mergeResult.booksToDeleteLocally {
            try? vault.deleteBookPreservingSessions(id: deletedBookID)
        }

        // Persist merged catalog & mirror to LibraryStore + WebSourcesStore.
        if !pulledItems.isEmpty || !mergeResult.booksToDeleteLocally.isEmpty || !mergeResult.remappedLocalBookFiles.isEmpty {
            try libraryStore.applySyncedCatalogUpdate(
                mergeResult.catalog,
                evictedBookIDs: syncState.evictedBookIDs,
                pendingReverts: syncState.pendingRevertsByUUID(),
                conflicts: syncState.conflictsByUUID()
            )
            webSourcesStore?.reload()
        } else {
            mirrorStateToLibraryStore()
        }
        savePersistedState()

        // 3. Build pending push batch.
        let catalogForPush = try vault.loadCatalog()
        let pushPlan = try SyncMergeEngine.buildPendingPushBatch(
            catalog: catalogForPush,
            syncState: syncState,
            keys: keys,
            deviceId: creds.deviceId,
            deviceName: deviceName,
            thumbnailSHA256Provider: { bookID in
                guard let data = (try? vault.loadRawThumbnailData(bookID: bookID)) ?? nil, !data.isEmpty else {
                    return nil
                }
                return SyncHex.sha256Hex(of: data)
            },
            hasLocalBookFile: { bookID, format in
                vault.hasLocalBookFile(bookID: bookID, format: format)
            },
            now: nowProvider()
        )
        syncState = pushPlan.updatedSyncState

        // 4. Upload referenced blobs (HEAD -> PUT if 404) & push changes (with 409 missing_blob retry).
        if !pushPlan.uploadItems.isEmpty {
            var blobsByID: [String: SyncRequiredBlobUpload] = [:]
            for req in pushPlan.requiredBlobs {
                blobsByID[req.blobId] = req
                let existing = try await transport.headBlob(
                    blobId: req.blobId,
                    serverUrl: creds.serverUrl,
                    accessToken: creds.accessToken
                )
                if existing == nil {
                    try await uploadBlob(req, vault: vault, keys: keys, creds: creds)
                }
            }

            let chunks = Self.chunkUploadItems(pushPlan.uploadItems, maxChunkSize: 200)
            var allAccepted: [SyncChangeAcceptedItem] = []
            var maxLatestSeq: Int64 = syncState.lastSyncedSeq

            for chunk in chunks {
                let response = try await postChangesWithMissingBlobRetry(
                    items: chunk,
                    blobsByID: blobsByID,
                    catalog: catalogForPush,
                    vault: vault,
                    keys: keys,
                    creds: creds
                )
                allAccepted.append(contentsOf: response.accepted)
                maxLatestSeq = max(maxLatestSeq, response.latestSeq)
            }

            SyncMergeEngine.markPushBatchAccepted(
                plan: pushPlan,
                accepted: allAccepted,
                latestSeq: maxLatestSeq,
                syncState: &syncState
            )
            savePersistedState()
            mirrorStateToLibraryStore()
        }

        // 5. Background auto-download for active non-evicted books missing locally + missing thumbnails.
        let latestCatalog = try vault.loadCatalog()
        for book in latestCatalog.books {
            let bookKey = book.id.uuidString.lowercased()
            let tracking = syncState.bookTracking[bookKey]

            if !syncState.evictedBookIDs.contains(book.id),
               !vault.hasLocalBookFile(bookID: book.id, format: book.format) {
                let blobId: String
                if let trackedBlob = tracking?.blobId, SyncHex.isValidLowercaseHex64(trackedBlob) {
                    blobId = trackedBlob
                } else {
                    blobId = try SyncCrypto.deriveBlobID(
                        kind: .book,
                        plaintextSHA256Hex: book.sha256,
                        blobIdKey: keys.blobIdKey
                    )
                }
                do {
                    isDownloadingBookIDs.insert(book.id)
                    defer { isDownloadingBookIDs.remove(book.id) }
                    let downloaded = try await transport.getBlob(
                        blobId: blobId,
                        serverUrl: creds.serverUrl,
                        accessToken: creds.accessToken
                    )
                    let aad = try SyncCrypto.blobAAD(blobId: blobId)
                    let plaintext = try SyncCrypto.open(downloaded.data, using: keys.blobKey, aad: aad)
                    guard SyncHex.sha256Hex(of: plaintext) == book.sha256.lowercased() else {
                        throw SyncCryptoError.checksumMismatch
                    }
                    try vault.restoreEvictedBookFile(bookID: book.id, format: book.format, data: plaintext)
                } catch {
                    VaultLogger.warning("Background book blob download skipped or failed")
                }
            }

            if book.hasThumbnail,
               let thumbBlobId = tracking?.thumbnailBlobId,
               SyncHex.isValidLowercaseHex64(thumbBlobId),
               ((try? vault.loadRawThumbnailData(bookID: book.id)) ?? nil) == nil {
                if let downloaded = try? await transport.getBlob(
                    blobId: thumbBlobId,
                    serverUrl: creds.serverUrl,
                    accessToken: creds.accessToken
                ),
                   let aad = try? SyncCrypto.blobAAD(blobId: thumbBlobId),
                   let thumbPlaintext = try? SyncCrypto.open(downloaded.data, using: keys.blobKey, aad: aad),
                   !thumbPlaintext.isEmpty {
                    try? vault.saveThumbnail(thumbPlaintext, for: book.id)
                }
            }
        }
    }

    private func postChangesWithMissingBlobRetry(
        items: [SyncChangeUploadItem],
        blobsByID: [String: SyncRequiredBlobUpload],
        catalog: LibraryCatalog,
        vault: EncryptedVault,
        keys: SyncDerivedKeys,
        creds: SyncCredentials
    ) async throws -> SyncChangesPostResponse {
        let request = SyncChangesPostRequest(changes: items)
        do {
            return try await transport.postChanges(
                request,
                serverUrl: creds.serverUrl,
                accessToken: creds.accessToken
            )
        } catch SyncHTTPError.missingBlobs(let missingIds) {
            for missingId in missingIds {
                let normalizedId = missingId.lowercased()
                if let known = blobsByID[normalizedId] {
                    try await uploadBlob(known, vault: vault, keys: keys, creds: creds)
                } else if let resolved = findLocalBlobForMissingID(
                    normalizedId,
                    catalog: catalog,
                    vault: vault,
                    keys: keys
                ) {
                    try await uploadBlob(resolved, vault: vault, keys: keys, creds: creds)
                } else {
                    throw SyncHTTPError.missingBlobs([normalizedId])
                }
            }
            // Retry with exact same `changeId`s per PROTOCOL.md §4.2
            return try await transport.postChanges(
                request,
                serverUrl: creds.serverUrl,
                accessToken: creds.accessToken
            )
        }
    }

    private func uploadBlob(
        _ req: SyncRequiredBlobUpload,
        vault: EncryptedVault,
        keys: SyncDerivedKeys,
        creds: SyncCredentials
    ) async throws {
        let plaintext: Data
        switch req.kind {
        case .book:
            plaintext = try vault.loadRawBookPlaintextData(bookID: req.bookID, format: req.format)
        case .thumbnail:
            guard let thumb = try vault.loadRawThumbnailData(bookID: req.bookID), !thumb.isEmpty else {
                throw VaultError.fileNotFound
            }
            plaintext = thumb
        }

        let aad = try SyncCrypto.blobAAD(blobId: req.blobId)
        let sealed = try SyncCrypto.seal(plaintext, using: keys.blobKey, aad: aad)
        let ciphertextSHA256 = SyncHex.sha256Hex(of: sealed)

        _ = try await transport.putBlob(
            blobId: req.blobId,
            data: sealed,
            ciphertextSHA256: ciphertextSHA256,
            serverUrl: creds.serverUrl,
            accessToken: creds.accessToken
        )
    }

    private func findLocalBlobForMissingID(
        _ blobId: String,
        catalog: LibraryCatalog,
        vault: EncryptedVault,
        keys: SyncDerivedKeys
    ) -> SyncRequiredBlobUpload? {
        for book in catalog.books {
            if let derivedBookBlob = try? SyncCrypto.deriveBlobID(
                kind: .book,
                plaintextSHA256Hex: book.sha256,
                blobIdKey: keys.blobIdKey
            ), derivedBookBlob == blobId,
               vault.hasLocalBookFile(bookID: book.id, format: book.format) {
                return SyncRequiredBlobUpload(bookID: book.id, format: book.format, kind: .book, blobId: blobId)
            }
            if book.hasThumbnail,
               let thumbData = (try? vault.loadRawThumbnailData(bookID: book.id)) ?? nil,
               !thumbData.isEmpty,
               let derivedThumbBlob = try? SyncCrypto.deriveBlobID(
                   kind: .thumbnail,
                   plaintextSHA256Hex: SyncHex.sha256Hex(of: thumbData),
                   blobIdKey: keys.blobIdKey
               ), derivedThumbBlob == blobId {
                return SyncRequiredBlobUpload(bookID: book.id, format: book.format, kind: .thumbnail, blobId: blobId)
            }
        }
        return nil
    }

    // MARK: - Key Derivation & Caching

    private func resolveDerivedKeys(for creds: SyncCredentials) async throws -> SyncDerivedKeys {
        var resolvedCreds = creds
        if resolvedCreds.vaultSaltBase64 == nil || resolvedCreds.kdfIterations == nil {
            guard let remoteVault = try await transport.getVault(
                serverUrl: resolvedCreds.serverUrl,
                accessToken: resolvedCreds.accessToken
            ) else {
                throw SyncHTTPError.vaultNotInitialized
            }
            let salt = try validateVaultHeader(remoteVault)
            let keys = try deriveKeys(
                secretKey: resolvedCreds.syncSecretKey,
                salt: salt,
                iterations: remoteVault.kdf.iterations
            )
            try SyncCrypto.verifySentinel(
                ciphertextBase64: remoteVault.sentinelCiphertextBase64,
                using: keys.sentinelKey
            )
            resolvedCreds.vaultId = remoteVault.vaultId
            resolvedCreds.vaultSaltBase64 = remoteVault.vaultSaltBase64
            resolvedCreds.kdfIterations = remoteVault.kdf.iterations
            try credentialsStore.saveCredentials(resolvedCreds)
            cacheKeys(keys, for: resolvedCreds)
            return keys
        }

        let fp = keyCacheFingerprint(for: resolvedCreds)
        if let cachedKeys, cachedKeyFingerprint == fp {
            return cachedKeys
        }

        guard let saltBase64 = resolvedCreds.vaultSaltBase64,
              let iterations = resolvedCreds.kdfIterations else {
            throw SyncCryptoError.invalidSentinel
        }
        let salt = try SyncBase64.decodeStrictStandard(saltBase64)
        let keys = try deriveKeys(
            secretKey: resolvedCreds.syncSecretKey,
            salt: salt,
            iterations: iterations
        )
        cacheKeys(keys, for: resolvedCreds)
        return keys
    }

    private func validateVaultHeader(_ header: SyncVaultResponse) throws -> Data {
        if allowFastKDFForTesting {
            guard header.protocolVersion == SyncCrypto.protocolVersion,
                  SyncHex.isValidLowercaseUUID(header.vaultId),
                  header.kdf.algorithm == SyncCrypto.kdfAlgorithm,
                  header.kdf.dkLen == SyncCrypto.dkLen,
                  header.kdf.iterations > 0 && header.kdf.iterations <= SyncCrypto.maxIterations else {
                throw SyncCryptoError.invalidIterations(header.kdf.iterations)
            }
            let salt = try SyncBase64.decodeStrictStandard(header.vaultSaltBase64)
            guard salt.count == SyncCrypto.saltByteCount else {
                throw SyncCryptoError.invalidSaltLength(salt.count)
            }
            let sentinel = try SyncBase64.decodeStrictStandard(header.sentinelCiphertextBase64)
            guard sentinel.count >= SyncCrypto.minCombinedAEADBytes else {
                throw SyncCryptoError.invalidCiphertextLength
            }
            return salt
        }
        return try SyncCrypto.validateVaultHeader(header)
    }

    private func deriveKeys(
        secretKey: String,
        salt: Data,
        iterations: Int
    ) throws -> SyncDerivedKeys {
        let masterKey: Data
        if allowFastKDFForTesting {
            masterKey = try SyncCrypto.deriveMasterKeyInternal(
                secretKey: secretKey,
                salt: salt,
                iterations: iterations
            )
        } else {
            masterKey = try SyncCrypto.deriveMasterKey(
                secretKey: secretKey,
                salt: salt,
                iterations: iterations
            )
        }
        return try SyncCrypto.deriveSubkeys(masterKeyData: masterKey, salt: salt)
    }

    private func resolvedNewVaultIterations() -> Int {
        if allowFastKDFForTesting, let testKDFIterations {
            return testKDFIterations
        }
        return SyncCrypto.defaultIterations
    }

    private func cacheKeys(_ keys: SyncDerivedKeys, for creds: SyncCredentials) {
        cachedKeys = keys
        cachedKeyFingerprint = keyCacheFingerprint(for: creds)
    }

    private func keyCacheFingerprint(for creds: SyncCredentials) -> String {
        "\(creds.vaultSaltBase64 ?? "")|\(creds.kdfIterations ?? 0)|\(SyncHex.sha256Hex(of: Data(SyncCrypto.normalizeSecretKey(creds.syncSecretKey).utf8)))"
    }

    // MARK: - Mutation Hooks & Persistence

    private func installMutationHooks() {
        libraryStore.onSyncableMutation = { [weak self] mutation in
            self?.handleLocalMutation(mutation)
        }
        webSourcesStore?.onWebSourceMutation = { [weak self] mutation in
            self?.handleLocalMutation(mutation)
        }
    }

    private func handleLocalMutation(_ mutation: SyncableLocalMutation) {
        let activeDeviceId = deviceId.isEmpty ? UUID().uuidString.lowercased() : deviceId
        let catalog = ((try? libraryStore.sharedVault?.loadCatalog()) ?? nil) ?? LibraryCatalog(
            books: libraryStore.books,
            shelves: libraryStore.shelves,
            bookmarks: libraryStore.bookmarks,
            readingSessions: libraryStore.readingSessions,
            webSources: webSourcesStore?.webSources ?? [],
            readerPreferences: libraryStore.readerPreferences
        )

        SyncMergeEngine.recordLocalMutation(
            mutation,
            catalog: catalog,
            syncState: &syncState,
            deviceId: activeDeviceId,
            deviceName: deviceName,
            now: nowProvider()
        )
        savePersistedState()
        mirrorStateToLibraryStore()

        if isConfigured {
            scheduleDebouncedSync()
        }
    }

    private func loadInitialCredentials() {
        if let creds = (try? credentialsStore.loadCredentials()) ?? nil {
            isConfigured = true
            serverUrl = creds.serverUrl
            deviceId = creds.deviceId
            status = .idle
        } else {
            isConfigured = false
            serverUrl = ""
            deviceId = UUID().uuidString.lowercased()
            status = .disabled
        }
        lastSyncedAt = syncState.lastSyncedAt
    }

    private func loadPersistedState() {
        guard FileManager.default.fileExists(atPath: stateFileURL.path),
              let raw = try? Data(contentsOf: stateFileURL),
              let decoded = try? SyncJSONCoding.makeDecoder().decode(SyncStateSnapshot.self, from: raw) else {
            syncState = .empty
            mirrorStateToLibraryStore()
            return
        }
        syncState = decoded
        lastSyncedAt = decoded.lastSyncedAt
        mirrorStateToLibraryStore()
    }

    private func savePersistedState() {
        let directory = stateFileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try protection.protectDirectory(directory)
            let data = try SyncJSONCoding.makeEncoder().encode(syncState)
            try data.write(to: stateFileURL, options: [.atomic, .completeFileProtection])
            try protection.protectFile(stateFileURL)
        } catch {
            VaultLogger.warning("Failed to persist local sync state snapshot")
        }
    }

    private func mirrorStateToLibraryStore() {
        confirmedRemoteBlobBookIDs = syncState.confirmedRemoteBlobBookIDs()
        libraryStore.evictedBookIDs = syncState.evictedBookIDs
        libraryStore.pendingRemoteJumpReverts = syncState.pendingRevertsByUUID()
        libraryStore.readingConflicts = syncState.conflictsByUUID()
    }

    private static func chunkUploadItems(
        _ items: [SyncChangeUploadItem],
        maxChunkSize: Int
    ) -> [[SyncChangeUploadItem]] {
        guard items.count > maxChunkSize else {
            return [items]
        }
        var chunks: [[SyncChangeUploadItem]] = []
        var index = 0
        while index < items.count {
            let end = min(index + maxChunkSize, items.count)
            chunks.append(Array(items[index..<end]))
            index = end
        }
        return chunks
    }

    private static func localizedSyncError(_ error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }
        return "La synchronisation a échoué. Vérifiez votre connexion et vos paramètres."
    }
}
