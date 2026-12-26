import SwiftUI

enum ReaderNavigationTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case outline
    case bookmarks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .outline:
            return "Sommaire"
        case .bookmarks:
            return "Marque-pages"
        }
    }
}

/// Kindle-style unified sheet for table of contents ("Sommaire") and saved bookmarks
/// ("Marque-pages"), themed to match the active reading surface.
struct ReaderNavigationSheet: View {
    let theme: ReadingTheme
    let bookFormat: BookFormat
    let outlineItems: [ReaderOutlineItem]
    let bookmarks: [Bookmark]
    let currentPDFPageIndex: Int?
    let currentEPUBChapterIndex: Int?
    let onSelectOutline: (ReaderOutlineDestination) -> Void
    let onSelectBookmark: (Bookmark) -> Void
    let onDeleteBookmark: (UUID) -> Void

    @State private var selectedTab: ReaderNavigationTab
    @Environment(\.dismiss) private var dismiss

    init(
        theme: ReadingTheme,
        bookFormat: BookFormat,
        initialTab: ReaderNavigationTab = .outline,
        outlineItems: [ReaderOutlineItem],
        bookmarks: [Bookmark],
        currentPDFPageIndex: Int? = nil,
        currentEPUBChapterIndex: Int? = nil,
        onSelectOutline: @escaping (ReaderOutlineDestination) -> Void,
        onSelectBookmark: @escaping (Bookmark) -> Void,
        onDeleteBookmark: @escaping (UUID) -> Void
    ) {
        self.theme = theme
        self.bookFormat = bookFormat
        self._selectedTab = State(initialValue: initialTab)
        self.outlineItems = outlineItems
        self.bookmarks = bookmarks
        self.currentPDFPageIndex = currentPDFPageIndex
        self.currentEPUBChapterIndex = currentEPUBChapterIndex
        self.onSelectOutline = onSelectOutline
        self.onSelectBookmark = onSelectBookmark
        self.onDeleteBookmark = onDeleteBookmark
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

    private var activeRowTintColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.encre.opacity(0.06)
        case .sepia:
            return EditorialPalette.encre.opacity(0.07)
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.09)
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

    private var accentHighlightColor: Color {
        switch theme {
        case .papier, .sepia:
            return Color(hex: 0x9A6B16)
        case .nuit:
            return Color(hex: 0xE5B84B)
        }
    }

    private var flattenedOutline: [ReaderOutlineItem] {
        ReaderOutlineItem.flatten(outlineItems)
    }

    private var activeOutlineItemID: String? {
        let items = flattenedOutline
        guard !items.isEmpty else {
            return nil
        }

        switch bookFormat {
        case .pdf:
            guard let currentPDFPageIndex else {
                return nil
            }
            var bestID: String? = nil
            var bestPage: Int = -1
            for item in items {
                guard case .pdfPage(let pageIndex) = item.destination else {
                    continue
                }
                if pageIndex <= currentPDFPageIndex && pageIndex >= bestPage {
                    bestPage = pageIndex
                    bestID = item.id
                }
            }
            return bestID

        case .epub:
            guard let currentEPUBChapterIndex else {
                return nil
            }
            return items.first { item in
                if case .epubChapter(let chapterIndex, _) = item.destination {
                    return chapterIndex == currentEPUBChapterIndex
                }
                return false
            }?.id
        }
    }

