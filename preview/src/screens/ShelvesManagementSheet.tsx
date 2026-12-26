import React, { useState } from 'react';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import type { Shelf } from '../types/models';

export interface ShelvesManagementSheetProps {
  isOpen: boolean;
  onClose: () => void;
}

function formatShelfBookCount(count: number): string {
  if (count === 0) return 'Aucun livre';
  if (count === 1) return '1 livre';
  return `${count} livres`;
}

/**
 * Exact replica of `ShelvesManagementSheet.swift`:
 * Section Nouvelle étagère (input + Ajouter), Section Vos étagères (count, Renommer alert, Supprimer dialog).
 */
export function ShelvesManagementSheet({
  isOpen,
  onClose,
}: ShelvesManagementSheetProps): React.ReactElement | null {
  const { state, createShelf, renameShelf, deleteShelf } = useLiseuseStore();
  const [newName, setNewName] = useState('');
  const [shelfToRename, setShelfToRename] = useState<Shelf | null>(null);
  const [shelfToDelete, setShelfToDelete] = useState<Shelf | null>(null);

  if (!isOpen) return null;

  const handleAdd = () => {
    const trimmed = newName.trim();
    if (!trimmed) return;
    createShelf(trimmed);
    setNewName('');
  };

  return (
    <>
      <IOSBottomSheet isOpen={isOpen} onClose={onClose} title="Étagères">
        <div
          style={{
            padding: '16px 16px 28px',
            display: 'flex',
            flexDirection: 'column',
            gap: 20,
          }}
        >
          {/* Section 1: Nouvelle étagère */}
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
              Nouvelle étagère
            </div>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 8,
                padding: '8px 10px',
                borderRadius: 12,
                backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              }}
            >
              <input
                type="text"
                value={newName}
                onChange={(e) => setNewName(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') handleAdd();
                }}
                placeholder="Nom de l'étagère…"
                aria-label="Nom de la nouvelle étagère"
                style={{
                  flex: 1,
                  minWidth: 0,
                  border: 'none',
                  outline: 'none',
                  background: 'transparent',
                  fontSize: 15,
                  color: EDITORIAL_PALETTE.encre,
                  padding: '6px 4px',
                  fontFamily: 'var(--font-ios-sans)',
                }}
              />
              <button
                type="button"
                disabled={!newName.trim()}
                onClick={handleAdd}
                style={{
                  padding: '8px 14px',
                  borderRadius: 999,
                  border: 'none',
                  backgroundColor: newName.trim()
                    ? EDITORIAL_PALETTE.encre
                    : 'rgba(110, 106, 99, 0.35)',
                  color: EDITORIAL_PALETTE.papier,
                  fontSize: 13.5,
                  fontWeight: 600,
                  cursor: newName.trim() ? 'pointer' : 'default',
                }}
              >
                Ajouter
              </button>
            </div>
          </section>

          {/* Section 2: Vos étagères */}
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
              Vos étagères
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
                    padding: '16px 14px',
                    fontSize: 14,
                    color: EDITORIAL_PALETTE.pierre,
                  }}
                >
                  Aucune étagère pour le moment. Créez-en une ci-dessus pour organiser vos lectures.
                </div>
              ) : (
                state.shelves.map((shelf, idx) => {
                  const bookCount = state.books.filter((b) =>
                    b.shelfIds.includes(shelf.id)
                  ).length;

                  return (
                    <div
                      key={shelf.id}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                        gap: 8,
                        padding: '10px 12px 10px 14px',
                        borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
                      }}
                    >
                      <div style={{ minWidth: 0, flex: 1 }}>
                        <div
                          style={{
                            fontSize: 15,
                            fontWeight: 500,
                            color: EDITORIAL_PALETTE.encre,
                            whiteSpace: 'nowrap',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {shelf.name}
                        </div>
                        <div style={{ fontSize: 12, color: EDITORIAL_PALETTE.pierre, marginTop: 2 }}>
                          {formatShelfBookCount(bookCount)}
                        </div>
                      </div>

                      <div style={{ display: 'flex', alignItems: 'center', gap: 4 }}>
                        <button
                          type="button"
                          aria-label={`Renommer ${shelf.name}`}
                          onClick={() => setShelfToRename(shelf)}
                          style={{
                            minWidth: 36,
                            minHeight: 36,
                            borderRadius: 8,
                            border: 'none',
                            backgroundColor: EDITORIAL_PALETTE.papier,
                            color: EDITORIAL_PALETTE.encre,
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            cursor: 'pointer',
                          }}
                        >
                          <SFSymbol name="pencil" size={15} color={EDITORIAL_PALETTE.encre} />
                        </button>
                        <button
                          type="button"
                          aria-label={`Supprimer ${shelf.name}`}
                          onClick={() => setShelfToDelete(shelf)}
                          style={{
                            minWidth: 36,
                            minHeight: 36,
                            borderRadius: 8,
                            border: 'none',
                            backgroundColor: 'rgba(217, 56, 41, 0.08)',
                            color: EDITORIAL_PALETTE.destructiveRed,
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            cursor: 'pointer',
                          }}
                        >
                          <SFSymbol
                            name="trash"
                            size={15}
                            color={EDITORIAL_PALETTE.destructiveRed}
                          />
                        </button>
                      </div>
                    </div>
                  );
                })
              )}
            </div>
          </section>
        </div>
      </IOSBottomSheet>

      {/* Rename Shelf Alert */}
      <IOSAlertDialog
        isOpen={shelfToRename !== null}
        variant="alert"
        title="Renommer l'étagère"
        message={
          shelfToRename
            ? `Choisissez un nouveau nom pour « ${shelfToRename.name} ».`
            : undefined
        }
        actions={[]}
        onDismiss={() => setShelfToRename(null)}
        inputConfig={
          shelfToRename
            ? {
                initialValue: shelfToRename.name,
                placeholder: "Nom de l'étagère",
                submitLabel: 'Enregistrer',
                onSubmit: (value) => {
                  renameShelf(shelfToRename.id, value);
                  setShelfToRename(null);
                },
              }
            : undefined
        }
      />

      {/* Delete Shelf Confirmation Dialog */}
      <IOSAlertDialog
        isOpen={shelfToDelete !== null}
        variant="actionSheet"
        title="Supprimer cette étagère ?"
        message={
          shelfToDelete
            ? `L'étagère « ${shelfToDelete.name} » sera supprimée. Vos livres resteront dans votre bibliothèque.`
            : undefined
        }
        onDismiss={() => setShelfToDelete(null)}
        actions={[
          {
            label: 'Supprimer',
            role: 'destructive',
            onPress: () => {
              if (shelfToDelete) deleteShelf(shelfToDelete.id);
              setShelfToDelete(null);
            },
          },
          {
            label: 'Annuler',
            role: 'cancel',
            onPress: () => setShelfToDelete(null),
          },
        ]}
      />
    </>
  );
}
