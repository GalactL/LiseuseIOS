import React, { useState } from 'react';
import { RECOMMENDED_FRENCH_SOURCES } from '../data/demoLibrary';
import { IOSAlertDialog } from '../ios/IOSAlertDialog';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import {
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from '../store/useLiseuseStore';
import {
  getGlassHeaderStyle,
  getGlassSurfaceStyle,
  GLASS_RADII,
} from '../tokens/liquidGlassTokens';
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
 * iOS Liquid Glass replica of `AuthorizedSourcesSettingsView.swift`:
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
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();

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

  const groupHeaderStyle: React.CSSProperties = {
    fontSize: 12,
    fontWeight: 600,
    textTransform: 'uppercase',
    letterSpacing: '0.04em',
    color: theme.textSecondary,
    padding: '0 8px 6px',
  };

  const groupCardStyle: React.CSSProperties = {
    borderRadius: GLASS_RADII.sectionCard,
    ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
    overflow: 'hidden',
  };

  const editorFieldStyle = (withBorder: boolean): React.CSSProperties => ({
    display: 'flex',
    flexDirection: 'column',
    gap: 4,
    padding: '10px 14px',
    borderTop: withBorder ? `1px solid ${theme.hairline}` : 'none',
  });

  const editorInputStyle: React.CSSProperties = {
    border: 'none',
    outline: 'none',
    background: 'transparent',
    fontSize: 14.5,
    color: theme.textPrimary,
    fontFamily: 'var(--font-ios-sans)',
    padding: 0,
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
      <div
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          paddingBottom: 'var(--lg-tabbar-clearance, 104px)',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        {/* Frosted Liquid Glass Sticky Navigation Bar */}
        <header
          className="lg-glass-header"
          style={{
            position: 'sticky',
            top: 0,
            zIndex: 15,
            ...getGlassHeaderStyle(theme, reducedGlass),
            paddingTop: safeAreaTop + 4,
            paddingBottom: 8,
            paddingLeft: 8,
            paddingRight: 10,
            display: 'grid',
            gridTemplateColumns: 'minmax(86px, auto) 1fr minmax(44px, auto)',
            alignItems: 'center',
            flexShrink: 0,
          }}
        >
          <button
            type="button"
            className="lg-pressable"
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
              color: theme.accentText,
              cursor: 'pointer',
            }}
          >
            <SFSymbol
              name="chevron.backward"
              size={18}
              color={theme.accentText}
              strokeWidth={2.2}
            />
            <span>Réglages</span>
          </button>

          <h1
            style={{
              margin: 0,
              fontSize: 16.5,
              fontWeight: 600,
              textAlign: 'center',
              color: theme.textPrimary,
            }}
          >
            Sites autorisés
          </h1>

          <button
            type="button"
            className="lg-glass lg-pressable"
            aria-label="Ajouter un site autorisé"
            onClick={openAddEditor}
            style={{
              justifySelf: 'end',
              width: 36,
              height: 36,
              borderRadius: GLASS_RADII.circleBtn,
              ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              cursor: 'pointer',
              padding: 0,
            }}
          >
            <SFSymbol name="plus" size={19} color={theme.accentText} strokeWidth={2.2} />
          </button>
        </header>

        <div
          style={{
            paddingTop: 16,
            paddingLeft: 16,
            paddingRight: 16,
            display: 'flex',
            flexDirection: 'column',
            gap: 22,
          }}
        >
        {/* Section 1: Vos sites autorisés */}
        <section>
          <div style={groupHeaderStyle}>Vos sites autorisés</div>
          <div className="lg-glass" style={groupCardStyle}>
            {state.webSources.length === 0 ? (
              <div style={{ padding: '14px 16px' }}>
                <div
                  style={{
                    fontFamily: 'var(--font-ios-serif)',
                    fontSize: 16,
                    fontWeight: 500,
                    color: theme.textPrimary,
                    marginBottom: 4,
                  }}
                >
                  Aucun site autorisé
                </div>
                <div style={{ fontSize: 13, lineHeight: 1.45, color: theme.textSecondary }}>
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
                    borderTop: idx > 0 ? `1px solid ${theme.hairline}` : 'none',
                  }}
                >
                  <button
                    type="button"
                    className="lg-pressable"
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
                          color: theme.textPrimary,
                        }}
                      >
                        {source.name}
                      </span>
                      {!source.isEnabled && (
                        <span
                          style={{
                            padding: '1.5px 7px',
                            borderRadius: GLASS_RADII.pill,
                            backgroundColor: theme.glassSubtleBg,
                            border: `1px solid ${theme.hairline}`,
                            fontSize: 11,
                            color: theme.textSecondary,
                          }}
                        >
                          Désactivé
                        </span>
                      )}
                    </div>
                    <div
                      style={{
                        fontSize: 12,
                        color: theme.textSecondary,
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
                        color: theme.textSecondary,
                        marginTop: 2,
                      }}
                    >
                      Domaines : {source.allowedHosts.join(', ')}
                    </div>
                  </button>

                  <button
                    type="button"
                    className="lg-pressable"
                    aria-label={`Supprimer ${source.name}`}
                    onClick={() => setSourceToDelete(source)}
                    style={{
                      width: 34,
                      height: 34,
                      borderRadius: 10,
                      border: 'none',
                      backgroundColor: theme.destructiveTintBg,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      cursor: 'pointer',
                      flexShrink: 0,
                    }}
                  >
                    <SFSymbol name="trash" size={14} color={theme.destructive} />
                  </button>
                </div>
              ))
            )}
          </div>
        </section>

        {/* Section 2: Sources francophones recommandées */}
        <section>
          <div style={groupHeaderStyle}>Sources francophones recommandées</div>
          <div className="lg-glass" style={groupCardStyle}>
            {RECOMMENDED_FRENCH_SOURCES.map((preset, idx) => {
              const isAdded = state.webSources.some(
                (s) => s.baseUrl.toLowerCase() === preset.baseUrl.toLowerCase()
              );
              return (
                <div
                  key={preset.id}
                  style={{
                    padding: '12px 14px',
                    borderTop: idx > 0 ? `1px solid ${theme.hairline}` : 'none',
                    display: 'flex',
                    alignItems: 'flex-start',
                    gap: 10,
                  }}
                >
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div style={{ fontSize: 14, fontWeight: 600, color: theme.textPrimary }}>
                      {preset.name}
                    </div>
                    <div
                      style={{
                        marginTop: 3,
                        fontSize: 12,
                        lineHeight: 1.4,
                        color: theme.textSecondary,
                      }}
                    >
                      {preset.shortDescription}
                    </div>
                    <div
                      style={{
                        marginTop: 4,
                        fontFamily: 'var(--font-ios-mono)',
                        fontSize: 11,
                        color: theme.textSecondary,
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
                        color: theme.accentText,
                        flexShrink: 0,
                        paddingTop: 2,
                      }}
                    >
                      <SFSymbol
                        name="checkmark.circle.fill"
                        size={14}
                        color={theme.accentText}
                      />
                      <span>Ajoutée</span>
                    </div>
                  ) : (
                    <button
                      type="button"
                      className="lg-pressable"
                      onClick={() => addRecommendedSource(preset.id)}
                      style={{
                        padding: '6px 12px',
                        borderRadius: GLASS_RADII.pill,
                        border: 'none',
                        backgroundColor: theme.accentButtonBg,
                        color: theme.accentButtonText,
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
              color: theme.textSecondary,
            }}
          >
            Ces bibliothèques publiques et libres de droits s'ouvrent dans un navigateur cloisonné
            strictement limité aux domaines indiqués.
          </p>
        </section>
        </div>
      </div>

      {/* Add / Edit Web Source Modal Sheet */}
      <IOSBottomSheet
        isOpen={editorMode !== null}
        onClose={() => setEditorMode(null)}
        title={editorMode === 'add' ? 'Nouveau site autorisé' : 'Modifier le site'}
        leadingAction={
          <button
            type="button"
            className="lg-pressable"
            onClick={() => setEditorMode(null)}
            style={{
              border: 'none',
              background: 'transparent',
              padding: '6px 8px',
              fontSize: 15,
              color: theme.textSecondary,
              cursor: 'pointer',
            }}
          >
            Annuler
          </button>
        }
        trailingAction={
          <button
            type="button"
            className="lg-pressable"
            onClick={handleSaveEditor}
            style={{
              border: 'none',
              background: 'transparent',
              padding: '6px 8px',
              fontSize: 15,
              fontWeight: 600,
              color: theme.accentText,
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
            <div className="lg-glass" style={groupCardStyle}>
              <label style={editorFieldStyle(false)}>
                <span style={{ fontSize: 11.5, color: theme.textSecondary }}>Nom du site</span>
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
                <span style={{ fontSize: 11.5, color: theme.textSecondary }}>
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
                <span style={{ fontSize: 11.5, color: theme.textSecondary }}>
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
                  borderTop: `1px solid ${theme.hairline}`,
                }}
              >
                <span style={{ fontSize: 15, color: theme.textPrimary }}>Activé</span>
                <IOSToggle
                  checked={formEnabled}
                  onChange={setFormEnabled}
                  ariaLabel="Activé"
                  activeColor={theme.accentFill}
                />
              </div>
            </div>

            {formError && (
              <div
                role="alert"
                style={{
                  marginTop: 8,
                  padding: '0 6px',
                  fontSize: 12.5,
                  color: theme.destructive,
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
