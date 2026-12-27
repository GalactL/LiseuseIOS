import Foundation
import Observation
import SwiftUI

struct EyeProtectionSchedule: Equatable, Hashable, Sendable {
    static let defaultStartMinutes: Int = 21 * 60
    static let defaultEndMinutes: Int = 7 * 60

    var isEnabled: Bool
    var startMinutes: Int
    var endMinutes: Int

    init(
        isEnabled: Bool = false,
        startMinutes: Int = EyeProtectionSchedule.defaultStartMinutes,
        endMinutes: Int = EyeProtectionSchedule.defaultEndMinutes
    ) {
        self.isEnabled = isEnabled
        self.startMinutes = Self.clampMinutes(startMinutes)
        self.endMinutes = Self.clampMinutes(endMinutes)
    }

    static func clampMinutes(_ minutes: Int) -> Int {
        min(max(minutes, 0), 1439)
    }

    func isActive(atMinutesOfDay minutes: Int) -> Bool {
        guard isEnabled else {
            return false
        }
        let start = Self.clampMinutes(startMinutes)
        let end = Self.clampMinutes(endMinutes)
        let current = Self.clampMinutes(minutes)

        if start == end {
            return false
        }
        if start < end {
            return current >= start && current < end
        }
        return current >= start || current < end
    }

    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        isActive(atMinutesOfDay: Self.minutes(from: date, calendar: calendar))
    }

    static func formattedTime(minutes: Int) -> String {
        let clamped = clampMinutes(minutes)
        let hours = clamped / 60
        let mins = clamped % 60
        return String(format: "%02d:%02d", hours, mins)
    }

    static func date(fromMinutes minutes: Int, calendar: Calendar = .current) -> Date {
        let clamped = clampMinutes(minutes)
        let reference = Date()
        var components = calendar.dateComponents([.year, .month, .day], from: reference)
        components.hour = clamped / 60
        components.minute = clamped % 60
        components.second = 0
        return calendar.date(from: components) ?? reference
    }

    static func minutes(from date: Date, calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let hours = components.hour ?? 0
        let mins = components.minute ?? 0
        return clampMinutes(hours * 60 + mins)
    }
}

@MainActor
@Observable
final class EyeProtectionController {
    private final class EvaluationTaskBox: @unchecked Sendable {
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

        func hasActiveTask() -> Bool {
            lock.lock()
            let active = task != nil && !(task?.isCancelled ?? true)
            lock.unlock()
            return active
        }
    }

    static let minIntensity: Double = 0.10
    static let maxIntensity: Double = 1.00
    static let defaultIntensity: Double = 0.45
    static let maxOverlayOpacity: Double = 0.35

    static let isEnabledKey = "liseuse.eyeProtection.isEnabled"
    static let intensityKey = "liseuse.eyeProtection.intensity"
    static let isScheduleEnabledKey = "liseuse.eyeProtection.isScheduleEnabled"
    static let scheduleStartMinutesKey = "liseuse.eyeProtection.scheduleStartMinutes"
    static let scheduleEndMinutesKey = "liseuse.eyeProtection.scheduleEndMinutes"

