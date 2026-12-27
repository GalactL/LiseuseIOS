import Observation
import QuartzCore
import SwiftUI
import UIKit

enum RootTabCoordinateSpace {
    static var space: NamedCoordinateSpace {
        .named("LiseuseRootTabContainer")
    }
}

private struct TabBarScrollClearanceKey: EnvironmentKey {
    static let defaultValue: CGFloat = LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: 22)
}

private struct IsFloatingTabBarVisibleKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

extension EnvironmentValues {
    var tabBarScrollClearance: CGFloat {
        get { self[TabBarScrollClearanceKey.self] }
        set { self[TabBarScrollClearanceKey.self] = newValue }
    }

    var isFloatingTabBarVisible: Bool {
        get { self[IsFloatingTabBarVisibleKey.self] }
        set { self[IsFloatingTabBarVisibleKey.self] = newValue }
    }
}

enum RootTabBarPolicy: Sendable {
    static func isCurrentTabSubroutePushed(
        selectedSection: AppSection,
        sourcesDepth: Int,
        settingsDepth: Int
    ) -> Bool {
        switch selectedSection {
        case .bibliotheque, .statistiques:
            return false
        case .sources:
            return sourcesDepth > 0
        case .reglages:
            return settingsDepth > 0
        }
    }

    static func shouldShowFloatingTabBar(
        isTabBarHidden: Bool,
        selectedSection: AppSection,
        sourcesDepth: Int,
        settingsDepth: Int
    ) -> Bool {
        !isTabBarHidden && !isCurrentTabSubroutePushed(
            selectedSection: selectedSection,
            sourcesDepth: sourcesDepth,
            settingsDepth: settingsDepth
        )
    }

    static func shouldScrollToTopOnRetap(
        selectedSection: AppSection,
        sourcesDepth: Int,
        settingsDepth: Int
    ) -> Bool {
        !isCurrentTabSubroutePushed(
            selectedSection: selectedSection,
            sourcesDepth: sourcesDepth,
            settingsDepth: settingsDepth
        )
    }
}

struct TabSwipeExclusionRectsPreferenceKey: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// Per-tab scroll-to-top event bus so retapping the active tab only invalidates that single
/// tab's leaf observer without re-evaluating `RootShellView.body` or reassigning all 4
/// `UIHostingController.rootView`s.
@MainActor
@Observable
final class TabScrollToTopBus {
    var libraryTrigger: Int = 0
    var sourcesTrigger: Int = 0
    var statsTrigger: Int = 0
    var settingsTrigger: Int = 0

    func trigger(for section: AppSection) -> Int {
        switch section {
        case .bibliotheque:
            return libraryTrigger
        case .sources:
            return sourcesTrigger
        case .statistiques:
            return statsTrigger
        case .reglages:
            return settingsTrigger
        }
    }

    func sendScrollToTop(for section: AppSection) {
        switch section {
        case .bibliotheque:
            libraryTrigger &+= 1
        case .sources:
            sourcesTrigger &+= 1
        case .statistiques:
            statsTrigger &+= 1
        case .reglages:
            settingsTrigger &+= 1
        }
    }
}

/// Equatable/Hashable signature capturing only the shared chrome and store inputs that affect
/// hosted tab pages in `TabPagerViewController`, intentionally excluding `selectedIndex` and
/// scroll-to-top triggers so ordinary tab switches and retaps skip all 4 `rootView` reassignments.
private struct TabPagerRootViewSignature: Hashable {
    let isTabBarHidden: Bool
    let shouldShowFloatingTabBar: Bool
    let safeAreaBottomHundredths: Int
    let appearanceMode: AppAppearanceMode
    let isReducedGlass: Bool
    let backgroundPreset: AppBackgroundColorPreset?
    let sourcesPathCount: Int
    let settingsPathCount: Int
    let libraryStoreID: ObjectIdentifier
    let webSourcesStoreID: ObjectIdentifier
    let appearanceStoreID: ObjectIdentifier?
    let eyeProtectionID: ObjectIdentifier?
    let readingDisplayPrefsID: ObjectIdentifier?
    let orientationLockID: ObjectIdentifier?
}

