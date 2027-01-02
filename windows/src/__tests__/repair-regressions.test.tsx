import React from 'react';
import '@testing-library/jest-dom/vitest';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { FloatingTabBar } from '../components/FloatingTabBar';
import { demoBridge, setBridgeForTesting } from '../lib/bridge';
import { sanitizeAndHighlightEpubHtml } from '../lib/epubSanitize';
import {
  getReaderShellStyle,
  READER_GLASS_PALETTES,
  syncBookPreferredTheme,
} from '../lib/theme';
import type { AppSection, ReadingTheme } from '../lib/types';

vi.mock('qrcode', () => ({
  default: {
    toDataURL: vi.fn(
      async () =>
        'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAA'
    ),
  },
}));

vi.mock('pdfjs-dist', () => ({
  GlobalWorkerOptions: { workerSrc: '' },
  getDocument: vi.fn(() => ({
    promise: Promise.resolve({
      numPages: 6,
      getOutline: async () => [],
      getPage: async (pageNum: number) => ({
        getViewport: () => ({ width: 595, height: 842 }),
        render: () => ({ promise: Promise.resolve() }),
        getTextContent: async () => ({
          items: [
            {
              str:
                pageNum === 2
                  ? 'Le Nautilus plonge dans les profondeurs sous-marines.'
                  : `Contenu de la page ${pageNum}.`,
            },
          ],
        }),
      }),
      destroy: async () => {},
    }),
  })),
}));

function hexToRelativeLuminance(hex: string): number {
  const clean = hex.replace('#', '');
  const r = parseInt(clean.slice(0, 2), 16) / 255;
  const g = parseInt(clean.slice(2, 4), 16) / 255;
  const b = parseInt(clean.slice(4, 6), 16) / 255;
  const toLinear = (c: number) =>
    c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  return 0.2126 * toLinear(r) + 0.7152 * toLinear(g) + 0.0722 * toLinear(b);
}

function contrastRatio(hexA: string, hexB: string): number {
  const lumA = hexToRelativeLuminance(hexA);
  const lumB = hexToRelativeLuminance(hexB);
  const lighter = Math.max(lumA, lumB);
  const darker = Math.min(lumA, lumB);
  return (lighter + 0.05) / (darker + 0.05);
}

describe('EPUB sanitization & TreeWalker highlighting regressions', () => {
  it('preserves inlined <style> CSS and HTML entities without corruption during search highlighting', () => {
    const html = `<style>p { margin-left: 12px; padding-inline: 8px; }</style>
<p>Il dit &laquo; bonjour &raquo; dans le jardin &amp; la maison.</p>
<svg><text>jardin</text></svg>`;

    const highlightedIn = sanitizeAndHighlightEpubHtml(html, 'in');
    // <style> block preserved intact with NO <mark> injected into margin-left / padding-inline
    expect(highlightedIn).toContain('<style>p { margin-left: 12px; padding-inline: 8px; }</style>');
    expect(highlightedIn).not.toContain('marg<mark>in</mark>');
    expect(highlightedIn).not.toContain('padd<mark>in</mark>g');
    // Normal body text IS highlighted
    expect(highlightedIn).toContain('jard<mark>in</mark>');
    // <svg> text is NOT touched by highlighting
    expect(highlightedIn).toContain('<svg><text>jardin</text></svg>');

    // Searching entity-name substrings like 'quo' or 'amp' does NOT corrupt &laquo; / &amp;
    const highlightedQuo = sanitizeAndHighlightEpubHtml(html, 'quo');
    expect(highlightedQuo).not.toContain('<mark>');
    expect(highlightedQuo).toContain('« bonjour »');

    const highlightedAmp = sanitizeAndHighlightEpubHtml(html, 'amp');
    expect(highlightedAmp).not.toContain('<mark>');
    expect(highlightedAmp).toContain('&amp;');
  });

  it('strips scripts, iframes, object/embed/form, on* handlers, and javascript: URLs while preserving safe images', () => {
    const hostile = `
      <h1>Titre sûr</h1>
      <script>window.__xss = true;</script>
      <iframe src="https://evil.example"></iframe>
      <object data="evil.swf"></object>
      <embed src="evil.swf" />
      <form action="https://evil.example"><input name="x" /></form>
      <img src="data:image/png;base64,iVBORw0KGgo=" onerror="alert(1)" alt="ok" />
      <a href="javascript:alert(2)" onclick="alert(3)">Lien</a>
    `;

    const sanitized = sanitizeAndHighlightEpubHtml(hostile, 'sûr');
    expect(sanitized).toContain('<h1>Titre <mark>sûr</mark></h1>');
    expect(sanitized).not.toContain('<script');
    expect(sanitized).not.toContain('<iframe');
    expect(sanitized).not.toContain('<object');
    expect(sanitized).not.toContain('<embed');
    expect(sanitized).not.toContain('<form');
    expect(sanitized).not.toContain('onerror');
    expect(sanitized).not.toContain('onclick');
    expect(sanitized).not.toContain('javascript:');
    expect(sanitized).toContain('data:image/png;base64,iVBORw0KGgo=');
  });

  it('escapes HTML entities for malicious imported EPUB titles in demoBridge', async () => {
    demoBridge.reset();
    const maliciousTitle = '<img src=x onerror=alert(1)> & "Roman"';
    const imported = await demoBridge.importBookBytes({
      bytes: [0x50, 0x4b, 0x03, 0x04, 0x14, 0x00],
      filename: 'malicious.epub',
      suggestedTitle: maliciousTitle,
    });
    expect(imported.outcome).toBe('imported');
    if (imported.outcome !== 'imported') {
      throw new Error('Expected imported outcome');
    }
    const chapter = await demoBridge.getEpubChapter({
      bookId: imported.book.id,
      chapterIndex: 0,
    });
    expect(chapter.html).not.toContain('<img');
    expect(chapter.html).toContain('&lt;img src=x onerror=alert(1)&gt; &amp; &quot;Roman&quot;');
  });
});

