import React, { useContext, useEffect, useState } from 'react';
import type { IPhoneDeviceSpec } from '../tokens/editorialTokens';
import { LIQUID_GLASS_THEMES } from '../tokens/liquidGlassTokens';

export const IPhoneOverlayPortalContext = React.createContext<HTMLElement | null>(null);

export function useIPhoneOverlayPortal(): HTMLElement | null {
  return useContext(IPhoneOverlayPortalContext);
}

export type DeviceOrientation = 'portrait' | 'landscape';

export interface IPhoneFrameProps {
  device: IPhoneDeviceSpec;
  orientation: DeviceOrientation;
  statusBarStyle: 'dark-content' | 'light-content';
  hideStatusBar?: boolean;
  brightness?: number;
  applyBrightnessOverlay?: boolean;
  screenBackground?: string;
  children: React.ReactNode;
}

export interface SafeAreaInsets {
  top: number;
  bottom: number;
  left: number;
  right: number;
}

export function computeSafeAreas(
  device: IPhoneDeviceSpec,
  orientation: DeviceOrientation
): SafeAreaInsets {
  if (orientation === 'portrait') {
    return {
      top: device.safeAreaTop,
      bottom: device.safeAreaBottom,
      left: 0,
      right: 0,
    };
  }
  if (!device.hasDynamicIsland) {
    return { top: 0, bottom: 0, left: 0, right: 0 };
  }
  return {
    top: 0,
    bottom: 21,
    left: 52,
    right: 52,
  };
}

/**
 * Realistic iOS 18 iPhone hardware bezel with Dynamic Island / SE frame,
 * adaptive status bar, Home Indicator, global brightness veil, and smooth viewport auto-scaling.
 */
