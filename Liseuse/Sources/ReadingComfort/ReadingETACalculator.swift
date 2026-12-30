import Foundation

/// Display mode for the discrete reader footer bar (cycled directly on screen or chosen in settings).
enum ReaderFooterDisplayMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case chapterTimeRemaining
    case bookTimeRemaining
    case progress
    case hidden

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .chapterTimeRemaining:
            return "Temps restant (chapitre)"
        case .bookTimeRemaining:
            return "Temps restant (livre)"
        case .progress:
            return "Pourcentage"
        case .hidden:
            return "Masqué"
        }
    }

    var shortDisplayName: String {
        switch self {
        case .chapterTimeRemaining:
            return "Chapitre"
        case .bookTimeRemaining:
            return "Livre"
        case .progress:
            return "%"
        case .hidden:
            return "Masqué"
        }
    }

    var nextCycledMode: ReaderFooterDisplayMode {
        switch self {
        case .chapterTimeRemaining:
            return .bookTimeRemaining
        case .bookTimeRemaining:
            return .progress
        case .progress:
            return .hidden
        case .hidden:
            return .chapterTimeRemaining
        }
    }
}

/// Pure reading-time estimate for the active chapter and full book.
struct ReadingETAEstimate: Equatable, Hashable, Sendable {
    let chapterRemainingSeconds: TimeInterval?
    let bookRemainingSeconds: TimeInterval?
    let effectiveWordsPerMinute: Double?
    let effectiveSecondsPerPage: Double?

    static func formatRemainingDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite && seconds >= 0 else {
            return "< 1 min"
        }
        if seconds < 60 {
            return "< 1 min"
        }

        let roundedMinutes = (seconds / 60.0).rounded()
        guard roundedMinutes.isFinite && roundedMinutes < Double(Int.max) else {
            return "< 1 min"
        }

        let totalMinutes = Int(roundedMinutes)
        if totalMinutes < 60 {
            return "~\(max(1, totalMinutes)) min"
        }

        let hours = totalMinutes / 60
        let remMinutes = totalMinutes % 60
        if remMinutes == 0 {
            return "~\(hours) h"
        }
        return "~\(hours) h \(String(format: "%02d", remMinutes))"
    }

    var formattedChapterRemaining: String? {
        chapterRemainingSeconds.map { "\(Self.formatRemainingDuration($0)) dans le chapitre" }
    }

    var formattedBookRemaining: String? {
        bookRemainingSeconds.map { "\(Self.formatRemainingDuration($0)) dans le livre" }
    }

    var compactChapterRemaining: String? {
        chapterRemainingSeconds.map { Self.formatRemainingDuration($0) }
    }

    var compactBookRemaining: String? {
        bookRemainingSeconds.map { Self.formatRemainingDuration($0) }
    }
}

/// Pure, offline reading pace and remaining-time calculator for EPUB and PDF books.
enum ReadingETACalculator {
    static let defaultEPUBWordsPerMinute: Double = 220.0
    static let minEPUBWordsPerMinute: Double = 90.0
    static let maxEPUBWordsPerMinute: Double = 600.0
    static let defaultPDFSecondsPerPage: Double = 90.0
    static let minPDFSecondsPerPage: Double = 15.0
    static let maxPDFSecondsPerPage: Double = 420.0
    static let minValidSessionDurationSeconds: TimeInterval = 30.0

    private static let minObservedDurationSeconds: TimeInterval = 120.0
    private static let fullConfidenceDurationSeconds: TimeInterval = 900.0
    private static let minObservedEPUBWords: Double = 150.0
    private static let minObservedPDFPages: Int = 2

