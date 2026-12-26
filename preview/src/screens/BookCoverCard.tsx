import React from 'react';
import { SFSymbol } from '../ios/SFSymbol';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import type { Book } from '../types/models';

export interface BookCoverCardProps {
  book: Book;
  isCompact?: boolean;
  showBadges?: boolean;
  width?: number;
  height?: number;
}

/**
 * Exact 1:1 replica of `BookCoverView.swift`:
 * 2:3 cover, rounded 8px (6px compact), Papier->Sépia typographic fallback with vertical spine line,
 * circular favorite star badge top-right, dark format pill bottom-right.
 */
export function BookCoverCard({
  book,
  isCompact = false,
  showBadges = true,
  width,
  height,
}: BookCoverCardProps): React.ReactElement {
  const cornerRadius = isCompact ? 6 : 8;
  const formatLabel = book.format.toUpperCase();

  return (
    <div
      aria-hidden="true"
      style={{
        position: 'relative',
        width: width ?? '100%',
        height: height ?? undefined,
        aspectRatio: width && height ? undefined : '2 / 3',
        borderRadius: cornerRadius,
        overflow: 'hidden',
        border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
        boxShadow: isCompact
          ? '0 1px 3px rgba(28, 27, 24, 0.08)'
          : '0 3px 8px rgba(28, 27, 24, 0.09)',
        flexShrink: 0,
        backgroundColor: EDITORIAL_PALETTE.sepia,
      }}
    >
      {book.coverDataUrl ? (
        <img
          src={book.coverDataUrl}
          alt=""
          draggable={false}
          style={{
            width: '100%',
            height: '100%',
            objectFit: 'cover',
            display: 'block',
          }}
        />
      ) : (
        <div
          style={{
            position: 'relative',
            width: '100%',
            height: '100%',
            background: `linear-gradient(135deg, ${EDITORIAL_PALETTE.papier} 0%, ${EDITORIAL_PALETTE.sepia} 100%)`,
            paddingTop: isCompact ? 6 : 14,
            paddingLeft: isCompact ? 10 : 18,
            paddingRight: isCompact ? 6 : 12,
            paddingBottom: isCompact ? 6 : 28,
            display: 'flex',
            flexDirection: 'column',
            gap: isCompact ? 3 : 6,
          }}
        >
          {/* Subtle vertical book spine hairline */}
          <div
            style={{
              position: 'absolute',
              top: 0,
              bottom: 0,
              left: isCompact ? 5 : 10,
              width: 1,
              backgroundColor: 'rgba(28, 27, 24, 0.12)',
            }}
          />
          <div
            style={{
              fontFamily: 'var(--font-ios-serif)',
              fontSize: isCompact ? 9.5 : 14,
              fontWeight: 500,
              lineHeight: 1.25,
              color: EDITORIAL_PALETTE.encre,
              display: '-webkit-box',
              WebkitLineClamp: isCompact ? 3 : 4,
              WebkitBoxOrient: 'vertical',
              overflow: 'hidden',
            }}
          >
            {book.title}
          </div>
          {!isCompact && book.author && (
            <div
              style={{
                fontSize: 10.5,
                lineHeight: 1.3,
                color: EDITORIAL_PALETTE.pierre,
                display: '-webkit-box',
                WebkitLineClamp: 2,
                WebkitBoxOrient: 'vertical',
                overflow: 'hidden',
              }}
            >
              {book.author}
            </div>
          )}
        </div>
      )}

      {/* Top-right circular favorite badge */}
      {showBadges && book.isFavorite && (
        <div
          style={{
            position: 'absolute',
            top: isCompact ? 4 : 8,
            right: isCompact ? 4 : 8,
            width: isCompact ? 19 : 24,
            height: isCompact ? 19 : 24,
            borderRadius: '50%',
            backgroundColor: 'rgba(250, 248, 244, 0.94)',
            border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <SFSymbol
            name="star.fill"
            size={isCompact ? 9 : 11}
            color={EDITORIAL_PALETTE.encre}
            strokeWidth={1.6}
          />
        </div>
      )}

      {/* Bottom-right dark EPUB/PDF pill */}
      {showBadges && (
        <div
          style={{
            position: 'absolute',
            bottom: isCompact ? 4 : 8,
            right: isCompact ? 4 : 8,
            padding: isCompact ? '2px 5px' : '2.5px 7px',
            borderRadius: 999,
            backgroundColor: 'rgba(28, 27, 24, 0.90)',
            color: EDITORIAL_PALETTE.papier,
            fontFamily: 'var(--font-ios-mono)',
            fontSize: isCompact ? 9 : 10,
            fontWeight: 600,
            letterSpacing: '0.03em',
            lineHeight: 1.2,
          }}
        >
          {formatLabel}
        </div>
      )}
    </div>
  );
}
