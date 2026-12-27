import React from 'react';
import type { DeviceOrientation } from '../ios/IPhoneFrame';
import { SFSymbol } from '../ios/SFSymbol';
import {
  IPHONE_DEVICE_ORDER,
  IPHONE_DEVICES,
  type IPhoneDeviceId,
} from '../tokens/editorialTokens';
import {
  GLASS_BLUR,
  GLASS_RADII,
  LIQUID_GLASS_THEMES,
  type AppearanceMode,
  type LiquidGlassThemeTokens,
} from '../tokens/liquidGlassTokens';

export interface SimulatorToolbarProps {
  deviceId: IPhoneDeviceId;
  onSelectDevice: (id: IPhoneDeviceId) => void;
  orientation: DeviceOrientation;
  onSelectOrientation: (orientation: DeviceOrientation) => void;
  appearanceMode: AppearanceMode;
  onSelectAppearanceMode: (mode: AppearanceMode) => void;
  reducedGlass: boolean;
  onSetReducedGlass: (enabled: boolean) => void;
  isEmptyMode: boolean;
  onToggleEmptyMode: () => void;
  onTriggerImport: () => void;
  onResetDemo: () => void;
  isImporting: boolean;
}

/**
 * Discreet external workspace bar positioned outside the iPhone hardware bezel.
 */
