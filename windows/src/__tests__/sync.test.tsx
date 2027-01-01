import '@testing-library/jest-dom/vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { demoBridge, setBridgeForTesting } from '../lib/bridge';

vi.mock('qrcode', () => ({
  default: {
    toDataURL: vi.fn(async () => 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAA'),
  },
}));

vi.mock('pdfjs-dist', () => ({
  GlobalWorkerOptions: { workerSrc: '' },
  getDocument: vi.fn(() => ({
    promise: Promise.resolve({
      numPages: 6,
      getOutline: async () => [],
      getPage: async () => ({
        getViewport: () => ({ width: 595, height: 842 }),
        render: () => ({ promise: Promise.resolve() }),
        getTextContent: async () => ({ items: [] }),
      }),
      destroy: async () => {},
    }),
  })),
}));

describe('Sync Settings & Reader Sync Overlays', () => {
  beforeEach(() => {
    demoBridge.reset();
    setBridgeForTesting(demoBridge);
    vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
  });

  afterEach(() => {
    cleanup();
    vi.restoreAllMocks();
    setBridgeForTesting(null);
  });

  it('requires explicit confirmation before displaying the pairing QR code', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    // Switch to Réglages tab
    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));

    const syncPanel = await screen.findByTestId('sync-settings-configured');
    expect(syncPanel).toHaveTextContent('https://sync.liseuse.exemple.fr');

    // Click QR button -> confirmation warning appears first (no QR image yet!)
    fireEvent.click(screen.getByRole('button', { name: /Afficher le QR code de jumelage/i }));
    const qrModal = await screen.findByTestId('qr-pairing-modal');
    expect(within(qrModal).queryByAltText(/QR code de jumelage/i)).not.toBeInTheDocument();
    expect(qrModal).toHaveTextContent(/clé secrète de chiffrement/i);

    // Confirm -> QR code image & copyable URI appear
    fireEvent.click(within(qrModal).getByRole('button', { name: /Confirmer et afficher le QR code/i }));
    expect(await within(qrModal).findByAltText(/QR code de jumelage/i)).toBeInTheDocument();
    expect(within(qrModal).getByRole('button', { name: /Copier l’URI de jumelage/i })).toBeInTheDocument();
  });

  it('validates HTTPS URL and secret key length on unconfigured Sync setup', async () => {
    await demoBridge.disconnectSync();
    render(<App />);
    await screen.findByTestId('books-grid');

    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));
    const setupPanel = await screen.findByTestId('sync-settings-unconfigured');

    // Enter plaintext HTTP URL -> rejected
    const urlInput = within(setupPanel).getByPlaceholderText(/https:\/\/sync\.mon-domaine\.fr/i);
    const tokenInput = within(setupPanel).getByPlaceholderText(/Jeton configuré/i);
    const keyInput = within(setupPanel).getByPlaceholderText(/Générez ou collez/i);

    fireEvent.change(urlInput, { target: { value: 'http://insecure.local' } });
    fireEvent.change(tokenInput, { target: { value: 'token-abc' } });
    fireEvent.change(keyInput, { target: { value: 'short' } });
    fireEvent.submit(urlInput.closest('form')!);

    expect(await within(setupPanel).findByRole('alert')).toHaveTextContent(/https:\/\//i);

    // Fix URL, generate key, and submit -> transitions to configured view
    fireEvent.change(urlInput, { target: { value: 'https://vps.liseuse.fr' } });
    fireEvent.click(within(setupPanel).getByRole('button', { name: /Générer une clé sécurisée/i }));
    await waitFor(() => {
      expect((keyInput as HTMLInputElement).value.length).toBeGreaterThanOrEqual(16);
    });
    fireEvent.submit(urlInput.closest('form')!);

    expect(await screen.findByTestId('sync-settings-configured')).toHaveTextContent(
      'https://vps.liseuse.fr'
    );
  });

  it('renders "Revenir" toast in EPUB reader and reverts remote jump on click', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    // Open "Les Misérables" (EPUB with pendingRevert from iPhone de Robin)
    const card = screen.getByTestId('book-card-11111111-1111-4111-8111-111111111101');
    fireEvent.click(within(card).getByRole('button', { name: /Ouvrir Les Misérables/i }));

    expect(await screen.findByTestId('epub-reader-view')).toBeInTheDocument();
    const revertToast = await screen.findByTestId('sync-revert-toast');
    expect(revertToast).toHaveTextContent(/Repris depuis iPhone de Robin/i);

    fireEvent.click(within(revertToast).getByRole('button', { name: /Revenir/i }));

    await waitFor(() => {
      expect(screen.queryByTestId('sync-revert-toast')).not.toBeInTheDocument();
    });
  });

  it('renders Conflict Choice Banner and resolves offline divergence cleanly', async () => {
    // Also test conflict resolution via ReaderSyncOverlays directly on an EPUB or PDF book
    render(<App />);
    await screen.findByTestId('books-grid');

    // Open "Vingt mille lieues sous les mers" (PDF with local PC Windows vs remote iPad Pro conflict)
    const card = screen.getByTestId('book-card-11111111-1111-4111-8111-111111111102');
    fireEvent.click(
      within(card).getByRole('button', { name: /Ouvrir Vingt mille lieues sous les mers/i })
    );

    const banner = await screen.findByTestId('sync-conflict-banner');
    expect(banner).toHaveTextContent('PC Windows');
    expect(banner).toHaveTextContent('iPad Pro');

    fireEvent.click(within(banner).getByRole('button', { name: /Utiliser iPad Pro/i }));

    await waitFor(() => {
      expect(screen.queryByTestId('sync-conflict-banner')).not.toBeInTheDocument();
    });
  });
});
