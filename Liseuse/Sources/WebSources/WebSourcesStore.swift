import Foundation
import Observation

@MainActor
@Observable
final class WebSourcesStore {
    private enum ValidationError: Error, LocalizedError, Equatable {
        case emptySourceName

        var errorDescription: String? {
            switch self {
            case .emptySourceName:
                return "Saisissez un nom pour ce site autorisé."
            }
        }
    }

    private(set) var webSources: [WebSource] = []
    private(set) var isInternetArchiveEnabled: Bool = true
    var directURLInput: String = ""
    private(set) var isImportingDirectURL: Bool = false
    var searchQuery: String = ""
    var frenchOnlySearch: Bool = true
    private(set) var isSearching: Bool = false
    private(set) var searchResults: [WebBookSearchResult] = []
    private(set) var resolvedOptionsByResultID: [String: [WebBookDownloadOption]] = [:]
    private(set) var activeDownloadID: String? = nil
    var lastImportedBook: Book? = nil
    var statusMessage: String? = nil
    var errorMessage: String? = nil
    var settingsErrorMessage: String? = nil
    var browserErrorMessage: String? = nil
    var isWebSourceEditorPresented: Bool = false
    private(set) var isKeyMismatch: Bool = false

    @ObservationIgnored private var vault: EncryptedVault?
    private let vaultFactory: () throws -> EncryptedVault
    private let beforeCatalogAccess: (@MainActor () -> Void)?
    private let sharedVaultProvider: (@MainActor () -> EncryptedVault?)?
    private let downloader: SecureBookDownloader
    private let connector: any WebSourceConnector
    private let importBookHandler: @MainActor (_ data: Data, _ fileExtension: String?, _ suggestedTitle: String?) -> Book?
    private let importFailureMessageProvider: (@MainActor () -> String?)?
    @ObservationIgnored var onOpenImportedBook: (@MainActor (Book) -> Void)?
    @ObservationIgnored var onWebSourceMutation: (@MainActor (SyncableLocalMutation) -> Void)? = nil

    internal var currentVault: EncryptedVault? {
        vault
    }

    convenience init(
        libraryStore: LibraryStore,
        vaultFactory: (() throws -> EncryptedVault)? = nil,
        downloader: SecureBookDownloader = SecureBookDownloader(),
        connector: any WebSourceConnector = InternetArchiveConnector(),
        loadImmediately: Bool = false,
        onOpenImportedBook: (@MainActor (Book) -> Void)? = nil
    ) {
        let resolvedVaultFactory: () throws -> EncryptedVault = vaultFactory ?? { try EncryptedVault() }
        let resolvedSharedVaultProvider: (@MainActor () -> EncryptedVault?)?
        if vaultFactory == nil {
            resolvedSharedVaultProvider = { @MainActor [weak libraryStore] in
                libraryStore?.sharedVault
            }
        } else {
            resolvedSharedVaultProvider = nil
        }

        self.init(
            vaultFactory: resolvedVaultFactory,
            downloader: downloader,
            connector: connector,
            loadImmediately: loadImmediately,
            importBookHandler: { data, fileExtension, suggestedTitle in
                libraryStore.cancelPendingDuplicate()
                libraryStore.errorMessage = nil
                return libraryStore.importData(
                    data,
                    fileExtension: fileExtension,
                    suggestedTitle: suggestedTitle,
                    allowDuplicate: false
                )
            },
            importFailureMessageProvider: {
                let message: String
                if let duplicate = libraryStore.pendingDuplicate {
                    message = "« \(duplicate.existingBook.title) » est déjà présent dans votre bibliothèque."
                } else if let libraryError = libraryStore.errorMessage, !libraryError.isEmpty {
                    message = libraryError
                } else {
                    message = VaultError.ioFailure.localizedDescription
                }
                libraryStore.cancelPendingDuplicate()
                libraryStore.errorMessage = nil
                return message
            },
            onOpenImportedBook: onOpenImportedBook,
            beforeCatalogAccess: { @MainActor [weak libraryStore] in
                libraryStore?.flushPendingReadingStateSaves()
            },
            sharedVaultProvider: resolvedSharedVaultProvider
        )
    }

