import SwiftUI

struct WebSourcesView: View {
    @Bindable var store: WebSourcesStore
    private let onOpenSettings: (() -> Void)?

    @State private var activeBrowserSource: WebSource? = nil

    init(
        store: WebSourcesStore,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self._store = Bindable(wrappedValue: store)
        self.onOpenSettings = onOpenSettings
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
        ZStack {
            EditorialPalette.papier
                .ignoresSafeArea()

            ScrollView {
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
                .padding(.vertical, 20)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(AppSection.sources.title)
        .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .onAppear {
            store.reload()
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
                    .foregroundStyle(EditorialPalette.encre)
                    .accessibilityHidden(true)

                Text("Coffre-fort indisponible")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)
            }

            Text(store.errorMessage ?? VaultError.keyMismatch.localizedDescription)
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.pierre)
                .fixedSize(horizontal: false, vertical: true)
        }
        .editorialCard()
        .accessibilityElement(children: .combine)
    }

    private func importSuccessBanner(message: String, book: Book) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(EditorialPalette.encre)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)

                Text(book.title)
                    .font(.caption)
                    .foregroundStyle(EditorialPalette.pierre)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.openImportedBook(book)
            } label: {
                Text("Ouvrir")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditorialPalette.papier)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(EditorialPalette.encre)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ouvrir \(book.title) dans la bibliothèque")

            Button {
                store.statusMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditorialPalette.pierre)
                    .frame(minWidth: 28, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer la confirmation d'import")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(EditorialPalette.sepia)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(EditorialPalette.bordure, lineWidth: 1)
        )
    }

    private func errorBanner(message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.encre)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.encre)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(EditorialPalette.pierre)
                    .frame(minWidth: 28, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer le message d'erreur")
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(EditorialPalette.surfaceElevee)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(EditorialPalette.encre.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Card 1: Direct HTTPS URL Import

    private var directImportCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import par lien HTTPS direct")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)

                Text("Collez l'adresse HTTPS d'un fichier EPUB sans DRM ou PDF pour l'ajouter directement à votre coffre-fort chiffré.")
                    .font(.subheadline)
                    .foregroundStyle(EditorialPalette.pierre)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                TextField(
                    "Coller un lien EPUB ou PDF (https://...)",
                    text: $store.directURLInput
                )
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .foregroundStyle(EditorialPalette.encre)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(EditorialPalette.papier)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(EditorialPalette.bordure, lineWidth: 1)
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

                Button {
                    Task {
                        await store.importDirectURL()
                    }
                } label: {
                    Group {
                        if store.isImportingDirectURL {
                            ProgressView()
                                .tint(EditorialPalette.papier)
                                .scaleEffect(0.85)
                        } else {
                            Text("Importer")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .foregroundStyle(EditorialPalette.papier)
                    .frame(minWidth: 84, minHeight: 40)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                canSubmitDirectURL
                                    ? EditorialPalette.encre
                                    : EditorialPalette.pierre.opacity(0.45)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmitDirectURL)
                .accessibilityLabel("Importer le livre depuis le lien HTTPS")
            }
        }
        .editorialCard()
    }

    // MARK: - Card 2: Built-in Public Source — Internet Archive

    private var internetArchiveCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Internet Archive")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)

                Text("Domaine public")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule()
                            .fill(EditorialPalette.sepia)
                    )

                Spacer()
            }

            HStack(spacing: 10) {
                TextField(
                    "Rechercher un livre du domaine public…",
                    text: $store.searchQuery
                )
                .submitLabel(.search)
                .foregroundStyle(EditorialPalette.encre)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(EditorialPalette.papier)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(EditorialPalette.bordure, lineWidth: 1)
                )
                .onSubmit {
                    Task {
                        await store.searchInternetArchive()
                    }
                }
                .accessibilityLabel("Rechercher sur Internet Archive")

                Button {
                    Task {
                        await store.searchInternetArchive()
                    }
                } label: {
                    Group {
                        if store.isSearching {
                            ProgressView()
                                .tint(EditorialPalette.papier)
                                .scaleEffect(0.85)
                        } else {
                            Text("Rechercher")
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .foregroundStyle(EditorialPalette.papier)
                    .frame(minWidth: 96, minHeight: 40)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(
                                canSubmitSearch
                                    ? EditorialPalette.encre
                                    : EditorialPalette.pierre.opacity(0.45)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canSubmitSearch)
                .accessibilityLabel("Lancer la recherche sur Internet Archive")
            }

            Toggle("Fonds francophone", isOn: $store.frenchOnlySearch)
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.encre)
                .tint(EditorialPalette.encre)
                .accessibilityHint("Limiter la recherche aux ouvrages en français")

            if store.isSearching {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(EditorialPalette.encre)
                    Text("Recherche sur Internet Archive…")
                        .font(.subheadline)
                        .foregroundStyle(EditorialPalette.pierre)
                }
                .padding(.vertical, 6)
            } else if !store.searchResults.isEmpty {
                Divider()
                    .overlay(EditorialPalette.bordure)

                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(store.searchResults) { result in
                        searchResultRow(for: result)

                        if result.id != store.searchResults.last?.id {
                            Divider()
                                .overlay(EditorialPalette.bordure)
                        }
                    }
                }
            } else {
                Text("Aucune requête n'est lancée automatiquement. Saisissez un titre ou un auteur puis appuyez sur Rechercher.")
                    .font(.caption)
                    .foregroundStyle(EditorialPalette.pierre)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .editorialCard()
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
                        .foregroundStyle(EditorialPalette.encre)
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
                            .foregroundStyle(EditorialPalette.pierre)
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
            .foregroundStyle(EditorialPalette.encre)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(EditorialPalette.sepia)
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
                        .tint(isPrimary ? EditorialPalette.papier : EditorialPalette.encre)
                        .scaleEffect(0.8)
                } else {
                    Text(title)
                        .font(.caption.weight(.semibold))
                }
            }
            .foregroundStyle(isPrimary ? EditorialPalette.papier : EditorialPalette.encre)
            .frame(minWidth: 72, minHeight: 32)
            .padding(.horizontal, 10)
            .background(
                Capsule()
                    .fill(isPrimary ? EditorialPalette.encre : EditorialPalette.papier)
            )
            .overlay(
                Capsule()
                    .stroke(EditorialPalette.bordure, lineWidth: isPrimary ? 0 : 1)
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
                    .foregroundStyle(EditorialPalette.encre)

                Spacer()

                NavigationLink {
                    AuthorizedSourcesSettingsView(store: store, presentsSettingsErrorAlert: true)
                } label: {
                    Text("Gérer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(EditorialPalette.encre)
                }
                .accessibilityHint("Ajouter, modifier ou supprimer vos sites HTTPS autorisés")
            }

            if store.enabledWebSources.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Ajoutez vos bibliothèques HTTPS de confiance ou choisissez en un geste parmi les sources francophones du domaine public dans Réglages → Sites autorisés.")
                        .font(.subheadline)
                        .foregroundStyle(EditorialPalette.pierre)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        NavigationLink {
                            AuthorizedSourcesSettingsView(store: store, presentsSettingsErrorAlert: true)
                        } label: {
                            Text("Ajouter un site")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(EditorialPalette.papier)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(
                                    Capsule()
                                        .fill(EditorialPalette.encre)
                                )
                        }
                        .buttonStyle(.plain)

                        if let onOpenSettings {
                            Button {
                                onOpenSettings()
                            } label: {
                                Text("Ouvrir Réglages")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(EditorialPalette.encre)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        Capsule()
                                            .fill(EditorialPalette.papier)
                                    )
                                    .overlay(
                                        Capsule()
                                            .stroke(EditorialPalette.bordure, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
                                    .foregroundStyle(EditorialPalette.encre)
                                    .frame(width: 28)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(EditorialPalette.encre)
                                        .multilineTextAlignment(.leading)

                                    Text(source.allowedHosts.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundStyle(EditorialPalette.pierre)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(EditorialPalette.pierre)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(source.name), domaines autorisés : \(source.allowedHosts.joined(separator: ", "))")
                        .accessibilityHint("Ouvrir dans le navigateur cloisonné HTTPS")

                        if source.id != store.enabledWebSources.last?.id {
                            Divider()
                                .overlay(EditorialPalette.bordure)
                        }
                    }
                }
            }
        }
        .editorialCard()
    }
}

private extension View {
    func editorialCard() -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(EditorialPalette.surfaceElevee)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(EditorialPalette.bordure, lineWidth: 1)
            )
    }
}
