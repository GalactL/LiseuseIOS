import { describe, expect, it } from 'vitest';
import {
  createDemoState,
  OFFLINE_IA_CATALOG,
  RECOMMENDED_FRENCH_SOURCES,
} from '../src/data/demoLibrary';
import {
  buildSimulatedCatalogBook,
  clearSessionPersistence,
  createInitialLiseuseState,
  liseuseReducer,
  loadReducedGlassPreference,
  loadStateFromSession,
  parseLocalFileToBook,
  PREFERENCES_STORAGE_KEY,
  saveReducedGlassPreference,
  SESSION_STORAGE_KEY,
  UNSUPPORTED_FORMAT_ERROR,
} from '../src/store/useLiseuseStore';
import {
  automaticStatus,
  computeProgressPercentage,
  computeReadingStatistics,
  filterLibraryBooks,
  formatReadingDuration,
  formatStreakDays,
  type Book,
} from '../src/types/models';

describe('Demo Library & Liseuse Store', () => {
  const fixedDate = new Date(2026, 11, 26, 15, 0, 0);

  it('builds complete French public-domain demo library, shelves, sessions, and sources', () => {
    const demo = createDemoState(fixedDate);

    expect(demo.books).toHaveLength(4);
    expect(demo.books.map((b) => b.format)).toEqual(['epub', 'epub', 'pdf', 'epub']);
    expect(demo.books.map((b) => b.status)).toEqual(['reading', 'toRead', 'reading', 'finished']);

    // Book 1: Jules Verne ~34%, favorite, 5 chapters, custom cover
    expect(demo.books[0].title).toContain('Tour du monde');
    expect(demo.books[0].isFavorite).toBe(true);
    expect(demo.books[0].epubChapters).toHaveLength(5);
    expect(computeProgressPercentage(demo.books[0])).toBe(34);
    expect(demo.books[0].coverDataUrl).toBeTruthy();

    // Book 2: Maupassant typographic fallback cover (no coverDataUrl)
    expect(demo.books[1].author).toBe('Guy de Maupassant');
    expect(demo.books[1].epubChapters).toHaveLength(4);
    expect(demo.books[1].coverDataUrl).toBeUndefined();

    // Book 3: La Fontaine PDF, 8 pages, 3 top-level TOC sections
    expect(demo.books[2].pdfDemoPages).toHaveLength(8);
    expect(demo.books[2].outline.filter((o) => o.level === 0)).toHaveLength(3);

    // Book 4: Baudelaire finished 100%, favorite
    expect(demo.books[3].status).toBe('finished');
    expect(computeProgressPercentage(demo.books[3])).toBe(100);
    expect(demo.books[3].isFavorite).toBe(true);

    // Shelves
    expect(demo.shelves.map((s) => s.name)).toEqual([
      'Classiques français',
      'Voyages & Aventures',
      'Poésie',
    ]);

    // Reading statistics: 5-day streak, 35 min today, 2 h 40 this week
    const stats = computeReadingStatistics(demo.readingSessions, demo.books, fixedDate);
    expect(stats.currentStreakDays).toBe(5);
    expect(formatStreakDays(stats.currentStreakDays)).toBe('5 jours');
    expect(formatReadingDuration(stats.todayDurationSeconds)).toBe('35 min');
    expect(formatReadingDuration(stats.thisWeekDurationSeconds)).toBe('2 h 40');
    expect(stats.perBookStats.length).toBeGreaterThanOrEqual(3);

    // Recommended & initial web sources + offline IA catalog
    expect(RECOMMENDED_FRENCH_SOURCES).toHaveLength(5);
    expect(demo.webSources).toHaveLength(2);
    expect(demo.webSources.every((s) => s.isEnabled)).toBe(true);
    expect(OFFLINE_IA_CATALOG).toHaveLength(6);
  });

  it('filters library books by status, favorites, shelf, and search query', () => {
    const state = createInitialLiseuseState(fixedDate);

    expect(filterLibraryBooks(state.books, { statusFilter: 'all' })).toHaveLength(4);
    expect(filterLibraryBooks(state.books, { statusFilter: 'reading' })).toHaveLength(2);
    expect(filterLibraryBooks(state.books, { statusFilter: 'toRead' })).toHaveLength(1);
    expect(filterLibraryBooks(state.books, { statusFilter: 'finished' })).toHaveLength(1);
    expect(filterLibraryBooks(state.books, { statusFilter: 'favorites' })).toHaveLength(2);

    const poesieShelf = state.shelves.find((s) => s.name === 'Poésie')!;
    expect(filterLibraryBooks(state.books, { shelfId: poesieShelf.id })).toHaveLength(2);

    expect(filterLibraryBooks(state.books, { searchQuery: 'verne' })).toHaveLength(1);
    expect(filterLibraryBooks(state.books, { searchQuery: 'fables' })).toHaveLength(1);
  });

  it('computes automatic status transitions mirroring LibraryStatusTransition.swift', () => {
    const pdfBase: Book = {
      id: 'b-pdf',
      title: 'Test PDF',
      author: 'Auteur',
      format: 'pdf',
      status: 'toRead',
      isFavorite: false,
      shelfIds: [],
      addedAt: fixedDate.toISOString(),
      lastOpenedAt: null,
      pageCount: 10,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      sha256: 'abc',
      isDemo: false,
      outline: [],
    };
    expect(automaticStatus(pdfBase)).toBe('toRead');
    expect(automaticStatus({ ...pdfBase, currentPageIndex: 3 })).toBe('reading');
    expect(automaticStatus({ ...pdfBase, currentPageIndex: 9 })).toBe('finished');

    const epubBase: Book = {
      ...pdfBase,
      id: 'b-epub',
      format: 'epub',
      pageCount: 4,
    };
    expect(automaticStatus(epubBase)).toBe('toRead');
    expect(automaticStatus({ ...epubBase, currentChapterIndex: 0, chapterProgressFraction: 0.25 })).toBe(
      'reading'
    );
    expect(automaticStatus({ ...epubBase, currentChapterIndex: 3, chapterProgressFraction: 1.0 })).toBe(
      'finished'
    );
  });

  it('handles book editing, progress logging, and deletion', () => {
    let state = createInitialLiseuseState(fixedDate);
    const maupassantId = state.books[1].id;

    state = liseuseReducer(state, {
      type: 'UPDATE_BOOK',
      bookId: maupassantId,
      patch: {
        title: 'Contes choisis',
        author: 'G. de Maupassant',
        isFavorite: true,
        shelfIds: [state.shelves[0].id, state.shelves[1].id],
      },
    });
    expect(state.books[1].title).toBe('Contes choisis');
    expect(state.books[1].isFavorite).toBe(true);
    expect(state.books[1].shelfIds).toHaveLength(2);

    const sessionsBefore = state.readingSessions.length;
    state = liseuseReducer(state, {
      type: 'UPDATE_BOOK_PROGRESS',
      bookId: maupassantId,
      progress: {
        currentChapterIndex: 1,
        chapterProgressFraction: 0.5,
        sessionDurationSeconds: 180,
      },
      nowIso: fixedDate.toISOString(),
    });
    expect(state.books[1].status).toBe('reading');
    expect(state.books[1].lastOpenedAt).toBe(fixedDate.toISOString());
    expect(state.readingSessions).toHaveLength(sessionsBefore + 1);

    // Delete active book cleans up activeBookId, bookmarks, and sessions
    const verneId = state.books[0].id;
    state = liseuseReducer(state, { type: 'OPEN_BOOK', bookId: verneId });
    expect(state.activeBookId).toBe(verneId);
    state = liseuseReducer(state, { type: 'DELETE_BOOK', bookId: verneId });
    expect(state.activeBookId).toBeNull();
    expect(state.books.some((b) => b.id === verneId)).toBe(false);
    expect(state.bookmarks.some((bm) => bm.bookId === verneId)).toBe(false);
    expect(state.readingSessions.some((s) => s.bookId === verneId)).toBe(false);
  });

  it('supports shelf CRUD and removes deleted shelf from books', () => {
    let state = createInitialLiseuseState(fixedDate);
    state = liseuseReducer(state, { type: 'CREATE_SHELF', id: 'shelf-essais', name: 'Essais' });
    expect(state.shelves.some((s) => s.id === 'shelf-essais' && s.name === 'Essais')).toBe(true);

    state = liseuseReducer(state, {
      type: 'RENAME_SHELF',
      shelfId: 'shelf-essais',
      name: 'Essais & Philosophie',
    });
    expect(state.shelves.find((s) => s.id === 'shelf-essais')?.name).toBe('Essais & Philosophie');

    const classiquesId = state.shelves[0].id;
    state = liseuseReducer(state, { type: 'DELETE_SHELF', shelfId: classiquesId });
    expect(state.shelves.some((s) => s.id === classiquesId)).toBe(false);
    expect(state.books.every((b) => !b.shelfIds.includes(classiquesId))).toBe(true);
  });

  it('toggles and removes bookmarks accurately', () => {
    let state = createInitialLiseuseState(fixedDate);
    const pdfBook = state.books[2]; // La Fontaine PDF (bookmark exists on page 2)

    const initialCount = state.bookmarks.filter((bm) => bm.bookId === pdfBook.id).length;
    // Add bookmark on page 4
    state = liseuseReducer(state, {
      type: 'TOGGLE_BOOKMARK',
      id: 'bm-new',
      input: { bookId: pdfBook.id, pageIndex: 4, excerpt: 'Le Lion et le Rat' },
    });
    expect(state.bookmarks.filter((bm) => bm.bookId === pdfBook.id)).toHaveLength(initialCount + 1);

    // Toggling same page removes it
    state = liseuseReducer(state, {
      type: 'TOGGLE_BOOKMARK',
      id: 'bm-ignored',
      input: { bookId: pdfBook.id, pageIndex: 4 },
    });
    expect(state.bookmarks.filter((bm) => bm.bookId === pdfBook.id)).toHaveLength(initialCount);
  });

  it('detects duplicate sha256 imports and handles open/copy/cancel + rejects unsupported extensions', async () => {
    const txtFile = new File(['hello'], 'notes.txt', { type: 'text/plain' });
    await expect(parseLocalFileToBook(txtFile)).rejects.toThrow(UNSUPPORTED_FORMAT_ERROR);

    let state = createInitialLiseuseState(fixedDate);
    const existing = state.books[0];
    const duplicateIncoming: Book = {
      ...existing,
      id: 'incoming-dup',
      title: 'Copie du Tour du monde',
    };

    state = liseuseReducer(state, {
      type: 'IMPORT_BOOK_RESOLVED',
      incomingBook: duplicateIncoming,
      fileName: 'tour-du-monde.epub',
    });
    expect(state.pendingDuplicate).not.toBeNull();
    expect(state.pendingDuplicate?.existingBook.id).toBe(existing.id);

    // Open existing duplicate
    const openedState = liseuseReducer(state, { type: 'OPEN_EXISTING_DUPLICATE' });
    expect(openedState.activeBookId).toBe(existing.id);
    expect(openedState.pendingDuplicate).toBeNull();

    // Import copy anyway
    const copiedState = liseuseReducer(state, { type: 'IMPORT_DUPLICATE_COPY' });
    expect(copiedState.books).toHaveLength(state.books.length + 1);
    expect(copiedState.pendingDuplicate).toBeNull();

    // Cancel pending duplicate
    const cancelledState = liseuseReducer(state, { type: 'CANCEL_PENDING_DUPLICATE' });
    expect(cancelledState.pendingDuplicate).toBeNull();
    expect(cancelledState.books).toHaveLength(state.books.length);
  });

  it('toggles empty mode, resets demo, and imports from offline catalog', () => {
    let state = createInitialLiseuseState(fixedDate);
    expect(state.isEmptyMode).toBe(false);
    expect(state.books).toHaveLength(4);

    // Switch to empty mode
    state = liseuseReducer(state, { type: 'TOGGLE_EMPTY_MODE' });
    expect(state.isEmptyMode).toBe(true);
    expect(state.books).toHaveLength(0);
    expect(state.shelves).toHaveLength(0);

    // Import simulated offline catalog entry
    const simulated = buildSimulatedCatalogBook(OFFLINE_IA_CATALOG[0].id)!;
    state = liseuseReducer(state, {
      type: 'IMPORT_BOOK_RESOLVED',
      incomingBook: simulated,
      fileName: 'vingt-mille.epub',
    });
    expect(state.books).toHaveLength(1);
    expect(state.isEmptyMode).toBe(false);

    // Reset demo restores fresh 4 demo books
    state = liseuseReducer(state, { type: 'RESET_DEMO', referenceDate: fixedDate });
    expect(state.books).toHaveLength(4);
    expect(state.shelves).toHaveLength(3);
    expect(state.isEmptyMode).toBe(false);
  });

  it('defaults appearanceMode to light, switches light/dark, persists across empty mode, and resets on RESET_DEMO', () => {
    let state = createInitialLiseuseState(fixedDate);
    expect(state.appearanceMode).toBe('light');

    state = liseuseReducer(state, { type: 'SET_APPEARANCE_MODE', mode: 'dark' });
    expect(state.appearanceMode).toBe('dark');

    state = liseuseReducer(state, { type: 'SET_APPEARANCE_MODE', mode: 'light' });
    expect(state.appearanceMode).toBe('light');

    // Switch back to dark and verify it persists across TOGGLE_EMPTY_MODE in both directions
    state = liseuseReducer(state, { type: 'SET_APPEARANCE_MODE', mode: 'dark' });
    state = liseuseReducer(state, { type: 'TOGGLE_EMPTY_MODE' });
    expect(state.isEmptyMode).toBe(true);
    expect(state.appearanceMode).toBe('dark');

    state = liseuseReducer(state, { type: 'TOGGLE_EMPTY_MODE' });
    expect(state.isEmptyMode).toBe(false);
    expect(state.appearanceMode).toBe('dark');

    // RESET_DEMO resets appearanceMode back to light
    state = liseuseReducer(state, { type: 'RESET_DEMO', referenceDate: fixedDate });
    expect(state.appearanceMode).toBe('light');
  });

  it('defaults reducedGlass to false, toggles and persists via localStorage with retrocompatible fallback', () => {
    clearSessionPersistence();
    expect(loadReducedGlassPreference()).toBe(false);

    let state = createInitialLiseuseState(fixedDate);
    expect(state.reducedGlass).toBe(false);

    state = liseuseReducer(state, { type: 'SET_REDUCED_GLASS', enabled: true });
    expect(state.reducedGlass).toBe(true);

    // Persists across empty mode toggles
    state = liseuseReducer(state, { type: 'TOGGLE_EMPTY_MODE' });
    expect(state.reducedGlass).toBe(true);
    state = liseuseReducer(state, { type: 'TOGGLE_EMPTY_MODE' });
    expect(state.reducedGlass).toBe(true);

    // localStorage persistence round-trip
    saveReducedGlassPreference(true);
    expect(window.localStorage.getItem(PREFERENCES_STORAGE_KEY)).toContain('"reducedGlass":true');
    expect(loadReducedGlassPreference()).toBe(true);

    // Retrocompatible fallback when legacy sessionStorage JSON lacks reducedGlass
    clearSessionPersistence();
    window.sessionStorage.setItem(
      SESSION_STORAGE_KEY,
      JSON.stringify({
        books: state.books.map(({ pdfData: _p, ...rest }) => rest),
        shelves: state.shelves,
        appearanceMode: 'dark',
      })
    );
    const restoredLegacy = loadStateFromSession();
    expect(restoredLegacy).not.toBeNull();
    expect(restoredLegacy?.reducedGlass).toBe(false);
    expect(restoredLegacy?.appearanceMode).toBe('dark');

    clearSessionPersistence();
  });
});