    init(
        vaultFactory: @escaping () throws -> EncryptedVault = { try EncryptedVault() },
        downloader: SecureBookDownloader = SecureBookDownloader(),
        connector: any WebSourceConnector = InternetArchiveConnector(),
        loadImmediately: Bool = false,
        importBookHandler: @escaping @MainActor (_ data: Data, _ fileExtension: String?, _ suggestedTitle: String?) -> Book?,
        importFailureMessageProvider: (@MainActor () -> String?)? = nil,
        onOpenImportedBook: (@MainActor (Book) -> Void)? = nil,
        beforeCatalogAccess: (@MainActor () -> Void)? = nil,
        sharedVaultProvider: (@MainActor () -> EncryptedVault?)? = nil
    ) {
        self.vaultFactory = vaultFactory
        self.beforeCatalogAccess = beforeCatalogAccess
        self.sharedVaultProvider = sharedVaultProvider
        self.downloader = downloader
        self.connector = connector
        self.importBookHandler = importBookHandler
        self.importFailureMessageProvider = importFailureMessageProvider
        self.onOpenImportedBook = onOpenImportedBook
        if loadImmediately {
            reload()
        }
    }

    // MARK: - Computed Properties

    var enabledWebSources: [WebSource] {
        webSources.filter(\.isEnabled)
    }

    // MARK: - Catalog Persistence

    func reload() {
        reloadCatalog(forSettings: false)
    }

    private func reloadCatalog(forSettings: Bool) {
        guard let activeVault = ensureVault(forSettings: forSettings) else {
            return
        }

        do {
            let catalog = try activeVault.loadCatalog()
            webSources = catalog.webSources.sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            isInternetArchiveEnabled = catalog.readerPreferences.isInternetArchiveEnabled
            isKeyMismatch = false
        } catch VaultError.keyMismatch {
            vault = nil
            isKeyMismatch = true
            recordError(VaultError.keyMismatch.localizedDescription, forSettings: forSettings)
            VaultLogger.warning("Key mismatch encountered while loading web sources catalog")
        } catch {
            recordError(Self.localizedMessage(for: error), forSettings: forSettings)
            VaultLogger.error("Failed to reload web sources catalog", code: "web_sources_reload")
        }
    }

    // MARK: - Direct HTTPS Import

    func importDirectURL() async {
        guard !isImportingDirectURL else {
            return
        }

        errorMessage = nil
        statusMessage = nil

        let validatedURL: URL
        do {
            validatedURL = try URLSecurityValidator.validateHTTPSURL(
                directURLInput,
                allowedHosts: nil
            )
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.warning("Rejected invalid direct URL before download")
            return
        }

        isImportingDirectURL = true
        defer {
            isImportingDirectURL = false
        }

        do {
            let payload = try await downloader.downloadBook(
                from: validatedURL,
                allowedHosts: nil
            )
            if let imported = importDownloadedPayload(payload) {
                directURLInput = ""
                lastImportedBook = imported
                statusMessage = "Livre ajouté à votre bibliothèque"
                errorMessage = nil
                VaultLogger.info("Imported book from direct HTTPS URL")
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            statusMessage = nil
            VaultLogger.error("Direct HTTPS book import failed", code: "direct_url_import")
        }
    }

    // MARK: - Domain-Restricted Download & Import

    @discardableResult
    func downloadAndImport(
        from url: URL,
        allowedHosts: [String],
        suggestedTitle: String? = nil,
        trackingID: String? = nil,
        isolateBrowserFeedback: Bool = false
    ) async -> Book? {
        let effectiveTrackingID = trackingID ?? url.absoluteString
        if isolateBrowserFeedback {
            browserErrorMessage = nil
        } else {
            errorMessage = nil
            statusMessage = nil
        }
        activeDownloadID = effectiveTrackingID
        defer {
            if activeDownloadID == effectiveTrackingID {
                activeDownloadID = nil
            }
        }

        do {
            let payload = try await downloader.downloadBook(
                from: url,
                allowedHosts: allowedHosts,
                suggestedTitle: suggestedTitle
            )
            guard let imported = importDownloadedPayload(
                payload,
                isolateBrowserFeedback: isolateBrowserFeedback
            ) else {
                return nil
            }
            lastImportedBook = imported
            if isolateBrowserFeedback {
                browserErrorMessage = nil
            } else {
                statusMessage = "Livre ajouté à votre bibliothèque"
                errorMessage = nil
            }
            VaultLogger.info("Imported book from authorized web source")
            return imported
        } catch is CancellationError {
            return nil
        } catch {
            let localized = Self.localizedMessage(for: error)
            if isolateBrowserFeedback {
                browserErrorMessage = localized
            } else {
                errorMessage = localized
                statusMessage = nil
            }
            VaultLogger.error("Authorized web source download failed", code: "web_source_download")
            return nil
        }
    }

    // MARK: - Internet Archive Search & Download

    func searchInternetArchive() async {
        guard isInternetArchiveEnabled else {
            searchResults = []
            resolvedOptionsByResultID = [:]
            return
        }

        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            errorMessage = WebSourceError.emptySearchQuery.localizedDescription
            statusMessage = nil
            return
        }

        errorMessage = nil
        statusMessage = nil
        isSearching = true
        resolvedOptionsByResultID = [:]
        defer {
            isSearching = false
        }

        do {
            let results = try await connector.search(
                query: trimmedQuery,
                frenchOnly: frenchOnlySearch
            )
            searchResults = results
            for result in results where !result.downloadOptions.isEmpty {
                resolvedOptionsByResultID[result.id] = result.downloadOptions
            }
            VaultLogger.info("Completed public catalog search")
        } catch is CancellationError {
            return
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Public catalog search failed", code: "catalog_search")
        }
    }

