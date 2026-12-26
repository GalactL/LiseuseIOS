import React, { useEffect, useRef, useState } from 'react';
import { useAppearanceTheme } from '../store/useLiseuseStore';

export interface IOSNavigationStackProps {
  rootView: React.ReactNode;
  pushedView: React.ReactNode | null;
  onPop: () => void;
}

/**
 * Authentic iOS NavigationStack with slide-in push/pop transitions and
 * interactive left-edge pointer drag-to-go-back gesture (24px edge zone).
 */
export function IOSNavigationStack({
  rootView,
  pushedView,
  onPop,
}: IOSNavigationStackProps): React.ReactElement {
  const theme = useAppearanceTheme();
  const containerRef = useRef<HTMLDivElement | null>(null);
  const rootViewRef = useRef<HTMLDivElement | null>(null);
  const dragStartRef = useRef<{ x: number; time: number; width: number } | null>(null);
  const [dragOffsetX, setDragOffsetX] = useState(0);
  const [isDragging, setIsDragging] = useState(false);

  const isPushed = pushedView !== null;

  useEffect(() => {
    const el = rootViewRef.current;
    if (!el) return;
    if (isPushed) {
      el.setAttribute('inert', '');
      if (document.activeElement instanceof HTMLElement && el.contains(document.activeElement)) {
        document.activeElement.blur();
      }
    } else {
      el.removeAttribute('inert');
    }
  }, [isPushed]);

  const handlePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!isPushed) return;
    const rect = containerRef.current?.getBoundingClientRect();
    if (!rect) return;
    const localX = e.clientX - rect.left;
    if (localX <= 24) {
      dragStartRef.current = { x: e.clientX, time: Date.now(), width: rect.width };
      setIsDragging(true);
      e.currentTarget.setPointerCapture?.(e.pointerId);
    }
  };

  const handlePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const start = dragStartRef.current;
    if (!start) return;
    const delta = Math.max(0, e.clientX - start.x);
    setDragOffsetX(delta);
  };

  const finishDrag = (e: React.PointerEvent<HTMLDivElement>) => {
    const start = dragStartRef.current;
    if (!start) return;
    const delta = Math.max(0, e.clientX - start.x);
    const elapsed = Math.max(1, Date.now() - start.time);
    const velocity = delta / elapsed; // px per ms

    dragStartRef.current = null;
    setIsDragging(false);
    setDragOffsetX(0);
    e.currentTarget.releasePointerCapture?.(e.pointerId);

    if (delta > start.width * 0.3 || (delta > 36 && velocity > 0.45)) {
      onPop();
    }
  };

  const containerWidth = containerRef.current?.clientWidth || 393;
  const dragFraction = isPushed ? Math.min(1, dragOffsetX / Math.max(1, containerWidth)) : 0;

  return (
    <div
      ref={containerRef}
      style={{
        position: 'relative',
        flex: 1,
        width: '100%',
        height: '100%',
        overflow: 'hidden',
        backgroundColor: theme.canvasBg,
        backgroundImage: theme.canvasHalos,
      }}
    >
      {/* Root View with subtle parallax dimming when a pushed view is active */}
      <div
        ref={rootViewRef}
        data-testid="ios-navigation-root"
        aria-hidden={isPushed}
        style={{
          position: 'absolute',
          inset: 0,
          display: 'flex',
          flexDirection: 'column',
          transform: isPushed
            ? `translateX(${Math.round((-1 + dragFraction) * 28)}%)`
            : 'translateX(0%)',
          transition: isDragging ? 'none' : 'transform 280ms cubic-bezier(0.22, 1, 0.36, 1)',
          pointerEvents: isPushed ? 'none' : 'auto',
          visibility: isPushed ? 'hidden' : 'visible',
        }}
      >
        {rootView}
        {isPushed && (
          <div
            aria-hidden="true"
            style={{
              position: 'absolute',
              inset: 0,
              backgroundColor: `rgba(0, 0, 0, ${(0.12 * (1 - dragFraction)).toFixed(3)})`,
              pointerEvents: 'none',
            }}
          />
        )}
      </div>

      {/* Pushed View */}
      {isPushed && (
        <div
          data-testid="ios-pushed-view"
          onPointerDown={handlePointerDown}
          onPointerMove={handlePointerMove}
          onPointerUp={finishDrag}
          onPointerCancel={finishDrag}
          style={{
            position: 'absolute',
            inset: 0,
            display: 'flex',
            flexDirection: 'column',
            backgroundColor: theme.canvasBg,
            backgroundImage: theme.canvasHalos,
            transform: `translateX(${dragOffsetX}px)`,
            transition: isDragging ? 'none' : 'transform 280ms cubic-bezier(0.22, 1, 0.36, 1)',
            boxShadow:
              theme.mode === 'dark'
                ? '-8px 0 28px rgba(0, 0, 0, 0.48)'
                : '-8px 0 24px rgba(15, 23, 42, 0.16)',
            zIndex: 10,
            touchAction: 'pan-y',
          }}
        >
          {pushedView}
        </div>
      )}
    </div>
  );
}
