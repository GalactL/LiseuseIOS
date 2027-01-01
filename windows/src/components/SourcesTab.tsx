import React, { useState } from 'react';
import {
  Download,
  ExternalLink,
  Globe,
  Link2,
  Plus,
  Search,
  ShieldCheck,
  Trash2,
} from 'lucide-react';
import { getBridge } from '../lib/bridge';
import { formatFileSizeFr } from '../lib/libraryHelpers';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type { WebBookDownloadOption, WebBookSearchResult } from '../lib/types';

export const SourcesTab: React.FC = () => {
  const {
    presets,
    webSources,
    localPrefs,
    addWebSource,
    deleteWebSource,
    downloadFromHttpsUrl,
    openSandboxedSourceBrowser,
    pushToast,
  } = useLiseuseStore();

  const isInternetArchiveEnabled = localPrefs.readerPreferences.isInternetArchiveEnabled;

  // Internet Archive search state
  const [iaQuery, setIaQuery] = useState('');
  const [iaFrenchOnly, setIaFrenchOnly] = useState(true);
  const [iaSearching, setIaSearching] = useState(false);
  const [iaResults, setIaResults] = useState<WebBookSearchResult[]>([]);
  const [resolvedOptions, setResolvedOptions] = useState<Record<string, WebBookDownloadOption[]>>({});
  const [loadingOptionsId, setLoadingOptionsId] = useState<string | null>(null);
  const [downloadingUrl, setDownloadingUrl] = useState<string | null>(null);

  // Direct HTTPS URL import state
  const [directUrl, setDirectUrl] = useState('');
  const [directTitle, setDirectTitle] = useState('');
  const [importingDirect, setImportingDirect] = useState(false);

  // Custom source form state
  const [newSourceName, setNewSourceName] = useState('');
  const [newSourceUrl, setNewSourceUrl] = useState('');
  const [newSourceHosts, setNewSourceHosts] = useState('');
  const [addingSource, setAddingSource] = useState(false);

  const handleIaSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!iaQuery.trim()) {
      return;
    }
    setIaSearching(true);
    try {
      const results = await getBridge().searchInternetArchive({
        query: iaQuery.trim(),
        frenchOnly: iaFrenchOnly,
        rows: 15,
      });
      setIaResults(results);
      if (results.length === 0) {
        pushToast('Aucun ouvrage sans DRM trouvé pour cette recherche.', 'info');
      }
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setIaSearching(false);
    }
  };

  const handleResolveIaOptions = async (identifier: string) => {
    setLoadingOptionsId(identifier);
    try {
      const options = await getBridge().resolveInternetArchiveOptions({ identifier });
      setResolvedOptions((prev) => ({ ...prev, [identifier]: options }));
      if (options.length === 0) {
        pushToast('Aucun format EPUB ou PDF sans DRM disponible pour cet ouvrage.', 'info');
      }
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setLoadingOptionsId(null);
    }
  };

  const handleDownloadOption = async (opt: WebBookDownloadOption, suggestedTitle: string) => {
    setDownloadingUrl(opt.url);
    try {
      await downloadFromHttpsUrl({
        url: opt.url,
        allowedHosts: ['archive.org'],
        suggestedTitle,
      });
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setDownloadingUrl(null);
    }
  };

  const handleDirectDownload = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!directUrl.trim()) {
      return;
    }
    setImportingDirect(true);
    try {
      await downloadFromHttpsUrl({
        url: directUrl.trim(),
        suggestedTitle: directTitle.trim() || undefined,
      });
      setDirectUrl('');
      setDirectTitle('');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setImportingDirect(false);
    }
  };

  const handleAddCustomSource = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newSourceName.trim() || !newSourceUrl.trim()) {
      return;
    }
    setAddingSource(true);
    try {
      const hosts = newSourceHosts
        .split(/[\s,;]+/)
        .map((h) => h.trim())
        .filter(Boolean);
      await addWebSource({
        name: newSourceName.trim(),
        baseUrlString: newSourceUrl.trim(),
        allowedHosts: hosts,
      });
      setNewSourceName('');
      setNewSourceUrl('');
      setNewSourceHosts('');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setAddingSource(false);
    }
  };

  return (
    <section id="panel-sources" role="tabpanel" aria-labelledby="tab-sources">
      <header className="page-header">
        <div>
          <h1 className="page-title">Sources</h1>
          <p className="page-subtitle">
            Bibliothèques francophones libres, import HTTPS direct et navigation isolée sans cookies
          </p>
        </div>
      </header>

      <div style={{ display: 'flex', flexDirection: 'column', gap: 20 }}>
        {/* Internet Archive built-in search */}
        {isInternetArchiveEnabled && (
          <div className="glass-card" style={{ padding: '20px 22px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 12, gap: 10, flexWrap: 'wrap' }}>
              <div>
                <div className="section-kicker">Catalogue intégré</div>
                <h2 style={{ margin: '4px 0 0', fontSize: 18 }}>Internet Archive (sans DRM)</h2>
              </div>
              <label style={{ display: 'inline-flex', alignItems: 'center', gap: 8, fontSize: 13 }}>
                <input
                  type="checkbox"
                  checked={iaFrenchOnly}
                  onChange={(e) => setIaFrenchOnly(e.target.checked)}
                />
                Français uniquement
              </label>
            </div>

            <form onSubmit={(e) => void handleIaSearch(e)} style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
              <input
                className="input"
                style={{ flex: '1 1 260px' }}
                placeholder="Ex. Victor Hugo, Jules Verne, Balzac…"
                aria-label="Rechercher sur Internet Archive"
                value={iaQuery}
                onChange={(e) => setIaQuery(e.target.value)}
              />
              <button type="submit" className="btn btn-primary" disabled={iaSearching}>
                <Search size={15} />
                {iaSearching ? 'Recherche…' : 'Rechercher'}
              </button>
            </form>

            {iaResults.length > 0 && (
              <div style={{ marginTop: 14, display: 'flex', flexDirection: 'column', gap: 10 }}>
                {iaResults.map((item) => {
                  const opts = resolvedOptions[item.id];
                  return (
                    <div
                      key={item.id}
                      style={{
                        padding: '12px 14px',
                        borderRadius: 14,
                        background: 'var(--glass-subtle-bg)',
                        display: 'flex',
                        flexDirection: 'column',
                        gap: 8,
                      }}
                    >
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
                        <div>
                          <div style={{ fontWeight: 700, fontSize: 14.5 }}>{item.title}</div>
                          <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                            {[item.author, item.year, item.language].filter(Boolean).join(' · ')}
                          </div>
                        </div>
                        {!opts && (
                          <button
                            type="button"
                            className="btn"
                            disabled={loadingOptionsId === item.id}
                            onClick={() => void handleResolveIaOptions(item.id)}
                          >
                            <Download size={14} />
                            {loadingOptionsId === item.id ? 'Vérification…' : 'Voir les formats'}
                          </button>
                        )}
                      </div>
                      {opts && (
                        <div className="pill-row">
                          {opts.map((opt) => (
                            <button
                              key={opt.url}
                              type="button"
                              className="btn btn-primary"
                              style={{ padding: '6px 12px', fontSize: 12.5 }}
                              disabled={downloadingUrl === opt.url}
                              onClick={() => void handleDownloadOption(opt, item.title)}
                            >
                              <Download size={13} />
                              {downloadingUrl === opt.url
                                ? 'Import…'
                                : `${opt.format.toUpperCase()}${opt.fileSizeBytes ? ` (${formatFileSizeFr(opt.fileSizeBytes)})` : ''}`}
                            </button>
                          ))}
                        </div>
                      )}
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        )}

        {/* Direct HTTPS URL Import */}
        <div className="glass-card" style={{ padding: '20px 22px' }}>
          <div className="section-kicker">Import direct sécurisé</div>
          <h2 style={{ margin: '4px 0 8px', fontSize: 18 }}>Télécharger depuis une URL HTTPS</h2>
          <p style={{ margin: '0 0 12px', fontSize: 13.5, color: 'var(--text-secondary)' }}>
            Vérifie le protocole HTTPS, les adresses publiques et les octets magiques PDF/EPUB avant
            chiffrement dans votre coffre.
          </p>
          <form onSubmit={(e) => void handleDirectDownload(e)} style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
            <input
              className="input"
              style={{ flex: '2 1 280px' }}
              type="url"
              placeholder="https://exemple.fr/livre.epub"
              aria-label="URL HTTPS directe du livre"
              value={directUrl}
              onChange={(e) => setDirectUrl(e.target.value)}
              required
            />
            <input
              className="input"
              style={{ flex: '1 1 180px' }}
              placeholder="Titre suggéré (optionnel)"
              aria-label="Titre suggéré"
              value={directTitle}
              onChange={(e) => setDirectTitle(e.target.value)}
            />
            <button type="submit" className="btn btn-primary" disabled={importingDirect}>
              <Link2 size={15} />
              {importingDirect ? 'Téléchargement…' : 'Importer'}
            </button>
          </form>
        </div>

        {/* 5 Recommended French Public-Domain Presets */}
        <div className="glass-card" style={{ padding: '20px 22px' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 4 }}>
            <ShieldCheck size={16} style={{ color: 'var(--accent-fill)' }} />
            <span className="section-kicker">Domaine public francophone</span>
          </div>
          <h2 style={{ margin: '0 0 14px', fontSize: 18 }}>Bibliothèques recommandées</h2>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fill, minmax(280px, 1fr))', gap: 12 }}>
            {presets.map((preset) => (
              <div
                key={preset.id}
                style={{
                  padding: '14px 16px',
                  borderRadius: 16,
                  background: 'var(--glass-subtle-bg)',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 8,
                }}
              >
                <div style={{ fontWeight: 700, fontSize: 14.5 }}>{preset.name}</div>
                <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)', lineHeight: 1.45, flex: 1 }}>
                  {preset.shortDescription}
                </p>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, marginTop: 4 }}>
                  <span style={{ fontSize: 11.5, color: 'var(--text-secondary)' }}>
                    {preset.allowedHosts[0]}
                  </span>
                  <button
                    type="button"
                    className="btn"
                    style={{ padding: '6px 12px', fontSize: 12.5 }}
                    onClick={() => void openSandboxedSourceBrowser(preset.id)}
                  >
                    <ExternalLink size={13} />
                    Ouvrir
                  </button>
                </div>
              </div>
            ))}
          </div>
        </div>

        {/* Custom Authorized HTTPS Sources */}
        <div className="glass-card" style={{ padding: '20px 22px' }}>
          <div className="section-kicker">Sources personnalisées (synchronisées)</div>
          <h2 style={{ margin: '4px 0 12px', fontSize: 18 }}>Mes sources HTTPS autorisées</h2>

          <form
            onSubmit={(e) => void handleAddCustomSource(e)}
            style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))', gap: 10, marginBottom: 16 }}
          >
            <input
              className="input"
              placeholder="Nom (ex. Projet Gutenberg)"
              aria-label="Nom de la source personnalisée"
              value={newSourceName}
              onChange={(e) => setNewSourceName(e.target.value)}
              required
            />
            <input
              className="input"
              type="url"
              placeholder="https://www.gutenberg.org"
              aria-label="URL HTTPS de la source"
              value={newSourceUrl}
              onChange={(e) => setNewSourceUrl(e.target.value)}
              required
            />
            <input
              className="input"
              placeholder="Domaines autorisés (optionnel, séparés par virgule)"
              aria-label="Domaines autorisés"
              value={newSourceHosts}
              onChange={(e) => setNewSourceHosts(e.target.value)}
            />
            <button type="submit" className="btn btn-primary" disabled={addingSource}>
              <Plus size={15} />
              Ajouter une source
            </button>
          </form>

          {webSources.length === 0 ? (
            <p style={{ margin: 0, fontSize: 13.5, color: 'var(--text-secondary)' }}>
              Aucune source personnalisée ajoutée.
            </p>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
              {webSources.map((src) => (
                <div
                  key={src.id}
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: 12,
                    padding: '10px 14px',
                    borderRadius: 14,
                    background: 'var(--glass-subtle-bg)',
                    flexWrap: 'wrap',
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
                    <Globe size={16} style={{ color: 'var(--accent-fill)', flexShrink: 0 }} />
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 700, fontSize: 14 }}>{src.name}</div>
                      <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                        {src.baseURLString} · Hôtes : {src.allowedHosts.join(', ')}
                      </div>
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 8 }}>
                    <button
                      type="button"
                      className="btn"
                      style={{ padding: '6px 12px', fontSize: 12.5 }}
                      onClick={() => void openSandboxedSourceBrowser(src.id)}
                    >
                      <ExternalLink size={13} />
                      Navigateur isolé
                    </button>
                    <button
                      type="button"
                      className="btn btn-destructive btn-icon"
                      aria-label={`Supprimer la source ${src.name}`}
                      onClick={() => void deleteWebSource(src.id)}
                    >
                      <Trash2 size={14} />
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </section>
  );
};
