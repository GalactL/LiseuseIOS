import type React from 'react';
import type { ReadingThemeId } from '../types/models';

export type AppearanceMode = 'light' | 'dark';

export const GLASS_RADII = {
  tabBar: 32,
  heroCard: 24,
  hudCapsule: 24,
  sheet: 24,
  alert: 22,
  actionSheet: 22,
  card: 20,
  sectionCard: 18,
  innerRow: 12,
  input: 12,
  segmentedTrack: 12,
  pill: 999,
  circleBtn: 999,
  cover: 10,
  coverCompact: 7,
} as const;

export const GLASS_BLUR = {
  subtle: 'blur(18px) saturate(165%)',
  regular: 'blur(26px) saturate(185%)',
  strong: 'blur(30px) saturate(190%)',
  badge: 'blur(14px) saturate(165%)',
} as const;

export const GLASS_MOTION = {
  pressSpring: 'transform 140ms cubic-bezier(0.22, 1, 0.36, 1)',
  sheetSpring: '280ms cubic-bezier(0.22, 1, 0.36, 1)',
} as const;

export function getTabBarScrollClearance(safeAreaBottom: number): number {
  if (safeAreaBottom <= 0) return 92;
  if (safeAreaBottom <= 21) return 98;
  return 104;
}

export function getTabBarBottomOffset(safeAreaBottom: number): number {
  if (safeAreaBottom <= 0) return 10;
  if (safeAreaBottom <= 21) return 16;
  return 22;
}

export interface LiquidGlassThemeTokens {
  readonly mode: AppearanceMode;
  readonly statusBarStyle: 'dark-content' | 'light-content';
  readonly canvasBg: string;
  readonly canvasHalos: string;
  readonly studioBg: string;
  readonly studioGradient: string;
  readonly studioToolbarBg: string;
  readonly studioToolbarSolid: string;
  readonly glassBg: string;
  readonly glassElevatedBg: string;
  readonly glassNavBg: string;
  readonly glassHeaderBg: string;
  readonly glassBubbleBg: string;
  readonly glassBubbleShadow: string;
  readonly glassBubbleLiftShadow: string;
  readonly glassSubtleBg: string;
  readonly glassActivePillBg: string;
  readonly glassActivePillBorder: string;
  readonly glassBorder: string;
  readonly glassOuterRim: string;
  readonly hairline: string;
  readonly insetHighlight: string;
  readonly shadowCard: string;
  readonly shadowFloating: string;
  readonly shadowCover: string;
  readonly shadowCoverCompact: string;
  readonly reducedTransparencyBg: string;
  readonly reducedTransparencyCardBg: string;
  readonly reducedTransparencyNavBg: string;
  readonly reducedTransparencyBorder: string;
  readonly textPrimary: string;
  readonly textSecondary: string;
  readonly statusInk: string;
  readonly homeIndicator: string;
  readonly accentFill: string;
  readonly accentButtonBg: string;
  readonly accentButtonText: string;
  readonly accentText: string;
  readonly accentTintBg: string;
  readonly focusRing: string;
  readonly destructive: string;
  readonly destructiveTintBg: string;
  readonly bookmarkGold: string;
  readonly coverBadgeBg: string;
  readonly coverBadgeText: string;
  readonly coverBadgeBorder: string;
  readonly coverFallbackGradient: string;
  readonly coverEdgeBorder: string;
  readonly scrimBg: string;
  readonly grabber: string;
  readonly toggleOffBg: string;
  readonly segmentedActiveBg: string;
}

