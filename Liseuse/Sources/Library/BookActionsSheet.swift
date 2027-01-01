import SwiftUI

enum BookActionsPresentationMode: Equatable, Sendable {
    case library
    case reader
}

extension View {
    @ViewBuilder
    func optionalEyeProtectionOverlay(
        _ controller: EyeProtectionController?,
        isDarkSurface: Bool = false
    ) -> some View {
        if let controller {
            self.eyeProtectionOverlay(controller, isDarkSurface: isDarkSurface)
        } else {
            self
        }
    }

    func bookActionsHost(
        presentedBook: Binding<Book?>,
        store: LibraryStore,
        mode: BookActionsPresentationMode,
        readerTheme: ReadingTheme? = nil,
        onOpenBook: ((Book) -> Void)? = nil,
        onOpenShelvesManager: (() -> Void)? = nil,
        onDidRename: ((Book) -> Void)? = nil,
        onDidDelete: (() -> Void)? = nil
    ) -> some View {
        modifier(
            BookActionsHostModifier(
                presentedBook: presentedBook,
                store: store,
                mode: mode,
                readerTheme: readerTheme,
                onOpenBook: onOpenBook,
                onOpenShelvesManager: onOpenShelvesManager,
                onDidRename: onDidRename,
                onDidDelete: onDidDelete
            )
        )
    }
}

private enum BookActionFollowUp {
    case open(Book)
    case details(Book)
    case rename(Book)
    case move(Book)
    case delete(Book)
}

private struct BookActionsHostModifier: ViewModifier {
    @Binding var presentedBook: Book?
    let store: LibraryStore
    let mode: BookActionsPresentationMode
    let readerTheme: ReadingTheme?
    let onOpenBook: ((Book) -> Void)?
    let onOpenShelvesManager: (() -> Void)?
    let onDidRename: ((Book) -> Void)?
    let onDidDelete: (() -> Void)?

    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @State private var pendingFollowUp: BookActionFollowUp? = nil
    @State private var bookForDetails: Book? = nil
    @State private var bookForRename: Book? = nil
    @State private var bookForMove: Book? = nil
    @State private var shouldOpenShelvesAfterMoveDismiss: Bool = false
    @State private var bookForDeleteConfirmation: Book? = nil

    private var isDeleteDialogPresented: Binding<Bool> {
        Binding(
            get: { bookForDeleteConfirmation != nil },
            set: { isPresented in
                if !isPresented {
                    bookForDeleteConfirmation = nil
                }
            }
        )
    }