@MainActor
private struct TabScrollToTopObserverView<Content: View>: View {
    let bus: TabScrollToTopBus
    let section: AppSection
    let content: @MainActor (Int) -> Content

    var body: some View {
        content(bus.trigger(for: section))
    }
}

/// Non-observed storage for per-section horizontal swipe exclusion rects.
/// Mutating this plain reference type avoids invalidating `RootShellView.body`
/// when vertical scrolling updates `TabSwipeExclusionRectsPreferenceKey` at 120 Hz.
@MainActor
final class TabSwipeExclusionRegistry {
    private var rectsBySection: [AppSection: [CGRect]] = [:]

    func update(_ rects: [CGRect], for section: AppSection) {
        if rectsBySection[section] != rects {
            rectsBySection[section] = rects
        }
    }

    func rects(for section: AppSection) -> [CGRect] {
        rectsBySection[section] ?? []
    }
}

extension View {
    /// Marks a horizontally scrollable region (such as filter chips) so drags starting inside it
    /// do not trigger the root horizontal tab swipe.
    func tabSwipeExclusionZone() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TabSwipeExclusionRectsPreferenceKey.self,
                    value: [proxy.frame(in: RootTabCoordinateSpace.space)]
                )
            }
            .allowsHitTesting(false)
        }
    }
}

@MainActor
struct RootShellView: View {
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    @State private var ownedStore: LibraryStore?
    @State private var ownedWebSourcesStore: WebSourcesStore?
    @State private var didHydrateWebSources: Bool = false
    @State private var internalSelection: AppSection = .bibliotheque
    @State private var isTabBarHidden: Bool = false
    @State private var safeAreaBottom: CGFloat = 0

    // Per-tab NavigationPaths for tabs that can push subroutes (preserving native swipe-back)
    @State private var sourcesPath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    @State private var scrollToTopBus = TabScrollToTopBus()

    // Native UIKit pager & slide invincibility state
    @State private var pagerLiveProgress = TabPagerLiveProgress()
    @State private var isPagerDragging: Bool = false
    @State private var isPagerDecelerating: Bool = false
    @State private var lastSlideEndedAt: TimeInterval? = nil
    @State private var isPostSlideCooldownActive: Bool = false
    @State private var slideCooldownTask: Task<Void, Never>? = nil
    @State private var exclusionRegistry = TabSwipeExclusionRegistry()

    // Bottom glass capsule finger-scrubbing state
    @State private var isTabBarScrubbing: Bool = false

    private let providedStore: LibraryStore?
    private let providedWebSourcesStore: WebSourcesStore?
    private let providedSelection: Binding<AppSection>?

    init() {
        let store = LibraryStore()
        self.providedStore = nil
        self.providedWebSourcesStore = nil
        self.providedSelection = nil
        self._ownedStore = State(initialValue: store)
        self._ownedWebSourcesStore = State(
            initialValue: WebSourcesStore(
                libraryStore: store,
                loadImmediately: false
            )
        )
    }

    init(
        libraryStore: LibraryStore,
        webSourcesStore: WebSourcesStore? = nil,
        selectedSection: Binding<AppSection>? = nil
    ) {
        self.providedStore = libraryStore
        self.providedWebSourcesStore = webSourcesStore
        self.providedSelection = selectedSection
        self._ownedStore = State(initialValue: nil)
        if webSourcesStore != nil {
            self._ownedWebSourcesStore = State(initialValue: nil)
        } else {
            self._ownedWebSourcesStore = State(
                initialValue: WebSourcesStore(
                    libraryStore: libraryStore,
                    loadImmediately: false,
                    onOpenImportedBook: { book in
                        selectedSection?.wrappedValue = .bibliotheque
                        libraryStore.openBook(book)
                    }
                )
            )
        }
    }

