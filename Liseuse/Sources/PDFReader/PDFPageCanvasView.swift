import CoreGraphics
import PDFKit
import QuartzCore
import SwiftUI
import UIKit

/// Full-screen PDF rendering canvas wrapping `PDFKit.PDFView` with smooth horizontal
/// pagination, slide/curl transitions, iPad landscape two-page spread, pinch-to-zoom with
/// programmatic reset, double-tap HUD toggle, and smart white-margin auto-crop.
struct PDFPageCanvasView: UIViewRepresentable {
    nonisolated static let curlTransitionDuration: TimeInterval = 0.12
    nonisolated static let slideTransitionDuration: TimeInterval = 0.09

    let state: PDFReaderState
    let document: PDFDocument?
    let currentPageIndex: Int
    let theme: ReadingTheme
    let autoCropMargins: Bool
    let transitionStyle: PageTransitionStyle
    let spreadMode: PDFSpreadMode
    let searchHighlight: PDFSearchHighlightRequest?
    let zoomResetTrigger: Int
    let previousPageTrigger: Int
    var onRequestDictionaryLookup: (@MainActor (String) -> Void)? = nil

    @MainActor
    init(
        state: PDFReaderState,
        spreadMode: PDFSpreadMode,
        previousPageTrigger: Int = 0,
        onRequestDictionaryLookup: (@MainActor (String) -> Void)? = nil
    ) {
        self.state = state
        self.document = state.document
        self.currentPageIndex = state.currentPageIndex
        self.theme = state.theme
        self.autoCropMargins = state.autoCropMargins
        self.transitionStyle = state.transitionStyle
        self.spreadMode = spreadMode
        self.searchHighlight = state.pendingSearchHighlight
        self.zoomResetTrigger = state.zoomResetTrigger
        self.previousPageTrigger = previousPageTrigger
        self.onRequestDictionaryLookup = onRequestDictionaryLookup
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            state: state,
            onRequestDictionaryLookup: onRequestDictionaryLookup
        )
    }

    func makeUIView(context: Context) -> PDFCanvasContainerView {
        let container = PDFCanvasContainerView()
        let pdfView = container.pdfView

        pdfView.displayDirection = .horizontal
        pdfView.displaysPageBreaks = false
        pdfView.pageShadowsEnabled = false
        pdfView.autoScales = true

        context.coordinator.attach(to: container)
        context.coordinator.apply(
            document: document,
            currentPageIndex: currentPageIndex,
            theme: theme,
            autoCropMargins: autoCropMargins,
            transitionStyle: transitionStyle,
            spreadMode: spreadMode,
            searchHighlight: searchHighlight,
            zoomResetTrigger: zoomResetTrigger,
            previousPageTrigger: previousPageTrigger
        )

        return container
    }

    func updateUIView(_ uiView: PDFCanvasContainerView, context: Context) {
        context.coordinator.updateStateReference(state)
        context.coordinator.onRequestDictionaryLookup = onRequestDictionaryLookup
        context.coordinator.apply(
            document: document,
            currentPageIndex: currentPageIndex,
            theme: theme,
            autoCropMargins: autoCropMargins,
            transitionStyle: transitionStyle,
            spreadMode: spreadMode,
            searchHighlight: searchHighlight,
            zoomResetTrigger: zoomResetTrigger,
            previousPageTrigger: previousPageTrigger
        )
    }

    static func dismantleUIView(_ uiView: PDFCanvasContainerView, coordinator: Coordinator) {
        coordinator.tearDown()
    }
}

// MARK: - Dictionary-Enabled PDFView

final class PDFDictionaryView: PDFView {
    var onDefineTerm: (@MainActor (String) -> Void)?

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)

        guard builder.system == .context,
              let term = ReaderDictionaryPolicy.normalizedTerm(from: currentSelection?.string) else {
            return
        }

        let defineAction = UIAction(
            title: "Définir",
            image: UIImage(systemName: "book.closed")
        ) { [weak self] _ in
            self?.clearSelection()
            self?.onDefineTerm?(term)
        }

        let defineMenu = UIMenu(
            title: "",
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

final class PDFCanvasContainerView: UIView {
    let pdfView: PDFDictionaryView = PDFDictionaryView()
    var onLayoutSizeChange: ((CGSize) -> Void)?

    private var lastReportedSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureHierarchy()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureHierarchy()
    }

    private func configureHierarchy() {
        backgroundColor = .clear
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pdfView)

        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let currentSize = bounds.size
        guard currentSize.width > 0, currentSize.height > 0 else {
            return
        }
        if abs(currentSize.width - lastReportedSize.width) > 0.5
            || abs(currentSize.height - lastReportedSize.height) > 0.5 {
            lastReportedSize = currentSize
            onLayoutSizeChange?(currentSize)
        }
    }
}

// MARK: - Theme Rendering Effect

/// Applies lightweight non-interactive color filtering for Papier, Sépia, and glare-free
/// Nuit rendering on `PDFPageCanvasView` without forcing a full-screen `.compositingGroup()`
/// offscreen GPU pass every frame.
struct PDFThemeRenderModifier: ViewModifier {
    let theme: ReadingTheme

    init(theme: ReadingTheme) {
        self.theme = theme
    }

    func body(content: Content) -> some View {
        switch theme {
        case .papier:
            content
                .colorMultiply(EditorialPalette.papier)
        case .sepia:
            content
                .colorMultiply(EditorialPalette.sepia)
        case .nuit:
            content
                .colorInvert()
                .contrast(0.84)
                .colorMultiply(EditorialPalette.encreNuit)
        }
    }
}

extension View {
    func pdfReadingThemeEffect(_ theme: ReadingTheme) -> some View {
        modifier(PDFThemeRenderModifier(theme: theme))
    }
}

// MARK: - Coordinator

extension PDFPageCanvasView {
    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private final class NotificationObserverBag: @unchecked Sendable {
            private let lock = NSLock()
            private var tokens: [NSObjectProtocol] = []

            func add(_ token: NSObjectProtocol) {
                lock.lock()
                tokens.append(token)
                lock.unlock()
            }

            func removeAll() {
                lock.lock()
                let currentTokens = tokens
                tokens.removeAll()
                lock.unlock()

                for token in currentTokens {
                    NotificationCenter.default.removeObserver(token)
                }
            }

            deinit {
                removeAll()
            }
        }

