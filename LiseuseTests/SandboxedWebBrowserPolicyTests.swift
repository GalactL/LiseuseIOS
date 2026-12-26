import Foundation
import XCTest
@testable import Liseuse

final class SandboxedWebBrowserPolicyTests: XCTestCase {
    func testExactHostAndSubdomainAllowed() {
        let allowedHosts = ["ebooksgratuits.com"]

        let exactURL = URL(string: "https://ebooksgratuits.com/ebooks.php")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: exactURL,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            .allow
        )

        let beqURL = URL(string: "https://beq.ebooksgratuits.com/catalogue.htm")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: beqURL,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            .allow
        )

        let nestedSubdomainURL = URL(string: "https://sub.ebooksgratuits.com/page")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: nestedSubdomainURL,
                isMainFrame: false,
                allowedHosts: allowedHosts
            ),
            .allow
        )
    }

    func testFalseSuffixSpoofDomainsBlockedWithBlockedHostAndFrenchMessage() {
        let archiveSpoof = URL(string: "https://evil-archive.org/download/book")!
        let archiveOutcome = SandboxedWebBrowserPolicy.evaluateNavigationAction(
            url: archiveSpoof,
            isMainFrame: true,
            allowedHosts: ["archive.org"]
        )
        XCTAssertEqual(
            archiveOutcome,
            .block(
                reason: WebSourceError.blockedDomain("evil-archive.org").localizedDescription,
                blockedHost: "evil-archive.org"
            )
        )

        let gallicaSpoof = URL(string: "https://fake-gallica.bnf.fr/ark:/12148/test")!
        let gallicaOutcome = SandboxedWebBrowserPolicy.evaluateNavigationAction(
            url: gallicaSpoof,
            isMainFrame: true,
            allowedHosts: ["gallica.bnf.fr"]
        )
        XCTAssertEqual(
            gallicaOutcome,
            .block(
                reason: WebSourceError.blockedDomain("fake-gallica.bnf.fr").localizedDescription,
                blockedHost: "fake-gallica.bnf.fr"
            )
        )
    }

    func testExternalDomainBlockedOnBothMainFrameAndIframe() {
        let externalURL = URL(string: "https://tracker.external-ads.example/embed")!
        let allowedHosts = ["gallica.bnf.fr"]
        let expected = SandboxedNavigationOutcome.block(
            reason: WebSourceError.blockedDomain("tracker.external-ads.example").localizedDescription,
            blockedHost: "tracker.external-ads.example"
        )

        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: externalURL,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            expected
        )

        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: externalURL,
                isMainFrame: false,
                allowedHosts: allowedHosts
            ),
            expected
        )

        // Empty iframe about:blank is safe on subframe, blocked on main frame
        let aboutBlank = URL(string: "about:blank")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: aboutBlank,
                isMainFrame: false,
                allowedHosts: allowedHosts
            ),
            .allow
        )
        if case .block = SandboxedWebBrowserPolicy.evaluateNavigationAction(
            url: aboutBlank,
            isMainFrame: true,
            allowedHosts: allowedHosts
        ) {
            // Expected
        } else {
            XCTFail("about:blank must be blocked on main frame")
        }
    }

    func testNonHTTPSUserinfoAndLocalPrivateBlockedOnMainFrameAndIframe() {
        let allowedHosts = ["archive.org", "localhost", "127.0.0.1", "192.168.1.1"]

        let blockedCases: [(String, WebSourceError)] = [
            ("http://archive.org/details/book", .nonHTTPSURL),
            ("file:///etc/passwd", .nonHTTPSURL),
            ("javascript:alert(1)", .nonHTTPSURL),
            ("data:text/html,<h1>x</h1>", .nonHTTPSURL),
            ("https://user:pass@archive.org/details/book", .credentialsInURL),
            ("https://localhost/admin", .localOrPrivateHost),
            ("https://127.0.0.1/secret", .localOrPrivateHost),
            ("https://192.168.1.1/router", .localOrPrivateHost),
            ("https://[::1]/loopback", .localOrPrivateHost)
        ]

        for (rawURL, expectedError) in blockedCases {
            guard let url = URL(string: rawURL) else {
                XCTFail("Fixture URL failed to construct: \(rawURL)")
                continue
            }

            for isMainFrame in [true, false] {
                let outcome = SandboxedWebBrowserPolicy.evaluateNavigationAction(
                    url: url,
                    isMainFrame: isMainFrame,
                    allowedHosts: allowedHosts
                )
                switch outcome {
                case .block(let reason, _):
                    XCTAssertEqual(
                        reason,
                        expectedError.localizedDescription,
                        "Wrong error for \(rawURL) (isMainFrame=\(isMainFrame))"
                    )
                default:
                    XCTFail("Expected .block for \(rawURL) (isMainFrame=\(isMainFrame)), got \(outcome)")
                }
            }
        }
    }

    func testDirectEPUBAndPDFLinksPromptImportOnAllowedHostOnly() {
        let allowedHosts = ["beq.ebooksgratuits.com", "ebooksgratuits.com"]

        let epubURL = URL(string: "https://beq.ebooksgratuits.com/classiques/Verne-Voyage.epub")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: epubURL,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            .promptBookImport(url: epubURL, format: .epub)
        )

        let pdfURL = URL(string: "https://beq.ebooksgratuits.com/classiques/Balzac-Goriot.PDF")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: pdfURL,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            .promptBookImport(url: pdfURL, format: .pdf)
        )

        // Direct book URL on an unauthorized host must still be blocked
        let offHostEPUB = URL(string: "https://untrusted.example/book.epub")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: offHostEPUB,
                isMainFrame: true,
                allowedHosts: allowedHosts
            ),
            .block(
                reason: WebSourceError.blockedDomain("untrusted.example").localizedDescription,
                blockedHost: "untrusted.example"
            )
        )
    }

    func testNavigationResponseDetectsEPUBAndPDFMIMETypesAndBlocksOffHostResponses() {
        let allowedHosts = ["fr.wikisource.org", "ws-export.wmcloud.org"]

        let epubExportURL = URL(string: "https://ws-export.wmcloud.org/?format=epub&page=Candide")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: epubExportURL,
                mimeType: "application/epub+zip; charset=utf-8",
                allowedHosts: allowedHosts
            ),
            .promptBookImport(url: epubExportURL, format: .epub)
        )

        let pdfExportURL = URL(string: "https://ws-export.wmcloud.org/?format=pdf&page=Candide")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: pdfExportURL,
                mimeType: "application/pdf",
                allowedHosts: allowedHosts
            ),
            .promptBookImport(url: pdfExportURL, format: .pdf)
        )

        let htmlPageURL = URL(string: "https://fr.wikisource.org/wiki/Candide")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: htmlPageURL,
                mimeType: "text/html",
                allowedHosts: allowedHosts
            ),
            .allow
        )

        let offHostResponseURL = URL(string: "https://cdn-tierce.example/Candide.epub")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: offHostResponseURL,
                mimeType: "application/epub+zip",
                allowedHosts: allowedHosts
            ),
            .block(
                reason: WebSourceError.downloadRedirectBlocked("cdn-tierce.example").localizedDescription,
                blockedHost: "cdn-tierce.example"
            )
        )

        let nonHTTPSResponseURL = URL(string: "http://ws-export.wmcloud.org/?format=pdf&page=Candide")!
        XCTAssertEqual(
            SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: nonHTTPSResponseURL,
                mimeType: "application/pdf",
                allowedHosts: allowedHosts
            ),
            .block(
                reason: WebSourceError.nonHTTPSURL.localizedDescription,
                blockedHost: "ws-export.wmcloud.org"
            )
        )
    }
}
