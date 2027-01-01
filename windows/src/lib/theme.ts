import type {
  AppAppearanceMode,
  AppBackgroundColorPreset,
  EyeProtectionSchedule,
  EyeProtectionSettings,
  LocalPreferences,
  ReadingTheme,
} from './types';

export interface CanvasPaletteDefinition {
  id: AppBackgroundColorPreset;
  displayName: string;
  lightHex: string;
  darkHex: string;
  darkSwatchHex: string;
}

export const CANVAS_PALETTES: readonly CanvasPaletteDefinition[] = [
  {
    id: 'ardoise',
    displayName: 'Ardoise',
    lightHex: '#E6ECF4',
    darkHex: '#0E1117',
    darkSwatchHex: '#242D3D',
  },
  {
    id: 'neutre',
    displayName: 'Neutre',
    lightHex: '#F2F2F7',
    darkHex: '#121214',
    darkSwatchHex: '#2C2C32',
  },
  {
    id: 'papier',
    displayName: 'Papier',
    lightHex: '#F3EDE2',
    darkHex: '#1A1713',
    darkSwatchHex: '#3B332A',
  },
  {
    id: 'azur',
    displayName: 'Azur',
    lightHex: '#DCE8F8',
    darkHex: '#0C1524',
    darkSwatchHex: '#1C3254',
  },
  {
    id: 'sauge',
    displayName: 'Sauge',
    lightHex: '#E1EDE5',
    darkHex: '#0E1914',
    darkSwatchHex: '#1E392D',
  },
  {
    id: 'lavande',
    displayName: 'Lavande',
    lightHex: '#EAE4F6',
    darkHex: '#161221',
    darkSwatchHex: '#31264A',
  },
] as const;

export const CANVAS_PALETTE_MAP: Record<AppBackgroundColorPreset, CanvasPaletteDefinition> =
  Object.fromEntries(CANVAS_PALETTES.map((p) => [p.id, p])) as Record<
    AppBackgroundColorPreset,
    CanvasPaletteDefinition
  >;

export interface LiquidGlassModeTokens {
  mode: AppAppearanceMode;
  textPrimary: string;
  textSecondary: string;
  accentFill: string;
  accentButtonBg: string;
  accentButtonText: string;
  accentText: string;
  destructive: string;
  reducedCardBg: string;
  reducedNavBg: string;
  bookmarkGold: string;
  favoriteStar: string;
}

export const LIQUID_GLASS_TOKENS: Record<AppAppearanceMode, LiquidGlassModeTokens> = {
  light: {
    mode: 'light',
    textPrimary: '#1D1D1F',
    textSecondary: '#464A54',
    accentFill: '#007AFF',
    accentButtonBg: '#0066D6',
    accentButtonText: '#FFFFFF',
    accentText: '#00469E',
    destructive: '#9C190C',
    reducedCardBg: '#FFFFFF',
    reducedNavBg: '#FFFFFF',
    bookmarkGold: '#875C0C',
    favoriteStar: '#F5B800',
  },
  dark: {
    mode: 'dark',
    textPrimary: '#F5F5F7',
    textSecondary: '#BFC0C7',
    accentFill: '#0A84FF',
    accentButtonBg: '#006CE6',
    accentButtonText: '#FFFFFF',
    accentText: '#64D2FF',
    destructive: '#FF8C84',
    reducedCardBg: '#222530',
    reducedNavBg: '#1E2028',
    bookmarkGold: '#E5B84B',
    favoriteStar: '#FFD60A',
  },
};

export interface EditorialThemeTokens {
  id: ReadingTheme;
  displayName: string;
  backgroundHex: string;
  foregroundHex: string;
  secondaryTextHex: string;
  isDark: boolean;
}

export const EDITORIAL_THEMES: Record<ReadingTheme, EditorialThemeTokens> = {
  papier: {
    id: 'papier',
    displayName: 'Papier',
    backgroundHex: '#FAF8F4',
    foregroundHex: '#1C1B18',
    secondaryTextHex: '#54504A',
    isDark: false,
  },
  sepia: {
    id: 'sepia',
    displayName: 'Sépia',
    backgroundHex: '#F4ECD8',
    foregroundHex: '#1C1B18',
    secondaryTextHex: '#54504A',
    isDark: false,
  },
  nuit: {
    id: 'nuit',
    displayName: 'Nuit',
    backgroundHex: '#141413',
    foregroundHex: '#EDEAE2',
    secondaryTextHex: '#B8B5AE',
    isDark: true,
  },
};

