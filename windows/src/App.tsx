import React, { useEffect, useRef } from 'react';
import { X } from 'lucide-react';
import { EPUBReaderView } from './components/EPUBReaderView';
import { EyeProtectionOverlay } from './components/EyeProtectionOverlay';
import { FloatingTabBar } from './components/FloatingTabBar';
import { LibraryTab } from './components/LibraryTab';
import { PDFReaderView } from './components/PDFReaderView';
import { SettingsTab } from './components/SettingsTab';
import { SourcesTab } from './components/SourcesTab';
import { StatisticsTab } from './components/StatisticsTab';
import { EDITORIAL_THEMES } from './lib/theme';
import { LiseuseProvider, useLiseuseStore } from './lib/useLiseuseStore';

const LiseuseShell: React.FC = () => {
  const {
    isLoading,
    activeSection,
    setActiveSection,
    activeReaderBook,
    closeReader,
    localPrefs,
    syncStatus,
    toasts,
    dismissToast,
  } = useLiseuseStore();

  const mainRef = useRef<HTMLElement | null>(null);
  const isReaderOpen = Boolean(activeReaderBook);

  useEffect(() => {
    const mainEl = mainRef.current;
    if (!mainEl) {
      return;
    }
    if (isReaderOpen) {
      mainEl.setAttribute('inert', '');
    } else {
      mainEl.removeAttribute('inert');
    }
  }, [isReaderOpen]);

  const isDarkSurface = activeReaderBook
    ? EDITORIAL_THEMES[
        activeReaderBook.preferredTheme ?? localPrefs.readerPreferences.theme
      ].isDark
    : localPrefs.appearance.mode === 'dark';

  return (
    <div className="app-shell">
      <main
        ref={mainRef}
        className="app-main-scroll"
        aria-hidden={isReaderOpen || undefined}
      >
        <div className="app-content-container">
          {isLoading ? (
            <div
              className="glass-card"
              style={{ padding: 36, textAlign: 'center', marginTop: 32 }}
            >
              Chargement…
            </div>
          ) : (
            <>
              {activeSection === 'bibliotheque' && <LibraryTab />}
              {activeSection === 'sources' && <SourcesTab />}
              {activeSection === 'statistiques' && <StatisticsTab />}
              {activeSection === 'reglages' && <SettingsTab />}
            </>
          )}
        </div>
      </main>

      {!activeReaderBook && (
        <FloatingTabBar
          activeSection={activeSection}
          onSelect={setActiveSection}
          unresolvedConflictsCount={syncStatus.unresolvedConflictsCount}
        />
      )}

      {activeReaderBook &&
        (activeReaderBook.format === 'pdf' ? (
          <PDFReaderView book={activeReaderBook} onClose={closeReader} />
        ) : (
          <EPUBReaderView book={activeReaderBook} onClose={closeReader} />
        ))}

      {/* Global Toast Notifications */}
      {toasts.length > 0 && (
        <div className="toast-stack" role="region" aria-label="Notifications" aria-live="polite">
          {toasts.map((toast) => (
            <div
              key={toast.id}
              className={`glass-sheet toast-item tone-${toast.tone}`}
              role={toast.tone === 'error' ? 'alert' : 'status'}
            >
              <span>{toast.message}</span>
              <button
                type="button"
                className="btn btn-ghost btn-icon-compact"
                aria-label="Fermer la notification"
                onClick={() => dismissToast(toast.id)}
              >
                <X size={15} />
              </button>
            </div>
          ))}
        </div>
      )}

      {/* Global Warm Amber Eye Protection Overlay */}
      <EyeProtectionOverlay
        settings={localPrefs.eyeProtection}
        isDarkSurface={isDarkSurface}
      />
    </div>
  );
};

export const App: React.FC = () => {
  return (
    <LiseuseProvider>
      <LiseuseShell />
    </LiseuseProvider>
  );
};

export default App;
