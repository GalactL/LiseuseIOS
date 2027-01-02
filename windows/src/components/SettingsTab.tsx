import React from 'react';
import { Check } from 'lucide-react';
import {
  CANVAS_PALETTES,
  clampEyeProtectionIntensity,
  EDITORIAL_THEMES,
  formatScheduleTime,
  getSwatchColor,
  isEyeProtectionScheduleActive,
  parseScheduleTime,
  syncBookPreferredTheme,
  syncDefaultReaderTheme,
} from '../lib/theme';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type {
  AppAppearanceMode,
  ReaderFontFamily,
  ReaderLineSpacing,
  ReadingTheme,
} from '../lib/types';
import { SyncSettingsPanel } from './SyncSettingsPanel';

export const SettingsTab: React.FC = () => {
  const { books, localPrefs, updateLocalPrefs, updateBooksLocalOverridesBatch } = useLiseuseStore();
  const { appearance, eyeProtection, readerPreferences } = localPrefs;

  const setAppearanceMode = async (mode: AppAppearanceMode) => {
    await updateLocalPrefs((prev) => ({
      ...prev,
      appearance: { ...prev.appearance, mode },
      readerPreferences: {
        ...prev.readerPreferences,
        theme: syncDefaultReaderTheme(mode, prev.readerPreferences.theme),
      },
    }));
    const overrides = books
      .map((book) => {
        const nextTheme = syncBookPreferredTheme(mode, book.preferredTheme);
        return nextTheme !== book.preferredTheme
          ? { bookId: book.id, preferredTheme: nextTheme }
          : null;
      })
      .filter((entry): entry is { bookId: string; preferredTheme: ReadingTheme | null } => entry !== null);
    await updateBooksLocalOverridesBatch(overrides);
  };

  const intensityPercent = Math.round(clampEyeProtectionIntensity(eyeProtection.intensity) * 100);
  const scheduleActiveNow = isEyeProtectionScheduleActive(eyeProtection.schedule);
  const startLabel = formatScheduleTime(eyeProtection.schedule.startMinutes);
  const endLabel = formatScheduleTime(eyeProtection.schedule.endMinutes);

  return (
    <section id="panel-reglages" role="tabpanel" aria-labelledby="tab-reglages">
      <header className="page-header">
        <h1 className="page-title">Réglages</h1>
      </header>

      <div className="settings-grid">
        {/* Appearance Section */}
        <div className="settings-group">
          <div className="section-label">Apparence</div>
          <div className="glass-card settings-section">
            <div className="setting-row">
              <span style={{ fontWeight: 600, fontSize: 14.5 }}>Thème</span>
              <div className="segmented-control" role="group" aria-label="Mode d'affichage">
                <button
                  type="button"
                  className="segmented-btn"
                  aria-pressed={appearance.mode === 'light'}
                  onClick={() => void setAppearanceMode('light')}
                >
                  Clair
                </button>
                <button
                  type="button"
                  className="segmented-btn"
                  aria-pressed={appearance.mode === 'dark'}
                  onClick={() => void setAppearanceMode('dark')}
                >
                  Sombre
                </button>
              </div>
            </div>

            <hr className="hairline-divider" />

            <div>
              <div style={{ fontWeight: 600, fontSize: 14, marginBottom: 10 }}>
                Couleur de fond
              </div>
              <div className="palette-swatches" role="group" aria-label="Palettes de couleurs">
                {CANVAS_PALETTES.map((p) => {
                  const isSelected = appearance.palette === p.id;
                  return (
                    <button
                      key={p.id}
                      type="button"
                      className="palette-swatch-btn"
                      aria-pressed={isSelected}
                      onClick={() =>
                        void updateLocalPrefs((prev) => ({
                          ...prev,
                          appearance: { ...prev.appearance, palette: p.id },
                        }))
                      }
                    >
                      <span className="palette-swatch-ring">
                        <span
                          className="palette-swatch-dot"
                          style={{ backgroundColor: getSwatchColor(p.id, appearance.mode) }}
                        >
                          {isSelected && <Check size={14} strokeWidth={2.6} aria-hidden="true" />}
                        </span>
                      </span>
                      <span>{p.displayName}</span>
                    </button>
                  );
                })}
              </div>
            </div>

            <hr className="hairline-divider" />

            <label className="setting-row" style={{ cursor: 'pointer' }}>
              <span style={{ fontWeight: 600, fontSize: 14.5 }}>Verre réduit</span>
              <input
                type="checkbox"
                className="ios-switch-input"
                checked={appearance.reducedGlass}
                onChange={(e) =>
                  void updateLocalPrefs((prev) => ({
                    ...prev,
                    appearance: { ...prev.appearance, reducedGlass: e.target.checked },
                  }))
                }
              />
            </label>
          </div>
        </div>

        {/* Eye Protection Section */}
        <div className="settings-group">
          <div className="section-label">Protection des yeux</div>
          <div className="glass-card settings-section">
            <label className="setting-row" style={{ cursor: 'pointer' }}>
              <span style={{ fontWeight: 600, fontSize: 14.5 }}>Filtre chaleureux ambré</span>
              <input
                type="checkbox"
                className="ios-switch-input"
                checked={eyeProtection.enabled}
                onChange={(e) =>
                  void updateLocalPrefs((prev) => ({
                    ...prev,
                    eyeProtection: { ...prev.eyeProtection, enabled: e.target.checked },
                  }))
                }
              />
            </label>

            <hr className="hairline-divider" />

            <div>
              <div className="setting-row" style={{ minHeight: 28, marginBottom: 4 }}>
                <span style={{ fontWeight: 600, fontSize: 14 }}>Intensité</span>
                <span style={{ fontWeight: 700, fontSize: 13.5, color: 'var(--accent-text)', fontVariantNumeric: 'tabular-nums' }}>
                  {intensityPercent} %
                </span>
              </div>
              <input
                type="range"
                min={10}
                max={100}
                step={5}
                style={{ width: '100%' }}
                aria-label="Intensité de la protection des yeux"
                value={intensityPercent}
                onChange={(e) =>
                  void updateLocalPrefs((prev) => ({
                    ...prev,
                    eyeProtection: {
                      ...prev.eyeProtection,
                      intensity: clampEyeProtectionIntensity(Number(e.target.value) / 100),
                    },
                  }))
                }
              />
            </div>

            <hr className="hairline-divider" />

            <label className="setting-row" style={{ cursor: 'pointer' }}>
              <span style={{ fontWeight: 600, fontSize: 14.5 }}>Programmation horaire</span>
              <input
                type="checkbox"
                className="ios-switch-input"
                checked={eyeProtection.schedule.isEnabled}
                onChange={(e) =>
                  void updateLocalPrefs((prev) => ({
                    ...prev,
                    eyeProtection: {
                      ...prev.eyeProtection,
                      schedule: { ...prev.eyeProtection.schedule, isEnabled: e.target.checked },
                    },
                  }))
                }
              />
            </label>

            {eyeProtection.schedule.isEnabled && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                <div style={{ display: 'flex', gap: 12 }}>
                  <label style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                    <span style={{ color: 'var(--text-secondary)' }}>Début</span>
                    <input
                      className="input"
                      type="time"
                      value={startLabel}
                      onChange={(e) =>
                        void updateLocalPrefs((prev) => ({
                          ...prev,
                          eyeProtection: {
                            ...prev.eyeProtection,
                            schedule: {
                              ...prev.eyeProtection.schedule,
                              startMinutes: parseScheduleTime(e.target.value),
                            },
                          },
                        }))
                      }
                    />
                  </label>
                  <label style={{ flex: 1, display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                    <span style={{ color: 'var(--text-secondary)' }}>Fin</span>
                    <input
                      className="input"
                      type="time"
                      value={endLabel}
                      onChange={(e) =>
                        void updateLocalPrefs((prev) => ({
                          ...prev,
                          eyeProtection: {
                            ...prev.eyeProtection,
                            schedule: {
                              ...prev.eyeProtection.schedule,
                              endMinutes: parseScheduleTime(e.target.value),
                            },
                          },
                        }))
                      }
                    />
                  </label>
                </div>
                <div style={{ fontSize: 12.5, color: scheduleActiveNow ? 'var(--accent-text)' : 'var(--text-secondary)' }}>
                  {eyeProtection.enabled
                    ? `Actif manuellement (${startLabel} – ${endLabel})`
                    : scheduleActiveNow
                      ? `Actif (${startLabel} – ${endLabel})`
                      : `${startLabel} – ${endLabel}`}
                </div>
              </div>
            )}
          </div>
        </div>

        {/* Reading Preferences (strictly local to this Windows device) */}
        <div className="settings-group" style={{ gridColumn: '1 / -1' }}>
          <div className="section-label">Lecture</div>
          <div className="glass-card settings-section">
            <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(260px, 1fr))', gap: 22 }}>
              <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
                <div className="setting-row">
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Papier / Nuit</span>
                  <div className="segmented-control" role="group" aria-label="Thème de lecture">
                    {(['papier', 'sepia', 'nuit'] as ReadingTheme[]).map((t) => (
                      <button
                        key={t}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={readerPreferences.theme === t}
                        onClick={() =>
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, theme: t },
                          }))
                        }
                      >
                        {EDITORIAL_THEMES[t].displayName}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="setting-row">
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Police</span>
                  <div className="segmented-control" role="group" aria-label="Police de lecture">
                    {(
                      [
                        ['serif', 'Serif'],
                        ['sansSerif', 'Sans'],
                        ['dyslexic', 'Lisible'],
                      ] as [ReaderFontFamily, string][]
                    ).map(([id, label]) => (
                      <button
                        key={id}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={readerPreferences.fontFamily === id}
                        onClick={() =>
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, fontFamily: id },
                          }))
                        }
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="setting-row">
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Interligne</span>
                  <div className="segmented-control" role="group" aria-label="Interligne">
                    {(
                      [
                        ['compact', 'Compact'],
                        ['normal', 'Normal'],
                        ['relaxed', 'Aéré'],
                      ] as [ReaderLineSpacing, string][]
                    ).map(([id, label]) => (
                      <button
                        key={id}
                        type="button"
                        className="segmented-btn"
                        aria-pressed={readerPreferences.lineSpacing === id}
                        onClick={() =>
                          void updateLocalPrefs((prev) => ({
                            ...prev,
                            readerPreferences: { ...prev.readerPreferences, lineSpacing: id },
                          }))
                        }
                      >
                        {label}
                      </button>
                    ))}
                  </div>
                </div>

                <div>
                  <div className="setting-row" style={{ minHeight: 28, marginBottom: 4 }}>
                    <span style={{ fontWeight: 600, fontSize: 14 }}>Taille du texte</span>
                    <span style={{ fontWeight: 700, fontSize: 13.5, color: 'var(--accent-text)', fontVariantNumeric: 'tabular-nums' }}>
                      {Math.round(readerPreferences.fontSizePoints)} pt
                    </span>
                  </div>
                  <input
                    type="range"
                    min={13}
                    max={32}
                    step={1}
                    style={{ width: '100%' }}
                    aria-label="Taille de police EPUB"
                    value={Math.round(readerPreferences.fontSizePoints)}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          fontSizePoints: Number(e.target.value),
                        },
                      }))
                    }
                  />
                </div>
              </div>

              <div className="grouped-list">
                <label className="grouped-row" style={{ cursor: 'pointer' }}>
                  <span style={{ fontWeight: 600, fontSize: 14 }}>EPUB sur 2 colonnes</span>
                  <input
                    type="checkbox"
                    className="ios-switch-input"
                    checked={readerPreferences.twoColumnEpub}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          twoColumnEpub: e.target.checked,
                        },
                      }))
                    }
                  />
                </label>

                <label className="grouped-row" style={{ cursor: 'pointer' }}>
                  <span style={{ fontWeight: 600, fontSize: 14 }}>PDF double page</span>
                  <input
                    type="checkbox"
                    className="ios-switch-input"
                    checked={readerPreferences.twoPageSpreadOnPadLandscape}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          twoPageSpreadOnPadLandscape: e.target.checked,
                        },
                      }))
                    }
                  />
                </label>

                <label className="grouped-row" style={{ cursor: 'pointer' }}>
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Rognage automatique des marges PDF</span>
                  <input
                    type="checkbox"
                    className="ios-switch-input"
                    checked={readerPreferences.autoCropMargins}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          autoCropMargins: e.target.checked,
                        },
                      }))
                    }
                  />
                </label>

                <label className="grouped-row" style={{ cursor: 'pointer' }}>
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Afficher Internet Archive dans Sources</span>
                  <input
                    type="checkbox"
                    className="ios-switch-input"
                    checked={readerPreferences.isInternetArchiveEnabled}
                    onChange={(e) =>
                      void updateLocalPrefs((prev) => ({
                        ...prev,
                        readerPreferences: {
                          ...prev.readerPreferences,
                          isInternetArchiveEnabled: e.target.checked,
                        },
                      }))
                    }
                  />
                </label>
              </div>
            </div>
          </div>
        </div>

        {/* VPS Encrypted Sync Panel */}
        <SyncSettingsPanel />
      </div>
    </section>
  );
};
