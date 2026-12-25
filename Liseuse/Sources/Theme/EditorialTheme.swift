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
        self = EditorialRGB(hex: hex).color
    }
}

enum EditorialPalette {
    static let papierRGB = EditorialRGB(hex: 0xFAF8F4)
    static let sepiaRGB = EditorialRGB(hex: 0xF4ECD8)
    static let nuitRGB = EditorialRGB(hex: 0x141413)
    static let encreRGB = EditorialRGB(hex: 0x1C1B18)

    static let pierreRGB = EditorialRGB(hex: 0x6E6A63)
    static let bordureRGB = EditorialRGB(hex: 0xE5E0D5)
    static let surfaceEleveeRGB = EditorialRGB(hex: 0xFFFFFF)
    static let encreNuitRGB = EditorialRGB(hex: 0xEDEAE2)

    static let papierHex = papierRGB.hexString
    static let sepiaHex = sepiaRGB.hexString
    static let nuitHex = nuitRGB.hexString
    static let encreHex = encreRGB.hexString

    static let pierreHex = pierreRGB.hexString
    static let bordureHex = bordureRGB.hexString
    static let surfaceEleveeHex = surfaceEleveeRGB.hexString
    static let encreNuitHex = encreNuitRGB.hexString

    static let papier = papierRGB.color
    static let sepia = sepiaRGB.color
    static let nuit = nuitRGB.color
    static let encre = encreRGB.color

    static let pierre = pierreRGB.color
    static let bordure = bordureRGB.color
    static let surfaceElevee = surfaceEleveeRGB.color
    static let encreNuit = encreNuitRGB.color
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

    var backgroundHex: String {
        backgroundRGB.hexString
    }

    var backgroundColor: Color {
        backgroundRGB.color
    }

    var foregroundRGB: EditorialRGB {
        switch self {
        case .papier, .sepia:
            return EditorialPalette.encreRGB
        case .nuit:
            return EditorialPalette.encreNuitRGB
        }
    }

    var foregroundHex: String {
        foregroundRGB.hexString
    }

    var foregroundColor: Color {
        foregroundRGB.color
    }
}
