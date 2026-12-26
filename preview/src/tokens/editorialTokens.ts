import type { EPUBFontFamily, EPUBLineSpacing, ReadingThemeId } from '../types/models';

/**
 * Shared editorial color palette mirroring `Liseuse/Sources/Theme/EditorialTheme.swift`
 * and reader sheet/HUD constants 1:1 so graphic changes map directly back to SwiftUI.
 */
export const EDITORIAL_PALETTE = {
  papier: '#FAF8F4',
  sepia: '#F4ECD8',
  nuit: '#141413',
  encre: '#1C1B18',
  pierre: '#6E6A63',
  bordure: '#E5E0D5',
  surfaceElevee: '#FFFFFF',
  encreNuit: '#EDEAE2',
  sheetCardPapier: '#FFFFFF',
  sheetCardSepia: '#FAF3E3',
  sheetCardNuit: '#1E1E1C',
  bookmarkGoldLight: '#9A6B16',
  bookmarkGoldNuit: '#E5B84B',
  destructiveRed: '#D93829',
} as const;

export interface ReadingThemeTokens {
  readonly id: ReadingThemeId;
  readonly displayName: string;
  readonly background: string;
  readonly foreground: string;
  readonly secondary: string;
  readonly cardBackground: string;
  readonly border: string;
  readonly bookmarkAccent: string;
  readonly linkColor: string;
  readonly isDark: boolean;
}

export const READING_THEMES: Readonly<Record<ReadingThemeId, ReadingThemeTokens>> = {
  papier: {
    id: 'papier',
    displayName: 'Papier',
    background: EDITORIAL_PALETTE.papier,
    foreground: EDITORIAL_PALETTE.encre,
    secondary: EDITORIAL_PALETTE.pierre,
    cardBackground: EDITORIAL_PALETTE.sheetCardPapier,
    border: EDITORIAL_PALETTE.bordure,
    bookmarkAccent: EDITORIAL_PALETTE.bookmarkGoldLight,
    linkColor: '#3D4F63',
    isDark: false,
  },
  sepia: {
    id: 'sepia',
    displayName: 'Sépia',
    background: EDITORIAL_PALETTE.sepia,
    foreground: EDITORIAL_PALETTE.encre,
    secondary: EDITORIAL_PALETTE.pierre,
    cardBackground: EDITORIAL_PALETTE.sheetCardSepia,
    border: 'rgba(28, 27, 24, 0.14)',
    bookmarkAccent: EDITORIAL_PALETTE.bookmarkGoldLight,
    linkColor: '#5A4434',
    isDark: false,
  },
  nuit: {
    id: 'nuit',
    displayName: 'Nuit',
    background: EDITORIAL_PALETTE.nuit,
    foreground: EDITORIAL_PALETTE.encreNuit,
    secondary: 'rgba(237, 234, 226, 0.68)',
    cardBackground: EDITORIAL_PALETTE.sheetCardNuit,
    border: 'rgba(237, 234, 226, 0.14)',
    bookmarkAccent: EDITORIAL_PALETTE.bookmarkGoldNuit,
    linkColor: '#A7BDD4',
    isDark: true,
  },
} as const;

export const READING_THEME_ORDER: readonly ReadingThemeId[] = ['papier', 'sepia', 'nuit'];

export type IPhoneDeviceId = 'se' | 'standard' | 'promax';

export interface IPhoneDeviceSpec {
  readonly id: IPhoneDeviceId;
  readonly name: string;
  readonly width: number;
  readonly height: number;
  readonly hasDynamicIsland: boolean;
  readonly cornerRadius: number;
  readonly safeAreaTop: number;
  readonly safeAreaBottom: number;
}

export const IPHONE_DEVICES: Readonly<Record<IPhoneDeviceId, IPhoneDeviceSpec>> = {
  se: {
    id: 'se',
    name: 'iPhone SE (compact)',
    width: 375,
    height: 667,
    hasDynamicIsland: false,
    cornerRadius: 0,
    safeAreaTop: 20,
    safeAreaBottom: 0,
  },
  standard: {
    id: 'standard',
    name: 'iPhone 16 (standard)',
    width: 393,
    height: 852,
    hasDynamicIsland: true,
    cornerRadius: 55,
    safeAreaTop: 59,
    safeAreaBottom: 34,
  },
  promax: {
    id: 'promax',
    name: 'iPhone 16 Pro Max',
    width: 430,
    height: 932,
    hasDynamicIsland: true,
    cornerRadius: 55,
    safeAreaTop: 59,
    safeAreaBottom: 34,
  },
} as const;

export const IPHONE_DEVICE_ORDER: readonly IPhoneDeviceId[] = ['se', 'standard', 'promax'];

export interface EPUBFontFamilySpec {
  readonly id: EPUBFontFamily;
  readonly displayName: string;
  readonly cssFontFamily: string;
  readonly letterSpacing: string;
  readonly wordSpacing: string;
}

export interface EPUBLineSpacingSpec {
  readonly id: EPUBLineSpacing;
  readonly displayName: string;
  readonly multiplier: number;
}

export const EPUB_TYPOGRAPHY_LIMITS = {
  minFontSizePoints: 13,
  maxFontSizePoints: 32,
  defaultFontSizePoints: 18,
  stepPoints: 0.5,
  buttonDeltaPoints: 1.5,
  fontFamilies: {
    serif: {
      id: 'serif',
      displayName: 'Serif',
      cssFontFamily: '"Iowan Old Style", "Georgia", "Palatino", serif',
      letterSpacing: 'normal',
      wordSpacing: 'normal',
    },
    sansSerif: {
      id: 'sansSerif',
      displayName: 'Sans-serif',
      cssFontFamily: '-apple-system, "SF Pro Text", "Helvetica Neue", "Segoe UI", sans-serif',
      letterSpacing: 'normal',
      wordSpacing: 'normal',
    },
    readable: {
      id: 'readable',
      displayName: 'Lisible',
      cssFontFamily: '"Atkinson Hyperlegible", "Verdana", "Trebuchet MS", -apple-system, sans-serif',
      letterSpacing: '0.03em',
      wordSpacing: '0.08em',
    },
  } as Readonly<Record<EPUBFontFamily, EPUBFontFamilySpec>>,
  lineSpacings: {
    compact: {
      id: 'compact',
      displayName: 'Compact',
      multiplier: 1.28,
    },
    normal: {
      id: 'normal',
      displayName: 'Normal',
      multiplier: 1.58,
    },
    airy: {
      id: 'airy',
      displayName: 'Aéré',
      multiplier: 1.9,
    },
  } as Readonly<Record<EPUBLineSpacing, EPUBLineSpacingSpec>>,
} as const;

export function clampFontSize(value: number): number {
  if (!Number.isFinite(value)) {
    return EPUB_TYPOGRAPHY_LIMITS.defaultFontSizePoints;
  }
  const clamped = Math.min(
    Math.max(value, EPUB_TYPOGRAPHY_LIMITS.minFontSizePoints),
    EPUB_TYPOGRAPHY_LIMITS.maxFontSizePoints
  );
  return Math.round(clamped * 2) / 2;
}