export const LIQUID_GLASS_THEMES: Readonly<Record<AppearanceMode, LiquidGlassThemeTokens>> = {
  light: {
    mode: 'light',
    statusBarStyle: 'dark-content',
    canvasBg: '#F2F4F8',
    canvasHalos:
      'radial-gradient(ellipse 90% 50% at 15% -5%, rgba(0, 122, 255, 0.09) 0%, transparent 60%), radial-gradient(ellipse 85% 48% at 92% 18%, rgba(218, 192, 152, 0.16) 0%, transparent 58%), radial-gradient(ellipse 75% 40% at 50% 102%, rgba(0, 122, 255, 0.05) 0%, transparent 62%)',
    studioBg: '#E8ECF2',
    studioGradient: 'radial-gradient(circle at 50% 0%, #FFFFFF 0%, #E8ECF2 68%)',
    studioToolbarBg: 'rgba(247, 249, 252, 0.72)',
    studioToolbarSolid: '#F7F9FC',
    glassBg: 'rgba(255, 255, 255, 0.60)',
    glassElevatedBg: 'rgba(252, 253, 255, 0.72)',
    glassNavBg: 'rgba(250, 252, 255, 0.66)',
    glassHeaderBg: 'rgba(244, 247, 252, 0.70)',
    glassBubbleBg:
      'linear-gradient(180deg, rgba(255, 255, 255, 0.88) 0%, rgba(238, 246, 255, 0.66) 100%)',
    glassBubbleShadow:
      'inset 0 1px 0.5px rgba(255, 255, 255, 0.98), inset 0 -1px 1px rgba(0, 102, 214, 0.08), 0 4px 12px rgba(0, 102, 214, 0.16), 0 1px 3px rgba(15, 23, 42, 0.08)',
    glassBubbleLiftShadow:
      'inset 0 1.5px 1px rgba(255, 255, 255, 1), inset 0 -1px 2px rgba(0, 102, 214, 0.14), 0 8px 22px rgba(0, 102, 214, 0.24), 0 2px 6px rgba(15, 23, 42, 0.10)',
    glassSubtleBg: 'rgba(28, 28, 30, 0.055)',
    glassActivePillBg: 'rgba(255, 255, 255, 0.82)',
    glassActivePillBorder: 'rgba(255, 255, 255, 0.92)',
    glassBorder: 'rgba(255, 255, 255, 0.88)',
    glassOuterRim: 'rgba(29, 29, 31, 0.08)',
    hairline: 'rgba(29, 29, 31, 0.10)',
    insetHighlight:
      'inset 0 1px 0 rgba(255, 255, 255, 0.96), inset 0 1.5px 3px rgba(255, 255, 255, 0.44), inset 0 -0.5px 0 rgba(29, 29, 31, 0.06)',
    shadowCard:
      '0 8px 24px rgba(15, 23, 42, 0.06), 0 1px 3px rgba(15, 23, 42, 0.05), 0 0 0 0.5px rgba(29, 29, 31, 0.07)',
    shadowFloating:
      '0 16px 38px rgba(15, 23, 42, 0.13), 0 3px 10px rgba(15, 23, 42, 0.08), 0 0 0 0.5px rgba(29, 29, 31, 0.08)',
    shadowCover:
      '0 14px 26px rgba(15, 23, 42, 0.18), 0 4px 10px rgba(15, 23, 42, 0.10), 0 1px 2px rgba(15, 23, 42, 0.08)',
    shadowCoverCompact:
      '0 6px 14px rgba(15, 23, 42, 0.16), 0 1px 3px rgba(15, 23, 42, 0.09)',
    reducedTransparencyBg: '#F6F8FC',
    reducedTransparencyCardBg: '#FFFFFF',
    reducedTransparencyNavBg: '#FFFFFF',
    reducedTransparencyBorder: 'rgba(29, 29, 31, 0.16)',
    textPrimary: '#1D1D1F',
    textSecondary: '#4E525B',
    statusInk: '#1D1D1F',
    homeIndicator: 'rgba(29, 29, 31, 0.78)',
    accentFill: '#007AFF',
    accentButtonBg: '#0066D6',
    accentButtonText: '#FFFFFF',
    accentText: '#0055B8',
    accentTintBg: 'rgba(0, 122, 255, 0.12)',
    focusRing: '#0066D6',
    destructive: '#B92618',
    destructiveTintBg: 'rgba(185, 38, 24, 0.10)',
    bookmarkGold: '#875C0C',
    coverBadgeBg: 'rgba(255, 255, 255, 0.86)',
    coverBadgeText: '#1D1D1F',
    coverBadgeBorder: 'rgba(255, 255, 255, 0.90)',
    coverFallbackGradient: 'linear-gradient(135deg, #FAF8F4 0%, #ECE3D0 100%)',
    coverEdgeBorder: 'rgba(255, 255, 255, 0.55)',
    scrimBg: 'rgba(15, 20, 30, 0.34)',
    grabber: 'rgba(29, 29, 31, 0.24)',
    toggleOffBg: 'rgba(120, 120, 128, 0.28)',
    segmentedActiveBg: '#FFFFFF',
  },
  dark: {
    mode: 'dark',
    statusBarStyle: 'light-content',
    canvasBg: '#07080C',
    canvasHalos:
      'radial-gradient(ellipse 95% 48% at 18% -6%, rgba(10, 132, 255, 0.14) 0%, transparent 62%), radial-gradient(ellipse 80% 42% at 88% 20%, rgba(180, 145, 98, 0.08) 0%, transparent 58%), radial-gradient(ellipse 75% 38% at 50% 104%, rgba(10, 132, 255, 0.07) 0%, transparent 64%)',
    studioBg: '#0B0D12',
    studioGradient: 'radial-gradient(circle at 50% 0%, #192030 0%, #0B0D12 66%)',
    studioToolbarBg: 'rgba(20, 22, 28, 0.72)',
    studioToolbarSolid: '#16181F',
    glassBg: 'rgba(36, 38, 46, 0.48)',
    glassElevatedBg: 'rgba(30, 33, 42, 0.68)',
    glassNavBg: 'rgba(24, 27, 36, 0.62)',
    glassHeaderBg: 'rgba(12, 14, 20, 0.66)',
    glassBubbleBg:
      'linear-gradient(180deg, rgba(110, 195, 255, 0.24) 0%, rgba(10, 132, 255, 0.14) 100%)',
    glassBubbleShadow:
      'inset 0 1px 0.5px rgba(255, 255, 255, 0.34), inset 0 -1px 1px rgba(0, 0, 0, 0.36), 0 4px 14px rgba(10, 132, 255, 0.22)',
    glassBubbleLiftShadow:
      'inset 0 1.5px 1px rgba(255, 255, 255, 0.46), inset 0 -1px 2px rgba(0, 0, 0, 0.42), 0 8px 24px rgba(10, 132, 255, 0.34)',
    glassSubtleBg: 'rgba(255, 255, 255, 0.08)',
    glassActivePillBg: 'rgba(10, 132, 255, 0.20)',
    glassActivePillBorder: 'rgba(130, 215, 255, 0.34)',
    glassBorder: 'rgba(255, 255, 255, 0.18)',
    glassOuterRim: 'rgba(255, 255, 255, 0.06)',
    hairline: 'rgba(255, 255, 255, 0.12)',
    insetHighlight:
      'inset 0 1px 0 rgba(255, 255, 255, 0.28), inset 0 1.5px 4px rgba(255, 255, 255, 0.09), inset 0 -0.5px 0 rgba(0, 0, 0, 0.38)',
    shadowCard:
      '0 10px 28px rgba(0, 0, 0, 0.42), 0 2px 6px rgba(0, 0, 0, 0.28), 0 0 0 0.5px rgba(255, 255, 255, 0.08)',
    shadowFloating:
      '0 18px 42px rgba(0, 0, 0, 0.64), 0 4px 12px rgba(0, 0, 0, 0.42), 0 0 0 0.5px rgba(255, 255, 255, 0.14)',
    shadowCover:
      '0 16px 32px rgba(0, 0, 0, 0.62), 0 5px 12px rgba(0, 0, 0, 0.42), 0 0 0 0.5px rgba(255, 255, 255, 0.10)',
    shadowCoverCompact:
      '0 8px 18px rgba(0, 0, 0, 0.55), 0 0 0 0.5px rgba(255, 255, 255, 0.10)',
    reducedTransparencyBg: '#171920',
    reducedTransparencyCardBg: '#20232C',
    reducedTransparencyNavBg: '#1E2028',
    reducedTransparencyBorder: 'rgba(255, 255, 255, 0.22)',
    textPrimary: '#F5F5F7',
    textSecondary: '#BFC0C7',
    statusInk: '#F5F5F7',
    homeIndicator: 'rgba(245, 245, 247, 0.78)',
    accentFill: '#0A84FF',
    accentButtonBg: '#006CE6',
    accentButtonText: '#FFFFFF',
    accentText: '#64D2FF',
    accentTintBg: 'rgba(10, 132, 255, 0.20)',
    focusRing: '#58ACFF',
    destructive: '#FF8078',
    destructiveTintBg: 'rgba(255, 128, 120, 0.16)',
    bookmarkGold: '#E5B84B',
    coverBadgeBg: 'rgba(22, 24, 30, 0.82)',
    coverBadgeText: '#F5F5F7',
    coverBadgeBorder: 'rgba(255, 255, 255, 0.20)',
    coverFallbackGradient: 'linear-gradient(135deg, #282C36 0%, #1A1D24 100%)',
    coverEdgeBorder: 'rgba(255, 255, 255, 0.14)',
    scrimBg: 'rgba(0, 0, 0, 0.56)',
    grabber: 'rgba(245, 245, 247, 0.34)',
    toggleOffBg: 'rgba(120, 120, 128, 0.38)',
    segmentedActiveBg: 'rgba(255, 255, 255, 0.16)',
  },
} as const;

