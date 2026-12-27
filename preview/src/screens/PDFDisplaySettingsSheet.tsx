import React from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { IOSToggle } from '../ios/IOSToggle';
import { SFSymbol } from '../ios/SFSymbol';
import { useEffectiveReducedGlass, useLiseuseStore } from '../store/useLiseuseStore';
import { READING_THEME_ORDER, READING_THEMES } from '../tokens/editorialTokens';
import {
  GLASS_RADII,
  READER_GLASS_THEMES,
  getReaderGlassStyle,
} from '../tokens/liquidGlassTokens';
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
  const reducedGlass = useEffectiveReducedGlass();
  const settings = state.pdfSettings;
  const theme = READING_THEMES[settings.theme];
  const readerGlass = READER_GLASS_THEMES[theme.id];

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
        style={
          {
            padding: '16px 16px 28px',
            display: 'flex',
            flexDirection: 'column',
            gap: 20,
            '--lg-focus-ring': readerGlass.accentText,
            '--lg-reader-fallback': readerGlass.reducedTransparencyBg,
            '--lg-reader-fallback-border': readerGlass.hairline,
          } as React.CSSProperties
        }
      >
        {/* 1. Thème de lecture */}
        <section>
          <div style={sectionHeaderStyle(readerGlass.textSecondary)}>Thème de lecture</div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 10 }}>
            {READING_THEME_ORDER.map((themeId) => {
              const swatch = READING_THEMES[themeId];
              const isSelected = settings.theme === themeId;
              const checkColor = swatch.isDark ? '#64D2FF' : '#0066D6';
              return (
                <button
                  key={themeId}
                  type="button"
                  className="lg-pressable"
                  aria-pressed={isSelected}
                  onClick={() => updatePdfSettings({ theme: themeId })}
                  style={{
                    position: 'relative',
                    padding: '14px 8px 11px',
                    borderRadius: 16,
                    backgroundColor: swatch.background,
                    color: swatch.foreground,
                    border: isSelected
                      ? `2px solid ${readerGlass.accentFill}`
                      : `1px solid ${swatch.border}`,
                    boxShadow: isSelected
                      ? `0 4px 12px rgba(0, 122, 255, ${readerGlass.isDark ? '0.24' : '0.16'})`
                      : `0 2px 6px rgba(0, 0, 0, ${swatch.isDark ? '0.26' : '0.05'})`,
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
                        color={checkColor}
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
            className="lg-glass-reader"
            style={{
              padding: '13px 14px',
              borderRadius: 16,
              ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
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
              <span style={{ fontSize: 14.5, fontWeight: 500, color: readerGlass.textPrimary }}>
                Recadrage automatique des marges
              </span>
              <IOSToggle
                checked={settings.autoCropMargins}
                onChange={(next) => updatePdfSettings({ autoCropMargins: next })}
                ariaLabel="Recadrage automatique des marges"
                activeColor={readerGlass.accentFill}
              />
            </div>
            <p
              style={{
                margin: 0,
                fontSize: 12.5,
                lineHeight: 1.4,
                color: readerGlass.textSecondary,
              }}
            >
              Réduit automatiquement les bordures blanches pour agrandir la zone de lecture sur
              petit écran.
            </p>
          </div>
        </section>

        {/* 3. Transition de page */}
        <section>
          <div style={sectionHeaderStyle(readerGlass.textSecondary)}>Transition de page</div>
          <div
            role="radiogroup"
            aria-label="Transition de page"
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr',
              padding: 3,
              borderRadius: GLASS_RADII.segmentedTrack,
              backgroundColor: readerGlass.segmentedTrackBg,
            }}
          >
            {TRANSITION_ORDER.map((styleId) => {
              const isSelected = settings.transitionStyle === styleId;
              return (
                <button
                  key={styleId}
                  type="button"
                  role="radio"
                  className="lg-pressable"
                  aria-checked={isSelected}
                  onClick={() => updatePdfSettings({ transitionStyle: styleId })}
                  style={{
                    minHeight: 34,
                    borderRadius: 9,
                    border: 'none',
                    backgroundColor: isSelected ? readerGlass.cardBg : 'transparent',
                    color: isSelected ? readerGlass.accentText : readerGlass.textSecondary,
                    fontSize: 13.5,
                    fontWeight: isSelected ? 600 : 500,
                    boxShadow: isSelected
                      ? `${readerGlass.insetHighlight}, 0 1px 4px rgba(0, 0, 0, ${
                          readerGlass.isDark ? '0.32' : '0.10'
                        })`
                      : 'none',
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
