export const DEFAULT_DOUBLE_TAP_WINDOW_MS = 150;
export const DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX = 44;

export type ReaderTapAction = 'prev' | 'next' | 'toggleHUD' | 'none';

export interface ReaderTapInput {
  x: number;
  y: number;
  containerWidth: number;
  isZoomed?: boolean;
}

export type ReaderTimerHandle = ReturnType<typeof setTimeout> | number;

export interface ReaderTapResolverOptions {
  doubleTapWindowMs?: number;
  maxDistancePx?: number;
  onAction: (action: ReaderTapAction) => void;
  setTimer?: (callback: () => void, delayMs: number) => ReaderTimerHandle;
  clearTimer?: (handle: ReaderTimerHandle) => void;
  now?: () => number;
}

export interface ReaderTapResolver {
  registerTap: (input: ReaderTapInput) => void;
  cancel: () => void;
}

interface PendingTap {
  x: number;
  y: number;
  timestamp: number;
  action: ReaderTapAction;
}

function resolveZoneAction(
  x: number,
  containerWidth: number,
  isZoomed: boolean
): ReaderTapAction {
  if (isZoomed || !Number.isFinite(containerWidth) || containerWidth <= 0) {
    return 'none';
  }
  const relX = x / containerWidth;
  if (relX < 0.25) return 'prev';
  if (relX > 0.75) return 'next';
  return 'none';
}

export function createReaderTapResolver(
  options: ReaderTapResolverOptions
): ReaderTapResolver {
  const doubleTapWindowMs =
    options.doubleTapWindowMs ?? DEFAULT_DOUBLE_TAP_WINDOW_MS;
  const maxDistancePx =
    options.maxDistancePx ?? DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX;
  const setTimer =
    options.setTimer ??
    ((cb: () => void, ms: number) => globalThis.setTimeout(cb, ms));
  const clearTimer =
    options.clearTimer ??
    ((handle: ReaderTimerHandle) =>
      globalThis.clearTimeout(handle as ReturnType<typeof setTimeout>));
  const now = options.now ?? (() => Date.now());
  const { onAction } = options;

  let pendingTap: PendingTap | null = null;
  let pendingTimer: ReaderTimerHandle | null = null;

  const clearPendingTimer = () => {
    if (pendingTimer !== null) {
      clearTimer(pendingTimer);
      pendingTimer = null;
    }
  };

  const cancel = () => {
    clearPendingTimer();
    pendingTap = null;
  };

  const registerTap = ({
    x,
    y,
    containerWidth,
    isZoomed = false,
  }: ReaderTapInput) => {
    const timestamp = now();

    if (pendingTap !== null) {
      const elapsed = timestamp - pendingTap.timestamp;
      const distance = Math.hypot(x - pendingTap.x, y - pendingTap.y);

      if (elapsed <= doubleTapWindowMs && distance <= maxDistancePx) {
        clearPendingTimer();
        pendingTap = null;
        onAction('toggleHUD');
        return;
      }

      // Previous pending tap cannot form a double-tap: flush its single-tap zone action first
      const previousAction = pendingTap.action;
      clearPendingTimer();
      pendingTap = null;
      onAction(previousAction);
    }

    const action = resolveZoneAction(x, containerWidth, Boolean(isZoomed));
    pendingTap = { x, y, timestamp, action };
    pendingTimer = setTimer(() => {
      const flushed = pendingTap;
      pendingTimer = null;
      pendingTap = null;
      if (flushed) {
        onAction(flushed.action);
      }
    }, doubleTapWindowMs);
  };

  return { registerTap, cancel };
}
