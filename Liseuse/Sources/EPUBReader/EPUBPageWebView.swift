import SwiftUI
import UIKit
import WebKit

/// 100%-offline sandboxed `WKWebView` surface for paginated EPUB reading with
/// CSS multi-column horizontal pagination, live reflow preserving reading position,
/// and Kindle-style 25/50/25 taps and horizontal swipes.
struct EPUBPageWebView: UIViewRepresentable {
    nonisolated static let pageTurnTransitionDuration: TimeInterval = 0.09

    let state: EPUBReaderState
    let session: DecryptedEPUBSession?
    let chapterIndex: Int
    let chapterProgressFraction: Double
    let currentPageInChapter: Int
    let totalPagesInChapter: Int
    let pendingChapterLoadStartsAtEnd: Bool
    let typography: EPUBTypographySettings
    let isPinchingFontSize: Bool
    let previousPageTrigger: Int
    let pendingFragmentJump: EPUBFragmentJumpRequest?
    let pendingSearchHighlight: EPUBSearchHighlightRequest?
    let onRequestDictionaryLookup: (@MainActor (String) -> Void)?

    @MainActor
    init(state: EPUBReaderState, twoColumns: Bool) {
        self.init(
            state: state,
            twoColumns: twoColumns,
            previousPageTrigger: 0,
            onRequestDictionaryLookup: nil
        )
    }

    @MainActor
    init(
        state: EPUBReaderState,
        twoColumns: Bool,
        previousPageTrigger: Int,
        onRequestDictionaryLookup: (@MainActor (String) -> Void)? = nil
    ) {
        self.state = state
        self.session = state.session
        self.chapterIndex = state.currentChapterIndex
        self.chapterProgressFraction = state.chapterProgressFraction
        self.currentPageInChapter = state.currentPageInChapter
        self.totalPagesInChapter = state.totalPagesInChapter
        self.pendingChapterLoadStartsAtEnd = state.pendingChapterLoadStartsAtEnd
        self.typography = state.typographySettings(twoColumns: twoColumns)
        self.isPinchingFontSize = state.isPinchingFontSize
        self.previousPageTrigger = previousPageTrigger
        self.pendingFragmentJump = state.pendingFragmentJump
        self.pendingSearchHighlight = state.pendingSearchHighlight
        self.onRequestDictionaryLookup = onRequestDictionaryLookup
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            state: state,
            typography: typography,
            onRequestDictionaryLookup: onRequestDictionaryLookup
        )
    }

    func makeUIView(context: Context) -> EPUBPageContainerView {
        let coordinator = context.coordinator

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = false
        configuration.dataDetectorTypes = []
        configuration.setURLSchemeHandler(
            coordinator.schemeHandler,
            forURLScheme: EPUBResourceRequestPolicy.scheme
        )

        let webView = EPUBDictionaryWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false

        let scrollView = webView.scrollView
        scrollView.isScrollEnabled = false
        scrollView.bounces = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.pinchGestureRecognizer?.isEnabled = false

        let container = EPUBPageContainerView(webView: webView)
        coordinator.attach(to: container)
        coordinator.apply(
            session: session,
            chapterIndex: chapterIndex,
            chapterProgressFraction: chapterProgressFraction,
            pendingChapterLoadStartsAtEnd: pendingChapterLoadStartsAtEnd,
            typography: typography,
            previousPageTrigger: previousPageTrigger,
            pendingFragmentJump: pendingFragmentJump,
            pendingSearchHighlight: pendingSearchHighlight
        )

        return container
    }

    func updateUIView(_ uiView: EPUBPageContainerView, context: Context) {
        context.coordinator.updateStateReference(state)
        context.coordinator.onRequestDictionaryLookup = onRequestDictionaryLookup
        context.coordinator.apply(
            session: session,
            chapterIndex: chapterIndex,
            chapterProgressFraction: chapterProgressFraction,
            pendingChapterLoadStartsAtEnd: pendingChapterLoadStartsAtEnd,
            typography: typography,
            previousPageTrigger: previousPageTrigger,
            pendingFragmentJump: pendingFragmentJump,
            pendingSearchHighlight: pendingSearchHighlight
        )
    }

    static func dismantleUIView(_ uiView: EPUBPageContainerView, coordinator: Coordinator) {
        coordinator.tearDown()
    }
}

// MARK: - Dictionary WebView Subclass

final class EPUBDictionaryWebView: WKWebView {
    private static let defineActionIdentifier = UIAction.Identifier("com.galactl.liseuse.epub.define")
    private static let defineMenuIdentifier = UIMenu.Identifier("com.galactl.liseuse.epub.defineMenu")

    var canDefineCurrentSelection: Bool = false
    var onDefineSelectedText: (@MainActor () -> Void)?

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context,
              canDefineCurrentSelection,
              onDefineSelectedText != nil,
              builder.menu(for: Self.defineMenuIdentifier) == nil else {
            return
        }

        let defineAction = UIAction(
            title: "Définir",
            image: UIImage(systemName: "book.closed"),
            identifier: Self.defineActionIdentifier
        ) { [weak self] _ in
            self?.onDefineSelectedText?()
        }

        let defineMenu = UIMenu(
            title: "",
            identifier: Self.defineMenuIdentifier,
            options: .displayInline,
            children: [defineAction]
        )

        if builder.menu(for: .lookup) != nil {
            builder.insertChild(defineMenu, atStartOfMenu: .lookup)
        } else if builder.menu(for: .standardEdit) != nil {
            builder.insertChild(defineMenu, atStartOfMenu: .standardEdit)
        } else {
            builder.insertChild(defineMenu, atStartOfMenu: .root)
        }
    }
}

// MARK: - Container View

final class EPUBPageContainerView: UIView {
    let webView: WKWebView
    var onLayoutSizeChange: ((CGSize) -> Void)?

