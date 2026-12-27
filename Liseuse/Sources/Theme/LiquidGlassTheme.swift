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
    let canvasBaseBottom: Color
    let haloBlue: Color
    let haloWarm: Color
    let haloAccent: Color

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
    let reducedTransparencyActivePillBg: Color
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
        canvasBg: hexColor(0xEBF0F8),
        canvasBaseBottom: hexColor(0xF3F6FB),
        haloBlue: hexColor(0x3B96FF, opacity: 0.22),
        haloWarm: hexColor(0x9F8CF8, opacity: 0.18),
        haloAccent: hexColor(0x5AC8FA, opacity: 0.16),
        glassTint: srgbColor(255, 255, 255, opacity: 0.22),
        glassElevatedTint: hexColor(0xFFFFFF, opacity: 0.30),
        glassNavTint: hexColor(0xFAFCFF, opacity: 0.26),
        glassSubtleBg: hexColor(0x1C1C1E, opacity: 0.055),
        glassActivePillBg: srgbColor(255, 255, 255, opacity: 0.72),
        glassActivePillBorder: hexColor(0x0066D6, opacity: 0.24),
        glassBubbleTint: srgbColor(255, 255, 255, opacity: 0.32),
        glassBubbleHighlight: srgbColor(255, 255, 255, opacity: 0.92),
        glassBubbleBorder: hexColor(0x0066D6, opacity: 0.24),
        glassBorder: srgbColor(255, 255, 255, opacity: 0.85),
        glassOuterRim: srgbColor(0, 0, 0, opacity: 0.08),
        hairline: hexColor(0x1D1D1F, opacity: 0.10),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.85),
        shadowColor: srgbColor(15, 23, 42, opacity: 0.10),
        reducedTransparencyBg: hexColor(0xF6F8FC),
        reducedTransparencyCardBg: hexColor(0xFFFFFF),
        reducedTransparencyNavBg: hexColor(0xFFFFFF),
        reducedTransparencyActivePillBg: hexColor(0xFFFFFF),
        reducedTransparencyBorder: hexColor(0x1D1D1F, opacity: 0.16),
        textPrimary: hexColor(0x1D1D1F),
        textSecondary: hexColor(0x464A54),
        accentFill: hexColor(0x007AFF),
        accentButtonBg: hexColor(0x0066D6),
        accentButtonText: hexColor(0xFFFFFF),
        accentText: hexColor(0x0050B3),
        accentTintBg: hexColor(0x007AFF, opacity: 0.12),
        destructive: hexColor(0xB32214),
        destructiveTintBg: hexColor(0xB32214, opacity: 0.10),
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
        canvasBg: hexColor(0x090C14),
        canvasBaseBottom: hexColor(0x0D111D),
        haloBlue: hexColor(0x1D7AFC, opacity: 0.28),
        haloWarm: hexColor(0x635CE8, opacity: 0.22),
        haloAccent: hexColor(0x0A84FF, opacity: 0.18),
        glassTint: srgbColor(36, 42, 56, opacity: 0.24),
        glassElevatedTint: srgbColor(30, 36, 50, opacity: 0.32),
        glassNavTint: srgbColor(24, 30, 44, opacity: 0.28),
        glassSubtleBg: srgbColor(255, 255, 255, opacity: 0.08),
        glassActivePillBg: hexColor(0x0A84FF, opacity: 0.24),
        glassActivePillBorder: hexColor(0x64D2FF, opacity: 0.34),
        glassBubbleTint: hexColor(0x0A84FF, opacity: 0.24),
        glassBubbleHighlight: srgbColor(255, 255, 255, opacity: 0.34),
        glassBubbleBorder: hexColor(0x64D2FF, opacity: 0.42),
        glassBorder: srgbColor(255, 255, 255, opacity: 0.28),
        glassOuterRim: srgbColor(255, 255, 255, opacity: 0.10),
        hairline: srgbColor(255, 255, 255, opacity: 0.12),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.28),
        shadowColor: srgbColor(0, 0, 0, opacity: 0.48),
        reducedTransparencyBg: hexColor(0x171920),
        reducedTransparencyCardBg: hexColor(0x20232C),
        reducedTransparencyNavBg: hexColor(0x1E2028),
        reducedTransparencyActivePillBg: hexColor(0x2A3244),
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
        hudTint: srgbColor(255, 255, 255, opacity: 0.26),
        sheetTint: srgbColor(252, 251, 248, opacity: 0.32),
        cardTint: srgbColor(255, 255, 255, opacity: 0.22),
        border: srgbColor(255, 255, 255, opacity: 0.85),
        outerRim: srgbColor(28, 27, 24, opacity: 0.08),
        hairline: srgbColor(28, 27, 24, opacity: 0.10),
        insetHighlightTop: srgbColor(255, 255, 255, opacity: 0.85),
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
        hudTint: srgbColor(250, 243, 227, opacity: 0.28),
        sheetTint: srgbColor(247, 240, 223, opacity: 0.34),
        cardTint: srgbColor(255, 251, 241, opacity: 0.24),
        border: srgbColor(255, 250, 238, opacity: 0.85),
        outerRim: srgbColor(62, 46, 28, opacity: 0.12),
        hairline: srgbColor(62, 46, 28, opacity: 0.14),
        insetHighlightTop: srgbColor(255, 252, 244, opacity: 0.85),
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
        hudTint: srgbColor(32, 32, 30, opacity: 0.28),
        sheetTint: srgbColor(28, 28, 26, opacity: 0.34),
        cardTint: srgbColor(44, 44, 42, opacity: 0.24),
        border: srgbColor(255, 255, 255, opacity: 0.28),
        outerRim: srgbColor(255, 255, 255, opacity: 0.10),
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
                    LinearGradient(
                        colors: [palette.canvasBg, palette.canvasBaseBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [palette.haloBlue, .clear],
                        center: UnitPoint(x: 0.14, y: -0.02),
                        startRadius: 12,
                        endRadius: 420
                    )
                    RadialGradient(
                        colors: [palette.haloWarm, .clear],
                        center: UnitPoint(x: 0.92, y: 0.20),
                        startRadius: 12,
                        endRadius: 380
                    )
                    RadialGradient(
                        colors: [palette.haloAccent, .clear],
                        center: UnitPoint(x: 0.46, y: 0.98),
                        startRadius: 10,
                        endRadius: 360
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

/// Groups floating Liquid Glass chrome elements inside Apple's native `GlassEffectContainer`
/// on iOS 26+, and passes content straight through on iOS 18-25.
/// Keeps `GlassEffectContainer` unconditional on iOS 26+ (while inner glass surfaces switch to
/// `.identity` in Reduced Glass mode) so toggling Reduced Glass preserves view identity.
struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat
    private let content: () -> Content

    init(
        spacing: CGFloat = 12,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

enum LiquidGlassSurfaceTier: Equatable, Hashable, Sendable {
    case card
    case elevated
    case nav
    case floatingBar
    case pill
    case hud
    case sheet

    /// Apple's iOS 26 two-layer Liquid Glass architecture applies native `.glassEffect`
    /// to floating navigation/chrome roles while keeping scrolling content cards on a
    /// crystal-clear translucent material layer.
    var usesNativeLiquidGlass: Bool {
        switch self {
        case .card:
            return false
        case .elevated, .nav, .floatingBar, .pill, .hud, .sheet:
            return true
        }
    }

    var isInteractiveByDefault: Bool {
        switch self {
        case .nav, .floatingBar, .pill, .hud:
            return true
        case .card, .elevated, .sheet:
            return false
        }
    }
}

enum ReaderGlassSurfaceTier: Equatable, Hashable, Sendable {
    case hud
    case sheet
    case card

    var usesNativeLiquidGlass: Bool {
        switch self {
        case .hud, .sheet:
            return true
        case .card:
            return false
        }
    }
}

private struct LiquidGlassShapeModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tier: LiquidGlassSurfaceTier
    let palette: LiquidGlassPalette
    let isReducedGlass: Bool
    let isInteractive: Bool

    private var material: Material {
        switch tier {
        case .card, .nav, .floatingBar, .pill, .hud:
            return .ultraThinMaterial
        case .elevated, .sheet:
            return .thinMaterial
        }
    }

    private var tintColor: Color {
        switch tier {
        case .card:
            return palette.glassTint
        case .elevated, .sheet:
            return palette.glassElevatedTint
        case .nav, .floatingBar, .pill, .hud:
            return palette.glassNavTint
        }
    }

    private var reducedTransparencyFill: Color {
        switch tier {
        case .card, .elevated, .sheet:
            return palette.reducedTransparencyCardBg
        case .nav, .floatingBar, .pill, .hud:
            return palette.reducedTransparencyNavBg
        }
    }

    private var shadowRadius: CGFloat {
        if isReducedGlass {
            return tier == .card ? 2 : 5
        }
        switch tier {
        case .card:
            return 12
        case .elevated, .nav, .floatingBar, .pill, .hud, .sheet:
            return 20
        }
    }

    private var shadowYOffset: CGFloat {
        if isReducedGlass {
            return tier == .card ? 1 : 2.5
        }
        switch tier {
        case .card:
            return 5
        case .elevated, .nav, .floatingBar, .pill, .hud, .sheet:
            return 9
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if tier.usesNativeLiquidGlass {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                nativeLiquidGlassBody(content)
            } else {
                fallbackChromeGlassBody(content)
            }
            #else
            fallbackChromeGlassBody(content)
            #endif
        } else {
            crystallineCardBody(content)
        }
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func nativeLiquidGlassBody(_ content: Content) -> some View {
        let glass: Glass = isReducedGlass
            ? .identity
            : (isInteractive ? .regular.interactive() : .regular)

        return content
            .background {
                if isReducedGlass {
                    shape.fill(reducedTransparencyFill)
                }
            }
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.reducedTransparencyBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .glassEffect(glass, in: shape)
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.35) : .clear,
                radius: isReducedGlass ? shadowRadius : 0,
                x: 0,
                y: isReducedGlass ? shadowYOffset : 0
            )
    }
    #endif

    /// Scrolling content card layer: crystal-clear `.ultraThinMaterial` + restrained wash
    /// + crisp top/leading specular rim highlight + subtle outer contrast hairline.
    /// Keeps a single structural view tree wrapping `content` so toggling `isReducedGlass`
    /// preserves SwiftUI view identity (e.g. `Toggle` animations and VoiceOver focus).
    private func crystallineCardBody(_ content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(reducedTransparencyFill)
                } else {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(palette.glassTint)
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.reducedTransparencyBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.insetHighlightTop,
                                    palette.glassBorder.opacity(0.32),
                                    palette.insetHighlightTop.opacity(palette.isDark ? 0.08 : 0.22)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        shape.stroke(palette.glassOuterRim, lineWidth: 0.5)
                    }
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.35) : palette.shadowColor,
                radius: shadowRadius,
                x: 0,
                y: shadowYOffset
            )
    }

    /// Faithful iOS 18-25 translucent Liquid Glass fallback for floating chrome roles.
    private func fallbackChromeGlassBody(_ content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(reducedTransparencyFill)
                } else {
                    ZStack {
                        shape.fill(material)
                        shape.fill(tintColor)
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.reducedTransparencyBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.insetHighlightTop,
                                    palette.glassBorder.opacity(0.42),
                                    palette.insetHighlightTop.opacity(palette.isDark ? 0.10 : 0.28)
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
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.35) : palette.shadowColor,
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
    let interactive: Bool?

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
                isReducedGlass: isReducedGlass,
                isInteractive: interactive ?? tier.isInteractiveByDefault
            )
        )
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    let tier: LiquidGlassSurfaceTier
    let palette: LiquidGlassPalette
    let interactive: Bool?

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
                isReducedGlass: isReducedGlass,
                isInteractive: interactive ?? tier.isInteractiveByDefault
            )
        )
    }
}

private struct LiquidGlassInteractiveBubbleModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let palette: LiquidGlassPalette
    let isReducedGlassOverride: Bool?
    let isHighlighted: Bool

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    private var isReducedGlass: Bool {
        if let isReducedGlassOverride {
            return isReducedGlassOverride
        }
        return appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            nativeBubbleBody(content)
        } else {
            fallbackBubbleBody(content)
        }
        #else
        fallbackBubbleBody(content)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func nativeBubbleBody(_ content: Content) -> some View {
        let glass: Glass = isReducedGlass
            ? .identity
            : .regular.tint(palette.glassBubbleTint).interactive()

        return content
            .background {
                if isReducedGlass {
                    shape.fill(palette.reducedTransparencyActivePillBg)
                }
            }
            .glassEffect(glass, in: shape)
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                } else if isHighlighted {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.glassBubbleHighlight.opacity(palette.isDark ? 0.45 : 0.85),
                                    palette.glassBubbleBorder.opacity(0.65),
                                    .clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                }
            }
    }
    #endif

    private func fallbackBubbleBody(_ content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(palette.reducedTransparencyActivePillBg)
                } else {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(palette.glassBubbleTint)
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    palette.glassBubbleHighlight.opacity(
                                        isHighlighted
                                            ? (palette.isDark ? 0.34 : 0.56)
                                            : (palette.isDark ? 0.18 : 0.36)
                                    ),
                                    .clear,
                                    palette.glassBubbleHighlight.opacity(palette.isDark ? 0.08 : 0.16)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.glassBubbleHighlight,
                                    palette.glassBubbleBorder,
                                    palette.glassBubbleHighlight.opacity(palette.isDark ? 0.22 : 0.40)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: isHighlighted ? 1.25 : 1.0
                        )
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [palette.glassBubbleHighlight, .clear],
                                startPoint: .top,
                                endPoint: .center
                            ),
                            lineWidth: 0.75
                        )
                    }
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: isReducedGlass
                    ? .clear
                    : palette.accentFill.opacity(
                        palette.isDark
                            ? (isHighlighted ? 0.32 : 0.20)
                            : (isHighlighted ? 0.22 : 0.12)
                    ),
                radius: isReducedGlass ? 0 : (isHighlighted ? 10 : 6),
                x: 0,
                y: isReducedGlass ? 0 : 2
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
            return tier == .card ? 2 : 5
        }
        switch tier {
        case .card:
            return 8
        case .hud:
            return 16
        case .sheet:
            return 22
        }
    }

    private var shadowYOffset: CGFloat {
        if isReducedGlass {
            return tier == .card ? 1 : 2.5
        }
        switch tier {
        case .card:
            return 3
        case .hud:
            return 7
        case .sheet:
            return 9
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if tier.usesNativeLiquidGlass {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                nativeReaderGlassBody(content)
            } else {
                fallbackReaderGlassBody(content)
            }
            #else
            fallbackReaderGlassBody(content)
            #endif
        } else {
            fallbackReaderGlassBody(content)
        }
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func nativeReaderGlassBody(_ content: Content) -> some View {
        let glass: Glass = isReducedGlass
            ? .identity
            : (tier == .hud
                ? .regular.tint(palette.hudTint).interactive()
                : .regular.tint(palette.sheetTint))

        return content
            .background {
                if isReducedGlass {
                    shape.fill(palette.reducedTransparencyBg)
                }
            }
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .glassEffect(glass, in: shape)
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.35) : .clear,
                radius: isReducedGlass ? shadowRadius : 0,
                x: 0,
                y: isReducedGlass ? shadowYOffset : 0
            )
    }
    #endif

    private func fallbackReaderGlassBody(_ content: Content) -> some View {
        content
            .background {
                if isReducedGlass {
                    shape.fill(palette.reducedTransparencyBg)
                } else {
                    ZStack {
                        shape.fill(material)
                        shape.fill(tintColor)
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if isReducedGlass {
                    shape
                        .strokeBorder(palette.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    ZStack {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    palette.insetHighlightTop,
                                    palette.border.opacity(0.38),
                                    palette.insetHighlightTop.opacity(palette.isDark ? 0.10 : 0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                        shape.stroke(palette.outerRim, lineWidth: 0.5)
                    }
                    .allowsHitTesting(false)
                }
            }
            .shadow(
                color: isReducedGlass ? palette.shadowColor.opacity(0.35) : palette.shadowColor,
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

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .background {
                    if isReducedGlass {
                        Color.clear
                            .toolbarBackground(palette.reducedTransparencyNavBg, for: .navigationBar)
                    } else {
                        Color.clear
                            .toolbarBackground(.automatic, for: .navigationBar)
                    }
                }
        } else {
            content
                .toolbarBackground(
                    isReducedGlass
                        ? AnyShapeStyle(palette.reducedTransparencyNavBg)
                        : AnyShapeStyle(.ultraThinMaterial),
                    for: .navigationBar
                )
        }
        #else
        content
            .toolbarBackground(
                isReducedGlass
                    ? AnyShapeStyle(palette.reducedTransparencyNavBg)
                    : AnyShapeStyle(.ultraThinMaterial),
                for: .navigationBar
            )
        #endif
    }
}

private struct ReaderSheetScrollHeaderModifier: ViewModifier {
    let opaqueColor: Color
    let isReducedGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .background {
                    if isReducedGlass {
                        Color.clear
                            .toolbarBackground(opaqueColor, for: .navigationBar)
                    } else {
                        Color.clear
                            .toolbarBackground(.automatic, for: .navigationBar)
                    }
                }
        } else {
            content
                .toolbarBackground(
                    isReducedGlass
                        ? AnyShapeStyle(opaqueColor)
                        : AnyShapeStyle(Material.ultraThinMaterial),
                    for: .navigationBar
                )
        }
        #else
        content
            .toolbarBackground(
                isReducedGlass
                    ? AnyShapeStyle(opaqueColor)
                    : AnyShapeStyle(Material.ultraThinMaterial),
                for: .navigationBar
            )
        #endif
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
        palette: LiquidGlassPalette,
        interactive: Bool? = nil
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                tier: tier,
                cornerRadius: cornerRadius,
                palette: palette,
                interactive: interactive
            )
        )
    }

    func liquidGlassCapsule(
        _ tier: LiquidGlassSurfaceTier = .elevated,
        palette: LiquidGlassPalette,
        interactive: Bool? = nil
    ) -> some View {
        modifier(
            LiquidGlassCapsuleModifier(
                tier: tier,
                palette: palette,
                interactive: interactive
            )
        )
    }

    /// Applies an interactive Liquid Glass lens bubble (native iOS 26 `.glassEffect(.regular.tint(...).interactive(), in:)`
    /// in full glass mode, faithful material refraction on iOS 18-25, and a crisp solid opaque pill in Reduced Glass mode).
    func liquidGlassInteractiveBubble<S: InsettableShape>(
        in shape: S,
        palette: LiquidGlassPalette,
        isReducedGlass: Bool? = nil,
        isHighlighted: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassInteractiveBubbleModifier(
                shape: shape,
                palette: palette,
                isReducedGlassOverride: isReducedGlass,
                isHighlighted: isHighlighted
            )
        )
    }

    /// Capsule convenience overload for interactive Liquid Glass bubbles (such as the floating tab bar active lens).
    func liquidGlassInteractiveBubble(
        palette: LiquidGlassPalette,
        isReducedGlass: Bool? = nil,
        isHighlighted: Bool = false
    ) -> some View {
        liquidGlassInteractiveBubble(
            in: Capsule(style: .continuous),
            palette: palette,
            isReducedGlass: isReducedGlass,
            isHighlighted: isHighlighted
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

    /// Configures a reader settings sheet navigation bar header that uses the system Liquid Glass
    /// scroll edge on iOS 26+, ultra-thin material on iOS 18-25, and the opaque theme color when
    /// reduced glass is active.
    func readerSheetScrollHeader(opaqueColor: Color, isReducedGlass: Bool) -> some View {
        modifier(
            ReaderSheetScrollHeaderModifier(
                opaqueColor: opaqueColor,
                isReducedGlass: isReducedGlass
            )
        )
    }

    /// Adds a subtle diagonal specular highlight rim to accent-filled capsule buttons and chips
    /// in full Liquid Glass mode, while staying crisp and flat in reduced-glass mode.
    func liquidGlassAccentCapsuleRim(palette: LiquidGlassPalette) -> some View {
        modifier(LiquidGlassAccentCapsuleRimModifier(palette: palette))
    }
}
