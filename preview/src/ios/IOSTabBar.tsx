import React from 'react';
import { useAppearanceTheme } from '../store/useLiseuseStore';
import {
  GLASS_RADII,
  getGlassSurfaceStyle,
  getTabBarBottomOffset,
} from '../tokens/liquidGlassTokens';
import { SFSymbol, type SFSymbolName } from './SFSymbol';

export type AppTabId = 'bibliotheque' | 'sources' | 'statistiques' | 'reglages';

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
}

/**
 * Detached floating iOS Liquid Glass bottom tab bar capsule hovering above the Home Indicator.
 */
export function IOSTabBar({
  activeTab,
  onSelectTab,
  safeAreaBottom,
  safeAreaLeft = 0,
  safeAreaRight = 0,
}: IOSTabBarProps): React.ReactElement {
  const theme = useAppearanceTheme();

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
        style={{
          pointerEvents: 'auto',
          width: '100%',
          maxWidth: 460,
          height: 62,
          borderRadius: GLASS_RADII.tabBar,
          padding: 4,
          display: 'grid',
          gridTemplateColumns: 'repeat(4, minmax(0, 1fr))',
          gap: 2,
          ...getGlassSurfaceStyle(theme, 'nav'),
        }}
      >
        {APP_TABS.map((tab) => {
          const isActive = tab.id === activeTab;
          const iconColor = isActive
            ? theme.mode === 'light'
              ? theme.accentFill
              : theme.accentText
            : theme.textSecondary;
          const labelColor = isActive ? theme.accentText : theme.textSecondary;

          return (
            <button
              key={tab.id}
              type="button"
              role="tab"
              aria-selected={isActive}
              aria-label={tab.label}
              className="lg-pressable"
              onClick={() => onSelectTab(tab.id)}
              style={{
                display: 'flex',
                flexDirection: 'column',
                alignItems: 'center',
                justifyContent: 'center',
                gap: 2,
                minHeight: 54,
                borderRadius: 28,
                backgroundColor: isActive ? theme.glassActivePillBg : 'transparent',
                border: isActive
                  ? `1px solid ${theme.glassActivePillBorder}`
                  : '1px solid transparent',
                boxShadow: isActive
                  ? theme.mode === 'light'
                    ? `${theme.insetHighlight}, 0 2px 8px rgba(0, 102, 214, 0.14)`
                    : `${theme.insetHighlight}, 0 2px 10px rgba(10, 132, 255, 0.20)`
                  : 'none',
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
                strokeWidth={isActive ? 2.1 : 1.65}
              />
              <span
                style={{
                  fontSize: 11,
                  fontWeight: isActive ? 600 : 500,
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
