import React, { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useAppearanceTheme, useEffectiveReducedGlass } from '../store/useLiseuseStore';
import { GLASS_RADII, getGlassSurfaceStyle } from '../tokens/liquidGlassTokens';
import { useIPhoneOverlayPortal } from './IPhoneFrame';
import { useModalAccessibility } from './useModalAccessibility';

export interface IOSAlertAction {
  label: string;
  role?: 'default' | 'cancel' | 'destructive';
  onPress: () => void;
}

export interface IOSAlertDialogProps {
  isOpen: boolean;
  variant?: 'alert' | 'actionSheet';
  title: string;
  message?: string;
  actions: readonly IOSAlertAction[];
  onDismiss: () => void;
  inputConfig?: {
    initialValue: string;
    placeholder?: string;
    submitLabel: string;
    onSubmit: (value: string) => void;
  };
}

/**
 * Authentic iOS Liquid Glass alert modal & confirmation action sheet
 * (matching SwiftUI `.alert` and `.confirmationDialog`).
 */
export function IOSAlertDialog({
  isOpen,
  variant = 'alert',
  title,
  message,
  actions,
  onDismiss,
  inputConfig,
}: IOSAlertDialogProps): React.ReactElement | React.ReactPortal | null {
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();
  const portalTarget = useIPhoneOverlayPortal();
  const [inputValue, setInputValue] = useState(inputConfig?.initialValue ?? '');
  const dialogRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    if (isOpen && inputConfig) {
      setInputValue(inputConfig.initialValue);
    }
  }, [isOpen, inputConfig]);

  useModalAccessibility({ isOpen, onClose: onDismiss, containerRef: dialogRef });

  if (!isOpen) return null;

  const elevatedGlass = getGlassSurfaceStyle(theme, 'elevated', reducedGlass);

  if (variant === 'actionSheet') {
    const cancelAction = actions.find((a) => a.role === 'cancel');
    const mainActions = actions.filter((a) => a.role !== 'cancel');

    const overlay = (
      <div
        ref={dialogRef}
        tabIndex={-1}
        role="alertdialog"
        aria-modal="true"
        aria-label={title}
        style={{
          position: 'absolute',
          inset: 0,
          zIndex: 75,
          display: 'flex',
          flexDirection: 'column',
          justifyContent: 'flex-end',
          padding: '12px 10px 26px',
        }}
      >
        <div
          aria-hidden="true"
          onClick={onDismiss}
          style={{
            position: 'absolute',
            inset: 0,
            backgroundColor: theme.scrimBg,
            animation: 'iosFadeIn 160ms ease',
          }}
        />

        <div
          style={{
            position: 'relative',
            zIndex: 1,
            display: 'flex',
            flexDirection: 'column',
            gap: 8,
            animation: 'iosSheetRise 220ms cubic-bezier(0.22, 1, 0.36, 1)',
          }}
        >
          <div
            className="lg-glass-elevated"
            style={{
              borderRadius: GLASS_RADII.actionSheet,
              ...elevatedGlass,
              overflow: 'hidden',
            }}
          >
            <div
              style={{
                padding: '14px 16px',
                textAlign: 'center',
                borderBottom: `1px solid ${theme.hairline}`,
              }}
            >
              <div
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: theme.textPrimary,
                }}
              >
                {title}
              </div>
              {message && (
                <div
                  style={{
                    marginTop: 5,
                    fontSize: 12.5,
                    lineHeight: 1.4,
                    color: theme.textSecondary,
                  }}
                >
                  {message}
                </div>
              )}
            </div>

            {mainActions.map((action, idx) => (
              <button
                key={`${action.label}-${idx}`}
                type="button"
                className="lg-pressable"
                onClick={action.onPress}
                style={{
                  width: '100%',
                  minHeight: 50,
                  padding: '12px 16px',
                  borderTop: idx > 0 ? `1px solid ${theme.hairline}` : 'none',
                  borderRight: 'none',
                  borderBottom: 'none',
                  borderLeft: 'none',
                  background: 'transparent',
                  fontSize: 17,
                  fontWeight: action.role === 'destructive' ? 500 : 400,
                  color:
                    action.role === 'destructive'
                      ? theme.destructive
                      : theme.accentText,
                  cursor: 'pointer',
                }}
              >
                {action.label}
              </button>
            ))}
          </div>

          {cancelAction && (
            <button
              type="button"
              className="lg-glass-elevated lg-pressable"
              onClick={cancelAction.onPress}
              style={{
                width: '100%',
                minHeight: 50,
                borderRadius: GLASS_RADII.actionSheet,
                ...elevatedGlass,
                fontSize: 17,
                fontWeight: 600,
                color: theme.accentText,
                cursor: 'pointer',
              }}
            >
              {cancelAction.label}
            </button>
          )}
        </div>
      </div>
    );

    return portalTarget ? createPortal(overlay, portalTarget) : overlay;
  }

  // Standard centered iOS Liquid Glass Alert
  const overlay = (
    <div
      ref={dialogRef}
      tabIndex={-1}
      role="alertdialog"
      aria-modal="true"
      aria-label={title}
      style={{
        position: 'absolute',
        inset: 0,
        zIndex: 75,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 24,
      }}
    >
      <div
        aria-hidden="true"
        onClick={onDismiss}
        style={{
          position: 'absolute',
          inset: 0,
          backgroundColor: theme.scrimBg,
          animation: 'iosFadeIn 150ms ease',
        }}
      />

      <div
        className="lg-glass-elevated"
        style={{
          position: 'relative',
          zIndex: 1,
          width: '100%',
          maxWidth: 284,
          borderRadius: GLASS_RADII.alert,
          ...elevatedGlass,
          overflow: 'hidden',
          animation: 'iosAlertPop 180ms cubic-bezier(0.22, 1, 0.36, 1)',
        }}
      >
        <div style={{ padding: '18px 16px 16px', textAlign: 'center' }}>
          <h3
            style={{
              margin: 0,
              fontSize: 16.5,
              fontWeight: 600,
              color: theme.textPrimary,
              lineHeight: 1.28,
            }}
          >
            {title}
          </h3>
          {message && (
            <p
              style={{
                margin: '6px 0 0',
                fontSize: 13,
                lineHeight: 1.4,
                color: theme.textSecondary,
              }}
            >
              {message}
            </p>
          )}
          {inputConfig && (
            <input
              type="text"
              value={inputValue}
              onChange={(e) => setInputValue(e.target.value)}
              placeholder={inputConfig.placeholder}
              autoFocus
              onKeyDown={(e) => {
                if (e.key === 'Enter' && inputValue.trim()) {
                  inputConfig.onSubmit(inputValue.trim());
                }
              }}
              style={{
                marginTop: 12,
                width: '100%',
                padding: '8px 10px',
                borderRadius: GLASS_RADII.input,
                border: `1px solid ${theme.hairline}`,
                backgroundColor: theme.glassSubtleBg,
                color: theme.textPrimary,
                fontSize: 14,
                fontFamily: 'var(--font-ios-sans)',
              }}
            />
          )}
        </div>

        {inputConfig ? (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: '1fr 1fr',
              borderTop: `1px solid ${theme.hairline}`,
            }}
          >
            <button
              type="button"
              onClick={onDismiss}
              style={{
                minHeight: 44,
                borderTop: 'none',
                borderRight: `1px solid ${theme.hairline}`,
                borderBottom: 'none',
                borderLeft: 'none',
                background: 'transparent',
                fontSize: 16,
                fontWeight: 400,
                color: theme.accentText,
                cursor: 'pointer',
              }}
            >
              Annuler
            </button>
            <button
              type="button"
              disabled={!inputValue.trim()}
              onClick={() => inputConfig.onSubmit(inputValue.trim())}
              style={{
                minHeight: 44,
                border: 'none',
                background: 'transparent',
                fontSize: 16,
                fontWeight: 600,
                color: inputValue.trim() ? theme.accentText : theme.textSecondary,
                opacity: inputValue.trim() ? 1 : 0.45,
                cursor: inputValue.trim() ? 'pointer' : 'default',
              }}
            >
              {inputConfig.submitLabel}
            </button>
          </div>
        ) : (
          <div
            style={{
              display: 'flex',
              flexDirection: actions.length === 2 ? 'row' : 'column',
              borderTop: `1px solid ${theme.hairline}`,
            }}
          >
            {actions.map((action, idx) => (
              <button
                key={`${action.label}-${idx}`}
                type="button"
                onClick={action.onPress}
                style={{
                  flex: 1,
                  minHeight: 44,
                  padding: '10px 12px',
                  borderTop:
                    actions.length !== 2 && idx > 0
                      ? `1px solid ${theme.hairline}`
                      : 'none',
                  borderRight: 'none',
                  borderBottom: 'none',
                  borderLeft:
                    actions.length === 2 && idx > 0
                      ? `1px solid ${theme.hairline}`
                      : 'none',
                  background: 'transparent',
                  fontSize: 15.5,
                  fontWeight: action.role === 'cancel' ? 600 : 500,
                  color:
                    action.role === 'destructive'
                      ? theme.destructive
                      : theme.accentText,
                  cursor: 'pointer',
                }}
              >
                  {action.label}
                </button>
              ))}
            </div>
          )}
        </div>
      </div>
    );

    return portalTarget ? createPortal(overlay, portalTarget) : overlay;
  }