    @discardableResult
    func downloadInternetArchiveBook(
        _ result: WebBookSearchResult,
        preferredFormat: BookFormat? = nil
    ) async -> Book? {
        guard isInternetArchiveEnabled else {
            return nil
        }

        errorMessage = nil
        statusMessage = nil
        activeDownloadID = result.id
        defer {
            if activeDownloadID == result.id {
                activeDownloadID = nil
            }
        }

        let options: [WebBookDownloadOption]
        if let cached = resolvedOptionsByResultID[result.id] {
            options = cached
        } else if !result.downloadOptions.isEmpty {
            resolvedOptionsByResultID[result.id] = result.downloadOptions
            options = result.downloadOptions
        } else {
            do {
                let fetched = try await connector.resolveDownloadOptions(for: result)
                resolvedOptionsByResultID[result.id] = fetched
                options = fetched
            } catch is CancellationError {
                return nil
            } catch {
                errorMessage = Self.localizedMessage(for: error)
                VaultLogger.error("Failed to resolve catalog download options", code: "resolve_options")
                return nil
            }
        }

        guard let selectedOption = Self.selectDownloadOption(
            from: options,
            preferredFormat: preferredFormat
        ) else {
            errorMessage = WebSourceError.noDownloadableFormat.localizedDescription
            statusMessage = nil
            return nil
        }

        return await downloadAndImport(
            from: selectedOption.url,
            allowedHosts: connector.allowedHosts,
            suggestedTitle: result.title,
            trackingID: result.id
        )
    }

    func setInternetArchiveEnabled(_ enabled: Bool) {
        guard let activeVault = ensureVault(forSettings: true) else {
            return
        }

        do {
            try activeVault.setInternetArchiveEnabled(enabled)
            isInternetArchiveEnabled = enabled
            if !enabled {
                searchResults = []
                resolvedOptionsByResultID = [:]
            }
            settingsErrorMessage = nil
            VaultLogger.info("Updated Internet Archive built-in source preference")
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to persist Internet Archive preference", code: "ia_toggle")
        }
    }

    // MARK: - Authorized Web Sources CRUD

    @discardableResult
    func addWebSource(
        name: String,
        baseURLString: String,
        allowedHostsInput: String
    ) -> Bool {
        let validated: ValidatedWebSourceInput
        do {
            validated = try Self.validateWebSourceInput(
                name: name,
                baseURLString: baseURLString,
                allowedHostsInput: allowedHostsInput
            )
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            return false
        }

        guard let activeVault = ensureVault(forSettings: true) else {
            return false
        }

        let source = WebSource(
            name: validated.name,
            baseURLString: validated.baseURLString,
            allowedHosts: validated.allowedHosts,
            isEnabled: true,
            isBuiltIn: false
        )

        do {
            _ = try activeVault.addWebSource(source)
            settingsErrorMessage = nil
            reloadCatalog(forSettings: true)
            onWebSourceMutation?(.webSourceChanged(sourceID: source.id))
            VaultLogger.info("Added authorized web source to encrypted catalog")
            return true
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to save new authorized web source", code: "add_web_source")
            return false
        }
    }