    private func liveBook(for book: Book) -> Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentedBook, onDismiss: handleActionMenuDismissed) { book in
                BookActionsMenuSheet(
                    book: book,
                    store: store,
                    mode: mode,
                    readerTheme: readerTheme,
                    showsOpenAction: mode == .library && onOpenBook != nil,
                    onSelectOpen: { current in
                        pendingFollowUp = .open(current)
                        presentedBook = nil
                    },
                    onSelectDetails: { current in
                        pendingFollowUp = .details(current)
                        presentedBook = nil
                    },
                    onSelectRename: { current in
                        pendingFollowUp = .rename(current)
                        presentedBook = nil
                    },
                    onSelectMove: { current in
                        pendingFollowUp = .move(current)
                        presentedBook = nil
                    },
                    onSelectDelete: { current in
                        pendingFollowUp = .delete(current)
                        presentedBook = nil
                    },
                    onDismiss: {
                        presentedBook = nil
                    }
                )
            }
            .sheet(item: $bookForDetails) { book in
                BookDetailsSheet(
                    book: liveBook(for: book),
                    store: store,
                    readerTheme: readerTheme,
                    onDidDelete: onDidDelete
                )
            }
            .sheet(item: $bookForRename) { book in
                BookEditSheet(
                    book: liveBook(for: book),
                    store: store,
                    readerTheme: readerTheme,
                    onDidRename: onDidRename
                )
            }
            .sheet(item: $bookForMove, onDismiss: handleMoveSheetDismissed) { book in
                SingleBookMoveShelvesSheet(
                    book: liveBook(for: book),
                    store: store,
                    readerTheme: readerTheme,
                    canCreateShelfShortcut: mode == .library && onOpenShelvesManager != nil,
                    onRequestCreateShelf: {
                        shouldOpenShelvesAfterMoveDismiss = true
                        bookForMove = nil
                    }
                )
            }
            .confirmationDialog(
                syncStore?.isConfigured == true
                    ? "Que souhaitez-vous supprimer ?"
                    : "Supprimer définitivement ce livre ?",
                isPresented: isDeleteDialogPresented,
                titleVisibility: .visible,
                presenting: bookForDeleteConfirmation
            ) { book in
                if let syncStore, syncStore.isConfigured {
                    Button("Supprimer partout", role: .destructive) {
                        let targetID = book.id
                        bookForDeleteConfirmation = nil
                        onDidDelete?()
                        syncStore.deleteBookEverywhere(id: targetID)
                    }
                    if syncStore.canEvictBookLocally(book.id) {
                        Button("Libérer l'espace sur cet appareil") {
                            let targetID = book.id
                            bookForDeleteConfirmation = nil
                            if mode == .reader {
                                onDidDelete?()
                            }
                            syncStore.evictBookLocally(id: targetID)
                        }
                    }
                } else {
                    Button("Supprimer définitivement", role: .destructive) {
                        let targetID = book.id
                        bookForDeleteConfirmation = nil
                        onDidDelete?()
                        store.deleteBook(id: targetID)
                    }
                }
                Button("Annuler", role: .cancel) {
                    bookForDeleteConfirmation = nil
                }
            } message: { book in
                if let syncStore, syncStore.isConfigured {
                    if syncStore.canEvictBookLocally(book.id) {
                        Text("« Supprimer partout » efface « \(book.title) » sur tous vos appareils tout en conservant votre historique de lecture. « Libérer l'espace sur cet appareil » supprime uniquement le fichier local.")
                    } else if store.isBookEvicted(book.id) {
                        Text("« \(book.title) » sera supprimé de tous vos appareils. Votre historique de temps de lecture restera conservé.")
                    } else {
                        Text("« \(book.title) » n'est pas encore synchronisé sur votre serveur. « Supprimer partout » l'effacera tout en conservant votre historique de lecture.")
                    }
                } else {
                    Text("« \(book.title) », sa couverture, ses marque-pages et ses séances de lecture seront définitivement effacés de cet appareil.")
                }
            }
    }

    private func handleActionMenuDismissed() {
        guard let followUp = pendingFollowUp else {
            return
        }
        pendingFollowUp = nil

        switch followUp {
        case .open(let book):
            onOpenBook?(liveBook(for: book))
        case .details(let book):
            bookForDetails = liveBook(for: book)
        case .rename(let book):
            bookForRename = liveBook(for: book)
        case .move(let book):
            bookForMove = liveBook(for: book)
        case .delete(let book):
            bookForDeleteConfirmation = liveBook(for: book)
        }
    }

    private func handleMoveSheetDismissed() {
        guard shouldOpenShelvesAfterMoveDismiss else {
            return
        }
        shouldOpenShelvesAfterMoveDismiss = false
        onOpenShelvesManager?()
    }
}

private struct BookActionsMenuSheet: View {
    let book: Book
    let store: LibraryStore
    let mode: BookActionsPresentationMode
    let readerTheme: ReadingTheme?
    let showsOpenAction: Bool
    let onSelectOpen: (Book) -> Void
    let onSelectDetails: (Book) -> Void
    let onSelectRename: (Book) -> Void
    let onSelectMove: (Book) -> Void
    let onSelectDelete: (Book) -> Void
    let onDismiss: () -> Void

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?

    @State private var measuredHeight: CGFloat

    init(
        book: Book,
        store: LibraryStore,
        mode: BookActionsPresentationMode,
        readerTheme: ReadingTheme?,
        showsOpenAction: Bool,
        onSelectOpen: @escaping (Book) -> Void,
        onSelectDetails: @escaping (Book) -> Void,
        onSelectRename: @escaping (Book) -> Void,
        onSelectMove: @escaping (Book) -> Void,
        onSelectDelete: @escaping (Book) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.book = book
        self.store = store
        self.mode = mode
        self.readerTheme = readerTheme
        self.showsOpenAction = showsOpenAction
        self.onSelectOpen = onSelectOpen
        self.onSelectDetails = onSelectDetails
        self.onSelectRename = onSelectRename
        self.onSelectMove = onSelectMove
        self.onSelectDelete = onSelectDelete
        self.onDismiss = onDismiss
        _measuredHeight = State(initialValue: showsOpenAction ? 530 : 482)
    }

    private var liveBook: Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private var appPalette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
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

    private var accentText: Color {
        readerPalette?.accentText ?? appPalette.accentText
    }

    private var accentButtonBg: Color {
        readerPalette?.accentButtonBg ?? appPalette.accentButtonBg
    }

    private var accentButtonText: Color {
        readerPalette?.accentButtonText ?? appPalette.accentButtonText
    }

    private var destructiveColor: Color {
        readerPalette?.destructive ?? appPalette.destructive
    }

    private var favoriteStarColor: Color {
        isDarkSurface ? LiquidGlassPalette.dark.favoriteStar : LiquidGlassPalette.light.favoriteStar
    }

    private var hairlineColor: Color {
        readerPalette?.hairline ?? appPalette.hairline
    }

    private var subtleBgColor: Color {
        readerPalette?.segmentedTrackBg ?? appPalette.glassSubtleBg
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss()
                }

