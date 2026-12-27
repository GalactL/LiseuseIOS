export type AppTabId = 'bibliotheque' | 'sources' | 'statistiques' | 'reglages';

export const APP_TAB_ORDER: readonly AppTabId[] = [
  'bibliotheque',
  'sources',
  'statistiques',
  'reglages',
];

/**
 * Applies smooth asymptotic rubber-band resistance when dragging past
 * the first or last tab boundary `[minIndex, maxIndex]`.
 */
export function applyRubberBand(
  rawProgress: number,
  minIndex: number,
  maxIndex: number,
  factor = 0.28
): number {
  if (!Number.isFinite(rawProgress)) return minIndex;
  const safeFactor = Math.max(0, Number.isFinite(factor) ? factor : 0.28);

  if (rawProgress < minIndex) {
    const overshoot = minIndex - rawProgress;
    const damped = (overshoot * safeFactor) / (1 + overshoot * safeFactor);
    return minIndex - damped;
  }

  if (rawProgress > maxIndex) {
    const overshoot = rawProgress - maxIndex;
    const damped = (overshoot * safeFactor) / (1 + overshoot * safeFactor);
    return maxIndex + damped;
  }

  return rawProgress;
}

/**
 * Resolves the target tab index at the end of a horizontal screen swipe.
 * Commits to an adjacent tab when displacement reaches `>= 30%` of container width
 * OR horizontal flick velocity reaches `>= 0.35 px/ms`, clamped to `[0, count - 1]`.
 */
export function resolveSwipeTargetIndex(
  startIndex: number,
  deltaX: number,
  containerWidth: number,
  velocityPxPerMs: number,
  count: number
): number {
  if (count <= 1) return 0;

  const clampedStart = Math.min(Math.max(Math.round(startIndex), 0), count - 1);
  const safeWidth = Math.max(1, Number.isFinite(containerWidth) ? containerWidth : 1);
  const safeDelta = Number.isFinite(deltaX) ? deltaX : 0;
  const safeVelocity = Number.isFinite(velocityPxPerMs) ? velocityPxPerMs : 0;

  const meetsDistanceThreshold = Math.abs(safeDelta) >= safeWidth * 0.3;
  const meetsVelocityThreshold = Math.abs(safeVelocity) >= 0.35;

  if (!meetsDistanceThreshold && !meetsVelocityThreshold) {
    return clampedStart;
  }

  // Swiping left (negative deltaX) advances to the next tab (+1);
  // swiping right (positive deltaX) moves to the previous tab (-1).
  let step = 0;
  if (safeDelta < 0) {
    step = 1;
  } else if (safeDelta > 0) {
    step = -1;
  } else if (safeVelocity < 0) {
    step = 1;
  } else if (safeVelocity > 0) {
    step = -1;
  }

  return Math.min(Math.max(clampedStart + step, 0), count - 1);
}

/**
 * Maps a pointer X coordinate relative to the tab bar capsule onto a continuous
 * progress value in `[0, count - 1]`, aligned so each button center maps to its exact index.
 */
export function scrubProgressFromPointer(
  localX: number,
  barWidth: number,
  count: number
): number {
  if (count <= 1 || !Number.isFinite(barWidth) || barWidth <= 0) {
    return 0;
  }
  if (!Number.isFinite(localX)) {
    return 0;
  }
  const slotWidth = barWidth / count;
  const raw = (localX - slotWidth / 2) / slotWidth;
  return Math.min(Math.max(raw, 0), count - 1);
}

/**
 * Returns the nearest valid tab index in `[0, count - 1]` for a continuous progress value.
 */
export function nearestTabIndex(progress: number, count: number): number {
  if (count <= 1 || !Number.isFinite(progress)) return 0;
  return Math.min(Math.max(Math.round(progress), 0), count - 1);
}
