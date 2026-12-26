import React, { useMemo, useRef, useState } from 'react';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { SFSymbol } from '../ios/SFSymbol';
import { useModalAccessibility } from '../ios/useModalAccessibility';
import { useAppearanceTheme, useLiseuseStore } from '../store/useLiseuseStore';
import {
  getGlassSurfaceStyle,
  GLASS_RADII,
  type LiquidGlassThemeTokens,
} from '../tokens/liquidGlassTokens';
import {
  computeProgressPercentage,
  filterLibraryBooks,
  LIBRARY_STATUS_FILTER_LABELS,
  LIBRARY_STATUS_FILTER_ORDER,
  READING_STATUS_LABELS,
  type Book,
  type LibraryDisplayMode,
  type LibraryStatusFilter,
  type ReadingStatus,
} from '../types/models';
import { BookCoverCard } from './BookCoverCard';
import { BookEditSheet } from './BookEditSheet';
import { ShelvesManagementSheet } from './ShelvesManagementSheet';

export interface LibraryScreenProps {
  safeAreaTop: number;
  onTriggerLocalImport: () => void;
}

const STATUS_MENU_OPTIONS: readonly ReadingStatus[] = ['toRead', 'reading', 'finished'];

/**
 * iOS Liquid Glass Library screen preserving exact `LibraryView.swift` functionality.
 */