export interface ReaderGlassPaletteTokens {
  theme: ReadingTheme;
  isDark: boolean;
  hudBg: string;
  reducedHudBg: string;
  hudBorder: string;
  reducedHudBorder: string;
  hudText: string;
  hudMuted: string;
  hudBtnBg: string;
  cardBg: string;
  reducedCardBg: string;
}

/**
 * Mirrors iOS ReaderGlassPalette.papier / .sepia / .nuit so Reader HUD bars,
 * "Revenir" toast, and Conflict Choice Banner always achieve >= 4.5:1 WCAG AA
 * contrast regardless of app Clair/Sombre mode (including Sombre + Sépia and Clair + Nuit).
 */
export const READER_GLASS_PALETTES: Record<ReadingTheme, ReaderGlassPaletteTokens> = {
  papier: {
    theme: 'papier',
    isDark: false,
    hudBg: 'rgba(255, 255, 255, 0.88)',
    reducedHudBg: '#FFFFFF',
    hudBorder: 'rgba(28, 27, 24, 0.14)',
    reducedHudBorder: 'rgba(28, 27, 24, 0.2)',
    hudText: '#1C1B18',
    hudMuted: '#54504A',
    hudBtnBg: 'rgba(28, 27, 24, 0.07)',
    cardBg: 'rgba(255, 255, 255, 0.82)',
    reducedCardBg: '#FAF8F4',
  },
  sepia: {
    theme: 'sepia',
    isDark: false,
    hudBg: 'rgba(250, 243, 227, 0.9)',
    reducedHudBg: '#FAF3E3',
    hudBorder: 'rgba(62, 46, 28, 0.18)',
    reducedHudBorder: 'rgba(62, 46, 28, 0.24)',
    hudText: '#1C1B18',
    hudMuted: '#54504A',
    hudBtnBg: 'rgba(62, 46, 28, 0.08)',
    cardBg: 'rgba(255, 251, 241, 0.88)',
    reducedCardBg: '#FFFBF1',
  },
  nuit: {
    theme: 'nuit',
    isDark: true,
    hudBg: 'rgba(32, 32, 30, 0.88)',
    reducedHudBg: '#222220',
    hudBorder: 'rgba(255, 255, 255, 0.22)',
    reducedHudBorder: 'rgba(255, 255, 255, 0.26)',
    hudText: '#EDEAE2',
    hudMuted: '#B8B5AE',
    hudBtnBg: 'rgba(237, 234, 226, 0.1)',
    cardBg: 'rgba(44, 44, 42, 0.88)',
    reducedCardBg: '#2C2C2A',
  },
};

export function getReaderShellStyle(
  theme: ReadingTheme,
  reducedGlass: boolean
): Record<string, string> {
  const editorial = EDITORIAL_THEMES[theme];
  const glass = READER_GLASS_PALETTES[theme];
  return {
    backgroundColor: editorial.backgroundHex,
    color: editorial.foregroundHex,
    '--reader-hud-bg': reducedGlass ? glass.reducedHudBg : glass.hudBg,
    '--reader-hud-border': reducedGlass ? glass.reducedHudBorder : glass.hudBorder,
    '--reader-hud-text': glass.hudText,
    '--reader-hud-muted': glass.hudMuted,
    '--reader-hud-btn-bg': glass.hudBtnBg,
    '--reader-card-bg': reducedGlass ? glass.reducedCardBg : glass.cardBg,
  };
}

export function getCanvasColor(
  preset: AppBackgroundColorPreset,
  mode: AppAppearanceMode
): string {
  const def = CANVAS_PALETTE_MAP[preset] ?? CANVAS_PALETTE_MAP.ardoise;
  return mode === 'dark' ? def.darkHex : def.lightHex;
}

export function getSwatchColor(
  preset: AppBackgroundColorPreset,
  mode: AppAppearanceMode
): string {
  const def = CANVAS_PALETTE_MAP[preset] ?? CANVAS_PALETTE_MAP.ardoise;
  return mode === 'dark' ? def.darkSwatchHex : def.lightHex;
}

/**
 * Mirrors iOS AppThemeSyncPolicy.syncedDefaultReaderTheme:
 * Dark mode auto-syncs to 'nuit' while preserving 'sepia';
 * Light mode auto-syncs to 'papier' while preserving 'sepia'.
 */
