import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { LiseuseSimulatorShell } from '../src/App';

async function readSimulatorCss(): Promise<string> {
  const fsSpecifier = 'node:fs';
  const fsModule = (await import(/* @vite-ignore */ fsSpecifier)) as {
    readFileSync: (filePath: string, encoding: string) => string;
  };
  return fsModule.readFileSync('src/styles/simulator.css', 'utf8');
}
import {
  clearSessionPersistence,
  LiseuseStoreProvider,
  PREFERENCES_STORAGE_KEY,
} from '../src/store/useLiseuseStore';
import {
  createReaderTapResolver,
  DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX,
  DEFAULT_DOUBLE_TAP_WINDOW_MS,
  type ReaderTapAction,
} from '../src/utils/readerTapResolver';
import {
  APP_TAB_ORDER,
  applyRubberBand,
  nearestTabIndex,
  resolveSwipeTargetIndex,
  scrubProgressFromPointer,
} from '../src/utils/tabSwipePhysics';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

function mockRect(width: number, height = 700, left = 0, top = 0): () => DOMRect {
  return () =>
    ({
      left,
      top,
      right: left + width,
      bottom: top + height,
      width,
      height,
      x: left,
      y: top,
      toJSON: () => ({}),
    }) as DOMRect;
}

describe('readerTapResolver pure module', () => {
  function createHarness() {
    let currentTime = 1000;
    let nextTimerId = 1;
    const timers = new Map<number, { due: number; cb: () => void }>();
    const actions: ReaderTapAction[] = [];

    const resolver = createReaderTapResolver({
      onAction: (action) => actions.push(action),
      now: () => currentTime,
      setTimer: (cb, delayMs) => {
        const id = nextTimerId++;
        timers.set(id, { due: currentTime + delayMs, cb });
        return id;
      },
      clearTimer: (handle) => {
        timers.delete(Number(handle));
      },
    });

    const advance = (ms: number) => {
      currentTime += ms;
      for (const [id, entry] of Array.from(timers.entries())) {
        if (entry.due <= currentTime) {
          timers.delete(id);
          entry.cb();
        }
      }
    };

    return { resolver, actions, advance };
  }

  it('exports default 150 ms window and 44 px max distance', () => {
    expect(DEFAULT_DOUBLE_TAP_WINDOW_MS).toBe(150);
    expect(DEFAULT_DOUBLE_TAP_MAX_DISTANCE_PX).toBe(44);
  });

  it('emits prev, next, and center none after 150 ms for single taps', () => {
    const h = createHarness();

    // Left 25% -> prev
    h.resolver.registerTap({ x: 40, y: 200, containerWidth: 400, isZoomed: false });
    expect(h.actions).toEqual([]);
    h.advance(149);
    expect(h.actions).toEqual([]);
    h.advance(1);
    expect(h.actions).toEqual(['prev']);

    // Right 25% -> next
    h.resolver.registerTap({ x: 360, y: 200, containerWidth: 400, isZoomed: false });
    h.advance(150);
    expect(h.actions).toEqual(['prev', 'next']);

    // Center 25%..75% -> none
    h.resolver.registerTap({ x: 200, y: 200, containerWidth: 400, isZoomed: false });
    h.advance(150);
    expect(h.actions).toEqual(['prev', 'next', 'none']);

    // Zoomed edge single tap -> none
    h.resolver.registerTap({ x: 360, y: 200, containerWidth: 400, isZoomed: true });
    h.advance(150);
    expect(h.actions).toEqual(['prev', 'next', 'none', 'none']);
  });

  it('emits toggleHUD immediately on double-tap within 150 ms & <= 44 px everywhere (left, center, right, zoomed) and cancels pending page turn', () => {
    const h = createHarness();

    // Left edge double-tap
    h.resolver.registerTap({ x: 30, y: 200, containerWidth: 400, isZoomed: false });
    h.advance(90);
    h.resolver.registerTap({ x: 50, y: 220, containerWidth: 400, isZoomed: false }); // dist ~28.3 <= 44
    expect(h.actions).toEqual(['toggleHUD']);
    h.advance(200);
    expect(h.actions).toEqual(['toggleHUD']);

    // Center double-tap
    h.resolver.registerTap({ x: 200, y: 300, containerWidth: 400, isZoomed: false });
    h.advance(150);
    // Single tap fired 'none' at 150ms, now test fresh center double-tap at 120ms
    h.resolver.registerTap({ x: 200, y: 300, containerWidth: 400, isZoomed: false });
    h.advance(120);
    h.resolver.registerTap({ x: 205, y: 305, containerWidth: 400, isZoomed: false });
    expect(h.actions).toEqual(['toggleHUD', 'none', 'toggleHUD']);

    // Right edge double-tap
    h.resolver.registerTap({ x: 370, y: 300, containerWidth: 400, isZoomed: false });
    h.advance(60);
    h.resolver.registerTap({ x: 370, y: 344, containerWidth: 400, isZoomed: false }); // dist = 44 exact
    expect(h.actions).toEqual(['toggleHUD', 'none', 'toggleHUD', 'toggleHUD']);
    h.advance(200);
    expect(h.actions).toHaveLength(4);

    // Zoomed PDF double-tap
    h.resolver.registerTap({ x: 180, y: 250, containerWidth: 400, isZoomed: true });
    h.advance(80);
    h.resolver.registerTap({ x: 182, y: 252, containerWidth: 400, isZoomed: true });
    expect(h.actions).toEqual(['toggleHUD', 'none', 'toggleHUD', 'toggleHUD', 'toggleHUD']);
  });

  it('does not double-tap when two taps are farther than 44 px apart; flushes first tap immediately', () => {
    const h = createHarness();

    h.resolver.registerTap({ x: 30, y: 200, containerWidth: 400, isZoomed: false });
    h.advance(50);
    h.resolver.registerTap({ x: 370, y: 200, containerWidth: 400, isZoomed: false }); // dist 340 > 44
    // First tap flushed as 'prev', second tap pending
    expect(h.actions).toEqual(['prev']);
    h.advance(150);
    expect(h.actions).toEqual(['prev', 'next']);
  });

  it('clears pending tap timer on cancel()', () => {
    const h = createHarness();

    h.resolver.registerTap({ x: 370, y: 200, containerWidth: 400, isZoomed: false });
    h.advance(60);
    h.resolver.cancel();
    h.advance(250);
    expect(h.actions).toEqual([]);
  });
});

