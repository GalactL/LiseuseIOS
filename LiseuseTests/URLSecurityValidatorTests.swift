import Foundation
import XCTest
@testable import Liseuse

final class URLSecurityValidatorTests: XCTestCase {
    // MARK: - Host Normalization & Input Parsing

    func testNormalizeHostHandlesCaseWhitespaceFQDNDotAndIPv6Brackets() {
        XCTAssertEqual(URLSecurityValidator.normalizeHost("  ARCHIVE.ORG.  "), "archive.org")
        XCTAssertEqual(URLSecurityValidator.normalizeHost("IA801400.US.ARCHIVE.ORG."), "ia801400.us.archive.org")
        XCTAssertEqual(URLSecurityValidator.normalizeHost("[::1]"), "::1")
        XCTAssertEqual(URLSecurityValidator.normalizeHost("  [FE80::1]  "), "fe80::1")
        XCTAssertEqual(URLSecurityValidator.normalizeHost("   "), "")
    }

    func testParseAllowedHostsInputExtractsNormalizesAndDeduplicatesInOrder() {
        let input = """
          ARCHIVE.ORG, *.ebooksgratuits.com
        https://gallica.bnf.fr/accueil/fr/content/accueil-fr
        beq.ebooksgratuits.com/index.htm   archive.org.
        ,   ,
        fr.wikisource.org:443
        """

        let parsed = URLSecurityValidator.parseAllowedHostsInput(input)
        XCTAssertEqual(
            parsed,
            [
                "archive.org",
                "ebooksgratuits.com",
                "gallica.bnf.fr",
                "beq.ebooksgratuits.com",
                "fr.wikisource.org"
            ]
        )

        XCTAssertEqual(URLSecurityValidator.parseAllowedHostsInput("   \n , \t "), [])
    }

    // MARK: - Valid Public HTTPS URLs

    func testValidateHTTPSURLAcceptsValidPublicURLs() throws {
        let simple = try URLSecurityValidator.validateHTTPSURL("https://archive.org/download/book/file.epub")
        XCTAssertEqual(simple.scheme?.lowercased(), "https")
        XCTAssertEqual(simple.host?.lowercased(), "archive.org")

        let trimmedAndUpperScheme = try URLSecurityValidator.validateHTTPSURL("  HTTPS://Gallica.BnF.FR:443/ark:/12148/bpt6k123  ")
        XCTAssertEqual(trimmedAndUpperScheme.host?.lowercased(), "gallica.bnf.fr")

        // '@' inside query string is allowed (only authority userinfo is forbidden).
        let withEmailInQuery = try URLSecurityValidator.validateHTTPSURL("https://archive.org/search?contact=reader@example.org")
        XCTAssertEqual(withEmailInQuery.host?.lowercased(), "archive.org")

        // Public IPv4 and public IPv6 literals are allowed when no allowedHosts restriction is set.
        let publicIPv4 = try URLSecurityValidator.validateHTTPSURL("https://93.184.216.34/book.pdf")
        XCTAssertEqual(publicIPv4.host, "93.184.216.34")

        let publicIPv4Boundary1 = try URLSecurityValidator.validateHTTPSURL("https://172.32.0.1/book.pdf")
        XCTAssertEqual(publicIPv4Boundary1.host, "172.32.0.1")

        let publicIPv4Boundary2 = try URLSecurityValidator.validateHTTPSURL("https://100.128.0.1/book.pdf")
        XCTAssertEqual(publicIPv4Boundary2.host, "100.128.0.1")

        let publicIPv6 = try URLSecurityValidator.validateHTTPSURL("https://[2606:2800:220:1:248:1893:25c8:1946]/book.epub")
        XCTAssertNotNil(publicIPv6.host)
    }

    // MARK: - Scheme & Malformed Rejection

    func testValidateHTTPSURLRejectsNonHTTPSSchemesAndMalformedInputs() {
        let nonHTTPSCases = [
            "http://archive.org/book.epub",
            "HTTP://gallica.bnf.fr/book.pdf",
            "file:///etc/passwd",
            "ftp://archive.org/book.pdf",
            "javascript:alert(1)",
            "data:text/html,<h1>Hi</h1>"
        ]

        for candidate in nonHTTPSCases {
            XCTAssertThrowsError(
                try URLSecurityValidator.validateHTTPSURL(candidate),
                "Expected nonHTTPSURL for \(candidate)"
            ) { error in
                XCTAssertEqual(error as? WebSourceError, .nonHTTPSURL, "Unexpected error for \(candidate)")
            }
        }

        let invalidCases = [
            "",
            "   ",
            "not a url",
            "https://",
            "https:///only-path",
            "://missing-scheme.org"
        ]

        for candidate in invalidCases {
            XCTAssertThrowsError(
                try URLSecurityValidator.validateHTTPSURL(candidate),
                "Expected invalidURL for \(candidate)"
            ) { error in
                XCTAssertEqual(error as? WebSourceError, .invalidURL, "Unexpected error for \(candidate)")
            }
        }
    }

