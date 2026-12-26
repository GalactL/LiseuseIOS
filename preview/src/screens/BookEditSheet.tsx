import React, { useEffect, useState } from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import {
  READING_STATUS_LABELS,
  type Book,
  type ReadingStatus,
} from '../types/models';

export interface BookEditSheetProps {
  book: Book | null;
  onClose: () => void;
}

const STATUS_OPTIONS: readonly ReadingStatus[] = ['toRead', 'reading', 'finished'];

/**
 * Exact replica of `BookEditSheet.swift`:
 * Informations (Titre, Auteur), Lecture (Statut de lecture, Favori), Étagères (multi-select).
 * Deletion is strictly kept out of this sheet and lives only in the library overflow menu.
 */
export function BookEditSheet({ book, onClose }: BookEditSheetProps): React.ReactElement | null {
  const { state, updateBook } = useLiseuseStore();

  const [title, setTitle] = useState('');
  const [author, setAuthor] = useState('');
  const [status, setStatus] = useState<ReadingStatus>('toRead');
  const [isFavorite, setIsFavorite] = useState(false);
  const [selectedShelfIds, setSelectedShelfIds] = useState<string[]>([]);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  useEffect(() => {
    if (!book) return;
    setTitle(book.title);
    setAuthor(book.author === 'Auteur inconnu' ? '' : book.author);
    setStatus(book.status);
    setIsFavorite(book.isFavorite);
    setSelectedShelfIds([...book.shelfIds]);
    setErrorMessage(null);
  }, [book]);

  if (!book) return null;

  const toggleShelf = (shelfId: string) => {
    setSelectedShelfIds((prev) =>
      prev.includes(shelfId) ? prev.filter((id) => id !== shelfId) : [...prev, shelfId]
    );
  };

  const handleSave = () => {
    const trimmedTitle = title.trim();
    if (!trimmedTitle) {
      setErrorMessage('Le titre ne peut pas être vide.');
      return;
    }
    updateBook(book.id, {
      title: trimmedTitle,
      author: author.trim(),
      status,
      isFavorite,
      shelfIds: selectedShelfIds,
    });
    onClose();
  };

  return (
    <IOSBottomSheet
      isOpen={true}
      onClose={onClose}
      title="Modifier le livre"
      leadingAction={
        <button
          type="button"
          onClick={onClose}
          style={{
            background: 'none',
            border: 'none',
            padding: '6px 8px',
            fontSize: 15,
            color: EDITORIAL_PALETTE.pierre,
            cursor: 'pointer',
          }}
        >
          Annuler
        </button>
      }
      trailingAction={
        <button
          type="button"
          onClick={handleSave}
          style={{
            background: 'none',
            border: 'none',
            padding: '6px 8px',
            fontSize: 15,
            fontWeight: 600,
            color: EDITORIAL_PALETTE.encre,
            cursor: 'pointer',
          }}
        >
          Enregistrer
        </button>
      }
    >
      <div style={{ padding: '16px 16px 28px', display: 'flex', flexDirection: 'column', gap: 20 }}>
        {/* Section 1: Informations */}
        <section>
          <div
            style={{
              fontSize: 12,
              fontWeight: 600,
              textTransform: 'uppercase',
              letterSpacing: '0.04em',
              color: EDITORIAL_PALETTE.pierre,
              padding: '0 8px 6px',
            }}
          >
            Informations
          </div>
          <div
            style={{
              borderRadius: 12,
              backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
              border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              overflow: 'hidden',
            }}
          >
            <label
              style={{
                display: 'flex',
                flexDirection: 'column',
                padding: '10px 14px',
                borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                gap: 4,
              }}
            >
              <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>Titre</span>
              <input
                type="text"
                value={title}
                onChange={(e) => {
                  setTitle(e.target.value);
                  if (errorMessage) setErrorMessage(null);
                }}
                placeholder="Titre du livre"
                aria-label="Titre"
                style={{
                  border: 'none',
                  outline: 'none',
                  background: 'transparent',
                  fontSize: 15,
                  color: EDITORIAL_PALETTE.encre,
                  fontFamily: 'var(--font-ios-sans)',
                  padding: 0,
                }}
              />
            </label>

            <label
              style={{
                display: 'flex',
                flexDirection: 'column',
                padding: '10px 14px',
                gap: 4,
              }}
            >
              <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>
                Auteur (optionnel)
              </span>
              <input
                type="text"
                value={author}
                onChange={(e) => setAuthor(e.target.value)}
                placeholder="Auteur (optionnel)"
                aria-label="Auteur (optionnel)"
                style={{
                  border: 'none',
                  outline: 'none',
                  background: 'transparent',
                  fontSize: 15,
                  color: EDITORIAL_PALETTE.encre,
                  fontFamily: 'var(--font-ios-sans)',
                  padding: 0,
                }}
              />
            </label>
          </div>
          {errorMessage && (
            <div
              role="alert"
              style={{
                marginTop: 6,
                padding: '0 8px',
                fontSize: 12.5,
                color: EDITORIAL_PALETTE.destructiveRed,
                fontWeight: 500,
              }}
            >
              {errorMessage}
            </div>
          )}
        </section>

        {/* Section 2: Lecture */}
        <section>
          <div
            style={{
              fontSize: 12,
              fontWeight: 600,
              textTransform: 'uppercase',
              letterSpacing: '0.04em',
              color: EDITORIAL_PALETTE.pierre,
              padding: '0 8px 6px',
            }}
          >
            Lecture
          </div>
          <div
            style={{
              borderRadius: 12,
              backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
              border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              overflow: 'hidden',
            }}
          >
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                padding: '11px 14px',
                borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                gap: 10,
              }}
            >
              <label
                htmlFor="book-edit-status-select"
                style={{ fontSize: 15, color: EDITORIAL_PALETTE.encre }}
              >
                Statut de lecture
              </label>
              <select
                id="book-edit-status-select"
                value={status}
                onChange={(e) => setStatus(e.target.value as ReadingStatus)}
                style={{
                  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                  borderRadius: 8,
                  padding: '5px 8px',
                  backgroundColor: EDITORIAL_PALETTE.papier,
                  color: EDITORIAL_PALETTE.encre,
                  fontSize: 14,
                  fontFamily: 'var(--font-ios-sans)',
                }}
              >
                {STATUS_OPTIONS.map((opt) => (
                  <option key={opt} value={opt}>
                    {READING_STATUS_LABELS[opt]}
                  </option>
                ))}
              </select>
            </div>

            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                padding: '10px 14px',
              }}
            >
              <span style={{ fontSize: 15, color: EDITORIAL_PALETTE.encre }}>Favori</span>
              <IOSToggle
                checked={isFavorite}
                onChange={setIsFavorite}
                ariaLabel="Favori"
              />
            </div>
          </div>
        </section>

        {/* Section 3: Étagères */}
        <section>
          <div
            style={{
              fontSize: 12,
              fontWeight: 600,
              textTransform: 'uppercase',
              letterSpacing: '0.04em',
              color: EDITORIAL_PALETTE.pierre,
              padding: '0 8px 6px',
            }}
          >
            Étagères
          </div>
          <div
            style={{
              borderRadius: 12,
              backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
              border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              overflow: 'hidden',
            }}
          >
            {state.shelves.length === 0 ? (
              <div
                style={{
                  padding: '14px',
                  fontSize: 13.5,
                  color: EDITORIAL_PALETTE.pierre,
                }}
              >
                Aucune étagère créée pour le moment.
              </div>
            ) : (
              state.shelves.map((shelf, idx) => {
                const isSelected = selectedShelfIds.includes(shelf.id);
                return (
                  <button
                    key={shelf.id}
                    type="button"
                    role="checkbox"
                    aria-checked={isSelected}
                    onClick={() => toggleShelf(shelf.id)}
                    style={{
                      width: '100%',
                      minHeight: 44,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      padding: '10px 14px',
                      border: 'none',
                      borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
                      backgroundColor: 'transparent',
                      cursor: 'pointer',
                      textAlign: 'left',
                    }}
                  >
                    <span style={{ fontSize: 15, color: EDITORIAL_PALETTE.encre }}>
                      {shelf.name}
                    </span>
                    {isSelected && (
                      <SFSymbol
                        name="checkmark"
                        size={16}
                        color={EDITORIAL_PALETTE.encre}
                        strokeWidth={2.2}
                      />
                    )}
                  </button>
                );
              })
            )}
          </div>
        </section>
      </div>
    </IOSBottomSheet>
  );
}
