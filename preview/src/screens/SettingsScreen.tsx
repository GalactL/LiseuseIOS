import React from 'react';
import { IOSNavigationStack } from '../ios/IOSNavigationStack';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol, type SFSymbolName } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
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
 * Exact 1:1 replica of `SettingsView.swift`:
 * Grouped inset form on `papier` with EXACTLY 3 sections and IOSNavigationStack push
 * to `AuthorizedSourcesSettingsScreen` (supporting interactive left-edge swipe back).
 */
export function SettingsScreen({
  safeAreaTop,
  isAuthorizedSourcesPushed,
  onPushAuthorizedSources,
  onPopAuthorizedSources,
}: SettingsScreenProps): React.ReactElement {
  const { state, toggleInternetArchive } = useLiseuseStore();

  const rootView = (
    <div
      style={{
        flex: 1,
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: EDITORIAL_PALETTE.papier,
        color: EDITORIAL_PALETTE.encre,
        minHeight: 0,
      }}
    >
      <header
        style={{
          paddingTop: safeAreaTop + 14,
          paddingLeft: 18,
          paddingRight: 18,
          paddingBottom: 10,
          backgroundColor: EDITORIAL_PALETTE.papier,
          flexShrink: 0,
        }}
      >
        <h1
          style={{
            margin: 0,
            fontSize: 32,
            fontWeight: 700,
            letterSpacing: '-0.025em',
            lineHeight: 1.12,
            color: EDITORIAL_PALETTE.encre,
          }}
        >
          Réglages
        </h1>
      </header>

      <div
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          padding: '8px 16px 28px',
          display: 'flex',
          flexDirection: 'column',
          gap: 22,
        }}
      >
        {/* Section 1: Sources publiques intégrées */}
        <section>
          <div style={sectionHeaderStyle}>Sources publiques intégrées</div>
          <div style={sectionCardStyle}>
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                padding: '10px 14px',
                minHeight: 48,
              }}
            >
              <span style={{ fontSize: 15.5, color: EDITORIAL_PALETTE.encre }}>
                Internet Archive
              </span>
              <IOSToggle
                checked={state.isInternetArchiveEnabled}
                onChange={toggleInternetArchive}
                ariaLabel="Internet Archive"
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
          <div style={sectionCardStyle}>
            <button
              type="button"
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
              <span style={{ fontSize: 15.5, color: EDITORIAL_PALETTE.encre }}>
                Sites autorisés
              </span>
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
                <span style={{ fontSize: 14.5, color: EDITORIAL_PALETTE.pierre }}>
                  {formatSitesSummary(state.webSources.length)}
                </span>
                <SFSymbol name="chevron.right" size={14} color={EDITORIAL_PALETTE.pierre} />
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
          <div style={sectionCardStyle}>
            {SECURITY_ROWS.map((row, idx) => (
              <div
                key={row.title}
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 12,
                  padding: '11px 14px',
                  borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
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
                  <SFSymbol name={row.icon} size={16} color={EDITORIAL_PALETTE.encre} />
                </div>
                <div style={{ flex: 1, minWidth: 0 }}>
                  <div
                    style={{
                      fontSize: 14.5,
                      fontWeight: 500,
                      color: EDITORIAL_PALETTE.encre,
                    }}
                  >
                    {row.title}
                  </div>
                  <div
                    style={{
                      marginTop: 2,
                      fontSize: 12,
                      lineHeight: 1.4,
                      color: EDITORIAL_PALETTE.pierre,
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

const sectionHeaderStyle: React.CSSProperties = {
  fontSize: 12,
  fontWeight: 600,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: EDITORIAL_PALETTE.pierre,
  padding: '0 8px 6px',
};

const sectionCardStyle: React.CSSProperties = {
  borderRadius: 12,
  backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
  overflow: 'hidden',
};

const sectionFooterStyle: React.CSSProperties = {
  margin: '7px 8px 0',
  fontSize: 12,
  lineHeight: 1.4,
  color: EDITORIAL_PALETTE.pierre,
};