describe('Reader contrast theme CSS variables across polarities', () => {
  it('guarantees >= 4.5:1 WCAG AA contrast for all 3 Editorial palettes in Reduced Glass mode', () => {
    for (const theme of ['papier', 'sepia', 'nuit'] as ReadingTheme[]) {
      const palette = READER_GLASS_PALETTES[theme];
      expect(contrastRatio(palette.hudText, palette.reducedHudBg)).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(palette.hudMuted, palette.reducedHudBg)).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(palette.hudText, palette.reducedCardBg)).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(palette.hudMuted, palette.reducedCardBg)).toBeGreaterThanOrEqual(4.5);
    }
  });

  it('applies Sépia reader-scoped CSS variables even when app mode is Sombre', async () => {
    demoBridge.reset();
    setBridgeForTesting(demoBridge);
    vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);

    const state = await demoBridge.getLibraryState();
    await demoBridge.saveLocalPrefs({
      prefs: {
        ...state.localPrefs,
        appearance: { ...state.localPrefs.appearance, mode: 'dark', reducedGlass: true },
        readerPreferences: { ...state.localPrefs.readerPreferences, theme: 'sepia' },
      },
    });

    render(<App />);
    await screen.findByTestId('books-grid');

    expect(document.documentElement.dataset.mode).toBe('dark');
    expect(document.documentElement.dataset.reducedGlass).toBe('true');

    const card = screen.getByTestId('book-card-11111111-1111-4111-8111-111111111101');
    fireEvent.click(within(card).getByRole('button', { name: /Ouvrir Les Misérables/i }));

    const shell = await screen.findByTestId('epub-reader-view');
    expect(shell).toHaveClass('reader-shell', 'sepia');
    expect(shell.getAttribute('data-reader-theme')).toBe('sepia');
    expect(shell.style.getPropertyValue('--reader-hud-bg')).toBe('#FAF3E3');
    expect(shell.style.getPropertyValue('--reader-hud-text')).toBe('#1C1B18');
    expect(shell.style.getPropertyValue('--reader-hud-muted')).toBe('#54504A');
    expect(shell.style.getPropertyValue('--reader-hud-btn-bg')).toBe('rgba(62, 46, 28, 0.08)');

    const styleObj = getReaderShellStyle('sepia', false);
    expect(styleObj['--reader-hud-bg']).toBe('rgba(250, 243, 227, 0.9)');
    expect(styleObj['--reader-hud-text']).toBe('#1C1B18');

    cleanup();
    vi.restoreAllMocks();
    setBridgeForTesting(null);
  });
});

