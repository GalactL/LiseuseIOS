import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { LiseuseSimulatorShell } from '../src/App';
import { LiseuseStoreProvider } from '../src/store/useLiseuseStore';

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
    expect(bezel?.getAttribute('data-device')).toBe('standard');
    expect(bezel?.getAttribute('data-orientation')).toBe('portrait');

    click(findButtonByText(container, 'iPhone SE (compact)'));
    expect(bezel?.getAttribute('data-device')).toBe('se');
    expect(container.querySelector('[data-testid="dynamic-island"]')).toBeNull();

    click(findButtonByText(container, 'iPhone 16 Pro Max'));
    expect(bezel?.getAttribute('data-device')).toBe('promax');
    expect(container.querySelector('[data-testid="dynamic-island"]')).not.toBeNull();

    click(findButtonByText(container, 'Paysage'));
    expect(bezel?.getAttribute('data-orientation')).toBe('landscape');

    click(findButtonByText(container, 'Portrait'));
    expect(bezel?.getAttribute('data-orientation')).toBe('portrait');
  });

  it('switches across all 4 tabs and pushes/pops Sites autorisés in Settings', () => {
    const tabBar = container.querySelector('[role="tablist"]');
    expect(tabBar).not.toBeNull();

    // Sources tab
    const sourcesTab = container.querySelector('button[role="tab"][aria-label="Sources"]');
    click(sourcesTab);
    expect(container.textContent).toContain('Import par lien HTTPS direct');
    expect(container.textContent).toContain('Internet Archive');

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

    // Verify HUD initially visible, tap center 50% toggles it hidden and back visible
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

    act(() => {
      surface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      surface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
    });
    expect(hud?.getAttribute('data-visible')).toBe('false');

    act(() => {
      surface.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 180, clientY: 300 })
      );
      surface.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 180, clientY: 300 })
      );
    });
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
});