export interface ReaderGlassTokens {
  readonly hudBg: string;
  readonly sheetBg: string;
  readonly cardBg: string;
  readonly border: string;
  readonly outerRim: string;
  readonly hairline: string;
  readonly insetHighlight: string;
  readonly shadow: string;
  readonly reducedTransparencyBg: string;
  readonly textPrimary: string;
  readonly textSecondary: string;
  readonly accentFill: string;
  readonly accentButtonBg: string;
  readonly accentButtonText: string;
  readonly accentText: string;
  readonly bookmarkAccent: string;
  readonly destructive: string;
  readonly sliderTrack: string;
  readonly scrimBg: string;
  readonly grabber: string;
  readonly segmentedTrackBg: string;
  readonly isDark: boolean;
}

export const READER_GLASS_THEMES: Readonly<Record<ReadingThemeId, ReaderGlassTokens>> = {
  papier: {
    hudBg: 'rgba(255, 255, 255, 0.70)',
    sheetBg: 'rgba(252, 251, 248, 0.78)',
    cardBg: 'rgba(255, 255, 255, 0.64)',
    border: 'rgba(255, 255, 255, 0.92)',
    outerRim: 'rgba(28, 27, 24, 0.10)',
    hairline: 'rgba(28, 27, 24, 0.10)',
    insetHighlight:
      'inset 0 1px 0 rgba(255, 255, 255, 0.98), inset 0 1.5px 3px rgba(255, 255, 255, 0.40)',
    shadow: '0 10px 28px rgba(28, 27, 24, 0.11), 0 2px 6px rgba(28, 27, 24, 0.06)',
    reducedTransparencyBg: '#FFFFFF',
    textPrimary: '#1C1B18',
    textSecondary: '#54504A',
    accentFill: '#007AFF',
    accentButtonBg: '#0066D6',
    accentButtonText: '#FFFFFF',
    accentText: '#0055B8',
    bookmarkAccent: '#875C0C',
    destructive: '#B92618',
    sliderTrack: 'rgba(28, 27, 24, 0.16)',
    scrimBg: 'rgba(15, 20, 30, 0.34)',
    grabber: 'rgba(28, 27, 24, 0.24)',
    segmentedTrackBg: 'rgba(28, 27, 24, 0.07)',
    isDark: false,
  },
  sepia: {
    hudBg: 'rgba(250, 243, 227, 0.72)',
    sheetBg: 'rgba(247, 240, 223, 0.80)',
    cardBg: 'rgba(255, 251, 241, 0.66)',
    border: 'rgba(255, 250, 238, 0.86)',
    outerRim: 'rgba(62, 46, 28, 0.14)',
    hairline: 'rgba(62, 46, 28, 0.14)',
    insetHighlight:
      'inset 0 1px 0 rgba(255, 252, 244, 0.94), inset 0 1.5px 3px rgba(255, 250, 238, 0.36)',
    shadow: '0 10px 28px rgba(60, 42, 20, 0.13), 0 2px 6px rgba(60, 42, 20, 0.07)',
    reducedTransparencyBg: '#FAF3E3',
    textPrimary: '#1C1B18',
    textSecondary: '#54504A',
    accentFill: '#007AFF',
    accentButtonBg: '#0060C9',
    accentButtonText: '#FFFFFF',
    accentText: '#0050B3',
    bookmarkAccent: '#82570A',
    destructive: '#B92618',
    sliderTrack: 'rgba(28, 27, 24, 0.18)',
    scrimBg: 'rgba(24, 18, 10, 0.36)',
    grabber: 'rgba(28, 27, 24, 0.24)',
    segmentedTrackBg: 'rgba(28, 27, 24, 0.08)',
    isDark: false,
  },
  nuit: {
    hudBg: 'rgba(30, 30, 28, 0.70)',
    sheetBg: 'rgba(26, 26, 24, 0.80)',
    cardBg: 'rgba(42, 42, 40, 0.58)',
    border: 'rgba(255, 255, 255, 0.18)',
    outerRim: 'rgba(255, 255, 255, 0.06)',
    hairline: 'rgba(237, 234, 226, 0.14)',
    insetHighlight:
      'inset 0 1px 0 rgba(255, 255, 255, 0.22), inset 0 1.5px 4px rgba(255, 255, 255, 0.07)',
    shadow: '0 12px 32px rgba(0, 0, 0, 0.52), 0 2px 8px rgba(0, 0, 0, 0.36)',
    reducedTransparencyBg: '#222220',
    textPrimary: '#EDEAE2',
    textSecondary: '#B8B5AE',
    accentFill: '#0A84FF',
    accentButtonBg: '#006CE6',
    accentButtonText: '#FFFFFF',
    accentText: '#64D2FF',
    bookmarkAccent: '#E5B84B',
    destructive: '#FF8078',
    sliderTrack: 'rgba(237, 234, 226, 0.22)',
    scrimBg: 'rgba(0, 0, 0, 0.58)',
    grabber: 'rgba(237, 234, 226, 0.34)',
    segmentedTrackBg: 'rgba(237, 234, 226, 0.10)',
    isDark: true,
  },
} as const;

