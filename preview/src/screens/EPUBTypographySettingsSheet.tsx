import React from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import { useEffectiveReducedGlass, useLiseuseStore } from '../store/useLiseuseStore';
import {
  EPUB_TYPOGRAPHY_LIMITS,
  READING_THEME_ORDER,
  READING_THEMES,
} from '../tokens/editorialTokens';
import {
  GLASS_RADII,
  READER_GLASS_THEMES,
  getReaderGlassStyle,
} from '../tokens/liquidGlassTokens';
import type { EPUBFontFamily, EPUBLineSpacing } from '../types/models';

export interface EPUBTypographySettingsSheetProps {
  isOpen: boolean;
  onClose: () => void;
}

const FONT_FAMILY_ORDER: readonly EPUBFontFamily[] = ['serif', 'sansSerif', 'readable'];
const LINE_SPACING_ORDER: readonly EPUBLineSpacing[] = ['compact', 'normal', 'airy'];

/**
 * Exact 1:1 replica of `EPUBTypographySettingsSheet.swift` themed to the active reading theme.
 */
export function EPUBTypographySettingsSheet({
  isOpen,
  onClose,
}: EPUBTypographySettingsSheetProps): React.ReactElement | null {
  const { state, updateEpubSettings, increaseFontSize, decreaseFontSize } = useLiseuseStore();
  const reducedGlass = useEffectiveReducedGlass();
  const settings = state.epubSettings;
  const theme = READING_THEMES[settings.theme];
  const readerGlass = READER_GLASS_THEMES[theme.id];

  if (!isOpen) return null;

  const formattedPt = Number.isInteger(settings.fontSizePoints)
    ? `${settings.fontSizePoints} pt`
    : `${settings.fontSizePoints.toFixed(1).replace('.', ',')} pt`;

  const fontSizeRange =
    EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints - EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints;
  const fontSizePct =
    fontSizeRange > 0
      ? Math.min(
          Math.max(
            Math.round(
              ((settings.fontSizePoints - EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints) /
                fontSizeRange) *
                100
            ),
            0
          ),
          100
        )
      : 0;

  return (
    <IOSBottomSheet
      isOpen={isOpen}
      onClose={onClose}
      title="Réglages d'affichage"
      theme={theme}
      maxHeightPercent={84}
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
          <div style={sectionTitleStyle(readerGlass.textSecondary)}>Thème de lecture</div>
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
                  onClick={() => updateEpubSettings({ theme: themeId })}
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
                    <span
                      style={{
                        position: 'absolute',
                        top: 6,
                        right: 6,
                      }}
                    >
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

        {/* 2. Police de lecture */}
        <section>
          <div style={sectionTitleStyle(readerGlass.textSecondary)}>Police de lecture</div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 8 }}>
            {FONT_FAMILY_ORDER.map((familyId) => {
              const spec = EPUB_TYPOGRAPHY_LIMITS.fontFamilies[familyId];
              const isSelected = settings.fontFamily === familyId;
              return (
                <button
                  key={familyId}
                  type="button"
                  className={isSelected ? 'lg-pressable' : 'lg-glass-reader lg-pressable'}
                  aria-pressed={isSelected}
                  onClick={() => updateEpubSettings({ fontFamily: familyId })}
                  style={
                    isSelected
                      ? {
                          minHeight: 42,
                          padding: '8px 6px',
                          borderRadius: 14,
                          border: '1px solid transparent',
                          backgroundColor: readerGlass.accentButtonBg,
                          color: readerGlass.accentButtonText,
                          fontFamily: spec.cssFontFamily,
                          fontSize: 13.5,
                          fontWeight: 600,
                          boxShadow: '0 4px 12px rgba(0, 102, 214, 0.24)',
                          cursor: 'pointer',
                        }
                      : {
                          minHeight: 42,
                          padding: '8px 6px',
                          borderRadius: 14,
                          ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
                          color: readerGlass.textPrimary,
                          fontFamily: spec.cssFontFamily,
                          fontSize: 13.5,
                          fontWeight: 500,
                          cursor: 'pointer',
                        }
                  }
                >
                  {spec.displayName}
                </button>
              );
            })}
          </div>
        </section>

        {/* 3. Taille du texte */}
        <section>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              marginBottom: 8,
            }}
          >
            <span style={{ ...sectionTitleStyle(readerGlass.textSecondary), marginBottom: 0 }}>
              Taille du texte
            </span>
            <span
              style={{
                fontSize: 13,
                fontWeight: 600,
                fontVariantNumeric: 'tabular-nums',
                color: readerGlass.textPrimary,
              }}
            >
              {formattedPt}
            </span>
          </div>
          <div
            className="lg-glass-reader"
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 10,
              padding: '10px 12px',
              borderRadius: 16,
              ...getReaderGlassStyle(readerGlass, 'card', reducedGlass),
            }}
          >
            <button
              type="button"
              className="lg-pressable"
              aria-label="Réduire la taille du texte"
              disabled={settings.fontSizePoints <= EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints}
              onClick={decreaseFontSize}
              style={{
                minWidth: 38,
                minHeight: 34,
                borderRadius: 10,
                border: `1px solid ${readerGlass.hairline}`,
                backgroundColor: readerGlass.cardBg,
                color: readerGlass.textPrimary,
                fontSize: 13,
                fontWeight: 600,
                cursor:
                  settings.fontSizePoints <= EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints
                    ? 'default'
                    : 'pointer',
                opacity:
                  settings.fontSizePoints <= EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints ? 0.45 : 1,
              }}
            >
              A-
            </button>

            <input
              type="range"
              className="ios-slider"
              aria-label="Taille du texte"
              min={EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints}
              max={EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints}
              step={EPUB_TYPOGRAPHY_LIMITS.stepPoints}
              value={settings.fontSizePoints}
              onChange={(e) =>
                updateEpubSettings({ fontSizePoints: Number(e.target.value) })
              }
              style={
                {
                  flex: 1,
                  '--slider-fill': readerGlass.accentFill,
                  '--slider-track': readerGlass.sliderTrack,
                  '--slider-pct': `${fontSizePct}%`,
                } as React.CSSProperties
              }
            />

            <button
              type="button"
              className="lg-pressable"
              aria-label="Agrandir la taille du texte"
              disabled={settings.fontSizePoints >= EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints}
              onClick={increaseFontSize}
              style={{
                minWidth: 38,
                minHeight: 34,
                borderRadius: 10,
                border: `1px solid ${readerGlass.hairline}`,
                backgroundColor: readerGlass.cardBg,
                color: readerGlass.textPrimary,
                fontSize: 15,
                fontWeight: 600,
                cursor:
                  settings.fontSizePoints >= EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints
                    ? 'default'
                    : 'pointer',
                opacity:
                  settings.fontSizePoints >= EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints ? 0.45 : 1,
              }}
            >
              A+
            </button>
          </div>
        </section>

        {/* 4. Interligne */}
        <section>
          <div style={sectionTitleStyle(readerGlass.textSecondary)}>Interligne</div>
          <div
            role="radiogroup"
            aria-label="Interligne"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(3, 1fr)',
              padding: 3,
              borderRadius: GLASS_RADII.segmentedTrack,
              backgroundColor: readerGlass.segmentedTrackBg,
            }}
          >
            {LINE_SPACING_ORDER.map((spacingId) => {
              const spec = EPUB_TYPOGRAPHY_LIMITS.lineSpacings[spacingId];
              const isSelected = settings.lineSpacing === spacingId;
              return (
                <button
                  key={spacingId}
                  type="button"
                  role="radio"
                  className="lg-pressable"
                  aria-checked={isSelected}
                  onClick={() => updateEpubSettings({ lineSpacing: spacingId })}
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
                  {spec.displayName}
                </button>
              );
            })}
          </div>
        </section>
      </div>
    </IOSBottomSheet>
  );
}

function sectionTitleStyle(color: string): React.CSSProperties {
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
