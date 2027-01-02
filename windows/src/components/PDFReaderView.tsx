import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { PDFDocumentProxy } from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';
import {
  ArrowLeft,
  ArrowRight,
  Bookmark as BookmarkIcon,
  BookMarked,
  Columns2,
  Crop,
  List,
  Search,
  Undo2,
  Redo2,
  X,
  ZoomIn,
  ZoomOut,
} from 'lucide-react';
import { getBridge } from '../lib/bridge';
import {
  estimatePDFReadingETA,
  formatFooterLabel,
  nextReaderFooterMode,
  type ReaderFooterDisplayMode,
} from '../lib/eta';
import { computeBookProgressPercent } from '../lib/libraryHelpers';
import {
  createReaderTapController,
  hasActiveTextSelection,
  isInteractiveReaderTarget,
  isPointerDrag,
  isViewportScrollbarPoint,
  type ReaderTapController,
} from '../lib/readerTapZones';
import { ActiveReadingSessionTracker } from '../lib/sessionTracker';
import { getReaderShellStyle } from '../lib/theme';
import { useDialogFocusTrap } from '../lib/useDialogFocusTrap';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type { Book, BookView } from '../lib/types';
import { ReaderSyncOverlays } from './ReaderSyncOverlays';

interface PdfOutlineEntry {
  title: string;
  pageIndex: number;
  level: number;
}

interface PdfSearchHit {
  pageIndex: number;
  excerpt: string;
}

function renderHighlightedExcerpt(excerpt: string, query: string): React.ReactNode {
  const trimmed = query.trim();
  if (!trimmed) {
    return excerpt;
  }
  const escaped = trimmed.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const parts = excerpt.split(new RegExp(`(${escaped})`, 'gi'));
  if (parts.length <= 1) {
    return excerpt;
  }
  const lower = trimmed.toLowerCase();
  return parts.map((part, idx) =>
    part.toLowerCase() === lower ? (
      <mark key={idx} className="pdf-search-highlight">
        {part}
      </mark>
    ) : (
      <React.Fragment key={idx}>{part}</React.Fragment>
    )
  );
}

