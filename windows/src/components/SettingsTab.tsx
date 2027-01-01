import React from 'react';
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
  const { books, localPrefs, updateLocalPrefs, updateBookLocalOverrides } = useLiseuseStore();
  const { appearance, eyeProtection, readerPreferences } = localPrefs;

  const setAppearanceMode = (mode: AppAppearanceMode) => {
    void updateLocalPrefs((prev) => ({
      ...prev,
      appearance: { ...prev.appearance, mode },
      readerPreferences: {
        ...prev.readerPreferences,
        theme: syncDefaultReaderTheme(mode, prev.readerPreferences.theme),
      },
    }));
    for (const book of books) {
      const nextTheme = syncBookPreferredTheme(mode, book.preferredTheme);
      if (nextTheme !== book.preferredTheme) {
        void updateBookLocalOverrides({ bookId: book.id, preferredTheme: nextTheme });
      }
    }
  };

  const intensityPercent = Math.round(clampEyeProtectionIntensity(eyeProtection.intensity) * 100);
  const scheduleActiveNow = isEyeProtectionScheduleActive(eyeProtection.schedule);
  const startLabel = formatScheduleTime(eyeProtection.schedule.startMinutes);
  const endLabel = formatScheduleTime(eyeProtection.schedule.endMinutes);

  return (
    <section id="panel-reglages" role="tabpanel" aria-labelledby="tab-reglages">
      <header className="page-header">
        <div>
          <h1 className="page-title">Réglages</h1>
          <p className="page-subtitle">
            Apparence, confort de lecture propre à cet appareil et synchronisation chiffrée
          </p>
        </div>
      </header>

      <div className="settings-grid">
        {/* Appearance Section */}
        <div className="glass-card settings-section">
          <div className="section-kicker">Apparence</div>

          <div className="setting-row">
            <div>
              <div style={{ fontWeight: 600, fontSize: 14.5 }}>Mode d’affichage</div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Adapte automatiquement le thème Papier / Nuit (préserve Sépia)
              </div>
            </div>
            <div className="segmented-control" role="group" aria-label="Mode d'affichage">
              <button
                type="button"
                className="segmented-btn"
                aria-pressed={appearance.mode === 'light'}
                onClick={() => setAppearanceMode('light')}
              >
                Clair
              </button>
              <button
                type="button"
                className="segmented-btn"
                aria-pressed={appearance.mode === 'dark'}
                onClick={() => setAppearanceMode('dark')}
              >
                Sombre
              </button>
            </div>
          </div>

          <div>
            <div style={{ fontWeight: 600, fontSize: 14, marginBottom: 8 }}>
              Teinte de l’arrière-plan
            </div>
            <div className="palette-swatches" role="group" aria-label="Palettes de couleurs">
              {CANVAS_PALETTES.map((p) => (
                <button
                  key={p.id}
                  type="button"
                  className="palette-swatch-btn"
                  aria-pressed={appearance.palette === p.id}
                  onClick={() =>
                    void updateLocalPrefs((prev) => ({
                      ...prev,
                      appearance: { ...prev.appearance, palette: p.id },
                    }))
                  }
                >
                  <span
                    className="palette-swatch-dot"
                    style={{ backgroundColor: getSwatchColor(p.id, appearance.mode) }}
                  />
                  <span>{p.displayName}</span>
                </button>
              ))}
            </div>
          </div>

          <label className="setting-row" style={{ cursor: 'pointer' }}>
            <div>
              <div style={{ fontWeight: 600, fontSize: 14.5 }}>Verre réduit</div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Remplace la translucidité par des surfaces opaques à contraste élevé
              </div>
            </div>
            <input
              type="checkbox"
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

        {/* Eye Protection Section */}
        <div className="glass-card settings-section">
          <div className="section-kicker">Protection des yeux</div>

          <label className="setting-row" style={{ cursor: 'pointer' }}>
            <div>
              <div style={{ fontWeight: 600, fontSize: 14.5 }}>Filtre chaleureux ambré</div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Réduit la lumière bleue sur toute l’application
              </div>
            </div>
            <input
              type="checkbox"
              checked={eyeProtection.enabled}
              onChange={(e) =>
                void updateLocalPrefs((prev) => ({
                  ...prev,
                  eyeProtection: { ...prev.eyeProtection, enabled: e.target.checked },
                }))
              }
            />
          </label>

          <div>
            <div className="setting-row" style={{ marginBottom: 6 }}>
              <span style={{ fontWeight: 600, fontSize: 14 }}>Intensité</span>
              <span style={{ fontWeight: 700, fontSize: 13.5, color: 'var(--accent-text)' }}>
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

          <label className="setting-row" style={{ cursor: 'pointer' }}>
            <div>
              <div style={{ fontWeight: 600, fontSize: 14.5 }}>Programmation horaire</div>
              <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                Active le filtre automatiquement à heures fixes
              </div>
            </div>
            <input
              type="checkbox"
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
                  ? `Activé manuellement (plage programmée ${startLabel} – ${endLabel}).`
                  : scheduleActiveNow
                    ? `Actif actuellement selon l'horaire (${startLabel} – ${endLabel}).`
                    : `Programmé de ${startLabel} à ${endLabel}.`}
              </div>
            </div>
          )}
        </div>

        {/* Reading Preferences (strictly local to this Windows device) */}
        <div className="glass-card settings-section" style={{ gridColumn: '1 / -1' }}>
          <div className="section-kicker">Lecture (propre à cet appareil)</div>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(260px, 1fr))', gap: 16 }}>
            <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <div>
                <div style={{ fontWeight: 600, fontSize: 14, marginBottom: 6 }}>Thème éditorial</div>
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

              <div>
                <div style={{ fontWeight: 600, fontSize: 14, marginBottom: 6 }}>Police EPUB</div>
                <div className="segmented-control" role="group" aria-label="Police de lecture">
                  {(
                    [
                      ['serif', 'Serif'],
                      ['sansSerif', 'Sans-serif'],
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

              <div>
                <div className="setting-row" style={{ marginBottom: 6 }}>
                  <span style={{ fontWeight: 600, fontSize: 14 }}>Taille du texte</span>
                  <span style={{ fontWeight: 700, fontSize: 13.5, color: 'var(--accent-text)' }}>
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

              <div>
                <div style={{ fontWeight: 600, fontSize: 14, marginBottom: 6 }}>Interligne</div>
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
            </div>

            <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
              <label className="setting-row" style={{ cursor: 'pointer' }}>
                <div>
                  <div style={{ fontWeight: 600, fontSize: 14 }}>EPUB sur 2 colonnes</div>
                  <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                    Affichage type livre ouvert sur grand écran
                  </div>
                </div>
                <input
                  type="checkbox"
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

              <label className="setting-row" style={{ cursor: 'pointer' }}>
                <div>
                  <div style={{ fontWeight: 600, fontSize: 14 }}>PDF double page</div>
                  <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                    Affiche deux pages côte à côte par défaut
                  </div>
                </div>
                <input
                  type="checkbox"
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

              <label className="setting-row" style={{ cursor: 'pointer' }}>
                <div>
                  <div style={{ fontWeight: 600, fontSize: 14 }}>Rognage automatique des marges PDF</div>
                  <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                    Supprime les marges blanches excessives autour du texte
                  </div>
                </div>
                <input
                  type="checkbox"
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

              <label className="setting-row" style={{ cursor: 'pointer' }}>
                <div>
                  <div style={{ fontWeight: 600, fontSize: 14 }}>Afficher Internet Archive dans Sources</div>
                  <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                    Active la recherche intégrée d’ouvrages sans DRM
                  </div>
                </div>
                <input
                  type="checkbox"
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

        {/* VPS Encrypted Sync Panel */}
        <SyncSettingsPanel />
      </div>
    </section>
  );
};
