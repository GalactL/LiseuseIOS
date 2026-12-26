import Foundation
import XCTest

final class LiseuseScreenshotTests: XCTestCase {
    private static let demoEPUBResourceName = "tour-du-monde-80-jours-public-domain"
    private static let sharedDemoEPUBPath = "/tmp/liseuse-ui-demo-public-domain.epub"
    private static let screenshotOutputEnvKey = "LISEUSE_SCREENSHOT_OUTPUT_DIR"

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }

    @MainActor
    func testCaptureAllAppScreenshots() throws {
        let demoEPUBPath = try prepareSharedDemoEPUBPath()
        defer {
            try? FileManager.default.removeItem(atPath: Self.sharedDemoEPUBPath)
        }

        // MARK: - Populated Library, Readers & Tabs (Screens 01, 03..12)

        let app = makeConfiguredApp(emptyState: false, demoEPUBPath: demoEPUBPath)
        app.launch()

        // 01. Bibliothèque remplie
        waitForElement(
            app.navigationBars["Bibliothèque"],
            timeout: 15,
            description: "Barre de navigation Bibliothèque"
        )
        let epubBookButton = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", "Le Tour du monde en quatre-vingts jours"))
            .firstMatch
        waitForElement(
            epubBookButton,
            timeout: 15,
            description: "Carte du livre EPUB Jules Verne"
        )
        pause(0.8)
        captureScreenshot(named: "01-bibliotheque-remplie.png")

        // 03. Lecteur EPUB (Thème Papier, HUD masqué)
        epubBookButton.tap()
        waitForElement(
            app.webViews.firstMatch,
            timeout: 15,
            description: "Vue WebKit du lecteur EPUB"
        )
        waitUntilLoadingTextDisappears(in: app, text: "Ouverture du livre…", timeout: 10)
        pause(1.8)
        ensureEPUBHUDHidden(in: app)
        pause(0.4)
        captureScreenshot(named: "03-lecteur-epub-papier.png")

        // 04. Lecteur EPUB avec HUD flottant
        ensureEPUBHUDVisible(in: app)
        pause(0.4)
        captureScreenshot(named: "04-lecteur-epub-hud.png")

        // 05. Feuille de réglages typographiques EPUB
        let epubDisplaySettingsButton = app.buttons["Réglages d'affichage"]
        waitForElement(
            epubDisplaySettingsButton,
            timeout: 10,
            description: "Bouton Réglages d'affichage EPUB"
        )
        epubDisplaySettingsButton.tap()
        let typographyNavBar = app.navigationBars["Réglages d'affichage"]
        waitForElement(
            typographyNavBar,
            timeout: 10,
            description: "Feuille Réglages d'affichage EPUB"
        )
        pause(0.5)
        captureScreenshot(named: "05-lecteur-epub-typographie.png")

        // 06. Lecteur EPUB (Thème Sépia)
        selectThemeAndDismissTypographySheet(themeDisplayName: "Sépia", in: app)
        ensureEPUBHUDHidden(in: app)
        pause(0.9)
        captureScreenshot(named: "06-lecteur-epub-sepia.png")

        // 07. Lecteur EPUB (Thème Nuit)
        ensureEPUBHUDVisible(in: app)
        let reopenedSettingsButton = app.buttons["Réglages d'affichage"]
        waitForElement(
            reopenedSettingsButton,
            timeout: 10,
            description: "Bouton Réglages d'affichage EPUB (passage en Nuit)"
        )
        reopenedSettingsButton.tap()
        waitForElement(
            typographyNavBar,
            timeout: 10,
            description: "Feuille Réglages d'affichage EPUB (Nuit)"
        )
        selectThemeAndDismissTypographySheet(themeDisplayName: "Nuit", in: app)
        ensureEPUBHUDHidden(in: app)
        pause(0.9)
        captureScreenshot(named: "07-lecteur-epub-nuit.png")

        // Fermer le lecteur EPUB et revenir à la bibliothèque
        ensureEPUBHUDVisible(in: app)
        let closeEPUBButton = app.buttons["Fermer"]
        waitForElement(closeEPUBButton, timeout: 10, description: "Bouton Fermer lecteur EPUB")
        closeEPUBButton.tap()
        waitForElement(
            app.navigationBars["Bibliothèque"],
            timeout: 12,
            description: "Retour à la Bibliothèque après EPUB"
        )
        pause(0.6)

        // 08. Lecteur PDF (Thème Papier avec HUD)
        let pdfBookButton = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", "Fables choisies"))
            .firstMatch
        if !pdfBookButton.waitForExistence(timeout: 5) || !pdfBookButton.isHittable {
            app.swipeUp()
            pause(0.4)
        }
        waitForElement(
            pdfBookButton,
            timeout: 10,
            description: "Carte du livre PDF Fables choisies"
        )
        pdfBookButton.tap()
        waitUntilLoadingTextDisappears(in: app, text: "Ouverture du document…", timeout: 10)
        pause(1.5)
        ensurePDFHUDVisible(in: app)
        pause(0.5)
        captureScreenshot(named: "08-lecteur-pdf-papier-hud.png")

        // Fermer le lecteur PDF
        let closePDFButton = app.buttons["Fermer"]
        waitForElement(closePDFButton, timeout: 10, description: "Bouton Fermer lecteur PDF")
        closePDFButton.tap()
        waitForElement(
            app.navigationBars["Bibliothèque"],
            timeout: 12,
            description: "Retour à la Bibliothèque après PDF"
        )
        pause(0.5)

        // 09. Onglet Sources
        tapTab(named: "Sources", in: app)
        waitForElement(
            app.navigationBars["Sources"],
            timeout: 10,
            description: "Barre de navigation Sources"
        )
        waitForElement(
            app.staticTexts["Import par lien HTTPS direct"],
            timeout: 10,
            description: "Carte Import par lien HTTPS direct"
        )
        pause(0.6)
        captureScreenshot(named: "09-sources.png")

        // 10. Onglet Statistiques
        tapTab(named: "Statistiques", in: app)
        waitForElement(
            app.navigationBars["Statistiques"],
            timeout: 10,
            description: "Barre de navigation Statistiques"
        )
        waitForElement(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[cd] %@", "Vue d'ensemble"))
                .firstMatch,
            timeout: 10,
            description: "Section Vue d'ensemble Statistiques"
        )
        waitForElement(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[cd] %@", "Aujourd'hui"))
                .firstMatch,
            timeout: 10,
            description: "Carte statistique Aujourd'hui"
        )
        pause(0.6)
        captureScreenshot(named: "10-statistiques.png")

        // 11. Onglet Réglages
        tapTab(named: "Réglages", in: app)
        waitForElement(
            app.navigationBars["Réglages"],
            timeout: 10,
            description: "Barre de navigation Réglages"
        )
        pause(0.6)
        captureScreenshot(named: "11-reglages.png")

        let internetArchiveSwitch = app.switches["Internet Archive"]
        scrollUntilExists(internetArchiveSwitch, in: app)
        waitForElement(
            internetArchiveSwitch,
            timeout: 10,
            description: "Interrupteur Internet Archive dans Réglages"
        )

        let securitySection = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[cd] %@", "Sécurité et confidentialité"))
            .firstMatch
        scrollUntilExists(securitySection, in: app)
        waitForElement(
            securitySection,
            timeout: 10,
            description: "Section Sécurité et confidentialité"
        )

        // 12. Écran Sites autorisés
        let authorizedSitesPredicate = NSPredicate(
            format: "label BEGINSWITH[cd] %@",
            "Sites autorisés, "
        )
        let authorizedSitesCandidates: [XCUIElement] = [
            app.buttons.matching(authorizedSitesPredicate).firstMatch,
            app.cells.matching(authorizedSitesPredicate).firstMatch,
            app.links.matching(authorizedSitesPredicate).firstMatch,
            app.cells.buttons.matching(authorizedSitesPredicate).firstMatch
        ]
        if let authorizedSitesRow = waitForAnyElement(
            authorizedSitesCandidates,
            timeout: 10,
            description: "Ligne Sites autorisés dans Réglages"
        ) {
            scrollUntilHittable(authorizedSitesRow, in: app)
            authorizedSitesRow.tap()
        }
        waitForElement(
            app.navigationBars["Sites autorisés"],
            timeout: 10,
            description: "Barre de navigation Sites autorisés"
        )
        waitForElement(
            app.buttons["Ajouter un site autorisé"],
            timeout: 10,
            description: "Bouton Ajouter un site autorisé"
        )
        waitForElement(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[cd] %@", "Sources francophones recommandées"))
                .firstMatch,
            timeout: 10,
            description: "Section Sources francophones recommandées"
        )
        pause(0.6)
        captureScreenshot(named: "12-sites-autorises.png")

        app.terminate()

        // MARK: - Empty State Library (Screen 02)

        let emptyApp = makeConfiguredApp(emptyState: true, demoEPUBPath: nil)
        emptyApp.launch()

        waitForElement(
            emptyApp.staticTexts["Votre bibliothèque est vide"],
            timeout: 15,
            description: "État vide de la bibliothèque"
        )
        pause(0.6)
        captureScreenshot(named: "02-bibliotheque-vide.png")

        emptyApp.terminate()
    }

    // MARK: - Helpers

    private func prepareSharedDemoEPUBPath() throws -> String {
        let testBundle = Bundle(for: type(of: self))
        let bundledURL = testBundle.url(
            forResource: Self.demoEPUBResourceName,
            withExtension: "epub"
        )
            ?? testBundle.url(
                forResource: Self.demoEPUBResourceName,
                withExtension: "epub",
                subdirectory: "Fixtures"
            )
            ?? testBundle.urls(forResourcesWithExtension: "epub", subdirectory: nil)?.first

        let sourceURL = try XCTUnwrap(
            bundledURL,
            "Fixture EPUB '\(Self.demoEPUBResourceName).epub' introuvable dans le bundle LiseuseUITests."
        )

        let fileManager = FileManager.default
        let destinationURL = URL(fileURLWithPath: Self.sharedDemoEPUBPath)
        do {
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            try? fileManager.setAttributes(
                [.posixPermissions: NSNumber(value: 0o644)],
                ofItemAtPath: destinationURL.path
            )
            return destinationURL.path
        } catch {
            return sourceURL.path
        }
    }

    @MainActor
    private func makeConfiguredApp(
        emptyState: Bool,
        demoEPUBPath: String?
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = [
            "-LISEUSE_UI_SCREENSHOT_MODE",
            "-AppleLanguages", "(fr)",
            "-AppleLocale", "fr_FR"
        ]
        if emptyState {
            arguments.append("-LISEUSE_UI_EMPTY_STATE")
        }
        app.launchArguments = arguments

        if let demoEPUBPath {
            app.launchEnvironment["LISEUSE_UI_DEMO_EPUB_PATH"] = demoEPUBPath
        }
        return app
    }

    @MainActor
    private func captureScreenshot(named filename: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = filename
        attachment.lifetime = .keepAlways
        add(attachment)

        if let rawDir = ProcessInfo.processInfo.environment[Self.screenshotOutputEnvKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawDir.isEmpty {
            let outputDir = URL(fileURLWithPath: rawDir, isDirectory: true)
            do {
                try FileManager.default.createDirectory(
                    at: outputDir,
                    withIntermediateDirectories: true
                )
                let outputFile = outputDir.appendingPathComponent(filename, isDirectory: false)
                try screenshot.pngRepresentation.write(to: outputFile, options: [.atomic])
            } catch {
                // XCTAttachment remains the authoritative fallback in .xcresult
            }
        }
    }

    @MainActor
    private func doubleTapCenter(of app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
    }

    @MainActor
    private func ensureEPUBHUDVisible(in app: XCUIApplication) {
        let settingsButton = app.buttons["Réglages d'affichage"]
        if settingsButton.exists && settingsButton.isHittable {
            return
        }
        for _ in 0..<3 {
            doubleTapCenter(of: app)
            if settingsButton.waitForExistence(timeout: 4) {
                return
            }
            pause(0.4)
        }
        waitForElement(
            settingsButton,
            timeout: 8,
            description: "HUD lecteur EPUB visible"
        )
    }

    @MainActor
    private func ensureEPUBHUDHidden(in app: XCUIApplication) {
        let settingsButton = app.buttons["Réglages d'affichage"]
        guard settingsButton.exists else {
            return
        }

        doubleTapCenter(of: app)
        let firstDeadline = Date().addingTimeInterval(1.5)
        while settingsButton.exists && Date() < firstDeadline {
            pause(0.15)
        }

        if settingsButton.exists {
            doubleTapCenter(of: app)
            let retryDeadline = Date().addingTimeInterval(2.5)
            while settingsButton.exists && Date() < retryDeadline {
                pause(0.15)
            }
        }
    }

    @MainActor
    private func ensurePDFHUDVisible(in app: XCUIApplication) {
        let autoCropButton = app.buttons["Recadrage automatique des marges"]
        if autoCropButton.exists && autoCropButton.isHittable {
            return
        }
        for _ in 0..<3 {
            doubleTapCenter(of: app)
            if autoCropButton.waitForExistence(timeout: 4) {
                return
            }
            pause(0.4)
        }
        waitForElement(
            autoCropButton,
            timeout: 8,
            description: "HUD lecteur PDF visible"
        )
    }

    @MainActor
    private func selectThemeAndDismissTypographySheet(
        themeDisplayName: String,
        in app: XCUIApplication
    ) {
        let labeledButton = app.buttons["Thème \(themeDisplayName)"]
        if labeledButton.waitForExistence(timeout: 6) {
            labeledButton.tap()
        } else {
            let fallbackButton = app.buttons[themeDisplayName]
            waitForElement(
                fallbackButton,
                timeout: 6,
                description: "Bouton thème \(themeDisplayName)"
            )
            fallbackButton.tap()
        }
        pause(0.5)

        let navBar = app.navigationBars["Réglages d'affichage"]
        let navCloseButton = navBar.buttons["Fermer"]
        if navCloseButton.waitForExistence(timeout: 4) {
            navCloseButton.tap()
        } else {
            let anyClose = app.buttons["Fermer"].firstMatch
            waitForElement(anyClose, timeout: 6, description: "Bouton Fermer réglages typographiques")
            anyClose.tap()
        }

        let deadline = Date().addingTimeInterval(5.0)
        while navBar.exists && Date() < deadline {
            pause(0.15)
        }
        pause(0.3)
    }

    @MainActor
    private func tapTab(named title: String, in app: XCUIApplication) {
        let tabBarButton = app.tabBars.buttons[title]
        if tabBarButton.waitForExistence(timeout: 2) {
            tabBarButton.tap()
            return
        }
        let fallbackButton = app.buttons[title].firstMatch
        waitForElement(fallbackButton, timeout: 8, description: "Onglet \(title)")
        fallbackButton.tap()
    }

    @MainActor
    private func scrollUntilExists(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 3
    ) {
        if element.waitForExistence(timeout: 2) {
            return
        }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            pause(0.3)
            if element.exists {
                return
            }
        }
    }

    @MainActor
    private func scrollUntilHittable(
        _ element: XCUIElement,
        in app: XCUIApplication,
        maxSwipes: Int = 3
    ) {
        if element.exists && element.isHittable {
            return
        }
        for _ in 0..<maxSwipes {
            app.swipeUp()
            pause(0.3)
            if element.exists && element.isHittable {
                return
            }
        }
        for _ in 0..<maxSwipes {
            app.swipeDown()
            pause(0.3)
            if element.exists && element.isHittable {
                return
            }
        }
    }

    @MainActor
    private func waitUntilLoadingTextDisappears(
        in app: XCUIApplication,
        text: String,
        timeout: TimeInterval
    ) {
        let loadingLabel = app.staticTexts[text]
        let deadline = Date().addingTimeInterval(timeout)
        while loadingLabel.exists && Date() < deadline {
            pause(0.2)
        }
    }

    @MainActor
    private func waitForElement(
        _ element: XCUIElement,
        timeout: TimeInterval,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitForExistence(timeout: timeout),
            "Élément introuvable après \(timeout)s : \(description)",
            file: file,
            line: line
        )
    }

    @MainActor
    private func waitForAnyElement(
        _ candidates: [XCUIElement],
        timeout: TimeInterval,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let match = candidates.first(where: { $0.exists }) {
                return match
            }
            pause(0.15)
        } while Date() < deadline

        if let match = candidates.first(where: { $0.exists }) {
            return match
        }

        XCTFail(
            "Élément introuvable après \(timeout)s : \(description)",
            file: file,
            line: line
        )
        return nil
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
