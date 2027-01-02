import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import { getBridge, listenSourceDownloadRequested } from './bridge';
import { OFFLINE_EVICTED_MESSAGE } from './libraryHelpers';
import { applyThemeToDocument } from './theme';
import {
  DEFAULT_LOCAL_PREFERENCES,
  type AppSection,
  type Book,
  type BookView,
  type Bookmark,
  type ImportBookResult,
  type LocalPreferences,
  type ReadingSession,
  type ReadingStatus,
  type ReadingTheme,
  type RecommendedWebSourcePreset,
  type Shelf,
  type SyncStatusSummary,
  type WebSource,
} from './types';

export interface ToastNotice {
  id: string;
  tone: 'info' | 'success' | 'error';
  message: string;
}

export interface PendingDuplicateModal {
  existingBook: Book;
  sha256: string;
  suggestedTitle?: string;
}

interface LiseuseContextValue {
  isLoading: boolean;
  activeSection: AppSection;
  setActiveSection: (section: AppSection) => void;
  books: BookView[];
  shelves: Shelf[];
  bookmarks: Bookmark[];
  readingSessions: ReadingSession[];
  webSources: WebSource[];
  presets: RecommendedWebSourcePreset[];
  localPrefs: LocalPreferences;
  syncStatus: SyncStatusSummary;
  thumbnails: Record<string, string | null>;
  downloadingBookIds: Record<string, boolean>;
  activeReaderBookId: string | null;
  activeReaderBook: BookView | null;
  pendingDuplicate: PendingDuplicateModal | null;
  toasts: ToastNotice[];
  dismissToast: (id: string) => void;
  pushToast: (message: string, tone?: ToastNotice['tone']) => void;
  refreshLibrary: () => Promise<void>;
  ensureThumbnail: (bookId: string) => Promise<void>;

  openBook: (book: BookView) => Promise<void>;
  closeReader: () => void;

  importFiles: (files: FileList | File[]) => Promise<void>;
  handleImportResult: (result: ImportBookResult, suggestedTitle?: string) => Promise<void>;
  confirmDuplicate: () => Promise<void>;
  cancelDuplicate: () => void;

  updateBookMetadata: (args: {
    bookId: string;
    title: string;
    author?: string | null;
    pageCount?: number | null;
  }) => Promise<void>;
  updateBookLocalOverrides: (args: {
    bookId: string;
    preferredTheme?: ReadingTheme | null;
    autoCropMargins?: boolean | null;
    prefersReflowMode?: boolean | null;
  }) => Promise<void>;
  updateBooksLocalOverridesBatch: (
    entries: {
      bookId: string;
      preferredTheme?: ReadingTheme | null;
      autoCropMargins?: boolean | null;
      prefersReflowMode?: boolean | null;
    }[]
  ) => Promise<void>;
  saveReadingProgress: (args: {
    bookId: string;
    currentPageIndex: number;
    currentChapterIndex: number;
    chapterProgressFraction: number;
    status?: ReadingStatus | null;
  }) => Promise<void>;
  setBookStatus: (bookId: string, status: ReadingStatus) => Promise<void>;
  toggleFavorite: (bookId: string) => Promise<void>;
  setBookShelves: (bookId: string, shelfIds: string[]) => Promise<void>;
  createShelf: (name: string) => Promise<void>;
  renameShelf: (shelfId: string, name: string) => Promise<void>;
  deleteShelf: (shelfId: string) => Promise<void>;
  toggleBookmark: (args: {
    bookId: string;
    pageIndex: number;
    excerpt?: string | null;
    chapterProgressFraction?: number | null;
    chapterTitle?: string | null;
  }) => Promise<boolean>;
  deleteBookmark: (bookmarkId: string) => Promise<void>;
  recordReadingSession: (args: {
    bookId: string;
    startedAt: string;
    endedAt: string;
    activeDurationSeconds: number;
  }) => Promise<void>;

