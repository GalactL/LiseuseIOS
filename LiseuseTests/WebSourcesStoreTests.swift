import Foundation
import XCTest
@testable import Liseuse

private final class SpySecureHTTPFetcher: SecureHTTPFetching, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, [String]?, Int64) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var _callCount: Int = 0
    private var _lastAllowedHosts: [String]?
    private var handler: Handler

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _callCount
    }

    var lastAllowedHosts: [String]? {
        lock.lock()
        defer { lock.unlock() }
        return _lastAllowedHosts
    }

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func setHandler(_ newHandler: @escaping Handler) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    func fetch(
        request: URLRequest,
        allowedHosts: [String]?,
        maxBytes: Int64
    ) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        _callCount += 1
        _lastAllowedHosts = allowedHosts
        let currentHandler = handler
        lock.unlock()
        return try await currentHandler(request, allowedHosts, maxBytes)
    }
}

private final class MockWebSourceConnector: WebSourceConnector, @unchecked Sendable {
    typealias SearchHandler = @Sendable (String, Bool) async throws -> [WebBookSearchResult]
    typealias ResolveHandler = @Sendable (WebBookSearchResult) async throws -> [WebBookDownloadOption]

    let id: String
    let name: String
    let allowedHosts: [String]

    private let lock = NSLock()
    private var _searchCalls: [(query: String, frenchOnly: Bool)] = []
    private var _resolveCallIDs: [String] = []
    private let searchHandler: SearchHandler
    private let resolveHandler: ResolveHandler

    var searchCalls: [(query: String, frenchOnly: Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return _searchCalls
    }

    var resolveCallIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _resolveCallIDs
    }

    init(
        id: String = InternetArchiveConnector.connectorID,
        name: String = "Internet Archive",
        allowedHosts: [String] = ["archive.org"],
        searchHandler: @escaping SearchHandler = { _, _ in [] },
        resolveHandler: @escaping ResolveHandler = { _ in [] }
    ) {
        self.id = id
        self.name = name
        self.allowedHosts = allowedHosts
        self.searchHandler = searchHandler
        self.resolveHandler = resolveHandler
    }

    func search(query: String, frenchOnly: Bool) async throws -> [WebBookSearchResult] {
        lock.lock()
        _searchCalls.append((query: query, frenchOnly: frenchOnly))
        lock.unlock()
        return try await searchHandler(query, frenchOnly)
    }

    func resolveDownloadOptions(for result: WebBookSearchResult) async throws -> [WebBookDownloadOption] {
        lock.lock()
        _resolveCallIDs.append(result.id)
        lock.unlock()
        return try await resolveHandler(result)
    }
}

