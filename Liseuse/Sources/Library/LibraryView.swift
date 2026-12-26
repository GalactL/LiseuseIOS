import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var store: LibraryStore

    @State private var isImporterPresented: Bool = false
    @State private var isShelvesSheetPresented: Bool = false
    @State private var isResetVaultDialogPresented: Bool = false
    @State private var bookToEdit: Book? = nil
    @State private var bookToDelete: Book? = nil
    @State private var activeZoomSourceID: String? = nil

    @Namespace private var readerZoomNamespace

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 145, maximum: 190), spacing: 16, alignment: .top)
    ]

    init(store: LibraryStore) {
        self._store = Bindable(wrappedValue: store)
    }

    private var isDuplicateAlertPresented: Binding<Bool> {
        Binding(
            get: { store.pendingDuplicate != nil },
            set: { isPresented in
                if !isPresented {
                    store.cancelPendingDuplicate()
                }
            }
        )
    }

    private var isErrorAlertPresented: Binding<Bool> {
        Binding(
            get: {
                store.errorMessage != nil
                    && !store.isKeyMismatch
                    && !isShelvesSheetPresented
                    && bookToEdit == nil
                    && store.selectedBookToOpen == nil
            },
            set: { isPresented in
                if !isPresented {
                    store.errorMessage = nil
                }
            }
        )
    }

    private var isDeleteBookDialogPresented: Binding<Bool> {
        Binding(
            get: { bookToDelete != nil },
            set: { isPresented in
                if !isPresented {
                    bookToDelete = nil
                }
            }
        )
    }

    private var pdfBookToOpenBinding: Binding<Book?> {
        Binding(
            get: {
                guard let book = store.selectedBookToOpen, book.format == .pdf else {
                    return nil
                }
                return book
            },
            set: { newValue in
                if newValue == nil, store.selectedBookToOpen?.format == .pdf {
                    store.selectedBookToOpen = nil
                    activeZoomSourceID = nil
                }
            }
        )
    }

    private var epubBookToOpenBinding: Binding<Book?> {
        Binding(
            get: {
                guard let book = store.selectedBookToOpen, book.format == .epub else {
                    return nil
                }
                return book
            },
            set: { newValue in
                if newValue == nil, store.selectedBookToOpen?.format == .epub {
                    store.selectedBookToOpen = nil
                    activeZoomSourceID = nil
                }
            }
        )
    }

    var body: some View {
        ZStack {
            EditorialPalette.papier
                .ignoresSafeArea()

            if store.isKeyMismatch {
                keyMismatchRecoveryView
            } else if store.books.isEmpty {
                emptyLibraryView
            } else {
                populatedLibraryView
            }
        }
        .navigationTitle(AppSection.bibliotheque.title)
        .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    isShelvesSheetPresented = true
                } label: {
                    Image(systemName: "folder")
                }
                .disabled(store.isKeyMismatch)
                .accessibilityLabel("Gérer les étagères")
                .accessibilityHint("Créer, renommer ou supprimer vos étagères")

                Button {
                    toggleDisplayMode()
                } label: {
                    Image(
                        systemName: store.displayMode == .grid
                            ? "list.bullet"
                            : "square.grid.2x2"
                    )
                }
                .disabled(store.isKeyMismatch)
                .accessibilityLabel("Changer l'affichage")
                .accessibilityValue(store.displayMode == .grid ? "Grille" : "Liste")
                .accessibilityHint(
                    store.displayMode == .grid
                        ? "Passer en affichage liste"
                        : "Passer en affichage grille"
                )

                Button {
                    isImporterPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(store.isKeyMismatch)
                .accessibilityLabel("Importer un livre")
                .accessibilityHint("Choisir un livre EPUB sans DRM ou un document PDF")
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: LibraryStore.supportedImportTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    store.importFile(at: url)
                }
            case .failure:
                store.errorMessage = VaultError.ioFailure.localizedDescription
            }
        }
        .sheet(isPresented: $isShelvesSheetPresented) {
            ShelvesManagementSheet(store: store)
        }
        .sheet(item: $bookToEdit) { book in
            BookEditSheet(book: liveBook(for: book), store: store)
        }
        .fullScreenCover(item: pdfBookToOpenBinding) { pdfBook in
            PDFReaderView(book: pdfBook, store: store)
                .navigationTransition(
                    .zoom(
                        sourceID: activeZoomSourceID ?? defaultTransitionID(for: pdfBook),
                        in: readerZoomNamespace
                    )
                )
        }
        .sheet(item: epubBookToOpenBinding) { epubBook in
            BookDetailPlaceholderSheet(book: epubBook, store: store)
        }
        .alert(
            "Livre déjà présent",
            isPresented: isDuplicateAlertPresented,
            presenting: store.pendingDuplicate
        ) { duplicate in
            Button("Ouvrir le livre existant") {
                store.cancelPendingDuplicate()
                openBook(duplicate.existingBook, sourceID: defaultTransitionID(for: duplicate.existingBook))
            }
            Button("Importer une copie") {
                store.cancelPendingDuplicate()
                _ = store.importData(
                    duplicate.rawData,
                    fileExtension: duplicate.fileExtension,
                    suggestedTitle: duplicate.suggestedTitle,
                    allowDuplicate: true
                )
            }
            Button("Annuler", role: .cancel) {
                store.cancelPendingDuplicate()
            }
        } message: { duplicate in
            Text("« \(duplicate.existingBook.title) » est déjà dans votre bibliothèque.")
        }
        .alert("Action impossible", isPresented: isErrorAlertPresented) {
            Button("OK", role: .cancel) {
                store.errorMessage = nil
            }
        } message: {
            Text(store.errorMessage ?? VaultError.ioFailure.localizedDescription)
        }
        .confirmationDialog(
            "Supprimer définitivement ce livre ?",
            isPresented: isDeleteBookDialogPresented,
            titleVisibility: .visible,
            presenting: bookToDelete
        ) { book in
            Button("Supprimer définitivement", role: .destructive) {
                store.deleteBook(id: book.id)
                bookToDelete = nil
            }
            Button("Annuler", role: .cancel) {
                bookToDelete = nil
            }
        } message: { book in
            Text("« \(book.title) », sa couverture, ses marque-pages et ses séances de lecture seront définitivement effacés de cet appareil.")
        }
        .confirmationDialog(
            "Réinitialiser le coffre-fort ?",
            isPresented: $isResetVaultDialogPresented,
            titleVisibility: .visible
        ) {
            Button("Réinitialiser le coffre-fort", role: .destructive) {
                store.resetVault()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les livres chiffrés devenus illisibles sur cet appareil seront supprimés afin de créer un nouveau coffre-fort sain.")
        }
    }

    // MARK: - Key Mismatch Recovery

    private var keyMismatchRecoveryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "key.slash")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(EditorialPalette.encre)
                    .accessibilityHidden(true)

                Text("Clé du coffre-fort introuvable")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)

                Text(store.errorMessage ?? VaultError.keyMismatch.localizedDescription)
                    .font(.body)
                    .foregroundStyle(EditorialPalette.pierre)
                    .fixedSize(horizontal: false, vertical: true)

                Button(role: .destructive) {
                    isResetVaultDialogPresented = true
                } label: {
                    Text("Réinitialiser le coffre-fort")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .accessibilityHint("Efface le coffre-fort illisible et génère une nouvelle clé de chiffrement")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(EditorialPalette.surfaceElevee)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(EditorialPalette.bordure, lineWidth: 1)
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Empty Library

    private var emptyLibraryView: some View {
        ContentUnavailableView {
            Label {
                Text("Votre bibliothèque est vide")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)
            } icon: {
                Image(systemName: "books.vertical")
                    .foregroundStyle(EditorialPalette.encre)
            }
        } description: {
            Text("Importez un livre EPUB (sans DRM) ou un PDF depuis Fichiers ou une autre application pour commencer.")
                .font(.body)
                .foregroundStyle(EditorialPalette.pierre)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button {
                isImporterPresented = true
            } label: {
                Text("Importer un livre")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditorialPalette.papier)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(
                        Capsule()
                            .fill(EditorialPalette.encre)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityHint("Ouvre le sélecteur de fichiers pour importer un EPUB ou un PDF")
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Populated Library

    private var populatedLibraryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if store.selectedFilter == .all,
                   store.selectedShelfID == nil,
                   let recentBook = store.continueReadingBook {
                    continueReadingCard(for: recentBook)
                        .padding(.horizontal, 20)
                }

                filterStrip

                if store.filteredBooks.isEmpty {
                    emptyFilteredView
                        .padding(.horizontal, 20)
                        .padding(.top, 24)
                } else {
                    switch store.displayMode {
                    case .grid:
                        booksGridView
                            .padding(.horizontal, 20)
                    case .list:
                        booksListView
                            .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.vertical, 16)
        }
    }

    private func continueReadingCard(for book: Book) -> some View {
        let transitionID = continueReadingTransitionID(for: book)

        return Button {
            openBook(book, sourceID: transitionID)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                BookCoverView(
                    book: book,
                    thumbnailData: store.thumbnailData(for: book.id),
                    isCompact: true,
                    showBadges: false
                )
                .frame(width: 56, height: 84)
                .matchedTransitionSource(id: transitionID, in: readerZoomNamespace)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Reprendre la lecture")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(EditorialPalette.pierre)
                        .textCase(.uppercase)

                    Text(book.title)
                        .font(.system(.headline, design: .serif).weight(.medium))
                        .foregroundStyle(EditorialPalette.encre)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.subheadline)
                            .foregroundStyle(EditorialPalette.pierre)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text(book.format.displayName)
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(EditorialPalette.encre)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(EditorialPalette.sepia)
                            )

                        Text(book.status.displayName)
                            .font(.caption)
                            .foregroundStyle(EditorialPalette.pierre)

                        Spacer(minLength: 4)

                        Text(progressPercentageText(for: book))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(EditorialPalette.pierre)
                    }

                    ProgressView(value: clampedProgress(for: book))
                        .tint(EditorialPalette.encre)
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(EditorialPalette.surfaceElevee)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(EditorialPalette.bordure, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(continueReadingAccessibilityLabel(for: book))
        .accessibilityHint("Ouvrir le livre")
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryStatusFilter.allCases) { filter in
                    let isSelected = store.selectedFilter == filter
                    filterChip(title: filter.title, isSelected: isSelected) {
                        store.selectedFilter = filter
                    }
                }

                if !store.shelves.isEmpty {
                    Rectangle()
                        .fill(EditorialPalette.bordure)
                        .frame(width: 1, height: 22)
                        .padding(.horizontal, 4)
                        .accessibilityHidden(true)

                    ForEach(store.shelves) { shelf in
                        let isSelected = store.selectedShelfID == shelf.id
                        filterChip(title: shelf.name, isSelected: isSelected) {
                            if isSelected {
                                store.selectedShelfID = nil
                            } else {
                                store.selectedShelfID = shelf.id
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private func filterChip(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? EditorialPalette.papier : EditorialPalette.encre)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(isSelected ? EditorialPalette.encre : EditorialPalette.surfaceElevee)
                )
                .overlay(
                    Capsule()
                        .stroke(
                            isSelected ? EditorialPalette.encre : EditorialPalette.bordure,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var emptyFilteredView: some View {
        ContentUnavailableView {
            Label {
                Text("Aucun livre trouvé")
                    .font(.system(.headline, design: .serif).weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)
            } icon: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(EditorialPalette.pierre)
            }
        } description: {
            Text("Aucun livre ne correspond aux filtres sélectionnés.")
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.pierre)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button {
                store.selectedFilter = .all
                store.selectedShelfID = nil
            } label: {
                Text("Réinitialiser les filtres")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(EditorialPalette.surfaceElevee)
                    )
                    .overlay(
                        Capsule()
                            .stroke(EditorialPalette.bordure, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Grid & List Representations

    private var booksGridView: some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
            ForEach(store.filteredBooks) { book in
                gridBookCard(for: book)
            }
        }
    }

    private func gridBookCard(for book: Book) -> some View {
        let transitionID = gridTransitionID(for: book)

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                openBook(book, sourceID: transitionID)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    BookCoverView(
                        book: book,
                        thumbnailData: store.thumbnailData(for: book.id)
                    )
                    .matchedTransitionSource(id: transitionID, in: readerZoomNamespace)

                    Text(book.title)
                        .font(.system(.subheadline, design: .serif).weight(.medium))
                        .foregroundStyle(EditorialPalette.encre)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.caption)
                            .foregroundStyle(EditorialPalette.pierre)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(bookAccessibilityLabel(for: book))
            .accessibilityHint("Ouvrir le livre")

            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(book.status.displayName)
                        .font(.caption2)
                        .foregroundStyle(EditorialPalette.pierre)
                        .lineLimit(1)

                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(EditorialPalette.pierre)

                    Text(progressPercentageText(for: book))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(EditorialPalette.pierre)
                }
                .accessibilityHidden(true)

                Spacer(minLength: 4)

                bookOverflowMenu(for: book)
            }
        }
        .contextMenu {
            bookActionMenuItems(for: book)
        }
    }

    private var booksListView: some View {
        LazyVStack(spacing: 12) {
            ForEach(store.filteredBooks) { book in
                listBookRow(for: book)
            }
        }
    }

    private func listBookRow(for book: Book) -> some View {
        let transitionID = listTransitionID(for: book)

        return HStack(alignment: .center, spacing: 12) {
            Button {
                openBook(book, sourceID: transitionID)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    BookCoverView(
                        book: book,
                        thumbnailData: store.thumbnailData(for: book.id),
                        isCompact: true,
                        showBadges: false
                    )
                    .frame(width: 48, height: 72)
                    .matchedTransitionSource(id: transitionID, in: readerZoomNamespace)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(book.title)
                                .font(.system(.subheadline, design: .serif).weight(.medium))
                                .foregroundStyle(EditorialPalette.encre)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            if book.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(EditorialPalette.encre)
                                    .accessibilityLabel("Favori")
                            }
                        }

                        if let author = book.author, !author.isEmpty {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(EditorialPalette.pierre)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(book.format.displayName)
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(EditorialPalette.encre)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(EditorialPalette.sepia)
                                )

                            Text(book.status.displayName)
                                .font(.caption)
                                .foregroundStyle(EditorialPalette.pierre)

                            Text("·")
                                .font(.caption)
                                .foregroundStyle(EditorialPalette.pierre)

                            Text(progressPercentageText(for: book))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(EditorialPalette.pierre)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(bookAccessibilityLabel(for: book))
            .accessibilityHint("Ouvrir le livre")

            bookOverflowMenu(for: book)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(EditorialPalette.surfaceElevee)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(EditorialPalette.bordure, lineWidth: 1)
        )
        .contextMenu {
            bookActionMenuItems(for: book)
        }
    }

    // MARK: - Per-Book Actions

    private func bookOverflowMenu(for book: Book) -> some View {
        Menu {
            bookActionMenuItems(for: book)
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.pierre)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Actions pour \(book.title)")
        .accessibilityHint("Ouvrir, renommer, organiser dans les étagères ou supprimer")
    }

    @ViewBuilder
    private func bookActionMenuItems(for book: Book) -> some View {
        Button {
            openBook(book, sourceID: defaultTransitionID(for: book))
        } label: {
            Label("Ouvrir", systemImage: "book")
        }

        Button {
            bookToEdit = book
        } label: {
            Label("Renommer / Étagères…", systemImage: "pencil")
        }

        Button {
            store.toggleFavorite(id: book.id)
        } label: {
            Label(
                book.isFavorite ? "Retirer des favoris" : "Ajouter aux favoris",
                systemImage: book.isFavorite ? "star.slash" : "star"
            )
        }

        Menu {
            ForEach(ReadingStatus.allCases) { readingStatus in
                Button {
                    store.setStatus(readingStatus, for: book.id)
                } label: {
                    if book.status == readingStatus {
                        Label(readingStatus.displayName, systemImage: "checkmark")
                    } else {
                        Text(readingStatus.displayName)
                    }
                }
            }
        } label: {
            Label("Statut de lecture", systemImage: "bookmark")
        }

        Divider()

        Button(role: .destructive) {
            bookToDelete = book
        } label: {
            Label("Supprimer définitivement", systemImage: "trash")
        }
    }

    // MARK: - Helpers

    private func toggleDisplayMode() {
        store.displayMode = store.displayMode == .grid ? .list : .grid
    }

    private func openBook(_ book: Book, sourceID: String) {
        activeZoomSourceID = sourceID
        store.openBook(book)
    }

    private func continueReadingTransitionID(for book: Book) -> String {
        "continue-\(book.id.uuidString)"
    }

    private func gridTransitionID(for book: Book) -> String {
        "grid-\(book.id.uuidString)"
    }

    private func listTransitionID(for book: Book) -> String {
        "list-\(book.id.uuidString)"
    }

    private func defaultTransitionID(for book: Book) -> String {
        switch store.displayMode {
        case .grid:
            return gridTransitionID(for: book)
        case .list:
            return listTransitionID(for: book)
        }
    }

    private func liveBook(for book: Book) -> Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private func clampedProgress(for book: Book) -> Double {
        let fraction = book.progressFraction
        guard fraction.isFinite else {
            return 0.0
        }
        return min(max(fraction, 0.0), 1.0)
    }

    private func progressPercentageText(for book: Book) -> String {
        "\(Int((clampedProgress(for: book) * 100).rounded())) %"
    }

    private func bookAccessibilityLabel(for book: Book) -> String {
        var components: [String] = [book.title]
        if let author = book.author, !author.isEmpty {
            components.append(author)
        }
        components.append(book.format.displayName)
        components.append(book.status.displayName)
        components.append(progressPercentageText(for: book))
        if book.isFavorite {
            components.append("Favori")
        }
        return components.joined(separator: ", ")
    }

    private func continueReadingAccessibilityLabel(for book: Book) -> String {
        "Reprendre la lecture, \(bookAccessibilityLabel(for: book))"
    }
}

