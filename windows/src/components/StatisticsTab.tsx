import React, { useMemo } from 'react';
import { BookOpen, Calendar, Clock, Flame, Trophy } from 'lucide-react';
import {
  formatReadingDuration,
  formatStreakDays,
  summarizeReadingStatistics,
} from '../lib/statistics';
import { formatTimestampFr } from '../lib/libraryHelpers';
import { useLiseuseStore } from '../lib/useLiseuseStore';

export const StatisticsTab: React.FC = () => {
  const { books, readingSessions, openBook } = useLiseuseStore();

  const summary = useMemo(
    () => summarizeReadingStatistics(readingSessions, books),
    [readingSessions, books]
  );

  const maxDayDuration = useMemo(() => {
    return Math.max(60, ...summary.last7Days.map((d) => d.durationSeconds));
  }, [summary.last7Days]);

  return (
    <section id="panel-statistiques" role="tabpanel" aria-labelledby="tab-statistiques">
      <header className="page-header">
        <div>
          <h1 className="page-title">Statistiques</h1>
          <p className="page-subtitle">
            Temps de lecture actif fusionné sur l’ensemble de vos appareils
          </p>
        </div>
      </header>

      <div className="stats-cards-grid">
        <div className="glass-card stat-card">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, color: 'var(--text-secondary)', fontSize: 13 }}>
            <Clock size={16} />
            <span>Aujourd’hui</span>
          </div>
          <div className="stat-value" data-testid="stat-today">
            {formatReadingDuration(summary.todayDurationSeconds)}
          </div>
        </div>

        <div className="glass-card stat-card">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, color: 'var(--text-secondary)', fontSize: 13 }}>
            <Calendar size={16} />
            <span>Cette semaine</span>
          </div>
          <div className="stat-value" data-testid="stat-week">
            {formatReadingDuration(summary.thisWeekDurationSeconds)}
          </div>
        </div>

        <div className="glass-card stat-card">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, color: 'var(--text-secondary)', fontSize: 13 }}>
            <BookOpen size={16} />
            <span>Total</span>
          </div>
          <div className="stat-value" data-testid="stat-total">
            {formatReadingDuration(summary.totalDurationSeconds)}
          </div>
          <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 4 }}>
            {summary.totalSessionCount} session{summary.totalSessionCount > 1 ? 's' : ''}
          </div>
        </div>

        <div className="glass-card stat-card">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, color: 'var(--text-secondary)', fontSize: 13 }}>
            <Flame size={16} />
            <span>Série actuelle</span>
          </div>
          <div className="stat-value" data-testid="stat-streak">
            {formatStreakDays(summary.currentStreakDays)}
          </div>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: 5,
              fontSize: 12,
              color: 'var(--text-secondary)',
              marginTop: 4,
            }}
          >
            <Trophy size={13} />
            <span>Record : {formatStreakDays(summary.longestStreakDays)}</span>
          </div>
        </div>
      </div>

      {/* 7-day activity chart */}
      <div className="glass-card" style={{ padding: '20px 22px', marginBottom: 20 }}>
        <div className="section-kicker">Activité des 7 derniers jours</div>
        <div className="chart-bars" role="img" aria-label="Graphique de lecture sur les 7 derniers jours">
          {summary.last7Days.map((day) => {
            const pct =
              day.durationSeconds > 0
                ? Math.max(8, Math.round((day.durationSeconds / maxDayDuration) * 100))
                : 0;
            return (
              <div key={day.dayKey} className="chart-col">
                <div
                  style={{
                    fontSize: 11,
                    color: 'var(--text-secondary)',
                    fontVariantNumeric: 'tabular-nums',
                    minHeight: 16,
                  }}
                >
                  {day.durationSeconds > 0 ? formatReadingDuration(day.durationSeconds) : ''}
                </div>
                <div className="chart-bar-track">
                  <div
                    className="chart-bar-fill"
                    style={{
                      height: `${pct}%`,
                      opacity: day.isToday ? 1 : 0.72,
                    }}
                  />
                </div>
                <div
                  style={{
                    fontSize: 12,
                    fontWeight: day.isToday ? 700 : 500,
                    color: day.isToday ? 'var(--accent-text)' : 'var(--text-secondary)',
                  }}
                >
                  {day.label}
                </div>
              </div>
            );
          })}
        </div>
      </div>

      {/* Per-book stats */}
      <div className="glass-card" style={{ padding: '20px 22px' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 14 }}>
          <div className="section-kicker">Par livre</div>
          {summary.orphanedSessionCount > 0 && (
            <span style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
              Inclut {formatReadingDuration(summary.orphanedDurationSeconds)} d’historique de livres supprimés dans les totaux
            </span>
          )}
        </div>

        {summary.perBookStats.length === 0 ? (
          <p style={{ color: 'var(--text-secondary)', fontSize: 14, margin: 0 }}>
            Aucune session de lecture enregistrée pour vos livres actuels. Ouvrez un livre pour commencer le suivi automatique.
          </p>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
            {summary.perBookStats.map((stat) => {
              const book = books.find((b) => b.id === stat.bookID);
              return (
                <div
                  key={stat.bookID}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: 12,
                    padding: '12px 14px',
                    borderRadius: 14,
                    background: 'var(--glass-subtle-bg)',
                  }}
                >
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 600, fontSize: 14.5 }}>{stat.title}</div>
                    <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                      {stat.author ? `${stat.author} · ` : ''}
                      {stat.sessionCount} session{stat.sessionCount > 1 ? 's' : ''} · Dernière lecture :{' '}
                      {formatTimestampFr(stat.lastReadAt)}
                    </div>
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 12, flexShrink: 0 }}>
                    <strong style={{ fontSize: 14.5, fontVariantNumeric: 'tabular-nums' }}>
                      {formatReadingDuration(stat.totalDurationSeconds)}
                    </strong>
                    {book && (
                      <button
                        type="button"
                        className="btn"
                        style={{ padding: '6px 12px', fontSize: 12.5 }}
                        onClick={() => void openBook(book)}
                      >
                        Lire
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </section>
  );
};