export function getGlassSurfaceStyle(
  tokens: LiquidGlassThemeTokens,
  tier: 'card' | 'elevated' | 'nav' = 'card',
  reducedGlass = false
): React.CSSProperties {
  if (reducedGlass) {
    const background =
      tier === 'elevated'
        ? tokens.reducedTransparencyBg
        : tier === 'nav'
          ? tokens.reducedTransparencyNavBg
          : tokens.reducedTransparencyCardBg;
    const shadow =
      tokens.mode === 'dark'
        ? tier === 'card'
          ? '0 2px 8px rgba(0, 0, 0, 0.34)'
          : '0 6px 18px rgba(0, 0, 0, 0.48)'
        : tier === 'card'
          ? '0 1px 4px rgba(15, 23, 42, 0.06)'
          : '0 6px 18px rgba(15, 23, 42, 0.10)';
    return {
      background,
      backdropFilter: 'none',
      WebkitBackdropFilter: 'none',
      border: `1px solid ${tokens.reducedTransparencyBorder}`,
      boxShadow: shadow,
    };
  }

  const background =
    tier === 'elevated'
      ? tokens.glassElevatedBg
      : tier === 'nav'
        ? tokens.glassNavBg
        : tokens.glassBg;
  const blur = tier === 'card' ? GLASS_BLUR.regular : GLASS_BLUR.strong;
  const shadow = tier === 'card' ? tokens.shadowCard : tokens.shadowFloating;

  return {
    background,
    backdropFilter: blur,
    WebkitBackdropFilter: blur,
    border: `1px solid ${tokens.glassBorder}`,
    boxShadow: `${tokens.insetHighlight}, ${shadow}`,
  };
}

