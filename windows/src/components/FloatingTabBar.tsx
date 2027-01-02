import React, { useRef } from 'react';
import { BarChart3, BookOpen, Globe, Settings } from 'lucide-react';
import type { AppSection } from '../lib/types';

interface FloatingTabBarProps {
  activeSection: AppSection;
  onSelect: (section: AppSection) => void;
  unresolvedConflictsCount: number;
}

const TABS: {
  id: AppSection;
  label: string;
  Icon: React.FC<{ size?: number; strokeWidth?: number }>;
}[] = [
  { id: 'bibliotheque', label: 'Bibliothèque', Icon: BookOpen },
  { id: 'sources', label: 'Sources', Icon: Globe },
  { id: 'statistiques', label: 'Statistiques', Icon: BarChart3 },
  { id: 'reglages', label: 'Réglages', Icon: Settings },
];

export const FloatingTabBar: React.FC<FloatingTabBarProps> = ({
  activeSection,
  onSelect,
  unresolvedConflictsCount,
}) => {
  const tabRefs = useRef<(HTMLButtonElement | null)[]>([]);

  const handleKeyDown = (e: React.KeyboardEvent<HTMLDivElement>) => {
    const idx = TABS.findIndex((t) => t.id === activeSection);
    let nextIdx: number | null = null;
    if (e.key === 'ArrowRight') {
      nextIdx = (idx + 1) % TABS.length;
    } else if (e.key === 'ArrowLeft') {
      nextIdx = (idx - 1 + TABS.length) % TABS.length;
    } else if (e.key === 'Home') {
      nextIdx = 0;
    } else if (e.key === 'End') {
      nextIdx = TABS.length - 1;
    }
    if (nextIdx !== null) {
      e.preventDefault();
      onSelect(TABS[nextIdx].id);
      tabRefs.current[nextIdx]?.focus();
    }
  };

  return (
    <nav className="floating-tab-bar-wrap" aria-label="Navigation principale">
      <div
        className="floating-tab-bar"
        role="tablist"
        aria-label="Sections principales"
        onKeyDown={handleKeyDown}
      >
        {TABS.map(({ id, label, Icon }, tabIndex) => {
          const isSelected = activeSection === id;
          return (
            <button
              key={id}
              ref={(el) => {
                tabRefs.current[tabIndex] = el;
              }}
              type="button"
              role="tab"
              tabIndex={isSelected ? 0 : -1}
              aria-selected={isSelected}
              aria-controls={`panel-${id}`}
              id={`tab-${id}`}
              className="floating-tab-btn"
              onClick={() => onSelect(id)}
            >
              <Icon size={19} strokeWidth={isSelected ? 2.2 : 1.85} />
              <span>{label}</span>
              {id === 'reglages' && unresolvedConflictsCount > 0 && (
                <span
                  className="tab-badge-dot"
                  aria-label={`${unresolvedConflictsCount} conflit(s) de synchronisation`}
                />
              )}
            </button>
          );
        })}
      </div>
    </nav>
  );
};
