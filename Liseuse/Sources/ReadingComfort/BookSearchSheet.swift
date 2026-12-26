import SwiftUI

/// Asynchronous, cancellable full-text search sheet for both PDF and EPUB books,
/// themed to match the active `ReadingTheme` and strictly preserving local privacy.
struct BookSearchSheet: View {
    let theme: ReadingTheme
    let bookTitle: String
    let performSearch: @MainActor (_ query: String) async throws -> [BookSearchResult]
    let onSelectResult: @MainActor (BookSearchResult) -> Void

    @State private var query: String = ""
    @State private var results: [BookSearchResult] = []
    @State private var isSearching: Bool = false
    @State private var hasSearched: Bool = false
    @State private var searchTask: Task<Void, Never>? = nil

    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        theme: ReadingTheme,
        bookTitle: String,
        performSearch: @escaping @MainActor (_ query: String) async throws -> [BookSearchResult],
        onSelectResult: @escaping @MainActor (BookSearchResult) -> Void
    ) {
        self.theme = theme
        self.bookTitle = bookTitle
        self.performSearch = performSearch
        self.onSelectResult = onSelectResult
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
                        .overlay(borderColor)

                    contentArea
                }
            }
            .navigationTitle("Rechercher")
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

    // MARK: - Search Input Bar

    private var searchInputBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(secondaryColor)
                .accessibilityHidden(true)

            TextField("Rechercher dans le livre…", text: $query)
                .font(.body)
                .foregroundStyle(primaryColor)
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
                        .foregroundStyle(secondaryColor)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(cardBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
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
                    .tint(primaryColor)
                Text("Recherche en cours…")
                    .font(.subheadline)
                    .foregroundStyle(secondaryColor)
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
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(resultsCountHeader)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryColor)
                        .textCase(.uppercase)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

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

                    Divider()
                        .overlay(borderColor.opacity(0.75))
                        .padding(.leading, 16)
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func searchResultRow(_ result: BookSearchResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(result.locationLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(primaryColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(cardBackgroundColor)
                )
                .overlay(
                    Capsule()
                        .stroke(borderColor, lineWidth: 1)
                )

            Text(highlightedExcerpt(for: result))
                .font(.system(.subheadline, design: .serif))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func highlightedExcerpt(for result: BookSearchResult) -> AttributedString {
        var full = AttributedString(result.excerptBefore)
        full.foregroundColor = secondaryColor

        var match = AttributedString(result.matchedText)
        match.foregroundColor = primaryColor
        match.backgroundColor = matchHighlightBackground
        match.inlinePresentationIntent = .stronglyEmphasized

        var after = AttributedString(result.excerptAfter)
        after.foregroundColor = secondaryColor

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
                    .foregroundStyle(secondaryColor)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(primaryColor)
                    .multilineTextAlignment(.center)

                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(secondaryColor)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 420)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardBackgroundColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: 1)
            )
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