  evictBookFile: (bookId: string) => Promise<void>;
  deleteBookEverywhere: (bookId: string) => Promise<void>;
  deleteBookLocalOnly: (bookId: string) => Promise<void>;

  updateLocalPrefs: (updater: (prev: LocalPreferences) => LocalPreferences) => Promise<void>;

  addWebSource: (args: {
    name: string;
    baseUrlString: string;
    allowedHosts: string[];
  }) => Promise<void>;
  deleteWebSource: (sourceId: string) => Promise<void>;
  downloadFromHttpsUrl: (args: {
    url: string;
    allowedHosts?: string[];
    suggestedTitle?: string;
  }) => Promise<void>;
  openSandboxedSourceBrowser: (sourceId: string, url?: string) => Promise<void>;

  syncNow: (silent?: boolean) => Promise<void>;
  setupSync: (args: {
    serverUrl: string;
    accessToken: string;
    syncSecretKey: string;
    deviceName?: string;
  }) => Promise<void>;
  pairFromUri: (uri: string, deviceName?: string) => Promise<void>;
  disconnectSync: () => Promise<void>;
  resetRemoteVault: (newSyncSecretKey?: string) => Promise<void>;
  revertRemoteJump: (bookId: string) => Promise<Book | null>;
  resolveReadingConflict: (bookId: string, choice: 'local' | 'remote') => Promise<Book | null>;
}

const DEFAULT_SYNC_STATUS: SyncStatusSummary = {
  isConfigured: false,
  serverUrl: null,
  deviceId: '',
  deviceName: 'PC Windows',
  vaultId: null,
  lastSyncedAt: null,
  lastSeq: 0,
  pendingChangesCount: 0,
  isSyncing: false,
  lastError: null,
  unresolvedConflictsCount: 0,
};

const LiseuseContext = createContext<LiseuseContextValue | null>(null);

function extractErrorMessage(err: unknown): string {
  if (typeof err === 'string') {
    return err;
  }
  if (err instanceof Error) {
    return err.message;
  }
  return 'Une erreur inattendue est survenue.';
}