private struct BookDetailPlaceholderSheet: View {
    let book: Book
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing: Bool = false

    init(book: Book, store: LibraryStore) {
        self.book = book
        self.store = store
    }

    private var currentBook: Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private var shelfNames: [String] {
        let ids = Set(currentBook.shelfIDs)
        return store.shelves
            .filter { ids.contains($0.id) }
            .map(\.name)
    }

    private var progressValue: Double {
        let fraction = currentBook.progressFraction
        guard fraction.isFinite else {
            return 0.0
        }
        return min(max(fraction, 0.0), 1.0)
    }

    private var progressText: String {
        "\(Int((progressValue * 100).rounded())) %"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                EditorialPalette.papier
                    .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {
                        BookCoverView(
                            book: currentBook,
                            thumbnailData: store.thumbnailData(for: currentBook.id)
                        )
                        .frame(width: 156)

                        VStack(spacing: 6) {
                            Text(currentBook.title)
                                .font(.system(.title3, design: .serif).weight(.medium))
                                .foregroundStyle(EditorialPalette.encre)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            if let author = currentBook.author, !author.isEmpty {
                                Text(author)
                                    .font(.subheadline)
                                    .foregroundStyle(EditorialPalette.pierre)
                                    .multilineTextAlignment(.center)
                            }
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            metadataRow(label: "Format", value: currentBook.format.displayName)
                            Divider().overlay(EditorialPalette.bordure)
                            metadataRow(label: "Statut", value: currentBook.status.displayName)
                            Divider().overlay(EditorialPalette.bordure)

                            VStack(alignment: .leading, spacing: 6) {
                                metadataRow(label: "Progression", value: progressText)
                                ProgressView(value: progressValue)
                                    .tint(EditorialPalette.encre)
                                    .accessibilityHidden(true)
                            }

                            Divider().overlay(EditorialPalette.bordure)
                            metadataRow(
                                label: "Étagères",
                                value: shelfNames.isEmpty
                                    ? "Aucune étagère"
                                    : shelfNames.joined(separator: ", ")
                            )
                        }
                        .padding(18)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(EditorialPalette.surfaceElevee)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(EditorialPalette.bordure, lineWidth: 1)
                        )

                        Text("Le lecteur EPUB complet s'ouvrira directement ici dès la prochaine étape.")
                            .font(.subheadline)
                            .foregroundStyle(EditorialPalette.pierre)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8)

                        Button {
                            isEditing = true
                        } label: {
                            Text("Modifier")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(EditorialPalette.papier)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(EditorialPalette.encre)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Renommer le livre, changer son statut ou ses étagères")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 540)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Fiche du livre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $isEditing) {
                BookEditSheet(book: currentBook, store: store)
            }
        }
        .tint(EditorialPalette.encre)
        .preferredColorScheme(.light)
    }

    private func metadataRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.pierre)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(EditorialPalette.encre)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
