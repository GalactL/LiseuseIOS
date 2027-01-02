import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var store: LibraryStore
    @Binding private var isSelectionModeActive: Bool
    private let scrollToTopTrigger: Int

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance

    @State private var isImporterPresented: Bool = false
    @State private var isShelvesSheetPresented: Bool = false
    @State private var isResetVaultDialogPresented: Bool = false
    @State private var actionMenuBook: Book? = nil
    @State private var isSelectionMode: Bool = false
    @State private var selectedBookIDs: Set<UUID> = []
    @State private var isBatchMoveSheetPresented: Bool = false
    @State private var shouldOpenShelvesAfterBatchMove: Bool = false
    @State private var isBatchDeleteDialogPresented: Bool = false
    @State private var offlineEvictedAlertMessage: String? = nil
    @State private var onDemandDownloadingBookID: UUID? = nil
    @State private var activeZoomSourceID: String? = nil
    @State private var safeAreaBottom: CGFloat = 0
    @State private var lastLongPressAt: Date = .distantPast
    @State private var longPressImpactGenerator = UIImpactFeedbackGenerator(style: .medium)

    @Namespace private var readerZoomNamespace

    private var adaptiveGridColumns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 165, maximum: 210), spacing: 20, alignment: .top)]
        }
        return [GridItem(.adaptive(minimum: 145, maximum: 190), spacing: 16, alignment: .top)]
    }

    init(
        store: LibraryStore,
        isSelectionModeActive: Binding<Bool> = .constant(false),
        scrollToTopTrigger: Int = 0
    ) {
        self._store = Bindable(wrappedValue: store)
        self._isSelectionModeActive = isSelectionModeActive
        self.scrollToTopTrigger = scrollToTopTrigger
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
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
                    && !isBatchMoveSheetPresented
                    && actionMenuBook == nil
                    && store.presentedReaderBook == nil
            },
            set: { isPresented in
                if !isPresented {
                    store.errorMessage = nil
                }
            }
        )
    }

    private var bookToOpenBinding: Binding<Book?> {
        Binding(
            get: { store.presentedReaderBook },
            set: { newValue in
                if newValue == nil {
                    store.closePresentedReader()
                    activeZoomSourceID = nil
                }
            }
        )
    }

    private var filteredBookIDs: Set<UUID> {
        Set(store.filteredBooks.map(\.id))
    }

    private func areAllFilteredBooksSelected(in filteredBooks: [Book]) -> Bool {
        let filteredIDs = Set(filteredBooks.map(\.id))
        return !filteredIDs.isEmpty && filteredIDs.isSubset(of: selectedBookIDs)
    }

    private var selectedBooks: [Book] {
        store.books.filter { selectedBookIDs.contains($0.id) }
    }

    private var selectionCountText: String {
        switch selectedBookIDs.count {
        case 0:
            return "0 livre sélectionné"
        case 1:
            return "1 livre sélectionné"
        default:
            return "\(selectedBookIDs.count) livres sélectionnés"
        }
    }

    var body: some View {
        let displaySnapshot = store.visibleDisplaySnapshot
        let isLibraryEmpty = !displaySnapshot.hasBooks

        ZStack {
            if store.isKeyMismatch {
                keyMismatchRecoveryView
            } else if isLibraryEmpty {
                emptyLibraryView
            } else {
                populatedLibraryView(snapshot: displaySnapshot)
            }

            if isSelectionMode && !isLibraryEmpty && !store.isKeyMismatch {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    floatingSelectionBar
                        .padding(.horizontal, 16)
                        .padding(
                            .bottom,
                            LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: safeAreaBottom)
                        )
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .containerBackground(.clear, for: .navigation)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        safeAreaBottom = proxy.safeAreaInsets.bottom
                    }
                    .onChange(of: proxy.safeAreaInsets.bottom) { _, newValue in
                        safeAreaBottom = newValue
                    }
            }
            .allowsHitTesting(false)
        }
        .navigationTitle(AppSection.bibliotheque.title)
        .liquidGlassScrollHeader(palette: palette)
        .toolbar {
            if isSelectionMode {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        toggleSelectAllFilteredBooks()
                    } label: {
                        Text(
                            areAllFilteredBooksSelected(in: displaySnapshot.filteredBooks)
                                ? "Tout désélectionner"
                                : "Tout sélectionner"
                        )
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accentText)
                    }
                    .disabled(displaySnapshot.filteredBooks.isEmpty)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    selectionDoneToolbarButton
                }
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !isLibraryEmpty && !store.isKeyMismatch {
                        Button {
                            enterSelectionMode()
                        } label: {
                            glassToolbarCircleIcon(
                                systemName: "checkmark.circle",
                                tint: palette.textPrimary
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Sélectionner des livres")
                        .accessibilityHint("Activer la sélection multiple pour déplacer ou supprimer plusieurs livres")
                    }

                    Button {
                        isShelvesSheetPresented = true
                    } label: {
                        glassToolbarCircleIcon(
                            systemName: "folder",
                            tint: palette.textPrimary
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isKeyMismatch)
                    .accessibilityLabel("Gérer les étagères")
                    .accessibilityHint("Créer, renommer ou supprimer vos étagères")

                    Button {
                        toggleDisplayMode()
                    } label: {
                        glassToolbarCircleIcon(
                            systemName: store.displayMode == .grid
                                ? "list.bullet"
                                : "square.grid.2x2",
                            tint: palette.textPrimary
                        )
                    }
                    .buttonStyle(.plain)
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
                        glassToolbarCircleIcon(
                            systemName: "plus",
                            tint: palette.accentText,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isKeyMismatch)
                    .accessibilityLabel("Importer un livre")
                    .accessibilityHint("Choisir un livre EPUB sans DRM ou un document PDF")
                }
            }
        }
        .animation(
            reduceMotion
                ? .easeInOut(duration: 0.18)
                : .spring(response: 0.32, dampingFraction: 0.85),
            value: isSelectionMode
        )
        .onChange(of: isLibraryEmpty) { _, isEmpty in
            if isEmpty {
                store.resetFilters()
                if isSelectionMode {
                    exitSelectionMode()
                }
            }
        }
        .onChange(of: store.presentedReaderBook == nil) { _, isDismissed in
            if isDismissed && activeZoomSourceID != nil {
                activeZoomSourceID = nil
            }
        }
        .onChange(of: store.bookMetadataRevision) { _, _ in
            guard !selectedBookIDs.isEmpty else {
                return
            }
            let validIDs = Set(store.books.map(\.id))
            selectedBookIDs.formIntersection(validIDs)
        }
        .onChange(of: isSelectionMode) { _, active in
            isSelectionModeActive = active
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
        .sheet(
            isPresented: $isBatchMoveSheetPresented,
            onDismiss: {
                if shouldOpenShelvesAfterBatchMove {
                    shouldOpenShelvesAfterBatchMove = false
                    isShelvesSheetPresented = true
                }
            }
        ) {
            BatchMoveShelvesSheet(
                books: selectedBooks,
                store: store,
                onRequestCreateShelf: {
                    shouldOpenShelvesAfterBatchMove = true
                    isBatchMoveSheetPresented = false
                }
            )
        }
        .bookActionsHost(
            presentedBook: $actionMenuBook,
            store: store,
            mode: .library,
            onOpenBook: { book in
                openBook(book, sourceID: defaultTransitionID(for: book))
            },
            onOpenShelvesManager: {
                isShelvesSheetPresented = true
            }
        )
        .fullScreenCover(item: bookToOpenBinding) { book in
            readerDestination(for: book)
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
        .confirmationDialog(
            batchDeleteDialogTitle,
            isPresented: $isBatchDeleteDialogPresented,
            titleVisibility: .visible
        ) {
            if let syncStore, syncStore.isConfigured {
                let evictableIDs = selectedBookIDs.filter { syncStore.canEvictBookLocally($0) }
                Button("Supprimer partout", role: .destructive) {
                    let idsToDelete = selectedBookIDs
                    for id in idsToDelete {
                        syncStore.deleteBookEverywhere(id: id)
                    }
                    selectedBookIDs.removeAll()
                    if store.books.isEmpty {
                        exitSelectionMode()
                    }
                }
                if !evictableIDs.isEmpty {
                    Button("Libérer l'espace sur cet appareil") {
                        for id in evictableIDs {
                            syncStore.evictBookLocally(id: id)
                        }
                        selectedBookIDs.removeAll()
                        exitSelectionMode()
                    }
                }
            } else {
                Button(batchDeleteConfirmLabel, role: .destructive) {
                    let idsToDelete = selectedBookIDs
                    store.deleteBooks(ids: idsToDelete)
                    selectedBookIDs.removeAll()
                    if store.books.isEmpty {
                        exitSelectionMode()
                    }
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            if let syncStore, syncStore.isConfigured {
                if selectedBookIDs.contains(where: { syncStore.canEvictBookLocally($0) }) {
                    Text("« Supprimer partout » efface les livres de tous vos appareils tout en conservant votre historique de lecture. « Libérer l'espace sur cet appareil » supprime uniquement les fichiers locaux déjà synchronisés.")
                } else {
                    Text("« Supprimer partout » efface les livres sélectionnés de tous vos appareils tout en conservant votre historique de lecture.")
                }
            } else {
                Text("Les livres sélectionnés, leurs couvertures, marque-pages et séances de lecture seront définitivement effacés de cet appareil.")
            }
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

    private var batchDeleteDialogTitle: String {
        let count = selectedBookIDs.count
        if count <= 1 {
            return "Supprimer définitivement 1 livre ?"
        }
        return "Supprimer définitivement \(count) livres ?"
    }

    private var batchDeleteConfirmLabel: String {
        let count = selectedBookIDs.count
        if count <= 1 {
            return "Supprimer définitivement 1 livre"
        }
        return "Supprimer définitivement \(count) livres"
    }

    // MARK: - Glass Toolbar Icon

    @ViewBuilder
    private var selectionDoneToolbarButton: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Button("Terminer") {
                exitSelectionMode()
            }
            .fontWeight(.semibold)
            .tint(palette.accentFill)
        } else {
            legacySelectionDoneToolbarButton
        }
        #else
        legacySelectionDoneToolbarButton
        #endif
    }

    private var legacySelectionDoneToolbarButton: some View {
        Button {
            exitSelectionMode()
        } label: {
            Text("Terminer")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accentButtonText)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(palette.accentButtonBg)
                )
                .liquidGlassAccentCapsuleRim(palette: palette)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func glassToolbarCircleIcon(
        systemName: String,
        tint: Color,
        weight: Font.Weight = .medium
    ) -> some View {
        let icon = Image(systemName: systemName)
            .font(.body.weight(weight))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            icon
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        } else {
            icon
                .liquidGlassCapsule(.nav, palette: palette)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        #else
        icon
            .liquidGlassCapsule(.nav, palette: palette)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        #endif
    }

    // MARK: - Key Mismatch Recovery

    private var keyMismatchRecoveryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "key.slash")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(palette.destructive)
                    .accessibilityHidden(true)

                Text("Clé du coffre-fort introuvable")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text(store.errorMessage ?? VaultError.keyMismatch.localizedDescription)
                    .font(.body)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(role: .destructive) {
                    isResetVaultDialogPresented = true
                } label: {
                    Text("Réinitialiser le coffre-fort")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.destructive)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule()
                                .fill(palette.destructiveTintBg)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(palette.destructive.opacity(0.32), lineWidth: 0.9)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityHint("Efface le coffre-fort illisible et génère une nouvelle clé de chiffrement")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .liquidGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.heroCard,
                palette: palette
            )
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, tabBarScrollClearance)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Empty Library

    private var emptyLibraryView: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(palette.accentText)
                    .accessibilityHidden(true)

                Text("Votre bibliothèque est vide")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .foregroundStyle(palette.textPrimary)
                    .multilineTextAlignment(.center)

                Text("Importez un livre EPUB (sans DRM) ou un PDF depuis Fichiers ou une autre application pour commencer.")
                    .font(.body)
                    .foregroundStyle(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    isImporterPresented = true
                } label: {
                    Text("Importer un livre")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accentButtonText)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(
                            Capsule()
                                .fill(palette.accentButtonBg)
                        )
                        .liquidGlassAccentCapsuleRim(palette: palette)
                        .shadow(
                            color: palette.accentButtonBg.opacity(0.28),
                            radius: 10,
                            x: 0,
                            y: 4
                        )
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityHint("Ouvre le sélecteur de fichiers pour importer un EPUB ou un PDF")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
            .liquidGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.heroCard,
                palette: palette
            )
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, tabBarScrollClearance)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Populated Library

    private func populatedLibraryView(snapshot: LibraryDisplaySnapshot) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .id("scroll-top-anchor")

                    VStack(alignment: .leading, spacing: 14) {
                        if isSelectionMode {
                            selectionBanner
                                .padding(.horizontal, 20)
                        } else if !store.hasActiveSearchOrFilter,
                                  let recentBook = snapshot.continueReadingBook {
                            continueReadingCard(for: recentBook)
                                .padding(.horizontal, 20)
                        }

                        filterStrip

                        if snapshot.filteredBooks.isEmpty {
                            emptyFilteredView
                                .padding(.horizontal, 20)
                                .padding(.top, 12)
                        } else {
                            switch store.displayMode {
                            case .grid:
                                booksGridView(books: snapshot.filteredBooks)
                                    .padding(.horizontal, 20)
                            case .list:
                                booksListView(books: snapshot.filteredBooks)
                                    .padding(.horizontal, 20)
                            }
                        }
                    }
                    .padding(.top, 6)
                    .padding(.bottom, tabBarScrollClearance)
                }
            }
            .scrollDismissesKeyboard(.interactively)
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
        .searchable(
            text: $store.searchQuery,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: "Rechercher un titre ou un auteur"
        )
    }

    private var selectionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(palette.accentText)

            Text(selectionCountText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.textPrimary)

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassSurface(
            .card,
            cornerRadius: LiquidGlassRadii.innerRow,
            palette: palette
        )
        .accessibilityElement(children: .combine)
    }

    private func continueReadingCard(for book: Book) -> some View {
        let transitionID = continueReadingTransitionID(for: book)
        let progress = clampedProgress(for: book)

        return Button {
            guard shouldAcceptTapAfterLongPress() else {
                return
            }
            openBook(book, sourceID: transitionID)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                BookCoverView(
                    book: book,
                    store: store,
                    isCompact: true,
                    showBadges: false
                )
                .frame(width: 50, height: 75)
                .overlay(alignment: .bottomTrailing) {
                    if store.isBookEvicted(book.id) || onDemandDownloadingBookID == book.id {
                        evictedCloudBadge(isDownloading: onDemandDownloadingBookID == book.id, isCompact: true)
                            .padding(4)
                    }
                }
                .matchedTransitionSource(id: transitionID, in: readerZoomNamespace)

                VStack(alignment: .leading, spacing: 5) {
                    Text("REPRENDRE LA LECTURE")
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.accentText)

                    Text(book.title)
                        .font(.system(.headline, design: .serif).weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text(book.format.displayName)
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(palette.glassSubtleBg)
                            )

                        Text(book.status.displayName)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)

                        Spacer(minLength: 4)

                        Text(progressPercentageText(for: book))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.textPrimary)
                    }
                    .padding(.top, 2)

                    GeometryReader { proxy in
                        let fillWidth = max(
                            progress > 0 ? 6 : 0,
                            proxy.size.width * CGFloat(progress)
                        )
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.glassSubtleBg)
                                .frame(height: 4)

                            Capsule()
                                .fill(palette.accentFill)
                                .frame(width: min(proxy.size.width, fillWidth), height: 4)
                        }
                    }
                    .frame(height: 4)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.heroCard,
                palette: palette
            )
            .contentShape(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.heroCard, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.42)
                .onEnded { _ in
                    triggerBookActionsWithHaptic(for: book)
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(continueReadingAccessibilityLabel(for: book))
        .accessibilityHint("Ouvrir le livre, ou appuyer longuement pour afficher les actions")
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sortMenuChip

                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)

                ForEach(LibraryStatusFilter.allCases) { filter in
                    let isSelected = store.selectedFilter == filter
                    filterChip(title: filter.title, isSelected: isSelected) {
                        store.selectedFilter = filter
                    }
                }

                if !store.shelves.isEmpty {
                    Rectangle()
                        .fill(palette.hairline)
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
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private var sortMenuChip: some View {
        let isCustomSort = store.sortOption != .recentlyRead

        return Menu {
            ForEach(LibrarySortOption.allCases) { option in
                Button {
                    store.sortOption = option
                } label: {
                    if store.sortOption == option {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Label(option.title, systemImage: option.systemImage)
                    }
                }
            }
        } label: {
            sortMenuChipLabel(isCustomSort: isCustomSort)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Trier la bibliothèque")
        .accessibilityValue(store.sortOption.title)
        .accessibilityHint("Choisir l'ordre de tri des livres")
    }

    @ViewBuilder
    private func sortMenuChipLabel(isCustomSort: Bool) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.caption.weight(.semibold))
            Text(store.sortOption.shortTitle)
                .font(.subheadline.weight(isCustomSort ? .semibold : .medium))
        }
        .foregroundStyle(isCustomSort ? palette.accentButtonText : palette.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)

        if isCustomSort {
            label
                .background(
                    Capsule()
                        .fill(palette.accentButtonBg)
                )
                .liquidGlassAccentCapsuleRim(palette: palette)
                .shadow(
                    color: palette.accentButtonBg.opacity(0.28),
                    radius: 8,
                    x: 0,
                    y: 3
                )
        } else {
            label
                .liquidGlassCapsule(.card, palette: palette)
        }
    }

    @ViewBuilder
    private func filterChip(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            let label = Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? palette.accentButtonText : palette.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

            if isSelected {
                label
                    .background(
                        Capsule()
                            .fill(palette.accentButtonBg)
                    )
                    .liquidGlassAccentCapsuleRim(palette: palette)
                    .shadow(
                        color: palette.accentButtonBg.opacity(0.28),
                        radius: 8,
                        x: 0,
                        y: 3
                    )
            } else {
                label
                    .liquidGlassCapsule(.card, palette: palette)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var emptyFilteredView: some View {
        VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(palette.accentText)
                .accessibilityHidden(true)

            Text("Aucun livre trouvé")
                .font(.system(.headline, design: .serif).weight(.medium))
                .foregroundStyle(palette.textPrimary)

            Text(
                store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Aucun livre ne correspond aux filtres sélectionnés."
                    : "Aucun livre ne correspond à votre recherche ou aux filtres sélectionnés."
            )
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                store.resetFilters()
            } label: {
                Text("Réinitialiser les filtres")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accentText)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.accentTintBg)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
        .padding(.vertical, 26)
        .liquidGlassSurface(
            .card,
            cornerRadius: LiquidGlassRadii.heroCard,
            palette: palette
        )
    }

    // MARK: - Grid & List Representations

    private func booksGridView(books: [Book]) -> some View {
        LazyVGrid(columns: adaptiveGridColumns, alignment: .leading, spacing: horizontalSizeClass == .regular ? 24 : 20) {
            ForEach(books) { book in
                gridBookCard(for: book)
            }
        }
    }

    private func gridBookCard(for book: Book) -> some View {
        let transitionID = gridTransitionID(for: book)
        let isSelected = isSelectionMode && selectedBookIDs.contains(book.id)

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if isSelectionMode {
                    toggleSelection(for: book.id)
                } else {
                    guard shouldAcceptTapAfterLongPress() else {
                        return
                    }
                    openBook(book, sourceID: transitionID)
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    BookCoverView(
                        book: book,
                        store: store,
                        isCompact: false,
                        showBadges: true,
                        showFormatBadge: false
                    )
                    .overlay(alignment: .topLeading) {
                        if isSelectionMode {
                            selectionBadge(isSelected: isSelected)
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if !isSelectionMode && (store.isBookEvicted(book.id) || onDemandDownloadingBookID == book.id) {
                            evictedCloudBadge(isDownloading: onDemandDownloadingBookID == book.id, isCompact: false)
                                .padding(8)
                        }
                    }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(
                                cornerRadius: LiquidGlassRadii.cover,
                                style: .continuous
                            )
                            .strokeBorder(palette.accentFill, lineWidth: 2.5)
                        }
                    }
                    .modifier(
                        OptionalZoomTransitionSourceModifier(
                            isEnabled: !isSelectionMode,
                            id: transitionID,
                            namespace: readerZoomNamespace
                        )
                    )

                    Text(book.title)
                        .font(.system(.subheadline, design: .serif).weight(.medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.42)
                    .onEnded { _ in
                        guard !isSelectionMode else {
                            return
                        }
                        triggerBookActionsWithHaptic(for: book)
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(bookAccessibilityLabel(for: book))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(
                isSelectionMode
                    ? (isSelected ? "Désélectionner le livre" : "Sélectionner le livre")
                    : "Ouvrir le livre, ou appuyer longuement pour afficher les actions"
            )

            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Text(book.status.displayName)
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)

                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(palette.textSecondary)

                    Text(progressPercentageText(for: book))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.textSecondary)
                }
                .accessibilityHidden(true)

                Spacer(minLength: 4)

                if !isSelectionMode {
                    bookActionsButton(for: book)
                }
            }
        }
    }

    private func booksListView(books: [Book]) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(books) { book in
                listBookRow(for: book)
            }
        }
    }

    private func listBookRow(for book: Book) -> some View {
        let transitionID = listTransitionID(for: book)
        let isSelected = isSelectionMode && selectedBookIDs.contains(book.id)

        return HStack(alignment: .center, spacing: 12) {
            Button {
                if isSelectionMode {
                    toggleSelection(for: book.id)
                } else {
                    guard shouldAcceptTapAfterLongPress() else {
                        return
                    }
                    openBook(book, sourceID: transitionID)
                }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    if isSelectionMode {
                        selectionBadge(isSelected: isSelected)
                    }

                    BookCoverView(
                        book: book,
                        store: store,
                        isCompact: true,
                        showBadges: false
                    )
                    .frame(width: 48, height: 72)
                    .overlay(alignment: .bottomTrailing) {
                        if store.isBookEvicted(book.id) || onDemandDownloadingBookID == book.id {
                            evictedCloudBadge(isDownloading: onDemandDownloadingBookID == book.id, isCompact: true)
                                .padding(4)
                        }
                    }
                    .modifier(
                        OptionalZoomTransitionSourceModifier(
                            isEnabled: !isSelectionMode,
                            id: transitionID,
                            namespace: readerZoomNamespace
                        )
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(book.title)
                                .font(.system(.subheadline, design: .serif).weight(.medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            if book.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(palette.favoriteStar)
                                    .shadow(
                                        color: palette.favoriteStarStroke.opacity(0.35),
                                        radius: 1,
                                        x: 0,
                                        y: 0.5
                                    )
                                    .accessibilityLabel("Favori")
                            }
                        }

                        if let author = book.author, !author.isEmpty {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(book.format.displayName)
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                .foregroundStyle(palette.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(palette.glassSubtleBg)
                                )

                            Text(book.status.displayName)
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)

                            Text("·")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)

                            Text(progressPercentageText(for: book))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.42)
                    .onEnded { _ in
                        guard !isSelectionMode else {
                            return
                        }
                        triggerBookActionsWithHaptic(for: book)
                    }
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(bookAccessibilityLabel(for: book))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(
                isSelectionMode
                    ? (isSelected ? "Désélectionner le livre" : "Sélectionner le livre")
                    : "Ouvrir le livre, ou appuyer longuement pour afficher les actions"
            )

            if !isSelectionMode {
                bookActionsButton(for: book)
            }
        }
        .padding(12)
        .liquidGlassSurface(
            .card,
            cornerRadius: LiquidGlassRadii.card,
            palette: palette
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: LiquidGlassRadii.card, style: .continuous)
                    .strokeBorder(palette.accentFill, lineWidth: 2)
            }
        }
    }

    // MARK: - Selection Controls & Floating Multi-Select Bar

    private func selectionBadge(isSelected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(isSelected ? palette.accentButtonBg : palette.coverBadgeBg)
                .frame(width: 24, height: 24)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isSelected ? Color.white.opacity(0.85) : palette.coverBadgeBorder,
                            lineWidth: 1.5
                        )
                )
                .shadow(color: palette.shadowColor.opacity(0.55), radius: 3, x: 0, y: 1.5)

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.accentButtonText)
            }
        }
        .accessibilityHidden(true)
    }

    private var floatingSelectionBar: some View {
        let hasSelection = !selectedBookIDs.isEmpty

        return HStack(spacing: 10) {
            Button {
                isBatchMoveSheetPresented = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "folder")
                        .font(.subheadline.weight(.semibold))
                    Text("Déplacer")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.accentButtonText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Capsule()
                        .fill(palette.accentButtonBg)
                )
                .liquidGlassAccentCapsuleRim(palette: palette)
                .shadow(
                    color: palette.accentButtonBg.opacity(0.30),
                    radius: 8,
                    x: 0,
                    y: 3
                )
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection)
            .opacity(hasSelection ? 1.0 : 0.45)
            .accessibilityLabel("Déplacer les livres sélectionnés")

            Button(role: .destructive) {
                isBatchDeleteDialogPresented = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "trash")
                        .font(.subheadline.weight(.semibold))
                    Text("Supprimer")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.destructive)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    Capsule()
                        .fill(palette.destructiveTintBg)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(palette.destructive.opacity(0.34), lineWidth: 0.9)
                )
            }
            .buttonStyle(.plain)
            .disabled(!hasSelection)
            .opacity(hasSelection ? 1.0 : 0.45)
            .accessibilityLabel("Supprimer les livres sélectionnés")
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: LiquidGlassRadii.selectionBarMaxWidth)
        .frame(height: LiquidGlassRadii.selectionBarHeight)
        .liquidGlassCapsule(.floatingBar, palette: palette, interactive: true)
    }

    // MARK: - Per-Book Unified Action Trigger

    private func bookActionsButton(for book: Book) -> some View {
        Button {
            actionMenuBook = liveBook(for: book)
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Actions pour \(book.title)")
        .accessibilityHint("Ouvrir le menu d'actions du livre")
    }

    private func triggerBookActionsWithHaptic(for book: Book) {
        lastLongPressAt = Date()
        longPressImpactGenerator.impactOccurred()
        longPressImpactGenerator.prepare()
        actionMenuBook = liveBook(for: book)
    }

    private func shouldAcceptTapAfterLongPress() -> Bool {
        actionMenuBook == nil && Date().timeIntervalSince(lastLongPressAt) >= 0.55
    }

    // MARK: - Selection Mode Helpers

    private func enterSelectionMode() {
        selectedBookIDs.removeAll()
        isSelectionMode = true
        isSelectionModeActive = true
    }

    private func exitSelectionMode() {
        selectedBookIDs.removeAll()
        isSelectionMode = false
        isSelectionModeActive = false
    }

    private func toggleSelection(for bookID: UUID) {
        if selectedBookIDs.contains(bookID) {
            selectedBookIDs.remove(bookID)
        } else {
            selectedBookIDs.insert(bookID)
        }
    }

    private func toggleSelectAllFilteredBooks() {
        let filteredIDs = filteredBookIDs
        guard !filteredIDs.isEmpty else {
            return
        }
        if filteredIDs.isSubset(of: selectedBookIDs) {
            selectedBookIDs.subtract(filteredIDs)
        } else {
            selectedBookIDs.formUnion(filteredIDs)
        }
    }

    // MARK: - Reader & Transition Helpers

    @ViewBuilder
    private func readerDestination(for book: Book) -> some View {
        let sourceID = activeZoomSourceID ?? defaultTransitionID(for: book)
        switch book.format {
        case .pdf:
            PDFReaderView(book: book, store: store)
                .navigationTransition(.zoom(sourceID: sourceID, in: readerZoomNamespace))
        case .epub:
            EPUBReaderView(book: book, store: store)
                .navigationTransition(.zoom(sourceID: sourceID, in: readerZoomNamespace))
        }
    }

    private func toggleDisplayMode() {
        store.displayMode = store.displayMode == .grid ? .list : .grid
    }

    private func evictedCloudBadge(isDownloading: Bool, isCompact: Bool) -> some View {
        Group {
            if isDownloading {
                ProgressView()
                    .controlSize(.mini)
                    .tint(palette.coverBadgeText)
            } else {
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: isCompact ? 10 : 12, weight: .semibold))
                    .foregroundStyle(palette.coverBadgeText)
            }
        }
        .frame(width: isCompact ? 20 : 26, height: isCompact ? 20 : 26)
        .background {
            Circle()
                .fill(palette.coverBadgeBg)
        }
        .overlay {
            Circle()
                .strokeBorder(palette.coverBadgeBorder, lineWidth: 0.8)
        }
        .accessibilityLabel(isDownloading ? "Téléchargement en cours" : "Stocké dans le nuage, à télécharger")
    }

    private func openBook(_ book: Book, sourceID: String) {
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
                    activeZoomSourceID = sourceID
                    store.openBook(liveBook(for: book))
                } catch {
                    offlineEvictedAlertMessage = SyncStore.offlineEvictedBookMessage
                }
            }
            return
        }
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

