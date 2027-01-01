import React, { useState } from 'react';
import { AlertTriangle, RotateCcw, Smartphone, Monitor, X } from 'lucide-react';
import { formatTimestampFr, statusLabelFr } from '../lib/libraryHelpers';
import { useLiseuseStore } from '../lib/useLiseuseStore';
import type { Book, BookView, ProgressSnapshot } from '../lib/types';

interface ReaderSyncOverlaysProps {
  book: BookView;
  onBookPositionApplied: (updatedBook: Book) => void;
}

function describePosition(book: BookView, snap: ProgressSnapshot): string {
  if (book.format === 'pdf') {
    return `Page ${snap.currentPageIndex + 1} (${snap.progressPercent} %)`;
  }
  const pct = Math.round(snap.chapterProgressFraction * 100);
  return `Chapitre ${snap.currentChapterIndex + 1} · ${pct} % (${snap.progressPercent} % total)`;
}

export const ReaderSyncOverlays: React.FC<ReaderSyncOverlaysProps> = ({
  book,
  onBookPositionApplied,
}) => {
  const { revertRemoteJump, resolveReadingConflict } = useLiseuseStore();
  const [dismissedRevertKey, setDismissedRevertKey] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const pendingRevert = book.pendingRevert;
  const revertKey = pendingRevert
    ? `${pendingRevert.bookId}:${pendingRevert.appliedRemoteRevision}`
    : null;
  const showRevertToast = Boolean(pendingRevert && dismissedRevertKey !== revertKey);
  const conflict = book.conflict;

  const handleRevert = async () => {
    setBusy(true);
    try {
      const updated = await revertRemoteJump(book.id);
      if (updated) {
        onBookPositionApplied(updated);
      }
    } finally {
      setBusy(false);
    }
  };

  const handleResolveConflict = async (choice: 'local' | 'remote') => {
    setBusy(true);
    try {
      const updated = await resolveReadingConflict(book.id, choice);
      if (updated) {
        onBookPositionApplied(updated);
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      {showRevertToast && pendingRevert && (
        <div
          className="sync-revert-toast reader-glass-surface"
          role="status"
          aria-live="polite"
          data-testid="sync-revert-toast"
        >
          <div style={{ flex: 1, fontSize: 13.5, lineHeight: 1.35 }}>
            <strong>Repris depuis {pendingRevert.remoteDeviceName}</strong>
          </div>
          <button
            type="button"
            className="btn btn-primary"
            style={{ padding: '6px 12px', fontSize: 12.5 }}
            disabled={busy}
            onClick={() => void handleRevert()}
          >
            <RotateCcw size={14} />
            Revenir
          </button>
          <button
            type="button"
            className="btn btn-ghost btn-icon"
            style={{ width: 28, height: 28, padding: 4 }}
            aria-label="Fermer la notification"
            onClick={() => setDismissedRevertKey(revertKey)}
          >
            <X size={14} />
          </button>
        </div>
      )}

      {conflict && (
        <div
          className="sync-conflict-banner reader-glass-surface"
          role="alert"
          data-testid="sync-conflict-banner"
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
            <AlertTriangle size={18} style={{ color: 'var(--accent-fill)', flexShrink: 0 }} />
            <div style={{ flex: 1 }}>
              <strong style={{ fontSize: 14 }}>
                Conflit de progression détecté entre deux appareils
              </strong>
              <div className="reader-hud-muted" style={{ fontSize: 12.5 }}>
                Deux lectures hors ligne ont divergé. Choisissez la position à conserver sur tous vos
                appareils :
              </div>
            </div>
          </div>

          <div className="sync-conflict-grid">
            <div
              className="glass-card"
              style={{ padding: '12px 14px', borderRadius: 14, display: 'flex', flexDirection: 'column', gap: 6 }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13, fontWeight: 700 }}>
                <Monitor size={15} />
                <span>Cet appareil ({conflict.local.deviceName})</span>
              </div>
              <div style={{ fontSize: 13 }}>{describePosition(book, conflict.local)}</div>
              <div className="reader-hud-muted" style={{ fontSize: 12 }}>
                Statut : {statusLabelFr(conflict.local.status)} ·{' '}
                {formatTimestampFr(conflict.local.updatedAt)}
              </div>
              <button
                type="button"
                className="btn"
                style={{ marginTop: 4 }}
                disabled={busy}
                onClick={() => void handleResolveConflict('local')}
              >
                Garder cette position ({conflict.local.deviceName})
              </button>
            </div>

            <div
              className="glass-card"
              style={{ padding: '12px 14px', borderRadius: 14, display: 'flex', flexDirection: 'column', gap: 6 }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13, fontWeight: 700 }}>
                <Smartphone size={15} />
                <span>Appareil distant ({conflict.remote.deviceName})</span>
              </div>
              <div style={{ fontSize: 13 }}>{describePosition(book, conflict.remote)}</div>
              <div className="reader-hud-muted" style={{ fontSize: 12 }}>
                Statut : {statusLabelFr(conflict.remote.status)} ·{' '}
                {formatTimestampFr(conflict.remote.updatedAt)}
              </div>
              <button
                type="button"
                className="btn btn-primary"
                style={{ marginTop: 4 }}
                disabled={busy}
                onClick={() => void handleResolveConflict('remote')}
              >
                Utiliser {conflict.remote.deviceName}
              </button>
            </div>
          </div>
        </div>
      )}
    </>
  );
};
