import { describe, expect, it } from 'vitest';
import {
  CANVAS_PALETTE_MAP,
  CANVAS_PALETTES,
  clampEyeProtectionIntensity,
  computeEyeProtectionOpacity,
  EDITORIAL_THEMES,
  EYE_PROTECTION_DARK_SURFACE_MULTIPLIER,
  EYE_PROTECTION_MAX_OVERLAY_OPACITY,
  formatScheduleTime,
  getCanvasColor,
  getSwatchColor,
  isEyeProtectionActive,
  isEyeProtectionScheduleActive,
  LIQUID_GLASS_TOKENS,
  parseScheduleTime,
  syncDefaultReaderTheme,
} from '../lib/theme';
import type { EyeProtectionSettings } from '../lib/types';

describe('Liquid Glass & Editorial theme tokens', () => {
  it('matches exact hex codes for all 6 canvas palettes (Light / Dark / Dark Swatch)', () => {
    expect(CANVAS_PALETTES).toHaveLength(6);

    const expected = {
      ardoise: { light: '#E6ECF4', dark: '#0E1117', swatch: '#242D3D' },
      neutre: { light: '#F2F2F7', dark: '#121214', swatch: '#2C2C32' },
      papier: { light: '#F3EDE2', dark: '#1A1713', swatch: '#3B332A' },
      azur: { light: '#DCE8F8', dark: '#0C1524', swatch: '#1C3254' },
      sauge: { light: '#E1EDE5', dark: '#0E1914', swatch: '#1E392D' },
      lavande: { light: '#EAE4F6', dark: '#161221', swatch: '#31264A' },
    } as const;

    for (const [id, hexes] of Object.entries(expected)) {
      const key = id as keyof typeof expected;
      expect(CANVAS_PALETTE_MAP[key].lightHex).toBe(hexes.light);
      expect(CANVAS_PALETTE_MAP[key].darkHex).toBe(hexes.dark);
      expect(CANVAS_PALETTE_MAP[key].darkSwatchHex).toBe(hexes.swatch);
      expect(getCanvasColor(key, 'light')).toBe(hexes.light);
      expect(getCanvasColor(key, 'dark')).toBe(hexes.dark);
      expect(getSwatchColor(key, 'light')).toBe(hexes.light);
      expect(getSwatchColor(key, 'dark')).toBe(hexes.swatch);
    }
  });

  it('matches exact Liquid Glass Light & Dark text, accent, destructive and reduced-glass tokens', () => {
    expect(LIQUID_GLASS_TOKENS.light.textPrimary).toBe('#1D1D1F');
    expect(LIQUID_GLASS_TOKENS.light.textSecondary).toBe('#464A54');
    expect(LIQUID_GLASS_TOKENS.light.accentFill).toBe('#007AFF');
    expect(LIQUID_GLASS_TOKENS.light.accentButtonBg).toBe('#0066D6');
    expect(LIQUID_GLASS_TOKENS.light.accentText).toBe('#00469E');
    expect(LIQUID_GLASS_TOKENS.light.destructive).toBe('#9C190C');
    expect(LIQUID_GLASS_TOKENS.light.reducedCardBg).toBe('#FFFFFF');

    expect(LIQUID_GLASS_TOKENS.dark.textPrimary).toBe('#F5F5F7');
    expect(LIQUID_GLASS_TOKENS.dark.textSecondary).toBe('#BFC0C7');
    expect(LIQUID_GLASS_TOKENS.dark.accentFill).toBe('#0A84FF');
    expect(LIQUID_GLASS_TOKENS.dark.accentButtonBg).toBe('#006CE6');
    expect(LIQUID_GLASS_TOKENS.dark.accentText).toBe('#64D2FF');
    expect(LIQUID_GLASS_TOKENS.dark.destructive).toBe('#FF8C84');
    expect(LIQUID_GLASS_TOKENS.dark.reducedCardBg).toBe('#222530');
  });

  it('matches exact Editorial reader theme hexes and AppThemeSyncPolicy preserving Sépia', () => {
    expect(EDITORIAL_THEMES.papier.backgroundHex).toBe('#FAF8F4');
    expect(EDITORIAL_THEMES.papier.foregroundHex).toBe('#1C1B18');
    expect(EDITORIAL_THEMES.sepia.backgroundHex).toBe('#F4ECD8');
    expect(EDITORIAL_THEMES.sepia.foregroundHex).toBe('#1C1B18');
    expect(EDITORIAL_THEMES.nuit.backgroundHex).toBe('#141413');
    expect(EDITORIAL_THEMES.nuit.foregroundHex).toBe('#EDEAE2');

    expect(syncDefaultReaderTheme('dark', 'papier')).toBe('nuit');
    expect(syncDefaultReaderTheme('dark', 'sepia')).toBe('sepia');
    expect(syncDefaultReaderTheme('light', 'nuit')).toBe('papier');
    expect(syncDefaultReaderTheme('light', 'sepia')).toBe('sepia');
  });
});

