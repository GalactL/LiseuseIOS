import Foundation

struct BookReadingStatistic: Identifiable, Equatable, Hashable, Sendable {
    let bookID: UUID
    let title: String
    let author: String?
    let format: BookFormat
    let totalDurationSeconds: TimeInterval
    let sessionCount: Int
    let lastReadAt: Date

    var id: UUID { bookID }
}

struct ReadingStatisticsSummary: Equatable, Sendable {
    let todayDurationSeconds: TimeInterval
    let thisWeekDurationSeconds: TimeInterval
    let totalDurationSeconds: TimeInterval
    let currentStreakDays: Int
    let longestStreakDays: Int
    let totalSessionCount: Int
    let perBookStats: [BookReadingStatistic]

    var isEmpty: Bool { totalSessionCount == 0 }
}

enum ReadingStatisticsCalculator {
    static func summarize(
        sessions: [ReadingSession],
        books: [Book],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ReadingStatisticsSummary {
        let validSessions = sessions.filter {
            $0.activeDurationSeconds.isFinite && $0.activeDurationSeconds >= 1.0
        }

        guard !validSessions.isEmpty else {
            return ReadingStatisticsSummary(
                todayDurationSeconds: 0,
                thisWeekDurationSeconds: 0,
                totalDurationSeconds: 0,
                currentStreakDays: 0,
                longestStreakDays: 0,
                totalSessionCount: 0,
                perBookStats: []
            )
        }

        let weekInterval = calendar.dateInterval(of: .weekOfYear, for: referenceDate)
        let fallbackRollingStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: referenceDate)
        )

        var todayDuration: TimeInterval = 0
        var thisWeekDuration: TimeInterval = 0
        var totalDuration: TimeInterval = 0
        var activeDays = Set<Date>()

        let booksByID = Dictionary(
            books.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        struct BookAccumulator {
            var totalDuration: TimeInterval = 0
            var sessionCount: Int = 0
            var lastReadAt: Date = .distantPast
        }
        var accumulatorsByBookID: [UUID: BookAccumulator] = [:]

        for session in validSessions {
            let duration = session.activeDurationSeconds
            totalDuration += duration

            if calendar.isDate(session.startedAt, inSameDayAs: referenceDate) {
                todayDuration += duration
            }

            if let weekInterval {
                if session.startedAt >= weekInterval.start && session.startedAt < weekInterval.end {
                    thisWeekDuration += duration
                }
            } else if let fallbackRollingStart,
                      session.startedAt >= fallbackRollingStart && session.startedAt <= referenceDate {
                thisWeekDuration += duration
            }

            activeDays.insert(calendar.startOfDay(for: session.startedAt))

            if booksByID[session.bookID] != nil {
                var acc = accumulatorsByBookID[session.bookID] ?? BookAccumulator()
                acc.totalDuration += duration
                acc.sessionCount += 1
                let sessionLatestDate = max(session.startedAt, session.endedAt)
                if sessionLatestDate > acc.lastReadAt {
                    acc.lastReadAt = sessionLatestDate
                }
                accumulatorsByBookID[session.bookID] = acc
            }
        }

        let currentStreak = computeCurrentStreak(
            activeDays: activeDays,
            referenceDate: referenceDate,
            calendar: calendar
        )
        let longestStreak = computeLongestStreak(
            activeDays: activeDays,
            calendar: calendar
        )

        let perBookStats: [BookReadingStatistic] = accumulatorsByBookID.compactMap { bookID, acc in
            guard let book = booksByID[bookID] else {
                return nil
            }
            return BookReadingStatistic(
                bookID: book.id,
                title: book.title,
                author: book.author,
                format: book.format,
                totalDurationSeconds: acc.totalDuration,
                sessionCount: acc.sessionCount,
                lastReadAt: acc.lastReadAt
            )
        }.sorted { lhs, rhs in
            if lhs.totalDurationSeconds != rhs.totalDurationSeconds {
                return lhs.totalDurationSeconds > rhs.totalDurationSeconds
            }
            if lhs.lastReadAt != rhs.lastReadAt {
                return lhs.lastReadAt > rhs.lastReadAt
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.bookID.uuidString < rhs.bookID.uuidString
        }

        return ReadingStatisticsSummary(
            todayDurationSeconds: todayDuration,
            thisWeekDurationSeconds: thisWeekDuration,
            totalDurationSeconds: totalDuration,
            currentStreakDays: currentStreak,
            longestStreakDays: longestStreak,
            totalSessionCount: validSessions.count,
            perBookStats: perBookStats
        )
    }

    private static func computeCurrentStreak(
        activeDays: Set<Date>,
        referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        let todayStart = calendar.startOfDay(for: referenceDate)
        let anchor: Date?
        if activeDays.contains(todayStart) {
            anchor = todayStart
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart)
            .map({ calendar.startOfDay(for: $0) }),
            activeDays.contains(yesterday) {
            anchor = yesterday
        } else {
            anchor = nil
        }

        guard let startAnchor = anchor else {
            return 0
        }

        var streak = 0
        var cursor: Date? = startAnchor
        while let day = cursor, activeDays.contains(day) {
            streak += 1
            cursor = calendar.date(byAdding: .day, value: -1, to: day)
                .map { calendar.startOfDay(for: $0) }
        }
        return streak
    }

    private static func computeLongestStreak(
        activeDays: Set<Date>,
        calendar: Calendar
    ) -> Int {
        let sortedDays = activeDays.sorted()
        guard !sortedDays.isEmpty else {
            return 0
        }

        var longest = 1
        var currentRun = 1

        for index in 1..<sortedDays.count {
            let previous = sortedDays[index - 1]
            let current = sortedDays[index]
            if let expectedNext = calendar.date(byAdding: .day, value: 1, to: previous)
                .map({ calendar.startOfDay(for: $0) }),
               expectedNext == current {
                currentRun += 1
                if currentRun > longest {
                    longest = currentRun
                }
            } else {
                currentRun = 1
            }
        }

        return longest
    }
}

enum ReadingDurationFormatter {
    static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "0 min"
        }
        if seconds < 60 {
            return "< 1 min"
        }

        let totalMinutes = max(1, Int((seconds / 60.0).rounded()))
        if totalMinutes < 60 {
            return "\(totalMinutes) min"
        }

        let hours = totalMinutes / 60
        let remainingMinutes = totalMinutes % 60
        if remainingMinutes == 0 {
            return "\(hours) h"
        }
        return String(format: "%d h %02d", hours, remainingMinutes)
    }

    static func formatStreak(_ days: Int) -> String {
        let safeDays = max(0, days)
        switch safeDays {
        case 0:
            return "0 jour"
        case 1:
            return "1 jour"
        default:
            return "\(safeDays) jours"
        }
    }
}
