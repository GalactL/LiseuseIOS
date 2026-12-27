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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    @State private var ownedStore: LibraryStore?
    @State private var ownedWebSourcesStore: WebSourcesStore
    @State private var internalSelection: AppSection = .bibliotheque
    @State private var isTabBarHidden: Bool = false
    @State private var safeAreaBottom: CGFloat = 0

    // Per-tab NavigationPaths for tabs that can push subroutes (preserving native swipe-back)
    @State private var sourcesPath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    @State private var scrollToTopTriggers: [AppSection: Int] = [:]

    // Continuous horizontal screen swipe state
    @State private var swipeDragProgress: CGFloat? = nil
    @State private var swipeStartIndex: Int = 0
    @State private var isHorizontalSwipeLocked: Bool? = nil
    @State private var swipeExclusionRects: [CGRect] = []
    @GestureState private var isScreenDragActive: Bool = false

    // Bottom glass capsule finger-scrubbing & elastic tap bloom state
    @State private var tabBarScrubProgress: CGFloat? = nil
    @State private var lastScrubHapticIndex: Int? = nil
    @State private var lastScrubEndedAt: TimeInterval = 0
    @GestureState private var isTabBarScrubActive: Bool = false
    @State private var bubbleTapPulse: Bool = false
    @State private var tapPulseTask: Task<Void, Never>? = nil
    @State private var selectionFeedbackGenerator = UISelectionFeedbackGenerator()

    private let providedStore: LibraryStore?
    private let providedSelection: Binding<AppSection>?

    init() {
        let store = LibraryStore()
        self.providedStore = nil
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
        self.providedSelection = selectedSection
        self._ownedStore = State(initialValue: nil)
        let resolvedWebSourcesStore = webSourcesStore ?? WebSourcesStore(
            libraryStore: libraryStore,
            loadImmediately: false,
            onOpenImportedBook: { book in
                selectedSection?.wrappedValue = .bibliotheque
                libraryStore.openBook(book)
            }
        )
        self._ownedWebSourcesStore = State(initialValue: resolvedWebSourcesStore)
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

    private var effectiveBubbleProgress: CGFloat {
        let raw = swipeDragProgress ?? tabBarScrubProgress ?? CGFloat(selectedIndex)
        let maxIndex = CGFloat(max(0, sections.count - 1))
        return min(max(raw, 0), maxIndex)
    }

    private var highlightedTabIndex: Int {
        TabSwipeEngine.nearestIndex(for: effectiveBubbleProgress, tabCount: sections.count)
    }

    var body: some View {
        ZStack {
            LiquidGlassCanvasBackground(palette: palette)

            swipeableTabContainer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(activeStore)
                .environment(
                    \.tabBarScrollClearance,
                    LiquidGlassLayout.tabBarScrollClearance(safeAreaBottom: safeAreaBottom)
                )
                .environment(\.isFloatingTabBarVisible, shouldShowFloatingTabBar)

            if shouldShowFloatingTabBar {
                bottomEdgeFadeScrim
                    .ignoresSafeArea(.container, edges: .bottom)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .transition(.opacity)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    floatingTabBar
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
        .onChange(of: activeSelection.wrappedValue) { _, newSection in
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
        .onChange(of: isScreenDragActive) { _, isActive in
            if !isActive && (swipeDragProgress != nil || isHorizontalSwipeLocked != nil) {
                resetCancelledSwipe()
            }
        }
        .onChange(of: isTabBarScrubActive) { _, isActive in
            if !isActive && tabBarScrubProgress != nil {
                resetCancelledScrub()
            }
        }
        .onAppear {
            ownedWebSourcesStore.onOpenImportedBook = { book in
                activeSelection.wrappedValue = .bibliotheque
                activeStore.openBook(book)
            }
            ownedWebSourcesStore.reload()
        }
        .onDisappear {
            tapPulseTask?.cancel()
            tapPulseTask = nil
        }
    }

    // MARK: - Persistent Mounted Swipeable Tabs

    private var swipeableTabContainer: some View {
        GeometryReader { proxy in
            let containerWidth = max(proxy.size.width, 1)
            let pageProgress = swipeDragProgress ?? CGFloat(selectedIndex)
            let pageAnimation: Animation? = {
                if swipeDragProgress != nil {
                    return nil
                }
                return reduceMotion
                    ? Animation.easeInOut(duration: 0.18)
                    : Animation.interactiveSpring(response: 0.34, dampingFraction: 0.86)
            }()

            HStack(spacing: 0) {
                ForEach(sections) { section in
                    tabPage(for: section, containerWidth: containerWidth)
                }
            }
            .frame(
                width: containerWidth * CGFloat(sections.count),
                height: proxy.size.height,
                alignment: .leading
            )
            .offset(x: -pageProgress * containerWidth)
            .animation(pageAnimation, value: selectedIndex)
            .simultaneousGesture(tabSwipeGesture(containerWidth: containerWidth))
        }
        .coordinateSpace(RootTabCoordinateSpace.space)
        .onPreferenceChange(TabSwipeExclusionRectsPreferenceKey.self) { rects in
            swipeExclusionRects = rects
        }
        .clipped()
    }

    @ViewBuilder
    private func tabPage(for section: AppSection, containerWidth: CGFloat) -> some View {
        let isSelected = activeSelection.wrappedValue == section

        Group {
            switch section {
            case .bibliotheque:
                NavigationStack {
                    LibraryView(
                        store: activeStore,
                        isSelectionModeActive: $isTabBarHidden,
                        scrollToTopTrigger: scrollToTopTriggers[.bibliotheque, default: 0]
                    )
                }

            case .sources:
                NavigationStack(path: $sourcesPath) {
                    WebSourcesView(
                        store: ownedWebSourcesStore,
                        scrollToTopTrigger: scrollToTopTriggers[.sources, default: 0]
                    )
                }

            case .statistiques:
                NavigationStack {
                    StatisticsView(
                        store: activeStore,
                        onOpenBook: nil,
                        scrollToTopTrigger: scrollToTopTriggers[.statistiques, default: 0]
                    )
                }

            case .reglages:
                NavigationStack(path: $settingsPath) {
                    SettingsView(
                        webSourcesStore: ownedWebSourcesStore,
                        scrollToTopTrigger: scrollToTopTriggers[.reglages, default: 0]
                    )
                }
            }
        }
        .frame(width: containerWidth)
        .allowsHitTesting(isSelected && swipeDragProgress == nil)
        .accessibilityHidden(!isSelected)
    }

    private func tabSwipeGesture(containerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: RootTabCoordinateSpace.space)
            .updating($isScreenDragActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if isHorizontalSwipeLocked == nil {
                    guard isTabSwipeAllowed else {
                        isHorizontalSwipeLocked = false
                        return
                    }

                    let isInsideExclusionZone = swipeExclusionRects.contains { rect in
                        rect.contains(value.startLocation)
                    }
                    if isInsideExclusionZone {
                        isHorizontalSwipeLocked = false
                        return
                    }

                    let horizontalDistance = abs(value.translation.width)
                    let verticalDistance = abs(value.translation.height)
                    if horizontalDistance > verticalDistance * 1.25 {
                        isHorizontalSwipeLocked = true
                        swipeStartIndex = selectedIndex
                    } else {
                        isHorizontalSwipeLocked = false
                        return
                    }
                }

                guard isHorizontalSwipeLocked == true else {
                    return
                }

                swipeDragProgress = TabSwipeEngine.dragProgress(
                    startIndex: swipeStartIndex,
                    translationX: value.translation.width,
                    containerWidth: containerWidth,
                    tabCount: sections.count
                )
            }
            .onEnded { value in
                let wasHorizontal = isHorizontalSwipeLocked == true
                isHorizontalSwipeLocked = nil

                guard wasHorizontal else {
                    swipeDragProgress = nil
                    return
                }

                let targetIndex = TabSwipeEngine.resolvedTargetIndex(
                    startIndex: swipeStartIndex,
                    translationX: value.translation.width,
                    predictedEndTranslationX: value.predictedEndTranslation.width,
                    containerWidth: containerWidth,
                    tabCount: sections.count
                )
                let targetSection = sections[targetIndex]

                let commitBlock = {
                    activeSelection.wrappedValue = targetSection
                    swipeDragProgress = nil
                }

                if reduceMotion {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        commitBlock()
                    }
                } else {
                    withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.86)) {
                        commitBlock()
                    }
                }
            }
    }

    private func resetCancelledSwipe() {
        isHorizontalSwipeLocked = nil
        if reduceMotion {
            swipeDragProgress = nil
        } else {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                swipeDragProgress = nil
            }
        }
    }

    // MARK: - Animated Liquid Glass 4-Button Bottom Capsule

    private var bottomEdgeFadeScrim: some View {
        let baseColor = isReducedGlass ? palette.reducedTransparencyBg : palette.canvasBg
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            LinearGradient(
                colors: [
                    baseColor.opacity(0),
                    baseColor.opacity(0.88),
                    baseColor
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(
                height: LiquidGlassLayout.tabBarBottomOffset(safeAreaBottom: safeAreaBottom) + 36
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var floatingTabBar: some View {
        let innerPadding: CGFloat = 4
        let slotSpacing: CGFloat = 2
        let isInteracting = swipeDragProgress != nil || tabBarScrubProgress != nil
        let bubbleProgress = effectiveBubbleProgress
        let highlightedIndex = highlightedTabIndex

        return GeometryReader { proxy in
            let barWidth = max(proxy.size.width, 1)
            let slotWidth = max(
                0,
                (barWidth - (innerPadding * 2) - (slotSpacing * CGFloat(max(0, sections.count - 1))))
                    / CGFloat(max(1, sections.count))
            )
            let bubbleHeight = max(0, proxy.size.height - (innerPadding * 2))
            let bubbleOffsetX = innerPadding + bubbleProgress * (slotWidth + slotSpacing)
            let bubbleAnimation: Animation? = {
                if isInteracting {
                    return nil
                }
                return reduceMotion
                    ? Animation.easeInOut(duration: 0.16)
                    : Animation.spring(response: 0.32, dampingFraction: 0.78)
            }()

            ZStack(alignment: .leading) {
                floatingGlassBubble(
                    width: slotWidth,
                    height: bubbleHeight,
                    isInteracting: isInteracting
                )
                .offset(x: bubbleOffsetX)
                .animation(bubbleAnimation, value: bubbleProgress)
                .allowsHitTesting(false)

                HStack(spacing: slotSpacing) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        floatingTabButton(
                            for: section,
                            isHighlighted: index == highlightedIndex
                        )
                    }
                }
                .padding(innerPadding)
            }
            .contentShape(
                RoundedRectangle(cornerRadius: LiquidGlassRadii.tabBar, style: .continuous)
            )
            .simultaneousGesture(
                tabBarScrubGesture(barWidth: barWidth, innerPadding: innerPadding)
            )
        }
        .frame(maxWidth: LiquidGlassRadii.tabBarMaxWidth)
        .frame(height: LiquidGlassRadii.tabBarHeight)
        .liquidGlassSurface(
            .nav,
            cornerRadius: LiquidGlassRadii.tabBar,
            palette: palette
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation principale")
    }

    private func floatingGlassBubble(
        width: CGFloat,
        height: CGFloat,
        isInteracting: Bool
    ) -> some View {
        let isElevated = isInteracting || bubbleTapPulse
        let bubbleScale: CGFloat = {
            if reduceMotion {
                return 1.0
            }
            if bubbleTapPulse {
                return 1.10
            }
            if isInteracting {
                return 1.06
            }
            return 1.0
        }()

        let bubbleShape = Capsule(style: .continuous)

        return Group {
            if isReducedGlass {
                bubbleShape
                    .fill(palette.isDark ? palette.glassActivePillBg : palette.segmentedActiveBg)
                    .overlay {
                        bubbleShape
                            .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
                    }
            } else {
                ZStack {
                    bubbleShape
                        .fill(.ultraThinMaterial)
                    bubbleShape
                        .fill(palette.glassBubbleTint)
                    bubbleShape
                        .fill(
                            LinearGradient(
                                colors: [
                                    palette.glassBubbleHighlight.opacity(
                                        isElevated
                                            ? (palette.isDark ? 0.44 : 0.72)
                                            : (palette.isDark ? 0.24 : 0.48)
                                    ),
                                    .clear,
                                    palette.glassBubbleHighlight.opacity(palette.isDark ? 0.10 : 0.20)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
                .clipShape(bubbleShape)
                .overlay {
                    ZStack {
                        bubbleShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        palette.glassBubbleHighlight,
                                        palette.glassBubbleBorder,
                                        palette.glassBubbleHighlight.opacity(palette.isDark ? 0.24 : 0.42)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: isElevated ? 1.25 : 1.0
                            )
                        bubbleShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [palette.glassBubbleHighlight, .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                ),
                                lineWidth: 0.75
                            )
                    }
                }
                .shadow(
                    color: palette.accentFill.opacity(
                        palette.isDark
                            ? (isElevated ? 0.34 : 0.22)
                            : (isElevated ? 0.24 : 0.14)
                    ),
                    radius: isElevated ? 10 : 6,
                    x: 0,
                    y: 2
                )
            }
        }
        .frame(width: width, height: height)
        .scaleEffect(bubbleScale)
        .animation(
            reduceMotion
                ? nil
                : .spring(response: 0.28, dampingFraction: 0.68),
            value: bubbleScale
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

                if tabBarScrubProgress == nil {
                    selectionFeedbackGenerator.prepare()
                    lastScrubHapticIndex = selectedIndex
                }

                tabBarScrubProgress = progress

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

                let commitBlock = {
                    activeSelection.wrappedValue = targetSection
                    tabBarScrubProgress = nil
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
            }
    }

    private func resetCancelledScrub() {
        lastScrubHapticIndex = nil
        if reduceMotion {
            tabBarScrubProgress = nil
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                tabBarScrubProgress = nil
            }
        }
    }

    private func floatingTabButton(
        for section: AppSection,
        isHighlighted: Bool
    ) -> some View {
        let isCommittedSelection = activeSelection.wrappedValue == section
        let iconColor: Color = isHighlighted
            ? (mode == .light ? palette.accentFill : palette.accentText)
            : palette.textSecondary
        let labelColor: Color = isHighlighted ? palette.accentText : palette.textSecondary

        return Button {
            guard CACurrentMediaTime() - lastScrubEndedAt >= 0.08 else {
                return
            }
            handleDirectTabTap(section)
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 19, weight: isHighlighted ? .semibold : .regular))
                    .foregroundStyle(iconColor)

                Text(section.title)
                    .font(.system(size: 11, weight: isHighlighted ? .semibold : .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 1)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 54)
            .padding(.horizontal, 2)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isCommittedSelection ? .isSelected : [])
    }

    private func handleDirectTabTap(_ section: AppSection) {
        if activeSelection.wrappedValue == section {
            switch section {
            case .sources where !sourcesPath.isEmpty:
                sourcesPath = NavigationPath()
            case .reglages where !settingsPath.isEmpty:
                settingsPath = NavigationPath()
            default:
                scrollToTopTriggers[section, default: 0] &+= 1
            }
            triggerBubbleTapBloom()
            return
        }

        selectSection(section, animated: true, triggerTapBloom: true)
    }

    private func selectSection(
        _ section: AppSection,
        animated: Bool,
        triggerTapBloom: Bool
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

        if triggerTapBloom {
            triggerBubbleTapBloom()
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
        }
    }
}
