import React from 'react';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';

export interface IOSToggleProps {
  checked: boolean;
  onChange: (next: boolean) => void;
  ariaLabel: string;
  disabled?: boolean;
  activeColor?: string;
}

/**
 * Authentic iOS 18 UISwitch control (51×31 pt pill with spring knob).
 */
export function IOSToggle({
  checked,
  onChange,
  ariaLabel,
  disabled = false,
  activeColor = EDITORIAL_PALETTE.encre,
}: IOSToggleProps): React.ReactElement {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={ariaLabel}
      disabled={disabled}
      onClick={() => {
        if (!disabled) onChange(!checked);
      }}
      style={{
        position: 'relative',
        width: 51,
        height: 31,
        borderRadius: 999,
        border: 'none',
        padding: 0,
        cursor: disabled ? 'default' : 'pointer',
        backgroundColor: checked ? activeColor : 'rgba(120, 120, 128, 0.28)',
        transition: 'background-color 180ms ease',
        flexShrink: 0,
        opacity: disabled ? 0.5 : 1,
      }}
    >
      <span
        aria-hidden="true"
        style={{
          position: 'absolute',
          top: 2,
          left: checked ? 22 : 2,
          width: 27,
          height: 27,
          borderRadius: '50%',
          backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
          boxShadow: '0 2px 6px rgba(0,0,0,0.22), 0 0.5px 1px rgba(0,0,0,0.1)',
          transition: 'left 200ms cubic-bezier(0.22, 1, 0.36, 1)',
        }}
      />
    </button>
  );
}
