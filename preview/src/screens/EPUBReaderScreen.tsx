import React, {
  useCallback,
  useEffect,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import { SFSymbol } from '../ios/SFSymbol';
import type { SafeAreaInsets } from '../ios/IPhoneFrame';
import { sanitizeEpubHtml } from '../parsers/htmlSanitizer';
import { useEffectiveReducedGlass, useLiseuseStore } from '../store/useLiseuseStore';
import {
  EDITORIAL_PALETTE,
  EPUB_TYPOGRAPHY_LIMITS,
  READING_THEMES,
} from '../tokens/editorialTokens';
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
import { EPUBTypographySettingsSheet } from './EPUBTypographySettingsSheet';
import { ReaderNavigationSheet, type ReaderNavigationTab } from './ReaderNavigationSheet';

export interface EPUBReaderScreenProps {
  book: Book;
  safeAreas: SafeAreaInsets;
  onClose: () => void;
}

function stripDiacritics(input: string): string {
  return input.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
}

function safeDecodeUriComponent(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch {
    return raw;
  }
}

function normalizeArchivePath(path: string): string {
  const parts = path.replace(/\\/g, '/').split('/');
  const resolved: string[] = [];
  for (const segment of parts) {
    if (!segment || segment === '.') continue;
    if (segment === '..') {
      resolved.pop();
    } else {
      resolved.push(segment);
    }
  }
  return resolved.join('/');
}

/**
 * Resolves a relative EPUB href (including `../` segments and `#fragment` anchors)
 * against the current chapter's archive href.
 */
export function resolveRelativeEpubHref(
  baseHref: string | undefined,
  rawHref: string
): { path: string; fragment: string | null } {
  const trimmed = rawHref.trim();
  const hashIdx = trimmed.indexOf('#');
  const rawPathPart = hashIdx >= 0 ? trimmed.slice(0, hashIdx) : trimmed;
  const rawFragmentPart = hashIdx >= 0 ? trimmed.slice(hashIdx + 1) : '';
  const fragment = rawFragmentPart ? safeDecodeUriComponent(rawFragmentPart) : null;

  // Strip optional query string from path component
  const queryIdx = rawPathPart.indexOf('?');
  const pathWithoutQuery = queryIdx >= 0 ? rawPathPart.slice(0, queryIdx) : rawPathPart;
  const decodedPath = safeDecodeUriComponent(pathWithoutQuery).trim();

  if (!decodedPath) {
    const normalizedBase = baseHref ? normalizeArchivePath(safeDecodeUriComponent(baseHref)) : '';
    return { path: normalizedBase, fragment };
  }

  if (decodedPath.startsWith('/')) {
    return { path: normalizeArchivePath(decodedPath), fragment };
  }

  const normalizedBase = baseHref ? normalizeArchivePath(safeDecodeUriComponent(baseHref)) : '';
  const lastSlash = normalizedBase.lastIndexOf('/');
  const baseDir = lastSlash >= 0 ? normalizedBase.slice(0, lastSlash + 1) : '';
  return {
    path: normalizeArchivePath(`${baseDir}${decodedPath}`),
    fragment,
  };
}

function findFragmentElement(container: HTMLElement, fragment: string): HTMLElement | null {
  const candidates = container.querySelectorAll<HTMLElement>('[id], a[name]');
  for (let i = 0; i < candidates.length; i += 1) {
    const el = candidates[i];
    if (el.id === fragment || el.getAttribute('name') === fragment) {
      return el;
    }
  }
  return null;
}

function getOffsetLeftRelativeToContainer(el: HTMLElement, container: HTMLElement): number {
  let left = el.offsetLeft;
  let parent = el.offsetParent as HTMLElement | null;
  while (parent && parent !== container && container.contains(parent)) {
    left += parent.offsetLeft;
    parent = parent.offsetParent as HTMLElement | null;
  }
  return left;
}

function findAccentInsensitiveMatches(
  text: string,
  normalizedQuery: string
): Array<{ start: number; end: number }> {
  if (!text || !normalizedQuery) return [];

  const origChars = Array.from(text);
  const normChars: string[] = [];
  const normStarts: number[] = [];
  const normEnds: number[] = [];

  let utf16Offset = 0;
  for (let i = 0; i < origChars.length; i += 1) {
    const ch = origChars[i];
    const nextOffset = utf16Offset + ch.length;
    const stripped = stripDiacritics(ch);

    if (stripped.length === 0) {
      // Attach trailing combining diacritics to the preceding normalized base character
      if (normEnds.length > 0 && /[\u0300-\u036f]/.test(ch.normalize('NFD'))) {
        normEnds[normEnds.length - 1] = nextOffset;
      }
    } else {
      for (const s of stripped) {
        normChars.push(s);
        normStarts.push(utf16Offset);
        normEnds.push(nextOffset);
      }
    }

    utf16Offset = nextOffset;
  }

  const normFull = normChars.join('');
  const ranges: Array<{ start: number; end: number }> = [];
  let searchFrom = 0;
  let lastOrigEnd = 0;

  while (searchFrom <= normFull.length - normalizedQuery.length) {
    const found = normFull.indexOf(normalizedQuery, searchFrom);
    if (found === -1) break;

    const origStart = normStarts[found];
    const origEnd = normEnds[found + normalizedQuery.length - 1];
    if (origStart !== undefined && origEnd !== undefined && origEnd > origStart && origStart >= lastOrigEnd) {
      ranges.push({ start: origStart, end: origEnd });
      lastOrigEnd = origEnd;
    }

    searchFrom = found + Math.max(1, normalizedQuery.length);
  }

  return ranges;
}

/**
 * DOM-safe accent-insensitive search highlighter:
 * Parses HTML via `DOMParser`, traverses ONLY `Node.TEXT_NODE` (`nodeType === 3`) via `TreeWalker`,
 * splits matching text nodes into `createTextNode` + `createElement('mark')` without HTML string
 * concatenation, and passes the serialized markup through `sanitizeEpubHtml`.
 */
export function highlightQueryInHtml(html: string, query: string | null): string {
  const sanitizedInput = sanitizeEpubHtml(html);
  const trimmedQuery = query?.trim() ?? '';
  if (!trimmedQuery) return sanitizedInput;

  const normalizedQuery = stripDiacritics(trimmedQuery);
  if (!normalizedQuery || typeof DOMParser === 'undefined') {
    return sanitizedInput;
  }

  const doc = new DOMParser().parseFromString(sanitizedInput, 'text/html');
  if (!doc.body) {
    return sanitizedInput;
  }

  const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT);
  const textNodes: Text[] = [];
  let current = walker.nextNode();
  while (current) {
    if (current.nodeType === 3) {
      const parentTag = current.parentElement?.tagName.toLowerCase();
      if (parentTag !== 'mark') {
        textNodes.push(current as Text);
      }
    }
    current = walker.nextNode();
  }

  for (const textNode of textNodes) {
    const value = textNode.nodeValue ?? '';
    const matches = findAccentInsensitiveMatches(value, normalizedQuery);
    if (matches.length === 0) continue;

    const fragment = doc.createDocumentFragment();
    let cursor = 0;
    for (const { start, end } of matches) {
      if (start > cursor) {
        fragment.appendChild(doc.createTextNode(value.slice(cursor, start)));
      }
      const mark = doc.createElement('mark');
      mark.className = 'liseuse-search-mark';
      mark.textContent = value.slice(start, end);
      fragment.appendChild(mark);
      cursor = end;
    }
    if (cursor < value.length) {
      fragment.appendChild(doc.createTextNode(value.slice(cursor)));
    }
    textNode.parentNode?.replaceChild(fragment, textNode);
  }

  return sanitizeEpubHtml(doc.body.innerHTML);
}