export function getGlassHeaderStyle(
  tokens: LiquidGlassThemeTokens,
  reducedGlass = false
): React.CSSProperties {
  if (reducedGlass) {
    return {
      background: tokens.reducedTransparencyNavBg,
      backdropFilter: 'none',
      WebkitBackdropFilter: 'none',
      borderBottom: `1px solid ${tokens.reducedTransparencyBorder}`,
      boxShadow: 'none',
    };
  }

  return {
    background: tokens.glassHeaderBg,
    backdropFilter: GLASS_BLUR.regular,
    WebkitBackdropFilter: GLASS_BLUR.regular,
    borderBottom: `1px solid ${tokens.hairline}`,
    boxShadow:
      tokens.mode === 'light'
        ? 'inset 0 -0.5px 0 rgba(255, 255, 255, 0.78), 0 4px 16px rgba(15, 23, 42, 0.04)'
        : 'inset 0 -0.5px 0 rgba(255, 255, 255, 0.10), 0 6px 20px rgba(0, 0, 0, 0.34)',
  };
}

export function getGlassActivePillStyle(
  tokens: LiquidGlassThemeTokens,
  reducedGlass = false
): React.CSSProperties {
  if (reducedGlass) {
    return {
      backgroundColor: tokens.accentButtonBg,
      color: tokens.accentButtonText,
      border: '1px solid transparent',
      boxShadow: 'none',
    };
  }

  return {
    background:
      tokens.mode === 'light'
        ? 'linear-gradient(180deg, rgba(0, 102, 214, 0.96) 0%, rgba(0, 82, 184, 0.98) 100%)'
        : 'linear-gradient(180deg, rgba(0, 104, 224, 0.96) 0%, rgba(0, 86, 196, 0.98) 100%)',
    color: tokens.accentButtonText,
    border: `1px solid ${
      tokens.mode === 'light' ? 'rgba(255, 255, 255, 0.38)' : 'rgba(140, 215, 255, 0.36)'
    }`,
    boxShadow:
      tokens.mode === 'light'
        ? 'inset 0 1px 0 rgba(255, 255, 255, 0.44), 0 4px 14px rgba(0, 102, 214, 0.28)'
        : 'inset 0 1px 0 rgba(255, 255, 255, 0.32), 0 4px 16px rgba(10, 132, 255, 0.36)',
  };
}

