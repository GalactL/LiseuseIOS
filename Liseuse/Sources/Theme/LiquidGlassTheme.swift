import SwiftUI

enum AppAppearanceMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .light:
            return "Clair"
        case .dark:
            return "Sombre"
        }
    }

    var colorScheme: ColorScheme {
        switch self {
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

enum LiquidGlassRadii {
    static let tabBar: CGFloat = 32
    static let heroCard: CGFloat = 24
    static let hudCapsule: CGFloat = 24
    static let sheet: CGFloat = 24
    static let detailsDrawer: CGFloat = 28
    static let alert: CGFloat = 22
    static let actionSheet: CGFloat = 22
    static let card: CGFloat = 20
    static let sectionCard: CGFloat = 18
    static let innerRow: CGFloat = 12
    static let input: CGFloat = 12
    static let segmentedTrack: CGFloat = 12
    static let cover: CGFloat = 10
    static let coverCompact: CGFloat = 7
    static let tabBarHeight: CGFloat = 62
    static let tabBarMaxWidth: CGFloat = 460
    static let selectionBarHeight: CGFloat = 58
    static let selectionBarMaxWidth: CGFloat = 332
}

enum LiquidGlassLayout {
    static func tabBarBottomOffset(safeAreaBottom: CGFloat) -> CGFloat {
        guard safeAreaBottom.isFinite else {
            return 10
        }
        if safeAreaBottom <= 0 {
            return 10
        }
        if safeAreaBottom <= 21 {
            return 16
        }
        return 22
    }

    static func tabBarScrollClearance(safeAreaBottom: CGFloat) -> CGFloat {
        guard safeAreaBottom.isFinite else {
            return 92
        }
        if safeAreaBottom <= 0 {
            return 92
        }
        if safeAreaBottom <= 21 {
            return 98
        }
        return 104
    }
}

private func srgbColor(_ red: UInt8, _ green: UInt8, _ blue: UInt8, opacity: Double = 1.0) -> Color {
    Color(
        .sRGB,
        red: Double(red) / 255.0,
        green: Double(green) / 255.0,
        blue: Double(blue) / 255.0,
        opacity: opacity
    )
}

private func hexColor(_ hex: UInt32, opacity: Double = 1.0) -> Color {
    srgbColor(
        UInt8((hex >> 16) & 0xFF),
        UInt8((hex >> 8) & 0xFF),
        UInt8(hex & 0xFF),
        opacity: opacity
    )
}

struct LiquidGlassPalette: Equatable, Sendable {
    let mode: AppAppearanceMode

    let canvasBg: Color
    let haloBlue: Color
    let haloWarm: Color

    let glassTint: Color
    let glassElevatedTint: Color
    let glassNavTint: Color
    let glassSubtleBg: Color
    let glassActivePillBg: Color
    let glassActivePillBorder: Color
    let glassBubbleTint: Color
    let glassBubbleHighlight: Color
    let glassBubbleBorder: Color
    let glassBorder: Color
    let glassOuterRim: Color
    let hairline: Color
    let insetHighlightTop: Color
    let shadowColor: Color

    let reducedTransparencyBg: Color
    let reducedTransparencyCardBg: Color
    let reducedTransparencyNavBg: Color
    let reducedTransparencyBorder: Color

    let textPrimary: Color
    let textSecondary: Color

    let accentFill: Color
    let accentButtonBg: Color
    let accentButtonText: Color
    let accentText: Color
    let accentTintBg: Color

    let destructive: Color
    let destructiveTintBg: Color

    let bookmarkGold: Color
    let favoriteStar: Color
    let favoriteStarStroke: Color

    let coverBadgeBg: Color
    let coverBadgeText: Color
    let coverBadgeBorder: Color
    let coverFallbackTop: Color
    let coverFallbackBottom: Color

    let scrimBg: Color
    let grabber: Color
    let toggleOffBg: Color
    let segmentedActiveBg: Color

    var isDark: Bool {
        mode == .dark
    }

    static let light = LiquidGlassPalette(
        mode: .light,
        canvasBg: hexColor(0xF2F4F8),
        haloBlue: hexColor(0x007AFF, opacity: 0.11),
        haloWarm: srgbColor(218, 192, 152, opacity: 0.18),
        glassTint: srgbColor(255, 255, 255, opacity: 0.58),
        glassElevatedTint: hexColor(0xFCFCFE, opacity: 0.72),
        glassNavTint: hexColor(0xFAFCFF, opacity: 0.66),
        glassSubtleBg: hexColor(0x1C1C1E, opacity: 0.055),
        glassActivePillBg: srgbColor(255, 255, 255, opacity: 0.82),
        glassActivePillBorder: hexColor(0x0066D6, opacity: 0.20),
        glassBubbleTint: srgbColor(255, 255, 255, opacity: 0.78),
        glassBubbleHighlight: srgbColor(255, 255, 255, opacity: 0.96),
        glassBubbleBorder: hexColor(0x0066D6, opacity: 0.22),
        glassBorder: srgbColor(255, 255, 255, opacity: 0.90),
        glassOuterRim: hexColor(0x1D1D1F, opacity: 0.08),
        hairline: hexColor(0x1D1D1F, opacity: 0.10),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.98),
        shadowColor: srgbColor(15, 23, 42, opacity: 0.10),
        reducedTransparencyBg: hexColor(0xF6F8FC),
        reducedTransparencyCardBg: hexColor(0xFFFFFF),
        reducedTransparencyNavBg: hexColor(0xFFFFFF),
        reducedTransparencyBorder: hexColor(0x1D1D1F, opacity: 0.16),
        textPrimary: hexColor(0x1D1D1F),
        textSecondary: hexColor(0x4E525B),
        accentFill: hexColor(0x007AFF),
        accentButtonBg: hexColor(0x0066D6),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x0055B8),
        accentTintBg: hexColor(0x007AFF, opacity: 0.12),
        destructive: hexColor(0xB92618),
        destructiveTintBg: hexColor(0xB92618, opacity: 0.10),
        bookmarkGold: hexColor(0x875C0C),
        favoriteStar: hexColor(0xF5B800),
        favoriteStarStroke: hexColor(0xC98A00),
        coverBadgeBg: srgbColor(255, 255, 255, opacity: 0.86),
        coverBadgeText: hexColor(0x1D1D1F),
        coverBadgeBorder: srgbColor(255, 255, 255, opacity: 0.90),
        coverFallbackTop: hexColor(0xFAF8F4),
        coverFallbackBottom: hexColor(0xECE3D0),
        scrimBg: srgbColor(15, 20, 30, opacity: 0.34),
        grabber: hexColor(0x1D1D1F, opacity: 0.24),
        toggleOffBg: srgbColor(120, 120, 128, opacity: 0.28),
        segmentedActiveBg: hexColor(0xFFFFFF)
    )

    static let dark = LiquidGlassPalette(
        mode: .dark,
        canvasBg: hexColor(0x07080C),
        haloBlue: hexColor(0x0A84FF, opacity: 0.16),
        haloWarm: srgbColor(180, 145, 98, opacity: 0.10),
        glassTint: srgbColor(36, 40, 50, opacity: 0.48),
        glassElevatedTint: srgbColor(30, 34, 44, opacity: 0.68),
        glassNavTint: srgbColor(24, 28, 38, opacity: 0.60),
        glassSubtleBg: srgbColor(255, 255, 255, opacity: 0.08),
        glassActivePillBg: hexColor(0x0A84FF, opacity: 0.24),
        glassActivePillBorder: hexColor(0x64D2FF, opacity: 0.34),
        glassBubbleTint: hexColor(0x0A84FF, opacity: 0.26),
        glassBubbleHighlight: srgbColor(255, 255, 255, opacity: 0.36),
        glassBubbleBorder: hexColor(0x64D2FF, opacity: 0.42),
        glassBorder: srgbColor(255, 255, 255, opacity: 0.24),
        glassOuterRim: srgbColor(255, 255, 255, opacity: 0.07),
        hairline: srgbColor(255, 255, 255, opacity: 0.12),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.32),
        shadowColor: srgbColor(0, 0, 0, opacity: 0.48),
        reducedTransparencyBg: hexColor(0x171920),
        reducedTransparencyCardBg: hexColor(0x20232C),
        reducedTransparencyNavBg: hexColor(0x1E2028),
        reducedTransparencyBorder: srgbColor(255, 255, 255, opacity: 0.22),
        textPrimary: hexColor(0xF5F5F7),
        textSecondary: hexColor(0xBFC0C7),
        accentFill: hexColor(0x0A84FF),
        accentButtonBg: hexColor(0x006CE6),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x64D2FF),
        accentTintBg: hexColor(0x0A84FF, opacity: 0.20),
        destructive: hexColor(0xFF8078),
        destructiveTintBg: hexColor(0xFF8078, opacity: 0.16),
        bookmarkGold: hexColor(0xE5B84B),
        favoriteStar: hexColor(0xFFD60A),
        favoriteStarStroke: hexColor(0xFFD60A),
        coverBadgeBg: srgbColor(22, 24, 30, opacity: 0.82),
        coverBadgeText: hexColor(0xF5F5F7),
        coverBadgeBorder: srgbColor(255, 255, 255, opacity: 0.20),
        coverFallbackTop: hexColor(0x282C36),
        coverFallbackBottom: hexColor(0x1A1D24),
        scrimBg: srgbColor(0, 0, 0, opacity: 0.56),
        grabber: hexColor(0xF5F5F7, opacity: 0.34),
        toggleOffBg: srgbColor(120, 120, 128, opacity: 0.38),
        segmentedActiveBg: srgbColor(255, 255, 255, opacity: 0.16)
    )

    static func forMode(_ mode: AppAppearanceMode) -> LiquidGlassPalette {
        switch mode {
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

struct ReaderGlassPalette: Equatable, Sendable {
    let theme: ReadingTheme
    let isDark: Bool

    let hudTint: Color
    let sheetTint: Color
    let cardTint: Color
    let border: Color
    let outerRim: Color
    let hairline: Color
    let insetHighlightTop: Color
    let shadowColor: Color
    let reducedTransparencyBg: Color

    let textPrimary: Color
    let textSecondary: Color

    let accentFill: Color
    let accentButtonBg: Color
    let accentButtonText: Color
    let accentText: Color
    let bookmarkAccent: Color
    let destructive: Color
    let destructiveTintBg: Color

    let sliderTrack: Color
    let scrimBg: Color
    let grabber: Color
    let segmentedTrackBg: Color

    var colorScheme: ColorScheme {
        isDark ? .dark : .light
    }

    static let papier = ReaderGlassPalette(
        theme: .papier,
        isDark: false,
        hudTint: srgbColor(255, 255, 255, opacity: 0.70),
        sheetTint: srgbColor(252, 251, 248, opacity: 0.78),
        cardTint: srgbColor(255, 255, 255, opacity: 0.66),
        border: srgbColor(255, 255, 255, opacity: 0.94),
        outerRim: srgbColor(28, 27, 24, opacity: 0.10),
        hairline: srgbColor(28, 27, 24, opacity: 0.10),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.98),
        shadowColor: srgbColor(28, 27, 24, opacity: 0.11),
        reducedTransparencyBg: hexColor(0xFFFFFF),
        textPrimary: hexColor(0x1C1B18),
        textSecondary: hexColor(0x54504A),
        accentFill: hexColor(0x007AFF),
        accentButtonBg: hexColor(0x0066D6),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x0055B8),
        bookmarkAccent: hexColor(0x875C0C),
        destructive: hexColor(0xB92618),
        destructiveTintBg: hexColor(0xB92618, opacity: 0.10),
        sliderTrack: srgbColor(28, 27, 24, opacity: 0.16),
        scrimBg: srgbColor(15, 20, 30, opacity: 0.34),
        grabber: srgbColor(28, 27, 24, opacity: 0.24),
        segmentedTrackBg: srgbColor(28, 27, 24, opacity: 0.07)
    )

    static let sepia = ReaderGlassPalette(
        theme: .sepia,
        isDark: false,
        hudTint: srgbColor(250, 243, 227, opacity: 0.72),
        sheetTint: srgbColor(247, 240, 223, opacity: 0.80),
        cardTint: srgbColor(255, 251, 241, opacity: 0.66),
        border: srgbColor(255, 250, 238, opacity: 0.88),
        outerRim: srgbColor(62, 46, 28, opacity: 0.14),
        hairline: srgbColor(62, 46, 28, opacity: 0.14),
        insetHighlightTop: srgbColor(255, 252, 244, opacity: 0.95),
        shadowColor: srgbColor(60, 42, 20, opacity: 0.13),
        reducedTransparencyBg: hexColor(0xFAF3E3),
        textPrimary: hexColor(0x1C1B18),
        textSecondary: hexColor(0x54504A),
        accentFill: hexColor(0x007AFF),
        accentButtonBg: hexColor(0x0060C9),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x0050B3),
        bookmarkAccent: hexColor(0x82570A),
        destructive: hexColor(0xB92618),
        destructiveTintBg: hexColor(0xB92618, opacity: 0.10),
        sliderTrack: srgbColor(28, 27, 24, opacity: 0.18),
        scrimBg: srgbColor(24, 18, 10, opacity: 0.36),
        grabber: srgbColor(28, 27, 24, opacity: 0.24),
        segmentedTrackBg: srgbColor(28, 27, 24, opacity: 0.08)
    )

    static let nuit = ReaderGlassPalette(
        theme: .nuit,
        isDark: true,
        hudTint: srgbColor(32, 32, 30, opacity: 0.74),
        sheetTint: srgbColor(28, 28, 26, opacity: 0.82),
        cardTint: srgbColor(44, 44, 42, opacity: 0.58),
        border: srgbColor(255, 255, 255, opacity: 0.22),
        outerRim: srgbColor(255, 255, 255, opacity: 0.07),
        hairline: srgbColor(237, 234, 226, opacity: 0.14),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.28),
        shadowColor: srgbColor(0, 0, 0, opacity: 0.52),
        reducedTransparencyBg: hexColor(0x222220),
        textPrimary: hexColor(0xEDEAE2),
        textSecondary: hexColor(0xB8B5AE),
        accentFill: hexColor(0x0A84FF),
        accentButtonBg: hexColor(0x006CE6),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x64D2FF),
        bookmarkAccent: hexColor(0xE5B84B),
        destructive: hexColor(0xFF8078),
        destructiveTintBg: hexColor(0xFF8078, opacity: 0.16),
        sliderTrack: srgbColor(237, 234, 226, opacity: 0.22),
        scrimBg: srgbColor(0, 0, 0, opacity: 0.58),
        grabber: srgbColor(237, 234, 226, opacity: 0.34),
        segmentedTrackBg: srgbColor(237, 234, 226, opacity: 0.10)
    )

    static func forTheme(_ theme: ReadingTheme) -> ReaderGlassPalette {
        switch theme {
        case .papier:
            return .papier
        case .sepia:
            return .sepia
        case .nuit:
            return .nuit
        }
    }
}