    static func wordCount(inPlainText text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            let isSpace: Bool
            if scalar.isASCII {
                let v = scalar.value
                isSpace = v == 0x20 || (v >= 0x09 && v <= 0x0D)
            } else {
                isSpace = scalar.properties.isWhitespace
            }
            if isSpace {
                inWord = false
            } else if !inWord {
                inWord = true
                count += 1
            }
        }
        return count
    }

    static func sortedPDFChapterPageIndices(
        from outlineItems: [ReaderOutlineItem],
        pageCount: Int
    ) -> [Int] {
        guard pageCount >= 2, !outlineItems.isEmpty else {
            return []
        }

        var seenPages = Set<Int>()
        var pageIndices: [Int] = []
        pageIndices.reserveCapacity(outlineItems.count)

        for item in outlineItems {
            guard case let .pdfPage(pageIndex) = item.destination,
                  pageIndex >= 0,
                  pageIndex < pageCount,
                  seenPages.insert(pageIndex).inserted else {
                continue
            }
            pageIndices.append(pageIndex)
        }

        guard pageIndices.count >= 2 else {
            return []
        }
        pageIndices.sort()
        return pageIndices
    }

    static func prefixWordCounts(for chapterWordCounts: [Int]) -> [Int] {
        var prefix = Array(repeating: 0, count: chapterWordCounts.count + 1)
        var runningTotal = 0
        for (index, count) in chapterWordCounts.enumerated() {
            runningTotal += max(0, count)
            prefix[index + 1] = runningTotal
        }
        return prefix
    }

    static func estimateEPUB(
        chapterWordCounts: [Int],
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        recentSessions: [ReadingSession],
        book: Book,
        prefixWordCounts: [Int]? = nil
    ) -> ReadingETAEstimate {
        let chapterCount = chapterWordCounts.count
        let usePrefixSums = prefixWordCounts?.count == chapterCount + 1

        let totalBookWords: Int
        if usePrefixSums, let prefixWordCounts {
            totalBookWords = max(0, prefixWordCounts[chapterCount])
        } else {
            totalBookWords = chapterWordCounts.reduce(0) { $0 + max(0, $1) }
        }

        guard chapterCount > 0, totalBookWords > 0 else {
            return ReadingETAEstimate(
                chapterRemainingSeconds: nil,
                bookRemainingSeconds: nil,
                effectiveWordsPerMinute: defaultEPUBWordsPerMinute,
                effectiveSecondsPerPage: nil
            )
        }

        let clampedChapter = min(max(currentChapterIndex, 0), chapterCount - 1)
        let clampedFraction = clampProgress(chapterProgressFraction)

        let wordsReadBeforeCurrent: Int
        let currentChapterWords: Int
        let remainingSubsequentWords: Int
        if usePrefixSums, let prefixWordCounts {
            wordsReadBeforeCurrent = max(0, prefixWordCounts[clampedChapter])
            currentChapterWords = max(0, chapterWordCounts[clampedChapter])
            remainingSubsequentWords = max(0, totalBookWords - prefixWordCounts[clampedChapter + 1])
        } else {
            var before = 0
            for idx in 0..<clampedChapter {
                before += max(0, chapterWordCounts[idx])
            }
            wordsReadBeforeCurrent = before
            currentChapterWords = max(0, chapterWordCounts[clampedChapter])
            var after = 0
            if clampedChapter + 1 < chapterCount {
                for idx in (clampedChapter + 1)..<chapterCount {
                    after += max(0, chapterWordCounts[idx])
                }
            }
            remainingSubsequentWords = after
        }

        let wordsReadInCurrent = Double(currentChapterWords) * clampedFraction
        let totalWordsRead = Double(wordsReadBeforeCurrent) + wordsReadInCurrent

        let validDurationSeconds = totalValidDurationSeconds(
            in: recentSessions,
            forBookID: book.id
        )

        var effectiveWPM = defaultEPUBWordsPerMinute
        if validDurationSeconds >= minObservedDurationSeconds && totalWordsRead >= minObservedEPUBWords {
            let observedWPM = totalWordsRead / (validDurationSeconds / 60.0)
            if observedWPM.isFinite
                && observedWPM >= minEPUBWordsPerMinute
                && observedWPM <= maxEPUBWordsPerMinute {
                let weight = min(1.0, validDurationSeconds / fullConfidenceDurationSeconds)
                effectiveWPM = defaultEPUBWordsPerMinute * (1.0 - weight) + observedWPM * weight
            }
        }

        let remainingChapterWords = max(0.0, Double(currentChapterWords) * (1.0 - clampedFraction))
        let remainingBookWords = remainingChapterWords + Double(remainingSubsequentWords)

        let chapterRemainingSeconds = (remainingChapterWords / effectiveWPM) * 60.0
        let bookRemainingSeconds = (remainingBookWords / effectiveWPM) * 60.0

        return ReadingETAEstimate(
            chapterRemainingSeconds: chapterRemainingSeconds,
            bookRemainingSeconds: bookRemainingSeconds,
            effectiveWordsPerMinute: effectiveWPM,
            effectiveSecondsPerPage: nil
        )
    }

    static func estimatePDF(
        currentPageIndex: Int,
        pageCount: Int,
        outlineItems: [ReaderOutlineItem],
        sortedChapterPageIndices: [Int]? = nil,
        recentSessions: [ReadingSession],
        book: Book
    ) -> ReadingETAEstimate {
        guard pageCount > 0 else {
            return ReadingETAEstimate(
                chapterRemainingSeconds: nil,
                bookRemainingSeconds: nil,
                effectiveWordsPerMinute: nil,
                effectiveSecondsPerPage: defaultPDFSecondsPerPage
            )
        }

        let clampedPageIndex = min(max(currentPageIndex, 0), pageCount - 1)
        let validDurationSeconds = totalValidDurationSeconds(
            in: recentSessions,
            forBookID: book.id
        )

        let pagesRead = max(0, clampedPageIndex)
        var effectiveSPP = defaultPDFSecondsPerPage
        if validDurationSeconds >= minObservedDurationSeconds && pagesRead >= minObservedPDFPages {
            let observedSPP = validDurationSeconds / Double(pagesRead)
            if observedSPP.isFinite
                && observedSPP >= minPDFSecondsPerPage
                && observedSPP <= maxPDFSecondsPerPage {
                let weight = min(1.0, validDurationSeconds / fullConfidenceDurationSeconds)
                effectiveSPP = defaultPDFSecondsPerPage * (1.0 - weight) + observedSPP * weight
            }
        }

        let bookRemainingPages = max(0, pageCount - 1 - clampedPageIndex)
        let bookRemainingSeconds = Double(bookRemainingPages) * effectiveSPP

        let chapterPageIndices = sortedChapterPageIndices
            ?? sortedPDFChapterPageIndices(from: outlineItems, pageCount: pageCount)
        let chapterRemainingSeconds: TimeInterval?
        if chapterPageIndices.count >= 2 {
            let nextChapterStartPage = chapterPageIndices.first(where: { $0 > clampedPageIndex })
                ?? (pageCount - 1)
            let chapterRemainingPages = max(0, nextChapterStartPage - clampedPageIndex)
            chapterRemainingSeconds = Double(chapterRemainingPages) * effectiveSPP
        } else {
            chapterRemainingSeconds = nil
        }

        return ReadingETAEstimate(
            chapterRemainingSeconds: chapterRemainingSeconds,
            bookRemainingSeconds: bookRemainingSeconds,
            effectiveWordsPerMinute: nil,
            effectiveSecondsPerPage: effectiveSPP
        )
    }

    // MARK: - Helpers

    private static func clampProgress(_ value: Double) -> Double {
        guard value.isFinite else {
            return 0.0
        }
        return min(max(value, 0.0), 1.0)
    }

    private static func totalValidDurationSeconds(
        in sessions: [ReadingSession],
        forBookID bookID: UUID
    ) -> TimeInterval {
        sessions.reduce(0.0) { total, session in
            guard session.bookID == bookID,
                  session.activeDurationSeconds.isFinite,
                  session.activeDurationSeconds >= minValidSessionDurationSeconds else {
                return total
            }
            return total + session.activeDurationSeconds
        }
    }
}
