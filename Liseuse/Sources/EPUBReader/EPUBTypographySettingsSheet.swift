import SwiftUI
import UIKit

/// Compact French editorial typography and theme settings sheet for the EPUB reader.
struct EPUBTypographySettingsSheet: View {
    let state: EPUBReaderState

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(state: EPUBReaderState) {
        self.state = state
    }

    private var theme: ReadingTheme {
        state.theme
    }

    private var primaryColor: Color {
        theme.foregroundColor
    }

    private var secondaryColor: Color {
        switch theme {
        case .papier, .sepia:
            return EditorialPalette.pierre
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.68)
        }
    }

    private var cardBackgroundColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.surfaceElevee
        case .sepia:
            return Color(hex: 0xFAF3E3)
        case .nuit:
            return Color(hex: 0x1E1E1C)
        }
    }

    private var borderColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.bordure
        case .sepia:
            return EditorialPalette.encre.opacity(0.14)
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.14)
        }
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
                    VStack(alignment: .leading, spacing: 18) {
                        themeSection
                        fontFamilySection
                        fontSizeSection
                        lineSpacingSection
                        if showsTwoColumnsToggle {
                            twoColumnsSection
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("Réglages d'affichage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(theme.backgroundColor, for: .navigationBar)
            .toolbarColorScheme(theme == .nuit ? .dark : .light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .foregroundStyle(primaryColor)
                }
            }
        }
        .tint(primaryColor)
        .preferredColorScheme(theme == .nuit ? .dark : .light)
    }

    // MARK: - Sections

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Thème de lecture")

            HStack(spacing: 10) {
                ForEach(ReadingTheme.allCases) { candidateTheme in
                    themeSwatch(for: candidateTheme)
                }
            }
        }
    }

    private func themeSwatch(for candidateTheme: ReadingTheme) -> some View {
        let isSelected = state.theme == candidateTheme

        return Button {
            state.setTheme(candidateTheme)
        } label: {
            VStack(spacing: 6) {
                HStack {
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(candidateTheme.foregroundColor)
                    } else {
                        Color.clear
                            .frame(width: 14, height: 14)
                    }
                }
                .padding(.top, 6)
                .padding(.trailing, 6)

                Text("Aa")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(candidateTheme.foregroundColor)

                Text(candidateTheme.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(candidateTheme.foregroundColor)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(candidateTheme.backgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isSelected ? primaryColor : borderColor,
                        lineWidth: isSelected ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Thème \(candidateTheme.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fontFamilySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Police de lecture")

            HStack(spacing: 10) {
                ForEach(ReaderFontFamily.allCases) { family in
                    fontFamilyChip(for: family)
                }
            }
        }
        .padding(14)
        .background(cardContainer)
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
                    .foregroundStyle(isSelected ? theme.backgroundColor : primaryColor)

                Text(family.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? theme.backgroundColor : primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? primaryColor : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? primaryColor : borderColor, lineWidth: 1)
            )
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Taille du texte")
                Spacer(minLength: 8)
                Text(formattedFontSize)
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(primaryColor)
            }

            HStack(spacing: 12) {
                Button {
                    state.decreaseFontSize()
                } label: {
                    Text("A-")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(borderColor, lineWidth: 1)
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
                .tint(primaryColor)
                .accessibilityLabel("Taille du texte")
                .accessibilityValue(formattedFontSize)

                Button {
                    state.increaseFontSize()
                } label: {
                    Text("A+")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(borderColor, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canIncreaseFontSize)
                .opacity(canIncreaseFontSize ? 1.0 : 0.4)
                .accessibilityLabel("Augmenter la taille du texte")
            }
        }
        .padding(14)
        .background(cardContainer)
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
        .background(cardContainer)
    }

    private var twoColumnsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: twoColumnsBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Double colonne (iPad paysage)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Affiche le texte sur deux colonnes en orientation paysage")
                        .font(.caption)
                        .foregroundStyle(secondaryColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(primaryColor)
        }
        .padding(14)
        .background(cardContainer)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(secondaryColor)
            .textCase(.uppercase)
    }

    private var cardContainer: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(cardBackgroundColor)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
    }
}