    private var activeStore: LibraryStore {
        if let providedStore {
            return providedStore
        }
        if let ownedStore {
            return ownedStore
        }
        return LibraryStore()
    }

    private var activeWebSourcesStore: WebSourcesStore {
        if let providedWebSourcesStore {
            return providedWebSourcesStore
        }
        if let ownedWebSourcesStore {
            return ownedWebSourcesStore
        }
        return WebSourcesStore(libraryStore: activeStore, loadImmediately: false)
    }

    private var activeSelection: Binding<AppSection> {
        providedSelection ?? $internalSelection
    }

    private var sections: [AppSection] {
        AppSection.allCases
    }

    private var selectedIndex: Int {
        sections.firstIndex(of: activeSelection.wrappedValue) ?? 0
    }

    private var mode: AppAppearanceMode {
        appearanceStore?.mode ?? .light
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var isCurrentTabSubroutePushed: Bool {
        RootTabBarPolicy.isCurrentTabSubroutePushed(
            selectedSection: activeSelection.wrappedValue,
            sourcesDepth: sourcesPath.count,
            settingsDepth: settingsPath.count
        )
    }

    private var shouldShowFloatingTabBar: Bool {
        RootTabBarPolicy.shouldShowFloatingTabBar(
            isTabBarHidden: isTabBarHidden,
            selectedSection: activeSelection.wrappedValue,
            sourcesDepth: sourcesPath.count,
            settingsDepth: settingsPath.count
        )
    }

    private var isTabSwipeAllowed: Bool {
        shouldShowFloatingTabBar
    }

    private var isContentInteractionBlocked: Bool {
        if isPagerDragging || isPagerDecelerating || isTabBarScrubbing {
            return true
        }
        guard isPostSlideCooldownActive else {
            return false
        }
        return TabSwipeInvincibilityPolicy.isInteractionBlocked(
            isDragging: isPagerDragging,
            isDecelerating: isPagerDecelerating,
            isScrubbing: isTabBarScrubbing,
            lastSlideEndedAt: lastSlideEndedAt,
            now: CACurrentMediaTime()
        )
    }

    var body: some View {
        ZStack {
            LiquidGlassCanvasBackground(palette: palette)

            swipeableTabContainer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: .all)

            if shouldShowFloatingTabBar {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    FloatingLiquidGlassTabBar(
                        sections: sections,
                        selectedSection: activeSelection.wrappedValue,
                        selectedIndex: selectedIndex,
                        mode: mode,
                        palette: palette,
                        isReducedGlass: isReducedGlass,
                        reduceMotion: reduceMotion,
                        pagerLiveProgress: pagerLiveProgress,
                        onScrubBegan: {
                            dismissActiveKeyboard()
                            cancelSlideCooldown()
                            isTabBarScrubbing = true
                            pagerLiveProgress.clearPendingCommit()
                            pagerLiveProgress.interactiveProgress = nil
                            isPagerDecelerating = false
                        },
                        onScrubEnded: { targetSection in
                            isTabBarScrubbing = false
                            beginSlideInvincibilityCooldown()
                            let targetIndex = sections.firstIndex(of: targetSection) ?? selectedIndex
                            let commitBlock = {
                                pagerLiveProgress.commitPendingIndex(
                                    targetIndex,
                                    previousSelectedIndex: selectedIndex
                                )
                                activeSelection.wrappedValue = targetSection
                                pagerLiveProgress.setScrubProgress(nil)
                            }
                            if reduceMotion {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    commitBlock()
                                }
                            } else {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                                    commitBlock()
                                }
                            }
                        },
                        onScrubCancelled: {
                            resetCancelledScrub()
                        },
                        onDirectTap: { section in
                            handleDirectTabTap(section)
                        }
                    )
                    .padding(.horizontal, 14)
                    .padding(
                        .bottom,
                        LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: safeAreaBottom)
                    )
                }
                .ignoresSafeArea(.container, edges: .bottom)
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        safeAreaBottom = proxy.safeAreaInsets.bottom
                    }
                    .onChange(of: proxy.safeAreaInsets.bottom) { _, newValue in
                        safeAreaBottom = newValue
                    }
            }
            .allowsHitTesting(false)
        }
        .tint(palette.accentFill)
        .animation(
            reduceMotion
                ? .easeInOut(duration: 0.18)
                : .spring(response: 0.34, dampingFraction: 0.84),
            value: shouldShowFloatingTabBar
        )
        .onChange(of: activeSelection.wrappedValue) { oldSection, newSection in
            pagerLiveProgress.reconcileParentSelection(
                sections.firstIndex(of: newSection) ?? 0
            )
            if oldSection != newSection {
                dismissActiveKeyboard()
            }
            if newSection != .bibliotheque && isTabBarHidden {
                isTabBarHidden = false
            }
        }
        .onChange(of: shouldShowFloatingTabBar) { _, isVisible in
            if !isVisible {
                resetCancelledSwipe()
                resetCancelledScrub()
            }
        }
        .onAppear {
            let webStore = activeWebSourcesStore
            webStore.onOpenImportedBook = { book in
                activeSelection.wrappedValue = .bibliotheque
                activeStore.openBook(book)
            }
            if !didHydrateWebSources {
                didHydrateWebSources = true
                if webStore.webSources.isEmpty && !webStore.isKeyMismatch {
                    webStore.reload()
                }
            }
        }
        .onDisappear {
            slideCooldownTask?.cancel()
            slideCooldownTask = nil
            isPostSlideCooldownActive = false
        }
    }

    // MARK: - Persistent Mounted Swipeable Tabs

    private var rootViewSignature: TabPagerRootViewSignature {
        TabPagerRootViewSignature(
            isTabBarHidden: isTabBarHidden,
            shouldShowFloatingTabBar: shouldShowFloatingTabBar,
            safeAreaBottomHundredths: safeAreaBottom.isFinite
                ? Int((safeAreaBottom * 100).rounded())
                : 0,
            appearanceMode: mode,
            isReducedGlass: isReducedGlass,
            backgroundPreset: appearanceStore?.backgroundPreset,
            sourcesPathCount: sourcesPath.count,
            settingsPathCount: settingsPath.count,
            libraryStoreID: ObjectIdentifier(activeStore),
            webSourcesStoreID: ObjectIdentifier(activeWebSourcesStore),
            appearanceStoreID: appearanceStore.map(ObjectIdentifier.init),
            eyeProtectionID: eyeProtection.map(ObjectIdentifier.init),
            readingDisplayPrefsID: readingDisplayPrefs.map(ObjectIdentifier.init),
            orientationLockID: orientationLock.map(ObjectIdentifier.init)
        )
    }

    private var swipeableTabContainer: some View {
        let registry = exclusionRegistry
        let selectionBinding = activeSelection

        return NativeTabPagerView(
            pageCount: sections.count,
            selectedIndex: selectedIndex,
            isScrubbing: isTabBarScrubbing,
            isSwipeEnabled: isTabSwipeAllowed,
            isContentInteractionBlocked: isContentInteractionBlocked,
            exclusionRectsProvider: {
                registry.rects(for: selectionBinding.wrappedValue)
            },
            reduceMotion: reduceMotion,
            liveProgress: pagerLiveProgress,
            rootViewContentVersion: AnyHashable(rootViewSignature),
            onCommittedIndexChanged: { index in
                guard sections.indices.contains(index) else {
                    return
                }
                let targetSection = sections[index]
                if activeSelection.wrappedValue != targetSection {
                    activeSelection.wrappedValue = targetSection
                }
            },
            onInteractionStateChanged: { isDragging, isDecelerating in
                handlePagerInteractionStateChanged(
                    isDragging: isDragging,
                    isDecelerating: isDecelerating
                )
            },
            pageContent: { index in
                tabPage(for: sections[index])
            }
        )
    }

    @ViewBuilder
    private func tabPage(for section: AppSection) -> some View {
        Group {
            switch section {
            case .bibliotheque:
                NavigationStack {
                    TabScrollToTopObserverView(bus: scrollToTopBus, section: .bibliotheque) { trigger in
                        LibraryView(
                            store: activeStore,
                            isSelectionModeActive: $isTabBarHidden,
                            scrollToTopTrigger: trigger
                        )
                    }
                }

            case .sources:
                NavigationStack(path: $sourcesPath) {
                    TabScrollToTopObserverView(bus: scrollToTopBus, section: .sources) { trigger in
                        WebSourcesView(
                            store: activeWebSourcesStore,
                            scrollToTopTrigger: trigger
                        )
                    }
                }

            case .statistiques:
                NavigationStack {
                    TabScrollToTopObserverView(bus: scrollToTopBus, section: .statistiques) { trigger in
                        StatisticsView(
                            store: activeStore,
                            onOpenBook: nil,
                            scrollToTopTrigger: trigger
                        )
                    }
                }

            case .reglages:
                NavigationStack(path: $settingsPath) {
                    TabScrollToTopObserverView(bus: scrollToTopBus, section: .reglages) { trigger in
                        SettingsView(
                            webSourcesStore: activeWebSourcesStore,
                            scrollToTopTrigger: trigger
                        )
                    }
                }
            }
        }
        .environment(appearanceStore)
        .environment(eyeProtection)
        .environment(readingDisplayPrefs)
        .environment(orientationLock)
        .environment(activeStore)
        .environment(
            \.tabBarScrollClearance,
            LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: safeAreaBottom)
        )
        .environment(\.isFloatingTabBarVisible, shouldShowFloatingTabBar)
        .tint(palette.accentFill)
        .coordinateSpace(RootTabCoordinateSpace.space)
        .onPreferenceChange(TabSwipeExclusionRectsPreferenceKey.self) { rects in
            exclusionRegistry.update(rects, for: section)
        }
    }

    private func handlePagerInteractionStateChanged(
        isDragging: Bool,
        isDecelerating: Bool
    ) {
        guard isPagerDragging != isDragging || isPagerDecelerating != isDecelerating else {
            return
        }
        let wasActive = isPagerDragging || isPagerDecelerating
        isPagerDragging = isDragging
        isPagerDecelerating = isDecelerating

        if isDragging || isDecelerating {
            cancelSlideCooldown()
        } else if wasActive {
            beginSlideInvincibilityCooldown()
        }
    }

    private func beginSlideInvincibilityCooldown() {
        slideCooldownTask?.cancel()
        let endedAt = CACurrentMediaTime()
        lastSlideEndedAt = endedAt
        isPostSlideCooldownActive = true

        let remaining = TabSwipeInvincibilityPolicy.remainingCooldown(
            lastSlideEndedAt: endedAt,
            now: endedAt
        )
        guard remaining > 0 else {
            isPostSlideCooldownActive = false
            slideCooldownTask = nil
            return
        }

        let sleepNanoseconds = UInt64((remaining * 1_000_000_000).rounded(.up))
        slideCooldownTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: sleepNanoseconds)
            guard !Task.isCancelled else {
                return
            }

            let stillBlocked = TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: isPagerDragging,
                isDecelerating: isPagerDecelerating,
                isScrubbing: isTabBarScrubbing,
                lastSlideEndedAt: lastSlideEndedAt,
                now: CACurrentMediaTime()
            )
            if !stillBlocked {
                isPostSlideCooldownActive = false
                slideCooldownTask = nil
            } else if !isPagerDragging && !isPagerDecelerating && !isTabBarScrubbing {
                let extraRemaining = TabSwipeInvincibilityPolicy.remainingCooldown(
                    lastSlideEndedAt: lastSlideEndedAt,
                    now: CACurrentMediaTime()
                )
                if extraRemaining > 0 {
                    try? await Task.sleep(
                        nanoseconds: UInt64((extraRemaining * 1_000_000_000).rounded(.up))
                    )
                }
                guard !Task.isCancelled else {
                    return
                }
                isPostSlideCooldownActive = false
                slideCooldownTask = nil
            }
        }
    }

    private func cancelSlideCooldown() {
        slideCooldownTask?.cancel()
        slideCooldownTask = nil
        isPostSlideCooldownActive = false
    }

    private func resetCancelledSwipe() {
        let wasActive = isPagerDragging || isPagerDecelerating || pagerLiveProgress.interactiveProgress != nil
        if isPagerDragging || isPagerDecelerating {
            pagerLiveProgress.clearPendingCommit()
        }
        isPagerDragging = false
        isPagerDecelerating = false
        pagerLiveProgress.interactiveProgress = nil
        if wasActive {
            beginSlideInvincibilityCooldown()
        }
    }

    private func resetCancelledScrub() {
        let wasScrubbing = isTabBarScrubbing || pagerLiveProgress.scrubProgress != nil
        isTabBarScrubbing = false
        if reduceMotion {
            pagerLiveProgress.setScrubProgress(nil)
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                pagerLiveProgress.setScrubProgress(nil)
            }
        }
        if wasScrubbing {
            beginSlideInvincibilityCooldown()
        }
    }

    private func handleDirectTabTap(_ section: AppSection) {
        if activeSelection.wrappedValue == section {
            switch section {
            case .sources where !sourcesPath.isEmpty:
                sourcesPath = NavigationPath()
            case .reglages where !settingsPath.isEmpty:
                settingsPath = NavigationPath()
            default:
                scrollToTopBus.sendScrollToTop(for: section)
            }
            return
        }

        dismissActiveKeyboard()
        pagerLiveProgress.clearPendingCommit()
        pagerLiveProgress.interactiveProgress = nil
        isPagerDecelerating = false
        selectSection(section, animated: true)
    }

    private func selectSection(
        _ section: AppSection,
        animated: Bool
    ) {
        if animated {
            if reduceMotion {
                withAnimation(.easeInOut(duration: 0.16)) {
                    activeSelection.wrappedValue = section
                }
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                    activeSelection.wrappedValue = section
                }
            }
        } else {
            activeSelection.wrappedValue = section
        }
    }
}

