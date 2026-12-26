import SwiftUI
import UIKit

/// Compact display-settings sheet for the PDF reader (reading themes, smart white-margin
/// auto-crop, page-turn transition style, and iPad landscape two-page spread).
struct PDFDisplaySettingsSheet: View {
    let state: PDFReaderState

    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(state: PDFReaderState) {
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
                    VStack(alignment: .leading, spacing: 18) {
                        themeSection
                        autoCropSection
                        transitionSection
                        if showsTwoUpToggle {
                            twoUpSection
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

    private var autoCropSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: autoCropBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Recadrage automatique des marges")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Réduit automatiquement les bordures blanches pour agrandir le texte")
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

    private var transitionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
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
        .background(cardContainer)
    }

    private var twoUpSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: twoUpBinding) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Double page (iPad paysage)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Affiche deux pages côte à côte en orientation paysage")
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
