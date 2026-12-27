import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useAppearanceTheme, useEffectiveReducedGlass } from '../store/useLiseuseStore';
import type { ReadingThemeTokens } from '../tokens/editorialTokens';
import {
  GLASS_MOTION,
  GLASS_RADII,
  READER_GLASS_THEMES,
  getGlassSurfaceStyle,
  getReaderGlassStyle,
} from '../tokens/liquidGlassTokens';
import { useIPhoneOverlayPortal } from './IPhoneFrame';
import { useModalAccessibility } from './useModalAccessibility';

export interface IOSBottomSheetProps {
  isOpen: boolean;
  onClose: () => void;
  title: string;
  leadingAction?: React.ReactNode;
  trailingAction?: React.ReactNode;
  theme?: ReadingThemeTokens;
  maxHeightPercent?: number;
  children: React.ReactNode;
}

/**
 * Authentic iOS Liquid Glass `.sheet` modal rising from the bottom of the iPhone viewport
 * with drag grabber pill, downward swipe-to-dismiss gesture, and Escape key support.
 */
export function IOSBottomSheet({
  isOpen,
  onClose,
  title,
  leadingAction,
  trailingAction,
  theme,
  maxHeightPercent = 90,
  children,
}: IOSBottomSheetProps): React.ReactElement | React.ReactPortal | null {
  const appTheme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();
  const portalTarget = useIPhoneOverlayPortal();
  const [dragY, setDragY] = useState(0);
  const [isDragging, setIsDragging] = useState(false);
  const startRef = useRef<{ y: number; time: number } | null>(null);
  const dialogRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (!isOpen) return;
    setDragY(0);
    setIsDragging(false);
  }, [isOpen]);

  useModalAccessibility({ isOpen, onClose, containerRef: dialogRef });

  if (!isOpen) return null;

  const readerGlass = theme ? READER_GLASS_THEMES[theme.id] : null;
  const surfaceStyle = readerGlass
    ? getReaderGlassStyle(readerGlass, 'sheet', reducedGlass)
    : getGlassSurfaceStyle(appTheme, 'elevated', reducedGlass);
  const { border: surfaceBorder, ...sheetSurfaceRest } = surfaceStyle;
  const surfaceClassName = readerGlass ? 'lg-glass-reader' : 'lg-glass-elevated';
  const fg = readerGlass ? readerGlass.textPrimary : appTheme.textPrimary;
  const hairline = readerGlass ? readerGlass.hairline : appTheme.hairline;
  const scrimBg = readerGlass ? readerGlass.scrimBg : appTheme.scrimBg;
  const grabberColor = readerGlass ? readerGlass.grabber : appTheme.grabber;
  const closeColor = readerGlass ? readerGlass.accentText : appTheme.accentText;

  const handleHeaderPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    // Allow interactive buttons inside header to click normally
    if ((e.target as HTMLElement).closest('button, input, select')) return;
    startRef.current = { y: e.clientY, time: Date.now() };
    setIsDragging(true);
    e.currentTarget.setPointerCapture?.(e.pointerId);
  };

  const handleHeaderPointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!startRef.current) return;
    const dy = Math.max(0, e.clientY - startRef.current.y);
    setDragY(dy);
  };

  const handleHeaderPointerEnd = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!startRef.current) return;
    const dy = Math.max(0, e.clientY - startRef.current.y);
    const elapsed = Math.max(1, Date.now() - startRef.current.time);
    const velocity = dy / elapsed;

    startRef.current = null;
    setIsDragging(false);
    e.currentTarget.releasePointerCapture?.(e.pointerId);

    if (dy > 85 || (dy > 32 && velocity > 0.5)) {
      onClose();
    } else {
      setDragY(0);
    }
  };

  const overlay = (
    <div
      ref={dialogRef}
      tabIndex={-1}
      role="dialog"
      aria-modal="true"
      aria-label={title}
      style={{
        position: 'absolute',
        inset: 0,
        zIndex: 55,
        display: 'flex',
        flexDirection: 'column',
        justifyContent: 'flex-end',
      }}
    >
      {/* Dimmed backdrop */}
      <div
        aria-hidden="true"
        onClick={onClose}
        style={{
          position: 'absolute',
          inset: 0,
          backgroundColor: scrimBg,
          animation: 'iosFadeIn 180ms ease',
        }}
      />

      {/* Sheet container */}
      <div
        className={surfaceClassName}
        style={
          {
            position: 'relative',
            zIndex: 1,
            width: '100%',
            maxHeight: `${maxHeightPercent}%`,
            ...sheetSurfaceRest,
            borderTop: surfaceBorder,
            borderLeft: surfaceBorder,
            borderRight: surfaceBorder,
            borderBottom: 'none',
            color: fg,
            borderTopLeftRadius: GLASS_RADII.sheet,
            borderTopRightRadius: GLASS_RADII.sheet,
            display: 'flex',
            flexDirection: 'column',
            overflow: 'hidden',
            transform: `translateY(${dragY}px)`,
            transition: isDragging ? 'none' : `transform ${GLASS_MOTION.sheetSpring}`,
            animation:
              dragY === 0 && !isDragging
                ? `iosSheetRise ${GLASS_MOTION.sheetSpring}`
                : undefined,
            ...(readerGlass
              ? {
                  '--lg-reader-fallback': readerGlass.reducedTransparencyBg,
                  '--lg-reader-fallback-border': readerGlass.hairline,
                }
              : {}),
          } as React.CSSProperties
        }
      >
        {/* Drag grabber + inline navigation bar */}
        <div
          onPointerDown={handleHeaderPointerDown}
          onPointerMove={handleHeaderPointerMove}
          onPointerUp={handleHeaderPointerEnd}
          onPointerCancel={handleHeaderPointerEnd}
          style={{
            paddingTop: 8,
            paddingBottom: 10,
            paddingLeft: 12,
            paddingRight: 12,
            borderBottom: `1px solid ${hairline}`,
            cursor: 'grab',
            flexShrink: 0,
            touchAction: 'none',
          }}
        >
          <div
            aria-hidden="true"
            style={{
              width: 36,
              height: 5,
              borderRadius: 999,
              backgroundColor: grabberColor,
              margin: '0 auto 8px',
            }}
          />
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: 'minmax(72px, auto) 1fr minmax(72px, auto)',
              alignItems: 'center',
              gap: 6,
              minHeight: 34,
            }}
          >
            <div style={{ justifySelf: 'start' }}>{leadingAction}</div>
            <h2
              style={{
                margin: 0,
                fontSize: 16,
                fontWeight: 600,
                textAlign: 'center',
                color: fg,
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              {title}
            </h2>
            <div style={{ justifySelf: 'end' }}>
              {trailingAction ?? (
                <button
                  type="button"
                  className="lg-pressable"
                  onClick={onClose}
                  style={{
                    background: 'none',
                    border: 'none',
                    padding: '6px 8px',
                    fontSize: 15,
                    fontWeight: 600,
                    color: closeColor,
                    cursor: 'pointer',
                  }}
                >
                  Fermer
                </button>
              )}
            </div>
          </div>
        </div>

        {/* Scrollable Sheet Body */}
        <div
          className="ios-scroll"
          style={{
            flex: 1,
            display: 'flex',
            flexDirection: 'column',
            minHeight: 0,
          }}
        >
          {children}
        </div>
      </div>
    </div>
  );

  return portalTarget ? createPortal(overlay, portalTarget) : overlay;
}
