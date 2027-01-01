import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  ArrowRight,
  Bookmark as BookmarkIcon,
  Columns2,
  List,
  Redo2,
  Search,
  SlidersHorizontal,
  Undo2,
  X,
} from 'lucide-react';
import { getBridge } from '../lib/bridge';
import {
  estimateEPUBReadingETA,
  formatFooterLabel,
  nextReaderFooterMode,
  wordCountInPlainText,
  type ReaderFooterDisplayMode,
} from '../lib/eta';
import { computeBookProgressPercent } from '../lib/libraryHelpers';
import { ActiveReadingSessionTracker } from '../lib/sessionTracker';
import { EDITORIAL_THEMES } from '../lib/theme';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type {
  Book,
  BookView,
  EpubOutlineItem,
  EpubSearchMatch,
  ParsedEpubPackage,
  ReaderFontFamily,
  ReaderLineSpacing,
  ReadingTheme,
  SanitizedEpubChapter,
} from '../lib/types';
import { ReaderSyncOverlays } from './ReaderSyncOverlays';

interface EPUBReaderViewProps {
  book: BookView;
  onClose: () => void;
}

function fontFamilyCss(family: ReaderFontFamily): string {
  switch (family) {
    case 'serif':
      return 'var(--font-serif)';
    case 'sansSerif':
      return 'var(--font-sans-reader)';
    case 'dyslexic':
      return 'var(--font-dyslexic)';
  }
}

function lineHeightValue(spacing: ReaderLineSpacing): number {
  switch (spacing) {
    case 'compact':
      return 1.38;
    case 'normal':
      return 1.66;
    case 'relaxed':
      return 1.96;
  }
}

function highlightQueryInHtml(html: string, query: string): string {
  const trimmed = query.trim();
  if (!trimmed || trimmed.length < 2) {
    return html;
  }
  const escaped = trimmed.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const regex = new RegExp(`(${escaped})`, 'gi');
  // Highlight only text outside HTML tags
  return html.replace(/(<[^>]+>)|([^<]+)/g, (match, tag: string | undefined, text: string | undefined) => {
    if (tag) {
      return tag;
    }
    if (!text) {
      return match;
    }
    return text.replace(regex, '<mark>$1</mark>');
  });
}

function flattenOutline(items: EpubOutlineItem[]): EpubOutlineItem[] {
  const out: EpubOutlineItem[] = [];
  const walk = (list: EpubOutlineItem[]) => {
    for (const item of list) {
      out.push(item);
      if (item.children.length > 0) {
        walk(item.children);
      }
    }
  };
  walk(items);
  return out;
}

