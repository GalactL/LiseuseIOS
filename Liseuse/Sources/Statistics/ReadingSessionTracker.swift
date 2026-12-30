import Foundation
import Observation

@MainActor
@Observable
final class ReadingSessionTracker {
    private final class HeartbeatTaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Task<Void, Never>?

        var isRunning: Bool {
            lock.lock()
            let active = task != nil
            lock.unlock()
            return active
        }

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

    nonisolated static let defaultInactivityTimeoutSeconds: TimeInterval = 120.0
    nonisolated static let defaultHeartbeatIntervalSeconds: TimeInterval = 15.0

    private(set) var isTracking: Bool = false
    private(set) var isPausedForInactivity: Bool = false
    private(set) var currentSessionActiveSeconds: TimeInterval = 0

    internal var isHeartbeatRunning: Bool {
        heartbeatBox.isRunning
    }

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
        nowProvider: (@MainActor () -> Date)? = nil,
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
        self.nowProvider = nowProvider ?? { Date() }
        self.persistSession = persistSession
    }

    convenience init(
        bookID: UUID,
        store: LibraryStore,
        inactivityTimeout: TimeInterval = ReadingSessionTracker.defaultInactivityTimeoutSeconds,
        enableHeartbeat: Bool = true,
        nowProvider: (@MainActor () -> Date)? = nil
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
        setTracking(true)
        setPausedForInactivity(false)
        segmentStartedAt = now
        lastActivityAt = now
        lastTickAt = now
        setCurrentSessionActiveSeconds(0)
        startHeartbeatIfNeeded()
    }

    func registerActivity() {
        guard isTracking else {
            return
        }

        let now = nowProvider()
        _ = settleElapsedTime(upTo: now)
        let wasPaused = isPausedForInactivity
        lastActivityAt = now
        lastTickAt = now
        setPausedForInactivity(false)
        if wasPaused || !heartbeatBox.isRunning {
            startHeartbeatIfNeeded()
        }
    }

    func evaluateInactivity() {
        guard isTracking else {
            return
        }

        if isPausedForInactivity {
            cancelHeartbeat()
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

        setTracking(false)
        setPausedForInactivity(false)
        segmentStartedAt = nil
        lastActivityAt = nil
        lastTickAt = nil
        setCurrentSessionActiveSeconds(0)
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
        setTracking(true)
        setPausedForInactivity(false)
        segmentStartedAt = now
        lastActivityAt = now
        lastTickAt = now
        setCurrentSessionActiveSeconds(0)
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
        setTracking(false)
        setPausedForInactivity(false)
        segmentStartedAt = nil
        lastActivityAt = nil
        lastTickAt = nil
        setCurrentSessionActiveSeconds(0)
        cancelHeartbeat()
    }

    // MARK: - Private Helpers

    private func setTracking(_ newValue: Bool) {
        if isTracking != newValue {
            isTracking = newValue
        }
    }

    private func setPausedForInactivity(_ newValue: Bool) {
        if isPausedForInactivity != newValue {
            isPausedForInactivity = newValue
        }
    }

    private func setCurrentSessionActiveSeconds(_ newValue: TimeInterval) {
        if currentSessionActiveSeconds != newValue {
            currentSessionActiveSeconds = newValue
        }
    }

    @discardableResult
    private func settleElapsedTime(upTo now: Date) -> Date {
        guard let lastTick = lastTickAt,
              let lastActivity = lastActivityAt else {
            return now
        }

        let inactivityCutoff = lastActivity.addingTimeInterval(inactivityTimeout)
        let effectiveEnd = min(now, inactivityCutoff)

        if !isPausedForInactivity, effectiveEnd > lastTick {
            let delta = effectiveEnd.timeIntervalSince(lastTick)
            if delta > 0 {
                setCurrentSessionActiveSeconds(currentSessionActiveSeconds + delta)
            }
        }

        if now > lastTick {
            lastTickAt = now
        }

        if now >= inactivityCutoff {
            setPausedForInactivity(true)
            cancelHeartbeat()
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
        setCurrentSessionActiveSeconds(0)
        persistSession(bookID, startedAt, clampedEndedAt, duration)
    }

    private func startHeartbeatIfNeeded() {
        guard enableHeartbeat, isTracking, !isPausedForInactivity else {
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
                guard let self, self.isTracking, !self.isPausedForInactivity else {
                    break
                }
                self.evaluateInactivity()
                if self.isPausedForInactivity {
                    break
                }
            }
        }
        heartbeatBox.replace(with: task)
    }

    private func cancelHeartbeat() {
        heartbeatBox.cancel()
    }
}
