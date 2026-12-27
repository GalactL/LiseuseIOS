import SwiftUI
import UIKit

/// Liquid Glass display-settings sheet for the PDF reader (reading themes, smart white-margin
/// auto-crop, page-turn transition style, eye protection, and iPad landscape two-page spread).
struct PDFDisplaySettingsSheet: View {
    let state: PDFReaderState

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @State private var fallbackReadingPrefs = ReadingDisplayPreferencesStore()
    @State private var fallbackOrientationLock = ReaderOrientationLockController.shared

    init(state: PDFReaderState) {
        self.state = state
    }

    private var activeReadingPrefs: ReadingDisplayPreferencesStore {
        readingDisplayPrefs ?? fallbackReadingPrefs
    }

    private var activeOrientationLock: ReaderOrientationLockController {
        orientationLock ?? fallbackOrientationLock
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

    private var showsTwoUpToggle: Bool {
        UIDevice.current.userInterfaceIdiom == .pad || horizontalSizeClass == .regular
    }

    private var autoCropBinding: Binding<Bool> {
        Binding(
            get: { state.autoCropMargins },
            set: { newValue in
                if newValue != state.autoCropMargins {
                    state.toggleAutoCropMargins()
                }
            }
        )
    }

    private var transitionStyleBinding: Binding<PageTransitionStyle> {
        Binding(
            get: { state.transitionStyle },
            set: { newStyle in
                state.setTransitionStyle(newStyle)
            }
        )
    }

    private var twoUpBinding: Binding<Bool> {
        Binding(
            get: { state.prefersTwoUpInLandscape },
            set: { enabled in
                state.setPrefersTwoUpInLandscape(enabled)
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
                        autoCropSection
                        transitionSection
                        eyeProtectionSection
                        remainingTimeSection
                        orientationLockSection
                        if showsTwoUpToggle {
                            twoUpSection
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
                PDFSheetNavBarBackgroundModifier(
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
        .padding(14)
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

    private var autoCropSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: autoCropBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Recadrage automatique des marges")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Réduit automatiquement les bordures blanches pour agrandir le texte")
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

    private var transitionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Transition de page")

            Picker("Transition de page", selection: transitionStyleBinding) {
                ForEach(PageTransitionStyle.allCases) { style in
                    Text(style.displayName)
                        .tag(style)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var eyeProtectionSection: some View {
        EyeProtectionControlSection(
            controller: eyeProtection,
            primaryColor: glass.textPrimary,
            secondaryColor: glass.textSecondary,
            accentColor: glass.accentFill,
            accentTextColor: glass.accentText,
            hairlineColor: glass.hairline,
            showsHeader: true
        )
        .padding(16)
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
        .padding(16)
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
        .padding(16)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
    }

    private var twoUpSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: twoUpBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Double page (iPad paysage)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Affiche deux pages côte à côte en orientation paysage")
                        .font(.caption)
                        .foregroundStyle(glass.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(glass.accentFill)
        }
        .padding(16)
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

private struct PDFSheetNavBarBackgroundModifier: ViewModifier {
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