    private var lastReportedSize: CGSize = .zero
    private var lastReportedSafeAreaInsets: UIEdgeInsets = .zero

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        configureHierarchy()
    }

    required init?(coder: NSCoder) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(coder: coder)
        configureHierarchy()
    }

    private func configureHierarchy() {
        backgroundColor = .clear
        webView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(webView)

        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    var stableContentInsets: UIEdgeInsets {
        let windowInsets = window?.safeAreaInsets ?? safeAreaInsets
        let topPad = max(windowInsets.top, 28)
        let bottomPad = max(windowInsets.bottom + 36, 48)
        let horizontalSafe = max(windowInsets.left, windowInsets.right)
        return UIEdgeInsets(
            top: topPad,
            left: horizontalSafe,
            bottom: bottomPad,
            right: horizontalSafe
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let currentSize = bounds.size
        guard currentSize.width > 1, currentSize.height > 1 else {
            return
        }
        let currentInsets = stableContentInsets
        if abs(currentSize.width - lastReportedSize.width) > 0.5
            || abs(currentSize.height - lastReportedSize.height) > 0.5
            || currentInsets != lastReportedSafeAreaInsets {
            lastReportedSize = currentSize
            lastReportedSafeAreaInsets = currentInsets
            onLayoutSizeChange?(currentSize)
        }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        let currentSize = bounds.size
        guard currentSize.width > 1, currentSize.height > 1 else {
            return
        }
        let currentInsets = stableContentInsets
        if currentInsets != lastReportedSafeAreaInsets {
            lastReportedSafeAreaInsets = currentInsets
            onLayoutSizeChange?(currentSize)
        }
    }
}

// MARK: - Weak Script Message Handler

@MainActor
private final class WeakEPUBScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: (any WKScriptMessageHandler)?

    init(delegate: any WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Coordinator

extension EPUBPageWebView {
    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate, WKScriptMessageHandler {
        @MainActor
        private final class TapHitTestBox {
            struct Result {
                let isLink: Bool
                let hasSelection: Bool
            }

            private var result: Result?
            private var pendingAction: (@MainActor (Result) -> Void)?

            func resolve(_ value: Result) {
                guard result == nil else {
                    return
                }
                result = value
                let action = pendingAction
                pendingAction = nil
                action?(value)
            }

            func whenReady(_ action: @escaping @MainActor (Result) -> Void) {
                if let result {
                    action(result)
                } else {
                    pendingAction = action
                }
            }

            func cancel() {
                pendingAction = nil
            }
        }

        private static let offlineRuleListIdentifier = "com.galactl.liseuse.epub.offline-blocklist"
        private static let selectionMessageName = "liseuseSelection"
        private static let selectionDismissSuppressionWindow: TimeInterval = 0.45
        private static let transientSelectionSuppressionWindow: TimeInterval = 0.35
        private static let maxContentProcessCrashRecoveries = 3
        private static let crashRecoveryCooldownSeconds: TimeInterval = 10.0
        private static let pinchPreviewDeltaThreshold: Double = 0.015
        private static let offlineRuleListJSON = """
        [
          {"trigger":{"url-filter":"^https?://.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^wss?://.*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^ftp://.*"},"action":{"type":"block"}}
        ]
        """
        private static var cachedOfflineRuleList: WKContentRuleList?

        var state: EPUBReaderState
        let schemeHandler: EPUBURLSchemeHandler
        var onRequestDictionaryLookup: (@MainActor (String) -> Void)?

        private weak var containerView: EPUBPageContainerView?
        private weak var webView: WKWebView?

        private var singleTapRecognizer: UITapGestureRecognizer?
        private var swipeLeftRecognizer: UISwipeGestureRecognizer?
        private var swipeRightRecognizer: UISwipeGestureRecognizer?
        private var pinchRecognizer: UIPinchGestureRecognizer?
        private let tapResolver = FastReaderTapResolver()
        private var interactionGeneration: UInt64 = 0
        private var latestTapToken: UInt64 = 0

        private var pinchBaseFontSize: Double = ReaderPreferences.default.fontSizePoints
        private var pinchExitedDeadZone: Bool = false
        private var lastPinchSnappedSize: Double = ReaderPreferences.default.fontSizePoints
        private var lastHapticFontSize: Double = ReaderPreferences.default.fontSizePoints
        private var lastAppliedPinchPreviewScale: Double = 1.0
        private let pinchImpactFeedback = UIImpactFeedbackGenerator(style: .light)
        private var pendingLoadIsUserNavigation: Bool = false
        private var contentProcessCrashRecoveryCount: Int = 0
        private var lastContentProcessCrashAt: Date? = nil

        private var chapterHasLinks: Bool = true
        private var cachedLinkRects: [CGRect] = []
        private var linkRectsOverflow: Bool = false

        private weak var loadedSession: DecryptedEPUBSession?
        private var loadedChapterIndex: Int?
        private var currentlyLoadingChapterPath: String?
        private var currentTypography: EPUBTypographySettings

        private var isContentRuleListReady: Bool = false
        private var pendingChapterReloadAfterRuleList: Bool = false
        private var isChapterLoaded: Bool = false
        private var needsInitialPaginationAfterLayout: Bool = false

        private var currentPageIndex: Int = 0
        private var totalPages: Int = 1
        private var currentPageStride: Double = 320.0
        private var reflowAnchorFraction: Double = 0.0
        private var lastReportedFraction: Double? = nil

        private var pendingTargetFraction: Double = 0.0
        private var pendingStartAtEnd: Bool = false
        private var pendingFragment: String? = nil
        private var pendingFragmentJumpID: UUID? = nil
        private var lastHandledFragmentJumpID: UUID? = nil

        private var pendingHighlight: EPUBSearchHighlightRequest? = nil
        private var lastHandledSearchHighlightID: UUID? = nil
        private var highlightCleanupTask: Task<Void, Never>? = nil

        private var lastPreviousPageTrigger: Int = 0
        private var loadGeneration: UInt64 = 0
        private var hasActiveDOMSelection: Bool = false
        private var lastSelectionClearedAt: Date? = nil
        private var suppressTransientSelectionUntil: Date? = nil
        private var hadSelectionAtSingleTapTouchDown: Bool = false
        private var hadRecentlyClearedSelectionAtTouchDown: Bool = false

        init(
            state: EPUBReaderState,
            typography: EPUBTypographySettings,
            onRequestDictionaryLookup: (@MainActor (String) -> Void)? = nil
        ) {
            self.state = state
            self.currentTypography = typography
            self.onRequestDictionaryLookup = onRequestDictionaryLookup
            self.schemeHandler = EPUBURLSchemeHandler(session: state.session, typography: typography)
            super.init()
        }

        func attach(to container: EPUBPageContainerView) {
            self.containerView = container
            self.webView = container.webView

            container.webView.navigationDelegate = self
            container.webView.uiDelegate = self
            let weakHandler = WeakEPUBScriptMessageHandler(delegate: self)
            container.webView.configuration.userContentController.add(
                weakHandler,
                contentWorld: .defaultClient,
                name: Self.selectionMessageName
            )
            if let dictionaryWebView = container.webView as? EPUBDictionaryWebView {
                dictionaryWebView.onDefineSelectedText = { [weak self] in
                    self?.handleDefineSelectedText()
                }
            }

            container.onLayoutSizeChange = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleLayoutSizeChange()
                }
            }

            installGestureRecognizers(on: container.webView)
            installOfflineContentRuleList(on: container.webView)
            wireDirectPreviousPageHandler()
        }

        func updateStateReference(_ newState: EPUBReaderState) {
            if state !== newState {
                state.onDirectPreviousPageTap = nil
                state = newState
            }
            wireDirectPreviousPageHandler()
        }

        private func wireDirectPreviousPageHandler() {
            state.onDirectPreviousPageTap = { [weak self] in
                guard let self else {
                    return false
                }
                return self.handleImmediateLeftEdgePreviousPage()
            }
        }

        private func handleImmediateLeftEdgePreviousPage() -> Bool {
            guard isChapterLoaded, !state.isPinchingFontSize else {
                return false
            }
            cancelPendingTaps()
            if shouldSuppressPageTurnForSelection() {
                Task { @MainActor [weak self] in
                    await self?.clearDOMSelection()
                }
                return true
            }
            if state.isHUDVisible {
                state.isHUDVisible = false
            }
            turnToPreviousPage()
            return true
        }

        func tearDown() {
            state.onDirectPreviousPageTap = nil
            cancelPendingTaps()
            loadGeneration &+= 1
            highlightCleanupTask?.cancel()
            highlightCleanupTask = nil
            pendingHighlight = nil
            pendingFragmentJumpID = nil
            containerView?.onLayoutSizeChange = nil

            if let webView {
                (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                (webView as? EPUBDictionaryWebView)?.onDefineSelectedText = nil
                webView.configuration.userContentController.removeScriptMessageHandler(
                    forName: Self.selectionMessageName,
                    contentWorld: .defaultClient
                )
                webView.stopLoading()
                webView.navigationDelegate = nil
                webView.uiDelegate = nil

                if let singleTapRecognizer {
                    webView.removeGestureRecognizer(singleTapRecognizer)
                }
                if let swipeLeftRecognizer {
                    webView.removeGestureRecognizer(swipeLeftRecognizer)
                }
                if let swipeRightRecognizer {
                    webView.removeGestureRecognizer(swipeRightRecognizer)
                }
                if let pinchRecognizer {
                    webView.removeGestureRecognizer(pinchRecognizer)
                }
            }

            singleTapRecognizer = nil
            swipeLeftRecognizer = nil
            swipeRightRecognizer = nil
            pinchRecognizer = nil
            pinchExitedDeadZone = false
            lastAppliedPinchPreviewScale = 1.0
            if state.isPinchingFontSize {
                state.endPinchFontResize()
            }
            pendingLoadIsUserNavigation = false
            contentProcessCrashRecoveryCount = 0
            lastContentProcessCrashAt = nil
            schemeHandler.detachSession()

            loadedSession = nil
            loadedChapterIndex = nil
            currentlyLoadingChapterPath = nil
            isChapterLoaded = false
            hasActiveDOMSelection = false
            lastSelectionClearedAt = nil
            suppressTransientSelectionUntil = nil
            hadSelectionAtSingleTapTouchDown = false
            hadRecentlyClearedSelectionAtTouchDown = false
            webView = nil
            containerView = nil
        }

        func apply(
            session: DecryptedEPUBSession?,
            chapterIndex: Int,
            chapterProgressFraction: Double,
            pendingChapterLoadStartsAtEnd: Bool,
            typography: EPUBTypographySettings,
            previousPageTrigger: Int,
            pendingFragmentJump: EPUBFragmentJumpRequest?,
            pendingSearchHighlight: EPUBSearchHighlightRequest?
        ) {
            guard let webView, let containerView else {
                return
            }

            applyThemeBackground(typography.theme, to: webView, container: containerView)

            let isActivePinch = state.isPinchingFontSize
            let typographyChanged = !isActivePinch && currentTypography != typography
            if !isActivePinch {
                currentTypography = typography
                schemeHandler.update(session: session, typography: typography)
            } else {
                schemeHandler.update(session: session, typography: currentTypography)
            }

            guard let session, !session.isClosed, let package = session.package else {
                cancelPendingTaps()
                loadGeneration &+= 1
                highlightCleanupTask?.cancel()
                highlightCleanupTask = nil
                pendingHighlight = nil
                webView.stopLoading()
                loadedSession = nil
                loadedChapterIndex = nil
                currentlyLoadingChapterPath = nil
                isChapterLoaded = false
                hasActiveDOMSelection = false
                lastSelectionClearedAt = nil
                suppressTransientSelectionUntil = nil
                hadSelectionAtSingleTapTouchDown = false
                hadRecentlyClearedSelectionAtTouchDown = false
                (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                return
            }

            let sessionChanged = loadedSession !== session
            let chapterChanged = loadedChapterIndex != chapterIndex

            var immediateFragmentJump: EPUBFragmentJumpRequest? = nil
            if let fragmentJump = pendingFragmentJump,
               fragmentJump.id != lastHandledFragmentJumpID {
                lastHandledFragmentJumpID = fragmentJump.id
                if sessionChanged || chapterChanged || !isChapterLoaded || needsInitialPaginationAfterLayout {
                    pendingFragment = fragmentJump.fragment
                    pendingFragmentJumpID = fragmentJump.id
                } else if loadedChapterIndex == fragmentJump.chapterIndex {
                    immediateFragmentJump = fragmentJump
                }
            }

            var immediateSearchHighlight: EPUBSearchHighlightRequest? = nil
            if let highlight = pendingSearchHighlight,
               highlight.id != lastHandledSearchHighlightID {
                lastHandledSearchHighlightID = highlight.id
                highlightCleanupTask?.cancel()
                highlightCleanupTask = nil
                if sessionChanged || chapterChanged || !isChapterLoaded || needsInitialPaginationAfterLayout {
                    pendingHighlight = highlight
                } else if loadedChapterIndex == highlight.chapterIndex {
                    pendingHighlight = nil
                    immediateSearchHighlight = highlight
                }
            }

            if sessionChanged || chapterChanged {
                highlightCleanupTask?.cancel()
                highlightCleanupTask = nil
                if pendingHighlight?.chapterIndex != chapterIndex {
                    pendingHighlight = nil
                }
                contentProcessCrashRecoveryCount = 0
                lastContentProcessCrashAt = nil
                pendingLoadIsUserNavigation = !sessionChanged && chapterChanged
                loadedSession = session
                loadedChapterIndex = chapterIndex
                pendingTargetFraction = chapterProgressFraction
                pendingStartAtEnd = pendingChapterLoadStartsAtEnd
                reflowAnchorFraction = pendingChapterLoadStartsAtEnd ? 1.0 : chapterProgressFraction
                lastReportedFraction = nil
                lastPreviousPageTrigger = previousPageTrigger

                loadChapter(at: chapterIndex, in: package, session: session, webView: webView)
                return
            }

            if let immediateFragmentJump {
                scrollToFragmentInCurrentChapter(
                    immediateFragmentJump.fragment,
                    jumpID: immediateFragmentJump.id,
                    recordJumpOrigin: true
                )
            } else if typographyChanged && isChapterLoaded {
                reapplyTypographyAndLayout()
            } else if isChapterLoaded && !needsInitialPaginationAfterLayout && immediateSearchHighlight == nil {
                // Handle external seeks (e.g. progress slider) within the same chapter
                let statePaginationWasReset = state.totalPagesInChapter != totalPages
                    || state.currentPageInChapter != currentPageIndex
                if pendingChapterLoadStartsAtEnd {
                    jumpToPage(max(0, totalPages - 1), animated: false, persist: true, didAdvancePosition: true)
                } else if statePaginationWasReset
                    || (lastReportedFraction.map { abs(chapterProgressFraction - $0) > 0.005 } ?? false) {
                    reflowAnchorFraction = chapterProgressFraction
                    let targetPage = totalPages <= 1
                        ? 0
                        : min(max(Int((chapterProgressFraction * Double(totalPages - 1)).rounded()), 0), totalPages - 1)
                    jumpToPage(targetPage, animated: false, persist: true, didAdvancePosition: true)
                }
            }

            if let immediateSearchHighlight {
                let capturedGeneration = loadGeneration
                Task { @MainActor [weak self] in
                    guard let self, self.loadGeneration == capturedGeneration else {
                        return
                    }
                    await self.applySearchHighlight(
                        immediateSearchHighlight,
                        generation: capturedGeneration,
                        recordJumpOrigin: true
                    )
                }
            }

            if previousPageTrigger != lastPreviousPageTrigger {
                lastPreviousPageTrigger = previousPageTrigger
                _ = handleImmediateLeftEdgePreviousPage()
            }
        }

        // MARK: - Offline Content Rule List

        private func installOfflineContentRuleList(on webView: WKWebView) {
            if let cached = Self.cachedOfflineRuleList {
                webView.configuration.userContentController.add(cached)
                isContentRuleListReady = true
                return
            }

            let ruleListStore: WKContentRuleListStore? = WKContentRuleListStore.default()
            guard let ruleListStore else {
                isContentRuleListReady = true
                VaultLogger.warning("WKContentRuleListStore unavailable; relying on CSP and navigation policy")
                return
            }

            ruleListStore.compileContentRuleList(
                forIdentifier: Self.offlineRuleListIdentifier,
                encodedContentRuleList: Self.offlineRuleListJSON
            ) { [weak self] ruleList, error in
                Task { @MainActor [weak self] in
                    guard let self, let webView = self.webView else {
                        return
                    }
                    if let ruleList {
                        Self.cachedOfflineRuleList = ruleList
                        webView.configuration.userContentController.add(ruleList)
                    } else if error != nil {
                        VaultLogger.warning("Failed to compile offline EPUB content rule list")
                    }

                    self.isContentRuleListReady = true
                    if self.pendingChapterReloadAfterRuleList {
                        self.pendingChapterReloadAfterRuleList = false
                        if let session = self.loadedSession,
                           !session.isClosed,
                           let package = session.package,
                           let chapterIndex = self.loadedChapterIndex {
                            self.loadChapter(
                                at: chapterIndex,
                                in: package,
                                session: session,
                                webView: webView
                            )
                        }
                    }
                }
            }
        }

        // MARK: - Chapter Loading

        private func loadChapter(
            at chapterIndex: Int,
            in package: EPUBPackage,
            session: DecryptedEPUBSession,
            webView: WKWebView
        ) {
            guard isContentRuleListReady else {
                pendingChapterReloadAfterRuleList = true
                return
            }

            guard package.chapters.indices.contains(chapterIndex) else {
                return
            }

            let chapter = package.chapters[chapterIndex]
            guard let chapterURL = EPUBResourceRequestPolicy.makeResourceURL(
                sessionToken: session.sessionToken,
                archivePath: chapter.archivePath
            ) else {
                VaultLogger.error("Failed to construct local EPUB chapter URL", code: "epub_chapter_url")
                return
            }

            cancelPendingTaps()
            loadGeneration &+= 1
            isChapterLoaded = false
            needsInitialPaginationAfterLayout = false
            hasActiveDOMSelection = false
            lastSelectionClearedAt = nil
            suppressTransientSelectionUntil = nil
            hadSelectionAtSingleTapTouchDown = false
            hadRecentlyClearedSelectionAtTouchDown = false
            chapterHasLinks = true
            cachedLinkRects.removeAll(keepingCapacity: true)
            linkRectsOverflow = false
            (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
            currentlyLoadingChapterPath = chapter.archivePath
            webView.alpha = 1.0
            webView.load(URLRequest(url: chapterURL))
        }

        // MARK: - WKNavigationDelegate

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let session = state.session,
                  !session.isClosed,
                  let package = session.package else {
                decisionHandler(.cancel)
                return
            }

            let knownChapterPaths = (schemeHandler.session === session)
                ? schemeHandler.knownChapterPaths
                : Set(package.chapters.map(\.archivePath))
            let decision = EPUBResourceRequestPolicy.evaluateRequestURL(
                navigationAction.request.url,
                expectedSessionToken: session.sessionToken,
                knownChapterPaths: knownChapterPaths
            )

            switch decision {
            case .blockExternal:
                decisionHandler(.cancel)

            case .navigateToChapter(let path, let fragment):
                if navigationAction.navigationType == .linkActivated {
                    if let targetIndex = package.chapterIndex(forArchivePath: path) {
                        if targetIndex == state.currentChapterIndex {
                            if let fragment {
                                scrollToFragmentInCurrentChapter(
                                    fragment,
                                    recordJumpOrigin: true
                                )
                            }
                        } else {
                            state.recordJumpReturnPoint(
                                toChapterIndex: targetIndex,
                                progressFraction: 0.0
                            )
                            pendingFragment = fragment
                            state.goToChapter(
                                targetIndex,
                                progressFraction: 0.0,
                                startAtEnd: false,
                                persist: true
                            )
                        }
                    }
                    decisionHandler(.cancel)
                } else if path == currentlyLoadingChapterPath,
                          navigationAction.targetFrame?.isMainFrame != false {
                    decisionHandler(.allow)
                } else {
                    decisionHandler(.cancel)
                }

            case .allowLocalResource:
                if navigationAction.targetFrame?.isMainFrame == false {
                    decisionHandler(.allow)
                } else {
                    decisionHandler(.cancel)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isChapterLoaded = true
            performInitialChapterPaginationIfReady()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            pinchExitedDeadZone = false
            lastAppliedPinchPreviewScale = 1.0
            if state.isPinchingFontSize {
                state.endPinchFontResize()
                var committedTypography = currentTypography
                committedTypography.fontSizePoints = state.fontSizePoints
                if currentTypography != committedTypography {
                    currentTypography = committedTypography
                    schemeHandler.update(session: state.session, typography: committedTypography)
                }
            }

            guard let session = state.session,
                  !session.isClosed,
                  let package = session.package else {
                return
            }

            let now = Date()
            if let lastCrash = lastContentProcessCrashAt,
               now.timeIntervalSince(lastCrash) > Self.crashRecoveryCooldownSeconds {
                contentProcessCrashRecoveryCount = 0
            }
            lastContentProcessCrashAt = now
            contentProcessCrashRecoveryCount += 1

            guard contentProcessCrashRecoveryCount <= Self.maxContentProcessCrashRecoveries else {
                VaultLogger.error(
                    "WKWebView content process terminated repeatedly; stopping reload loop",
                    code: "epub_web_terminate_limit"
                )
                isChapterLoaded = false
                state.errorMessage = "La page n'a pas pu être affichée après plusieurs tentatives. Fermez et rouvrez le livre pour continuer."
                return
            }

            let targetChapter = loadedChapterIndex ?? state.currentChapterIndex
            guard package.chapters.indices.contains(targetChapter) else {
                return
            }

            VaultLogger.warning("WKWebView content process terminated; reloading current EPUB chapter")

            isChapterLoaded = false
            needsInitialPaginationAfterLayout = false
            pendingTargetFraction = state.chapterProgressFraction
            pendingStartAtEnd = false
            reflowAnchorFraction = state.chapterProgressFraction
            lastReportedFraction = nil
            loadedSession = session
            loadedChapterIndex = targetChapter
            loadChapter(at: targetChapter, in: package, session: session, webView: webView)
        }

        private func performInitialChapterPaginationIfReady() {
            guard let containerView,
                  containerView.bounds.width > 1,
                  containerView.bounds.height > 1 else {
                needsInitialPaginationAfterLayout = true
                return
            }

            needsInitialPaginationAfterLayout = false
            let capturedGeneration = loadGeneration
            let fragment = pendingFragment
            pendingFragment = nil
            let fragmentJumpID = pendingFragmentJumpID
            pendingFragmentJumpID = nil
            let highlightToApply: EPUBSearchHighlightRequest?
            if let stagedHighlight = pendingHighlight,
               stagedHighlight.chapterIndex == loadedChapterIndex {
                highlightToApply = stagedHighlight
                pendingHighlight = nil
            } else {
                highlightToApply = nil
            }
            let startAtEnd = pendingStartAtEnd
            let targetFraction = pendingTargetFraction
            let isUserNavigation = pendingLoadIsUserNavigation
            pendingLoadIsUserNavigation = false

            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == capturedGeneration else {
                    return
                }
                await self.applyPaginationLayout(
                    updatedReaderCSS: nil,
                    targetFraction: targetFraction,
                    startAtEnd: startAtEnd,
                    fragment: fragment,
                    persistResult: isUserNavigation,
                    didAdvancePosition: isUserNavigation,
                    generation: capturedGeneration
                )
                guard self.loadGeneration == capturedGeneration else {
                    return
                }
                if let fragmentJumpID {
                    self.state.clearPendingFragmentJump(id: fragmentJumpID)
                }
                if let highlightToApply {
                    await self.applySearchHighlight(
                        highlightToApply,
                        generation: capturedGeneration,
                        recordJumpOrigin: false
                    )
                }
                guard self.loadGeneration == capturedGeneration else {
                    return
                }
                if let chapterIdx = self.loadedChapterIndex {
                    self.schemeHandler.prefetchAdjacentChapters(around: chapterIdx)
                }
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleNavigationFailure(error)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            handleNavigationFailure(error)
        }

        private func handleNavigationFailure(_ error: Error) {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                return
            }
            VaultLogger.error("WebView failed to render EPUB chapter", code: "epub_web_load")
            webView?.alpha = 1.0
        }

        // MARK: - WKUIDelegate

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }

        // MARK: - WKScriptMessageHandler

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == Self.selectionMessageName,
                  let body = message.body as? [String: Any],
                  let active = body["active"] as? Bool else {
                return
            }

            let text = body["text"] as? String
            let isWithinTransientWindow = suppressTransientSelectionUntil.map { Date() <= $0 } ?? false

            if active {
                if isWithinTransientWindow {
                    hasActiveDOMSelection = false
                    (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                    Task { @MainActor [weak self] in
                        await self?.clearDOMSelection(recordDismissSuppression: false)
                    }
                    return
                }

                (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection =
                    ReaderDictionaryPolicy.isLookupCandidate(text)
                tapResolver.cancel()
                hasActiveDOMSelection = true
                lastSelectionClearedAt = nil
            } else {
                (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                if hasActiveDOMSelection && !isWithinTransientWindow {
                    lastSelectionClearedAt = Date()
                }
                hasActiveDOMSelection = false
            }
        }

        private func isWithinSelectionDismissSuppressionWindow(now: Date = Date()) -> Bool {
            guard let clearedAt = lastSelectionClearedAt else {
                return false
            }
            return now.timeIntervalSince(clearedAt) <= Self.selectionDismissSuppressionWindow
        }

        private func shouldSuppressPageTurnForSelection() -> Bool {
            ReaderSingleTapGesturePolicy.shouldSuppressTapForSelection(
                hadSelectionAtTouchDown: hasActiveDOMSelection,
                hasActiveSelectionNow: hasActiveDOMSelection,
                recentlyClearedSelection: isWithinSelectionDismissSuppressionWindow()
            )
        }

        private func clearDOMSelection(recordDismissSuppression: Bool = true) async {
            guard let webView else {
                return
            }
            let wasActive = hasActiveDOMSelection
            hasActiveDOMSelection = false
            if recordDismissSuppression {
                suppressTransientSelectionUntil = nil
                if wasActive {
                    lastSelectionClearedAt = Date()
                }
            } else {
                suppressTransientSelectionUntil = Date().addingTimeInterval(
                    Self.transientSelectionSuppressionWindow
                )
            }
            (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
            let clearSelectionScript = """
            (function() {
              var sel = window.getSelection ? window.getSelection() : null;
              if (sel) {
                sel.removeAllRanges();
              }
              return true;
            })();
            """
            _ = try? await webView.evaluateJavaScript(
                clearSelectionScript,
                in: nil,
                contentWorld: .defaultClient
            )
        }

        // MARK: - Pagination & Live Reflow (.defaultClient)

        private func handleLayoutSizeChange() {
            guard isChapterLoaded else {
                return
            }
            if needsInitialPaginationAfterLayout {
                performInitialChapterPaginationIfReady()
            } else {
                reapplyTypographyAndLayout()
            }
        }

        private func reapplyTypographyAndLayout() {
            let capturedGeneration = loadGeneration
            let css = EPUBContentSanitizer.buildReaderCSS(currentTypography)
            let anchor = reflowAnchorFraction

            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == capturedGeneration else {
                    return
                }
                await self.applyPaginationLayout(
                    updatedReaderCSS: css,
                    targetFraction: anchor,
                    startAtEnd: false,
                    fragment: nil,
                    persistResult: false,
                    didAdvancePosition: false,
                    generation: capturedGeneration
                )
                guard self.loadGeneration == capturedGeneration else {
                    return
                }
                if let chapterIdx = self.loadedChapterIndex {
                    self.schemeHandler.prefetchAdjacentChapters(around: chapterIdx)
                }
            }
        }

        private func applyPaginationLayout(
            updatedReaderCSS: String?,
            targetFraction: Double,
            startAtEnd: Bool,
            fragment: String?,
            persistResult: Bool,
            didAdvancePosition: Bool,
            generation: UInt64
        ) async {
            guard let webView, let containerView else {
                return
            }

            let boundsSize = containerView.bounds.size
            guard boundsSize.width > 1, boundsSize.height > 1 else {
                return
            }

            let insets = containerView.stableContentInsets
            let baseSideMargin: CGFloat
            if currentTypography.twoColumns {
                baseSideMargin = 26.0
            } else if boundsSize.width > 760 {
                baseSideMargin = min(80.0, floor((boundsSize.width - 680.0) / 2.0))
            } else {
                baseSideMargin = 22.0
            }
            let sideMargin = max(insets.left, baseSideMargin)

            var payload: [String: Any] = [
                "viewportWidth": Double(boundsSize.width),
                "viewportHeight": Double(boundsSize.height),
                "topPad": Double(insets.top),
                "bottomPad": Double(insets.bottom),
                "sideMargin": Double(sideMargin),
                "twoColumns": currentTypography.twoColumns,
                "targetFraction": min(max(targetFraction.isFinite ? targetFraction : 0.0, 0.0), 1.0),
                "startAtEnd": startAtEnd
            ]
            if let updatedReaderCSS {
                payload["css"] = updatedReaderCSS
            }
            if let fragment {
                payload["fragment"] = fragment
            }

            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                return
            }

            let script = """
            (function(params) {
              if (typeof params.css === 'string') {
                var readerStyle = document.getElementById('liseuse-reader-style');
                if (!readerStyle) {
                  readerStyle = document.createElement('style');
                  readerStyle.id = 'liseuse-reader-style';
                  (document.head || document.documentElement).appendChild(readerStyle);
                }
                readerStyle.textContent = params.css;
              }

              var W = Math.max(1, Math.floor(params.viewportWidth));
              var H = Math.max(1, Math.floor(params.viewportHeight));
              var topPad = Math.max(0, Math.floor(params.topPad));
              var bottomPad = Math.max(0, Math.floor(params.bottomPad));
              var sideMargin = Math.max(12, Math.floor(params.sideMargin));
              var gap = sideMargin * 2;
              var colW;
              var pageStride;

              if (params.twoColumns) {
                colW = Math.max(120, Math.floor((W - sideMargin * 4) / 2));
                pageStride = 2 * (colW + gap);
              } else {
                colW = Math.max(120, W - sideMargin * 2);
                pageStride = colW + gap;
              }

              var maxMediaHeight = Math.max(80, H - topPad - bottomPad - 16);
              var paginationCSS =
                'html {' +
                '  width: ' + W + 'px !important;' +
                '  height: ' + H + 'px !important;' +
                '  margin: 0 !important;' +
                '  padding: 0 !important;' +
                '  overflow: hidden !important;' +
                '}' +
                'body {' +
                '  position: relative !important;' +
                '  box-sizing: border-box !important;' +
                '  width: ' + pageStride + 'px !important;' +
                '  height: ' + H + 'px !important;' +
                '  margin: 0 !important;' +
                '  padding: ' + topPad + 'px ' + sideMargin + 'px ' + bottomPad + 'px ' + sideMargin + 'px !important;' +
                '  -webkit-column-width: ' + colW + 'px !important;' +
                '  column-width: ' + colW + 'px !important;' +
                '  -webkit-column-gap: ' + gap + 'px !important;' +
                '  column-gap: ' + gap + 'px !important;' +
                '  -webkit-column-fill: auto !important;' +
                '  column-fill: auto !important;' +
                '  overflow: visible !important;' +
                '  will-change: transform;' +
                '}' +
                'img, svg, figure, table, pre, video {' +
                '  max-width: 100% !important;' +
                '  box-sizing: border-box !important;' +
                '}' +
                'img, svg, figure {' +
                '  max-height: ' + maxMediaHeight + 'px !important;' +
                '  height: auto !important;' +
                '}';

              var layoutStyle = document.getElementById('liseuse-pagination-style');
              if (!layoutStyle) {
                layoutStyle = document.createElement('style');
                layoutStyle.id = 'liseuse-pagination-style';
                (document.head || document.documentElement).appendChild(layoutStyle);
              }
              layoutStyle.textContent = paginationCSS;

              window.scrollTo(0, 0);
              var body = document.body;
              if (!body) {
                return { page: 0, totalPages: 1, stride: pageStride };
              }

              body.style.transition = 'none';
              body.style.transformOrigin = '';
              body.style.transform = 'translate3d(0px, 0px, 0px)';

              var measuredScrollWidth = Math.max(body.scrollWidth || 0, pageStride);
              var totalPages = Math.max(1, Math.ceil((measuredScrollWidth - 4) / pageStride));
              var targetPage = 0;

              var links = document.querySelectorAll('a[href]');
              var hasLinks = links.length > 0;
              var linkRectsOverflow = links.length > 256;
              var linkRects = [];
              if (hasLinks && !linkRectsOverflow) {
                for (var li = 0; li < links.length; li++) {
                  var rects = links[li].getClientRects();
                  for (var ri = 0; ri < rects.length; ri++) {
                    var r = rects[ri];
                    if (r.width > 0 && r.height > 0) {
                      linkRects.push([r.left, r.top, r.width, r.height]);
                    }
                  }
                }
              }

              if (typeof params.fragment === 'string' && params.fragment.length > 0) {
                var targetElement = document.getElementById(params.fragment);
                if (targetElement) {
                  var rect = targetElement.getBoundingClientRect();
                  var fragmentPage = Math.floor(Math.max(0, rect.left) / pageStride);
                  targetPage = Math.min(Math.max(fragmentPage, 0), totalPages - 1);
                }
              } else if (params.startAtEnd) {
                targetPage = totalPages - 1;
              } else if (totalPages > 1) {
                var frac = Math.min(Math.max(params.targetFraction || 0, 0), 1);
                targetPage = Math.min(Math.max(Math.round(frac * (totalPages - 1)), 0), totalPages - 1);
              }

              if (!window.__liseuseSelectionInstalled) {
                window.__liseuseSelectionInstalled = true;
                document.addEventListener('selectionchange', function() {
                  var sel = window.getSelection ? window.getSelection() : null;
                  var rawText = sel ? String(sel.toString()) : '';
                  var active = rawText.trim().length > 0;
                  if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers['liseuseSelection']) {
                    window.webkit.messageHandlers['liseuseSelection'].postMessage({
                      active: active,
                      text: rawText.slice(0, 120)
                    });
                  }
                });
              }

              body.style.transform = 'translate3d(' + (-targetPage * pageStride) + 'px, 0px, 0px)';
              return {
                page: targetPage,
                totalPages: totalPages,
                stride: pageStride,
                hasLinks: hasLinks,
                linkRectsOverflow: linkRectsOverflow,
                linkRects: linkRects
              };
            })(\(jsonPayload));
            """

            do {
                let rawResult = try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
                guard loadGeneration == generation else {
                    return
                }
                guard let dict = rawResult as? [String: Any] else {
                    return
                }

                let resolvedTotal = max(1, (dict["totalPages"] as? NSNumber)?.intValue ?? 1)
                let resolvedPage = min(max((dict["page"] as? NSNumber)?.intValue ?? 0, 0), resolvedTotal - 1)
                let resolvedStride = max(1.0, (dict["stride"] as? NSNumber)?.doubleValue ?? Double(boundsSize.width))

                chapterHasLinks = (dict["hasLinks"] as? Bool) ?? true
                linkRectsOverflow = (dict["linkRectsOverflow"] as? Bool) ?? false
                if let rawRects = dict["linkRects"] as? [[NSNumber]] {
                    var parsedRects: [CGRect] = []
                    parsedRects.reserveCapacity(rawRects.count)
                    for entry in rawRects where entry.count == 4 {
                        parsedRects.append(
                            CGRect(
                                x: entry[0].doubleValue,
                                y: entry[1].doubleValue,
                                width: entry[2].doubleValue,
                                height: entry[3].doubleValue
                            )
                        )
                    }
                    cachedLinkRects = parsedRects
                } else {
                    cachedLinkRects = []
                }

                currentPageIndex = resolvedPage
                totalPages = resolvedTotal
                currentPageStride = resolvedStride

                let reportedFraction = Self.chapterFraction(
                    pageIndex: resolvedPage,
                    totalPages: resolvedTotal
                )

                if resolvedTotal == 1 {
                    if updatedReaderCSS == nil {
                        reflowAnchorFraction = startAtEnd ? 1.0 : 0.0
                    }
                } else {
                    reflowAnchorFraction = reportedFraction
                }

                lastReportedFraction = reportedFraction
                state.updateChapterPagination(
                    pageIndex: resolvedPage,
                    pageCount: resolvedTotal,
                    progressFraction: reportedFraction,
                    persist: persistResult,
                    didAdvancePosition: didAdvancePosition
                )
            } catch {
                VaultLogger.error("Failed to run EPUB pagination layout script", code: "epub_layout_js")
            }
        }

        private func scrollToFragmentInCurrentChapter(
            _ fragment: String,
            jumpID: UUID? = nil,
            recordJumpOrigin: Bool = false
        ) {
            let capturedGeneration = loadGeneration
            let preJumpOrigin = ReaderJumpOrigin.epub(
                chapterIndex: state.currentChapterIndex,
                chapterProgressFraction: lastReportedFraction ?? reflowAnchorFraction
            )
            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == capturedGeneration else {
                    return
                }
                await self.applyPaginationLayout(
                    updatedReaderCSS: nil,
                    targetFraction: self.reflowAnchorFraction,
                    startAtEnd: false,
                    fragment: fragment,
                    persistResult: true,
                    didAdvancePosition: true,
                    generation: capturedGeneration
                )
                guard self.loadGeneration == capturedGeneration else {
                    return
                }
                if recordJumpOrigin {
                    self.state.recordJump(
                        from: preJumpOrigin,
                        toChapterIndex: self.state.currentChapterIndex,
                        progressFraction: self.state.chapterProgressFraction
                    )
                }
                if let jumpID {
                    self.state.clearPendingFragmentJump(id: jumpID)
                }
            }
        }

        private func applySearchHighlight(
            _ highlight: EPUBSearchHighlightRequest,
            generation: UInt64,
            recordJumpOrigin: Bool = false
        ) async {
            guard let webView, isChapterLoaded, loadGeneration == generation else {
                return
            }

            let preJumpOrigin = ReaderJumpOrigin.epub(
                chapterIndex: state.currentChapterIndex,
                chapterProgressFraction: lastReportedFraction ?? reflowAnchorFraction
            )

            let payload: [String: Any] = [
                "query": highlight.query,
                "occurrenceIndex": max(0, highlight.occurrenceIndexInChapter),
                "currentPage": currentPageIndex,
                "totalPages": max(1, totalPages),
                "stride": max(1.0, currentPageStride)
            ]
            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                state.clearPendingSearchHighlight(id: highlight.id)
                return
            }

            let script = """
            (function(params) {
              var existing = document.querySelectorAll('mark.liseuse-search-highlight');
              for (var u = 0; u < existing.length; u++) {
                var oldMark = existing[u];
                var oldParent = oldMark.parentNode;
                if (oldParent) {
                  while (oldMark.firstChild) {
                    oldParent.insertBefore(oldMark.firstChild, oldMark);
                  }
                  oldParent.removeChild(oldMark);
                  oldParent.normalize();
                }
              }

              if (!document.body) {
                return { found: false, page: 0 };
              }

              function foldText(str) {
                return str
                  .replace(/\\u0153/g, 'oe').replace(/\\u0152/g, 'oe')
                  .replace(/\\u00E6/g, 'ae').replace(/\\u00C6/g, 'ae')
                  .normalize('NFD')
                  .replace(/[\\u0300-\\u036f]/g, '')
                  .toLowerCase();
              }

              var foldedQuery = foldText(String(params.query || '')).replace(/\\s+/g, ' ').trim();
              if (!foldedQuery) {
                return { found: false, page: 0 };
              }

              var skipTags = { SCRIPT: true, STYLE: true, NOSCRIPT: true };
              var blockTags = {
                ADDRESS: true, ARTICLE: true, ASIDE: true, BLOCKQUOTE: true, BODY: true,
                BR: true, CAPTION: true, DD: true, DIV: true, DL: true, DT: true,
                FIGCAPTION: true, FIGURE: true, FOOTER: true, H1: true, H2: true, H3: true,
                H4: true, H5: true, H6: true, HEADER: true, HR: true, LI: true, MAIN: true,
                NAV: true, OL: true, P: true, PRE: true, SECTION: true, TABLE: true,
                TBODY: true, TD: true, TFOOT: true, TH: true, THEAD: true, TR: true, UL: true
              };

              function isInsideSkipped(node) {
                var cur = node.parentNode;
                while (cur && cur !== document.body) {
                  if (cur.nodeType === 1 && skipTags[cur.tagName]) {
                    return true;
                  }
                  cur = cur.parentNode;
                }
                return false;
              }

              function nearestBlock(node) {
                var cur = node.parentNode;
                while (cur && cur !== document.body) {
                  if (cur.nodeType === 1 && blockTags[cur.tagName]) {
                    return cur;
                  }
                  cur = cur.parentNode;
                }
                return document.body;
              }

              var foldedChars = [];
              var charMap = [];
              var lastBlock = null;
              var pendingBreak = false;

              function emitVirtualSpace() {
                if (foldedChars.length > 0 && foldedChars[foldedChars.length - 1] !== ' ') {
                  foldedChars.push(' ');
                  charMap.push({ node: null, start: 0, end: 0 });
                }
              }

              var walker = document.createTreeWalker(
                document.body,
                NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT
              );

              var current;
              while ((current = walker.nextNode())) {
                if (current.nodeType === 1) {
                  if (blockTags[current.tagName]) {
                    pendingBreak = true;
                  }
                  continue;
                }
                if (isInsideSkipped(current)) {
                  continue;
                }

                var raw = current.nodeValue || '';
                if (!raw.length) {
                  continue;
                }

                var blk = nearestBlock(current);
                if (lastBlock !== null && blk !== lastBlock) {
                  pendingBreak = true;
                }
                if (pendingBreak) {
                  emitVirtualSpace();
                  pendingBreak = false;
                }
                lastBlock = blk;

                var i = 0;
                while (i < raw.length) {
                  var code = raw.charCodeAt(i);
                  if (code < 0x80) {
                    if (code === 32 || code === 9 || code === 10 || code === 13 || code === 12 || code === 11) {
                      if (foldedChars.length > 0 && foldedChars[foldedChars.length - 1] !== ' ') {
                        foldedChars.push(' ');
                        charMap.push({ node: current, start: i, end: i + 1 });
                      }
                    } else {
                      foldedChars.push(String.fromCharCode(code >= 65 && code <= 90 ? code + 32 : code));
                      charMap.push({ node: current, start: i, end: i + 1 });
                    }
                    i += 1;
                    continue;
                  }
                  var step = 1;
                  if (code >= 0xD800 && code <= 0xDBFF && i + 1 < raw.length) {
                    var nextCode = raw.charCodeAt(i + 1);
                    if (nextCode >= 0xDC00 && nextCode <= 0xDFFF) {
                      step = 2;
                    }
                  }
                  var ch = raw.slice(i, i + step);
                  if (/^\\s+$/.test(ch)) {
                    if (foldedChars.length > 0 && foldedChars[foldedChars.length - 1] !== ' ') {
                      foldedChars.push(' ');
                      charMap.push({ node: current, start: i, end: i + step });
                    }
                  } else {
                    var folded = foldText(ch);
                    if (!folded.length) {
                      if (charMap.length > 0 && charMap[charMap.length - 1].node === current) {
                        charMap[charMap.length - 1].end = i + step;
                      }
                    } else {
                      for (var f = 0; f < folded.length; f++) {
                        foldedChars.push(folded.charAt(f));
                        charMap.push({ node: current, start: i, end: i + step });
                      }
                    }
                  }
                  i += step;
                }
              }

              var foldedStream = foldedChars.join('');
              var matches = [];
              var searchPos = 0;
              var qLen = foldedQuery.length;
              while (searchPos <= foldedStream.length - qLen) {
                var foundAt = foldedStream.indexOf(foldedQuery, searchPos);
                if (foundAt === -1) {
                  break;
                }
                matches.push(foundAt);
                searchPos = foundAt + Math.max(1, qLen);
              }

              if (!matches.length) {
                return { found: false, page: 0 };
              }

              var targetOcc = Math.max(0, params.occurrenceIndex | 0);
              var matchStart = matches[targetOcc < matches.length ? targetOcc : 0];
              var matchEnd = matchStart + qLen - 1;

              var segments = [];
              for (var k = matchStart; k <= matchEnd && k < charMap.length; k++) {
                var entry = charMap[k];
                if (!entry.node) {
                  continue;
                }
                if (segments.length > 0 && segments[segments.length - 1].node === entry.node) {
                  segments[segments.length - 1].end = Math.max(segments[segments.length - 1].end, entry.end);
                } else {
                  segments.push({ node: entry.node, start: entry.start, end: entry.end });
                }
              }

              if (!segments.length) {
                return { found: false, page: 0 };
              }

              var firstMark = null;
              for (var s = segments.length - 1; s >= 0; s--) {
                var seg = segments[s];
                var range = document.createRange();
                range.setStart(seg.node, seg.start);
                range.setEnd(seg.node, seg.end);
                var mark = document.createElement('mark');
                mark.className = 'liseuse-search-highlight';
                mark.style.background = 'rgba(232, 185, 49, 0.48)';
                mark.style.color = 'inherit';
                mark.style.borderRadius = '3px';
                try {
                  range.surroundContents(mark);
                } catch (e) {
                  var frag = range.extractContents();
                  mark.appendChild(frag);
                  range.insertNode(mark);
                }
                firstMark = mark;
              }

              if (!firstMark) {
                return { found: false, page: 0 };
              }

              var stride = Math.max(1, params.stride || 320);
              var curPage = Math.max(0, params.currentPage | 0);
              var totPages = Math.max(1, params.totalPages | 0);
              var rect = firstMark.getBoundingClientRect();
              var absLeft = rect.left + curPage * stride;
              var targetPage = Math.min(Math.max(Math.floor(Math.max(0, absLeft) / stride), 0), totPages - 1);
              document.body.style.transition = 'none';
              document.body.style.transform = 'translate3d(' + (-targetPage * stride) + 'px, 0px, 0px)';
              return { found: true, page: targetPage };
            })(\(jsonPayload));
            """

            do {
                let rawResult = try await webView.evaluateJavaScript(
                    script,
                    in: nil,
                    contentWorld: .defaultClient
                )
                guard loadGeneration == generation else {
                    return
                }
                guard let dict = rawResult as? [String: Any],
                      let found = dict["found"] as? Bool,
                      found else {
                    state.clearPendingSearchHighlight(id: highlight.id)
                    return
                }

                let targetPage = (dict["page"] as? NSNumber)?.intValue ?? currentPageIndex
                jumpToPage(targetPage, animated: false, persist: true, didAdvancePosition: true)
                if recordJumpOrigin {
                    state.recordJump(
                        from: preJumpOrigin,
                        toChapterIndex: state.currentChapterIndex,
                        progressFraction: state.chapterProgressFraction
                    )
                }

                let highlightID = highlight.id
                highlightCleanupTask?.cancel()
                highlightCleanupTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled,
                          let self,
                          self.loadGeneration == generation else {
                        return
                    }
                    await self.clearSearchHighlightsInDOM()
                    self.state.clearPendingSearchHighlight(id: highlightID)
                }
            } catch {
                VaultLogger.error("Failed to run EPUB search highlight script", code: "epub_search_highlight_js")
                state.clearPendingSearchHighlight(id: highlight.id)
            }
        }

        private func clearSearchHighlightsInDOM() async {
            guard let webView else {
                return
            }
            let cleanupScript = """
            (function() {
              var marks = document.querySelectorAll('mark.liseuse-search-highlight');
              for (var i = 0; i < marks.length; i++) {
                var mark = marks[i];
                var parent = mark.parentNode;
                if (parent) {
                  while (mark.firstChild) {
                    parent.insertBefore(mark.firstChild, mark);
                  }
                  parent.removeChild(mark);
                  parent.normalize();
                }
              }
              return true;
            })();
            """
            _ = try? await webView.evaluateJavaScript(
                cleanupScript,
                in: nil,
                contentWorld: .defaultClient
            )
        }

        private func jumpToPage(
            _ targetPage: Int,
            animated: Bool,
            persist: Bool,
            didAdvancePosition: Bool = true
        ) {
            guard isChapterLoaded, let webView else {
                return
            }

            let clampedPage = min(max(targetPage, 0), max(0, totalPages - 1))
            let useAnimation = animated && !UIAccessibility.isReduceMotionEnabled
            let stride = currentPageStride

            currentPageIndex = clampedPage
            let reportedFraction = Self.chapterFraction(
                pageIndex: clampedPage,
                totalPages: totalPages
            )
            if totalPages > 1 {
                reflowAnchorFraction = reportedFraction
            }
            lastReportedFraction = reportedFraction

            state.updateChapterPagination(
                pageIndex: clampedPage,
                pageCount: totalPages,
                progressFraction: reportedFraction,
                persist: persist,
                didAdvancePosition: didAdvancePosition
            )

            let payload: [String: Any] = [
                "page": clampedPage,
                "stride": stride,
                "animated": useAnimation,
                "duration": EPUBPageWebView.pageTurnTransitionDuration
            ]
            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                return
            }

            let script = """
            (function(params) {
              var body = document.body;
              if (!body) { return false; }
              var sel = window.getSelection ? window.getSelection() : null;
              if (sel && sel.rangeCount > 0) { sel.removeAllRanges(); }
              body.style.transformOrigin = '';
              body.style.transition = params.animated
                ? 'transform ' + params.duration + 's cubic-bezier(0.22, 1, 0.36, 1)'
                : 'none';
              body.style.transform = 'translate3d(' + (-params.page * params.stride) + 'px, 0px, 0px)';
              return true;
            })(\(jsonPayload));
            """

            webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
        }

        func turnToNextPage() {
            guard isChapterLoaded else {
                return
            }
            state.onUserActivity?()
            if currentPageIndex < totalPages - 1 {
                jumpToPage(currentPageIndex + 1, animated: true, persist: true, didAdvancePosition: true)
                state.recordSequentialPageTurn()
            } else if state.canGoToNextChapter {
                state.goToNextChapter()
            }
        }

        func turnToPreviousPage() {
            guard isChapterLoaded else {
                return
            }
            state.onUserActivity?()
            if currentPageIndex > 0 {
                jumpToPage(currentPageIndex - 1, animated: true, persist: true, didAdvancePosition: true)
                state.recordSequentialPageTurn()
            } else if state.canGoToPreviousChapter {
                state.goToPreviousChapter(startAtEnd: true)
            }
        }

        // MARK: - Gestures

        private func cancelPendingTaps() {
            interactionGeneration &+= 1
            tapResolver.cancel()
        }

        private func installGestureRecognizers(on webView: WKWebView) {
            let swipeLeft = UISwipeGestureRecognizer(
                target: self,
                action: #selector(handleSwipeLeft(_:))
            )
            swipeLeft.direction = .left
            swipeLeft.cancelsTouchesInView = false
            swipeLeft.delegate = self

            let swipeRight = UISwipeGestureRecognizer(
                target: self,
                action: #selector(handleSwipeRight(_:))
            )
            swipeRight.direction = .right
            swipeRight.cancelsTouchesInView = false
            swipeRight.delegate = self

            let singleTap = UITapGestureRecognizer(
                target: self,
                action: #selector(handleSingleTap(_:))
            )
            singleTap.numberOfTapsRequired = 1
            singleTap.cancelsTouchesInView = false
            singleTap.delegate = self

            let pinch = UIPinchGestureRecognizer(
                target: self,
                action: #selector(handlePinch(_:))
            )
            pinch.cancelsTouchesInView = false
            pinch.delegate = self

            webView.addGestureRecognizer(swipeLeft)
            webView.addGestureRecognizer(swipeRight)
            webView.addGestureRecognizer(singleTap)
            webView.addGestureRecognizer(pinch)

            self.swipeLeftRecognizer = swipeLeft
            self.swipeRightRecognizer = swipeRight
            self.singleTapRecognizer = singleTap
            self.pinchRecognizer = pinch
        }

        private func startTapHitTest(
            at location: CGPoint,
            in webView: WKWebView,
            generation: UInt64,
            interactionGeneration: UInt64,
            tapToken: UInt64,
            into box: TapHitTestBox
        ) {
            let payload: [String: Any] = [
                "x": Double(location.x),
                "y": Double(location.y)
            ]
            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                box.resolve(TapHitTestBox.Result(isLink: false, hasSelection: false))
                return
            }

            let hitTestScript = """
            (function(pt) {
              var sel = window.getSelection ? window.getSelection() : null;
              var hasSelection = !!(sel && String(sel.toString()).trim().length > 0);
              var el = document.elementFromPoint(pt.x, pt.y);
              var isLink = !!(el && el.closest && el.closest('a[href]'));
              return { isLink: isLink, hasSelection: hasSelection };
            })(\(jsonPayload));
            """

            Task { @MainActor [weak self, weak webView] in
                guard let self,
                      let webView,
                      self.loadGeneration == generation,
                      self.interactionGeneration == interactionGeneration else {
                    box.cancel()
                    return
                }

                let raw = try? await webView.evaluateJavaScript(
                    hitTestScript,
                    in: nil,
                    contentWorld: .defaultClient
                )

                guard self.loadGeneration == generation,
                      self.interactionGeneration == interactionGeneration else {
                    box.cancel()
                    return
                }

                let dict = raw as? [String: Any]
                let isLink = dict?["isLink"] as? Bool ?? false
                let hasSelection = dict?["hasSelection"] as? Bool ?? false

                if isLink, self.latestTapToken == tapToken {
                    self.tapResolver.cancel()
                }

                box.resolve(TapHitTestBox.Result(isLink: isLink, hasSelection: hasSelection))
            }
        }

        private func tapMayIntersectCachedLink(at location: CGPoint) -> Bool {
            guard chapterHasLinks else {
                return false
            }
            if linkRectsOverflow {
                return true
            }
            let contentPoint = CGPoint(
                x: location.x + CGFloat(currentPageIndex) * CGFloat(currentPageStride),
                y: location.y
            )
            let hitPadding: CGFloat = 6.0
            for rect in cachedLinkRects {
                if rect.insetBy(dx: -hitPadding, dy: -hitPadding).contains(contentPoint) {
                    return true
                }
            }
            return false
        }

        private func executeResolvedTapAction(
            _ action: ReaderTapAction,
            shouldClearTransientSelection: Bool
        ) {
            guard !state.isPinchingFontSize else {
                return
            }

            if shouldClearTransientSelection {
                suppressTransientSelectionUntil = Date().addingTimeInterval(
                    Self.transientSelectionSuppressionWindow
                )
            }

            switch action {
            case .toggleHUD:
                if shouldClearTransientSelection && hasActiveDOMSelection {
                    Task { @MainActor [weak self] in
                        await self?.clearDOMSelection(recordDismissSuppression: false)
                    }
                }
                state.handleDoubleTap()

            case .previousPage:
                if shouldClearTransientSelection && hasActiveDOMSelection {
                    let willClearDuringTurn = isChapterLoaded
                        && (currentPageIndex > 0 || state.canGoToPreviousChapter)
                    if willClearDuringTurn {
                        hasActiveDOMSelection = false
                        (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                    } else {
                        Task { @MainActor [weak self] in
                            await self?.clearDOMSelection(recordDismissSuppression: false)
                        }
                    }
                }
                state.handleEdgeTap(
                    zone: .previousPage,
                    onPreviousPage: { [weak self] in
                        self?.turnToPreviousPage()
                    }
                )

            case .nextPage:
                if shouldClearTransientSelection && hasActiveDOMSelection {
                    let willClearDuringTurn = isChapterLoaded
                        && (currentPageIndex < totalPages - 1 || state.canGoToNextChapter)
                    if willClearDuringTurn {
                        hasActiveDOMSelection = false
                        (webView as? EPUBDictionaryWebView)?.canDefineCurrentSelection = false
                    } else {
                        Task { @MainActor [weak self] in
                            await self?.clearDOMSelection(recordDismissSuppression: false)
                        }
                    }
                }
                state.handleEdgeTap(
                    zone: .nextPage,
                    onNextPage: { [weak self] in
                        self?.turnToNextPage()
                    }
                )

            case .none:
                break
            }
        }

        @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, !state.isPinchingFontSize, let webView else {
                return
            }

            let hadSelection = hadSelectionAtSingleTapTouchDown
            let recentlyClearedBeforeTouchDown = hadRecentlyClearedSelectionAtTouchDown
            hadSelectionAtSingleTapTouchDown = false
            hadRecentlyClearedSelectionAtTouchDown = false

            if ReaderSingleTapGesturePolicy.shouldSuppressTapForSelection(
                hadSelectionAtTouchDown: hadSelection,
                hasActiveSelectionNow: hasActiveDOMSelection,
                recentlyClearedSelection: recentlyClearedBeforeTouchDown
            ) {
                cancelPendingTaps()
                if hasActiveDOMSelection {
                    Task { @MainActor [weak self] in
                        await self?.clearDOMSelection(recordDismissSuppression: true)
                    }
                }
                return
            }

            let location = recognizer.location(in: webView)
            let containerWidth = webView.bounds.width
            let needsLiveLinkHitTest = tapMayIntersectCachedLink(at: location)

            if !needsLiveLinkHitTest {
                tapResolver.registerTap(
                    at: location,
                    containerWidth: containerWidth,
                    isZoomed: false
                ) { [weak self] action in
                    self?.executeResolvedTapAction(
                        action,
                        shouldClearTransientSelection: true
                    )
                }
                return
            }

            let capturedGeneration = loadGeneration
            let capturedInteractionGeneration = interactionGeneration

            latestTapToken &+= 1
            let tapToken = latestTapToken
            let hitTestBox = TapHitTestBox()

            startTapHitTest(
                at: location,
                in: webView,
                generation: capturedGeneration,
                interactionGeneration: capturedInteractionGeneration,
                tapToken: tapToken,
                into: hitTestBox
            )

            tapResolver.registerTap(
                at: location,
                containerWidth: containerWidth,
                isZoomed: false
            ) { [weak self] action in
                guard let self,
                      self.loadGeneration == capturedGeneration,
                      self.interactionGeneration == capturedInteractionGeneration,
                      !self.state.isPinchingFontSize else {
                    hitTestBox.cancel()
                    return
                }

                guard action != .none else {
                    hitTestBox.cancel()
                    return
                }

                hitTestBox.whenReady { [weak self] result in
                    guard let self,
                          self.loadGeneration == capturedGeneration,
                          self.interactionGeneration == capturedInteractionGeneration,
                          !self.state.isPinchingFontSize,
                          !result.isLink else {
                        return
                    }
                    if result.hasSelection {
                        self.suppressTransientSelectionUntil = Date().addingTimeInterval(
                            Self.transientSelectionSuppressionWindow
                        )
                        Task { @MainActor [weak self] in
                            await self?.clearDOMSelection(recordDismissSuppression: false)
                        }
                    }
                    self.executeResolvedTapAction(
                        action,
                        shouldClearTransientSelection: !result.hasSelection
                    )
                }
            }
        }

        private func handleDefineSelectedText() {
            cancelPendingTaps()
            guard let webView, isChapterLoaded else {
                return
            }

            let capturedGeneration = loadGeneration
            let selectionScript = "(function(){ var sel = window.getSelection ? window.getSelection() : null; return sel ? String(sel.toString()) : ''; })()"
            let clearSelectionScript = """
            (function() {
              var sel = window.getSelection ? window.getSelection() : null;
              if (sel) {
                sel.removeAllRanges();
              }
              return true;
            })();
            """

            Task { @MainActor [weak self] in
                guard let self, self.loadGeneration == capturedGeneration else {
                    return
                }

                let rawSelection = (try? await webView.evaluateJavaScript(
                    selectionScript,
                    in: nil,
                    contentWorld: .defaultClient
                )) as? String

                guard self.loadGeneration == capturedGeneration,
                      let term = ReaderDictionaryPolicy.normalizedTerm(from: rawSelection) else {
                    return
                }

                _ = try? await webView.evaluateJavaScript(
                    clearSelectionScript,
                    in: nil,
                    contentWorld: .defaultClient
                )

                guard self.loadGeneration == capturedGeneration else {
                    return
                }
                self.onRequestDictionaryLookup?(term)
            }
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                guard state.isPinchFontResizeEnabled, isChapterLoaded else {
                    return
                }
                cancelPendingTaps()
                pinchBaseFontSize = state.fontSizePoints
                pinchExitedDeadZone = false
                lastPinchSnappedSize = state.fontSizePoints
                lastHapticFontSize = state.fontSizePoints
                lastAppliedPinchPreviewScale = 1.0
                pinchImpactFeedback.prepare()

            case .changed:
                guard state.isPinchFontResizeEnabled, isChapterLoaded else {
                    return
                }
                guard let resolved = EPUBPinchFontResizePolicy.resolvedFontSize(
                    startingAt: pinchBaseFontSize,
                    pinchScale: Double(recognizer.scale),
                    hasExitedDeadZone: pinchExitedDeadZone
                ) else {
                    return
                }

                cancelPendingTaps()
                pinchExitedDeadZone = resolved.exitedDeadZone
                if !state.isPinchingFontSize {
                    state.beginPinchFontResize()
                }

                let previewScale = pinchBaseFontSize > 0
                    ? min(max(resolved.fontSize / pinchBaseFontSize, 0.5), 2.5)
                    : 1.0
                if abs(previewScale - lastAppliedPinchPreviewScale) >= Self.pinchPreviewDeltaThreshold {
                    lastAppliedPinchPreviewScale = previewScale
                    applyPinchScalePreview(previewScale)
                }

                if abs(resolved.fontSize - lastPinchSnappedSize) >= 0.01 {
                    let hitLowerBound = resolved.fontSize <= EPUBTypographyLimits.minFontSizePoints + 0.01
                        && lastPinchSnappedSize > EPUBTypographyLimits.minFontSizePoints + 0.01
                    let hitUpperBound = resolved.fontSize >= EPUBTypographyLimits.maxFontSizePoints - 0.01
                        && lastPinchSnappedSize < EPUBTypographyLimits.maxFontSizePoints - 0.01
                    let crossedTwoPointStep = abs(resolved.fontSize - lastHapticFontSize) >= 2.0 - 0.01

                    if hitLowerBound || hitUpperBound || crossedTwoPointStep {
                        pinchImpactFeedback.impactOccurred()
                        pinchImpactFeedback.prepare()
                        lastHapticFontSize = resolved.fontSize
                    }

                    lastPinchSnappedSize = resolved.fontSize
                    state.updatePinchFontResize(to: resolved.fontSize)
                }

            case .ended, .cancelled, .failed:
                pinchExitedDeadZone = false
                lastAppliedPinchPreviewScale = 1.0
                if state.isPinchingFontSize {
                    clearPinchScalePreview()
                    state.endPinchFontResize()
                    var committedTypography = currentTypography
                    committedTypography.fontSizePoints = state.fontSizePoints
                    if currentTypography != committedTypography {
                        currentTypography = committedTypography
                        schemeHandler.update(session: loadedSession, typography: committedTypography)
                        if isChapterLoaded {
                            reapplyTypographyAndLayout()
                        }
                    }
                }

            default:
                break
            }
        }

        private func applyPinchScalePreview(_ scale: Double) {
            guard let webView, let containerView, isChapterLoaded else {
                return
            }
            let viewportWidth = Double(max(1, containerView.bounds.width))
            let viewportHeight = Double(max(1, containerView.bounds.height))
            let originX = Double(currentPageIndex) * currentPageStride + (viewportWidth * 0.5)
            let originY = viewportHeight * 0.5
            let payload: [String: Any] = [
                "tx": -Double(currentPageIndex) * currentPageStride,
                "scale": scale,
                "originX": originX,
                "originY": originY
            ]
            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                return
            }
            let script = """
            (function(p) {
              var body = document.body;
              if (!body) { return false; }
              body.style.transition = 'none';
              body.style.transformOrigin = p.originX + 'px ' + p.originY + 'px';
              body.style.transform = 'translate3d(' + p.tx + 'px, 0px, 0px) scale(' + p.scale + ')';
              return true;
            })(\(jsonPayload));
            """
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
        }

        private func clearPinchScalePreview() {
            guard let webView, isChapterLoaded else {
                return
            }
            let payload: [String: Any] = [
                "tx": -Double(currentPageIndex) * currentPageStride
            ]
            guard let jsonPayload = Self.encodeJSONLiteral(payload) else {
                return
            }
            let script = """
            (function(p) {
              var body = document.body;
              if (!body) { return false; }
              body.style.transition = 'none';
              body.style.transformOrigin = '';
              body.style.transform = 'translate3d(' + p.tx + 'px, 0px, 0px)';
              return true;
            })(\(jsonPayload));
            """
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient, completionHandler: nil)
        }

        @objc private func handleSwipeLeft(_ recognizer: UISwipeGestureRecognizer) {
            guard recognizer.state == .ended, !state.isPinchingFontSize else {
                return
            }
            cancelPendingTaps()
            if shouldSuppressPageTurnForSelection() {
                return
            }
            state.onUserActivity?()
            if state.isHUDVisible {
                state.isHUDVisible = false
            }
            turnToNextPage()
        }

        @objc private func handleSwipeRight(_ recognizer: UISwipeGestureRecognizer) {
            guard recognizer.state == .ended, !state.isPinchingFontSize else {
                return
            }
            cancelPendingTaps()
            if shouldSuppressPageTurnForSelection() {
                return
            }
            state.onUserActivity?()
            if state.isHUDVisible {
                state.isHUDVisible = false
            }
            turnToPreviousPage()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            if gestureRecognizer === singleTapRecognizer {
                hadSelectionAtSingleTapTouchDown = hasActiveDOMSelection
                hadRecentlyClearedSelectionAtTouchDown = isWithinSelectionDismissSuppressionWindow()
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === swipeLeftRecognizer || gestureRecognizer === swipeRightRecognizer {
                if state.isPinchingFontSize || shouldSuppressPageTurnForSelection() {
                    return false
                }
                if let webView {
                    let startX = gestureRecognizer.location(in: webView).x
                    if PDFBrightnessGesture.isWithinLeftEdge(startX: startX) {
                        return false
                    }
                }
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === pinchRecognizer || otherGestureRecognizer === pinchRecognizer {
                return false
            }

            if gestureRecognizer === singleTapRecognizer {
                return ReaderSingleTapGesturePolicy.shouldRecognizeSimultaneously(
                    singleTapRecognizer: singleTapRecognizer,
                    gestureRecognizer: gestureRecognizer,
                    with: otherGestureRecognizer,
                    explicitlyBlockedRecognizers: [
                        swipeLeftRecognizer,
                        swipeRightRecognizer,
                        pinchRecognizer
                    ]
                )
            }

            if gestureRecognizer === swipeLeftRecognizer || gestureRecognizer === swipeRightRecognizer {
                if otherGestureRecognizer === singleTapRecognizer
                    || otherGestureRecognizer is UILongPressGestureRecognizer {
                    return false
                }
                return true
            }

            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            ReaderSingleTapGesturePolicy.shouldRequireFailureOf(
                singleTapRecognizer: singleTapRecognizer,
                gestureRecognizer: gestureRecognizer,
                otherGestureRecognizer: otherGestureRecognizer
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            ReaderSingleTapGesturePolicy.shouldBeRequiredToFailBy(
                singleTapRecognizer: singleTapRecognizer,
                gestureRecognizer: gestureRecognizer,
                otherGestureRecognizer: otherGestureRecognizer
            )
        }

        // MARK: - Appearance & Helpers

        private func applyThemeBackground(
            _ theme: ReadingTheme,
            to webView: WKWebView,
            container: EPUBPageContainerView
        ) {
            let rgb = theme.backgroundRGB
            let uiColor = UIColor(
                red: CGFloat(rgb.red) / 255.0,
                green: CGFloat(rgb.green) / 255.0,
                blue: CGFloat(rgb.blue) / 255.0,
                alpha: 1.0
            )
            container.backgroundColor = uiColor
            webView.backgroundColor = uiColor
            webView.scrollView.backgroundColor = uiColor
        }

        private static func chapterFraction(pageIndex: Int, totalPages: Int) -> Double {
            let safeTotal = max(1, totalPages)
            if safeTotal <= 1 {
                return 1.0
            }
            let clampedIndex = min(max(pageIndex, 0), safeTotal - 1)
            return min(max(Double(clampedIndex) / Double(safeTotal - 1), 0.0), 1.0)
        }

        private static func encodeJSONLiteral(_ object: [String: Any]) -> String? {
            guard JSONSerialization.isValidJSONObject(object),
                  let data = try? JSONSerialization.data(withJSONObject: object, options: []),
                  var json = String(data: data, encoding: .utf8) else {
                return nil
            }
            json = json
                .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            return json
        }
    }
}