    static func clampIntensity(_ value: Double) -> Double {
        guard value.isFinite else {
            return defaultIntensity
        }
        return min(max(value, minIntensity), maxIntensity)
    }

    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let nowProvider: @Sendable () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let evaluationTaskBox = EvaluationTaskBox()
    @ObservationIgnored private var isPeriodicEvaluationRequested: Bool = false

    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else {
                return
            }
            userDefaults.set(isEnabled, forKey: Self.isEnabledKey)
        }
    }

    var intensity: Double {
        didSet {
            let clamped = Self.clampIntensity(intensity)
            if clamped != intensity {
                intensity = clamped
                return
            }
            guard clamped != oldValue else {
                return
            }
            userDefaults.set(clamped, forKey: Self.intensityKey)
        }
    }

    var isScheduleEnabled: Bool {
        didSet {
            guard isScheduleEnabled != oldValue else {
                return
            }
            userDefaults.set(isScheduleEnabled, forKey: Self.isScheduleEnabledKey)
            evaluateSchedule()
            syncPeriodicEvaluationTask()
        }
    }

    var scheduleStartMinutes: Int {
        didSet {
            let clamped = EyeProtectionSchedule.clampMinutes(scheduleStartMinutes)
            if clamped != scheduleStartMinutes {
                scheduleStartMinutes = clamped
                return
            }
            guard clamped != oldValue else {
                return
            }
            userDefaults.set(clamped, forKey: Self.scheduleStartMinutesKey)
            evaluateSchedule()
        }
    }

    var scheduleEndMinutes: Int {
        didSet {
            let clamped = EyeProtectionSchedule.clampMinutes(scheduleEndMinutes)
            if clamped != scheduleEndMinutes {
                scheduleEndMinutes = clamped
                return
            }
            guard clamped != oldValue else {
                return
            }
            userDefaults.set(clamped, forKey: Self.scheduleEndMinutesKey)
            evaluateSchedule()
        }
    }

    private(set) var isScheduleCurrentlyActive: Bool = false

    var schedule: EyeProtectionSchedule {
        EyeProtectionSchedule(
            isEnabled: isScheduleEnabled,
            startMinutes: scheduleStartMinutes,
            endMinutes: scheduleEndMinutes
        )
    }

    var isEffectivelyActive: Bool {
        isEnabled || (isScheduleEnabled && isScheduleCurrentlyActive)
    }

    var effectiveOverlayOpacity: Double {
        isEffectivelyActive ? Self.clampIntensity(intensity) * Self.maxOverlayOpacity : 0.0
    }

    var intensityPercentage: Int {
        Int((Self.clampIntensity(intensity) * 100.0).rounded())
    }

    init(
        userDefaults: UserDefaults = .standard,
        nowProvider: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current
    ) {
        self.userDefaults = userDefaults
        self.nowProvider = nowProvider
        self.calendar = calendar

        self.isEnabled = (userDefaults.object(forKey: Self.isEnabledKey) as? Bool) ?? false

        if let storedIntensity = userDefaults.object(forKey: Self.intensityKey) as? Double {
            self.intensity = Self.clampIntensity(storedIntensity)
        } else {
            self.intensity = Self.defaultIntensity
        }

        self.isScheduleEnabled = (userDefaults.object(forKey: Self.isScheduleEnabledKey) as? Bool) ?? false

        if let storedStart = userDefaults.object(forKey: Self.scheduleStartMinutesKey) as? Int {
            self.scheduleStartMinutes = EyeProtectionSchedule.clampMinutes(storedStart)
        } else {
            self.scheduleStartMinutes = EyeProtectionSchedule.defaultStartMinutes
        }

        if let storedEnd = userDefaults.object(forKey: Self.scheduleEndMinutesKey) as? Int {
            self.scheduleEndMinutes = EyeProtectionSchedule.clampMinutes(storedEnd)
        } else {
            self.scheduleEndMinutes = EyeProtectionSchedule.defaultEndMinutes
        }

        evaluateSchedule()
    }

    deinit {
        evaluationTaskBox.cancel()
    }

    func evaluateSchedule(at date: Date? = nil) {
        let referenceDate = date ?? nowProvider()
        let newActive = schedule.isActive(at: referenceDate, calendar: calendar)
        if isScheduleCurrentlyActive != newActive {
            isScheduleCurrentlyActive = newActive
        }
    }

    func startPeriodicEvaluation() {
        isPeriodicEvaluationRequested = true
        evaluateSchedule()
        syncPeriodicEvaluationTask()
    }

    func stopPeriodicEvaluation() {
        isPeriodicEvaluationRequested = false
        evaluationTaskBox.cancel()
    }

    private func syncPeriodicEvaluationTask() {
        guard isPeriodicEvaluationRequested, isScheduleEnabled else {
            evaluationTaskBox.cancel()
            return
        }
        guard !evaluationTaskBox.hasActiveTask() else {
            return
        }
        let task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else {
                    break
                }
                self?.evaluateSchedule()
            }
        }
        evaluationTaskBox.replace(with: task)
    }
}

struct EyeProtectionOverlayView: View {
    let controller: EyeProtectionController
    var isDarkSurface: Bool = false

