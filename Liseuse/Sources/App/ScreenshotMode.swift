#if DEBUG
import CoreGraphics
import CryptoKit
import Foundation
import UIKit

struct ScreenshotLaunchConfiguration: Equatable, Sendable {
    static let modeArgument = "-LISEUSE_UI_SCREENSHOT_MODE"
    static let emptyStateArgument = "-LISEUSE_UI_EMPTY_STATE"
    static let demoEPUBPathEnvironmentKey = "LISEUSE_UI_DEMO_EPUB_PATH"

    let isEmptyState: Bool
    let demoEPUBPath: String?

    static var current: ScreenshotLaunchConfiguration? {
        from(
            arguments: ProcessInfo.processInfo.arguments,
            environment: ProcessInfo.processInfo.environment
        )
    }

    static var isActive: Bool {
        current != nil
    }

    static func from(
        arguments: [String],
        environment: [String: String]
    ) -> ScreenshotLaunchConfiguration? {
        guard arguments.contains(modeArgument) else {
            return nil
        }

        let isEmptyState = arguments.contains(emptyStateArgument)
        let rawPath = environment[demoEPUBPathEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let demoEPUBPath = (rawPath?.isEmpty == false) ? rawPath : nil

        return ScreenshotLaunchConfiguration(
            isEmptyState: isEmptyState,
            demoEPUBPath: demoEPUBPath
        )
    }
}

final class DebugInMemoryVaultKeyStore: VaultKeyProviding, @unchecked Sendable {
    private static let expectedKeyByteCount = 32

    private let lock = NSLock()
    private var storedKeyData: Data?

    init(initialKey: SymmetricKey? = nil) {
        self.storedKeyData = initialKey?.withUnsafeBytes { Data($0) }
    }

    func loadKey() throws -> SymmetricKey? {
        lock.lock()
        defer { lock.unlock() }
        guard let storedKeyData else {
            return nil
        }
        return SymmetricKey(data: storedKeyData)
    }

    func saveKey(_ key: SymmetricKey) throws {
        let data = key.withUnsafeBytes { Data($0) }
        guard data.count == Self.expectedKeyByteCount else {
            throw VaultError.keyMismatch
        }
        lock.lock()
        defer { lock.unlock() }
        storedKeyData = data
    }

    func deleteKey() throws {
        lock.lock()
        defer { lock.unlock() }
        storedKeyData = nil
    }
}

@MainActor
struct ScreenshotBootstrapContext {
    let rootDirectory: URL
    let keyStore: DebugInMemoryVaultKeyStore
    let vaultFactory: () throws -> EncryptedVault
    let vaultResetter: () throws -> Void
    let libraryStore: LibraryStore
    let webSourcesStore: WebSourcesStore
}

enum ScreenshotDemoVaultFactory {
    static let demoEPUBTitle = "Le Tour du monde en quatre-vingts jours"
    static let demoEPUBAuthor = "Jules Verne"
    static let demoPDFTitle = "Fables choisies"
    static let demoPDFAuthor = "Jean de La Fontaine"

    static func makeIsolatedRootDirectory(
        baseDirectory: URL = FileManager.default.temporaryDirectory
    ) -> URL {
        baseDirectory.appendingPathComponent(
            "LiseuseScreenshotVault-\(UUID().uuidString)",
            isDirectory: true
        )
    }

    @MainActor
    static func makeBootstrap(
        configuration: ScreenshotLaunchConfiguration,
        epubData: Data? = nil,
        rootDirectory: URL? = nil,
        now: Date = Date()
    ) -> ScreenshotBootstrapContext {
        let isolatedRoot = rootDirectory ?? makeIsolatedRootDirectory()
        let vaultRoot = isolatedRoot.appendingPathComponent("vault", isDirectory: true)
        let isolatedInbox = isolatedRoot.appendingPathComponent("inbox", isDirectory: true)
        let isolatedTmp = isolatedRoot.appendingPathComponent("tmp", isDirectory: true)

        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: isolatedInbox, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: isolatedTmp, withIntermediateDirectories: true)

        let keyStore = DebugInMemoryVaultKeyStore()
        let protection = SystemFileProtection()

        let vaultFactory: () throws -> EncryptedVault = {
            try EncryptedVault(
                rootDirectory: vaultRoot,
                keyStore: keyStore,
                protection: protection
            )
        }
        let vaultResetter: () throws -> Void = {
            try EncryptedVault.resetVault(
                at: vaultRoot,
                keyStore: keyStore,
                protection: protection
            )
        }

