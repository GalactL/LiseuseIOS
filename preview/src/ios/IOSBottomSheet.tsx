import React, { useEffect, useRef, useState } from 'react';
import { EDITORIAL_PALETTE, type ReadingThemeTokens } from '../tokens/editorialTokens';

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
 * Authentic iOS 18 `.sheet` modal rising from the bottom of the iPhone viewport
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
}: IOSBottomSheetProps): React.ReactElement | null {
  const [dragY, setDragY] = useState(0);
  const [isDragging, setIsDragging] = useState(false);
  const startRef = useRef<{ y: number; time: number } | null>(null);

  useEffect(() => {
    if (!isOpen) return;
    setDragY(0);
    setIsDragging(false);

    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isOpen, onClose]);

  if (!isOpen) return null;

  const bg = theme ? theme.background : EDITORIAL_PALETTE.papier;
  const fg = theme ? theme.foreground : EDITORIAL_PALETTE.encre;
  const border = theme ? theme.border : EDITORIAL_PALETTE.bordure;
  const grabberColor = theme?.isDark
    ? 'rgba(237, 234, 226, 0.34)'
    : 'rgba(28, 27, 24, 0.22)';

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

  return (
    <div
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
          backgroundColor: 'rgba(0, 0, 0, 0.42)',
          animation: 'iosFadeIn 180ms ease',
        }}
      />

      {/* Sheet container */}
      <div
        style={{
          position: 'relative',
          zIndex: 1,
          width: '100%',
          maxHeight: `${maxHeightPercent}%`,
          backgroundColor: bg,
          color: fg,
          borderTopLeftRadius: 20,
          borderTopRightRadius: 20,
          boxShadow: '0 -12px 36px rgba(0, 0, 0, 0.24)',
          display: 'flex',
          flexDirection: 'column',
          overflow: 'hidden',
          transform: `translateY(${dragY}px)`,
          transition: isDragging ? 'none' : 'transform 260ms cubic-bezier(0.22, 1, 0.36, 1)',
          animation: dragY === 0 && !isDragging ? 'iosSheetRise 260ms cubic-bezier(0.22, 1, 0.36, 1)' : undefined,
        }}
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
            borderBottom: `1px solid ${border}`,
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
                  onClick={onClose}
                  style={{
                    background: 'none',
                    border: 'none',
                    padding: '6px 8px',
                    fontSize: 15,
                    fontWeight: 600,
                    color: fg,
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
}