    @discardableResult
    func updateWebSource(
        id: UUID,
        name: String,
        baseURLString: String,
        allowedHostsInput: String,
        isEnabled: Bool
    ) -> Bool {
        guard let existing = webSources.first(where: { $0.id == id }) else {
            settingsErrorMessage = VaultError.fileNotFound.localizedDescription
            return false
        }

        let validated: ValidatedWebSourceInput
        do {
            validated = try Self.validateWebSourceInput(
                name: name,
                baseURLString: baseURLString,
                allowedHostsInput: allowedHostsInput
            )
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            return false
        }

        guard let activeVault = ensureVault(forSettings: true) else {
            return false
        }

        let updated = WebSource(
            id: existing.id,
            name: validated.name,
            baseURLString: validated.baseURLString,
            allowedHosts: validated.allowedHosts,
            isEnabled: isEnabled,
            isBuiltIn: existing.isBuiltIn,
            createdAt: existing.createdAt
        )

        do {
            _ = try activeVault.updateWebSource(updated)
            settingsErrorMessage = nil
            reloadCatalog(forSettings: true)
            onWebSourceMutation?(.webSourceChanged(sourceID: updated.id))
            VaultLogger.info("Updated authorized web source in encrypted catalog")
            return true
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to update authorized web source", code: "update_web_source")
            return false
        }
    }

    func deleteWebSource(id: UUID) {
        guard let activeVault = ensureVault(forSettings: true) else {
            return
        }
        let existingSource = webSources.first { $0.id == id }

        do {
            try activeVault.deleteWebSource(id: id)
            settingsErrorMessage = nil
            reloadCatalog(forSettings: true)
            if let existingSource {
                onWebSourceMutation?(.webSourceDeleted(source: existingSource))
            }
            VaultLogger.info("Deleted authorized web source from encrypted catalog")
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete authorized web source", code: "delete_web_source")
        }
    }

    // MARK: - Recommended French Presets

    func isPresetAdded(_ preset: RecommendedWebSourcePreset) -> Bool {
        let normalizedPresetURL = Self.normalizedComparisonURL(preset.baseURLString)
        let normalizedPresetName = preset.name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        return webSources.contains { source in
            let normalizedSourceName = source.name
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if normalizedSourceName == normalizedPresetName {
                return true
            }
            let normalizedSourceURL = Self.normalizedComparisonURL(source.baseURLString)
            return !normalizedPresetURL.isEmpty && normalizedSourceURL == normalizedPresetURL
        }
    }

    func addRecommendedPreset(_ preset: RecommendedWebSourcePreset) {
        guard !isPresetAdded(preset) else {
            return
        }
        guard let activeVault = ensureVault(forSettings: true) else {
            return
        }

        let source = preset.makeWebSource()
        do {
            _ = try activeVault.addWebSource(source)
            settingsErrorMessage = nil
            reloadCatalog(forSettings: true)
            onWebSourceMutation?(.webSourceChanged(sourceID: source.id))
            VaultLogger.info("Added recommended public-domain source preset")
        } catch {
            settingsErrorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to add recommended source preset", code: "add_preset")
        }
    }

    // MARK: - Navigation Callback

    func openImportedBook(_ book: Book) {
        onOpenImportedBook?(book)
    }

    // MARK: - Private Helpers

    private struct ValidatedWebSourceInput {
        let name: String
        let baseURLString: String
        let allowedHosts: [String]
    }

