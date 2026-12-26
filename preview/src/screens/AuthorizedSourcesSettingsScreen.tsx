import React, { useState } from 'react';
import { RECOMMENDED_FRENCH_SOURCES } from '../data/demoLibrary';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import type { WebSource } from '../types/models';
import {
  isLocalOrPrivateHost,
  parseAllowedHostsInput,
  validateHttpsUrl,
} from '../utils/urlSecurity';

export interface AuthorizedSourcesSettingsScreenProps {
  safeAreaTop: number;
  onBack: () => void;
}

/**
 * Exact 1:1 replica of `AuthorizedSourcesSettingsView.swift`:
 * Vos sites autorisés + all 5 Sources francophones recommandées + editor sheet.
 */
export function AuthorizedSourcesSettingsScreen({
  safeAreaTop,
  onBack,
}: AuthorizedSourcesSettingsScreenProps): React.ReactElement {
  const {
    state,
    addWebSource,
    updateWebSource,
    deleteWebSource,
    addRecommendedSource,
  } = useLiseuseStore();

  const [editorMode, setEditorMode] = useState<'add' | WebSource | null>(null);
  const [sourceToDelete, setSourceToDelete] = useState<WebSource | null>(null);

  const [formName, setFormName] = useState('');
  const [formUrl, setFormUrl] = useState('');
  const [formHosts, setFormHosts] = useState('');
  const [formEnabled, setFormEnabled] = useState(true);
  const [formError, setFormError] = useState<string | null>(null);

  const openAddEditor = () => {
    setFormName('');
    setFormUrl('');
    setFormHosts('');
    setFormEnabled(true);
    setFormError(null);
    setEditorMode('add');
  };

  const openEditEditor = (source: WebSource) => {
    setFormName(source.name);
    setFormUrl(source.baseUrl);
    setFormHosts(source.allowedHosts.join(', '));
    setFormEnabled(source.isEnabled);
    setFormError(null);
    setEditorMode(source);
  };

  const handleSaveEditor = () => {
    const trimmedName = formName.trim();
    if (!trimmedName) {
      setFormError('Le nom du site ne peut pas être vide.');
      return;
    }

    const urlCheck = validateHttpsUrl(formUrl);
    if (!urlCheck.ok || !urlCheck.host) {
      setFormError(urlCheck.error ?? "L'adresse HTTPS est invalide.");
      return;
    }

    const parsedHosts = parseAllowedHostsInput(formHosts);
    const hosts = parsedHosts.length > 0 ? parsedHosts : [urlCheck.host];
    if (hosts.some((h) => isLocalOrPrivateHost(h))) {
      setFormError(
        'Les domaines locaux ou privés (localhost, réseau interne) sont bloqués pour votre sécurité.'
      );
      return;
    }

    if (editorMode === 'add') {
      addWebSource({
        name: trimmedName,
        baseUrl: formUrl.trim(),
        allowedHosts: hosts,
        isEnabled: formEnabled,
      });
    } else if (editorMode) {
      updateWebSource(editorMode.id, {
        name: trimmedName,
        baseUrl: formUrl.trim(),
        allowedHosts: hosts,
        isEnabled: formEnabled,
      });
    }
    setEditorMode(null);
  };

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
      {/* Inline iOS Navigation Bar */}
      <header
        style={{
          paddingTop: safeAreaTop + 4,
          paddingBottom: 8,
          paddingLeft: 6,
          paddingRight: 8,
          backgroundColor: EDITORIAL_PALETTE.papier,
          borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
          display: 'grid',
          gridTemplateColumns: 'minmax(86px, auto) 1fr minmax(44px, auto)',
          alignItems: 'center',
          flexShrink: 0,
        }}
      >
        <button
          type="button"
          onClick={onBack}
          aria-label="Retour aux Réglages"
          style={{
            justifySelf: 'start',
            minHeight: 40,
            padding: '0 6px',
            border: 'none',
            background: 'transparent',
            display: 'inline-flex',
            alignItems: 'center',
            gap: 2,
            fontSize: 15,
            fontWeight: 500,
            color: EDITORIAL_PALETTE.encre,
            cursor: 'pointer',
          }}
        >
          <SFSymbol name="chevron.backward" size={18} color={EDITORIAL_PALETTE.encre} strokeWidth={2.2} />
          <span>Réglages</span>
        </button>

        <h1
          style={{
            margin: 0,
            fontSize: 16.5,
            fontWeight: 600,
            textAlign: 'center',
            color: EDITORIAL_PALETTE.encre,
          }}
        >
          Sites autorisés
        </h1>

        <button
          type="button"
          aria-label="Ajouter un site autorisé"
          onClick={openAddEditor}
          style={{
            justifySelf: 'end',
            width: 40,
            height: 40,
            border: 'none',
            background: 'transparent',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            cursor: 'pointer',
          }}
        >
          <SFSymbol name="plus" size={20} color={EDITORIAL_PALETTE.encre} strokeWidth={2} />
        </button>
      </header>

      <div
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          padding: '16px 16px 28px',
          display: 'flex',
          flexDirection: 'column',
          gap: 22,
        }}
      >
        {/* Section 1: Vos sites autorisés */}
        <section>
          <div style={groupHeaderStyle}>Vos sites autorisés</div>
          <div style={groupCardStyle}>
            {state.webSources.length === 0 ? (
              <div style={{ padding: '14px 16px' }}>
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 16,
                    fontWeight: 500,
                    color: EDITORIAL_PALETTE.encre,
                    marginBottom: 4,
                  }}
                >
                  Aucun site autorisé
                </div>
                <div style={{ fontSize: 13, lineHeight: 1.45, color: EDITORIAL_PALETTE.pierre }}>
                  Ajoutez une bibliothèque HTTPS de confiance avec le bouton « + » ou activez une
                  source francophone recommandée ci-dessous.
                </div>
              </div>
            ) : (
              state.webSources.map((source, idx) => (
                <div
                  key={source.id}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: 8,
                    padding: '10px 10px 10px 14px',
                    borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
                  }}
                >
                  <button
                    type="button"
                    onClick={() => openEditEditor(source)}
                    style={{
                      flex: 1,
                      minWidth: 0,
                      border: 'none',
                      background: 'transparent',
                      padding: 0,
                      textAlign: 'left',
                      cursor: 'pointer',
                    }}
                  >
                    <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                      <span
                        style={{
                          fontSize: 14.5,
                          fontWeight: 500,
                          color: EDITORIAL_PALETTE.encre,
                        }}
                      >
                        {source.name}
                      </span>
                      {!source.isEnabled && (
                        <span
                          style={{
                            padding: '1.5px 7px',
                            borderRadius: 999,
                            backgroundColor: EDITORIAL_PALETTE.papier,
                            border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                            fontSize: 10.5,
                            color: EDITORIAL_PALETTE.pierre,
                          }}
                        >
                          Désactivé
                        </span>
                      )}
                    </div>
                    <div
                      style={{
                        fontSize: 12,
                        color: EDITORIAL_PALETTE.pierre,
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        marginTop: 2,
                      }}
                    >
                      {source.baseUrl}
                    </div>
                    <div
                      style={{
                        fontSize: 11,
                        color: EDITORIAL_PALETTE.pierre,
                        marginTop: 2,
                      }}
                    >
                      Domaines : {source.allowedHosts.join(', ')}
                    </div>
                  </button>

                  <button
                    type="button"
                    aria-label={`Supprimer ${source.name}`}
                    onClick={() => setSourceToDelete(source)}
                    style={{
                      width: 34,
                      height: 34,
                      borderRadius: 8,
                      border: 'none',
                      backgroundColor: 'rgba(217, 56, 41, 0.08)',
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      cursor: 'pointer',
                      flexShrink: 0,
                    }}
                  >
                    <SFSymbol name="trash" size={14} color={EDITORIAL_PALETTE.destructiveRed} />
                  </button>
                </div>
              ))
            )}
          </div>
        </section>

        {/* Section 2: Sources francophones recommandées */}
        <section>
          <div style={groupHeaderStyle}>Sources francophones recommandées</div>
          <div style={groupCardStyle}>
            {RECOMMENDED_FRENCH_SOURCES.map((preset, idx) => {
              const isAdded = state.webSources.some(
                (s) => s.baseUrl.toLowerCase() === preset.baseUrl.toLowerCase()
              );
              return (
                <div
                  key={preset.id}
                  style={{
                    padding: '12px 14px',
                    borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: 10,
                  }}
                >
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div style={{ fontSize: 14, fontWeight: 600, color: EDITORIAL_PALETTE.encre }}>
                      {preset.name}
                    </div>
                    <div
                      style={{
                        marginTop: 3,
                        fontSize: 12,
                        lineHeight: 1.4,
                        color: EDITORIAL_PALETTE.pierre,
                      }}
                    >
                      {preset.shortDescription}
                    </div>
                    <div
                      style={{
                        marginTop: 4,
                        fontFamily: 'var(--font-ios-mono)',
                        fontSize: 10.5,
                        color: EDITORIAL_PALETTE.pierre,
                      }}
                    >
                      {preset.allowedHosts.join(', ')}
                    </div>
                  </div>

                  {isAdded ? (
                    <div
                      style={{
                        display: 'inline-flex',
                        alignItems: 'center',
                        gap: 4,
                        fontSize: 12,
                        fontWeight: 500,
                        color: EDITORIAL_PALETTE.pierre,
                        flexShrink: 0,
                        paddingTop: 2,
                      }}
                    >
                      <SFSymbol
                        name="checkmark.circle.fill"
                        size={14}
                        color={EDITORIAL_PALETTE.pierre}
                      />
                      <span>Ajoutée</span>
                    </div>
                  ) : (
                    <button
                      type="button"
                      onClick={() => addRecommendedSource(preset.id)}
                      style={{
                        padding: '6px 12px',
                        borderRadius: 999,
                        border: 'none',
                        backgroundColor: EDITORIAL_PALETTE.encre,
                        color: EDITORIAL_PALETTE.papier,
                        fontSize: 12,
                        fontWeight: 600,
                        cursor: 'pointer',
                        flexShrink: 0,
                      }}
                    >
                      Ajouter
                    </button>
                  )}
                </div>
              );
            })}
          </div>
          <p
            style={{
              margin: '8px 8px 0',
              fontSize: 12,
              lineHeight: 1.4,
              color: EDITORIAL_PALETTE.pierre,
            }}
          >
            Ces bibliothèques publiques et libres de droits s'ouvrent dans un navigateur cloisonné
            strictement limité aux domaines indiqués.
          </p>
        </section>
      </div>

      {/* Add / Edit Web Source Modal Sheet */}
      <IOSBottomSheet
        isOpen={editorMode !== null}
        onClose={() => setEditorMode(null)}
        title={editorMode === 'add' ? 'Nouveau site autorisé' : 'Modifier le site'}
        leadingAction={
          <button
            type="button"
            onClick={() => setEditorMode(null)}
            style={{
              border: 'none',
              background: 'transparent',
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
            onClick={handleSaveEditor}
            style={{
              border: 'none',
              background: 'transparent',
              padding: '6px 8px',
              fontSize: 15,
              fontWeight: 600,
              color: EDITORIAL_PALETTE.encre,
              cursor: 'pointer',
            }}
          >
            {editorMode === 'add' ? 'Ajouter' : 'Enregistrer'}
          </button>
        }
      >
        <div style={{ padding: '16px 16px 28px', display: 'flex', flexDirection: 'column', gap: 18 }}>
          <section>
            <div style={groupHeaderStyle}>Site HTTPS</div>
            <div style={groupCardStyle}>
              <label style={editorFieldStyle(false)}>
                <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>Nom du site</span>
                <input
                  type="text"
                  value={formName}
                  onChange={(e) => setFormName(e.target.value)}
                  placeholder="Ex. Gallica (BnF)"
                  aria-label="Nom du site"
                  style={editorInputStyle}
                />
              </label>

              <label style={editorFieldStyle(true)}>
                <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>
                  URL de base (https://...)
                </span>
                <input
                  type="url"
                  value={formUrl}
                  onChange={(e) => setFormUrl(e.target.value)}
                  placeholder="https://..."
                  aria-label="URL de base"
                  style={editorInputStyle}
                />
              </label>

              <label style={editorFieldStyle(true)}>
                <span style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>
                  Domaines autorisés
                </span>
                <input
                  type="text"
                  value={formHosts}
                  onChange={(e) => setFormHosts(e.target.value)}
                  placeholder="exemple.org, cdn.exemple.org"
                  aria-label="Domaines autorisés"
                  style={editorInputStyle}
                />
              </label>

              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  padding: '10px 14px',
                  borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                }}
              >
                <span style={{ fontSize: 15, color: EDITORIAL_PALETTE.encre }}>Activé</span>
                <IOSToggle checked={formEnabled} onChange={setFormEnabled} ariaLabel="Activé" />
              </div>
            </div>

            {formError && (
              <div
                role="alert"
                style={{
                  marginTop: 8,
                  padding: '0 6px',
                  fontSize: 12.5,
                  color: EDITORIAL_PALETTE.destructiveRed,
                  fontWeight: 500,
                }}
              >
                {formError}
              </div>
            )}
          </section>
        </div>
      </IOSBottomSheet>

      {/* Delete Source Confirmation Dialog */}
      <IOSAlertDialog
        isOpen={sourceToDelete !== null}
        variant="actionSheet"
        title="Supprimer ce site autorisé ?"
        message={
          sourceToDelete
            ? `« ${sourceToDelete.name} » sera retiré de vos sites autorisés. Les livres déjà importés restent dans votre bibliothèque.`
            : undefined
        }
        onDismiss={() => setSourceToDelete(null)}
        actions={[
          {
            label: 'Supprimer',
            role: 'destructive',
            onPress: () => {
              if (sourceToDelete) deleteWebSource(sourceToDelete.id);
              setSourceToDelete(null);
            },
          },
          {
            label: 'Annuler',
            role: 'cancel',
            onPress: () => setSourceToDelete(null),
          },
        ]}
      />
    </div>
  );
}

const groupHeaderStyle: React.CSSProperties = {
  fontSize: 12,
  fontWeight: 600,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: EDITORIAL_PALETTE.pierre,
  padding: '0 8px 6px',
};

const groupCardStyle: React.CSSProperties = {
  borderRadius: 12,
  backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
  overflow: 'hidden',
};

function editorFieldStyle(withBorder: boolean): React.CSSProperties {
  return {
    display: 'flex',
    flexDirection: 'column',
    gap: 4,
    padding: '10px 14px',
    borderTop: withBorder ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
  };
}

const editorInputStyle: React.CSSProperties = {
  border: 'none',
  outline: 'none',
  background: 'transparent',
  fontSize: 14.5,
  color: EDITORIAL_PALETTE.encre,
  fontFamily: 'var(--font-ios-sans)',
  padding: 0,
};
