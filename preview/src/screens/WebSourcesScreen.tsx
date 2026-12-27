import React, { useMemo, useState } from 'react';
import { OFFLINE_IA_CATALOG } from '../data/demoLibrary';
import type { SafeAreaInsets } from '../ios/IPhoneFrame';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import {
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from '../store/useLiseuseStore';
import {
  GLASS_RADII,
  getGlassHeaderStyle,
  getGlassSurfaceStyle,
  type LiquidGlassThemeTokens,
} from '../tokens/liquidGlassTokens';
import type { WebSource } from '../types/models';
import { validateHttpsUrl } from '../utils/urlSecurity';
import { SandboxedWebBrowserSheet } from './SandboxedWebBrowserSheet';

export interface WebSourcesScreenProps {
  safeAreas: SafeAreaInsets;
  onOpenAuthorizedSourcesSettings: () => void;
}

function isFrenchLanguage(language: string): boolean {
  const normalized = language
    .trim()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase();
  return (
    normalized === 'fr' ||
    normalized === 'fre' ||
    normalized === 'fra' ||
    normalized === 'francais' ||
    normalized === 'french'
  );
}

/**
 * Exact 1:1 replica of `WebSourcesView.swift`:
 * Direct HTTPS import card, Internet Archive public-domain card, and Authorized Sources card.
 */
export function WebSourcesScreen({
  safeAreas,
  onOpenAuthorizedSourcesSettings,
}: WebSourcesScreenProps): React.ReactElement {
  const { state, openBook, importSimulatedBook } = useLiseuseStore();
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();

  const [directUrl, setDirectUrl] = useState('');
  const [searchQuery, setSearchQuery] = useState('');
  const [frenchOnly, setFrenchOnly] = useState(true);
  const [statusBanner, setStatusBanner] = useState<{
    message: string;
    bookTitle: string;
    bookId?: string;
  } | null>(null);
  const [errorBanner, setErrorBanner] = useState<string | null>(null);
  const [activeBrowserSource, setActiveBrowserSource] = useState<WebSource | null>(null);

  const enabledSources = useMemo(
    () => state.webSources.filter((s) => s.isEnabled),
    [state.webSources]
  );

  const filteredCatalog = useMemo(() => {
    const q = searchQuery.trim().toLocaleLowerCase('fr');
    return OFFLINE_IA_CATALOG.filter((entry) => {
      if (frenchOnly && !isFrenchLanguage(entry.language)) return false;
      if (!q) return true;
      const haystack = `${entry.title} ${entry.author} ${entry.description}`.toLocaleLowerCase('fr');
      return haystack.includes(q);
    });
  }, [searchQuery, frenchOnly]);

  const handleDirectUrlImport = (e: React.FormEvent) => {
    e.preventDefault();
    setErrorBanner(null);
    setStatusBanner(null);

    const validation = validateHttpsUrl(directUrl);
    if (!validation.ok || !validation.url) {
      setErrorBanner(validation.error ?? "L'adresse HTTPS saisie est invalide.");
      return;
    }

    const lowerPath = validation.url.pathname.toLowerCase();
    const isEpubOrPdf = lowerPath.endsWith('.epub') || lowerPath.endsWith('.pdf');
    if (!isEpubOrPdf) {
      setErrorBanner(
        'Le lien doit pointer directement vers un fichier .epub (sans DRM) ou .pdf.'
      );
      return;
    }

    // 100% offline preview: simulate a clean import from the local catalog without any network call
    const targetFormat = lowerPath.endsWith('.pdf') ? 'pdf' : 'epub';
    const sample =
      OFFLINE_IA_CATALOG.find((item) => item.format === targetFormat) ?? OFFLINE_IA_CATALOG[0];
    const result = importSimulatedBook(sample.id);
    setDirectUrl('');
    if (result.ok && !result.isDuplicate) {
      setStatusBanner({
        message: 'Livre ajouté à votre bibliothèque',
        bookTitle: sample.title,
      });
    }
  };

  const handleCatalogImport = (entryId: string, entryTitle: string) => {
    setErrorBanner(null);
    const res = importSimulatedBook(entryId);
    if (res.ok && !res.isDuplicate) {
      setStatusBanner({
        message: 'Livre ajouté à votre bibliothèque',
        bookTitle: entryTitle,
      });
    }
  };

  const latestImportedBook = useMemo(() => {
    if (!statusBanner) return null;
    return state.books.find((b) => b.title === statusBanner.bookTitle) ?? state.books[0] ?? null;
  }, [statusBanner, state.books]);

  const cardStyle = buildCardStyle(theme, reducedGlass);
  const cardTitleStyle = buildCardTitleStyle(theme);
  const cardDescStyle = buildCardDescStyle(theme);
  const inputStyle = buildInputStyle(theme);
  const hasDirectUrl = Boolean(directUrl.trim());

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
        data-testid="sources-scroll-container"
        style={{
          flex: 1,
          minHeight: 0,
          paddingBottom: 'var(--lg-tabbar-clearance, 104px)',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        {/* Frosted Liquid Glass Sticky Header */}
        <header
          className="lg-glass-header"
          style={{
            position: 'sticky',
            top: 0,
            zIndex: 15,
            paddingTop: safeAreas.top + 14,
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
              letterSpacing: '-0.025em',
              lineHeight: 1.12,
              color: theme.textPrimary,
            }}
          >
            Sources
          </h1>
        </header>

        <div
          style={{
            paddingTop: 12,
            paddingLeft: 16,
            paddingRight: 16,
            display: 'flex',
            flexDirection: 'column',
            gap: 18,
          }}
        >
        {/* Success Banner */}
        {statusBanner && (
          <div
            role="status"
            style={{
              padding: 13,
              borderRadius: 16,
              backgroundColor: theme.accentTintBg,
              border: `1px solid ${
                theme.mode === 'dark' ? 'rgba(10, 132, 255, 0.38)' : 'rgba(0, 122, 255, 0.28)'
              }`,
              display: 'flex',
              alignItems: 'center',
              gap: 10,
            }}
          >
            <SFSymbol name="checkmark.circle.fill" size={20} color={theme.accentText} />
            <div style={{ flex: 1, minWidth: 0 }}>
              <div style={{ fontSize: 13.5, fontWeight: 600, color: theme.textPrimary }}>
                {statusBanner.message}
              </div>
              <div
                style={{
                  fontSize: 12,
                  color: theme.textSecondary,
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                }}
              >
                {statusBanner.bookTitle}
              </div>
            </div>
            {latestImportedBook && (
              <button
                type="button"
                className="lg-pressable"
                onClick={() => openBook(latestImportedBook.id)}
                style={{
                  padding: '6px 12px',
                  borderRadius: GLASS_RADII.pill,
                  border: 'none',
                  backgroundColor: theme.accentButtonBg,
                  color: theme.accentButtonText,
                  fontSize: 12,
                  fontWeight: 600,
                  cursor: 'pointer',
                }}
              >
                Ouvrir
              </button>
            )}
            <button
              type="button"
              className="lg-pressable"
              aria-label="Fermer la confirmation d'import"
              onClick={() => setStatusBanner(null)}
              style={{
                border: 'none',
                background: 'transparent',
                padding: 4,
                cursor: 'pointer',
              }}
            >
              <SFSymbol name="xmark" size={14} color={theme.textSecondary} />
            </button>
          </div>
        )}

        {/* Error Banner */}
        {errorBanner && (
          <div
            role="alert"
            style={{
              padding: 13,
              borderRadius: 16,
              backgroundColor: theme.destructiveTintBg,
              border: `1px solid ${
                theme.mode === 'dark' ? 'rgba(255, 128, 120, 0.34)' : 'rgba(185, 38, 24, 0.24)'
              }`,
              display: 'flex',
              alignItems: 'flex-start',
              gap: 10,
            }}
          >
            <SFSymbol
              name="exclamationmark.triangle.fill"
              size={18}
              color={theme.destructive}
              style={{ marginTop: 1 }}
            />
            <div style={{ flex: 1, fontSize: 13, lineHeight: 1.4, color: theme.textPrimary }}>
              {errorBanner}
            </div>
            <button
              type="button"
              className="lg-pressable"
              aria-label="Fermer le message d'erreur"
              onClick={() => setErrorBanner(null)}
              style={{
                border: 'none',
                background: 'transparent',
                padding: 4,
                cursor: 'pointer',
              }}
            >
              <SFSymbol name="xmark" size={14} color={theme.textSecondary} />
            </button>
          </div>
        )}

        {/* Card 1: Direct HTTPS URL Import */}
        <section className="lg-glass" style={cardStyle}>
          <h2 style={cardTitleStyle}>Import par lien HTTPS direct</h2>
          <p style={cardDescStyle}>
            Collez l'adresse HTTPS d'un fichier EPUB sans DRM ou PDF pour l'ajouter directement à
            votre coffre-fort chiffré.
          </p>
          <form onSubmit={handleDirectUrlImport} style={{ display: 'flex', gap: 8 }}>
            <input
              type="text"
              value={directUrl}
              onChange={(e) => setDirectUrl(e.target.value)}
              placeholder="https://..."
              aria-label="Adresse HTTPS d'un livre EPUB ou PDF"
              style={inputStyle}
            />
            <button
              type="submit"
              className="lg-pressable"
              disabled={!hasDirectUrl}
              style={{
                minWidth: 82,
                minHeight: 40,
                padding: '0 14px',
                borderRadius: GLASS_RADII.input,
                border: 'none',
                backgroundColor: hasDirectUrl ? theme.accentButtonBg : theme.glassSubtleBg,
                color: hasDirectUrl ? theme.accentButtonText : theme.textSecondary,
                fontSize: 13.5,
                fontWeight: 600,
                cursor: hasDirectUrl ? 'pointer' : 'default',
                flexShrink: 0,
              }}
            >
              Importer
            </button>
          </form>
        </section>

        {/* Card 2: Internet Archive (Public Domain) */}
        {state.isInternetArchiveEnabled && (
          <section className="lg-glass" style={cardStyle}>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <h2 style={{ ...cardTitleStyle, margin: 0 }}>Internet Archive</h2>
              <span
                style={{
                  padding: '2.5px 8px',
                  borderRadius: GLASS_RADII.pill,
                  backgroundColor: theme.accentTintBg,
                  color: theme.accentText,
                  fontSize: 11,
                  fontWeight: 600,
                }}
              >
                Domaine public
              </span>
            </div>

            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 8,
                padding: '0 10px',
                borderRadius: GLASS_RADII.input,
                backgroundColor: theme.glassSubtleBg,
                border: `1px solid ${theme.hairline}`,
                minHeight: 40,
              }}
            >
              <SFSymbol name="magnifyingglass" size={15} color={theme.textSecondary} />
              <input
                type="search"
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                placeholder="Rechercher un livre du domaine public…"
                aria-label="Rechercher sur Internet Archive"
                style={{
                  flex: 1,
                  minWidth: 0,
                  border: 'none',
                  outline: 'none',
                  background: 'transparent',
                  fontSize: 14,
                  color: theme.textPrimary,
                  fontFamily: 'var(--font-ios-sans)',
                }}
              />
              {searchQuery && (
                <button
                  type="button"
                  className="lg-pressable"
                  aria-label="Effacer la recherche"
                  onClick={() => setSearchQuery('')}
                  style={{ border: 'none', background: 'transparent', padding: 2, cursor: 'pointer' }}
                >
                  <SFSymbol name="xmark.circle.fill" size={15} color={theme.textSecondary} />
                </button>
              )}
            </div>

            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 10,
              }}
            >
              <span style={{ fontSize: 14, color: theme.textPrimary }}>
                Fonds francophone
              </span>
              <IOSToggle
                checked={frenchOnly}
                onChange={setFrenchOnly}
                ariaLabel="Fonds francophone"
                activeColor={theme.accentFill}
              />
            </div>

            {/* Offline Catalog Search Results */}
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              {filteredCatalog.length === 0 ? (
                <div style={{ fontSize: 13, color: theme.textSecondary, padding: '6px 0' }}>
                  Aucun ouvrage ne correspond à « {searchQuery} » dans le catalogue hors ligne.
                </div>
              ) : (
                filteredCatalog.map((entry) => (
                  <div
                    key={entry.id}
                    style={{
                      padding: '10px 12px',
                      borderRadius: GLASS_RADII.innerRow,
                      backgroundColor: theme.glassSubtleBg,
                      border: `1px solid ${theme.hairline}`,
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      gap: 10,
                    }}
                  >
                    <div style={{ minWidth: 0, flex: 1 }}>
                      <div
                        style={{
                          fontFamily: 'var(--font-ios-serif)',
                          fontSize: 14.5,
                          fontWeight: 600,
                          color: theme.textPrimary,
                        }}
                      >
                        {entry.title}
                      </div>
                      <div style={{ fontSize: 12, color: theme.textSecondary, marginTop: 2 }}>
                        {entry.author} · {entry.year} · {entry.format.toUpperCase()}
                      </div>
                    </div>
                    <button
                      type="button"
                      className="lg-pressable"
                      onClick={() => handleCatalogImport(entry.id, entry.title)}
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
                      Importer
                    </button>
                  </div>
                ))
              )}
            </div>
          </section>
        )}

        {/* Card 3: Authorized Sources */}
        <section className="lg-glass" style={cardStyle}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              gap: 8,
            }}
          >
            <h2 style={{ ...cardTitleStyle, margin: 0 }}>Sites autorisés</h2>
            <button
              type="button"
              className="lg-pressable"
              onClick={onOpenAuthorizedSourcesSettings}
              style={{
                border: 'none',
                background: 'transparent',
                padding: '4px 6px',
                fontSize: 13.5,
                fontWeight: 600,
                color: theme.accentText,
                cursor: 'pointer',
              }}
            >
              Gérer
            </button>
          </div>

          {enabledSources.length === 0 ? (
            <p style={{ ...cardDescStyle, margin: 0 }}>
              Aucun site autorisé actif. Ouvrez « Gérer » pour ajouter une bibliothèque HTTPS de
              confiance.
            </p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              {enabledSources.map((source) => (
                <button
                  key={source.id}
                  type="button"
                  className="lg-pressable"
                  onClick={() => setActiveBrowserSource(source)}
                  style={{
                    width: '100%',
                    textAlign: 'left',
                    padding: '11px 12px',
                    borderRadius: GLASS_RADII.innerRow,
                    backgroundColor: theme.glassSubtleBg,
                    border: `1px solid ${theme.hairline}`,
                    display: 'flex',
                    alignItems: 'center',
                    gap: 10,
                    cursor: 'pointer',
                  }}
                >
                  <SFSymbol name="lock.shield" size={18} color={theme.accentText} />
                  <div style={{ flex: 1, minWidth: 0 }}>
                    <div
                      style={{
                        fontSize: 14,
                        fontWeight: 600,
                        color: theme.textPrimary,
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                      }}
                    >
                      {source.name}
                    </div>
                    <div
                      style={{
                        fontSize: 11.5,
                        color: theme.textSecondary,
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        marginTop: 2,
                      }}
                    >
                      {source.allowedHosts.join(', ')}
                    </div>
                  </div>
                  <SFSymbol name="chevron.right" size={14} color={theme.textSecondary} />
                </button>
              ))}
            </div>
          )}
        </section>
        </div>
      </div>

      {/* Sandboxed Ephemeral Web Browser Full-Screen Cover */}
      {activeBrowserSource && (
        <SandboxedWebBrowserSheet
          source={activeBrowserSource}
          safeAreas={safeAreas}
          onClose={() => setActiveBrowserSource(null)}
          onBookImported={(title) => {
            setStatusBanner({
              message: 'Livre ajouté à votre bibliothèque',
              bookTitle: title,
            });
          }}
        />
      )}
    </div>
  );
}

function buildCardStyle(
  theme: LiquidGlassThemeTokens,
  reducedGlass: boolean
): React.CSSProperties {
  return {
    padding: 16,
    borderRadius: GLASS_RADII.card,
    ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
    display: 'flex',
    flexDirection: 'column',
    gap: 12,
  };
}

function buildCardTitleStyle(theme: LiquidGlassThemeTokens): React.CSSProperties {
  return {
    margin: '0 0 2px',
    fontFamily: 'var(--font-ios-serif)',
    fontSize: 17,
    fontWeight: 600,
    color: theme.textPrimary,
  };
}

function buildCardDescStyle(theme: LiquidGlassThemeTokens): React.CSSProperties {
  return {
    margin: 0,
    fontSize: 13.5,
    lineHeight: 1.45,
    color: theme.textSecondary,
  };
}

function buildInputStyle(theme: LiquidGlassThemeTokens): React.CSSProperties {
  return {
    flex: 1,
    minWidth: 0,
    padding: '9px 11px',
    borderRadius: GLASS_RADII.input,
    border: `1px solid ${theme.hairline}`,
    backgroundColor: theme.glassSubtleBg,
    color: theme.textPrimary,
    fontSize: 14,
    fontFamily: 'var(--font-ios-sans)',
  };
}
