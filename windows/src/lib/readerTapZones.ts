export type ReaderClickAction = 'previous' | 'toggleHUD' | 'next';

export interface ReaderTapControllerOptions {
  doubleTapWindowMs?: number;
  maxDoubleTapDistancePx?: number;
  now?: () => number;
}

export interface ReaderTapController {
  resolve(
    point: { x: number; y: number },
    rectLeft: number,
    rectWidth: number
  ): ReaderClickAction | 'none';
  cancel(): void;
}

export type EpubScreenScrollStep =
  | { kind: 'scroll'; nextScrollTop: number }
  | { kind: 'nextChapter' }
  | { kind: 'previousChapter' };

const INTERACTIVE_READER_SELECTOR = [
  'a[href]',
  'button',
  'input',
  'select',
  'textarea',
  'summary',
  'label',
  'audio[controls]',
  'video[controls]',
  '[role="button"]',
  '[role="link"]',
  '[contenteditable="true"]',
  '.reader-hud-top',
  '.reader-hud-bottom',
  '.drawer-scrim',
  '.sync-conflict-banner',
  '.sync-revert-toast',
].join(', ');

const EPUB_BOUNDARY_TOLERANCE_PX = 4;

export function resolveReaderClickZone(
  clientX: number,
  rectLeft: number,
  rectWidth: number
): ReaderClickAction {
  if (
    !Number.isFinite(clientX) ||
    !Number.isFinite(rectLeft) ||
    !Number.isFinite(rectWidth) ||
    rectWidth <= 0
  ) {
    return 'toggleHUD';
  }
  const ratio = (clientX - rectLeft) / rectWidth;
  if (ratio < 0.25) {
    return 'previous';
  }
  if (ratio > 0.75) {
    return 'next';
  }
  return 'toggleHUD';
}

export function createReaderTapController(
  options?: ReaderTapControllerOptions
): ReaderTapController {
  const doubleTapWindowMs = options?.doubleTapWindowMs ?? 250;
  const maxDoubleTapDistancePx = options?.maxDoubleTapDistancePx ?? 44;
  const now = options?.now ?? (() => Date.now());

  let lastCenterTap: { x: number; y: number; timestamp: number } | null = null;

  return {
    resolve(point, rectLeft, rectWidth) {
      const zone = resolveReaderClickZone(point.x, rectLeft, rectWidth);
      if (zone === 'previous' || zone === 'next') {
        lastCenterTap = null;
        return zone;
      }

      const currentTime = now();
      if (lastCenterTap !== null) {
        const elapsed = currentTime - lastCenterTap.timestamp;
        const distance = Math.hypot(point.x - lastCenterTap.x, point.y - lastCenterTap.y);
        if (
          elapsed >= 0 &&
          elapsed <= doubleTapWindowMs &&
          distance <= maxDoubleTapDistancePx
        ) {
          lastCenterTap = null;
          return 'none';
        }
      }

      lastCenterTap = { x: point.x, y: point.y, timestamp: currentTime };
      return 'toggleHUD';
    },

    cancel() {
      lastCenterTap = null;
    },
  };
}

export function isInteractiveReaderTarget(target: EventTarget | null): boolean {
  if (!target) {
    return false;
  }

  let element: Element | null = null;
  if (typeof Element !== 'undefined' && target instanceof Element) {
    element = target;
  } else if (typeof target === 'object' && 'parentElement' in target) {
    const parent = (target as { parentElement: Element | null }).parentElement;
    if (parent && typeof Element !== 'undefined' && parent instanceof Element) {
      element = parent;
    }
  }

  if (!element || typeof element.closest !== 'function') {
    return false;
  }

  return element.closest(INTERACTIVE_READER_SELECTOR) !== null;
}

export function hasActiveTextSelection(): boolean {
  if (typeof window === 'undefined') {
    return false;
  }
  return (window.getSelection()?.toString().trim().length ?? 0) > 0;
}

export function isViewportScrollbarPoint(
  viewport: Pick<
    HTMLElement,
    'getBoundingClientRect' | 'clientLeft' | 'clientTop' | 'clientWidth' | 'clientHeight'
  >,
  clientX: number,
  clientY: number
): boolean {
  const rect = viewport.getBoundingClientRect();
  if (
    viewport.clientWidth > 0 &&
    (clientX < rect.left + viewport.clientLeft ||
      clientX >= rect.left + viewport.clientLeft + viewport.clientWidth)
  ) {
    return true;
  }
  if (
    viewport.clientHeight > 0 &&
    (clientY < rect.top + viewport.clientTop ||
      clientY >= rect.top + viewport.clientTop + viewport.clientHeight)
  ) {
    return true;
  }
  return false;
}

export function isPointerDrag(
  start: { x: number; y: number } | null,
  end: { x: number; y: number },
  maxDistancePx = 6
): boolean {
  if (!start) {
    return false;
  }
  return Math.hypot(end.x - start.x, end.y - start.y) > maxDistancePx;
}

export function computeEpubScreenScrollStep(
  scrollTop: number,
  clientHeight: number,
  scrollHeight: number,
  direction: -1 | 1
): EpubScreenScrollStep {
  const maxScroll = Math.max(0, scrollHeight - clientHeight);
  const step = Math.max(80, Math.round(clientHeight * 0.88));

  if (direction === 1) {
    if (
      maxScroll <= EPUB_BOUNDARY_TOLERANCE_PX ||
      scrollTop >= maxScroll - EPUB_BOUNDARY_TOLERANCE_PX
    ) {
      return { kind: 'nextChapter' };
    }
    return {
      kind: 'scroll',
      nextScrollTop: Math.min(maxScroll, scrollTop + step),
    };
  }

  if (scrollTop <= EPUB_BOUNDARY_TOLERANCE_PX) {
    return { kind: 'previousChapter' };
  }
  return {
    kind: 'scroll',
    nextScrollTop: Math.max(0, scrollTop - step),
  };
}
