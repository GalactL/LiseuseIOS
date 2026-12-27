import SwiftUI

enum WebSourcesNavigationRoute: Hashable, Sendable {
    case authorizedSources
}

struct WebSourcesView: View {
    @Bindable var store: WebSourcesStore
    private let scrollToTopTrigger: Int

    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance

    @State private var activeBrowserSource: WebSource? = nil
    @State private var hasCheckedInitialLoad: Bool = false

    init(
        store: WebSourcesStore,
        onOpenSettings: (() -> Void)? = nil,
        scrollToTopTrigger: Int = 0
    ) {
        self._store = Bindable(wrappedValue: store)
        _ = onOpenSettings
        self.scrollToTopTrigger = scrollToTopTrigger
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var canSubmitDirectURL: Bool {
        !store.directURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isImportingDirectURL
            && !store.isKeyMismatch
    }

    private var canSubmitSearch: Bool {
        !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.isSearching
            && !store.isKeyMismatch
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("scroll-top-anchor")

                    VStack(alignment: .leading, spacing: 20) {
                        if store.isKeyMismatch {
                            keyMismatchCard
                        }

                        if let status = store.statusMessage,
                           let importedBook = store.lastImportedBook {
                            importSuccessBanner(message: status, book: importedBook)
                        }

                        if let errorMessage = store.errorMessage, !store.isKeyMismatch {
                            errorBanner(message: errorMessage)
                        }

                        directImportCard

                        if store.isInternetArchiveEnabled {
                            internetArchiveCard
                        }

                        authorizedSourcesCard
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, tabBarScrollClearance)
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .background(Color.clear)
            .scrollDismissesKeyboard(.interactively)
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
        .navigationTitle(AppSection.sources.title)
        .liquidGlassScrollHeader(palette: palette)
        .navigationDestination(for: WebSourcesNavigationRoute.self) { route in
            switch route {
            case .authorizedSources:
                AuthorizedSourcesSettingsView(store: store, presentsSettingsErrorAlert: true)
            }
        }
        .onAppear {
            if !hasCheckedInitialLoad {
                hasCheckedInitialLoad = true
                if store.webSources.isEmpty && !store.isKeyMismatch {
                    store.reload()
                }
            }
        }
        .fullScreenCover(item: $activeBrowserSource) { source in
            SandboxedWebBrowserView(source: source, store: store)
        }
    }

    // MARK: - Status & Error Banners

    private var keyMismatchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "key.slash")
                    .foregroundStyle(palette.destructive)
                    .accessibilityHidden(true)