describe('Eye Protection schedule & opacity math', () => {
  const baseSettings: EyeProtectionSettings = {
    enabled: false,
    intensity: 0.45,
    schedule: {
      isEnabled: true,
      startMinutes: 21 * 60, // 21:00
      endMinutes: 7 * 60, // 07:00
    },
  };

  it('evaluates overnight schedules (21:00–07:00) accurately across midnight', () => {
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 1, 20, 59))).toBe(false);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 1, 21, 0))).toBe(true);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 1, 23, 30))).toBe(true);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 2, 0, 15))).toBe(true);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 2, 6, 59))).toBe(true);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 2, 7, 0))).toBe(false);
    expect(isEyeProtectionScheduleActive(baseSettings.schedule, new Date(2027, 0, 2, 14, 0))).toBe(false);
  });

  it('evaluates same-day schedules and equal start/end windows', () => {
    const sameDay = { isEnabled: true, startMinutes: 10 * 60, endMinutes: 14 * 60 };
    expect(isEyeProtectionScheduleActive(sameDay, new Date(2027, 0, 1, 9, 59))).toBe(false);
    expect(isEyeProtectionScheduleActive(sameDay, new Date(2027, 0, 1, 10, 0))).toBe(true);
    expect(isEyeProtectionScheduleActive(sameDay, new Date(2027, 0, 1, 13, 59))).toBe(true);
    expect(isEyeProtectionScheduleActive(sameDay, new Date(2027, 0, 1, 14, 0))).toBe(false);

    const equalBounds = { isEnabled: true, startMinutes: 600, endMinutes: 600 };
    expect(isEyeProtectionScheduleActive(equalBounds, new Date(2027, 0, 1, 10, 0))).toBe(false);
  });

  it('clamps intensity and computes light vs dark surface opacity with 0.78x dark factor', () => {
    expect(clampEyeProtectionIntensity(0.01)).toBe(0.1);
    expect(clampEyeProtectionIntensity(2.5)).toBe(1.0);
    expect(clampEyeProtectionIntensity(Number.NaN)).toBe(0.45);

    const activeAtNight = new Date(2027, 0, 1, 22, 0);
    expect(isEyeProtectionActive(baseSettings, activeAtNight)).toBe(true);

    const lightOpacity = computeEyeProtectionOpacity(baseSettings, false, activeAtNight);
    const darkOpacity = computeEyeProtectionOpacity(baseSettings, true, activeAtNight);
    expect(lightOpacity).toBeCloseTo(0.45 * EYE_PROTECTION_MAX_OVERLAY_OPACITY, 6);
    expect(darkOpacity).toBeCloseTo(
      0.45 * EYE_PROTECTION_MAX_OVERLAY_OPACITY * EYE_PROTECTION_DARK_SURFACE_MULTIPLIER,
      6
    );

    const daytime = new Date(2027, 0, 1, 12, 0);
    expect(computeEyeProtectionOpacity(baseSettings, false, daytime)).toBe(0);
    expect(
      computeEyeProtectionOpacity({ ...baseSettings, enabled: true }, false, daytime)
    ).toBeCloseTo(0.45 * EYE_PROTECTION_MAX_OVERLAY_OPACITY, 6);
  });

  it('formats and parses schedule times', () => {
    expect(formatScheduleTime(21 * 60)).toBe('21:00');
    expect(formatScheduleTime(7 * 60 + 5)).toBe('07:05');
    expect(parseScheduleTime('21:30')).toBe(21 * 60 + 30);
  });
});
