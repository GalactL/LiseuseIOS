import React, { useEffect, useRef, useState } from 'react';
import { useAppearanceTheme, useEffectiveReducedGlass } from '../store/useLiseuseStore';
import {
  GLASS_RADII,
  getGlassSurfaceStyle,
  getTabBarBottomOffset,
} from '../tokens/liquidGlassTokens';
import {
  APP_TAB_ORDER,
  nearestTabIndex,
  scrubProgressFromPointer,
  type AppTabId,
} from '../utils/tabSwipePhysics';
import { SFSymbol, type SFSymbolName } from './SFSymbol';

export type { AppTabId };

interface TabItemSpec {
  id: AppTabId;
  label: string;
  icon: SFSymbolName;
}

const APP_TABS: readonly TabItemSpec[] = [
  { id: 'bibliotheque', label: 'Bibliothèque', icon: 'books.vertical' },
  { id: 'sources', label: 'Sources', icon: 'globe' },
  { id: 'statistiques', label: 'Statistiques', icon: 'chart.bar' },
  { id: 'reglages', label: 'Réglages', icon: 'gearshape' },
];

export interface IOSTabBarProps {
  activeTab: AppTabId;
  onSelectTab: (tab: AppTabId) => void;
  safeAreaBottom: number;
  safeAreaLeft?: number;
  safeAreaRight?: number;
  dragProgress?: number | null;
  isDragging?: boolean;
  onScrubProgress?: (progress: number | null) => void;
}

/**
 * Detached floating iOS Liquid Glass bottom 4-button capsule hovering above the Home Indicator,
 * featuring a continuous specular glass bubble that glides live during screen swipes or
 * finger scrubbing across the bar, and blooms elastically on direct click/tap.
 */
