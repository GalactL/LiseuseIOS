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

    private func configure() {
        isPagingEnabled = true
        isDirectionalLockEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bounces = true
        alwaysBounceVertical = false
        alwaysBounceHorizontal = true
        contentInsetAdjustmentBehavior = .never
        delaysContentTouches = true
        canCancelContentTouches = true
        scrollsToTop = false
        keyboardDismissMode = .onDrag
        backgroundColor = .clear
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

        let locationInPage = activePageLocation(for: panGestureRecognizer)
        if exclusionRects.contains(where: { $0.contains(locationInPage) }) {
            onInteractionPossiblyInterrupted?()
            return false
        }

        let velocity = panGestureRecognizer.velocity(in: self)
        if velocity != .zero {
            guard abs(velocity.x) > abs(velocity.y) * 1.05 else {
                onInteractionPossiblyInterrupted?()
                return false
            }
        } else {
            let translation = panGestureRecognizer.translation(in: self)
            if translation != .zero {
                guard abs(translation.x) > abs(translation.y) * 1.05 else {
                    onInteractionPossiblyInterrupted?()
                    return false
                }
            }
        }

        return super.gestureRecognizerShouldBegin(gestureRecognizer)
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
              let otherScrollView = otherGestureRecognizer.view as? UIScrollView,
              otherScrollView !== self,
              otherScrollView.isDescendant(of: self),
              otherGestureRecognizer === otherScrollView.panGestureRecognizer else {
            return false
        }

        // Let horizontal paging resolve first against vertical scroll views inside tab pages,
        // while never delaying horizontally scrollable child views (e.g. Library filter chips).
        let isHorizontallyScrollable = otherScrollView.contentSize.width > otherScrollView.bounds.width + 1
        return !isHorizontallyScrollable
    }

    private func activePageLocation(for recognizer: UIGestureRecognizer) -> CGPoint {
        let referenceView = activePageViewProvider?() ?? superview ?? self
        let pointInReference = recognizer.location(in: referenceView)
        let insets = referenceView.safeAreaInsets
        return CGPoint(
            x: pointInReference.x - insets.left,
            y: pointInReference.y - insets.top
        )
    }
}

/// UIKit-backed horizontal paging container hosting one persistent `UIHostingController` per tab.
@MainActor
struct NativeTabPagerView<PageContent: View>: UIViewControllerRepresentable {
    let pageCount: Int
    let selectedIndex: Int
    let scrubProgress: CGFloat?
    let isSwipeEnabled: Bool
    let isContentInteractionBlocked: Bool
    let exclusionRects: [CGRect]
    let reduceMotion: Bool
    let onInteractiveProgressChanged: (CGFloat?) -> Void
    let onCommittedIndexChanged: (Int) -> Void
    let onInteractionStateChanged: (_ isDragging: Bool, _ isDecelerating: Bool) -> Void
    let pageContent: (Int) -> PageContent

    func makeUIViewController(context: Context) -> TabPagerViewController<PageContent> {
        let controller = TabPagerViewController<PageContent>(
            pageCount: pageCount,
            initialSelectedIndex: selectedIndex,
            pageContent: pageContent
        )
        controller.update(
            selectedIndex: selectedIndex,
            scrubProgress: scrubProgress,
            isSwipeEnabled: isSwipeEnabled,
            isContentInteractionBlocked: isContentInteractionBlocked,
            exclusionRects: exclusionRects,
            reduceMotion: reduceMotion,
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
            exclusionRects: exclusionRects,
            reduceMotion: reduceMotion,
            onInteractiveProgressChanged: onInteractiveProgressChanged,
            onCommittedIndexChanged: onCommittedIndexChanged,
            onInteractionStateChanged: onInteractionStateChanged,
            pageContent: pageContent
        )
    }
}

@MainActor
final class TabPagerViewController<PageContent: View>: UIViewController, UIScrollViewDelegate {
    let scrollView = TabPagerScrollView()
    private var hostingControllers: [UIHostingController<PageContent>] = []

    private var currentCommittedIndex: Int
    private var currentScrubProgress: CGFloat? = nil
    private var currentReduceMotion: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var isAdjustingLayout: Bool = false
    private var isUserInteracting: Bool = false
    private var isProgrammaticScrollAnimating: Bool = false
    private var isRecoveryCheckScheduled: Bool = false
    private var interactionEpoch: UInt64 = 0

    private var lastRootViewSelectedIndex: Int? = nil
    private var lastRootViewBlocked: Bool? = nil
    private var lastRootViewSwipeEnabled: Bool? = nil

    private var onInteractiveProgressChanged: ((CGFloat?) -> Void)?
    private var onCommittedIndexChanged: ((Int) -> Void)?
    private var onInteractionStateChanged: ((_ isDragging: Bool, _ isDecelerating: Bool) -> Void)?

