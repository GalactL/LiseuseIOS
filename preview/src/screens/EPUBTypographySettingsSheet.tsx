import React from 'react';
import { IOSBottomSheet } from '../ios/IOSBottomSheet';
import { SFSymbol } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import {
  EPUB_TYPOGRAPHY_LIMITS,
  READING_THEME_ORDER,
  READING_THEMES,
} from '../tokens/editorialTokens';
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
  const settings = state.epubSettings;
  const theme = READING_THEMES[settings.theme];

  if (!isOpen) return null;

  const formattedPt = Number.isInteger(settings.fontSizePoints)
    ? `${settings.fontSizePoints} pt`
    : `${settings.fontSizePoints.toFixed(1).replace('.', ',')} pt`;

  return (
    <IOSBottomSheet
      isOpen={isOpen}
      onClose={onClose}
      title="Réglages d'affichage"
      theme={theme}
      maxHeightPercent={84}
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
          <div style={sectionTitleStyle(theme.secondary)}>Thème de lecture</div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 10 }}>
            {READING_THEME_ORDER.map((themeId) => {
              const swatch = READING_THEMES[themeId];
              const isSelected = settings.theme === themeId;
              return (
                <button
                  key={themeId}
                  type="button"
                  aria-pressed={isSelected}
                  onClick={() => updateEpubSettings({ theme: themeId })}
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

        {/* 2. Police de lecture */}
        <section>
          <div style={sectionTitleStyle(theme.secondary)}>Police de lecture</div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 8 }}>
            {FONT_FAMILY_ORDER.map((familyId) => {
              const spec = EPUB_TYPOGRAPHY_LIMITS.fontFamilies[familyId];
              const isSelected = settings.fontFamily === familyId;
              return (
                <button
                  key={familyId}
                  type="button"
                  aria-pressed={isSelected}
                  onClick={() => updateEpubSettings({ fontFamily: familyId })}
                  style={{
                    minHeight: 42,
                    padding: '8px 6px',
                    borderRadius: 10,
                    border: `1px solid ${isSelected ? theme.foreground : theme.border}`,
                    backgroundColor: isSelected ? theme.foreground : theme.cardBackground,
                    color: isSelected ? theme.background : theme.foreground,
                    fontFamily: spec.cssFontFamily,
                    fontSize: 13.5,
                    fontWeight: isSelected ? 600 : 500,
                    cursor: 'pointer',
                  }}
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
            <span style={{ ...sectionTitleStyle(theme.secondary), marginBottom: 0 }}>
              Taille du texte
            </span>
            <span
              style={{
                fontSize: 13,
                fontWeight: 600,
                fontVariantNumeric: 'tabular-nums',
                color: theme.foreground,
              }}
            >
              {formattedPt}
            </span>
          </div>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 10,
              padding: '10px 12px',
              borderRadius: 12,
              backgroundColor: theme.cardBackground,
              border: `1px solid ${theme.border}`,
            }}
          >
            <button
              type="button"
              aria-label="Réduire la taille du texte"
              disabled={settings.fontSizePoints <= EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints}
              onClick={decreaseFontSize}
              style={{
                minWidth: 38,
                minHeight: 34,
                borderRadius: 8,
                border: `1px solid ${theme.border}`,
                backgroundColor: theme.background,
                color: theme.foreground,
                fontSize: 13,
                fontWeight: 600,
                cursor: 'pointer',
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
                  '--slider-track': theme.border,
                } as React.CSSProperties
              }
            />

            <button
              type="button"
              aria-label="Agrandir la taille du texte"
              disabled={settings.fontSizePoints >= EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints}
              onClick={increaseFontSize}
              style={{
                minWidth: 38,
                minHeight: 34,
                borderRadius: 8,
                border: `1px solid ${theme.border}`,
                backgroundColor: theme.background,
                color: theme.foreground,
                fontSize: 15,
                fontWeight: 600,
                cursor: 'pointer',
              }}
            >
              A+
            </button>
          </div>
        </section>

        {/* 4. Interligne */}
        <section>
          <div style={sectionTitleStyle(theme.secondary)}>Interligne</div>
          <div
            role="radiogroup"
            aria-label="Interligne"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(3, 1fr)',
              padding: 3,
              borderRadius: 10,
              backgroundColor: theme.isDark
                ? 'rgba(237, 234, 226, 0.1)'
                : 'rgba(28, 27, 24, 0.07)',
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
                  aria-checked={isSelected}
                  onClick={() => updateEpubSettings({ lineSpacing: spacingId })}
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
