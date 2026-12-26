import { describe, expect, it } from 'vitest';
import {
  clampFontSize,
  EDITORIAL_PALETTE,
  EPUB_TYPOGRAPHY_LIMITS,
  IPHONE_DEVICES,
  READING_THEMES,
} from '../src/tokens/editorialTokens';

describe('Editorial Design Tokens', () => {
  it('mirrors EditorialTheme.swift hex palette 1:1', () => {
    expect(EDITORIAL_PALETTE.papier).toBe('#FAF8F4');
    expect(EDITORIAL_PALETTE.sepia).toBe('#F4ECD8');
    expect(EDITORIAL_PALETTE.nuit).toBe('#141413');
    expect(EDITORIAL_PALETTE.encre).toBe('#1C1B18');
    expect(EDITORIAL_PALETTE.pierre).toBe('#6E6A63');
    expect(EDITORIAL_PALETTE.bordure).toBe('#E5E0D5');
    expect(EDITORIAL_PALETTE.surfaceElevee).toBe('#FFFFFF');
    expect(EDITORIAL_PALETTE.encreNuit).toBe('#EDEAE2');
    expect(EDITORIAL_PALETTE.sheetCardPapier).toBe('#FFFFFF');
    expect(EDITORIAL_PALETTE.sheetCardSepia).toBe('#FAF3E3');
    expect(EDITORIAL_PALETTE.sheetCardNuit).toBe('#1E1E1C');
    expect(EDITORIAL_PALETTE.bookmarkGoldLight).toBe('#9A6B16');
    expect(EDITORIAL_PALETTE.bookmarkGoldNuit).toBe('#E5B84B');
    expect(EDITORIAL_PALETTE.destructiveRed).toBe('#D93829');
  });

  it('defines exact French reading themes (Papier, Sépia, Nuit)', () => {
    expect(READING_THEMES.papier.displayName).toBe('Papier');
    expect(READING_THEMES.papier.background).toBe('#FAF8F4');
    expect(READING_THEMES.papier.foreground).toBe('#1C1B18');
    expect(READING_THEMES.papier.bookmarkAccent).toBe('#9A6B16');

    expect(READING_THEMES.sepia.displayName).toBe('Sépia');
    expect(READING_THEMES.sepia.background).toBe('#F4ECD8');
    expect(READING_THEMES.sepia.foreground).toBe('#1C1B18');
    expect(READING_THEMES.sepia.cardBackground).toBe('#FAF3E3');

    expect(READING_THEMES.nuit.displayName).toBe('Nuit');
    expect(READING_THEMES.nuit.background).toBe('#141413');
    expect(READING_THEMES.nuit.foreground).toBe('#EDEAE2');
    expect(READING_THEMES.nuit.cardBackground).toBe('#1E1E1C');
    expect(READING_THEMES.nuit.bookmarkAccent).toBe('#E5B84B');
  });

  it('defines accurate iPhone viewport specs', () => {
    expect(IPHONE_DEVICES.se).toEqual({
      id: 'se',
      name: 'iPhone SE (compact)',
      width: 375,
      height: 667,
      hasDynamicIsland: false,
      cornerRadius: 0,
      safeAreaTop: 20,
      safeAreaBottom: 0,
    });

    expect(IPHONE_DEVICES.standard).toEqual({
      id: 'standard',
      name: 'iPhone 16 (standard)',
      width: 393,
      height: 852,
      hasDynamicIsland: true,
      cornerRadius: 55,
      safeAreaTop: 59,
      safeAreaBottom: 34,
    });

    expect(IPHONE_DEVICES.promax).toEqual({
      id: 'promax',
      name: 'iPhone 16 Pro Max',
      width: 430,
      height: 932,
      hasDynamicIsland: true,
      cornerRadius: 55,
      safeAreaTop: 59,
      safeAreaBottom: 34,
    });
  });

  it('matches EPUB typography limits and clamps sizes safely', () => {
    expect(EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints).toBe(13);
    expect(EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints).toBe(32);
    expect(EPUB_TYPOGRAPHY_LIMITS.defaultFontSizePoints).toBe(18);
    expect(EPUB_TYPOGRAPHY_LIMITS.stepPoints).toBe(0.5);
    expect(EPUB_TYPOGRAPHY_LIMITS.buttonDeltaPoints).toBe(1.5);

    expect(EPUB_TYPOGRAPHY_LIMITS.lineSpacings.compact.multiplier).toBe(1.28);
    expect(EPUB_TYPOGRAPHY_LIMITS.lineSpacings.normal.multiplier).toBe(1.58);
    expect(EPUB_TYPOGRAPHY_LIMITS.lineSpacings.airy.multiplier).toBe(1.9);

    expect(clampFontSize(5)).toBe(13);
    expect(clampFontSize(50)).toBe(32);
    expect(clampFontSize(19.5)).toBe(19.5);
    expect(clampFontSize(Number.NaN)).toBe(18);
  });
});