struct LiquidGlassCanvasBackground: View {
    let palette: LiquidGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    var body: some View {
        ZStack {
            if isReducedGlass {
                palette.reducedTransparencyBg
            } else {
                ZStack {
                    palette.canvasBg
                    RadialGradient(
                        colors: [palette.haloBlue, .clear],
                        center: UnitPoint(x: 0.16, y: -0.04),
                        startRadius: 10,
                        endRadius: 360
                    )
                    RadialGradient(
                        colors: [palette.haloWarm, .clear],
                        center: UnitPoint(x: 0.90, y: 0.18),
                        startRadius: 10,
                        endRadius: 340
                    )
                    RadialGradient(
                        colors: [palette.haloBlue.opacity(0.55), .clear],
                        center: UnitPoint(x: 0.50, y: 1.04),
                        startRadius: 10,
                        endRadius: 320
                    )
                }
                .drawingGroup(opaque: true)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum LiquidGlassSurfaceTier: Equatable, Hashable, Sendable {
    case card
    case elevated
    case nav
}

enum ReaderGlassSurfaceTier: Equatable, Hashable, Sendable {
    case hud
    case sheet
    case card
}

private struct LiquidGlassShapeModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tier: LiquidGlassSurfaceTier
    let palette: LiquidGlassPalette
    let isReducedGlass: Bool

    private var material: Material {
        switch tier {
        case .card, .nav:
            return .ultraThinMaterial
        case .elevated:
            return .thinMaterial
        }
    }

    private var tintColor: Color {
        switch tier {
        case .card:
            return palette.glassTint
        case .elevated:
            return palette.glassElevatedTint
        case .nav:
            return palette.glassNavTint
        }
    }

    private var reducedTransparencyFill: Color {
        switch tier {
        case .card, .elevated:
            return palette.reducedTransparencyCardBg
        case .nav:
            return palette.reducedTransparencyNavBg
        }
    }

    private var shadowRadius: CGFloat {
        if isReducedGlass {
            return tier == .card ? 3 : 6
        }
        switch tier {
        case .card:
            return 14
        case .elevated, .nav:
            return 22
        }
    }

    private var shadowYOffset: CGFloat {
        if isReducedGlass {
            return tier == .card ? 1.5 : 3
        }
        switch tier {
        case .card:
            return 6
        case .elevated, .nav:
            return 10
        }
    }

    private var innerSheenOpacity: Double {
        palette.isDark ? 0.12 : 0.34
    }

    func body(content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(reducedTransparencyFill)
                } else {
                    ZStack {
                        shape.fill(material)
                        shape.fill(tintColor)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    palette.insetHighlightTop.opacity(innerSheenOpacity),
                                    .clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                        )
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                Group {
                    if isReducedGlass {
                        shape.strokeBorder(palette.reducedTransparencyBorder, lineWidth: 1)
                    } else {
                        ZStack {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        palette.insetHighlightTop,
                                        palette.glassBorder.opacity(0.45),
                                        palette.insetHighlightTop.opacity(palette.isDark ? 0.12 : 0.32)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [palette.insetHighlightTop, .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.75
                            )
                            shape.stroke(palette.glassOuterRim, lineWidth: 0.5)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.45) : palette.shadowColor,
                radius: shadowRadius,
                x: 0,
                y: shadowYOffset
            )
    }
}

private struct LiquidGlassSurfaceModifier: ViewModifier {
    let tier: LiquidGlassSurfaceTier
    let cornerRadius: CGFloat
    let palette: LiquidGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        content.modifier(
            LiquidGlassShapeModifier(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tier: tier,
                palette: palette,
                isReducedGlass: isReducedGlass
            )
        )
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    let tier: LiquidGlassSurfaceTier
    let palette: LiquidGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        content.modifier(
            LiquidGlassShapeModifier(
                shape: Capsule(style: .continuous),
                tier: tier,
                palette: palette,
                isReducedGlass: isReducedGlass
            )
        )
    }
}

private struct ReaderGlassShapeModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tier: ReaderGlassSurfaceTier
    let palette: ReaderGlassPalette
    let isReducedGlass: Bool

    private var material: Material {
        switch tier {
        case .card, .hud:
            return .ultraThinMaterial
        case .sheet:
            return .thinMaterial
        }
    }

    private var tintColor: Color {
        switch tier {
        case .hud:
            return palette.hudTint
        case .sheet:
            return palette.sheetTint
        case .card:
            return palette.cardTint
        }
    }

    private var shadowRadius: CGFloat {
        if isReducedGlass {
            return tier == .card ? 2 : 6
        }
        switch tier {
        case .card:
            return 8
        case .hud:
            return 18
        case .sheet:
            return 24
        }
    }

    private var shadowYOffset: CGFloat {
        if isReducedGlass {
            return tier == .card ? 1 : 3
        }
        switch tier {
        case .card:
            return 3
        case .hud:
            return 8
        case .sheet:
            return 10
        }
    }

    private var innerSheenOpacity: Double {
        palette.isDark ? 0.10 : 0.28
    }

    func body(content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(palette.reducedTransparencyBg)
                } else {
                    ZStack {
                        shape.fill(material)
                        shape.fill(tintColor)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    palette.insetHighlightTop.opacity(innerSheenOpacity),
                                    .clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                        )
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                Group {
                    if isReducedGlass {
                        shape.strokeBorder(palette.hairline, lineWidth: 1)
                    } else {
                        ZStack {
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [
                                        palette.insetHighlightTop,
                                        palette.border.opacity(0.45),
                                        palette.insetHighlightTop.opacity(palette.isDark ? 0.12 : 0.28)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [palette.insetHighlightTop, .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.75
                            )
                            shape.stroke(palette.outerRim, lineWidth: 0.5)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.45) : palette.shadowColor,
                radius: shadowRadius,
                x: 0,
                y: shadowYOffset
            )
    }
}

private struct ReaderGlassSurfaceModifier: ViewModifier {
    let tier: ReaderGlassSurfaceTier
    let cornerRadius: CGFloat
    let palette: ReaderGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        content.modifier(
            ReaderGlassShapeModifier(
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tier: tier,
                palette: palette,
                isReducedGlass: isReducedGlass
            )
        )
    }
}

private struct ReaderGlassCapsuleModifier: ViewModifier {
    let tier: ReaderGlassSurfaceTier
    let palette: ReaderGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        content.modifier(
            ReaderGlassShapeModifier(
                shape: Capsule(style: .continuous),
                tier: tier,
                palette: palette,
                isReducedGlass: isReducedGlass
            )
        )
    }
}

private struct LiquidGlassScrollHeaderModifier: ViewModifier {
    let palette: LiquidGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        if isReducedGlass {
            content
                .toolbarBackground(palette.reducedTransparencyNavBg, for: .navigationBar)
        } else {
            content
                .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        }
    }
}

private struct LiquidGlassAccentCapsuleRimModifier: ViewModifier {
    let palette: LiquidGlassPalette

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if !isReducedGlass {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(palette.isDark ? 0.34 : 0.48),
                                    Color.white.opacity(0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func liquidGlassSurface(
        _ tier: LiquidGlassSurfaceTier = .card,
        cornerRadius: CGFloat = LiquidGlassRadii.card,
        palette: LiquidGlassPalette
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                tier: tier,
                cornerRadius: cornerRadius,
                palette: palette
            )
        )
    }