        if !configuration.isEmptyState {
            let resolvedEPUBData: Data?
            if let epubData {
                resolvedEPUBData = epubData
            } else if let path = configuration.demoEPUBPath {
                resolvedEPUBData = try? Data(contentsOf: URL(fileURLWithPath: path))
            } else {
                resolvedEPUBData = nil
            }

            do {
                let vault = try vaultFactory()
                try seedDemoVault(vault, epubData: resolvedEPUBData, now: now)
            } catch {
                VaultLogger.error(
                    "Failed to seed isolated screenshot demo vault",
                    code: "screenshot_seed"
                )
            }
        }

        let libraryStore = LibraryStore(
            vaultFactory: vaultFactory,
            vaultResetter: vaultResetter,
            inboxDirectoryProvider: { isolatedInbox },
            temporaryDirectoryProvider: { isolatedTmp }
        )

        let webSourcesStore = WebSourcesStore(
            libraryStore: libraryStore,
            vaultFactory: vaultFactory,
            loadImmediately: true
        )

        return ScreenshotBootstrapContext(
            rootDirectory: vaultRoot,
            keyStore: keyStore,
            vaultFactory: vaultFactory,
            vaultResetter: vaultResetter,
            libraryStore: libraryStore,
            webSourcesStore: webSourcesStore
        )
    }

    static func seedDemoVault(
        _ vault: EncryptedVault,
        epubData: Data?,
        now: Date = Date()
    ) throws {
        let classicsShelf = try vault.createShelf(name: "Classiques français")
        let travelShelf = try vault.createShelf(name: "Voyages & Aventures")

        var importedEPUB: Book?
        if let epubData, !epubData.isEmpty {
            var epubBook = try vault.importBook(
                data: epubData,
                fileExtension: "epub",
                suggestedTitle: demoEPUBTitle
            )
            epubBook.title = demoEPUBTitle
            epubBook.author = demoEPUBAuthor
            epubBook.status = .reading
            epubBook.isFavorite = true
            epubBook.preferredTheme = .papier
            epubBook.lastOpenedAt = now

            if epubBook.pageCount >= 4 {
                epubBook.currentChapterIndex = 1
                epubBook.chapterProgressFraction = 0.12
            } else if epubBook.pageCount > 1 {
                epubBook.currentChapterIndex = 0
                epubBook.chapterProgressFraction = min(0.95, 0.28 * Double(epubBook.pageCount))
            } else {
                epubBook.currentChapterIndex = 0
                epubBook.chapterProgressFraction = 0.28
            }

            try vault.updateBook(epubBook)
            epubBook = try vault.setShelves(
                [classicsShelf.id, travelShelf.id],
                forBook: epubBook.id
            )
            importedEPUB = epubBook

            let epubBookmark = Bookmark(
                bookID: epubBook.id,
                pageIndex: epubBook.currentChapterIndex,
                excerpt: "Une vie réglée comme un chronomètre à Saville-Row, avant le grand pari autour du globe.",
                createdAt: now.addingTimeInterval(-1_800),
                chapterProgressFraction: epubBook.chapterProgressFraction,
                chapterTitle: "Chapitre II"
            )
            _ = try vault.addBookmark(epubBookmark)
        }

        let pdfData = makeDemoPDFData()
        var pdfBook = try vault.importBook(
            data: pdfData,
            fileExtension: "pdf",
            suggestedTitle: demoPDFTitle
        )
        pdfBook.title = demoPDFTitle
        pdfBook.author = demoPDFAuthor
        pdfBook.status = .reading
        pdfBook.currentPageIndex = min(1, max(0, pdfBook.pageCount - 1))
        pdfBook.preferredTheme = .papier
        pdfBook.lastOpenedAt = now.addingTimeInterval(-3_600)
        try vault.updateBook(pdfBook)
        pdfBook = try vault.setShelves([classicsShelf.id], forBook: pdfBook.id)

        let pdfBookmark = Bookmark(
            bookID: pdfBook.id,
            pageIndex: pdfBook.currentPageIndex,
            excerpt: "Cahier II — De la prévoyance, de la mesure et de la clarté du vers classique.",
            createdAt: now.addingTimeInterval(-7_200)
        )
        _ = try vault.addBookmark(pdfBookmark)

        let primaryBookID = importedEPUB?.id ?? pdfBook.id
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)

        let sessionSpecs: [(dayOffset: Int, bookID: UUID, duration: TimeInterval)] = [
            (0, primaryBookID, 26 * 60),
            (1, pdfBook.id, 18 * 60),
            (2, primaryBookID, 34 * 60),
            (3, primaryBookID, 22 * 60)
        ]

        for spec in sessionSpecs {
            let startedAt: Date
            if spec.dayOffset == 0 {
                let candidateStart = now.addingTimeInterval(-spec.duration)
                startedAt = max(todayStart, candidateStart)
            } else {
                let dayStart = calendar.date(
                    byAdding: .day,
                    value: -spec.dayOffset,
                    to: todayStart
                ) ?? todayStart.addingTimeInterval(-TimeInterval(spec.dayOffset) * 86_400)
                startedAt = dayStart.addingTimeInterval(12 * 3_600)
            }
            let endedAt = startedAt.addingTimeInterval(spec.duration)
            let session = ReadingSession(
                bookID: spec.bookID,
                startedAt: startedAt,
                endedAt: endedAt,
                activeDurationSeconds: spec.duration
            )
            _ = try vault.addReadingSession(session)
        }

