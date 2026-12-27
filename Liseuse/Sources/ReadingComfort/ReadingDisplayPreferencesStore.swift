import Foundation
import Observation
import SwiftUI
import UIKit

/// Persists global and on-screen visibility preferences for estimated remaining reading time.
@MainActor
@Observable
final class ReadingDisplayPreferencesStore {
    static let isRemainingTimeEnabledKey = "liseuse.reader.isRemainingTimeEnabled"
    static let footerDisplayModeKey = "liseuse.reader.footerDisplayMode"
    static let hasSeenDoubleTapHintKey = "liseuse.reader.hasSeenDoubleTapHint"

    @ObservationIgnored private let userDefaults: UserDefaults

    var isRemainingTimeEnabled: Bool {
        didSet {
            userDefaults.set(isRemainingTimeEnabled, forKey: Self.isRemainingTimeEnabledKey)
        }
    }

    var footerDisplayMode: ReaderFooterDisplayMode {
        didSet {
            userDefaults.set(footerDisplayMode.rawValue, forKey: Self.footerDisplayModeKey)
        }
    }

    var hasSeenDoubleTapHint: Bool {
        didSet {
            userDefaults.set(hasSeenDoubleTapHint, forKey: Self.hasSeenDoubleTapHintKey)
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        if let storedEnabled = userDefaults.object(forKey: Self.isRemainingTimeEnabledKey) as? Bool {
            self.isRemainingTimeEnabled = storedEnabled
        } else {
            self.isRemainingTimeEnabled = true
        }

        if let rawMode = userDefaults.string(forKey: Self.footerDisplayModeKey),
           let storedMode = ReaderFooterDisplayMode(rawValue: rawMode) {
            self.footerDisplayMode = storedMode
        } else {
            self.footerDisplayMode = .chapterTimeRemaining
        }

        if let storedSeenHint = userDefaults.object(forKey: Self.hasSeenDoubleTapHintKey) as? Bool {
            self.hasSeenDoubleTapHint = storedSeenHint
        } else {
            self.hasSeenDoubleTapHint = false
        }
    }

    func markDoubleTapHintSeen() {
        guard !hasSeenDoubleTapHint else {
            return
        }
        hasSeenDoubleTapHint = true
    }

    func shouldShowDoubleTapHint(
        isScreenshotMode: Bool,
        isHUDVisible: Bool
    ) -> Bool {
        !isScreenshotMode && !isHUDVisible && !hasSeenDoubleTapHint
    }

    func cycleFooterDisplayMode() {
        guard isRemainingTimeEnabled else {
            return
        }
        footerDisplayMode = footerDisplayMode.nextCycledMode
    }

    func hideFooterFromScreen() {
        footerDisplayMode = .hidden
    }

    func footerText(
        estimate: ReadingETAEstimate?,
        progressText: String
    ) -> String? {
        guard isRemainingTimeEnabled else {
            return nil
        }

        switch footerDisplayMode {
        case .hidden:
            return nil
        case .chapterTimeRemaining:
            return estimate?.formattedChapterRemaining
                ?? estimate?.formattedBookRemaining
                ?? progressText
        case .bookTimeRemaining:
            return estimate?.formattedBookRemaining ?? progressText
        case .progress:
            return progressText
        }
    }

    func hudRemainingTimeText(estimate: ReadingETAEstimate?) -> String? {
        guard isRemainingTimeEnabled, let estimate else {
            return nil
        }
        return estimate.compactChapterRemaining ?? estimate.compactBookRemaining
    }
}

/// Reusable settings block for toggling remaining reading time and selecting the reader footer mode.
struct ReaderRemainingTimeSettingsSection: View {
    @Bindable var preferences: ReadingDisplayPreferencesStore
    let primaryColor: Color
    let secondaryColor: Color
    let accentColor: Color
    let hairlineColor: Color
    let showsHeader: Bool

    init(
        preferences: ReadingDisplayPreferencesStore,
        primaryColor: Color,
        secondaryColor: Color,
        accentColor: Color,
        hairlineColor: Color,
        showsHeader: Bool = true
    ) {
        self.preferences = preferences
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.accentColor = accentColor
        self.hairlineColor = hairlineColor
        self.showsHeader = showsHeader
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsHeader {
                Text("TEMPS RESTANT ESTIMÉ")
                    .font(.caption.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(secondaryColor)
            }

            Toggle(isOn: $preferences.isRemainingTimeEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Temps restant estimé")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                    Text("Affiche l'estimation en lecture ; touchez le bas de l'écran pour la masquer ou changer d'affichage")
                        .font(.caption)
                        .foregroundStyle(secondaryColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(accentColor)

            if preferences.isRemainingTimeEnabled {
                Rectangle()
                    .fill(hairlineColor)
                    .frame(height: 0.5)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Pied de page en lecture")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)

                    Picker("Pied de page en lecture", selection: $preferences.footerDisplayMode) {
                        ForEach(ReaderFooterDisplayMode.allCases) { mode in
                            Text(mode.shortDisplayName)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(accentColor)
                    .accessibilityLabel("Pied de page en lecture")
                }
            }
        }
    }
}

/// Discrete centered bottom reading footer that cycles display modes or hides on direct tap
/// without intercepting left/right page-turn zones.
struct ReaderDiscreteFooterBar: View {
    let preferences: ReadingDisplayPreferencesStore
    let estimate: ReadingETAEstimate?
    let progressText: String
    let textColor: Color
    let isHUDVisible: Bool
    let onCycleTap: (@MainActor () -> Void)?

    init(
        preferences: ReadingDisplayPreferencesStore,
        estimate: ReadingETAEstimate?,
        progressText: String,
        textColor: Color,
        isHUDVisible: Bool,
        onCycleTap: (@MainActor () -> Void)? = nil
    ) {
        self.preferences = preferences
        self.estimate = estimate
        self.progressText = progressText
        self.textColor = textColor
        self.isHUDVisible = isHUDVisible
        self.onCycleTap = onCycleTap
    }

    static func shouldRenderInteractiveButton(
        isHUDVisible: Bool,
        isRemainingTimeEnabled: Bool,
        footerText: String?
    ) -> Bool {
        guard !isHUDVisible, isRemainingTimeEnabled, let footerText else {
            return false
        }
        return !footerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let currentText = preferences.footerText(
            estimate: estimate,
            progressText: progressText
        )

        if Self.shouldRenderInteractiveButton(
            isHUDVisible: isHUDVisible,
            isRemainingTimeEnabled: preferences.isRemainingTimeEnabled,
            footerText: currentText
        ), let currentText {
            Button {
                let feedback = UISelectionFeedbackGenerator()
                feedback.selectionChanged()
                preferences.cycleFooterDisplayMode()
                onCycleTap?()
            } label: {
                Text(currentText)
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(textColor.opacity(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 180, maxWidth: 220, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(currentText)
            .accessibilityHint("Touchez pour changer l'affichage ou masquer le temps restant")
        }
    }
}

/// Subtle one-time floating pill shown on first reader open to explain the double-tap HUD gesture.
/// Strictly non-interactive so it never intercepts single taps or double-taps.
struct ReaderDoubleTapHintPill: View {
    let glass: ReaderGlassPalette

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "hand.tap")
                .font(.caption.weight(.medium))
                .foregroundStyle(glass.accentText)
                .accessibilityHidden(true)

            Text("Touchez le centre ou double-tapez pour afficher les menus")
                .font(.caption.weight(.medium))
                .foregroundStyle(glass.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .readerGlassCapsule(.hud, palette: glass)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Touchez le centre ou double-tapez pour afficher les menus")
    }
}