    func liquidGlassCapsule(
        _ tier: LiquidGlassSurfaceTier = .elevated,
        palette: LiquidGlassPalette
    ) -> some View {
        modifier(
            LiquidGlassCapsuleModifier(
                tier: tier,
                palette: palette
            )
        )
    }

    func readerGlassSurface(
        _ tier: ReaderGlassSurfaceTier = .hud,
        cornerRadius: CGFloat = LiquidGlassRadii.hudCapsule,
        palette: ReaderGlassPalette
    ) -> some View {
        modifier(
            ReaderGlassSurfaceModifier(
                tier: tier,
                cornerRadius: cornerRadius,
                palette: palette
            )
        )
    }

    func readerGlassCapsule(
        _ tier: ReaderGlassSurfaceTier = .hud,
        palette: ReaderGlassPalette
    ) -> some View {
        modifier(
            ReaderGlassCapsuleModifier(
                tier: tier,
                palette: palette
            )
        )
    }

    /// Configures a frosted glass scrolling navigation bar header that switches automatically
    /// to a solid opaque background when reduced glass or Reduce Transparency is active.
    func liquidGlassScrollHeader(palette: LiquidGlassPalette) -> some View {
        modifier(LiquidGlassScrollHeaderModifier(palette: palette))
    }

    /// Adds a subtle diagonal specular highlight rim to accent-filled capsule buttons and chips
    /// in full Liquid Glass mode, while staying crisp and flat in reduced-glass mode.
    func liquidGlassAccentCapsuleRim(palette: LiquidGlassPalette) -> some View {
        modifier(LiquidGlassAccentCapsuleRimModifier(palette: palette))
    }
}