    // MARK: - Credentials / Userinfo Rejection

    func testValidateHTTPSURLRejectsCredentialsInURL() {
        let credentialURLs = [
            "https://user:pass@archive.org/book.epub",
            "https://user@archive.org/book.pdf",
            "https://@archive.org/book.pdf",
            "https://user%40domain:secret@archive.org/book.epub"
        ]

        for candidate in credentialURLs {
            XCTAssertThrowsError(
                try URLSecurityValidator.validateHTTPSURL(candidate),
                "Expected credentialsInURL for \(candidate)"
            ) { error in
                XCTAssertEqual(error as? WebSourceError, .credentialsInURL, "Unexpected error for \(candidate)")
            }
        }
    }

    // MARK: - Anti-SSRF (Local / Private / Obfuscated Hosts)

    func testIsLocalOrPrivateHostBlocksAllLocalPrivateAndObfuscatedTargets() {
        let blockedHosts = [
            "",
            "   ",
            "localhost",
            "LOCALHOST.",
            "sub.localhost",
            "printer.local",
            "service.internal",
            "router.home.arpa",
            "intranet",
            // IPv4 private, loopback, link-local, CGNAT, multicast, reserved
            "127.0.0.1",
            "127.12.34.56",
            "0.0.0.0",
            "0.1.2.3",
            "10.0.0.1",
            "10.255.255.254",
            "172.16.0.1",
            "172.31.255.254",
            "192.168.1.10",
            "169.254.169.254",
            "100.64.0.1",
            "100.127.255.254",
            "192.0.0.1",
            "192.0.2.1",
            "198.18.0.1",
            "198.19.255.254",
            "224.0.0.1",
            "240.0.0.1",
            "255.255.255.255",
            // IPv6 private, loopback, link-local, multicast, discard, mapped/NAT64
            "::1",
            "[::1]",
            "::",
            "[::]",
            "fe80::1",
            "[fe80::1]",
            "fe80::1%en0",
            "[fe80::1%25en0]",
            "fc00::1",
            "[fc00::1]",
            "fd12::1",
            "[fd12::1]",
            "ff02::1",
            "100::1",
            "::ffff:127.0.0.1",
            "[::ffff:127.0.0.1]",
            "::ffff:192.168.1.1",
            "[::ffff:192.168.1.1]",
            "64:ff9b::127.0.0.1",
            // Obfuscated IPv4 (decimal integer, hex, octal, shorthand)
            "2130706433",
            "0x7f000001",
            "0177.0.0.1",
            "0x7f.0.0.1",
            "127.1",
            "127.0.1",
            "0135.270.330.42"
        ]

        for host in blockedHosts {
            XCTAssertTrue(
                URLSecurityValidator.isLocalOrPrivateHost(host),
                "Expected isLocalOrPrivateHost to reject \(host)"
            )
        }

        let allowedHosts = [
            "archive.org",
            "ia801400.us.archive.org",
            "93.184.216.34",
            "1.1.1.1",
            "172.15.255.255",
            "172.32.0.1",
            "100.63.255.255",
            "100.128.0.1",
            "2606:2800:220:1:248:1893:25c8:1946",
            "123.example.com"
        ]

        for host in allowedHosts {
            XCTAssertFalse(
                URLSecurityValidator.isLocalOrPrivateHost(host),
                "Expected isLocalOrPrivateHost to allow \(host)"
            )
        }
    }

