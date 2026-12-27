import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Liseuse

final class LiquidGlassAndAppearanceTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.galactl.liseuse.tests.appearance.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)

        let fileManager = FileManager.default
        tempRootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("liseuse-appearance-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        try fileManager.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let suiteName {
            userDefaults?.removePersistentDomain(forName: suiteName)
        }
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        userDefaults = nil
        suiteName = nil
        tempRootDirectory = nil
        vaultDirectory = nil
        try super.tearDownWithError()
    }

    private func assertColor(
        _ color: Color,
        matchesHex hex: UInt32,
        opacity expectedAlpha: Double = 1.0,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        XCTAssertTrue(uiColor.getRed(&r, green: &g, blue: &b, alpha: &a), file: file, line: line)

        let expectedR = Double((hex >> 16) & 0xFF) / 255.0
        let expectedG = Double((hex >> 8) & 0xFF) / 255.0
        let expectedB = Double(hex & 0xFF) / 255.0

        XCTAssertEqual(Double(r), expectedR, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(Double(g), expectedG, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(Double(b), expectedB, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(Double(a), expectedAlpha, accuracy: 0.01, file: file, line: line)
    }

    private func makeUTCDate(hour: Int, minute: Int) throws -> (Date, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: 2026,
            month: 12,
            day: 26,
            hour: hour,
            minute: minute
        )
        let date = try XCTUnwrap(calendar.date(from: components))
        return (date, calendar)
    }

    // MARK: - AppAppearanceMode, Radii, Layout & Palettes

    func testAppAppearanceModePropertiesAndCodableRoundTrip() throws {
        XCTAssertEqual(AppAppearanceMode.allCases, [.light, .dark])

        XCTAssertEqual(AppAppearanceMode.light.id, "light")
        XCTAssertEqual(AppAppearanceMode.light.displayName, "Clair")
        XCTAssertEqual(AppAppearanceMode.light.colorScheme, .light)

        XCTAssertEqual(AppAppearanceMode.dark.id, "dark")
        XCTAssertEqual(AppAppearanceMode.dark.displayName, "Sombre")
        XCTAssertEqual(AppAppearanceMode.dark.colorScheme, .dark)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for mode in AppAppearanceMode.allCases {
            let encoded = try encoder.encode(mode)
            let decoded = try decoder.decode(AppAppearanceMode.self, from: encoded)
            XCTAssertEqual(decoded, mode)
        }
    }

    func testLiquidGlassRadiiAndLayoutCalculations() {
        XCTAssertEqual(LiquidGlassRadii.tabBar, 32)
        XCTAssertEqual(LiquidGlassRadii.heroCard, 24)
        XCTAssertEqual(LiquidGlassRadii.hudCapsule, 24)
        XCTAssertEqual(LiquidGlassRadii.sheet, 24)
        XCTAssertEqual(LiquidGlassRadii.detailsDrawer, 28)
        XCTAssertEqual(LiquidGlassRadii.alert, 22)
        XCTAssertEqual(LiquidGlassRadii.actionSheet, 22)
        XCTAssertEqual(LiquidGlassRadii.card, 20)
        XCTAssertEqual(LiquidGlassRadii.sectionCard, 18)
        XCTAssertEqual(LiquidGlassRadii.innerRow, 12)
        XCTAssertEqual(LiquidGlassRadii.input, 12)
        XCTAssertEqual(LiquidGlassRadii.segmentedTrack, 12)
        XCTAssertEqual(LiquidGlassRadii.cover, 10)
        XCTAssertEqual(LiquidGlassRadii.coverCompact, 7)
        XCTAssertEqual(LiquidGlassRadii.tabBarHeight, 62)
        XCTAssertEqual(LiquidGlassRadii.tabBarMaxWidth, 460)
        XCTAssertEqual(LiquidGlassRadii.selectionBarHeight, 58)
        XCTAssertEqual(LiquidGlassRadii.selectionBarMaxWidth, 332)

        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: -4), 10)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: 0), 10)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: 15), 16)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: 21), 16)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: 22), 22)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: 34), 22)
        XCTAssertEqual(LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: .nan), 10)

        XCTAssertEqual(LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 0), 92)
        XCTAssertEqual(LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 21), 98)
        XCTAssertEqual(LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 34), 104)
        XCTAssertEqual(LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: .infinity), 92)
    }

    func testLiquidGlassPaletteLightAndDarkTokens() {
        let light = LiquidGlassPalette.forMode(.light)
        let dark = LiquidGlassPalette.forMode(.dark)

        XCTAssertEqual(light, .light)
        XCTAssertEqual(dark, .dark)
        XCTAssertNotEqual(light, dark)
        XCTAssertFalse(light.isDark)
        XCTAssertTrue(dark.isDark)

        assertColor(light.canvasBg, matchesHex: 0xE6ECF4)
        assertColor(light.canvasBaseBottom, matchesHex: 0xE6ECF4)
        assertColor(light.textPrimary, matchesHex: 0x1D1D1F)
        assertColor(light.textSecondary, matchesHex: 0x464A54)
        assertColor(light.accentFill, matchesHex: 0x007AFF)
        assertColor(light.accentButtonBg, matchesHex: 0x0066D6)
        assertColor(light.accentButtonText, matchesHex: 0xFFFFFF)
        assertColor(light.accentText, matchesHex: 0x00469E)
        assertColor(light.destructive, matchesHex: 0x9C190C)
        assertColor(light.favoriteStar, matchesHex: 0xF5B800)
        assertColor(light.favoriteStarStroke, matchesHex: 0xC98A00)
        assertColor(light.bookmarkGold, matchesHex: 0x875C0C)
        assertColor(light.reducedTransparencyBg, matchesHex: 0xF2F2F7)
        assertColor(light.reducedTransparencyCardBg, matchesHex: 0xFFFFFF)
        assertColor(light.reducedTransparencyNavBg, matchesHex: 0xFFFFFF)
        assertColor(light.reducedTransparencyActivePillBg, matchesHex: 0xDCE9FA)

        assertColor(dark.canvasBg, matchesHex: 0x0E1117)
        assertColor(dark.canvasBaseBottom, matchesHex: 0x0E1117)
        assertColor(dark.textPrimary, matchesHex: 0xF5F5F7)
        assertColor(dark.textSecondary, matchesHex: 0xBFC0C7)
        assertColor(dark.accentFill, matchesHex: 0x0A84FF)
        assertColor(dark.accentButtonBg, matchesHex: 0x006CE6)
        assertColor(dark.accentButtonText, matchesHex: 0xFFFFFF)
        assertColor(dark.accentText, matchesHex: 0x64D2FF)
        assertColor(dark.destructive, matchesHex: 0xFF8C84)
        assertColor(dark.favoriteStar, matchesHex: 0xFFD60A)
        assertColor(dark.bookmarkGold, matchesHex: 0xE5B84B)
        assertColor(dark.reducedTransparencyBg, matchesHex: 0x14151A)
        assertColor(dark.reducedTransparencyCardBg, matchesHex: 0x222530)
        assertColor(dark.reducedTransparencyNavBg, matchesHex: 0x1E2028)
        assertColor(dark.reducedTransparencyActivePillBg, matchesHex: 0x2A3244)
    }

    func testReaderGlassPaletteForAllThemes() {
        let papier = ReaderGlassPalette.forTheme(.papier)
        let sepia = ReaderGlassPalette.forTheme(.sepia)
        let nuit = ReaderGlassPalette.forTheme(.nuit)

        XCTAssertEqual(papier.theme, .papier)
        XCTAssertFalse(papier.isDark)
        XCTAssertEqual(papier.colorScheme, .light)
        assertColor(papier.textPrimary, matchesHex: 0x1C1B18)
        assertColor(papier.accentFill, matchesHex: 0x007AFF)
        assertColor(papier.accentText, matchesHex: 0x0055B8)
        assertColor(papier.reducedTransparencyBg, matchesHex: 0xFFFFFF)

        XCTAssertEqual(sepia.theme, .sepia)
        XCTAssertFalse(sepia.isDark)
        XCTAssertEqual(sepia.colorScheme, .light)
        assertColor(sepia.textPrimary, matchesHex: 0x1C1B18)
        assertColor(sepia.accentButtonBg, matchesHex: 0x0060C9)
        assertColor(sepia.accentText, matchesHex: 0x0050B3)
        assertColor(sepia.reducedTransparencyBg, matchesHex: 0xFAF3E3)

        XCTAssertEqual(nuit.theme, .nuit)
        XCTAssertTrue(nuit.isDark)
        XCTAssertEqual(nuit.colorScheme, .dark)
        assertColor(nuit.textPrimary, matchesHex: 0xEDEAE2)
        assertColor(nuit.accentFill, matchesHex: 0x0A84FF)
        assertColor(nuit.accentText, matchesHex: 0x64D2FF)
        assertColor(nuit.destructive, matchesHex: 0xFF8078)
        assertColor(nuit.reducedTransparencyBg, matchesHex: 0x222220)
    }

    // MARK: - AppThemeSyncPolicy & AppAppearanceStore

    func testAppThemeSyncPolicyMatrix() {
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .dark, current: nil), .nuit)
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .dark, current: .papier), .nuit)
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .dark, current: .sepia), .sepia)
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .dark, current: .nuit), .nuit)

        XCTAssertNil(AppThemeSyncPolicy.syncedReadingTheme(for: .light, current: nil))
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .light, current: .papier), .papier)
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .light, current: .sepia), .sepia)
        XCTAssertEqual(AppThemeSyncPolicy.syncedReadingTheme(for: .light, current: .nuit), .papier)

        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .dark, current: .papier), .nuit)
        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .dark, current: .sepia), .sepia)
        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .dark, current: .nuit), .nuit)

        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .light, current: .nuit), .papier)
        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .light, current: .sepia), .sepia)
        XCTAssertEqual(AppThemeSyncPolicy.syncedDefaultReaderTheme(for: .light, current: .papier), .papier)
    }

    @MainActor
    func testAppAppearanceStorePersistenceAndLibraryThemeSync() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vaultDir = vaultDirectory!
        let libraryStore = LibraryStore(
            vaultFactory: { try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore) },
            vaultResetter: { try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore) }
        )

        let bookNilTheme = try XCTUnwrap(
            libraryStore.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Nil"), fileExtension: "pdf")
        )
        let bookPapier = try XCTUnwrap(
            libraryStore.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre Papier"), fileExtension: "pdf")
        )
        let bookSepia = try XCTUnwrap(
            libraryStore.importData(EPUBTestFixture.makeEPUB(title: "Livre Sépia", chapterCount: 2), fileExtension: "epub")
        )

        libraryStore.savePDFReadingState(
            bookID: bookPapier.id,
            currentPageIndex: 0,
            preferredTheme: .papier,
            autoCropMargins: false
        )
        libraryStore.saveEPUBReadingState(
            bookID: bookSepia.id,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            preferredTheme: .sepia
        )

        let appearanceStore = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertEqual(appearanceStore.mode, .light)
        XCTAssertEqual(appearanceStore.colorScheme, .light)
        XCTAssertEqual(appearanceStore.palette, .light)

        // Switching to dark persists and syncs library reader themes
        appearanceStore.setMode(.dark, syncing: libraryStore)
        XCTAssertEqual(appearanceStore.mode, .dark)
        XCTAssertEqual(appearanceStore.colorScheme, .dark)
        XCTAssertEqual(appearanceStore.palette, .dark)
        XCTAssertEqual(userDefaults.string(forKey: AppAppearanceStore.appearanceModeKey), "dark")

        XCTAssertEqual(libraryStore.readerPreferences.theme, .nuit)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookNilTheme.id }?.preferredTheme, .nuit)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookPapier.id }?.preferredTheme, .nuit)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookSepia.id }?.preferredTheme, .sepia)

        // Fresh store restores persisted dark mode
        let reloadedAppearance = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertEqual(reloadedAppearance.mode, .dark)

        // Switching back to light syncs .nuit -> .papier while keeping .sepia
        reloadedAppearance.setMode(.light, syncing: libraryStore)
        XCTAssertEqual(libraryStore.readerPreferences.theme, .papier)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookNilTheme.id }?.preferredTheme, .papier)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookPapier.id }?.preferredTheme, .papier)
        XCTAssertEqual(libraryStore.books.first { $0.id == bookSepia.id }?.preferredTheme, .sepia)
    }

    @MainActor
    func testReducedGlassPreferencePersistenceAndEffectiveResolution() {
        let store = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertFalse(store.isReducedGlassEnabled)
        XCTAssertFalse(store.effectiveReducedGlass(systemReduceTransparency: false))
        XCTAssertTrue(store.effectiveReducedGlass(systemReduceTransparency: true))

        // Enabling persists under isReducedGlassEnabledKey
        store.isReducedGlassEnabled = true
        XCTAssertTrue(userDefaults.bool(forKey: AppAppearanceStore.isReducedGlassEnabledKey))
        XCTAssertTrue(store.effectiveReducedGlass(systemReduceTransparency: false))
        XCTAssertTrue(store.effectiveReducedGlass(systemReduceTransparency: true))

        // Fresh store restores persisted reduced glass toggle
        let reloaded = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertTrue(reloaded.isReducedGlassEnabled)
        XCTAssertTrue(reloaded.effectiveReducedGlass(systemReduceTransparency: false))

        // Disabling persists false
        reloaded.isReducedGlassEnabled = false
        XCTAssertFalse(userDefaults.bool(forKey: AppAppearanceStore.isReducedGlassEnabledKey))
        let reloadedOff = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertFalse(reloadedOff.isReducedGlassEnabled)
        XCTAssertFalse(reloadedOff.effectiveReducedGlass(systemReduceTransparency: false))
    }

    func testAppBackgroundColorPresetPropertiesAndCodableRoundTrip() throws {
        let expected: [(AppBackgroundColorPreset, String, UInt32, UInt32)] = [
            (.ardoise, "Ardoise", 0xE6ECF4, 0x0E1117),
            (.neutre, "Neutre", 0xF2F2F7, 0x121214),
            (.papier, "Papier", 0xF3EDE2, 0x1A1713),
            (.azur, "Azur", 0xDCE8F8, 0x0C1524),
            (.sauge, "Sauge", 0xE1EDE5, 0x0E1914),
            (.lavande, "Lavande", 0xEAE4F6, 0x161221)
        ]

        XCTAssertEqual(AppBackgroundColorPreset.allCases.count, 6)
        XCTAssertEqual(AppBackgroundColorPreset.allCases, expected.map(\.0))

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for (preset, displayName, lightHex, darkHex) in expected {
            XCTAssertEqual(preset.id, preset.rawValue)
            XCTAssertEqual(preset.displayName, displayName)
            XCTAssertEqual(preset.lightHex, lightHex)
            XCTAssertEqual(preset.darkHex, darkHex)
            XCTAssertEqual(preset.hex(for: .light), lightHex)
            XCTAssertEqual(preset.hex(for: .dark), darkHex)
            assertColor(preset.color(for: .light), matchesHex: lightHex)
            assertColor(preset.color(for: .dark), matchesHex: darkHex)
            XCTAssertEqual(rgbaComponents(of: preset.swatchColor(for: .light)).a, 1.0, accuracy: 0.001)
            XCTAssertEqual(rgbaComponents(of: preset.swatchColor(for: .dark)).a, 1.0, accuracy: 0.001)

            let encoded = try encoder.encode(preset)
            let decoded = try decoder.decode(AppBackgroundColorPreset.self, from: encoded)
            XCTAssertEqual(decoded, preset)
        }
    }

    @MainActor
    func testBackgroundPresetPersistenceInAppAppearanceStore() {
        XCTAssertEqual(AppAppearanceStore.backgroundPresetKey, "liseuse.appearance.backgroundPreset")

        let store = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertEqual(store.backgroundPreset, .ardoise)
        assertColor(store.canvasBackgroundColor, matchesHex: 0xE6ECF4)

        for preset in AppBackgroundColorPreset.allCases {
            store.backgroundPreset = preset
            XCTAssertEqual(
                userDefaults.string(forKey: AppAppearanceStore.backgroundPresetKey),
                preset.rawValue
            )

            let reloaded = AppAppearanceStore(userDefaults: userDefaults)
            XCTAssertEqual(reloaded.backgroundPreset, preset)
            assertColor(reloaded.canvasBackgroundColor, matchesHex: preset.lightHex)

            reloaded.setMode(.dark)
            assertColor(reloaded.canvasBackgroundColor, matchesHex: preset.darkHex)
            reloaded.setMode(.light)
        }

        // Invalid persisted raw value gracefully falls back to .ardoise
        userDefaults.set("invalide", forKey: AppAppearanceStore.backgroundPresetKey)
        let fallbackStore = AppAppearanceStore(userDefaults: userDefaults)
        XCTAssertEqual(fallbackStore.backgroundPreset, .ardoise)
    }

    func testAllSolidBackgroundPresetsWCAGAAContrast() {
        for mode in AppAppearanceMode.allCases {
            let palette = LiquidGlassPalette.forMode(mode)
            let checkmarkColor: Color = palette.isDark ? .white : palette.textPrimary

            for preset in AppBackgroundColorPreset.allCases {
                let solidBg = preset.color(for: mode)
                let glassCardBg = composite(palette.glassTint, over: solidBg)
                let glassElevatedBg = composite(palette.glassElevatedTint, over: solidBg)
                let glassNavBg = composite(palette.glassNavTint, over: solidBg)

                for surface in [
                    solidBg,
                    glassCardBg,
                    glassElevatedBg,
                    glassNavBg,
                    palette.reducedTransparencyBg,
                    palette.reducedTransparencyCardBg,
                    palette.reducedTransparencyNavBg,
                    palette.reducedTransparencyActivePillBg
                ] {
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(palette.textPrimary, surface),
                        4.5,
                        "textPrimary failed WCAG AA on \(preset.rawValue) (\(mode.rawValue))"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(palette.textSecondary, surface),
                        4.5,
                        "textSecondary failed WCAG AA on \(preset.rawValue) (\(mode.rawValue))"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(palette.accentText, surface),
                        4.5,
                        "accentText failed WCAG AA on \(preset.rawValue) (\(mode.rawValue))"
                    )
                    XCTAssertGreaterThanOrEqual(
                        contrastRatio(palette.destructive, surface),
                        4.5,
                        "destructive failed WCAG AA on \(preset.rawValue) (\(mode.rawValue))"
                    )
                }

                // Selected checkmark in Settings swatch picker must also meet WCAG AA
                let swatchBg = preset.swatchColor(for: mode)
                XCTAssertGreaterThanOrEqual(
                    contrastRatio(checkmarkColor, swatchBg),
                    4.5,
                    "swatch checkmark failed WCAG AA on \(preset.rawValue) (\(mode.rawValue))"
                )
            }
        }
    }

    func testCrystallineLiquidGlassTokensAndWCAGAAContrast() {
        let light = LiquidGlassPalette.light
        let dark = LiquidGlassPalette.dark

        // Crystal-clear translucent Liquid Glass alphas (strictly <= 0.34, never milky 0.58-0.78)
        assertColor(light.glassTint, matchesHex: 0xFFFFFF, opacity: 0.20)
        assertColor(light.glassElevatedTint, matchesHex: 0xFFFFFF, opacity: 0.30)
        assertColor(light.glassNavTint, matchesHex: 0xFAFCFF, opacity: 0.26)
        assertColor(light.glassBubbleTint, matchesHex: 0xFFFFFF, opacity: 0.32)
        assertColor(light.glassBubbleHighlight, matchesHex: 0xFFFFFF, opacity: 0.92)
        assertColor(light.glassBubbleBorder, matchesHex: 0x0066D6, opacity: 0.24)
        assertColor(light.glassBorder, matchesHex: 0xFFFFFF, opacity: 0.85)
        assertColor(light.glassOuterRim, matchesHex: 0x000000, opacity: 0.08)

        assertColor(dark.glassTint, matchesHex: 0x242A38, opacity: 0.24)
        assertColor(dark.glassElevatedTint, matchesHex: 0x1E2432, opacity: 0.32)
        assertColor(dark.glassNavTint, matchesHex: 0x181E2C, opacity: 0.28)
        assertColor(dark.glassBubbleTint, matchesHex: 0x0A84FF, opacity: 0.24)
        assertColor(dark.glassBubbleHighlight, matchesHex: 0xFFFFFF, opacity: 0.34)
        assertColor(dark.glassBubbleBorder, matchesHex: 0x64D2FF, opacity: 0.42)
        assertColor(dark.glassBorder, matchesHex: 0xFFFFFF, opacity: 0.28)
        assertColor(dark.glassOuterRim, matchesHex: 0xFFFFFF, opacity: 0.10)

        // Prove substantial visual separation between Full Glass translucency (<= 0.34)
        // and Reduced Glass 100% solid opaque surfaces (1.0).
        for palette in [light, dark] {
            for fullGlassTint in [
                palette.glassTint,
                palette.glassElevatedTint,
                palette.glassNavTint,
                palette.glassBubbleTint
            ] {
                XCTAssertLessThanOrEqual(rgbaComponents(of: fullGlassTint).a, 0.34 + 0.001)
            }

            for reducedSolidSurface in [
                palette.reducedTransparencyBg,
                palette.reducedTransparencyCardBg,
                palette.reducedTransparencyNavBg,
                palette.reducedTransparencyActivePillBg
            ] {
                XCTAssertEqual(rgbaComponents(of: reducedSolidSurface).a, 1.0, accuracy: 0.001)
            }
        }

        // Verify two-layer Apple Liquid Glass tier classification:
        // floating chrome uses native iOS 26 `.glassEffect`; scrolling cards use translucent glass beneath it.
        XCTAssertFalse(LiquidGlassSurfaceTier.card.usesNativeLiquidGlass)
        XCTAssertFalse(LiquidGlassSurfaceTier.card.isInteractiveByDefault)
        XCTAssertTrue(LiquidGlassSurfaceTier.nav.usesNativeLiquidGlass)
        XCTAssertTrue(LiquidGlassSurfaceTier.floatingBar.usesNativeLiquidGlass)
        XCTAssertTrue(LiquidGlassSurfaceTier.pill.usesNativeLiquidGlass)
        XCTAssertTrue(LiquidGlassSurfaceTier.hud.usesNativeLiquidGlass)
        XCTAssertTrue(LiquidGlassSurfaceTier.sheet.usesNativeLiquidGlass)
        XCTAssertTrue(LiquidGlassSurfaceTier.elevated.usesNativeLiquidGlass)

        XCTAssertTrue(ReaderGlassSurfaceTier.hud.usesNativeLiquidGlass)
        XCTAssertTrue(ReaderGlassSurfaceTier.sheet.usesNativeLiquidGlass)
        XCTAssertFalse(ReaderGlassSurfaceTier.card.usesNativeLiquidGlass)

        // Verify WCAG AA (>= 4.5:1) across full glass & reduced-glass surfaces over every solid preset
        for palette in [light, dark] {
            for preset in AppBackgroundColorPreset.allCases {
                let solidCanvasBg = preset.color(for: palette.mode)
                let glassCardBg = composite(palette.glassTint, over: solidCanvasBg)
                let glassElevatedBg = composite(palette.glassElevatedTint, over: solidCanvasBg)
                let glassNavBg = composite(palette.glassNavTint, over: solidCanvasBg)

                for surface in [
                    solidCanvasBg,
                    glassCardBg,
                    glassElevatedBg,
                    glassNavBg,
                    palette.reducedTransparencyBg,
                    palette.reducedTransparencyCardBg,
                    palette.reducedTransparencyNavBg,
                    palette.reducedTransparencyActivePillBg
                ] {
                    XCTAssertGreaterThanOrEqual(contrastRatio(palette.textPrimary, surface), 4.5)
                    XCTAssertGreaterThanOrEqual(contrastRatio(palette.textSecondary, surface), 4.5)
                    XCTAssertGreaterThanOrEqual(contrastRatio(palette.accentText, surface), 4.5)
                    XCTAssertGreaterThanOrEqual(contrastRatio(palette.destructive, surface), 4.5)
                }
            }

            XCTAssertGreaterThanOrEqual(
                contrastRatio(palette.accentButtonText, palette.accentButtonBg),
                4.5
            )
        }

        // Verify ReaderGlassPalette calibrated translucency (<= 0.34 vs 1.0 reduced) & WCAG AA contrast
        let readerCases: [(ReaderGlassPalette, Color)] = [
            (.papier, EditorialPalette.papier),
            (.sepia, EditorialPalette.sepia),
            (.nuit, EditorialPalette.nuit)
        ]

        for (readerPalette, pageBase) in readerCases {
            XCTAssertLessThanOrEqual(rgbaComponents(of: readerPalette.hudTint).a, 0.34 + 0.001)
            XCTAssertLessThanOrEqual(rgbaComponents(of: readerPalette.sheetTint).a, 0.34 + 0.001)
            XCTAssertLessThanOrEqual(rgbaComponents(of: readerPalette.cardTint).a, 0.34 + 0.001)
            XCTAssertEqual(rgbaComponents(of: readerPalette.reducedTransparencyBg).a, 1.0, accuracy: 0.001)

            let hudBg = composite(readerPalette.hudTint, over: pageBase)
            let sheetBg = composite(readerPalette.sheetTint, over: pageBase)
            let cardBg = composite(readerPalette.cardTint, over: pageBase)

            for surface in [hudBg, sheetBg, cardBg, readerPalette.reducedTransparencyBg] {
                XCTAssertGreaterThanOrEqual(contrastRatio(readerPalette.textPrimary, surface), 4.5)
                XCTAssertGreaterThanOrEqual(contrastRatio(readerPalette.textSecondary, surface), 4.5)
                XCTAssertGreaterThanOrEqual(contrastRatio(readerPalette.accentText, surface), 4.5)
                XCTAssertGreaterThanOrEqual(contrastRatio(readerPalette.destructive, surface), 4.5)
            }

            XCTAssertGreaterThanOrEqual(
                contrastRatio(readerPalette.accentButtonText, readerPalette.accentButtonBg),
                4.5
            )
        }
    }

    private func rgbaComponents(of color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        XCTAssertTrue(uiColor.getRed(&r, green: &g, blue: &b, alpha: &a))
        return (Double(r), Double(g), Double(b), Double(a))
    }

    private func composite(_ top: Color, over bottom: Color) -> Color {
        let t = rgbaComponents(of: top)
        let b = rgbaComponents(of: bottom)
        let alpha = min(max(t.a, 0), 1)
        return Color(
            .sRGB,
            red: (t.r * alpha) + (b.r * (1 - alpha)),
            green: (t.g * alpha) + (b.g * (1 - alpha)),
            blue: (t.b * alpha) + (b.b * (1 - alpha)),
            opacity: 1.0
        )
    }

    private func relativeLuminance(of color: Color) -> Double {
        let c = rgbaComponents(of: color)
        func linearize(_ channel: Double) -> Double {
            let clamped = min(max(channel, 0), 1)
            return clamped <= 0.03928 ? (clamped / 12.92) : pow((clamped + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(c.r) + 0.7152 * linearize(c.g) + 0.0722 * linearize(c.b)
    }

    private func contrastRatio(_ foreground: Color, _ background: Color) -> Double {
        let l1 = relativeLuminance(of: foreground)
        let l2 = relativeLuminance(of: background)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    // MARK: - EyeProtectionSchedule & EyeProtectionController

    func testEyeProtectionScheduleDaytimeMidnightAndFormatting() throws {
        XCTAssertEqual(EyeProtectionSchedule.defaultStartMinutes, 21 * 60)
        XCTAssertEqual(EyeProtectionSchedule.defaultEndMinutes, 7 * 60)

        XCTAssertEqual(EyeProtectionSchedule.clampMinutes(-20), 0)
        XCTAssertEqual(EyeProtectionSchedule.clampMinutes(0), 0)
        XCTAssertEqual(EyeProtectionSchedule.clampMinutes(1439), 1439)
        XCTAssertEqual(EyeProtectionSchedule.clampMinutes(2000), 1439)

        XCTAssertEqual(EyeProtectionSchedule.formattedTime(minutes: 0), "00:00")
        XCTAssertEqual(EyeProtectionSchedule.formattedTime(minutes: 7 * 60 + 5), "07:05")
        XCTAssertEqual(EyeProtectionSchedule.formattedTime(minutes: 21 * 60), "21:00")
        XCTAssertEqual(EyeProtectionSchedule.formattedTime(minutes: 1439), "23:59")

        // Disabled schedule is never active
        let disabled = EyeProtectionSchedule(isEnabled: false, startMinutes: 21 * 60, endMinutes: 7 * 60)
        XCTAssertFalse(disabled.isActive(atMinutesOfDay: 22 * 60))
        XCTAssertFalse(disabled.isActive(atMinutesOfDay: 2 * 60))

        // Equal start and end is never active
        let emptyRange = EyeProtectionSchedule(isEnabled: true, startMinutes: 12 * 60, endMinutes: 12 * 60)
        XCTAssertFalse(emptyRange.isActive(atMinutesOfDay: 12 * 60))

        // Daytime range: 09:00 -> 17:00
        let daytime = EyeProtectionSchedule(isEnabled: true, startMinutes: 9 * 60, endMinutes: 17 * 60)
        XCTAssertFalse(daytime.isActive(atMinutesOfDay: 8 * 60 + 59))
        XCTAssertTrue(daytime.isActive(atMinutesOfDay: 9 * 60))
        XCTAssertTrue(daytime.isActive(atMinutesOfDay: 13 * 60 + 30))
        XCTAssertTrue(daytime.isActive(atMinutesOfDay: 16 * 60 + 59))
        XCTAssertFalse(daytime.isActive(atMinutesOfDay: 17 * 60))
        XCTAssertFalse(daytime.isActive(atMinutesOfDay: 23 * 60))

        // Midnight-wrapping range: 21:00 -> 07:00
        let overnight = EyeProtectionSchedule(isEnabled: true, startMinutes: 21 * 60, endMinutes: 7 * 60)
        XCTAssertFalse(overnight.isActive(atMinutesOfDay: 20 * 60 + 59))
        XCTAssertTrue(overnight.isActive(atMinutesOfDay: 21 * 60))
        XCTAssertTrue(overnight.isActive(atMinutesOfDay: 23 * 60 + 59))
        XCTAssertTrue(overnight.isActive(atMinutesOfDay: 0))
        XCTAssertTrue(overnight.isActive(atMinutesOfDay: 6 * 60 + 59))
        XCTAssertFalse(overnight.isActive(atMinutesOfDay: 7 * 60))
        XCTAssertFalse(overnight.isActive(atMinutesOfDay: 12 * 60))

        let (lateDate, utcCal) = try makeUTCDate(hour: 22, minute: 30)
        let (middayDate, _) = try makeUTCDate(hour: 12, minute: 15)
        XCTAssertTrue(overnight.isActive(at: lateDate, calendar: utcCal))
        XCTAssertFalse(overnight.isActive(at: middayDate, calendar: utcCal))

        let reconstructed = EyeProtectionSchedule.date(fromMinutes: 21 * 60 + 45, calendar: utcCal)
        XCTAssertEqual(EyeProtectionSchedule.minutes(from: reconstructed, calendar: utcCal), 21 * 60 + 45)
    }

    @MainActor
    func testEyeProtectionControllerPersistenceClampingAndScheduleEvaluation() throws {
        let (middayDate, utcCal) = try makeUTCDate(hour: 14, minute: 0)
        let (nightDate, _) = try makeUTCDate(hour: 22, minute: 30)

        let controller = EyeProtectionController(
            userDefaults: userDefaults,
            nowProvider: { middayDate },
            calendar: utcCal
        )

        XCTAssertFalse(controller.isEnabled)
        XCTAssertEqual(controller.intensity, EyeProtectionController.defaultIntensity, accuracy: 0.0001)
        XCTAssertEqual(controller.intensityPercentage, 45)
        XCTAssertFalse(controller.isScheduleEnabled)
        XCTAssertEqual(controller.scheduleStartMinutes, 21 * 60)
        XCTAssertEqual(controller.scheduleEndMinutes, 7 * 60)
        XCTAssertFalse(controller.isScheduleCurrentlyActive)
        XCTAssertFalse(controller.isEffectivelyActive)
        XCTAssertEqual(controller.effectiveOverlayOpacity, 0.0, accuracy: 0.0001)

        // Manual activation applies overlay immediately
        controller.isEnabled = true
        XCTAssertTrue(controller.isEffectivelyActive)
        XCTAssertEqual(
            controller.effectiveOverlayOpacity,
            0.45 * EyeProtectionController.maxOverlayOpacity,
            accuracy: 0.0001
        )

        // Intensity clamping bounds & non-finite safety
        controller.intensity = 0.01
        XCTAssertEqual(controller.intensity, EyeProtectionController.minIntensity, accuracy: 0.0001)
        XCTAssertEqual(controller.intensityPercentage, 10)

        controller.intensity = 2.5
        XCTAssertEqual(controller.intensity, EyeProtectionController.maxIntensity, accuracy: 0.0001)
        XCTAssertEqual(controller.intensityPercentage, 100)
        XCTAssertEqual(
            controller.effectiveOverlayOpacity,
            EyeProtectionController.maxOverlayOpacity,
            accuracy: 0.0001
        )

        XCTAssertEqual(
            EyeProtectionController.clampIntensity(.nan),
            EyeProtectionController.defaultIntensity,
            accuracy: 0.0001
        )

        // Schedule activation when manual toggle is off
        controller.isEnabled = false
        controller.intensity = 0.60
        controller.isScheduleEnabled = true
        controller.evaluateSchedule(at: middayDate)
        XCTAssertFalse(controller.isScheduleCurrentlyActive)
        XCTAssertFalse(controller.isEffectivelyActive)
        XCTAssertEqual(controller.effectiveOverlayOpacity, 0.0, accuracy: 0.0001)

        controller.evaluateSchedule(at: nightDate)
        XCTAssertTrue(controller.isScheduleCurrentlyActive)
        XCTAssertTrue(controller.isEffectivelyActive)
        XCTAssertEqual(
            controller.effectiveOverlayOpacity,
            0.60 * EyeProtectionController.maxOverlayOpacity,
            accuracy: 0.0001
        )

        // Persisted values reload cleanly in a fresh controller
        let reloaded = EyeProtectionController(
            userDefaults: userDefaults,
            nowProvider: { nightDate },
            calendar: utcCal
        )
        XCTAssertFalse(reloaded.isEnabled)
        XCTAssertEqual(reloaded.intensity, 0.60, accuracy: 0.0001)
        XCTAssertTrue(reloaded.isScheduleEnabled)
        XCTAssertEqual(reloaded.scheduleStartMinutes, 21 * 60)
        XCTAssertEqual(reloaded.scheduleEndMinutes, 7 * 60)
        XCTAssertTrue(reloaded.isScheduleCurrentlyActive)
        XCTAssertTrue(reloaded.isEffectivelyActive)
    }
}