                Text("Coffre-fort indisponible")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)
            }

            Text(store.errorMessage ?? VaultError.keyMismatch.localizedDescription)
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .liquidGlassCard(palette: palette)
        .accessibilityElement(children: .combine)
    }

    private func importSuccessBanner(message: String, book: Book) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(palette.accentFill)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text(book.title)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.openImportedBook(book)
            } label: {
                Text("Ouvrir")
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
            .accessibilityLabel("Ouvrir \(book.title) dans la bibliothèque")

            Button {
                store.statusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(minWidth: 28, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer la confirmation d'import")
        }
        .padding(14)
        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
    }

    private func errorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(palette.destructive)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(minWidth: 28, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer le message d'erreur")
        }
        .padding(14)
        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        .overlay(
            RoundedRectangle(cornerRadius: LiquidGlassRadii.sectionCard, style: .continuous)
                .stroke(palette.destructive.opacity(0.40), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    // MARK: - Card 1: Direct HTTPS URL Import

    private var directImportCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import par lien HTTPS direct")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text("Collez l'adresse HTTPS d'un fichier EPUB sans DRM ou PDF pour l'ajouter directement à votre coffre-fort chiffré.")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    directURLTextField
                        .frame(minWidth: 210, idealWidth: 210, maxWidth: .infinity)
                    directURLImportButton(isFullWidth: false)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 10) {
                    directURLTextField
                        .frame(maxWidth: .infinity)
                    directURLImportButton(isFullWidth: true)
                }
            }
        }
        .liquidGlassCard(palette: palette)
    }

    private var directURLTextField: some View {
        TextField(
            "Coller un lien EPUB ou PDF (https://...)",
            text: $store.directURLInput
        )
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .foregroundStyle(palette.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                .fill(palette.glassSubtleBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
        .onSubmit {
            guard canSubmitDirectURL else {
                return
            }
            Task {
                await store.importDirectURL()
            }
        }
        .accessibilityLabel("Adresse HTTPS d'un livre EPUB ou PDF")
    }

    private func directURLImportButton(isFullWidth: Bool) -> some View {
        Button {
            Task {
                await store.importDirectURL()
            }
        } label: {
            ZStack {
                Text("Importer")
                    .font(.subheadline.weight(.semibold))
                    .opacity(store.isImportingDirectURL ? 0 : 1)

                if store.isImportingDirectURL {
                    ProgressView()
                        .tint(palette.accentButtonText)
                        .scaleEffect(0.85)
                }
            }
            .foregroundStyle(
                canSubmitDirectURL ? palette.accentButtonText : palette.textSecondary
            )
            .frame(
                minWidth: isFullWidth ? nil : CGFloat(84),
                maxWidth: isFullWidth ? .infinity : nil,
                minHeight: 40
            )
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                    .fill(
                        canSubmitDirectURL
                            ? palette.accentButtonBg
                            : palette.glassSubtleBg
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmitDirectURL)
        .accessibilityLabel("Importer le livre depuis le lien HTTPS")
    }

    // MARK: - Card 2: Built-in Public Source — Internet Archive

    private var internetArchiveCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Internet Archive")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text("Domaine public")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accentText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(palette.accentTintBg)
                    )

                Spacer()
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    internetArchiveSearchField
                        .frame(minWidth: 210, idealWidth: 210, maxWidth: .infinity)
                    internetArchiveSearchButton(isFullWidth: false)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 10) {
                    internetArchiveSearchField
                        .frame(maxWidth: .infinity)
                    internetArchiveSearchButton(isFullWidth: true)
                }
            }

            Toggle("Fonds francophone", isOn: $store.frenchOnlySearch)
                .font(.subheadline)
                .foregroundStyle(palette.textPrimary)
                .tint(palette.accentFill)
                .accessibilityHint("Limiter la recherche aux ouvrages en français")

            if store.isSearching {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(palette.accentFill)
                    Text("Recherche sur Internet Archive…")
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(.vertical, 6)
            } else if !store.searchResults.isEmpty {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.5)

                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(store.searchResults) { result in
                        searchResultRow(for: result)

                        if result.id != store.searchResults.last?.id {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.5)
                        }
                    }
                }
            } else {
                Text("Aucune requête n'est lancée automatiquement. Saisissez un titre ou un auteur puis appuyez sur Rechercher.")
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .liquidGlassCard(palette: palette)
    }

    private var internetArchiveSearchField: some View {
        TextField(
            "Rechercher un livre du domaine public…",
            text: $store.searchQuery
        )
        .submitLabel(.search)
        .foregroundStyle(palette.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                .fill(palette.glassSubtleBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
        .onSubmit {
            Task {
                await store.searchInternetArchive()
            }
        }
        .accessibilityLabel("Rechercher sur Internet Archive")
    }

    private func internetArchiveSearchButton(isFullWidth: Bool) -> some View {
        Button {
            Task {
                await store.searchInternetArchive()
            }
        } label: {
            ZStack {
                Text("Rechercher")
                    .font(.subheadline.weight(.semibold))
                    .opacity(store.isSearching ? 0 : 1)

                if store.isSearching {
                    ProgressView()
                        .tint(palette.accentButtonText)
                        .scaleEffect(0.85)
                }
            }
            .foregroundStyle(
                canSubmitSearch ? palette.accentButtonText : palette.textSecondary
            )
            .frame(
                minWidth: isFullWidth ? nil : CGFloat(96),
                maxWidth: isFullWidth ? .infinity : nil,
                minHeight: 40
            )
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                    .fill(
                        canSubmitSearch
                            ? palette.accentButtonBg
                            : palette.glassSubtleBg
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmitSearch)
        .accessibilityLabel("Lancer la recherche sur Internet Archive")
    }

    private func searchResultRow(for result: WebBookSearchResult) -> some View {
        let resolvedOptions = store.resolvedOptionsByResultID[result.id] ?? result.downloadOptions
        let isDownloadingThisResult = store.activeDownloadID == result.id
        let hasEPUB = resolvedOptions.contains(where: { $0.format == .epub })
        let hasPDF = resolvedOptions.contains(where: { $0.format == .pdf })

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(result.title)
                        .font(.system(.subheadline, design: .serif).weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    let subtitleParts = [result.author, result.year]
                        .compactMap { value -> String? in
                            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !trimmed.isEmpty else {
                                return nil
                            }
                            return trimmed
                        }
                    if !subtitleParts.isEmpty {
                        Text(subtitleParts.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                    }

                    HStack(spacing: 6) {
                        if resolvedOptions.isEmpty {
                            formatBadge("EPUB / PDF")
                        } else {
                            if hasEPUB {
                                formatBadge(BookFormat.epub.displayName)
                            }
                            if hasPDF {
                                formatBadge(BookFormat.pdf.displayName)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if hasEPUB && hasPDF {
                    VStack(alignment: .trailing, spacing: 6) {
                        downloadResultButton(
                            title: "EPUB",
                            isLoading: isDownloadingThisResult,
                            isPrimary: true
                        ) {
                            Task {
                                _ = await store.downloadInternetArchiveBook(
                                    result,
                                    preferredFormat: .epub
                                )
                            }
                        }
                        .accessibilityLabel("Importer \(result.title) au format EPUB")

                        downloadResultButton(
                            title: "PDF",
                            isLoading: false,
                            isPrimary: false
                        ) {
                            Task {
                                _ = await store.downloadInternetArchiveBook(
                                    result,
                                    preferredFormat: .pdf
                                )
                            }
                        }
                        .accessibilityLabel("Importer \(result.title) au format PDF")
                    }
                } else {
                    downloadResultButton(
                        title: "Importer",
                        isLoading: isDownloadingThisResult,
                        isPrimary: true
                    ) {
                        Task {
                            _ = await store.downloadInternetArchiveBook(result)
                        }
                    }
                    .accessibilityLabel("Importer \(result.title)")
                }
            }
        }
    }

    private func formatBadge(_ label: String) -> some View {
        Text(label)
            .font(.system(.caption2, design: .monospaced).weight(.semibold))
            .foregroundStyle(palette.accentText)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(palette.accentTintBg)
            )
    }

    private func downloadResultButton(
        title: String,
        isLoading: Bool,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isLoading {
                    ProgressView()
                        .tint(isPrimary ? palette.accentButtonText : palette.accentText)
                        .scaleEffect(0.8)
                } else {
                    Text(title)
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(isPrimary ? palette.accentButtonText : palette.accentText)
            .frame(minWidth: 72, minHeight: 32)
            .padding(.horizontal, 10)
            .background(
                Capsule()
                    .fill(isPrimary ? palette.accentButtonBg : palette.glassSubtleBg)
            )
            .overlay(
                Capsule()
                    .stroke(palette.hairline, lineWidth: isPrimary ? 0 : 1)
            )
            .modifier(
                OptionalAccentCapsuleRimModifier(
                    isEnabled: isPrimary,
                    palette: palette
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(store.activeDownloadID != nil || store.isKeyMismatch)
    }

    // MARK: - Card 3: Authorized Web Sources

    private var authorizedSourcesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sites autorisés")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Spacer()

                NavigationLink(value: WebSourcesNavigationRoute.authorizedSources) {
                    Text("Gérer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accentText)
                }
                .accessibilityHint("Ajouter, modifier ou supprimer vos sites HTTPS autorisés")
            }

            if store.enabledWebSources.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ajoutez vos bibliothèques HTTPS de confiance ou choisissez en un geste parmi les sources francophones du domaine public.")
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    NavigationLink(value: WebSourcesNavigationRoute.authorizedSources) {
                        Text("Ajouter un site")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accentButtonText)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(
                                Capsule()
                                    .fill(palette.accentButtonBg)
                            )
                            .liquidGlassAccentCapsuleRim(palette: palette)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(store.enabledWebSources) { source in
                        Button {
                            activeBrowserSource = source
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "lock.shield")
                                    .font(.body)
                                    .foregroundStyle(palette.accentText)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .multilineTextAlignment(.leading)

                                    Text(source.allowedHosts.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundStyle(palette.textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.textSecondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(source.name), domaines autorisés : \(source.allowedHosts.joined(separator: ", "))")
                        .accessibilityHint("Ouvrir dans le navigateur cloisonné HTTPS")

                        if source.id != store.enabledWebSources.last?.id {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.5)
                        }
                    }
                }
            }
        }
        .liquidGlassCard(palette: palette)
    }
}

private struct OptionalAccentCapsuleRimModifier: ViewModifier {
    let isEnabled: Bool
    let palette: LiquidGlassPalette

    func body(content: Content) -> some View {
        if isEnabled {
            content.liquidGlassAccentCapsuleRim(palette: palette)
        } else {
            content
        }
    }
}

private extension View {
    func liquidGlassCard(palette: LiquidGlassPalette) -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.card, palette: palette)
    }
}
