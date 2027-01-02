import Foundation
import Observation
import UIKit

/// Coordinates reader-scoped screen auto-lock suppression (`isIdleTimerDisabled`)
/// with a safety inactivity timeout, without modifying iOS system auto-lock settings.
@MainActor
@Observable
final class ReaderIdleTimerController {
    static let shared = ReaderIdleTimerController()
    nonisolated static let defaultInactivityTimeoutSeconds: TimeInterval = 600.0

    let inactivityTimeout: TimeInterval

    private(set) var activeReaderCount: Int = 0
    private(set) var isSceneActive: Bool = true
    private(set) var isIdleTimerDisabled: Bool = false
    private(set) var isTimedOutForInactivity: Bool = false

    var isReaderActive: Bool {
        activeReaderCount > 0
    }

    @ObservationIgnored private let idleTimerDisabledSetter: @MainActor (Bool) -> Void
    @ObservationIgnored private let timeoutScheduler: @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> (@MainActor () -> Void)
    @ObservationIgnored private var timeoutGeneration: UInt64 = 0
    @ObservationIgnored private var cancelPendingTimeout: (@MainActor () -> Void)?

    init(
        inactivityTimeout: TimeInterval = ReaderIdleTimerController.defaultInactivityTimeoutSeconds,
        idleTimerDisabledSetter: (@MainActor (Bool) -> Void)? = nil,
        timeoutScheduler: (@MainActor (TimeInterval, @escaping @MainActor () -> Void) -> (@MainActor () -> Void))? = nil
    ) {
        self.inactivityTimeout = (inactivityTimeout.isFinite && inactivityTimeout > 0)
            ? inactivityTimeout
            : Self.defaultInactivityTimeoutSeconds
        self.idleTimerDisabledSetter = idleTimerDisabledSetter ?? { disabled in
            UIApplication.shared.isIdleTimerDisabled = disabled
        }
        self.timeoutScheduler = timeoutScheduler ?? Self.defaultScheduleTimeout
    }

    func enterReader(isSceneActive: Bool = true) {
        activeReaderCount += 1
        self.isSceneActive = isSceneActive
        if isSceneActive {
            isTimedOutForInactivity = false
            applyIdleTimerDisabled(true)
            scheduleTimeout()
        } else {
            cancelTimeout()
            applyIdleTimerDisabled(false)
        }
    }

    func registerActivity() {
        guard isReaderActive, isSceneActive else {
            return
        }
        isTimedOutForInactivity = false
        applyIdleTimerDisabled(true)
        scheduleTimeout()
    }

    func handleScenePhaseInactiveOrBackground() {
        isSceneActive = false
        cancelTimeout()
        applyIdleTimerDisabled(false)
    }

    func handleScenePhaseActive() {
        isSceneActive = true
        if isReaderActive {
            isTimedOutForInactivity = false
            applyIdleTimerDisabled(true)
            scheduleTimeout()
        } else {
            cancelTimeout()
            applyIdleTimerDisabled(false)
        }
    }

    func exitReader() {
        guard activeReaderCount > 0 else {
            return
        }
        activeReaderCount -= 1
        if activeReaderCount == 0 {
            cancelTimeout()
            isTimedOutForInactivity = false
            isSceneActive = true
            applyIdleTimerDisabled(false)
        }
    }

    // MARK: - Private Helpers

    private func applyIdleTimerDisabled(_ disabled: Bool) {
        guard isIdleTimerDisabled != disabled else {
            return
        }
        isIdleTimerDisabled = disabled
        idleTimerDisabledSetter(disabled)
    }

    private func scheduleTimeout() {
        cancelTimeout()
        timeoutGeneration &+= 1
        let expectedGeneration = timeoutGeneration
        cancelPendingTimeout = timeoutScheduler(inactivityTimeout) { [weak self] in
            self?.handleTimeout(generation: expectedGeneration)
        }
    }

    private func cancelTimeout() {
        timeoutGeneration &+= 1
        let cancel = cancelPendingTimeout
        cancelPendingTimeout = nil
        cancel?()
    }

    private func handleTimeout(generation: UInt64) {
        guard generation == timeoutGeneration,
              isReaderActive,
              isSceneActive else {
            return
        }
        cancelPendingTimeout = nil
        isTimedOutForInactivity = true
        applyIdleTimerDisabled(false)
    }

    private static func defaultScheduleTimeout(
        after delay: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> (@MainActor () -> Void) {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else {
                return
            }
            action()
        }
        return {
            task.cancel()
        }
    }
}
