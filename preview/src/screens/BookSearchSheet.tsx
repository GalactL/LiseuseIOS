import React, { useMemo, useState } from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import { useEffectiveReducedGlass } from '../store/useLiseuseStore';
import type { ReadingThemeTokens } from '../tokens/editorialTokens';
import {
  GLASS_RADII,
  READER_GLASS_THEMES,
  getReaderGlassStyle,
} from '../tokens/liquidGlassTokens';
import type { Book } from '../types/models';
import {
  normalizeSearchQuery,
  searchInBook,
  type BookSearchResult,
} from '../utils/bookSearch';

export interface BookSearchSheetProps {
  isOpen: boolean;
  onClose: () => void;
  book: Book;
  theme: ReadingThemeTokens;
  onSelectResult: (result: BookSearchResult, query: string) => void;
}

/**
 * Exact 1:1 replica of `BookSearchSheet.swift`:
 * Live full-text search across EPUB chapters or PDF pages, count header, highlighted snippets.
 */
export function BookSearchSheet({
  isOpen,
  onClose,
  book,
  theme,
  onSelectResult,
}: BookSearchSheetProps): React.ReactElement | null {
  const [query, setQuery] = useState('');
  const reducedGlass = useEffectiveReducedGlass();
  const readerGlass = READER_GLASS_THEMES[theme.id];

  const normalized = normalizeSearchQuery(query);
  const results = useMemo(() => {
    if (!isOpen || !normalized) return [];
    return searchInBook(book, normalized);
  }, [isOpen, book, normalized]);

  if (!isOpen) return null;

  const highlightBg = readerGlass.isDark
    ? 'rgba(232, 184, 48, 0.36)'
    : 'rgba(232, 184, 48, 0.42)';

  const countText =
    results.length === 1 ? '1 résultat' : `${results.length} résultats`;

  return (
    <IOSBottomSheet isOpen={isOpen} onClose={onClose} title="Rechercher" theme={theme}>
      <div
        style={
          {
            display: 'flex',
            flexDirection: 'column',
            flex: 1,
            minHeight: 0,
            '--lg-focus-ring': readerGlass.accentText,
            '--lg-reader-fallback': readerGlass.reducedTransparencyBg,
            '--lg-reader-fallback-border': readerGlass.hairline,
          } as React.CSSProperties
        }
      >
        {/* Search Bar */}
        <div
          style={{
            padding: '10px 16px 12px',
            borderBottom: `1px solid ${readerGlass.hairline}`,
            flexShrink: 0,
          }}
        >
          <div
            className="lg-glass-reader"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 8,
              minHeight: 44,
              padding: '0 14px',
              borderRadius: GLASS_RADII.pill,
              ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
            }}
          >
            <SFSymbol name="magnifyingglass" size={16} color={readerGlass.textSecondary} />
            <input
              type="search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="Rechercher dans le livre…"
              aria-label="Rechercher dans le livre"
              autoFocus
              style={{
                flex: 1,
                minWidth: 0,
                border: 'none',
                outline: 'none',
                background: 'transparent',
                color: readerGlass.textPrimary,
                fontSize: 15,
                fontFamily: 'var(--font-ios-sans)',
              }}
            />
            {query.length > 0 && (
              <button
                type="button"
                className="lg-pressable"
                aria-label="Effacer la recherche"
                onClick={() => setQuery('')}
                style={{
                  width: 30,
                  height: 30,
                  borderRadius: GLASS_RADII.circleBtn,
                  border: 'none',
                  background: 'transparent',
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                  cursor: 'pointer',
                }}
              >
                <SFSymbol name="xmark.circle.fill" size={17} color={readerGlass.textSecondary} />
              </button>
            )}
          </div>
        </div>

        {/* Results Area */}
        {!normalized ? (
          <div
            style={{
              padding: '44px 24px',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
              gap: 10,
            }}
          >
            <SFSymbol name="magnifyingglass" size={28} color={readerGlass.textSecondary} />
            <div
              style={{
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 17,
                fontWeight: 500,
                color: readerGlass.textPrimary,
              }}
            >
              Rechercher dans ce livre
            </div>
            <div style={{ fontSize: 13.5, color: readerGlass.textSecondary, lineHeight: 1.45 }}>
              Saisissez un mot ou une expression pour retrouver un passage.
            </div>
          </div>
        ) : results.length === 0 ? (
          <div
            style={{
              padding: '44px 24px',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
              gap: 10,
            }}
          >
            <SFSymbol name="magnifyingglass" size={28} color={readerGlass.textSecondary} />
            <div
              style={{
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 17,
                fontWeight: 500,
                color: readerGlass.textPrimary,
              }}
            >
              Aucun résultat
            </div>
            <div style={{ fontSize: 13.5, color: readerGlass.textSecondary, lineHeight: 1.45 }}>
              Aucun passage ne correspond à cette recherche.
            </div>
          </div>
        ) : (
          <div style={{ paddingBottom: 20 }}>
            <div
              style={{
                padding: '12px 16px 8px',
                fontSize: 11.5,
                fontWeight: 600,
                textTransform: 'uppercase',
                letterSpacing: '0.04em',
                color: readerGlass.textSecondary,
              }}
            >
              {countText}
            </div>
            {results.map((res) => (
              <div key={res.id}>
                <button
                  type="button"
                  onClick={() => {
                    onSelectResult(res, normalized);
                    onClose();
                  }}
                  style={{
                    width: '100%',
                    padding: '12px 16px',
                    border: 'none',
                    background: 'transparent',
                    textAlign: 'left',
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 6,
                    cursor: 'pointer',
                  }}
                >
                  <span
                    className="lg-glass-reader"
                    style={{
                      alignSelf: 'flex-start',
                      padding: '3px 9px',
                      borderRadius: GLASS_RADII.pill,
                      ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
                      fontSize: 11.5,
                      fontWeight: 600,
                      color: readerGlass.textPrimary,
                    }}
                  >
                    {res.locationLabel}
                  </span>
                  <div
                    style={{
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: 14,
                      lineHeight: 1.45,
                      color: readerGlass.textSecondary,
                    }}
                  >
                    <span>{res.excerptBefore}</span>
                    <mark
                      style={{
                        backgroundColor: highlightBg,
                        color: readerGlass.textPrimary,
                        fontWeight: 600,
                        borderRadius: 3,
                        padding: '0 2px',
                      }}
                    >
                      {res.matchedText}
                    </mark>
                    <span>{res.excerptAfter}</span>
                  </div>
                </button>
                <div
                  style={{
                    height: 1,
                    backgroundColor: readerGlass.hairline,
                    marginLeft: 16,
                  }}
                />
              </div>
            ))}
          </div>
        )}
      </div>
    </IOSBottomSheet>
  );
}