describe('Keyboard & ARIA accessibility regressions', () => {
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

  it('implements roving tabIndex and moves DOM focus on ArrowRight/ArrowLeft/Home/End in FloatingTabBar', () => {
    const Wrapper = () => {
      const [section, setSection] = React.useState<AppSection>('bibliotheque');
      return (
        <FloatingTabBar
          activeSection={section}
          onSelect={setSection}
          unresolvedConflictsCount={0}
        />
      );
    };
    render(<Wrapper />);

    const tabBiblio = screen.getByRole('tab', { name: /Bibliothèque/i });
    const tabSources = screen.getByRole('tab', { name: /Sources/i });
    const tabStats = screen.getByRole('tab', { name: /Statistiques/i });
    const tabReglages = screen.getByRole('tab', { name: /Réglages/i });

    expect(tabBiblio).toHaveAttribute('tabindex', '0');
    expect(tabSources).toHaveAttribute('tabindex', '-1');
    expect(tabStats).toHaveAttribute('tabindex', '-1');
    expect(tabReglages).toHaveAttribute('tabindex', '-1');

    tabBiblio.focus();
    const tablist = screen.getByRole('tablist');

    fireEvent.keyDown(tablist, { key: 'ArrowRight' });
    expect(tabSources).toHaveAttribute('aria-selected', 'true');
    expect(tabSources).toHaveAttribute('tabindex', '0');
    expect(tabBiblio).toHaveAttribute('tabindex', '-1');
    expect(document.activeElement).toBe(tabSources);

    fireEvent.keyDown(tablist, { key: 'End' });
    expect(tabReglages).toHaveAttribute('aria-selected', 'true');
    expect(document.activeElement).toBe(tabReglages);

    fireEvent.keyDown(tablist, { key: 'ArrowLeft' });
    expect(tabStats).toHaveAttribute('aria-selected', 'true');
    expect(document.activeElement).toBe(tabStats);

    fireEvent.keyDown(tablist, { key: 'Home' });
    expect(tabBiblio).toHaveAttribute('aria-selected', 'true');
    expect(document.activeElement).toBe(tabBiblio);
  });

  it('dismisses Library modals/drawers and Sync modals when pressing Escape', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    // Open details drawer -> open delete modal -> Escape closes delete modal first, then drawer
    fireEvent.click(screen.getByRole('button', { name: /Détails de Le Petit Prince/i }));
    expect(screen.getByRole('dialog', { name: /Détails de Le Petit Prince/i })).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: /Supprimer ou libérer l’espace/i }));
    expect(await screen.findByTestId('delete-book-modal')).toBeInTheDocument();

    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByTestId('delete-book-modal')).not.toBeInTheDocument();
    });
    expect(screen.getByRole('dialog', { name: /Détails de Le Petit Prince/i })).toBeInTheDocument();

    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByRole('dialog', { name: /Détails de Le Petit Prince/i })).not.toBeInTheDocument();
    });

    // Shelf manager modal -> Escape closes it
    fireEvent.click(screen.getByRole('button', { name: /Gérer les étagères/i }));
    expect(screen.getByRole('dialog', { name: /Gérer les étagères/i })).toBeInTheDocument();
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByRole('dialog', { name: /Gérer les étagères/i })).not.toBeInTheDocument();
    });

    // Switch to Réglages -> QR modal -> Escape closes it
    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));
    await screen.findByTestId('sync-settings-configured');
    fireEvent.click(screen.getByRole('button', { name: /Afficher le QR code de jumelage/i }));
    expect(await screen.findByTestId('qr-pairing-modal')).toBeInTheDocument();

    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByTestId('qr-pairing-modal')).not.toBeInTheDocument();
    });
  });

  it('traps Tab/Shift+Tab inside dialogs and restores focus to the trigger on close', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    const shelvesTrigger = screen.getByRole('button', { name: /Gérer les étagères/i });
    shelvesTrigger.focus();
    expect(document.activeElement).toBe(shelvesTrigger);

    fireEvent.click(shelvesTrigger);
    const dialog = await screen.findByRole('dialog', { name: /Gérer les étagères/i });

    const buttons = within(dialog).getAllByRole('button');
    const firstCloseBtn = buttons[0];
    const lastBtn = buttons[buttons.length - 1];

    await waitFor(() => {
      expect(dialog.contains(document.activeElement)).toBe(true);
    });

    // Tab on last focusable element wraps back to first focusable element inside dialog
    lastBtn.focus();
    fireEvent.keyDown(document, { key: 'Tab' });
    expect(document.activeElement).toBe(firstCloseBtn);

    // Shift+Tab on first focusable element wraps to last focusable element inside dialog
    fireEvent.keyDown(document, { key: 'Tab', shiftKey: true });
    expect(document.activeElement).toBe(lastBtn);

    // Escape closes modal and restores focus to original trigger
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByRole('dialog', { name: /Gérer les étagères/i })).not.toBeInTheDocument();
    });
    expect(document.activeElement).toBe(shelvesTrigger);
  });

  it('marks background <main> inert and aria-hidden while a full-screen reader is open', async () => {
    render(<App />);
    await screen.findByTestId('books-grid');

    const mainEl = document.querySelector('main.app-main-scroll') as HTMLElement;
    expect(mainEl).not.toBeNull();
    expect(mainEl.hasAttribute('inert')).toBe(false);
    expect(mainEl).not.toHaveAttribute('aria-hidden', 'true');

    // Open EPUB reader via the Continue Reading hero trigger button
    const hero = screen.getByTestId('continue-reading-hero');
    fireEvent.click(within(hero).getByRole('button', { name: 'Les Misérables' }));
    const reader = await screen.findByTestId('epub-reader-view');

    expect(mainEl.hasAttribute('inert')).toBe(true);
    expect(mainEl).toHaveAttribute('aria-hidden', 'true');

    // Close reader -> <main> is interactive again
    fireEvent.click(within(reader).getByRole('button', { name: /Fermer le lecteur/i }));
    await waitFor(() => {
      expect(screen.queryByTestId('epub-reader-view')).not.toBeInTheDocument();
    });
    expect(mainEl.hasAttribute('inert')).toBe(false);
    expect(mainEl).not.toHaveAttribute('aria-hidden', 'true');
  });
});