final class WebSourcesStoreTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!
    private var inboxDirectory: URL!
    private var tmpDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let fileManager = FileManager.default
        tempRootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("liseuse-web-sources-store-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        inboxDirectory = tempRootDirectory.appendingPathComponent("Inbox", isDirectory: true)
        tmpDirectory = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)

        try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: tmpDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        vaultDirectory = nil
        inboxDirectory = nil
        tmpDirectory = nil
        try super.tearDownWithError()
    }

    private static func makeHTTPResponse(
        url: URL,
        statusCode: Int = 200,
        headers: [String: String]? = nil
    ) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    @MainActor
    private func makeLibraryStore(keyStore: InMemoryVaultKeyStore) -> LibraryStore {
        let vaultDir = vaultDirectory!
        let inboxDir = inboxDirectory!
        let tempDir = tmpDirectory!
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            },
            inboxDirectoryProvider: { inboxDir },
            temporaryDirectoryProvider: { tempDir }
        )
    }

    @MainActor
    private func makeWebSourcesStore(
        libraryStore: LibraryStore,
        keyStore: InMemoryVaultKeyStore,
        downloader: SecureBookDownloader,
        connector: any WebSourceConnector = MockWebSourceConnector(),
        loadImmediately: Bool = true,
        onOpenImportedBook: (@MainActor (Book) -> Void)? = nil
    ) -> WebSourcesStore {
        let vaultDir = vaultDirectory!
        return WebSourcesStore(
            libraryStore: libraryStore,
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            downloader: downloader,
            connector: connector,
            loadImmediately: loadImmediately,
            onOpenImportedBook: onOpenImportedBook
        )
    }

    // MARK: - 1. Zero Automatic Background Network Calls & Deferred Vault Init

    @MainActor
    func testInitWithLoadImmediatelyFalsePerformsZeroVaultOrNetworkIO() {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)
        let vaultDir = vaultDirectory!
        var vaultFactoryCallCount = 0

        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            XCTFail("Network fetch must never run automatically on init or reload")
            throw WebSourceError.networkFailure
        }
        let connector = MockWebSourceConnector(
            searchHandler: { _, _ in
                XCTFail("Search must never run automatically on init or reload")
                return []
            },
            resolveHandler: { _ in
                XCTFail("Resolve must never run automatically on init or reload")
                return []
            }
        )

        let store = WebSourcesStore(
            libraryStore: libraryStore,
            vaultFactory: {
                vaultFactoryCallCount += 1
                return try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            downloader: SecureBookDownloader(fetcher: fetcher),
            connector: connector
        )

        XCTAssertEqual(vaultFactoryCallCount, 0)
        XCTAssertEqual(fetcher.callCount, 0)
        XCTAssertTrue(connector.searchCalls.isEmpty)
        XCTAssertTrue(connector.resolveCallIDs.isEmpty)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertNil(store.browserErrorMessage)

        store.reload()

        XCTAssertEqual(vaultFactoryCallCount, 1)
        XCTAssertEqual(fetcher.callCount, 0)
        XCTAssertTrue(connector.searchCalls.isEmpty)
        XCTAssertTrue(connector.resolveCallIDs.isEmpty)
        XCTAssertFalse(store.isKeyMismatch)
        XCTAssertNil(store.errorMessage)
    }

    @MainActor
    func testInitAndReloadPerformZeroAutomaticNetworkCalls() {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)
        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            XCTFail("Network fetch must never run automatically on init or reload")
            throw WebSourceError.networkFailure
        }
        let connector = MockWebSourceConnector(
            searchHandler: { _, _ in
                XCTFail("Search must never run automatically on init or reload")
                return []
            },
            resolveHandler: { _ in
                XCTFail("Resolve must never run automatically on init or reload")
                return []
            }
        )

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher),
            connector: connector
        )
        store.reload()

        XCTAssertEqual(fetcher.callCount, 0)
        XCTAssertTrue(connector.searchCalls.isEmpty)
        XCTAssertTrue(connector.resolveCallIDs.isEmpty)
        XCTAssertTrue(store.isInternetArchiveEnabled)
        XCTAssertTrue(store.webSources.isEmpty)
        XCTAssertFalse(store.isKeyMismatch)
        XCTAssertNil(store.errorMessage)
    }

    // MARK: - 2. Direct HTTPS Import (Valid PDF, Valid EPUB, Duplicate Handling)

    @MainActor
    func testDirectHTTPSImportValidPDFAndEPUBImportsIntoEncryptedVault() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)

        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 3,
            title: "Candide",
            author: "Voltaire"
        )
        let epubData = EPUBTestFixture.makeEPUB(
            title: "Germinal",
            author: "Émile Zola",
            chapterCount: 2
        )

        let pdfURL = URL(string: "https://bibliotheque.example.org/books/candide.pdf")!
        let epubURL = URL(string: "https://bibliotheque.example.org/books/germinal.epub")!

        let fetcher = SpySecureHTTPFetcher { request, _, _ in
            guard let url = request.url else {
                throw WebSourceError.invalidURL
            }
            if url == pdfURL {
                return (pdfData, Self.makeHTTPResponse(url: url))
            }
            if url == epubURL {
                return (epubData, Self.makeHTTPResponse(url: url))
            }
            throw WebSourceError.invalidServerResponse(statusCode: 404)
        }

        @MainActor
        final class OpenedBookCollector {
            var books: [Book] = []
        }

        let collector = OpenedBookCollector()
        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher),
            onOpenImportedBook: { book in
                collector.books.append(book)
            }
        )

        // Import valid PDF
        store.directURLInput = pdfURL.absoluteString
        await store.importDirectURL()

        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.directURLInput, "")
        XCTAssertEqual(store.statusMessage, "Livre ajouté à votre bibliothèque")
        let importedPDF = try XCTUnwrap(store.lastImportedBook)
        XCTAssertEqual(importedPDF.format, .pdf)
        XCTAssertEqual(importedPDF.title, "Candide")
        XCTAssertEqual(libraryStore.books.count, 1)

        // Import valid DRM-free EPUB
        store.directURLInput = epubURL.absoluteString
        await store.importDirectURL()

        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.directURLInput, "")
        XCTAssertEqual(store.statusMessage, "Livre ajouté à votre bibliothèque")
        let importedEPUB = try XCTUnwrap(store.lastImportedBook)
        XCTAssertEqual(importedEPUB.format, .epub)
        XCTAssertEqual(importedEPUB.title, "Germinal")
        XCTAssertEqual(libraryStore.books.count, 2)

        // Verify encrypted blobs exist in vault on disk
        let fileManager = FileManager.default
        XCTAssertTrue(
            fileManager.fileExists(
                atPath: vaultDirectory.appendingPathComponent("pdfs/\(importedPDF.id.uuidString).enc").path
            )
        )
        XCTAssertTrue(
            fileManager.fileExists(
                atPath: vaultDirectory.appendingPathComponent("epubs/\(importedEPUB.id.uuidString).enc").path
            )
        )

        // Open callback wiring
        store.openImportedBook(importedEPUB)
        XCTAssertEqual(collector.books.map(\.id), [importedEPUB.id])

        // Re-importing the exact same PDF surfaces duplicate cleanly without silent loss
        store.directURLInput = pdfURL.absoluteString
        await store.importDirectURL()
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(store.errorMessage?.contains("déjà présent") == true)
        XCTAssertEqual(libraryStore.books.count, 2)
    }

    // MARK: - 3. Direct Import Security & Payload Rejections

    @MainActor
    func testDirectImportRejectsUnsafeURLsAndInvalidPayloadsWithoutWritingToVault() async {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)

        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            XCTFail("Unsafe URLs must be rejected before any network call")
            throw WebSourceError.networkFailure
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        // 1. Unsafe URLs rejected pre-flight with 0 network calls
        let unsafeURLs: [(String, WebSourceError)] = [
            ("http://example.org/book.pdf", .nonHTTPSURL),
            ("https://localhost/book.pdf", .localOrPrivateHost),
            ("https://127.0.0.1/book.pdf", .localOrPrivateHost),
            ("https://192.168.1.42/book.epub", .localOrPrivateHost),
            ("https://user:secret@example.org/book.pdf", .credentialsInURL)
        ]

        for (rawURL, expectedError) in unsafeURLs {
            store.directURLInput = rawURL
            await store.importDirectURL()
            XCTAssertEqual(store.errorMessage, expectedError.localizedDescription, "Unexpected error for \(rawURL)")
            XCTAssertNil(store.settingsErrorMessage)
            XCTAssertNil(store.lastImportedBook)
            XCTAssertTrue(libraryStore.books.isEmpty)
        }
        XCTAssertEqual(fetcher.callCount, 0)

        // 2. HTML response masquerading as PDF
        let validURL = URL(string: "https://example.org/downloads/book.pdf")!
        fetcher.setHandler { _, _, _ in
            (Data("<html><body>Not a book</body></html>".utf8), Self.makeHTTPResponse(url: validURL))
        }
        store.directURLInput = validURL.absoluteString
        await store.importDirectURL()
        XCTAssertEqual(store.errorMessage, WebSourceError.unsupportedDownloadFormat.localizedDescription)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertTrue(libraryStore.books.isEmpty)

        // 3. DRM-protected EPUB (uses default maxBytes so size cap never masks DRM rejection)
        let drmEPUB = EPUBTestFixture.makeEPUB(
            title: "Protégé",
            extraEntries: [
                EPUBTestFixture.ArchiveEntrySpec(
                    path: "META-INF/rights.xml",
                    data: Data("<rights/>".utf8)
                )
            ]
        )
        XCTAssertLessThan(Int64(drmEPUB.count), SecureBookDownloader.maxDownloadBytes)
        let epubURL = URL(string: "https://example.org/downloads/drm.epub")!
        fetcher.setHandler { _, _, _ in
            (drmEPUB, Self.makeHTTPResponse(url: epubURL))
        }
        store.directURLInput = epubURL.absoluteString
        await store.importDirectURL()
        XCTAssertEqual(store.errorMessage, VaultError.drmProtectedEPUB.localizedDescription)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertTrue(libraryStore.books.isEmpty)

        // 4. Oversized payload (> dedicated small maxBytes cap)
        let oversizedData = Data(repeating: 0x25, count: 4_096)
        let oversizedFetcher = SpySecureHTTPFetcher { _, _, _ in
            (oversizedData, Self.makeHTTPResponse(url: validURL))
        }
        let oversizedStore = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: oversizedFetcher, maxBytes: 2_048)
        )
        oversizedStore.directURLInput = validURL.absoluteString
        await oversizedStore.importDirectURL()
        XCTAssertEqual(oversizedStore.errorMessage, WebSourceError.fileTooLarge(maxBytes: 2_048).localizedDescription)
        XCTAssertNil(oversizedStore.settingsErrorMessage)
        XCTAssertTrue(libraryStore.books.isEmpty)
    }

    // MARK: - 4. Off-Host Redirect Blocked During Download

    @MainActor
    func testDownloadAndImportSurfacesOffHostRedirectErrorInFrench() async {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)

        let sourceURL = URL(string: "https://gallica.bnf.fr/downloads/livre.epub")!
        let evilRedirectURL = URL(string: "https://evil-cdn.example/livre.epub")!
        let epubData = EPUBTestFixture.makeEPUB(title: "Livre", chapterCount: 1)

        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            // Simulate a response whose final URL redirected off-host
            (epubData, Self.makeHTTPResponse(url: evilRedirectURL))
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        let imported = await store.downloadAndImport(
            from: sourceURL,
            allowedHosts: ["gallica.bnf.fr"]
        )

        XCTAssertNil(imported)
        XCTAssertEqual(
            store.errorMessage,
            WebSourceError.downloadRedirectBlocked("evil-cdn.example").localizedDescription
        )
        XCTAssertTrue(libraryStore.books.isEmpty)
    }

    // MARK: - 5. Internet Archive Search, EPUB Preference, Toggle Persistence

    @MainActor
    func testInternetArchiveSearchDownloadAndDisablePersistence() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)

        let epubData = EPUBTestFixture.makeEPUB(
            title: "Les Misérables",
            author: "Victor Hugo",
            chapterCount: 3
        )
        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 4,
            title: "Les Misérables (PDF)",
            author: "Victor Hugo"
        )

        let epubOptionURL = URL(string: "https://archive.org/download/miserables_hugo/miserables.epub")!
        let pdfOptionURL = URL(string: "https://archive.org/download/miserables_hugo/miserables.pdf")!

        let sampleResult = WebBookSearchResult(
            id: "miserables_hugo",
            sourceID: InternetArchiveConnector.connectorID,
            title: "Les Misérables",
            author: "Victor Hugo",
            year: "1862",
            language: "fre"
        )
        let noFilesResult = WebBookSearchResult(
            id: "empty_item",
            sourceID: InternetArchiveConnector.connectorID,
            title: "Ouvrage sans fichier"
        )

        let connector = MockWebSourceConnector(
            searchHandler: { query, _ in
                if query.lowercased().contains("vide") {
                    return [noFilesResult]
                }
                return [sampleResult]
            },
            resolveHandler: { result in
                if result.id == sampleResult.id {
                    // Intentionally return PDF first to prove EPUB preference!
                    return [
                        WebBookDownloadOption(format: .pdf, url: pdfOptionURL, fileName: "miserables.pdf"),
                        WebBookDownloadOption(format: .epub, url: epubOptionURL, fileName: "miserables.epub")
                    ]
                }
                return []
            }
        )

        let fetcher = SpySecureHTTPFetcher { request, allowedHosts, _ in
            XCTAssertEqual(allowedHosts, ["archive.org"])
            guard let url = request.url else {
                throw WebSourceError.invalidURL
            }
            if url == epubOptionURL {
                return (epubData, Self.makeHTTPResponse(url: url))
            }
            if url == pdfOptionURL {
                return (pdfData, Self.makeHTTPResponse(url: url))
            }
            throw WebSourceError.invalidServerResponse(statusCode: 404)
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher),
            connector: connector
        )

        // Empty query shows French error without calling connector
        store.searchQuery = "   "
        await store.searchInternetArchive()
        XCTAssertEqual(store.errorMessage, WebSourceError.emptySearchQuery.localizedDescription)
        XCTAssertTrue(connector.searchCalls.isEmpty)

        // Explicit French search
        store.searchQuery = "Victor Hugo"
        store.frenchOnlySearch = true
        await store.searchInternetArchive()

        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(connector.searchCalls.count, 1)
        XCTAssertEqual(connector.searchCalls.first?.query, "Victor Hugo")
        XCTAssertEqual(connector.searchCalls.first?.frenchOnly, true)
        XCTAssertEqual(store.searchResults, [sampleResult])

        // 1-tap download resolves options once and prefers EPUB over PDF
        let epubBook = await store.downloadInternetArchiveBook(sampleResult)
        let importedEPUB = try XCTUnwrap(epubBook)
        XCTAssertEqual(importedEPUB.format, .epub)
        XCTAssertEqual(importedEPUB.title, "Les Misérables")
        XCTAssertEqual(connector.resolveCallIDs, [sampleResult.id])
        XCTAssertEqual(store.resolvedOptionsByResultID[sampleResult.id]?.count, 2)

        // Explicit PDF download reuses cached options without calling resolve again
        let pdfBook = await store.downloadInternetArchiveBook(sampleResult, preferredFormat: .pdf)
        let importedPDF = try XCTUnwrap(pdfBook)
        XCTAssertEqual(importedPDF.format, .pdf)
        XCTAssertEqual(connector.resolveCallIDs, [sampleResult.id])
        XCTAssertEqual(libraryStore.books.count, 2)

        // Result with no downloadable EPUB/PDF sets noDownloadableFormat error
        let missingBook = await store.downloadInternetArchiveBook(noFilesResult)
        XCTAssertNil(missingBook)
        XCTAssertEqual(store.errorMessage, WebSourceError.noDownloadableFormat.localizedDescription)

        // Disabling Internet Archive clears results and persists across store reload
        store.setInternetArchiveEnabled(false)
        XCTAssertFalse(store.isInternetArchiveEnabled)
        XCTAssertTrue(store.searchResults.isEmpty)
        XCTAssertTrue(store.resolvedOptionsByResultID.isEmpty)

        let reloadedStore = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher),
            connector: connector
        )
        XCTAssertFalse(reloadedStore.isInternetArchiveEnabled)

        // Searching while disabled is a no-op
        let previousSearchCount = connector.searchCalls.count
        reloadedStore.searchQuery = "Zola"
        await reloadedStore.searchInternetArchive()
        XCTAssertEqual(connector.searchCalls.count, previousSearchCount)
    }

    // MARK: - 6. Authorized Sites CRUD & Validation Persistence

    @MainActor
    func testAuthorizedSourcesCRUDValidationAndPersistence() throws {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)
        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            throw WebSourceError.networkFailure
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        // Reject invalid inputs (reported via settingsErrorMessage, never polluting Sources errorMessage)
        XCTAssertFalse(
            store.addWebSource(name: "   ", baseURLString: "https://example.org", allowedHostsInput: "")
        )
        XCTAssertNotNil(store.settingsErrorMessage)
        XCTAssertNil(store.errorMessage)

        XCTAssertFalse(
            store.addWebSource(name: "HTTP Site", baseURLString: "http://example.org", allowedHostsInput: "")
        )
        XCTAssertEqual(store.settingsErrorMessage, WebSourceError.nonHTTPSURL.localizedDescription)
        XCTAssertNil(store.errorMessage)

        XCTAssertFalse(
            store.addWebSource(name: "Local Site", baseURLString: "https://127.0.0.1", allowedHostsInput: "")
        )
        XCTAssertEqual(store.settingsErrorMessage, WebSourceError.localOrPrivateHost.localizedDescription)
        XCTAssertNil(store.errorMessage)

        XCTAssertFalse(
            store.addWebSource(
                name: "Private Allowed Host",
                baseURLString: "https://example.org",
                allowedHostsInput: "example.org, 192.168.1.1"
            )
        )
        XCTAssertEqual(store.settingsErrorMessage, WebSourceError.localOrPrivateHost.localizedDescription)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.webSources.isEmpty)

        // Add with blank allowedHosts defaults to base URL's normalized host
        XCTAssertTrue(
            store.addWebSource(
                name: "Ma Bibliothèque",
                baseURLString: "https://Livres.Example.ORG/catalogue",
                allowedHostsInput: ""
            )
        )
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.webSources.count, 1)
        let added = try XCTUnwrap(store.webSources.first)
        XCTAssertEqual(added.name, "Ma Bibliothèque")
        XCTAssertEqual(added.allowedHosts, ["livres.example.org"])
        XCTAssertTrue(added.isEnabled)

        // Update ensures base host is included even when omitted from allowedHostsInput
        XCTAssertTrue(
            store.updateWebSource(
                id: added.id,
                name: "Bibliothèque Renommée",
                baseURLString: "https://livres.example.org",
                allowedHostsInput: "cdn.example.org",
                isEnabled: false
            )
        )
        let updated = try XCTUnwrap(store.webSources.first)
        XCTAssertEqual(updated.name, "Bibliothèque Renommée")
        XCTAssertEqual(updated.allowedHosts, ["livres.example.org", "cdn.example.org"])
        XCTAssertFalse(updated.isEnabled)
        XCTAssertTrue(store.enabledWebSources.isEmpty)

        // Reload in a fresh store confirms encrypted persistence
        let reloadedStore = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )
        XCTAssertEqual(reloadedStore.webSources.count, 1)
        XCTAssertEqual(reloadedStore.webSources.first?.name, "Bibliothèque Renommée")
        XCTAssertEqual(reloadedStore.webSources.first?.allowedHosts, ["livres.example.org", "cdn.example.org"])
        XCTAssertFalse(reloadedStore.webSources.first?.isEnabled ?? true)

        // Delete persists across reload
        reloadedStore.deleteWebSource(id: added.id)
        XCTAssertTrue(reloadedStore.webSources.isEmpty)

        let afterDeleteStore = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )
        XCTAssertTrue(afterDeleteStore.webSources.isEmpty)
    }

    // MARK: - 7. Recommended French Presets (1-Tap & Idempotence)

    @MainActor
    func testRecommendedFrenchPresetsOneTapAddIdempotenceAndPersistence() {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)
        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            throw WebSourceError.networkFailure
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        XCTAssertEqual(RecommendedFrenchSources.all.count, 5)
        for preset in RecommendedFrenchSources.all {
            XCTAssertFalse(store.isPresetAdded(preset))
            store.addRecommendedPreset(preset)
            XCTAssertTrue(store.isPresetAdded(preset))
            // Calling again must be idempotent
            store.addRecommendedPreset(preset)
        }

        XCTAssertEqual(store.webSources.count, 5)

        let reloadedStore = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )
        XCTAssertEqual(reloadedStore.webSources.count, 5)
        for preset in RecommendedFrenchSources.all {
            XCTAssertTrue(reloadedStore.isPresetAdded(preset))
        }
    }

    // MARK: - 8. Key Mismatch Handling

    @MainActor
    func testKeyMismatchSurfacesCleanlyWithoutCrash() throws {
        let originalKeyStore = InMemoryVaultKeyStore()
        let initialLibrary = makeLibraryStore(keyStore: originalKeyStore)
        _ = try XCTUnwrap(
            initialLibrary.importData(
                PDFTestFixture.makeValidPDF(pageCount: 1, title: "Initial"),
                fileExtension: "pdf"
            )
        )

        let wrongKeyStore = InMemoryVaultKeyStore(initialKey: KeychainMasterKeyStore.generateMasterKey())
        let mismatchedLibrary = makeLibraryStore(keyStore: wrongKeyStore)
        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            throw WebSourceError.networkFailure
        }

        let mismatchedWebStore = makeWebSourcesStore(
            libraryStore: mismatchedLibrary,
            keyStore: wrongKeyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        XCTAssertTrue(mismatchedWebStore.isKeyMismatch)
        XCTAssertEqual(mismatchedWebStore.errorMessage, VaultError.keyMismatch.localizedDescription)
        XCTAssertTrue(mismatchedWebStore.webSources.isEmpty)
    }

    // MARK: - 9. Transient LibraryStore Cleanup & Error Surface Isolation

    @MainActor
    func testDuplicateFailedAndBrowserImportsClearLibraryStateAndIsolateErrors() async {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeLibraryStore(keyStore: keyStore)

        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 2,
            title: "Le Petit Prince",
            author: "Antoine de Saint-Exupéry"
        )
        let pdfURL = URL(string: "https://bibliotheque.example.org/books/petit-prince.pdf")!

        let fetcher = SpySecureHTTPFetcher { _, _, _ in
            (pdfData, Self.makeHTTPResponse(url: pdfURL))
        }

        let store = makeWebSourcesStore(
            libraryStore: libraryStore,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher)
        )

        // 1. Initial import succeeds
        store.directURLInput = pdfURL.absoluteString
        await store.importDirectURL()
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertNil(store.browserErrorMessage)
        XCTAssertEqual(libraryStore.books.count, 1)

        // 2. Duplicate direct import surfaces error on Sources ONLY, clearing LibraryStore transient state
        store.directURLInput = pdfURL.absoluteString
        await store.importDirectURL()
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue(store.errorMessage?.contains("déjà présent") == true)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertNil(store.browserErrorMessage)
        XCTAssertNil(libraryStore.pendingDuplicate)
        XCTAssertNil(libraryStore.errorMessage)

        // 3. Browser-isolated duplicate import writes ONLY to browserErrorMessage and clears LibraryStore state
        store.errorMessage = nil
        let browserDuplicateResult = await store.downloadAndImport(
            from: pdfURL,
            allowedHosts: ["bibliotheque.example.org"],
            isolateBrowserFeedback: true
        )
        XCTAssertNil(browserDuplicateResult)
        XCTAssertNotNil(store.browserErrorMessage)
        XCTAssertTrue(store.browserErrorMessage?.contains("déjà présent") == true)
        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.settingsErrorMessage)
        XCTAssertNil(libraryStore.pendingDuplicate)
        XCTAssertNil(libraryStore.errorMessage)

        // 4. Failed LibraryStore import (key mismatch vault) clears LibraryStore errorMessage & leaves settingsErrorMessage nil
        let wrongKeyStore = InMemoryVaultKeyStore(initialKey: KeychainMasterKeyStore.generateMasterKey())
        let mismatchedLibrary = makeLibraryStore(keyStore: wrongKeyStore)
        XCTAssertTrue(mismatchedLibrary.isKeyMismatch)

        let failingStore = makeWebSourcesStore(
            libraryStore: mismatchedLibrary,
            keyStore: keyStore,
            downloader: SecureBookDownloader(fetcher: fetcher),
            loadImmediately: false
        )
        failingStore.directURLInput = pdfURL.absoluteString
        await failingStore.importDirectURL()

        XCTAssertEqual(failingStore.errorMessage, VaultError.keyMismatch.localizedDescription)
        XCTAssertNil(failingStore.settingsErrorMessage)
        XCTAssertNil(failingStore.browserErrorMessage)
        XCTAssertNil(mismatchedLibrary.pendingDuplicate)
        XCTAssertNil(mismatchedLibrary.errorMessage)
    }
}