export function IPhoneFrame({
  device,
  orientation,
  statusBarStyle,
  hideStatusBar = false,
  brightness = 1,
  applyBrightnessOverlay = false,
  screenBackground = LIQUID_GLASS_THEMES.light.canvasBg,
  children,
}: IPhoneFrameProps): React.ReactElement {
  const isPortrait = orientation === 'portrait';
  const screenWidth = isPortrait ? device.width : device.height;
  const screenHeight = isPortrait ? device.height : device.width;

  const bezelPadX = device.hasDynamicIsland ? 14 : isPortrait ? 18 : 74;
  const bezelPadY = device.hasDynamicIsland ? 14 : isPortrait ? 74 : 18;

  const outerWidth = screenWidth + bezelPadX * 2;
  const outerHeight = screenHeight + bezelPadY * 2;
  const outerRadius = device.hasDynamicIsland ? 66 : 44;

  const [scale, setScale] = useState(1);
  const [contentContainer, setContentContainer] = useState<HTMLDivElement | null>(null);

  useEffect(() => {
    const computeScale = () => {
      if (typeof window === 'undefined') return;
      const availW = Math.max(320, window.innerWidth - 40);
      const availH = Math.max(360, window.innerHeight - 108);
      const next = Math.min(1, availW / outerWidth, availH / outerHeight);
      setScale(Math.max(0.45, Math.round(next * 1000) / 1000));
    };

    computeScale();
    window.addEventListener('resize', computeScale);
    return () => window.removeEventListener('resize', computeScale);
  }, [outerWidth, outerHeight]);

  const statusInk =
    statusBarStyle === 'light-content'
      ? LIQUID_GLASS_THEMES.dark.statusInk
      : LIQUID_GLASS_THEMES.light.statusInk;

  const homeIndicatorColor =
    statusBarStyle === 'light-content'
      ? LIQUID_GLASS_THEMES.dark.homeIndicator
      : LIQUID_GLASS_THEMES.light.homeIndicator;

  const dimmingOpacity = applyBrightnessOverlay
    ? Math.max(0, Math.min(0.75, (1 - brightness) * 0.75))
    : 0;

  return (
    <div
      data-testid="iphone-stage-wrapper"
      style={{
        width: Math.round(outerWidth * scale),
        height: Math.round(outerHeight * scale),
        position: 'relative',
        flexShrink: 0,
        transition: 'width 240ms ease, height 240ms ease',
      }}
    >
      <div
        data-testid="iphone-hardware-bezel"
        data-device={device.id}
        data-orientation={orientation}
        style={{
          width: outerWidth,
          height: outerHeight,
          transform: `scale(${scale})`,
          transformOrigin: 'top left',
          position: 'relative',
          borderRadius: outerRadius,
          padding: `${bezelPadY}px ${bezelPadX}px`,
          background:
            'linear-gradient(145deg, #3c3a37 0%, #1c1b1a 22%, #131312 50%, #2a2927 84%, #44413c 100%)',
          boxShadow:
            '0 28px 65px rgba(15, 14, 12, 0.34), 0 8px 22px rgba(15, 14, 12, 0.22), inset 0 0 0 1.5px rgba(255, 255, 255, 0.16), inset 0 0 0 4px #0e0e0e',
          transition: 'transform 240ms ease, border-radius 240ms ease',
          userSelect: 'none',
        }}
      >
        {/* Subtle metallic side buttons */}
        {isPortrait ? (
          <>
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                left: -3,
                top: device.hasDynamicIsland ? 148 : 118,
                width: 3,
                height: 30,
                borderRadius: '2px 0 0 2px',
                background: 'linear-gradient(180deg, #56534e, #252422)',
              }}
            />
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                left: -3,
                top: device.hasDynamicIsland ? 202 : 168,
                width: 3,
                height: 54,
                borderRadius: '2px 0 0 2px',
                background: 'linear-gradient(180deg, #56534e, #252422)',
              }}
            />
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                left: -3,
                top: device.hasDynamicIsland ? 270 : 234,
                width: 3,
                height: 54,
                borderRadius: '2px 0 0 2px',
                background: 'linear-gradient(180deg, #56534e, #252422)',
              }}
            />
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                right: -3,
                top: device.hasDynamicIsland ? 216 : 182,
                width: 3,
                height: 82,
                borderRadius: '0 2px 2px 0',
                background: 'linear-gradient(180deg, #56534e, #252422)',
              }}
            />
          </>
        ) : (
          <>
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                top: -3,
                left: 202,
                height: 3,
                width: 54,
                borderRadius: '2px 2px 0 0',
                background: 'linear-gradient(90deg, #56534e, #252422)',
              }}
            />
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                bottom: -3,
                left: 216,
                height: 3,
                width: 82,
                borderRadius: '0 0 2px 2px',
                background: 'linear-gradient(90deg, #56534e, #252422)',
              }}
            />
          </>
        )}

        {/* iPhone SE top speaker + front camera & classic Touch ID ring */}
        {!device.hasDynamicIsland && isPortrait && (
          <>
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                top: 34,
                left: '50%',
                transform: 'translateX(-50%)',
                display: 'flex',
                alignItems: 'center',
                gap: 12,
              }}
            >
              <span
                style={{
                  width: 9,
                  height: 9,
                  borderRadius: '50%',
                  background: 'radial-gradient(circle at 35% 35%, #2e3e58, #0b0c0e)',
                  border: '1px solid rgba(255,255,255,0.1)',
                }}
              />
              <span
                style={{
                  width: 54,
                  height: 5,
                  borderRadius: 999,
                  backgroundColor: '#242321',
                  boxShadow: 'inset 0 1px 1px rgba(0,0,0,0.8)',
                }}
              />
            </div>
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                bottom: 13,
                left: '50%',
                transform: 'translateX(-50%)',
                width: 48,
                height: 48,
                borderRadius: '50%',
                border: '2px solid rgba(255,255,255,0.18)',
                background: 'linear-gradient(145deg, #1b1a19, #0e0e0d)',
              }}
            />
          </>
        )}

        {!device.hasDynamicIsland && !isPortrait && (
          <div
            aria-hidden="true"
            style={{
              position: 'absolute',
              right: 13,
              top: '50%',
              transform: 'translateY(-50%)',
              width: 48,
              height: 48,
              borderRadius: '50%',
              border: '2px solid rgba(255,255,255,0.18)',
              background: 'linear-gradient(145deg, #1b1a19, #0e0e0d)',
            }}
          />
        )}

        {/* Screen Viewport Mask */}
        <div
          data-testid="iphone-screen"
          style={{
            width: screenWidth,
            height: screenHeight,
            borderRadius: device.cornerRadius,
            overflow: 'hidden',
            position: 'relative',
            backgroundColor: screenBackground,
            boxShadow: 'inset 0 0 0 0.5px rgba(0,0,0,0.2)',
            display: 'flex',
            flexDirection: 'column',
            isolation: 'isolate',
          }}
        >
          {/* App Content Layer */}
          <div
            ref={setContentContainer}
            style={{
              position: 'relative',
              width: '100%',
              height: '100%',
              display: 'flex',
              flexDirection: 'column',
              overflow: 'hidden',
            }}
          >
            <IPhoneOverlayPortalContext.Provider value={contentContainer}>
              {children}
            </IPhoneOverlayPortalContext.Provider>
          </div>

          {/* Authentic iOS 18 Status Bar */}
          {!hideStatusBar && isPortrait && (
            <div
              aria-hidden="true"
              data-testid="ios-status-bar"
              style={{
                position: 'absolute',
                top: 0,
                left: 0,
                right: 0,
                height: device.hasDynamicIsland ? 52 : 20,
                padding: device.hasDynamicIsland ? '14px 26px 0 30px' : '2px 12px 0 12px',
                display: 'flex',
                alignItems: device.hasDynamicIsland ? 'center' : 'center',
                justifyContent: 'space-between',
                pointerEvents: 'none',
                zIndex: 60,
                color: statusInk,
                fontSize: device.hasDynamicIsland ? 15 : 12,
                fontWeight: 600,
                letterSpacing: '-0.02em',
                transition: 'color 180ms ease',
              }}
            >
              <span>9:41</span>
              <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
                {/* Cellular Signal Bars */}
                <svg width="17" height="11" viewBox="0 0 17 11" fill={statusInk}>
                  <rect x="0.5" y="7" width="3" height="3.5" rx="0.8" />
                  <rect x="4.8" y="5" width="3" height="5.5" rx="0.8" />
                  <rect x="9.1" y="2.8" width="3" height="7.7" rx="0.8" />
                  <rect x="13.4" y="0.5" width="3" height="10" rx="0.8" />
                </svg>
                {/* Wi-Fi */}
                <svg width="15" height="11" viewBox="0 0 16 12" fill="none" stroke={statusInk} strokeWidth="1.6" strokeLinecap="round">
                  <path d="M1.5 4.2C5.2 1 10.8 1 14.5 4.2" />
                  <path d="M4.2 7C6.4 5 9.6 5 11.8 7" />
                  <circle cx="8" cy="10" r="1.2" fill={statusInk} stroke="none" />
                </svg>
                {/* Battery */}
                <svg width="25" height="12" viewBox="0 0 25 12" fill="none">
                  <rect
                    x="0.7"
                    y="1"
                    width="20.6"
                    height="10"
                    rx="2.6"
                    stroke={statusInk}
                    strokeOpacity="0.45"
                    strokeWidth="1.2"
                  />
                  <rect x="2.4" y="2.6" width="16.2" height="6.8" rx="1.3" fill={statusInk} />
                  <path
                    d="M22.8 4.2v3.6c.8-.3 1.2-1 1.2-1.8s-.4-1.5-1.2-1.8z"
                    fill={statusInk}
                    fillOpacity="0.45"
                  />
                </svg>
              </div>
            </div>
          )}

          {/* Dynamic Island Hardware Pill (Portrait & Landscape) */}
          {device.hasDynamicIsland && isPortrait && (
            <div
              aria-hidden="true"
              data-testid="dynamic-island"
              style={{
                position: 'absolute',
                top: 11,
                left: '50%',
                transform: 'translateX(-50%)',
                width: 122,
                height: 36,
                borderRadius: 999,
                backgroundColor: '#050505',
                zIndex: 70,
                pointerEvents: 'none',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'flex-end',
                paddingRight: 11,
                boxShadow: '0 0 0 0.5px rgba(255,255,255,0.08)',
              }}
            >
              <span
                style={{
                  width: 11,
                  height: 11,
                  borderRadius: '50%',
                  background: 'radial-gradient(circle at 38% 35%, #2a3e61 0%, #0b0d14 68%)',
                  boxShadow: 'inset 0 0 2px rgba(255,255,255,0.22)',
                }}
              />
            </div>
          )}

          {device.hasDynamicIsland && !isPortrait && (
            <div
              aria-hidden="true"
              data-testid="dynamic-island"
              style={{
                position: 'absolute',
                left: 11,
                top: '50%',
                transform: 'translateY(-50%)',
                width: 36,
                height: 122,
                borderRadius: 999,
                backgroundColor: '#050505',
                zIndex: 70,
                pointerEvents: 'none',
                display: 'flex',
                alignItems: 'flex-end',
                justifyContent: 'center',
                paddingBottom: 11,
                boxShadow: '0 0 0 0.5px rgba(255,255,255,0.08)',
              }}
            >
              <span
                style={{
                  width: 11,
                  height: 11,
                  borderRadius: '50%',
                  background: 'radial-gradient(circle at 38% 35%, #2a3e61 0%, #0b0d14 68%)',
                }}
              />
            </div>
          )}

          {/* Global Screen Brightness Overlay (active when reading) */}
          {dimmingOpacity > 0.005 && (
            <div
              aria-hidden="true"
              data-testid="reader-brightness-overlay"
              style={{
                position: 'absolute',
                inset: 0,
                backgroundColor: '#000000',
                opacity: dimmingOpacity,
                pointerEvents: 'none',
                zIndex: 85,
                transition: 'opacity 60ms linear',
              }}
            />
          )}

          {/* Authentic Bottom Home Indicator Pill */}
          {device.hasDynamicIsland && (
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                bottom: 8,
                left: '50%',
                transform: 'translateX(-50%)',
                width: isPortrait ? 134 : 200,
                height: 5,
                borderRadius: 999,
                backgroundColor: homeIndicatorColor,
                pointerEvents: 'none',
                zIndex: 90,
                transition: 'background-color 180ms ease',
              }}
            />
          )}
        </div>
      </div>
    </div>
  );
}
