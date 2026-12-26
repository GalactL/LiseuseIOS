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

        assertColor(light.canvasBg, matchesHex: 0xF2F4F8)
        assertColor(light.textPrimary, matchesHex: 0x1D1D1F)
        assertColor(light.textSecondary, matchesHex: 0x4E525B)
        assertColor(light.accentFill, matchesHex: 0x007AFF)
        assertColor(light.accentButtonBg, matchesHex: 0x0066D6)
        assertColor(light.accentButtonText, matchesHex: 0xFFFFFF)
        assertColor(light.accentText, matchesHex: 0x0055B8)
        assertColor(light.destructive, matchesHex: 0xB92618)
        assertColor(light.favoriteStar, matchesHex: 0xF5B800)
        assertColor(light.favoriteStarStroke, matchesHex: 0xC98A00)
        assertColor(light.bookmarkGold, matchesHex: 0x875C0C)
        assertColor(light.reducedTransparencyBg, matchesHex: 0xF6F8FC)
        assertColor(light.reducedTransparencyCardBg, matchesHex: 0xFFFFFF)

        assertColor(dark.canvasBg, matchesHex: 0x07080C)
        assertColor(dark.textPrimary, matchesHex: 0xF5F5F7)
        assertColor(dark.textSecondary, matchesHex: 0xBFC0C7)
        assertColor(dark.accentFill, matchesHex: 0x0A84FF)
        assertColor(dark.accentButtonBg, matchesHex: 0x006CE6)
        assertColor(dark.accentButtonText, matchesHex: 0xFFFFFF)
        assertColor(dark.accentText, matchesHex: 0x64D2FF)
        assertColor(dark.destructive, matchesHex: 0xFF8078)
        assertColor(dark.favoriteStar, matchesHex: 0xFFD60A)
        assertColor(dark.bookmarkGold, matchesHex: 0xE5B84B)
        assertColor(dark.reducedTransparencyBg, matchesHex: 0x171920)
        assertColor(dark.reducedTransparencyCardBg, matchesHex: 0x20232C)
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