export function syncDefaultReaderTheme(
  mode: AppAppearanceMode,
  current: ReadingTheme
): ReadingTheme {
  if (current === 'sepia') {
    return 'sepia';
  }
  return mode === 'dark' ? 'nuit' : 'papier';
}

export function syncBookPreferredTheme(
  mode: AppAppearanceMode,
  current: ReadingTheme | null
): ReadingTheme | null {
  if (mode === 'dark') {
    return current === 'sepia' ? 'sepia' : 'nuit';
  }
  if (current === 'nuit') {
    return 'papier';
  }
  return current;
}

// ============================================================================
// Eye Protection (1:1 parity with EyeProtectionController.swift)
// ============================================================================

export const EYE_PROTECTION_MIN_INTENSITY = 0.1;
export const EYE_PROTECTION_MAX_INTENSITY = 1.0;
export const EYE_PROTECTION_DEFAULT_INTENSITY = 0.45;
export const EYE_PROTECTION_MAX_OVERLAY_OPACITY = 0.35;
export const EYE_PROTECTION_DARK_SURFACE_MULTIPLIER = 0.78;
export const EYE_PROTECTION_DEFAULT_START_MINUTES = 21 * 60;
export const EYE_PROTECTION_DEFAULT_END_MINUTES = 7 * 60;

export function clampEyeProtectionIntensity(value: number): number {
  if (!Number.isFinite(value)) {
    return EYE_PROTECTION_DEFAULT_INTENSITY;
  }
  return Math.min(
    Math.max(value, EYE_PROTECTION_MIN_INTENSITY),
    EYE_PROTECTION_MAX_INTENSITY
  );
}

export function clampScheduleMinutes(minutes: number): number {
  if (!Number.isFinite(minutes)) {
    return 0;
  }
  return Math.min(Math.max(Math.round(minutes), 0), 1439);
}

export function formatScheduleTime(minutes: number): string {
  const clamped = clampScheduleMinutes(minutes);
  const hours = Math.floor(clamped / 60);
  const mins = clamped % 60;
  return `${String(hours).padStart(2, '0')}:${String(mins).padStart(2, '0')}`;
}

export function parseScheduleTime(timeStr: string): number {
  const match = /^(\d{1,2}):(\d{2})$/.exec(timeStr.trim());
  if (!match) {
    return 0;
  }
  const h = Math.min(Math.max(Number(match[1]), 0), 23);
  const m = Math.min(Math.max(Number(match[2]), 0), 59);
  return clampScheduleMinutes(h * 60 + m);
}

export function isEyeProtectionScheduleActive(
  schedule: EyeProtectionSchedule,
  now: Date = new Date()
): boolean {
  if (!schedule.isEnabled) {
    return false;
  }
  const start = clampScheduleMinutes(schedule.startMinutes);
  const end = clampScheduleMinutes(schedule.endMinutes);
  const current = clampScheduleMinutes(now.getHours() * 60 + now.getMinutes());

  if (start === end) {
    return false;
  }
  if (start < end) {
    return current >= start && current < end;
  }
  // Overnight window (e.g. 21:00 -> 07:00)
  return current >= start || current < end;
}

export function isEyeProtectionActive(
  settings: EyeProtectionSettings,
  now: Date = new Date()
): boolean {
  return settings.enabled || isEyeProtectionScheduleActive(settings.schedule, now);
}

export function computeEyeProtectionOpacity(
  settings: EyeProtectionSettings,
  isDarkSurface: boolean,
  now: Date = new Date()
): number {
  if (!isEyeProtectionActive(settings, now)) {
    return 0;
  }
  const baseOpacity =
    clampEyeProtectionIntensity(settings.intensity) * EYE_PROTECTION_MAX_OVERLAY_OPACITY;
  return isDarkSurface ? baseOpacity * EYE_PROTECTION_DARK_SURFACE_MULTIPLIER : baseOpacity;
}

export function applyThemeToDocument(
  prefs: LocalPreferences,
  systemReduceTransparency: boolean
): void {
  if (typeof document === 'undefined') {
    return;
  }
  const root = document.documentElement;
  const mode = prefs.appearance.mode;
  const palette = prefs.appearance.palette;
  const reducedGlass = prefs.appearance.reducedGlass || systemReduceTransparency;

  root.dataset.mode = mode;
  root.dataset.palette = palette;
  root.dataset.reducedGlass = reducedGlass ? 'true' : 'false';

  const canvasHex = getCanvasColor(palette, mode);
  root.style.setProperty('--canvas-bg', canvasHex);
}
