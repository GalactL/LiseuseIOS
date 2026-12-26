import React from 'react';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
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
 * Translucent frosted iOS 18 bottom tab bar matching Liseuse's 4 tabs.
 */
export function IOSTabBar({
  activeTab,
  onSelectTab,
  safeAreaBottom,
  safeAreaLeft = 0,
  safeAreaRight = 0,
}: IOSTabBarProps): React.ReactElement {
  return (
    <nav
      role="tablist"
      aria-label="Navigation principale"
      style={{
        position: 'relative',
        zIndex: 30,
        display: 'grid',
        gridTemplateColumns: 'repeat(4, minmax(0, 1fr))',
        paddingTop: 6,
        paddingBottom: Math.max(8, safeAreaBottom > 0 ? safeAreaBottom - 10 : 8),
        paddingLeft: 4 + safeAreaLeft,
        paddingRight: 4 + safeAreaRight,
        backgroundColor: 'rgba(250, 248, 244, 0.90)',
        backdropFilter: 'blur(20px)',
        WebkitBackdropFilter: 'blur(20px)',
        borderTop: `1px solid ${EDITORIAL_PALETTE.bordure}`,
        flexShrink: 0,
      }}
    >
      {APP_TABS.map((tab) => {
        const isActive = tab.id === activeTab;
        const color = isActive ? EDITORIAL_PALETTE.encre : EDITORIAL_PALETTE.pierre;
        return (
          <button
            key={tab.id}
            type="button"
            role="tab"
            aria-selected={isActive}
            aria-label={tab.label}
            onClick={() => onSelectTab(tab.id)}
            style={{
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              justifyContent: 'center',
              gap: 3,
              minHeight: 44,
              background: 'none',
              border: 'none',
              padding: '2px 4px',
              cursor: 'pointer',
              color,
              fontFamily: 'var(--font-ios-sans)',
            }}
          >
            <SFSymbol
              name={tab.icon}
              size={22}
              color={color}
              strokeWidth={isActive ? 2 : 1.65}
            />
            <span
              style={{
                fontSize: 10,
                fontWeight: isActive ? 600 : 500,
                lineHeight: 1.15,
                letterSpacing: '-0.01em',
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
  );
}
