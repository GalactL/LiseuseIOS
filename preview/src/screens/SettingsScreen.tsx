import React from 'react';
import { IOSNavigationStack } from '../ios/IOSNavigationStack';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol, type SFSymbolName } from '../ios/SFSymbol';
import {
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from '../store/useLiseuseStore';
import {
  getGlassActivePillStyle,
  getGlassHeaderStyle,
  getGlassSurfaceStyle,
  GLASS_RADII,
} from '../tokens/liquidGlassTokens';
import { AuthorizedSourcesSettingsScreen } from './AuthorizedSourcesSettingsScreen';

export interface SettingsScreenProps {
  safeAreaTop: number;
  isAuthorizedSourcesPushed: boolean;
  onPushAuthorizedSources: () => void;
  onPopAuthorizedSources: () => void;
}

interface SecurityRowSpec {
  icon: SFSymbolName;
  title: string;
  detail: string;
}

const SECURITY_ROWS: readonly SecurityRowSpec[] = [
  {
    icon: 'lock.fill',
    title: 'HTTPS obligatoire',
    detail:
      'Les liens HTTP non chiffrés et les adresses locales ou privées sont bloqués automatiquement.',
  },
  {
    icon: 'safari',
    title: 'Navigateur cloisonné éphémère',
    detail:
      'La navigation est limitée à vos domaines autorisés, sans cookies ni historique conservés.',
  },
  {
    icon: 'lock.shield',
    title: 'Coffre-fort local chiffré AES-GCM',
    detail:
      'Vos livres, couvertures et réglages restent chiffrés localement sur cet appareil.',
  },
  {
    icon: 'hand.raised',
    title: 'Aucune télémétrie',
    detail: 'Aucun compte requis, aucun suivi et aucune requête réseau en arrière-plan.',
  },
];

function formatSitesSummary(count: number): string {
  if (count === 0) return 'Aucun';
  if (count === 1) return '1 site';
  return `${count} sites`;
}

/**
 * iOS Liquid Glass Settings screen with Apparence (Clair / Sombre) selector,
 * Sources publiques intégrées, Sites autorisés navigation push, and Sécurité et confidentialité.
 */
export function SettingsScreen({
  safeAreaTop,
  isAuthorizedSourcesPushed,
  onPushAuthorizedSources,
  onPopAuthorizedSources,
}: SettingsScreenProps): React.ReactElement {
  const { state, toggleInternetArchive, setAppearanceMode, setReducedGlass } = useLiseuseStore();
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();

  const sectionHeaderStyle: React.CSSProperties = {
    fontSize: 12,
    fontWeight: 600,
    textTransform: 'uppercase',
    letterSpacing: '0.04em',
    color: theme.textSecondary,
    padding: '0 8px 6px',
  };

  const sectionCardStyle: React.CSSProperties = {
    borderRadius: GLASS_RADII.sectionCard,
    ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
    overflow: 'hidden',
  };

  const sectionFooterStyle: React.CSSProperties = {
    margin: '7px 8px 0',
    fontSize: 12,
    lineHeight: 1.4,
    color: theme.textSecondary,
  };

  const isLight = state.appearanceMode === 'light';
  const isDark = state.appearanceMode === 'dark';

  const activeSegmentStyle = getGlassActivePillStyle(theme, reducedGlass);

  const rootView = (
    <div
      style={{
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
        data-testid="settings-scroll-container"
        style={{
          flex: 1,
          minHeight: 0,
          paddingBottom: 'var(--lg-tabbar-clearance, 104px)',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        <header
          className="lg-glass-header"
          style={{
            position: 'sticky',
            top: 0,
            zIndex: 15,
            paddingTop: safeAreaTop + 14,
            paddingLeft: 18,
            paddingRight: 18,
            paddingBottom: 10,
            ...getGlassHeaderStyle(theme, reducedGlass),
            flexShrink: 0,
          }}
        >
          <h1
            style={{
              margin: 0,
              fontSize: 32,
              fontWeight: 700,
              letterSpacing: '-0.028em',
              lineHeight: 1.12,
              color: theme.textPrimary,
            }}
          >
            Réglages
          </h1>
        </header>

        <div
          style={{
            paddingTop: 14,
            paddingLeft: 16,
            paddingRight: 16,
            display: 'flex',
            flexDirection: 'column',
            gap: 22,
          }}
        >
        {/* Top Section: Apparence */}
        <section>
          <div style={sectionHeaderStyle}>Apparence</div>
          <div className="lg-glass" style={sectionCardStyle}>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 10,
                padding: '10px 14px',
                minHeight: 52,
                flexWrap: 'wrap',
              }}
            >
              <span style={{ fontSize: 15.5, color: theme.textPrimary }}>
                Thème de l'application
              </span>
              <div
                role="radiogroup"
                aria-label="Thème de l'application"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 3,
                  padding: 3,
                  borderRadius: GLASS_RADII.segmentedTrack,
                  backgroundColor: theme.glassSubtleBg,
                  border: `1px solid ${theme.hairline}`,
                  flexShrink: 0,
                }}
              >
                <button
                  type="button"
                  role="radio"
                  aria-checked={isLight}
                  className="lg-pressable"
                  onClick={() => setAppearanceMode('light')}
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 5,
                    padding: '6px 11px',
                    borderRadius: GLASS_RADII.segmentedTrack - 3,
                    ...(isLight
                      ? activeSegmentStyle
                      : {
                          border: '1px solid transparent',
                          backgroundColor: 'transparent',
                          color: theme.textPrimary,
                          boxShadow: 'none',
                        }),
                    fontSize: 13,
                    fontWeight: isLight ? 600 : 500,
                    cursor: 'pointer',
                  }}
                >
                  <SFSymbol
                    name="sun.max"
                    size={14}
                    color={isLight ? theme.accentButtonText : theme.textSecondary}
                  />
                  <span>Clair</span>
                </button>
                <button
                  type="button"
                  role="radio"
                  aria-checked={isDark}
                  className="lg-pressable"
                  onClick={() => setAppearanceMode('dark')}
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 5,
                    padding: '6px 11px',
                    borderRadius: GLASS_RADII.segmentedTrack - 3,
                    ...(isDark
                      ? activeSegmentStyle
                      : {
                          border: '1px solid transparent',
                          backgroundColor: 'transparent',
                          color: theme.textPrimary,
                          boxShadow: 'none',
                        }),
                    fontSize: 13,
                    fontWeight: isDark ? 600 : 500,
                    cursor: 'pointer',
                  }}
                >
                  <SFSymbol
                    name="moon"
                    size={14}
                    color={isDark ? theme.accentButtonText : theme.textSecondary}
                  />
                  <span>Sombre</span>
                </button>
              </div>
            </div>

            {/* Effet verre réduit ("peu glass") toggle */}
            <div
              style={{
                borderTop: `1px solid ${theme.hairline}`,
                padding: '10px 14px 12px',
                display: 'flex',
                flexDirection: 'column',
                gap: 6,
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: 10,
                  minHeight: 34,
                }}
              >
                <span style={{ fontSize: 15.5, color: theme.textPrimary }}>
                  Effet verre réduit
                </span>
                <IOSToggle
                  checked={state.reducedGlass}
                  onChange={setReducedGlass}
                  ariaLabel="Effet verre réduit"
                  activeColor={theme.accentFill}
                />
              </div>
              <p
                style={{
                  margin: 0,
                  fontSize: 12,
                  lineHeight: 1.4,
                  color: theme.textSecondary,
                }}
              >
                Réduit les flous et reflets pour gagner en fluidité sur les appareils moins
                puissants ou pour un rendu plus sobre.
              </p>
            </div>
          </div>
          <p style={sectionFooterStyle}>
            Les lecteurs EPUB et PDF conservent leurs thèmes dédiés Papier, Sépia et Nuit.
          </p>
        </section>

        {/* Section 1: Sources publiques intégrées */}
        <section>
          <div style={sectionHeaderStyle}>Sources publiques intégrées</div>
          <div className="lg-glass" style={sectionCardStyle}>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                padding: '10px 14px',
                minHeight: 48,
              }}
            >
              <span style={{ fontSize: 15.5, color: theme.textPrimary }}>
                Internet Archive
              </span>
              <IOSToggle
                checked={state.isInternetArchiveEnabled}
                onChange={toggleInternetArchive}
                ariaLabel="Internet Archive"
                activeColor={theme.accentFill}
              />
            </div>
          </div>
          <p style={sectionFooterStyle}>
            Rechercher et importer des livres du domaine public en EPUB ou PDF. Aucune requête n'est
            envoyée automatiquement.
          </p>
        </section>

        {/* Section 2: Sites autorisés */}
        <section>
          <div style={sectionHeaderStyle}>Sites autorisés</div>
          <div className="lg-glass" style={sectionCardStyle}>
            <button
              type="button"
              className="lg-pressable"
              onClick={onPushAuthorizedSources}
              aria-label={`Sites autorisés, ${formatSitesSummary(state.webSources.length)}`}
              style={{
                width: '100%',
                minHeight: 48,
                padding: '11px 14px',
                border: 'none',
                backgroundColor: 'transparent',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 10,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span style={{ fontSize: 15.5, color: theme.textPrimary }}>
                Sites autorisés
              </span>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
                <span style={{ fontSize: 14.5, color: theme.textSecondary }}>
                  {formatSitesSummary(state.webSources.length)}
                </span>
                <SFSymbol name="chevron.right" size={14} color={theme.textSecondary} />
              </div>
            </button>
          </div>
          <p style={sectionFooterStyle}>
            Gérez les domaines autorisés dans le navigateur cloisonné et ajoutez en un geste les
            bibliothèques francophones du domaine public.
          </p>
        </section>

        {/* Section 3: Sécurité et confidentialité */}
        <section>
          <div style={sectionHeaderStyle}>Sécurité et confidentialité</div>
          <div className="lg-glass" style={sectionCardStyle}>
            {SECURITY_ROWS.map((row, idx) => (
              <div
                key={row.title}
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 12,
                  padding: '11px 14px',
                  borderTop: idx > 0 ? `1px solid ${theme.hairline}` : 'none',
                }}
              >
                <div
                  style={{
                    width: 24,
                    display: 'flex',
                    justifyContent: 'center',
                    paddingTop: 2,
                    flexShrink: 0,
                  }}
                >
                  <SFSymbol name={row.icon} size={16} color={theme.accentText} />
                </div>
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div
                    style={{
                      fontSize: 14.5,
                      fontWeight: 500,
                      color: theme.textPrimary,
                    }}
                  >
                    {row.title}
                  </div>
                  <div
                    style={{
                      marginTop: 2,
                      fontSize: 12,
                      lineHeight: 1.4,
                      color: theme.textSecondary,
                    }}
                  >
                    {row.detail}
                  </div>
                </div>
              </div>
            ))}
          </div>
        </section>
        </div>
      </div>
    </div>
  );

  return (
    <IOSNavigationStack
      rootView={rootView}
      pushedView={
        isAuthorizedSourcesPushed ? (
          <AuthorizedSourcesSettingsScreen
            safeAreaTop={safeAreaTop}
            onBack={onPopAuthorizedSources}
          />
        ) : null
      }
      onPop={onPopAuthorizedSources}
    />
  );
}
