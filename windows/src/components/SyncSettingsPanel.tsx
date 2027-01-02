import React, { useEffect, useRef, useState } from 'react';
import QRCode from 'qrcode';
import {
  AlertTriangle,
  Check,
  Cloud,
  Copy,
  KeyRound,
  Link2,
  QrCode,
  RefreshCw,
  ShieldAlert,
  Unlink,
  X,
} from 'lucide-react';
import { getBridge } from '../lib/bridge';
import { formatTimestampFr } from '../lib/libraryHelpers';
import { useDialogFocusTrap } from '../lib/useDialogFocusTrap';
import { useLiseuseStore } from '../lib/useLiseuseStore';

export const SyncSettingsPanel: React.FC = () => {
  const {
    syncStatus,
    setupSync,
    pairFromUri,
    syncNow,
    disconnectSync,
    resetRemoteVault,
    pushToast,
  } = useLiseuseStore();

  const qrModalRef = useRef<HTMLDivElement | null>(null);
  const disconnectModalRef = useRef<HTMLDivElement | null>(null);
  const resetModalRef = useRef<HTMLDivElement | null>(null);

  // Unconfigured setup state
  const [setupMode, setSetupMode] = useState<'manual' | 'uri'>('manual');
  const [serverUrl, setServerUrl] = useState('');
  const [accessToken, setAccessToken] = useState('');
  const [syncSecretKey, setSyncSecretKey] = useState('');
  const [deviceName, setDeviceName] = useState(syncStatus.deviceName || 'PC Windows');
  const [pairingUriInput, setPairingUriInput] = useState('');
  const [formError, setFormError] = useState<string | null>(null);
  const [copiedKey, setCopiedKey] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  // Configured QR / Disconnect / Reset modals
  const [qrStep, setQrStep] = useState<'closed' | 'confirm' | 'shown'>('closed');
  const [qrDataUrl, setQrDataUrl] = useState<string | null>(null);
  const [qrUri, setQrUri] = useState<string | null>(null);
  const [confirmDisconnect, setConfirmDisconnect] = useState(false);
  const [resetStep, setResetStep] = useState<0 | 1 | 2>(0);
  const [resetConfirmText, setResetConfirmText] = useState('');

  useDialogFocusTrap(qrModalRef, qrStep !== 'closed');
  useDialogFocusTrap(disconnectModalRef, confirmDisconnect);
  useDialogFocusTrap(resetModalRef, resetStep > 0);

  useEffect(() => {
    if (qrStep === 'closed' && !confirmDisconnect && resetStep === 0) {
      return;
    }
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') {
        return;
      }
      if (qrStep !== 'closed') {
        e.preventDefault();
        setQrStep('closed');
        setQrDataUrl(null);
        setQrUri(null);
      } else if (confirmDisconnect) {
        e.preventDefault();
        setConfirmDisconnect(false);
      } else if (resetStep > 0) {
        e.preventDefault();
        setResetStep(0);
        setResetConfirmText('');
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [confirmDisconnect, qrStep, resetStep]);

  const handleGenerateKey = async () => {
    try {
      const generated = await getBridge().generateSyncSecretKey();
      setSyncSecretKey(generated);
      setCopiedKey(false);
    } catch (err) {
      setFormError(err instanceof Error ? err.message : String(err));
    }
  };

  const handleCopyText = async (text: string, onDone?: () => void) => {
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
      }
      onDone?.();
      pushToast('Copié.', 'success');
    } catch {
      pushToast('Impossible de copier automatiquement.', 'error');
    }
  };

  const handleManualSetup = async (e: React.FormEvent) => {
    e.preventDefault();
    setFormError(null);
    const trimmedUrl = serverUrl.trim();
    if (!trimmedUrl.startsWith('https://')) {
      setFormError("L'URL du serveur doit commencer par https://.");
      return;
    }
    if (!accessToken.trim()) {
      setFormError("Le jeton d'accès serveur est obligatoire.");
      return;
    }
    if (syncSecretKey.trim().length < 16) {
      setFormError('La clé secrète doit contenir au moins 16 caractères.');
      return;
    }

    setSubmitting(true);
    try {
      await setupSync({
        serverUrl: trimmedUrl,
        accessToken: accessToken.trim(),
        syncSecretKey: syncSecretKey.trim(),
        deviceName: deviceName.trim() || undefined,
      });
    } catch (err) {
      setFormError(err instanceof Error ? err.message : String(err));
    } finally {
      setSubmitting(false);
    }
  };

  const handlePairUri = async (e: React.FormEvent) => {
    e.preventDefault();
    setFormError(null);
    if (!pairingUriInput.trim().startsWith('liseuse-sync://pair')) {
      setFormError('Collez un lien commençant par liseuse-sync://pair…');
      return;
    }
    setSubmitting(true);
    try {
      await pairFromUri(pairingUriInput.trim(), deviceName.trim() || undefined);
      setPairingUriInput('');
    } catch (err) {
      setFormError(err instanceof Error ? err.message : String(err));
    } finally {
      setSubmitting(false);
    }
  };

  const handleRevealQr = async () => {
    try {
      const bundle = await getBridge().getPairingBundle();
      const dataUrl = await QRCode.toDataURL(bundle.uri, {
        width: 240,
        margin: 2,
        errorCorrectionLevel: 'M',
      });
      setQrUri(bundle.uri);
      setQrDataUrl(dataUrl);
      setQrStep('shown');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
      setQrStep('closed');
    }
  };

  const handleConfirmReset = async () => {
    setSubmitting(true);
    try {
      await resetRemoteVault();
      setResetStep(0);
      setResetConfirmText('');
    } catch (err) {
      pushToast(err instanceof Error ? err.message : String(err), 'error');
    } finally {
      setSubmitting(false);
    }
  };

  if (!syncStatus.isConfigured) {
    return (
      <div className="settings-group" style={{ gridColumn: '1 / -1' }} data-testid="sync-settings-unconfigured">
        <div className="section-label">Synchronisation</div>
        <div className="glass-card settings-section">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
            <h2 className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
              Serveur personnel
            </h2>

            <div className="segmented-control" role="group" aria-label="Mode de configuration">
              <button
                type="button"
                className="segmented-btn"
                aria-pressed={setupMode === 'manual'}
                onClick={() => {
                  setSetupMode('manual');
                  setFormError(null);
                }}
              >
                Manuelle
              </button>
              <button
                type="button"
                className="segmented-btn"
                aria-pressed={setupMode === 'uri'}
                onClick={() => {
                  setSetupMode('uri');
                  setFormError(null);
                }}
              >
                Code de jumelage
              </button>
            </div>
          </div>

          {formError && (
            <div
              role="alert"
              style={{
                padding: '10px 14px',
                borderRadius: 12,
                background: 'var(--destructive-tint-bg)',
                color: 'var(--destructive)',
                fontSize: 13.5,
                fontWeight: 600,
              }}
            >
              {formError}
            </div>
          )}

          {setupMode === 'manual' ? (
            <form onSubmit={(e) => void handleManualSetup(e)} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))', gap: 12 }}>
                <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Adresse HTTPS du serveur</span>
                  <input
                    className="input"
                    type="url"
                    placeholder="https://sync.mon-domaine.fr"
                    value={serverUrl}
                    onChange={(e) => setServerUrl(e.target.value)}
                    required
                  />
                </label>

                <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Nom de cet appareil</span>
                  <input
                    className="input"
                    value={deviceName}
                    onChange={(e) => setDeviceName(e.target.value)}
                    placeholder="PC Windows"
                  />
                </label>
              </div>

              <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>Jeton d’accès serveur</span>
                <input
                  className="input"
                  type="password"
                  placeholder="Jeton configuré sur votre serveur"
                  value={accessToken}
                  onChange={(e) => setAccessToken(e.target.value)}
                  required
                />
              </label>

              <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                  <span style={{ color: 'var(--text-secondary)' }}>Clé secrète de chiffrement</span>
                  <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                    <input
                      className="input"
                      style={{ flex: '1 1 240px', fontFamily: 'monospace' }}
                      placeholder="Générez ou collez votre clé secrète"
                      value={syncSecretKey}
                      onChange={(e) => setSyncSecretKey(e.target.value)}
                      required
                    />
                    <button type="button" className="btn" onClick={() => void handleGenerateKey()}>
                      <KeyRound size={15} />
                      Générer une clé sécurisée
                    </button>
                    {syncSecretKey && (
                      <button
                        type="button"
                        className="btn"
                        onClick={() => void handleCopyText(syncSecretKey, () => setCopiedKey(true))}
                      >
                        {copiedKey ? <Check size={15} /> : <Copy size={15} />}
                        {copiedKey ? 'Copiée' : 'Copier'}
                      </button>
                    )}
                  </div>
                </label>

                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: 8,
                    fontSize: 12.5,
                    color: 'var(--text-secondary)',
                  }}
                >
                  <ShieldAlert size={15} style={{ color: 'var(--bookmark-gold)', flexShrink: 0 }} />
                  <span>Conservez cette clé : elle ne peut pas être récupérée depuis le serveur.</span>
                </div>
              </div>

              <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
                <button type="submit" className="btn btn-primary" disabled={submitting}>
                  <Cloud size={15} />
                  {submitting ? 'Connexion…' : 'Activer'}
                </button>
              </div>
            </form>
          ) : (
            <form onSubmit={(e) => void handlePairUri(e)} style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
              <label style={{ display: 'flex', flexDirection: 'column', gap: 4, fontSize: 13 }}>
                <span style={{ color: 'var(--text-secondary)' }}>Lien de jumelage</span>
                <textarea
                  className="textarea"
                  rows={3}
                  style={{ fontFamily: 'monospace', fontSize: 12.5 }}
                  placeholder="liseuse-sync://pair?v=1&payload=..."
                  value={pairingUriInput}
                  onChange={(e) => setPairingUriInput(e.target.value)}
                  required
                />
              </label>
              <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
                <button type="submit" className="btn btn-primary" disabled={submitting}>
                  <Link2 size={15} />
                  {submitting ? 'Jumelage…' : 'Relier cet appareil'}
                </button>
              </div>
            </form>
          )}
        </div>
      </div>
    );
  }

  return (
    <div className="settings-group" style={{ gridColumn: '1 / -1' }} data-testid="sync-settings-configured">
      <div className="section-label">Synchronisation</div>
      <div className="glass-card settings-section">
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}>
          <h2 className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
            {syncStatus.serverUrl}
          </h2>

          <button
            type="button"
            className="btn btn-primary"
            disabled={syncStatus.isSyncing}
            onClick={() => void syncNow(false)}
          >
            <RefreshCw size={15} />
            {syncStatus.isSyncing ? 'Synchronisation…' : 'Synchroniser'}
          </button>
        </div>

        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(160px, 1fr))',
            gap: 12,
            paddingTop: 4,
            fontSize: 13,
          }}
        >
          <div>
            <div style={{ color: 'var(--text-secondary)', fontSize: 12 }}>Appareil</div>
            <strong>{syncStatus.deviceName}</strong>
          </div>
          <div>
            <div style={{ color: 'var(--text-secondary)', fontSize: 12 }}>Dernière synchro</div>
            <strong>{formatTimestampFr(syncStatus.lastSyncedAt)}</strong>
          </div>
          <div>
            <div style={{ color: 'var(--text-secondary)', fontSize: 12 }}>En attente</div>
            <strong style={{ fontVariantNumeric: 'tabular-nums' }}>{syncStatus.pendingChangesCount}</strong>
          </div>
          <div>
            <div style={{ color: 'var(--text-secondary)', fontSize: 12 }}>Conflits</div>
            <strong
              style={{
                fontVariantNumeric: 'tabular-nums',
                color: syncStatus.unresolvedConflictsCount > 0 ? 'var(--destructive)' : undefined,
              }}
            >
              {syncStatus.unresolvedConflictsCount}
            </strong>
          </div>
        </div>

        {syncStatus.lastError && (
          <div
            role="alert"
            style={{
              padding: '10px 14px',
              borderRadius: 12,
              background: 'var(--destructive-tint-bg)',
              color: 'var(--destructive)',
              fontSize: 13,
            }}
          >
            {syncStatus.lastError}
          </div>
        )}

        <hr className="hairline-divider" />

        <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
          <button type="button" className="btn" onClick={() => setQrStep('confirm')}>
            <QrCode size={15} />
            Afficher le QR code de jumelage
          </button>

          <button type="button" className="btn" onClick={() => setConfirmDisconnect(true)}>
            <Unlink size={15} />
            Déconnecter
          </button>

          <button
            type="button"
            className="btn btn-destructive"
            onClick={() => setResetStep(1)}
          >
            <AlertTriangle size={15} />
            Réinitialiser le coffre distant
          </button>
        </div>

        {/* QR Code Confirmation & Display Modal */}
        {qrStep !== 'closed' && (
          <div
            className="modal-scrim"
            role="dialog"
            aria-modal="true"
            aria-labelledby="qr-modal-title"
            data-testid="qr-pairing-modal"
            onClick={(e) => {
              if (e.target === e.currentTarget) {
                setQrStep('closed');
                setQrDataUrl(null);
                setQrUri(null);
              }
            }}
          >
            <div
              ref={qrModalRef}
              tabIndex={-1}
              className="glass-sheet modal-dialog"
              style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <h3 id="qr-modal-title" className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
                  Jumeler un appareil
                </h3>
                <button
                  type="button"
                  className="btn btn-ghost btn-icon"
                  aria-label="Fermer"
                  onClick={() => {
                    setQrStep('closed');
                    setQrDataUrl(null);
                    setQrUri(null);
                  }}
                >
                  <X size={18} />
                </button>
              </div>

              {qrStep === 'confirm' ? (
                <>
                  <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
                    Ce QR code inclut votre <strong>clé secrète de chiffrement</strong>. Vérifiez que
                    votre écran est à l’abri des regards.
                  </p>
                  <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10 }}>
                    <button type="button" className="btn" onClick={() => setQrStep('closed')}>
                      Annuler
                    </button>
                    <button type="button" className="btn btn-primary" onClick={() => void handleRevealQr()}>
                      Confirmer et afficher le QR code
                    </button>
                  </div>
                </>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 12 }}>
                  {qrDataUrl && (
                    <img
                      src={qrDataUrl}
                      alt="QR code de jumelage Liseuse"
                      style={{
                        width: 220,
                        height: 220,
                        borderRadius: 14,
                        background: 'var(--qr-surface-bg)',
                        padding: 8,
                      }}
                    />
                  )}
                  <p style={{ margin: 0, fontSize: 13, color: 'var(--text-secondary)', textAlign: 'center' }}>
                    Scannez depuis iOS ou copiez le lien pour Windows.
                  </p>
                  {qrUri && (
                    <button
                      type="button"
                      className="btn"
                      onClick={() => void handleCopyText(qrUri)}
                    >
                      <Copy size={14} />
                      Copier l’URI de jumelage
                    </button>
                  )}
                </div>
              )}
            </div>
          </div>
        )}

        {/* Disconnect confirmation */}
        {confirmDisconnect && (
          <div
            className="modal-scrim"
            role="dialog"
            aria-modal="true"
            aria-labelledby="disconnect-modal-title"
            onClick={(e) => {
              if (e.target === e.currentTarget) {
                setConfirmDisconnect(false);
              }
            }}
          >
            <div
              ref={disconnectModalRef}
              tabIndex={-1}
              className="glass-sheet modal-dialog"
              style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
            >
              <h3 id="disconnect-modal-title" className="editorial-heading" style={{ margin: 0, fontSize: 18 }}>
                Déconnecter cet appareil ?
              </h3>
              <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
                Vos livres téléchargés sur cet appareil restent intacts.
              </p>
              <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10 }}>
                <button type="button" className="btn" onClick={() => setConfirmDisconnect(false)}>
                  Annuler
                </button>
                <button
                  type="button"
                  className="btn btn-destructive-solid"
                  onClick={async () => {
                    await disconnectSync();
                    setConfirmDisconnect(false);
                  }}
                >
                  Déconnecter
                </button>
              </div>
            </div>
          </div>
        )}

        {/* Double confirmation for Reset Remote Vault */}
        {resetStep > 0 && (
          <div
            className="modal-scrim"
            role="dialog"
            aria-modal="true"
            aria-labelledby="reset-vault-modal-title"
          >
            <div
              ref={resetModalRef}
              tabIndex={-1}
              className="glass-sheet modal-dialog"
              style={{ display: 'flex', flexDirection: 'column', gap: 14 }}
            >
              <h3 id="reset-vault-modal-title" className="editorial-heading" style={{ margin: 0, fontSize: 18, color: 'var(--destructive)' }}>
                {resetStep === 1
                  ? 'Réinitialiser le coffre distant ?'
                  : 'Confirmation définitive'}
              </h3>
              {resetStep === 1 ? (
                <>
                  <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
                    Remplace les données distantes par celles de cet appareil. Les autres appareils
                    devront être rejumelés.
                  </p>
                  <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10 }}>
                    <button type="button" className="btn" onClick={() => setResetStep(0)}>
                      Annuler
                    </button>
                    <button type="button" className="btn btn-destructive" onClick={() => setResetStep(2)}>
                      Continuer
                    </button>
                  </div>
                </>
              ) : (
                <>
                  <p style={{ margin: 0, fontSize: 14, color: 'var(--text-secondary)', lineHeight: 1.45 }}>
                    Tapez <strong>REINITIALISER</strong> pour confirmer :
                  </p>
                  <input
                    className="input"
                    aria-label="Confirmation de réinitialisation (tapez REINITIALISER)"
                    value={resetConfirmText}
                    onChange={(e) => setResetConfirmText(e.target.value)}
                    placeholder="REINITIALISER"
                  />
                  <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10 }}>
                    <button
                      type="button"
                      className="btn"
                      onClick={() => {
                        setResetStep(0);
                        setResetConfirmText('');
                      }}
                    >
                      Annuler
                    </button>
                    <button
                      type="button"
                      className="btn btn-destructive-solid"
                      disabled={resetConfirmText.trim().toUpperCase() !== 'REINITIALISER' || submitting}
                      onClick={() => void handleConfirmReset()}
                    >
                      {submitting ? 'Réinitialisation…' : 'Réinitialiser'}
                    </button>
                  </div>
                </>
              )}
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
