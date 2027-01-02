import SwiftUI

/// Liquid Glass asynchronous, cancellable full-text search sheet for both PDF and EPUB books,
/// themed to match the active `ReadingTheme` and Eye Protection overlay while preserving local privacy.
struct BookSearchSheet: View {
    let theme: ReadingTheme
    let performSearch: @MainActor (_ query: String) async throws -> [BookSearchResult]
    let onSelectResult: @MainActor (BookSearchResult) -> Void
    let appliesEyeProtectionOverlay: Bool

    @State private var query: String = ""
    @State private var results: [BookSearchResult] = []
    @State private var isSearching: Bool = false
    @State private var hasSearched: Bool = false
    @State private var searchTask: Task<Void, Never>? = nil

    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    init(
        theme: ReadingTheme,
        performSearch: @escaping @MainActor (_ query: String) async throws -> [BookSearchResult],
        onSelectResult: @escaping @MainActor (BookSearchResult) -> Void,
        appliesEyeProtectionOverlay: Bool = true
    ) {
        self.theme = theme
        self.performSearch = performSearch
        self.onSelectResult = onSelectResult
        self.appliesEyeProtectionOverlay = appliesEyeProtectionOverlay
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var matchHighlightBackground: Color {
        Color(red: 0.91, green: 0.72, blue: 0.19)
            .opacity(theme == .nuit ? 0.36 : 0.42)
    }

    private var normalizedQuery: String {
        BookSearchEngine.normalizeQuery(query)
    }

    private var resultsCountHeader: String {
        results.count == 1 ? "1 résultat" : "\(results.count) résultats"
    }

    var body: some View {
        applyingEyeProtection {
            NavigationStack {
                ZStack {
                    theme.backgroundColor
                        .ignoresSafeArea()

                    VStack(spacing: 0) {
                        searchInputBar
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 12)

                        Divider()
                            .overlay(glass.hairline)

                        contentArea
                    }
                }
                .navigationTitle("Rechercher")
                .navigationBarTitleDisplayMode(.inline)
                .readerSheetScrollHeader(
                    opaqueColor: theme.backgroundColor,
                    isReducedGlass: isReducedGlass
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
            .onAppear {
                isSearchFieldFocused = true
            }
            .onChange(of: query) { _, newValue in
                scheduleSearch(for: newValue, immediate: false)
            }
            .onDisappear {
                searchTask?.cancel()
                searchTask = nil
            }
        }
    }

    @ViewBuilder
    private func applyingEyeProtection<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if appliesEyeProtectionOverlay, let eyeProtection {
            content()
                .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
        } else {
            content()
        }
    }

    // MARK: - Search Input Bar

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(glass.accentText)
                .accessibilityHidden(true)

            TextField("Rechercher dans le livre…", text: $query)
                .font(.body)
                .foregroundStyle(glass.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(.search)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    scheduleSearch(for: query, immediate: true)
                }
                .accessibilityLabel("Rechercher dans le livre")

            if !query.isEmpty {
                Button {
                    query = ""
                    isSearchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(glass.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.input, palette: glass)
    }

    // MARK: - Content States

    @ViewBuilder
    private var contentArea: some View {
        if normalizedQuery.isEmpty {
            promptStateView(
                systemImage: "magnifyingglass",
                title: "Rechercher dans ce livre",
                description: "Saisissez un mot ou une expression pour retrouver un passage."
            )
        } else if isSearching {
            VStack(spacing: 12) {
                Spacer(minLength: 24)
                ProgressView()
                    .tint(glass.accentFill)
                Text("Recherche en cours…")
                    .font(.subheadline)
                    .foregroundStyle(glass.textSecondary)
                Spacer(minLength: 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        } else if hasSearched && results.isEmpty {
            promptStateView(
                systemImage: "text.magnifyingglass",
                title: "Aucun résultat",
                description: "Aucun passage ne correspond à cette recherche."
            )
        } else {
            resultsList
        }
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(resultsCountHeader)
                        .font(.caption.weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(glass.textSecondary)
                        .textCase(.uppercase)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
                .padding(.top, 6)
                .padding(.bottom, 2)

                ForEach(results) { result in
                    Button {
                        searchTask?.cancel()
                        searchTask = nil
                        onSelectResult(result)
                        dismiss()
                    } label: {
                        searchResultRow(result)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
    }

    private func searchResultRow(_ result: BookSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(result.locationLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(glass.accentText)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(glass.accentFill.opacity(glass.isDark ? 0.18 : 0.11))
                )

            Text(highlightedExcerpt(for: result))
                .font(.system(.subheadline, design: .serif))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func highlightedExcerpt(for result: BookSearchResult) -> AttributedString {
        var full = AttributedString(result.excerptBefore)
        full.foregroundColor = glass.textSecondary

        var match = AttributedString(result.matchedText)
        match.foregroundColor = glass.textPrimary
        match.backgroundColor = matchHighlightBackground
        match.inlinePresentationIntent = .stronglyEmphasized

        var after = AttributedString(result.excerptAfter)
        after.foregroundColor = glass.textSecondary

        full.append(match)
        full.append(after)
        return full
    }

    private func promptStateView(
        systemImage: String,
        title: String,
        description: String
    ) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 24)

            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(glass.accentText)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(glass.textPrimary)
                    .multilineTextAlignment(.center)

                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(glass.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 420)
            .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
            .padding(.horizontal, 20)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Debounced Cancellable Search

    private func scheduleSearch(for rawQuery: String, immediate: Bool) {
        searchTask?.cancel()
        searchTask = nil

        let trimmed = BookSearchEngine.normalizeQuery(rawQuery)
        guard !trimmed.isEmpty else {
            results = []
            isSearching = false
            hasSearched = false
            return
        }

        isSearching = true
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else {
                return
            }

            do {
                let found = try await performSearch(trimmed)
                guard !Task.isCancelled else {
                    return
                }
                results = found
                hasSearched = true
                isSearching = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                results = []
                hasSearched = true
                isSearching = false
            }
        }
    }
}
