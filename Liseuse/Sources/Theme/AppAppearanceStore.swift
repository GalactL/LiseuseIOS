import Foundation
import Observation
import SwiftUI

enum AppThemeSyncPolicy {
    static func syncedReadingTheme(
        for mode: AppAppearanceMode,
        current: ReadingTheme?
    ) -> ReadingTheme? {
        switch mode {
        case .dark:
            switch current {
            case .sepia:
                return .sepia
            case .none, .papier, .nuit:
                return .nuit
            }
        case .light:
            switch current {
            case .nuit:
                return .papier
            case .sepia:
                return .sepia
            case .papier:
                return .papier
            case .none:
                return nil
            }
        }
    }

    static func syncedDefaultReaderTheme(
        for mode: AppAppearanceMode,
        current: ReadingTheme
    ) -> ReadingTheme {
        switch mode {
        case .dark:
            return current == .sepia ? .sepia : .nuit
        case .light:
            return current == .sepia ? .sepia : .papier
        }
    }
}

@MainActor
@Observable
final class AppAppearanceStore {
    static let appearanceModeKey = "liseuse.appearanceMode"
    static let isReducedGlassEnabledKey = "liseuse.appearance.isReducedGlassEnabled"

    @ObservationIgnored private let userDefaults: UserDefaults

    var mode: AppAppearanceMode {
        didSet {
            userDefaults.set(mode.rawValue, forKey: Self.appearanceModeKey)
        }
    }

    var isReducedGlassEnabled: Bool {
        didSet {
            userDefaults.set(isReducedGlassEnabled, forKey: Self.isReducedGlassEnabledKey)
        }
    }

    var colorScheme: ColorScheme {
        mode.colorScheme
    }

    var palette: LiquidGlassPalette {
        LiquidGlassPalette.forMode(mode)
    }

    init(
        userDefaults: UserDefaults = .standard,
        defaultMode: AppAppearanceMode = .light,
        defaultReducedGlass: Bool = false
    ) {
        self.userDefaults = userDefaults
        if let rawValue = userDefaults.string(forKey: Self.appearanceModeKey),
           let storedMode = AppAppearanceMode(rawValue: rawValue) {
            self.mode = storedMode
        } else {
            self.mode = defaultMode
        }

        if userDefaults.object(forKey: Self.isReducedGlassEnabledKey) != nil {
            self.isReducedGlassEnabled = userDefaults.bool(forKey: Self.isReducedGlassEnabledKey)
        } else {
            self.isReducedGlassEnabled = defaultReducedGlass
        }
    }

    func effectiveReducedGlass(systemReduceTransparency: Bool) -> Bool {
        isReducedGlassEnabled || systemReduceTransparency
    }

    func setMode(_ newMode: AppAppearanceMode, syncing libraryStore: LibraryStore? = nil) {
        mode = newMode
        userDefaults.set(newMode.rawValue, forKey: Self.appearanceModeKey)
        libraryStore?.syncReadingThemes(for: newMode)
    }
}
