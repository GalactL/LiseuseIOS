import SwiftUI

enum SettingsNavigationRoute: Hashable, Sendable {
    case authorizedSources
    case sync
}

struct SettingsView: View {
    @Bindable var webSourcesStore: WebSourcesStore
    private let scrollToTopTrigger: Int

    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(LibraryStore.self) private var libraryStore: LibraryStore?
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance
    @State private var fallbackReadingDisplayPrefs = ReadingDisplayPreferencesStore()

    init(
        webSourcesStore: WebSourcesStore,
        scrollToTopTrigger: Int = 0
    ) {
        self._webSourcesStore = Bindable(wrappedValue: webSourcesStore)
        self.scrollToTopTrigger = scrollToTopTrigger
    }

    private var activeReadingDisplayPrefs: ReadingDisplayPreferencesStore {
        readingDisplayPrefs ?? fallbackReadingDisplayPrefs
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var isReducedGlass: Bool {
        appearanceStore.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
    }

    private var reducedGlassBinding: Binding<Bool> {
        Binding(
            get: { appearanceStore.isReducedGlassEnabled },
            set: { enabled in
                if reduceMotion {
                    appearanceStore.isReducedGlassEnabled = enabled
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        appearanceStore.isReducedGlassEnabled = enabled
                    }
                }
            }
        )
    }

    private var internetArchiveBinding: Binding<Bool> {
        Binding(
            get: { webSourcesStore.isInternetArchiveEnabled },
            set: { enabled in
                webSourcesStore.setInternetArchiveEnabled(enabled)
            }
        )
    }

    private var isErrorAlertPresented: Binding<Bool> {
        Binding(
            get: {
                webSourcesStore.settingsErrorMessage != nil
                    && !webSourcesStore.isKeyMismatch
                    && !webSourcesStore.isWebSourceEditorPresented
            },
            set: { isPresented in
                if !isPresented {
                    webSourcesStore.settingsErrorMessage = nil
                }
            }
        )
    }

