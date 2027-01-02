import SwiftUI

struct BookDetailsSheet: View {
    let book: Book
    let store: LibraryStore
    var readerTheme: ReadingTheme? = nil
    var onDidDelete: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var isDeleteDialogPresented: Bool = false

    init(
        book: Book,
        store: LibraryStore,
        readerTheme: ReadingTheme? = nil,
        onDidDelete: (() -> Void)? = nil
    ) {
        self.book = book
        self.store = store
        self.readerTheme = readerTheme
        self.onDidDelete = onDidDelete
    }

    private var liveBook: Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private var appPalette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    private var readerPalette: ReaderGlassPalette? {
        readerTheme.map { ReaderGlassPalette.forTheme($0) }
    }

    private var isDarkSurface: Bool {
        readerPalette?.isDark ?? appPalette.isDark
    }

    private var effectiveColorScheme: ColorScheme {
        readerPalette?.colorScheme ?? appPalette.mode.colorScheme
    }

    private var textPrimary: Color {
        readerPalette?.textPrimary ?? appPalette.textPrimary
    }

    private var textSecondary: Color {
        readerPalette?.textSecondary ?? appPalette.textSecondary
    }

    private var accentFill: Color {
        readerPalette?.accentFill ?? appPalette.accentFill
    }

    private var accentText: Color {
        readerPalette?.accentText ?? appPalette.accentText
    }

    private var destructiveColor: Color {
        readerPalette?.destructive ?? appPalette.destructive
    }

    private var destructiveTintBg: Color {
        readerPalette?.destructiveTintBg ?? appPalette.destructiveTintBg
    }

    private var favoriteStarColor: Color {
        isDarkSurface ? LiquidGlassPalette.dark.favoriteStar : LiquidGlassPalette.light.favoriteStar
    }

    private var favoriteStarStrokeColor: Color {
        isDarkSurface ? LiquidGlassPalette.dark.favoriteStarStroke : LiquidGlassPalette.light.favoriteStarStroke
    }

    private var hairlineColor: Color {
        readerPalette?.hairline ?? appPalette.hairline
    }

    private var grabberColor: Color {
        readerPalette?.grabber ?? appPalette.grabber
    }

    private var subtleBgColor: Color {
        readerPalette?.segmentedTrackBg ?? appPalette.glassSubtleBg
    }

    private var clampedProgress: Double {
        let fraction = liveBook.progressFraction
        guard fraction.isFinite else {
            return 0.0
        }
        return min(max(fraction, 0.0), 1.0)
    }

    private var progressPercentageText: String {
        "\(Int((clampedProgress * 100.0).rounded())) %"
    }

    private var condensedSummaryLine: String {
        let total = max(1, liveBook.pageCount)
        switch liveBook.format {
        case .epub:
            let unit = total == 1 ? "1 section" : "\(total) sections"
            return "EPUB · \(unit) · \(progressPercentageText)"
        case .pdf:
            let unit = total == 1 ? "1 page" : "\(total) pages"
            return "PDF · \(unit) · \(progressPercentageText)"
        }
    }

    private var advancementText: String {
        let total = max(1, liveBook.pageCount)
        switch liveBook.format {
        case .epub:
            let current = min(max(liveBook.currentChapterIndex + 1, 1), total)
            return "Section \(current) sur \(total)"
        case .pdf:
            let current = min(max(liveBook.currentPageIndex + 1, 1), total)
            return "Page \(current) sur \(total)"
        }
    }

    private var totalReadingDurationText: String {
        let totalSeconds = store.readingSessions
            .filter { $0.bookID == liveBook.id }
            .reduce(0.0) { partial, session in
                guard session.activeDurationSeconds.isFinite,
                      session.activeDurationSeconds > 0 else {
                    return partial
                }
                return partial + session.activeDurationSeconds
            }
        return ReadingDurationFormatter.format(totalSeconds)
    }

    private var bookmarksSummaryText: String {
        let count = store.bookmarks(for: liveBook.id).count
        switch count {
        case 0:
            return "Aucun"
        case 1:
            return "1 marque-page"
        default:
            return "\(count) marque-pages"
        }
    }

    private var dateRowLabel: String {
        liveBook.lastOpenedAt != nil ? "Dernière lecture" : "Ajouté le"
    }

    private var formattedDateText: String {
        let referenceDate = liveBook.lastOpenedAt ?? liveBook.addedAt
        return referenceDate.formatted(
            Date.FormatStyle(date: .abbreviated, time: .none)
                .locale(Locale(identifier: "fr_FR"))
        )
    }

    private var assignedShelvesText: String? {
        let names = store.shelves
            .filter { liveBook.shelfIDs.contains($0.id) }
            .map(\.name)
        guard !names.isEmpty else {
            return nil
        }
        return names.joined(separator: ", ")
    }

