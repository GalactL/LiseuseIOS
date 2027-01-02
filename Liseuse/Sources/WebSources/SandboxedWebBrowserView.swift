import Observation
import SwiftUI
import UIKit
import WebKit

enum SandboxedNavigationOutcome: Equatable, Sendable {
    case allow
    case block(reason: String, blockedHost: String?)
    case promptBookImport(url: URL, format: BookFormat)
}

enum SandboxedWebBrowserPolicy {
    static func isDirectBookURL(_ url: URL) -> BookFormat? {
        let ext = url.pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch ext {
        case BookFormat.epub.fileExtension:
            return .epub
        case BookFormat.pdf.fileExtension:
            return .pdf
        default:
            return nil
        }
    }

    static func bookFormat(forMIMEType mimeType: String?) -> BookFormat? {
        guard let mimeType else {
            return nil
        }

        let baseType = mimeType
            .split(separator: ";", maxSplits: 1)
            .first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""

        switch baseType {
        case "application/epub+zip":
            return .epub
        case "application/pdf":
            return .pdf
        default:
            return nil
        }
    }

    static func evaluateNavigationAction(
        url: URL?,
        isMainFrame: Bool,
        allowedHosts: [String]
    ) -> SandboxedNavigationOutcome {
        guard let url else {
            return .block(
                reason: WebSourceError.invalidURL.localizedDescription,
                blockedHost: nil
            )
        }

        if !isMainFrame, url.absoluteString.lowercased() == "about:blank" {
            return .allow
        }

        let validatedURL: URL
        do {
            validatedURL = try URLSecurityValidator.validateHTTPSURL(
                url,
                allowedHosts: allowedHosts
            )
        } catch WebSourceError.blockedDomain(let blockedHost) {
            return .block(
                reason: WebSourceError.blockedDomain(blockedHost).localizedDescription,
                blockedHost: blockedHost
            )
        } catch let webError as WebSourceError {
            return .block(
                reason: webError.localizedDescription,
                blockedHost: normalizedHost(from: url)
            )
        } catch {
            return .block(
                reason: WebSourceError.invalidURL.localizedDescription,
                blockedHost: normalizedHost(from: url)
            )
        }

        if isMainFrame, let format = isDirectBookURL(validatedURL) {
            return .promptBookImport(url: validatedURL, format: format)
        }

        return .allow
    }

    static func evaluateNavigationResponse(
        url: URL?,
        mimeType: String?,
        allowedHosts: [String]
    ) -> SandboxedNavigationOutcome {
        guard let url else {
            return .block(
                reason: WebSourceError.invalidURL.localizedDescription,
                blockedHost: nil
            )
        }

        let validatedURL: URL
        do {
            validatedURL = try URLSecurityValidator.validateHTTPSURL(
                url,
                allowedHosts: allowedHosts
            )
        } catch WebSourceError.blockedDomain(let blockedHost) {
            return .block(
                reason: WebSourceError.downloadRedirectBlocked(blockedHost).localizedDescription,
                blockedHost: blockedHost
            )
        } catch let webError as WebSourceError {
            return .block(
                reason: webError.localizedDescription,
                blockedHost: normalizedHost(from: url)
            )
        } catch {
            return .block(
                reason: WebSourceError.invalidURL.localizedDescription,
                blockedHost: normalizedHost(from: url)
            )
        }

        if let format = bookFormat(forMIMEType: mimeType) ?? isDirectBookURL(validatedURL) {
            return .promptBookImport(url: validatedURL, format: format)
        }

        return .allow
    }

    private static func normalizedHost(from url: URL) -> String? {
        guard let rawHost = url.host, !rawHost.isEmpty else {
            return nil
        }
        let normalized = URLSecurityValidator.normalizeHost(rawHost)
        return normalized.isEmpty ? nil : normalized
    }
}

private struct PendingBrowserBookImport: Equatable {
    let url: URL
    let format: BookFormat

    var displayFileName: String {
        let lastComponent = url.lastPathComponent
        if !lastComponent.isEmpty && lastComponent != "/" {
            return lastComponent.removingPercentEncoding ?? lastComponent
        }
        return "document.\(format.fileExtension)"
    }
}

@MainActor
@Observable
private final class SandboxedBrowserController {
    var currentHost: String
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
    var estimatedProgress: Double = 0.0
    var blockedBannerMessage: String? = nil
    var blockedHost: String? = nil
    var pendingImport: PendingBrowserBookImport? = nil
    var isImportingPendingBook: Bool = false
    var importedBook: Book? = nil
    var importErrorMessage: String? = nil

