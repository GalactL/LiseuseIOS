import React, { useCallback, useEffect, useRef, useState } from 'react';
import { SimulatorToolbar } from './components/SimulatorToolbar';
import { IOSAlertDialog } from './ios/IOSAlertDialog';
import {
  computeSafeAreas,
  IPhoneFrame,
  type DeviceOrientation,
} from './ios/IPhoneFrame';
import { IOSTabBar, type AppTabId } from './ios/IOSTabBar';
import { SFSymbol } from './ios/SFSymbol';
import { EPUBReaderScreen } from './screens/EPUBReaderScreen';
import { LibraryScreen } from './screens/LibraryScreen';
import { PDFReaderScreen } from './screens/PDFReaderScreen';
import { SettingsScreen } from './screens/SettingsScreen';
import { StatisticsScreen } from './screens/StatisticsScreen';
import { WebSourcesScreen } from './screens/WebSourcesScreen';
import {
  LiseuseStoreProvider,
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from './store/useLiseuseStore';
import {
  IPHONE_DEVICES,
  READING_THEMES,
  type IPhoneDeviceId,
} from './tokens/editorialTokens';
import {
  GLASS_RADII,
  getGlassSurfaceStyle,
  getTabBarScrollClearance,
} from './tokens/liquidGlassTokens';
import {
  APP_TAB_ORDER,
  applyRubberBand,
  resolveSwipeTargetIndex,
} from './utils/tabSwipePhysics';

function isSwipeBlockedByTarget(
  target: EventTarget | null,
  viewportBoundary: HTMLElement
): boolean {
  if (!(target instanceof Element)) return false;

  if (
    target.closest(
      'input, textarea, select, [role="slider"], [role="switch"], [data-horizontal-scroll="true"], [data-no-tab-swipe="true"], [data-multiselect="true"]'
    )
  ) {
    return true;
  }

  let cursor: Element | null = target;
  while (cursor && !(cursor instanceof HTMLElement)) {
    cursor = cursor.parentElement;
  }
  let node: HTMLElement | null = cursor;
  while (node && node !== viewportBoundary) {
    if (node.dataset.tabTrack === 'true') break;
    if (node.classList.contains('ios-scroll-x')) return true;
    if (node.scrollWidth > node.clientWidth + 1) {
      const ox = window.getComputedStyle(node).overflowX;
      if (!ox || ox === 'auto' || ox === 'scroll') {
        return true;
      }
    }
    node = node.parentElement;
  }

  return false;
}

export function LiseuseSimulatorShell(): React.ReactElement {
  const {
    state,
    activeBook,
    toggleEmptyMode,
    resetDemo,
    clearError,
    importLocalFile,
    openExistingDuplicate,
    importDuplicateCopy,
    cancelPendingDuplicate,
    closeBook,
    setAppearanceMode,
    setReducedGlass,
  } = useLiseuseStore();
  const theme = useAppearanceTheme();
  const effectiveReducedGlass = useEffectiveReducedGlass();

  const [deviceId, setDeviceId] = useState<IPhoneDeviceId>('standard');
  const [orientation, setOrientation] = useState<DeviceOrientation>('portrait');
  const [activeTab, setActiveTab] = useState<AppTabId>('bibliotheque');
  const [isAuthorizedSourcesPushed, setIsAuthorizedSourcesPushed] = useState(false);
  const [isDragOverWindow, setIsDragOverWindow] = useState(false);
  const [dragProgress, setDragProgress] = useState<number | null>(null);
  const [isSwipingTab, setIsSwipingTab] = useState(false);
  const [scrubProgress, setScrubProgress] = useState<number | null>(null);

  const shellRef = useRef<HTMLDivElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const dragDepthRef = useRef(0);
  const panelRefs = useRef<Record<AppTabId, HTMLDivElement | null>>({
    bibliotheque: null,
    sources: null,
    statistiques: null,
    reglages: null,
  });

  const swipeRef = useRef<{
    pointerId: number;
    startX: number;
    startY: number;
    startTime: number;
    startIndex: number;
    width: number;
    locked: boolean;
  } | null>(null);

  const device = IPHONE_DEVICES[deviceId];
  const safeAreas = computeSafeAreas(device, orientation);
  const activeTabIndex = Math.max(0, APP_TAB_ORDER.indexOf(activeTab));

  // Sync inert attribute on off-screen mounted tab panels to keep keyboard navigation clean
  // while keeping all 4 panels mounted so each tab preserves its vertical scroll position.
  useEffect(() => {
    for (const tabId of APP_TAB_ORDER) {
      const panelEl = panelRefs.current[tabId];
      if (!panelEl) continue;
      if (tabId !== activeTab) {
        panelEl.setAttribute('inert', '');
        if (
          document.activeElement instanceof HTMLElement &&
          panelEl.contains(document.activeElement)
        ) {
          document.activeElement.blur();
        }
      } else {
        panelEl.removeAttribute('inert');
      }
    }
  }, [activeTab]);

  const triggerLocalImport = useCallback(() => {
    if (fileInputRef.current) {
      fileInputRef.current.value = '';
      fileInputRef.current.click();
    }
  }, []);

  const handleFilesSelected = useCallback(
    async (files: FileList | null) => {
      if (!files || files.length === 0) return;
      const firstFile = files[0];
      await importLocalFile(firstFile);
      setActiveTab('bibliotheque');
    },
    [importLocalFile]
  );

  // Global drag-and-drop from Windows Explorer
  const handleDragEnter = (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    dragDepthRef.current += 1;
    setIsDragOverWindow(true);
  };

  const handleDragOver = (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    e.dataTransfer.dropEffect = 'copy';
  };

  const handleDragLeave = (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    dragDepthRef.current = Math.max(0, dragDepthRef.current - 1);
    if (dragDepthRef.current === 0) {
      setIsDragOverWindow(false);
    }
  };

  const handleDrop = (e: React.DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    dragDepthRef.current = 0;
    setIsDragOverWindow(false);
    void handleFilesSelected(e.dataTransfer.files);
  };

  // Determine status bar appearance and screen background from active reader theme
  const activeReaderTheme = activeBook
    ? READING_THEMES[
        activeBook.format === 'epub' ? state.epubSettings.theme : state.pdfSettings.theme
      ]
    : null;

  const statusBarStyle = activeReaderTheme
    ? activeReaderTheme.isDark
      ? 'light-content'
      : 'dark-content'
    : theme.statusBarStyle;
  const screenBackground = activeReaderTheme
    ? activeReaderTheme.background
    : theme.canvasBg;

  const handleOpenAuthorizedSourcesFromSourcesTab = useCallback(() => {
    setActiveTab('reglages');
    setIsAuthorizedSourcesPushed(true);
  }, []);

  const handleSelectTab = useCallback((tab: AppTabId) => {
    setActiveTab(tab);
    if (tab !== 'reglages') {
      setIsAuthorizedSourcesPushed(false);
    }
  }, []);

  // Continuous horizontal swipe across the 4 main tabs
  const handleTabViewportPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (
      isAuthorizedSourcesPushed ||
      activeBook !== null ||
      state.pendingDuplicate !== null ||
      state.lastError !== null
    ) {
      return;
    }

    // Do not hijack gestures when any modal/sheet/dialog is open inside the simulator
    if (shellRef.current?.querySelector('[role="dialog"], [role="alertdialog"]')) {
      return;
    }

    if (isSwipeBlockedByTarget(e.target, e.currentTarget)) {
      return;
    }

    const rect = e.currentTarget.getBoundingClientRect();
    swipeRef.current = {
      pointerId: e.pointerId,
      startX: e.clientX,
      startY: e.clientY,
      startTime: Date.now(),
      startIndex: activeTabIndex,
      width: Math.max(1, rect.width || device.width),
      locked: false,
    };
  };

  const handleTabViewportPointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = swipeRef.current;
    if (!g) return;

    const dx = e.clientX - g.startX;
    const dy = e.clientY - g.startY;

    if (!g.locked) {
      if (Math.abs(dy) > 10 && Math.abs(dy) >= Math.abs(dx)) {
        swipeRef.current = null;
        return;
      }
      if (Math.abs(dx) > 10 && Math.abs(dx) > Math.abs(dy) * 1.25) {
        g.locked = true;
        setIsSwipingTab(true);
        e.currentTarget.setPointerCapture?.(e.pointerId);
      } else {
        return;
      }
    }

    const rawProgress = g.startIndex - dx / g.width;
    const clampedProgress = applyRubberBand(rawProgress, 0, APP_TAB_ORDER.length - 1);
    setDragProgress(clampedProgress);
  };

  const handleTabViewportPointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = swipeRef.current;
    if (!g) return;
    swipeRef.current = null;

    if (!g.locked) return;

    e.currentTarget.releasePointerCapture?.(e.pointerId);
    const dx = e.clientX - g.startX;
    const elapsed = Math.max(1, Date.now() - g.startTime);
    const velocity = dx / elapsed;

    const targetIndex = resolveSwipeTargetIndex(
      g.startIndex,
      dx,
      g.width,
      velocity,
      APP_TAB_ORDER.length
    );

    setDragProgress(null);
    setIsSwipingTab(false);
    handleSelectTab(APP_TAB_ORDER[targetIndex]);
  };

  const handleTabViewportPointerCancel = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = swipeRef.current;
    if (!g) return;
    swipeRef.current = null;
    if (g.locked) {
      e.currentTarget.releasePointerCapture?.(e.pointerId);
    }
    setDragProgress(null);
    setIsSwipingTab(false);
  };

  const effectiveTabProgress =
    scrubProgress !== null
      ? scrubProgress
      : dragProgress !== null
        ? dragProgress
        : activeTabIndex;
  const isTrackGestureActive = isSwipingTab || scrubProgress !== null;

  return (
    <div
      ref={shellRef}
      data-appearance={state.appearanceMode}
      data-reduced-glass={effectiveReducedGlass ? 'true' : 'false'}
      onDragEnter={handleDragEnter}
      onDragOver={handleDragOver}
      onDragLeave={handleDragLeave}
      onDrop={handleDrop}
      style={{
        minHeight: '100vh',
        width: '100%',
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: theme.studioBg,
        backgroundImage: theme.studioGradient,
        color: theme.textPrimary,
        transition: 'background-color 240ms ease',
        position: 'relative',
      }}
    >
      {/* Hidden local file input for .epub & .pdf */}
      <input
        ref={fileInputRef}
        type="file"
        accept=".epub,.pdf"
        aria-label="Sélectionner un fichier EPUB ou PDF local"
        style={{ display: 'none' }}
        onChange={(e) => {
          void handleFilesSelected(e.target.files);
        }}
      />

      {/* Discreet External Simulator Toolbar */}
      <SimulatorToolbar
        deviceId={deviceId}
        onSelectDevice={setDeviceId}
        orientation={orientation}
        onSelectOrientation={setOrientation}
        appearanceMode={state.appearanceMode}
        onSelectAppearanceMode={setAppearanceMode}
        reducedGlass={state.reducedGlass}
        onSetReducedGlass={setReducedGlass}
        isEmptyMode={state.isEmptyMode}
        onToggleEmptyMode={toggleEmptyMode}
        onTriggerImport={triggerLocalImport}
        onResetDemo={() => {
          resetDemo();
          setActiveTab('bibliotheque');
          setIsAuthorizedSourcesPushed(false);
        }}
        isImporting={state.isImporting}
      />

      {/* Centered iPhone Hardware Stage */}
      <main
        style={{
          flex: 1,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          padding: '18px 20px 24px',
          minHeight: 0,
        }}
      >
        <IPhoneFrame
          device={device}
          orientation={orientation}
          statusBarStyle={statusBarStyle}
          brightness={state.brightness}
          applyBrightnessOverlay={activeBook !== null}
          screenBackground={screenBackground}
        >
          {/* Root Tabbed Shell */}
          <div
            style={{
              flex: 1,
              display: 'flex',
              flexDirection: 'column',
              minHeight: 0,
              position: 'relative',
              overflow: 'hidden',
              backgroundColor: theme.canvasBg,
              backgroundImage: theme.canvasHalos,
            }}
          >
            <div
              data-testid="app-tab-content"
              style={
                {
                  flex: 1,
                  display: 'flex',
                  flexDirection: 'column',
                  minHeight: 0,
                  overflow: 'hidden',
                  backgroundColor: 'transparent',
                  paddingLeft: safeAreas.left,
                  paddingRight: safeAreas.right,
                  '--lg-tabbar-clearance': `${getTabBarScrollClearance(safeAreas.bottom)}px`,
                } as React.CSSProperties
              }
            >
              {/* Continuous 4-column horizontal sliding viewport */}
              <div
                data-testid="tab-swipe-viewport"
                onPointerDown={handleTabViewportPointerDown}
                onPointerMove={handleTabViewportPointerMove}
                onPointerUp={handleTabViewportPointerUp}
                onPointerCancel={handleTabViewportPointerCancel}
                style={{
                  flex: 1,
                  minHeight: 0,
                  width: '100%',
                  overflow: 'hidden',
                  position: 'relative',
                  touchAction: 'pan-y',
                }}
              >
                <div
                  data-testid="tab-swipe-track"
                  data-tab-track="true"
                  data-active-tab={activeTab}
                  className="lg-tab-track"
                  style={{
                    display: 'flex',
                    width: '400%',
                    height: '100%',
                    transform: `translate3d(${-(effectiveTabProgress * 25)}%, 0, 0)`,
                    transition: isTrackGestureActive
                      ? 'none'
                      : 'transform 280ms cubic-bezier(0.22, 1, 0.36, 1)',
                  }}
                >
                  <div
                    ref={(el) => {
                      panelRefs.current.bibliotheque = el;
                    }}
                    data-testid="tab-panel-bibliotheque"
                    aria-hidden={activeTab !== 'bibliotheque'}
                    style={tabPanelStyle}
                  >
                    <LibraryScreen
                      safeAreaTop={safeAreas.top}
                      onTriggerLocalImport={triggerLocalImport}
                    />
                  </div>

                  <div
                    ref={(el) => {
                      panelRefs.current.sources = el;
                    }}
                    data-testid="tab-panel-sources"
                    aria-hidden={activeTab !== 'sources'}
                    style={tabPanelStyle}
                  >
                    <WebSourcesScreen
                      safeAreas={safeAreas}
                      onOpenAuthorizedSourcesSettings={handleOpenAuthorizedSourcesFromSourcesTab}
                    />
                  </div>

                  <div
                    ref={(el) => {
                      panelRefs.current.statistiques = el;
                    }}
                    data-testid="tab-panel-statistiques"
                    aria-hidden={activeTab !== 'statistiques'}
                    style={tabPanelStyle}
                  >
                    <StatisticsScreen safeAreaTop={safeAreas.top} />
                  </div>

                  <div
                    ref={(el) => {
                      panelRefs.current.reglages = el;
                    }}
                    data-testid="tab-panel-reglages"
                    aria-hidden={activeTab !== 'reglages'}
                    style={tabPanelStyle}
                  >
                    <SettingsScreen
                      safeAreaTop={safeAreas.top}
                      isAuthorizedSourcesPushed={isAuthorizedSourcesPushed}
                      onPushAuthorizedSources={() => setIsAuthorizedSourcesPushed(true)}
                      onPopAuthorizedSources={() => setIsAuthorizedSourcesPushed(false)}
                    />
                  </div>
                </div>
              </div>
            </div>

            <IOSTabBar
              activeTab={activeTab}
              onSelectTab={handleSelectTab}
              safeAreaBottom={safeAreas.bottom}
              safeAreaLeft={safeAreas.left}
              safeAreaRight={safeAreas.right}
              dragProgress={dragProgress}
              isDragging={isSwipingTab}
              onScrubProgress={setScrubProgress}
            />
          </div>

          {/* Full-Screen Reader Cover (EPUB or PDF) */}
          {activeBook && activeBook.format === 'epub' && (
            <EPUBReaderScreen
              key={activeBook.id}
              book={activeBook}
              safeAreas={safeAreas}
              onClose={closeBook}
            />
          )}

          {activeBook && activeBook.format === 'pdf' && (
            <PDFReaderScreen
              key={activeBook.id}
              book={activeBook}
              safeAreas={safeAreas}
              onClose={closeBook}
            />
          )}

          {/* Global Duplicate Book iOS Alert */}
          <IOSAlertDialog
            isOpen={state.pendingDuplicate !== null}
            variant="alert"
            title="Livre déjà présent"
            message={
              state.pendingDuplicate
                ? `« ${state.pendingDuplicate.existingBook.title} » est déjà dans votre bibliothèque.`
                : undefined
            }
            onDismiss={cancelPendingDuplicate}
            actions={[
              {
                label: 'Ouvrir le livre existant',
                onPress: openExistingDuplicate,
              },
              {
                label: 'Importer une copie',
                onPress: importDuplicateCopy,
              },
              {
                label: 'Annuler',
                role: 'cancel',
                onPress: cancelPendingDuplicate,
              },
            ]}
          />

          {/* Global Local Import Error iOS Alert */}
          <IOSAlertDialog
            isOpen={state.lastError !== null}
            variant="alert"
            title="Action impossible"
            message={state.lastError ?? undefined}
            onDismiss={clearError}
            actions={[
              {
                label: 'OK',
                role: 'cancel',
                onPress: clearError,
              },
            ]}
          />
        </IPhoneFrame>
      </main>

      {/* Global Drag-and-Drop Overlay for Windows Explorer files */}
      {isDragOverWindow && (
        <div
          role="region"
          aria-label="Zone de dépôt de fichier local"
          style={{
            position: 'fixed',
            inset: 0,
            zIndex: 200,
            backgroundColor: theme.scrimBg,
            backdropFilter: effectiveReducedGlass ? 'none' : 'blur(8px)',
            WebkitBackdropFilter: effectiveReducedGlass ? 'none' : 'blur(8px)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: 24,
            pointerEvents: 'none',
          }}
        >
          <div
            className="lg-glass-elevated"
            style={{
              maxWidth: 420,
              width: '100%',
              padding: '32px 28px',
              borderRadius: GLASS_RADII.heroCard,
              ...getGlassSurfaceStyle(theme, 'elevated', effectiveReducedGlass),
              border: `2px dashed ${theme.accentFill}`,
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
              gap: 10,
            }}
          >
            <SFSymbol name="books.vertical" size={38} color={theme.accentText} />
            <div
              style={{
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 22,
                fontWeight: 600,
                color: theme.textPrimary,
              }}
            >
              Déposez votre EPUB ou PDF
            </div>
            <div style={{ fontSize: 14, color: theme.textSecondary, lineHeight: 1.45 }}>
              Importation 100 % locale dans l’aperçu Liseuse — aucun fichier n’est envoyé sur
              Internet.
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

const tabPanelStyle: React.CSSProperties = {
  width: '25%',
  flexShrink: 0,
  height: '100%',
  display: 'flex',
  flexDirection: 'column',
  minHeight: 0,
  position: 'relative',
  overflow: 'hidden',
};

export function App(): React.ReactElement {
  return (
    <LiseuseStoreProvider>
      <LiseuseSimulatorShell />
    </LiseuseStoreProvider>
  );
}

export default App;