export const LiseuseProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [isLoading, setIsLoading] = useState(true);
  const [activeSection, setActiveSection] = useState<AppSection>('bibliotheque');
  const [books, setBooks] = useState<BookView[]>([]);
  const [shelves, setShelves] = useState<Shelf[]>([]);
  const [bookmarks, setBookmarks] = useState<Bookmark[]>([]);
  const [readingSessions, setReadingSessions] = useState<ReadingSession[]>([]);
  const [webSources, setWebSources] = useState<WebSource[]>([]);
  const [presets, setPresets] = useState<RecommendedWebSourcePreset[]>([]);
  const [localPrefs, setLocalPrefs] = useState<LocalPreferences>(DEFAULT_LOCAL_PREFERENCES);
  const [syncStatus, setSyncStatus] = useState<SyncStatusSummary>(DEFAULT_SYNC_STATUS);
  const [thumbnails, setThumbnails] = useState<Record<string, string | null>>({});
  const [downloadingBookIds, setDownloadingBookIds] = useState<Record<string, boolean>>({});
  const [activeReaderBookId, setActiveReaderBookId] = useState<string | null>(null);
  const [pendingDuplicate, setPendingDuplicate] = useState<PendingDuplicateModal | null>(null);
  const [toasts, setToasts] = useState<ToastNotice[]>([]);

  const syncDebounceRef = useRef<number | null>(null);
  const isSyncingRef = useRef(false);
  const syncConfiguredRef = useRef(false);
  const systemReduceTransparencyRef = useRef(false);
  const localPrefsRef = useRef<LocalPreferences>(DEFAULT_LOCAL_PREFERENCES);
  const prefsSaveSeqRef = useRef(0);
  const requestedThumbnailsRef = useRef<Set<string>>(new Set());

  const pushToast = useCallback((message: string, tone: ToastNotice['tone'] = 'info') => {
    const id = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
    setToasts((prev) => [...prev.slice(-3), { id, tone, message }]);
    window.setTimeout(() => {
      setToasts((prev) => prev.filter((t) => t.id !== id));
    }, 5000);
  }, []);

  const dismissToast = useCallback((id: string) => {
    setToasts((prev) => prev.filter((t) => t.id !== id));
  }, []);

  const refreshLibrary = useCallback(async () => {
    const seqBeforeFetch = prefsSaveSeqRef.current;
    const bridge = getBridge();
    const [state, sourcesResp] = await Promise.all([
      bridge.getLibraryState(),
      bridge.getWebSources(),
    ]);
    setBooks(state.books);
    setShelves(state.shelves);
    setBookmarks(state.bookmarks);
    setReadingSessions(state.readingSessions);
    setWebSources(sourcesResp.customSources);
    setPresets(sourcesResp.presets);
    if (prefsSaveSeqRef.current === seqBeforeFetch) {
      localPrefsRef.current = state.localPrefs;
      setLocalPrefs(state.localPrefs);
    }
    setSyncStatus(state.syncStatus);
    syncConfiguredRef.current = state.syncStatus.isConfigured;
  }, []);

  const syncNow = useCallback(
    async (silent = false) => {
      if (!syncConfiguredRef.current || isSyncingRef.current) {
        return;
      }
      if (typeof navigator !== 'undefined' && navigator.onLine === false) {
        if (!silent) {
          pushToast('Hors ligne — la synchronisation reprendra dès le retour de la connexion.', 'info');
        }
        return;
      }
      isSyncingRef.current = true;
      setSyncStatus((prev) => ({ ...prev, isSyncing: true }));
      try {
        await getBridge().syncNow();
        await refreshLibrary();
        if (!silent) {
          pushToast('Bibliothèque synchronisée.', 'success');
        }
      } catch (err) {
        const msg = extractErrorMessage(err);
        setSyncStatus((prev) => ({ ...prev, isSyncing: false, lastError: msg }));
        if (!silent) {
          pushToast(msg, 'error');
        }
      } finally {
        isSyncingRef.current = false;
      }
    },
    [pushToast, refreshLibrary]
  );

  const scheduleAutoSync = useCallback(() => {
    if (!syncConfiguredRef.current) {
      return;
    }
    if (syncDebounceRef.current !== null) {
      window.clearTimeout(syncDebounceRef.current);
    }
    syncDebounceRef.current = window.setTimeout(() => {
      syncDebounceRef.current = null;
      void syncNow(true);
    }, 1500);
  }, [syncNow]);

  // Apply Liquid Glass tokens to document root
  useEffect(() => {
    const mq =
      typeof window !== 'undefined' && typeof window.matchMedia === 'function'
        ? window.matchMedia('(prefers-reduced-transparency: reduce)')
        : null;
    systemReduceTransparencyRef.current = mq?.matches ?? false;
    applyThemeToDocument(localPrefs, systemReduceTransparencyRef.current);

    if (!mq) {
      return;
    }
    const listener = (ev: MediaQueryListEvent) => {
      systemReduceTransparencyRef.current = ev.matches;
      applyThemeToDocument(localPrefs, ev.matches);
    };
    mq.addEventListener('change', listener);
    return () => mq.removeEventListener('change', listener);
  }, [localPrefs]);

  // Initial load & launch auto-sync
  useEffect(() => {
    let active = true;
    (async () => {
      try {
        await refreshLibrary();
        if (active && syncConfiguredRef.current) {
          void syncNow(true);
        }
      } catch (err) {
        if (active) {
          pushToast(extractErrorMessage(err), 'error');
        }
      } finally {
        if (active) {
          setIsLoading(false);
        }
      }
    })();
    return () => {
      active = false;
    };
  }, [pushToast, refreshLibrary, syncNow]);

  // Foreground resume & online recovery auto-sync
  useEffect(() => {
    const onResume = () => {
      if (document.visibilityState === 'visible' && syncConfiguredRef.current) {
        void syncNow(true);
      }
    };
    const onFocus = () => {
      if (syncConfiguredRef.current) {
        void syncNow(true);
      }
    };
    window.addEventListener('focus', onFocus);
    window.addEventListener('online', onFocus);
    document.addEventListener('visibilitychange', onResume);
    return () => {
      window.removeEventListener('focus', onFocus);
      window.removeEventListener('online', onFocus);
      document.removeEventListener('visibilitychange', onResume);
    };
  }, [syncNow]);

  // Periodic sync every 90s while a reader is open
  useEffect(() => {
    if (!activeReaderBookId) {
      return;
    }
    const timer = window.setInterval(() => {
      if (syncConfiguredRef.current) {
        void syncNow(true);
      }
    }, 90_000);
    return () => window.clearInterval(timer);
  }, [activeReaderBookId, syncNow]);

  const handleImportResult = useCallback(
    async (result: ImportBookResult, suggestedTitle?: string) => {
      if (result.outcome === 'duplicateDetected') {
        setPendingDuplicate({
          existingBook: result.existingBook,
          sha256: result.sha256,
          suggestedTitle,
        });
        return;
      }
      await refreshLibrary();
      pushToast(`« ${result.book.title} » ajouté à la bibliothèque.`, 'success');
      scheduleAutoSync();
    },
    [pushToast, refreshLibrary, scheduleAutoSync]
  );

  // Sandboxed source browser download event listener
  useEffect(() => {
    let unlisten: (() => void) | null = null;
    void listenSourceDownloadRequested(async (payload) => {
      pushToast('Téléchargement du livre depuis la source…', 'info');
      try {
        const res = await getBridge().downloadFromHttpsUrl({
          url: payload.url,
          allowedHosts: payload.allowedHosts,
        });
        await handleImportResult(res);
        setActiveSection('bibliotheque');
      } catch (err) {
        pushToast(extractErrorMessage(err), 'error');
      }
    }).then((fn) => {
      unlisten = fn;
    });
    return () => {
      if (unlisten) {
        unlisten();
      }
    };
  }, [handleImportResult, pushToast]);

  const ensureThumbnail = useCallback(async (bookId: string) => {
    if (requestedThumbnailsRef.current.has(bookId)) {
      return;
    }
    requestedThumbnailsRef.current.add(bookId);
    try {
      const uri = await getBridge().getBookThumbnail({ bookId });
      setThumbnails((prev) => ({ ...prev, [bookId]: uri }));
    } catch {
      setThumbnails((prev) => ({ ...prev, [bookId]: null }));
    }
  }, []);

  const openBook = useCallback(
    async (book: BookView) => {
      if (!book.hasLocalFile || book.isEvicted) {
        if (typeof navigator !== 'undefined' && navigator.onLine === false) {
          pushToast(OFFLINE_EVICTED_MESSAGE, 'error');
          return;
        }
        setDownloadingBookIds((prev) => ({ ...prev, [book.id]: true }));
        try {
          await getBridge().downloadEvictedBook({ bookId: book.id });
          await refreshLibrary();
          pushToast(`« ${book.title} » téléchargé sur cet appareil.`, 'success');
        } catch (err) {
          const raw = extractErrorMessage(err);
          const friendly = raw.toLowerCase().includes('internet') || raw.toLowerCase().includes('connexion')
            ? OFFLINE_EVICTED_MESSAGE
            : raw;
          pushToast(friendly, 'error');
          return;
        } finally {
          setDownloadingBookIds((prev) => {
            const next = { ...prev };
            delete next[book.id];
            return next;
          });
        }
      }
      setActiveReaderBookId(book.id);
    },
    [pushToast, refreshLibrary]
  );

  const closeReader = useCallback(() => {
    setActiveReaderBookId(null);
    if (syncConfiguredRef.current) {
      void syncNow(true);
    }
  }, [syncNow]);

  const importFiles = useCallback(
    async (files: FileList | File[]) => {
      const list = Array.from(files);
      for (const file of list) {
        const lower = file.name.toLowerCase();
        if (!lower.endsWith('.pdf') && !lower.endsWith('.epub')) {
          pushToast(`Format non pris en charge : ${file.name} (PDF ou EPUB requis).`, 'error');
          continue;
        }
        try {
          const buf = await file.arrayBuffer();
          const bytes = Array.from(new Uint8Array(buf));
          const suggestedTitle = file.name.replace(/\.(pdf|epub)$/i, '');
          const res = await getBridge().importBookBytes({
            bytes,
            filename: file.name,
            suggestedTitle,
          });
          await handleImportResult(res, suggestedTitle);
        } catch (err) {
          pushToast(extractErrorMessage(err), 'error');
        }
      }
    },
    [handleImportResult, pushToast]
  );

  const confirmDuplicate = useCallback(async () => {
    if (!pendingDuplicate) {
      return;
    }
    try {
      const book = await getBridge().confirmDuplicateImport({
        sha256: pendingDuplicate.sha256,
        suggestedTitle: pendingDuplicate.suggestedTitle,
      });
      setPendingDuplicate(null);
      await refreshLibrary();
      pushToast(`Copie de « ${book.title} » importée.`, 'success');
      scheduleAutoSync();
    } catch (err) {
      pushToast(extractErrorMessage(err), 'error');
    }
  }, [pendingDuplicate, pushToast, refreshLibrary, scheduleAutoSync]);

  const cancelDuplicate = useCallback(() => {
    setPendingDuplicate(null);
  }, []);

  const updateBookMetadata = useCallback(
    async (args: { bookId: string; title: string; author?: string | null; pageCount?: number | null }) => {
      await getBridge().updateBookMetadata(args);
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const updateBookLocalOverrides = useCallback(
    async (args: {
      bookId: string;
      preferredTheme?: ReadingTheme | null;
      autoCropMargins?: boolean | null;
      prefersReflowMode?: boolean | null;
    }) => {
      await getBridge().updateBookLocalOverrides(args);
      await refreshLibrary();
    },
    [refreshLibrary]
  );

  const updateBooksLocalOverridesBatch = useCallback(
    async (
      entries: {
        bookId: string;
        preferredTheme?: ReadingTheme | null;
        autoCropMargins?: boolean | null;
        prefersReflowMode?: boolean | null;
      }[]
    ) => {
      if (entries.length === 0) {
        return;
      }
      const bridge = getBridge();
      for (const entry of entries) {
        await bridge.updateBookLocalOverrides(entry);
      }
      await refreshLibrary();
    },
    [refreshLibrary]
  );

  const saveReadingProgress = useCallback(
    async (args: {
      bookId: string;
      currentPageIndex: number;
      currentChapterIndex: number;
      chapterProgressFraction: number;
      status?: ReadingStatus | null;
    }) => {
      await getBridge().saveReadingProgress(args);
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const setBookStatus = useCallback(
    async (bookId: string, status: ReadingStatus) => {
      await getBridge().setBookStatus({ bookId, status });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const toggleFavorite = useCallback(
    async (bookId: string) => {
      await getBridge().toggleFavorite({ bookId });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const setBookShelves = useCallback(
    async (bookId: string, shelfIds: string[]) => {
      await getBridge().setBookShelves({ bookId, shelfIds });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const createShelf = useCallback(
    async (name: string) => {
      await getBridge().createShelf({ name });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const renameShelf = useCallback(
    async (shelfId: string, name: string) => {
      await getBridge().renameShelf({ shelfId, name });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const deleteShelf = useCallback(
    async (shelfId: string) => {
      await getBridge().deleteShelf({ shelfId });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const toggleBookmark = useCallback(
    async (args: {
      bookId: string;
      pageIndex: number;
      excerpt?: string | null;
      chapterProgressFraction?: number | null;
      chapterTitle?: string | null;
    }) => {
      const res = await getBridge().toggleBookmark(args);
      await refreshLibrary();
      scheduleAutoSync();
      return res.added !== null;
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const deleteBookmark = useCallback(
    async (bookmarkId: string) => {
      await getBridge().deleteBookmark({ bookmarkId });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const recordReadingSession = useCallback(
    async (args: {
      bookId: string;
      startedAt: string;
      endedAt: string;
      activeDurationSeconds: number;
    }) => {
      await getBridge().recordReadingSession(args);
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const evictBookFile = useCallback(
    async (bookId: string) => {
      await getBridge().evictBookFile({ bookId });
      await refreshLibrary();
      pushToast("Espace libéré sur cet appareil. Le livre reste disponible dans le cloud.", 'success');
    },
    [pushToast, refreshLibrary]
  );

  const deleteBookEverywhere = useCallback(
    async (bookId: string) => {
      await getBridge().deleteBookEverywhere({ bookId });
      if (activeReaderBookId === bookId) {
        setActiveReaderBookId(null);
      }
      await refreshLibrary();
      pushToast('Livre supprimé partout (vos statistiques de lecture sont préservées).', 'success');
    },
    [activeReaderBookId, pushToast, refreshLibrary]
  );

  const deleteBookLocalOnly = useCallback(
    async (bookId: string) => {
      await getBridge().deleteBookLocalOnly({ bookId });
      if (activeReaderBookId === bookId) {
        setActiveReaderBookId(null);
      }
      await refreshLibrary();
      pushToast('Livre supprimé de cet appareil.', 'success');
    },
    [activeReaderBookId, pushToast, refreshLibrary]
  );

  const updateLocalPrefs = useCallback(
    async (updater: (prev: LocalPreferences) => LocalPreferences) => {
      const nextPrefs = updater(localPrefsRef.current);
      localPrefsRef.current = nextPrefs;
      setLocalPrefs(nextPrefs);
      const seq = ++prefsSaveSeqRef.current;
      const saved = await getBridge().saveLocalPrefs({ prefs: nextPrefs });
      if (seq === prefsSaveSeqRef.current) {
        localPrefsRef.current = saved;
        setLocalPrefs(saved);
      }
    },
    []
  );

  const addWebSource = useCallback(
    async (args: { name: string; baseUrlString: string; allowedHosts: string[] }) => {
      await getBridge().addWebSource(args);
      await refreshLibrary();
      pushToast(`Source « ${args.name.trim()} » ajoutée.`, 'success');
      scheduleAutoSync();
    },
    [pushToast, refreshLibrary, scheduleAutoSync]
  );

  const deleteWebSource = useCallback(
    async (sourceId: string) => {
      await getBridge().deleteWebSource({ sourceId });
      await refreshLibrary();
      scheduleAutoSync();
    },
    [refreshLibrary, scheduleAutoSync]
  );

  const downloadFromHttpsUrl = useCallback(
    async (args: { url: string; allowedHosts?: string[]; suggestedTitle?: string }) => {
      const res = await getBridge().downloadFromHttpsUrl(args);
      await handleImportResult(res, args.suggestedTitle);
    },
    [handleImportResult]
  );

  const openSandboxedSourceBrowser = useCallback(
    async (sourceId: string, url?: string) => {
      try {
        await getBridge().openSandboxedSourceBrowser({ sourceId, url });
      } catch (err) {
        pushToast(extractErrorMessage(err), 'error');
      }
    },
    [pushToast]
  );

  const setupSync = useCallback(
    async (args: {
      serverUrl: string;
      accessToken: string;
      syncSecretKey: string;
      deviceName?: string;
    }) => {
      await getBridge().setupSync(args);
      await refreshLibrary();
      pushToast('Synchronisation chiffrée configurée et activée.', 'success');
    },
    [pushToast, refreshLibrary]
  );

  const pairFromUri = useCallback(
    async (uri: string, deviceName?: string) => {
      await getBridge().pairFromUri({ uri, deviceName });
      await refreshLibrary();
      pushToast('Appareil jumelé et bibliothèque synchronisée.', 'success');
    },
    [pushToast, refreshLibrary]
  );

  const disconnectSync = useCallback(async () => {
    await getBridge().disconnectSync();
    await refreshLibrary();
    pushToast('Synchronisation déconnectée. Vos livres locaux restent intacts.', 'info');
  }, [pushToast, refreshLibrary]);

  const resetRemoteVault = useCallback(
    async (newSyncSecretKey?: string) => {
      await getBridge().resetRemoteVault({ newSyncSecretKey });
      await refreshLibrary();
      pushToast('Coffre distant réinitialisé et resynchronisé.', 'success');
    },
    [pushToast, refreshLibrary]
  );

  const revertRemoteJump = useCallback(
    async (bookId: string): Promise<Book | null> => {
      try {
        const updated = await getBridge().revertRemoteJump({ bookId });
        await refreshLibrary();
        pushToast('Position précédente restaurée.', 'info');
        return updated;
      } catch (err) {
        pushToast(extractErrorMessage(err), 'error');
        return null;
      }
    },
    [pushToast, refreshLibrary]
  );

  const resolveReadingConflict = useCallback(
    async (bookId: string, choice: 'local' | 'remote'): Promise<Book | null> => {
      try {
        const updated = await getBridge().resolveReadingConflict({ bookId, choice });
        await refreshLibrary();
        pushToast('Conflit de progression résolu.', 'success');
        return updated;
      } catch (err) {
        pushToast(extractErrorMessage(err), 'error');
        return null;
      }
    },
    [pushToast, refreshLibrary]
  );

  const activeReaderBook =
    activeReaderBookId != null
      ? books.find((b) => b.id === activeReaderBookId) ?? null
      : null;

  return (
    <LiseuseContext.Provider
      value={{
        isLoading,
        activeSection,
        setActiveSection,
        books,
        shelves,
        bookmarks,
        readingSessions,
        webSources,
        presets,
        localPrefs,
        syncStatus,
        thumbnails,
        downloadingBookIds,
        activeReaderBookId,
        activeReaderBook,
        pendingDuplicate,
        toasts,
        dismissToast,
        pushToast,
        refreshLibrary,
        ensureThumbnail,
        openBook,
        closeReader,
        importFiles,
        handleImportResult,
        confirmDuplicate,
        cancelDuplicate,
        updateBookMetadata,
        updateBookLocalOverrides,
        updateBooksLocalOverridesBatch,
        saveReadingProgress,
        setBookStatus,
        toggleFavorite,
        setBookShelves,
        createShelf,
        renameShelf,
        deleteShelf,
        toggleBookmark,
        deleteBookmark,
        recordReadingSession,
        evictBookFile,
        deleteBookEverywhere,
        deleteBookLocalOnly,
        updateLocalPrefs,
        addWebSource,
        deleteWebSource,
        downloadFromHttpsUrl,
        openSandboxedSourceBrowser,
        syncNow,
        setupSync,
        pairFromUri,
        disconnectSync,
        resetRemoteVault,
        revertRemoteJump,
        resolveReadingConflict,
      }}
    >
      {children}
    </LiseuseContext.Provider>
  );
};

export function useLiseuseStore(): LiseuseContextValue {
  const ctx = useContext(LiseuseContext);
  if (!ctx) {
    throw new Error('useLiseuseStore must be used within LiseuseProvider');
  }
  return ctx;
}
