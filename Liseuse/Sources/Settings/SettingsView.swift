import SwiftUI

struct SettingsView: View {
    @Bindable var webSourcesStore: WebSourcesStore

    init(webSourcesStore: WebSourcesStore) {
        self._webSourcesStore = Bindable(wrappedValue: webSourcesStore)
    }

    private var internetArchiveBinding: Binding<Bool> {
        Binding(
            get: { webSourcesStore.isInternetArchiveEnabled },
            set: { enabled in
                webSourcesStore.setInternetArchiveEnabled(enabled)
            }
        )
    }

    private var isErrorAlertPresented: Binding<Bool> {
        Binding(
            get: {
                webSourcesStore.settingsErrorMessage != nil
                    && !webSourcesStore.isKeyMismatch
                    && !webSourcesStore.isWebSourceEditorPresented
            },
            set: { isPresented in
                if !isPresented {
                    webSourcesStore.settingsErrorMessage = nil
                }
            }
        )
    }

    private var configuredSitesSummary: String {
        switch webSourcesStore.webSources.count {
        case 0:
            return "Aucun"
        case 1:
            return "1 site"
        default:
            return "\(webSourcesStore.webSources.count) sites"
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Internet Archive", isOn: internetArchiveBinding)
                    .foregroundStyle(EditorialPalette.encre)
                    .tint(EditorialPalette.encre)
                    .disabled(webSourcesStore.isKeyMismatch)
                    .accessibilityHint("Active ou masque la recherche Internet Archive dans l'onglet Sources")
            } header: {
                Text("Sources publiques intégrées")
            } footer: {
                Text("Rechercher et importer des livres du domaine public en EPUB ou PDF. Aucune requête n'est envoyée automatiquement.")
                    .foregroundStyle(EditorialPalette.pierre)
            }
            .listRowBackground(EditorialPalette.surfaceElevee)

            Section {
                NavigationLink {
                    AuthorizedSourcesSettingsView(store: webSourcesStore)
                } label: {
                    HStack {
                        Text("Sites autorisés")
                            .foregroundStyle(EditorialPalette.encre)

                        Spacer()

                        Text(configuredSitesSummary)
                            .font(.subheadline)
                            .foregroundStyle(EditorialPalette.pierre)
                    }
                }
                .accessibilityLabel("Sites autorisés, \(configuredSitesSummary)")
                .accessibilityHint("Configurer vos sites HTTPS autorisés et les sources francophones recommandées")
            } header: {
                Text("Sites autorisés")
            } footer: {
                Text("Gérez les domaines autorisés dans le navigateur cloisonné et ajoutez en un geste les bibliothèques francophones du domaine public.")
                    .foregroundStyle(EditorialPalette.pierre)
            }
            .listRowBackground(EditorialPalette.surfaceElevee)

            Section("Sécurité et confidentialité") {
                securitySummaryRow(
                    icon: "lock.fill",
                    title: "HTTPS obligatoire",
                    detail: "Les liens HTTP non chiffrés et les adresses locales ou privées sont bloqués automatiquement."
                )

                securitySummaryRow(
                    icon: "safari",
                    title: "Navigateur cloisonné éphémère",
                    detail: "La navigation est limitée à vos domaines autorisés, sans cookies ni historique conservés."
                )

                securitySummaryRow(
                    icon: "lock.shield",
                    title: "Coffre-fort local chiffré AES-GCM",
                    detail: "Vos livres, couvertures et réglages restent chiffrés localement sur cet appareil."
                )

                securitySummaryRow(
                    icon: "hand.raised",
                    title: "Aucune télémétrie",
                    detail: "Aucun compte requis, aucun suivi et aucune requête réseau en arrière-plan."
                )
            }
            .listRowBackground(EditorialPalette.surfaceElevee)
        }
        .scrollContentBackground(.hidden)
        .background(EditorialPalette.papier)
        .navigationTitle(AppSection.reglages.title)
        .toolbarBackground(EditorialPalette.papier, for: .navigationBar)
        .toolbarColorScheme(.light, for: .navigationBar)
        .onAppear {
            webSourcesStore.reload()
        }
        .alert("Action impossible", isPresented: isErrorAlertPresented) {
            Button("OK", role: .cancel) {
                webSourcesStore.settingsErrorMessage = nil
            }
        } message: {
            Text(webSourcesStore.settingsErrorMessage ?? VaultError.ioFailure.localizedDescription)
        }
    }

    private func securitySummaryRow(
        icon: String,
        title: String,
        detail: String
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(EditorialPalette.encre)
                .frame(width: 24, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(EditorialPalette.encre)

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(EditorialPalette.pierre)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}
