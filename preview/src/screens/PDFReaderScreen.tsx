import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { SFSymbol } from '../ios/SFSymbol';
import type { SafeAreaInsets } from '../ios/IPhoneFrame';
import { renderPdfPageToCanvas } from '../parsers/pdfParser';
import { useEffectiveReducedGlass, useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE, READING_THEMES } from '../tokens/editorialTokens';
import {
  GLASS_RADII,
  READER_GLASS_THEMES,
  getReaderGlassStyle,
} from '../tokens/liquidGlassTokens';
import type { Book, Bookmark, ReaderOutlineItem } from '../types/models';
import type { BookSearchResult } from '../utils/bookSearch';
import {
  createReaderTapResolver,
  DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX,
  DEFAULT_DOUBLE_TAP_WINDOW_MS,
  type ReaderTapAction,
  type ReaderTapResolver,
} from '../utils/readerTapResolver';
import { BookSearchSheet } from './BookSearchSheet';
import { PDFDisplaySettingsSheet } from './PDFDisplaySettingsSheet';
import { ReaderNavigationSheet, type ReaderNavigationTab } from './ReaderNavigationSheet';

export interface PDFReaderScreenProps {
  book: Book;
  safeAreas: SafeAreaInsets;
  onClose: () => void;
}

function formatRemainingPages(currentIndex: number, pageCount: number): string {
  const remaining = Math.max(0, pageCount - 1 - currentIndex);
  if (remaining === 0) return 'Dernière page';
  if (remaining === 1) return '1 page restante';
  return `${remaining} pages restantes`;
}

/**
 * Full-screen PDF Reader mirroring `PDFReaderView.swift` & `PDFReaderHUDView.swift` 1:1.
 * Supports real imported Windows PDFs via `renderPdfPageToCanvas`, built-in editorial demo PDFs,
 * and graceful text fallback after session reloads.
 */
