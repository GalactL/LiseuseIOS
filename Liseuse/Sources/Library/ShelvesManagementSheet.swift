import SwiftUI

struct ShelvesManagementSheet: View {
    let store: LibraryStore

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var newShelfName: String = ""
    @State private var shelfToRename: Shelf? = nil
    @State private var renameDraft: String = ""
    @State private var shelfToDelete: Shelf? = nil

    init(store: LibraryStore) {
        self.store = store
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isReducedGlass {
            palette.reducedTransparencyCardBg
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                palette.glassTint
            }
        }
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
            ZStack {
                LiquidGlassCanvasBackground(palette: palette)

                List {
                    Section {
                        HStack(spacing: 10) {
                            TextField("Nouvelle étagère", text: $newShelfName)
                                .foregroundStyle(palette.textPrimary)
                                .submitLabel(.done)
                                .onSubmit {
                                    addShelf()
                                }
                                .accessibilityLabel("Nom de la nouvelle étagère")

                            Button {
                                addShelf()
                            } label: {
                                Text("Ajouter")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(
                                        canCreateShelf
                                            ? palette.accentButtonText
                                            : palette.textSecondary
                                    )
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        Capsule()
                                            .fill(
                                                canCreateShelf
                                                    ? palette.accentButtonBg
                                                    : palette.glassSubtleBg
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!canCreateShelf)
                            .accessibilityHint("Créer une nouvelle étagère dans la bibliothèque")
                        }
                        .padding(.vertical, 2)
                    } header: {
                        Text("Nouvelle étagère")
                            .foregroundStyle(palette.textSecondary)
                    }
                    .listRowBackground(rowBackground)
                    .listRowSeparatorTint(palette.hairline)

                    Section {
                        if store.shelves.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Aucune étagère")
                                    .font(.system(.headline, design: .serif).weight(.medium))
                                    .foregroundStyle(palette.textPrimary)

                                Text("Créez des étagères pour classer vos livres par thème, auteur ou envie de lecture.")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 8)
                            .accessibilityElement(children: .combine)
                        } else {
                            ForEach(store.shelves) { shelf in
                                shelfRow(for: shelf)
                            }
                        }
                    } header: {
                        Text("Vos étagères")
                            .foregroundStyle(palette.textSecondary)
                    }
                    .listRowBackground(rowBackground)
                    .listRowSeparatorTint(palette.hairline)
                }
                .scrollContentBackground(.hidden)
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Étagères")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accentText)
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
        .tint(palette.accentFill)
        .preferredColorScheme(palette.mode.colorScheme)
        .optionalEyeProtectionOverlay(eyeProtection, isDarkSurface: palette.isDark)
    }

    @ViewBuilder
    private func shelfRow(for shelf: Shelf) -> some View {
        let count = bookCount(for: shelf)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shelf.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.textPrimary)

                Text(bookCountText(count))
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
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
                    .foregroundStyle(palette.textSecondary)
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
            .tint(palette.accentFill)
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
