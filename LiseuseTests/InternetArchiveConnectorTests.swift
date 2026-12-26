import Foundation
import XCTest
@testable import Liseuse

private final class MockIAFetcher: SecureHTTPFetching, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, [String]?, Int64) async throws -> (Data, HTTPURLResponse)

    private let lock = NSLock()
    private var _requests: [(URLRequest, [String]?, Int64)] = []
    private let handler: Handler

    var requests: [(URLRequest, [String]?, Int64)] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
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
        _requests.append((request, allowedHosts, maxBytes))
        lock.unlock()
        return try await handler(request, allowedHosts, maxBytes)
    }
}

final class InternetArchiveConnectorTests: XCTestCase {
    // MARK: - Search URL Building

    func testBuildSearchURLIncludesMediaTypeFormatsAndOptionalFrenchFilter() throws {
        let connector = InternetArchiveConnector()

        XCTAssertThrowsError(try connector.buildSearchURL(query: "   \n ", frenchOnly: true)) { error in
            XCTAssertEqual(error as? WebSourceError, .emptySearchQuery)
        }

        let frenchURL = try connector.buildSearchURL(query: "Victor Hugo", frenchOnly: true, rows: 15)
        XCTAssertEqual(frenchURL.scheme, "https")
        XCTAssertEqual(frenchURL.host, "archive.org")
        XCTAssertEqual(frenchURL.path, "/advancedsearch.php")

        let frenchComponents = try XCTUnwrap(URLComponents(url: frenchURL, resolvingAgainstBaseURL: false))
        let queryItems = frenchComponents.queryItems ?? []
        let qValue = try XCTUnwrap(queryItems.first(where: { $0.name == "q" })?.value)
        XCTAssertTrue(qValue.contains("Victor Hugo"))
        XCTAssertTrue(qValue.contains("mediatype:(texts)"))
        XCTAssertTrue(qValue.contains("format:EPUB"))
        XCTAssertTrue(qValue.contains("language:(fre OR French)"))
        XCTAssertEqual(queryItems.first(where: { $0.name == "output" })?.value, "json")
        XCTAssertEqual(queryItems.first(where: { $0.name == "rows" })?.value, "15")

        let allLangURL = try connector.buildSearchURL(query: "Alice Wonderland", frenchOnly: false)
        let allLangComponents = try XCTUnwrap(URLComponents(url: allLangURL, resolvingAgainstBaseURL: false))
        let allLangQ = try XCTUnwrap(allLangComponents.queryItems?.first(where: { $0.name == "q" })?.value)
        XCTAssertFalse(allLangQ.contains("language:(fre OR French)"))
    }

    // MARK: - Search Response Parsing

