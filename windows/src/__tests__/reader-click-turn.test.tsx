import '@testing-library/jest-dom/vitest';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { demoBridge, setBridgeForTesting } from '../lib/bridge';
import {
  computeEpubScreenScrollStep,
  createReaderTapController,
  isInteractiveReaderTarget,
  isPointerDrag,
  isViewportScrollbarPoint,
  resolveReaderClickZone,
} from '../lib/readerTapZones';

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
          items: [{ str: `Contenu de la page ${pageNum}.` }],
        }),
      }),
      destroy: async () => {},
    }),
  })),
}));

function mockViewportRect(
  vp: HTMLElement,
  left = 0,
  width = 1000,
  height = 800,
  clientWidth = width,
  clientHeight = height,
  clientLeft = 0,
  clientTop = 0
): void {
  vi.spyOn(vp, 'getBoundingClientRect').mockReturnValue({
    x: left,
    y: 0,
    left,
    top: 0,
    right: left + width,
    bottom: height,
    width,
    height,
    toJSON: () => ({}),
  } as DOMRect);
  Object.defineProperty(vp, 'clientWidth', { value: clientWidth, configurable: true });
  Object.defineProperty(vp, 'clientHeight', { value: clientHeight, configurable: true });
  Object.defineProperty(vp, 'clientLeft', { value: clientLeft, configurable: true });
  Object.defineProperty(vp, 'clientTop', { value: clientTop, configurable: true });
}

function dispatchPointerCancel(target: Element): void {
  const ev = new MouseEvent('pointercancel', {
    bubbles: true,
    cancelable: true,
  });
  fireEvent(target, ev);
}

function dispatchPointerDown(
  target: Element,
  init: { clientX: number; clientY: number; button?: number }
): void {
  const ev = new MouseEvent('pointerdown', {
    bubbles: true,
    cancelable: true,
    clientX: init.clientX,
    clientY: init.clientY,
    button: init.button ?? 0,
  });
  fireEvent(target, ev);
}

function clickAt(target: Element, clientX: number, clientY = 300, button = 0): void {
  dispatchPointerDown(target, { clientX, clientY, button });
  fireEvent.click(target, { clientX, clientY, button });
}