// MARK: - Isolated 120 Hz Liquid Glass Floating Tab Bar

/// Dedicated leaf view that directly observes `TabPagerLiveProgress` (`interactiveProgress`
/// and `scrubProgress`), isolating 120 Hz horizontal swipe and bottom-bar scrub updates from
/// `RootShellView.body` and `NativeTabPagerView`.
@MainActor
private struct FloatingLiquidGlassTabBar: View {
    let sections: [AppSection]
    let selectedSection: AppSection
    let selectedIndex: Int
    let mode: AppAppearanceMode
    let palette: LiquidGlassPalette
    let isReducedGlass: Bool
    let reduceMotion: Bool
    let pagerLiveProgress: TabPagerLiveProgress
    let onScrubBegan: () -> Void
    let onScrubEnded: (AppSection) -> Void
    let onScrubCancelled: () -> Void
    let onDirectTap: (AppSection) -> Void

    @State private var measuredBarWidth: CGFloat = 0
    @State private var lastScrubHapticIndex: Int? = nil
    @State private var lastScrubEndedAt: TimeInterval = 0
    @State private var bubbleTapPulse: Bool = false
    @State private var tapPulseTask: Task<Void, Never>? = nil
    @GestureState private var isTabBarScrubActive: Bool = false
    @State private var selectionFeedbackGenerator = UISelectionFeedbackGenerator()

