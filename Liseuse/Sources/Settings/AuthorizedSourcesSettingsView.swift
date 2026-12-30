import SwiftUI

struct AuthorizedSourcesSettingsView: View {
    @Bindable var store: WebSourcesStore
    private let presentsSettingsErrorAlert: Bool

    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance
    @Environment(\.isFloatingTabBarVisible) private var isFloatingTabBarVisible

    @State private var isAddSheetPresented: Bool = false
    @State private var sourceToEdit: WebSource? = nil
    @State private var sourceToDelete: WebSource? = nil

    init(
        store: WebSourcesStore,
        presentsSettingsErrorAlert: Bool = false
    ) {
        self._store = Bindable(wrappedValue: store)
        self.presentsSettingsErrorAlert = presentsSettingsErrorAlert
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var isReducedGlass: Bool {
        appearanceStore.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isReducedGlass {
            palette.reducedTransparencyCardBg
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                palette.glassTint
            }
        }
    }

    private var isSettingsErrorAlertPresented: Binding<Bool> {
        Binding(
            get: {
                presentsSettingsErrorAlert
                    && store.settingsErrorMessage != nil
                    && !store.isKeyMismatch
                    && !isAddSheetPresented
                    && sourceToEdit == nil
            },
            set: { isPresented in
                if !isPresented {
                    store.settingsErrorMessage = nil
                }
            }
        )
    }

    private var isDeleteDialogPresented: Binding<Bool> {
        Binding(
            get: { sourceToDelete != nil },
            set: { isPresented in
                if !isPresented {
                    sourceToDelete = nil
                }
            }
        )
    }

    var body: some View {
        List {
            Section {
                if store.webSources.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Aucun site autorisé")
                            .font(.system(.headline, design: .serif).weight(.medium))
                            .foregroundStyle(palette.textPrimary)

                        Text("Ajoutez une bibliothèque HTTPS de confiance avec le bouton « + » ou activez une source francophone recommandée ci-dessous.")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                } else {
                    ForEach(store.webSources) { source in
                        authorizedSourceRow(for: source)
                    }
                }
            } header: {
                Text("Vos sites autorisés")
                    .foregroundStyle(palette.textSecondary)
            }
            .listRowBackground(rowBackground)
            .listRowSeparatorTint(palette.hairline)

            Section {
                ForEach(RecommendedFrenchSources.all) { preset in
                    recommendedPresetRow(for: preset)
                }
            } header: {
                Text("Sources francophones recommandées")
                    .foregroundStyle(palette.textSecondary)
            } footer: {
                Text("Ces bibliothèques publiques et libres de droits s'ouvrent dans un navigateur cloisonné strictement limité aux domaines indiqués.")
                    .foregroundStyle(palette.textSecondary)
            }
            .listRowBackground(rowBackground)
            .listRowSeparatorTint(palette.hairline)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background {
            LiquidGlassCanvasBackground(palette: palette)
        }
        .contentMargins(
            .bottom,
            isFloatingTabBarVisible ? tabBarScrollClearance : 24,
            for: .scrollContent
        )
        .navigationTitle("Sites autorisés")
        .navigationBarTitleDisplayMode(.inline)
        .liquidGlassScrollHeader(palette: palette)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isAddSheetPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .tint(palette.accentFill)
                .disabled(store.isKeyMismatch)
                .accessibilityLabel("Ajouter un site autorisé")
                .accessibilityHint("Configurer une nouvelle source HTTPS autorisée")
            }
        }
        .sheet(isPresented: $isAddSheetPresented) {
            WebSourceEditorSheet(mode: .add, store: store)
        }
        .sheet(item: $sourceToEdit) { source in
            WebSourceEditorSheet(mode: .edit(source), store: store)
        }
        .onChange(of: isAddSheetPresented) { _, _ in
            store.isWebSourceEditorPresented = isAddSheetPresented || sourceToEdit != nil
        }
        .onChange(of: sourceToEdit) { _, _ in
            store.isWebSourceEditorPresented = isAddSheetPresented || sourceToEdit != nil
        }
        .onDisappear {
            store.isWebSourceEditorPresented = false
            if presentsSettingsErrorAlert {
                store.settingsErrorMessage = nil
            }
        }
        .alert("Action impossible", isPresented: isSettingsErrorAlertPresented) {
            Button("OK", role: .cancel) {
                store.settingsErrorMessage = nil
            }
        } message: {
            Text(store.settingsErrorMessage ?? VaultError.ioFailure.localizedDescription)
        }
        .confirmationDialog(
            "Supprimer ce site autorisé ?",
            isPresented: isDeleteDialogPresented,
            titleVisibility: .visible,
            presenting: sourceToDelete
        ) { source in
            Button("Supprimer", role: .destructive) {
                store.deleteWebSource(id: source.id)
                sourceToDelete = nil
            }
            Button("Annuler", role: .cancel) {
                sourceToDelete = nil
            }
        } message: { source in
            Text("« \(source.name) » sera retiré de vos sites autorisés. Les livres déjà importés restent dans votre bibliothèque.")
        }
    }

    private func authorizedSourceRow(for source: WebSource) -> some View {
        Button {
            sourceToEdit = source
        } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(source.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(palette.textPrimary)

                        if !source.isEnabled {
                            Text("Désactivé")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(palette.glassSubtleBg)
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(palette.hairline, lineWidth: 0.75)
                                )
                        }
                    }

                    Text(source.baseURLString)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    Text("Domaines : \(source.allowedHosts.joined(separator: ", "))")
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(source.name), \(source.isEnabled ? "activé" : "désactivé"), domaines autorisés \(source.allowedHosts.joined(separator: ", "))")
        .accessibilityHint("Modifier ce site autorisé")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                sourceToDelete = source
            } label: {
                Label("Supprimer", systemImage: "trash")
            }

            Button {
                sourceToEdit = source
            } label: {
                Label("Modifier", systemImage: "pencil")
            }
            .tint(palette.accentFill)
        }
    }

    private func recommendedPresetRow(for preset: RecommendedWebSourcePreset) -> some View {
        let isAdded = store.isPresetAdded(preset)

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text(preset.shortDescription)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(preset.allowedHosts.joined(separator: ", "))
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isAdded {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .accessibilityHidden(true)
                    Text("Ajoutée")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.accentText)
                .fixedSize()
                .padding(.top, 2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(preset.name) déjà ajoutée")
            } else {
                Button {
                    store.addRecommendedPreset(preset)
                } label: {
                    Text("Ajouter")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentButtonText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule()
                                .fill(palette.accentButtonBg)
                        )
                        .liquidGlassAccentCapsuleRim(palette: palette)
                }
                .buttonStyle(.plain)
                .disabled(store.isKeyMismatch)
                .accessibilityLabel("Ajouter \(preset.name) aux sites autorisés")
            }
        }
        .padding(.vertical, 4)
    }
}