describe('readerTapZones pure helpers', () => {
  it('resolves 25/50/25 zone boundaries and invalid rects', () => {
    expect(resolveReaderClickZone(249, 0, 1000)).toBe('previous');
    expect(resolveReaderClickZone(250, 0, 1000)).toBe('toggleHUD');
    expect(resolveReaderClickZone(500, 0, 1000)).toBe('toggleHUD');
    expect(resolveReaderClickZone(750, 0, 1000)).toBe('toggleHUD');
    expect(resolveReaderClickZone(751, 0, 1000)).toBe('next');

    // Non-zero rectLeft offset
    expect(resolveReaderClickZone(124, 100, 100)).toBe('previous');
    expect(resolveReaderClickZone(150, 100, 100)).toBe('toggleHUD');
    expect(resolveReaderClickZone(176, 100, 100)).toBe('next');

    // Invalid width / non-finite values default to toggleHUD
    expect(resolveReaderClickZone(10, 0, 0)).toBe('toggleHUD');
    expect(resolveReaderClickZone(10, 0, -200)).toBe('toggleHUD');
    expect(resolveReaderClickZone(Number.NaN, 0, 1000)).toBe('toggleHUD');
    expect(resolveReaderClickZone(10, Number.POSITIVE_INFINITY, 1000)).toBe('toggleHUD');
  });

  it('absorbs rapid center double-click within 250ms & 44px, never absorbs edge clicks', () => {
    let nowMs = 1000;
    const ctrl = createReaderTapController({
      doubleTapWindowMs: 250,
      maxDoubleTapDistancePx: 44,
      now: () => nowMs,
    });

    // First center click toggles HUD immediately
    expect(ctrl.resolve({ x: 500, y: 300 }, 0, 1000)).toBe('toggleHUD');

    // 2nd center click within 250ms & <= 44px is absorbed
    nowMs += 150;
    expect(ctrl.resolve({ x: 520, y: 310 }, 0, 1000)).toBe('none');

    // Next click after absorption toggles again
    nowMs += 50;
    expect(ctrl.resolve({ x: 520, y: 310 }, 0, 1000)).toBe('toggleHUD');

    // Beyond 250ms toggles again
    nowMs += 251;
    expect(ctrl.resolve({ x: 520, y: 310 }, 0, 1000)).toBe('toggleHUD');

    // Beyond 44px distance toggles again even within 250ms
    nowMs += 50;
    expect(ctrl.resolve({ x: 580, y: 310 }, 0, 1000)).toBe('toggleHUD');

    // Rapid edge clicks are never absorbed and clear center state
    nowMs += 20;
    expect(ctrl.resolve({ x: 900, y: 300 }, 0, 1000)).toBe('next');
    nowMs += 20;
    expect(ctrl.resolve({ x: 900, y: 300 }, 0, 1000)).toBe('next');
    nowMs += 20;
    expect(ctrl.resolve({ x: 100, y: 300 }, 0, 1000)).toBe('previous');
    nowMs += 20;
    expect(ctrl.resolve({ x: 100, y: 300 }, 0, 1000)).toBe('previous');

    // cancel() clears pending center absorption
    expect(ctrl.resolve({ x: 500, y: 300 }, 0, 1000)).toBe('toggleHUD');
    ctrl.cancel();
    nowMs += 50;
    expect(ctrl.resolve({ x: 500, y: 300 }, 0, 1000)).toBe('toggleHUD');
  });

  it('distinguishes interactive targets from plain reading content', () => {
    const container = document.createElement('div');
    container.innerHTML = `
      <article class="epub-content-article">
        <p id="para">Texte ordinaire <span id="span">en ligne</span> et <a id="link" href="#ch2">un lien</a>.</p>
      </article>
      <canvas id="canvas"></canvas>
      <button id="btn" type="button">Action</button>
      <input id="inp" type="text" />
      <audio id="aud-ctrl" controls></audio>
      <video id="vid-ctrl" controls></video>
      <audio id="aud-plain"></audio>
    `;
    document.body.appendChild(container);

    expect(isInteractiveReaderTarget(container.querySelector('#link'))).toBe(true);
    expect(isInteractiveReaderTarget(container.querySelector('#link')!.firstChild)).toBe(true);
    expect(isInteractiveReaderTarget(container.querySelector('#btn'))).toBe(true);
    expect(isInteractiveReaderTarget(container.querySelector('#inp'))).toBe(true);
    expect(isInteractiveReaderTarget(container.querySelector('#aud-ctrl'))).toBe(true);
    expect(isInteractiveReaderTarget(container.querySelector('#vid-ctrl'))).toBe(true);

    expect(isInteractiveReaderTarget(container.querySelector('#aud-plain'))).toBe(false);
    expect(isInteractiveReaderTarget(container.querySelector('#para'))).toBe(false);
    expect(isInteractiveReaderTarget(container.querySelector('#para')!.firstChild)).toBe(false);
    expect(isInteractiveReaderTarget(container.querySelector('#span'))).toBe(false);
    expect(isInteractiveReaderTarget(container.querySelector('#canvas'))).toBe(false);
    expect(isInteractiveReaderTarget(container.querySelector('.epub-content-article'))).toBe(false);
    expect(isInteractiveReaderTarget(null)).toBe(false);

    container.remove();
  });

  it('detects native scrollbar points outside the viewport content box', () => {
    const vp = {
      getBoundingClientRect: () =>
        ({
          left: 10,
          top: 20,
          right: 1010,
          bottom: 820,
          width: 1000,
          height: 800,
        }) as DOMRect,
      clientLeft: 2,
      clientTop: 3,
      clientWidth: 980,
      clientHeight: 780,
    };

    // Inside content box: x in [12, 992), y in [23, 803)
    expect(isViewportScrollbarPoint(vp, 12, 23)).toBe(false);
    expect(isViewportScrollbarPoint(vp, 500, 400)).toBe(false);
    expect(isViewportScrollbarPoint(vp, 991, 802)).toBe(false);

    // Vertical scrollbar (right gutter) & left border/scrollbar
    expect(isViewportScrollbarPoint(vp, 992, 400)).toBe(true);
    expect(isViewportScrollbarPoint(vp, 1005, 400)).toBe(true);
    expect(isViewportScrollbarPoint(vp, 11, 400)).toBe(true);

    // Horizontal scrollbar (bottom gutter) & top border
    expect(isViewportScrollbarPoint(vp, 500, 803)).toBe(true);
    expect(isViewportScrollbarPoint(vp, 500, 815)).toBe(true);
    expect(isViewportScrollbarPoint(vp, 500, 22)).toBe(true);

    // Zero clientWidth/clientHeight fallback returns false
    expect(
      isViewportScrollbarPoint({ ...vp, clientWidth: 0, clientHeight: 0 }, 999, 815)
    ).toBe(false);
  });

  it('detects pointer drag above the 6px threshold', () => {
    expect(isPointerDrag(null, { x: 100, y: 100 })).toBe(false);
    expect(isPointerDrag({ x: 100, y: 100 }, { x: 106, y: 100 })).toBe(false);
    expect(isPointerDrag({ x: 100, y: 100 }, { x: 103, y: 104 })).toBe(false); // hypot = 5
    expect(isPointerDrag({ x: 100, y: 100 }, { x: 107, y: 100 })).toBe(true);
    expect(isPointerDrag({ x: 100, y: 100 }, { x: 105, y: 105 })).toBe(true); // hypot ~ 7.07
  });

  it('computes EPUB screen-by-screen scroll steps with 12% overlap and chapter transitions', () => {
    // Tall chapter: clientHeight=500 -> step = round(500 * 0.88) = 440; scrollHeight=1500 -> maxScroll=1000
    expect(computeEpubScreenScrollStep(0, 500, 1500, 1)).toEqual({
      kind: 'scroll',
      nextScrollTop: 440,
    });
    expect(computeEpubScreenScrollStep(440, 500, 1500, 1)).toEqual({
      kind: 'scroll',
      nextScrollTop: 880,
    });
    expect(computeEpubScreenScrollStep(880, 500, 1500, 1)).toEqual({
      kind: 'scroll',
      nextScrollTop: 1000,
    });
    // At bottom (within 4px tolerance) -> nextChapter
    expect(computeEpubScreenScrollStep(997, 500, 1500, 1)).toEqual({
      kind: 'nextChapter',
    });

    // Scrolling up
    expect(computeEpubScreenScrollStep(1000, 500, 1500, -1)).toEqual({
      kind: 'scroll',
      nextScrollTop: 560,
    });
    expect(computeEpubScreenScrollStep(200, 500, 1500, -1)).toEqual({
      kind: 'scroll',
      nextScrollTop: 0,
    });
    // At top (within 4px tolerance) -> previousChapter
    expect(computeEpubScreenScrollStep(3, 500, 1500, -1)).toEqual({
      kind: 'previousChapter',
    });

    // Short chapter with no overflow -> immediately transitions chapters
    expect(computeEpubScreenScrollStep(0, 500, 480, 1)).toEqual({
      kind: 'nextChapter',
    });
    expect(computeEpubScreenScrollStep(0, 500, 480, -1)).toEqual({
      kind: 'previousChapter',
    });
  });
});

