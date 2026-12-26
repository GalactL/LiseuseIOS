import React, { useCallback, useRef, useState } from 'react';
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
import { LiseuseStoreProvider, useLiseuseStore } from './store/useLiseuseStore';
import {
  EDITORIAL_PALETTE,
  IPHONE_DEVICES,
  READING_THEMES,
  type IPhoneDeviceId,
} from './tokens/editorialTokens';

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
  } = useLiseuseStore();

  const [deviceId, setDeviceId] = useState<IPhoneDeviceId>('standard');
  const [orientation, setOrientation] = useState<DeviceOrientation>('portrait');
  const [activeTab, setActiveTab] = useState<AppTabId>('bibliotheque');
  const [isAuthorizedSourcesPushed, setIsAuthorizedSourcesPushed] = useState(false);
  const [isDragOverWindow, setIsDragOverWindow] = useState(false);

  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const dragDepthRef = useRef(0);

  const device = IPHONE_DEVICES[deviceId];
  const safeAreas = computeSafeAreas(device, orientation);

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

  const statusBarStyle = activeReaderTheme?.isDark ? 'light-content' : 'dark-content';
  const screenBackground = activeReaderTheme
    ? activeReaderTheme.background
    : EDITORIAL_PALETTE.papier;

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

  return (
    <div
      onDragEnter={handleDragEnter}
      onDragOver={handleDragOver}
      onDragLeave={handleDragLeave}
      onDrop={handleDrop}
      style={{
        minHeight: '100vh',
        width: '100%',
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: '#efece6',
        backgroundImage:
          'radial-gradient(circle at 50% 0%, rgba(255, 255, 255, 0.72) 0%, rgba(239, 236, 230, 0.96) 72%)',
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
              backgroundColor: EDITORIAL_PALETTE.papier,
            }}
          >
            <div
              data-testid="app-tab-content"
              style={{
                flex: 1,
                display: 'flex',
                flexDirection: 'column',
                minHeight: 0,
                backgroundColor: EDITORIAL_PALETTE.papier,
                paddingLeft: safeAreas.left,
                paddingRight: safeAreas.right,
              }}
            >
              {activeTab === 'bibliotheque' && (
                <LibraryScreen
                  safeAreaTop={safeAreas.top}
                  onTriggerLocalImport={triggerLocalImport}
                />
              )}

              {activeTab === 'sources' && (
                <WebSourcesScreen
                  safeAreas={safeAreas}
                  onOpenAuthorizedSourcesSettings={handleOpenAuthorizedSourcesFromSourcesTab}
                />
              )}

              {activeTab === 'statistiques' && (
                <StatisticsScreen safeAreaTop={safeAreas.top} />
              )}

              {activeTab === 'reglages' && (
                <SettingsScreen
                  safeAreaTop={safeAreas.top}
                  isAuthorizedSourcesPushed={isAuthorizedSourcesPushed}
                  onPushAuthorizedSources={() => setIsAuthorizedSourcesPushed(true)}
                  onPopAuthorizedSources={() => setIsAuthorizedSourcesPushed(false)}
                />
              )}
            </div>

            <IOSTabBar
              activeTab={activeTab}
              onSelectTab={handleSelectTab}
              safeAreaBottom={safeAreas.bottom}
              safeAreaLeft={safeAreas.left}
              safeAreaRight={safeAreas.right}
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
            backgroundColor: 'rgba(28, 27, 24, 0.54)',
            backdropFilter: 'blur(6px)',
            WebkitBackdropFilter: 'blur(6px)',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: 24,
            pointerEvents: 'none',
          }}
        >
          <div
            style={{
              maxWidth: 420,
              width: '100%',
              padding: '32px 28px',
              borderRadius: 20,
              backgroundColor: EDITORIAL_PALETTE.papier,
              border: `2px dashed ${EDITORIAL_PALETTE.encre}`,
              boxShadow: '0 20px 48px rgba(0, 0, 0, 0.28)',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
              gap: 10,
            }}
          >
            <SFSymbol name="books.vertical" size={38} color={EDITORIAL_PALETTE.encre} />
            <div
              style={{
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 22,
                fontWeight: 600,
                color: EDITORIAL_PALETTE.encre,
              }}
            >
              Déposez votre EPUB ou PDF
            </div>
            <div style={{ fontSize: 14, color: EDITORIAL_PALETTE.pierre, lineHeight: 1.45 }}>
              Importation 100 % locale dans l’aperçu Liseuse — aucun fichier n’est envoyé sur
              Internet.
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export function App(): React.ReactElement {
  return (
    <LiseuseStoreProvider>
      <LiseuseSimulatorShell />
    </LiseuseStoreProvider>
  );
}

export default App;