export function SimulatorToolbar({
  deviceId,
  onSelectDevice,
  orientation,
  onSelectOrientation,
  appearanceMode,
  onSelectAppearanceMode,
  reducedGlass,
  onSetReducedGlass,
  isEmptyMode,
  onToggleEmptyMode,
  onTriggerImport,
  onResetDemo,
  isImporting,
}: SimulatorToolbarProps): React.ReactElement {
  const theme = LIQUID_GLASS_THEMES[appearanceMode];
  const groupStyle = segmentedGroupStyle(theme);

  return (
    <header
      className="lg-glass"
      aria-label="Barre de contrôle du simulateur iPhone"
      style={{
        width: '100%',
        padding: '10px 16px',
        backgroundColor: reducedGlass ? theme.studioToolbarSolid : theme.studioToolbarBg,
        backdropFilter: reducedGlass ? 'none' : GLASS_BLUR.subtle,
        WebkitBackdropFilter: reducedGlass ? 'none' : GLASS_BLUR.subtle,
        borderBottom: `1px solid ${
          reducedGlass ? theme.reducedTransparencyBorder : theme.hairline
        }`,
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 10,
        zIndex: 100,
        flexShrink: 0,
      }}
    >
      {/* iPhone Model Segmented Selector */}
      <div role="group" aria-label="Modèle d'iPhone" style={groupStyle}>
        {IPHONE_DEVICE_ORDER.map((id) => {
          const spec = IPHONE_DEVICES[id];
          const active = deviceId === id;
          return (
            <button
              key={id}
              type="button"
              className="lg-pressable"
              aria-pressed={active}
              onClick={() => onSelectDevice(id)}
              style={segmentedBtnStyle(theme, active)}
            >
              {spec.name}
            </button>
          );
        })}
      </div>

      {/* Orientation Toggle */}
      <div role="group" aria-label="Orientation" style={groupStyle}>
        {(
          [
            { id: 'portrait', label: 'Portrait' },
            { id: 'landscape', label: 'Paysage' },
          ] as const
        ).map((opt) => {
          const active = orientation === opt.id;
          return (
            <button
              key={opt.id}
              type="button"
              className="lg-pressable"
              aria-pressed={active}
              onClick={() => onSelectOrientation(opt.id)}
              style={segmentedBtnStyle(theme, active)}
            >
              {opt.label}
            </button>
          );
        })}
      </div>

      {/* Appearance Mode Toggle */}
      <div role="group" aria-label="Apparence" style={groupStyle}>
        {(
          [
            { id: 'light', label: 'Clair', icon: 'sun.max' },
            { id: 'dark', label: 'Sombre', icon: 'moon' },
          ] as const
        ).map((opt) => {
          const active = appearanceMode === opt.id;
          return (
            <button
              key={opt.id}
              type="button"
              className="lg-pressable"
              aria-pressed={active}
              onClick={() => onSelectAppearanceMode(opt.id)}
              style={{
                ...segmentedBtnStyle(theme, active),
                display: 'inline-flex',
                alignItems: 'center',
                gap: 5,
              }}
            >
              <SFSymbol
                name={opt.icon}
                size={13}
                color={active ? theme.textPrimary : theme.textSecondary}
                strokeWidth={active ? 2 : 1.75}
              />
              <span>{opt.label}</span>
            </button>
          );
        })}
      </div>

      {/* Quick Reduced Glass ("peu glass") Toggle Pill */}
      <button
        type="button"
        data-testid="toolbar-reduced-glass-toggle"
        className={reducedGlass ? 'lg-pressable' : 'lg-glass lg-pressable'}
        aria-pressed={reducedGlass}
        aria-label="Effet verre réduit"
        onClick={() => onSetReducedGlass(!reducedGlass)}
        style={{
          padding: '6px 12px',
          borderRadius: GLASS_RADII.pill,
          border: `1px solid ${
            reducedGlass ? theme.reducedTransparencyBorder : theme.glassBorder
          }`,
          backgroundColor: reducedGlass ? theme.reducedTransparencyCardBg : theme.glassBg,
          boxShadow: reducedGlass
            ? 'none'
            : theme.mode === 'light'
              ? `${theme.insetHighlight}, 0 1px 4px rgba(15, 23, 42, 0.06)`
              : `${theme.insetHighlight}, 0 2px 8px rgba(0, 0, 0, 0.30)`,
          color: reducedGlass ? theme.accentText : theme.textPrimary,
          fontSize: 12,
          fontWeight: 600,
          display: 'inline-flex',
          alignItems: 'center',
          gap: 5,
          cursor: 'pointer',
          whiteSpace: 'nowrap',
        }}
      >
        <span>{reducedGlass ? 'Verre : Réduit' : 'Verre : Complet'}</span>
      </button>

      {/* Library State Toggle */}
      <div role="group" aria-label="État de la bibliothèque" style={groupStyle}>
        <button
          type="button"
          className="lg-pressable"
          aria-pressed={!isEmptyMode}
          onClick={() => {
            if (isEmptyMode) onToggleEmptyMode();
          }}
          style={segmentedBtnStyle(theme, !isEmptyMode)}
        >
          Bibliothèque remplie
        </button>
        <button
          type="button"
          className="lg-pressable"
          aria-pressed={isEmptyMode}
          onClick={() => {
            if (!isEmptyMode) onToggleEmptyMode();
          }}
          style={segmentedBtnStyle(theme, isEmptyMode)}
        >
          Bibliothèque vide
        </button>
      </div>

      {/* Action Buttons */}
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <button
          type="button"
          className="lg-pressable"
          disabled={isImporting}
          onClick={onTriggerImport}
          style={{
            padding: '6px 13px',
            borderRadius: GLASS_RADII.pill,
            border: 'none',
            backgroundColor: theme.accentButtonBg,
            color: theme.accentButtonText,
            fontSize: 12.5,
            fontWeight: 600,
            boxShadow:
              theme.mode === 'light'
                ? '0 2px 8px rgba(0, 102, 214, 0.22)'
                : '0 2px 10px rgba(0, 108, 230, 0.34)',
            display: 'inline-flex',
            alignItems: 'center',
            gap: 6,
            cursor: isImporting ? 'wait' : 'pointer',
            opacity: isImporting ? 0.7 : 1,
          }}
        >
          <SFSymbol
            name="plus"
            size={13}
            color={theme.accentButtonText}
            strokeWidth={2.3}
          />
          <span>{isImporting ? 'Import en cours…' : 'Importer EPUB / PDF'}</span>
        </button>

        <button
          type="button"
          data-testid="toolbar-reset-demo"
          className="lg-glass lg-pressable"
          onClick={onResetDemo}
          style={{
            padding: '6px 12px',
            borderRadius: GLASS_RADII.pill,
            border: `1px solid ${
              reducedGlass ? theme.reducedTransparencyBorder : theme.glassBorder
            }`,
            backgroundColor: reducedGlass ? theme.reducedTransparencyCardBg : theme.glassBg,
            boxShadow: reducedGlass
              ? 'none'
              : theme.mode === 'light'
                ? `${theme.insetHighlight}, 0 1px 3px rgba(15, 23, 42, 0.06)`
                : `${theme.insetHighlight}, 0 2px 6px rgba(0, 0, 0, 0.28)`,
            color: theme.textPrimary,
            fontSize: 12.5,
            fontWeight: 500,
            display: 'inline-flex',
            alignItems: 'center',
            gap: 5,
            cursor: 'pointer',
          }}
        >
          <SFSymbol name="arrow.clockwise" size={12.5} color={theme.textSecondary} />
          <span>Réinitialiser la démo</span>
        </button>
      </div>

      {/* Subtle Local-Only Privacy Badge */}
      <span
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: 5,
          padding: '4px 10px',
          borderRadius: GLASS_RADII.pill,
          backgroundColor: theme.glassSubtleBg,
          border: `1px solid ${theme.glassOuterRim}`,
          fontSize: 11.5,
          fontWeight: 500,
          color: theme.textSecondary,
          whiteSpace: 'nowrap',
        }}
      >
        <SFSymbol name="lock.fill" size={11} color={theme.textSecondary} />
        <span>100 % local · hors ligne · aucun fichier envoyé</span>
      </span>
    </header>
  );
}

function segmentedGroupStyle(theme: LiquidGlassThemeTokens): React.CSSProperties {
  return {
    display: 'inline-flex',
    alignItems: 'center',
    padding: 3,
    borderRadius: GLASS_RADII.segmentedTrack,
    backgroundColor: theme.glassSubtleBg,
    border: `1px solid ${theme.glassOuterRim}`,
    gap: 2,
  };
}

function segmentedBtnStyle(
  theme: LiquidGlassThemeTokens,
  active: boolean
): React.CSSProperties {
  return {
    padding: '5px 10px',
    borderRadius: 9,
    border: 'none',
    backgroundColor: active ? theme.segmentedActiveBg : 'transparent',
    color: active ? theme.textPrimary : theme.textSecondary,
    fontSize: 12,
    fontWeight: active ? 600 : 500,
    boxShadow: active
      ? theme.mode === 'light'
        ? '0 1px 4px rgba(15, 23, 42, 0.10), 0 0.5px 1px rgba(15, 23, 42, 0.06)'
        : '0 1px 4px rgba(0, 0, 0, 0.36), inset 0 1px 0 rgba(255, 255, 255, 0.14)'
      : 'none',
    cursor: 'pointer',
    whiteSpace: 'nowrap',
  };
}
