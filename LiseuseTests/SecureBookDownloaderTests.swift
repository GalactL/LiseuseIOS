import Foundation
import XCTest
@testable import Liseuse

private final class MockSecureHTTPFetcher: SecureHTTPFetching, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, [String]?, Int64) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var _recordedRequests: [(URLRequest, [String]?, Int64)] = []
    private let handler: Handler

    var recordedRequests: [(URLRequest, [String]?, Int64)] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRequests
    }

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func fetch(
        request: URLRequest,
        allowedHosts: [String]?,
        maxBytes: Int64
    ) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        _recordedRequests.append((request, allowedHosts, maxBytes))
        lock.unlock()
        return try await handler(request, allowedHosts, maxBytes)
    }
}

private final class StubURLProtocol: URLProtocol {
    enum StubAction {
        case redirect(to: URL, statusCode: Int)
        case respond(statusCode: Int, headers: [String: String], chunks: [Data])
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> StubAction)?

    static func setHandler(_ newHandler: ((URLRequest) -> StubAction)?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.lock.lock()
        let activeHandler = Self.handler
        Self.lock.unlock()

        guard let activeHandler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        switch activeHandler(request) {
        case .redirect(let targetURL, let statusCode):
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": targetURL.absoluteString]
            )!
            var redirectRequest = URLRequest(url: targetURL)
            redirectRequest.httpMethod = "GET"
            client?.urlProtocol(self, wasRedirectedTo: redirectRequest, redirectResponse: response)
        case .respond(let statusCode, let headers, let chunks):
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks {
                client?.urlProtocol(self, didLoad: chunk)
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

final class SecureBookDownloaderTests: XCTestCase {
    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-downloader-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        StubURLProtocol.setHandler(nil)
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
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

    // MARK: - Valid Downloads (PDF & EPUB)

    func testDownloadValidPDFAndResolveSuggestedTitles() async throws {
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Candide", author: "Voltaire")
        let sourceURL = URL(string: "https://archive.org/download/candide/Candide%201759.pdf")!

        let fetcher = MockSecureHTTPFetcher { request, allowedHosts, maxBytes in
            XCTAssertEqual(request.url, sourceURL)
            XCTAssertEqual(allowedHosts, ["archive.org"])
            XCTAssertEqual(maxBytes, SecureBookDownloader.maxDownloadBytes)
            let response = Self.makeHTTPResponse(
                url: sourceURL,
                headers: ["Content-Disposition": "attachment; filename=\"Candide_Voltaire.pdf\""]
            )
            return (pdfData, response)
        }

        let downloader = SecureBookDownloader(fetcher: fetcher)
        let payload = try await downloader.downloadBook(
            from: sourceURL,
            allowedHosts: ["archive.org"]
        )

        XCTAssertEqual(payload.data, pdfData)
        XCTAssertEqual(payload.fileExtension, "pdf")
        XCTAssertEqual(payload.suggestedTitle, "Candide_Voltaire")
        XCTAssertEqual(payload.finalURL, sourceURL)

        let explicitTitlePayload = try await downloader.downloadBook(
            from: sourceURL.absoluteString,
            allowedHosts: ["archive.org"],
            suggestedTitle: "  Candide ou l'Optimisme  "
        )
        XCTAssertEqual(explicitTitlePayload.suggestedTitle, "Candide ou l'Optimisme")
    }

    func testDownloadValidDRMFreeEPUBAndRFC5987ContentDisposition() async throws {
        let epubData = EPUBTestFixture.makeEPUB(title: "Germinal", author: "Émile Zola", chapterCount: 2)
        let sourceURL = URL(string: "https://archive.org/download/germinal/book.epub")!

        let fetcher = MockSecureHTTPFetcher { _, _, _ in
            let response = Self.makeHTTPResponse(
                url: sourceURL,
                headers: ["Content-Disposition": "attachment; filename*=UTF-8''Les%20Mis%C3%A9rables.epub"]
            )
            return (epubData, response)
        }

        let downloader = SecureBookDownloader(fetcher: fetcher)
        let payload = try await downloader.downloadBook(
            from: sourceURL,
            allowedHosts: ["archive.org"]
        )

        XCTAssertEqual(payload.data, epubData)
        XCTAssertEqual(payload.fileExtension, "epub")
        XCTAssertEqual(payload.suggestedTitle, "Les Misérables")
        XCTAssertEqual(payload.finalURL, sourceURL)
    }

    func testDownloadFallbackTitleUsesFinalURLFilename() async throws {
        let epubData = EPUBTestFixture.makeEPUB(title: "Le Horla", author: "Maupassant", chapterCount: 1)
        let sourceURL = URL(string: "https://archive.org/download/horla/Le%20Horla.epub")!

        let fetcher = MockSecureHTTPFetcher { _, _, _ in
            (epubData, Self.makeHTTPResponse(url: sourceURL))
        }

        let downloader = SecureBookDownloader(fetcher: fetcher)
        let payload = try await downloader.downloadBook(from: sourceURL, allowedHosts: ["archive.org"])
        XCTAssertEqual(payload.suggestedTitle, "Le Horla")
    }

    // MARK: - Size Cap Enforcement (Header & Streaming Chunks)

    func testRejectsFilesExceedingMaxBytesHeaderAndStreamingChunkCap() async throws {
        let limit: Int64 = 1_024
        let url = URL(string: "https://archive.org/download/big/huge.pdf")!

        // Header-declared Content-Length > maxBytes
        let oversizedResponse = Self.makeHTTPResponse(
            url: url,
            headers: ["Content-Length": "2048"]
        )
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateResponseHeaders(oversizedResponse, maxBytes: limit)
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .fileTooLarge(maxBytes: limit))
        }

        // Streaming chunk accumulation exceeding maxBytes
        var buffer = Data()
        try EphemeralSecureHTTPFetcher.appendBoundedChunk(Data(repeating: 0x41, count: 600), to: &buffer, maxBytes: limit)
        XCTAssertEqual(buffer.count, 600)
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.appendBoundedChunk(Data(repeating: 0x42, count: 500), to: &buffer, maxBytes: limit)
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .fileTooLarge(maxBytes: limit))
        }
        XCTAssertEqual(buffer.count, 600)

