import React from 'react';
import { SFSymbol } from '../ios/SFSymbol';
import { useAppearanceTheme, useEffectiveReducedGlass } from '../store/useLiseuseStore';
import { GLASS_BLUR, GLASS_RADII } from '../tokens/liquidGlassTokens';
import type { Book } from '../types/models';

export interface BookCoverCardProps {
  book: Book;
  isCompact?: boolean;
  showBadges?: boolean;
  width?: number;
  height?: number;
}

/**
 * Tactile 2:3 book cover card with subtle spine sheen, elevated shadow,
 * typographic fallback, and frosted Liquid Glass badges.
 */
export function BookCoverCard({
  book,
  isCompact = false,
  showBadges = true,
  width,
  height,
}: BookCoverCardProps): React.ReactElement {
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();
  const cornerRadius = isCompact ? GLASS_RADII.coverCompact : GLASS_RADII.cover;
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
        border: `1px solid ${theme.coverEdgeBorder}`,
        boxShadow: isCompact ? theme.shadowCoverCompact : theme.shadowCover,
        flexShrink: 0,
        background: theme.coverFallbackGradient,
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
            background: theme.coverFallbackGradient,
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
              backgroundColor: theme.hairline,
            }}
          />
          <div
            style={{
              fontFamily: 'var(--font-ios-serif)',
              fontSize: isCompact ? 11 : 14,
              fontWeight: 500,
              lineHeight: 1.25,
              color: theme.textPrimary,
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
                fontSize: 11,
                lineHeight: 1.3,
                color: theme.textSecondary,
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

      {/* Subtle book spine sheen overlay across image and typographic covers */}
      <div
        aria-hidden="true"
        style={{
          position: 'absolute',
          inset: 0,
          pointerEvents: 'none',
          background:
            'linear-gradient(90deg, rgba(255,255,255,0.22) 0%, rgba(0,0,0,0.08) 3.5%, rgba(255,255,255,0.10) 6%, transparent 14%)',
        }}
      />

      {/* Top-right frosted circular favorite badge */}
      {showBadges && book.isFavorite && (
        <div
          className="lg-glass-nav"
          style={{
            position: 'absolute',
            top: isCompact ? 4 : 8,
            right: isCompact ? 4 : 8,
            width: isCompact ? 20 : 26,
            height: isCompact ? 20 : 26,
            borderRadius: '50%',
            backgroundColor: reducedGlass ? theme.reducedTransparencyNavBg : theme.glassNavBg,
            backdropFilter: reducedGlass ? 'none' : GLASS_BLUR.badge,
            WebkitBackdropFilter: reducedGlass ? 'none' : GLASS_BLUR.badge,
            border: `1px solid ${
              reducedGlass ? theme.reducedTransparencyBorder : theme.glassBorder
            }`,
            boxShadow: reducedGlass ? 'none' : theme.insetHighlight,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <SFSymbol
            name="star.fill"
            size={isCompact ? 10 : 12}
            color={theme.bookmarkGold}
            strokeWidth={1.6}
          />
        </div>
      )}

      {/* Bottom-right frosted EPUB/PDF pill */}
      {showBadges && (
        <div
          className="lg-glass-nav"
          style={{
            position: 'absolute',
            bottom: isCompact ? 4 : 8,
            right: isCompact ? 4 : 8,
            padding: '3px 7px',
            borderRadius: GLASS_RADII.pill,
            backgroundColor: reducedGlass ? theme.reducedTransparencyNavBg : theme.coverBadgeBg,
            backdropFilter: reducedGlass ? 'none' : GLASS_BLUR.badge,
            WebkitBackdropFilter: reducedGlass ? 'none' : GLASS_BLUR.badge,
            border: `1px solid ${
              reducedGlass ? theme.reducedTransparencyBorder : theme.coverBadgeBorder
            }`,
            color: theme.coverBadgeText,
            fontFamily: 'var(--font-ios-mono)',
            fontSize: 11,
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