export const EPUBReaderView: React.FC<EPUBReaderViewProps> = ({ book, onClose }) => {
  const {
    bookmarks,
    readingSessions,
    localPrefs,
    updateLocalPrefs,
    updateBookLocalOverrides,
    saveReadingProgress,
    toggleBookmark,
    deleteBookmark,
    recordReadingSession,
    pushToast,
  } = useLiseuseStore();

  const [epubPkg, setEpubPkg] = useState<ParsedEpubPackage | null>(null);
  const [chapter, setChapter] = useState<SanitizedEpubChapter | null>(null);
  const [chapterIndex, setChapterIndex] = useState(Math.max(0, book.currentChapterIndex));
  const [chapterFraction, setChapterFraction] = useState(book.chapterProgressFraction);
  const [chapterWordCounts, setChapterWordCounts] = useState<number[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [hudVisible, setHudVisible] = useState(true);
  const [footerMode, setFooterMode] = useState<ReaderFooterDisplayMode>('chapterTimeRemaining');

  // Panels
  const [activeDrawer, setActiveDrawer] = useState<'none' | 'toc' | 'bookmarks' | 'search' | 'display'>('none');
  const [searchQuery, setSearchQuery] = useState('');
  const [activeHighlight, setActiveHighlight] = useState('');
  const [searchMatches, setSearchMatches] = useState<EpubSearchMatch[]>([]);
  const [searching, setSearching] = useState(false);

  // Jump history
  const [historyBack, setHistoryBack] = useState<number[]>([]);
  const [historyForward, setHistoryForward] = useState<number[]>([]);

  const viewportRef = useRef<HTMLDivElement | null>(null);
  const searchInputRef = useRef<HTMLInputElement | null>(null);
  const trackerRef = useRef<ActiveReadingSessionTracker | null>(null);
  const scrollSaveTimerRef = useRef<number | null>(null);

  const prefs = localPrefs.readerPreferences;
  const effectiveTheme: ReadingTheme = book.preferredTheme ?? prefs.theme;
  const themeTokens = EDITORIAL_THEMES[effectiveTheme];

  const totalChapters = Math.max(1, epubPkg?.chapters.length ?? book.pageCount);

  const bookBookmarks = useMemo(
    () =>
      bookmarks
        .filter((bm) => bm.bookID === book.id)
        .sort((a, b) => a.pageIndex - b.pageIndex),
    [bookmarks, book.id]
  );

  const isCurrentChapterBookmarked = useMemo(
    () => bookBookmarks.some((bm) => bm.pageIndex === chapterIndex),
    [bookBookmarks, chapterIndex]
  );

  // Active reading session tracker
  useEffect(() => {
    const tracker = new ActiveReadingSessionTracker(book.id);
    trackerRef.current = tracker;

    const flushSession = () => {
      const completed = tracker.flush();
      if (completed) {
        void recordReadingSession(completed);
      }
    };

    const onVisibility = () => {
      if (document.visibilityState === 'hidden') {
        tracker.pause();
        flushSession();
      } else {
        tracker.resume();
      }
    };

    const onActivity = () => tracker.recordActivity();
    const tickTimer = window.setInterval(() => tracker.tick(), 15_000);

    document.addEventListener('visibilitychange', onVisibility);
    window.addEventListener('mousemove', onActivity, { passive: true });
    window.addEventListener('keydown', onActivity);
    window.addEventListener('wheel', onActivity, { passive: true });

    return () => {
      window.clearInterval(tickTimer);
      document.removeEventListener('visibilitychange', onVisibility);
      window.removeEventListener('mousemove', onActivity);
      window.removeEventListener('keydown', onActivity);
      window.removeEventListener('wheel', onActivity);
      if (scrollSaveTimerRef.current !== null) {
        window.clearTimeout(scrollSaveTimerRef.current);
      }
      flushSession();
    };
  }, [book.id, recordReadingSession]);

  // Parse EPUB package on open
  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setLoadError(null);

    (async () => {
      try {
        const pkg = await getBridge().parseEpubBook({ bookId: book.id });
        if (cancelled) return;
        setEpubPkg(pkg);
        const maxIdx = Math.max(0, pkg.chapters.length - 1);
        setChapterIndex((prev) => Math.max(0, Math.min(prev, maxIdx)));
        setChapterWordCounts(new Array(pkg.chapters.length).fill(1200));
      } catch (err) {
        if (!cancelled) {
          setLoadError(err instanceof Error ? err.message : String(err));
        }
      } finally {
        if (!cancelled) {
          setLoading(false);
        }
      }
    })();

    return () => {
      cancelled = true;
    };
  }, [book.id]);

  // Load sanitized chapter HTML
  useEffect(() => {
    if (!epubPkg) {
      return;
    }
    let cancelled = false;
    (async () => {
      try {
        const loaded = await getBridge().getEpubChapter({
          bookId: book.id,
          chapterIndex,
        });
        if (cancelled) return;
        setChapter(loaded);
        const wc = Math.max(1, wordCountInPlainText(loaded.plainText));
        setChapterWordCounts((prev) => {
          const next = [...prev];
          next[chapterIndex] = wc;
          return next;
        });
        // Restore approximate scroll position
        window.requestAnimationFrame(() => {
          const vp = viewportRef.current;
          if (!vp) return;
          const scrollable = Math.max(0, vp.scrollHeight - vp.clientHeight);
          vp.scrollTop = Math.round(scrollable * chapterFraction);
        });
      } catch (err) {
        if (!cancelled) {
          setLoadError(err instanceof Error ? err.message : String(err));
        }
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [book.id, chapterIndex, epubPkg]);

  const persistProgress = useCallback(
    (nextChapter: number, nextFraction: number) => {
      const clampedFrac = Math.max(0, Math.min(1, nextFraction));
      const nextStatus =
        nextChapter >= totalChapters - 1 && clampedFrac >= 0.95 ? 'finished' : 'reading';
      void saveReadingProgress({
        bookId: book.id,
        currentPageIndex: nextChapter,
        currentChapterIndex: nextChapter,
        chapterProgressFraction: clampedFrac,
        status: nextStatus,
      });
    },
    [book.id, saveReadingProgress, totalChapters]
  );

  const navigateToChapter = useCallback(
    (targetChapter: number, recordHistory = true, targetFraction = 0) => {
      const clamped = Math.max(0, Math.min(targetChapter, totalChapters - 1));
      trackerRef.current?.recordActivity();
      if (recordHistory && clamped !== chapterIndex) {
        setHistoryBack((prev) => [...prev.slice(-24), chapterIndex]);
        setHistoryForward([]);
      }
      setChapterIndex(clamped);
      setChapterFraction(targetFraction);
      persistProgress(clamped, targetFraction);
    },
    [chapterIndex, persistProgress, totalChapters]
  );

  const handleViewportScroll = () => {
    const vp = viewportRef.current;
    if (!vp) return;
    trackerRef.current?.recordActivity();
    const scrollable = vp.scrollHeight - vp.clientHeight;
    const frac = scrollable > 0 ? Math.min(1, Math.max(0, vp.scrollTop / scrollable)) : 0;
    setChapterFraction(frac);

    if (scrollSaveTimerRef.current !== null) {
      window.clearTimeout(scrollSaveTimerRef.current);
    }
    scrollSaveTimerRef.current = window.setTimeout(() => {
      persistProgress(chapterIndex, frac);
    }, 500);
  };

  const goHistoryBack = () => {
    if (historyBack.length === 0) return;
    const prevCh = historyBack[historyBack.length - 1];
    setHistoryBack((h) => h.slice(0, -1));
    setHistoryForward((f) => [...f, chapterIndex]);
    setChapterIndex(prevCh);
    setChapterFraction(0);
    persistProgress(prevCh, 0);
  };

  const goHistoryForward = () => {
    if (historyForward.length === 0) return;
    const nextCh = historyForward[historyForward.length - 1];
    setHistoryForward((f) => f.slice(0, -1));
    setHistoryBack((b) => [...b, chapterIndex]);
    setChapterIndex(nextCh);
    setChapterFraction(0);
    persistProgress(nextCh, 0);
  };

  // Keyboard shortcuts
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      const isTyping =
        target?.tagName === 'INPUT' || target?.tagName === 'TEXTAREA';

      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'f') {
        e.preventDefault();
        setActiveDrawer('search');
        window.setTimeout(() => searchInputRef.current?.focus(), 40);
        return;
      }
      if (e.key === 'Escape') {
        if (activeDrawer !== 'none') {
          setActiveDrawer('none');
        } else {
          onClose();
        }
        return;
      }
      if (isTyping) {
        return;
      }
      if (e.key === 'ArrowRight') {
        e.preventDefault();
        if (chapterIndex < totalChapters - 1) {
          navigateToChapter(chapterIndex + 1, false, 0);
        }
      } else if (e.key === 'ArrowLeft') {
        e.preventDefault();
        if (chapterIndex > 0) {
          navigateToChapter(chapterIndex - 1, false, 0);
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [activeDrawer, chapterIndex, navigateToChapter, onClose, totalChapters]);

  const handleToggleBookmark = async () => {
    const added = await toggleBookmark({
      bookId: book.id,
      pageIndex: chapterIndex,
      excerpt: chapter?.plainText.slice(0, 120) ?? null,
      chapterProgressFraction: chapterFraction,
      chapterTitle: chapter?.title ?? `Chapitre ${chapterIndex + 1}`,
    });
    pushToast(added ? 'Signet ajouté.' : 'Signet retiré.', 'info');
  };

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!searchQuery.trim()) {
      setSearchMatches([]);
      setActiveHighlight('');
      return;
    }
    setSearching(true);
    try {
      const results = await getBridge().searchEpubBook({
        bookId: book.id,
        query: searchQuery.trim(),
      });
      setSearchMatches(results);
      setActiveHighlight(searchQuery.trim());
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setSearching(false);
    }
  };

  const handleBookPositionApplied = (updated: Book) => {
    setChapterIndex(Math.max(0, Math.min(updated.currentChapterIndex, totalChapters - 1)));
    setChapterFraction(updated.chapterProgressFraction);
  };

  const eta = useMemo(
    () =>
      estimateEPUBReadingETA({
        chapterWordCounts,
        currentChapterIndex: chapterIndex,
        chapterProgressFraction: chapterFraction,
        recentSessions: readingSessions,
        book,
      }),
    [book, chapterFraction, chapterIndex, chapterWordCounts, readingSessions]
  );

  const progressPercent = computeBookProgressPercent({
    ...book,
    pageCount: totalChapters,
    currentChapterIndex: chapterIndex,
    chapterProgressFraction: chapterFraction,
  });
  const footerLabel = formatFooterLabel(footerMode, eta, progressPercent);

  const flatOutline = useMemo(
    () => (epubPkg ? flattenOutline(epubPkg.outline) : []),
    [epubPkg]
  );

  const renderedHtml = useMemo(() => {
    if (!chapter) return '';
    return activeHighlight ? highlightQueryInHtml(chapter.html, activeHighlight) : chapter.html;
  }, [activeHighlight, chapter]);

  return (
    <div
      className="reader-shell"
      data-testid="epub-reader-view"
      style={{
        backgroundColor: themeTokens.backgroundHex,
        color: themeTokens.foregroundHex,
      }}
    >
      {/* Top Floating HUD */}
      {hudVisible && (
        <header className="reader-hud-top reader-glass-surface">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
            <button
              type="button"
              className="btn"
              onClick={onClose}
              aria-label="Fermer le lecteur"
            >
              <ArrowLeft size={16} />
              Bibliothèque
            </button>
            <div style={{ minWidth: 0 }}>
              <div
                style={{
                  fontWeight: 700,
                  fontSize: 14.5,
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                }}
              >
                {book.title}
              </div>
              <div style={{ fontSize: 12, opacity: 0.72 }}>
                {chapter?.title ?? `Chapitre ${chapterIndex + 1} sur ${totalChapters}`}
              </div>
            </div>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
            <button
              type="button"
              className="btn btn-icon"
              disabled={historyBack.length === 0}
              aria-label="Revenir dans l'historique"
              onClick={goHistoryBack}
            >
              <Undo2 size={15} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              disabled={historyForward.length === 0}
              aria-label="Avancer dans l'historique"
              onClick={goHistoryForward}
            >
              <Redo2 size={15} />
            </button>
            <button
              type="button"
              className={`btn btn-icon${prefs.twoColumnEpub ? ' btn-primary' : ''}`}
              aria-pressed={prefs.twoColumnEpub}
              aria-label="Affichage 2 colonnes"
              title="2 colonnes"
              onClick={() =>
                void updateLocalPrefs((prev) => ({
                  ...prev,
                  readerPreferences: {
                    ...prev.readerPreferences,
                    twoColumnEpub: !prev.readerPreferences.twoColumnEpub,
                  },
                }))
              }
            >
              <Columns2 size={15} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Réglages typographiques"
              title="Apparence du texte"
              onClick={() => setActiveDrawer((d) => (d === 'display' ? 'none' : 'display'))}
            >
              <SlidersHorizontal size={15} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Table des matières"
              title="Sommaire"
              onClick={() => setActiveDrawer((d) => (d === 'toc' ? 'none' : 'toc'))}
            >
              <List size={15} />
            </button>
            <button
              type="button"
              className={`btn btn-icon${isCurrentChapterBookmarked ? ' btn-primary' : ''}`}
              aria-label="Basculer le signet"
              title="Signet"
              onClick={() => void handleToggleBookmark()}
            >
              <BookmarkIcon size={15} fill={isCurrentChapterBookmarked ? 'currentColor' : 'none'} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Rechercher dans le livre"
              title="Rechercher (Ctrl+F)"
              onClick={() => {
                setActiveDrawer((d) => (d === 'search' ? 'none' : 'search'));
                window.setTimeout(() => searchInputRef.current?.focus(), 40);
              }}
            >
              <Search size={15} />
            </button>
          </div>
        </header>
      )}

      {/* Sync Overlays: "Revenir" toast + Conflict Choice Banner */}
      <ReaderSyncOverlays book={book} onBookPositionApplied={handleBookPositionApplied} />

      {/* Main Sanitized EPUB Viewport */}
      <div
        ref={viewportRef}
        className="reader-viewport"
        onScroll={handleViewportScroll}
        onDoubleClick={() => setHudVisible((v) => !v)}
      >
        {loading ? (
          <div style={{ margin: 'auto', fontSize: 15, opacity: 0.75 }}>
            Chargement du chapitre…
          </div>
        ) : loadError ? (
          <div className="glass-card" style={{ margin: 'auto', padding: 24, maxWidth: 460, textAlign: 'center' }}>
            <h2 style={{ margin: '0 0 8px', fontSize: 18 }}>Impossible d’ouvrir l’EPUB</h2>
            <p style={{ margin: 0, fontSize: 13.5, opacity: 0.8 }}>{loadError}</p>
          </div>
        ) : (
          <article
            className={`epub-content-article${prefs.twoColumnEpub ? ' two-columns' : ''}`}
            style={{
              fontFamily: fontFamilyCss(prefs.fontFamily),
              fontSize: `${Math.round(prefs.fontSizePoints)}px`,
              lineHeight: lineHeightValue(prefs.lineSpacing),
            }}
            dangerouslySetInnerHTML={{ __html: renderedHtml }}
          />
        )}
      </div>

      {/* Bottom Floating HUD */}
      {hudVisible && (
        <footer className="reader-hud-bottom reader-glass-surface">
          <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
            <button
              type="button"
              className="btn btn-icon"
              disabled={chapterIndex <= 0}
              aria-label="Chapitre précédent"
              onClick={() => navigateToChapter(chapterIndex - 1, false, 0)}
            >
              <ArrowLeft size={16} />
            </button>

            <input
              type="range"
              min={0}
              max={Math.max(0, totalChapters - 1)}
              value={chapterIndex}
              style={{ flex: 1 }}
              aria-label="Aller au chapitre"
              onChange={(e) => navigateToChapter(Number(e.target.value), false, 0)}
            />

            <button
              type="button"
              className="btn btn-icon"
              disabled={chapterIndex >= totalChapters - 1}
              aria-label="Chapitre suivant"
              onClick={() => navigateToChapter(chapterIndex + 1, false, 0)}
            >
              <ArrowRight size={16} />
            </button>
          </div>
        </footer>
      )}

      {/* Tappable / Hideable Reading ETA Footer */}
      <button
        type="button"
        className="reader-footer-btn"
        onClick={() => setFooterMode((m) => nextReaderFooterMode(m))}
        title="Cliquer pour changer l’indicateur de lecture"
      >
        {footerLabel ?? 'Afficher le temps restant'}
      </button>

      {/* Side Drawers */}
      {activeDrawer !== 'none' && (
        <div
          className="drawer-scrim"
          role="dialog"
          aria-modal="true"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setActiveDrawer('none');
            }
          }}
        >
          <div className="glass-sheet drawer-panel" style={{ color: 'var(--text-primary)' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 14 }}>
              <h3 style={{ margin: 0, fontSize: 18 }}>
                {activeDrawer === 'toc'
                  ? 'Sommaire'
                  : activeDrawer === 'bookmarks'
                    ? 'Signets'
                    : activeDrawer === 'display'
                      ? 'Apparence du texte'
                      : 'Rechercher'}
              </h3>
              <button
                type="button"
                className="btn btn-ghost btn-icon"
                aria-label="Fermer"
                onClick={() => setActiveDrawer('none')}
              >
                <X size={18} />
              </button>
            </div>

            {activeDrawer === 'display' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
                <div>
                  <div className="section-kicker" style={{ marginBottom: 8 }}>Thème éditorial</div>
                  <div className="segmented-control">
                    {(['papier', 'sepia', 'nuit'] as ReadingTheme[]).map((t) => (
                      <button
                        key={t}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={effectiveTheme === t}
                        onClick={() => {
                          void updateBookLocalOverrides({ bookId: book.id, preferredTheme: t });
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, theme: t },
                          }));
                        }}
                      >
                        {EDITORIAL_THEMES[t].displayName}
                      </button>
                    ))}
                  </div>
                </div>

                <div>
                  <div className="section-kicker" style={{ marginBottom: 8 }}>Police</div>
                  <div className="segmented-control">
                    {(
                      [
                        ['serif', 'Serif'],
                        ['sansSerif', 'Sans-serif'],
                        ['dyslexic', 'Lisible'],
                      ] as [ReaderFontFamily, string][]
                    ).map(([id, label]) => (
                      <button
                        key={id}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={prefs.fontFamily === id}
                        onClick={() =>
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, fontFamily: id },
                          }))
                        }
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                </div>

                <div>
                  <div className="setting-row" style={{ marginBottom: 6 }}>
                    <span className="section-kicker">Taille</span>
                    <strong>{Math.round(prefs.fontSizePoints)} pt</strong>
                  </div>
                  <input
                    type="range"
                    min={13}
                    max={32}
                    step={1}
                    style={{ width: '100%' }}
                    value={Math.round(prefs.fontSizePoints)}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          fontSizePoints: Number(e.target.value),
                        },
                      }))
                    }
                  />
                </div>

                <div>
                  <div className="section-kicker" style={{ marginBottom: 8 }}>Interligne</div>
                  <div className="segmented-control">
                    {(
                      [
                        ['compact', 'Compact'],
                        ['normal', 'Normal'],
                        ['relaxed', 'Aéré'],
                      ] as [ReaderLineSpacing, string][]
                    ).map(([id, label]) => (
                      <button
                        key={id}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={prefs.lineSpacing === id}
                        onClick={() =>
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, lineSpacing: id },
                          }))
                        }
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                </div>

                <div style={{ paddingTop: 8, borderTop: '1px solid var(--hairline)' }}>
                  <button
                    type="button"
                    className="btn"
                    style={{ width: '100%' }}
                    onClick={() => setActiveDrawer('bookmarks')}
                  >
                    <BookmarkIcon size={15} />
                    Voir les signets ({bookBookmarks.length})
                  </button>
                </div>
              </div>
            )}

            {activeDrawer === 'toc' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                {(flatOutline.length > 0
                  ? flatOutline.map((item) => ({
                      key: item.id,
                      title: item.title,
                      chapterIndex: item.chapterIndex,
                      level: item.level,
                    }))
                  : (epubPkg?.chapters ?? []).map((ch) => ({
                      key: ch.idRef,
                      title: ch.title,
                      chapterIndex: ch.index,
                      level: 0,
                    }))
                ).map((entry) => (
                  <button
                    key={entry.key}
                    type="button"
                    className={`btn btn-ghost${entry.chapterIndex === chapterIndex ? ' is-active' : ''}`}
                    style={{
                      justifyContent: 'flex-start',
                      paddingLeft: 10 + entry.level * 14,
                      width: '100%',
                      fontWeight: entry.chapterIndex === chapterIndex ? 700 : 500,
                      color:
                        entry.chapterIndex === chapterIndex
                          ? 'var(--accent-text)'
                          : 'var(--text-primary)',
                    }}
                    onClick={() => {
                      navigateToChapter(entry.chapterIndex, true, 0);
                      setActiveDrawer('none');
                    }}
                  >
                    {entry.title}
                  </button>
                ))}
              </div>
            )}

            {activeDrawer === 'bookmarks' && (
              bookBookmarks.length === 0 ? (
                <p style={{ color: 'var(--text-secondary)', fontSize: 13.5 }}>
                  Aucun signet enregistré pour ce livre.
                </p>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                  {bookBookmarks.map((bm) => (
                    <div
                      key={bm.id}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        gap: 8,
                        padding: '10px 12px',
                        borderRadius: 12,
                        background: 'var(--glass-subtle-bg)',
                      }}
                    >
                      <button
                        type="button"
                        className="btn btn-ghost"
                        style={{ flex: 1, justifyContent: 'flex-start', padding: 0, textAlign: 'left' }}
                        onClick={() => {
                          navigateToChapter(bm.pageIndex, true, bm.chapterProgressFraction ?? 0);
                          setActiveDrawer('none');
                        }}
                      >
                        <span>
                          <strong>{bm.chapterTitle ?? `Chapitre ${bm.pageIndex + 1}`}</strong>
                          {bm.excerpt ? ` — ${bm.excerpt}` : ''}
                        </span>
                      </button>
                      <button
                        type="button"
                        className="btn btn-ghost btn-icon"
                        aria-label="Supprimer le signet"
                        onClick={() => void deleteBookmark(bm.id)}
                      >
                        <X size={14} />
                      </button>
                    </div>
                  ))}
                </div>
              )
            )}

            {activeDrawer === 'search' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
                <form onSubmit={(e) => void handleSearch(e)} style={{ display: 'flex', gap: 8 }}>
                  <input
                    ref={searchInputRef}
                    className="input"
                    placeholder="Rechercher dans le texte…"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                  />
                  <button type="submit" className="btn btn-primary" disabled={searching}>
                    {searching ? '…' : 'OK'}
                  </button>
                </form>

                {searchMatches.length === 0 && searchQuery.trim() && !searching ? (
                  <p style={{ color: 'var(--text-secondary)', fontSize: 13.5 }}>
                    Aucun passage correspondant.
                  </p>
                ) : (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                    {searchMatches.map((m, idx) => (
                      <button
                        key={`${m.chapterIndex}-${m.matchOffset}-${idx}`}
                        type="button"
                        className="glass-card"
                        style={{
                          padding: '10px 12px',
                          borderRadius: 12,
                          textAlign: 'left',
                          cursor: 'pointer',
                          color: 'inherit',
                        }}
                        onClick={() => {
                          navigateToChapter(m.chapterIndex, true, 0);
                          setActiveDrawer('none');
                        }}
                      >
                        <div style={{ fontSize: 12, fontWeight: 700, color: 'var(--accent-text)' }}>
                          {m.chapterTitle}
                        </div>
                        <div style={{ fontSize: 13, marginTop: 2 }}>…{m.excerpt}…</div>
                      </button>
                    ))}
                  </div>
                )}
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
};
