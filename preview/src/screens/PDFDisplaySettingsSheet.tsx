import React from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { READING_THEME_ORDER, READING_THEMES } from '../tokens/editorialTokens';
import { PDF_TRANSITION_STYLE_LABELS, type PDFTransitionStyle } from '../types/models';

export interface PDFDisplaySettingsSheetProps {
  isOpen: boolean;
  onClose: () => void;
}

const TRANSITION_ORDER: readonly PDFTransitionStyle[] = ['slide', 'curl'];

/**
 * Exact 1:1 replica of `PDFDisplaySettingsSheet.swift` themed to the active PDF reading theme.
 */
export function PDFDisplaySettingsSheet({
  isOpen,
  onClose,
}: PDFDisplaySettingsSheetProps): React.ReactElement | null {
  const { state, updatePdfSettings } = useLiseuseStore();
  const settings = state.pdfSettings;
  const theme = READING_THEMES[settings.theme];

  if (!isOpen) return null;

  return (
    <IOSBottomSheet
      isOpen={isOpen}
      onClose={onClose}
      title="Réglages d'affichage"
      theme={theme}
      maxHeightPercent={80}
    >
      <div
        style={{
          padding: '16px 16px 28px',
          display: 'flex',
          flexDirection: 'column',
          gap: 20,
        }}
      >
        {/* 1. Thème de lecture */}
        <section>
          <div style={sectionHeaderStyle(theme.secondary)}>Thème de lecture</div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 10 }}>
            {READING_THEME_ORDER.map((themeId) => {
              const swatch = READING_THEMES[themeId];
              const isSelected = settings.theme === themeId;
              return (
                <button
                  key={themeId}
                  type="button"
                  aria-pressed={isSelected}
                  onClick={() => updatePdfSettings({ theme: themeId })}
                  style={{
                    position: 'relative',
                    padding: '14px 8px 11px',
                    borderRadius: 12,
                    backgroundColor: swatch.background,
                    color: swatch.foreground,
                    border: isSelected
                      ? `2px solid ${theme.foreground}`
                      : `1px solid ${swatch.border}`,
                    display: 'flex',
                    flexDirection: 'column',
                    alignItems: 'center',
                    gap: 6,
                    cursor: 'pointer',
                  }}
                >
                  {isSelected && (
                    <span style={{ position: 'absolute', top: 6, right: 6 }}>
                      <SFSymbol
                        name="checkmark.circle.fill"
                        size={15}
                        color={swatch.foreground}
                      />
                    </span>
                  )}
                  <span
                    style={{
                      fontFamily: 'var(--font-ios-serif)',
                      fontSize: 21,
                      fontWeight: 600,
                      lineHeight: 1.1,
                    }}
                  >
                    Aa
                  </span>
                  <span style={{ fontSize: 12.5, fontWeight: 500 }}>
                    {swatch.displayName}
                  </span>
                </button>
              );
            })}
          </div>
        </section>

        {/* 2. Recadrage automatique des marges */}
        <section>
          <div
            style={{
              padding: '12px 14px',
              borderRadius: 12,
              backgroundColor: theme.cardBackground,
              border: `1px solid ${theme.border}`,
              display: 'flex',
              flexDirection: 'column',
              gap: 8,
            }}
          >
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: 12,
              }}
            >
              <span style={{ fontSize: 14.5, fontWeight: 500, color: theme.foreground }}>
                Recadrage automatique des marges
              </span>
              <IOSToggle
                checked={settings.autoCropMargins}
                onChange={(next) => updatePdfSettings({ autoCropMargins: next })}
                ariaLabel="Recadrage automatique des marges"
                activeColor={theme.isDark ? theme.bookmarkAccent : theme.foreground}
              />
            </div>
            <p style={{ margin: 0, fontSize: 12.5, lineHeight: 1.4, color: theme.secondary }}>
              Réduit automatiquement les bordures blanches pour agrandir la zone de lecture sur
              petit écran.
            </p>
          </div>
        </section>

        {/* 3. Transition de page */}
        <section>
          <div style={sectionHeaderStyle(theme.secondary)}>Transition de page</div>
          <div
            role="radiogroup"
            aria-label="Transition de page"
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr',
              padding: 3,
              borderRadius: 10,
              backgroundColor: theme.isDark
                ? 'rgba(237, 234, 226, 0.1)'
                : 'rgba(28, 27, 24, 0.07)',
            }}
          >
            {TRANSITION_ORDER.map((styleId) => {
              const isSelected = settings.transitionStyle === styleId;
              return (
                <button
                  key={styleId}
                  type="button"
                  role="radio"
                  aria-checked={isSelected}
                  onClick={() => updatePdfSettings({ transitionStyle: styleId })}
                  style={{
                    minHeight: 34,
                    borderRadius: 8,
                    border: 'none',
                    backgroundColor: isSelected ? theme.cardBackground : 'transparent',
                    color: isSelected ? theme.foreground : theme.secondary,
                    fontSize: 13.5,
                    fontWeight: isSelected ? 600 : 500,
                    boxShadow: isSelected ? '0 1px 4px rgba(0, 0, 0, 0.12)' : 'none',
                    cursor: 'pointer',
                  }}
                >
                  {PDF_TRANSITION_STYLE_LABELS[styleId]}
                </button>
              );
            })}
          </div>
        </section>
      </div>
    </IOSBottomSheet>
  );
}

function sectionHeaderStyle(color: string): React.CSSProperties {
  return {
    fontSize: 11.5,
    fontWeight: 600,
    textTransform: 'uppercase',
    letterSpacing: '0.05em',
    color,
    marginBottom: 8,
    paddingLeft: 2,
  };
}
