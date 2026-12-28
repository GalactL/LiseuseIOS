import SwiftUI

struct BookEditSheet: View {
    let book: Book
    let store: LibraryStore
    var readerTheme: ReadingTheme? = nil
    var onDidRename: ((Book) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    @State private var title: String
    @State private var author: String

    init(
        book: Book,
        store: LibraryStore,
        readerTheme: ReadingTheme? = nil,
        onDidRename: ((Book) -> Void)? = nil
    ) {
        self.book = book
        self.store = store
        self.readerTheme = readerTheme
        self.onDidRename = onDidRename
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author ?? "")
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

    private var accentText: Color {
        readerPalette?.accentText ?? appPalette.accentText
    }

    private var destructiveColor: Color {
        readerPalette?.destructive ?? appPalette.destructive
    }

    private var hairlineColor: Color {
        readerPalette?.hairline ?? appPalette.hairline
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
            ZStack {
                sheetBackground

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("INFORMATIONS")
                            .font(.caption.weight(.semibold))
                            .tracking(0.6)
                            .foregroundStyle(textSecondary)
                            .padding(.horizontal, 8)

                        informationsCard

                        if !canSave {
                            Text("Le titre ne peut pas être vide.")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(destructiveColor)
                                .padding(.horizontal, 8)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Renommer le livre")
            .navigationBarTitleDisplayMode(.inline)
            .modifier(
                BookEditSheetScrollHeaderModifier(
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
                    Button("Enregistrer") {
                        saveChanges()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(canSave ? accentText : textSecondary.opacity(0.5))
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
    private var informationsCard: some View {
        let fields = VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Titre")
                    .font(.caption)
                    .foregroundStyle(textSecondary)

                TextField("Titre", text: $title)
                    .font(.body)
                    .foregroundStyle(textPrimary)
                    .submitLabel(.next)
                    .accessibilityLabel("Titre du livre")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)
                .padding(.leading, 16)

            VStack(alignment: .leading, spacing: 4) {
                Text("Auteur (optionnel)")
                    .font(.caption)
                    .foregroundStyle(textSecondary)

                TextField("Auteur (optionnel)", text: $author)
                    .font(.body)
                    .foregroundStyle(textPrimary)
                    .submitLabel(.done)
                    .onSubmit {
                        if canSave {
                            saveChanges()
                        }
                    }
                    .accessibilityLabel("Auteur du livre")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }

        if let readerPalette {
            fields.readerGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.sectionCard,
                palette: readerPalette
            )
        } else {
            fields.liquidGlassSurface(
                .card,
                cornerRadius: LiquidGlassRadii.sectionCard,
                palette: appPalette
            )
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

        let refreshed = store.books.first(where: { $0.id == book.id }) ?? currentBook
        if store.selectedBookToOpen?.id == book.id {
            store.selectedBookToOpen = refreshed
        }
        onDidRename?(refreshed)
        dismiss()
    }
}

private struct BookEditSheetScrollHeaderModifier: ViewModifier {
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