    var body: some View {
        let opacity = controller.effectiveOverlayOpacity
        if opacity > 0.0001 {
            Group {
                if isDarkSurface {
                    Color(.sRGB, red: 1.0, green: 0.68, blue: 0.24, opacity: opacity * 0.78)
                } else {
                    Color(.sRGB, red: 1.0, green: 0.72, blue: 0.28, opacity: opacity)
                        .blendMode(.multiply)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension View {
    func eyeProtectionOverlay(
        _ controller: EyeProtectionController,
        isDarkSurface: Bool = false
    ) -> some View {
        overlay {
            EyeProtectionOverlayView(
                controller: controller,
                isDarkSurface: isDarkSurface
            )
        }
    }
}

struct EyeProtectionControlSection: View {
    @Bindable var controller: EyeProtectionController
    let primaryColor: Color
    let secondaryColor: Color
    let accentColor: Color
    let accentTextColor: Color
    let hairlineColor: Color
    let showsHeader: Bool

    init(
        controller: EyeProtectionController,
        primaryColor: Color,
        secondaryColor: Color,
        accentColor: Color,
        accentTextColor: Color,
        hairlineColor: Color,
        showsHeader: Bool = true
    ) {
        self.controller = controller
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.accentColor = accentColor
        self.accentTextColor = accentTextColor
        self.hairlineColor = hairlineColor
        self.showsHeader = showsHeader
    }

    private var startDateBinding: Binding<Date> {
        Binding(
            get: {
                EyeProtectionSchedule.date(fromMinutes: controller.scheduleStartMinutes)
            },
            set: { newDate in
                let minutes = EyeProtectionSchedule.minutes(from: newDate)
                if controller.scheduleStartMinutes != minutes {
                    controller.scheduleStartMinutes = minutes
                }
            }
        )
    }

    private var endDateBinding: Binding<Date> {
        Binding(
            get: {
                EyeProtectionSchedule.date(fromMinutes: controller.scheduleEndMinutes)
            },
            set: { newDate in
                let minutes = EyeProtectionSchedule.minutes(from: newDate)
                if controller.scheduleEndMinutes != minutes {
                    controller.scheduleEndMinutes = minutes
                }
            }
        )
    }

    private var scheduleStatusHint: String {
        let startText = EyeProtectionSchedule.formattedTime(minutes: controller.scheduleStartMinutes)
        let endText = EyeProtectionSchedule.formattedTime(minutes: controller.scheduleEndMinutes)
        if controller.isEnabled {
            return "Activé manuellement (plage programmée \(startText) – \(endText))."
        }
        if controller.isScheduleCurrentlyActive {
            return "Actif actuellement selon l'horaire (\(startText) – \(endText))."
        }
        return "Programmé de \(startText) à \(endText)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsHeader {
                Text("PROTECTION DES YEUX")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondaryColor)
            }

            Toggle(isOn: $controller.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Protection des yeux")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                    Text("Filtre chaleureux anti-lumière bleue sur toute l'application")
                        .font(.caption)
                        .foregroundStyle(secondaryColor)
                }
            }
            .tint(accentColor)

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Intensité")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                    Spacer()
                    Text("\(controller.intensityPercentage) %")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(accentTextColor)
                }

                Slider(
                    value: $controller.intensity,
                    in: EyeProtectionController.minIntensity...EyeProtectionController.maxIntensity,
                    step: 0.05
                )
                .tint(accentColor)
                .tabSwipeExclusionZone()
                .accessibilityLabel("Intensité de la protection des yeux")
                .accessibilityValue("\(controller.intensityPercentage) pour cent")
            }

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)

            Toggle(isOn: $controller.isScheduleEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Programmation horaire")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                    Text("Active le filtre automatiquement à heures fixes")
                        .font(.caption)
                        .foregroundStyle(secondaryColor)
                }
            }
            .tint(accentColor)

            if controller.isScheduleEnabled {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Début")
                            .font(.subheadline)
                            .foregroundStyle(primaryColor)
                        Spacer()
                        DatePicker(
                            "Début",
                            selection: startDateBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .tint(accentColor)
                    }

                    HStack {
                        Text("Fin")
                            .font(.subheadline)
                            .foregroundStyle(primaryColor)
                        Spacer()
                        DatePicker(
                            "Fin",
                            selection: endDateBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .tint(accentColor)
                    }

                    Text(scheduleStatusHint)
                        .font(.caption)
                        .foregroundStyle(
                            controller.isEffectivelyActive ? accentTextColor : secondaryColor
                        )
                }
                .padding(.top, 2)
            }
        }
    }
}