private struct OptionalZoomTransitionSourceModifier: ViewModifier {
    let isEnabled: Bool
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if isEnabled {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct BatchMoveShelvesSheet: View {
    let books: [Book]
    let store: LibraryStore
    let onRequestCreateShelf: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?

    @State private var overrides: [UUID: BatchShelfSelectionState] = [:]

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var sheetTitle: String {
        let count = books.count
        if count == 1 {
            return "Déplacer (1 livre)"
        }
        return "Déplacer (\(count) livres)"
    }

    private func currentState(for shelf: Shelf) -> BatchShelfSelectionState {
        if let overridden = overrides[shelf.id] {
            return overridden
        }
        return LibraryStore.batchShelfState(shelfID: shelf.id, books: books)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidGlassCanvasBackground(palette: palette)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if store.shelves.isEmpty {
                            emptyShelvesCard
                        } else {
                            Text("Les étagères déjà assignées à une partie des livres (–) restent inchangées tant que vous ne les modifiez pas.")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 6)

                            shelvesCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        dismiss()
                    }
                    .foregroundStyle(palette.textSecondary)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Appliquer") {
                        applyBatchChanges()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(
                        store.shelves.isEmpty
                            ? palette.textSecondary.opacity(0.5)
                            : palette.accentText
                    )
                    .disabled(store.shelves.isEmpty)
                }
            }
        }
        .tint(palette.accentFill)
        .preferredColorScheme(palette.mode.colorScheme)
        .optionalEyeProtectionOverlay(eyeProtection, isDarkSurface: palette.isDark)
    }

    private var emptyShelvesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Aucune étagère")
                .font(.system(.headline, design: .serif).weight(.medium))
                .foregroundStyle(palette.textPrimary)

            Text("Créez une étagère pour organiser vos livres sélectionnés.")
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                onRequestCreateShelf()
            } label: {
                Label("Créer une étagère", systemImage: "folder.badge.plus")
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .liquidGlassSurface(
            .card,
            cornerRadius: LiquidGlassRadii.sectionCard,
            palette: palette
        )
    }

    private var shelvesCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.shelves.enumerated()), id: \.element.id) { index, shelf in
                let state = currentState(for: shelf)

                if index > 0 {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.5)
                        .padding(.leading, 50)
                }

                Button {
                    cycleState(for: shelf)
                } label: {
                    HStack(spacing: 12) {
                        stateIndicator(for: state)

                        Text(shelf.name)
                            .font(.body)
                            .foregroundStyle(palette.textPrimary)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shelf.name)
                .accessibilityValue(accessibilityValue(for: state))
            }
        }
        .liquidGlassSurface(
            .card,
            cornerRadius: LiquidGlassRadii.sectionCard,
            palette: palette
        )
    }

    private func stateIndicator(for state: BatchShelfSelectionState) -> some View {
        ZStack {
            switch state {
            case .all:
                Circle()
                    .fill(palette.accentButtonBg)
                    .frame(width: 22, height: 22)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.accentButtonText)
            case .partial:
                Circle()
                    .fill(palette.accentTintBg)
                    .frame(width: 22, height: 22)
                    .overlay(
                        Circle()
                            .strokeBorder(palette.accentFill, lineWidth: 1.5)
                    )
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.accentText)
            case .none:
                Circle()
                    .strokeBorder(palette.textSecondary.opacity(0.45), lineWidth: 1.5)
                    .frame(width: 22, height: 22)
            }
        }
        .accessibilityHidden(true)
    }

    private func accessibilityValue(for state: BatchShelfSelectionState) -> String {
        switch state {
        case .all:
            return "Sélectionnée pour tous les livres"
        case .partial:
            return "Assignée à une partie des livres"
        case .none:
            return "Non sélectionnée"
        }
    }

    private func cycleState(for shelf: Shelf) {
        let current = currentState(for: shelf)
        switch current {
        case .partial, .none:
            overrides[shelf.id] = .all
        case .all:
            overrides[shelf.id] = .none
        }
    }

    private func applyBatchChanges() {
        var addShelfIDs: Set<UUID> = []
        var removeShelfIDs: Set<UUID> = []

        for (shelfID, state) in overrides {
            switch state {
            case .all:
                addShelfIDs.insert(shelfID)
            case .none:
                removeShelfIDs.insert(shelfID)
            case .partial:
                break
            }
        }

        let targetBookIDs = Set(books.map(\.id))
        if !addShelfIDs.isEmpty || !removeShelfIDs.isEmpty {
            store.applyBatchShelfChanges(
                bookIDs: targetBookIDs,
                addShelfIDs: addShelfIDs,
                removeShelfIDs: removeShelfIDs
            )
        }
        dismiss()
    }
}