        var state: PDFReaderState
        var onRequestDictionaryLookup: (@MainActor (String) -> Void)?

        private weak var containerView: PDFCanvasContainerView?
        private weak var pdfView: PDFDictionaryView?
        private weak var croppedDocument: PDFDocument?

        private var singleTapRecognizer: UITapGestureRecognizer?
        private let tapResolver = FastReaderTapResolver()
        private var hadSelectionAtSingleTapTouchDown: Bool = false
        private var hadLinkAnnotationAtSingleTapTouchDown: Bool = false

        private var currentSpreadMode: PDFSpreadMode?
        private var currentTransitionStyle: PageTransitionStyle = .slide
        private var currentAutoCropEnabled: Bool = false

        private enum LookaheadStepDecision: Sendable {
            case render
            case skip
            case stop
        }

        private var originalCropBoxes: [Int: CGRect] = [:]
        private var evaluatedCropPageIndices: Set<Int> = []
        private var pagesNeedingLayoutAfterLookaheadCrop: Set<Int> = []
        private var autoCropGeneration: UInt64 = 0
        private var lookaheadTaskID: UInt64 = 0
        private var lookaheadCropTask: Task<Void, Never>? = nil
        private var reusableLookaheadHandle: IsolatedCGPDFHandle? = nil
        private var reusableLookaheadHandleGeneration: UInt64 = 0
        private weak var reusableLookaheadHandleSession: DecryptedPDFSession? = nil
        private var queuedLookaheadPageIndices: Set<Int> = []
        private var inFlightLookaheadPageIndex: Int? = nil
        private var inFlightLookaheadTaskID: UInt64? = nil
        private var coalescedLayoutTask: Task<Void, Never>? = nil
        private var pendingCoalescedLayoutRefit: Bool = false

        private var isApplyingProgrammaticChange: Bool = false
        private var navigationGeneration: UInt64 = 0
        private var wasZoomed: Bool = false
        private var lastAppliedZoomResetTrigger: Int
        private var lastPreviousPageTrigger: Int = 0
        private var lastAppliedHighlightID: UUID? = nil
        private var highlightClearTask: Task<Void, Never>? = nil

        private let observerBag = NotificationObserverBag()

        init(
            state: PDFReaderState,
            onRequestDictionaryLookup: (@MainActor (String) -> Void)? = nil
        ) {
            self.state = state
            self.onRequestDictionaryLookup = onRequestDictionaryLookup
            self.lastAppliedZoomResetTrigger = state.zoomResetTrigger
            super.init()
        }

        deinit {
            observerBag.removeAll()
        }

