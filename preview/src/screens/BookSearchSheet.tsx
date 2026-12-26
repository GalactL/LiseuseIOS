import React, { useMemo, useState } from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import type { ReadingThemeTokens } from '../tokens/editorialTokens';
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

  const normalized = normalizeSearchQuery(query);
  const results = useMemo(() => {
    if (!isOpen || !normalized) return [];
    return searchInBook(book, normalized);
  }, [isOpen, book, normalized]);

  if (!isOpen) return null;

  const highlightBg = theme.isDark
    ? 'rgba(232, 184, 48, 0.36)'
    : 'rgba(232, 184, 48, 0.42)';

  const countText =
    results.length === 1 ? '1 résultat' : `${results.length} résultats`;

  return (
    <IOSBottomSheet isOpen={isOpen} onClose={onClose} title="Rechercher" theme={theme}>
      {/* Search Bar */}
      <div
        style={{
          padding: '10px 16px 12px',
          borderBottom: `1px solid ${theme.border}`,
          flexShrink: 0,
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 8,
            minHeight: 44,
            padding: '0 12px',
            borderRadius: 12,
            backgroundColor: theme.cardBackground,
            border: `1px solid ${theme.border}`,
          }}
        >
          <SFSymbol name="magnifyingglass" size={16} color={theme.secondary} />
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
              color: theme.foreground,
              fontSize: 15,
              fontFamily: 'var(--font-ios-sans)',
            }}
          />
          {query.length > 0 && (
            <button
              type="button"
              aria-label="Effacer la recherche"
              onClick={() => setQuery('')}
              style={{
                width: 30,
                height: 30,
                border: 'none',
                background: 'transparent',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center',
                cursor: 'pointer',
              }}
            >
              <SFSymbol name="xmark.circle.fill" size={17} color={theme.secondary} />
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
          <SFSymbol name="magnifyingglass" size={28} color={theme.secondary} />
          <div
            style={{
              fontFamily: 'var(--font-ios-serif)',
              fontSize: 17,
              fontWeight: 500,
              color: theme.foreground,
            }}
          >
            Rechercher dans ce livre
          </div>
          <div style={{ fontSize: 13.5, color: theme.secondary, lineHeight: 1.45 }}>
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
          <SFSymbol name="magnifyingglass" size={28} color={theme.secondary} />
          <div
            style={{
              fontFamily: 'var(--font-ios-serif)',
              fontSize: 17,
              fontWeight: 500,
              color: theme.foreground,
            }}
          >
            Aucun résultat
          </div>
          <div style={{ fontSize: 13.5, color: theme.secondary, lineHeight: 1.45 }}>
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
              color: theme.secondary,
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
                  style={{
                    alignSelf: 'flex-start',
                    padding: '3px 8px',
                    borderRadius: 999,
                    backgroundColor: theme.cardBackground,
                    border: `1px solid ${theme.border}`,
                    fontSize: 11.5,
                    fontWeight: 600,
                    color: theme.foreground,
                  }}
                >
                  {res.locationLabel}
                </span>
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 14,
                    lineHeight: 1.45,
                    color: theme.secondary,
                  }}
                >
                  <span>{res.excerptBefore}</span>
                  <mark
                    style={{
                      backgroundColor: highlightBg,
                      color: theme.foreground,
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
                  backgroundColor: theme.border,
                  marginLeft: 16,
                  opacity: 0.75,
                }}
              />
            </div>
          ))}
        </div>
      )}
    </IOSBottomSheet>
  );
}