    var body: some View {
        ZStack {
            drawerBackground

            VStack(spacing: 0) {
                drawerHeader

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        heroRow

                        progressBar

                        metadataList

                        deleteButton
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
            }
        }
        .presentationDetents([.fraction(0.76), .large])
        .presentationCornerRadius(LiquidGlassRadii.detailsDrawer)
        .presentationDragIndicator(.hidden)
        .presentationBackground(.clear)
        .preferredColorScheme(effectiveColorScheme)
        .tint(accentFill)
        .optionalEyeProtectionOverlay(eyeProtection, isDarkSurface: isDarkSurface)
        .confirmationDialog(
            syncStore?.isConfigured == true
                ? "Que souhaitez-vous supprimer ?"
                : "Supprimer définitivement ce livre ?",
            isPresented: $isDeleteDialogPresented,
            titleVisibility: .visible
        ) {
            if let syncStore, syncStore.isConfigured {
                Button("Supprimer partout", role: .destructive) {
                    let targetID = liveBook.id
                    onDidDelete?()
                    syncStore.deleteBookEverywhere(id: targetID)
                    dismiss()
                }
                if syncStore.canEvictBookLocally(liveBook.id) {
                    Button("Libérer l'espace sur cet appareil") {
                        let targetID = liveBook.id
                        if readerTheme != nil {
                            onDidDelete?()
                        }
                        syncStore.evictBookLocally(id: targetID)
                        dismiss()
                    }
                }
            } else {
                Button("Supprimer définitivement", role: .destructive) {
                    let targetID = liveBook.id
                    onDidDelete?()
                    store.deleteBook(id: targetID)
                    dismiss()
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            if let syncStore, syncStore.isConfigured {
                if syncStore.canEvictBookLocally(liveBook.id) {
                    Text("« Supprimer partout » efface « \(liveBook.title) » sur tous vos appareils tout en conservant votre historique de lecture. « Libérer l'espace sur cet appareil » supprime uniquement le fichier local.")
                } else if store.isBookEvicted(liveBook.id) {
                    Text("« \(liveBook.title) » sera supprimé de tous vos appareils. Votre historique de temps de lecture restera conservé.")
                } else {
                    Text("« \(liveBook.title) » n'est pas encore synchronisé sur votre serveur. « Supprimer partout » l'effacera tout en conservant votre historique de lecture.")
                }
            } else {
                Text("« \(liveBook.title) », sa couverture, ses marque-pages et ses séances de lecture seront définitivement effacés de cet appareil.")
            }
        }
    }

    @ViewBuilder
    private var drawerBackground: some View {
        if let readerPalette {
            if isReducedGlass {
                readerPalette.reducedTransparencyBg
                    .ignoresSafeArea()
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    readerPalette.cardTint
                }
                .ignoresSafeArea()
            }
        } else {
            if isReducedGlass {
                appPalette.reducedTransparencyCardBg
                    .ignoresSafeArea()
            } else {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    appPalette.glassTint
                }
                .ignoresSafeArea()
            }
        }
    }

    private var drawerHeader: some View {
        VStack(spacing: 12) {
            Capsule()
                .fill(grabberColor)
                .frame(width: 38, height: 5)
                .padding(.top, 10)
                .accessibilityHidden(true)

            HStack(spacing: 12) {
                Text("DÉTAILS DU LIVRE")
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(textSecondary)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(textSecondary)
                        .frame(width: 32, height: 32)
                        .background(
                            Circle()
                                .fill(subtleBgColor)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(hairlineColor, lineWidth: 0.75)
                        )
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer")
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
        }
    }

    private var heroRow: some View {
        HStack(alignment: .top, spacing: 16) {
            BookCoverView(
                book: liveBook,
                store: store,
                isCompact: true,
                showBadges: false
            )
            .frame(width: 74, height: 111)

            VStack(alignment: .leading, spacing: 6) {
                Text(liveBook.title)
                    .font(.system(.title3, design: .serif).weight(.semibold))
                    .foregroundStyle(textPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                if let author = liveBook.author, !author.isEmpty {
                    Text(author)
                        .font(.subheadline)
                        .foregroundStyle(textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Text(condensedSummaryLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(textSecondary)
                    .lineLimit(2)

                Button {
                    store.toggleFavorite(id: liveBook.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: liveBook.isFavorite ? "star.fill" : "star")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(liveBook.isFavorite ? favoriteStarColor : textSecondary)
                            .shadow(
                                color: liveBook.isFavorite
                                    ? favoriteStarStrokeColor.opacity(0.35)
                                    : .clear,
                                radius: 1,
                                x: 0,
                                y: 0.5
                            )

                        Text(liveBook.isFavorite ? "Favori" : "Ajouter aux favoris")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(liveBook.isFavorite ? textPrimary : textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(subtleBgColor)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(hairlineColor, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityLabel(
                    liveBook.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            let fillWidth = max(
                clampedProgress > 0 ? 6 : 0,
                proxy.size.width * CGFloat(clampedProgress)
            )
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(subtleBgColor)
                    .frame(height: 4)

                Capsule()
                    .fill(accentFill)
                    .frame(width: min(proxy.size.width, fillWidth), height: 4)
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private var metadataList: some View {
        VStack(spacing: 0) {
            metadataRow(title: "Avancement", value: advancementText, showsTopDivider: true)
            metadataRow(title: "Temps de lecture", value: totalReadingDurationText, showsTopDivider: true)
            metadataRow(title: "Marque-pages", value: bookmarksSummaryText, showsTopDivider: true)
            metadataRow(title: dateRowLabel, value: formattedDateText, showsTopDivider: true)

            if let shelvesText = assignedShelvesText {
                metadataRow(title: "Étagères", value: shelvesText, showsTopDivider: true)
            }

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)
        }
    }

    private func metadataRow(
        title: String,
        value: String,
        showsTopDivider: Bool
    ) -> some View {
        VStack(spacing: 0) {
            if showsTopDivider {
                Rectangle()
                    .fill(hairlineColor)
                    .frame(height: 0.5)
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(textSecondary)

                Spacer(minLength: 12)

                Text(value)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(textPrimary)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 13)
            .accessibilityElement(children: .combine)
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            isDeleteDialogPresented = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.subheadline.weight(.semibold))
                Text("Supprimer le livre")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(destructiveColor)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 48)
            .background(
                Capsule()
                    .fill(destructiveTintBg)
            )
            .overlay(
                Capsule()
                    .strokeBorder(destructiveColor.opacity(0.28), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Supprimer le livre")
    }
}