describe('tabSwipePhysics pure module', () => {
  it('defines the 4 main tabs in order', () => {
    expect(APP_TAB_ORDER).toEqual(['bibliotheque', 'sources', 'statistiques', 'reglages']);
  });

  it('applies smooth rubber-band resistance outside [minIndex, maxIndex]', () => {
    expect(applyRubberBand(1.5, 0, 3)).toBe(1.5);
    expect(applyRubberBand(0, 0, 3)).toBe(0);
    expect(applyRubberBand(3, 0, 3)).toBe(3);

    const leftOverscroll = applyRubberBand(-0.5, 0, 3);
    expect(leftOverscroll).toBeLessThan(0);
    expect(leftOverscroll).toBeGreaterThan(-0.5);

    const rightOverscroll = applyRubberBand(3.8, 0, 3);
    expect(rightOverscroll).toBeGreaterThan(3);
    expect(rightOverscroll).toBeLessThan(3.8);
  });

  it('commits swipe at >= 30% width or >= 0.35 px/ms flick velocity and clamps bounds', () => {
    // Sub-threshold stays on startIndex
    expect(resolveSwipeTargetIndex(1, -80, 400, -0.15, 4)).toBe(1);
    // >= 30% left swipe advances to next tab
    expect(resolveSwipeTargetIndex(1, -120, 400, -0.1, 4)).toBe(2);
    // >= 30% right swipe returns to previous tab
    expect(resolveSwipeTargetIndex(2, 125, 400, 0.1, 4)).toBe(1);
    // Fast flick velocity (>= 0.35 px/ms) commits even with small delta
    expect(resolveSwipeTargetIndex(0, -30, 400, -0.45, 4)).toBe(1);
    expect(resolveSwipeTargetIndex(3, 30, 400, 0.45, 4)).toBe(2);
    // Clamps at ends
    expect(resolveSwipeTargetIndex(0, 200, 400, 0.8, 4)).toBe(0);
    expect(resolveSwipeTargetIndex(3, -200, 400, -0.8, 4)).toBe(3);
  });

  it('maps tab-bar scrub pointer coordinates smoothly to [0, count - 1] and nearestTabIndex', () => {
    // For barWidth = 400, count = 4, button centers are at 50, 150, 250, 350
    expect(scrubProgressFromPointer(50, 400, 4)).toBeCloseTo(0, 4);
    expect(scrubProgressFromPointer(150, 400, 4)).toBeCloseTo(1, 4);
    expect(scrubProgressFromPointer(200, 400, 4)).toBeCloseTo(1.5, 4);
    expect(scrubProgressFromPointer(250, 400, 4)).toBeCloseTo(2, 4);
    expect(scrubProgressFromPointer(350, 400, 4)).toBeCloseTo(3, 4);
    expect(scrubProgressFromPointer(-20, 400, 4)).toBe(0);
    expect(scrubProgressFromPointer(460, 400, 4)).toBe(3);

    expect(nearestTabIndex(0.4, 4)).toBe(0);
    expect(nearestTabIndex(0.6, 4)).toBe(1);
    expect(nearestTabIndex(2.7, 4)).toBe(3);
    expect(nearestTabIndex(-1, 4)).toBe(0);
    expect(nearestTabIndex(5, 4)).toBe(3);
  });
});

