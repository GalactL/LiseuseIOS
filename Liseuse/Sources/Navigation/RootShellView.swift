import SwiftUI

@MainActor
struct RootShellView: View {
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var ownedStore: LibraryStore?
    @State private var ownedWebSourcesStore: WebSourcesStore
    @State private var internalSelection: AppSection = .bibliotheque
    @State private var isTabBarHidden: Bool = false
    @State private var safeAreaBottom: CGFloat = 0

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

    private var mode: AppAppearanceMode {
        appearanceStore?.mode ?? .light
    }

    private var palette: LiquidGlassPalette {
        appearanceStore?.palette ?? .light
    }

    var body: some View {
        ZStack {
            LiquidGlassCanvasBackground(palette: palette)

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(activeStore)

            if !isTabBarHidden {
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
            value: isTabBarHidden
        )
        .onChange(of: activeSelection.wrappedValue) { _, newSection in
            if newSection != .bibliotheque && isTabBarHidden {
                isTabBarHidden = false
            }
        }
        .onAppear {
            ownedWebSourcesStore.onOpenImportedBook = { book in
                activeSelection.wrappedValue = .bibliotheque
                activeStore.openBook(book)
            }
            ownedWebSourcesStore.reload()
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch activeSelection.wrappedValue {
        case .bibliotheque:
            NavigationStack {
                LibraryView(
                    store: activeStore,
                    isSelectionModeActive: $isTabBarHidden
                )
            }
            .id(AppSection.bibliotheque)

        case .sources:
            NavigationStack {
                WebSourcesView(
                    store: ownedWebSourcesStore,
                    onOpenSettings: {
                        activeSelection.wrappedValue = .reglages
                    }
                )
            }
            .id(AppSection.sources)

        case .statistiques:
            NavigationStack {
                StatisticsView(
                    store: activeStore,
                    onOpenBook: { book in
                        activeSelection.wrappedValue = .bibliotheque
                        activeStore.openBook(book)
                    }
                )
            }
            .id(AppSection.statistiques)

        case .reglages:
            NavigationStack {
                SettingsView(webSourcesStore: ownedWebSourcesStore)
            }
            .id(AppSection.reglages)
        }
    }

    private var floatingTabBar: some View {
        HStack(spacing: 2) {
            ForEach(AppSection.allCases) { section in
                floatingTabButton(for: section)
            }
        }
        .padding(4)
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

    private func floatingTabButton(for section: AppSection) -> some View {
        let isSelected = activeSelection.wrappedValue == section
        let iconColor: Color = isSelected
            ? (mode == .light ? palette.accentFill : palette.accentText)
            : palette.textSecondary
        let labelColor: Color = isSelected ? palette.accentText : palette.textSecondary

        return Button {
            if activeSelection.wrappedValue != section {
                if reduceMotion {
                    activeSelection.wrappedValue = section
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        activeSelection.wrappedValue = section
                    }
                }
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(iconColor)

                Text(section.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 1)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 54)
            .padding(.horizontal, 2)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(palette.glassActivePillBg)
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .strokeBorder(palette.glassActivePillBorder, lineWidth: 1)
                        )
                        .shadow(
                            color: palette.accentFill.opacity(palette.isDark ? 0.22 : 0.14),
                            radius: 6,
                            x: 0,
                            y: 2
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