function cropCanvasMargins(source: HTMLCanvasElement, target: HTMLCanvasElement): void {
  const ctx = source.getContext('2d', { willReadFrequently: true });
  if (!ctx) {
    target.width = source.width;
    target.height = source.height;
    target.getContext('2d')?.drawImage(source, 0, 0);
    return;
  }
  const { width, height } = source;
  const imgData = ctx.getImageData(0, 0, width, height).data;
  const step = Math.max(1, Math.floor(Math.min(width, height) / 360));
  let minX = width;
  let minY = height;
  let maxX = 0;
  let maxY = 0;
  let foundInk = false;

  for (let y = 0; y < height; y += step) {
    for (let x = 0; x < width; x += step) {
      const idx = (y * width + x) * 4;
      const r = imgData[idx];
      const g = imgData[idx + 1];
      const b = imgData[idx + 2];
      const a = imgData[idx + 3];
      if (a > 20 && (r < 244 || g < 244 || b < 244)) {
        foundInk = true;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }

  if (!foundInk || maxX <= minX || maxY <= minY) {
    target.width = width;
    target.height = height;
    target.getContext('2d')?.drawImage(source, 0, 0);
    return;
  }

  const pad = Math.round(Math.min(width, height) * 0.03);
  const sx = Math.max(0, minX - pad);
  const sy = Math.max(0, minY - pad);
  const sw = Math.min(width - sx, maxX - minX + pad * 2);
  const sh = Math.min(height - sy, maxY - minY + pad * 2);

  target.width = sw;
  target.height = sh;
  target.getContext('2d')?.drawImage(source, sx, sy, sw, sh, 0, 0, sw, sh);
}

interface PDFReaderViewProps {
  book: BookView;
  onClose: () => void;
}

export const PDFReaderView: React.FC<PDFReaderViewProps> = ({ book, onClose }) => {
  const {
    bookmarks,
    readingSessions,
    localPrefs,
    saveReadingProgress,
    updateBookMetadata,
    updateBookLocalOverrides,
    toggleBookmark,
    deleteBookmark,
    recordReadingSession,
    pushToast,
  } = useLiseuseStore();

  const [pdfDoc, setPdfDoc] = useState<PDFDocumentProxy | null>(null);
  const [totalPages, setTotalPages] = useState(Math.max(1, book.pageCount));
  const [currentPageIndex, setCurrentPageIndex] = useState(Math.max(0, book.currentPageIndex));
  const [zoom, setZoom] = useState(1.15);
  const [twoPageSpread, setTwoPageSpread] = useState(
    localPrefs.readerPreferences.twoPageSpreadOnPadLandscape
  );
  const [autoCrop, setAutoCrop] = useState(
    book.autoCropMargins || localPrefs.readerPreferences.autoCropMargins
  );
  const [loadError, setLoadError] = useState<string | null>(null);
  const [isLoadingDoc, setIsLoadingDoc] = useState(true);
  const [hudVisible, setHudVisible] = useState(true);
  const [footerMode, setFooterMode] = useState<ReaderFooterDisplayMode>('bookTimeRemaining');

  // Drawers
  const [activeDrawer, setActiveDrawer] = useState<'none' | 'toc' | 'bookmarks' | 'search'>('none');
  const [outline, setOutline] = useState<PdfOutlineEntry[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [submittedSearchQuery, setSubmittedSearchQuery] = useState('');
  const [searchHits, setSearchHits] = useState<PdfSearchHit[]>([]);
  const [searching, setSearching] = useState(false);

  // Jump history
  const [historyBack, setHistoryBack] = useState<number[]>([]);
  const [historyForward, setHistoryForward] = useState<number[]>([]);

  const viewportRef = useRef<HTMLDivElement | null>(null);
  const tapControllerRef = useRef<ReaderTapController | null>(null);
  if (tapControllerRef.current === null) {
    tapControllerRef.current = createReaderTapController();
  }
  const pointerDownRef = useRef<{ x: number; y: number; hadSelection: boolean } | null>(null);
  const leftCanvasRef = useRef<HTMLCanvasElement | null>(null);
  const rightCanvasRef = useRef<HTMLCanvasElement | null>(null);
  const searchInputRef = useRef<HTMLInputElement | null>(null);
  const drawerPanelRef = useRef<HTMLDivElement | null>(null);
  const trackerRef = useRef<ActiveReadingSessionTracker | null>(null);
  const thumbnailCapturedRef = useRef(book.hasThumbnail);
  const inFlightLocalSavesRef = useRef(0);
  const lastLocalSavedPageRef = useRef<number | null>(null);
  const lastObservedRemoteRevisionRef = useRef<number | null>(
    book.pendingRevert?.appliedRemoteRevision ?? null
  );
  const lastObservedBookPageRef = useRef<number>(book.currentPageIndex);
  const lastBookIdRef = useRef<string>(book.id);

  const effectiveTheme = book.preferredTheme ?? localPrefs.readerPreferences.theme;
  useDialogFocusTrap(drawerPanelRef, activeDrawer !== 'none');
  const isReducedGlass =
    localPrefs.appearance.reducedGlass ||
    (typeof document !== 'undefined' && document.documentElement.dataset.reducedGlass === 'true');
  const readerShellStyle = useMemo(
    () => getReaderShellStyle(effectiveTheme, isReducedGlass) as React.CSSProperties,
    [effectiveTheme, isReducedGlass]
  );

  const clampPdfPage = useCallback(
    (page: number) => {
      if (pdfDoc && pdfDoc.numPages > 0) {
        return Math.max(0, Math.min(page, pdfDoc.numPages - 1));
      }
      if (book.pageCount > 0) {
        return Math.max(0, Math.min(page, book.pageCount - 1));
      }
      return Math.max(0, page);
    },
    [book.pageCount, pdfDoc]
  );

  // Sync incoming remote jumps & external position updates without triggering a save
  useEffect(() => {
    const remoteRev = book.pendingRevert?.appliedRemoteRevision ?? null;
    if (book.id !== lastBookIdRef.current) {
      lastBookIdRef.current = book.id;
      lastObservedRemoteRevisionRef.current = remoteRev;
      lastObservedBookPageRef.current = book.currentPageIndex;
      lastLocalSavedPageRef.current = null;
      setCurrentPageIndex(Math.max(0, book.currentPageIndex));
      return;
    }

    if (remoteRev !== null && remoteRev !== lastObservedRemoteRevisionRef.current) {
      lastObservedRemoteRevisionRef.current = remoteRev;
      lastObservedBookPageRef.current = book.currentPageIndex;
      lastLocalSavedPageRef.current = null;
      setCurrentPageIndex(clampPdfPage(book.currentPageIndex));
      return;
    }
    if (remoteRev === null) {
      lastObservedRemoteRevisionRef.current = null;
    }

    if (book.currentPageIndex !== lastObservedBookPageRef.current) {
      lastObservedBookPageRef.current = book.currentPageIndex;
      if (lastLocalSavedPageRef.current === book.currentPageIndex) {
        lastLocalSavedPageRef.current = null;
        return;
      }
      if (inFlightLocalSavesRef.current === 0) {
        setCurrentPageIndex(clampPdfPage(book.currentPageIndex));
      }
    }
  }, [book.currentPageIndex, book.id, book.pendingRevert?.appliedRemoteRevision, clampPdfPage]);

  const bookBookmarks = useMemo(
    () =>
      bookmarks
        .filter((bm) => bm.bookID === book.id)
        .sort((a, b) => a.pageIndex - b.pageIndex),
    [bookmarks, book.id]
  );

  const isCurrentPageBookmarked = useMemo(
    () => bookBookmarks.some((bm) => bm.pageIndex === currentPageIndex),
    [bookBookmarks, currentPageIndex]
  );

  // Active reading session tracker (120s inactivity auto-pause + visibility flush)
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
      flushSession();
    };
  }, [book.id, recordReadingSession]);

  // Load PDF bytes from encrypted vault
  useEffect(() => {
    let cancelled = false;
    let loadedDoc: PDFDocumentProxy | null = null;
    setIsLoadingDoc(true);
    setLoadError(null);

    (async () => {
      try {
        const pdfjs = await import('pdfjs-dist');
        pdfjs.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;
        const raw = await getBridge().getBookBytes({ bookId: book.id });
        const data = Uint8Array.from(raw);
        const loadingTask = pdfjs.getDocument({ data });
        loadedDoc = await loadingTask.promise;
        if (cancelled) {
          await loadedDoc.destroy();
          return;
        }
        setPdfDoc(loadedDoc);
        if (loadedDoc.numPages > 0) {
          setTotalPages(loadedDoc.numPages);
          setCurrentPageIndex((prev) => Math.max(0, Math.min(prev, loadedDoc!.numPages - 1)));
        }

        if (loadedDoc.numPages > 0 && loadedDoc.numPages !== book.pageCount) {
          void updateBookMetadata({
            bookId: book.id,
            title: book.title,
            author: book.author,
            pageCount: loadedDoc.numPages,
          });
        }

        // Load PDF outline/TOC
        const rawOutline = await loadedDoc.getOutline();
        if (rawOutline && rawOutline.length > 0 && !cancelled) {
          const entries: PdfOutlineEntry[] = [];
          const walk = async (items: typeof rawOutline, level: number) => {
            for (const item of items) {
              let pageIdx = 0;
              try {
                if (typeof item.dest === 'string') {
                  const dest = await loadedDoc!.getDestination(item.dest);
                  if (dest && dest[0]) {
                    pageIdx = await loadedDoc!.getPageIndex(dest[0]);
                  }
                } else if (Array.isArray(item.dest) && item.dest[0]) {
                  pageIdx = await loadedDoc!.getPageIndex(item.dest[0]);
                }
              } catch {
                pageIdx = 0;
              }
              entries.push({ title: item.title, pageIndex: pageIdx, level });
              if (item.items && item.items.length > 0) {
                await walk(item.items, level + 1);
              }
            }
          };
          await walk(rawOutline, 0);
          if (!cancelled) {
            setOutline(entries);
          }
        }
      } catch (err) {
        if (!cancelled) {
          setLoadError(err instanceof Error ? err.message : String(err));
        }
      } finally {
        if (!cancelled) {
          setIsLoadingDoc(false);
        }
      }
    })();

    return () => {
      cancelled = true;
      if (loadedDoc) {
        void loadedDoc.destroy();
      }
    };
  }, [book.id]);

  // Render active page(s) to canvas with optional auto margin cropping and task cancellation
  useEffect(() => {
    if (!pdfDoc) {
      return;
    }
    let cancelled = false;
    const activeTasks: { cancel?: () => void }[] = [];

    const renderSinglePage = async (pageIndex: number, targetCanvas: HTMLCanvasElement | null) => {
      if (!targetCanvas || pageIndex < 0 || pageIndex >= pdfDoc.numPages) {
        return;
      }
      const page = await pdfDoc.getPage(pageIndex + 1);
      if (cancelled) {
        return;
      }
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const viewport = page.getViewport({ scale: zoom * dpr });
      const offscreen = document.createElement('canvas');
      offscreen.width = Math.ceil(viewport.width);
      offscreen.height = Math.ceil(viewport.height);
      const offCtx = offscreen.getContext('2d');
      if (!offCtx) {
        return;
      }
      const renderTask = page.render({ canvas: offscreen, canvasContext: offCtx, viewport });
      activeTasks.push(renderTask);
      try {
        await renderTask.promise;
      } catch {
        return;
      }
      if (cancelled) {
        return;
      }

      if (autoCrop) {
        cropCanvasMargins(offscreen, targetCanvas);
      } else {
        targetCanvas.width = offscreen.width;
        targetCanvas.height = offscreen.height;
        targetCanvas.getContext('2d')?.drawImage(offscreen, 0, 0);
      }
      targetCanvas.style.width = `${Math.round(targetCanvas.width / dpr)}px`;
      targetCanvas.style.height = `${Math.round(targetCanvas.height / dpr)}px`;

      // Capture cover thumbnail once from page 0 if missing
      if (pageIndex === 0 && !thumbnailCapturedRef.current) {
        thumbnailCapturedRef.current = true;
        try {
          const thumbCanvas = document.createElement('canvas');
          const thumbW = 240;
          const thumbH = Math.round((offscreen.height / Math.max(1, offscreen.width)) * thumbW);
          thumbCanvas.width = thumbW;
          thumbCanvas.height = thumbH;
          thumbCanvas.getContext('2d')?.drawImage(offscreen, 0, 0, thumbW, thumbH);
          thumbCanvas.toBlob(async (blob) => {
            if (!blob) return;
            const buf = await blob.arrayBuffer();
            await getBridge().saveBookThumbnail({
              bookId: book.id,
              bytes: Array.from(new Uint8Array(buf)),
            });
          }, 'image/png');
        } catch {
          // Non-fatal
        }
      }
    };

    void (async () => {
      await renderSinglePage(currentPageIndex, leftCanvasRef.current);
      if (twoPageSpread && currentPageIndex + 1 < pdfDoc.numPages) {
        await renderSinglePage(currentPageIndex + 1, rightCanvasRef.current);
      }
    })();

    return () => {
      cancelled = true;
      for (const task of activeTasks) {
        try {
          task.cancel?.();
        } catch {
          // Ignore already completed render tasks
        }
      }
    };
  }, [pdfDoc, currentPageIndex, zoom, twoPageSpread, autoCrop, book.id]);

  // Persist reading progress cleanly
  const persistPage = useCallback(
    (pageIdx: number) => {
      if (book.conflict !== null) {
        return;
      }
      const clamped = Math.max(0, Math.min(pageIdx, Math.max(0, totalPages - 1)));
      const nextStatus =
        clamped >= totalPages - 1 && totalPages > 1 ? 'finished' : 'reading';
      lastLocalSavedPageRef.current = clamped;
      inFlightLocalSavesRef.current += 1;
      void saveReadingProgress({
        bookId: book.id,
        currentPageIndex: clamped,
        currentChapterIndex: 0,
        chapterProgressFraction: 0,
        status: nextStatus,
      }).finally(() => {
        inFlightLocalSavesRef.current = Math.max(0, inFlightLocalSavesRef.current - 1);
      });
    },
    [book.conflict, book.id, saveReadingProgress, totalPages]
  );

  const navigateToPage = useCallback(
    (targetPage: number, recordHistory = true) => {
      const clamped = Math.max(0, Math.min(targetPage, Math.max(0, totalPages - 1)));
      if (clamped === currentPageIndex) {
        return;
      }
      trackerRef.current?.recordActivity();
      if (recordHistory) {
        setHistoryBack((prev) => [...prev.slice(-24), currentPageIndex]);
        setHistoryForward([]);
      }
      setCurrentPageIndex(clamped);
      persistPage(clamped);
    },
    [currentPageIndex, persistPage, totalPages]
  );

  const stepPage = useCallback(
    (direction: -1 | 1) => {
      const step = twoPageSpread ? 2 : 1;
      navigateToPage(currentPageIndex + direction * step, false);
    },
    [currentPageIndex, navigateToPage, twoPageSpread]
  );

  const handleViewportPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    const vp = viewportRef.current;
    if (
      e.button !== 0 ||
      !vp ||
      isInteractiveReaderTarget(e.target) ||
      isViewportScrollbarPoint(vp, e.clientX, e.clientY)
    ) {
      pointerDownRef.current = null;
      return;
    }
    pointerDownRef.current = {
      x: e.clientX,
      y: e.clientY,
      hadSelection: hasActiveTextSelection(),
    };
  };

  const handleViewportClick = (e: React.MouseEvent<HTMLDivElement>) => {
    const start = pointerDownRef.current;
    pointerDownRef.current = null;
    if (!start) return;
    if (isLoadingDoc || loadError !== null) return;
    if (e.button !== 0) return;
    if (isInteractiveReaderTarget(e.target)) return;
    if (isPointerDrag(start, { x: e.clientX, y: e.clientY })) return;
    if (start.hadSelection || hasActiveTextSelection()) return;

    const vp = viewportRef.current;
    if (!vp) return;
    if (isViewportScrollbarPoint(vp, e.clientX, e.clientY)) return;
    const rect = vp.getBoundingClientRect();
    const contentLeft = rect.left + vp.clientLeft;
    const contentWidth = vp.clientWidth > 0 ? vp.clientWidth : rect.width;
    const action = tapControllerRef.current!.resolve(
      { x: e.clientX, y: e.clientY },
      contentLeft,
      contentWidth
    );
    if (action === 'previous') {
      stepPage(-1);
    } else if (action === 'next') {
      stepPage(1);
    } else if (action === 'toggleHUD') {
      setHudVisible((v) => !v);
    }
  };

  const goHistoryBack = useCallback(() => {
    if (historyBack.length === 0) return;
    const prevPage = historyBack[historyBack.length - 1];
    setHistoryBack((h) => h.slice(0, -1));
    setHistoryForward((f) => [...f, currentPageIndex]);
    setCurrentPageIndex(prevPage);
    persistPage(prevPage);
  }, [currentPageIndex, historyBack, persistPage]);

  const goHistoryForward = useCallback(() => {
    if (historyForward.length === 0) return;
    const nextPage = historyForward[historyForward.length - 1];
    setHistoryForward((f) => f.slice(0, -1));
    setHistoryBack((b) => [...b, currentPageIndex]);
    setCurrentPageIndex(nextPage);
    persistPage(nextPage);
  }, [currentPageIndex, historyForward, persistPage]);

  // Keyboard shortcuts: ArrowLeft, ArrowRight, Space, Ctrl+F, Escape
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
      if (e.key === 'ArrowRight' || e.key === ' ') {
        e.preventDefault();
        stepPage(1);
      } else if (e.key === 'ArrowLeft') {
        e.preventDefault();
        stepPage(-1);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [activeDrawer, onClose, stepPage]);

  const handleToggleAutoCrop = () => {
    const next = !autoCrop;
    setAutoCrop(next);
    void updateBookLocalOverrides({ bookId: book.id, autoCropMargins: next });
  };

  const handleToggleBookmark = async () => {
    const added = await toggleBookmark({
      bookId: book.id,
      pageIndex: currentPageIndex,
      excerpt: `Page ${currentPageIndex + 1}`,
    });
    pushToast(added ? 'Signet ajouté.' : 'Signet retiré.', 'info');
  };

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    const trimmedQuery = searchQuery.trim();
    if (!pdfDoc || !trimmedQuery) {
      setSearchHits([]);
      setSubmittedSearchQuery('');
      return;
    }
    setSearching(true);
    setSubmittedSearchQuery(trimmedQuery);
    try {
      const needle = trimmedQuery.toLowerCase();
      const hits: PdfSearchHit[] = [];
      for (let i = 0; i < pdfDoc.numPages; i += 1) {
        const page = await pdfDoc.getPage(i + 1);
        const content = await page.getTextContent();
        const text = content.items
          .map((it) => ('str' in it ? it.str : ''))
          .join(' ');
        const idx = text.toLowerCase().indexOf(needle);
        if (idx >= 0) {
          const start = Math.max(0, idx - 35);
          const end = Math.min(text.length, idx + needle.length + 55);
          hits.push({
            pageIndex: i,
            excerpt: text.slice(start, end),
          });
        }
      }
      setSearchHits(hits);
    } finally {
      setSearching(false);
    }
  };

  const handleBookPositionApplied = (updated: Book) => {
    lastObservedBookPageRef.current = updated.currentPageIndex;
    lastObservedRemoteRevisionRef.current = null;
    lastLocalSavedPageRef.current = null;
    setCurrentPageIndex(clampPdfPage(updated.currentPageIndex));
  };

  const sortedOutlinePages = useMemo(
    () =>
      Array.from(new Set(outline.map((o) => o.pageIndex)))
        .filter((p) => p >= 0 && p < totalPages)
        .sort((a, b) => a - b),
    [outline, totalPages]
  );

  const eta = useMemo(
    () =>
      estimatePDFReadingETA({
        currentPageIndex,
        pageCount: totalPages,
        sortedChapterPageIndices: sortedOutlinePages,
        recentSessions: readingSessions,
        book,
      }),
    [book, currentPageIndex, readingSessions, sortedOutlinePages, totalPages]
  );

  const progressPercent = computeBookProgressPercent({
    ...book,
    currentPageIndex,
    pageCount: totalPages,
  });
  const footerLabel = formatFooterLabel(footerMode, eta, progressPercent);

  return (
    <div
      className={`reader-shell ${effectiveTheme}`}
      data-reader-theme={effectiveTheme}
      data-testid="pdf-reader-view"
      style={readerShellStyle}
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
              <div className="reader-hud-muted" style={{ fontSize: 12 }}>
                Page {currentPageIndex + 1} sur {totalPages}
              </div>
            </div>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
            <button
              type="button"
              className="btn btn-icon"
              disabled={historyBack.length === 0}
              aria-label="Revenir à la page précédente de l'historique"
              onClick={goHistoryBack}
              title="Historique précédent"
            >
              <Undo2 size={15} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              disabled={historyForward.length === 0}
              aria-label="Avancer dans l'historique"
              onClick={goHistoryForward}
              title="Historique suivant"
            >
              <Redo2 size={15} />
            </button>

            <button
              type="button"
              className="btn btn-icon"
              aria-label="Zoom arrière"
              onClick={() => setZoom((z) => Math.max(0.6, Number((z - 0.15).toFixed(2))))}
            >
              <ZoomOut size={15} />
            </button>
            <button
              type="button"
              className="btn"
              style={{ padding: '6px 10px', fontSize: 12 }}
              onClick={() => setZoom(1.15)}
              title="Ajuster à la fenêtre"
            >
              {Math.round(zoom * 100)} %
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Zoom avant"
              onClick={() => setZoom((z) => Math.min(2.6, Number((z + 0.15).toFixed(2))))}
            >
              <ZoomIn size={15} />
            </button>

            <button
              type="button"
              className={`btn btn-icon${twoPageSpread ? ' btn-primary' : ''}`}
              aria-pressed={twoPageSpread}
              aria-label="Affichage double page"
              title="Double page"
              onClick={() => setTwoPageSpread((v) => !v)}
            >
              <Columns2 size={15} />
            </button>
            <button
              type="button"
              className={`btn btn-icon${autoCrop ? ' btn-primary' : ''}`}
              aria-pressed={autoCrop}
              aria-label="Rognage automatique des marges"
              title="Rognage automatique des marges"
              onClick={handleToggleAutoCrop}
            >
              <Crop size={15} />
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
              className={`btn btn-icon${isCurrentPageBookmarked ? ' btn-primary' : ''}`}
              aria-label={isCurrentPageBookmarked ? 'Retirer le signet' : 'Ajouter un signet'}
              title="Signet"
              onClick={() => void handleToggleBookmark()}
            >
              <BookmarkIcon size={15} fill={isCurrentPageBookmarked ? 'currentColor' : 'none'} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Liste des signets"
              title="Tous les signets"
              onClick={() => setActiveDrawer((d) => (d === 'bookmarks' ? 'none' : 'bookmarks'))}
            >
              <BookMarked size={15} />
            </button>
            <button
              type="button"
              className="btn btn-icon"
              aria-label="Rechercher dans le PDF"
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

      {/* Main PDF Viewport */}
      <div
        ref={viewportRef}
        className="reader-viewport"
        onPointerDown={handleViewportPointerDown}
        onPointerCancel={() => {
          pointerDownRef.current = null;
        }}
        onClick={handleViewportClick}
      >
        {isLoadingDoc ? (
          <div style={{ margin: 'auto', fontSize: 15, opacity: 0.75 }}>
            Déchiffrement et chargement du PDF…
          </div>
        ) : loadError ? (
          <div className="glass-card" style={{ margin: 'auto', padding: 24, maxWidth: 460, textAlign: 'center' }}>
            <h2 style={{ margin: '0 0 8px', fontSize: 18 }}>Impossible d’ouvrir le PDF</h2>
            <p style={{ margin: 0, fontSize: 13.5, opacity: 0.8 }}>{loadError}</p>
          </div>
        ) : (
          <div className="pdf-spread-wrap">
            <canvas ref={leftCanvasRef} className="pdf-page-canvas" aria-label={`Page ${currentPageIndex + 1}`} />
            {twoPageSpread && currentPageIndex + 1 < totalPages && (
              <canvas
                ref={rightCanvasRef}
                className="pdf-page-canvas"
                aria-label={`Page ${currentPageIndex + 2}`}
              />
            )}
          </div>
        )}
      </div>

      {/* Bottom Floating HUD */}
      {hudVisible && (
        <footer className="reader-hud-bottom reader-glass-surface">
          <div style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
            <button
              type="button"
              className="btn btn-icon"
              disabled={currentPageIndex <= 0}
              aria-label="Page précédente"
              onClick={() => stepPage(-1)}
            >
              <ArrowLeft size={16} />
            </button>

            <input
              type="range"
              min={0}
              max={Math.max(0, totalPages - 1)}
              value={currentPageIndex}
              style={{ flex: 1 }}
              aria-label="Aller à la page"
              onChange={(e) => navigateToPage(Number(e.target.value), false)}
            />

            <button
              type="button"
              className="btn btn-icon"
              disabled={currentPageIndex >= totalPages - 1}
              aria-label="Page suivante"
              onClick={() => stepPage(1)}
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

      {/* Side Drawers (TOC, Bookmarks, Search) */}
      {activeDrawer !== 'none' && (
        <div
          className="drawer-scrim"
          role="dialog"
          aria-modal="true"
          aria-labelledby="pdf-drawer-title"
          onClick={(e) => {
            if (e.target === e.currentTarget) {
              setActiveDrawer('none');
            }
          }}
        >
          <div
            ref={drawerPanelRef}
            tabIndex={-1}
            className="glass-sheet drawer-panel"
            style={{ color: 'var(--text-primary)' }}
          >
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 14 }}>
              <h3 id="pdf-drawer-title" className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
                {activeDrawer === 'toc'
                  ? 'Sommaire'
                  : activeDrawer === 'bookmarks'
                    ? 'Signets'
                    : 'Rechercher dans le PDF'}
              </h3>
              <button
                type="button"
                className="btn btn-ghost btn-icon"
                aria-label="Fermer le panneau"
                onClick={() => setActiveDrawer('none')}
              >
                <X size={18} />
              </button>
            </div>

            {activeDrawer === 'toc' && (
              outline.length === 0 ? (
                <p style={{ color: 'var(--text-secondary)', fontSize: 13.5 }}>
                  Ce document PDF ne contient pas de table des matières intégrée.
                </p>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  {outline.map((entry, idx) => (
                    <button
                      key={`${entry.title}-${idx}`}
                      type="button"
                      className="btn btn-ghost"
                      style={{
                        justifyContent: 'space-between',
                        paddingLeft: 10 + entry.level * 14,
                        width: '100%',
                        textAlign: 'left',
                      }}
                      onClick={() => {
                        navigateToPage(entry.pageIndex, true);
                        setActiveDrawer('none');
                      }}
                    >
                      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{entry.title}</span>
                      <span style={{ fontSize: 12, opacity: 0.7 }}>p. {entry.pageIndex + 1}</span>
                    </button>
                  ))}
                </div>
              )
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
                        style={{ flex: 1, justifyContent: 'flex-start', padding: 0 }}
                        onClick={() => {
                          navigateToPage(bm.pageIndex, true);
                          setActiveDrawer('none');
                        }}
                      >
                        <span>
                          <strong>Page {bm.pageIndex + 1}</strong>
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
                    aria-label="Rechercher dans le PDF"
                    placeholder="Mot ou expression…"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                  />
                  <button type="submit" className="btn btn-primary" disabled={searching}>
                    {searching ? '…' : 'OK'}
                  </button>
                </form>

                {searchHits.length === 0 && searchQuery.trim() && !searching ? (
                  <p style={{ color: 'var(--text-secondary)', fontSize: 13.5 }}>
                    Aucun résultat trouvé.
                  </p>
                ) : (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                    {searchHits.map((hit, i) => (
                      <button
                        key={`${hit.pageIndex}-${i}`}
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
                          navigateToPage(hit.pageIndex, true);
                          setActiveDrawer('none');
                        }}
                      >
                        <div style={{ fontSize: 12, fontWeight: 700, color: 'var(--accent-text)' }}>
                          Page {hit.pageIndex + 1}
                        </div>
                        <div style={{ fontSize: 13, marginTop: 2 }}>
                          …{renderHighlightedExcerpt(hit.excerpt, submittedSearchQuery)}…
                        </div>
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
