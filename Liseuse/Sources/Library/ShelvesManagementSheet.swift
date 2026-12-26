import SwiftUI

struct ShelvesManagementSheet: View {
    let store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var newShelfName: String = ""
    @State private var shelfToRename: Shelf? = nil
    @State private var renameDraft: String = ""
    @State private var shelfToDelete: Shelf? = nil

    init(store: LibraryStore) {
        self.store = store
    }

    private var canCreateShelf: Bool {
        !newShelfName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isRenameAlertPresented: Binding<Bool> {
        Binding(
            get: { shelfToRename != nil },
            set: { isPresented in
                if !isPresented {
                    shelfToRename = nil
                }
            }
        )
    }

    private var isDeleteDialogPresented: Binding<Bool> {
        Binding(
            get: { shelfToDelete != nil },
            set: { isPresented in
                if !isPresented {
                    shelfToDelete = nil
                }
            }
        )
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
            List {
                Section("Nouvelle étagère") {
                    HStack(spacing: 12) {
                        TextField("Nouvelle étagère", text: $newShelfName)
                            .foregroundStyle(EditorialPalette.encre)
                            .submitLabel(.done)
                            .onSubmit {
                                addShelf()
                            }
                            .accessibilityLabel("Nom de la nouvelle étagère")

                        Button("Ajouter") {
                            addShelf()
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(
                            canCreateShelf ? EditorialPalette.encre : EditorialPalette.pierre
                        )
                        .disabled(!canCreateShelf)
                        .accessibilityHint("Créer une nouvelle étagère dans la bibliothèque")
                    }
                }
                .listRowBackground(EditorialPalette.surfaceElevee)

                Section("Vos étagères") {
                    if store.shelves.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aucune étagère")
                                .font(.system(.headline, design: .serif).weight(.medium))
                                .foregroundStyle(EditorialPalette.encre)

                            Text("Créez des étagères pour classer vos livres par thème, auteur ou envie de lecture.")
                                .font(.subheadline)
                                .foregroundStyle(EditorialPalette.pierre)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .combine)
                    } else {
                        ForEach(store.shelves) { shelf in
                            shelfRow(for: shelf)
                        }
                    }
                }
                .listRowBackground(EditorialPalette.surfaceElevee)
            }
            .scrollContentBackground(.hidden)
            .background(EditorialPalette.papier)
            .navigationTitle("Étagères")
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
            .alert(
                "Renommer l'étagère",
                isPresented: isRenameAlertPresented,
                presenting: shelfToRename
            ) { shelf in
                TextField("Nom de l'étagère", text: $renameDraft)
                Button("Annuler", role: .cancel) {
                    shelfToRename = nil
                }
                Button("Enregistrer") {
                    commitRename(for: shelf)
                }
                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: { _ in
                Text("Saisissez le nouveau nom de cette étagère.")
            }
            .confirmationDialog(
                "Supprimer cette étagère ?",
                isPresented: isDeleteDialogPresented,
                titleVisibility: .visible,
                presenting: shelfToDelete
            ) { shelf in
                Button("Supprimer l'étagère", role: .destructive) {
                    shelfToDelete = nil
                    store.deleteShelf(id: shelf.id)
                }
                Button("Annuler", role: .cancel) {
                    shelfToDelete = nil
                }
            } message: { shelf in
                Text("L'étagère « \(shelf.name) » sera supprimée, mais vos livres resteront dans votre bibliothèque.")
            }
        }
        .alert("Action impossible", isPresented: isErrorAlertPresented) {
            Button("OK", role: .cancel) {
                store.errorMessage = nil
            }
        } message: {
            Text(store.errorMessage ?? VaultError.ioFailure.localizedDescription)
        }
        .tint(EditorialPalette.encre)
        .preferredColorScheme(.light)
    }

    @ViewBuilder
    private func shelfRow(for shelf: Shelf) -> some View {
        let count = bookCount(for: shelf)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shelf.name)
                    .font(.body)
                    .foregroundStyle(EditorialPalette.encre)

                Text(bookCountText(count))
                    .font(.caption)
                    .foregroundStyle(EditorialPalette.pierre)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            Menu {
                Button {
                    beginRename(for: shelf)
                } label: {
                    Label("Renommer", systemImage: "pencil")
                }

                Button(role: .destructive) {
                    shelfToDelete = shelf
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline)
                    .foregroundStyle(EditorialPalette.pierre)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Actions pour l'étagère \(shelf.name)")
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                shelfToDelete = shelf
            } label: {
                Label("Supprimer", systemImage: "trash")
            }

            Button {
                beginRename(for: shelf)
            } label: {
                Label("Renommer", systemImage: "pencil")
            }
            .tint(EditorialPalette.pierre)
        }
    }

    private func addShelf() {
        guard canCreateShelf else {
            return
        }
        if store.createShelf(name: newShelfName) != nil {
            newShelfName = ""
        }
    }

    private func beginRename(for shelf: Shelf) {
        renameDraft = shelf.name
        shelfToRename = shelf
    }

    private func commitRename(for shelf: Shelf) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return
        }
        shelfToRename = nil
        store.renameShelf(id: shelf.id, name: trimmed)
    }

    private func bookCount(for shelf: Shelf) -> Int {
        store.books.filter { $0.shelfIDs.contains(shelf.id) }.count
    }

    private func bookCountText(_ count: Int) -> String {
        switch count {
        case 0:
            return "Aucun livre"
        case 1:
            return "1 livre"
        default:
            return "\(count) livres"
        }
    }
}