describe('PDFReaderView click-zone page turning', () => {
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

  it('turns pages on canvas right/left clicks (single & spread), toggles HUD on center without double-click flicker, and ignores drags', async () => {
    const baseState = await demoBridge.getLibraryState();
    await demoBridge.saveLocalPrefs({
      prefs: {
        ...baseState.localPrefs,
        readerPreferences: {
          ...baseState.localPrefs.readerPreferences,
          twoPageSpreadOnPadLandscape: false,
        },
      },
    });
    const pdfBook = baseState.books.find((b) => b.format === 'pdf' && b.hasLocalFile && !b.conflict)!;
    await demoBridge.saveReadingProgress({
      bookId: pdfBook.id,
      currentPageIndex: 1,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'reading',
    });

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${pdfBook.id}`);
    fireEvent.click(
      within(card).getByRole('button', { name: new RegExp(`Ouvrir ${pdfBook.title}`, 'i') })
    );

    const reader = await screen.findByTestId('pdf-reader-view');
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 2 sur 6');
    });

    const vp = reader.querySelector('.reader-viewport') as HTMLDivElement;
    const canvas = reader.querySelector('canvas.pdf-page-canvas') as HTMLCanvasElement;
    expect(vp).not.toBeNull();
    expect(canvas).not.toBeNull();
    mockViewportRect(vp, 0, 1000, 800);

    // Click directly on <canvas> in right 25% -> Page 3
    clickAt(canvas, 900);
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 3 sur 6');
    });

    // Click directly on <canvas> in left 25% -> Page 2
    clickAt(canvas, 100);
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 2 sur 6');
    });

    // Drag > 6px in right 25% -> must NOT turn page
    dispatchPointerDown(canvas, { clientX: 880, clientY: 300, button: 0 });
    fireEvent.click(canvas, { clientX: 910, clientY: 300, button: 0 });
    expect(reader).toHaveTextContent('Page 2 sur 6');

    // Enable 2-page spread mode -> right click advances by 2 pages (Page 2 -> Page 4)
    fireEvent.click(within(reader).getByRole('button', { name: /Affichage double page/i }));
    clickAt(canvas, 900);
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 4 sur 6');
    });

    // Center 50% click toggles HUD hidden; rapid 2nd center click is absorbed (no flicker back open)
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();
    clickAt(canvas, 500, 300);
    expect(reader.querySelector('.reader-hud-top')).toBeNull();
    clickAt(canvas, 505, 302);
    expect(reader.querySelector('.reader-hud-top')).toBeNull();
  });

  it('ignores scrollbar clicks, synthetic clicks without pointerdown, and cancelled pointers', async () => {
    const baseState = await demoBridge.getLibraryState();
    await demoBridge.saveLocalPrefs({
      prefs: {
        ...baseState.localPrefs,
        readerPreferences: {
          ...baseState.localPrefs.readerPreferences,
          twoPageSpreadOnPadLandscape: false,
        },
      },
    });
    const pdfBook = baseState.books.find((b) => b.format === 'pdf' && b.hasLocalFile && !b.conflict)!;
    await demoBridge.saveReadingProgress({
      bookId: pdfBook.id,
      currentPageIndex: 1,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'reading',
    });

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${pdfBook.id}`);
    fireEvent.click(
      within(card).getByRole('button', { name: new RegExp(`Ouvrir ${pdfBook.title}`, 'i') })
    );

    const reader = await screen.findByTestId('pdf-reader-view');
    await waitFor(() => {
      expect(reader).toHaveTextContent('Page 2 sur 6');
    });

    const vp = reader.querySelector('.reader-viewport') as HTMLDivElement;
    const canvas = reader.querySelector('canvas.pdf-page-canvas') as HTMLCanvasElement;
    // Simulate 16px vertical and horizontal scrollbars
    mockViewportRect(vp, 0, 1000, 800, 984, 784);

    // 1. Vertical scrollbar click (x = 992 >= 984) does NOT turn page
    clickAt(vp, 992, 300);
    expect(reader).toHaveTextContent('Page 2 sur 6');

    // 2. Horizontal scrollbar click (y = 792 >= 784) in center or edge does NOT turn page or toggle HUD
    clickAt(vp, 900, 792);
    expect(reader).toHaveTextContent('Page 2 sur 6');
    clickAt(vp, 500, 792);
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();

    // 3. Synthetic click without preceding pointerDown does NOT turn page or toggle HUD
    fireEvent.click(canvas, { clientX: 900, clientY: 300, button: 0 });
    expect(reader).toHaveTextContent('Page 2 sur 6');
    fireEvent.click(canvas, { clientX: 500, clientY: 300, button: 0 });
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();

    // 4. pointerCancel clears pending pointerdown state
    dispatchPointerDown(canvas, { clientX: 900, clientY: 300, button: 0 });
    dispatchPointerCancel(canvas);
    fireEvent.click(canvas, { clientX: 900, clientY: 300, button: 0 });
    expect(reader).toHaveTextContent('Page 2 sur 6');
  });
});