        let presetIDs = ["beq", "gallica"]
        for presetID in presetIDs {
            if let preset = RecommendedFrenchSources.all.first(where: { $0.id == presetID }) {
                _ = try vault.addWebSource(preset.makeWebSource())
            }
        }
    }

    static func makeDemoPDFData() -> Data {
        let pageSize = CGSize(width: 595, height: 842)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: demoPDFTitle,
            kCGPDFContextAuthor as String: demoPDFAuthor,
            kCGPDFContextCreator as String: "Liseuse"
        ]

        struct EditorialPage {
            let eyebrow: String
            let heading: String
            let subtitle: String
            let paragraphs: [String]
            let footnote: String
        }

        let pages: [EditorialPage] = [
            EditorialPage(
                eyebrow: "ÉDITION DE POCHE · DOMAINE PUBLIC",
                heading: "Fables choisies",
                subtitle: "Jean de La Fontaine — Cahier de lecture",
                paragraphs: [
                    "Ce recueil de démonstration réunit quatre notes éditoriales composées en typographie classique pour illustrer le rendu PDF hors-ligne de Liseuse : marges équilibrées, contraste soigné et lisibilité continue sur écran mobile.",
                    "Dès le XVIIe siècle, la fable française s'impose comme un art de la concision. En quelques vers mesurés, elle met en scène la vanité, la ruse, la patience et la justesse du jugement humain.",
                    "Dans cette édition locale, chaque feuillet est chiffré dans le coffre de l'appareil et s'adapte aux thèmes Papier, Sépia et Nuit sans aucune requête extérieure."
                ],
                footnote: "Cahier I — Ouverture"
            ),
            EditorialPage(
                eyebrow: "LIVRE PREMIER · NOTE DE LECTURE",
                heading: "De la prévoyance et de la mesure",
                subtitle: "Autour des premiers apologues du recueil",
                paragraphs: [
                    "Les premières pièces du recueil opposent la légèreté de l'instant présent à la constance du travail patient. L'auteur y adopte un ton vif, presque théâtral, où chaque réplique tombe avec une précision rythmique remarquable.",
                    "Loin d'un discours austère, la leçon surgit de la situation elle-même : l'économie des mots invite le lecteur à sourire d'abord, puis à reconnaître les travers ordinaires de la vie quotidienne.",
                    "Le vers libre, alternant alexandrins amples et octosyllabes nerveux, épouse le mouvement du récit. Un léger changement de cadence suffit à annoncer le retournement final.",
                    "C'est cette sobriété formelle qui conserve aux fables, trois siècles plus tard, toute leur clarté lorsqu'on les lit page après page dans le silence d'une liseuse."
                ],
                footnote: "Cahier II — Prévoyance et rythme"
            ),
            EditorialPage(
                eyebrow: "LIVRE SECOND · OBSERVATIONS",
                heading: "De la ruse et du discernement",
                subtitle: "L'art du dialogue chez La Fontaine",
                paragraphs: [
                    "Dans les scènes de flatterie comme dans les joutes d'esprit, la parole devient le véritable ressort dramatique. Celui qui écoute trop vite cède son avantage à celui qui sait choisir le mot juste.",
                    "La Fontaine excelle à caractériser un personnage en un seul trait : une posture, une intonation, un geste retenu suffisent à camper toute une comédie en miniature.",
                    "En réduisant le décor à l'essentiel — une branche, un chemin, une clairière — le poète laisse toute la place au rythme de la conversation et à la pointe morale qui conclut la page."
                ],
                footnote: "Cahier III — L'art du dialogue"
            ),
            EditorialPage(
                eyebrow: "LIVRE TROISIÈME · CONCLUSION",
                heading: "De la constance et de la souplesse",
                subtitle: "Méditation sur la force tranquille",
                paragraphs: [
                    "Plusieurs fables célèbres rappellent que la précipitation et l'orgueil cèdent souvent devant la régularité humble. Partir à point, avancer d'un pas égal, savoir plier sans rompre : autant de maximes devenues proverbiales.",
                    "À travers ces récits brefs, la lecture retrouve un tempo apaisé. Chaque page se suffit à elle-même et invite à faire une pause avant de tourner le feuillet suivant.",
                    "Fin de l'extrait éditorial local préparé pour l'aperçu visuel de Liseuse."
                ],
                footnote: "Cahier IV — Clôture"
            )
        ]

        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)

        let paperColor = UIColor(red: 0.992, green: 0.988, blue: 0.976, alpha: 1.0)
        let inkColor = UIColor(red: 0.11, green: 0.106, blue: 0.094, alpha: 1.0)
        let stoneColor = UIColor(red: 0.431, green: 0.416, blue: 0.388, alpha: 1.0)
        let ruleColor = UIColor(red: 0.85, green: 0.82, blue: 0.76, alpha: 1.0)

        let eyebrowFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        let headingFont = UIFont(name: "Georgia-Bold", size: 28) ?? UIFont.boldSystemFont(ofSize: 28)
        let subtitleFont = UIFont(name: "Georgia-Italic", size: 15.5) ?? UIFont.italicSystemFont(ofSize: 15.5)
        let bodyFont = UIFont(name: "Georgia", size: 15.5) ?? UIFont.systemFont(ofSize: 15.5)
        let footerFont = UIFont(name: "Georgia", size: 11) ?? UIFont.systemFont(ofSize: 11)

        return renderer.pdfData { context in
            let marginX: CGFloat = 64
            let contentWidth = pageSize.width - (marginX * 2)

            for (index, page) in pages.enumerated() {
                context.beginPage()

                paperColor.setFill()
                context.fill(bounds)

                var cursorY: CGFloat = 76

                let eyebrowAttributes: [NSAttributedString.Key: Any] = [
                    .font: eyebrowFont,
                    .foregroundColor: stoneColor,
                    .kern: 1.4
                ]
                let eyebrowRect = CGRect(x: marginX, y: cursorY, width: contentWidth, height: 20)
                page.eyebrow.draw(in: eyebrowRect, withAttributes: eyebrowAttributes)
                cursorY += 28

                let headingParagraph = NSMutableParagraphStyle()
                headingParagraph.lineSpacing = 4
                let headingAttributes: [NSAttributedString.Key: Any] = [
                    .font: headingFont,
                    .foregroundColor: inkColor,
                    .paragraphStyle: headingParagraph
                ]
                let headingBox = (page.heading as NSString).boundingRect(
                    with: CGSize(width: contentWidth, height: 140),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: headingAttributes,
                    context: nil
                )
                page.heading.draw(
                    in: CGRect(x: marginX, y: cursorY, width: contentWidth, height: ceil(headingBox.height) + 4),
                    withAttributes: headingAttributes
                )
                cursorY += ceil(headingBox.height) + 12

                let subtitleAttributes: [NSAttributedString.Key: Any] = [
                    .font: subtitleFont,
                    .foregroundColor: stoneColor
                ]
                page.subtitle.draw(
                    in: CGRect(x: marginX, y: cursorY, width: contentWidth, height: 26),
                    withAttributes: subtitleAttributes
                )
                cursorY += 34

                ruleColor.setFill()
                context.fill(CGRect(x: marginX, y: cursorY, width: 72, height: 1.5))
                cursorY += 28

                let bodyParagraph = NSMutableParagraphStyle()
                bodyParagraph.lineSpacing = 8
                bodyParagraph.alignment = .justified
                let bodyAttributes: [NSAttributedString.Key: Any] = [
                    .font: bodyFont,
                    .foregroundColor: inkColor,
                    .paragraphStyle: bodyParagraph
                ]

                for paragraph in page.paragraphs {
                    let measured = (paragraph as NSString).boundingRect(
                        with: CGSize(width: contentWidth, height: 280),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: bodyAttributes,
                        context: nil
                    )
                    let rect = CGRect(
                        x: marginX,
                        y: cursorY,
                        width: contentWidth,
                        height: ceil(measured.height) + 6
                    )
                    paragraph.draw(in: rect, withAttributes: bodyAttributes)
                    cursorY += ceil(measured.height) + 20
                }

                let footerY = pageSize.height - 64
                ruleColor.setFill()
                context.fill(CGRect(x: marginX, y: footerY - 14, width: contentWidth, height: 0.75))

                let footerAttributes: [NSAttributedString.Key: Any] = [
                    .font: footerFont,
                    .foregroundColor: stoneColor
                ]
                page.footnote.draw(
                    in: CGRect(x: marginX, y: footerY, width: contentWidth * 0.7, height: 18),
                    withAttributes: footerAttributes
                )

                let pageNumberText = "\(index + 1) / \(pages.count)"
                let rightParagraph = NSMutableParagraphStyle()
                rightParagraph.alignment = .right
                let pageNumberAttributes: [NSAttributedString.Key: Any] = [
                    .font: footerFont,
                    .foregroundColor: stoneColor,
                    .paragraphStyle: rightParagraph
                ]
                pageNumberText.draw(
                    in: CGRect(x: marginX + contentWidth * 0.7, y: footerY, width: contentWidth * 0.3, height: 18),
                    withAttributes: pageNumberAttributes
                )
            }
        }
    }
}
#endif