    private var effectiveBubbleProgress: CGFloat {
        pagerLiveProgress.resolvedBubbleProgress(
            selectedIndex: selectedIndex,
            tabCount: sections.count
        )
    }

    private var highlightedTabIndex: Int {
        TabSwipeEngine.nearestIndex(for: effectiveBubbleProgress, tabCount: sections.count)
    }

    var body: some View {
        let innerPadding: CGFloat = 4
        let slotSpacing: CGFloat = 2
        let isInteracting = pagerLiveProgress.interactiveProgress != nil || pagerLiveProgress.scrubProgress != nil
        let bubbleProgress = effectiveBubbleProgress
        let highlightedIndex = highlightedTabIndex
        let bubbleHeight = max(0, LiquidGlassRadii.tabBarHeight - (innerPadding * 2))
        let bubbleAnimation: Animation? = {
            if isInteracting {
                return nil
            }
            return reduceMotion
                ? Animation.easeInOut(duration: 0.16)
                : Animation.spring(response: 0.32, dampingFraction: 0.78)
        }()

        ZStack(alignment: .leading) {
            HStack(spacing: slotSpacing) {
                ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                    floatingTabButton(
                        for: section,
                        isHighlighted: index == highlightedIndex
                    )
                }
            }
            .padding(innerPadding)
            .zIndex(1)
        }
        .frame(maxWidth: LiquidGlassRadii.tabBarMaxWidth)
        .frame(height: LiquidGlassRadii.tabBarHeight)
        .background {
            GeometryReader { proxy in
                let actualBarWidth = max(proxy.size.width, 1)
                let slotWidth = max(
                    0,
                    (actualBarWidth - (innerPadding * 2) - (slotSpacing * CGFloat(max(0, sections.count - 1))))
                        / CGFloat(max(1, sections.count))
                )
                let bubbleOffsetX = innerPadding + bubbleProgress * (slotWidth + slotSpacing)

                ZStack(alignment: .leading) {
                    floatingGlassBubble(
                        width: slotWidth,
                        height: bubbleHeight,
                        isInteracting: isInteracting
                    )
                    .offset(x: bubbleOffsetX)
                    .animation(bubbleAnimation, value: bubbleProgress)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            }
            .allowsHitTesting(false)
        }
        .contentShape(Capsule(style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
            if newWidth > 0 && abs(measuredBarWidth - newWidth) > 0.5 {
                measuredBarWidth = newWidth
            }
        }
        .simultaneousGesture(
            tabBarScrubGesture(barWidth: max(measuredBarWidth, 1), innerPadding: innerPadding)
        )
        .liquidGlassCapsule(.nav, palette: palette, interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation principale")
        .onChange(of: isTabBarScrubActive) { _, isActive in
            if !isActive && pagerLiveProgress.scrubProgress != nil {
                lastScrubHapticIndex = nil
                onScrubCancelled()
            }
        }
        .onDisappear {
            cancelBubbleTapBloom()
        }
    }

    private func floatingGlassBubble(
        width: CGFloat,
        height: CGFloat,
        isInteracting: Bool
    ) -> some View {
        let isElevated = isInteracting || bubbleTapPulse
        let pillShape = Capsule(style: .continuous)
        let bubbleScaleX: CGFloat = reduceMotion
            ? 1.0
            : (bubbleTapPulse ? 1.04 : (isInteracting ? 1.03 : 1.0))
        let bubbleScaleY: CGFloat = reduceMotion
            ? 1.0
            : (bubbleTapPulse ? 1.08 : (isInteracting ? 1.05 : 1.0))

        return ZStack {
            if isReducedGlass {
                pillShape
                    .fill(palette.reducedTransparencyActivePillBg)
            } else {
                pillShape
                    .fill(palette.glassBubbleTint)
                pillShape
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(
                                    isElevated
                                        ? (palette.isDark ? 0.28 : 0.62)
                                        : (palette.isDark ? 0.16 : 0.44)
                                ),
                                Color.white.opacity(palette.isDark ? 0.04 : 0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
        .overlay {
            if isReducedGlass {
                pillShape
                    .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
            } else {
                pillShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                palette.glassBubbleHighlight,
                                palette.glassBubbleBorder
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isElevated ? 1.25 : 1.0
                    )
            }
        }
        .shadow(
            color: (!isReducedGlass && isElevated)
                ? palette.accentFill.opacity(palette.isDark ? 0.30 : 0.20)
                : .clear,
            radius: (!isReducedGlass && isElevated) ? 8 : 0,
            x: 0,
            y: (!isReducedGlass && isElevated) ? 2 : 0
        )
        .frame(width: width, height: height)
        .scaleEffect(x: bubbleScaleX, y: bubbleScaleY)
        .animation(
            reduceMotion
                ? nil
                : .spring(response: 0.28, dampingFraction: 0.68),
            value: bubbleScaleY
        )
    }

    private func tabBarScrubGesture(barWidth: CGFloat, innerPadding: CGFloat) -> some Gesture {
        let trackWidth = max(barWidth - (innerPadding * 2), 1)

        return DragGesture(minimumDistance: 6)
            .updating($isTabBarScrubActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                let localX = value.location.x - innerPadding
                let progress = TabSwipeEngine.scrubProgress(
                    locationX: localX,
                    barWidth: trackWidth,
                    tabCount: sections.count
                )
                let nearest = TabSwipeEngine.nearestIndex(for: progress, tabCount: sections.count)

                if pagerLiveProgress.scrubProgress == nil {
                    cancelBubbleTapBloom()
                    onScrubBegan()
                    selectionFeedbackGenerator.prepare()
                    lastScrubHapticIndex = selectedIndex
                }

                pagerLiveProgress.setScrubProgress(progress)

                if nearest != lastScrubHapticIndex {
                    selectionFeedbackGenerator.selectionChanged()
                    selectionFeedbackGenerator.prepare()
                    lastScrubHapticIndex = nearest
                }
            }
            .onEnded { value in
                lastScrubEndedAt = CACurrentMediaTime()
                let localX = value.location.x - innerPadding
                let progress = TabSwipeEngine.scrubProgress(
                    locationX: localX,
                    barWidth: trackWidth,
                    tabCount: sections.count
                )
                let targetIndex = TabSwipeEngine.nearestIndex(for: progress, tabCount: sections.count)
                let targetSection = sections[targetIndex]

                lastScrubHapticIndex = nil
                onScrubEnded(targetSection)
            }
    }

    private func floatingTabButton(
        for section: AppSection,
        isHighlighted: Bool
    ) -> some View {
        let isCommittedSelection = selectedSection == section
        let iconColor: Color = isHighlighted
            ? (mode == .light ? palette.accentFill : palette.accentText)
            : palette.textSecondary
        let labelColor: Color = isHighlighted ? palette.accentText : palette.textSecondary

        return Button {
            guard CACurrentMediaTime() - lastScrubEndedAt >= 0.08 else {
                return
            }
            triggerBubbleTapBloom()
            onDirectTap(section)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.systemImage)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 19, weight: isHighlighted ? .semibold : .regular))
                    .frame(height: 22)
                    .fixedSize()
                    .foregroundStyle(iconColor)

                Text(section.title)
                    .font(.system(size: 11, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 2)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isCommittedSelection ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(section.title, systemImage: section.systemImage)
        }
    }

    private func triggerBubbleTapBloom() {
        guard !reduceMotion else {
            return
        }
        tapPulseTask?.cancel()
        withAnimation(.spring(response: 0.24, dampingFraction: 0.64)) {
            bubbleTapPulse = true
        }
        tapPulseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else {
                return
            }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.72)) {
                bubbleTapPulse = false
            }
            tapPulseTask = nil
        }
    }

    private func cancelBubbleTapBloom() {
        tapPulseTask?.cancel()
        tapPulseTask = nil
        if bubbleTapPulse {
            bubbleTapPulse = false
        }
    }
}
