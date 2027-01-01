import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

struct SyncSettingsView: View {
    @Bindable var syncStore: SyncStore

    @Environment(AppAppearanceStore.self) private var appearanceStore
    @Environment(\.tabBarScrollClearance) private var tabBarScrollClearance
    @Environment(\.isFloatingTabBarVisible) private var isFloatingTabBarVisible

    @State private var serverURLInput: String = ""
    @State private var accessTokenInput: String = ""
    @State private var secretKeyInput: String = ""
    @State private var isSecretKeyVisible: Bool = false
    @State private var isConnecting: Bool = false
    @State private var setupErrorMessage: String? = nil
    @State private var feedbackBannerMessage: String? = nil

    @State private var isQRScannerPresented: Bool = false
    @State private var isQRRevealConfirmPresented: Bool = false
    @State private var pairingURIForQRSheet: String? = nil
    @State private var isCopySecretConfirmPresented: Bool = false
    @State private var isDisconnectConfirmPresented: Bool = false
    @State private var isResetRemoteConfirmPresented: Bool = false

    private var palette: LiquidGlassPalette {
        appearanceStore.palette
    }

    private var lastSyncedFormatted: String {
        guard let lastSyncedAt = syncStore.lastSyncedAt else {
            return "Jamais"
        }
        return lastSyncedAt.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(Locale(identifier: "fr_FR"))
        )
    }

    private var canConnect: Bool {
        !isConnecting
            && !serverURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !accessTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !secretKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let feedbackBannerMessage {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accentText)
                        Text(feedbackBannerMessage)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.innerRow, palette: palette)
                }

                if syncStore.isConfigured {
                    connectedStatusCard
                    connectedActionsCard
                    dangerZoneCard
                } else {
                    setupCard
                    qrScanCard
                }

                privacyNoteCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, isFloatingTabBarVisible ? tabBarScrollClearance : 28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background {
            LiquidGlassCanvasBackground(palette: palette)
        }
        .navigationTitle("Synchronisation")
        .navigationBarTitleDisplayMode(.inline)
        .liquidGlassScrollHeader(palette: palette)
        .sheet(isPresented: $isQRScannerPresented) {
            SyncQRScannerView { scannedURI in
                connectWithPairingURI(scannedURI)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { pairingURIForQRSheet != nil },
                set: { if !$0 { pairingURIForQRSheet = nil } }
            )
        ) {
            if let uri = pairingURIForQRSheet {
                SyncPairingQRDisplaySheet(uri: uri)
            }
        }
        .confirmationDialog(
            "Afficher le QR code d'appairage ?",
            isPresented: $isQRRevealConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Afficher le QR code") {
                revealPairingQRCode()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Ce QR code contient votre jeton d'accès serveur et votre clé secrète de chiffrement. Assurez-vous que personne ne regarde votre écran.")
        }
        .confirmationDialog(
            "Copier la clé secrète ?",
            isPresented: $isCopySecretConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Copier dans le presse-papiers") {
                copyStoredSecretKey()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Votre clé secrète permet de déchiffrer toute votre bibliothèque synchronisée. Ne la partagez jamais.")
        }
        .confirmationDialog(
            "Déconnecter cet appareil ?",
            isPresented: $isDisconnectConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Déconnecter", role: .destructive) {
                syncStore.disconnect()
                showFeedback("Synchronisation déconnectée. Vos livres locaux restent intacts.")
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("La synchronisation sera désactivée sur cet appareil. Tous vos livres téléchargés localement resteront intacts.")
        }
        .confirmationDialog(
            "Réinitialiser le coffre distant ?",
            isPresented: $isResetRemoteConfirmPresented,
            titleVisibility: .visible
        ) {
            Button("Réinitialiser le coffre distant", role: .destructive) {
                resetRemoteVault()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Toutes les données chiffrées stockées sur votre serveur VPS seront effacées puis recréées à partir de la bibliothèque de cet appareil. Vos autres appareils devront être reconnectés.")
        }
    }

    // MARK: - Setup Form (Disconnected)

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Serveur VPS chiffré de bout en bout")

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Adresse HTTPS du serveur")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)

                    TextField("https://sync.exemple.fr", text: $serverURLInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body)
                        .padding(12)
                        .background(inputBackground)
                        .overlay(inputBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Jeton d'accès serveur")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.textPrimary)

                    SecureField("Jeton Bearer configuré sur le VPS", text: $accessTokenInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body)
                        .padding(12)
                        .background(inputBackground)
                        .overlay(inputBorder)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Clé secrète de chiffrement")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.textPrimary)

                        Spacer()

                        Button {
                            isSecretKeyVisible.toggle()
                        } label: {
                            Image(systemName: isSecretKeyVisible ? "eye.slash" : "eye")
                                .font(.subheadline)
                                .foregroundStyle(palette.accentText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isSecretKeyVisible ? "Masquer la clé secrète" : "Afficher la clé secrète")
                    }

                    Group {
                        if isSecretKeyVisible {
                            TextField("Clé secrète ou phrase secrète", text: $secretKeyInput)
                                .font(.footnote.monospaced())
                        } else {
                            SecureField("Clé secrète ou phrase secrète", text: $secretKeyInput)
                                .font(.body)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(inputBackground)
                    .overlay(inputBorder)

                    HStack(spacing: 10) {
                        Button {
                            if let generated = try? SyncCrypto.generateSyncSecretKey() {
                                secretKeyInput = generated
                                isSecretKeyVisible = true
                                setupErrorMessage = nil
                            }
                        } label: {
                            Label("Générer une clé", systemImage: "key.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accentText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(palette.accentTintBg)
                                )
                        }
                        .buttonStyle(.plain)

                        if !secretKeyInput.isEmpty {
                            Button {
                                UIPasteboard.general.string = secretKeyInput
                                showFeedback("Clé secrète copiée dans le presse-papiers.")
                            } label: {
                                Label("Copier", systemImage: "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(palette.glassSubtleBg)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Conservez cette clé secrète en lieu sûr (gestionnaire de mots de passe) : le serveur VPS ne la reçoit jamais et aucune récupération n'est possible sans elle.")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let setupErrorMessage {
                    Text(setupErrorMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    connectManually()
                } label: {
                    HStack(spacing: 8) {
                        if isConnecting {
                            ProgressView()
                                .tint(palette.accentButtonText)
                        }
                        Text(isConnecting ? "Connexion en cours…" : "Connecter et synchroniser")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentButtonText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.accentButtonBg)
                    )
                    .liquidGlassAccentCapsuleRim(palette: palette)
                }
                .buttonStyle(.plain)
                .disabled(!canConnect)
                .opacity(canConnect ? 1.0 : 0.5)
            }
            .padding(16)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private var qrScanCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Appairage rapide")

            Button {
                setupErrorMessage = nil
                isQRScannerPresented = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.title3)
                        .foregroundStyle(palette.accentText)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scanner un QR code d'appairage")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("Lier cet iPhone ou iPad depuis un autre appareil déjà configuré.")
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isConnecting)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    // MARK: - Connected Views

    private var connectedStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("État de la synchronisation")

            VStack(alignment: .leading, spacing: 12) {
                statusRow(title: "Statut", value: syncStore.status.displayLabel, isAccent: syncStore.status == .idle)
                hairlineDivider
                statusRow(title: "Serveur", value: syncStore.serverUrl)
                hairlineDivider
                statusRow(title: "Dernière synchronisation", value: lastSyncedFormatted)
                hairlineDivider
                statusRow(title: "Appareil", value: syncStore.deviceName)

                if let error = syncStore.lastErrorMessage {
                    hairlineDivider
                    Text(error)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    Task {
                        await syncStore.syncNow()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if syncStore.status == .syncing {
                            ProgressView()
                                .tint(palette.accentButtonText)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(syncStore.status == .syncing ? "Synchronisation…" : "Synchroniser maintenant")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentButtonText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.accentButtonBg)
                    )
                    .liquidGlassAccentCapsuleRim(palette: palette)
                }
                .buttonStyle(.plain)
                .disabled(syncStore.status == .syncing)
                .padding(.top, 4)
            }
            .padding(16)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private var connectedActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Partage entre vos appareils")

            VStack(spacing: 0) {
                Button {
                    isQRRevealConfirmPresented = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode")
                            .font(.body)
                            .foregroundStyle(palette.accentText)
                            .frame(width: 24)

                        Text("Afficher le QR code d'appairage")
                            .font(.body)
                            .foregroundStyle(palette.textPrimary)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                hairlineDivider
                    .padding(.leading, 52)

                Button {
                    isCopySecretConfirmPresented = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "key")
                            .font(.body)
                            .foregroundStyle(palette.accentText)
                            .frame(width: 24)

                        Text("Copier la clé secrète")
                            .font(.body)
                            .foregroundStyle(palette.textPrimary)

                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private var dangerZoneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("Gestion du compte local")

            VStack(spacing: 10) {
                Button {
                    isDisconnectConfirmPresented = true
                } label: {
                    Text("Déconnecter")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.glassSubtleBg)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(palette.hairline, lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    isResetRemoteConfirmPresented = true
                } label: {
                    Text("Réinitialiser le coffre distant")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.destructive)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.destructiveTintBg)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(palette.destructive.opacity(0.32), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
        }
    }

    private var privacyNoteCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.subheadline)
                .foregroundStyle(palette.accentText)
                .padding(.top, 2)

            Text("Chiffrement de bout en bout AES-256-GCM : vos livres, couvertures, positions de lecture, marque-pages et statistiques sont chiffrés sur votre appareil avant tout envoi. Les préférences d'affichage (thème, police, confort visuel) restent propres à chaque appareil.")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.sectionCard, palette: palette)
    }

    // MARK: - Actions

    private func connectManually() {
        setupErrorMessage = nil
        isConnecting = true
        let url = serverURLInput
        let token = accessTokenInput
        let secret = secretKeyInput

        Task {
            defer { isConnecting = false }
            do {
                try await syncStore.setupNewVaultOrConnect(
                    serverUrl: url,
                    accessToken: token,
                    syncSecretKey: secret
                )
                accessTokenInput = ""
                secretKeyInput = ""
                showFeedback("Synchronisation activée avec succès.")
            } catch {
                setupErrorMessage = (error as? LocalizedError)?.errorDescription
                    ?? "Impossible de se connecter au serveur de synchronisation."
            }
        }
    }

    private func connectWithPairingURI(_ uri: String) {
        setupErrorMessage = nil
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await syncStore.pairFromURI(uri)
                showFeedback("Appareil lié et synchronisé.")
            } catch {
                setupErrorMessage = (error as? LocalizedError)?.errorDescription
                    ?? "Impossible d'appairer cet appareil."
            }
        }
    }

    private func revealPairingQRCode() {
        do {
            pairingURIForQRSheet = try syncStore.makePairingURI()
        } catch {
            showFeedback((error as? LocalizedError)?.errorDescription ?? "Impossible de générer le QR code.")
        }
    }

    private func copyStoredSecretKey() {
        if let secret = (try? syncStore.loadStoredSecretKey()) ?? nil, !secret.isEmpty {
            UIPasteboard.general.string = secret
            showFeedback("Clé secrète copiée dans le presse-papiers.")
        }
    }

    private func resetRemoteVault() {
        isConnecting = true
        Task {
            defer { isConnecting = false }
            do {
                try await syncStore.resetRemoteVaultAndResync()
                showFeedback("Coffre distant réinitialisé et resynchronisé.")
            } catch {
                showFeedback((error as? LocalizedError)?.errorDescription ?? "Impossible de réinitialiser le coffre distant.")
            }
        }
    }

    private func showFeedback(_ message: String) {
        feedbackBannerMessage = message
    }

    // MARK: - Helpers

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(0.5)
            .foregroundStyle(palette.textSecondary)
            .textCase(.uppercase)
            .padding(.horizontal, 4)
    }

    private func statusRow(title: String, value: String, isAccent: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary)

            Spacer(minLength: 8)

            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isAccent ? palette.accentText : palette.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 0.5)
    }

    private var inputBackground: some View {
        RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
            .fill(palette.glassSubtleBg)
    }

    private var inputBorder: some View {
        RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
            .strokeBorder(palette.hairline, lineWidth: 0.75)
    }
}

private struct SyncPairingQRDisplaySheet: View {
    let uri: String

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LiquidGlassCanvasBackground(palette: palette)

                ScrollView {
                    VStack(spacing: 18) {
                        if let qrImage = Self.generateQRCode(from: uri) {
                            Image(uiImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 240, height: 240)
                                .padding(16)
                                .background(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(Color.white)
                                )
                                .shadow(color: palette.shadowColor, radius: 10, x: 0, y: 4)
                                .accessibilityLabel("QR code d'appairage Liseuse")
                        }

                        Text("Scannez ce QR code depuis votre autre appareil Liseuse (iPhone, iPad ou Windows) pour partager la configuration chiffrée.")
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            UIPasteboard.general.string = uri
                        } label: {
                            Label("Copier le lien d'appairage", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accentText)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(palette.accentTintBg)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(24)
                    .liquidGlassSurface(.card, cornerRadius: LiquidGlassRadii.heroCard, palette: palette)
                    .padding(20)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("QR code d'appairage")
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(palette.accentFill)
        .preferredColorScheme(palette.mode.colorScheme)
    }

    private static func generateQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else {
            return nil
        }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
