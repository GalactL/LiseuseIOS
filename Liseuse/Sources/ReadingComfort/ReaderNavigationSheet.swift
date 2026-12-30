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

/// Liquid Glass unified sheet for table of contents ("Sommaire") and saved bookmarks
/// ("Marque-pages"), themed to match the active reading surface and Eye Protection overlay.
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
    let appliesEyeProtectionOverlay: Bool

    private static let bookmarkDateStyle = Date.FormatStyle(date: .abbreviated, time: .shortened)
        .locale(Locale(identifier: "fr_FR"))

    private let flattenedOutline: [ReaderOutlineItem]
    private let activeOutlineItemID: String?

    @State private var selectedTab: ReaderNavigationTab
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?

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
        onDeleteBookmark: @escaping (UUID) -> Void,
        appliesEyeProtectionOverlay: Bool = true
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
        self.appliesEyeProtectionOverlay = appliesEyeProtectionOverlay

        let flattened = ReaderOutlineItem.flatten(outlineItems)
        self.flattenedOutline = flattened
        self.activeOutlineItemID = Self.computeActiveOutlineItemID(
            in: flattened,
            bookFormat: bookFormat,
            currentPDFPageIndex: currentPDFPageIndex,
            currentEPUBChapterIndex: currentEPUBChapterIndex
        )
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var activeRowTintColor: Color {
        glass.accentFill.opacity(glass.isDark ? 0.18 : 0.11)
    }

    private static func computeActiveOutlineItemID(
        in items: [ReaderOutlineItem],
        bookFormat: BookFormat,
        currentPDFPageIndex: Int?,
        currentEPUBChapterIndex: Int?
    ) -> String? {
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
        applyingEyeProtection {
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
                            .overlay(glass.hairline)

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
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            VStack(spacing: 0) {
                                outlineRow(item: item, isActive: item.id == activeID)

                                Divider()
                                    .overlay(glass.hairline.opacity(0.75))
                                    .padding(.leading, 16 + CGFloat(min(item.level, 5)) * 16)
                            }
                            .id(item.id)
                        }
                    }
                    .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.hidden)
                .task(id: activeID) {
                    guard activeID != nil else {
                        return
                    }
                    await Task.yield()
                    guard !Task.isCancelled else {
                        return
                    }
                    scrollToActiveOutlineItem(using: scrollProxy, animated: false)
                }
            }
        }
    }

    private func scrollToActiveOutlineItem(
        using scrollProxy: ScrollViewProxy,
        animated: Bool
    ) {
        guard let targetID = activeOutlineItemID else {
            return
        }
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) {
                scrollProxy.scrollTo(targetID, anchor: .center)
            }
        } else {
            scrollProxy.scrollTo(targetID, anchor: .center)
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
                    .fill(glass.accentFill)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }

            Text(item.title)
                .font(outlineFont(for: item.level, isInteractive: isInteractive))
                .foregroundStyle(outlineTextColor(for: item.level, isActive: isActive, isInteractive: isInteractive))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let page = item.pageNumberDisplay {
                Text("p. \(page)")
                    .font(.caption.monospacedDigit().weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? glass.accentText : glass.textSecondary)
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
            return glass.textSecondary
        }
        if isActive {
            return glass.accentText
        }
        if level == 0 {
            return glass.textPrimary
        }
        return glass.textPrimary.opacity(0.86)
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
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .readerGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: glass)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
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
            .scrollIndicators(.hidden)
            .background(theme.backgroundColor)
        }
    }

    private func bookmarkRowContent(_ bookmark: Bookmark) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .foregroundStyle(glass.bookmarkAccent)
                    .accessibilityHidden(true)

                Text(bookmarkLocationHeader(for: bookmark))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(glass.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                if let percentage = bookmarkChapterPercentage(for: bookmark) {
                    Text(percentage)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(glass.accentText)
                        .fixedSize()
                }
            }

            if let excerpt = bookmark.excerpt, !excerpt.isEmpty {
                Text("« \(excerpt) »")
                    .font(.system(.subheadline, design: .serif).italic())
                    .foregroundStyle(glass.textPrimary.opacity(0.86))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(formattedBookmarkDate(bookmark.createdAt))
                .font(.caption)
                .foregroundStyle(glass.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func bookmarkLocationHeader(for bookmark: Bookmark) -> String {
        switch bookFormat {
        case .pdf:
            return "Page \(bookmark.pageIndex + 1)"
        case .epub:
            if let title = bookmark.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !title.isEmpty {
                return title
            }
            return "Section \(bookmark.pageIndex + 1)"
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
        date.formatted(Self.bookmarkDateStyle)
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
}