export function getReaderActivePillStyle(
  tokens: ReaderGlassTokens,
  reducedGlass = false
): React.CSSProperties {
  if (reducedGlass) {
    return {
      border: '1px solid transparent',
      background: tokens.accentButtonBg,
      color: tokens.accentButtonText,
      boxShadow: 'none',
    };
  }

  return {
    border: tokens.isDark
      ? '1px solid rgba(140, 215, 255, 0.36)'
      : '1px solid rgba(255, 255, 255, 0.36)',
    background: tokens.isDark
      ? 'linear-gradient(180deg, rgba(0, 104, 224, 0.96) 0%, rgba(0, 86, 196, 0.98) 100%)'
      : 'linear-gradient(180deg, rgba(0, 102, 214, 0.96) 0%, rgba(0, 82, 184, 0.98) 100%)',
    color: tokens.accentButtonText,
    boxShadow: tokens.isDark
      ? 'inset 0 1px 0 rgba(255, 255, 255, 0.32), 0 4px 14px rgba(10, 132, 255, 0.34)'
      : 'inset 0 1px 0 rgba(255, 255, 255, 0.42), 0 4px 12px rgba(0, 102, 214, 0.28)',
  };
}

export function getReaderGlassStyle(
  tokens: ReaderGlassTokens,
  tier: 'hud' | 'sheet' | 'card' = 'hud',
  reducedGlass = false
): React.CSSProperties {
  if (reducedGlass) {
    return {
      background: tokens.reducedTransparencyBg,
      backdropFilter: 'none',
      WebkitBackdropFilter: 'none',
      border: `1px solid ${tokens.hairline}`,
      boxShadow:
        tier === 'card'
          ? 'none'
          : tokens.isDark
            ? '0 6px 18px rgba(0, 0, 0, 0.46)'
            : '0 4px 14px rgba(28, 27, 24, 0.10)',
    };
  }

  const background =
    tier === 'sheet'
      ? tokens.sheetBg
      : tier === 'card'
        ? tokens.cardBg
        : tokens.hudBg;
  const blur =
    tier === 'sheet'
      ? GLASS_BLUR.strong
      : tier === 'card'
        ? GLASS_BLUR.subtle
        : GLASS_BLUR.regular;
  const boxShadow =
    tier === 'card'
      ? `${tokens.insetHighlight}, 0 0 0 0.5px ${tokens.outerRim}`
      : `${tokens.insetHighlight}, ${tokens.shadow}, 0 0 0 0.5px ${tokens.outerRim}`;

  return {
    background,
    backdropFilter: blur,
    WebkitBackdropFilter: blur,
    border: `1px solid ${tokens.border}`,
    boxShadow,
  };
}
