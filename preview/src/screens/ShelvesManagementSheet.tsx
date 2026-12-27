import React, { useState } from 'react';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import {
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from '../store/useLiseuseStore';
import { getGlassSurfaceStyle, GLASS_RADII } from '../tokens/liquidGlassTokens';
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
 * iOS Liquid Glass replica of `ShelvesManagementSheet.swift`:
 * Section Nouvelle étagère (input + Ajouter), Section Vos étagères (count, Renommer alert, Supprimer dialog).
 */
export function ShelvesManagementSheet({
  isOpen,
  onClose,
}: ShelvesManagementSheetProps): React.ReactElement | null {
  const { state, createShelf, renameShelf, deleteShelf } = useLiseuseStore();
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();
  const [newName, setNewName] = useState('');
  const [shelfToRename, setShelfToRename] = useState<Shelf | null>(null);
  const [shelfToDelete, setShelfToDelete] = useState<Shelf | null>(null);

  if (!isOpen) return null;

  const canAdd = Boolean(newName.trim());

  const handleAdd = () => {
    const trimmed = newName.trim();
    if (!trimmed) return;
    createShelf(trimmed);
    setNewName('');
  };

  const sectionLabelStyle: React.CSSProperties = {
    fontSize: 12,
    fontWeight: 600,
    textTransform: 'uppercase',
    letterSpacing: '0.04em',
    color: theme.textSecondary,
    padding: '0 8px 6px',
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
            <div style={sectionLabelStyle}>Nouvelle étagère</div>
            <div
              className="lg-glass"
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 8,
                padding: '8px 10px',
                borderRadius: GLASS_RADII.sectionCard,
                ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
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
                  color: theme.textPrimary,
                  padding: '6px 4px',
                  fontFamily: 'var(--font-ios-sans)',
                }}
              />
              <button
                type="button"
                className="lg-pressable"
                disabled={!canAdd}
                onClick={handleAdd}
                style={{
                  padding: '8px 14px',
                  borderRadius: GLASS_RADII.pill,
                  border: 'none',
                  backgroundColor: canAdd ? theme.accentButtonBg : theme.glassSubtleBg,
                  color: canAdd ? theme.accentButtonText : theme.textSecondary,
                  fontSize: 13.5,
                  fontWeight: 600,
                  cursor: canAdd ? 'pointer' : 'default',
                }}
              >
                Ajouter
              </button>
            </div>
          </section>

          {/* Section 2: Vos étagères */}
          <section>
            <div style={sectionLabelStyle}>Vos étagères</div>
            <div
              className="lg-glass"
              style={{
                borderRadius: GLASS_RADII.sectionCard,
                ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
                overflow: 'hidden',
              }}
            >
              {state.shelves.length === 0 ? (
                <div
                  style={{
                    padding: '16px 14px',
                    fontSize: 14,
                    color: theme.textSecondary,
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
                        borderTop: idx > 0 ? `1px solid ${theme.hairline}` : 'none',
                      }}
                    >
                      <div style={{ minWidth: 0, flex: 1 }}>
                        <div
                          style={{
                            fontSize: 15,
                            fontWeight: 500,
                            color: theme.textPrimary,
                            whiteSpace: 'nowrap',
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {shelf.name}
                        </div>
                        <div style={{ fontSize: 12, color: theme.textSecondary, marginTop: 2 }}>
                          {formatShelfBookCount(bookCount)}
                        </div>
                      </div>

                      <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                        <button
                          type="button"
                          className="lg-pressable"
                          aria-label={`Renommer ${shelf.name}`}
                          onClick={() => setShelfToRename(shelf)}
                          style={{
                            minWidth: 36,
                            minHeight: 36,
                            borderRadius: 10,
                            border: 'none',
                            backgroundColor: theme.glassSubtleBg,
                            color: theme.textPrimary,
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            cursor: 'pointer',
                          }}
                        >
                          <SFSymbol name="pencil" size={15} color={theme.textPrimary} />
                        </button>
                        <button
                          type="button"
                          className="lg-pressable"
                          aria-label={`Supprimer ${shelf.name}`}
                          onClick={() => setShelfToDelete(shelf)}
                          style={{
                            minWidth: 36,
                            minHeight: 36,
                            borderRadius: 10,
                            border: 'none',
                            backgroundColor: theme.destructiveTintBg,
                            color: theme.destructive,
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            cursor: 'pointer',
                          }}
                        >
                          <SFSymbol name="trash" size={15} color={theme.destructive} />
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
