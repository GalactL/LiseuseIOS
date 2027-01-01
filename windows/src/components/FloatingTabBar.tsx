import React from 'react';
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
  const handleKeyDown = (e: React.KeyboardEvent<HTMLDivElement>) => {
    const idx = TABS.findIndex((t) => t.id === activeSection);
    if (e.key === 'ArrowRight') {
      e.preventDefault();
      onSelect(TABS[(idx + 1) % TABS.length].id);
    } else if (e.key === 'ArrowLeft') {
      e.preventDefault();
      onSelect(TABS[(idx - 1 + TABS.length) % TABS.length].id);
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
        {TABS.map(({ id, label, Icon }) => {
          const isSelected = activeSection === id;
          return (
            <button
              key={id}
              type="button"
              role="tab"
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