private enum WebSourceEditorMode {
    case add
    case edit(WebSource)
}

private struct WebSourceEditorSheet: View {
    private let mode: WebSourceEditorMode
    let store: WebSourcesStore

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    @State private var name: String
    @State private var baseURLString: String
    @State private var allowedHostsInput: String
    @State private var isEnabled: Bool
    @State private var validationError: String? = nil
    @State private var isDeleteDialogPresented: Bool = false

    init(mode: WebSourceEditorMode, store: WebSourcesStore) {
        self.mode = mode
        self.store = store
        switch mode {
        case .add:
            self._name = State(initialValue: "")
            self._baseURLString = State(initialValue: "")
            self._allowedHostsInput = State(initialValue: "")
            self._isEnabled = State(initialValue: true)
        case .edit(let source):
            self._name = State(initialValue: source.name)
            self._baseURLString = State(initialValue: source.baseURLString)
            self._allowedHostsInput = State(initialValue: source.allowedHosts.joined(separator: ", "))
            self._isEnabled = State(initialValue: source.isEnabled)
        }
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var isReducedGlass: Bool {
        appearanceStore.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isReducedGlass {
            palette.reducedTransparencyCardBg
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                palette.glassTint
            }
        }
    }

    private var navigationTitle: String {
        switch mode {
        case .add:
            return "Nouveau site autorisé"
        case .edit:
            return "Modifier le site"
        }
    }

    private var saveButtonTitle: String {
        switch mode {
        case .add:
            return "Ajouter"
        case .edit:
            return "Enregistrer"
        }
    }

    private var editingSource: WebSource? {
        switch mode {
        case .add:
            return nil
        case .edit(let source):
            return source
        }
    }