export function LibraryScreen({
  safeAreaTop,
  onTriggerLocalImport,
}: LibraryScreenProps): React.ReactElement {
  const { state, openBook, toggleFavorite, setBookStatus, deleteBook } = useLiseuseStore();
  const theme = useAppearanceTheme();

  const [displayMode, setDisplayMode] = useState<LibraryDisplayMode>('grid');
  const [selectedFilter, setSelectedFilter] = useState<LibraryStatusFilter>('all');
  const [selectedShelfId, setSelectedShelfId] = useState<string | null>(null);
  const [isShelvesOpen, setIsShelvesOpen] = useState(false);
  const [bookToEdit, setBookToEdit] = useState<Book | null>(null);
  const [menuBook, setMenuBook] = useState<Book | null>(null);
  const [bookToDelete, setBookToDelete] = useState<Book | null>(null);
  const menuDialogRef = useRef<HTMLDivElement | null>(null);

  // If the currently selected shelf was deleted, reset shelf filter cleanly
  const activeShelfId = useMemo(() => {
    if (!selectedShelfId) return null;
    return state.shelves.some((s) => s.id === selectedShelfId) ? selectedShelfId : null;
  }, [selectedShelfId, state.shelves]);

  const continueReadingBook = useMemo(() => {
    const readingBooks = state.books
      .filter((b) => b.status === 'reading')
      .sort((a, b) => (b.lastOpenedAt ?? b.addedAt).localeCompare(a.lastOpenedAt ?? a.addedAt));
    if (readingBooks.length > 0) return readingBooks[0];

    const recentlyOpened = state.books
      .filter((b) => b.lastOpenedAt !== null && b.status !== 'finished')
      .sort((a, b) => (b.lastOpenedAt ?? '').localeCompare(a.lastOpenedAt ?? ''));
    return recentlyOpened[0] ?? null;
  }, [state.books]);

  const filteredBooks = useMemo(
    () =>
      filterLibraryBooks(state.books, {
        statusFilter: selectedFilter,
        shelfId: activeShelfId,
      }),
    [state.books, selectedFilter, activeShelfId]
  );

  const showResumeCard =
    selectedFilter === 'all' && activeShelfId === null && continueReadingBook !== null;

  const liveBookToEdit = useMemo(() => {
    if (!bookToEdit) return null;
    return state.books.find((b) => b.id === bookToEdit.id) ?? null;
  }, [bookToEdit, state.books]);

  const liveMenuBook = useMemo(() => {
    if (!menuBook) return null;
    return state.books.find((b) => b.id === menuBook.id) ?? null;
  }, [menuBook, state.books]);

  useModalAccessibility({
    isOpen: liveMenuBook !== null,
    onClose: () => setMenuBook(null),
    containerRef: menuDialogRef,
  });

  const navButtonStyle: React.CSSProperties = {
    width: 40,
    height: 40,
    borderRadius: GLASS_RADII.circleBtn,
    ...getGlassSurfaceStyle(theme, 'nav'),
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'center',
    cursor: 'pointer',
    padding: 0,
    flexShrink: 0,
  };

  return (
    <div
      style={{
        position: 'relative',
        flex: 1,
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: 'transparent',
        color: theme.textPrimary,
        minHeight: 0,
      }}
    >
      {/* Transparent Liquid Glass Navigation Header */}
      <header
        style={{
          paddingTop: safeAreaTop + 6,
          paddingLeft: 18,
          paddingRight: 16,
          paddingBottom: 8,
          backgroundColor: 'transparent',
          flexShrink: 0,
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'flex-end',
            gap: 8,
            minHeight: 44,
          }}
        >
          <button
            type="button"
            className="lg-glass-nav lg-pressable"
            aria-label="Gérer les étagères"
            title="Gérer les étagères"
            onClick={() => setIsShelvesOpen(true)}
            style={{
              ...navButtonStyle,
              color: theme.textPrimary,
            }}
          >
            <SFSymbol name="folder" size={19} color={theme.textPrimary} />
          </button>

          <button
            type="button"
            className="lg-glass-nav lg-pressable"
            aria-label="Changer l'affichage"
            title={
              displayMode === 'grid' ? 'Passer en affichage liste' : 'Passer en affichage grille'
            }
            onClick={() => setDisplayMode((prev) => (prev === 'grid' ? 'list' : 'grid'))}
            style={{
              ...navButtonStyle,
              color: theme.textPrimary,
            }}
          >
            <SFSymbol
              name={displayMode === 'grid' ? 'list.bullet' : 'square.grid.2x2'}
              size={19}
              color={theme.textPrimary}
            />
          </button>

          <button
            type="button"
            className="lg-glass-nav lg-pressable"
            aria-label="Importer un livre"
            title="Importer un livre"
            onClick={onTriggerLocalImport}
            style={{
              ...navButtonStyle,
              color: theme.accentText,
            }}
          >
            <SFSymbol name="plus" size={21} color={theme.accentText} strokeWidth={2.2} />
          </button>
        </div>

        <h1
          style={{
            margin: '4px 0 2px',
            fontSize: 32,
            fontWeight: 700,
            letterSpacing: '-0.028em',
            lineHeight: 1.12,
            color: theme.textPrimary,
          }}
        >
          Bibliothèque
        </h1>
      </header>

      {/* Main Scrollable Content */}
      <div
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          paddingBottom: 'var(--lg-tabbar-clearance, 104px)',
        }}
      >
        {state.books.length === 0 ? (
          /* Empty Library State */
          <div
            style={{
              padding: '28px 18px 12px',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
            }}
          >
            <div
              className="lg-glass-elevated"
              style={{
                width: '100%',
                ...getGlassSurfaceStyle(theme, 'elevated'),
                borderRadius: GLASS_RADII.heroCard,
                padding: '28px 22px',
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                gap: 12,
              }}
            >
              <SFSymbol
                name="books.vertical"
                size={34}
                color={theme.accentText}
                strokeWidth={1.6}
              />
              <h2
                style={{
                  margin: 0,
                  fontFamily: 'var(--font-ios-serif)',
                  fontSize: 20,
                  fontWeight: 500,
                  color: theme.textPrimary,
                }}
              >
                Votre bibliothèque est vide
              </h2>
              <p
                style={{
                  margin: 0,
                  fontSize: 14.5,
                  lineHeight: 1.5,
                  color: theme.textSecondary,
                }}
              >
                Importez un livre EPUB (sans DRM) ou un PDF depuis Fichiers ou une autre
                application pour commencer.
              </p>
              <button
                type="button"
                className="lg-pressable"
                onClick={onTriggerLocalImport}
                style={{
                  marginTop: 6,
                  padding: '11px 22px',
                  borderRadius: GLASS_RADII.pill,
                  border: 'none',
                  backgroundColor: theme.accentButtonBg,
                  color: theme.accentButtonText,
                  fontSize: 14.5,
                  fontWeight: 600,
                  cursor: 'pointer',
                  boxShadow: '0 6px 16px rgba(0, 102, 214, 0.28)',
                }}
              >
                Importer un livre
              </button>
            </div>
          </div>
        ) : (
          /* Populated Library */
          <div
            style={{
              padding: '8px 16px 12px',
              display: 'flex',
              flexDirection: 'column',
              gap: 16,
            }}
          >
            {/* Continue Reading Hero Card */}
            {showResumeCard && continueReadingBook && (
              <button
                type="button"
                className="lg-glass-elevated lg-pressable"
                onClick={() => openBook(continueReadingBook.id)}
                aria-label={`Reprendre la lecture de ${continueReadingBook.title}`}
                style={{
                  width: '100%',
                  textAlign: 'left',
                  padding: 14,
                  borderRadius: GLASS_RADII.heroCard,
                  ...getGlassSurfaceStyle(theme, 'elevated'),
                  display: 'flex',
                  alignItems: 'center',
                  gap: 14,
                  cursor: 'pointer',
                }}
              >
                <BookCoverCard
                  book={continueReadingBook}
                  isCompact
                  showBadges={false}
                  width={60}
                  height={90}
                />
                <div
                  style={{
                    flex: 1,
                    minWidth: 0,
                    display: 'flex',
                    flexDirection: 'column',
                    gap: 4,
                  }}
                >
                  <div
                    style={{
                      fontSize: 11,
                      fontWeight: 700,
                      letterSpacing: '0.07em',
                      textTransform: 'uppercase',
                      color: theme.accentText,
                    }}
                  >
                    REPRENDRE LA LECTURE
                  </div>
                  <div
                    style={{
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: 16.5,
                      fontWeight: 600,
                      lineHeight: 1.24,
                      color: theme.textPrimary,
                      display: '-webkit-box',
                      WebkitLineClamp: 2,
                      WebkitBoxOrient: 'vertical',
                      overflow: 'hidden',
                    }}
                  >
                    {continueReadingBook.title}
                  </div>
                  <div
                    style={{
                      fontSize: 13,
                      color: theme.textSecondary,
                      whiteSpace: 'nowrap',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                    }}
                  >
                    {continueReadingBook.author}
                  </div>
                  <div
                    style={{
                      marginTop: 4,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      gap: 8,
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                      <span
                        style={{
                          padding: '2px 7px',
                          borderRadius: GLASS_RADII.pill,
                          backgroundColor: theme.glassSubtleBg,
                          color: theme.textPrimary,
                          fontFamily: 'var(--font-ios-mono)',
                          fontSize: 11,
                          fontWeight: 600,
                        }}
                      >
                        {continueReadingBook.format.toUpperCase()}
                      </span>
                      <span style={{ fontSize: 11.5, color: theme.textSecondary }}>
                        {READING_STATUS_LABELS[continueReadingBook.status]}
                      </span>
                    </div>
                    <span
                      style={{
                        fontSize: 12,
                        fontWeight: 600,
                        fontVariantNumeric: 'tabular-nums',
                        color: theme.textPrimary,
                      }}
                    >
                      {computeProgressPercentage(continueReadingBook)} %
                    </span>
                  </div>
                  {/* Progress Bar */}
                  <div
                    aria-hidden="true"
                    style={{
                      marginTop: 4,
                      width: '100%',
                      height: 4,
                      borderRadius: GLASS_RADII.pill,
                      backgroundColor: theme.glassSubtleBg,
                      overflow: 'hidden',
                    }}
                  >
                    <div
                      style={{
                        width: `${Math.max(4, computeProgressPercentage(continueReadingBook))}%`,
                        height: '100%',
                        borderRadius: GLASS_RADII.pill,
                        backgroundColor: theme.accentFill,
                      }}
                    />
                  </div>
                </div>
              </button>
            )}

            {/* Horizontal Liquid Glass Filter Pills Strip */}
            <div
              className="ios-scroll-x"
              role="group"
              aria-label="Filtres de bibliothèque"
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 8,
                marginLeft: -16,
                marginRight: -16,
                paddingLeft: 16,
                paddingRight: 16,
                paddingTop: 2,
                paddingBottom: 4,
              }}
            >
              {LIBRARY_STATUS_FILTER_ORDER.map((filterId) => {
                const isSelected = selectedFilter === filterId;
                return (
                  <button
                    key={filterId}
                    type="button"
                    className={isSelected ? 'lg-pressable' : 'lg-glass lg-pressable'}
                    aria-pressed={isSelected}
                    onClick={() => setSelectedFilter(filterId)}
                    style={
                      isSelected
                        ? {
                            flexShrink: 0,
                            padding: '7px 14px',
                            borderRadius: GLASS_RADII.pill,
                            border: '1px solid transparent',
                            backgroundColor: theme.accentButtonBg,
                            color: theme.accentButtonText,
                            fontSize: 13,
                            fontWeight: 600,
                            cursor: 'pointer',
                            whiteSpace: 'nowrap',
                            boxShadow: '0 4px 12px rgba(0, 102, 214, 0.28)',
                          }
                        : {
                            flexShrink: 0,
                            padding: '7px 14px',
                            borderRadius: GLASS_RADII.pill,
                            ...getGlassSurfaceStyle(theme, 'card'),
                            color: theme.textPrimary,
                            fontSize: 13,
                            fontWeight: 500,
                            cursor: 'pointer',
                            whiteSpace: 'nowrap',
                          }
                    }
                  >
                    {LIBRARY_STATUS_FILTER_LABELS[filterId]}
                  </button>
                );
              })}

              {state.shelves.length > 0 && (
                <>
                  <div
                    aria-hidden="true"
                    style={{
                      width: 1,
                      height: 20,
                      backgroundColor: theme.hairline,
                      flexShrink: 0,
                      margin: '0 2px',
                    }}
                  />
                  {state.shelves.map((shelf) => {
                    const isSelected = activeShelfId === shelf.id;
                    return (
                      <button
                        key={shelf.id}
                        type="button"
                        className={isSelected ? 'lg-pressable' : 'lg-glass lg-pressable'}
                        aria-pressed={isSelected}
                        onClick={() =>
                          setSelectedShelfId((prev) => (prev === shelf.id ? null : shelf.id))
                        }
                        style={
                          isSelected
                            ? {
                                flexShrink: 0,
                                padding: '7px 14px',
                                borderRadius: GLASS_RADII.pill,
                                border: '1px solid transparent',
                                backgroundColor: theme.accentButtonBg,
                                color: theme.accentButtonText,
                                fontSize: 13,
                                fontWeight: 600,
                                cursor: 'pointer',
                                whiteSpace: 'nowrap',
                                boxShadow: '0 4px 12px rgba(0, 102, 214, 0.28)',
                              }
                            : {
                                flexShrink: 0,
                                padding: '7px 14px',
                                borderRadius: GLASS_RADII.pill,
                                ...getGlassSurfaceStyle(theme, 'card'),
                                color: theme.textPrimary,
                                fontSize: 13,
                                fontWeight: 500,
                                cursor: 'pointer',
                                whiteSpace: 'nowrap',
                              }
                        }
                      >
                        {shelf.name}
                      </button>
                    );
                  })}
                </>
              )}
            </div>

            {/* Filtered Empty State */}
            {filteredBooks.length === 0 ? (
              <div
                className="lg-glass-elevated"
                style={{
                  marginTop: 8,
                  padding: '28px 20px',
                  borderRadius: GLASS_RADII.heroCard,
                  ...getGlassSurfaceStyle(theme, 'elevated'),
                  display: 'flex',
                  flexDirection: 'column',
                  alignItems: 'center',
                  textAlign: 'center',
                  gap: 10,
                }}
              >
                <SFSymbol
                  name="line.3.horizontal.decrease.circle"
                  size={30}
                  color={theme.accentText}
                />
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 17,
                    fontWeight: 500,
                    color: theme.textPrimary,
                  }}
                >
                  Aucun livre trouvé
                </div>
                <div style={{ fontSize: 13.5, color: theme.textSecondary }}>
                  Aucun livre ne correspond aux filtres sélectionnés.
                </div>
                <button
                  type="button"
                  className="lg-pressable"
                  onClick={() => {
                    setSelectedFilter('all');
                    setSelectedShelfId(null);
                  }}
                  style={{
                    marginTop: 4,
                    padding: '9px 18px',
                    borderRadius: GLASS_RADII.pill,
                    border: 'none',
                    backgroundColor: theme.accentButtonBg,
                    color: theme.accentButtonText,
                    fontSize: 13.5,
                    fontWeight: 600,
                    cursor: 'pointer',
                    boxShadow: '0 4px 12px rgba(0, 102, 214, 0.26)',
                  }}
                >
                  Réinitialiser les filtres
                </button>
              </div>
            ) : displayMode === 'grid' ? (
              /* Responsive Editorial Book Grid */
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fill, minmax(145px, 1fr))',
                  gap: 16,
                  alignItems: 'start',
                }}
              >
                {filteredBooks.map((book) => {
                  const pct = computeProgressPercentage(book);
                  return (
                    <article
                      key={book.id}
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: 6,
                        minWidth: 0,
                      }}
                    >
                      <button
                        type="button"
                        className="lg-pressable"
                        onClick={() => openBook(book.id)}
                        aria-label={`Ouvrir ${book.title}`}
                        style={{
                          padding: 0,
                          border: 'none',
                          background: 'transparent',
                          textAlign: 'left',
                          cursor: 'pointer',
                          width: '100%',
                        }}
                      >
                        <BookCoverCard book={book} />
                        <div
                          style={{
                            marginTop: 8,
                            fontFamily: 'var(--font-ios-serif)',
                            fontSize: 14,
                            fontWeight: 600,
                            lineHeight: 1.25,
                            color: theme.textPrimary,
                            display: '-webkit-box',
                            WebkitLineClamp: 2,
                            WebkitBoxOrient: 'vertical',
                            overflow: 'hidden',
                          }}
                        >
                          {book.title}
                        </div>
                        <div
                          style={{
                            marginTop: 2,
                            fontSize: 12,
                            color: theme.textSecondary,
                            whiteSpace: 'nowrap',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {book.author}
                        </div>
                      </button>

                      <div
                        style={{
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'space-between',
                          gap: 4,
                        }}
                      >
                        <span
                          style={{
                            fontSize: 11.5,
                            color: theme.textSecondary,
                            fontVariantNumeric: 'tabular-nums',
                            whiteSpace: 'nowrap',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {READING_STATUS_LABELS[book.status]} · {pct} %
                        </span>
                        <button
                          type="button"
                          className="lg-pressable"
                          aria-label={`Options pour ${book.title}`}
                          onClick={() => setMenuBook(book)}
                          style={{
                            width: 32,
                            height: 32,
                            borderRadius: GLASS_RADII.pill,
                            border: 'none',
                            background: 'transparent',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            color: theme.textSecondary,
                            cursor: 'pointer',
                            flexShrink: 0,
                          }}
                        >
                          <SFSymbol name="ellipsis" size={16} color={theme.textSecondary} />
                        </button>
                      </div>
                    </article>
                  );
                })}
              </div>
            ) : (
              /* Vertical Liquid Glass List Mode */
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                {filteredBooks.map((book) => {
                  const pct = computeProgressPercentage(book);
                  return (
                    <article
                      key={book.id}
                      className="lg-glass"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: 12,
                        padding: 12,
                        borderRadius: GLASS_RADII.sectionCard,
                        ...getGlassSurfaceStyle(theme, 'card'),
                      }}
                    >
                      <button
                        type="button"
                        className="lg-pressable"
                        onClick={() => openBook(book.id)}
                        aria-label={`Ouvrir ${book.title}`}
                        style={{
                          flex: 1,
                          minWidth: 0,
                          display: 'flex',
                          alignItems: 'center',
                          gap: 12,
                          padding: 0,
                          border: 'none',
                          background: 'transparent',
                          textAlign: 'left',
                          cursor: 'pointer',
                        }}
                      >
                        <BookCoverCard
                          book={book}
                          isCompact
                          showBadges={false}
                          width={48}
                          height={72}
                        />
                        <div style={{ flex: 1, minWidth: 0 }}>
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'center',
                              gap: 6,
                            }}
                          >
                            <span
                              style={{
                                fontFamily: 'var(--font-ios-serif)',
                                fontSize: 15,
                                fontWeight: 600,
                                color: theme.textPrimary,
                                whiteSpace: 'nowrap',
                                overflow: 'hidden',
                                textOverflow: 'ellipsis',
                              }}
                            >
                              {book.title}
                            </span>
                            {book.isFavorite && (
                              <SFSymbol
                                name="star.fill"
                                size={12}
                                color={theme.bookmarkGold}
                              />
                            )}
                          </div>
                          <div
                            style={{
                              marginTop: 2,
                              fontSize: 12.5,
                              color: theme.textSecondary,
                              whiteSpace: 'nowrap',
                              overflow: 'hidden',
                              textOverflow: 'ellipsis',
                            }}
                          >
                            {book.author}
                          </div>
                          <div
                            style={{
                              marginTop: 6,
                              display: 'flex',
                              alignItems: 'center',
                              gap: 8,
                            }}
                          >
                            <span
                              style={{
                                padding: '2px 7px',
                                borderRadius: GLASS_RADII.pill,
                                backgroundColor: theme.glassSubtleBg,
                                color: theme.textPrimary,
                                fontFamily: 'var(--font-ios-mono)',
                                fontSize: 11,
                                fontWeight: 600,
                              }}
                            >
                              {book.format.toUpperCase()}
                            </span>
                            <span
                              style={{
                                fontSize: 12,
                                color: theme.textSecondary,
                                fontVariantNumeric: 'tabular-nums',
                              }}
                            >
                              {READING_STATUS_LABELS[book.status]} · {pct} %
                            </span>
                          </div>
                        </div>
                      </button>

                      <button
                        type="button"
                        className="lg-pressable"
                        aria-label={`Options pour ${book.title}`}
                        onClick={() => setMenuBook(book)}
                        style={{
                          width: 34,
                          height: 34,
                          borderRadius: GLASS_RADII.pill,
                          border: 'none',
                          background: 'transparent',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          cursor: 'pointer',
                          flexShrink: 0,
                        }}
                      >
                        <SFSymbol name="ellipsis" size={18} color={theme.textSecondary} />
                      </button>
                    </article>
                  );
                })}
              </div>
            )}
          </div>
        )}
      </div>

      {/* Book Overflow / Context Action Sheet */}
      {liveMenuBook && (
        <div
          ref={menuDialogRef}
          tabIndex={-1}
          role="dialog"
          aria-modal="true"
          aria-label={`Actions pour ${liveMenuBook.title}`}
          style={{
            position: 'absolute',
            inset: 0,
            zIndex: 65,
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'flex-end',
            padding: '12px 10px 24px',
          }}
        >
          <div
            aria-hidden="true"
            onClick={() => setMenuBook(null)}
            style={{
              position: 'absolute',
              inset: 0,
              backgroundColor: theme.scrimBg,
              animation: 'iosFadeIn 150ms ease',
            }}
          />
          <div
            style={{
              position: 'relative',
              zIndex: 1,
              display: 'flex',
              flexDirection: 'column',
              gap: 8,
              animation: 'iosSheetRise 220ms cubic-bezier(0.22, 1, 0.36, 1)',
            }}
          >
            <div
              className="lg-glass-elevated"
              style={{
                borderRadius: GLASS_RADII.actionSheet,
                ...getGlassSurfaceStyle(theme, 'elevated'),
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  padding: '12px 16px',
                  borderBottom: `1px solid ${theme.hairline}`,
                }}
              >
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 14,
                    fontWeight: 600,
                    color: theme.textPrimary,
                    whiteSpace: 'nowrap',
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                  }}
                >
                  {liveMenuBook.title}
                </div>
                <div style={{ fontSize: 12, color: theme.textSecondary }}>
                  {liveMenuBook.author}
                </div>
              </div>

              <button
                type="button"
                className="lg-pressable"
                onClick={() => {
                  const id = liveMenuBook.id;
                  setMenuBook(null);
                  openBook(id);
                }}
                style={menuItemStyle(theme, false)}
              >
                <span>Ouvrir</span>
                <SFSymbol name="book" size={17} color={theme.textPrimary} />
              </button>

              <button
                type="button"
                className="lg-pressable"
                onClick={() => {
                  const target = liveMenuBook;
                  setMenuBook(null);
                  setBookToEdit(target);
                }}
                style={menuItemStyle(theme, true)}
              >
                <span>Renommer / Étagères…</span>
                <SFSymbol name="pencil" size={17} color={theme.textPrimary} />
              </button>

              <button
                type="button"
                className="lg-pressable"
                onClick={() => {
                  toggleFavorite(liveMenuBook.id);
                  setMenuBook(null);
                }}
                style={menuItemStyle(theme, true)}
              >
                <span>
                  {liveMenuBook.isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris'}
                </span>
                <SFSymbol
                  name={liveMenuBook.isFavorite ? 'star.slash' : 'star'}
                  size={17}
                  color={liveMenuBook.isFavorite ? theme.bookmarkGold : theme.textPrimary}
                />
              </button>

              {/* Inline Statut de lecture submenu */}
              <div
                style={{
                  borderTop: `1px solid ${theme.hairline}`,
                  padding: '10px 16px 12px',
                  backgroundColor: theme.glassSubtleBg,
                }}
              >
                <div
                  style={{
                    fontSize: 11,
                    fontWeight: 600,
                    textTransform: 'uppercase',
                    letterSpacing: '0.05em',
                    color: theme.textSecondary,
                    marginBottom: 8,
                  }}
                >
                  Statut de lecture
                </div>
                <div style={{ display: 'flex', gap: 6 }}>
                  {STATUS_MENU_OPTIONS.map((st) => {
                    const active = liveMenuBook.status === st;
                    return (
                      <button
                        key={st}
                        type="button"
                        className="lg-pressable"
                        onClick={() => {
                          setBookStatus(liveMenuBook.id, st);
                          setMenuBook(null);
                        }}
                        style={{
                          flex: 1,
                          minHeight: 34,
                          padding: '5px 8px',
                          borderRadius: GLASS_RADII.innerRow,
                          border: active ? '1px solid transparent' : `1px solid ${theme.hairline}`,
                          backgroundColor: active ? theme.accentButtonBg : theme.glassBg,
                          color: active ? theme.accentButtonText : theme.textPrimary,
                          fontSize: 12.5,
                          fontWeight: active ? 600 : 500,
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          gap: 4,
                          cursor: 'pointer',
                        }}
                      >
                        {active && (
                          <SFSymbol
                            name="checkmark"
                            size={12}
                            color={theme.accentButtonText}
                            strokeWidth={2.4}
                          />
                        )}
                        <span>{READING_STATUS_LABELS[st]}</span>
                      </button>
                    );
                  })}
                </div>
              </div>

              <button
                type="button"
                className="lg-pressable"
                onClick={() => {
                  const target = liveMenuBook;
                  setMenuBook(null);
                  setBookToDelete(target);
                }}
                style={{
                  ...menuItemStyle(theme, true),
                  color: theme.destructive,
                }}
              >
                <span>Supprimer définitivement</span>
                <SFSymbol name="trash" size={17} color={theme.destructive} />
              </button>
            </div>

            <button
              type="button"
              className="lg-glass-elevated lg-pressable"
              onClick={() => setMenuBook(null)}
              style={{
                width: '100%',
                minHeight: 50,
                borderRadius: GLASS_RADII.actionSheet,
                ...getGlassSurfaceStyle(theme, 'elevated'),
                fontSize: 16.5,
                fontWeight: 600,
                color: theme.accentText,
                cursor: 'pointer',
              }}
            >
              Annuler
            </button>
          </div>
        </div>
      )}

      {/* Book Edit Sheet */}
      <BookEditSheet book={liveBookToEdit} onClose={() => setBookToEdit(null)} />

      {/* Shelves Management Sheet */}
      <ShelvesManagementSheet isOpen={isShelvesOpen} onClose={() => setIsShelvesOpen(false)} />

      {/* Destructive Delete Book Confirmation Dialog */}
      <IOSAlertDialog
        isOpen={bookToDelete !== null}
        variant="actionSheet"
        title="Supprimer définitivement ce livre ?"
        message={
          bookToDelete
            ? `« ${bookToDelete.title} », sa couverture, ses marque-pages et ses séances de lecture seront définitivement effacés de cet appareil.`
            : undefined
        }
        onDismiss={() => setBookToDelete(null)}
        actions={[
          {
            label: 'Supprimer définitivement',
            role: 'destructive',
            onPress: () => {
              if (bookToDelete) deleteBook(bookToDelete.id);
              setBookToDelete(null);
            },
          },
          {
            label: 'Annuler',
            role: 'cancel',
            onPress: () => setBookToDelete(null),
          },
        ]}
      />
    </div>
  );
}

function menuItemStyle(
  theme: LiquidGlassThemeTokens,
  withBorder: boolean
): React.CSSProperties {
  return {
    width: '100%',
    minHeight: 46,
    padding: '10px 16px',
    borderTop: withBorder ? `1px solid ${theme.hairline}` : 'none',
    borderRight: 'none',
    borderBottom: 'none',
    borderLeft: 'none',
    backgroundColor: 'transparent',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    fontSize: 15.5,
    fontWeight: 400,
    color: theme.textPrimary,
    cursor: 'pointer',
  };
}
