import React, { useMemo, useRef, useState } from 'react';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { SFSymbol } from '../ios/SFSymbol';
import { useModalAccessibility } from '../ios/useModalAccessibility';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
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
 * Exact 1:1 replica of `LibraryView.swift` in warm editorial style on `papier`.
 */
export function LibraryScreen({
  safeAreaTop,
  onTriggerLocalImport,
}: LibraryScreenProps): React.ReactElement {
  const { state, openBook, toggleFavorite, setBookStatus, deleteBook } = useLiseuseStore();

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

  return (
    <div
      style={{
        position: 'relative',
        flex: 1,
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: EDITORIAL_PALETTE.papier,
        color: EDITORIAL_PALETTE.encre,
        minHeight: 0,
      }}
    >
      {/* iOS Navigation Bar Header */}
      <header
        style={{
          paddingTop: safeAreaTop + 6,
          paddingLeft: 18,
          paddingRight: 8,
          paddingBottom: 8,
          backgroundColor: EDITORIAL_PALETTE.papier,
          flexShrink: 0,
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'flex-end',
            minHeight: 44,
          }}
        >
          <button
            type="button"
            aria-label="Gérer les étagères"
            title="Gérer les étagères"
            onClick={() => setIsShelvesOpen(true)}
            style={{
              width: 44,
              height: 44,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              border: 'none',
              background: 'transparent',
              color: EDITORIAL_PALETTE.encre,
              cursor: 'pointer',
              borderRadius: 10,
            }}
          >
            <SFSymbol name="folder" size={20} color={EDITORIAL_PALETTE.encre} />
          </button>

          <button
            type="button"
            aria-label="Changer l'affichage"
            title={
              displayMode === 'grid' ? 'Passer en affichage liste' : 'Passer en affichage grille'
            }
            onClick={() => setDisplayMode((prev) => (prev === 'grid' ? 'list' : 'grid'))}
            style={{
              width: 44,
              height: 44,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              border: 'none',
              background: 'transparent',
              color: EDITORIAL_PALETTE.encre,
              cursor: 'pointer',
              borderRadius: 10,
            }}
          >
            <SFSymbol
              name={displayMode === 'grid' ? 'list.bullet' : 'square.grid.2x2'}
              size={20}
              color={EDITORIAL_PALETTE.encre}
            />
          </button>

          <button
            type="button"
            aria-label="Importer un livre"
            title="Importer un livre"
            onClick={onTriggerLocalImport}
            style={{
              width: 44,
              height: 44,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              border: 'none',
              background: 'transparent',
              color: EDITORIAL_PALETTE.encre,
              cursor: 'pointer',
              borderRadius: 10,
            }}
          >
            <SFSymbol name="plus" size={22} color={EDITORIAL_PALETTE.encre} strokeWidth={2} />
          </button>
        </div>

        <h1
          style={{
            margin: '0 0 2px',
            fontSize: 32,
            fontWeight: 700,
            letterSpacing: '-0.025em',
            lineHeight: 1.12,
            color: EDITORIAL_PALETTE.encre,
          }}
        >
          Bibliothèque
        </h1>
      </header>

      {/* Main Content */}
      <div className="ios-scroll" style={{ flex: 1, minHeight: 0 }}>
        {state.books.length === 0 ? (
          /* Empty Library State */
          <div
            style={{
              padding: '32px 20px 36px',
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              textAlign: 'center',
            }}
          >
            <div
              style={{
                width: '100%',
                backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                borderRadius: 14,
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
                color={EDITORIAL_PALETTE.encre}
                strokeWidth={1.6}
              />
              <h2
                style={{
                  margin: 0,
                  fontFamily: 'var(--font-ios-serif)',
                  fontSize: 20,
                  fontWeight: 500,
                  color: EDITORIAL_PALETTE.encre,
                }}
              >
                Votre bibliothèque est vide
              </h2>
              <p
                style={{
                  margin: 0,
                  fontSize: 14.5,
                  lineHeight: 1.5,
                  color: EDITORIAL_PALETTE.pierre,
                }}
              >
                Importez un livre EPUB (sans DRM) ou un PDF depuis Fichiers ou une autre
                application pour commencer.
              </p>
              <button
                type="button"
                onClick={onTriggerLocalImport}
                style={{
                  marginTop: 6,
                  padding: '11px 22px',
                  borderRadius: 999,
                  border: 'none',
                  backgroundColor: EDITORIAL_PALETTE.encre,
                  color: EDITORIAL_PALETTE.papier,
                  fontSize: 14.5,
                  fontWeight: 600,
                  cursor: 'pointer',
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
              padding: '8px 16px 24px',
              display: 'flex',
              flexDirection: 'column',
              gap: 16,
            }}
          >
            {/* Continue Reading Resume Card */}
            {showResumeCard && continueReadingBook && (
              <button
                type="button"
                onClick={() => openBook(continueReadingBook.id)}
                aria-label={`Reprendre la lecture de ${continueReadingBook.title}`}
                style={{
                  width: '100%',
                  textAlign: 'left',
                  padding: 14,
                  borderRadius: 12,
                  backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                  display: 'flex',
                  alignItems: 'center',
                  gap: 14,
                  cursor: 'pointer',
                  boxShadow: '0 2px 8px rgba(28, 27, 24, 0.04)',
                }}
              >
                <BookCoverCard
                  book={continueReadingBook}
                  isCompact
                  showBadges={false}
                  width={56}
                  height={84}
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
                      fontSize: 10.5,
                      fontWeight: 700,
                      letterSpacing: '0.07em',
                      textTransform: 'uppercase',
                      color: EDITORIAL_PALETTE.pierre,
                    }}
                  >
                    REPRENDRE LA LECTURE
                  </div>
                  <div
                    style={{
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: 16,
                      fontWeight: 600,
                      lineHeight: 1.24,
                      color: EDITORIAL_PALETTE.encre,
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
                      fontSize: 12.5,
                      color: EDITORIAL_PALETTE.pierre,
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
                          borderRadius: 999,
                          backgroundColor: EDITORIAL_PALETTE.sepia,
                          color: EDITORIAL_PALETTE.encre,
                          fontFamily: 'var(--font-ios-mono)',
                          fontSize: 10,
                          fontWeight: 600,
                        }}
                      >
                        {continueReadingBook.format.toUpperCase()}
                      </span>
                      <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>
                        {READING_STATUS_LABELS[continueReadingBook.status]}
                      </span>
                    </div>
                    <span
                      style={{
                        fontSize: 12,
                        fontWeight: 600,
                        fontVariantNumeric: 'tabular-nums',
                        color: EDITORIAL_PALETTE.encre,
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
                      height: 3.5,
                      borderRadius: 999,
                      backgroundColor: EDITORIAL_PALETTE.bordure,
                      overflow: 'hidden',
                    }}
                  >
                    <div
                      style={{
                        width: `${Math.max(4, computeProgressPercentage(continueReadingBook))}%`,
                        height: '100%',
                        borderRadius: 999,
                        backgroundColor: EDITORIAL_PALETTE.encre,
                      }}
                    />
                  </div>
                </div>
              </button>
            )}

            {/* Horizontal Pill Filter Strip */}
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
                paddingBottom: 2,
              }}
            >
              {LIBRARY_STATUS_FILTER_ORDER.map((filterId) => {
                const isSelected = selectedFilter === filterId;
                return (
                  <button
                    key={filterId}
                    type="button"
                    aria-pressed={isSelected}
                    onClick={() => setSelectedFilter(filterId)}
                    style={{
                      flexShrink: 0,
                      padding: '7px 13px',
                      borderRadius: 999,
                      border: `1px solid ${
                        isSelected ? EDITORIAL_PALETTE.encre : EDITORIAL_PALETTE.bordure
                      }`,
                      backgroundColor: isSelected
                        ? EDITORIAL_PALETTE.encre
                        : EDITORIAL_PALETTE.surfaceElevee,
                      color: isSelected ? EDITORIAL_PALETTE.papier : EDITORIAL_PALETTE.encre,
                      fontSize: 13,
                      fontWeight: 500,
                      cursor: 'pointer',
                      whiteSpace: 'nowrap',
                    }}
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
                      backgroundColor: EDITORIAL_PALETTE.bordure,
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
                        aria-pressed={isSelected}
                        onClick={() =>
                          setSelectedShelfId((prev) => (prev === shelf.id ? null : shelf.id))
                        }
                        style={{
                          flexShrink: 0,
                          padding: '7px 13px',
                          borderRadius: 999,
                          border: `1px solid ${
                            isSelected ? EDITORIAL_PALETTE.encre : EDITORIAL_PALETTE.bordure
                          }`,
                          backgroundColor: isSelected
                            ? EDITORIAL_PALETTE.encre
                            : EDITORIAL_PALETTE.surfaceElevee,
                          color: isSelected
                            ? EDITORIAL_PALETTE.papier
                            : EDITORIAL_PALETTE.encre,
                          fontSize: 13,
                          fontWeight: 500,
                          cursor: 'pointer',
                          whiteSpace: 'nowrap',
                        }}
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
                style={{
                  marginTop: 8,
                  padding: '28px 20px',
                  borderRadius: 12,
                  backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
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
                  color={EDITORIAL_PALETTE.pierre}
                />
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 17,
                    fontWeight: 500,
                    color: EDITORIAL_PALETTE.encre,
                  }}
                >
                  Aucun livre trouvé
                </div>
                <div style={{ fontSize: 13.5, color: EDITORIAL_PALETTE.pierre }}>
                  Aucun livre ne correspond aux filtres sélectionnés.
                </div>
                <button
                  type="button"
                  onClick={() => {
                    setSelectedFilter('all');
                    setSelectedShelfId(null);
                  }}
                  style={{
                    marginTop: 4,
                    padding: '9px 18px',
                    borderRadius: 999,
                    border: 'none',
                    backgroundColor: EDITORIAL_PALETTE.encre,
                    color: EDITORIAL_PALETTE.papier,
                    fontSize: 13.5,
                    fontWeight: 600,
                    cursor: 'pointer',
                  }}
                >
                  Réinitialiser les filtres
                </button>
              </div>
            ) : displayMode === 'grid' ? (
              /* 2-Column Editorial Grid */
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(2, minmax(0, 1fr))',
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
                            color: EDITORIAL_PALETTE.encre,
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
                            color: EDITORIAL_PALETTE.pierre,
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
                            color: EDITORIAL_PALETTE.pierre,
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
                          aria-label={`Options pour ${book.title}`}
                          onClick={() => setMenuBook(book)}
                          style={{
                            width: 30,
                            height: 28,
                            borderRadius: 8,
                            border: 'none',
                            background: 'transparent',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            color: EDITORIAL_PALETTE.pierre,
                            cursor: 'pointer',
                            flexShrink: 0,
                          }}
                        >
                          <SFSymbol name="ellipsis" size={16} color={EDITORIAL_PALETTE.pierre} />
                        </button>
                      </div>
                    </article>
                  );
                })}
              </div>
            ) : (
              /* Vertical List Mode */
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                {filteredBooks.map((book) => {
                  const pct = computeProgressPercentage(book);
                  return (
                    <article
                      key={book.id}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: 12,
                        padding: 12,
                        borderRadius: 10,
                        backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                        border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                      }}
                    >
                      <button
                        type="button"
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
                                color: EDITORIAL_PALETTE.encre,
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
                                color={EDITORIAL_PALETTE.encre}
                              />
                            )}
                          </div>
                          <div
                            style={{
                              marginTop: 2,
                              fontSize: 12.5,
                              color: EDITORIAL_PALETTE.pierre,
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
                                borderRadius: 999,
                                backgroundColor: EDITORIAL_PALETTE.sepia,
                                color: EDITORIAL_PALETTE.encre,
                                fontFamily: 'var(--font-ios-mono)',
                                fontSize: 10,
                                fontWeight: 600,
                              }}
                            >
                              {book.format.toUpperCase()}
                            </span>
                            <span
                              style={{
                                fontSize: 12,
                                color: EDITORIAL_PALETTE.pierre,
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
                        aria-label={`Options pour ${book.title}`}
                        onClick={() => setMenuBook(book)}
                        style={{
                          width: 36,
                          height: 36,
                          borderRadius: 8,
                          border: 'none',
                          background: 'transparent',
                          display: 'flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                          cursor: 'pointer',
                          flexShrink: 0,
                        }}
                      >
                        <SFSymbol name="ellipsis" size={18} color={EDITORIAL_PALETTE.pierre} />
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
              backgroundColor: 'rgba(0, 0, 0, 0.38)',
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
              style={{
                borderRadius: 14,
                backgroundColor: 'rgba(250, 248, 244, 0.97)',
                backdropFilter: 'blur(24px)',
                WebkitBackdropFilter: 'blur(24px)',
                overflow: 'hidden',
                boxShadow: '0 10px 30px rgba(0, 0, 0, 0.2)',
              }}
            >
              <div
                style={{
                  padding: '12px 16px',
                  borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                }}
              >
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 14,
                    fontWeight: 600,
                    color: EDITORIAL_PALETTE.encre,
                    whiteSpace: 'nowrap',
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                  }}
                >
                  {liveMenuBook.title}
                </div>
                <div style={{ fontSize: 12, color: EDITORIAL_PALETTE.pierre }}>
                  {liveMenuBook.author}
                </div>
              </div>

              <button
                type="button"
                onClick={() => {
                  const id = liveMenuBook.id;
                  setMenuBook(null);
                  openBook(id);
                }}
                style={menuItemStyle(false)}
              >
                <span>Ouvrir</span>
                <SFSymbol name="book" size={17} color={EDITORIAL_PALETTE.encre} />
              </button>

              <button
                type="button"
                onClick={() => {
                  const target = liveMenuBook;
                  setMenuBook(null);
                  setBookToEdit(target);
                }}
                style={menuItemStyle(true)}
              >
                <span>Renommer / Étagères…</span>
                <SFSymbol name="pencil" size={17} color={EDITORIAL_PALETTE.encre} />
              </button>

              <button
                type="button"
                onClick={() => {
                  toggleFavorite(liveMenuBook.id);
                  setMenuBook(null);
                }}
                style={menuItemStyle(true)}
              >
                <span>
                  {liveMenuBook.isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris'}
                </span>
                <SFSymbol
                  name={liveMenuBook.isFavorite ? 'star.slash' : 'star'}
                  size={17}
                  color={EDITORIAL_PALETTE.encre}
                />
              </button>

              {/* Inline Statut de lecture submenu */}
              <div
                style={{
                  borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                  padding: '8px 16px 10px',
                  backgroundColor: 'rgba(244, 236, 216, 0.35)',
                }}
              >
                <div
                  style={{
                    fontSize: 11,
                    fontWeight: 600,
                    textTransform: 'uppercase',
                    letterSpacing: '0.05em',
                    color: EDITORIAL_PALETTE.pierre,
                    marginBottom: 6,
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
                        onClick={() => {
                          setBookStatus(liveMenuBook.id, st);
                          setMenuBook(null);
                        }}
                        style={{
                          flex: 1,
                          minHeight: 34,
                          padding: '5px 8px',
                          borderRadius: 8,
                          border: `1px solid ${
                            active ? EDITORIAL_PALETTE.encre : EDITORIAL_PALETTE.bordure
                          }`,
                          backgroundColor: active
                            ? EDITORIAL_PALETTE.encre
                            : EDITORIAL_PALETTE.surfaceElevee,
                          color: active ? EDITORIAL_PALETTE.papier : EDITORIAL_PALETTE.encre,
                          fontSize: 12.5,
                          fontWeight: 500,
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
                            color={EDITORIAL_PALETTE.papier}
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
                onClick={() => {
                  const target = liveMenuBook;
                  setMenuBook(null);
                  setBookToDelete(target);
                }}
                style={{
                  ...menuItemStyle(true),
                  color: EDITORIAL_PALETTE.destructiveRed,
                }}
              >
                <span>Supprimer définitivement</span>
                <SFSymbol name="trash" size={17} color={EDITORIAL_PALETTE.destructiveRed} />
              </button>
            </div>

            <button
              type="button"
              onClick={() => setMenuBook(null)}
              style={{
                width: '100%',
                minHeight: 48,
                borderRadius: 14,
                border: 'none',
                backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                fontSize: 16.5,
                fontWeight: 600,
                color: EDITORIAL_PALETTE.encre,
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

function menuItemStyle(withBorder: boolean): React.CSSProperties {
  return {
    width: '100%',
    minHeight: 46,
    padding: '10px 16px',
    border: 'none',
    borderTop: withBorder ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
    backgroundColor: 'transparent',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    fontSize: 15.5,
    fontWeight: 400,
    color: EDITORIAL_PALETTE.encre,
    cursor: 'pointer',
  };
}
