import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { LiseuseSimulatorShell } from '../src/App';
import {
  EPUBReaderScreen,
  highlightQueryInHtml,
  resolveRelativeEpubHref,
} from '../src/screens/EPUBReaderScreen';
import { LiseuseStoreProvider } from '../src/store/useLiseuseStore';
import { READING_THEMES } from '../src/tokens/editorialTokens';
import type { Book } from '../src/types/models';

// Enable React 19 act environment for jsdom tests
(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function click(el: Element | null): void {
  if (!el) throw new Error('Expected element to exist before clicking');
  act(() => {
    el.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
  });
}

function setInputValue(input: HTMLInputElement, value: string): void {
  const nativeSetter = Object.getOwnPropertyDescriptor(
    window.HTMLInputElement.prototype,
    'value'
  )?.set;
  act(() => {
    nativeSetter?.call(input, value);
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new Event('change', { bubbles: true }));
  });
}

function findButtonByText(container: HTMLElement, text: string): HTMLButtonElement {
  const buttons = Array.from(container.querySelectorAll('button'));
  const found = buttons.find((b) => (b.textContent ?? '').trim().includes(text));
  if (!found) {
    throw new Error(`Button containing "${text}" not found`);
  }
  return found;
}

describe('Liseuse iOS 18 iPhone Simulator UI Integration', () => {
  let container: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
    act(() => {
      root.render(
        <LiseuseStoreProvider disablePersistence>
          <LiseuseSimulatorShell />
        </LiseuseStoreProvider>
      );
    });
  });

  afterEach(() => {
    act(() => {
      root.unmount();
    });
    container.remove();
  });

  it('switches iPhone device sizes and Portrait/Landscape orientation', () => {
    const bezel = container.querySelector('[data-testid="iphone-hardware-bezel"]');
    const tabContent = container.querySelector('[data-testid="app-tab-content"]') as HTMLElement;
    const tabBarAnchor = container.querySelector(
      '[data-testid="ios-tabbar-anchor"]'
    ) as HTMLElement;
    expect(bezel?.getAttribute('data-device')).toBe('standard');
    expect(bezel?.getAttribute('data-orientation')).toBe('portrait');
    expect(tabContent.style.paddingLeft).toBe('0px');
    expect(tabContent.style.paddingRight).toBe('0px');
    expect(tabBarAnchor.style.paddingLeft).toBe('14px');
    expect(tabBarAnchor.style.paddingRight).toBe('14px');

    click(findButtonByText(container, 'iPhone SE (compact)'));
    expect(bezel?.getAttribute('data-device')).toBe('se');
    expect(container.querySelector('[data-testid="dynamic-island"]')).toBeNull();

    click(findButtonByText(container, 'Paysage'));
    expect(bezel?.getAttribute('data-orientation')).toBe('landscape');
    expect(tabContent.style.paddingLeft).toBe('0px');
    expect(tabContent.style.paddingRight).toBe('0px');
    expect(tabBarAnchor.style.paddingLeft).toBe('14px');
    expect(tabBarAnchor.style.paddingRight).toBe('14px');

    click(findButtonByText(container, 'iPhone 16 Pro Max'));
    expect(bezel?.getAttribute('data-device')).toBe('promax');
    expect(container.querySelector('[data-testid="dynamic-island"]')).not.toBeNull();
    expect(tabContent.style.paddingLeft).toBe('52px');
    expect(tabContent.style.paddingRight).toBe('52px');
    expect(tabBarAnchor.style.paddingLeft).toBe('66px');
    expect(tabBarAnchor.style.paddingRight).toBe('66px');

    click(findButtonByText(container, 'Portrait'));
    expect(bezel?.getAttribute('data-orientation')).toBe('portrait');
    expect(tabContent.style.paddingLeft).toBe('0px');
    expect(tabContent.style.paddingRight).toBe('0px');
    expect(tabBarAnchor.style.paddingLeft).toBe('14px');
    expect(tabBarAnchor.style.paddingRight).toBe('14px');
  });

  it('switches across all 4 tabs and pushes/pops Sites autorisés in Settings', () => {
    const tabBar = container.querySelector('[role="tablist"]');
    expect(tabBar).not.toBeNull();

    // Sources tab
    const sourcesTab = container.querySelector('button[role="tab"][aria-label="Sources"]');
    click(sourcesTab);
    expect(container.textContent).toContain('Import par lien HTTPS direct');
    expect(container.textContent).toContain('Internet Archive');

    // Default "Fonds francophone" filter shows the French public-domain catalog & filters for "Verne"
    const frenchToggle = container.querySelector('button[role="switch"][aria-label="Fonds francophone"]');
    expect(frenchToggle?.getAttribute('aria-checked')).toBe('true');
    expect(container.textContent).toContain('Vingt mille lieues sous les mers');
    expect(container.textContent).toContain('Les Misérables');

    const iaSearchInput = container.querySelector(
      'input[aria-label="Rechercher sur Internet Archive"]'
    ) as HTMLInputElement;
    expect(iaSearchInput).not.toBeNull();
    setInputValue(iaSearchInput, 'Verne');
    expect(container.textContent).toContain('Vingt mille lieues sous les mers');
    expect(container.textContent).not.toContain('Les Misérables');
    setInputValue(iaSearchInput, '');

    // Statistiques tab
    const statsTab = container.querySelector('button[role="tab"][aria-label="Statistiques"]');
    click(statsTab);
    expect(container.textContent).toContain("VUE D'ENSEMBLE");
    expect(container.textContent).toContain('TEMPS PASSÉ PAR LIVRE');

    // Réglages tab
    const settingsTab = container.querySelector('button[role="tab"][aria-label="Réglages"]');
    click(settingsTab);
    expect(container.textContent).toContain('Sources publiques intégrées');
    expect(container.textContent).toContain('Sécurité et confidentialité');
    expect(container.textContent).toContain('Coffre-fort local chiffré AES-GCM');

    // Push Sites autorisés
    const authorizedBtn = container.querySelector('button[aria-label^="Sites autorisés"]');
    click(authorizedBtn);
    expect(container.querySelector('[data-testid="ios-pushed-view"]')).not.toBeNull();
    expect(container.textContent).toContain('Sources francophones recommandées');
    expect(container.textContent).toContain('Wikisource francophone');

    // Pop back to Réglages
    const backBtn = container.querySelector('button[aria-label="Retour aux Réglages"]');
    click(backBtn);
    expect(container.querySelector('[data-testid="ios-pushed-view"]')).toBeNull();

    // Return to Bibliothèque
    const libTab = container.querySelector('button[role="tab"][aria-label="Bibliothèque"]');
    click(libTab);
    expect(container.textContent).toContain('REPRENDRE LA LECTURE');
  });

  it('toggles empty library mode and resets the demo state', () => {
    expect(container.textContent).toContain('Le Tour du monde en quatre-vingts jours');

    click(findButtonByText(container, 'Bibliothèque vide'));
    expect(container.textContent).toContain('Votre bibliothèque est vide');

    click(findButtonByText(container, 'Réinitialiser la démo'));
    expect(container.textContent).toContain('Le Tour du monde en quatre-vingts jours');
    expect(container.textContent).toContain('REPRENDRE LA LECTURE');
  });

  it('opens EPUB reader, toggles HUD, switches Papier -> Sépia -> Nuit, bookmarks, and searches text', () => {
    const resumeBtn = container.querySelector(
      'button[aria-label^="Reprendre la lecture de Le Tour du monde"]'
    );
    click(resumeBtn);

    const reader = container.querySelector('[data-testid="epub-reader-screen"]');
    expect(reader).not.toBeNull();
    expect(reader?.getAttribute('data-theme')).toBe('papier');

    // Verify HUD initially visible; single center tap is neutral; double-tap toggles HUD
    const surface = container.querySelector('[data-testid="epub-reading-surface"]') as HTMLElement;
    const hud = container.querySelector('[data-testid="epub-hud"]');
    expect(hud?.getAttribute('data-visible')).toBe('true');

    // Mock bounding box so center tap lands at relX = 0.5
    surface.getBoundingClientRect = () =>
      ({
        left: 0,
        top: 0,
        right: 360,
        bottom: 700,
        width: 360,
        height: 700,
        x: 0,
        y: 0,
        toJSON: () => ({}),
      }) as DOMRect;

    const doubleTapCenter = () => {
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 184, clientY: 302 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 184, clientY: 302 })
        );
      });
    };

    doubleTapCenter();
    expect(hud?.getAttribute('data-visible')).toBe('false');

    doubleTapCenter();
    expect(hud?.getAttribute('data-visible')).toBe('true');

    // Open typography settings & switch Papier -> Sépia -> Nuit
    click(container.querySelector('button[aria-label="Réglages d\'affichage"]'));
    expect(container.textContent).toContain('Thème de lecture');

    click(findButtonByText(container, 'Sépia'));
    expect(reader?.getAttribute('data-theme')).toBe('sepia');

    click(findButtonByText(container, 'Nuit'));
    expect(reader?.getAttribute('data-theme')).toBe('nuit');

    // Close typography sheet
    click(findButtonByText(container, 'Fermer'));

    // Toggle bookmark & verify toast capsule
    click(container.querySelector('button[aria-label="Marque-page"]'));
    expect(container.textContent).toMatch(/Marque-page (ajouté|retiré)/);

    // Search text inside EPUB
    click(container.querySelector('button[aria-label="Rechercher dans le livre"]'));
    const searchInput = container.querySelector(
      'input[aria-label="Rechercher dans le livre"]'
    ) as HTMLInputElement;
    expect(searchInput).not.toBeNull();
    setInputValue(searchInput, 'Phileas');
    expect(container.textContent).toMatch(/\d+ résultat/);
  });

  it('opens PDF reader and toggles Recadrage automatique des marges', () => {
    const pdfCardBtn = container.querySelector(
      'button[aria-label="Ouvrir Fables choisies — Édition typographique"]'
    );
    click(pdfCardBtn);

    const pdfReader = container.querySelector('[data-testid="pdf-reader-screen"]');
    expect(pdfReader).not.toBeNull();
    expect(pdfReader?.getAttribute('data-autocrop')).toBe('false');

    const cropBtn = container.querySelector(
      'button[aria-label="Recadrage automatique des marges"]'
    );
    expect(cropBtn).not.toBeNull();
    expect(cropBtn?.getAttribute('aria-pressed')).toBe('false');

    click(cropBtn);
    expect(pdfReader?.getAttribute('data-autocrop')).toBe('true');
    expect(cropBtn?.getAttribute('aria-pressed')).toBe('true');
  });

  it('highlights EPUB search queries safely via DOM text nodes without XSS breakout and supports accent-insensitive matches', () => {
    const payload = '<span title="> match <img src=x onerror=alert(1)>">match</span>';
    const highlighted = highlightQueryInHtml(payload, 'match');

    const parsed = document.createElement('div');
    parsed.innerHTML = highlighted;

    expect(parsed.querySelectorAll('img')).toHaveLength(0);
    const hasInlineHandler = Array.from(parsed.querySelectorAll('*')).some((el) =>
      Array.from(el.attributes).some((attr) => attr.name.toLowerCase().startsWith('on'))
    );
    expect(hasInlineHandler).toBe(false);

    const marks = parsed.querySelectorAll('mark.liseuse-search-mark');
    expect(marks).toHaveLength(1);
    expect(marks[0].textContent).toBe('match');

    // Accent-insensitive highlighting
    const accented = highlightQueryInHtml('<p>Les Poèmes choisis</p>', 'poeme');
    const accentedHost = document.createElement('div');
    accentedHost.innerHTML = accented;
    const accentedMarks = accentedHost.querySelectorAll('mark.liseuse-search-mark');
    expect(accentedMarks).toHaveLength(1);
    expect(accentedMarks[0].textContent).toBe('Poème');
  });

  it('preserves finished 100 % status when opening Les Fleurs du mal and sets --epub-link-color per theme', () => {
    const baudelaireBtn = container.querySelector(
      'button[aria-label="Ouvrir Les Fleurs du mal — Choix de poèmes"]'
    );
    expect(baudelaireBtn).not.toBeNull();
    click(baudelaireBtn);

    const reader = container.querySelector('[data-testid="epub-reader-screen"]');
    expect(reader).not.toBeNull();
    expect(container.textContent).toContain('100 %');

    const prose = container.querySelector('.epub-prose') as HTMLElement;
    expect(prose.style.getPropertyValue('--epub-link-color')).toBe(READING_THEMES.papier.linkColor);

    // Switch to Nuit theme and verify --epub-link-color updates for contrast
    click(container.querySelector('button[aria-label="Réglages d\'affichage"]'));
    click(findButtonByText(container, 'Nuit'));
    expect(prose.style.getPropertyValue('--epub-link-color')).toBe(READING_THEMES.nuit.linkColor);
    click(findButtonByText(container, 'Fermer'));

    // Close reader and verify Les Fleurs du mal remains Terminé · 100 %
    click(container.querySelector('button[aria-label="Fermer"]'));
    const baudelaireCard = container
      .querySelector('button[aria-label="Ouvrir Les Fleurs du mal — Choix de poèmes"]')
      ?.closest('article');
    expect(baudelaireCard?.textContent).toContain('Terminé · 100 %');
    expect(baudelaireCard?.textContent).not.toContain('67 %');
  });

  it('navigates mid-chapter bookmarks, same-chapter search results, and relative ../ and #fragment links', () => {
    // Pure relative href resolution checks
    expect(
      resolveRelativeEpubHref('OEBPS/text/ch1.xhtml', '../notes/endnotes.xhtml#fn-2')
    ).toEqual({
      path: 'OEBPS/notes/endnotes.xhtml',
      fragment: 'fn-2',
    });
    expect(resolveRelativeEpubHref('OEBPS/text/ch1.xhtml', '#sec-3')).toEqual({
      path: 'OEBPS/text/ch1.xhtml',
      fragment: 'sec-3',
    });

    // 1. Mid-chapter same-chapter bookmark jump on real demo book (bm-verne-2 at ch 1, 34% -> 0.70 of ch 1 -> Page 3 / 4)
    const scrollWidthSpy = vi
      .spyOn(HTMLElement.prototype, 'scrollWidth', 'get')
      .mockImplementation(function (this: HTMLElement) {
        return this.classList.contains('epub-prose') ? 345 * 4 : 0;
      });

    try {
      click(
        container.querySelector(
          'button[aria-label^="Reprendre la lecture de Le Tour du monde"]'
        )
      );
      // Starts on Chapter 2 (index 1), Page 3 / 4; move back to Page 1 / 4 first
      act(() => {
        window.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true }));
      });
      act(() => {
        window.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true }));
      });
      expect(container.textContent).toContain('Page 1 / 4');

      // Open Marque-pages and pick bm-verne-2 (same chapter index 1, progressFraction 0.34)
      click(container.querySelector('button[aria-label="Sommaire et marque-pages"]'));
      click(findButtonByText(container, 'Marque-pages'));
      const verneCh2BmBtn = Array.from(container.querySelectorAll('[role="dialog"] button')).find(
        (b) => (b.textContent ?? '').includes('Le pari du Reform-Club')
      );
      expect(verneCh2BmBtn).toBeDefined();
      click(verneCh2BmBtn ?? null);
      expect(container.textContent).toContain('Page 3 / 4');
      click(container.querySelector('button[aria-label="Fermer"]'));
    } finally {
      scrollWidthSpy.mockRestore();
    }

    // 2. Mount standalone EPUBReaderScreen to verify #fragment, same-chapter search, and ../ links
    const testBook: Book = {
      id: 'test-epub-nav',
      title: 'Essai de navigation',
      author: 'Auteur Test',
      format: 'epub',
      status: 'reading',
      isFavorite: false,
      shelfIds: [],
      addedAt: new Date().toISOString(),
      lastOpenedAt: new Date().toISOString(),
      pageCount: 2,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      sha256: 'test-sha-epub-nav',
      isDemo: false,
      epubChapters: [
        {
          id: 'ch-1',
          title: 'Chapitre 1',
          href: 'OEBPS/text/ch1.xhtml',
          htmlContent:
            '<article><p>Début du chapitre <a href="#sec-3">Aller à sec 3</a> et <a href="../notes/appendix.xhtml#fn-2">Voir annexe</a>.</p><p id="sec-3">Passage cible lanterne rouge à la fin du chapitre.</p></article>',
          plainText:
            'Début du chapitre Aller à sec 3 et Voir annexe. ' +
            'Texte intermédiaire '.repeat(25) +
            'Passage cible lanterne rouge à la fin du chapitre.',
        },
        {
          id: 'ch-2',
          title: 'Annexe',
          href: 'OEBPS/notes/appendix.xhtml',
          htmlContent:
            '<article><p>Introduction annexe.</p><p id="fn-2">Note de fin numéro deux.</p></article>',
          plainText: 'Introduction annexe. Note de fin numéro deux.',
        },
      ],
      outline: [
        { id: 'o-1', title: 'Chapitre 1', level: 0, chapterIndex: 0, href: 'OEBPS/text/ch1.xhtml' },
        { id: 'o-2', title: 'Annexe', level: 0, chapterIndex: 1, href: 'OEBPS/notes/appendix.xhtml' },
      ],
    };

    const standaloneScrollWidthSpy = vi
      .spyOn(HTMLElement.prototype, 'scrollWidth', 'get')
      .mockImplementation(function (this: HTMLElement) {
        return this.classList.contains('epub-prose') ? 345 * 4 : 0;
      });

    const isolatedHost = document.createElement('div');
    document.body.appendChild(isolatedHost);
    const isolatedRoot = createRoot(isolatedHost);

    try {
      act(() => {
        isolatedRoot.render(
          <LiseuseStoreProvider disablePersistence>
            <EPUBReaderScreen
              book={testBook}
              safeAreas={{ top: 44, bottom: 34, left: 0, right: 0 }}
              onClose={() => {}}
            />
          </LiseuseStoreProvider>
        );
      });

      expect(isolatedHost.textContent).toContain('Page 1 / 4');

      // Same-chapter #fragment click paginates to element offsetLeft / viewportWidth
      const sec3El = isolatedHost.querySelector('#sec-3') as HTMLElement;
      expect(sec3El).not.toBeNull();
      Object.defineProperty(sec3El, 'offsetLeft', { value: 345 * 2, configurable: true });

      const sameChapLink = isolatedHost.querySelector('a[href="#sec-3"]');
      click(sameChapLink);
      expect(isolatedHost.textContent).toContain('Page 3 / 4');

      // Same-chapter search result jumps immediately to Page 4 / 4
      click(isolatedHost.querySelector('button[aria-label="Rechercher dans le livre"]'));
      const searchInput = isolatedHost.querySelector(
        'input[aria-label="Rechercher dans le livre"]'
      ) as HTMLInputElement;
      setInputValue(searchInput, 'lanterne');
      const resultBtn = Array.from(isolatedHost.querySelectorAll('[role="dialog"] button')).find(
        (b) => (b.textContent ?? '').includes('lanterne')
      );
      expect(resultBtn).toBeDefined();
      click(resultBtn ?? null);
      expect(isolatedHost.textContent).toContain('Page 4 / 4');

      // Cross-chapter ../notes/appendix.xhtml#fn-2 resolves relative path and jumps to target chapter & fragment page
      const offsetLeftSpy = vi
        .spyOn(HTMLElement.prototype, 'offsetLeft', 'get')
        .mockImplementation(function (this: HTMLElement) {
          return this.id === 'fn-2' ? 345 * 3 : 0;
        });

      try {
        const crossChapLink = isolatedHost.querySelector('a[href="../notes/appendix.xhtml#fn-2"]');
        click(crossChapLink);
        expect(isolatedHost.textContent).toContain('Chapitre 2 / 2');
        expect(isolatedHost.textContent).toContain('Page 4 / 4');
      } finally {
        offsetLeftSpy.mockRestore();
      }
    } finally {
      act(() => {
        isolatedRoot.unmount();
      });
      isolatedHost.remove();
      standaloneScrollWidthSpy.mockRestore();
    }
  });

  it('defers PDF single-tap edge turns by ~150 ms so double-tapping in the outer 25 % zone toggles HUD without turning the page', () => {
    vi.useFakeTimers();
    try {
      const pdfCardBtn = container.querySelector(
        'button[aria-label="Ouvrir Fables choisies — Édition typographique"]'
      );
      click(pdfCardBtn);

      const surface = container.querySelector('[data-testid="pdf-reading-surface"]') as HTMLElement;
      const pdfHud = container.querySelector('[data-testid="pdf-hud"]') as HTMLElement;
      surface.getBoundingClientRect = () =>
        ({
          left: 0,
          top: 0,
          right: 360,
          bottom: 700,
          width: 360,
          height: 700,
          x: 0,
          y: 0,
          toJSON: () => ({}),
        }) as DOMRect;

      // Starts on Page 3 / 8 with HUD visible
      expect(container.textContent).toContain('Page 3 / 8');
      expect(pdfHud.getAttribute('data-visible')).toBe('true');

      // Double-tap in right 25 % zone (clientX = 330 -> relX = 0.916) within 150ms
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 330, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 330, clientY: 300 })
        );
      });
      act(() => {
        vi.advanceTimersByTime(80);
      });
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 330, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 330, clientY: 300 })
        );
      });
      act(() => {
        vi.advanceTimersByTime(200);
      });

      // HUD toggled hidden, still on Page 3 / 8 (page turn cancelled!)
      expect(pdfHud.getAttribute('data-visible')).toBe('false');
      expect(container.textContent).toContain('Page 3 / 8');

      // Single right-edge tap turns to Page 4 / 8 after 150 ms
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 330, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 330, clientY: 300 })
        );
      });
      expect(container.textContent).toContain('Page 3 / 8');
      act(() => {
        vi.advanceTimersByTime(160);
      });
      expect(container.textContent).toContain('Page 4 / 8');

      // A second tap arriving after 160ms must NOT toggle HUD — it turns to Page 5 / 8 after 150 ms
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 330, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 330, clientY: 300 })
        );
      });
      expect(pdfHud.getAttribute('data-visible')).toBe('false');
      act(() => {
        vi.advanceTimersByTime(160);
      });
      expect(container.textContent).toContain('Page 5 / 8');

      // Ctrl+wheel zooms PDF and reset pill still works; double-tap while zoomed toggles HUD
      act(() => {
        surface.dispatchEvent(
          new WheelEvent('wheel', { bubbles: true, cancelable: true, ctrlKey: true, deltaY: -200 })
        );
      });
      expect(container.textContent).toContain('200 % · Réinitialiser');

      // Double-tap while zoomed toggles HUD back to visible
      act(() => {
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
        );
        vi.advanceTimersByTime(60);
        surface.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
        );
        surface.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
        );
      });
      expect(pdfHud.getAttribute('data-visible')).toBe('true');

      click(findButtonByText(container, '200 % · Réinitialiser'));
      expect(container.textContent).not.toContain('200 % · Réinitialiser');
    } finally {
      vi.useRealTimers();
    }
  });

  it('enforces inert + visibility:hidden on hidden HUDs and pushed navigation roots, and manages topmost Escape stack & focus trap', () => {
    // 1. Pushed NavigationStack marks background root view inert + visibility:hidden
    const settingsTab = container.querySelector('button[role="tab"][aria-label="Réglages"]');
    click(settingsTab);
    const navRoot = container.querySelector('[data-testid="ios-navigation-root"]') as HTMLElement;
    expect(navRoot.hasAttribute('inert')).toBe(false);
    expect(navRoot.style.visibility).toBe('visible');

    click(container.querySelector('button[aria-label^="Sites autorisés"]'));
    expect(navRoot.getAttribute('aria-hidden')).toBe('true');
    expect(navRoot.hasAttribute('inert')).toBe(true);
    expect(navRoot.style.visibility).toBe('hidden');

    click(container.querySelector('button[aria-label="Retour aux Réglages"]'));
    expect(navRoot.hasAttribute('inert')).toBe(false);
    expect(navRoot.style.visibility).toBe('visible');

    // 2. Nested modal Escape stack in ShelvesManagementSheet + focus restore
    click(container.querySelector('button[role="tab"][aria-label="Bibliothèque"]'));
    const shelvesBtn = container.querySelector(
      'button[aria-label="Gérer les étagères"]'
    ) as HTMLButtonElement;
    shelvesBtn.focus();
    click(shelvesBtn);

    const sheetDialog = container.querySelector('[role="dialog"][aria-label="Étagères"]');
    expect(sheetDialog).not.toBeNull();
    expect(sheetDialog?.contains(document.activeElement)).toBe(true);

    // Open Rename alert on top of ShelvesManagementSheet
    click(container.querySelector('button[aria-label="Renommer Classiques français"]'));
    const alertDialog = container.querySelector(
      '[role="alertdialog"][aria-label="Renommer l\'étagère"]'
    );
    expect(alertDialog).not.toBeNull();

    // First Escape closes ONLY the topmost alert, keeping ShelvesManagementSheet open
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    });
    expect(
      container.querySelector('[role="alertdialog"][aria-label="Renommer l\'étagère"]')
    ).toBeNull();
    expect(container.querySelector('[role="dialog"][aria-label="Étagères"]')).not.toBeNull();

    // Second Escape closes ShelvesManagementSheet and restores focus to trigger button
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    });
    expect(container.querySelector('[role="dialog"][aria-label="Étagères"]')).toBeNull();
    expect(document.activeElement).toBe(shelvesBtn);

    // 3. Book overflow action dialog focus trap (Tab / Shift+Tab wrap) & Escape dismissal
    const overflowBtn = container.querySelector(
      'button[aria-label="Options pour Le Tour du monde en quatre-vingts jours"]'
    ) as HTMLButtonElement;
    overflowBtn.focus();
    click(overflowBtn);

    const overflowDialog = container.querySelector(
      '[role="dialog"][aria-label="Actions pour Le Tour du monde en quatre-vingts jours"]'
    ) as HTMLElement;
    expect(overflowDialog).not.toBeNull();
    const dialogButtons = Array.from(overflowDialog.querySelectorAll('button'));
    expect(dialogButtons.length).toBeGreaterThan(2);
    expect(document.activeElement).toBe(dialogButtons[0]);

    // Shift+Tab from first wraps to last
    act(() => {
      window.dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Tab', shiftKey: true, bubbles: true })
      );
    });
    expect(document.activeElement).toBe(dialogButtons[dialogButtons.length - 1]);

    // Tab from last wraps back to first
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', bubbles: true }));
    });
    expect(document.activeElement).toBe(dialogButtons[0]);

    // Escape closes overflow dialog and restores focus
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    });
    expect(
      container.querySelector(
        '[role="dialog"][aria-label="Actions pour Le Tour du monde en quatre-vingts jours"]'
      )
    ).toBeNull();
    expect(document.activeElement).toBe(overflowBtn);

    // 4. SandboxedWebBrowserSheet supports Escape dismissal and focus restore
    click(container.querySelector('button[role="tab"][aria-label="Sources"]'));
    const beqSourceBtn = findButtonByText(container, 'Bibliothèque électronique du Québec');
    beqSourceBtn.focus();
    click(beqSourceBtn);
    const browserDialog = container.querySelector('[role="dialog"][aria-label^="Navigateur cloisonné"]');
    expect(browserDialog).not.toBeNull();
    expect(browserDialog?.contains(document.activeElement)).toBe(true);
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
    });
    expect(container.querySelector('[role="dialog"][aria-label^="Navigateur cloisonné"]')).toBeNull();
    expect(document.activeElement).toBe(beqSourceBtn);

    // 5. Hidden EPUB HUD and PDF HUD get inert + visibility:hidden
    click(container.querySelector('button[role="tab"][aria-label="Bibliothèque"]'));
    click(
      container.querySelector(
        'button[aria-label^="Reprendre la lecture de Le Tour du monde"]'
      )
    );
    const epubSurface = container.querySelector(
      '[data-testid="epub-reading-surface"]'
    ) as HTMLElement;
    const epubHud = container.querySelector('[data-testid="epub-hud"]') as HTMLElement;
    epubSurface.getBoundingClientRect = () =>
      ({
        left: 0,
        top: 0,
        right: 360,
        bottom: 700,
        width: 360,
        height: 700,
        x: 0,
        y: 0,
        toJSON: () => ({}),
      }) as DOMRect;

    // Double-tap toggles EPUB HUD hidden
    act(() => {
      epubSurface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
    });
    expect(epubHud.getAttribute('aria-hidden')).toBe('true');
    expect(epubHud.hasAttribute('inert')).toBe(true);
    expect(epubHud.style.visibility).toBe('hidden');

    // Double-tap restores EPUB HUD visible, then close EPUB and verify PDF HUD inert + visibility:hidden
    act(() => {
      epubSurface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      epubSurface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
    });
    expect(epubHud.hasAttribute('inert')).toBe(false);
    expect(epubHud.style.visibility).toBe('visible');
    click(container.querySelector('button[aria-label="Fermer"]'));

    click(
      container.querySelector(
        'button[aria-label="Ouvrir Fables choisies — Édition typographique"]'
      )
    );
    const pdfHud = container.querySelector('[data-testid="pdf-hud"]') as HTMLElement;
    expect(pdfHud.hasAttribute('inert')).toBe(false);
    expect(pdfHud.style.visibility).toBe('visible');
    act(() => {
      window.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowRight', bubbles: true }));
    });
    expect(pdfHud.getAttribute('aria-hidden')).toBe('true');
    expect(pdfHud.hasAttribute('inert')).toBe(true);
    expect(pdfHud.style.visibility).toBe('hidden');
  });

  it('synchronizes Light/Dark mode between SimulatorToolbar, Settings Apparence, and status bar while preserving EPUB reader theme overrides', () => {
    const appearanceRoot = container.querySelector('[data-appearance]') as HTMLElement;
    const statusBar = container.querySelector('[data-testid="ios-status-bar"]') as HTMLElement;
    const toolbarAppearanceGroup = container.querySelector(
      '[aria-label="Barre de contrôle du simulateur iPhone"] [role="group"][aria-label="Apparence"]'
    ) as HTMLElement;
    expect(appearanceRoot).not.toBeNull();
    expect(statusBar).not.toBeNull();
    expect(toolbarAppearanceGroup).not.toBeNull();

    const toolbarLightBtn = findButtonByText(toolbarAppearanceGroup, 'Clair');
    const toolbarDarkBtn = findButtonByText(toolbarAppearanceGroup, 'Sombre');

    // Default starts in Light Mode (dark-content #1D1D1F)
    expect(appearanceRoot.getAttribute('data-appearance')).toBe('light');
    expect(statusBar.style.color).toBe('rgb(29, 29, 31)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#1D1D1F');
    expect(toolbarLightBtn.getAttribute('aria-pressed')).toBe('true');
    expect(toolbarDarkBtn.getAttribute('aria-pressed')).toBe('false');

    // Clicking Sombre in SimulatorToolbar switches root to dark, updates status bar to #F5F5F7,
    // and reflects aria-checked="true" on Sombre radio inside Réglages -> Apparence
    click(toolbarDarkBtn);
    expect(appearanceRoot.getAttribute('data-appearance')).toBe('dark');
    expect(statusBar.style.color).toBe('rgb(245, 245, 247)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#F5F5F7');
    expect(toolbarDarkBtn.getAttribute('aria-pressed')).toBe('true');
    expect(toolbarLightBtn.getAttribute('aria-pressed')).toBe('false');

    click(container.querySelector('button[role="tab"][aria-label="Réglages"]'));
    const settingsRadioGroup = container.querySelector(
      '[role="radiogroup"][aria-label="Thème de l\'application"]'
    ) as HTMLElement;
    expect(settingsRadioGroup).not.toBeNull();
    const settingsLightRadio = findButtonByText(settingsRadioGroup, 'Clair');
    const settingsDarkRadio = findButtonByText(settingsRadioGroup, 'Sombre');
    expect(settingsDarkRadio.getAttribute('aria-checked')).toBe('true');
    expect(settingsLightRadio.getAttribute('aria-checked')).toBe('false');

    // Clicking Clair inside Réglages -> Apparence switches back to Light Mode and syncs SimulatorToolbar
    click(settingsLightRadio);
    expect(appearanceRoot.getAttribute('data-appearance')).toBe('light');
    expect(statusBar.style.color).toBe('rgb(29, 29, 31)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#1D1D1F');
    expect(settingsLightRadio.getAttribute('aria-checked')).toBe('true');
    expect(settingsDarkRadio.getAttribute('aria-checked')).toBe('false');
    expect(toolbarLightBtn.getAttribute('aria-pressed')).toBe('true');
    expect(toolbarDarkBtn.getAttribute('aria-pressed')).toBe('false');

    // Opening EPUB reader in Dark Mode: Papier still overrides status bar to dark-content (#1D1D1F),
    // and switching to Nuit uses light-content (#F5F5F7)
    click(toolbarDarkBtn);
    expect(appearanceRoot.getAttribute('data-appearance')).toBe('dark');
    click(container.querySelector('button[role="tab"][aria-label="Bibliothèque"]'));
    click(
      container.querySelector(
        'button[aria-label^="Reprendre la lecture de Le Tour du monde"]'
      )
    );

    const reader = container.querySelector('[data-testid="epub-reader-screen"]');
    expect(reader?.getAttribute('data-theme')).toBe('papier');
    expect(statusBar.style.color).toBe('rgb(29, 29, 31)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#1D1D1F');

    click(container.querySelector('button[aria-label="Réglages d\'affichage"]'));
    click(findButtonByText(container, 'Nuit'));
    expect(reader?.getAttribute('data-theme')).toBe('nuit');
    expect(statusBar.style.color).toBe('rgb(245, 245, 247)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#F5F5F7');

    click(findButtonByText(container, 'Papier'));
    expect(reader?.getAttribute('data-theme')).toBe('papier');
    expect(statusBar.style.color).toBe('rgb(29, 29, 31)');
    expect(statusBar.querySelector('svg')?.getAttribute('fill')).toBe('#1D1D1F');
  });
});
