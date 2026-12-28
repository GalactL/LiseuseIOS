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

enum AppBackgroundColorPreset: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case ardoise
    case neutre
    case papier
    case azur
    case sauge
    case lavande

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ardoise:
            return "Ardoise"
        case .neutre:
            return "Neutre"
        case .papier:
            return "Papier"
        case .azur:
            return "Azur"
        case .sauge:
            return "Sauge"
        case .lavande:
            return "Lavande"
        }
    }

    var lightHex: UInt32 {
        switch self {
        case .ardoise:
            return 0xE6ECF4
        case .neutre:
            return 0xF2F2F7
        case .papier:
            return 0xF3EDE2
        case .azur:
            return 0xDCE8F8
        case .sauge:
            return 0xE1EDE5
        case .lavande:
            return 0xEAE4F6
        }
    }

    var darkHex: UInt32 {
        switch self {
        case .ardoise:
            return 0x0E1117
        case .neutre:
            return 0x121214
        case .papier:
            return 0x1A1713
        case .azur:
            return 0x0C1524
        case .sauge:
            return 0x0E1914
        case .lavande:
            return 0x161221
        }
    }

    private var darkSwatchHex: UInt32 {
        switch self {
        case .ardoise:
            return 0x242D3D
        case .neutre:
            return 0x2C2C32
        case .papier:
            return 0x3B332A
        case .azur:
            return 0x1C3254
        case .sauge:
            return 0x1E392D
        case .lavande:
            return 0x31264A
        }
    }

    func hex(for mode: AppAppearanceMode) -> UInt32 {
        switch mode {
        case .light:
            return lightHex
        case .dark:
            return darkHex
        }
    }

    func color(for mode: AppAppearanceMode) -> Color {
        Self.srgbHexColor(hex(for: mode))
    }

    func swatchColor(for mode: AppAppearanceMode) -> Color {
        switch mode {
        case .light:
            return Self.srgbHexColor(lightHex)
        case .dark:
            return Self.srgbHexColor(darkSwatchHex)
        }
    }

    private static func srgbHexColor(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

@MainActor
@Observable
final class AppAppearanceStore {
    static let appearanceModeKey = "liseuse.appearanceMode"
    static let isReducedGlassEnabledKey = "liseuse.appearance.isReducedGlassEnabled"
    static let backgroundPresetKey = "liseuse.appearance.backgroundPreset"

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

    var backgroundPreset: AppBackgroundColorPreset {
        didSet {
            userDefaults.set(backgroundPreset.rawValue, forKey: Self.backgroundPresetKey)
        }
    }

    var colorScheme: ColorScheme {
        mode.colorScheme
    }

    var palette: LiquidGlassPalette {
        LiquidGlassPalette.forMode(mode)
    }

    var canvasBackgroundColor: Color {
        backgroundPreset.color(for: mode)
    }

    init(
        userDefaults: UserDefaults = .standard,
        defaultMode: AppAppearanceMode = .light,
        defaultReducedGlass: Bool = false,
        defaultBackgroundPreset: AppBackgroundColorPreset = .ardoise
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

        if let rawPreset = userDefaults.string(forKey: Self.backgroundPresetKey),
           let storedPreset = AppBackgroundColorPreset(rawValue: rawPreset) {
            self.backgroundPreset = storedPreset
        } else {
            self.backgroundPreset = defaultBackgroundPreset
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