    private func ensureVault(forSettings: Bool = false) -> EncryptedVault? {
        beforeCatalogAccess?()

        if let sharedVaultProvider {
            if let sharedVault = sharedVaultProvider() {
                vault = sharedVault
                isKeyMismatch = false
                return sharedVault
            }
            vault = nil
        } else if let vault {
            return vault
        }

        do {
            let initialized = try vaultFactory()
            vault = initialized
            isKeyMismatch = false
            return initialized
        } catch VaultError.keyMismatch {
            vault = nil
            isKeyMismatch = true
            recordError(VaultError.keyMismatch.localizedDescription, forSettings: forSettings)
            VaultLogger.warning("Vault key mismatch detected in WebSourcesStore")
            return nil
        } catch {
            vault = nil
            isKeyMismatch = false
            recordError(Self.localizedMessage(for: error), forSettings: forSettings)
            VaultLogger.error("Failed to initialize vault in WebSourcesStore", code: "web_sources_vault_init")
            return nil
        }
    }

    private func recordError(_ message: String, forSettings: Bool) {
        if forSettings {
            settingsErrorMessage = message
        } else {
            errorMessage = message
        }
    }

    private func importDownloadedPayload(
        _ payload: DownloadedBookPayload,
        isolateBrowserFeedback: Bool = false
    ) -> Book? {
        if let book = importBookHandler(
            payload.data,
            payload.fileExtension,
            payload.suggestedTitle
        ) {
            return book
        }

        let failureMessage = importFailureMessageProvider?() ?? VaultError.ioFailure.localizedDescription
        if isolateBrowserFeedback {
            browserErrorMessage = failureMessage
        } else {
            errorMessage = failureMessage
            statusMessage = nil
        }
        return nil
    }

    private static func selectDownloadOption(
        from options: [WebBookDownloadOption],
        preferredFormat: BookFormat?
    ) -> WebBookDownloadOption? {
        guard !options.isEmpty else {
            return nil
        }

        if let preferredFormat,
           let matching = options.first(where: { $0.format == preferredFormat }) {
            return matching
        }

        if let epub = options.first(where: { $0.format == .epub }) {
            return epub
        }

        if let pdf = options.first(where: { $0.format == .pdf }) {
            return pdf
        }

        return options.first
    }

    private static func validateWebSourceInput(
        name: String,
        baseURLString: String,
        allowedHostsInput: String
    ) throws -> ValidatedWebSourceInput {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw ValidationError.emptySourceName
        }

        let validatedBaseURL = try URLSecurityValidator.validateHTTPSURL(
            baseURLString,
            allowedHosts: nil
        )

        guard let rawBaseHost = validatedBaseURL.host, !rawBaseHost.isEmpty else {
            throw WebSourceError.invalidURL
        }
        let normalizedBaseHost = URLSecurityValidator.normalizeHost(rawBaseHost)
        guard !normalizedBaseHost.isEmpty,
              !URLSecurityValidator.isLocalOrPrivateHost(normalizedBaseHost) else {
            throw WebSourceError.localOrPrivateHost
        }

        var parsedHosts = URLSecurityValidator.parseAllowedHostsInput(allowedHostsInput)
        for host in parsedHosts {
            if URLSecurityValidator.isLocalOrPrivateHost(host) {
                throw WebSourceError.localOrPrivateHost
            }
        }

        if parsedHosts.isEmpty {
            parsedHosts = [normalizedBaseHost]
        } else if !URLSecurityValidator.hostMatchesAllowedHosts(
            normalizedBaseHost,
            allowedHosts: parsedHosts
        ) {
            parsedHosts.insert(normalizedBaseHost, at: 0)
        }

        return ValidatedWebSourceInput(
            name: trimmedName,
            baseURLString: validatedBaseURL.absoluteString,
            allowedHosts: parsedHosts
        )
    }

    private static func normalizedComparisonURL(_ rawURLString: String) -> String {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host else {
            return trimmed.lowercased()
        }

        components.scheme = scheme
        components.host = URLSecurityValidator.normalizeHost(host)
        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path
        return (components.url?.absoluteString ?? trimmed).lowercased()
    }

    private static func localizedMessage(for error: Error) -> String {
        if let webError = error as? WebSourceError,
           let description = webError.errorDescription,
           !description.isEmpty {
            return description
        }
        if let vaultError = error as? VaultError,
           let description = vaultError.errorDescription,
           !description.isEmpty {
            return description
        }
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription,
           !description.isEmpty {
            return description
        }
        return WebSourceError.networkFailure.localizedDescription
    }
}
