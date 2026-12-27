import Foundation

/// Captures a reader's location prior to a non-sequential jump (Outline, Search,
/// Bookmark, internal EPUB link/footnote, or ChapterScrubber seek).
enum ReaderJumpOrigin: Equatable, Hashable, Sendable {
    case pdf(pageIndex: Int)
    case epub(chapterIndex: Int, chapterProgressFraction: Double)
}

/// Active jump-back anchor displayed by the reader's « Revenir à … » Liquid Glass pill.
struct ReaderJumpReturnPoint: Equatable, Hashable, Sendable {
    let origin: ReaderJumpOrigin
    var sequentialStepsSinceJump: Int = 0

    var buttonLabel: String {
        switch origin {
        case .pdf(let pageIndex):
            return "Revenir à p. \(max(0, pageIndex) + 1)"
        case .epub(let chapterIndex, _):
            return "Revenir au Ch. \(max(0, chapterIndex) + 1)"
        }
    }

    var accessibilityLabel: String {
        switch origin {
        case .pdf(let pageIndex):
            return "Revenir à la page \(max(0, pageIndex) + 1)"
        case .epub(let chapterIndex, _):
            return "Revenir au chapitre \(max(0, chapterIndex) + 1)"
        }
    }
}

/// Pure, deterministic jump-back state machine shared by EPUB and PDF readers.
///
/// - Ignores no-op jumps (same PDF page, or same EPUB chapter within 5% progress).
/// - Preserves the original pre-jump reading anchor across chained non-sequential jumps
///   (e.g., exploring multiple Outline or Search entries before returning).
/// - Auto-clears after `maxSequentialStepsBeforeAutoClear` (`2`) normal sequential page turns
///   in the new location, or immediately when consumed or dismissed.
struct ReaderJumpHistory: Equatable, Sendable {
    static let maxSequentialStepsBeforeAutoClear: Int = 2
    private static let minimumEPUBFractionDelta: Double = 0.05

    private(set) var returnPoint: ReaderJumpReturnPoint? = nil

    mutating func recordJump(from origin: ReaderJumpOrigin, to destination: ReaderJumpOrigin) {
        guard !Self.isNoOpJump(from: origin, to: destination) else {
            return
        }

        if var existing = returnPoint {
            if Self.isNoOpJump(from: existing.origin, to: destination) {
                returnPoint = nil
                return
            }
            existing.sequentialStepsSinceJump = 0
            returnPoint = existing
        } else {
            returnPoint = ReaderJumpReturnPoint(origin: Self.sanitized(origin))
        }
    }

    @discardableResult
    mutating func consumeReturnPoint() -> ReaderJumpOrigin? {
        guard let origin = returnPoint?.origin else {
            return nil
        }
        returnPoint = nil
        return origin
    }

    mutating func recordSequentialPageTurn() {
        guard var current = returnPoint else {
            return
        }
        current.sequentialStepsSinceJump += 1
        if current.sequentialStepsSinceJump >= Self.maxSequentialStepsBeforeAutoClear {
            returnPoint = nil
        } else {
            returnPoint = current
        }
    }

    mutating func clear() {
        returnPoint = nil
    }

    private static func isNoOpJump(
        from origin: ReaderJumpOrigin,
        to destination: ReaderJumpOrigin
    ) -> Bool {
        switch (origin, destination) {
        case (.pdf(let originPage), .pdf(let destPage)):
            return originPage == destPage
        case (.epub(let originChapter, let originFraction), .epub(let destChapter, let destFraction)):
            guard originChapter == destChapter else {
                return false
            }
            let safeOrigin = originFraction.isFinite ? min(max(originFraction, 0.0), 1.0) : 0.0
            let safeDest = destFraction.isFinite ? min(max(destFraction, 0.0), 1.0) : 0.0
            return abs(safeOrigin - safeDest) < minimumEPUBFractionDelta
        default:
            return false
        }
    }

    private static func sanitized(_ origin: ReaderJumpOrigin) -> ReaderJumpOrigin {
        switch origin {
        case .pdf(let pageIndex):
            return .pdf(pageIndex: max(0, pageIndex))
        case .epub(let chapterIndex, let fraction):
            let clamped = fraction.isFinite ? min(max(fraction, 0.0), 1.0) : 0.0
            return .epub(chapterIndex: max(0, chapterIndex), chapterProgressFraction: clamped)
        }
    }
}
