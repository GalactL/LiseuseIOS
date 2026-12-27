import React, { useMemo } from 'react';
import { SFSymbol, type SFSymbolName } from '../ios/SFSymbol';
import {
  useAppearanceTheme,
  useEffectiveReducedGlass,
  useLiseuseStore,
} from '../store/useLiseuseStore';
import {
  getGlassHeaderStyle,
  getGlassSurfaceStyle,
  GLASS_RADII,
  type LiquidGlassThemeTokens,
} from '../tokens/liquidGlassTokens';
import {
  computeReadingStatistics,
  formatReadingDuration,
  formatStreakDays,
} from '../types/models';

export interface StatisticsScreenProps {
  safeAreaTop: number;
}

/**
 * iOS Liquid Glass replica of `StatisticsView.swift`:
 * Translucent glass overview metrics, per-book reading time list with 4px Apple Blue bars,
 * and local encrypted vault privacy footer.
 */
export function StatisticsScreen({ safeAreaTop }: StatisticsScreenProps): React.ReactElement {
  const { state, openBook } = useLiseuseStore();
  const theme = useAppearanceTheme();
  const reducedGlass = useEffectiveReducedGlass();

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

  const sectionLabelStyle: React.CSSProperties = {
    fontSize: 11.5,
    fontWeight: 600,
    textTransform: 'uppercase',
    letterSpacing: '0.05em',
    color: theme.textSecondary,
    paddingLeft: 4,
  };

  return (
    <div
      style={{
        flex: 1,
        display: 'flex',
        flexDirection: 'column',
        backgroundColor: 'transparent',
        color: theme.textPrimary,
        minHeight: 0,
      }}
    >
      <div
        className="ios-scroll"
        data-testid="statistics-scroll-container"
        style={{
          flex: 1,
          minHeight: 0,
          paddingBottom: 'var(--lg-tabbar-clearance, 104px)',
          display: 'flex',
          flexDirection: 'column',
        }}
      >
        <header
          className="lg-glass-header"
          style={{
            position: 'sticky',
            top: 0,
            zIndex: 15,
            paddingTop: safeAreaTop + 14,
            paddingLeft: 18,
            paddingRight: 18,
            paddingBottom: 10,
            ...getGlassHeaderStyle(theme, reducedGlass),
            flexShrink: 0,
          }}
        >
          <h1
            style={{
              margin: 0,
              fontSize: 32,
              fontWeight: 700,
              letterSpacing: '-0.028em',
              lineHeight: 1.12,
              color: theme.textPrimary,
            }}
          >
            Statistiques
          </h1>
        </header>

        <div
          style={{
            paddingTop: 14,
            paddingLeft: 16,
            paddingRight: 16,
            display: 'flex',
            flexDirection: 'column',
            gap: 22,
          }}
        >
        {isEmpty ? (
          <section
            className="lg-glass-elevated"
            style={{
              padding: 22,
              borderRadius: GLASS_RADII.card,
              ...getGlassSurfaceStyle(theme, 'elevated', reducedGlass),
              display: 'flex',
              flexDirection: 'column',
              gap: 10,
            }}
          >
            <SFSymbol name="chart.bar" size={28} color={theme.accentText} />
            <h2
              style={{
                margin: 0,
                fontFamily: 'var(--font-ios-serif)',
                fontSize: 19,
                fontWeight: 500,
                color: theme.textPrimary,
              }}
            >
              Aucune séance enregistrée
            </h2>
            <p
              style={{
                margin: 0,
                fontSize: 14.5,
                lineHeight: 1.5,
                color: theme.textSecondary,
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
                  theme={theme}
                  reducedGlass={reducedGlass}
                  icon="sun.max"
                  title="Aujourd'hui"
                  value={formatReadingDuration(summary.todayDurationSeconds)}
                  caption="temps actif"
                />
                <MetricCard
                  theme={theme}
                  reducedGlass={reducedGlass}
                  icon="calendar"
                  title="Cette semaine"
                  value={formatReadingDuration(summary.thisWeekDurationSeconds)}
                  caption="cumul hebdomadaire"
                />
                <MetricCard
                  theme={theme}
                  reducedGlass={reducedGlass}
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
                  className="lg-glass"
                  style={{
                    borderRadius: GLASS_RADII.card,
                    ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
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
                          className="lg-pressable"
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
                                  color: theme.textPrimary,
                                }}
                              >
                                {stat.title}
                              </div>
                              {stat.author && (
                                <div
                                  style={{
                                    marginTop: 2,
                                    fontSize: 12,
                                    color: theme.textSecondary,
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
                                  borderRadius: GLASS_RADII.pill,
                                  backgroundColor: theme.glassSubtleBg,
                                  fontFamily: 'var(--font-ios-mono)',
                                  fontSize: 11,
                                  fontWeight: 600,
                                  color: theme.textSecondary,
                                }}
                              >
                                {stat.format.toUpperCase()}
                              </span>
                              <span
                                style={{
                                  fontSize: 13.5,
                                  fontWeight: 600,
                                  fontVariantNumeric: 'tabular-nums',
                                  color: theme.textPrimary,
                                }}
                              >
                                {formattedDuration}
                              </span>
                              <SFSymbol
                                name="chevron.right"
                                size={12}
                                color={theme.textSecondary}
                              />
                            </div>
                          </div>

                          {/* 4px proportional bar */}
                          <div
                            aria-hidden="true"
                            style={{
                              width: '100%',
                              height: 4,
                              borderRadius: GLASS_RADII.pill,
                              backgroundColor: theme.glassSubtleBg,
                              overflow: 'hidden',
                            }}
                          >
                            <div
                              style={{
                                width: `${Math.round(ratio * 100)}%`,
                                height: '100%',
                                borderRadius: GLASS_RADII.pill,
                                backgroundColor: theme.accentFill,
                              }}
                            />
                          </div>
                        </button>

                        {idx < summary.perBookStats.length - 1 && (
                          <div
                            style={{
                              height: 1,
                              backgroundColor: theme.hairline,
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
            color={theme.textSecondary}
            style={{ marginTop: 2 }}
          />
          <span
            style={{
              fontSize: 12,
              lineHeight: 1.45,
              color: theme.textSecondary,
            }}
          >
            Toutes vos statistiques sont enregistrées uniquement dans le coffre chiffré de cet
            appareil.
          </span>
        </footer>
        </div>
      </div>
    </div>
  );
}

function MetricCard({
  theme,
  reducedGlass,
  icon,
  title,
  value,
  caption,
}: {
  theme: LiquidGlassThemeTokens;
  reducedGlass: boolean;
  icon: SFSymbolName;
  title: string;
  value: string;
  caption: string;
}) {
  return (
    <div
      className="lg-glass"
      style={{
        padding: 14,
        borderRadius: GLASS_RADII.card,
        ...getGlassSurfaceStyle(theme, 'card', reducedGlass),
        display: 'flex',
        flexDirection: 'column',
        gap: 7,
        minHeight: 98,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
        <SFSymbol name={icon} size={13} color={theme.accentText} />
        <span style={{ fontSize: 12, fontWeight: 500, color: theme.textSecondary }}>
          {title}
        </span>
      </div>
      <div
        style={{
          fontFamily: 'var(--font-ios-serif)',
          fontSize: 23,
          fontWeight: 600,
          fontVariantNumeric: 'tabular-nums',
          color: theme.textPrimary,
          lineHeight: 1.15,
        }}
      >
        {value}
      </div>
      <div style={{ fontSize: 11.5, color: theme.textSecondary }}>{caption}</div>
    </div>
  );
}
