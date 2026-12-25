import SwiftUI

struct EditorialRGB: Equatable, Hashable, Sendable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        self.red = UInt8((hex >> 16) & 0xFF)
        self.green = UInt8((hex >> 8) & 0xFF)
        self.blue = UInt8(hex & 0xFF)
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    var color: Color {
        Color(
            .sRGB,
            red: Double(red) / 255.0,
            green: Double(green) / 255.0,
            blue: Double(blue) / 255.0,
            opacity: 1.0
        )
    }
}

extension Color {
    init(hex: UInt32) {
        let rgb = EditorialRGB(hex: hex)
        self.init(
            .sRGB,
            red: Double(rgb.red) / 255.0,
            green: Double(rgb.green) / 255.0,
            blue: Double(rgb.blue) / 255.0,
            opacity: 1.0
        )
    }
}

enum EditorialPalette {
    static let papierHex = "#FAF8F4"
    static let sepiaHex = "#F4ECD8"
    static let nuitHex = "#141413"
    static let encreHex = "#1C1B18"

    static let pierreHex = "#6E6A63"
    static let bordureHex = "#E5E0D5"
    static let surfaceEleveeHex = "#FFFFFF"
    static let encreNuitHex = "#EDEAE2"

    static let papierValue: UInt32 = 0xFAF8F4
    static let sepiaValue: UInt32 = 0xF4ECD8
    static let nuitValue: UInt32 = 0x141413
    static let encreValue: UInt32 = 0x1C1B18

    static let pierreValue: UInt32 = 0x6E6A63
    static let bordureValue: UInt32 = 0xE5E0D5
    static let surfaceEleveeValue: UInt32 = 0xFFFFFF
    static let encreNuitValue: UInt32 = 0xEDEAE2

    static let papierRGB = EditorialRGB(hex: papierValue)
    static let sepiaRGB = EditorialRGB(hex: sepiaValue)
    static let nuitRGB = EditorialRGB(hex: nuitValue)
    static let encreRGB = EditorialRGB(hex: encreValue)

    static let pierreRGB = EditorialRGB(hex: pierreValue)
    static let bordureRGB = EditorialRGB(hex: bordureValue)
    static let surfaceEleveeRGB = EditorialRGB(hex: surfaceEleveeValue)
    static let encreNuitRGB = EditorialRGB(hex: encreNuitValue)

    static let papier = Color(hex: papierValue)
    static let sepia = Color(hex: sepiaValue)
    static let nuit = Color(hex: nuitValue)
    static let encre = Color(hex: encreValue)

    static let pierre = Color(hex: pierreValue)
    static let bordure = Color(hex: bordureValue)
    static let surfaceElevee = Color(hex: surfaceEleveeValue)
    static let encreNuit = Color(hex: encreNuitValue)
}

enum ReadingTheme: String, CaseIterable, Identifiable, Equatable, Sendable {
    case papier
    case sepia
    case nuit

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .papier:
            return "Papier"
        case .sepia:
            return "Sépia"
        case .nuit:
            return "Nuit"
        }
    }

    var backgroundHex: String {
        switch self {
        case .papier:
            return EditorialPalette.papierHex
        case .sepia:
            return EditorialPalette.sepiaHex
        case .nuit:
            return EditorialPalette.nuitHex
        }
    }

    var backgroundRGB: EditorialRGB {
        switch self {
        case .papier:
            return EditorialPalette.papierRGB
        case .sepia:
            return EditorialPalette.sepiaRGB
        case .nuit:
            return EditorialPalette.nuitRGB
        }
    }

    var backgroundColor: Color {
        backgroundRGB.color
    }

    var foregroundHex: String {
        switch self {
        case .papier, .sepia:
            return EditorialPalette.encreHex
        case .nuit:
            return EditorialPalette.encreNuitHex
        }
    }

    var foregroundRGB: EditorialRGB {
        switch self {
        case .papier, .sepia:
            return EditorialPalette.encreRGB
        case .nuit:
            return EditorialPalette.encreNuitRGB
        }
    }

    var foregroundColor: Color {
        foregroundRGB.color
    }
}
