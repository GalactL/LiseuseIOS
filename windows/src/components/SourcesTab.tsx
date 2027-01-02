import React, { useState } from 'react';
import {
  Download,
  ExternalLink,
  Globe,
  Link2,
  Plus,
  Search,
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
        pushToast('Aucun ouvrage trouvé.', 'info');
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
        pushToast('Aucun format EPUB ou PDF disponible.', 'info');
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
        <h1 className="page-title">Sources</h1>
      </header>

      <div style={{ display: 'flex', flexDirection: 'column', gap: 22, maxWidth: 820 }}>
        {/* Direct HTTPS URL Import */}
        <div className="glass-card" style={{ padding: '20px 22px' }}>
          <h2 className="editorial-heading" style={{ margin: '0 0 12px', fontSize: 18 }}>
            Import par lien HTTPS
          </h2>
          <form onSubmit={(e) => void handleDirectDownload(e)} style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
            <input
              className="input"
              style={{ flex: '2 1 260px' }}
              type="url"
              placeholder="https://exemple.fr/livre.epub"
              aria-label="URL HTTPS directe du livre"
              value={directUrl}
              onChange={(e) => setDirectUrl(e.target.value)}
              required
            />
            <input
              className="input"
              style={{ flex: '1 1 160px' }}
              placeholder="Titre (optionnel)"
              aria-label="Titre suggéré"
              value={directTitle}
              onChange={(e) => setDirectTitle(e.target.value)}
            />
            <button type="submit" className="btn btn-primary" disabled={importingDirect}>
              <Link2 size={15} />
              {importingDirect ? 'Import…' : 'Importer'}
            </button>
          </form>
        </div>

        {/* Internet Archive built-in search */}
        {isInternetArchiveEnabled && (
          <div className="glass-card" style={{ padding: '20px 22px' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 12, gap: 10, flexWrap: 'wrap' }}>
              <h2 className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
                Internet Archive (sans DRM)
              </h2>
              <label style={{ display: 'inline-flex', alignItems: 'center', gap: 10, fontSize: 13.5, cursor: 'pointer' }}>
                <span style={{ color: 'var(--text-secondary)' }}>Français uniquement</span>
                <input
                  type="checkbox"
                  className="ios-switch-input"
                  checked={iaFrenchOnly}
                  onChange={(e) => setIaFrenchOnly(e.target.checked)}
                />
              </label>
            </div>

            <form onSubmit={(e) => void handleIaSearch(e)} style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
              <input
                className="input"
                style={{ flex: '1 1 260px' }}
                placeholder="Titre ou auteur…"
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
              <div className="grouped-list" style={{ marginTop: 14 }}>
                {iaResults.map((item) => {
                  const opts = resolvedOptions[item.id];
                  return (
                    <div key={item.id} className="grouped-row" style={{ flexDirection: 'column', alignItems: 'stretch', gap: 8 }}>
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
                        <div>
                          <div className="editorial-heading" style={{ fontSize: 15 }}>{item.title}</div>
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
                            {loadingOptionsId === item.id ? 'Vérification…' : 'Formats'}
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
                              style={{ minHeight: 34, padding: '5px 12px', fontSize: 12.5 }}
                              disabled={downloadingUrl === opt.url}
                              onClick={() => void handleDownloadOption(opt, item.title)}
                            >
                              <Download size={13} />
                              {downloadingUrl === opt.url
                                ? 'Import…'
                                : `${opt.format.toUpperCase()}${opt.fileSizeBytes ? ` · ${formatFileSizeFr(opt.fileSizeBytes)}` : ''}`}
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

        {/* Recommended French Public-Domain Presets (clean iOS grouped rows) */}
        <div>
          <div className="section-label">Domaine public francophone</div>
          <div className="glass-card" style={{ padding: '10px 20px' }}>
            <div className="grouped-list">
              {presets.map((preset) => (
                <div key={preset.id} className="grouped-row">
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 600, fontSize: 14.5 }}>{preset.name}</div>
                    <div style={{ fontSize: 12.5, color: 'var(--text-secondary)', marginTop: 2 }}>
                      {preset.allowedHosts[0]}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="btn"
                    onClick={() => void openSandboxedSourceBrowser(preset.id)}
                  >
                    <ExternalLink size={14} />
                    Ouvrir
                  </button>
                </div>
              ))}
            </div>
          </div>
        </div>

        {/* Custom Authorized HTTPS Sources */}
        <div>
          <div className="section-label">Sites autorisés</div>
          <div className="glass-card" style={{ padding: '18px 20px' }}>
            <form
              onSubmit={(e) => void handleAddCustomSource(e)}
              style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(170px, 1fr))', gap: 10, marginBottom: webSources.length > 0 ? 14 : 0 }}
            >
              <input
                className="input"
                placeholder="Nom"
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
                placeholder="Domaines (optionnel)"
                aria-label="Domaines autorisés"
                value={newSourceHosts}
                onChange={(e) => setNewSourceHosts(e.target.value)}
              />
              <button type="submit" className="btn btn-primary" disabled={addingSource}>
                <Plus size={15} />
                Ajouter
              </button>
            </form>

            {webSources.length > 0 && (
              <div className="grouped-list">
                {webSources.map((src) => (
                  <div key={src.id} className="grouped-row">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
                      <Globe size={16} style={{ color: 'var(--accent-fill)', flexShrink: 0 }} />
                      <div style={{ minWidth: 0 }}>
                        <div style={{ fontWeight: 600, fontSize: 14 }}>{src.name}</div>
                        <div style={{ fontSize: 12.5, color: 'var(--text-secondary)' }}>
                          {src.allowedHosts.join(', ')}
                        </div>
                      </div>
                    </div>
                    <div style={{ display: 'flex', gap: 6 }}>
                      <button
                        type="button"
                        className="btn"
                        onClick={() => void openSandboxedSourceBrowser(src.id)}
                      >
                        <ExternalLink size={14} />
                        Ouvrir
                      </button>
                      <button
                        type="button"
                        className="btn btn-destructive btn-icon"
                        aria-label={`Supprimer la source ${src.name}`}
                        onClick={() => void deleteWebSource(src.id)}
                      >
                        <Trash2 size={15} />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>
      </div>
    </section>
  );
};
