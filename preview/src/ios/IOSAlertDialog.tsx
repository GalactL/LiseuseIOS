import React, { useEffect, useState } from 'react';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';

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
 * Authentic frosted iOS 18 alert modal & confirmation action sheet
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
}: IOSAlertDialogProps): React.ReactElement | null {
  const [inputValue, setInputValue] = useState(inputConfig?.initialValue ?? '');

  useEffect(() => {
    if (isOpen && inputConfig) {
      setInputValue(inputConfig.initialValue);
    }
  }, [isOpen, inputConfig]);

  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onDismiss();
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isOpen, onDismiss]);

  if (!isOpen) return null;

  if (variant === 'actionSheet') {
    const cancelAction = actions.find((a) => a.role === 'cancel');
    const mainActions = actions.filter((a) => a.role !== 'cancel');

    return (
      <div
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
            backgroundColor: 'rgba(0, 0, 0, 0.42)',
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
            style={{
              borderRadius: 14,
              backgroundColor: 'rgba(250, 248, 244, 0.96)',
              backdropFilter: 'blur(24px)',
              WebkitBackdropFilter: 'blur(24px)',
              overflow: 'hidden',
              boxShadow: '0 8px 28px rgba(0, 0, 0, 0.18)',
            }}
          >
            <div
              style={{
                padding: '14px 16px',
                textAlign: 'center',
                borderBottom: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              }}
            >
              <div
                style={{
                  fontSize: 13,
                  fontWeight: 600,
                  color: EDITORIAL_PALETTE.encre,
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
                    color: EDITORIAL_PALETTE.pierre,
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
                onClick={action.onPress}
                style={{
                  width: '100%',
                  minHeight: 50,
                  padding: '12px 16px',
                  border: 'none',
                  borderTop: idx > 0 ? `1px solid ${EDITORIAL_PALETTE.bordure}` : 'none',
                  background: 'transparent',
                  fontSize: 17,
                  fontWeight: action.role === 'destructive' ? 500 : 400,
                  color:
                    action.role === 'destructive'
                      ? EDITORIAL_PALETTE.destructiveRed
                      : EDITORIAL_PALETTE.encre,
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
              onClick={cancelAction.onPress}
              style={{
                width: '100%',
                minHeight: 50,
                borderRadius: 14,
                border: 'none',
                backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                fontSize: 17,
                fontWeight: 600,
                color: EDITORIAL_PALETTE.encre,
                cursor: 'pointer',
                boxShadow: '0 6px 20px rgba(0, 0, 0, 0.14)',
              }}
            >
              {cancelAction.label}
            </button>
          )}
        </div>
      </div>
    );
  }

  // Standard centered frosted iOS Alert
  return (
    <div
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
          backgroundColor: 'rgba(0, 0, 0, 0.38)',
          animation: 'iosFadeIn 150ms ease',
        }}
      />

      <div
        style={{
          position: 'relative',
          zIndex: 1,
          width: '100%',
          maxWidth: 278,
          borderRadius: 14,
          backgroundColor: 'rgba(250, 248, 244, 0.96)',
          backdropFilter: 'blur(24px)',
          WebkitBackdropFilter: 'blur(24px)',
          boxShadow: '0 14px 36px rgba(0, 0, 0, 0.24)',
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
              color: EDITORIAL_PALETTE.encre,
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
                color: EDITORIAL_PALETTE.pierre,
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
                borderRadius: 8,
                border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                color: EDITORIAL_PALETTE.encre,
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
              borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
            }}
          >
            <button
              type="button"
              onClick={onDismiss}
              style={{
                minHeight: 44,
                border: 'none',
                borderRight: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                background: 'transparent',
                fontSize: 16,
                fontWeight: 400,
                color: EDITORIAL_PALETTE.pierre,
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
                color: inputValue.trim()
                  ? EDITORIAL_PALETTE.encre
                  : EDITORIAL_PALETTE.pierre,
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
              borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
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
                  border: 'none',
                  borderTop:
                    actions.length !== 2 && idx > 0
                      ? `1px solid ${EDITORIAL_PALETTE.bordure}`
                      : 'none',
                  borderLeft:
                    actions.length === 2 && idx > 0
                      ? `1px solid ${EDITORIAL_PALETTE.bordure}`
                      : 'none',
                  background: 'transparent',
                  fontSize: 15.5,
                  fontWeight: action.role === 'cancel' ? 600 : 500,
                  color:
                    action.role === 'destructive'
                      ? EDITORIAL_PALETTE.destructiveRed
                      : EDITORIAL_PALETTE.encre,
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
}
