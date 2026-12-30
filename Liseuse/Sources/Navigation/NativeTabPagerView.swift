import SwiftUI
import UIKit

/// Dismisses any active first-responder software keyboard cleanly across the current window scene.
@MainActor
func dismissActiveKeyboard() {
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil,
        from: nil,
        for: nil
    )
}

/// Custom horizontal paging `UIScrollView` that natively cancels content touches (including
/// `UIButton` and `UISwitch`), locks directionally against vertical `ScrollView`s, and honors
/// horizontal exclusion zones (such as Library filter chips and Settings sliders).
@MainActor
final class TabPagerScrollView: UIScrollView, UIGestureRecognizerDelegate {
    var isSwipeEnabled: Bool = true {
        didSet {
            if isScrollEnabled != isSwipeEnabled {
                isScrollEnabled = isSwipeEnabled
            }
        }
    }

    var exclusionRects: [CGRect] = []
    var exclusionRectsProvider: (() -> [CGRect])?
    var activePageViewProvider: (() -> UIView?)?
    var onInteractionPossiblyInterrupted: (() -> Void)?

    var isMidPageTransition: Bool {
        if isDecelerating {
            return true
        }
        guard bounds.width > 0, bounds.width.isFinite, contentOffset.x.isFinite else {
            return false
        }
        let nearestPageOffset = (contentOffset.x / bounds.width).rounded() * bounds.width
        return abs(contentOffset.x - nearestPageOffset) > 0.5
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static let horizontalIntentMultiplier: CGFloat = 1.35

    private func configure() {
        isPagingEnabled = true
        isDirectionalLockEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bounces = true
        alwaysBounceVertical = false
        alwaysBounceHorizontal = true
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = false
        canCancelContentTouches = true
        scrollsToTop = false
        keyboardDismissMode = .onDrag
        backgroundColor = .clear
        isOpaque = false
        autoresizingMask = []
        panGestureRecognizer.addTarget(self, action: #selector(handlePanGestureStateChanged(_:)))
    }

    @objc private func handlePanGestureStateChanged(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .ended, .cancelled, .failed:
            onInteractionPossiblyInterrupted?()
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onInteractionPossiblyInterrupted?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        onInteractionPossiblyInterrupted?()
    }

    /// Critical UIKit override: `UIScrollView` defaults to returning `false` for `UIControl`
    /// subclasses (`UIButton`, `UISwitch`), which prevents horizontal drags started on buttons
    /// or toggles from panning the pager. Returning `true` cancels control touches cleanly once
    /// a horizontal swipe begins (while preserving `UISlider` drags).
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UISlider {
            return false
        }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        guard isSwipeEnabled else {
            onInteractionPossiblyInterrupted?()
            return false
        }

        if isMidPageTransition {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        let locationInSelf = panGestureRecognizer.location(in: self)
        if shouldRejectTouch(in: hitTest(locationInSelf, with: nil)) {
            onInteractionPossiblyInterrupted?()
            return false
        }

        let activeExclusionRects = exclusionRectsProvider?() ?? exclusionRects
        if !activeExclusionRects.isEmpty {
            let locationInPage = activePageLocation(for: panGestureRecognizer)
            if activeExclusionRects.contains(where: { $0.contains(locationInPage) }) {
                onInteractionPossiblyInterrupted?()
                return false
            }
        }

        let translation = panGestureRecognizer.translation(in: self)
        let velocity = panGestureRecognizer.velocity(in: self)
        guard Self.shouldBeginHorizontalSwipe(translation: translation, velocity: velocity) else {
            onInteractionPossiblyInterrupted?()
            return false
        }

        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func shouldRejectTouch(in hitView: UIView?) -> Bool {
        var current = hitView
        while let view = current, view !== self {
            if view is UISlider {
                return true
            }
            if let childScrollView = view as? UIScrollView {
                let isHorizontallyScrollable = childScrollView.contentSize.width > childScrollView.bounds.width + 1
                if isHorizontallyScrollable {
                    return true
                }
                if childScrollView.isDecelerating || childScrollView.isDragging {
                    return true
                }
            }
            current = view.superview
        }
        return false
    }

    static func shouldBeginHorizontalSwipe(
        translation: CGPoint,
        velocity: CGPoint
    ) -> Bool {
        if translation != .zero {
            return abs(translation.x) > abs(translation.y) * horizontalIntentMultiplier
        }
        if velocity != .zero {
            return abs(velocity.x) > abs(velocity.y) * horizontalIntentMultiplier
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGestureRecognizer,
              isSwipeEnabled,
              otherGestureRecognizer !== gestureRecognizer,
              let otherView = otherGestureRecognizer.view,
              otherView !== self,
              otherView.isDescendant(of: self) else {
            return false
        }

        if let otherScrollView = otherView as? UIScrollView,
           otherGestureRecognizer === otherScrollView.panGestureRecognizer {
            // Never require vertical or horizontal child UIScrollViews to wait for the horizontal
            // pager to fail so vertical scrolling begins immediately with zero dead-zone.
            return false
        }

        if otherView is UISlider {
            return false
        }

        // Defeat nested pan recognizers (including UIScreenEdgePanGestureRecognizer and iOS 26's
        // UINavigationController.interactiveContentPopGestureRecognizer / interactivePopGestureRecognizer)
        // when at tab root (`isSwipeEnabled == true`).
        if otherGestureRecognizer is UIPanGestureRecognizer {
            return true
        }

        return false
    }

    func activePageLocation(for recognizer: UIGestureRecognizer) -> CGPoint {
        let referenceView = activePageViewProvider?() ?? superview ?? self
        return recognizer.location(in: referenceView)
    }
}

/// UIKit-backed horizontal paging container hosting one persistent `UIHostingController` per tab.
@MainActor
struct NativeTabPagerView<PageContent: View>: UIViewControllerRepresentable {
    let pageCount: Int
    let selectedIndex: Int
    let scrubProgress: CGFloat?
    let isScrubbing: Bool
    let isSwipeEnabled: Bool
    let isContentInteractionBlocked: Bool
    let exclusionRectsProvider: () -> [CGRect]
    let reduceMotion: Bool
    let liveProgress: TabPagerLiveProgress?
    let rootViewContentVersion: AnyHashable?
    let onInteractiveProgressChanged: (CGFloat?) -> Void
    let onCommittedIndexChanged: (Int) -> Void
    let onInteractionStateChanged: (_ isDragging: Bool, _ isDecelerating: Bool) -> Void
    let pageContent: (Int) -> PageContent

    init(
        pageCount: Int,
        selectedIndex: Int,
        scrubProgress: CGFloat? = nil,
        isScrubbing: Bool = false,
        isSwipeEnabled: Bool,
        isContentInteractionBlocked: Bool,
        exclusionRectsProvider: @escaping () -> [CGRect] = { [] },
        reduceMotion: Bool,
        liveProgress: TabPagerLiveProgress? = nil,
        rootViewContentVersion: AnyHashable? = nil,
        onInteractiveProgressChanged: @escaping (CGFloat?) -> Void = { _ in },
        onCommittedIndexChanged: @escaping (Int) -> Void,
        onInteractionStateChanged: @escaping (_ isDragging: Bool, _ isDecelerating: Bool) -> Void,
        pageContent: @escaping (Int) -> PageContent
    ) {
        self.pageCount = pageCount
        self.selectedIndex = selectedIndex
        self.scrubProgress = scrubProgress
        self.isScrubbing = isScrubbing
        self.isSwipeEnabled = isSwipeEnabled
        self.isContentInteractionBlocked = isContentInteractionBlocked
        self.exclusionRectsProvider = exclusionRectsProvider
        self.reduceMotion = reduceMotion
        self.liveProgress = liveProgress
        self.rootViewContentVersion = rootViewContentVersion
        self.onInteractiveProgressChanged = onInteractiveProgressChanged
        self.onCommittedIndexChanged = onCommittedIndexChanged
        self.onInteractionStateChanged = onInteractionStateChanged
        self.pageContent = pageContent
    }

    func makeUIViewController(context: Context) -> TabPagerViewController<PageContent> {
        let controller = TabPagerViewController<PageContent>(
            pageCount: pageCount,
            initialSelectedIndex: selectedIndex,
            initialRootViewContentVersion: rootViewContentVersion,
            pageContent: pageContent
        )
        controller.update(
            selectedIndex: selectedIndex,
            scrubProgress: scrubProgress,
            isSwipeEnabled: isSwipeEnabled,
            isContentInteractionBlocked: isContentInteractionBlocked,
            exclusionRectsProvider: exclusionRectsProvider,
            reduceMotion: reduceMotion,
            liveProgress: liveProgress,
            rootViewContentVersion: rootViewContentVersion,
            onInteractiveProgressChanged: onInteractiveProgressChanged,
            onCommittedIndexChanged: onCommittedIndexChanged,
            onInteractionStateChanged: onInteractionStateChanged,
            pageContent: pageContent
        )
        return controller
    }

    func updateUIViewController(
        _ uiViewController: TabPagerViewController<PageContent>,
        context: Context
    ) {
        uiViewController.update(
            selectedIndex: selectedIndex,
            scrubProgress: scrubProgress,
            isSwipeEnabled: isSwipeEnabled,
            isContentInteractionBlocked: isContentInteractionBlocked,
            exclusionRectsProvider: exclusionRectsProvider,
            reduceMotion: reduceMotion,
            liveProgress: liveProgress,
            rootViewContentVersion: rootViewContentVersion,
            onInteractiveProgressChanged: onInteractiveProgressChanged,
            onCommittedIndexChanged: onCommittedIndexChanged,
            onInteractionStateChanged: onInteractionStateChanged,
            pageContent: pageContent
        )
    }
}

@MainActor
private final class TransparentTabHostingController<Content: View>: UIHostingController<Content> {
    var onLayoutOrAppear: ((_ force: Bool) -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayoutOrAppear?(false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onLayoutOrAppear?(true)
    }
}

@MainActor
final class TabPagerViewController<PageContent: View>: UIViewController, UIScrollViewDelegate {
    private struct HostedNavigationConfigKey: Equatable {
        let navControllerID: ObjectIdentifier
        let rootViewControllerID: ObjectIdentifier?
        let viewControllerCount: Int
        let hasTransitionCoordinator: Bool
        let isSwipeEnabled: Bool
    }

    let scrollView = TabPagerScrollView()
    private var hostingControllers: [TransparentTabHostingController<PageContent>] = []
    private var hostedNavigationConfigCache: [ObjectIdentifier: HostedNavigationConfigKey] = [:]

    private var currentCommittedIndex: Int
    private var lastObservedSelectedIndex: Int
    private var pendingUserCommit: TabPagerPendingCommit? = nil
    private var currentScrubProgress: CGFloat? = nil
    private var didEndLiveScrub: Bool = false
    private var currentReduceMotion: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var isAdjustingLayout: Bool = false
    private var isUserInteracting: Bool = false
    private var isProgrammaticScrollAnimating: Bool = false
    private var isRecoveryCheckScheduled: Bool = false
    private var isConfiguringHostedNavigationControllers: Bool = false
    private var didConfigureHostedNavControllers: Bool = false
    private var observedTransitionCoordinatorID: ObjectIdentifier? = nil
    private var interactionEpoch: UInt64 = 0

    private var lastRootViewSelectedIndex: Int? = nil
    private var lastRootViewSwipeEnabled: Bool? = nil
    private var lastObservedContentInteractionBlocked: Bool? = nil
    private var lastRootViewContentVersion: AnyHashable? = nil
    private var hasAppliedRootViewContentVersion: Bool = false

    private var liveProgress: TabPagerLiveProgress?
    private var onInteractiveProgressChanged: ((CGFloat?) -> Void)?
    private var onCommittedIndexChanged: ((Int) -> Void)?
    private var onInteractionStateChanged: ((_ isDragging: Bool, _ isDecelerating: Bool) -> Void)?

    var committedIndex: Int {
        currentCommittedIndex
    }

    var hasPendingUserCommit: Bool {
        pendingUserCommit != nil
    }

    init(
        pageCount: Int,
        initialSelectedIndex: Int,
        initialRootViewContentVersion: AnyHashable? = nil,
        pageContent: (Int) -> PageContent
    ) {
        let safeCount = max(0, pageCount)
        let clampedInitial = safeCount > 0
            ? min(max(initialSelectedIndex, 0), safeCount - 1)
            : 0
        self.currentCommittedIndex = clampedInitial
        self.lastObservedSelectedIndex = clampedInitial
        if let initialRootViewContentVersion {
            self.lastRootViewContentVersion = initialRootViewContentVersion
            self.hasAppliedRootViewContentVersion = true
        }
        super.init(nibName: nil, bundle: nil)

        self.hostingControllers = (0..<safeCount).map { index in
            let hostingController = TransparentTabHostingController(rootView: pageContent(index))
            let isActivePage = (index == clampedInitial)
            hostingController.view.backgroundColor = .clear
            hostingController.view.isOpaque = false
            hostingController.view.autoresizingMask = []
            hostingController.view.isUserInteractionEnabled = isActivePage
            hostingController.view.accessibilityElementsHidden = !isActivePage
            hostingController.onLayoutOrAppear = { [weak self, weak hostingController] force in
                guard let self, let hostingController else {
                    return
                }
                guard !self.isConfiguringHostedNavigationControllers else {
                    return
                }
                self.isConfiguringHostedNavigationControllers = true
                defer { self.isConfiguringHostedNavigationControllers = false }
                self.configureHostedNavigationController(
                    for: hostingController,
                    isSwipeEnabled: self.scrollView.isSwipeEnabled,
                    force: force
                )
            }
            return hostingController
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false

        scrollView.delegate = self
        scrollView.activePageViewProvider = { [weak self] in
            guard let self, self.hostingControllers.indices.contains(self.currentCommittedIndex) else {
                return nil
            }
            return self.hostingControllers[self.currentCommittedIndex].view
        }
        scrollView.onInteractionPossiblyInterrupted = { [weak self] in
            self?.scheduleStuckInteractionRecoveryCheck()
        }
        view.addSubview(scrollView)

        for hostingController in hostingControllers {
            addChild(hostingController)
            scrollView.addSubview(hostingController.view)
            hostingController.didMove(toParent: self)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            return
        }

        guard bounds.size != lastLayoutSize else {
            if !didConfigureHostedNavControllers {
                configureHostedNavigationControllers(isSwipeEnabled: scrollView.isSwipeEnabled)
            }
            return
        }

        isAdjustingLayout = true
        defer { isAdjustingLayout = false }

        scrollView.frame = bounds
        let pageWidth = bounds.width
        let pageHeight = bounds.height
        scrollView.contentSize = CGSize(
            width: pageWidth * CGFloat(hostingControllers.count),
            height: pageHeight
        )

        for (index, hostingController) in hostingControllers.enumerated() {
            hostingController.view.frame = CGRect(
                x: CGFloat(index) * pageWidth,
                y: 0,
                width: pageWidth,
                height: pageHeight
            )
        }

        configureHostedNavigationControllers(isSwipeEnabled: scrollView.isSwipeEnabled)

        lastLayoutSize = bounds.size
        isProgrammaticScrollAnimating = false

        if !scrollView.isDragging {
            let shouldCancelInteraction = isUserInteracting || scrollView.isDecelerating
            isUserInteracting = false
            let targetX: CGFloat
            if let scrubProgress = currentScrubProgress {
                targetX = clampedOffsetX(forProgress: scrubProgress, pageWidth: pageWidth)
            } else {
                targetX = CGFloat(currentCommittedIndex) * pageWidth
            }
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
            if shouldCancelInteraction {
                interactionEpoch &+= 1
                notifyInteractionReset(deferred: true)
            }
        }
    }

    func applyLiveScrubProgress(_ scrubProgress: CGFloat?) {
        let previousScrubProgress = currentScrubProgress
        currentScrubProgress = scrubProgress

        if let scrubProgress {
            pendingUserCommit = nil
            liveProgress?.clearPendingCommit()
            let pageWidth = scrollView.bounds.width
            guard pageWidth > 0, !scrollView.isDragging else {
                return
            }
            let wasDeceleratingOrInteracting = isUserInteracting || scrollView.isDecelerating
            if wasDeceleratingOrInteracting {
                cancelActiveUserInteraction(deferCallbacks: true)
            }
            isProgrammaticScrollAnimating = false
            let targetX = clampedOffsetX(forProgress: scrubProgress, pageWidth: pageWidth)
            if wasDeceleratingOrInteracting || abs(scrollView.contentOffset.x - targetX) > 0.25 {
                isAdjustingLayout = true
                scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                isAdjustingLayout = false
            }
        } else if previousScrubProgress != nil {
            didEndLiveScrub = true
        }
    }

    func update(
        selectedIndex: Int,
        scrubProgress: CGFloat? = nil,
        isSwipeEnabled: Bool,
        isContentInteractionBlocked: Bool,
        exclusionRects: [CGRect] = [],
        exclusionRectsProvider: (() -> [CGRect])? = nil,
        reduceMotion: Bool,
        liveProgress: TabPagerLiveProgress? = nil,
        rootViewContentVersion: AnyHashable? = nil,
        onInteractiveProgressChanged: @escaping (CGFloat?) -> Void = { _ in },
        onCommittedIndexChanged: @escaping (Int) -> Void,
        onInteractionStateChanged: @escaping (_ isDragging: Bool, _ isDecelerating: Bool) -> Void,
        pageContent: (Int) -> PageContent
    ) {
        if self.liveProgress !== liveProgress {
            self.liveProgress?.onLiveScrubChanged = nil
            self.liveProgress = liveProgress
        }
        liveProgress?.onLiveScrubChanged = { [weak self] progress in
            self?.applyLiveScrubProgress(progress)
        }
        self.onInteractiveProgressChanged = onInteractiveProgressChanged
        self.onCommittedIndexChanged = onCommittedIndexChanged
        self.onInteractionStateChanged = onInteractionStateChanged
        self.currentReduceMotion = reduceMotion

        let previousSwipeEnabled = scrollView.isSwipeEnabled
        scrollView.isSwipeEnabled = isSwipeEnabled
        if let exclusionRectsProvider {
            scrollView.exclusionRectsProvider = exclusionRectsProvider
            scrollView.exclusionRects = []
        } else {
            scrollView.exclusionRectsProvider = nil
            scrollView.exclusionRects = exclusionRects
        }
        if !didConfigureHostedNavControllers || isSwipeEnabled != previousSwipeEnabled {
            configureHostedNavigationControllers(isSwipeEnabled: isSwipeEnabled)
        }

        let clampedSelectedIndex = clampedIndex(selectedIndex)
        let resolvedScrubProgress = scrubProgress ?? liveProgress?.scrubProgress
        let previousScrubProgress = currentScrubProgress
        let didFinishScrub = (previousScrubProgress != nil && resolvedScrubProgress == nil)
            || (didEndLiveScrub && resolvedScrubProgress == nil)
        currentScrubProgress = resolvedScrubProgress
        if resolvedScrubProgress != nil || didFinishScrub {
            didEndLiveScrub = false
        }

        // Starting a bottom-bar scrub supersedes any pending swipe commit.
        if resolvedScrubProgress != nil {
            pendingUserCommit = nil
            liveProgress?.clearPendingCommit()
        }

        let previousObservedSelectedIndex = lastObservedSelectedIndex
        var isStalePendingUpdate = false
        if let pending = pendingUserCommit {
            switch TabPagerSelectionReconciler.reconcile(
                incomingSelectedIndex: clampedSelectedIndex,
                pendingCommit: pending
            ) {
            case .caughtUp:
                pendingUserCommit = nil
                liveProgress?.reconcileParentSelection(clampedSelectedIndex)
                lastObservedSelectedIndex = clampedSelectedIndex
            case .ignoreStale:
                if !isSwipeEnabled && previousSwipeEnabled {
                    pendingUserCommit = nil
                    liveProgress?.clearPendingCommit()
                    lastObservedSelectedIndex = clampedSelectedIndex
                } else {
                    isStalePendingUpdate = true
                }
            case .overrideWithNewSelection:
                pendingUserCommit = nil
                liveProgress?.reconcileParentSelection(clampedSelectedIndex)
                lastObservedSelectedIndex = clampedSelectedIndex
            }
        } else {
            if !isSwipeEnabled && previousSwipeEnabled {
                liveProgress?.clearPendingCommit()
            } else if !isUserInteracting && resolvedScrubProgress == nil {
                liveProgress?.reconcileParentSelection(clampedSelectedIndex)
            }
            lastObservedSelectedIndex = clampedSelectedIndex
        }

        let didParentSelectionChange = !isStalePendingUpdate
            && (clampedSelectedIndex != previousObservedSelectedIndex)
        let effectiveSelectedIndex: Int
        if isStalePendingUpdate {
            effectiveSelectedIndex = currentCommittedIndex
        } else if isUserInteracting && !didParentSelectionChange {
            effectiveSelectedIndex = currentCommittedIndex
        } else {
            effectiveSelectedIndex = clampedSelectedIndex
        }

        // Keep UIKit hit-testing and accessibility disabled on inactive pages, and keep hit-testing
        // disabled during active drag/deceleration/scrub/cooldown invincibility, while keeping
        // `scrollView.isUserInteractionEnabled == true` so the user can still start a chained
        // horizontal swipe immediately.
        for (index, hostingController) in hostingControllers.enumerated() {
            let isActivePage = (index == effectiveSelectedIndex)
            let shouldAllowInteraction = isActivePage && !isContentInteractionBlocked
            if hostingController.view.isUserInteractionEnabled != shouldAllowInteraction {
                hostingController.view.isUserInteractionEnabled = shouldAllowInteraction
            }
            let shouldHideAccessibility = !isActivePage
            if hostingController.view.accessibilityElementsHidden != shouldHideAccessibility {
                hostingController.view.accessibilityElementsHidden = shouldHideAccessibility
            }
        }

        // Skip re-assigning all 4 `UIHostingController.rootView`s whenever the caller supplies a
        // content-version signature that has not changed (eliminating synchronous 4-tab rebuilds on
        // tab taps, swipe commits, scrub commits, and scroll-to-top retaps), and fall back to the
        // interactive/blocked/stale guards when no signature is provided.
        let shouldRebuildRootViews: Bool
        if let rootViewContentVersion {
            shouldRebuildRootViews = !isStalePendingUpdate
                && (!hasAppliedRootViewContentVersion || lastRootViewContentVersion != rootViewContentVersion)
        } else {
            let isBlockedOnlyTransition = (lastObservedContentInteractionBlocked != nil)
                && (lastObservedContentInteractionBlocked != isContentInteractionBlocked)
                && lastRootViewSelectedIndex == effectiveSelectedIndex
                && lastRootViewSwipeEnabled == isSwipeEnabled
            let isHighFrequencyInteractiveFrame = (isUserInteracting || resolvedScrubProgress != nil)
                && lastRootViewSelectedIndex == effectiveSelectedIndex
                && lastRootViewSwipeEnabled == isSwipeEnabled
            shouldRebuildRootViews = !isHighFrequencyInteractiveFrame
                && !isBlockedOnlyTransition
                && !isStalePendingUpdate
        }
        lastObservedContentInteractionBlocked = isContentInteractionBlocked

        if shouldRebuildRootViews {
            for (index, hostingController) in hostingControllers.enumerated() {
                hostingController.rootView = pageContent(index)
            }
            lastRootViewSelectedIndex = effectiveSelectedIndex
            lastRootViewSwipeEnabled = isSwipeEnabled
            if let rootViewContentVersion {
                lastRootViewContentVersion = rootViewContentVersion
                hasAppliedRootViewContentVersion = true
            }
        }

        let pageWidth = scrollView.bounds.width
        guard pageWidth > 0 else {
            currentCommittedIndex = effectiveSelectedIndex
            return
        }

        // Stale parent binding arrived before the parent caught up to `pendingUserCommit`.
        // Keep `currentCommittedIndex` and `scrollView.contentOffset` untouched.
        if isStalePendingUpdate {
            return
        }

        // If swiping was disabled mid-drag (e.g., selection mode or subroute push),
        // cancel interactive state and settle cleanly without triggering delegate callbacks.
        if !isSwipeEnabled && (isUserInteracting || scrollView.isDecelerating) {
            interactionEpoch &+= 1
            isUserInteracting = false
            isProgrammaticScrollAnimating = false
            pendingUserCommit = nil
            liveProgress?.clearPendingCommit()
            currentCommittedIndex = clampedSelectedIndex
            lastObservedSelectedIndex = clampedSelectedIndex
            let targetX = CGFloat(clampedSelectedIndex) * pageWidth
            if scrollView.isDecelerating || abs(scrollView.contentOffset.x - targetX) > 0.5 {
                isAdjustingLayout = true
                scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                isAdjustingLayout = false
            }
            return
        }

        // 1. Live bottom tab-bar scrubbing drives the pager continuously without animation.
        if let resolvedScrubProgress {
            if !scrollView.isDragging {
                let wasDeceleratingOrInteracting = isUserInteracting || scrollView.isDecelerating
                if wasDeceleratingOrInteracting {
                    cancelActiveUserInteraction(deferCallbacks: true)
                }
                isProgrammaticScrollAnimating = false
                let targetX = clampedOffsetX(forProgress: resolvedScrubProgress, pageWidth: pageWidth)
                if wasDeceleratingOrInteracting || abs(scrollView.contentOffset.x - targetX) > 0.25 {
                    isAdjustingLayout = true
                    scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                    isAdjustingLayout = false
                }
            }
            return
        }

        // 2. Scrubbing just ended -> smoothly settle on the committed tab.
        if didFinishScrub {
            if isUserInteracting || scrollView.isDecelerating {
                cancelActiveUserInteraction(deferCallbacks: true)
            }
            currentCommittedIndex = clampedSelectedIndex
            let targetX = CGFloat(clampedSelectedIndex) * pageWidth
            scrollToOffsetX(targetX, animated: !reduceMotion)
            return
        }

        // 3. Programmatic tab switch (direct tap or external selection change).
        //    Also preempts active deceleration when a different tab is selected.
        if !scrollView.isDragging {
            let selectionChanged = clampedSelectedIndex != currentCommittedIndex
            if isUserInteracting {
                if selectionChanged && didParentSelectionChange {
                    cancelActiveUserInteraction(deferCallbacks: true)
                    currentCommittedIndex = clampedSelectedIndex
                    let targetX = CGFloat(clampedSelectedIndex) * pageWidth
                    scrollToOffsetX(targetX, animated: !reduceMotion)
                }
            } else {
                currentCommittedIndex = clampedSelectedIndex
                let targetX = CGFloat(clampedSelectedIndex) * pageWidth
                let needsOffsetUpdate = abs(scrollView.contentOffset.x - targetX) > 0.5
                if needsOffsetUpdate && (selectionChanged || !isProgrammaticScrollAnimating) {
                    scrollToOffsetX(targetX, animated: !reduceMotion)
                }
            }
        }
    }

    // MARK: - UIScrollViewDelegate

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dismissActiveKeyboard()
        pendingUserCommit = nil
        didEndLiveScrub = false
        interactionEpoch &+= 1
        isProgrammaticScrollAnimating = false
        isUserInteracting = true
        if let liveProgress {
            if scrollView.bounds.width > 0 {
                emitInteractiveProgress(scrollView.contentOffset.x / scrollView.bounds.width)
            }
            liveProgress.clearPendingCommit()
        }
        onInteractionStateChanged?(true, false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingLayout, isUserInteracting else {
            return
        }
        let pageWidth = scrollView.bounds.width
        guard pageWidth > 0 else {
            return
        }
        let progress = scrollView.contentOffset.x / pageWidth
        emitInteractiveProgress(progress)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if decelerate {
            onInteractionStateChanged?(false, true)
        } else {
            finishUserPaging(scrollView)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        finishUserPaging(scrollView)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        isProgrammaticScrollAnimating = false
    }

    // MARK: - Helpers

    private func configureHostedNavigationControllers(isSwipeEnabled: Bool, force: Bool = true) {
        guard !isConfiguringHostedNavigationControllers else {
            return
        }
        isConfiguringHostedNavigationControllers = true
        defer { isConfiguringHostedNavigationControllers = false }

        for hostingController in hostingControllers {
            configureHostedNavigationController(
                for: hostingController,
                isSwipeEnabled: isSwipeEnabled,
                force: force
            )
        }
        if isViewLoaded {
            didConfigureHostedNavControllers = true
        }
    }

    private func configureHostedNavigationController(
        for hostingController: TransparentTabHostingController<PageContent>,
        isSwipeEnabled: Bool,
        force: Bool
    ) {
        let hostingID = ObjectIdentifier(hostingController)
        let navController = findFirstNavigationController(in: hostingController)
        let configKey: HostedNavigationConfigKey? = navController.map { nav in
            HostedNavigationConfigKey(
                navControllerID: ObjectIdentifier(nav),
                rootViewControllerID: nav.viewControllers.first.map(ObjectIdentifier.init),
                viewControllerCount: nav.viewControllers.count,
                hasTransitionCoordinator: nav.transitionCoordinator != nil,
                isSwipeEnabled: isSwipeEnabled
            )
        }

        if !force,
           hostingController.isViewLoaded,
           hostingController.view.backgroundColor == .clear,
           !hostingController.view.isOpaque,
           let navController,
           let configKey,
           !configKey.hasTransitionCoordinator,
           hostedNavigationConfigCache[hostingID] == configKey,
           navController.isViewLoaded,
           navController.view.backgroundColor == .clear,
           !navController.view.isOpaque {
            return
        }

        if hostingController.isViewLoaded {
            makeViewTransparentIfNeeded(hostingController.view)
        }
        configureHostedNavigationControllers(
            in: hostingController,
            isSwipeEnabled: isSwipeEnabled
        )

        if let configKey {
            hostedNavigationConfigCache[hostingID] = configKey
        } else {
            hostedNavigationConfigCache.removeValue(forKey: hostingID)
        }
    }

    private func findFirstNavigationController(
        in controller: UIViewController
    ) -> UINavigationController? {
        if let navController = controller as? UINavigationController {
            return navController
        }
        for child in controller.children {
            if let found = findFirstNavigationController(in: child) {
                return found
            }
        }
        return nil
    }

    private func makeViewTransparentIfNeeded(_ targetView: UIView) {
        if targetView.backgroundColor != .clear {
            targetView.backgroundColor = .clear
        }
        if targetView.isOpaque {
            targetView.isOpaque = false
        }
    }

    private func isEligibleNavigationWrapperView(_ candidate: UIView) -> Bool {
        !(candidate is UINavigationBar)
            && !(candidate is UIToolbar)
            && !(candidate is UIScrollView)
            && !(candidate is UIControl)
            && !(candidate is UIVisualEffectView)
    }

    private func clearNavigationRootContainers(in navController: UINavigationController) {
        var isPoppingToRoot = false
        if let coordinator = navController.transitionCoordinator {
            if let rootVC = navController.viewControllers.first,
               coordinator.viewController(forKey: .to) === rootVC {
                isPoppingToRoot = true
            }

            let coordinatorID = ObjectIdentifier(coordinator as AnyObject)
            if observedTransitionCoordinatorID != coordinatorID {
                observedTransitionCoordinatorID = coordinatorID
                coordinator.animate(alongsideTransition: { [weak self, weak navController] context in
                    MainActor.assumeIsolated {
                        guard let self, let navController else {
                            return
                        }
                        if let rootVC = navController.viewControllers.first,
                           context.viewController(forKey: .to) === rootVC {
                            self.applyNavigationRootTransparency(
                                in: navController,
                                allowDuringPopToRoot: true
                            )
                        }
                    }
                }) { [weak self, weak navController] _ in
                    MainActor.assumeIsolated {
                        guard let self else {
                            return
                        }
                        if self.observedTransitionCoordinatorID == coordinatorID {
                            self.observedTransitionCoordinatorID = nil
                        }
                        guard let navController else {
                            return
                        }
                        self.applyNavigationRootTransparency(in: navController)
                    }
                }
            }
        }

        applyNavigationRootTransparency(
            in: navController,
            allowDuringPopToRoot: isPoppingToRoot
        )
    }

    private func applyNavigationRootTransparency(
        in navController: UINavigationController,
        allowDuringPopToRoot: Bool = false
    ) {
        guard allowDuringPopToRoot || navController.viewControllers.count <= 1 else {
            return
        }

        if navController.isViewLoaded {
            makeViewTransparentIfNeeded(navController.view)
        }

        if let rootViewController = navController.viewControllers.first,
           rootViewController.isViewLoaded,
           let rootView = rootViewController.view {
            if isEligibleNavigationWrapperView(rootView) {
                makeViewTransparentIfNeeded(rootView)
            }

            // Walk upward from the root VC's view to navController.view, clearing every
            // intermediate UIKit wrapper view regardless of iOS 26 hierarchy depth,
            // without ever touching sibling UINavigationBar / UIToolbar / UIScrollView
            // or any pushed top view controller's view.
            if navController.isViewLoaded, rootView.isDescendant(of: navController.view) {
                let topPushedView: UIView? = (navController.topViewController !== rootViewController)
                    ? navController.topViewController?.viewIfLoaded
                    : nil
                var ancestor = rootView.superview
                while let view = ancestor {
                    if view === navController.view {
                        break
                    }
                    if view !== topPushedView, isEligibleNavigationWrapperView(view) {
                        makeViewTransparentIfNeeded(view)
                    }
                    ancestor = view.superview
                }
            }
        }
    }

    private func configureHostedNavigationControllers(
        in controller: UIViewController,
        isSwipeEnabled: Bool
    ) {
        if let navController = controller as? UINavigationController {
            clearNavigationRootContainers(in: navController)
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let shouldEnableContentPop = navController.viewControllers.count > 1 || !isSwipeEnabled
                if let contentPopGesture = navController.interactiveContentPopGestureRecognizer,
                   contentPopGesture.isEnabled != shouldEnableContentPop {
                    contentPopGesture.isEnabled = shouldEnableContentPop
                }
            }
            #endif
        }

        for child in controller.children {
            configureHostedNavigationControllers(
                in: child,
                isSwipeEnabled: isSwipeEnabled
            )
        }
    }

    func recoverStuckUserInteractionIfNeeded() {
        guard isUserInteracting,
              !scrollView.isTracking,
              !scrollView.isDragging,
              !scrollView.isDecelerating else {
            return
        }

        let pageWidth = scrollView.bounds.width
        if pageWidth > 0 {
            let rawPage = scrollView.contentOffset.x / pageWidth
            let settledIndex = TabSwipeEngine.nearestIndex(
                for: rawPage,
                tabCount: hostingControllers.count
            )
            let targetX = CGFloat(settledIndex) * pageWidth
            if abs(scrollView.contentOffset.x - targetX) > 0.5 {
                scrollToOffsetX(targetX, animated: !currentReduceMotion)
            } else {
                isProgrammaticScrollAnimating = false
            }
        }

        finishUserPaging(scrollView)
    }

    private func scheduleStuckInteractionRecoveryCheck() {
        guard isUserInteracting, !isRecoveryCheckScheduled else {
            return
        }
        isRecoveryCheckScheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                self.isRecoveryCheckScheduled = false
                self.recoverStuckUserInteractionIfNeeded()
            }
        }
    }

    private func cancelActiveUserInteraction(deferCallbacks: Bool) {
        let wasInteracting = isUserInteracting || scrollView.isDecelerating
        isUserInteracting = false
        guard wasInteracting else {
            return
        }
        interactionEpoch &+= 1
        notifyInteractionReset(deferred: deferCallbacks)
    }

    private func emitInteractiveProgress(_ progress: CGFloat?) {
        if let liveProgress {
            if liveProgress.interactiveProgress != progress {
                liveProgress.interactiveProgress = progress
            }
        } else {
            onInteractiveProgressChanged?(progress)
        }
    }

    private func notifyInteractionReset(deferred: Bool) {
        guard deferred else {
            emitInteractiveProgress(nil)
            onInteractionStateChanged?(false, false)
            return
        }

        let expectedEpoch = interactionEpoch
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self,
                      self.interactionEpoch == expectedEpoch,
                      !self.isUserInteracting else {
                    return
                }
                self.emitInteractiveProgress(nil)
                self.onInteractionStateChanged?(false, false)
            }
        }
    }

    private func scrollToOffsetX(_ targetX: CGFloat, animated: Bool) {
        if animated && abs(scrollView.contentOffset.x - targetX) > 0.5 {
            isProgrammaticScrollAnimating = true
            isAdjustingLayout = true
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: true)
            isAdjustingLayout = false
        } else {
            isProgrammaticScrollAnimating = false
            isAdjustingLayout = true
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
            isAdjustingLayout = false
        }
    }

    private func finishUserPaging(_ scrollView: UIScrollView) {
        guard isUserInteracting else {
            return
        }
        isUserInteracting = false
        interactionEpoch &+= 1

        let pageWidth = max(scrollView.bounds.width, 1)
        let rawPage = scrollView.contentOffset.x / pageWidth
        let settledIndex = TabSwipeEngine.nearestIndex(
            for: rawPage,
            tabCount: hostingControllers.count
        )

        if settledIndex != lastObservedSelectedIndex {
            pendingUserCommit = TabPagerPendingCommit(
                targetIndex: settledIndex,
                previousSelectedIndex: lastObservedSelectedIndex,
                epoch: interactionEpoch
            )
        } else {
            pendingUserCommit = nil
        }

        currentCommittedIndex = settledIndex
        liveProgress?.commitPendingIndex(
            settledIndex,
            previousSelectedIndex: lastObservedSelectedIndex
        )
        onCommittedIndexChanged?(settledIndex)
        notifyInteractionReset(deferred: false)
    }

    private func clampedIndex(_ index: Int) -> Int {
        guard !hostingControllers.isEmpty else {
            return 0
        }
        return min(max(index, 0), hostingControllers.count - 1)
    }

    private func clampedOffsetX(forProgress progress: CGFloat, pageWidth: CGFloat) -> CGFloat {
        guard hostingControllers.count > 1,
              progress.isFinite,
              pageWidth.isFinite,
              pageWidth > 0 else {
            return 0
        }
        let maxIndex = CGFloat(hostingControllers.count - 1)
        let clamped = min(max(progress, 0), maxIndex)
        return clamped * pageWidth
    }
}