        func attach(to container: PDFCanvasContainerView) {
            self.containerView = container
            self.pdfView = container.pdfView

            container.pdfView.onDefineTerm = { [weak self] term in
                self?.handleDefineTerm(term)
            }

            container.onLayoutSizeChange = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleLayoutSizeChange()
                }
            }

            installGestureRecognizers(on: container.pdfView)
            installNotifications(for: container.pdfView)
            hideScrollIndicators(in: container.pdfView)
            wireDirectLeftEdgeTapHandler()
        }

        func updateStateReference(_ newState: PDFReaderState) {
            if state !== newState {
                state.onDirectLeftEdgeTap = nil
                state = newState
            }
            wireDirectLeftEdgeTapHandler()
        }

        private func wireDirectLeftEdgeTapHandler() {
            state.onDirectLeftEdgeTap = { [weak self] in
                guard let self else {
                    return false
                }
                return self.performImmediateTapPageTurn(for: .previousPage)
            }
        }

        private func handleDefineTerm(_ term: String) {
            tapResolver.cancel()
            state.onUserActivity?()
            onRequestDictionaryLookup?(term)
        }

        func tearDown() {
            state.onDirectLeftEdgeTap = nil
            navigationGeneration &+= 1
            isApplyingProgrammaticChange = false
            tapResolver.cancel()
            coalescedLayoutTask?.cancel()
            coalescedLayoutTask = nil
            pendingCoalescedLayoutRefit = false
            cancelLookaheadCrop(invalidateDocumentGeneration: true)
            lookaheadCropTask = nil
            highlightClearTask?.cancel()
            highlightClearTask = nil
            lastAppliedHighlightID = nil
            hadSelectionAtSingleTapTouchDown = false
            hadLinkAnnotationAtSingleTapTouchDown = false
            pdfView?.highlightedSelections = nil
            pdfView?.onDefineTerm = nil
            observerBag.removeAll()
            restoreAllOriginalCropBoxes()
            croppedDocument = nil
            containerView?.onLayoutSizeChange = nil

            if let pdfView {
                if let singleTapRecognizer {
                    pdfView.removeGestureRecognizer(singleTapRecognizer)
                }
            }
            singleTapRecognizer = nil
            currentSpreadMode = nil
            pdfView = nil
            containerView = nil
        }

        func apply(
            document: PDFDocument?,
            currentPageIndex: Int,
            theme: ReadingTheme,
            autoCropMargins: Bool,
            transitionStyle: PageTransitionStyle,
            spreadMode: PDFSpreadMode,
            searchHighlight: PDFSearchHighlightRequest?,
            zoomResetTrigger: Int,
            previousPageTrigger: Int
        ) {
            guard let pdfView, let containerView else {
                return
            }

            currentTransitionStyle = transitionStyle
            applyThemeAppearance(theme, to: pdfView, container: containerView)

            let documentChanged = pdfView.document !== document
            let spreadChanged = currentSpreadMode != spreadMode
            let autoCropChanged = currentAutoCropEnabled != autoCropMargins

            if documentChanged {
                tapResolver.cancel()
                coalescedLayoutTask?.cancel()
                coalescedLayoutTask = nil
                pendingCoalescedLayoutRefit = false
                cancelLookaheadCrop()
                lastAppliedZoomResetTrigger = zoomResetTrigger
                lastPreviousPageTrigger = previousPageTrigger
                highlightClearTask?.cancel()
                highlightClearTask = nil
                lastAppliedHighlightID = nil
                hadSelectionAtSingleTapTouchDown = false
                hadLinkAnnotationAtSingleTapTouchDown = false
                pdfView.highlightedSelections = nil
                restoreAllOriginalCropBoxes()
                croppedDocument = document
                currentAutoCropEnabled = autoCropMargins

                navigationGeneration &+= 1
                isApplyingProgrammaticChange = true
                if spreadChanged {
                    currentSpreadMode = spreadMode
                    applySpreadMode(spreadMode, to: pdfView)
                }
                pdfView.document = document
                hideScrollIndicators(in: pdfView)

                if let document {
                    if autoCropMargins {
                        if applyAutoCrop(for: document, around: currentPageIndex) {
                            pdfView.layoutDocumentView()
                        }
                    }
                    if let targetPage = safePage(at: currentPageIndex, in: document) {
                        pdfView.go(to: targetPage)
                    }
                }
                wasZoomed = false
                if state.isZoomed {
                    state.isZoomed = false
                }
                if state.zoomScaleRatio != 1.0 {
                    state.zoomScaleRatio = 1.0
                }
                refitScale(in: pdfView, force: true)
                isApplyingProgrammaticChange = false

                if let document {
                    applySearchHighlightIfNeeded(searchHighlight, in: pdfView, document: document)
                }

                schedulePostLayoutRefit()
                return
            }

            if spreadChanged {
                tapResolver.cancel()
                currentSpreadMode = spreadMode
                navigationGeneration &+= 1
                isApplyingProgrammaticChange = true
                applySpreadMode(spreadMode, to: pdfView)
                if let document = pdfView.document,
                   let targetPage = safePage(at: currentPageIndex, in: document) {
                    pdfView.go(to: targetPage)
                }
                isApplyingProgrammaticChange = false
            }

            guard let document = pdfView.document else {
                return
            }

            var needsRefit = spreadChanged

            if autoCropChanged {
                currentAutoCropEnabled = autoCropMargins
                if autoCropMargins {
                    if applyAutoCrop(for: document, around: currentPageIndex) {
                        refreshLayoutAfterCropChange(in: pdfView, document: document, pageIndex: currentPageIndex)
                        needsRefit = true
                    }
                } else {
                    cancelLookaheadCrop(invalidateDocumentGeneration: false)
                    releaseReusableLookaheadHandle()
                    restoreAllOriginalCropBoxes()
                    refreshLayoutAfterCropChange(in: pdfView, document: document, pageIndex: currentPageIndex)
                    needsRefit = true
                }
            } else if autoCropMargins {
                if applyAutoCrop(for: document, around: currentPageIndex) {
                    scheduleCoalescedLayoutDocumentView(refitIfUnzoomed: !state.isZoomed)
                }
            }

            let displayedIndex = displayedPageIndex(in: pdfView, document: document)
            if displayedIndex != currentPageIndex,
               let targetPage = safePage(at: currentPageIndex, in: document) {
                navigate(
                    in: pdfView,
                    from: displayedIndex,
                    to: currentPageIndex,
                    targetPage: targetPage,
                    style: transitionStyle
                )
            }

            if zoomResetTrigger != lastAppliedZoomResetTrigger {
                lastAppliedZoomResetTrigger = zoomResetTrigger
                resetZoomToFit(in: pdfView)
            } else if needsRefit {
                refitScale(in: pdfView, force: true)
            }

            applySearchHighlightIfNeeded(searchHighlight, in: pdfView, document: document)

            if previousPageTrigger != lastPreviousPageTrigger {
                lastPreviousPageTrigger = previousPageTrigger
                _ = performImmediateTapPageTurn(for: .previousPage)
            }
        }

        private func applySearchHighlightIfNeeded(
            _ searchHighlight: PDFSearchHighlightRequest?,
            in pdfView: PDFView,
            document: PDFDocument
        ) {
            guard let searchHighlight else {
                if lastAppliedHighlightID != nil {
                    highlightClearTask?.cancel()
                    highlightClearTask = nil
                    lastAppliedHighlightID = nil
                    pdfView.highlightedSelections = nil
                }
                return
            }

            guard searchHighlight.id != lastAppliedHighlightID else {
                return
            }

            highlightClearTask?.cancel()
            highlightClearTask = nil
            lastAppliedHighlightID = searchHighlight.id

            guard let page = safePage(at: searchHighlight.pageIndex, in: document) else {
                let highlightID = searchHighlight.id
                Task { @MainActor [weak self] in
                    self?.state.clearPendingSearchHighlight(id: highlightID)
                }
                return
            }

            var resolvedSelection: PDFSelection? = nil
            let charCount = min(page.numberOfCharacters, page.string?.utf16.count ?? page.numberOfCharacters)
            let isRangeValid = searchHighlight.matchRangeLocation >= 0
                && searchHighlight.matchRangeLength > 0
                && searchHighlight.matchRangeLocation <= charCount
                && searchHighlight.matchRangeLength <= charCount - searchHighlight.matchRangeLocation
            if isRangeValid {
                let candidate = page.selection(
                    for: NSRange(
                        location: searchHighlight.matchRangeLocation,
                        length: searchHighlight.matchRangeLength
                    )
                )
                if let candidate,
                   !candidate.pages.isEmpty,
                   !(candidate.string?.isEmpty ?? true) {
                    resolvedSelection = candidate
                }
            }

            if resolvedSelection == nil {
                let normalizedQuery = BookSearchEngine.normalizeQuery(searchHighlight.query)
                if !normalizedQuery.isEmpty,
                   let pageText = page.string as NSString? {
                    let fallbackRange = pageText.range(
                        of: normalizedQuery,
                        options: [.caseInsensitive, .diacriticInsensitive]
                    )
                    if fallbackRange.location != NSNotFound,
                       let candidate = page.selection(for: fallbackRange),
                       !candidate.pages.isEmpty {
                        resolvedSelection = candidate
                    }
                }
            }

            if displayedPageIndex(in: pdfView, document: document) != searchHighlight.pageIndex {
                let wasProgrammatic = isApplyingProgrammaticChange
                isApplyingProgrammaticChange = true
                pdfView.go(to: page)
                isApplyingProgrammaticChange = wasProgrammatic
            }

            guard let selection = resolvedSelection else {
                pdfView.highlightedSelections = nil
                let highlightID = searchHighlight.id
                Task { @MainActor [weak self] in
                    self?.state.clearPendingSearchHighlight(id: highlightID)
                }
                return
            }

            selection.color = state.theme == .nuit
                ? UIColor(red: 0.09, green: 0.28, blue: 0.81, alpha: 0.45)
                : UIColor(red: 0.91, green: 0.72, blue: 0.19, alpha: 0.45)
            pdfView.highlightedSelections = [selection]
            if state.isZoomed {
                let wasProgrammatic = isApplyingProgrammaticChange
                isApplyingProgrammaticChange = true
                pdfView.go(to: selection)
                isApplyingProgrammaticChange = wasProgrammatic
            }

            let highlightID = searchHighlight.id
            highlightClearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard !Task.isCancelled, let self else {
                    return
                }
                if self.lastAppliedHighlightID == highlightID {
                    self.pdfView?.highlightedSelections = nil
                    self.lastAppliedHighlightID = nil
                }
                self.state.clearPendingSearchHighlight(id: highlightID)
            }
        }

        // MARK: - Gestures

        private func installGestureRecognizers(on pdfView: PDFView) {
            let singleTap = UITapGestureRecognizer(
                target: self,
                action: #selector(handleSingleTap(_:))
            )
            singleTap.numberOfTapsRequired = 1
            singleTap.cancelsTouchesInView = false
            singleTap.delegate = self

            pdfView.addGestureRecognizer(singleTap)

            self.singleTapRecognizer = singleTap
        }

        /// Navigates `PDFView` directly on tap without waiting for a SwiftUI roundtrip or disk write.
        @discardableResult
        private func performImmediateTapPageTurn(for zone: PDFTouchZone) -> Bool {
            guard let pdfView, let document = pdfView.document, document.pageCount > 0 else {
                return false
            }
            tapResolver.cancel()

            if pdfView.currentSelection != nil {
                pdfView.clearSelection()
                state.onUserActivity?()
                return true
            }

            guard !state.isZoomed else {
                return true
            }

            if state.isHUDVisible {
                state.isHUDVisible = false
            }

            let currentIndex = displayedPageIndex(in: pdfView, document: document) ?? state.currentPageIndex
            let step = navigationStep(for: zone)
            let delta = (zone == .nextPage) ? step : -step
            let targetIndex = min(max(currentIndex + delta, 0), document.pageCount - 1)

            if targetIndex != currentIndex,
               let targetPage = safePage(at: targetIndex, in: document) {
                navigate(
                    in: pdfView,
                    from: currentIndex,
                    to: targetIndex,
                    targetPage: targetPage,
                    style: currentTransitionStyle
                )
                state.clearPendingScrubOrigin()
                state.goToPage(targetIndex)
                state.recordSequentialPageTurn()

                if currentAutoCropEnabled {
                    if applyAutoCrop(for: document, around: targetIndex) {
                        scheduleCoalescedLayoutDocumentView(refitIfUnzoomed: !state.isZoomed)
                    }
                }
            } else {
                state.onUserActivity?()
            }

            return true
        }

        @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let pdfView else {
                return
            }

            let hadSelection = hadSelectionAtSingleTapTouchDown
            let hadLinkAnnotation = hadLinkAnnotationAtSingleTapTouchDown
            hadSelectionAtSingleTapTouchDown = false
            hadLinkAnnotationAtSingleTapTouchDown = false
            if ReaderSingleTapGesturePolicy.shouldSuppressTapForSelection(
                hadSelectionAtTouchDown: hadSelection,
                hasActiveSelectionNow: pdfView.currentSelection != nil,
                recentlyClearedSelection: false
            ) {
                tapResolver.cancel()
                pdfView.clearSelection()
                state.onUserActivity?()
                return
            }

            let location = recognizer.location(in: pdfView)
            if hadLinkAnnotation || isInteractiveLinkAnnotation(at: location, in: pdfView) {
                tapResolver.cancel()
                state.onUserActivity?()
                return
            }

            if pdfView.currentSelection != nil {
                // Clear any transient selection created by PDFView during a clean single tap on text
                // without swallowing the page turn or HUD toggle.
                pdfView.clearSelection()
            }

            state.onUserActivity?()

            let containerWidth = pdfView.bounds.width

            tapResolver.registerTap(
                at: location,
                containerWidth: containerWidth,
                isZoomed: state.isZoomed
            ) { [weak self] action in
                guard let self else {
                    return
                }

                switch action {
                case .toggleHUD:
                    self.state.handleDoubleTap()

                case .previousPage:
                    _ = self.performImmediateTapPageTurn(for: .previousPage)

                case .nextPage:
                    _ = self.performImmediateTapPageTurn(for: .nextPage)

                case .none:
                    break
                }
            }
        }

        private func isInteractiveLinkAnnotation(_ annotation: PDFAnnotation) -> Bool {
            let normalizedType = annotation.type?
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
            guard normalizedType == "link" else {
                return false
            }
            return annotation.action != nil
                || annotation.url != nil
                || annotation.destination != nil
        }

        private func isInteractiveLinkAnnotation(
            at viewPoint: CGPoint,
            in pdfView: PDFView
        ) -> Bool {
            guard let page = pdfView.page(for: viewPoint, nearest: false) else {
                return false
            }
            let pagePoint = pdfView.convert(viewPoint, to: page)
            if let topAnnotation = page.annotation(at: pagePoint),
               isInteractiveLinkAnnotation(topAnnotation) {
                return true
            }
            return page.annotations.contains { annotation in
                annotation.bounds.contains(pagePoint) && isInteractiveLinkAnnotation(annotation)
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            if gestureRecognizer === singleTapRecognizer {
                hadSelectionAtSingleTapTouchDown = (pdfView?.currentSelection != nil)
                hadLinkAnnotationAtSingleTapTouchDown = pdfView.map {
                    isInteractiveLinkAnnotation(at: touch.location(in: $0), in: $0)
                } ?? false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            ReaderSingleTapGesturePolicy.shouldRecognizeSimultaneously(
                singleTapRecognizer: singleTapRecognizer,
                gestureRecognizer: gestureRecognizer,
                with: otherGestureRecognizer
            )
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

        // MARK: - Notifications

        private func installNotifications(for pdfView: PDFView) {
            let pageToken = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handlePageChanged()
                }
            }

            let scaleToken = NotificationCenter.default.addObserver(
                forName: .PDFViewScaleChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleScaleChanged()
                }
            }

            observerBag.add(pageToken)
            observerBag.add(scaleToken)

            let memoryWarningToken = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDidReceiveMemoryWarning()
                }
            }
            observerBag.add(memoryWarningToken)

            for notificationName in [
                UIScene.didEnterBackgroundNotification,
                UIApplication.didEnterBackgroundNotification
            ] {
                let backgroundToken = NotificationCenter.default.addObserver(
                    forName: notificationName,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    if Thread.isMainThread {
                        MainActor.assumeIsolated {
                            self?.handleDidEnterBackground()
                        }
                    } else {
                        Task { @MainActor [weak self] in
                            self?.handleDidEnterBackground()
                        }
                    }
                }
                observerBag.add(backgroundToken)
            }
        }

        private func handleDidEnterBackground() {
            navigationGeneration &+= 1
            isApplyingProgrammaticChange = false
            tapResolver.cancel()
            coalescedLayoutTask?.cancel()
            coalescedLayoutTask = nil
            pendingCoalescedLayoutRefit = false
            cancelLookaheadCrop(invalidateDocumentGeneration: true)
            highlightClearTask?.cancel()
            highlightClearTask = nil
            lastAppliedHighlightID = nil
            hadSelectionAtSingleTapTouchDown = false
            hadLinkAnnotationAtSingleTapTouchDown = false
            pdfView?.highlightedSelections = nil
            restoreAllOriginalCropBoxes()
            croppedDocument = nil
            if pdfView?.document != nil {
                pdfView?.document = nil
            }
        }

        private func handleDidReceiveMemoryWarning() {
            releaseReusableLookaheadHandle()
        }

        private func handlePageChanged() {
            guard let pdfView else {
                return
            }
            hideScrollIndicators(in: pdfView)
            guard !isApplyingProgrammaticChange,
                  let document = pdfView.document,
                  let currentPage = pdfView.currentPage else {
                return
            }

            let newIndex = document.index(for: currentPage)
            guard newIndex != NSNotFound, newIndex >= 0, newIndex < document.pageCount else {
                return
            }

            state.onUserActivity?()

            if state.currentPageIndex != newIndex {
                tapResolver.cancel()
                state.clearPendingScrubOrigin()
                state.goToPage(newIndex)
                state.recordSequentialPageTurn()
            }

            if currentAutoCropEnabled {
                if applyAutoCrop(for: document, around: newIndex) {
                    scheduleCoalescedLayoutDocumentView(refitIfUnzoomed: !state.isZoomed)
                }
            }
        }

        private func handleScaleChanged() {
            guard let pdfView else {
                return
            }
            hideScrollIndicators(in: pdfView)
            let previouslyZoomed = wasZoomed
            let previousRatio = state.zoomScaleRatio
            syncZoomState(for: pdfView)
            let didChangeUserZoom = (previouslyZoomed || wasZoomed)
                && (previouslyZoomed != wasZoomed || abs(state.zoomScaleRatio - previousRatio) > 0.005)
            if !isApplyingProgrammaticChange && didChangeUserZoom {
                tapResolver.cancel()
                ReaderIdleTimerController.shared.registerActivity()
            }
        }

        private func handleLayoutSizeChange() {
            guard let pdfView, pdfView.document != nil else {
                return
            }
            updateScaleLimits(in: pdfView)
            if !state.isZoomed {
                refitScale(in: pdfView, force: true)
            }
        }

        // MARK: - Navigation & Scale Helpers

        private func navigate(
            in pdfView: PDFView,
            from currentIndex: Int?,
            to targetIndex: Int,
            targetPage: PDFPage,
            style: PageTransitionStyle
        ) {
            let isForward = currentIndex.map { targetIndex >= $0 } ?? true
            let pageDelta = currentIndex.map { abs(targetIndex - $0) } ?? Int.max
            let reduceMotion = UIAccessibility.isReduceMotionEnabled

            navigationGeneration &+= 1
            let expectedGeneration = navigationGeneration
            isApplyingProgrammaticChange = true

            if style == .curl && !reduceMotion && currentIndex != nil {
                let curlOption: UIView.AnimationOptions = isForward
                    ? .transitionCurlUp
                    : .transitionCurlDown
                UIView.transition(
                    with: pdfView,
                    duration: PDFPageCanvasView.curlTransitionDuration,
                    options: [curlOption, .curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
                    animations: {
                        pdfView.go(to: targetPage)
                    },
                    completion: nil
                )
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.navigationGeneration == expectedGeneration else {
                            return
                        }
                        self.isApplyingProgrammaticChange = false
                    }
                }
                return
            }

            if style == .slide && !reduceMotion && currentIndex != nil
                && ((currentSpreadMode == .singlePage && pageDelta == 1)
                    || (currentSpreadMode == .twoUp && pageDelta <= 2)) {
                let slideTransition = CATransition()
                slideTransition.type = .push
                slideTransition.subtype = isForward ? .fromRight : .fromLeft
                slideTransition.duration = PDFPageCanvasView.slideTransitionDuration
                slideTransition.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                pdfView.layer.add(slideTransition, forKey: "liseuse.pdf.slide")
                pdfView.go(to: targetPage)
            } else {
                pdfView.go(to: targetPage)
            }

            isApplyingProgrammaticChange = false
        }

        private func navigationStep(for zone: PDFTouchZone) -> Int {
            guard currentSpreadMode == .twoUp else {
                return 1
            }
            switch zone {
            case .nextPage:
                return state.currentPageIndex == 0 ? 1 : 2
            case .previousPage:
                return 2
            case .toggleHUD:
                return 1
            }
        }

        private func applySpreadMode(_ spreadMode: PDFSpreadMode, to pdfView: PDFView) {
            switch spreadMode {
            case .singlePage:
                pdfView.usePageViewController(
                    true,
                    withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 16]
                )
                pdfView.displayDirection = .horizontal
                pdfView.displayMode = .singlePage
                pdfView.displaysAsBook = false
            case .twoUp:
                pdfView.usePageViewController(false, withViewOptions: nil)
                pdfView.displayDirection = .horizontal
                pdfView.displayMode = .twoUp
                pdfView.displaysAsBook = true
            }
            hideScrollIndicators(in: pdfView)
        }

        private func hideScrollIndicators(in rootView: UIView) {
            if let scrollView = rootView as? UIScrollView {
                scrollView.showsVerticalScrollIndicator = false
                scrollView.showsHorizontalScrollIndicator = false
            }
            for subview in rootView.subviews {
                hideScrollIndicators(in: subview)
            }
        }

        private func applyThemeAppearance(
            _ theme: ReadingTheme,
            to pdfView: PDFView,
            container: PDFCanvasContainerView
        ) {
            // Across Papier (.colorMultiply), Sépia (.colorMultiply), and Nuit
            // (.colorInvert + .contrast + .colorMultiply), a white canvas ensures surrounding
            // PDFView margins transform identically to white PDF paper without border seams.
            let canvasColor: UIColor
            switch theme {
            case .papier, .sepia, .nuit:
                canvasColor = .white
            }
            pdfView.backgroundColor = canvasColor
            container.backgroundColor = canvasColor
        }

        private func updateScaleLimits(in pdfView: PDFView) {
            let fitScale = pdfView.scaleFactorForSizeToFit
            guard fitScale.isFinite, fitScale > 0 else {
                return
            }
            pdfView.minScaleFactor = fitScale
            pdfView.maxScaleFactor = max(fitScale * 4.0, 4.0)
        }

        private func refitScale(in pdfView: PDFView, force: Bool) {
            let fitScale = pdfView.scaleFactorForSizeToFit
            guard fitScale.isFinite, fitScale > 0 else {
                return
            }

            pdfView.minScaleFactor = fitScale
            pdfView.maxScaleFactor = max(fitScale * 4.0, 4.0)

            let needsScaleUpdate = force
                || pdfView.scaleFactor < fitScale - 0.001
                || (!state.isZoomed && (!pdfView.autoScales || abs(pdfView.scaleFactor - fitScale) > 0.001))

            if needsScaleUpdate {
                let wasProgrammatic = isApplyingProgrammaticChange
                isApplyingProgrammaticChange = true
                defer { isApplyingProgrammaticChange = wasProgrammatic }
                pdfView.scaleFactor = fitScale
                pdfView.autoScales = true
                wasZoomed = false
                if state.isZoomed {
                    state.isZoomed = false
                }
                if state.zoomScaleRatio != 1.0 {
                    state.zoomScaleRatio = 1.0
                }
            }
        }

        private func resetZoomToFit(in pdfView: PDFView) {
            let fitScale = pdfView.scaleFactorForSizeToFit
            guard fitScale.isFinite, fitScale > 0 else {
                wasZoomed = false
                state.isZoomed = false
                state.zoomScaleRatio = 1.0
                return
            }

            pdfView.minScaleFactor = fitScale
            pdfView.maxScaleFactor = max(fitScale * 4.0, 4.0)

            let applyFit = {
                pdfView.scaleFactor = fitScale
                pdfView.autoScales = true
            }

            if UIAccessibility.isReduceMotionEnabled {
                applyFit()
                updateScaleLimits(in: pdfView)
                syncZoomState(for: pdfView)
            } else {
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    options: [.curveEaseInOut, .beginFromCurrentState]
                ) {
                    applyFit()
                } completion: { [weak self] finished in
                    Task { @MainActor [weak self] in
                        guard let self, let pdfView = self.pdfView else {
                            return
                        }
                        if finished {
                            self.updateScaleLimits(in: pdfView)
                        }
                        self.syncZoomState(for: pdfView)
                    }
                }
            }
        }

        private func syncZoomState(for pdfView: PDFView) {
            let fitScale = pdfView.scaleFactorForSizeToFit
            guard fitScale.isFinite, fitScale > 0 else {
                return
            }

            let rawRatio = Double(pdfView.scaleFactor / fitScale)
            let ratio = rawRatio.isFinite ? max(1.0, rawRatio) : 1.0
            let zoomed = ratio > 1.05
            let wasPreviouslyZoomed = wasZoomed
            wasZoomed = zoomed
            if wasPreviouslyZoomed && !zoomed {
                // Returning from zoom to fit scale: snap cleanly and re-enable autoScales
                // so horizontal page-turn swipes and edge taps work immediately.
                let wasProgrammatic = isApplyingProgrammaticChange
                isApplyingProgrammaticChange = true
                defer { isApplyingProgrammaticChange = wasProgrammatic }
                pdfView.scaleFactor = fitScale
                pdfView.autoScales = true
            }

            let resolvedRatio = zoomed ? ratio : 1.0
            let resolvedPercentage = Int((resolvedRatio * 100.0).rounded())
            if (!zoomed && state.zoomScaleRatio != 1.0)
                || resolvedPercentage != state.zoomPercentage
                || abs(state.zoomScaleRatio - resolvedRatio) >= 0.01 {
                state.zoomScaleRatio = resolvedRatio
            }
            if state.isZoomed != zoomed {
                state.isZoomed = zoomed
            }
        }

        private func schedulePostLayoutRefit() {
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, let pdfView = self.pdfView, pdfView.document != nil else {
                    return
                }
                self.refitScale(in: pdfView, force: !self.state.isZoomed)
            }
        }

        // MARK: - Smart White-Margin Auto-Crop (100% Off-MainActor Analysis)

        private func scheduleCoalescedLayoutDocumentView(refitIfUnzoomed: Bool) {
            pendingCoalescedLayoutRefit = pendingCoalescedLayoutRefit || refitIfUnzoomed
            guard coalescedLayoutTask == nil else {
                return
            }
            coalescedLayoutTask = Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, !Task.isCancelled else {
                    return
                }
                let shouldRefit = self.pendingCoalescedLayoutRefit
                self.pendingCoalescedLayoutRefit = false
                self.coalescedLayoutTask = nil

                guard let pdfView = self.pdfView, let document = pdfView.document else {
                    return
                }
                let wasProgrammatic = self.isApplyingProgrammaticChange
                self.isApplyingProgrammaticChange = true
                pdfView.layoutDocumentView()
                if self.displayedPageIndex(in: pdfView, document: document) != self.state.currentPageIndex,
                   let targetPage = self.safePage(at: self.state.currentPageIndex, in: document) {
                    pdfView.go(to: targetPage)
                }
                self.isApplyingProgrammaticChange = wasProgrammatic

                if shouldRefit && !self.state.isZoomed {
                    self.refitScale(in: pdfView, force: true)
                }
            }
        }

        /// Applies any already-cached crop rects synchronously in O(1) on `@MainActor`
        /// and schedules ALL uncached visible + lookahead pixel analysis off `@MainActor`.
        @discardableResult
        private func applyAutoCrop(for document: PDFDocument, around centerIndex: Int) -> Bool {
            guard document.pageCount > 0 else {
                return false
            }

            let clampedCenter = min(max(centerIndex, 0), document.pageCount - 1)
            var visibleIndices: [Int] = [clampedCenter]
            if currentSpreadMode == .twoUp, clampedCenter + 1 < document.pageCount {
                visibleIndices.append(clampedCenter + 1)
            }

            var didModifyAnyPage = false
            var missingVisibleIndices: [Int] = []

            for pageIndex in visibleIndices {
                if evaluatedCropPageIndices.contains(pageIndex) {
                    if pagesNeedingLayoutAfterLookaheadCrop.remove(pageIndex) != nil {
                        didModifyAnyPage = true
                    }
                    continue
                }

                switch state.marginCropper.cachedCropRect(forPageIndex: pageIndex) {
                case .hit(let cropRect):
                    evaluatedCropPageIndices.insert(pageIndex)
                    if let cropRect, let page = document.page(at: pageIndex) {
                        if originalCropBoxes[pageIndex] == nil {
                            originalCropBoxes[pageIndex] = page.bounds(for: .cropBox)
                        }
                        page.setBounds(cropRect, for: .cropBox)
                        didModifyAnyPage = true
                    }
                case .miss:
                    if inFlightLookaheadPageIndex != pageIndex {
                        missingVisibleIndices.append(pageIndex)
                    }
                }
            }

            scheduleLookaheadAutoCrop(
                for: document,
                around: clampedCenter,
                visibleMissingIndices: missingVisibleIndices,
                excludingVisible: Set(visibleIndices)
            )

            return didModifyAnyPage
        }

        private func scheduleLookaheadAutoCrop(
            for document: PDFDocument,
            around centerIndex: Int,
            visibleMissingIndices: [Int],
            excludingVisible visibleIndices: Set<Int>
        ) {
            guard currentAutoCropEnabled else {
                return
            }

            let adjacentCandidates = [centerIndex + 1, centerIndex + 2, centerIndex - 1]
            let adjacentIndices = adjacentCandidates.filter { pageIndex in
                pageIndex >= 0
                    && pageIndex < document.pageCount
                    && !visibleIndices.contains(pageIndex)
                    && !evaluatedCropPageIndices.contains(pageIndex)
                    && inFlightLookaheadPageIndex != pageIndex
            }

            let orderedTargetIndices = visibleMissingIndices + adjacentIndices
            guard !orderedTargetIndices.isEmpty else {
                return
            }

            if lookaheadCropTask != nil,
               Set(orderedTargetIndices).isSubset(of: queuedLookaheadPageIndices) {
                return
            }

            guard let session = state.session, !session.isClosed else {
                return
            }

            let previousTask = lookaheadCropTask
            previousTask?.cancel()

            lookaheadTaskID &+= 1
            let taskID = lookaheadTaskID
            let cropper = state.marginCropper
            let generation = autoCropGeneration
            queuedLookaheadPageIndices = Set(orderedTargetIndices)
            let priority: TaskPriority = visibleMissingIndices.isEmpty ? .utility : .userInitiated

            lookaheadCropTask = Task.detached(priority: priority) { [weak self] in
                await previousTask?.value
                guard !Task.isCancelled else {
                    await MainActor.run {
                        self?.finishLookaheadCrop(taskID: taskID)
                    }
                    return
                }

                let existingHandle: IsolatedCGPDFHandle? = await MainActor.run {
                    self?.existingReusableLookaheadHandle(for: generation, session: session)
                }

                let cgHandle: IsolatedCGPDFHandle
                if let existingHandle {
                    cgHandle = existingHandle
                } else {
                    guard !Task.isCancelled,
                          let acquiredHandle = session.acquireIsolatedCGPDFDocument() else {
                        await MainActor.run {
                            self?.finishLookaheadCrop(taskID: taskID)
                        }
                        return
                    }
                    let didStore: Bool = await MainActor.run {
                        guard !Task.isCancelled, let coordinator = self else {
                            acquiredHandle.release()
                            return false
                        }
                        return coordinator.storeReusableLookaheadHandle(
                            acquiredHandle,
                            for: generation,
                            session: session
                        )
                    }
                    guard didStore else {
                        await MainActor.run {
                            self?.finishLookaheadCrop(taskID: taskID)
                        }
                        return
                    }
                    cgHandle = acquiredHandle
                }

                lookaheadLoop: for pageIndex in orderedTargetIndices {
                    guard !Task.isCancelled else {
                        break lookaheadLoop
                    }
                    let cropRect: CGRect?
                    switch await MainActor.run(body: {
                        guard let coordinator = self else {
                            return LookaheadStepDecision.stop
                        }
                        return coordinator.beginLookaheadCrop(
                            forPageIndex: pageIndex,
                            generation: generation,
                            taskID: taskID
                        )
                    }) {
                    case .render:
                        let cgPageNumber = pageIndex + 1
                        let evaluatedResult: CGRect?? = cgHandle.withDocument { cgDocument -> CGRect? in
                            guard cgPageNumber >= 1,
                                  cgPageNumber <= cgDocument.numberOfPages,
                                  let cgPage = cgDocument.page(at: cgPageNumber) else {
                                return nil
                            }
                            return cropper.cropRect(for: cgPage, pageIndex: pageIndex)
                        }
                        guard let resolvedCropRect = evaluatedResult else {
                            break lookaheadLoop
                        }
                        cropRect = resolvedCropRect
                    case .skip:
                        continue
                    case .stop:
                        break lookaheadLoop
                    }

                    let shouldContinue = await MainActor.run {
                        guard let coordinator = self else {
                            return false
                        }
                        return coordinator.applyLookaheadCropResult(
                            cropRect,
                            forPageIndex: pageIndex,
                            generation: generation,
                            taskID: taskID
                        )
                    }
                    guard shouldContinue, !Task.isCancelled else {
                        break lookaheadLoop
                    }
                }

                await MainActor.run {
                    self?.finishLookaheadCrop(taskID: taskID)
                }
            }
        }

        private func existingReusableLookaheadHandle(
            for generation: UInt64,
            session: DecryptedPDFSession
        ) -> IsolatedCGPDFHandle? {
            guard autoCropGeneration == generation,
                  currentAutoCropEnabled,
                  state.session === session,
                  !session.isClosed,
                  reusableLookaheadHandleGeneration == generation,
                  reusableLookaheadHandleSession === session else {
                return nil
            }
            return reusableLookaheadHandle
        }

        private func storeReusableLookaheadHandle(
            _ handle: IsolatedCGPDFHandle,
            for generation: UInt64,
            session: DecryptedPDFSession
        ) -> Bool {
            guard autoCropGeneration == generation,
                  currentAutoCropEnabled,
                  state.session === session,
                  !session.isClosed else {
                handle.release()
                return false
            }
            if reusableLookaheadHandle !== handle {
                reusableLookaheadHandle?.release()
                reusableLookaheadHandle = handle
            }
            reusableLookaheadHandleGeneration = generation
            reusableLookaheadHandleSession = session
            return true
        }

        private func releaseReusableLookaheadHandle() {
            reusableLookaheadHandle?.release()
            reusableLookaheadHandle = nil
            reusableLookaheadHandleGeneration = 0
            reusableLookaheadHandleSession = nil
        }

        private func beginLookaheadCrop(
            forPageIndex pageIndex: Int,
            generation: UInt64,
            taskID: UInt64
        ) -> LookaheadStepDecision {
            guard autoCropGeneration == generation,
                  lookaheadTaskID == taskID,
                  currentAutoCropEnabled,
                  let session = state.session,
                  !session.isClosed,
                  let document = croppedDocument,
                  pdfView?.document === document else {
                return .stop
            }

            if evaluatedCropPageIndices.contains(pageIndex) {
                queuedLookaheadPageIndices.remove(pageIndex)
                return .skip
            }

            guard pageIndex >= 0, pageIndex < document.pageCount else {
                queuedLookaheadPageIndices.remove(pageIndex)
                return .skip
            }

            inFlightLookaheadPageIndex = pageIndex
            inFlightLookaheadTaskID = taskID
            return .render
        }

        private func applyLookaheadCropResult(
            _ cropRect: CGRect?,
            forPageIndex pageIndex: Int,
            generation: UInt64,
            taskID: UInt64
        ) -> Bool {
            if inFlightLookaheadTaskID == taskID {
                inFlightLookaheadPageIndex = nil
                inFlightLookaheadTaskID = nil
            }
            if lookaheadTaskID == taskID {
                queuedLookaheadPageIndices.remove(pageIndex)
            }

            guard autoCropGeneration == generation,
                  currentAutoCropEnabled,
                  let document = croppedDocument,
                  let pdfView,
                  pdfView.document === document else {
                return false
            }

            if !evaluatedCropPageIndices.contains(pageIndex) {
                evaluatedCropPageIndices.insert(pageIndex)

                if let cropRect,
                   let page = document.page(at: pageIndex) {
                    if originalCropBoxes[pageIndex] == nil {
                        originalCropBoxes[pageIndex] = page.bounds(for: .cropBox)
                    }
                    page.setBounds(cropRect, for: .cropBox)

                    if isPageCurrentlyVisible(pageIndex) {
                        scheduleCoalescedLayoutDocumentView(refitIfUnzoomed: !state.isZoomed)
                    } else {
                        pagesNeedingLayoutAfterLookaheadCrop.insert(pageIndex)
                    }
                }
            }

            return lookaheadTaskID == taskID
        }

        private func isPageCurrentlyVisible(_ pageIndex: Int) -> Bool {
            if pageIndex == state.currentPageIndex {
                return true
            }
            return currentSpreadMode == .twoUp && pageIndex == state.currentPageIndex + 1
        }

        private func finishLookaheadCrop(taskID: UInt64) {
            if inFlightLookaheadTaskID == taskID {
                inFlightLookaheadPageIndex = nil
                inFlightLookaheadTaskID = nil
            }
            guard lookaheadTaskID == taskID else {
                return
            }
            lookaheadCropTask = nil
            queuedLookaheadPageIndices.removeAll()
        }

        private func cancelLookaheadCrop(invalidateDocumentGeneration: Bool = true) {
            lookaheadTaskID &+= 1
            lookaheadCropTask?.cancel()
            queuedLookaheadPageIndices.removeAll()
            if invalidateDocumentGeneration {
                autoCropGeneration &+= 1
                inFlightLookaheadPageIndex = nil
                inFlightLookaheadTaskID = nil
                releaseReusableLookaheadHandle()
            }
        }

        internal var isLookaheadTaskActive: Bool {
            guard let task = lookaheadCropTask else {
                return false
            }
            return !task.isCancelled
        }

        internal func waitForLookaheadCropCompletion() async {
            while let task = lookaheadCropTask {
                let taskIDBeforeAwait = lookaheadTaskID
                await task.value
                if lookaheadCropTask == nil || lookaheadTaskID == taskIDBeforeAwait {
                    break
                }
            }
        }

        private func restoreAllOriginalCropBoxes() {
            if let document = croppedDocument {
                for (pageIndex, originalBounds) in originalCropBoxes {
                    document.page(at: pageIndex)?.setBounds(originalBounds, for: .cropBox)
                }
            }
            originalCropBoxes.removeAll()
            evaluatedCropPageIndices.removeAll()
            pagesNeedingLayoutAfterLookaheadCrop.removeAll()
        }

        private func refreshLayoutAfterCropChange(
            in pdfView: PDFView,
            document: PDFDocument,
            pageIndex: Int
        ) {
            let wasProgrammatic = isApplyingProgrammaticChange
            isApplyingProgrammaticChange = true
            pdfView.layoutDocumentView()
            if let currentPage = safePage(at: pageIndex, in: document) {
                pdfView.go(to: currentPage)
            }
            isApplyingProgrammaticChange = wasProgrammatic
        }

        // MARK: - Page Lookup Helpers

        private func safePage(at index: Int, in document: PDFDocument) -> PDFPage? {
            guard document.pageCount > 0 else {
                return nil
            }
            let clamped = min(max(index, 0), document.pageCount - 1)
            return document.page(at: clamped)
        }

        private func displayedPageIndex(in pdfView: PDFView, document: PDFDocument) -> Int? {
            guard let currentPage = pdfView.currentPage else {
                return nil
            }
            let index = document.index(for: currentPage)
            return index == NSNotFound ? nil : index
        }
    }
}
