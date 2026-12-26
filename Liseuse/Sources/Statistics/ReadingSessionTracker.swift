import Foundation
import Observation

@MainActor
@Observable
final class ReadingSessionTracker {
    private final class HeartbeatTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?

        func replace(with newTask: Task<Void, Never>?) {
            lock.lock()
            let previous = task
            task = newTask
            lock.unlock()
            previous?.cancel()
        }

        func cancel() {
            replace(with: nil)
        }
    }

    static let defaultInactivityTimeoutSeconds: TimeInterval = 120.0
    static let defaultHeartbeatIntervalSeconds: TimeInterval = 15.0

    private(set) var isTracking: Bool = false
    private(set) var isPausedForInactivity: Bool = false
    private(set) var currentSessionActiveSeconds: TimeInterval = 0

    let bookID: UUID
    let inactivityTimeout: TimeInterval

    private let nowProvider: @MainActor () -> Date
    private let persistSession: @MainActor (
        _ bookID: UUID,
        _ startedAt: Date,
        _ endedAt: Date,
        _ activeDurationSeconds: TimeInterval
    ) -> Void
    private let enableHeartbeat: Bool

    @ObservationIgnored private var segmentStartedAt: Date?
    @ObservationIgnored private var lastActivityAt: Date?
    @ObservationIgnored private var lastTickAt: Date?
    @ObservationIgnored private var hasStarted: Bool = false
    @ObservationIgnored private var isPermanentlyStopped: Bool = false
    private let heartbeatBox = HeartbeatTaskBox()

    init(
        bookID: UUID,
        inactivityTimeout: TimeInterval = ReadingSessionTracker.defaultInactivityTimeoutSeconds,
        enableHeartbeat: Bool = true,
        nowProvider: @escaping @MainActor () -> Date = { Date() },
        persistSession: @escaping @MainActor (
            _ bookID: UUID,
            _ startedAt: Date,
            _ endedAt: Date,
            _ activeDurationSeconds: TimeInterval
        ) -> Void
    ) {
        self.bookID = bookID
        self.inactivityTimeout = (inactivityTimeout.isFinite && inactivityTimeout > 0)
            ? inactivityTimeout
            : Self.defaultInactivityTimeoutSeconds
        self.enableHeartbeat = enableHeartbeat
        self.nowProvider = nowProvider
        self.persistSession = persistSession
    }

    convenience init(
        bookID: UUID,
        store: LibraryStore,
        inactivityTimeout: TimeInterval = ReadingSessionTracker.defaultInactivityTimeoutSeconds,
        enableHeartbeat: Bool = true,
        nowProvider: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.init(
            bookID: bookID,
            inactivityTimeout: inactivityTimeout,
            enableHeartbeat: enableHeartbeat,
            nowProvider: nowProvider,
            persistSession: { [weak store] bookID, startedAt, endedAt, activeDurationSeconds in
                _ = store?.recordReadingSession(
                    bookID: bookID,
                    startedAt: startedAt,
                    endedAt: endedAt,
                    activeDurationSeconds: activeDurationSeconds
                )
            }
        )
    }

    deinit {
        heartbeatBox.cancel()
    }

    func start() {
        guard !isPermanentlyStopped, !isTracking else {
            return
        }

        let now = nowProvider()
        hasStarted = true
        isTracking = true
        isPausedForInactivity = false
        segmentStartedAt = now
        lastActivityAt = now
        lastTickAt = now
        currentSessionActiveSeconds = 0
        startHeartbeatIfNeeded()
    }

    func registerActivity() {
        guard isTracking else {
            return
        }

        let now = nowProvider()
        _ = settleElapsedTime(upTo: now)
        lastActivityAt = now
        lastTickAt = now
        isPausedForInactivity = false
    }

    func evaluateInactivity() {
        guard isTracking else {
            return
        }

        let now = nowProvider()
        _ = settleElapsedTime(upTo: now)
    }

    func handleScenePhaseInactiveOrBackground() {
        pauseAndFlush()
    }

    func pauseAndFlush() {
        guard isTracking else {
            return
        }

        let now = nowProvider()
        let effectiveEnd = settleElapsedTime(upTo: now)
        flushCurrentSegment(endedAt: effectiveEnd)

        isTracking = false
        isPausedForInactivity = false
        segmentStartedAt = nil
        lastActivityAt = nil
        lastTickAt = nil
        currentSessionActiveSeconds = 0
        cancelHeartbeat()
    }

    func handleScenePhaseActive() {
        resume()
    }

    func resume() {
        guard hasStarted, !isPermanentlyStopped, !isTracking else {
            return
        }

        let now = nowProvider()
        isTracking = true
        isPausedForInactivity = false
        segmentStartedAt = now
        lastActivityAt = now
        lastTickAt = now
        currentSessionActiveSeconds = 0
        startHeartbeatIfNeeded()
    }

    func stopAndFlush() {
        guard !isPermanentlyStopped else {
            return
        }

        if isTracking {
            let now = nowProvider()
            let effectiveEnd = settleElapsedTime(upTo: now)
            flushCurrentSegment(endedAt: effectiveEnd)
        }

        isPermanentlyStopped = true
        isTracking = false
        isPausedForInactivity = false
        segmentStartedAt = nil
        lastActivityAt = nil
        lastTickAt = nil
        currentSessionActiveSeconds = 0
        cancelHeartbeat()
    }

    // MARK: - Private Helpers

    @discardableResult
    private func settleElapsedTime(upTo now: Date) -> Date {
        guard let lastTick = lastTickAt,
              let lastActivity = lastActivityAt else {
            return now
        }

        let inactivityCutoff = lastActivity.addingTimeInterval(inactivityTimeout)
        let effectiveEnd = min(now, inactivityCutoff)

        if !isPausedForInactivity, effectiveEnd > lastTick {
            currentSessionActiveSeconds += effectiveEnd.timeIntervalSince(lastTick)
        }

        if now > lastTick {
            lastTickAt = now
        }

        if now >= inactivityCutoff {
            isPausedForInactivity = true
        }

        if let startedAt = segmentStartedAt {
            return max(startedAt, effectiveEnd)
        }
        return effectiveEnd
    }

    private func flushCurrentSegment(endedAt: Date) {
        let duration = currentSessionActiveSeconds
        guard duration.isFinite,
              duration >= 1.0,
              let startedAt = segmentStartedAt else {
            return
        }

        let clampedEndedAt = max(startedAt, endedAt)
        currentSessionActiveSeconds = 0
        persistSession(bookID, startedAt, clampedEndedAt, duration)
    }

    private func startHeartbeatIfNeeded() {
        guard enableHeartbeat else {
            return
        }
        cancelHeartbeat()
        let sleepNanoseconds = UInt64(Self.defaultHeartbeatIntervalSeconds * 1_000_000_000)
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: sleepNanoseconds)
                guard !Task.isCancelled else {
                    break
                }
                guard let self, self.isTracking else {
                    break
                }
                self.evaluateInactivity()
            }
        }
        heartbeatBox.replace(with: task)
    }

    private func cancelHeartbeat() {
        heartbeatBox.cancel()
    }
}
