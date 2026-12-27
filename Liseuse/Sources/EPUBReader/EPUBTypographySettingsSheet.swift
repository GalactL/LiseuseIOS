import SwiftUI
import UIKit

/// Liquid Glass typography, pinch gesture, Eye Protection, and reading theme settings sheet for the EPUB reader.
struct EPUBTypographySettingsSheet: View {
    let state: EPUBReaderState

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @State private var fallbackReadingPrefs: ReadingDisplayPreferencesStore

    init(state: EPUBReaderState) {
        self.state = state
        _fallbackReadingPrefs = State(initialValue: ReadingDisplayPreferencesStore())
    }

    private var activeReadingPrefs: ReadingDisplayPreferencesStore {
        readingDisplayPrefs ?? fallbackReadingPrefs
    }

    private var activeOrientationLock: ReaderOrientationLockController {
        orientationLock ?? ReaderOrientationLockController.shared
    }

    private var theme: ReadingTheme {
        state.theme
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var showsTwoColumnsToggle: Bool {
        UIDevice.current.userInterfaceIdiom == .pad || horizontalSizeClass == .regular
    }

    private var formattedFontSize: String {
        let rounded = (state.fontSizePoints * 2.0).rounded() / 2.0
        if abs(rounded.rounded() - rounded) < 0.01 {
            return "\(Int(rounded.rounded())) pt"
        }
        return String(format: "%.1f pt", rounded)
    }

    private var canDecreaseFontSize: Bool {
        state.fontSizePoints > EPUBTypographyLimits.minFontSizePoints + 0.01
    }

    private var canIncreaseFontSize: Bool {
        state.fontSizePoints < EPUBTypographyLimits.maxFontSizePoints - 0.01
    }

    private var fontSizeBinding: Binding<Double> {
        Binding(
            get: { state.fontSizePoints },
            set: { newSize in
                state.setFontSizePoints(newSize)
            }
        )
    }

    private var lineSpacingBinding: Binding<ReaderLineSpacing> {
        Binding(
            get: { state.lineSpacing },
            set: { newSpacing in
                state.setLineSpacing(newSpacing)
            }
        )
    }

    private var pinchFontResizeBinding: Binding<Bool> {
        Binding(
            get: { state.isPinchFontResizeEnabled },
            set: { enabled in
                state.setPinchFontResizeEnabled(enabled)
            }
        )
    }

    private var twoColumnsBinding: Binding<Bool> {
        Binding(
            get: { state.prefersTwoColumnsInLandscape },
            set: { enabled in
                state.setPrefersTwoColumnsInLandscape(enabled)
            }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                theme.backgroundColor
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        themeSection
                        fontFamilySection
                        fontSizeSection
                        lineSpacingSection
                        pinchFontResizeSection
                        remainingTimeSection
                        orientationLockSection
                        if let eyeProtection {
                            eyeProtectionSection(controller: eyeProtection)
                        }
                        if showsTwoColumnsToggle {
                            twoColumnsSection
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
                .scrollContentBackground(.hidden)
                .scrollIndicators(.visible)
            }
            .navigationTitle("Réglages d'affichage")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(
                ReaderSheetNavBarBackgroundModifier(
                    opaqueColor: theme.backgroundColor,
                    isReducedGlass: isReducedGlass
                )
            )
            .toolbarColorScheme(glass.colorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(glass.accentText)
                }
            }
        }
        .tint(glass.accentFill)
        .preferredColorScheme(glass.colorScheme)
    }

    // MARK: - Sections

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Thème de lecture")