    init(
        pageCount: Int,
        initialSelectedIndex: Int,
        pageContent: (Int) -> PageContent
    ) {
        let safeCount = max(0, pageCount)
        self.currentCommittedIndex = safeCount > 0
            ? min(max(initialSelectedIndex, 0), safeCount - 1)
            : 0
        super.init(nibName: nil, bundle: nil)

        self.hostingControllers = (0..<safeCount).map { index in
            let hostingController = UIHostingController(rootView: pageContent(index))
            hostingController.view.backgroundColor = .clear
            hostingController.view.autoresizingMask = []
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

    func update(
        selectedIndex: Int,
        scrubProgress: CGFloat?,
        isSwipeEnabled: Bool,
        isContentInteractionBlocked: Bool,
        exclusionRects: [CGRect],
        reduceMotion: Bool,
        onInteractiveProgressChanged: @escaping (CGFloat?) -> Void,
        onCommittedIndexChanged: @escaping (Int) -> Void,
        onInteractionStateChanged: @escaping (_ isDragging: Bool, _ isDecelerating: Bool) -> Void,
        pageContent: (Int) -> PageContent
    ) {
        self.onInteractiveProgressChanged = onInteractiveProgressChanged
        self.onCommittedIndexChanged = onCommittedIndexChanged
        self.onInteractionStateChanged = onInteractionStateChanged
        self.currentReduceMotion = reduceMotion

        scrollView.isSwipeEnabled = isSwipeEnabled
        scrollView.exclusionRects = exclusionRects

        let clampedSelectedIndex = clampedIndex(selectedIndex)
        let previousScrubProgress = currentScrubProgress
        currentScrubProgress = scrubProgress

        // Keep UIKit hit-testing disabled on inactive pages and during active drag/deceleration/
        // scrub/cooldown invincibility, while keeping `scrollView.isUserInteractionEnabled == true`
        // so the user can still start a chained horizontal swipe immediately.
        for (index, hostingController) in hostingControllers.enumerated() {
            let shouldAllowInteraction = (index == clampedSelectedIndex) && !isContentInteractionBlocked
            if hostingController.view.isUserInteractionEnabled != shouldAllowInteraction {
                hostingController.view.isUserInteractionEnabled = shouldAllowInteraction
            }
        }

        // Skip re-assigning all 4 `UIHostingController.rootView`s on high-frequency 60/120 Hz
        // interactive progress frames when page-level props have not changed.
        let isHighFrequencyInteractiveFrame = (isUserInteracting || scrubProgress != nil)
            && lastRootViewSelectedIndex == clampedSelectedIndex
            && lastRootViewBlocked == isContentInteractionBlocked
            && lastRootViewSwipeEnabled == isSwipeEnabled

        if !isHighFrequencyInteractiveFrame {
            for (index, hostingController) in hostingControllers.enumerated() {
                hostingController.rootView = pageContent(index)
            }
            lastRootViewSelectedIndex = clampedSelectedIndex
            lastRootViewBlocked = isContentInteractionBlocked
            lastRootViewSwipeEnabled = isSwipeEnabled
        }

        let pageWidth = scrollView.bounds.width
        guard pageWidth > 0 else {
            currentCommittedIndex = clampedSelectedIndex
            return
        }

        // If swiping was disabled mid-drag (e.g., selection mode or subroute push),
        // cancel interactive state and settle cleanly without triggering delegate callbacks.
        if !isSwipeEnabled && (isUserInteracting || scrollView.isDecelerating) {
            interactionEpoch &+= 1
            isUserInteracting = false
            isProgrammaticScrollAnimating = false
            currentCommittedIndex = clampedSelectedIndex
            let targetX = CGFloat(clampedSelectedIndex) * pageWidth
            if scrollView.isDecelerating || abs(scrollView.contentOffset.x - targetX) > 0.5 {
                isAdjustingLayout = true
                scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
                isAdjustingLayout = false
            }
            return
        }

        // 1. Live bottom tab-bar scrubbing drives the pager continuously without animation.
        if let scrubProgress {
            if !scrollView.isDragging {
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
            }
            return
        }

        // 2. Scrubbing just ended -> smoothly settle on the committed tab.
        if previousScrubProgress != nil {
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
                if selectionChanged {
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
        interactionEpoch &+= 1
        isProgrammaticScrollAnimating = false
        isUserInteracting = true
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
        onInteractiveProgressChanged?(progress)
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

    private func notifyInteractionReset(deferred: Bool) {
        guard deferred else {
            onInteractiveProgressChanged?(nil)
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
                self.onInteractiveProgressChanged?(nil)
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

        currentCommittedIndex = settledIndex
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
