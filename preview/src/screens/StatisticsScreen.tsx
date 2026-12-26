import React, { useMemo } from 'react';
import { SFSymbol, type SFSymbolName } from '../ios/SFSymbol';
import { useLiseuseStore } from '../store/useLiseuseStore';
import { EDITORIAL_PALETTE } from '../tokens/editorialTokens';
import {
  computeReadingStatistics,
  formatReadingDuration,
  formatStreakDays,
} from '../types/models';

export interface StatisticsScreenProps {
  safeAreaTop: number;
}

/**
 * Exact 1:1 replica of `StatisticsView.swift`:
 * Warm editorial overview metrics, per-book reading time list with 3px proportional bars,
 * and local encrypted vault privacy footer.
 */
export function StatisticsScreen({ safeAreaTop }: StatisticsScreenProps): React.ReactElement {
  const { state, openBook } = useLiseuseStore();

  const summary = useMemo(
    () => computeReadingStatistics(state.readingSessions, state.books),
    [state.readingSessions, state.books]
  );

  const isEmpty = summary.totalSessionCount === 0;
  const maxBookDuration = Math.max(summary.perBookStats[0]?.totalDurationSeconds ?? 1, 1);

  const streakCaption =
    summary.longestStreakDays > summary.currentStreakDays
      ? `Record : ${formatStreakDays(summary.longestStreakDays)}`
      : 'jours consécutifs';

  return (
    <div
      style={{
        flex: 1,
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: EDITORIAL_PALETTE.papier,
        color: EDITORIAL_PALETTE.encre,
        minHeight: 0,
      }}
    >
      <header
        style={{
          paddingTop: safeAreaTop + 14,
          paddingLeft: 18,
          paddingRight: 18,
          paddingBottom: 10,
          backgroundColor: EDITORIAL_PALETTE.papier,
          flexShrink: 0,
        }}
      >
        <h1
          style={{
            margin: 0,
            fontSize: 32,
            fontWeight: 700,
            letterSpacing: '-0.025em',
            lineHeight: 1.12,
            color: EDITORIAL_PALETTE.encre,
          }}
        >
          Statistiques
        </h1>
      </header>

      <div
        className="ios-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          padding: '8px 16px 26px',
          display: 'flex',
          flexDirection: 'column',
          gap: 22,
        }}
      >
        {isEmpty ? (
          <section
            style={{
              padding: 22,
              borderRadius: 12,
              backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
              border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
              display: 'flex',
              flexDirection: 'column',
              gap: 10,
            }}
          >
            <SFSymbol name="chart.bar" size={28} color={EDITORIAL_PALETTE.encre} />
            <h2
              style={{
                margin: 0,
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 19,
                fontWeight: 500,
                color: EDITORIAL_PALETTE.encre,
              }}
            >
              Aucune séance enregistrée
            </h2>
            <p
              style={{
                margin: 0,
                fontSize: 14.5,
                lineHeight: 1.5,
                color: EDITORIAL_PALETTE.pierre,
              }}
            >
              Votre temps de lecture quotidien et vos séries apparaîtront ici, stockés uniquement
              sur votre appareil.
            </p>
          </section>
        ) : (
          <>
            {/* Overview Section */}
            <section style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
              <div style={sectionLabelStyle}>VUE D'ENSEMBLE</div>
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))',
                  gap: 10,
                }}
              >
                <MetricCard
                  icon="sun.max"
                  title="Aujourd'hui"
                  value={formatReadingDuration(summary.todayDurationSeconds)}
                  caption="temps actif"
                />
                <MetricCard
                  icon="calendar"
                  title="Cette semaine"
                  value={formatReadingDuration(summary.thisWeekDurationSeconds)}
                  caption="cumul hebdomadaire"
                />
                <MetricCard
                  icon="flame"
                  title="Série en cours"
                  value={formatStreakDays(summary.currentStreakDays)}
                  caption={streakCaption}
                />
              </div>
            </section>

            {/* Per Book Reading Time Section */}
            {summary.perBookStats.length > 0 && (
              <section style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                <div style={sectionLabelStyle}>TEMPS PASSÉ PAR LIVRE</div>
                <div
                  style={{
                    borderRadius: 12,
                    backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
                    border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                    overflow: 'hidden',
                  }}
                >
                  {summary.perBookStats.map((stat, idx) => {
                    const ratio = Math.min(
                      Math.max(stat.totalDurationSeconds / maxBookDuration, 0.04),
                      1
                    );
                    const formattedDuration = formatReadingDuration(stat.totalDurationSeconds);

                    return (
                      <div key={stat.bookId}>
                        <button
                          type="button"
                          onClick={() => openBook(stat.bookId)}
                          aria-label={`${stat.title}, ${formattedDuration}`}
                          style={{
                            width: '100%',
                            padding: '13px 14px',
                            border: 'none',
                            backgroundColor: 'transparent',
                            textAlign: 'left',
                            display: 'flex',
                            flexDirection: 'column',
                            gap: 8,
                            cursor: 'pointer',
                          }}
                        >
                          <div
                            style={{
                              display: 'flex',
                              alignItems: 'flex-start',
                              justifyContent: 'space-between',
                              gap: 10,
                            }}
                          >
                            <div style={{ flex: 1, minWidth: 0 }}>
                              <div
                                style={{
                                  fontFamily: 'var(--font-ios-serif)',
                                  fontSize: 15,
                                  fontWeight: 600,
                                  lineHeight: 1.28,
                                  color: EDITORIAL_PALETTE.encre,
                                }}
                              >
                                {stat.title}
                              </div>
                              {stat.author && (
                                <div
                                  style={{
                                    marginTop: 2,
                                    fontSize: 12,
                                    color: EDITORIAL_PALETTE.pierre,
                                    whiteSpace: 'nowrap',
                                    overflow: 'hidden',
                                    textOverflow: 'ellipsis',
                                  }}
                                >
                                  {stat.author}
                                </div>
                              )}
                            </div>

                            <div
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: 7,
                                flexShrink: 0,
                              }}
                            >
                              <span
                                style={{
                                  padding: '2px 7px',
                                  borderRadius: 999,
                                  backgroundColor: EDITORIAL_PALETTE.papier,
                                  border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
                                  fontSize: 10,
                                  fontWeight: 600,
                                  color: EDITORIAL_PALETTE.pierre,
                                }}
                              >
                                {stat.format.toUpperCase()}
                              </span>
                              <span
                                style={{
                                  fontSize: 13.5,
                                  fontWeight: 600,
                                  fontVariantNumeric: 'tabular-nums',
                                  color: EDITORIAL_PALETTE.encre,
                                }}
                              >
                                {formattedDuration}
                              </span>
                              <SFSymbol
                                name="chevron.right"
                                size={12}
                                color={EDITORIAL_PALETTE.pierre}
                              />
                            </div>
                          </div>

                          {/* 3px proportional bar */}
                          <div
                            aria-hidden="true"
                            style={{
                              width: '100%',
                              height: 3,
                              borderRadius: 999,
                              backgroundColor: 'rgba(229, 224, 213, 0.7)',
                              overflow: 'hidden',
                            }}
                          >
                            <div
                              style={{
                                width: `${Math.round(ratio * 100)}%`,
                                height: '100%',
                                borderRadius: 999,
                                backgroundColor: 'rgba(28, 27, 24, 0.75)',
                              }}
                            />
                          </div>
                        </button>

                        {idx < summary.perBookStats.length - 1 && (
                          <div
                            style={{
                              height: 1,
                              backgroundColor: EDITORIAL_PALETTE.bordure,
                              marginLeft: 14,
                            }}
                          />
                        )}
                      </div>
                    );
                  })}
                </div>
              </section>
            )}
          </>
        )}

        {/* Privacy Footer */}
        <footer
          style={{
            display: 'flex',
            alignItems: 'flex-start',
            gap: 8,
            padding: '0 4px',
          }}
        >
          <SFSymbol
            name="lock.fill"
            size={13}
            color={EDITORIAL_PALETTE.pierre}
            style={{ marginTop: 2 }}
          />
          <span
            style={{
              fontSize: 12,
              lineHeight: 1.45,
              color: EDITORIAL_PALETTE.pierre,
            }}
          >
            Toutes vos statistiques sont enregistrées uniquement dans le coffre chiffré de cet
            appareil.
          </span>
        </footer>
      </div>
    </div>
  );
}