    private var liveValidationHint: String? {
        let trimmedURL = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else {
            return nil
        }
        do {
            _ = try URLSecurityValidator.validateHTTPSURL(trimmedURL)
        } catch let webError as WebSourceError {
            return webError.localizedDescription
        } catch {
            return WebSourceError.invalidURL.localizedDescription
        }

        let hosts = URLSecurityValidator.parseAllowedHostsInput(allowedHostsInput)
        if hosts.contains(where: { URLSecurityValidator.isLocalOrPrivateHost($0) }) {
            return WebSourceError.localOrPrivateHost.localizedDescription
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nom du site", text: $name)
                        .foregroundStyle(palette.textPrimary)
                        .accessibilityLabel("Nom du site autorisé")

                    TextField("URL de base (https://...)", text: $baseURLString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(palette.textPrimary)
                        .accessibilityLabel("URL de base en HTTPS")
                } header: {
                    Text("Site HTTPS")
                        .foregroundStyle(palette.textSecondary)
                }
                .listRowBackground(rowBackground)
                .listRowSeparatorTint(palette.hairline)

                Section {
                    TextField(
                        "beq.ebooksgratuits.com, ebooksgratuits.com",
                        text: $allowedHostsInput,
                        axis: .vertical
                    )
                    .lineLimit(2...4)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(palette.textPrimary)
                    .accessibilityLabel("Domaines autorisés")
                } header: {
                    Text("Domaines autorisés")
                        .foregroundStyle(palette.textSecondary)
                } footer: {
                    Text("Séparez plusieurs domaines par des virgules ou des retours à la ligne. Si vous laissez ce champ vide, seul le domaine de l'URL de base sera autorisé.")
                        .foregroundStyle(palette.textSecondary)
                }
                .listRowBackground(rowBackground)
                .listRowSeparatorTint(palette.hairline)

                if editingSource != nil {
                    Section {
                        Toggle("Activé", isOn: $isEnabled)
                            .foregroundStyle(palette.textPrimary)
                            .tint(palette.accentFill)
                    } header: {
                        Text("Visibilité")
                            .foregroundStyle(palette.textSecondary)
                    }
                    .listRowBackground(rowBackground)
                    .listRowSeparatorTint(palette.hairline)
                }

                if let activeError = validationError ?? liveValidationHint {
                    Section {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(palette.destructive)
                                .padding(.top, 2)
                                .accessibilityHidden(true)

                            Text(activeError)
                                .font(.caption)
                                .foregroundStyle(palette.destructive)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .listRowBackground(palette.destructiveTintBg)
                }

                if let existing = editingSource {
                    Section {
                        Button(role: .destructive) {
                            isDeleteDialogPresented = true
                        } label: {
                            Text("Supprimer ce site autorisé")
                                .foregroundStyle(palette.destructive)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .accessibilityHint("Supprime \(existing.name) de vos sites autorisés")
                    }
                    .listRowBackground(rowBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background {
                LiquidGlassCanvasBackground(palette: palette)
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(saveButtonTitle) {
                        save()
                    }
                }
            }
            .onChange(of: name) { _, _ in
                validationError = nil
            }
            .onChange(of: baseURLString) { _, _ in
                validationError = nil
            }
            .onChange(of: allowedHostsInput) { _, _ in
                validationError = nil
            }
            .confirmationDialog(
                "Supprimer ce site autorisé ?",
                isPresented: $isDeleteDialogPresented,
                titleVisibility: .visible
            ) {
                Button("Supprimer", role: .destructive) {
                    if let existing = editingSource {
                        store.deleteWebSource(id: existing.id)
                    }
                    dismiss()
                }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Ce site sera retiré de vos sources autorisées. Les livres déjà importés restent dans votre bibliothèque.")
            }
        }
        .tint(palette.accentFill)
        .preferredColorScheme(appearanceStore.colorScheme)
        .eyeProtectionOverlay(eyeProtection, isDarkSurface: appearanceStore.mode == .dark)
    }

    private func save() {
        validationError = nil
        let didSave: Bool
        switch mode {
        case .add:
            didSave = store.addWebSource(
                name: name,
                baseURLString: baseURLString,
                allowedHostsInput: allowedHostsInput
            )
        case .edit(let source):
            didSave = store.updateWebSource(
                id: source.id,
                name: name,
                baseURLString: baseURLString,
                allowedHostsInput: allowedHostsInput,
                isEnabled: isEnabled
            )
        }

        if didSave {
            dismiss()
        } else {
            validationError = store.settingsErrorMessage ?? WebSourceError.invalidURL.localizedDescription
            store.settingsErrorMessage = nil
        }
    }
}