    private var bookmarksTabLabel: String {
        bookmarks.isEmpty ? "Marque-pages" : "Marque-pages (\(bookmarks.count))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                theme.backgroundColor
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    Picker("Section de navigation", selection: $selectedTab) {
                        Text(ReaderNavigationTab.outline.title)
                            .tag(ReaderNavigationTab.outline)
                        Text(bookmarksTabLabel)
                            .tag(ReaderNavigationTab.bookmarks)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 12)

                    Divider()
                        .overlay(borderColor)

                    switch selectedTab {
                    case .outline:
                        outlineContent
                    case .bookmarks:
                        bookmarksContent
                    }
                }
            }
            .navigationTitle("Navigation")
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

    // MARK: - Sommaire Tab

    @ViewBuilder
    private var outlineContent: some View {
        let items = flattenedOutline
        let activeID = activeOutlineItemID

        if items.isEmpty {
            emptyStateView(
                systemImage: "list.bullet.indent",
                title: "Aucun sommaire disponible",
                description: "Ce livre ne contient pas de table des matières intégrée."
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        outlineRow(item: item, isActive: item.id == activeID)

                        Divider()
                            .overlay(borderColor.opacity(0.75))
                            .padding(.leading, 16 + CGFloat(min(item.level, 5)) * 16)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func outlineRow(item: ReaderOutlineItem, isActive: Bool) -> some View {
        let indent = CGFloat(min(item.level, 5)) * 16

        if let destination = item.destination {
            Button {
                onSelectOutline(destination)
                dismiss()
            } label: {
                outlineRowLabel(item: item, isActive: isActive, isInteractive: true)
                    .padding(.leading, 16 + indent)
                    .padding(.trailing, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(isActive ? activeRowTintColor : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(outlineAccessibilityLabel(for: item, isActive: isActive))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        } else {
            outlineRowLabel(item: item, isActive: false, isInteractive: false)
                .padding(.leading, 16 + indent)
                .padding(.trailing, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func outlineRowLabel(
        item: ReaderOutlineItem,
        isActive: Bool,
        isInteractive: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if isActive {
                Circle()
                    .fill(accentHighlightColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }

            Text(item.title)
                .font(outlineFont(for: item.level, isInteractive: isInteractive))
                .foregroundStyle(outlineTextColor(for: item.level, isActive: isActive, isInteractive: isInteractive))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let page = item.pageNumberDisplay {
                Text("p. \(page)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isActive ? primaryColor : secondaryColor)
                    .fixedSize()
            }
        }
    }

    private func outlineFont(for level: Int, isInteractive: Bool) -> Font {
        if !isInteractive {
            return .caption.weight(.semibold)
        }
        if level == 0 {
            return .system(.subheadline, design: .serif).weight(.semibold)
        }
        if level == 1 {
            return .subheadline.weight(.regular)
        }
        return .footnote.weight(.regular)
    }

    private func outlineTextColor(for level: Int, isActive: Bool, isInteractive: Bool) -> Color {
        if !isInteractive {
            return secondaryColor
        }
        if isActive || level == 0 {
            return primaryColor
        }
        return primaryColor.opacity(0.86)
    }

    private func outlineAccessibilityLabel(for item: ReaderOutlineItem, isActive: Bool) -> String {
        var parts = [item.title]
        if let page = item.pageNumberDisplay {
            parts.append("page \(page)")
        }
        if isActive {
            parts.append("section en cours")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Marque-pages Tab

    @ViewBuilder
    private var bookmarksContent: some View {
        if bookmarks.isEmpty {
            emptyStateView(
                systemImage: "bookmark",
                title: "Aucun marque-page",
                description: "Touchez l'icône marque-page en haut de l'écran pour enregistrer un passage."
            )
        } else {
            List {
                ForEach(bookmarks) { bookmark in
                    Button {
                        onSelectBookmark(bookmark)
                        dismiss()
                    } label: {
                        bookmarkRowContent(bookmark)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(theme.backgroundColor)
                    .listRowSeparatorTint(borderColor)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            onDeleteBookmark(bookmark.id)
                        } label: {
                            Label("Supprimer", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(theme.backgroundColor)
        }
    }

    private func bookmarkRowContent(_ bookmark: Bookmark) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .foregroundStyle(accentHighlightColor)
                    .accessibilityHidden(true)

                Text(bookmarkLocationHeader(for: bookmark))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if let percentage = bookmarkChapterPercentage(for: bookmark) {
                    Text(percentage)
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(secondaryColor)
                        .fixedSize()
                }
            }

            if let excerpt = bookmark.excerpt, !excerpt.isEmpty {
                Text("« \(excerpt) »")
                    .font(.system(.subheadline, design: .serif).italic())
                    .foregroundStyle(primaryColor.opacity(0.86))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(formattedBookmarkDate(bookmark.createdAt))
                .font(.caption)
                .foregroundStyle(secondaryColor)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func bookmarkLocationHeader(for bookmark: Bookmark) -> String {
        switch bookFormat {
        case .pdf:
            return "Page \(bookmark.pageIndex + 1)"
        case .epub:
            if let title = bookmark.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty {
                return "Chapitre \(bookmark.pageIndex + 1) · \(title)"
            }
            return "Chapitre \(bookmark.pageIndex + 1)"
        }
    }

    private func bookmarkChapterPercentage(for bookmark: Bookmark) -> String? {
        guard bookFormat == .epub,
              let fraction = bookmark.chapterProgressFraction,
              fraction.isFinite else {
            return nil
        }
        let clamped = min(max(fraction, 0.0), 1.0)
        return "\(Int((clamped * 100.0).rounded())) %"
    }

    private func formattedBookmarkDate(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(Locale(identifier: "fr_FR"))
        )
    }

    // MARK: - Empty State

    private func emptyStateView(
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
}