    @ObservationIgnored weak var webView: WKWebView?

    init(initialHost: String) {
        self.currentHost = initialHost
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reloadOrStop() {
        guard let webView else {
            return
        }
        if webView.isLoading {
            webView.stopLoading()
        } else {
            blockedBannerMessage = nil
            blockedHost = nil
            webView.reload()
        }
    }

    func presentBlock(reason: String, host: String?) {
        blockedHost = host
        blockedBannerMessage = reason
    }

    func clearBlockBanner() {
        blockedHost = nil
        blockedBannerMessage = nil
    }

    func presentBookImport(url: URL, format: BookFormat) {
        pendingImport = PendingBrowserBookImport(url: url, format: format)
        importErrorMessage = nil
        importedBook = nil
    }

    func dismissPendingImport() {
        pendingImport = nil
        importErrorMessage = nil
    }
}

@MainActor
struct SandboxedWebBrowserView: View {
    let source: WebSource
    let store: WebSourcesStore

    @Environment(\.dismiss) private var dismiss
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var controller: SandboxedBrowserController

    init(source: WebSource, store: WebSourcesStore) {
        self.source = source
        self.store = store
        let initialHost = URL(string: source.baseURLString)?.host
            .map(URLSecurityValidator.normalizeHost)
            ?? source.allowedHosts.first
            ?? source.name
        self._controller = State(initialValue: SandboxedBrowserController(initialHost: initialHost))
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: reduceTransparency)
            ?? reduceTransparency
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if controller.isLoading {
                    ProgressView(value: max(0.05, controller.estimatedProgress))
                        .progressViewStyle(.linear)
                        .tint(palette.accentFill)
                        .accessibilityLabel("Chargement de la page")
                }

                if let blockedMessage = controller.blockedBannerMessage {
                    blockedDomainBanner(message: blockedMessage, host: controller.blockedHost)
                }

                SandboxedWKWebViewRepresentable(
                    source: source,
                    controller: controller,
                    canvasColor: UIColor(
                        (appearanceStore?.backgroundPreset ?? .ardoise).color(for: palette.mode)
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let pending = controller.pendingImport {
                    importPromptBar(for: pending)
                } else if let imported = controller.importedBook {
                    importedSuccessBar(for: imported)
                }

                bottomNavigationBar
            }
            .background {
                LiquidGlassCanvasBackground(palette: palette)
            }
            .navigationBarTitleDisplayMode(.inline)
            .liquidGlassScrollHeader(palette: palette)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") {
                        dismiss()
                    }
                    .accessibilityLabel("Fermer le navigateur")
                }

                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .foregroundStyle(palette.accentText)
                                .accessibilityHidden(true)