            ViewThatFits(in: .vertical) {
                measuredMenuStack
                ScrollView(showsIndicators: false) {
                    measuredMenuStack
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .presentationDetents([.height(max(360, min(measuredHeight, 680))), .large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(.clear)
        .preferredColorScheme(effectiveColorScheme)
    }

    private var measuredMenuStack: some View {
        menuStack
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                if newHeight > 120 {
                    measuredHeight = newHeight
                }
            }
    }

    private var menuStack: some View {
        let current = liveBook

        return LiquidGlassContainer(spacing: 10) {
            VStack(spacing: 10) {
                actionCard(for: current)
                cancelButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private func actionCard(for current: Book) -> some View {
        let content = VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(current.title)
                    .font(.system(.subheadline, design: .serif).weight(.semibold))
                    .foregroundStyle(textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let author = current.author, !author.isEmpty {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            if showsOpenAction {
                menuDivider
                actionRow(
                    title: "Ouvrir",
                    systemImage: "book",
                    titleColor: textPrimary,
                    iconColor: textPrimary
                ) {
                    onSelectOpen(current)
                }
            }

            menuDivider
            actionRow(
                title: "Détails du livre",
                systemImage: "info.circle",
                titleColor: accentText,
                iconColor: accentText
            ) {
                onSelectDetails(current)
            }

            menuDivider
            actionRow(
                title: "Renommer",
                systemImage: "pencil",
                titleColor: textPrimary,
                iconColor: textPrimary
            ) {
                onSelectRename(current)
            }

            menuDivider
            actionRow(
                title: "Déplacer",
                systemImage: "folder",
                titleColor: textPrimary,
                iconColor: textPrimary
            ) {
                onSelectMove(current)
            }

            menuDivider
            actionRow(
                title: current.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris",
                systemImage: current.isFavorite ? "star.slash" : "star",
                titleColor: textPrimary,
                iconColor: current.isFavorite ? favoriteStarColor : textPrimary
            ) {
                store.toggleFavorite(id: current.id)
                onDismiss()
            }

            menuDivider
            statusSelectorBlock(for: current)

            menuDivider
            actionRow(
                title: "Supprimer définitivement",
                systemImage: "trash",
                titleColor: destructiveColor,
                iconColor: destructiveColor
            ) {
                onSelectDelete(current)
            }
        }

        styledSurface(content)
    }

    private func statusSelectorBlock(for current: Book) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("STATUT DE LECTURE")
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(textSecondary)

            HStack(spacing: 6) {
                ForEach(ReadingStatus.allCases) { readingStatus in
                    let isSelected = current.status == readingStatus
                    Button {
                        store.setStatus(readingStatus, for: current.id)
                        onDismiss()
                    } label: {
                        Text(readingStatus.displayName)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? accentButtonText : textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 36)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                    .fill(isSelected ? accentButtonBg : subtleBgColor)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.clear : hairlineColor,
                                        lineWidth: 0.75
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Statut \(readingStatus.displayName)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(subtleBgColor.opacity(0.6))
    }

    private var cancelButton: some View {
        let buttonContent = Button {
            onDismiss()
        } label: {
            Text("Annuler")
                .font(.body.weight(.semibold))
                .foregroundStyle(accentText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        return styledSurface(buttonContent)
    }

    @ViewBuilder
    private func styledSurface<V: View>(_ view: V) -> some View {
        Group {
            if let readerPalette {
                view.readerGlassSurface(
                    .sheet,
                    cornerRadius: LiquidGlassRadii.actionSheet,
                    palette: readerPalette
                )
            } else {
                view.liquidGlassSurface(
                    .elevated,
                    cornerRadius: LiquidGlassRadii.actionSheet,
                    palette: appPalette
                )
            }
        }
        .overlay {
            if let eyeProtection {
                EyeProtectionOverlayView(
                    controller: eyeProtection,
                    isDarkSurface: isDarkSurface
                )
                .clipShape(RoundedRectangle(cornerRadius: LiquidGlassRadii.actionSheet, style: .continuous))
            }
        }
    }

    private var menuDivider: some View {
        Rectangle()
            .fill(hairlineColor)
            .frame(height: 0.5)
    }

    private func actionRow(
        title: String,
        systemImage: String,
        titleColor: Color,
        iconColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(titleColor)

                Spacer(minLength: 8)

                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(iconColor)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SingleBookMoveShelvesSheet: View {
    let book: Book
    let store: LibraryStore
    let readerTheme: ReadingTheme?
    let canCreateShelfShortcut: Bool
    let onRequestCreateShelf: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    @State private var selectedShelfIDs: Set<UUID>

    init(
        book: Book,
        store: LibraryStore,
        readerTheme: ReadingTheme?,
        canCreateShelfShortcut: Bool,
        onRequestCreateShelf: @escaping () -> Void
    ) {
        self.book = book
        self.store = store
        self.readerTheme = readerTheme
        self.canCreateShelfShortcut = canCreateShelfShortcut
        self.onRequestCreateShelf = onRequestCreateShelf
        _selectedShelfIDs = State(initialValue: Set(book.shelfIDs))
    }

    private var appPalette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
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

    private var accentButtonBg: Color {
        readerPalette?.accentButtonBg ?? appPalette.accentButtonBg
    }

    private var accentButtonText: Color {
        readerPalette?.accentButtonText ?? appPalette.accentButtonText
    }

    private var accentText: Color {
        readerPalette?.accentText ?? appPalette.accentText
    }

    private var hairlineColor: Color {
        readerPalette?.hairline ?? appPalette.hairline
    }

    var body: some View {
        NavigationStack {
            ZStack {
                sheetBackground

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(book.title)
                            .font(.system(.subheadline, design: .serif).weight(.medium))
                            .foregroundStyle(textSecondary)
                            .lineLimit(2)
                            .padding(.horizontal, 6)

                        if store.shelves.isEmpty {
                            emptyShelvesCard
                        } else {
                            shelvesListCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Déplacer")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(
                BookMoveSheetScrollHeaderModifier(
                    readerTheme: readerTheme,
                    appPalette: appPalette,
                    isReducedGlass: isReducedGlass
                )
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        dismiss()
                    }
                    .foregroundStyle(textSecondary)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Appliquer") {
                        applySelection()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(store.shelves.isEmpty ? textSecondary.opacity(0.5) : accentText)
                    .disabled(store.shelves.isEmpty)
                }
            }
        }
        .tint(accentFill)
        .preferredColorScheme(effectiveColorScheme)
        .optionalEyeProtectionOverlay(eyeProtection, isDarkSurface: isDarkSurface)
    }

    @ViewBuilder
    private var sheetBackground: some View {
        if let readerTheme {
            readerTheme.backgroundColor
                .ignoresSafeArea()
        } else {
            LiquidGlassCanvasBackground(palette: appPalette)
        }
    }

    @ViewBuilder
    private var emptyShelvesCard: some View {
        let cardContent = VStack(alignment: .leading, spacing: 12) {
            Text("Aucune étagère")
                .font(.system(.headline, design: .serif).weight(.medium))
                .foregroundStyle(textPrimary)

            Text("Créez une étagère pour classer vos livres.")
                .font(.subheadline)
                .foregroundStyle(textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if canCreateShelfShortcut {
                Button {
                    onRequestCreateShelf()
                } label: {
                    Label("Créer une étagère", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accentButtonText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            Capsule()
                                .fill(accentButtonBg)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)

        styledCard(cardContent)
    }

    @ViewBuilder
    private var shelvesListCard: some View {
        let cardContent = VStack(spacing: 0) {
            ForEach(Array(store.shelves.enumerated()), id: \.element.id) { index, shelf in
                let isSelected = selectedShelfIDs.contains(shelf.id)

                if index > 0 {
                    Rectangle()
                        .fill(hairlineColor)
                        .frame(height: 0.5)
                        .padding(.leading, 50)
                }

                Button {
                    toggleShelf(shelf.id)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(isSelected ? accentButtonBg : Color.clear)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            isSelected ? Color.clear : textSecondary.opacity(0.45),
                                            lineWidth: 1.5
                                        )
                                )

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(accentButtonText)
                            }
                        }

                        Text(shelf.name)
                            .font(.body)
                            .foregroundStyle(textPrimary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shelf.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }

        styledCard(cardContent)
    }

    @ViewBuilder
    private func styledCard<V: View>(_ content: V) -> some View {
        if let readerPalette {
            content.readerGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.sectionCard,
                palette: readerPalette
            )
        } else {
            content.liquidGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.sectionCard,
                palette: appPalette
            )
        }
    }

    private func toggleShelf(_ shelfID: UUID) {
        if selectedShelfIDs.contains(shelfID) {
            selectedShelfIDs.remove(shelfID)
        } else {
            selectedShelfIDs.insert(shelfID)
        }
    }

    private func applySelection() {
        let orderedIDs = store.shelves
            .map(\.id)
            .filter { selectedShelfIDs.contains($0) }
        store.setShelves(orderedIDs, forBook: book.id)
        dismiss()
    }
}

private struct BookMoveSheetScrollHeaderModifier: ViewModifier {
    let readerTheme: ReadingTheme?
    let appPalette: LiquidGlassPalette
    let isReducedGlass: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let readerTheme {
            content.readerSheetScrollHeader(
                opaqueColor: readerTheme.backgroundColor,
                isReducedGlass: isReducedGlass
            )
        } else {
            content.liquidGlassScrollHeader(palette: appPalette)
        }
    }
}