/**
 * Full-screen EPUB Reader mirroring `EPUBReaderView.swift` & `EPUBReaderHUDView.swift` 1:1.
 */
export function EPUBReaderScreen({
  book,
  safeAreas,
  onClose,
}: EPUBReaderScreenProps): React.ReactElement {
  const {
    state,
    updateBookProgress,
    toggleBookmark,
    removeBookmark,
    bookmarksForBook,
    setBrightness,
  } = useLiseuseStore();

  const settings = state.epubSettings;
  const reducedGlass = useEffectiveReducedGlass();
  const theme = READING_THEMES[settings.theme];
  const readerGlass = READER_GLASS_THEMES[settings.theme];
  const fontSpec = EPUB_TYPOGRAPHY_LIMITS.fontFamilies[settings.fontFamily];
  const lineSpec = EPUB_TYPOGRAPHY_LIMITS.lineSpacings[settings.lineSpacing];

  const chapters = book.epubChapters ?? [];
  const chapterCount = Math.max(1, chapters.length);

  const [chapterIndex, setChapterIndex] = useState(() =>
    Math.min(Math.max(book.currentChapterIndex, 0), chapterCount - 1)
  );
  const [pageInChapter, setPageInChapter] = useState(0);
  const [totalPagesInChapter, setTotalPagesInChapter] = useState(1);
  const [isHUDVisible, setIsHUDVisible] = useState(true);
  const [isTypographyOpen, setIsTypographyOpen] = useState(false);
  const [navSheetState, setNavSheetState] = useState<{
    open: boolean;
    tab: ReaderNavigationTab;
  }>({ open: false, tab: 'outline' });
  const [isSearchOpen, setIsSearchOpen] = useState(false);
  const [highlightQuery, setHighlightQuery] = useState<string | null>(null);
  const [scrubProgress, setScrubProgress] = useState<number | null>(null);
  const [bookmarkToast, setBookmarkToast] = useState<'added' | 'removed' | null>(null);
  const [showBrightnessPill, setShowBrightnessPill] = useState(false);
  const [swipeDeltaX, setSwipeDeltaX] = useState(0);
  const [isSwiping, setIsSwiping] = useState(false);
  const [viewportSize, setViewportSize] = useState<{ width: number; height: number }>({
    width: 345,
    height: 620,
  });

  const viewportRef = useRef<HTMLDivElement | null>(null);
  const columnsRef = useRef<HTMLDivElement | null>(null);
  const hudRef = useRef<HTMLDivElement | null>(null);
  const desiredFractionRef = useRef<number | null>(book.chapterProgressFraction);
  const pendingFragmentRef = useRef<string | null>(null);
  const landOnLastPageRef = useRef(false);
  const openedAtRef = useRef<number>(Date.now());
  const brightnessTimerRef = useRef<number | null>(null);
  const toastTimerRef = useRef<number | null>(null);
  const highlightTimerRef = useRef<number | null>(null);

  const gestureRef = useRef<{
    mode: 'pending' | 'swipe' | 'brightness';
    startX: number;
    startY: number;
    startTime: number;
    startBrightness: number;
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

  const currentChapter = chapters[chapterIndex];
  const bookBookmarks = bookmarksForBook(book.id);

  // Clean up timers and pending tap resolver on unmount
  useEffect(() => {
    return () => {
      tapResolverRef.current?.cancel();
      if (brightnessTimerRef.current) window.clearTimeout(brightnessTimerRef.current);
      if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
      if (highlightTimerRef.current) window.clearTimeout(highlightTimerRef.current);
    };
  }, []);

  // Sync inert attribute and clear focus when HUD becomes hidden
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

  // Measure reading viewport dimensions
  useLayoutEffect(() => {
    const el = viewportRef.current;
    if (!el) return;

    const updateSize = () => {
      const w = el.clientWidth;
      const h = el.clientHeight;
      if (w > 40 && h > 40) {
        setViewportSize((prev) =>
          prev.width === w && prev.height === h ? prev : { width: w, height: h }
        );
      }
    };

    updateSize();
    if (typeof ResizeObserver !== 'undefined') {
      const ro = new ResizeObserver(updateSize);
      ro.observe(el);
      return () => ro.disconnect();
    }
    window.addEventListener('resize', updateSize);
    return () => window.removeEventListener('resize', updateSize);
  }, []);

  // Measure horizontal CSS multi-column page count whenever chapter, typography, or viewport changes
  useLayoutEffect(() => {
    const cols = columnsRef.current;
    if (!cols) {
      setTotalPagesInChapter(1);
      return;
    }
    const pageW = Math.max(1, viewportSize.width);
    const measuredScrollWidth = cols.scrollWidth;
    const computedPages =
      measuredScrollWidth > pageW + 8
        ? Math.max(1, Math.round(measuredScrollWidth / pageW))
        : 1;

    setTotalPagesInChapter(computedPages);

    if (pendingFragmentRef.current) {
      const targetFragment = pendingFragmentRef.current;
      pendingFragmentRef.current = null;
      desiredFractionRef.current = null;
      landOnLastPageRef.current = false;
      const targetEl = findFragmentElement(cols, targetFragment);
      if (targetEl) {
        const offsetLeft = getOffsetLeftRelativeToContainer(targetEl, cols);
        const targetPage = Math.min(
          Math.max(Math.floor(offsetLeft / pageW), 0),
          Math.max(0, computedPages - 1)
        );
        setPageInChapter(targetPage);
      } else {
        setPageInChapter(0);
      }
    } else if (landOnLastPageRef.current) {
      landOnLastPageRef.current = false;
      desiredFractionRef.current = null;
      setPageInChapter(Math.max(0, computedPages - 1));
    } else if (desiredFractionRef.current !== null) {
      const frac = desiredFractionRef.current;
      desiredFractionRef.current = null;
      const target =
        computedPages > 1
          ? Math.min(Math.max(Math.round(frac * (computedPages - 1)), 0), computedPages - 1)
          : 0;
      setPageInChapter(target);
    } else {
      setPageInChapter((prev) => Math.min(prev, Math.max(0, computedPages - 1)));
    }
  }, [
    chapterIndex,
    settings.fontFamily,
    settings.fontSizePoints,
    settings.lineSpacing,
    viewportSize.width,
    viewportSize.height,
    currentChapter?.htmlContent,
  ]);

  const isFinalChapter = chapterIndex >= chapterCount - 1;
  const chapterProgressFraction =
    totalPagesInChapter <= 1
      ? isFinalChapter
        ? 1
        : 0
      : pageInChapter / (totalPagesInChapter - 1);

  const globalProgressFraction = useMemo(() => {
    if (chapterCount <= 0) return 0;
    const raw = (chapterIndex + chapterProgressFraction) / chapterCount;
    return Math.min(Math.max(raw, 0), 1);
  }, [chapterIndex, chapterProgressFraction, chapterCount]);

  // Persist reading progress into store whenever position changes
  useEffect(() => {
    updateBookProgress(book.id, {
      currentChapterIndex: chapterIndex,
      chapterProgressFraction,
    });
  }, [book.id, chapterIndex, chapterProgressFraction, updateBookProgress]);

  const handleClose = useCallback(() => {
    const elapsedSeconds = Math.floor((Date.now() - openedAtRef.current) / 1000);
    if (elapsedSeconds >= 5) {
      updateBookProgress(book.id, {
        currentChapterIndex: chapterIndex,
        chapterProgressFraction,
        sessionDurationSeconds: elapsedSeconds,
      });
    }
    onClose();
  }, [book.id, chapterIndex, chapterProgressFraction, updateBookProgress, onClose]);

  const goNextPage = useCallback(() => {
    setIsHUDVisible(false);
    pendingFragmentRef.current = null;
    if (pageInChapter < totalPagesInChapter - 1) {
      setPageInChapter((p) => p + 1);
    } else if (chapterIndex < chapterCount - 1) {
      desiredFractionRef.current = 0;
      setChapterIndex((c) => c + 1);
      setPageInChapter(0);
    }
  }, [pageInChapter, totalPagesInChapter, chapterIndex, chapterCount]);

  const goPrevPage = useCallback(() => {
    setIsHUDVisible(false);
    pendingFragmentRef.current = null;
    if (pageInChapter > 0) {
      setPageInChapter((p) => p - 1);
    } else if (chapterIndex > 0) {
      landOnLastPageRef.current = true;
      setChapterIndex((c) => c - 1);
    }
  }, [pageInChapter, chapterIndex]);

  tapActionRef.current = (action: ReaderTapAction) => {
    if (action === 'prev') {
      goPrevPage();
    } else if (action === 'next') {
      goNextPage();
    } else if (action === 'toggleHUD') {
      setIsHUDVisible((v) => !v);
    }
  };

  // Keyboard arrow shortcuts for desktop Windows ergonomics
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (isTypographyOpen || navSheetState.open || isSearchOpen) return;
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
  }, [goNextPage, goPrevPage, isTypographyOpen, navSheetState.open, isSearchOpen]);

  const navigateToChapterFraction = useCallback(
    (targetChapterIdx: number, fraction: number) => {
      const clampedChapter = Math.min(Math.max(targetChapterIdx, 0), chapterCount - 1);
      const clampedFrac = Number.isFinite(fraction) ? Math.min(Math.max(fraction, 0), 1) : 0;
      pendingFragmentRef.current = null;
      landOnLastPageRef.current = false;

      if (clampedChapter === chapterIndex) {
        desiredFractionRef.current = null;
        const targetPage =
          totalPagesInChapter > 1
            ? Math.min(
                Math.max(Math.round(clampedFrac * (totalPagesInChapter - 1)), 0),
                totalPagesInChapter - 1
              )
            : 0;
        setPageInChapter(targetPage);
      } else {
        desiredFractionRef.current = clampedFrac;
        setChapterIndex(clampedChapter);
      }
    },
    [chapterCount, chapterIndex, totalPagesInChapter]
  );

  const navigateToFragmentInCurrentChapter = useCallback(
    (fragment: string) => {
      const cols = columnsRef.current;
      if (!cols) return;
      const targetEl = findFragmentElement(cols, fragment);
      if (!targetEl) return;
      const pageW = Math.max(1, viewportSize.width);
      const offsetLeft = getOffsetLeftRelativeToContainer(targetEl, cols);
      const targetPage = Math.min(
        Math.max(Math.floor(offsetLeft / pageW), 0),
        Math.max(0, totalPagesInChapter - 1)
      );
      setPageInChapter(targetPage);
    },
    [viewportSize.width, totalPagesInChapter]
  );

  const seekToGlobalProgress = useCallback(
    (progress: number) => {
      const clamped = Math.min(Math.max(progress, 0), 1);
      pendingFragmentRef.current = null;
      if (clamped >= 0.999) {
        const lastCh = Math.max(0, chapterCount - 1);
        landOnLastPageRef.current = true;
        setChapterIndex(lastCh);
        if (lastCh === chapterIndex) {
          setPageInChapter(Math.max(0, totalPagesInChapter - 1));
          landOnLastPageRef.current = false;
        }
        return;
      }
      const scaled = clamped * chapterCount;
      const targetChapter = Math.min(Math.max(Math.floor(scaled), 0), chapterCount - 1);
      const frac = Math.min(Math.max(scaled - targetChapter, 0), 1);
      navigateToChapterFraction(targetChapter, frac);
    },
    [chapterCount, chapterIndex, totalPagesInChapter, navigateToChapterFraction]
  );

  // Check if current position is bookmarked
  const isCurrentBookmarked = useMemo(
    () =>
      bookBookmarks.some(
        (bm) =>
          bm.chapterIndex === chapterIndex &&
          Math.abs(bm.progressFraction - globalProgressFraction) < 0.02
      ),
    [bookBookmarks, chapterIndex, globalProgressFraction]
  );

  const handleToggleBookmark = () => {
    const wasBookmarked = isCurrentBookmarked;
    const excerpt = (currentChapter?.plainText ?? book.title).slice(0, 110).trim();
    toggleBookmark({
      bookId: book.id,
      chapterIndex,
      chapterTitle: currentChapter?.title,
      progressFraction: globalProgressFraction,
      excerpt,
    });
    setBookmarkToast(wasBookmarked ? 'removed' : 'added');
    if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => setBookmarkToast(null), 2600);
  };

  // Pointer gesture handling (fast 150ms tap resolver, horizontal swipe, left-edge brightness drag)
  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    // Let internal links click without gesture hijack
    if ((e.target as HTMLElement).closest('a, button, input')) {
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
      if (g.inLeftEdge && Math.abs(dy) > 12 && Math.abs(dy) > Math.abs(dx) * 1.2) {
        g.mode = 'brightness';
        tapResolverRef.current?.cancel();
      } else if (Math.abs(dx) > 12 && Math.abs(dx) > Math.abs(dy)) {
        g.mode = 'swipe';
        tapResolverRef.current?.cancel();
        setIsSwiping(true);
      } else {
        return;
      }
    }

    if (g.mode === 'brightness') {
      const deltaBrightness = -dy / Math.max(180, g.rectHeight * 0.55);
      setBrightness(g.startBrightness + deltaBrightness);
      setShowBrightnessPill(true);
      if (brightnessTimerRef.current) window.clearTimeout(brightnessTimerRef.current);
      brightnessTimerRef.current = window.setTimeout(() => setShowBrightnessPill(false), 1400);
    } else if (g.mode === 'swipe') {
      setSwipeDeltaX(dx);
    }
  };

  const handlePointerCancel = (e: React.PointerEvent<HTMLDivElement>) => {
    if (gestureRef.current) {
      gestureRef.current = null;
      e.currentTarget.releasePointerCapture?.(e.pointerId);
    }
    setIsSwiping(false);
    setSwipeDeltaX(0);
    tapResolverRef.current?.cancel();
  };

  const handlePointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    const g = gestureRef.current;
    if (!g) return;
    gestureRef.current = null;
    e.currentTarget.releasePointerCapture?.(e.pointerId);

    const dx = e.clientX - g.startX;
    const elapsed = Math.max(1, Date.now() - g.startTime);

    if (g.mode === 'brightness') {
      tapResolverRef.current?.cancel();
      return;
    }

    if (g.mode === 'swipe') {
      tapResolverRef.current?.cancel();
      setIsSwiping(false);
      setSwipeDeltaX(0);
      const velocity = Math.abs(dx) / elapsed;
      if (dx < -40 || (dx < -18 && velocity > 0.35)) {
        goNextPage();
      } else if (dx > 40 || (dx > 18 && velocity > 0.35)) {
        goPrevPage();
      }
      return;
    }

    // Fast 150ms tap resolver: left <25% = prev, right >75% = next, center = neutral,
    // double-tap anywhere (<=150ms & <=44px) = toggleHUD immediately.
    tapResolverRef.current?.registerTap({
      x: e.clientX - g.rectLeft,
      y: e.clientY - g.rectTop,
      containerWidth: g.rectWidth,
      isZoomed: false,
    });
  };

  // Handle clickable internal chapter & fragment links inside sanitized EPUB HTML
  const handleProseClick = (e: React.MouseEvent<HTMLDivElement>) => {
    const anchor = (e.target as HTMLElement).closest('a');
    if (!anchor) return;
    const href = anchor.getAttribute('href');
    if (!href) return;
    e.preventDefault();
    e.stopPropagation();
    tapResolverRef.current?.cancel();

    const { path: resolvedPath, fragment } = resolveRelativeEpubHref(currentChapter?.href, href);

    // Same-chapter fragment-only link (e.g. `#note-1`)
    if (href.trim().startsWith('#')) {
      if (fragment) {
        navigateToFragmentInCurrentChapter(fragment);
      }
      return;
    }

    if (!resolvedPath) return;

    const normalizedChapters = chapters.map((c) =>
      normalizeArchivePath(safeDecodeUriComponent(c.href))
    );
    let targetIdx = normalizedChapters.findIndex((hrefNorm) => hrefNorm === resolvedPath);
    if (targetIdx < 0) {
      targetIdx = normalizedChapters.findIndex(
        (hrefNorm) =>
          hrefNorm.endsWith(`/${resolvedPath}`) ||
          resolvedPath.endsWith(`/${hrefNorm}`)
      );
    }

    if (targetIdx < 0) return;

    if (targetIdx === chapterIndex) {
      if (fragment) {
        navigateToFragmentInCurrentChapter(fragment);
      } else {
        setPageInChapter(0);
      }
      return;
    }

    pendingFragmentRef.current = fragment;
    desiredFractionRef.current = 0;
    landOnLastPageRef.current = false;
    setChapterIndex(targetIdx);
    setPageInChapter(0);
  };

  const renderedHtml = useMemo(() => {
    const raw = currentChapter?.htmlContent ?? `<p>Chapitre indisponible.</p>`;
    return highlightQueryInHtml(raw, highlightQuery);
  }, [currentChapter?.htmlContent, highlightQuery]);

  const displayedProgress = scrubProgress ?? globalProgressFraction;
  const displayedChapterIdx =
    scrubProgress !== null
      ? Math.min(Math.max(Math.floor(scrubProgress * chapterCount), 0), chapterCount - 1)
      : chapterIndex;
  const displayedChapterTitle = chapters[displayedChapterIdx]?.title ?? '';
  const displayedPct = Math.min(Math.max(Math.round(displayedProgress * 100), 0), 100);

  return (
    <div
      data-testid="epub-reader-screen"
      data-theme={settings.theme}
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
          '--lg-reader-fallback-border': readerGlass.hairline,
        } as React.CSSProperties
      }
    >
      {/* Interactive Paginated Reading Surface */}
      <div
        data-testid="epub-reading-surface"
        onPointerDown={handlePointerDown}
        onPointerMove={handlePointerMove}
        onPointerUp={handlePointerUp}
        onPointerCancel={handlePointerCancel}
        onClick={handleProseClick}
        style={{
          flex: 1,
          position: 'relative',
          paddingTop: Math.max(safeAreas.top + 10, 24),
          paddingBottom: Math.max(safeAreas.bottom + 14, 24),
          paddingLeft: Math.max(safeAreas.left, 22),
          paddingRight: Math.max(safeAreas.right, 22),
          display: 'flex',
          flexDirection: 'column',
          minHeight: 0,
          touchAction: 'none',
          cursor: 'pointer',
        }}
      >
        <div
          ref={viewportRef}
          style={{
            flex: 1,
            width: '100%',
            height: '100%',
            overflow: 'hidden',
            position: 'relative',
          }}
        >
          <div
            ref={columnsRef}
            className="epub-prose"
            style={
              {
                position: 'relative',
                height: viewportSize.height,
                columnWidth: `${viewportSize.width}px`,
                columnGap: 0,
                columnFill: 'auto',
                fontFamily: fontSpec.cssFontFamily,
                fontSize: `${settings.fontSizePoints}px`,
                lineHeight: lineSpec.multiplier,
                letterSpacing: fontSpec.letterSpacing,
                wordSpacing: fontSpec.wordSpacing,
                color: theme.foreground,
                '--epub-link-color': theme.linkColor,
                transform: `translateX(${-(pageInChapter * viewportSize.width) + swipeDeltaX}px)`,
                transition: isSwiping
                  ? 'none'
                  : 'transform 160ms cubic-bezier(0.22, 1, 0.36, 1)',
                willChange: 'transform',
              } as React.CSSProperties
            }
            dangerouslySetInnerHTML={{ __html: renderedHtml }}
          />
        </div>
      </div>

      {/* Floating Brightness Indicator Pill */}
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

      {/* Floating Bookmark Toast Capsule */}
      {bookmarkToast && (
        <div
          role="status"
          aria-live="polite"
          className="lg-glass-reader"
          style={{
            position: 'absolute',
            bottom: isHUDVisible ? safeAreas.bottom + 114 : safeAreas.bottom + 24,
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
        data-testid="epub-hud"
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
            style={hudIconBtnStyle(readerGlass.textPrimary)}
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
              style={hudIconBtnStyle(
                isCurrentBookmarked ? readerGlass.bookmarkAccent : readerGlass.textPrimary
              )}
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
              style={hudIconBtnStyle(readerGlass.textPrimary)}
            >
              <SFSymbol name="list.bullet" size={18} color={readerGlass.textPrimary} />
            </button>

            <button
              type="button"
              className="lg-pressable"
              aria-label="Rechercher dans le livre"
              onClick={() => setIsSearchOpen(true)}
              style={hudIconBtnStyle(readerGlass.textPrimary)}
            >
              <SFSymbol name="magnifyingglass" size={18} color={readerGlass.textPrimary} />
            </button>

            <button
              type="button"
              className="lg-pressable"
              aria-label="Réglages d'affichage"
              onClick={() => setIsTypographyOpen(true)}
              style={hudIconBtnStyle(readerGlass.textPrimary)}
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
            max={1}
            step={0.005}
            value={displayedProgress}
            onPointerDown={() => setScrubProgress(globalProgressFraction)}
            onChange={(e) => {
              const val = Number(e.target.value);
              setScrubProgress(val);
              seekToGlobalProgress(val);
            }}
            onPointerUp={() => setScrubProgress(null)}
            onBlur={() => setScrubProgress(null)}
            style={
              {
                '--slider-fill': readerGlass.accentFill,
                '--slider-track': readerGlass.sliderTrack,
                '--slider-pct': `${displayedPct}%`,
              } as React.CSSProperties
            }
          />

          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 8,
              fontSize: 11.5,
              fontVariantNumeric: 'tabular-nums',
            }}
          >
            <div
              style={{
                minWidth: 0,
                flex: 1,
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
                color: readerGlass.textSecondary,
              }}
            >
              <span style={{ color: readerGlass.textPrimary, fontWeight: 500 }}>
                Chapitre {displayedChapterIdx + 1} / {chapterCount}
              </span>
              {displayedChapterTitle && <span> · {displayedChapterTitle}</span>}
            </div>

            <div style={{ flexShrink: 0, color: readerGlass.textSecondary }}>
              <span>
                Page {pageInChapter + 1} / {totalPagesInChapter}
              </span>
              <span> · </span>
              <span style={{ color: readerGlass.textPrimary, fontWeight: 600 }}>
                {displayedPct} %
              </span>
            </div>
          </div>
        </div>
      </div>

      {/* Typography Settings Sheet */}
      <EPUBTypographySettingsSheet
        isOpen={isTypographyOpen}
        onClose={() => setIsTypographyOpen(false)}
      />

      {/* Navigation (Sommaire & Marque-pages) Sheet */}
      <ReaderNavigationSheet
        isOpen={navSheetState.open}
        onClose={() => setNavSheetState((s) => ({ ...s, open: false }))}
        initialTab={navSheetState.tab}
        theme={theme}
        bookFormat="epub"
        outlineItems={book.outline}
        bookmarks={bookBookmarks}
        currentChapterIndex={chapterIndex}
        onSelectOutline={(item: ReaderOutlineItem) => {
          if (item.chapterIndex !== undefined) {
            const targetChapter = Math.min(Math.max(item.chapterIndex, 0), chapterCount - 1);
            const frag = item.href ? resolveRelativeEpubHref(currentChapter?.href, item.href).fragment : null;
            if (targetChapter === chapterIndex) {
              if (frag) {
                navigateToFragmentInCurrentChapter(frag);
              } else {
                setPageInChapter(0);
              }
            } else {
              pendingFragmentRef.current = frag;
              desiredFractionRef.current = 0;
              landOnLastPageRef.current = false;
              setChapterIndex(targetChapter);
              setPageInChapter(0);
            }
          }
        }}
        onSelectBookmark={(bm: Bookmark) => {
          if (bm.chapterIndex !== undefined) {
            const targetChapter = Math.min(Math.max(bm.chapterIndex, 0), chapterCount - 1);
            const chapterFrac = Math.min(
              Math.max(bm.progressFraction * chapterCount - targetChapter, 0),
              1
            );
            navigateToChapterFraction(targetChapter, chapterFrac);
          } else {
            seekToGlobalProgress(bm.progressFraction);
          }
        }}
        onDeleteBookmark={(bmId) => removeBookmark(bmId)}
      />

      {/* Full-Text Book Search Sheet */}
      <BookSearchSheet
        isOpen={isSearchOpen}
        onClose={() => setIsSearchOpen(false)}
        book={book}
        theme={theme}
        onSelectResult={(result: BookSearchResult, q: string) => {
          if (result.chapterIndex !== undefined) {
            const targetChapter = chapters[result.chapterIndex];
            const ratio =
              targetChapter && targetChapter.plainText.length > 0
                ? result.matchIndex / targetChapter.plainText.length
                : 0;
            navigateToChapterFraction(result.chapterIndex, ratio);
          }
          setHighlightQuery(q);
          if (highlightTimerRef.current) window.clearTimeout(highlightTimerRef.current);
          highlightTimerRef.current = window.setTimeout(() => setHighlightQuery(null), 5000);
        }}
      />
    </div>
  );
}

function hudIconBtnStyle(color: string): React.CSSProperties {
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

// Keep reference to EDITORIAL_PALETTE connected cleanly
export const _EPUB_FALLBACK_BG = EDITORIAL_PALETTE.papier;