    private var configuredSitesSummary: String {
        switch webSourcesStore.webSources.count {
        case 0:
            return "Aucun"
        case 1:
            return "1 site"
        default:
            return "\(webSourcesStore.webSources.count) sites"
        }
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("scroll-top-anchor")

                    VStack(alignment: .leading, spacing: 24) {
                        appearanceSection
                        readingSection
                        syncSection
                        publicSourcesSection
                        authorizedSourcesSection
                        securitySection
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, tabBarScrollClearance)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .background(Color.clear)
            .onChange(of: scrollToTopTrigger) { _, _ in
                if reduceMotion {
                    scrollProxy.scrollTo("scroll-top-anchor", anchor: .top)
                } else {
                    withAnimation(.easeOut(duration: 0.28)) {
                        scrollProxy.scrollTo("scroll-top-anchor", anchor: .top)
                    }
                }
            }
        }
        .background(Color.clear)
        .containerBackground(.clear, for: .navigation)
        .navigationTitle(AppSection.reglages.title)
        .navigationBarTitleDisplayMode(.inline)
        .liquidGlassScrollHeader(palette: palette)
        .navigationDestination(for: SettingsNavigationRoute.self) { route in
            switch route {
            case .authorizedSources:
                AuthorizedSourcesSettingsView(store: webSourcesStore)
            case .sync:
                if let syncStore {
                    SyncSettingsView(syncStore: syncStore)
                }
            }
        }
        .alert("Action impossible", isPresented: isErrorAlertPresented) {
            Button("OK", role: .cancel) {
                webSourcesStore.settingsErrorMessage = nil
            }
        } message: {
            Text(webSourcesStore.settingsErrorMessage ?? VaultError.ioFailure.localizedDescription)
        }
    }

    // MARK: - Section 1: Apparence

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Apparence")

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Thème de l'application")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)

                    HStack(spacing: 4) {
                        appearanceModeButton(mode: .light, systemImage: "sun.max")
                        appearanceModeButton(mode: .dark, systemImage: "moon")
                    }
                    .padding(4)
                    .background(
                        RoundedRectangle(
                            cornerRadius: LiquidGlassRadii.segmentedTrack,
                            style: .continuous
                        )
                        .fill(palette.glassSubtleBg)
                    )
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: LiquidGlassRadii.segmentedTrack,
                            style: .continuous
                        )
                        .stroke(palette.hairline, lineWidth: 0.75)
                    )

                    Text("Le mode Sombre passe automatiquement les lecteurs EPUB et PDF en thème Nuit (en préservant Sépia).")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                hairlineDivider

                backgroundPresetPicker

                hairlineDivider

                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Effet verre réduit", isOn: reducedGlassBinding)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .tint(palette.accentFill)
                        .accessibilityHint("Remplace les surfaces translucides Liquid Glass par des fonds opaques et mats")

                    Text("Remplace la transparence et les reflets Liquid Glass par des surfaces opaques mates pour un rendu plus sobre et plus fluide.")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if systemReduceTransparency {
                        Text("Activé automatiquement par le réglage iOS « Réduire la transparence ».")
                            .font(.caption)
                            .foregroundStyle(palette.accentText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                hairlineDivider

                EyeProtectionControlSection(
                    controller: eyeProtection,
                    primaryColor: palette.textPrimary,
                    secondaryColor: palette.textSecondary,
                    accentColor: palette.accentFill,
                    accentTextColor: palette.accentText,
                    hairlineColor: palette.hairline,
                    showsHeader: true
                )
            }
            .padding(16)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private var backgroundPresetPicker: some View {
        let columnCount = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: columnCount)

        return VStack(alignment: .leading, spacing: 10) {
            Text("Couleur de fond")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.textPrimary)

            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(AppBackgroundColorPreset.allCases) { preset in
                    backgroundPresetButton(preset)
                }
            }

            Text("Couleur unie appliquée en arrière-plan de l'application, adaptée aux modes Clair et Sombre.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func backgroundPresetButton(_ preset: AppBackgroundColorPreset) -> some View {
        let isSelected = appearanceStore.backgroundPreset == preset
        let swatch = preset.swatchColor(for: appearanceStore.mode)
        let checkmarkColor: Color = palette.isDark ? .white : palette.textPrimary

        return Button {
            if reduceMotion {
                appearanceStore.backgroundPreset = preset
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearanceStore.backgroundPreset = preset
                }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if isSelected {
                        Circle()
                            .strokeBorder(palette.accentFill, lineWidth: 2.5)
                            .frame(width: 44, height: 44)
                    }

                    Circle()
                        .fill(swatch)
                        .frame(width: 36, height: 36)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    palette.isDark
                                        ? Color.white.opacity(0.24)
                                        : Color.black.opacity(0.14),
                                    lineWidth: 1
                                )
                        }

                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(checkmarkColor)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 44, height: 44)

                Text(preset.displayName)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.accentText : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Couleur de fond \(preset.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Applique la couleur unie \(preset.displayName) à l'arrière-plan de l'application")
    }

    private func appearanceModeButton(
        mode: AppAppearanceMode,
        systemImage: String
    ) -> some View {
        let isSelected = appearanceStore.mode == mode

        return Button {
            if reduceMotion {
                appearanceStore.setMode(mode, syncing: libraryStore)
            } else {
                withAnimation(.easeInOut(duration: 0.2)) {
                    appearanceStore.setMode(mode, syncing: libraryStore)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.medium))
                    .accessibilityHidden(true)

                Text(mode.displayName)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(isSelected ? palette.accentText : palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                if isSelected {
                    let pillShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                    pillShape
                        .fill(
                            isReducedGlass
                                ? palette.reducedTransparencyActivePillBg
                                : (palette.isDark ? palette.glassActivePillBg : palette.segmentedActiveBg)
                        )
                        .overlay(
                            pillShape
                                .strokeBorder(
                                    isReducedGlass
                                        ? AnyShapeStyle(palette.glassActivePillBorder)
                                        : AnyShapeStyle(
                                            LinearGradient(
                                                colors: [
                                                    palette.insetHighlightTop,
                                                    palette.glassActivePillBorder
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        ),
                                    lineWidth: 0.9
                                )
                        )
                        .shadow(
                            color: palette.shadowColor.opacity(isReducedGlass ? 0.30 : 0.65),
                            radius: isReducedGlass ? 2 : 4,
                            x: 0,
                            y: isReducedGlass ? 1 : 2
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Thème \(mode.displayName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Section 2: Lecture

    private var readingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Lecture")

            ReaderRemainingTimeSettingsSection(
                preferences: activeReadingDisplayPrefs,
                primaryColor: palette.textPrimary,
                secondaryColor: palette.textSecondary,
                accentColor: palette.accentFill,
                hairlineColor: palette.hairline,
                showsHeader: false
            )
            .padding(16)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    // MARK: - Section 2b: Synchronisation

    private var syncStatusSummary: String {
        guard let syncStore else {
            return "Désactivée"
        }
        return syncStore.status.displayLabel
    }

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Synchronisation")

            NavigationLink(value: SettingsNavigationRoute.sync) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.body)
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)

                    Text("Synchronisation")
                        .font(.body)
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    Text(syncStatusSummary)
                        .font(.subheadline)
                        .foregroundStyle(
                            syncStore?.isConfigured == true
                                ? palette.accentText
                                : palette.textSecondary
                        )

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(syncStore == nil)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
            .accessibilityLabel("Synchronisation, \(syncStatusSummary)")
            .accessibilityHint("Configurer votre serveur VPS chiffré de bout en bout et synchroniser vos appareils")

            Text("Synchronisez votre bibliothèque, vos livres, marque-pages et statistiques entre iOS et Windows via votre propre serveur HTTPS chiffré de bout en bout.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Section 3: Sources publiques intégrées

    private var publicSourcesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Sources publiques intégrées")

            VStack(alignment: .leading, spacing: 0) {
                Toggle("Internet Archive", isOn: internetArchiveBinding)
                    .font(.body)
                    .foregroundStyle(palette.textPrimary)
                    .tint(palette.accentFill)
                    .disabled(webSourcesStore.isKeyMismatch)
                    .accessibilityHint("Active ou masque la recherche Internet Archive dans l'onglet Sources")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)

            Text("Rechercher et importer des livres du domaine public en EPUB ou PDF. Aucune requête n'est envoyée automatiquement.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Section 4: Sites autorisés

    private var authorizedSourcesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Sites autorisés")

            NavigationLink(value: SettingsNavigationRoute.authorizedSources) {
                HStack(spacing: 12) {
                    Text("Sites autorisés")
                        .font(.body)
                        .foregroundStyle(palette.textPrimary)

                    Spacer()

                    Text(configuredSitesSummary)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
            .accessibilityLabel("Sites autorisés, \(configuredSitesSummary)")
            .accessibilityHint("Configurer vos sites HTTPS autorisés et les sources francophones recommandées")

            Text("Gérez les domaines autorisés dans le navigateur cloisonné et ajoutez en un geste les bibliothèques francophones du domaine public.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Section 5: Sécurité et confidentialité

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Sécurité et confidentialité")

            VStack(alignment: .leading, spacing: 0) {
                securitySummaryRow(
                    icon: "lock.fill",
                    title: "HTTPS obligatoire",
                    detail: "Les liens HTTP non chiffrés et les adresses locales ou privées sont bloqués automatiquement."
                )

                hairlineDivider
                    .padding(.leading, 36)

                securitySummaryRow(
                    icon: "safari",
                    title: "Navigateur cloisonné éphémère",
                    detail: "La navigation est limitée à vos domaines autorisés, sans cookies ni historique conservés."
                )

                hairlineDivider
                    .padding(.leading, 36)

                securitySummaryRow(
                    icon: "lock.shield",
                    title: "Coffre-fort local chiffré AES-GCM",
                    detail: "Vos livres, couvertures et réglages restent chiffrés localement sur cet appareil."
                )

                hairlineDivider
                    .padding(.leading, 36)

                securitySummaryRow(
                    icon: "hand.raised",
                    title: "Aucune télémétrie",
                    detail: "Aucun compte requis, aucun suivi et aucune requête réseau en arrière-plan."
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    // MARK: - Shared Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(palette.textSecondary)
            .textCase(.uppercase)
            .padding(.horizontal, 4)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 0.5)
    }

    private func securitySummaryRow(
        icon: String,
        title: String,
        detail: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(palette.accentText)
                .frame(width: 24, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
