import XCTest
@testable import Liseuse

final class LiseuseScaffoldTests: XCTestCase {
    func testEditorialPaletteHexValues() {
        XCTAssertEqual(EditorialPalette.papierHex, "#FAF8F4")
        XCTAssertEqual(EditorialPalette.papierRGB, EditorialRGB(red: 0xFA, green: 0xF8, blue: 0xF4))
        XCTAssertEqual(EditorialPalette.papierRGB.hexString, "#FAF8F4")

        XCTAssertEqual(EditorialPalette.sepiaHex, "#F4ECD8")
        XCTAssertEqual(EditorialPalette.sepiaRGB, EditorialRGB(red: 0xF4, green: 0xEC, blue: 0xD8))
        XCTAssertEqual(EditorialPalette.sepiaRGB.hexString, "#F4ECD8")

        XCTAssertEqual(EditorialPalette.nuitHex, "#141413")
        XCTAssertEqual(EditorialPalette.nuitRGB, EditorialRGB(red: 0x14, green: 0x14, blue: 0x13))
        XCTAssertEqual(EditorialPalette.nuitRGB.hexString, "#141413")

        XCTAssertEqual(EditorialPalette.encreHex, "#1C1B18")
        XCTAssertEqual(EditorialPalette.encreRGB, EditorialRGB(red: 0x1C, green: 0x1B, blue: 0x18))
        XCTAssertEqual(EditorialPalette.encreRGB.hexString, "#1C1B18")

        XCTAssertEqual(ReadingTheme.allCases, [.papier, .sepia, .nuit])

        XCTAssertEqual(ReadingTheme.papier.displayName, "Papier")
        XCTAssertEqual(ReadingTheme.papier.backgroundHex, "#FAF8F4")
        XCTAssertEqual(ReadingTheme.papier.backgroundRGB, EditorialPalette.papierRGB)
        XCTAssertEqual(ReadingTheme.papier.foregroundHex, "#1C1B18")
        XCTAssertEqual(ReadingTheme.papier.foregroundRGB, EditorialPalette.encreRGB)

        XCTAssertEqual(ReadingTheme.sepia.displayName, "Sépia")
        XCTAssertEqual(ReadingTheme.sepia.backgroundHex, "#F4ECD8")
        XCTAssertEqual(ReadingTheme.sepia.backgroundRGB, EditorialPalette.sepiaRGB)
        XCTAssertEqual(ReadingTheme.sepia.foregroundHex, "#1C1B18")
        XCTAssertEqual(ReadingTheme.sepia.foregroundRGB, EditorialPalette.encreRGB)

        XCTAssertEqual(ReadingTheme.nuit.displayName, "Nuit")
        XCTAssertEqual(ReadingTheme.nuit.backgroundHex, "#141413")
        XCTAssertEqual(ReadingTheme.nuit.backgroundRGB, EditorialPalette.nuitRGB)
        XCTAssertEqual(ReadingTheme.nuit.foregroundHex, "#EDEAE2")
        XCTAssertEqual(ReadingTheme.nuit.foregroundRGB, EditorialPalette.encreNuitRGB)
    }

    func testAppSectionsOrderAndFrenchTitles() {
        let sections = AppSection.allCases
        XCTAssertEqual(sections.count, 4)
        XCTAssertEqual(
            sections.map(\.title),
            ["Bibliothèque", "Sources", "Statistiques", "Réglages"]
        )
        XCTAssertEqual(Set(sections.map(\.id)).count, 4)

        for section in sections {
            XCTAssertFalse(section.systemImage.isEmpty, "Missing SF Symbol for \(section.rawValue)")
            XCTAssertFalse(section.emptyStateTitle.isEmpty, "Missing emptyStateTitle for \(section.rawValue)")
            XCTAssertFalse(section.emptyStateDescription.isEmpty, "Missing emptyStateDescription for \(section.rawValue)")
        }
    }

    func testInfoPlistFrenchAndPDFConfiguration() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary, "Host app Info.plist dictionary must be present")

        XCTAssertEqual(info["CFBundleDevelopmentRegion"] as? String, "fr")
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)

        let minimumOSVersion = try XCTUnwrap(
            info["MinimumOSVersion"] as? String,
            "MinimumOSVersion must be present in Info.plist"
        )
        let majorVersionComponent = try XCTUnwrap(
            minimumOSVersion.split(separator: ".").first,
            "MinimumOSVersion '\(minimumOSVersion)' must contain a major version component"
        )
        let majorVersion = try XCTUnwrap(
            Int(majorVersionComponent),
            "MinimumOSVersion major version '\(majorVersionComponent)' must be an integer"
        )
        XCTAssertGreaterThanOrEqual(
            majorVersion,
            18,
            "MinimumOSVersion must be iOS 18.0 or newer, got '\(minimumOSVersion)'"
        )

        let documentTypes = try XCTUnwrap(
            info["CFBundleDocumentTypes"] as? [[String: Any]],
            "CFBundleDocumentTypes must declare PDF support"
        )
        let supportsPDF = documentTypes.contains { entry in
            let types = entry["LSItemContentTypes"] as? [String] ?? []
            return types.contains("com.adobe.pdf")
        }
        XCTAssertTrue(supportsPDF, "CFBundleDocumentTypes must include com.adobe.pdf")

        let supportsEPUB = documentTypes.contains { entry in
            let types = entry["LSItemContentTypes"] as? [String] ?? []
            return types.contains("org.idpf.epub-container")
        }
        XCTAssertTrue(supportsEPUB, "CFBundleDocumentTypes must include org.idpf.epub-container")

        let ats = try XCTUnwrap(
            info["NSAppTransportSecurity"] as? [String: Any],
            "NSAppTransportSecurity must be explicitly configured"
        )
        let allowsArbitraryLoads = ats["NSAllowsArbitraryLoads"] as? Bool
        XCTAssertEqual(allowsArbitraryLoads, false, "NSAllowsArbitraryLoads must be false")

        if let plugInsURL = Bundle.main.builtInPlugInsURL,
           FileManager.default.fileExists(atPath: plugInsURL.path) {
            let contents = try FileManager.default.contentsOfDirectory(
                at: plugInsURL,
                includingPropertiesForKeys: nil
            )
            let appExtensions = contents.filter { $0.pathExtension.lowercased() == "appex" }
            XCTAssertTrue(appExtensions.isEmpty, "Single-target AltStore app must not embed .appex extensions")
        }
    }
}