            HStack(spacing: 10) {
                ForEach(ReadingTheme.allCases) { candidateTheme in
                    themeSwatch(for: candidateTheme)
                }
            }
        }
        .padding(12)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private func themeSwatch(for candidateTheme: ReadingTheme) -> some View {
        let isSelected = state.theme == candidateTheme

        return Button {
            state.setTheme(candidateTheme)
        } label: {
            VStack(spacing: 4) {
                HStack {
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(glass.accentFill)
                    } else {
                        Color.clear
                            .frame(width: 14, height: 14)
                    }
                }
                .padding(.top, 5)
                .padding(.trailing, 5)

                Text("Aa")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(candidateTheme.foregroundColor)

                Text(candidateTheme.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(candidateTheme.foregroundColor)
                    .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                    .fill(candidateTheme.backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                    .strokeBorder(
                        isSelected ? glass.accentFill : glass.hairline,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Thème \(candidateTheme.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fontFamilySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Police de lecture")

            HStack(spacing: 10) {
                ForEach(ReaderFontFamily.allCases) { family in
                    fontFamilyChip(for: family)
                }
            }
        }
        .padding(12)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private func fontFamilyChip(for family: ReaderFontFamily) -> some View {
        let isSelected = state.fontFamily == family

        return Button {
            state.setFontFamily(family)
        } label: {
            VStack(spacing: 4) {
                Text("Aa")
                    .font(previewFont(for: family))
                    .tracking(family == .dyslexic ? 0.6 : 0)
                    .foregroundStyle(isSelected ? glass.accentButtonText : glass.textPrimary)

                Text(family.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? glass.accentButtonText : glass.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                    .fill(isSelected ? glass.accentButtonBg : glass.segmentedTrackBg)
            )
            .overlay {
                if isSelected && !isReducedGlass {
                    RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(glass.isDark ? 0.34 : 0.48),
                                    Color.white.opacity(0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.9
                        )
                        .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                        .strokeBorder(isSelected ? glass.accentButtonBg : glass.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Police \(family.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func previewFont(for family: ReaderFontFamily) -> Font {
        switch family {
        case .serif:
            return .system(.body, design: .serif).weight(.medium)
        case .sansSerif:
            return .system(.body, design: .default).weight(.medium)
        case .dyslexic:
            return .system(.body, design: .rounded).weight(.semibold)
        }
    }

    private var fontSizeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Taille du texte")
                Spacer(minLength: 8)
                Text(formattedFontSize)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(glass.accentText)
            }

            HStack(spacing: 12) {
                Button {
                    state.decreaseFontSize()
                } label: {
                    Text("A-")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .fill(glass.segmentedTrackBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .strokeBorder(glass.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canDecreaseFontSize)
                .opacity(canDecreaseFontSize ? 1.0 : 0.4)
                .accessibilityLabel("Réduire la taille du texte")

                Slider(
                    value: fontSizeBinding,
                    in: EPUBTypographyLimits.minFontSizePoints...EPUBTypographyLimits.maxFontSizePoints,
                    step: 0.5
                )
                .tint(glass.accentFill)
                .accessibilityLabel("Taille du texte")
                .accessibilityValue(formattedFontSize)

                Button {
                    state.increaseFontSize()
                } label: {
                    Text("A+")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .fill(glass.segmentedTrackBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .strokeBorder(glass.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canIncreaseFontSize)
                .opacity(canIncreaseFontSize ? 1.0 : 0.4)
                .accessibilityLabel("Augmenter la taille du texte")
            }
        }
        .padding(12)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var lineSpacingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Interligne")

            Picker("Interligne", selection: lineSpacingBinding) {
                ForEach(ReaderLineSpacing.allCases) { spacing in
                    Text(spacing.displayName)
                        .tag(spacing)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var pinchFontResizeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: pinchFontResizeBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Taille du texte par pincement")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Pincez à deux doigts sur la page pour ajuster la taille du texte")
                        .font(.caption)
                        .foregroundStyle(glass.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(glass.accentFill)
        }
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var remainingTimeSection: some View {
        ReaderRemainingTimeSettingsSection(
            preferences: activeReadingPrefs,
            primaryColor: glass.textPrimary,
            secondaryColor: glass.textSecondary,
            accentColor: glass.accentFill,
            hairlineColor: glass.hairline,
            showsHeader: true
        )
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var orientationLockSection: some View {
        ReaderOrientationSettingsSection(
            controller: activeOrientationLock,
            primaryColor: glass.textPrimary,
            secondaryColor: glass.textSecondary,
            accentColor: glass.accentFill,
            showsHeader: true
        )
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private func eyeProtectionSection(controller: EyeProtectionController) -> some View {
        EyeProtectionControlSection(
            controller: controller,
            primaryColor: glass.textPrimary,
            secondaryColor: glass.textSecondary,
            accentColor: glass.accentFill,
            accentTextColor: glass.accentText,
            hairlineColor: glass.hairline,
            showsHeader: true
        )
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var twoColumnsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: twoColumnsBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Double colonne (iPad paysage)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Affiche le texte sur deux colonnes en orientation paysage")
                        .font(.caption)
                        .foregroundStyle(glass.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(glass.accentFill)
        }
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(glass.textSecondary)
            .textCase(.uppercase)
    }
}

private struct ReaderSheetNavBarBackgroundModifier: ViewModifier {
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
