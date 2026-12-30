import Foundation
import XCTest
@testable import Liseuse

final class ReadingStatisticsTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-reading-stats-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        vaultDirectory = nil
        try super.tearDownWithError()
    }

    @MainActor
    private func makeStore(keyStore: InMemoryVaultKeyStore = InMemoryVaultKeyStore()) -> LibraryStore {
        let vaultDir = vaultDirectory!
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            }
        )
    }

    private func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.firstWeekday = 2 // Monday (ISO / French week)
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 12,
        minute: Int = 0,
        calendar: Calendar
    ) -> Date {
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: 0
        )
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: - 1. ReadingSessionTracker: Active Accrual, 120s Inactivity Cutoff, Resume & Scene Lifecycle

    @MainActor
    func testSessionTrackerActiveAccrualInactivityCutoffAndResume() {
        let bookID = UUID()
        var currentTime = Date(timeIntervalSince1970: 1_740_000_000)
        var persisted: [(bookID: UUID, startedAt: Date, endedAt: Date, duration: TimeInterval)] = []

        let tracker = ReadingSessionTracker(
            bookID: bookID,
            inactivityTimeout: 120.0,
            enableHeartbeat: false,
            nowProvider: { currentTime },
            persistSession: { id, startedAt, endedAt, duration in
                persisted.append((id, startedAt, endedAt, duration))
            }
        )

        tracker.start()
        XCTAssertTrue(tracker.isTracking)
        XCTAssertFalse(tracker.isPausedForInactivity)

        // Active reading: +45s, activity, +30s -> 75s accrued
        currentTime = currentTime.addingTimeInterval(45)
        tracker.registerActivity()
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 45, accuracy: 0.001)
        XCTAssertFalse(tracker.isPausedForInactivity)

        currentTime = currentTime.addingTimeInterval(30)
        tracker.registerActivity()
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 75, accuracy: 0.001)

        // Idle for 10 minutes (600s) -> accrues ONLY 120s then pauses
        currentTime = currentTime.addingTimeInterval(600)
        tracker.evaluateInactivity()
        XCTAssertTrue(tracker.isPausedForInactivity)
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 195, accuracy: 0.001)

        // Additional idle time while paused must not accrue anything
        currentTime = currentTime.addingTimeInterval(300)
        tracker.evaluateInactivity()
        XCTAssertTrue(tracker.isPausedForInactivity)
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 195, accuracy: 0.001)

        // User resumes interacting -> unpauses and resumes accruing from currentTime
        tracker.registerActivity()
        XCTAssertFalse(tracker.isPausedForInactivity)
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 195, accuracy: 0.001)

        currentTime = currentTime.addingTimeInterval(25)
        tracker.stopAndFlush()

        XCTAssertFalse(tracker.isTracking)
        XCTAssertEqual(tracker.currentSessionActiveSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted[0].bookID, bookID)
        XCTAssertEqual(persisted[0].duration, 220, accuracy: 0.001)

        // Calling stopAndFlush() twice is strictly idempotent
        currentTime = currentTime.addingTimeInterval(100)
        tracker.stopAndFlush()
        XCTAssertEqual(persisted.count, 1)

        // Scene returning active after permanent stop does not restart tracking
        tracker.handleScenePhaseActive()
        XCTAssertFalse(tracker.isTracking)
    }

    @MainActor
    func testSessionTrackerBackgroundFlushIgnoresGapAndSubSecondSessionsIgnored() {
        let bookID = UUID()
        var currentTime = Date(timeIntervalSince1970: 1_740_100_000)
        var persisted: [(startedAt: Date, endedAt: Date, duration: TimeInterval)] = []

        let tracker = ReadingSessionTracker(
            bookID: bookID,
            inactivityTimeout: 120.0,
            enableHeartbeat: false,
            nowProvider: { currentTime },
            persistSession: { _, startedAt, endedAt, duration in
                persisted.append((startedAt, endedAt, duration))
            }
        )

        // Start and background after 50s -> flushes 50s once
        let seg1Start = currentTime
        tracker.start()
        currentTime = currentTime.addingTimeInterval(50)
        tracker.handleScenePhaseInactiveOrBackground()

        XCTAssertFalse(tracker.isTracking)
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted[0].startedAt, seg1Start)
        XCTAssertEqual(persisted[0].endedAt, seg1Start.addingTimeInterval(50))
        XCTAssertEqual(persisted[0].duration, 50, accuracy: 0.001)

        // Repeated background notification must not double-flush
        currentTime = currentTime.addingTimeInterval(10)
        tracker.handleScenePhaseInactiveOrBackground()
        XCTAssertEqual(persisted.count, 1)

        // Long background gap (30 minutes) must NEVER be counted
        currentTime = currentTime.addingTimeInterval(1_800)
        let seg2Start = currentTime
        tracker.handleScenePhaseActive()
        XCTAssertTrue(tracker.isTracking)

        // Short active segment (< 1s) is ignored when pausing
        currentTime = currentTime.addingTimeInterval(0.4)
        tracker.handleScenePhaseInactiveOrBackground()
        XCTAssertEqual(persisted.count, 1)

        // Resume again, read 35s, then stopAndFlush -> persists second segment only
        currentTime = currentTime.addingTimeInterval(60)
        let seg3Start = currentTime
        tracker.handleScenePhaseActive()
        currentTime = currentTime.addingTimeInterval(35)
        tracker.stopAndFlush()

        XCTAssertEqual(persisted.count, 2)
        XCTAssertEqual(persisted[1].startedAt, seg3Start)
        XCTAssertEqual(persisted[1].endedAt, seg3Start.addingTimeInterval(35))
        XCTAssertEqual(persisted[1].duration, 35, accuracy: 0.001)
        XCTAssertNotEqual(seg2Start, seg3Start)
    }

    @MainActor
    func testSessionTrackerPersistsThroughLibraryStoreAndVaultReload() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre Suivi"),
                fileExtension: "pdf"
            )
        )

        // Vault rejects invalid duration and unknown book
        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        let t0 = Date(timeIntervalSince1970: 1_740_200_000)
        XCTAssertThrowsError(
            try directVault.addReadingSession(
                ReadingSession(bookID: book.id, startedAt: t0, endedAt: t0, activeDurationSeconds: 0)
            )
        )
        XCTAssertThrowsError(
            try directVault.addReadingSession(
                ReadingSession(bookID: UUID(), startedAt: t0, endedAt: t0.addingTimeInterval(30), activeDurationSeconds: 30)
            )
        ) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        // Sub-second session ignored by store
        XCTAssertNil(
            store.recordReadingSession(
                bookID: book.id,
                startedAt: t0,
                endedAt: t0.addingTimeInterval(0.5),
                activeDurationSeconds: 0.5
            )
        )
        XCTAssertTrue(store.readingSessions.isEmpty)

        // Tracker persists into encrypted catalog via convenience init
        var clock = t0
        let tracker = ReadingSessionTracker(
            bookID: book.id,
            store: store,
            enableHeartbeat: false,
            nowProvider: { clock }
        )
        tracker.start()
        clock = clock.addingTimeInterval(90)
        tracker.stopAndFlush()

        XCTAssertEqual(store.readingSessions.count, 1)
        XCTAssertEqual(store.readingSessions[0].bookID, book.id)
        XCTAssertEqual(store.readingSessions[0].startedAt, t0)
        XCTAssertEqual(store.readingSessions[0].endedAt, t0.addingTimeInterval(90))
        XCTAssertEqual(store.readingSessions[0].activeDurationSeconds, 90, accuracy: 0.001)

        // Reload fresh store backed by same encrypted vault
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.readingSessions.count, 1)
        XCTAssertEqual(reloadedStore.readingSessions[0].activeDurationSeconds, 90, accuracy: 0.001)
    }

    // MARK: - 2. ReadingStatisticsCalculator: Sums, Streaks & Per-Book Breakdown

    func testStatisticsCalculatorSumsStreaksYearBoundaryAndPerBookStats() {
        let calendar = makeCalendar()
        let pdfBook = Book(
            title: "Histoire de France",
            author: "Auteur A",
            sha256: String(repeating: "a", count: 64),
            fileSizeBytes: 1_000,
            format: .pdf,
            pageCount: 100
        )
        let epubBook = Book(
            title: "Roman d'Hiver",
            author: "Auteur B",
            sha256: String(repeating: "b", count: 64),
            fileSizeBytes: 2_000,
            format: .epub,
            pageCount: 12
        )
        let deletedBookID = UUID()

        // Empty summary
        let emptySummary = ReadingStatisticsCalculator.summarize(
            sessions: [],
            books: [pdfBook, epubBook],
            referenceDate: makeDate(year: 2025, month: 1, day: 15, calendar: calendar),
            calendar: calendar
        )
        XCTAssertTrue(emptySummary.isEmpty)
        XCTAssertEqual(emptySummary.currentStreakDays, 0)
        XCTAssertEqual(emptySummary.longestStreakDays, 0)

        // Reference date: Wednesday 2025-01-15 (week starts Monday 2025-01-13)
        let refDate = makeDate(year: 2025, month: 1, day: 15, hour: 18, calendar: calendar)

        // 5-day longest streak crossing year boundary: Dec 29, 30, 31 (2024) + Jan 1, 2 (2025)
        // Current 3-day streak: Jan 13, Jan 14, Jan 15 (all within this week!)
        let sessions: [ReadingSession] = [
            makeSession(bookID: pdfBook.id, date: makeDate(year: 2024, month: 12, day: 29, calendar: calendar), seconds: 300),
            makeSession(bookID: pdfBook.id, date: makeDate(year: 2024, month: 12, day: 30, calendar: calendar), seconds: 300),
            makeSession(bookID: epubBook.id, date: makeDate(year: 2024, month: 12, day: 31, calendar: calendar), seconds: 600),
            makeSession(bookID: epubBook.id, date: makeDate(year: 2025, month: 1, day: 1, calendar: calendar), seconds: 600),
            makeSession(bookID: epubBook.id, date: makeDate(year: 2025, month: 1, day: 2, calendar: calendar), seconds: 600),
            // Current week (Mon Jan 13, Tue Jan 14, Wed Jan 15)
            makeSession(bookID: epubBook.id, date: makeDate(year: 2025, month: 1, day: 13, hour: 9, calendar: calendar), seconds: 900),
            makeSession(bookID: pdfBook.id, date: makeDate(year: 2025, month: 1, day: 14, hour: 10, calendar: calendar), seconds: 450),
            makeSession(bookID: epubBook.id, date: makeDate(year: 2025, month: 1, day: 15, hour: 8, calendar: calendar), seconds: 1_200),
            makeSession(bookID: deletedBookID, date: makeDate(year: 2025, month: 1, day: 15, hour: 11, calendar: calendar), seconds: 100),
            // Invalid sessions ignored
            makeSession(bookID: pdfBook.id, date: refDate, seconds: 0.5),
            makeSession(bookID: pdfBook.id, date: refDate, seconds: .nan)
        ]

        let summary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [pdfBook, epubBook],
            referenceDate: refDate,
            calendar: calendar
        )

        XCTAssertFalse(summary.isEmpty)
        XCTAssertEqual(summary.totalSessionCount, 9)
        XCTAssertEqual(summary.todayDurationSeconds, 1_300, accuracy: 0.001)
        XCTAssertEqual(summary.thisWeekDurationSeconds, 2_650, accuracy: 0.001)
        XCTAssertEqual(summary.totalDurationSeconds, 5_050, accuracy: 0.001)
        XCTAssertEqual(summary.currentStreakDays, 3)
        XCTAssertEqual(summary.longestStreakDays, 5)

        // Per-book stats include only existing books, sorted by totalDurationSeconds descending
        XCTAssertEqual(summary.perBookStats.count, 2)
        XCTAssertEqual(summary.perBookStats[0].bookID, epubBook.id)
        XCTAssertEqual(summary.perBookStats[0].format, .epub)
        XCTAssertEqual(summary.perBookStats[0].totalDurationSeconds, 3_900, accuracy: 0.001)
        XCTAssertEqual(summary.perBookStats[0].sessionCount, 5)

        XCTAssertEqual(summary.perBookStats[1].bookID, pdfBook.id)
        XCTAssertEqual(summary.perBookStats[1].format, .pdf)
        XCTAssertEqual(summary.perBookStats[1].totalDurationSeconds, 1_050, accuracy: 0.001)
        XCTAssertEqual(summary.perBookStats[1].sessionCount, 3)
    }

    func testCurrentStreakAliveFromYesterdayAndResetsAfterTwoDayGap() {
        let calendar = makeCalendar()
        let bookID = UUID()
        let sessions = [
            makeSession(bookID: bookID, date: makeDate(year: 2025, month: 3, day: 10, calendar: calendar), seconds: 600),
            makeSession(bookID: bookID, date: makeDate(year: 2025, month: 3, day: 11, calendar: calendar), seconds: 600),
            makeSession(bookID: bookID, date: makeDate(year: 2025, month: 3, day: 12, calendar: calendar), seconds: 600)
        ]

        // Reference is March 13 (last read yesterday March 12) -> streak still alive at 3!
        let yesterdaySummary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [],
            referenceDate: makeDate(year: 2025, month: 3, day: 13, calendar: calendar),
            calendar: calendar
        )
        XCTAssertEqual(yesterdaySummary.currentStreakDays, 3)
        XCTAssertEqual(yesterdaySummary.longestStreakDays, 3)
        XCTAssertEqual(yesterdaySummary.todayDurationSeconds, 0, accuracy: 0.001)

        // Reference is March 14 (2-day gap since March 12) -> current streak resets to 0, longest remains 3!
        let gapSummary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [],
            referenceDate: makeDate(year: 2025, month: 3, day: 14, calendar: calendar),
            calendar: calendar
        )
        XCTAssertEqual(gapSummary.currentStreakDays, 0)
        XCTAssertEqual(gapSummary.longestStreakDays, 3)
    }

    // MARK: - 3. ReadingDurationFormatter

    func testReadingDurationFormatterEdgeCases() {
        XCTAssertEqual(ReadingDurationFormatter.format(-10), "0 min")
        XCTAssertEqual(ReadingDurationFormatter.format(0), "0 min")
        XCTAssertEqual(ReadingDurationFormatter.format(.nan), "0 min")
        XCTAssertEqual(ReadingDurationFormatter.format(.infinity), "0 min")

        XCTAssertEqual(ReadingDurationFormatter.format(1), "< 1 min")
        XCTAssertEqual(ReadingDurationFormatter.format(59), "< 1 min")

        XCTAssertEqual(ReadingDurationFormatter.format(60), "1 min")
        XCTAssertEqual(ReadingDurationFormatter.format(90), "2 min")
        XCTAssertEqual(ReadingDurationFormatter.format(1_500), "25 min")
        XCTAssertEqual(ReadingDurationFormatter.format(3_540), "59 min")
        XCTAssertEqual(ReadingDurationFormatter.format(3_590), "1 h")

        XCTAssertEqual(ReadingDurationFormatter.format(3_600), "1 h")
        XCTAssertEqual(ReadingDurationFormatter.format(3_660), "1 h 01")
        XCTAssertEqual(ReadingDurationFormatter.format(5_400), "1 h 30")
        XCTAssertEqual(ReadingDurationFormatter.format(7_200), "2 h")
        XCTAssertEqual(ReadingDurationFormatter.format(7_500), "2 h 05")

        XCTAssertEqual(ReadingDurationFormatter.formatStreak(-2), "0 jour")
        XCTAssertEqual(ReadingDurationFormatter.formatStreak(0), "0 jour")
        XCTAssertEqual(ReadingDurationFormatter.formatStreak(1), "1 jour")
        XCTAssertEqual(ReadingDurationFormatter.formatStreak(7), "7 jours")
    }

    // MARK: - 4. Summary Equality Stability for Memoization

    func testStatisticsSummaryEqualityIgnoresUnrelatedBookProgressChangesAndReflectsRenames() {
        let calendar = makeCalendar()
        let refDate = makeDate(year: 2025, month: 4, day: 10, hour: 15, calendar: calendar)
        var book = Book(
            title: "Essai Initial",
            author: "Camille",
            sha256: String(repeating: "c", count: 64),
            fileSizeBytes: 1_024,
            format: .pdf,
            pageCount: 120,
            currentPageIndex: 5
        )
        let sessions = [
            makeSession(bookID: book.id, date: refDate, seconds: 600)
        ]

        let initialSummary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [book],
            referenceDate: refDate,
            calendar: calendar
        )

        // Page turns and lastOpenedAt updates do not alter the memoized summary value
        book.currentPageIndex = 42
        book.lastOpenedAt = refDate.addingTimeInterval(30)
        let afterPageTurnSummary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [book],
            referenceDate: refDate,
            calendar: calendar
        )
        XCTAssertEqual(afterPageTurnSummary, initialSummary)

        // Book rename produces an unequal summary so StatisticsView refreshes
        book.title = "Essai Renommé"
        let afterRenameSummary = ReadingStatisticsCalculator.summarize(
            sessions: sessions,
            books: [book],
            referenceDate: refDate,
            calendar: calendar
        )
        XCTAssertNotEqual(afterRenameSummary, initialSummary)
        XCTAssertEqual(afterRenameSummary.perBookStats.first?.title, "Essai Renommé")
    }

    func testStatisticsBookMetadataSnapshotIgnoresReadingProgressAndDetectsMetadataChanges() {
        let baseDate = Date(timeIntervalSince1970: 1_745_000_000)
        var book = Book(
            title: "Roman d'Origine",
            author: "Camille",
            sha256: String(repeating: "d", count: 64),
            fileSizeBytes: 2_048,
            format: .epub,
            pageCount: 20,
            currentPageIndex: 1,
            chapterProgressFraction: 0.1,
            status: .toRead,
            lastOpenedAt: baseDate
        )
        let secondBook = Book(
            title: "Autre Livre",
            author: "Laurent",
            sha256: String(repeating: "e", count: 64),
            fileSizeBytes: 1_024,
            format: .pdf,
            pageCount: 50
        )

        let baseline = StatisticsBookMetadataSnapshot.make(from: [book])

        // Reading progress and session metadata changes must not alter the snapshot
        book.currentPageIndex = 12
        book.chapterProgressFraction = 0.85
        book.lastOpenedAt = baseDate.addingTimeInterval(120)
        book.status = .reading
        XCTAssertEqual(StatisticsBookMetadataSnapshot.make(from: [book]), baseline)

        book.status = .finished
        XCTAssertEqual(StatisticsBookMetadataSnapshot.make(from: [book]), baseline)

        // Title change is detected
        var renamedTitleBook = book
        renamedTitleBook.title = "Roman Renommé"
        XCTAssertNotEqual(StatisticsBookMetadataSnapshot.make(from: [renamedTitleBook]), baseline)

        // Author change is detected
        var renamedAuthorBook = book
        renamedAuthorBook.author = "Nouvel Auteur"
        XCTAssertNotEqual(StatisticsBookMetadataSnapshot.make(from: [renamedAuthorBook]), baseline)

        var clearedAuthorBook = book
        clearedAuthorBook.author = nil
        XCTAssertNotEqual(StatisticsBookMetadataSnapshot.make(from: [clearedAuthorBook]), baseline)

        // Book list membership change (addition / removal) is detected
        XCTAssertNotEqual(StatisticsBookMetadataSnapshot.make(from: [book, secondBook]), baseline)
        XCTAssertNotEqual(StatisticsBookMetadataSnapshot.make(from: []), baseline)
    }

    @MainActor
    func testSessionTrackerStopsHeartbeatWhenPausedForInactivityAndRestartsOnActivity() {
        let bookID = UUID()
        var currentTime = Date(timeIntervalSince1970: 1_745_100_000)

        let tracker = ReadingSessionTracker(
            bookID: bookID,
            inactivityTimeout: 120.0,
            enableHeartbeat: true,
            nowProvider: { currentTime },
            persistSession: { _, _, _, _ in }
        )
        defer { tracker.stopAndFlush() }

        XCTAssertFalse(tracker.isHeartbeatRunning)

        tracker.start()
        XCTAssertTrue(tracker.isTracking)
        XCTAssertFalse(tracker.isPausedForInactivity)
        XCTAssertTrue(tracker.isHeartbeatRunning)

        // Still active before inactivity cutoff -> heartbeat keeps running
        currentTime = currentTime.addingTimeInterval(60)
        tracker.evaluateInactivity()
        XCTAssertFalse(tracker.isPausedForInactivity)
        XCTAssertTrue(tracker.isHeartbeatRunning)

        // Past inactivity cutoff -> pauses and stops 15s heartbeat timer to save battery
        currentTime = currentTime.addingTimeInterval(120)
        tracker.evaluateInactivity()
        XCTAssertTrue(tracker.isPausedForInactivity)
        XCTAssertFalse(tracker.isHeartbeatRunning)

        // New user activity resumes tracking and cleanly restarts the heartbeat timer
        currentTime = currentTime.addingTimeInterval(30)
        tracker.registerActivity()
        XCTAssertFalse(tracker.isPausedForInactivity)
        XCTAssertTrue(tracker.isHeartbeatRunning)

        // Stopping cancels the heartbeat timer
        tracker.stopAndFlush()
        XCTAssertFalse(tracker.isHeartbeatRunning)
    }

    @MainActor
    func testBookMetadataRevisionIgnoresReadingProgressAndBumpsOnMetadataChanges() throws {
        let store = makeStore()
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 10, title: "Revision Test"),
                fileExtension: "pdf"
            )
        )

        let baselineRevision = store.bookMetadataRevision

        // Reading progress and status mutations must not bump bookMetadataRevision
        store.markBookOpened(id: book.id)
        store.savePDFReadingState(
            bookID: book.id,
            currentPageIndex: 3,
            preferredTheme: .sepia,
            autoCropMargins: true,
            didAdvancePosition: true
        )
        store.toggleFavorite(id: book.id)
        store.setStatus(.paused, for: book.id)
        store.updateProgress(for: book.id, pageIndex: 4)
        XCTAssertEqual(store.bookMetadataRevision, baselineRevision)

        // Metadata rename bumps bookMetadataRevision
        store.renameBook(id: book.id, title: "Revision Renommée", author: "Auteur")
        let afterRenameRevision = store.bookMetadataRevision
        XCTAssertNotEqual(afterRenameRevision, baselineRevision)

        // Deleting book bumps bookMetadataRevision
        store.deleteBook(id: book.id)
        XCTAssertNotEqual(store.bookMetadataRevision, afterRenameRevision)
    }

    // MARK: - Helpers

    private func makeSession(bookID: UUID, date: Date, seconds: TimeInterval) -> ReadingSession {
        ReadingSession(
            bookID: bookID,
            startedAt: date,
            endedAt: date.addingTimeInterval(max(0, seconds.isFinite ? seconds : 0)),
            activeDurationSeconds: seconds
        )
    }
}
