import { describe, expect, it } from 'vitest';
import {
  clampFontSize,
  EDITORIAL_PALETTE,
  EPUB_TYPOGRAPHY_LIMITS,
  IPHONE_DEVICES,
  READING_THEMES,
} from '../src/tokens/editorialTokens';
import {
  GLASS_BLUR,
  GLASS_RADII,
  getGlassSurfaceStyle,
  getReaderGlassStyle,
  getTabBarBottomOffset,
  getTabBarScrollClearance,
  LIQUID_GLASS_THEMES,
  READER_GLASS_THEMES,
} from '../src/tokens/liquidGlassTokens';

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

describe('iOS Liquid Glass Design Tokens', () => {
  it('defines light and dark Liquid Glass themes with Apple Blue fills, WCAG AA accents, specular borders, and reduced-transparency fallbacks', () => {
    const light = LIQUID_GLASS_THEMES.light;
    expect(light.mode).toBe('light');
    expect(light.statusBarStyle).toBe('dark-content');
    expect(light.statusInk).toBe('#1D1D1F');
    expect(light.accentFill).toBe('#007AFF');
    expect(light.accentButtonBg).toBe('#0066D6');
    expect(light.accentButtonText).toBe('#FFFFFF');
    expect(light.accentText).toBe('#0055B8');
    expect(light.glassBorder).toBe('rgba(255, 255, 255, 0.88)');
    expect(light.glassOuterRim).toBe('rgba(29, 29, 31, 0.08)');
    expect(light.insetHighlight).toContain('inset 0 1px 0');
    expect(light.reducedTransparencyBg).toBe('#F6F8FC');
    expect(light.reducedTransparencyCardBg).toBe('#FFFFFF');
    expect(light.reducedTransparencyNavBg).toBe('#FFFFFF');
    expect(light.reducedTransparencyBorder).toBe('rgba(29, 29, 31, 0.16)');

    const dark = LIQUID_GLASS_THEMES.dark;
    expect(dark.mode).toBe('dark');
    expect(dark.statusBarStyle).toBe('light-content');
    expect(dark.statusInk).toBe('#F5F5F7');
    expect(dark.accentFill).toBe('#0A84FF');
    expect(dark.accentButtonBg).toBe('#006CE6');
    expect(dark.accentButtonText).toBe('#FFFFFF');
    expect(dark.accentText).toBe('#64D2FF');
    expect(dark.glassBorder).toBe('rgba(255, 255, 255, 0.18)');
    expect(dark.glassOuterRim).toBe('rgba(255, 255, 255, 0.06)');
    expect(dark.insetHighlight).toContain('inset 0 1px 0');
    expect(dark.reducedTransparencyBg).toBe('#171920');
    expect(dark.reducedTransparencyCardBg).toBe('#20232C');
    expect(dark.reducedTransparencyNavBg).toBe('#1E2028');
    expect(dark.reducedTransparencyBorder).toBe('rgba(255, 255, 255, 0.22)');
  });

  it('defines reader glass themes for papier, sepia, and nuit', () => {
    expect(READER_GLASS_THEMES.papier.isDark).toBe(false);
    expect(READER_GLASS_THEMES.papier.accentFill).toBe('#007AFF');
    expect(READER_GLASS_THEMES.papier.accentButtonBg).toBe('#0066D6');
    expect(READER_GLASS_THEMES.papier.accentText).toBe('#0055B8');
    expect(READER_GLASS_THEMES.papier.reducedTransparencyBg).toBe('#FFFFFF');
    expect(READER_GLASS_THEMES.papier.insetHighlight).toContain('inset 0 1px 0');

    expect(READER_GLASS_THEMES.sepia.isDark).toBe(false);
    expect(READER_GLASS_THEMES.sepia.accentFill).toBe('#007AFF');
    expect(READER_GLASS_THEMES.sepia.accentButtonBg).toBe('#0060C9');
    expect(READER_GLASS_THEMES.sepia.accentText).toBe('#0050B3');
    expect(READER_GLASS_THEMES.sepia.reducedTransparencyBg).toBe('#FAF3E3');
    expect(READER_GLASS_THEMES.sepia.insetHighlight).toContain('inset 0 1px 0');

    expect(READER_GLASS_THEMES.nuit.isDark).toBe(true);
    expect(READER_GLASS_THEMES.nuit.accentFill).toBe('#0A84FF');
    expect(READER_GLASS_THEMES.nuit.accentButtonBg).toBe('#006CE6');
    expect(READER_GLASS_THEMES.nuit.accentText).toBe('#64D2FF');
    expect(READER_GLASS_THEMES.nuit.bookmarkAccent).toBe('#E5B84B');
    expect(READER_GLASS_THEMES.nuit.reducedTransparencyBg).toBe('#222220');
    expect(READER_GLASS_THEMES.nuit.insetHighlight).toContain('inset 0 1px 0');
  });

  it('defines expected Liquid Glass radii and floating tab bar spacing helpers', () => {
    expect(GLASS_RADII.tabBar).toBe(32);
    expect(GLASS_RADII.heroCard).toBe(24);
    expect(GLASS_RADII.hudCapsule).toBe(24);

    expect(getTabBarScrollClearance(0)).toBe(92);
    expect(getTabBarScrollClearance(21)).toBe(98);
    expect(getTabBarScrollClearance(34)).toBe(104);

    expect(getTabBarBottomOffset(0)).toBe(10);
    expect(getTabBarBottomOffset(21)).toBe(16);
    expect(getTabBarBottomOffset(34)).toBe(22);
  });

  it('builds glass surface and reader glass inline styles with backdropFilter, border, and specular boxShadow', () => {
    const cardStyle = getGlassSurfaceStyle(LIQUID_GLASS_THEMES.light, 'card');
    expect(cardStyle.backdropFilter).toBe(GLASS_BLUR.regular);
    expect(cardStyle.WebkitBackdropFilter).toBe(GLASS_BLUR.regular);
    expect(cardStyle.border).toBe(`1px solid ${LIQUID_GLASS_THEMES.light.glassBorder}`);
    expect(cardStyle.boxShadow).toContain(LIQUID_GLASS_THEMES.light.insetHighlight);
    expect(cardStyle.boxShadow).toContain(LIQUID_GLASS_THEMES.light.shadowCard);

    const navStyle = getGlassSurfaceStyle(LIQUID_GLASS_THEMES.dark, 'nav');
    expect(navStyle.backdropFilter).toBe(GLASS_BLUR.strong);
    expect(navStyle.border).toBe(`1px solid ${LIQUID_GLASS_THEMES.dark.glassBorder}`);
    expect(navStyle.boxShadow).toContain(LIQUID_GLASS_THEMES.dark.insetHighlight);
    expect(navStyle.boxShadow).toContain(LIQUID_GLASS_THEMES.dark.shadowFloating);

    const hudStyle = getReaderGlassStyle(READER_GLASS_THEMES.papier, 'hud');
    expect(hudStyle.backdropFilter).toBe(GLASS_BLUR.regular);
    expect(hudStyle.WebkitBackdropFilter).toBe(GLASS_BLUR.regular);
    expect(hudStyle.border).toBe(`1px solid ${READER_GLASS_THEMES.papier.border}`);
    expect(hudStyle.boxShadow).toContain(READER_GLASS_THEMES.papier.insetHighlight);
    expect(hudStyle.boxShadow).toContain(READER_GLASS_THEMES.papier.shadow);

    const sheetStyle = getReaderGlassStyle(READER_GLASS_THEMES.nuit, 'sheet');
    expect(sheetStyle.backdropFilter).toBe(GLASS_BLUR.strong);
    expect(sheetStyle.border).toBe(`1px solid ${READER_GLASS_THEMES.nuit.border}`);
    expect(sheetStyle.boxShadow).toContain(READER_GLASS_THEMES.nuit.insetHighlight);
  });
});
