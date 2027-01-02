import Foundation
import SwiftUI

struct StatisticsBookMetadataSnapshot: Equatable, Sendable {
    let id: UUID
    let title: String
    let author: String?
    let format: BookFormat

    static func make(from books: [Book]) -> [StatisticsBookMetadataSnapshot] {
        books.map {
            StatisticsBookMetadataSnapshot(
                id: $0.id,
                title: $0.title,
                author: $0.author,
                format: $0.format
            )
        }
    }
}

/// Local-only reading statistics tab rendered in Liseuse's iOS Liquid Glass style.
/// All metrics are computed on-device from `LibraryStore.readingSessions`.
struct StatisticsView: View {
    let store: LibraryStore
    let onOpenBook: ((Book) -> Void)?
    private let scrollToTopTrigger: Int

    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance

    @State private var bookToOpen: Book? = nil
    @State private var offlineEvictedAlertMessage: String? = nil
    @State private var onDemandDownloadingBookID: UUID? = nil
    @State private var hasFrozenLibraryForReader: Bool = false
    @State private var cachedSummary: ReadingStatisticsSummary? = nil
    @State private var existingBookIDs: Set<UUID> = []

    private let metricColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)
    ]

    init(
        store: LibraryStore,
        onOpenBook: ((Book) -> Void)? = nil,
        scrollToTopTrigger: Int = 0
    ) {
        self.store = store
        self.onOpenBook = onOpenBook
        self.scrollToTopTrigger = scrollToTopTrigger
    }

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private func setExternalReaderPresentationFrozen(_ isFrozen: Bool) {
        if isFrozen {
            guard !hasFrozenLibraryForReader else {
                return
            }
            hasFrozenLibraryForReader = true
            store.beginExternalReaderPresentation()
        } else {
            guard hasFrozenLibraryForReader else {
                return
            }
            hasFrozenLibraryForReader = false
            store.endExternalReaderPresentation()
        }
    }

    private func refreshSummary() {
        let currentBooks = store.books
        let updatedBookIDs = Set(currentBooks.map(\.id))
        if updatedBookIDs != existingBookIDs {
            existingBookIDs = updatedBookIDs
        }
        if let openBook = bookToOpen, !updatedBookIDs.contains(openBook.id) {
            bookToOpen = nil
        }
        let updatedSummary = ReadingStatisticsCalculator.summarize(
            sessions: store.readingSessions,
            books: currentBooks
        )
        if updatedSummary != cachedSummary {
            cachedSummary = updatedSummary
        }
    }

    var body: some View {
        let currentSummary = cachedSummary ?? ReadingStatisticsCalculator.summarize(
            sessions: store.readingSessions,
            books: store.books
        )
        let activeBookIDs = cachedSummary != nil
            ? existingBookIDs
            : Set(currentSummary.perBookStats.map(\.bookID))

        ZStack {
            if currentSummary.isEmpty {
                emptyStateView
            } else {
                populatedContent(
                    summary: currentSummary,
                    activeBookIDs: activeBookIDs
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .containerBackground(.clear, for: .navigation)
        .navigationTitle(AppSection.statistiques.title)
        .navigationBarTitleDisplayMode(.inline)
        .liquidGlassScrollHeader(palette: palette)
        .fullScreenCover(
            item: $bookToOpen,
            onDismiss: {
                setExternalReaderPresentationFrozen(false)
            }
        ) { book in
            readerDestination(for: book)
                .onAppear {
                    setExternalReaderPresentationFrozen(true)
                }
                .onDisappear {
                    setExternalReaderPresentationFrozen(false)
                }
        }
        .onChange(of: bookToOpen != nil) { _, isPresented in
            setExternalReaderPresentationFrozen(isPresented)
        }
        .onAppear {
            refreshSummary()
        }
        .onDisappear {
            if bookToOpen == nil {
                setExternalReaderPresentationFrozen(false)
            }
        }
        .onChange(of: store.readingSessions) { _, _ in
            refreshSummary()
        }
        .onChange(of: store.bookMetadataRevision) { _, _ in
            refreshSummary()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshSummary()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshSummary()
        }
        .alert(
            "Livre non téléchargé",
            isPresented: Binding(
                get: { offlineEvictedAlertMessage != nil },
                set: { if !$0 { offlineEvictedAlertMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                offlineEvictedAlertMessage = nil
            }
        } message: {
            Text(offlineEvictedAlertMessage ?? SyncStore.offlineEvictedBookMessage)
        }
    }

    private func openBookFromStatistics(_ book: Book) {
        if store.isBookEvicted(book.id) {
            guard onDemandDownloadingBookID == nil else {
                return
            }
            guard let syncStore, syncStore.isConfigured else {
                offlineEvictedAlertMessage = SyncStore.offlineEvictedBookMessage
                return
            }
            onDemandDownloadingBookID = book.id
            Task {
                defer { onDemandDownloadingBookID = nil }
                do {
                    try await syncStore.downloadEvictedBookOnDemand(book)
                    guard let refreshedBook = store.books.first(where: { $0.id == book.id }) else {
                        refreshSummary()
                        return
                    }
                    if let onOpenBook {
                        onOpenBook(refreshedBook)
                    } else {
                        store.markBookOpened(id: refreshedBook.id)
                        bookToOpen = store.books.first(where: { $0.id == refreshedBook.id }) ?? refreshedBook
                    }
                } catch {
                    offlineEvictedAlertMessage = SyncStore.offlineEvictedBookMessage
                }
            }
            return
        }

        if let onOpenBook {
            onOpenBook(book)
        } else {
            store.markBookOpened(id: book.id)
            bookToOpen = store.books.first(where: { $0.id == book.id }) ?? book
        }
    }

    @ViewBuilder
    private func readerDestination(for book: Book) -> some View {
        switch book.format {
        case .pdf:
            PDFReaderView(book: book, store: store)
        case .epub:
            EPUBReaderView(book: book, store: store)
        }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("scroll-top-anchor")

                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 12) {
                            Image(systemName: AppSection.statistiques.systemImage)
                                .font(.system(size: 28, weight: .regular))
                                .foregroundStyle(palette.accentText)
                                .accessibilityHidden(true)

                            Text("Aucune séance enregistrée")
                                .font(.system(.title3, design: .serif).weight(.medium))
                                .foregroundStyle(palette.textPrimary)

                            Text("Votre temps de lecture quotidien et vos séries apparaîtront ici, stockés uniquement sur votre appareil.")
                                .font(.body)
                                .foregroundStyle(palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.card, palette: palette)
                        .accessibilityElement(children: .combine)

                        localPrivacyFooter
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .padding(.bottom, tabBarScrollClearance)
                    .frame(maxWidth: horizontalSizeClass == .regular ? 960 : 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollIndicators(.hidden)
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
    }

    // MARK: - Populated Content

    private func populatedContent(
        summary: ReadingStatisticsSummary,
        activeBookIDs: Set<UUID>
    ) -> some View {
        let maxBookDuration = max(summary.perBookStats.first?.totalDurationSeconds ?? 1.0, 1.0)

        return ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("scroll-top-anchor")

                    VStack(alignment: .leading, spacing: 24) {
                        overviewSection(summary: summary)

                        if !summary.perBookStats.isEmpty {
                            perBookSection(
                                stats: summary.perBookStats,
                                maxDuration: maxBookDuration,
                                activeBookIDs: activeBookIDs
                            )
                        }

                        localPrivacyFooter
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, tabBarScrollClearance)
                    .frame(maxWidth: horizontalSizeClass == .regular ? 960 : 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollIndicators(.hidden)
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
    }

    private func overviewSection(summary: ReadingStatisticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vue d'ensemble")
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(palette.textSecondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            let columns: [GridItem] = horizontalSizeClass == .regular
                ? Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 4)
                : metricColumns

            LazyVGrid(columns: columns, spacing: 12) {
                metricCard(
                    title: "Aujourd'hui",
                    value: ReadingDurationFormatter.format(summary.todayDurationSeconds),
                    caption: "temps actif",
                    systemImage: "sun.max"
                )

                metricCard(
                    title: "Cette semaine",
                    value: ReadingDurationFormatter.format(summary.thisWeekDurationSeconds),
                    caption: "cumul hebdomadaire",
                    systemImage: "calendar"
                )

                metricCard(
                    title: "Total",
                    value: ReadingDurationFormatter.format(summary.totalDurationSeconds),
                    caption: summary.totalSessionCount == 1
                        ? "1 séance"
                        : "\(summary.totalSessionCount) séances",
                    systemImage: "book"
                )

                metricCard(
                    title: "Série en cours",
                    value: ReadingDurationFormatter.formatStreak(summary.currentStreakDays),
                    caption: streakCaption(for: summary),
                    systemImage: "flame"
                )
            }
        }
    }

    private func streakCaption(for summary: ReadingStatisticsSummary) -> String {
        if summary.longestStreakDays > summary.currentStreakDays {
            return "Record : \(ReadingDurationFormatter.formatStreak(summary.longestStreakDays))"
        }
        return "jours consécutifs"
    }

    private func metricCard(
        title: String,
        value: String,
        caption: String,
        systemImage: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.accentText)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Text(value)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(caption)
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
        .padding(16)
        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.card, palette: palette)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) : \(value), \(caption)")
    }

    // MARK: - Per Book Section

    private func perBookSection(
        stats: [BookReadingStatistic],
        maxDuration: TimeInterval,
        activeBookIDs: Set<UUID>
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Temps passé par livre")
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(palette.textSecondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                    let isExistingBook = activeBookIDs.contains(stat.bookID)
                    let ratio = min(max(stat.totalDurationSeconds / maxDuration, 0.04), 1.0)

                    if isExistingBook {
                        let isEvicted = store.isBookEvicted(stat.bookID)
                        let isDownloading = onDemandDownloadingBookID == stat.bookID
                        Button {
                            guard let matchingBook = store.books.first(where: { $0.id == stat.bookID }) else {
                                refreshSummary()
                                return
                            }
                            openBookFromStatistics(matchingBook)
                        } label: {
                            bookStatRow(
                                stat: stat,
                                ratio: ratio,
                                isInteractive: true,
                                isEvicted: isEvicted,
                                isDownloading: isDownloading
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(
                            isEvicted
                                ? "Télécharge puis ouvre ce livre dans le lecteur"
                                : "Ouvre ce livre dans le lecteur"
                        )
                    } else {
                        bookStatRow(
                            stat: stat,
                            ratio: ratio,
                            isInteractive: false,
                            isEvicted: false,
                            isDownloading: false
                        )
                    }

                    if index < stats.count - 1 {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                }
            }
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private func bookStatRow(
        stat: BookReadingStatistic,
        ratio: Double,
        isInteractive: Bool,
        isEvicted: Bool,
        isDownloading: Bool
    ) -> some View {
        let formattedDuration = ReadingDurationFormatter.format(stat.totalDurationSeconds)

        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    bookIdentityLabels(stat: stat)
                    Spacer(minLength: 8)
                    bookDurationCluster(
                        format: stat.format,
                        formattedDuration: formattedDuration,
                        isInteractive: isInteractive,
                        isEvicted: isEvicted,
                        isDownloading: isDownloading
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    bookIdentityLabels(stat: stat)
                    bookDurationCluster(
                        format: stat.format,
                        formattedDuration: formattedDuration,
                        isInteractive: isInteractive,
                        isEvicted: isEvicted,
                        isDownloading: isDownloading
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.glassSubtleBg)
                    .frame(height: 4)

                Capsule()
                    .fill(palette.accentFill)
                    .frame(height: 4)
                    .scaleEffect(x: CGFloat(ratio), y: 1, anchor: .leading)
            }
            .clipShape(Capsule())
            .frame(height: 4)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(bookRowAccessibilityLabel(stat: stat, duration: formattedDuration))
    }

    private func bookIdentityLabels(stat: BookReadingStatistic) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stat.title)
                .font(.system(.body, design: .serif).weight(.medium))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let author = stat.author, !author.isEmpty {
                Text(author)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func bookDurationCluster(
        format: BookFormat,
        formattedDuration: String,
        isInteractive: Bool,
        isEvicted: Bool,
        isDownloading: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Text(format.displayName)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accentText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(palette.accentTintBg)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(palette.glassActivePillBorder, lineWidth: 0.75)
                )

            Text(formattedDuration)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.textPrimary)
                .fixedSize()

            if isInteractive {
                if isDownloading {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(palette.accentText)
                } else if isEvicted {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentText)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.textSecondary.opacity(0.75))
                        .accessibilityHidden(true)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func bookRowAccessibilityLabel(
        stat: BookReadingStatistic,
        duration: String
    ) -> String {
        var parts = [stat.title]
        if let author = stat.author, !author.isEmpty {
            parts.append(author)
        }
        parts.append(stat.format.displayName)
        parts.append(duration)
        return parts.joined(separator: ", ")
    }

    // MARK: - Local Privacy Footer

    private var localPrivacyFooter: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .padding(.top, 2)
                .accessibilityHidden(true)

            Text("Toutes vos statistiques sont enregistrées uniquement dans le coffre chiffré de cet appareil.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}