describe('EPUBReaderView click-on-text screen-by-screen & chapter turning', () => {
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

  it('scrolls screen-by-screen on <p> clicks, transitions chapters, toggles HUD, and preserves selection & links', async () => {
    const epubBookId = '11111111-1111-4111-8111-111111111101';
    await demoBridge.saveReadingProgress({
      bookId: epubBookId,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'reading',
    });

    // Provide deterministic chapter HTML containing <p> text and an internal <a href> link
    vi.spyOn(demoBridge, 'getEpubChapter').mockImplementation(async ({ chapterIndex }) => ({
      index: chapterIndex,
      title: `Chapitre ${chapterIndex + 1}`,
      html: `<h2>Chapitre ${chapterIndex + 1}</h2><p class="body-copy">Paragraphe de lecture du chapitre ${chapterIndex + 1}. <a href="#note-1">Voir la note</a></p>`,
      plainText: `Chapitre ${chapterIndex + 1} Paragraphe de lecture du chapitre ${chapterIndex + 1}. Voir la note`,
    }));

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${epubBookId}`);
    fireEvent.click(within(card).getByRole('button', { name: /Ouvrir Les Misérables/i }));

    const reader = await screen.findByTestId('epub-reader-view');
    await waitFor(() => {
      expect(reader.querySelector('p.body-copy')).not.toBeNull();
      expect(reader).toHaveTextContent('Chapitre 1');
    });

    const vp = reader.querySelector('.reader-viewport') as HTMLDivElement;
    mockViewportRect(vp, 0, 1000, 500);
    Object.defineProperty(vp, 'clientHeight', { value: 500, configurable: true });
    Object.defineProperty(vp, 'scrollHeight', { value: 1200, configurable: true });
    vp.scrollTop = 0;

    const p = reader.querySelector('p.body-copy') as HTMLParagraphElement;

    // 1. Click directly on <p> in right 25% -> scrolls down one screen (step = 440)
    clickAt(p, 900);
    expect(vp.scrollTop).toBe(440);
    expect(reader).toHaveTextContent('Chapitre 1');

    // 2. Click <p> in right 25% again -> clamps to maxScroll = 700
    clickAt(p, 900);
    expect(vp.scrollTop).toBe(700);
    expect(reader).toHaveTextContent('Chapitre 1');

    // 3. Click <p> in right 25% at bottom -> advances to Chapitre 2 (fraction 0)
    const saveSpy = vi.spyOn(demoBridge, 'saveReadingProgress');
    clickAt(p, 900);
    await waitFor(() => {
      expect(reader).toHaveTextContent('Chapitre 2');
    });
    expect(saveSpy).toHaveBeenLastCalledWith(
      expect.objectContaining({
        bookId: epubBookId,
        currentChapterIndex: 1,
        chapterProgressFraction: 0,
      })
    );

    // 4. Now in Chapitre 2, simulate being partway down -> left 25% scrolls up one screen, then top returns to end of Chapitre 1 (fraction 1)
    vp.scrollTop = 500;
    const p2 = reader.querySelector('p.body-copy') as HTMLParagraphElement;
    clickAt(p2, 100);
    expect(vp.scrollTop).toBe(60);

    clickAt(p2, 100);
    expect(vp.scrollTop).toBe(0);

    clickAt(p2, 100);
    await waitFor(() => {
      expect(reader).toHaveTextContent('Chapitre 1');
    });
    expect(saveSpy).toHaveBeenLastCalledWith(
      expect.objectContaining({
        bookId: epubBookId,
        currentChapterIndex: 0,
        chapterProgressFraction: 1,
      })
    );

    // 5. Clicking center 50% on <p> toggles HUD
    const pBack = reader.querySelector('p.body-copy') as HTMLParagraphElement;
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();
    clickAt(pBack, 500);
    expect(reader.querySelector('.reader-hud-top')).toBeNull();

    // 6. Dragging to select text does NOT turn page or scroll
    vp.scrollTop = 0;
    dispatchPointerDown(pBack, { clientX: 850, clientY: 200, button: 0 });
    fireEvent.click(pBack, { clientX: 910, clientY: 200, button: 0 });
    expect(vp.scrollTop).toBe(0);

    // 7. Clicking while a text selection is active (or dismissing a selection on pointerDown) does NOT scroll/turn
    const selectionSpy = vi.spyOn(window, 'getSelection');
    selectionSpy.mockReturnValueOnce({ toString: () => 'Paragraphe' } as Selection);
    dispatchPointerDown(pBack, { clientX: 900, clientY: 200, button: 0 });
    // Even if browser clears selection before click fires, start.hadSelection prevents turning
    selectionSpy.mockReturnValueOnce({ toString: () => '' } as Selection);
    fireEvent.click(pBack, { clientX: 900, clientY: 200, button: 0 });
    expect(vp.scrollTop).toBe(0);

    // Active selection present at click time also blocks turning
    selectionSpy.mockReturnValue({ toString: () => 'sélection active' } as Selection);
    clickAt(pBack, 900);
    expect(vp.scrollTop).toBe(0);
    selectionSpy.mockRestore();

    // 8. Clicking an <a href="..."> link inside text does NOT scroll or turn page
    const link = reader.querySelector('a[href="#note-1"]') as HTMLAnchorElement;
    expect(link).not.toBeNull();
    clickAt(link, 900);
    expect(vp.scrollTop).toBe(0);
  });

  it('guards against scrollbar clicks, synthetic clicks, link-to-paragraph release, pointerCancel, and duplicate scroll saves', async () => {
    const epubBookId = '11111111-1111-4111-8111-111111111101';
    await demoBridge.saveReadingProgress({
      bookId: epubBookId,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      status: 'reading',
    });

    vi.spyOn(demoBridge, 'getEpubChapter').mockImplementation(async ({ chapterIndex }) => ({
      index: chapterIndex,
      title: `Chapitre ${chapterIndex + 1}`,
      html: `<h2>Chapitre ${chapterIndex + 1}</h2><p class="body-copy">Paragraphe du chapitre ${chapterIndex + 1}. <a href="#note-1">Voir la note</a></p>`,
      plainText: `Chapitre ${chapterIndex + 1} Paragraphe du chapitre ${chapterIndex + 1}. Voir la note`,
    }));

    render(<App />);
    await screen.findByTestId('books-grid');

    const card = screen.getByTestId(`book-card-${epubBookId}`);
    fireEvent.click(within(card).getByRole('button', { name: /Ouvrir Les Misérables/i }));

    const reader = await screen.findByTestId('epub-reader-view');
    await waitFor(() => {
      expect(reader.querySelector('p.body-copy')).not.toBeNull();
    });

    const vp = reader.querySelector('.reader-viewport') as HTMLDivElement;
    // Simulate 16px vertical and horizontal scrollbars
    mockViewportRect(vp, 0, 1000, 500, 984, 484);
    Object.defineProperty(vp, 'scrollHeight', { value: 1200, configurable: true });
    vp.scrollTop = 0;

    const p = reader.querySelector('p.body-copy') as HTMLParagraphElement;
    const link = reader.querySelector('a[href="#note-1"]') as HTMLAnchorElement;

    // 1. Vertical & horizontal scrollbar clicks do NOT scroll or toggle HUD
    clickAt(vp, 992, 200);
    expect(vp.scrollTop).toBe(0);
    clickAt(vp, 900, 492);
    expect(vp.scrollTop).toBe(0);
    clickAt(vp, 500, 492);
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();

    // 2. Synthetic click without preceding pointerDown does NOT scroll or toggle HUD
    fireEvent.click(p, { clientX: 900, clientY: 200, button: 0 });
    expect(vp.scrollTop).toBe(0);
    fireEvent.click(p, { clientX: 500, clientY: 200, button: 0 });
    expect(reader.querySelector('.reader-hud-top')).not.toBeNull();

    // 3. pointerDown on <a href> + click releasing 3px away on parent <p> does NOT scroll
    dispatchPointerDown(link, { clientX: 900, clientY: 200, button: 0 });
    fireEvent.click(p, { clientX: 903, clientY: 200, button: 0 });
    expect(vp.scrollTop).toBe(0);

    // 4. pointerCancel clears pending pointerdown state
    dispatchPointerDown(p, { clientX: 900, clientY: 200, button: 0 });
    dispatchPointerCancel(p);
    fireEvent.click(p, { clientX: 900, clientY: 200, button: 0 });
    expect(vp.scrollTop).toBe(0);

    // 5. Screen-scroll click + immediate fireEvent.scroll(vp) does NOT schedule a duplicate saveReadingProgress
    const saveSpy = vi.spyOn(demoBridge, 'saveReadingProgress');
    saveSpy.mockClear();
    clickAt(p, 900, 200);
    expect(vp.scrollTop).toBeGreaterThan(0);
    // Simulate async browser scroll event firing right after programmatic vp.scrollTop assignment
    fireEvent.scroll(vp);
    // Wait past the 500ms debounced scroll-save window
    await act(async () => {
      await new Promise((resolve) => window.setTimeout(resolve, 600));
    });
    expect(saveSpy).toHaveBeenCalledTimes(1);
  });
});