describe('Active reader sync, PDF pageCount=0 clamping, PDF search highlight & theme mode sync', () => {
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

  it('does not clamp PDF currentPageIndex to 0 when initial pageCount is 0 and highlights PDF search excerpts', async () => {
    // Prepare a PDF with pageCount === 0 and non-zero currentPageIndex (3 -> Page 4)
    const baseState = await demoBridge.getLibraryState();
    const pdfBook = baseState.books.find((b) => b.format === 'pdf' && b.hasLocalFile && !b.conflict);
    expect(pdfBook).toBeDefined();
    await demoBridge.updateBookMetadata({
      bookId: pdfBook!.id,
      title: pdfBook!.title,
      author: pdfBook!.author,
      pageCount: 0,
    });
    await demoBridge.saveReadingProgress({
      bookId: pdfBook!.id,
      currentPageIndex: 3,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'reading',
    });

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${pdfBook!.id}`);
    fireEvent.click(within(card).getByRole('button', { name: new RegExp(`Ouvrir ${pdfBook!.title}`, 'i') }));

    const reader = await screen.findByTestId('pdf-reader-view');
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 4 sur 6');
    });

    // Open PDF search drawer and verify highlighted excerpt using .pdf-search-highlight
    fireEvent.click(within(reader).getByRole('button', { name: /Rechercher dans le PDF/i }));
    const searchInput = within(reader).getByRole('textbox', { name: /Rechercher dans le PDF/i });
    fireEvent.change(searchInput, { target: { value: 'Nautilus' } });
    fireEvent.submit(searchInput.closest('form')!);

    await waitFor(() => {
      const mark = reader.querySelector('mark.pdf-search-highlight');
      expect(mark).not.toBeNull();
      expect(mark?.textContent).toBe('Nautilus');
    });
  });

  it('suppresses unintended EPUB scroll-save on load and repositions scrollTop on same-chapter revert', async () => {
    const saveSpy = vi.spyOn(demoBridge, 'saveReadingProgress');

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId('book-card-11111111-1111-4111-8111-111111111101');
    fireEvent.click(within(card).getByRole('button', { name: /Ouvrir Les Misérables/i }));

    const reader = await screen.findByTestId('epub-reader-view');
    await screen.findByTestId('sync-revert-toast');

    // Wait beyond the 500ms scroll debounce to verify programmatic scroll restore does NOT call saveReadingProgress
    await act(async () => {
      await new Promise((r) => setTimeout(r, 650));
    });
    expect(saveSpy).not.toHaveBeenCalled();

    // Verify EPUB drawer dialog has accessible name and labeled font-size slider
    fireEvent.click(within(reader).getByRole('button', { name: /Réglages typographiques/i }));
    expect(within(reader).getByRole('dialog', { name: /Apparence du texte/i })).toBeInTheDocument();
    expect(within(reader).getByRole('slider', { name: /Taille de la police/i })).toBeInTheDocument();

    // Simulate same-chapter revert: set up mock scrollable viewport, click Revenir, and confirm scrollTop repositions without saving
    fireEvent.keyDown(window, { key: 'Escape' });
    const vp = reader.querySelector('.reader-viewport') as HTMLDivElement;
    expect(vp).not.toBeNull();
    Object.defineProperty(vp, 'scrollHeight', { value: 2000, configurable: true });
    Object.defineProperty(vp, 'clientHeight', { value: 1000, configurable: true });
    vp.scrollTop = 700;

    // Make revert target stay on the SAME chapter (chapter 2 -> fraction 0.15)
    const revertSpy = vi.spyOn(demoBridge, 'revertRemoteJump').mockResolvedValueOnce({
      ...(await demoBridge.getLibraryState()).books[0],
      currentChapterIndex: 2,
      chapterProgressFraction: 0.15,
    });

    const revertToast = await screen.findByTestId('sync-revert-toast');
    fireEvent.click(within(revertToast).getByRole('button', { name: /Revenir/i }));

    await waitFor(() => {
      expect(revertSpy).toHaveBeenCalled();
      expect(vp.scrollTop).toBe(150);
    });
    expect(saveSpy).not.toHaveBeenCalled();
  });

  it('applies incoming background remote jumps in open PDFReaderView without triggering saveReadingProgress', async () => {
    const saveSpy = vi.spyOn(demoBridge, 'saveReadingProgress');
    const baseState = await demoBridge.getLibraryState();
    const pdfBook = baseState.books.find((b) => b.format === 'pdf' && b.hasLocalFile && !b.conflict)!;

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${pdfBook.id}`);
    fireEvent.click(within(card).getByRole('button', { name: new RegExp(`Ouvrir ${pdfBook.title}`, 'i') }));

    const reader = await screen.findByTestId('pdf-reader-view');
    const initialPageLabel = `Page ${pdfBook.currentPageIndex + 1} sur 6`;
    await waitFor(() => {
      expect(reader).toHaveTextContent(initialPageLabel);
    });

    // Simulate background sync pulling a remote jump to Page 5 (index 4) on window focus
    const origGetState = demoBridge.getLibraryState.bind(demoBridge);
    vi.spyOn(demoBridge, 'syncNow').mockResolvedValueOnce({
      ...baseState.syncStatus,
      lastSeq: baseState.syncStatus.lastSeq + 1,
      lastSyncedAt: new Date().toISOString(),
    });
    vi.spyOn(demoBridge, 'getLibraryState').mockImplementationOnce(async () => {
      const current = await origGetState();
      return {
        ...current,
        books: current.books.map((b) =>
          b.id === pdfBook.id
            ? {
                ...b,
                currentPageIndex: 4,
                pendingRevert: {
                  bookId: b.id,
                  previousPageIndex: 0,
                  previousChapterIndex: 0,
                  previousChapterProgressFraction: 0,
                  previousStatus: 'reading',
                  remoteDeviceName: 'iPhone de Robin',
                  appliedRemoteRevision: 99,
                },
              }
            : b
        ),
      };
    });

    fireEvent(window, new Event('focus'));

    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 5 sur 6');
    });
    expect(saveSpy).not.toHaveBeenCalled();
  });

  it('syncs per-book preferredTheme when switching appearance mode in Réglages while preserving Sépia', async () => {
    const state = await demoBridge.getLibraryState();
    const bookPapier = state.books[0];
    const bookSepia = state.books[1];
    await demoBridge.updateBookLocalOverrides({ bookId: bookPapier.id, preferredTheme: 'papier' });
    await demoBridge.updateBookLocalOverrides({ bookId: bookSepia.id, preferredTheme: 'sepia' });

    expect(syncBookPreferredTheme('dark', 'papier')).toBe('nuit');
    expect(syncBookPreferredTheme('dark', 'sepia')).toBe('sepia');
    expect(syncBookPreferredTheme('light', 'nuit')).toBe('papier');

    render(<App />);
    await screen.findByTestId('books-grid');

    const getLibrarySpy = vi.spyOn(demoBridge, 'getLibraryState');
    getLibrarySpy.mockClear();

    fireEvent.click(screen.getByRole('tab', { name: /Réglages/i }));
    fireEvent.click(await screen.findByRole('button', { name: /^Sombre$/i }));

    await waitFor(async () => {
      expect(getLibrarySpy).toHaveBeenCalledTimes(1);
      const updated = await demoBridge.getLibraryState();
      const updatedPapier = updated.books.find((b) => b.id === bookPapier.id);
      const updatedSepia = updated.books.find((b) => b.id === bookSepia.id);
      expect(updatedPapier?.preferredTheme).toBe('nuit');
      expect(updatedSepia?.preferredTheme).toBe('sepia');
    });
  });
});