                            Text(controller.currentHost)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                        }

                        Text(source.name)
                            .font(.caption2)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Connexion HTTPS sécurisée sur \(controller.currentHost), source \(source.name)")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        controller.reloadOrStop()
                    } label: {
                        Image(systemName: controller.isLoading ? "xmark" : "arrow.clockwise")
                    }
                    .accessibilityLabel(controller.isLoading ? "Arrêter le chargement" : "Actualiser la page")
                }
            }
        }
        .tint(palette.accentFill)
        .preferredColorScheme(appearanceStore?.colorScheme ?? .light)
        .eyeProtectionOverlay(eyeProtection, isDarkSurface: appearanceStore?.mode == .dark)
    }

    private func blockedDomainBanner(message: String, host: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.subheadline)
                .foregroundStyle(palette.destructive)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                if let host, !host.isEmpty {
                    Text("Domaine bloqué : \(host)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                } else {
                    Text("Navigation bloquée par sécurité")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                }

                Text(message)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                controller.clearBlockBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer l'alerte de domaine bloqué")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            if isReducedGlass {
                palette.reducedTransparencyCardBg
            } else {
                ZStack {
                    Rectangle().fill(.thinMaterial)
                    palette.destructiveTintBg
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
        }
    }

    private func importPromptBar(for pending: PendingBrowserBookImport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(pending.format.displayName)
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(palette.accentText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(palette.accentTintBg)
                    )

                Text(pending.displayFileName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    controller.dismissPendingImport()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controller.isImportingPendingBook)
                .accessibilityLabel("Ignorer le fichier détecté")
            }

            if let importError = controller.importErrorMessage {
                Text(importError)
                    .font(.caption)
                    .foregroundStyle(palette.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task {
                    await importPendingBook(pending)
                }
            } label: {
                HStack(spacing: 8) {
                    if controller.isImportingPendingBook {
                        ProgressView()
                            .tint(palette.accentButtonText)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "arrow.down.doc")
                            .accessibilityHidden(true)
                    }

                    Text(
                        controller.isImportingPendingBook
                            ? "Import en cours…"
                            : "Importer dans la liseuse"
                    )
                    .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(palette.accentButtonText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: LiquidGlassRadii.input, style: .continuous)
                        .fill(palette.accentButtonBg)
                )
            }
            .buttonStyle(.plain)
            .disabled(controller.isImportingPendingBook)
            .accessibilityHint("Télécharge ce livre via HTTPS et l'ajoute à votre coffre-fort chiffré")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            barSurfaceBackground(tint: palette.glassElevatedTint, reduced: palette.reducedTransparencyCardBg)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
        }
    }

    private func importedSuccessBar(for book: Book) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(palette.accentFill)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Livre ajouté à votre bibliothèque")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)

                Text(book.title)
                    .font(.caption)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                dismiss()
                store.openImportedBook(book)
            } label: {
                Text("Ouvrir dans la bibliothèque")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentButtonText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(palette.accentButtonBg)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            barSurfaceBackground(tint: palette.glassElevatedTint, reduced: palette.reducedTransparencyCardBg)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
        }
    }

    private var bottomNavigationBar: some View {
        HStack(spacing: 24) {
            Button {
                controller.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .frame(minWidth: 44, minHeight: 40)
            }
            .disabled(!controller.canGoBack)
            .accessibilityLabel("Page précédente")

            Button {
                controller.goForward()
            } label: {
                Image(systemName: "chevron.forward")
                    .frame(minWidth: 44, minHeight: 40)
            }
            .disabled(!controller.canGoForward)
            .accessibilityLabel("Page suivante")

            Spacer()

            Label("Session éphémère", systemImage: "eye.slash")
                .font(.caption)
                .foregroundStyle(palette.textSecondary)
                .accessibilityLabel("Navigation cloisonnée éphémère sans cookies conservés")

            Spacer()

            Button {
                controller.reloadOrStop()
            } label: {
                Image(systemName: controller.isLoading ? "xmark" : "arrow.clockwise")
                    .frame(minWidth: 44, minHeight: 40)
            }
            .accessibilityLabel(controller.isLoading ? "Arrêter le chargement" : "Actualiser")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background {
            barSurfaceBackground(tint: palette.glassNavTint, reduced: palette.reducedTransparencyNavBg)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
        }
    }

    @ViewBuilder
    private func barSurfaceBackground(tint: Color, reduced: Color) -> some View {
        if isReducedGlass {
            reduced
        } else {
            ZStack {
                Rectangle().fill(.regularMaterial)
                tint
            }
        }
    }

    private func importPendingBook(_ pending: PendingBrowserBookImport) async {
        guard !controller.isImportingPendingBook else {
            return
        }

        controller.isImportingPendingBook = true
        controller.importErrorMessage = nil
        defer {
            controller.isImportingPendingBook = false
        }

        if let imported = await store.downloadAndImport(
            from: pending.url,
            allowedHosts: source.allowedHosts,
            isolateBrowserFeedback: true
        ) {
            controller.pendingImport = nil
            controller.importedBook = imported
        } else {
            controller.importErrorMessage = store.browserErrorMessage
                ?? WebSourceError.networkFailure.localizedDescription
            store.browserErrorMessage = nil
        }
    }
}

@MainActor
private struct SandboxedWKWebViewRepresentable: UIViewRepresentable {
    let source: WebSource
    let controller: SandboxedBrowserController
    let canvasColor: UIColor

