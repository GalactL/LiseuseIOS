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

enum LibrarySortOption: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recentlyRead
    case title
    case author
    case recentlyAdded
    case progress

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyRead:
            return "Récemment lu"
        case .title:
            return "Titre (A → Z)"
        case .author:
            return "Auteur (A → Z)"
        case .recentlyAdded:
            return "Ajouté récemment"
        case .progress:
            return "Progression"
        }
    }

    var shortTitle: String {
        switch self {
        case .recentlyRead:
            return "Trier"
        case .title:
            return "Titre"
        case .author:
            return "Auteur"
        case .recentlyAdded:
            return "Ajouté"
        case .progress:
            return "Progression"
        }
    }

    var systemImage: String {
        switch self {
        case .recentlyRead:
            return "clock"
        case .title:
            return "textformat.abc"
        case .author:
            return "person"
        case .recentlyAdded:
            return "calendar.badge.plus"
        case .progress:
            return "chart.bar"
        }
    }

    func sort(_ books: [Book]) -> [Book] {
        books.sorted { lhs, rhs in
            switch self {
            case .recentlyRead:
                let lhsDate = lhs.lastOpenedAt ?? lhs.addedAt
                let rhsDate = rhs.lastOpenedAt ?? rhs.addedAt
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return Self.compareTitles(lhs, rhs)

            case .title:
                let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if titleOrder != .orderedSame {
                    return titleOrder == .orderedAscending
                }
                if lhs.addedAt != rhs.addedAt {
                    return lhs.addedAt > rhs.addedAt
                }
                return lhs.id.uuidString < rhs.id.uuidString

            case .author:
                let lhsAuthor = Self.normalizedAuthor(for: lhs)
                let rhsAuthor = Self.normalizedAuthor(for: rhs)
                switch (lhsAuthor, rhsAuthor) {
                case let (left?, right?):
                    let authorOrder = left.localizedCaseInsensitiveCompare(right)
                    if authorOrder != .orderedSame {
                        return authorOrder == .orderedAscending
                    }
                    return Self.compareTitles(lhs, rhs)
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    return Self.compareTitles(lhs, rhs)
                }

            case .recentlyAdded:
                if lhs.addedAt != rhs.addedAt {
                    return lhs.addedAt > rhs.addedAt
                }
                return Self.compareTitles(lhs, rhs)

            case .progress:
                let lhsProgress = Self.readingProgress(for: lhs)
                let rhsProgress = Self.readingProgress(for: rhs)
                if lhsProgress != rhsProgress {
                    return lhsProgress > rhsProgress
                }
                let lhsDate = lhs.lastOpenedAt ?? lhs.addedAt
                let rhsDate = rhs.lastOpenedAt ?? rhs.addedAt
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return Self.compareTitles(lhs, rhs)
            }
        }
    }

    static func readingProgress(for book: Book) -> Double {
        if book.status == .finished {
            return 1.0
        }

        switch book.format {
        case .pdf:
            if book.pageCount > 1 {
                let clampedPage = min(max(book.currentPageIndex, 0), book.pageCount - 1)
                return Double(clampedPage) / Double(book.pageCount - 1)
            }
            if book.pageCount == 1 {
                return book.currentPageIndex > 0 ? 1.0 : 0.0
            }
            return 0.0

        case .epub:
            let clampedChapterProgress = book.chapterProgressFraction.isFinite
                ? min(max(book.chapterProgressFraction, 0.0), 1.0)
                : 0.0
            let chapterCount = max(1, book.pageCount)
            let clampedChapter = min(max(book.currentChapterIndex, 0), chapterCount - 1)
            return min(
                1.0,
                max(0.0, (Double(clampedChapter) + clampedChapterProgress) / Double(chapterCount))
            )
        }
    }

    private static func normalizedAuthor(for book: Book) -> String? {
        guard let trimmed = book.author?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func compareTitles(_ lhs: Book, _ rhs: Book) -> Bool {
        let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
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