describe('Navigation swipe, Liquid Glass bubble & Effet verre réduit UI integration', () => {
  let container: HTMLDivElement;
  let root: Root;

  beforeEach(() => {
    clearSessionPersistence();
    container = document.createElement('div');
    document.body.appendChild(container);
    root = createRoot(container);
    act(() => {
      root.render(
        React.createElement(LiseuseStoreProvider, {
          disablePersistence: false,
          children: React.createElement(LiseuseSimulatorShell),
        })
      );
    });
  });

  afterEach(() => {
    act(() => {
      root.unmount();
    });
    container.remove();
    clearSessionPersistence();
  });

  it('animates the Liquid Glass bubble with bloom on direct click and slides live on screen swipe & tab-bar scrub', () => {
    vi.useFakeTimers();
    try {
      const bubble = container.querySelector('[data-testid="ios-tabbar-bubble"]') as HTMLElement;
      const track = container.querySelector('[data-testid="tab-swipe-track"]') as HTMLElement;
      const viewport = container.querySelector('[data-testid="tab-swipe-viewport"]') as HTMLElement;
      const tabBar = container.querySelector('nav[role="tablist"]') as HTMLElement;

      expect(bubble).not.toBeNull();
      expect(bubble.getAttribute('data-bubble-anim')).toBe('idle');
      expect(track.getAttribute('data-active-tab')).toBe('bibliotheque');

      // 1. Direct click on Sources triggers elastic bloom animation
      const sourcesBtn = container.querySelector(
        'button[role="tab"][aria-label="Sources"]'
      ) as HTMLElement;
      act(() => {
        sourcesBtn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
      });
      expect(track.getAttribute('data-active-tab')).toBe('sources');
      expect(bubble.getAttribute('data-bubble-anim')).toBe('bloom');
      expect(bubble.style.transform).toBe('translate3d(100%, 0, 0)');

      act(() => {
        vi.advanceTimersByTime(320);
      });
      expect(bubble.getAttribute('data-bubble-anim')).toBe('idle');

      // 2. Continuous horizontal swipe on main screen viewport glides bubble live and commits tab
      viewport.getBoundingClientRect = mockRect(400, 700, 0, 0);
      act(() => {
        viewport.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 300, clientY: 300 })
        );
        viewport.dispatchEvent(
          new MouseEvent('pointermove', { bubbles: true, clientX: 160, clientY: 304 })
        );
      });
      expect(bubble.getAttribute('data-bubble-anim')).toBe('slide');
      // Starting at index 1, dx = -140 / 400 = -0.35 -> progress = 1.35
      expect(Number(bubble.getAttribute('data-progress'))).toBeCloseTo(1.35, 2);

      act(() => {
        viewport.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 160, clientY: 304 })
        );
      });
      expect(track.getAttribute('data-active-tab')).toBe('statistiques');
      expect(bubble.getAttribute('data-bubble-anim')).toBe('idle');
      expect(bubble.style.transform).toBe('translate3d(200%, 0, 0)');

      // 3. Direct finger scrub across the 4-button bottom tab bar slides bubble and switches live to Réglages
      tabBar.getBoundingClientRect = mockRect(400, 62, 0, 760);
      act(() => {
        tabBar.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 250, clientY: 790 })
        );
        tabBar.dispatchEvent(
          new MouseEvent('pointermove', { bubbles: true, clientX: 350, clientY: 790 })
        );
      });
      expect(bubble.getAttribute('data-bubble-anim')).toBe('slide');
      expect(Number(bubble.getAttribute('data-progress'))).toBeCloseTo(3, 2);
      expect(track.getAttribute('data-active-tab')).toBe('reglages');

      act(() => {
        tabBar.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 350, clientY: 790 })
        );
      });
      expect(track.getAttribute('data-active-tab')).toBe('reglages');
      expect(bubble.getAttribute('data-bubble-anim')).toBe('idle');
    } finally {
      vi.useRealTimers();
    }
  });

  it('preserves vertical scroll position per tab and ignores horizontal swipe inside Library filter strip', () => {
    const libraryScroll = container.querySelector(
      '[data-testid="library-scroll-container"]'
    ) as HTMLElement;
    const sourcesScroll = container.querySelector(
      '[data-testid="sources-scroll-container"]'
    ) as HTMLElement;
    const track = container.querySelector('[data-testid="tab-swipe-track"]') as HTMLElement;
    const viewport = container.querySelector('[data-testid="tab-swipe-viewport"]') as HTMLElement;
    const filterStrip = container.querySelector(
      '[data-testid="library-filter-strip"]'
    ) as HTMLElement;

    expect(libraryScroll).not.toBeNull();
    expect(sourcesScroll).not.toBeNull();
    expect(filterStrip.getAttribute('data-horizontal-scroll')).toBe('true');

    // Scroll Library to 180px, switch to Sources, scroll Sources to 95px, return to Library
    libraryScroll.scrollTop = 180;
    const sourcesTab = container.querySelector(
      'button[role="tab"][aria-label="Sources"]'
    ) as HTMLElement;
    act(() => {
      sourcesTab.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });
    sourcesScroll.scrollTop = 95;

    const libTab = container.querySelector(
      'button[role="tab"][aria-label="Bibliothèque"]'
    ) as HTMLElement;
    act(() => {
      libTab.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });

    expect(libraryScroll.scrollTop).toBe(180);
    expect(sourcesScroll.scrollTop).toBe(95);

    // Dragging horizontally starting inside Library filter strip must NOT switch tabs
    viewport.getBoundingClientRect = mockRect(400, 700, 0, 0);
    act(() => {
      filterStrip.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 300, clientY: 220 })
      );
      viewport.dispatchEvent(
        new MouseEvent('pointermove', { bubbles: true, clientX: 100, clientY: 220 })
      );
      viewport.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 100, clientY: 220 })
      );
    });
    expect(track.getAttribute('data-active-tab')).toBe('bibliotheque');
  });

  it('synchronizes Effet verre réduit between Réglages and SimulatorToolbar, updates [data-reduced-glass="true"], and persists across reload', () => {
    const rootShell = container.querySelector('[data-reduced-glass]') as HTMLElement;
    const toolbarPill = container.querySelector(
      '[data-testid="toolbar-reduced-glass-toggle"]'
    ) as HTMLButtonElement;

    expect(rootShell.getAttribute('data-reduced-glass')).toBe('false');
    expect(toolbarPill.textContent).toContain('Verre : Complet');
    expect(toolbarPill.getAttribute('aria-pressed')).toBe('false');

    // Open Réglages and enable "Effet verre réduit"
    const settingsTab = container.querySelector(
      'button[role="tab"][aria-label="Réglages"]'
    ) as HTMLElement;
    act(() => {
      settingsTab.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });

    const settingsToggle = container.querySelector(
      'button[role="switch"][aria-label="Effet verre réduit"]'
    ) as HTMLElement;
    expect(settingsToggle).not.toBeNull();
    expect(settingsToggle.getAttribute('aria-checked')).toBe('false');

    act(() => {
      settingsToggle.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });

    expect(rootShell.getAttribute('data-reduced-glass')).toBe('true');
    expect(settingsToggle.getAttribute('aria-checked')).toBe('true');
    expect(toolbarPill.textContent).toContain('Verre : Réduit');
    expect(toolbarPill.getAttribute('aria-pressed')).toBe('true');
    expect(window.localStorage.getItem(PREFERENCES_STORAGE_KEY)).toContain('"reducedGlass":true');

    // Unmount and remount to verify persistence survives reload
    act(() => {
      root.unmount();
    });
    root = createRoot(container);
    act(() => {
      root.render(
        React.createElement(LiseuseStoreProvider, {
          disablePersistence: false,
          children: React.createElement(LiseuseSimulatorShell),
        })
      );
    });

    const reloadedRoot = container.querySelector('[data-reduced-glass]') as HTMLElement;
    const reloadedPill = container.querySelector(
      '[data-testid="toolbar-reduced-glass-toggle"]'
    ) as HTMLButtonElement;
    expect(reloadedRoot.getAttribute('data-reduced-glass')).toBe('true');
    expect(reloadedPill.textContent).toContain('Verre : Réduit');

    // Clicking toolbar pill disables Effet verre réduit and syncs back to Settings
    act(() => {
      reloadedPill.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });
    expect(reloadedRoot.getAttribute('data-reduced-glass')).toBe('false');
    expect(reloadedPill.textContent).toContain('Verre : Complet');
  });

  it('does not swallow the next direct tab click after scrubbing across the tab bar', () => {
    vi.useFakeTimers();
    try {
      const bubble = container.querySelector('[data-testid="ios-tabbar-bubble"]') as HTMLElement;
      const track = container.querySelector('[data-testid="tab-swipe-track"]') as HTMLElement;
      const tabBar = container.querySelector('nav[role="tablist"]') as HTMLElement;
      const sourcesBtn = container.querySelector(
        'button[role="tab"][aria-label="Sources"]'
      ) as HTMLElement;

      tabBar.getBoundingClientRect = mockRect(400, 62, 0, 760);

      // Scrub across tab bar from Bibliothèque (50) to Réglages (350) without firing a synthesized click
      act(() => {
        tabBar.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 50, clientY: 790 })
        );
        tabBar.dispatchEvent(
          new MouseEvent('pointermove', { bubbles: true, clientX: 350, clientY: 790 })
        );
        tabBar.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 350, clientY: 790 })
        );
      });
      expect(track.getAttribute('data-active-tab')).toBe('reglages');
      expect(bubble.getAttribute('data-bubble-anim')).toBe('idle');

      // Flush the 0ms suppression reset timer (simulating next macrotask user interaction)
      act(() => {
        vi.advanceTimersByTime(0);
      });

      // Immediately clicking another tab button must switch tabs and trigger bloom
      act(() => {
        sourcesBtn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
      });
      expect(track.getAttribute('data-active-tab')).toBe('sources');
      expect(bubble.getAttribute('data-bubble-anim')).toBe('bloom');
    } finally {
      vi.useRealTimers();
    }
  });

  it('applies lg-tab-bubble-slider and disables its transition under prefers-reduced-motion: reduce', async () => {
    const bubble = container.querySelector('[data-testid="ios-tabbar-bubble"]') as HTMLElement;
    expect(bubble).not.toBeNull();
    expect(bubble.classList.contains('lg-tab-bubble-slider')).toBe(true);

    const simulatorCss = await readSimulatorCss();
    const reducedMotionIdx = simulatorCss.indexOf('@media (prefers-reduced-motion: reduce)');
    expect(reducedMotionIdx).toBeGreaterThan(-1);
    const reducedMotionBlock = simulatorCss.slice(reducedMotionIdx);
    expect(reducedMotionBlock).toMatch(
      /\.lg-tab-bubble-slider[\s\S]*?transition:\s*none\s*!important;/
    );
  });

  it('blocks tab swipe when dragging starts on an SVGElement inside [data-horizontal-scroll="true"]', () => {
    const track = container.querySelector('[data-testid="tab-swipe-track"]') as HTMLElement;
    const viewport = container.querySelector('[data-testid="tab-swipe-viewport"]') as HTMLElement;
    const filterStrip = container.querySelector(
      '[data-testid="library-filter-strip"]'
    ) as HTMLElement;

    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const svgPath = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    svg.appendChild(svgPath);
    filterStrip.appendChild(svg);

    try {
      viewport.getBoundingClientRect = mockRect(400, 700, 0, 0);
      act(() => {
        svgPath.dispatchEvent(
          new MouseEvent('pointerdown', { bubbles: true, clientX: 320, clientY: 220 })
        );
        viewport.dispatchEvent(
          new MouseEvent('pointermove', { bubbles: true, clientX: 80, clientY: 220 })
        );
        viewport.dispatchEvent(
          new MouseEvent('pointerup', { bubbles: true, clientX: 80, clientY: 220 })
        );
      });
      expect(track.getAttribute('data-active-tab')).toBe('bibliotheque');
    } finally {
      svg.remove();
    }
  });

  it('clamps the Liquid Glass bubble within [0, 3] and clips its track during edge rubber-band overscroll', () => {
    const bubble = container.querySelector('[data-testid="ios-tabbar-bubble"]') as HTMLElement;
    const bubbleTrack = bubble.parentElement as HTMLElement;
    const viewport = container.querySelector('[data-testid="tab-swipe-viewport"]') as HTMLElement;
    const reglagesBtn = container.querySelector(
      'button[role="tab"][aria-label="Réglages"]'
    ) as HTMLElement;

    expect(bubbleTrack.style.overflow).toBe('hidden');

    // Left edge overscroll on tab 0 (drag right: dx = +200)
    viewport.getBoundingClientRect = mockRect(400, 700, 0, 0);
    act(() => {
      viewport.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 100, clientY: 300 })
      );
      viewport.dispatchEvent(
        new MouseEvent('pointermove', { bubbles: true, clientX: 300, clientY: 300 })
      );
    });
    expect(Number(bubble.getAttribute('data-progress'))).toBe(0);
    expect(bubble.style.transform).toBe('translate3d(0%, 0, 0)');
    act(() => {
      viewport.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 300, clientY: 300 })
      );
    });

    // Right edge overscroll on tab 3 (drag left: dx = -200)
    act(() => {
      reglagesBtn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });
    act(() => {
      viewport.dispatchEvent(
        new MouseEvent('pointerdown', { bubbles: true, clientX: 300, clientY: 300 })
      );
      viewport.dispatchEvent(
        new MouseEvent('pointermove', { bubbles: true, clientX: 100, clientY: 300 })
      );
    });
    expect(Number(bubble.getAttribute('data-progress'))).toBe(3);
    expect(bubble.style.transform).toBe('translate3d(300%, 0, 0)');
    act(() => {
      viewport.dispatchEvent(
        new MouseEvent('pointerup', { bubbles: true, clientX: 100, clientY: 300 })
      );
    });
  });

  it('keeps SimulatorToolbar reset button and reader glass borders consistent in reduced-glass mode', async () => {
    const resetBtn = container.querySelector(
      '[data-testid="toolbar-reset-demo"]'
    ) as HTMLButtonElement;
    const toolbarPill = container.querySelector(
      '[data-testid="toolbar-reduced-glass-toggle"]'
    ) as HTMLButtonElement;

    expect(resetBtn).not.toBeNull();
    expect(resetBtn.classList.contains('lg-glass')).toBe(true);

    act(() => {
      toolbarPill.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    });
    expect(resetBtn.style.boxShadow).toBe('none');

    const simulatorCss = await readSimulatorCss();
    expect(simulatorCss).toContain('var(--lg-reader-fallback-border, var(--lg-fallback-border))');
  });
});