export function IOSTabBar({
  activeTab,
  onSelectTab,
  safeAreaBottom,
  safeAreaLeft = 0,
  safeAreaRight = 0,
  dragProgress = null,
  isDragging = false,
  onScrubProgress,
}: IOSTabBarProps): React.ReactElement {
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();

  const [scrubProgress, setScrubProgress] = useState<number | null>(null);
  const [isScrubbing, setIsScrubbing] = useState(false);
  const [bubbleAnim, setBubbleAnim] = useState<'idle' | 'bloom'>('idle');
  const [bloomKey, setBloomKey] = useState(0);

  const bloomTimerRef = useRef<number | null>(null);
  const suppressClickTimerRef = useRef<number | null>(null);
  const suppressNextClickRef = useRef(false);
  const scrubRef = useRef<{
    pointerId: number;
    startX: number;
    rectLeft: number;
    rectWidth: number;
    active: boolean;
    lastTab: AppTabId;
  } | null>(null);

  useEffect(() => {
    return () => {
      if (bloomTimerRef.current !== null) {
        window.clearTimeout(bloomTimerRef.current);
      }
      if (suppressClickTimerRef.current !== null) {
        window.clearTimeout(suppressClickTimerRef.current);
      }
    };
  }, []);

  const triggerBloom = () => {
    if (bloomTimerRef.current !== null) {
      window.clearTimeout(bloomTimerRef.current);
    }
    setBubbleAnim('bloom');
    setBloomKey((k) => k + 1);
    bloomTimerRef.current = window.setTimeout(() => {
      bloomTimerRef.current = null;
      setBubbleAnim('idle');
    }, 300);
  };

  const handleNavPointerDown = (e: React.PointerEvent<HTMLElement>) => {
    const rect = e.currentTarget.getBoundingClientRect();
    scrubRef.current = {
      pointerId: e.pointerId,
      startX: e.clientX,
      rectLeft: rect.left,
      rectWidth: Math.max(1, rect.width),
      active: false,
      lastTab: activeTab,
    };
  };

  const handleNavPointerMove = (e: React.PointerEvent<HTMLElement>) => {
    const g = scrubRef.current;
    if (!g) return;
    const dx = e.clientX - g.startX;

    if (!g.active) {
      if (Math.abs(dx) <= 6) return;
      g.active = true;
      setIsScrubbing(true);
      setBubbleAnim('idle');
      if (bloomTimerRef.current !== null) {
        window.clearTimeout(bloomTimerRef.current);
        bloomTimerRef.current = null;
      }
      e.currentTarget.setPointerCapture?.(e.pointerId);
    }

    const localX = e.clientX - g.rectLeft;
    const progress = scrubProgressFromPointer(localX, g.rectWidth, APP_TAB_ORDER.length);
    setScrubProgress(progress);
    onScrubProgress?.(progress);

    const targetIdx = nearestTabIndex(progress, APP_TAB_ORDER.length);
    const targetTab = APP_TAB_ORDER[targetIdx];
    if (targetTab !== g.lastTab) {
      g.lastTab = targetTab;
      onSelectTab(targetTab);
    }
  };

  const finishScrub = (e: React.PointerEvent<HTMLElement>, commit: boolean) => {
    const g = scrubRef.current;
    if (!g) return;
    scrubRef.current = null;

    if (g.active) {
      e.currentTarget.releasePointerCapture?.(e.pointerId);
      if (commit) {
        suppressNextClickRef.current = true;
        if (suppressClickTimerRef.current !== null) {
          window.clearTimeout(suppressClickTimerRef.current);
        }
        suppressClickTimerRef.current = window.setTimeout(() => {
          suppressClickTimerRef.current = null;
          suppressNextClickRef.current = false;
        }, 0);
        const localX = e.clientX - g.rectLeft;
        const progress = scrubProgressFromPointer(localX, g.rectWidth, APP_TAB_ORDER.length);
        const targetIdx = nearestTabIndex(progress, APP_TAB_ORDER.length);
        onSelectTab(APP_TAB_ORDER[targetIdx]);
      }
      setIsScrubbing(false);
      setScrubProgress(null);
      onScrubProgress?.(null);
    }
  };

  const handleNavClickCapture = (e: React.MouseEvent<HTMLElement>) => {
    if (suppressNextClickRef.current) {
      suppressNextClickRef.current = false;
      if (suppressClickTimerRef.current !== null) {
        window.clearTimeout(suppressClickTimerRef.current);
        suppressClickTimerRef.current = null;
      }
      e.preventDefault();
      e.stopPropagation();
    }
  };

  const activeIndex = Math.max(0, APP_TAB_ORDER.indexOf(activeTab));
  const isMoving = Boolean(isDragging) || isScrubbing;
  const rawProgress =
    isScrubbing && scrubProgress !== null
      ? scrubProgress
      : dragProgress !== null && dragProgress !== undefined
        ? dragProgress
        : activeIndex;
  const currentProgress = Math.min(Math.max(rawProgress, 0), APP_TABS.length - 1);

  const effectiveBubbleAnim: 'bloom' | 'slide' | 'idle' = isMoving
    ? 'slide'
    : bubbleAnim === 'bloom'
      ? 'bloom'
      : 'idle';

  const visualActiveIndex = nearestTabIndex(currentProgress, APP_TAB_ORDER.length);

  return (
    <div
      data-testid="ios-tabbar-anchor"
      style={{
        position: 'absolute',
        left: 0,
        right: 0,
        bottom: 0,
        zIndex: 30,
        pointerEvents: 'none',
        display: 'flex',
        justifyContent: 'center',
        paddingBottom: getTabBarBottomOffset(safeAreaBottom),
        paddingLeft: 14 + safeAreaLeft,
        paddingRight: 14 + safeAreaRight,
      }}
    >
      <nav
        role="tablist"
        aria-label="Navigation principale"
        className="lg-glass-nav"
        onClickCapture={handleNavClickCapture}
        onPointerDown={handleNavPointerDown}
        onPointerMove={handleNavPointerMove}
        onPointerUp={(e) => finishScrub(e, true)}
        onPointerCancel={(e) => finishScrub(e, false)}
        style={{
          position: 'relative',
          pointerEvents: 'auto',
          width: '100%',
          maxWidth: 460,
          height: 62,
          borderRadius: GLASS_RADII.tabBar,
          padding: 4,
          display: 'grid',
          gridTemplateColumns: 'repeat(4, minmax(0, 1fr))',
          gap: 2,
          touchAction: 'none',
          userSelect: 'none',
          ...getGlassSurfaceStyle(theme, 'nav', reducedGlass),
        }}
      >
        {/* Continuous animated Liquid Glass bubble behind the 4 buttons */}
        <div
          aria-hidden="true"
          style={{
            position: 'absolute',
            top: 4,
            bottom: 4,
            left: 4,
            right: 4,
            borderRadius: 28,
            overflow: 'hidden',
            pointerEvents: 'none',
            zIndex: 0,
          }}
        >
          <div
            data-testid="ios-tabbar-bubble"
            data-bubble-anim={effectiveBubbleAnim}
            data-progress={currentProgress.toFixed(3)}
            className="lg-tab-bubble-slider"
            style={{
              width: '25%',
              height: '100%',
              padding: '0 1px',
              transform: `translate3d(${currentProgress * 100}%, 0, 0)`,
              transition: isMoving
                ? 'none'
                : 'transform 300ms cubic-bezier(0.22, 1.12, 0.36, 1)',
              willChange: 'transform',
            }}
          >
            <div
              key={effectiveBubbleAnim === 'bloom' ? `bloom-${bloomKey}` : 'steady'}
              className={`lg-tab-bubble-lens${
                effectiveBubbleAnim === 'slide'
                  ? ' lg-tab-bubble-slide'
                  : effectiveBubbleAnim === 'bloom'
                    ? ' lg-tab-bubble-bloom'
                    : ''
              }`}
              style={{
                background: reducedGlass
                  ? theme.mode === 'light'
                    ? 'rgba(0, 102, 214, 0.12)'
                    : 'rgba(10, 132, 255, 0.24)'
                  : theme.glassBubbleBg,
                border: reducedGlass
                  ? `1px solid ${theme.reducedTransparencyBorder}`
                  : `1px solid ${theme.glassActivePillBorder}`,
                boxShadow: reducedGlass
                  ? 'none'
                  : effectiveBubbleAnim === 'slide'
                    ? theme.glassBubbleLiftShadow
                    : theme.glassBubbleShadow,
              }}
            />
          </div>
        </div>

        {APP_TABS.map((tab, index) => {
          const isSelected = tab.id === activeTab;
          const isHighlighted = index === visualActiveIndex;
          const iconColor = isHighlighted
            ? theme.mode === 'light'
              ? theme.accentFill
              : theme.accentText
            : theme.textSecondary;
          const labelColor = isHighlighted ? theme.accentText : theme.textSecondary;

          return (
            <button
              key={tab.id}
              type="button"
              role="tab"
              aria-selected={isSelected}
              aria-label={tab.label}
              className="lg-pressable"
              onClick={() => {
                triggerBloom();
                onSelectTab(tab.id);
              }}
              style={{
                position: 'relative',
                zIndex: 1,
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                gap: 2,
                minHeight: 54,
                borderRadius: 28,
                backgroundColor: 'transparent',
                border: '1px solid transparent',
                padding: '4px 2px',
                cursor: 'pointer',
                color: labelColor,
                fontFamily: 'var(--font-ios-sans)',
              }}
            >
              <SFSymbol
                name={tab.icon}
                size={21}
                color={iconColor}
                strokeWidth={isHighlighted ? 2.1 : 1.65}
              />
              <span
                style={{
                  fontSize: 11,
                  fontWeight: isHighlighted ? 600 : 500,
                  lineHeight: 1.15,
                  letterSpacing: '-0.02em',
                  color: labelColor,
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  maxWidth: '100%',
                }}
              >
                {tab.label}
              </span>
            </button>
          );
        })}
      </nav>
    </div>
  );
}
