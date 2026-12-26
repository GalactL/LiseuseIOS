import React from 'react';
import type { DeviceOrientation } from '../ios/IPhoneFrame';
import { SFSymbol } from '../ios/SFSymbol';
import {
  EDITORIAL_PALETTE,
  IPHONE_DEVICE_ORDER,
  IPHONE_DEVICES,
  type IPhoneDeviceId,
} from '../tokens/editorialTokens';

export interface SimulatorToolbarProps {
  deviceId: IPhoneDeviceId;
  onSelectDevice: (id: IPhoneDeviceId) => void;
  orientation: DeviceOrientation;
  onSelectOrientation: (orientation: DeviceOrientation) => void;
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
  isEmptyMode,
  onToggleEmptyMode,
  onTriggerImport,
  onResetDemo,
  isImporting,
}: SimulatorToolbarProps): React.ReactElement {
  return (
    <header
      aria-label="Barre de contrôle du simulateur iPhone"
      style={{
        width: '100%',
        padding: '10px 16px',
        backgroundColor: 'rgba(250, 248, 244, 0.92)',
        backdropFilter: 'blur(14px)',
        WebkitBackdropFilter: 'blur(14px)',
        borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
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
      <div
        role="group"
        aria-label="Modèle d'iPhone"
        style={segmentedGroupStyle}
      >
        {IPHONE_DEVICE_ORDER.map((id) => {
          const spec = IPHONE_DEVICES[id];
          const active = deviceId === id;
          return (
            <button
              key={id}
              type="button"
              aria-pressed={active}
              onClick={() => onSelectDevice(id)}
              style={segmentedBtnStyle(active)}
            >
              {spec.name}
            </button>
          );
        })}
      </div>

      {/* Orientation Toggle */}
      <div
        role="group"
        aria-label="Orientation"
        style={segmentedGroupStyle}
      >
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
              aria-pressed={active}
              onClick={() => onSelectOrientation(opt.id)}
              style={segmentedBtnStyle(active)}
            >
              {opt.label}
            </button>
          );
        })}
      </div>

      {/* Library State Toggle */}
      <div
        role="group"
        aria-label="État de la bibliothèque"
        style={segmentedGroupStyle}
      >
        <button
          type="button"
          aria-pressed={!isEmptyMode}
          onClick={() => {
            if (isEmptyMode) onToggleEmptyMode();
          }}
          style={segmentedBtnStyle(!isEmptyMode)}
        >
          Bibliothèque remplie
        </button>
        <button
          type="button"
          aria-pressed={isEmptyMode}
          onClick={() => {
            if (!isEmptyMode) onToggleEmptyMode();
          }}
          style={segmentedBtnStyle(isEmptyMode)}
        >
          Bibliothèque vide
        </button>
      </div>

      {/* Action Buttons */}
      <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
        <button
          type="button"
          disabled={isImporting}
          onClick={onTriggerImport}
          style={{
            padding: '6px 12px',
            borderRadius: 999,
            border: 'none',
            backgroundColor: EDITORIAL_PALETTE.encre,
            color: EDITORIAL_PALETTE.papier,
            fontSize: 12.5,
            fontWeight: 600,
            display: 'inline-flex',
            alignItems: 'center',
            gap: 6,
            cursor: isImporting ? 'wait' : 'pointer',
            opacity: isImporting ? 0.7 : 1,
          }}
        >
          <SFSymbol name="plus" size={13} color={EDITORIAL_PALETTE.papier} strokeWidth={2.3} />
          <span>{isImporting ? 'Import en cours…' : 'Importer EPUB / PDF'}</span>
        </button>

        <button
          type="button"
          onClick={onResetDemo}
          style={{
            padding: '6px 11px',
            borderRadius: 999,
            border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
            backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
            color: EDITORIAL_PALETTE.encre,
            fontSize: 12.5,
            fontWeight: 500,
            display: 'inline-flex',
            alignItems: 'center',
            gap: 5,
            cursor: 'pointer',
          }}
        >
          <SFSymbol name="arrow.clockwise" size={12.5} color={EDITORIAL_PALETTE.pierre} />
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
          borderRadius: 999,
          backgroundColor: EDITORIAL_PALETTE.sepia,
          border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
          fontSize: 11.5,
          fontWeight: 500,
          color: EDITORIAL_PALETTE.pierre,
          whiteSpace: 'nowrap',
        }}
      >
        <SFSymbol name="lock.fill" size={10.5} color={EDITORIAL_PALETTE.pierre} />
        <span>100 % local · hors ligne · aucun fichier envoyé</span>
      </span>
    </header>
  );
}

const segmentedGroupStyle: React.CSSProperties = {
  display: 'inline-flex',
  alignItems: 'center',
  padding: 2.5,
  borderRadius: 10,
  backgroundColor: 'rgba(28, 27, 24, 0.06)',
  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
  gap: 2,
};

function segmentedBtnStyle(active: boolean): React.CSSProperties {
  return {
    padding: '5px 10px',
    borderRadius: 7.5,
    border: 'none',
    backgroundColor: active ? EDITORIAL_PALETTE.surfaceElevee : 'transparent',
    color: active ? EDITORIAL_PALETTE.encre : EDITORIAL_PALETTE.pierre,
    fontSize: 12,
    fontWeight: active ? 600 : 500,
    boxShadow: active ? '0 1px 3px rgba(0, 0, 0, 0.1)' : 'none',
    cursor: 'pointer',
    whiteSpace: 'nowrap',
  };
}
