import React, { useMemo, useRef, useState } from 'react';
import { OFFLINE_IA_CATALOG } from '../data/demoLibrary';
import type { SafeAreaInsets } from '../ios/IPhoneFrame';
import { SFSymbol } from '../ios/SFSymbol';
import { useModalAccessibility } from '../ios/useModalAccessibility';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import type { OfflineCatalogEntry, WebSource } from '../types/models';
import { isHostAllowed } from '../utils/urlSecurity';

export interface SandboxedWebBrowserSheetProps {
  source: WebSource;
  safeAreas: SafeAreaInsets;
  onClose: () => void;
  onBookImported: (title: string) => void;
}

interface SimulatedPage {
  path: string;
  host: string;
  title: string;
  selectedEntry?: OfflineCatalogEntry;
}

/**
 * Exact 1:1 replica of `SandboxedWebBrowserView.swift`:
 * Full-screen cover with ephemeral sandbox chrome, clickable demo books triggering
 * the bottom "Importer dans la liseuse" bar, and an external non-allowed link triggering
 * the sepia "Domaine bloqué : ..." banner.
 */
export function SandboxedWebBrowserSheet({
  source,
  safeAreas,
  onClose,
  onBookImported,
}: SandboxedWebBrowserSheetProps): React.ReactElement {
  const { importSimulatedBook } = useLiseuseStore();

  const initialHost = useMemo(() => {
    try {
      return new URL(source.baseUrl).hostname;
    } catch {
      return source.allowedHosts[0] ?? 'bibliotheque.example';
    }
  }, [source]);

  const [history, setHistory] = useState<SimulatedPage[]>([
    { path: '/', host: initialHost, title: source.name },
  ]);
  const [historyIndex, setHistoryIndex] = useState(0);
  const [blockedDomain, setBlockedDomain] = useState<string | null>(null);
  const [reloadTick, setReloadTick] = useState(0);
  const dialogRef = useRef<HTMLDivElement | null>(null);

  useModalAccessibility({ isOpen: true, onClose, containerRef: dialogRef });

  const currentPage = history[historyIndex];
  const canGoBack = historyIndex > 0;
  const canGoForward = historyIndex < history.length - 1;

  const navigateToEntry = (entry: OfflineCatalogEntry) => {
    setBlockedDomain(null);
    const slug = entry.id.replace(/[^a-z0-9-]/gi, '-');
    const nextPage: SimulatedPage = {
      path: `/catalogue/${slug}.${entry.format}`,
      host: initialHost,
      title: entry.title,
      selectedEntry: entry,
    };
    const trimmed = history.slice(0, historyIndex + 1);
    setHistory([...trimmed, nextPage]);
    setHistoryIndex(trimmed.length);
  };

  const tryExternalLink = (externalUrl: string) => {
    try {
      const parsed = new URL(externalUrl);
      if (!isHostAllowed(parsed.hostname, source.allowedHosts)) {
        setBlockedDomain(parsed.hostname);
        return;
      }
    } catch {
      setBlockedDomain('domaine-externe.example');
    }
  };

  const handleImportSelected = () => {
    const entry = currentPage.selectedEntry;
    if (!entry) return;
    const res = importSimulatedBook(entry.id);
    if (res.ok) {
      onBookImported(entry.title);
      onClose();
    }
  };

  return (
    <div
      ref={dialogRef}
      tabIndex={-1}
      role="dialog"
      aria-modal="true"
      aria-label={`Navigateur cloisonné ${source.name}`}
      style={{
        position: 'absolute',
        inset: 0,
        zIndex: 55,
        backgroundColor: EDITORIAL_PALETTE.papier,
        color: EDITORIAL_PALETTE.encre,
        display: 'flex',
        flexDirection: 'column',
        overflow: 'hidden',
      }}
    >
      {/* Top Bar */}
      <header
        style={{
          paddingTop: safeAreas.top + 6,
          paddingBottom: 10,
          paddingLeft: 12,
          paddingRight: 10,
          backgroundColor: EDITORIAL_PALETTE.papier,
          borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
          display: 'flex',
          alignItems: 'center',
          gap: 8,
          flexShrink: 0,
        }}
      >
        <button
          type="button"
          onClick={onClose}
          style={{
            border: 'none',
            background: 'transparent',
            padding: '8px 6px',
            fontSize: 15,
            fontWeight: 500,
            color: EDITORIAL_PALETTE.encre,
            cursor: 'pointer',
            flexShrink: 0,
          }}
        >
          Fermer
        </button>

        <div
          style={{
            flex: 1,
            minWidth: 0,
            textAlign: 'center',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
          }}
        >
          <div
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 5,
              maxWidth: '100%',
            }}
          >
            <SFSymbol name="lock.fill" size={11} color={EDITORIAL_PALETTE.encre} />
            <span
              style={{
                fontSize: 13,
                fontWeight: 600,
                color: EDITORIAL_PALETTE.encre,
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              {currentPage.host}
            </span>
          </div>
          <span
            style={{
              fontSize: 11,
              color: EDITORIAL_PALETTE.pierre,
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              maxWidth: '100%',
            }}
          >
            {source.name}
          </span>
        </div>

        <button
          type="button"
          aria-label="Recharger la page"
          onClick={() => setReloadTick((t) => t + 1)}
          style={{
            width: 38,
            height: 38,
            border: 'none',
            background: 'transparent',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            cursor: 'pointer',
            flexShrink: 0,
          }}
        >
          <SFSymbol name="arrow.clockwise" size={17} color={EDITORIAL_PALETTE.encre} />
        </button>
      </header>

      {/* Blocked Domain Sepia Banner */}
      {blockedDomain && (
        <div
          role="alert"
          style={{
            padding: '10px 14px',
            backgroundColor: EDITORIAL_PALETTE.sepia,
            borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
            display: 'flex',
            alignItems: 'center',
            gap: 9,
            flexShrink: 0,
          }}
        >
          <SFSymbol name="hand.raised.fill" size={16} color={EDITORIAL_PALETTE.encre} />
          <div style={{ flex: 1, fontSize: 12.5, lineHeight: 1.35, color: EDITORIAL_PALETTE.encre }}>
            <strong>Domaine bloqué : {blockedDomain}</strong> — navigation limitée aux domaines
            autorisés.
          </div>
          <button
            type="button"
            aria-label="Fermer l'alerte de domaine bloqué"
            onClick={() => setBlockedDomain(null)}
            style={{
              border: 'none',
              background: 'transparent',
              padding: 4,
              cursor: 'pointer',
            }}
          >
            <SFSymbol name="xmark" size={14} color={EDITORIAL_PALETTE.pierre} />
          </button>
        </div>
      )}

      {/* Simulated Sandboxed Web Page Content */}
      <div
        key={reloadTick}
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          padding: '18px 16px 24px',
          backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
        }}
      >
        {currentPage.selectedEntry ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
            <button
              type="button"
              onClick={() => {
                setBlockedDomain(null);
                setHistoryIndex(0);
              }}
              style={{
                alignSelf: 'flex-start',
                border: 'none',
                background: 'transparent',
                padding: 0,
                display: 'inline-flex',
                alignItems: 'center',
                gap: 4,
                fontSize: 13,
                color: EDITORIAL_PALETTE.pierre,
                cursor: 'pointer',
              }}
            >
              <SFSymbol name="chevron.backward" size={13} color={EDITORIAL_PALETTE.pierre} />
              <span>Retour au catalogue</span>
            </button>

            <div
              style={{
                padding: 16,
                borderRadius: 12,
                backgroundColor: EDITORIAL_PALETTE.papier,
                border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              }}
            >
              <span
                style={{
                  display: 'inline-block',
                  padding: '2px 8px',
                  borderRadius: 999,
                  backgroundColor: EDITORIAL_PALETTE.sepia,
                  fontSize: 11,
                  fontWeight: 600,
                  fontFamily: 'var(--font-ios-mono)',
                  color: EDITORIAL_PALETTE.encre,
                  marginBottom: 8,
                }}
              >
                {currentPage.selectedEntry.format.toUpperCase()} · SANS DRM
              </span>
              <h2
                style={{
                  margin: '0 0 4px',
                  fontFamily: 'var(--font-ios-serif)',
                  fontSize: 20,
                  color: EDITORIAL_PALETTE.encre,
                }}
              >
                {currentPage.selectedEntry.title}
              </h2>
              <div style={{ fontSize: 13.5, color: EDITORIAL_PALETTE.pierre, marginBottom: 10 }}>
                {currentPage.selectedEntry.author} · {currentPage.selectedEntry.year}
              </div>
              <p style={{ margin: 0, fontSize: 14, lineHeight: 1.5, color: EDITORIAL_PALETTE.encre }}>
                {currentPage.selectedEntry.description}
              </p>
              <div
                style={{
                  marginTop: 12,
                  fontFamily: 'var(--font-ios-mono)',
                  fontSize: 11,
                  color: EDITORIAL_PALETTE.pierre,
                  wordBreak: 'break-all',
                }}
              >
                https://{currentPage.host}
                {currentPage.path}
              </div>
            </div>
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
            <div
              style={{
                paddingBottom: 12,
                borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              }}
            >
              <div
                style={{
                  fontSize: 11,
                  fontWeight: 600,
                  textTransform: 'uppercase',
                  letterSpacing: '0.06em',
                  color: EDITORIAL_PALETTE.pierre,
                }}
              >
                Bibliothèque du domaine public (aperçu hors ligne)
              </div>
              <h2
                style={{
                  margin: '4px 0 4px',
                  fontFamily: 'var(--font-ios-serif)',
                  fontSize: 19,
                  color: EDITORIAL_PALETTE.encre,
                }}
              >
                {source.name}
              </h2>
              <p style={{ margin: 0, fontSize: 13, color: EDITORIAL_PALETTE.pierre, lineHeight: 1.45 }}>
                Touchez un ouvrage ci-dessous pour préparer son téléchargement dans le coffre-fort
                chiffré.
              </p>
            </div>

            {OFFLINE_IA_CATALOG.slice(0, 4).map((entry) => (
              <button
                key={entry.id}
                type="button"
                onClick={() => navigateToEntry(entry)}
                style={{
                  width: '100%',
                  textAlign: 'left',
                  padding: 13,
                  borderRadius: 10,
                  backgroundColor: EDITORIAL_PALETTE.papier,
                  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  gap: 10,
                  cursor: 'pointer',
                }}
              >
                <div style={{ minWidth: 0, flex: 1 }}>
                  <div
                    style={{
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: 15,
                      fontWeight: 600,
                      color: EDITORIAL_PALETTE.encre,
                    }}
                  >
                    {entry.title}
                  </div>
                  <div style={{ fontSize: 12.5, color: EDITORIAL_PALETTE.pierre, marginTop: 2 }}>
                    {entry.author} · {entry.format.toUpperCase()}
                  </div>
                </div>
                <SFSymbol name="chevron.right" size={14} color={EDITORIAL_PALETTE.pierre} />
              </button>
            ))}

            {/* Simulated non-allowed external link to demonstrate domain blocking */}
            <div
              style={{
                marginTop: 4,
                padding: 12,
                borderRadius: 10,
                border: `1px dashed ${EDITORIAL_PALETTE.bordure}`,
                backgroundColor: EDITORIAL_PALETTE.papier,
              }}
            >
              <div style={{ fontSize: 12, color: EDITORIAL_PALETTE.pierre, marginBottom: 6 }}>
                Tester le cloisonnement de domaine :
              </div>
              <button
                type="button"
                onClick={() => tryExternalLink('https://tracking.regie-externe.example/promo')}
                style={{
                  border: 'none',
                  background: 'transparent',
                  padding: 0,
                  color: EDITORIAL_PALETTE.encre,
                  textDecoration: 'underline',
                  fontSize: 13,
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                Ouvrir un lien externe non autorisé (tracking.regie-externe.example)
              </button>
            </div>
          </div>
        )}
      </div>

      {/* Download / Import Action Bar when viewing a book link */}
      {currentPage.selectedEntry && (
        <div
          style={{
            padding: '10px 14px',
            backgroundColor: EDITORIAL_PALETTE.sepia,
            borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: 10,
            flexShrink: 0,
          }}
        >
          <div style={{ minWidth: 0, flex: 1 }}>
            <div
              style={{
                fontSize: 13,
                fontWeight: 600,
                color: EDITORIAL_PALETTE.encre,
                whiteSpace: 'nowrap',
                overflow: 'hidden',
                textOverflow: 'ellipsis',
              }}
            >
              {currentPage.selectedEntry.title}
            </div>
            <div style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>
              Fichier {currentPage.selectedEntry.format.toUpperCase()} détecté
            </div>
          </div>
          <button
            type="button"
            onClick={handleImportSelected}
            style={{
              padding: '9px 14px',
              borderRadius: 999,
              border: 'none',
              backgroundColor: EDITORIAL_PALETTE.encre,
              color: EDITORIAL_PALETTE.papier,
              fontSize: 13,
              fontWeight: 600,
              cursor: 'pointer',
              flexShrink: 0,
            }}
          >
            Importer dans la liseuse
          </button>
        </div>
      )}

      {/* Ephemeral Bottom Toolbar */}
      <footer
        style={{
          paddingTop: 8,
          paddingBottom: Math.max(10, safeAreas.bottom > 0 ? safeAreas.bottom - 8 : 10),
          paddingLeft: 14,
          paddingRight: 14,
          backgroundColor: EDITORIAL_PALETTE.papier,
          borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          flexShrink: 0,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
          <button
            type="button"
            aria-label="Page précédente"
            disabled={!canGoBack}
            onClick={() => setHistoryIndex((i) => Math.max(0, i - 1))}
            style={{
              width: 36,
              height: 36,
              border: 'none',
              background: 'transparent',
              opacity: canGoBack ? 1 : 0.35,
              cursor: canGoBack ? 'pointer' : 'default',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <SFSymbol name="chevron.backward" size={18} color={EDITORIAL_PALETTE.encre} />
          </button>
          <button
            type="button"
            aria-label="Page suivante"
            disabled={!canGoForward}
            onClick={() => setHistoryIndex((i) => Math.min(history.length - 1, i + 1))}
            style={{
              width: 36,
              height: 36,
              border: 'none',
              background: 'transparent',
              opacity: canGoForward ? 1 : 0.35,
              cursor: canGoForward ? 'pointer' : 'default',
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
            }}
          >
            <SFSymbol name="chevron.forward" size={18} color={EDITORIAL_PALETTE.encre} />
          </button>
        </div>

        <div
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: 5,
            fontSize: 12,
            color: EDITORIAL_PALETTE.pierre,
          }}
        >
          <SFSymbol name="eye.slash" size={14} color={EDITORIAL_PALETTE.pierre} />
          <span>Session éphémère</span>
        </div>

        <button
          type="button"
          aria-label="Actualiser"
          onClick={() => setReloadTick((t) => t + 1)}
          style={{
            width: 36,
            height: 36,
            border: 'none',
            background: 'transparent',
            cursor: 'pointer',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          <SFSymbol name="arrow.clockwise" size={17} color={EDITORIAL_PALETTE.encre} />
        </button>
      </footer>
    </div>
  );
}
