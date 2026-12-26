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
        selectedSection: Binding<AppSection>? = nil
    ) {
        self.providedStore = libraryStore
        self.providedSelection = selectedSection
        self._ownedStore = State(initialValue: nil)
        self._ownedWebSourcesStore = State(
            initialValue: WebSourcesStore(
                libraryStore: libraryStore,
                loadImmediately: false,
                onOpenImportedBook: { book in
                    selectedSection?.wrappedValue = .bibliotheque
                    libraryStore.openBook(book)
                }
            )
        )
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
                            SectionShellView(section: section)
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

private struct SectionShellView: View {
    let section: AppSection

    init(section: AppSection) {
        self.section = section
    }

    var body: some View {
        ZStack {
            EditorialPalette.papier
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 28, weight: .regular))
                            .foregroundColor(EditorialPalette.encre)
                            .accessibilityHidden(true)

                        Text(section.emptyStateTitle)
                            .font(.system(.title3, design: .serif))
                            .fontWeight(.medium)
                            .foregroundColor(EditorialPalette.encre)

                        Text(section.emptyStateDescription)
                            .font(.body)
                            .foregroundColor(EditorialPalette.pierre)
                            .fixedSize(horizontal: false, vertical: true)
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
                    .accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 24)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(section.title)
        .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
    }
}