    init(source: WebSource, controller: SandboxedBrowserController, canvasColor: UIColor) {
        self.source = source
        self.controller = controller
        self.canvasColor = canvasColor
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            allowedHosts: source.allowedHosts,
            controller: controller
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = canvasColor
        webView.scrollView.showsVerticalScrollIndicator = false

        controller.webView = webView
        context.coordinator.observe(webView: webView)

        do {
            let initialURL = try URLSecurityValidator.validateHTTPSURL(
                source.baseURLString,
                allowedHosts: source.allowedHosts
            )
            var request = URLRequest(url: initialURL)
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.httpShouldHandleCookies = false
            webView.load(request)
        } catch WebSourceError.blockedDomain(let host) {
            controller.presentBlock(
                reason: WebSourceError.blockedDomain(host).localizedDescription,
                host: host
            )
        } catch {
            controller.presentBlock(
                reason: (error as? LocalizedError)?.errorDescription
                    ?? WebSourceError.invalidURL.localizedDescription,
                host: URL(string: source.baseURLString)?.host
                    .map(URLSecurityValidator.normalizeHost)
            )
        }

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.allowedHosts = source.allowedHosts
        uiView.backgroundColor = canvasColor
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var allowedHosts: [String]
        private let controller: SandboxedBrowserController
        private var observations: [NSKeyValueObservation] = []

        init(allowedHosts: [String], controller: SandboxedBrowserController) {
            self.allowedHosts = allowedHosts
            self.controller = controller
            super.init()
        }

        func observe(webView: WKWebView) {
            observations = [
                webView.observe(\.canGoBack, options: [.initial, .new]) { [weak controller] observed, _ in
                    Task { @MainActor in
                        controller?.canGoBack = observed.canGoBack
                    }
                },
                webView.observe(\.canGoForward, options: [.initial, .new]) { [weak controller] observed, _ in
                    Task { @MainActor in
                        controller?.canGoForward = observed.canGoForward
                    }
                },
                webView.observe(\.isLoading, options: [.initial, .new]) { [weak controller] observed, _ in
                    Task { @MainActor in
                        controller?.isLoading = observed.isLoading
                    }
                },
                webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak controller] observed, _ in
                    Task { @MainActor in
                        controller?.estimatedProgress = observed.estimatedProgress
                    }
                },
                webView.observe(\.url, options: [.initial, .new]) { [weak controller] observed, _ in
                    Task { @MainActor in
                        if let host = observed.url?.host, !host.isEmpty {
                            controller?.currentHost = URLSecurityValidator.normalizeHost(host)
                        }
                    }
                }
            ]
        }

        func teardown() {
            for observation in observations {
                observation.invalidate()
            }
            observations.removeAll()
            controller.webView = nil
        }

        // MARK: - WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            let outcome = SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: navigationAction.request.url,
                isMainFrame: isMainFrame,
                allowedHosts: allowedHosts
            )

            switch outcome {
            case .allow:
                if isMainFrame {
                    controller.clearBlockBanner()
                }
                decisionHandler(.allow)
            case .block(let reason, let blockedHost):
                if isMainFrame || navigationAction.navigationType == .linkActivated {
                    controller.presentBlock(reason: reason, host: blockedHost)
                }
                VaultLogger.warning("Blocked navigation outside authorized hosts in sandboxed browser")
                decisionHandler(.cancel)
            case .promptBookImport(let url, let format):
                controller.presentBookImport(url: url, format: format)
                decisionHandler(.cancel)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            let outcome = SandboxedWebBrowserPolicy.evaluateNavigationResponse(
                url: navigationResponse.response.url,
                mimeType: navigationResponse.response.mimeType,
                allowedHosts: allowedHosts
            )

            switch outcome {
            case .allow:
                decisionHandler(.allow)
            case .block(let reason, let blockedHost):
                controller.presentBlock(reason: reason, host: blockedHost)
                VaultLogger.warning("Blocked response outside authorized hosts in sandboxed browser")
                decisionHandler(.cancel)
            case .promptBookImport(let url, let format):
                controller.presentBookImport(url: url, format: format)
                decisionHandler(.cancel)
            }
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            let nsError = error as NSError
            if nsError.code == NSURLErrorCancelled ||
                (nsError.domain == "WebKitErrorDomain" && nsError.code == 102) {
                return
            }
            if controller.blockedBannerMessage == nil {
                controller.presentBlock(
                    reason: WebSourceError.networkFailure.localizedDescription,
                    host: nil
                )
            }
            VaultLogger.error("Provisional navigation failed in sandboxed browser", code: "browser_provisional_fail")
        }

        // MARK: - WKUIDelegate

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let outcome = SandboxedWebBrowserPolicy.evaluateNavigationAction(
                url: navigationAction.request.url,
                isMainFrame: true,
                allowedHosts: allowedHosts
            )

            switch outcome {
            case .allow:
                controller.clearBlockBanner()
                webView.load(navigationAction.request)
            case .block(let reason, let blockedHost):
                controller.presentBlock(reason: reason, host: blockedHost)
                VaultLogger.warning("Blocked popup navigation in sandboxed browser")
            case .promptBookImport(let url, let format):
                controller.presentBookImport(url: url, format: format)
            }

            return nil
        }
    }
}