    func testParseSearchResponseHandlesStringAndArrayCreatorLanguageAndYear() throws {
        let searchJSON = """
        {
          "response": {
            "numFound": 2,
            "docs": [
              {
                "identifier": "lesmiserables01hugo",
                "title": "Les Misérables",
                "creator": "Victor Hugo",
                "year": "1862",
                "language": "fre",
                "format": ["EPUB", "Text PDF"]
              },
              {
                "identifier": "vingtmillelieues00vern",
                "title": ["Vingt Mille Lieues sous les mers"],
                "creator": ["Jules Verne", "Alphonse de Neuville"],
                "year": 1870,
                "language": ["fre", "French"],
                "format": "EPUB"
              },
              {
                "identifier": "../traversal",
                "title": "Malicious ID"
              }
            ]
          }
        }
        """

        let results = try InternetArchiveConnector.parseSearchResponse(Data(searchJSON.utf8))
        XCTAssertEqual(results.count, 2)

        XCTAssertEqual(results[0].id, "lesmiserables01hugo")
        XCTAssertEqual(results[0].sourceID, "internet-archive")
        XCTAssertEqual(results[0].title, "Les Misérables")
        XCTAssertEqual(results[0].author, "Victor Hugo")
        XCTAssertEqual(results[0].year, "1862")
        XCTAssertEqual(results[0].language, "fre")

        XCTAssertEqual(results[1].id, "vingtmillelieues00vern")
        XCTAssertEqual(results[1].title, "Vingt Mille Lieues sous les mers")
        XCTAssertEqual(results[1].author, "Jules Verne, Alphonse de Neuville")
        XCTAssertEqual(results[1].year, "1870")
        XCTAssertEqual(results[1].language, "fre, French")

        XCTAssertThrowsError(
            try InternetArchiveConnector.parseSearchResponse(Data("{invalid-json".utf8))
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .invalidSearchResponse)
        }
    }

    // MARK: - Metadata Parsing (EPUB First, DRM Filtering, Text PDF Preference)

    func testParseMetadataFilesPrefersEPUBOverPDFAndExcludesDRMAndPrivateFiles() throws {
        let metadataJSON = """
        {
          "files": [
            {
              "name": "lesmiserables_encrypted.pdf",
              "format": "LCP Encrypted PDF",
              "size": "4500000"
            },
            {
              "name": "lesmiserables_lcp.epub",
              "format": "LCP Encrypted EPUB",
              "size": "1200000"
            },
            {
              "name": "lesmiserables.acsm",
              "format": "ACS Encrypted",
              "size": "2048"
            },
            {
              "name": "lesmiserables_private.epub",
              "format": "EPUB",
              "size": "900000",
              "private": "true"
            },
            {
              "name": "lesmiserables_raw_scan.pdf",
              "format": "Image Container PDF",
              "size": "180000000"
            },
            {
              "name": "Les Miserables (1862).pdf",
              "format": "Text PDF",
              "size": "3200000"
            },
            {
              "name": "Les Miserables (1862).epub",
              "format": "EPUB",
              "size": "850000"
            },
            {
              "name": "../escape.epub",
              "format": "EPUB",
              "size": "1000"
            }
          ]
        }
        """

        let options = try InternetArchiveConnector.parseMetadataFiles(
            Data(metadataJSON.utf8),
            identifier: "lesmiserables01hugo"
        )

        XCTAssertEqual(options.count, 2)
        XCTAssertEqual(options[0].format, .epub)
        XCTAssertEqual(options[0].fileName, "Les Miserables (1862).epub")
        XCTAssertEqual(options[0].fileSizeBytes, 850_000)
        XCTAssertEqual(
            options[0].url.absoluteString,
            "https://archive.org/download/lesmiserables01hugo/Les%20Miserables%20(1862).epub"
        )

        XCTAssertEqual(options[1].format, .pdf)
        XCTAssertEqual(options[1].fileName, "Les Miserables (1862).pdf")
        XCTAssertEqual(options[1].fileSizeBytes, 3_200_000)
        XCTAssertEqual(
            options[1].url.absoluteString,
            "https://archive.org/download/lesmiserables01hugo/Les%20Miserables%20(1862).pdf"
        )

        // All resolved URLs pass strict archive.org validation
        for option in options {
            _ = try URLSecurityValidator.validateHTTPSURL(option.url, allowedHosts: ["archive.org"])
        }

        // WebBookSearchResult.preferredOption prefers EPUB even if PDF appears first
        let searchResult = WebBookSearchResult(
            id: "lesmiserables01hugo",
            sourceID: "internet-archive",
            title: "Les Misérables",
            downloadOptions: [options[1], options[0]]
        )
        XCTAssertEqual(searchResult.preferredOption?.format, .epub)
    }

    func testSearchAndResolveDownloadOptionsUseMockedFetcherWithArchiveOrgAllowlist() async throws {
        let searchPayload = Data(
            """
            {
              "response": {
                "docs": [
                  {
                    "identifier": "alicesadventures19033gut",
                    "title": "Alice's Adventures in Wonderland",
                    "creator": "Lewis Carroll",
                    "year": "1865",
                    "language": "eng"
                  }
                ]
              }
            }
            """.utf8
        )
        let metadataPayload = Data(
            """
            {
              "files": [
                {
                  "name": "pg19033.epub",
                  "format": "EPUB",
                  "size": "420000"
                },
                {
                  "name": "pg19033.pdf",
                  "format": "Text PDF",
                  "size": "950000"
                }
              ]
            }
            """.utf8
        )

        let fetcher = MockIAFetcher { request, allowedHosts, maxBytes in
            XCTAssertEqual(allowedHosts, ["archive.org"])
            XCTAssertEqual(maxBytes, InternetArchiveConnector.metadataMaxBytes)
            let url = try XCTUnwrap(request.url)
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            if url.path.hasPrefix("/advancedsearch.php") {
                return (searchPayload, response)
            }
            if url.path == "/metadata/alicesadventures19033gut" {
                return (metadataPayload, response)
            }
            XCTFail("Unexpected request URL")
            return (Data(), response)
        }

        let connector = InternetArchiveConnector(fetcher: fetcher)
        let results = try await connector.search(query: "Alice's Adventures in Wonderland", frenchOnly: false)
        XCTAssertEqual(results.count, 1)

        let options = try await connector.resolveDownloadOptions(for: results[0])
        XCTAssertEqual(options.map(\.format), [.epub, .pdf])
        XCTAssertEqual(fetcher.requests.count, 2)
    }

    // MARK: - Opt-in Live Integration Test

    /// Live integration test against Internet Archive public domain catalog.
    /// Run explicitly by setting `LISEUSE_RUN_LIVE_IA_TESTS=1` in the test environment.
    func testLiveInternetArchivePublicDomainBookDownload() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["LISEUSE_RUN_LIVE_IA_TESTS"] == "1",
            "Set LISEUSE_RUN_LIVE_IA_TESTS=1 to run live Internet Archive integration test"
        )

        let connector = InternetArchiveConnector()
        let downloader = SecureBookDownloader()

        let results = try await connector.search(
            query: "Alice's Adventures in Wonderland Lewis Carroll",
            frenchOnly: false
        )
        XCTAssertFalse(results.isEmpty, "Expected public domain search results from Internet Archive")

        var downloadedPayload: DownloadedBookPayload?
        for candidate in results.prefix(5) {
            let options = try await connector.resolveDownloadOptions(for: candidate)
            guard let preferred = options.first else {
                continue
            }
            if let payload = try? await downloader.downloadBook(
                from: preferred.url,
                allowedHosts: connector.allowedHosts,
                suggestedTitle: candidate.title
            ) {
                downloadedPayload = payload
                break
            }
        }

        let payload = try XCTUnwrap(
            downloadedPayload,
            "Expected at least one downloadable public domain EPUB/PDF from Internet Archive"
        )
        XCTAssertFalse(payload.data.isEmpty)
        XCTAssertTrue(["epub", "pdf"].contains(payload.fileExtension))
    }
}