        // End-to-end streaming test through real EphemeralSecureHTTPFetcher + URLProtocol
        StubURLProtocol.setHandler { _ in
            .respond(
                statusCode: 200,
                headers: [:],
                chunks: [
                    Data(repeating: 0x25, count: 600),
                    Data(repeating: 0x50, count: 600)
                ]
            )
        }
        let realFetcher = EphemeralSecureHTTPFetcher(protocolClasses: [StubURLProtocol.self])
        let downloader = SecureBookDownloader(fetcher: realFetcher, maxBytes: limit)

        do {
            _ = try await downloader.downloadBook(from: url, allowedHosts: ["archive.org"])
            XCTFail("Expected fileTooLarge error")
        } catch let error as WebSourceError {
            XCTAssertEqual(error, .fileTooLarge(maxBytes: limit))
        }
    }

    // MARK: - Format & Security Payload Validation

    func testRejectsHTMLPlainTextEmptyCorruptedLockedPDFAndDRMEPUB() async throws {
        let url = URL(string: "https://archive.org/download/test/fake.pdf")!

        // 1. HTML error page masquerading as .pdf
        let htmlFetcher = MockSecureHTTPFetcher { _, _, _ in
            (Data("<html><body>Login required</body></html>".utf8), Self.makeHTTPResponse(url: url))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: htmlFetcher).downloadBook(from: url)
            XCTFail("Expected unsupportedDownloadFormat for HTML")
        } catch let error as WebSourceError {
            XCTAssertEqual(error, .unsupportedDownloadFormat)
        }

        // 2. Plain text masquerading as .epub
        let textURL = URL(string: "https://archive.org/download/test/fake.epub")!
        let textFetcher = MockSecureHTTPFetcher { _, _, _ in
            (Data("Just plain text".utf8), Self.makeHTTPResponse(url: textURL))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: textFetcher).downloadBook(from: textURL)
            XCTFail("Expected unsupportedDownloadFormat for plain text")
        } catch let error as WebSourceError {
            XCTAssertEqual(error, .unsupportedDownloadFormat)
        }

        // 3. Empty body
        let emptyFetcher = MockSecureHTTPFetcher { _, _, _ in
            (Data(), Self.makeHTTPResponse(url: url))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: emptyFetcher).downloadBook(from: url)
            XCTFail("Expected emptyDownload")
        } catch let error as WebSourceError {
            XCTAssertEqual(error, .emptyDownload)
        }

        // 4. Corrupted PDF (%PDF- header followed by garbage)
        let corruptPDF = Data("%PDF-1.7\nnot-a-real-pdf-structure".utf8)
        let corruptFetcher = MockSecureHTTPFetcher { _, _, _ in
            (corruptPDF, Self.makeHTTPResponse(url: url))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: corruptFetcher).downloadBook(from: url)
            XCTFail("Expected corruptedPDF")
        } catch let error as VaultError {
            XCTAssertEqual(error, .corruptedPDF)
        }

        // 5. Password-protected PDF
        let lockedPDF = try PDFTestFixture.makePasswordProtectedPDF()
        let lockedFetcher = MockSecureHTTPFetcher { _, _, _ in
            (lockedPDF, Self.makeHTTPResponse(url: url))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: lockedFetcher).downloadBook(from: url)
            XCTFail("Expected passwordProtectedPDF")
        } catch let error as VaultError {
            XCTAssertEqual(error, .passwordProtectedPDF)
        }

        // 6. DRM-protected EPUB (META-INF/rights.xml)
        let drmEPUB = EPUBTestFixture.makeEPUB(
            title: "Livre DRM",
            extraEntries: [
                EPUBTestFixture.ArchiveEntrySpec(
                    path: "META-INF/rights.xml",
                    data: Data("<rights/>".utf8)
                )
            ]
        )
        let drmFetcher = MockSecureHTTPFetcher { _, _, _ in
            (drmEPUB, Self.makeHTTPResponse(url: textURL))
        }
        do {
            _ = try await SecureBookDownloader(fetcher: drmFetcher).downloadBook(from: textURL)
            XCTFail("Expected drmProtectedEPUB")
        } catch let error as VaultError {
            XCTAssertEqual(error, .drmProtectedEPUB)
        }
    }

    // MARK: - Redirect Validation (Pure Helper + Real URLSession Delegate)

    func testRedirectValidationBlocksUnsafeHopsAndAllowsSafeSubdomainRedirects() throws {
        let origin = URL(string: "https://archive.org/download/book/book.epub")!
        let allowed = ["archive.org"]

        // Safe subdomain redirect succeeds
        let safeSubdomain = URL(string: "https://ia801400.us.archive.org/12/items/book/book.epub")!
        let validatedSubdomain = try EphemeralSecureHTTPFetcher.validateRedirect(
            from: origin,
            to: safeSubdomain,
            redirectCount: 0,
            allowedHosts: allowed
        )
        XCTAssertEqual(validatedSubdomain, safeSubdomain)

        // Relative redirect resolves cleanly against origin
        let relativeTarget = URL(string: "/download/book/other.epub")!
        let resolvedRelative = try EphemeralSecureHTTPFetcher.validateRedirect(
            from: origin,
            to: relativeTarget,
            redirectCount: 1,
            allowedHosts: allowed
        )
        XCTAssertEqual(resolvedRelative.absoluteString, "https://archive.org/download/book/other.epub")

        // Downgrade to HTTP blocked
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateRedirect(
                from: origin,
                to: URL(string: "http://archive.org/download/book/book.epub")!,
                redirectCount: 0,
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .nonHTTPSURL)
        }

        // Redirect to private IP blocked
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateRedirect(
                from: origin,
                to: URL(string: "https://127.0.0.1/secret.pdf")!,
                redirectCount: 0,
                allowedHosts: nil
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .localOrPrivateHost)
        }

        // Redirect with credentials blocked
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateRedirect(
                from: origin,
                to: URL(string: "https://user:pass@archive.org/book.epub")!,
                redirectCount: 0,
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .credentialsInURL)
        }

        // Redirect to off-allowedHosts domain blocked with specific host
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateRedirect(
                from: origin,
                to: URL(string: "https://evil-cdn.example/book.epub")!,
                redirectCount: 0,
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .downloadRedirectBlocked("evil-cdn.example"))
        }

        // Exceeding redirect cap blocked
        XCTAssertThrowsError(
            try EphemeralSecureHTTPFetcher.validateRedirect(
                from: origin,
                to: safeSubdomain,
                redirectCount: EphemeralSecureHTTPFetcher.maxRedirects,
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .tooManyRedirects)
        }
    }

    func testRealEphemeralFetcherBlocksOffDomainRedirectEndToEnd() async throws {
        let initialURL = URL(string: "https://archive.org/download/book/book.epub")!
        let evilRedirectURL = URL(string: "https://evil-cdn.example/payload.epub")!

        StubURLProtocol.setHandler { request in
            if request.url == initialURL {
                return .redirect(to: evilRedirectURL, statusCode: 302)
            }
            return .respond(statusCode: 200, headers: [:], chunks: [Data("unexpected".utf8)])
        }

        let fetcher = EphemeralSecureHTTPFetcher(protocolClasses: [StubURLProtocol.self])
        let downloader = SecureBookDownloader(fetcher: fetcher)

        do {
            _ = try await downloader.downloadBook(from: initialURL, allowedHosts: ["archive.org"])
            XCTFail("Expected downloadRedirectBlocked")
        } catch let error as WebSourceError {
            XCTAssertEqual(error, .downloadRedirectBlocked("evil-cdn.example"))
        }
    }

    func testEphemeralSessionConfigurationDisablesCookiesAndCache() {
        let config = EphemeralSecureHTTPFetcher.makeEphemeralConfiguration()
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertNil(config.urlCache)
        XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
        XCTAssertEqual(config.timeoutIntervalForRequest, 30)
        XCTAssertEqual(config.timeoutIntervalForResource, 600)
    }

    // MARK: - EncryptedVault WebSource & Backward-Compatible ReaderPreferences

    func testEncryptedVaultWebSourceCRUDAndInternetArchiveToggle() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        // Default preference is enabled
        XCTAssertTrue(try vault.loadCatalog().readerPreferences.isInternetArchiveEnabled)

        let presetA = RecommendedFrenchSources.all[0]
        let presetB = RecommendedFrenchSources.all[2]
        let sourceA = WebSource(
            name: presetA.name,
            baseURLString: presetA.baseURLString,
            allowedHosts: presetA.allowedHosts,
            isEnabled: true,
            isBuiltIn: false,
            createdAt: Date(timeIntervalSince1970: 1_766_000_000)
        )
        let sourceB = WebSource(
            name: presetB.name,
            baseURLString: presetB.baseURLString,
            allowedHosts: presetB.allowedHosts,
            isEnabled: true,
            isBuiltIn: false,
            createdAt: Date(timeIntervalSince1970: 1_766_000_060)
        )

        let addedA = try vault.addWebSource(sourceA)
        let addedB = try vault.addWebSource(sourceB)
        XCTAssertEqual(addedA, sourceA)
        XCTAssertEqual(addedB, sourceB)
        XCTAssertEqual(try vault.loadCatalog().webSources, [sourceA, sourceB])

        var updatedA = sourceA
        updatedA.name = "BEQ Personnalisée"
        updatedA.isEnabled = false
        let savedUpdatedA = try vault.updateWebSource(updatedA)
        XCTAssertEqual(savedUpdatedA.name, "BEQ Personnalisée")
        XCTAssertFalse(savedUpdatedA.isEnabled)

        // Updating an unknown WebSource throws VaultError.fileNotFound
        let missingSource = WebSource(
            name: "Inconnue",
            baseURLString: "https://example.org",
            allowedHosts: ["example.org"]
        )
        XCTAssertThrowsError(try vault.updateWebSource(missingSource)) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        // Toggle Internet Archive preference and delete one source
        try vault.setInternetArchiveEnabled(false)
        try vault.deleteWebSource(id: sourceB.id)

        // Reopen vault from disk to verify encrypted persistence
        let reopened = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let catalog = try reopened.loadCatalog()
        XCTAssertEqual(catalog.webSources, [updatedA])
        XCTAssertFalse(catalog.readerPreferences.isInternetArchiveEnabled)
    }

    func testLegacyReaderPreferencesJSONWithoutInternetArchiveKeyDecodesToTrue() throws {
        let legacyPreferencesJSON = """
        {
          "autoCropMargins": true,
          "fontFamily": "serif",
          "fontSizePoints": 20.0,
          "lineSpacing": "relaxed",
          "pageTransition": "curl",
          "theme": "sepia",
          "twoPageSpreadOnPadLandscape": false
        }
        """

        let decoded = try JSONDecoder().decode(
            ReaderPreferences.self,
            from: Data(legacyPreferencesJSON.utf8)
        )
        XCTAssertEqual(decoded.theme, .sepia)
        XCTAssertEqual(decoded.pageTransition, .curl)
        XCTAssertTrue(decoded.autoCropMargins)
        XCTAssertFalse(decoded.twoPageSpreadOnPadLandscape)
        XCTAssertEqual(decoded.fontFamily, .serif)
        XCTAssertEqual(decoded.fontSizePoints, 20.0, accuracy: 0.0001)
        XCTAssertEqual(decoded.lineSpacing, .relaxed)
        XCTAssertTrue(decoded.isInternetArchiveEnabled)
    }

    func testWebSourceErrorsProvideHelpfulFrenchDescriptions() {
        let errors: [WebSourceError] = [
            .invalidURL,
            .nonHTTPSURL,
            .credentialsInURL,
            .localOrPrivateHost,
            .blockedDomain("exemple.org"),
            .downloadRedirectBlocked("cdn.exemple.org"),
            .tooManyRedirects,
            .fileTooLarge(maxBytes: SecureBookDownloader.maxDownloadBytes),
            .emptyDownload,
            .unsupportedDownloadFormat,
            .invalidServerResponse(statusCode: 503),
            .networkFailure,
            .invalidSearchResponse,
            .emptySearchQuery,
            .noDownloadableFormat
        ]

        for error in errors {
            let description = error.errorDescription ?? ""
            XCTAssertFalse(description.isEmpty, "Missing French description for \(error)")
        }

        XCTAssertTrue(WebSourceError.nonHTTPSURL.errorDescription?.contains("HTTPS") == true)
        XCTAssertTrue(WebSourceError.blockedDomain("exemple.org").errorDescription?.contains("exemple.org") == true)
        XCTAssertTrue(WebSourceError.downloadRedirectBlocked("cdn.exemple.org").errorDescription?.contains("cdn.exemple.org") == true)
        XCTAssertTrue(WebSourceError.fileTooLarge(maxBytes: SecureBookDownloader.maxDownloadBytes).errorDescription?.contains("250") == true)
    }
}
