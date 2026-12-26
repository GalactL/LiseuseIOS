import SwiftUI

@MainActor
struct RootShellView: View {
    @State private var ownedStore: LibraryStore?
    @State private var ownedWebSourcesStore: WebSourcesStore
    @State private var internalSelection: AppSection = .bibliotheque

    private let providedStore: LibraryStore?
    private let providedSelection: Binding<AppSection>?

    init() {
        let store = LibraryStore()
        self.providedStore = nil
        self.providedSelection = nil
        self._ownedStore = State(initialValue: store)
        self._ownedWebSourcesStore = State(
            initialValue: WebSourcesStore(
                libraryStore: store,
                loadImmediately: false
            )
        )
    }

    init(
        libraryStore: LibraryStore,
        webSourcesStore: WebSourcesStore? = nil,
        selectedSection: Binding<AppSection>? = nil
    ) {
        self.providedStore = libraryStore
        self.providedSelection = selectedSection
        self._ownedStore = State(initialValue: nil)
        let resolvedWebSourcesStore = webSourcesStore ?? WebSourcesStore(
            libraryStore: libraryStore,
            loadImmediately: false,
            onOpenImportedBook: { book in
                selectedSection?.wrappedValue = .bibliotheque
                libraryStore.openBook(book)
            }
        )
        self._ownedWebSourcesStore = State(initialValue: resolvedWebSourcesStore)
    }

    private var activeStore: LibraryStore {
        if let providedStore {
            return providedStore
        }
        if let ownedStore {
            return ownedStore
        }
        return LibraryStore()
    }

    private var activeSelection: Binding<AppSection> {
        providedSelection ?? $internalSelection
    }

    var body: some View {
        TabView(selection: activeSelection) {
            ForEach(AppSection.allCases) { section in
                Tab(section.title, systemImage: section.systemImage, value: section) {
                    NavigationStack {
                        switch section {
                        case .bibliotheque:
                            LibraryView(store: activeStore)
                        case .sources:
                            WebSourcesView(
                                store: ownedWebSourcesStore,
                                onOpenSettings: {
                                    activeSelection.wrappedValue = .reglages
                                }
                            )
                        case .statistiques:
                            StatisticsView(
                                store: activeStore,
                                onOpenBook: { book in
                                    activeSelection.wrappedValue = .bibliotheque
                                    activeStore.openBook(book)
                                }
                            )
                        case .reglages:
                            SettingsView(webSourcesStore: ownedWebSourcesStore)
                        }
                    }
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(EditorialPalette.encre)
        .onAppear {
            ownedWebSourcesStore.onOpenImportedBook = { book in
                activeSelection.wrappedValue = .bibliotheque
                activeStore.openBook(book)
            }
            ownedWebSourcesStore.reload()
        }
    }
}
