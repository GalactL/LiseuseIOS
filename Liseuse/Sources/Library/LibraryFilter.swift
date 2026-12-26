import Foundation

enum LibraryStatusFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case reading
    case paused
    case toRead
    case finished
    case favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return "Tous"
        case .reading:
            return "En cours"
        case .paused:
            return "En pause"
        case .toRead:
            return "À lire"
        case .finished:
            return "Terminé"
        case .favorites:
            return "Favoris"
        }
    }

    func matches(_ book: Book) -> Bool {
        switch self {
        case .all:
            return true
        case .reading:
            return book.status == .reading
        case .paused:
            return book.status == .paused
        case .toRead:
            return book.status == .toRead
        case .finished:
            return book.status == .finished
        case .favorites:
            return book.isFavorite
        }
    }
}

enum LibraryDisplayMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case grid
    case list

    var id: String { rawValue }
}

enum LibraryStatusTransition {
    static func automaticStatus(for book: Book) -> ReadingStatus {
        switch book.format {
        case .pdf:
            if book.pageCount <= 0 {
                return book.status
            }
            if book.pageCount == 1 {
                return book.currentPageIndex > 0 ? .finished : .toRead
            }
            if book.currentPageIndex >= book.pageCount - 1 {
                return .finished
            }
            if book.currentPageIndex > 0 {
                return .reading
            }
            return .toRead

        case .epub:
            let clampedChapterProgress = book.chapterProgressFraction.isFinite
                ? min(max(book.chapterProgressFraction, 0.0), 1.0)
                : 0.0
            let progress: Double
            if book.pageCount <= 0 {
                progress = clampedChapterProgress
            } else {
                let clampedChapter = min(max(book.currentChapterIndex, 0), book.pageCount - 1)
                progress = min(
                    1.0,
                    max(0.0, (Double(clampedChapter) + clampedChapterProgress) / Double(book.pageCount))
                )
            }
            if progress >= 0.999 {
                return .finished
            }
            if book.currentChapterIndex > 0 || clampedChapterProgress > 0.001 {
                return .reading
            }
            return .toRead
        }
    }

    static func applyingAutomaticStatus(to book: Book) -> Book {
        var updated = book
        updated.status = automaticStatus(for: book)
        return updated
    }
}
