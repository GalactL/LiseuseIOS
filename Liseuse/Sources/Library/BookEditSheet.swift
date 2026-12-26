import SwiftUI

struct BookEditSheet: View {
    let book: Book
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var author: String
    @State private var status: ReadingStatus
    @State private var isFavorite: Bool
    @State private var selectedShelfIDs: Set<UUID>

    init(book: Book, store: LibraryStore) {
        self.book = book
        self.store = store
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author ?? "")
        _status = State(initialValue: book.status)
        _isFavorite = State(initialValue: book.isFavorite)
        _selectedShelfIDs = State(initialValue: Set(book.shelfIDs))
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedTitle.isEmpty
    }

    private var isErrorAlertPresented: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    store.errorMessage = nil
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Informations") {
                    TextField("Titre", text: $title)
                        .foregroundStyle(EditorialPalette.encre)
                        .accessibilityLabel("Titre du livre")

                    TextField("Auteur (optionnel)", text: $author)
                        .foregroundStyle(EditorialPalette.encre)
                        .accessibilityLabel("Auteur du livre")

                    if !canSave {
                        Text("Le titre ne peut pas être vide.")
                            .font(.caption)
                            .foregroundStyle(EditorialPalette.pierre)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .listRowBackground(EditorialPalette.surfaceElevee)

                Section("Lecture") {
                    Picker("Statut de lecture", selection: $status) {
                        ForEach(ReadingStatus.allCases) { readingStatus in
                            Text(readingStatus.displayName)
                                .tag(readingStatus)
                        }
                    }
                    .foregroundStyle(EditorialPalette.encre)

                    Toggle("Favori", isOn: $isFavorite)
                        .foregroundStyle(EditorialPalette.encre)
                        .tint(EditorialPalette.encre)
                }
                .listRowBackground(EditorialPalette.surfaceElevee)

                Section("Étagères") {
                    if store.shelves.isEmpty {
                        Text("Aucune étagère n'existe encore. Vous pouvez créer des étagères depuis le bouton Étagères de la bibliothèque.")
                            .font(.subheadline)
                            .foregroundStyle(EditorialPalette.pierre)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(store.shelves) { shelf in
                            let isSelected = selectedShelfIDs.contains(shelf.id)
                            Button {
                                toggleShelfSelection(shelf.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(shelf.name)
                                        .foregroundStyle(EditorialPalette.encre)
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(EditorialPalette.encre)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(shelf.name)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityHint(
                                isSelected
                                    ? "Retirer le livre de cette étagère"
                                    : "Ajouter le livre à cette étagère"
                            )
                        }
                    }
                }
                .listRowBackground(EditorialPalette.surfaceElevee)
            }
            .scrollContentBackground(.hidden)
            .background(EditorialPalette.papier)
            .navigationTitle("Modifier le livre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        saveChanges()
                    }
                    .disabled(!canSave)
                }
            }
            .alert("Action impossible", isPresented: isErrorAlertPresented) {
                Button("OK", role: .cancel) {
                    store.errorMessage = nil
                }
            } message: {
                Text(store.errorMessage ?? VaultError.ioFailure.localizedDescription)
            }
        }
        .tint(EditorialPalette.encre)
        .preferredColorScheme(.light)
    }

    private func toggleShelfSelection(_ shelfID: UUID) {
        if selectedShelfIDs.contains(shelfID) {
            selectedShelfIDs.remove(shelfID)
        } else {
            selectedShelfIDs.insert(shelfID)
        }
    }

    private func saveChanges() {
        guard canSave else {
            return
        }

        store.errorMessage = nil
        let currentBook = store.books.first(where: { $0.id == book.id }) ?? book
        let trimmedAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAuthor: String? = trimmedAuthor.isEmpty ? nil : trimmedAuthor

        if trimmedTitle != currentBook.title || normalizedAuthor != currentBook.author {
            store.renameBook(id: book.id, title: trimmedTitle, author: normalizedAuthor)
            guard store.errorMessage == nil else {
                return
            }
        }

        if status != currentBook.status {
            store.setStatus(status, for: book.id)
            guard store.errorMessage == nil else {
                return
            }
        }

        if isFavorite != currentBook.isFavorite {
            store.toggleFavorite(id: book.id)
            guard store.errorMessage == nil else {
                return
            }
        }

        let previousShelfIDs = Set(currentBook.shelfIDs)
        for shelf in store.shelves {
            let wasSelected = previousShelfIDs.contains(shelf.id)
            let isSelected = selectedShelfIDs.contains(shelf.id)
            if wasSelected != isSelected {
                store.toggleShelf(shelf.id, forBook: book.id)
                guard store.errorMessage == nil else {
                    return
                }
            }
        }

        if store.selectedBookToOpen?.id == book.id,
           let refreshed = store.books.first(where: { $0.id == book.id }) {
            store.selectedBookToOpen = refreshed
        }

        dismiss()
    }
}