export function PDFReaderScreen({
  book,
  safeAreas,
  onClose,
}: PDFReaderScreenProps): React.ReactElement {
  const {
    state,
    updateBookProgress,
    updatePdfSettings,
    toggleBookmark,
    removeBookmark,
    bookmarksForBook,
    setBrightness,
  } = useLiseuseStore();

  const settings = state.pdfSettings;
  const reducedGlass = useEffectiveReducedGlass();
  const theme = READING_THEMES[settings.theme];
  const readerGlass = READER_GLASS_THEMES[settings.theme];
  const pageCount = Math.max(1, book.pageCount);

  const [currentPageIndex, setCurrentPageIndex] = useState(() =>
    Math.min(Math.max(book.currentPageIndex, 0), pageCount - 1)
  );
  const [isHUDVisible, setIsHUDVisible] = useState(true);
  const [isDisplaySettingsOpen, setIsDisplaySettingsOpen] = useState(false);
  const [navSheetState, setNavSheetState] = useState<{
    open: boolean;
    tab: ReaderNavigationTab;
  }>({ open: false, tab: 'outline' });
  const [isSearchOpen, setIsSearchOpen] = useState(false);
  const [highlightQuery, setHighlightQuery] = useState<string | null>(null);
  const [bookmarkToast, setBookmarkToast] = useState<'added' | 'removed' | null>(null);
  const [showBrightnessPill, setShowBrightnessPill] = useState(false);
  const [pageTransitionDir, setPageTransitionDir] = useState<'next' | 'prev' | null>(null);
  const [transitionKey, setTransitionKey] = useState(0);
  const [zoom, setZoom] = useState(1);
  const [pan, setPan] = useState<{ x: number; y: number }>({ x: 0, y: 0 });
  const [isRenderingCanvas, setIsRenderingCanvas] = useState(false);

  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const hudRef = useRef<HTMLDivElement | null>(null);
  const openedAtRef = useRef<number>(Date.now());
  const brightnessTimerRef = useRef<number | null>(null);
  const toastTimerRef = useRef<number | null>(null);
  const highlightTimerRef = useRef<number | null>(null);

  const gestureRef = useRef<{
    mode: 'pending' | 'swipe' | 'pan' | 'brightness';
    startX: number;
    startY: number;
    startTime: number;
    startBrightness: number;
    startPanX: number;
    startPanY: number;
    inLeftEdge: boolean;
    rectLeft: number;
    rectTop: number;
    rectWidth: number;
    rectHeight: number;
  } | null>(null);

  const tapActionRef = useRef<(action: ReaderTapAction) => void>(() => {});
  const tapResolverRef = useRef<ReaderTapResolver | null>(null);
  if (tapResolverRef.current === null) {
    tapResolverRef.current = createReaderTapResolver({
      doubleTapWindowMs: DEFAULT_DOUBLE_TAP_WINDOW_MS,
      maxDistancePx: DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX,
      onAction: (action) => tapActionRef.current(action),
    });
  }

  const bookBookmarks = bookmarksForBook(book.id);

  useEffect(() => {
    return () => {
      tapResolverRef.current?.cancel();
      if (brightnessTimerRef.current) window.clearTimeout(brightnessTimerRef.current);
      if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
      if (highlightTimerRef.current) window.clearTimeout(highlightTimerRef.current);
    };
  }, []);

  useEffect(() => {
    const el = hudRef.current;
    if (!el) return;
    if (!isHUDVisible) {
      el.setAttribute('inert', '');
      if (document.activeElement instanceof HTMLElement && el.contains(document.activeElement)) {
        document.activeElement.blur();
      }
    } else {
      el.removeAttribute('inert');
    }
  }, [isHUDVisible]);

  // Persist current PDF page to store
  useEffect(() => {
    updateBookProgress(book.id, { currentPageIndex });
  }, [book.id, currentPageIndex, updateBookProgress]);

  // Render real imported PDF page onto `<canvas>` when `book.pdfData` is present
  useEffect(() => {
    if (!book.pdfData || !canvasRef.current) return;
    const controller = new AbortController();
    setIsRenderingCanvas(true);

    renderPdfPageToCanvas(book.pdfData, currentPageIndex, canvasRef.current, {
      scale: 1.8,
      theme: settings.theme,
      autoCropMargins: settings.autoCropMargins,
      signal: controller.signal,
    })
      .catch(() => {
        // Gracefully ignore canvas errors in headless environments
      })
      .finally(() => {
        if (!controller.signal.aborted) {
          setIsRenderingCanvas(false);
        }
      });

    return () => {
      controller.abort();
    };
  }, [book.pdfData, currentPageIndex, settings.theme, settings.autoCropMargins]);

  const handleClose = useCallback(() => {
    const elapsedSeconds = Math.floor((Date.now() - openedAtRef.current) / 1000);
    if (elapsedSeconds >= 5) {
      updateBookProgress(book.id, {
        currentPageIndex,
        sessionDurationSeconds: elapsedSeconds,
      });
    }
    onClose();
  }, [book.id, currentPageIndex, updateBookProgress, onClose]);

  const goToPage = useCallback(
    (target: number, dir?: 'next' | 'prev') => {
      const clamped = Math.min(Math.max(target, 0), pageCount - 1);
      if (clamped === currentPageIndex) return;
      setPageTransitionDir(dir ?? (clamped > currentPageIndex ? 'next' : 'prev'));
      setTransitionKey((k) => k + 1);
      setCurrentPageIndex(clamped);
      setZoom(1);
      setPan({ x: 0, y: 0 });
    },
    [currentPageIndex, pageCount]
  );

  const goNextPage = useCallback(() => {
    setIsHUDVisible(false);
    if (currentPageIndex < pageCount - 1) {
      goToPage(currentPageIndex + 1, 'next');
    }
  }, [currentPageIndex, pageCount, goToPage]);

  const goPrevPage = useCallback(() => {
    setIsHUDVisible(false);
    if (currentPageIndex > 0) {
      goToPage(currentPageIndex - 1, 'prev');
    }
  }, [currentPageIndex, goToPage]);

  tapActionRef.current = (action: ReaderTapAction) => {
    if (action === 'prev') {
      goPrevPage();
    } else if (action === 'next') {
      goNextPage();
    } else if (action === 'toggleHUD') {
      setIsHUDVisible((v) => !v);
    }
  };

  // Keyboard navigation
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (isDisplaySettingsOpen || navSheetState.open || isSearchOpen) return;
      if (e.key === 'ArrowRight' || e.key === 'PageDown') {
        e.preventDefault();
        goNextPage();
      } else if (e.key === 'ArrowLeft' || e.key === 'PageUp') {
        e.preventDefault();
        goPrevPage();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [goNextPage, goPrevPage, isDisplaySettingsOpen, navSheetState.open, isSearchOpen]);

  const isCurrentBookmarked = useMemo(
    () => bookBookmarks.some((bm) => bm.pageIndex === currentPageIndex),
    [bookBookmarks, currentPageIndex]
  );

  const progressFraction = pageCount <= 1 ? 1 : currentPageIndex / (pageCount - 1);
  const progressPct = Math.min(Math.max(Math.round(progressFraction * 100), 0), 100);

  const handleToggleBookmark = () => {
    const wasBookmarked = isCurrentBookmarked;
    const demoPage = book.pdfDemoPages?.[currentPageIndex];
    const excerpt =
      demoPage?.heading ||
      book.pdfPageTexts?.[currentPageIndex]?.slice(0, 100) ||
      `Page ${currentPageIndex + 1} sur ${pageCount}`;
    toggleBookmark({
      bookId: book.id,
      pageIndex: currentPageIndex,
      progressFraction,
      excerpt,
    });
    setBookmarkToast(wasBookmarked ? 'removed' : 'added');
    if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => setBookmarkToast(null), 2600);
  };

  // Pointer gestures: fast 150ms tap resolver (double-tap toggles HUD everywhere, even zoomed),
  // pan while zoomed, swipe page turn, left-edge brightness
  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if ((e.target as HTMLElement).closest('button, input')) {
      tapResolverRef.current?.cancel();
      return;
    }
    const rect = e.currentTarget.getBoundingClientRect();
    const localX = e.clientX - rect.left;
    gestureRef.current = {
      mode: 'pending',
      startX: e.clientX,
      startY: e.clientY,
      startTime: Date.now(),
      startBrightness: state.brightness,
      startPanX: pan.x,
      startPanY: pan.y,
      inLeftEdge: localX <= 36,
      rectLeft: rect.left,
      rectTop: rect.top,
      rectWidth: Math.max(1, rect.width),
      rectHeight: Math.max(1, rect.height),
    };
    e.currentTarget.setPointerCapture?.(e.pointerId);
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = gestureRef.current;
    if (!g) return;
    const dx = e.clientX - g.startX;
    const dy = e.clientY - g.startY;

    if (g.mode === 'pending') {
      if (zoom > 1.05 && (Math.abs(dx) > 6 || Math.abs(dy) > 6)) {
        g.mode = 'pan';
        tapResolverRef.current?.cancel();
      } else if (g.inLeftEdge && Math.abs(dy) > 12 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        g.mode = 'brightness';
        tapResolverRef.current?.cancel();
      } else if (Math.abs(dx) > 14 && Math.abs(dx) > Math.abs(dy)) {
        g.mode = 'swipe';
        tapResolverRef.current?.cancel();
      } else {
        return;
      }
    }

    if (g.mode === 'pan') {
      const maxPanX = g.rectWidth * 0.55;
      const maxPanY = g.rectHeight * 0.55;
      setPan({
        x: Math.min(Math.max(g.startPanX + dx, -maxPanX), maxPanX),
        y: Math.min(Math.max(g.startPanY + dy, -maxPanY), maxPanY),
      });
    } else if (g.mode === 'brightness') {
      const delta = -dy / Math.max(180, g.rectHeight * 0.55);
      setBrightness(g.startBrightness + delta);
      setShowBrightnessPill(true);
      if (brightnessTimerRef.current) window.clearTimeout(brightnessTimerRef.current);
      brightnessTimerRef.current = window.setTimeout(() => setShowBrightnessPill(false), 1400);
    }
  };

  const handlePointerCancel = (e: React.PointerEvent<HTMLDivElement>) => {
    if (gestureRef.current) {
      gestureRef.current = null;
      e.currentTarget.releasePointerCapture?.(e.pointerId);
    }
    tapResolverRef.current?.cancel();
  };

  const handlePointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = gestureRef.current;
    if (!g) return;
    gestureRef.current = null;
    e.currentTarget.releasePointerCapture?.(e.pointerId);

    const dx = e.clientX - g.startX;
    const elapsed = Math.max(1, Date.now() - g.startTime);

    if (g.mode === 'brightness' || g.mode === 'pan') {
      tapResolverRef.current?.cancel();
      return;
    }

    if (g.mode === 'swipe' && zoom <= 1.05) {
      tapResolverRef.current?.cancel();
      const velocity = Math.abs(dx) / elapsed;
      if (dx < -40 || (dx < -18 && velocity > 0.35)) {
        goNextPage();
      } else if (dx > 40 || (dx > 18 && velocity > 0.35)) {
        goPrevPage();
      }
      return;
    }

    // Fast 150ms tap resolver: left <25% = prev (unzoomed), right >75% = next (unzoomed),
    // center = neutral, double-tap anywhere (even zoomed) = toggleHUD immediately.
    tapResolverRef.current?.registerTap({
      x: e.clientX - g.rectLeft,
      y: e.clientY - g.rectTop,
      containerWidth: g.rectWidth,
      isZoomed: zoom > 1.05,
    });
  };

  const handleWheel = (e: React.WheelEvent<HTMLDivElement>) => {
    if (!e.ctrlKey) return;
    e.preventDefault();
    tapResolverRef.current?.cancel();
    setZoom((prev) => {
      const next = Math.min(Math.max(prev - e.deltaY * 0.005, 1), 3);
      if (next <= 1.02) {
        setPan({ x: 0, y: 0 });
        return 1;
      }
      return Math.round(next * 100) / 100;
    });
  };

  const animClass =
    pageTransitionDir === null
      ? ''
      : settings.transitionStyle === 'curl'
        ? pageTransitionDir === 'next'
          ? 'pdf-anim-curl-next'
          : 'pdf-anim-curl-prev'
        : pageTransitionDir === 'next'
          ? 'pdf-anim-slide-next'
          : 'pdf-anim-slide-prev';

  const currentDemoPage = book.pdfDemoPages?.[currentPageIndex];
  const fallbackPageText = book.pdfPageTexts?.[currentPageIndex];

  const renderHighlightedText = (text: string) => {
    if (!highlightQuery) return text;
    const escaped = highlightQuery.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const parts = text.split(new RegExp(`(${escaped})`, 'gi'));
    return parts.map((part, idx) =>
      part.toLowerCase() === highlightQuery.toLowerCase() ? (
        <mark
          key={idx}
          style={{
            backgroundColor: 'rgba(232, 184, 48, 0.45)',
            color: 'inherit',
            borderRadius: 3,
            padding: '0 2px',
          }}
        >
          {part}
        </mark>
      ) : (
        <React.Fragment key={idx}>{part}</React.Fragment>
      )
    );
  };

  return (
    <div
      data-testid="pdf-reader-screen"
      data-theme={settings.theme}
      data-autocrop={settings.autoCropMargins ? 'true' : 'false'}
      style={
        {
          position: 'absolute',
          inset: 0,
          zIndex: 45,
          backgroundColor: theme.background,
          color: theme.foreground,
          display: 'flex',
          flexDirection: 'column',
          overflow: 'hidden',
          transition: 'background-color 200ms ease, color 200ms ease',
          '--lg-focus-ring': readerGlass.accentText,
          '--lg-reader-fallback': readerGlass.reducedTransparencyBg,
        } as React.CSSProperties
      }
    >
      {/* Interactive PDF Viewport */}
      <div
        data-testid="pdf-reading-surface"
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUp}
        onPointerCancel={handlePointerCancel}
        onWheel={handleWheel}
        style={{
          flex: 1,
          position: 'relative',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          paddingTop: Math.max(safeAreas.top + 8, 16),
          paddingBottom: Math.max(safeAreas.bottom + 8, 16),
          paddingLeft: settings.autoCropMargins ? 4 : Math.max(safeAreas.left, 14),
          paddingRight: settings.autoCropMargins ? 4 : Math.max(safeAreas.right, 14),
          overflow: 'hidden',
          touchAction: 'none',
          cursor: zoom > 1.05 ? 'grab' : 'pointer',
          transition: 'padding 200ms ease',
        }}
      >
        <div
          key={transitionKey}
          className={animClass}
          style={{
            width: '100%',
            height: '100%',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            transform: `translate(${pan.x}px, ${pan.y}px) scale(${zoom})`,
            transformOrigin: 'center center',
            transition: 'transform 180ms cubic-bezier(0.22, 1, 0.36, 1)',
          }}
        >
          {book.pdfData ? (
            /* Real Imported Local Windows PDF rendered via pdfjs-dist canvas */
            <div
              style={{
                position: 'relative',
                maxWidth: '100%',
                maxHeight: '100%',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                borderRadius: 6,
                overflow: 'hidden',
                boxShadow: theme.isDark
                  ? '0 8px 26px rgba(0,0,0,0.45)'
                  : '0 4px 18px rgba(28,27,24,0.12)',
              }}
            >
              <canvas
                ref={canvasRef}
                data-testid="pdf-real-canvas"
                style={{
                  maxWidth: '100%',
                  maxHeight: '100%',
                  width: 'auto',
                  height: 'auto',
                  display: 'block',
                  transform: settings.autoCropMargins ? 'scale(1.12)' : 'scale(1)',
                  transition: 'transform 200ms ease',
                }}
              />
              {isRenderingCanvas && (
                <div
                  style={{
                    position: 'absolute',
                    inset: 0,
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    backgroundColor: 'rgba(0,0,0,0.08)',
                    fontSize: 12.5,
                    color: theme.secondary,
                  }}
                >
                  Chargement de la page…
                </div>
              )}
            </div>
          ) : currentDemoPage ? (
            /* Editorial Demo PDF Page Canvas */
            <article
              data-testid="pdf-demo-page"
              style={{
                width: '100%',
                maxHeight: '100%',
                aspectRatio: settings.autoCropMargins ? undefined : '210 / 297',
                height: settings.autoCropMargins ? '100%' : undefined,
                backgroundColor: theme.cardBackground,
                border: `1px solid ${theme.border}`,
                borderRadius: settings.autoCropMargins ? 4 : 8,
                padding: settings.autoCropMargins ? '18px 16px' : '28px 24px',
                boxShadow: theme.isDark
                  ? '0 8px 26px rgba(0, 0, 0, 0.4)'
                  : '0 4px 18px rgba(28, 27, 24, 0.08)',
                display: 'flex',
                flexDirection: 'column',
                justifyContent: 'space-between',
                overflow: 'hidden',
                transition: 'padding 200ms ease',
              }}
            >
              <div>
                <div
                  style={{
                    fontSize: 11,
                    letterSpacing: '0.1em',
                    textTransform: 'uppercase',
                    color: theme.secondary,
                    marginBottom: 12,
                  }}
                >
                  {book.author} · {book.title}
                </div>
                {currentDemoPage.heading && (
                  <h2
                    style={{
                      margin: '0 0 14px',
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: settings.autoCropMargins ? 19 : 17.5,
                      fontWeight: 600,
                      lineHeight: 1.28,
                      color: theme.foreground,
                    }}
                  >
                    {renderHighlightedText(currentDemoPage.heading)}
                  </h2>
                )}
                {currentDemoPage.paragraphs.map((p, idx) => (
                  <p
                    key={idx}
                    style={{
                      margin: '0 0 12px',
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: settings.autoCropMargins ? 15.5 : 14.2,
                      lineHeight: 1.62,
                      color: theme.foreground,
                    }}
                  >
                    {renderHighlightedText(p)}
                  </p>
                ))}
              </div>
              {currentDemoPage.footer && (
                <div
                  style={{
                    paddingTop: 10,
                    borderTop: `1px solid ${theme.border}`,
                    fontSize: 11,
                    color: theme.secondary,
                    textAlign: 'center',
                    fontVariantNumeric: 'tabular-nums',
                  }}
                >
                  {currentDemoPage.footer}
                </div>
              )}
            </article>
          ) : (
            /* Graceful Fallback after sessionStorage reload when binary PDF buffer was evicted */
            <article
              style={{
                width: '100%',
                maxHeight: '100%',
                backgroundColor: theme.cardBackground,
                border: `1px solid ${theme.border}`,
                borderRadius: 10,
                padding: '22px 20px',
                display: 'flex',
                flexDirection: 'column',
                gap: 12,
                overflowY: 'auto',
              }}
            >
              <div
                style={{
                  fontSize: 11,
                  fontWeight: 600,
                  textTransform: 'uppercase',
                  letterSpacing: '0.06em',
                  color: theme.secondary,
                }}
              >
                Page {currentPageIndex + 1} / {pageCount}
              </div>
              {fallbackPageText ? (
                <p
                  style={{
                    margin: 0,
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 14.5,
                    lineHeight: 1.6,
                    color: theme.foreground,
                  }}
                >
                  {renderHighlightedText(fallbackPageText)}
                </p>
              ) : (
                <p
                  style={{
                    margin: 0,
                    fontSize: 14,
                    lineHeight: 1.5,
                    color: theme.secondary,
                  }}
                >
                  Le rendu visuel de ce PDF local n’est pas conservé après un rechargement de la
                  page. Réimportez le fichier depuis votre ordinateur pour restaurer l’affichage
                  complet.
                </p>
              )}
            </article>
          )}
        </div>
      </div>

      {/* Zoom Reset Pill when zoomed */}
      {zoom > 1.05 && (
        <button
          type="button"
          className="lg-glass-reader lg-pressable"
          onClick={() => {
            setZoom(1);
            setPan({ x: 0, y: 0 });
          }}
          style={{
            position: 'absolute',
            top: safeAreas.top + 68,
            right: 16,
            zIndex: 52,
            padding: '6px 12px',
            borderRadius: GLASS_RADII.pill,
            ...getReaderGlassStyle(readerGlass, 'hud', reducedGlass),
            color: readerGlass.textPrimary,
            fontSize: 12,
            fontWeight: 600,
            fontVariantNumeric: 'tabular-nums',
            cursor: 'pointer',
          }}
        >
          {Math.round(zoom * 100)} % · Réinitialiser
        </button>
      )}

      {/* Floating Brightness Pill */}
      {showBrightnessPill && (
        <div
          role="status"
          aria-live="polite"
          className="lg-glass-reader"
          style={{
            position: 'absolute',
            top: safeAreas.top + 68,
            left: '50%',
            transform: 'translateX(-50%)',
            zIndex: 52,
            display: 'flex',
            alignItems: 'center',
            gap: 10,
            padding: '8px 14px',
            borderRadius: GLASS_RADII.pill,
            ...getReaderGlassStyle(readerGlass, 'hud', reducedGlass),
            pointerEvents: 'none',
          }}
        >
          <SFSymbol name="sun.max.fill" size={15} color={readerGlass.textPrimary} />
          <div
            style={{
              width: 84,
              height: 4,
              borderRadius: GLASS_RADII.pill,
              backgroundColor: readerGlass.sliderTrack,
              overflow: 'hidden',
            }}
          >
            <div
              style={{
                width: `${Math.round(state.brightness * 100)}%`,
                height: '100%',
                backgroundColor: readerGlass.accentFill,
                borderRadius: GLASS_RADII.pill,
              }}
            />
          </div>
          <span
            style={{
              fontSize: 12,
              fontWeight: 600,
              fontVariantNumeric: 'tabular-nums',
              color: readerGlass.textPrimary,
            }}
          >
            {Math.round(state.brightness * 100)} %
          </span>
        </div>
      )}

      {/* Bookmark Toast Capsule */}
      {bookmarkToast && (
        <div
          role="status"
          aria-live="polite"
          className="lg-glass-reader"
          style={{
            position: 'absolute',
            bottom: isHUDVisible ? safeAreas.bottom + 124 : safeAreas.bottom + 24,
            left: '50%',
            transform: 'translateX(-50%)',
            zIndex: 52,
            display: 'flex',
            alignItems: 'center',
            gap: 10,
            padding: '8px 14px',
            borderRadius: GLASS_RADII.pill,
            ...getReaderGlassStyle(readerGlass, 'hud', reducedGlass),
            whiteSpace: 'nowrap',
            transition: 'bottom 200ms ease',
          }}
        >
          <SFSymbol
            name={bookmarkToast === 'added' ? 'bookmark.fill' : 'bookmark'}
            size={14}
            color={bookmarkToast === 'added' ? readerGlass.bookmarkAccent : readerGlass.textPrimary}
          />
          <span style={{ fontSize: 13, fontWeight: 500, color: readerGlass.textPrimary }}>
            {bookmarkToast === 'added' ? 'Marque-page ajouté' : 'Marque-page retiré'}
          </span>
          {bookmarkToast === 'added' && (
            <button
              type="button"
              className="lg-pressable"
              onClick={() => {
                setBookmarkToast(null);
                setNavSheetState({ open: true, tab: 'bookmarks' });
              }}
              style={{
                padding: '3px 10px',
                borderRadius: GLASS_RADII.pill,
                border: 'none',
                backgroundColor: readerGlass.accentButtonBg,
                color: readerGlass.accentButtonText,
                fontSize: 12,
                fontWeight: 600,
                cursor: 'pointer',
              }}
            >
              Voir
            </button>
          )}
        </div>
      )}

      {/* Floating Top & Bottom HUD Cards */}
      <div
        ref={hudRef}
        data-testid="pdf-hud"
        data-visible={isHUDVisible ? 'true' : 'false'}
        aria-hidden={!isHUDVisible}
        style={{
          position: 'absolute',
          inset: 0,
          pointerEvents: 'none',
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'space-between',
          paddingTop: safeAreas.top + 8,
          paddingBottom: Math.max(safeAreas.bottom, 10) + 6,
          paddingLeft: Math.max(safeAreas.left, 12),
          paddingRight: Math.max(safeAreas.right, 12),
          opacity: isHUDVisible ? 1 : 0,
          visibility: isHUDVisible ? 'visible' : 'hidden',
          transition: 'opacity 200ms ease',
          zIndex: 48,
        }}
      >
        {/* Top Floating Card */}
        <div
          className="lg-glass-reader"
          style={{
            pointerEvents: isHUDVisible ? 'auto' : 'none',
            display: 'flex',
            alignItems: 'center',
            gap: 4,
            padding: '4px 6px',
            borderRadius: GLASS_RADII.hudCapsule,
            ...getReaderGlassStyle(readerGlass, 'hud', reducedGlass),
          }}
        >
          <button
            type="button"
            className="lg-pressable"
            aria-label="Fermer"
            onClick={handleClose}
            style={hudBtnStyle(readerGlass.textPrimary)}
          >
            <SFSymbol name="chevron.backward" size={19} color={readerGlass.textPrimary} strokeWidth={2.2} />
          </button>

          <div
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: 'var(--font-ios-serif)',
              fontSize: 14.5,
              fontWeight: 500,
              color: readerGlass.textPrimary,
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {book.title}
          </div>

          <div style={{ display: 'flex', alignItems: 'center' }}>
            <button
              type="button"
              className="lg-pressable"
              aria-label="Marque-page"
              aria-pressed={isCurrentBookmarked}
              onClick={handleToggleBookmark}
              style={hudBtnStyle(isCurrentBookmarked ? readerGlass.bookmarkAccent : readerGlass.textPrimary)}
            >
              <SFSymbol
                name={isCurrentBookmarked ? 'bookmark.fill' : 'bookmark'}
                size={18}
                color={isCurrentBookmarked ? readerGlass.bookmarkAccent : readerGlass.textPrimary}
              />
            </button>

            <button
              type="button"
              className="lg-pressable"
              aria-label="Sommaire et marque-pages"
              onClick={() => setNavSheetState({ open: true, tab: 'outline' })}
              style={hudBtnStyle(readerGlass.textPrimary)}
            >
              <SFSymbol name="list.bullet" size={18} color={readerGlass.textPrimary} />
            </button>

            <button
              type="button"
              className="lg-pressable"
              aria-label="Rechercher dans le livre"
              onClick={() => setIsSearchOpen(true)}
              style={hudBtnStyle(readerGlass.textPrimary)}
            >
              <SFSymbol name="magnifyingglass" size={18} color={readerGlass.textPrimary} />
            </button>

            <button
              type="button"
              className="lg-pressable"
              aria-label="Réglages d'affichage"
              onClick={() => setIsDisplaySettingsOpen(true)}
              style={hudBtnStyle(readerGlass.textPrimary)}
            >
              <SFSymbol name="textformat.size" size={18} color={readerGlass.textPrimary} />
            </button>
          </div>
        </div>

        {/* Bottom Floating Card */}
        <div
          className="lg-glass-reader"
          style={{
            pointerEvents: isHUDVisible ? 'auto' : 'none',
            padding: '10px 16px 12px',
            borderRadius: GLASS_RADII.hudCapsule,
            ...getReaderGlassStyle(readerGlass, 'hud', reducedGlass),
            display: 'flex',
            flexDirection: 'column',
            gap: 8,
          }}
        >
          <input
            type="range"
            className="ios-slider"
            aria-label="Progression de lecture"
            min={0}
            max={Math.max(1, pageCount - 1)}
            step={1}
            disabled={pageCount <= 1}
            value={pageCount <= 1 ? 1 : currentPageIndex}
            onChange={(e) => goToPage(Number(e.target.value))}
            style={
              {
                '--slider-fill': readerGlass.accentFill,
                '--slider-track': readerGlass.sliderTrack,
                '--slider-pct': `${progressPct}%`,
              } as React.CSSProperties
            }
          />

          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 8,
            }}
          >
            <div
              style={{
                minWidth: 0,
                fontSize: 11.5,
                fontVariantNumeric: 'tabular-nums',
                color: readerGlass.textSecondary,
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              <span style={{ color: readerGlass.textPrimary, fontWeight: 500 }}>
                Page {currentPageIndex + 1} / {pageCount}
              </span>
              <span> · {progressPct} % · </span>
              <span>{formatRemainingPages(currentPageIndex, pageCount)}</span>
            </div>

            <button
              type="button"
              className={
                settings.autoCropMargins ? 'lg-pressable' : 'lg-glass-reader lg-pressable'
              }
              aria-label="Recadrage automatique des marges"
              aria-pressed={settings.autoCropMargins}
              onClick={() =>
                updatePdfSettings({ autoCropMargins: !settings.autoCropMargins })
              }
              style={{
                flexShrink: 0,
                minHeight: 32,
                padding: '5px 12px',
                borderRadius: GLASS_RADII.pill,
                ...(settings.autoCropMargins
                  ? {
                      border: reducedGlass
                        ? '1px solid transparent'
                        : '1px solid rgba(255, 255, 255, 0.36)',
                      background: reducedGlass
                        ? readerGlass.accentButtonBg
                        : 'linear-gradient(180deg, rgba(18, 124, 244, 0.94) 0%, rgba(0, 96, 210, 0.96) 100%)',
                      color: readerGlass.accentButtonText,
                      boxShadow: reducedGlass
                        ? 'none'
                        : 'inset 0 1px 0 rgba(255, 255, 255, 0.42), 0 4px 12px rgba(0, 102, 214, 0.28)',
                    }
                  : {
                      ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
                      color: readerGlass.textPrimary,
                    }),
                fontSize: 12,
                fontWeight: settings.autoCropMargins ? 600 : 500,
                display: 'inline-flex',
                alignItems: 'center',
                gap: 5,
                cursor: 'pointer',
              }}
            >
              <SFSymbol
                name="crop"
                size={13}
                color={
                  settings.autoCropMargins
                    ? readerGlass.accentButtonText
                    : readerGlass.textPrimary
                }
              />
              <span>Recadrage</span>
            </button>
          </div>
        </div>
      </div>

      {/* PDF Display Settings Sheet */}
      <PDFDisplaySettingsSheet
        isOpen={isDisplaySettingsOpen}
        onClose={() => setIsDisplaySettingsOpen(false)}
      />

      {/* Navigation Sheet */}
      <ReaderNavigationSheet
        isOpen={navSheetState.open}
        onClose={() => setNavSheetState((s) => ({ ...s, open: false }))}
        initialTab={navSheetState.tab}
        theme={theme}
        bookFormat="pdf"
        outlineItems={book.outline}
        bookmarks={bookBookmarks}
        currentPageIndex={currentPageIndex}
        onSelectOutline={(item: ReaderOutlineItem) => {
          if (item.pageIndex !== undefined) {
            goToPage(item.pageIndex);
          }
        }}
        onSelectBookmark={(bm: Bookmark) => {
          if (bm.pageIndex !== undefined) {
            goToPage(bm.pageIndex);
          }
        }}
        onDeleteBookmark={(bmId) => removeBookmark(bmId)}
      />

      {/* Book Search Sheet */}
      <BookSearchSheet
        isOpen={isSearchOpen}
        onClose={() => setIsSearchOpen(false)}
        book={book}
        theme={theme}
        onSelectResult={(result: BookSearchResult, q: string) => {
          if (result.pageIndex !== undefined) {
            goToPage(result.pageIndex);
          }
          setHighlightQuery(q);
          if (highlightTimerRef.current) window.clearTimeout(highlightTimerRef.current);
          highlightTimerRef.current = window.setTimeout(() => setHighlightQuery(null), 5000);
        }}
      />
    </div>
  );
}

function hudBtnStyle(color: string): React.CSSProperties {
  return {
    width: 40,
    height: 40,
    border: 'none',
    background: 'transparent',
    color,
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
    cursor: 'pointer',
    borderRadius: GLASS_RADII.circleBtn,
    flexShrink: 0,
  };
}

export const _PDF_PALETTE_GUARD = EDITORIAL_PALETTE.papier;