function MetricCard({
  icon,
  title,
  value,
  caption,
}: {
  icon: SFSymbolName;
  title: string;
  value: string;
  caption: string;
}) {
  return (
    <div
      style={{
        padding: 14,
        borderRadius: 12,
        backgroundColor: EDITORIAL_PALETTE.surfaceElevee,
        border: `1px solid ${EDITORIAL_PALETTE.bordure}`,
        display: 'flex',
        flexDirection: 'column',
        gap: 7,
        minHeight: 98,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
        <SFSymbol name={icon} size={13} color={EDITORIAL_PALETTE.pierre} />
        <span style={{ fontSize: 12, fontWeight: 500, color: EDITORIAL_PALETTE.pierre }}>
          {title}
        </span>
      </div>
      <div
        style={{
          fontFamily: 'var(--font-ios-serif)',
          fontSize: 22,
          fontWeight: 600,
          fontVariantNumeric: 'tabular-nums',
          color: EDITORIAL_PALETTE.encre,
          lineHeight: 1.15,
        }}
      >
        {value}
      </div>
      <div style={{ fontSize: 11.5, color: EDITORIAL_PALETTE.pierre }}>{caption}</div>
    </div>
  );
}

const sectionLabelStyle: React.CSSProperties = {
  fontSize: 11.5,
  fontWeight: 600,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  color: EDITORIAL_PALETTE.pierre,
  paddingLeft: 2,
};