    func testValidateHTTPSURLRejectsLocalPrivateAndObfuscatedURLs() {
        let ssrfURLs = [
            "https://localhost/book.pdf",
            "https://sub.localhost/book.pdf",
            "https://printer.local/book.pdf",
            "https://service.internal/book.pdf",
            "https://127.0.0.1/book.pdf",
            "https://127.12.34.56/book.pdf",
            "https://0.0.0.0/book.pdf",
            "https://10.0.0.1/book.pdf",
            "https://172.16.0.1/book.pdf",
            "https://172.31.255.254/book.pdf",
            "https://192.168.1.10/book.pdf",
            "https://169.254.169.254/latest/meta-data/",
            "https://100.64.0.1/book.pdf",
            "https://[::1]/book.pdf",
            "https://[::]/book.pdf",
            "https://[fe80::1]/book.pdf",
            "https://[fe80::1%25en0]/book.pdf",
            "https://[fc00::1]/book.pdf",
            "https://[fd12::1]/book.pdf",
            "https://[::ffff:127.0.0.1]/book.pdf",
            "https://[::ffff:192.168.1.1]/book.pdf",
            "https://2130706433/book.pdf",
            "https://0x7f000001/book.pdf",
            "https://0177.0.0.1/book.pdf",
            "https://127.1/book.pdf"
        ]

        for urlString in ssrfURLs {
            XCTAssertThrowsError(
                try URLSecurityValidator.validateHTTPSURL(urlString),
                "Expected localOrPrivateHost for \(urlString)"
            ) { error in
                XCTAssertEqual(error as? WebSourceError, .localOrPrivateHost, "Unexpected error for \(urlString)")
            }
        }
    }

    // MARK: - Strict Allowed Hosts Matching

    func testHostMatchesAllowedHostsPreventsSuffixSpoofing() {
        let allowed = ["archive.org"]

        XCTAssertTrue(URLSecurityValidator.hostMatchesAllowedHosts("archive.org", allowedHosts: allowed))
        XCTAssertTrue(URLSecurityValidator.hostMatchesAllowedHosts("ARCHIVE.ORG", allowedHosts: allowed))
        XCTAssertTrue(URLSecurityValidator.hostMatchesAllowedHosts("ia801400.us.archive.org", allowedHosts: allowed))
        XCTAssertTrue(URLSecurityValidator.hostMatchesAllowedHosts("archive.org.", allowedHosts: allowed))

        XCTAssertFalse(URLSecurityValidator.hostMatchesAllowedHosts("evil-archive.org", allowedHosts: allowed))
        XCTAssertFalse(URLSecurityValidator.hostMatchesAllowedHosts("notarchive.org", allowedHosts: allowed))
        XCTAssertFalse(URLSecurityValidator.hostMatchesAllowedHosts("archive.org.evil.com", allowedHosts: allowed))
        XCTAssertFalse(URLSecurityValidator.hostMatchesAllowedHosts("example.com", allowedHosts: allowed))
        XCTAssertFalse(URLSecurityValidator.hostMatchesAllowedHosts("archive.org", allowedHosts: []))
    }

    func testValidateHTTPSURLWithAllowedHostsThrowsBlockedDomainOnMismatch() throws {
        let allowed = ["archive.org"]

        let validSubdomain = try URLSecurityValidator.validateHTTPSURL(
            "https://ia801400.us.archive.org/12/items/book/book.epub",
            allowedHosts: allowed
        )
        XCTAssertEqual(validSubdomain.host, "ia801400.us.archive.org")

        XCTAssertThrowsError(
            try URLSecurityValidator.validateHTTPSURL(
                "https://evil-archive.org/book.epub",
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .blockedDomain("evil-archive.org"))
        }

        XCTAssertThrowsError(
            try URLSecurityValidator.validateHTTPSURL(
                "https://archive.org.evil.com/book.epub",
                allowedHosts: allowed
            )
        ) { error in
            XCTAssertEqual(error as? WebSourceError, .blockedDomain("archive.org.evil.com"))
        }
    }

    // MARK: - Curated French Presets

    func testRecommendedFrenchSourcesPresetsAreValidHTTPSAndUnique() throws {
        let presets = RecommendedFrenchSources.all
        XCTAssertEqual(presets.count, 5)
        XCTAssertEqual(Set(presets.map(\.id)).count, 5)

        for preset in presets {
            let validatedURL = try URLSecurityValidator.validateHTTPSURL(
                preset.baseURLString,
                allowedHosts: preset.allowedHosts
            )
            XCTAssertEqual(validatedURL.scheme, "https")

            let webSource = preset.makeWebSource()
            XCTAssertEqual(webSource.name, preset.name)
            XCTAssertEqual(webSource.baseURLString, preset.baseURLString)
            XCTAssertEqual(webSource.allowedHosts, preset.allowedHosts)
            XCTAssertTrue(webSource.isEnabled)
            XCTAssertFalse(webSource.isBuiltIn)
        }
    }
}
