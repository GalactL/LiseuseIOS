import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useReducer,
} from 'react';
import {
  createDemoState,
  OFFLINE_IA_CATALOG,
  RECOMMENDED_FRENCH_SOURCES,
} from '../data/demoLibrary';
import { parseLocalEpub } from '../parsers/epubParser';
import { parseLocalPdf } from '../parsers/pdfParser';
import { clampFontSize, EPUB_TYPOGRAPHY_LIMITS } from '../tokens/editorialTokens';
import {
  LIQUID_GLASS_THEMES,
  type AppearanceMode,
  type LiquidGlassThemeTokens,
} from '../tokens/liquidGlassTokens';
import {
  automaticStatus,
  computeProgressFraction,
  type Book,
  type Bookmark,
  type EPUBTypographySettings,
  type LiseusePersistedState,
  type PDFDisplaySettings,
  type PendingDuplicateImport,
  type ReadingSession,
  type ReadingStatus,
  type Shelf,
  type WebSource,
} from '../types/models';

export const UNSUPPORTED_FORMAT_ERROR =
  'Format non pris en charge. Importez un fichier EPUB ou PDF.';
export const SESSION_STORAGE_KEY = 'liseuse-windows-preview-session-v1';
export const PREFERENCES_STORAGE_KEY = 'liseuse-windows-preview-prefs-v1';

export interface LiseuseState {
  books: Book[];
  shelves: Shelf[];
  bookmarks: Bookmark[];
  readingSessions: ReadingSession[];
  webSources: WebSource[];
  isInternetArchiveEnabled: boolean;
  epubSettings: EPUBTypographySettings;
  pdfSettings: PDFDisplaySettings;
  brightness: number;
  appearanceMode: AppearanceMode;
  reducedGlass: boolean;
  isEmptyMode: boolean;
  activeBookId: string | null;
  pendingDuplicate: PendingDuplicateImport | null;
  lastError: string | null;
  isImporting: boolean;
}

export interface BookUpdatePatch {
  title?: string;
  author?: string;
  status?: ReadingStatus;
  isFavorite?: boolean;
  shelfIds?: string[];
}

export interface BookProgressUpdate {
  currentPageIndex?: number;
  currentChapterIndex?: number;
  chapterProgressFraction?: number;
  sessionDurationSeconds?: number;
}

export interface ToggleBookmarkInput {
  bookId: string;
  pageIndex?: number;
  chapterIndex?: number;
  chapterTitle?: string;
  progressFraction?: number;
  excerpt?: string;
}

export interface WebSourceInput {
  name: string;
  baseUrl: string;
  allowedHosts: string[];
  isEnabled?: boolean;
}

export type LiseuseAction =
  | { type: 'RESET_DEMO'; referenceDate?: Date }
  | { type: 'TOGGLE_EMPTY_MODE' }
  | { type: 'SET_EMPTY_MODE'; empty: boolean }
  | { type: 'SET_IMPORTING'; isImporting: boolean }
  | { type: 'SET_ERROR'; message: string | null }
  | { type: 'IMPORT_BOOK_RESOLVED'; incomingBook: Book; fileName: string }
  | { type: 'OPEN_EXISTING_DUPLICATE' }
  | { type: 'IMPORT_DUPLICATE_COPY' }
  | { type: 'CANCEL_PENDING_DUPLICATE' }
  | { type: 'OPEN_BOOK'; bookId: string; nowIso?: string }
  | { type: 'CLOSE_BOOK' }
  | { type: 'UPDATE_BOOK'; bookId: string; patch: BookUpdatePatch }
  | { type: 'TOGGLE_FAVORITE'; bookId: string }
  | { type: 'SET_BOOK_STATUS'; bookId: string; status: ReadingStatus }
  | { type: 'DELETE_BOOK'; bookId: string }
  | { type: 'UPDATE_BOOK_PROGRESS'; bookId: string; progress: BookProgressUpdate; nowIso?: string }
  | { type: 'CREATE_SHELF'; id: string; name: string }
  | { type: 'RENAME_SHELF'; shelfId: string; name: string }
  | { type: 'DELETE_SHELF'; shelfId: string }
  | { type: 'TOGGLE_BOOKMARK'; input: ToggleBookmarkInput; id: string; nowIso?: string }
  | { type: 'REMOVE_BOOKMARK'; bookmarkId: string }
  | { type: 'UPDATE_EPUB_SETTINGS'; patch: Partial<EPUBTypographySettings> }
  | { type: 'ADJUST_FONT_SIZE'; delta: number }
  | { type: 'UPDATE_PDF_SETTINGS'; patch: Partial<PDFDisplaySettings> }
  | { type: 'SET_BRIGHTNESS'; value: number }
  | { type: 'SET_APPEARANCE_MODE'; mode: AppearanceMode }
  | { type: 'SET_REDUCED_GLASS'; enabled: boolean }
  | { type: 'TOGGLE_INTERNET_ARCHIVE' }
  | { type: 'ADD_WEB_SOURCE'; source: WebSource }
  | { type: 'UPDATE_WEB_SOURCE'; sourceId: string; patch: Partial<Omit<WebSource, 'id'>> }
  | { type: 'DELETE_WEB_SOURCE'; sourceId: string };

function generateId(prefix: string): string {
  if (typeof globalThis.crypto?.randomUUID === 'function') {
    return `${prefix}-${globalThis.crypto.randomUUID()}`;
  }
  return `${prefix}-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 9)}`;
}

function clampBrightness(value: number): number {
  if (!Number.isFinite(value)) return 1.0;
  return Math.round(Math.min(Math.max(value, 0.15), 1.0) * 100) / 100;
}

function parseAppearanceMode(value: unknown): AppearanceMode {
  return value === 'dark' ? 'dark' : 'light';
}

export function createEmptyLiseuseState(): LiseuseState {
  const demoDefaults = createDemoState();
  return {
    books: [],
    shelves: [],
    bookmarks: [],
    readingSessions: [],
    webSources: [],
    isInternetArchiveEnabled: true,
    epubSettings: demoDefaults.epubSettings,
    pdfSettings: demoDefaults.pdfSettings,
    brightness: 1.0,
    appearanceMode: 'light',
    reducedGlass: false,
    isEmptyMode: true,
    activeBookId: null,
    pendingDuplicate: null,
    lastError: null,
    isImporting: false,
  };
}

export function createInitialLiseuseState(referenceDate: Date = new Date()): LiseuseState {
  const demo = createDemoState(referenceDate);
  return {
    ...demo,
    appearanceMode: 'light',
    reducedGlass: false,
    isEmptyMode: false,
    activeBookId: null,
    pendingDuplicate: null,
    lastError: null,
    isImporting: false,
  };
}

function getSessionStorageSafe(): Storage | null {
  try {
    if (typeof window !== 'undefined' && window.sessionStorage) {
      return window.sessionStorage;
    }
  } catch {
    return null;
  }
  return null;
}

function getLocalStorageSafe(): Storage | null {
  try {
    if (typeof window !== 'undefined' && window.localStorage) {
      return window.localStorage;
    }
  } catch {
    return null;
  }
  return null;
}

export function loadReducedGlassPreference(): boolean {
  const storage = getLocalStorageSafe();
  if (!storage) return false;
  try {
    const raw = storage.getItem(PREFERENCES_STORAGE_KEY);
    if (!raw) return false;
    const parsed = JSON.parse(raw) as Partial<Pick<LiseusePersistedState, 'reducedGlass'>>;
    return typeof parsed?.reducedGlass === 'boolean' ? parsed.reducedGlass : false;
  } catch {
    return false;
  }
}

export function saveReducedGlassPreference(enabled: boolean): void {
  const storage = getLocalStorageSafe();
  if (!storage) return;
  try {
    storage.setItem(PREFERENCES_STORAGE_KEY, JSON.stringify({ reducedGlass: Boolean(enabled) }));
  } catch {
    // Ignore storage quota or privacy-mode errors
  }
}

function saveStateToSession(state: LiseuseState): void {
  saveReducedGlassPreference(state.reducedGlass);
  const storage = getSessionStorageSafe();
  if (!storage) return;
  try {
    const serializableBooks: Array<Omit<Book, 'pdfData'>> = state.books.map((book) => {
      const { pdfData: _ignoredBinary, ...rest } = book;
      // Avoid blowing up sessionStorage quota with huge custom imported books
      if (!book.isDemo && book.epubChapters && book.epubChapters.length > 30) {
        return { ...rest, epubChapters: book.epubChapters.slice(0, 30) };
      }
      return rest;
    });

    const payload: LiseusePersistedState = {
      books: serializableBooks,
      shelves: state.shelves,
      bookmarks: state.bookmarks,
      readingSessions: state.readingSessions,
      webSources: state.webSources,
      isInternetArchiveEnabled: state.isInternetArchiveEnabled,
      epubSettings: state.epubSettings,
      pdfSettings: state.pdfSettings,
      brightness: state.brightness,
      appearanceMode: state.appearanceMode,
      reducedGlass: state.reducedGlass,
      isEmptyMode: state.isEmptyMode,
    };
    storage.setItem(SESSION_STORAGE_KEY, JSON.stringify(payload));
  } catch {
    // Ignore storage quota or privacy-mode errors
  }
}

export function loadStateFromSession(): LiseuseState | null {
  const persistedReducedGlass = loadReducedGlassPreference();
  const storage = getSessionStorageSafe();
  if (!storage) return null;
  try {
    const raw = storage.getItem(SESSION_STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<LiseusePersistedState>;
    if (!parsed || !Array.isArray(parsed.books) || !Array.isArray(parsed.shelves)) {
      return null;
    }
    const base = createInitialLiseuseState();
    return {
      ...base,
      books: parsed.books,
      shelves: parsed.shelves,
      bookmarks: Array.isArray(parsed.bookmarks) ? parsed.bookmarks : base.bookmarks,
      readingSessions: Array.isArray(parsed.readingSessions)
        ? parsed.readingSessions
        : base.readingSessions,
      webSources: Array.isArray(parsed.webSources) ? parsed.webSources : base.webSources,
      isInternetArchiveEnabled:
        typeof parsed.isInternetArchiveEnabled === 'boolean'
          ? parsed.isInternetArchiveEnabled
          : base.isInternetArchiveEnabled,
      epubSettings: parsed.epubSettings
        ? {
            ...base.epubSettings,
            ...parsed.epubSettings,
            fontSizePoints: clampFontSize(parsed.epubSettings.fontSizePoints),
          }
        : base.epubSettings,
      pdfSettings: parsed.pdfSettings
        ? { ...base.pdfSettings, ...parsed.pdfSettings }
        : base.pdfSettings,
      brightness:
        typeof parsed.brightness === 'number' ? clampBrightness(parsed.brightness) : 1.0,
      appearanceMode: parseAppearanceMode(parsed.appearanceMode),
      reducedGlass:
        typeof parsed.reducedGlass === 'boolean' ? parsed.reducedGlass : persistedReducedGlass,
      isEmptyMode: Boolean(parsed.isEmptyMode),
      activeBookId: null,
      pendingDuplicate: null,
      lastError: null,
      isImporting: false,
    };
  } catch {
    return null;
  }
}

export function clearSessionPersistence(): void {
  const sessionStore = getSessionStorageSafe();
  if (sessionStore) {
    try {
      sessionStore.removeItem(SESSION_STORAGE_KEY);
    } catch {
      // Ignore
    }
  }
  const localStore = getLocalStorageSafe();
  if (localStore) {
    try {
      localStore.removeItem(PREFERENCES_STORAGE_KEY);
    } catch {
      // Ignore
    }
  }
}

export function liseuseReducer(state: LiseuseState, action: LiseuseAction): LiseuseState {
  switch (action.type) {
    case 'RESET_DEMO': {
      return createInitialLiseuseState(action.referenceDate);
    }

    case 'TOGGLE_EMPTY_MODE': {
      const next = state.isEmptyMode ? createInitialLiseuseState() : createEmptyLiseuseState();
      return {
        ...next,
        appearanceMode: state.appearanceMode,
        reducedGlass: state.reducedGlass,
      };
    }

    case 'SET_EMPTY_MODE': {
      if (action.empty === state.isEmptyMode) return state;
      const next = action.empty ? createEmptyLiseuseState() : createInitialLiseuseState();
      return {
        ...next,
        appearanceMode: state.appearanceMode,
        reducedGlass: state.reducedGlass,
      };
    }

    case 'SET_IMPORTING': {
      return { ...state, isImporting: action.isImporting };
    }

    case 'SET_ERROR': {
      return { ...state, lastError: action.message };
    }

    case 'IMPORT_BOOK_RESOLVED': {
      const existingBook = state.books.find((b) => b.sha256 === action.incomingBook.sha256);
      if (existingBook) {
        return {
          ...state,
          isImporting: false,
          lastError: null,
          pendingDuplicate: {
            existingBook,
            incomingBook: action.incomingBook,
            fileName: action.fileName,
          },
        };
      }
      return {
        ...state,
        books: [action.incomingBook, ...state.books],
        isEmptyMode: false,
        isImporting: false,
        lastError: null,
        pendingDuplicate: null,
      };
    }

    case 'OPEN_EXISTING_DUPLICATE': {
      if (!state.pendingDuplicate) return state;
      const targetId = state.pendingDuplicate.existingBook.id;
      const nowIso = new Date().toISOString();
      return {
        ...state,
        activeBookId: targetId,
        pendingDuplicate: null,
        books: state.books.map((book) =>
          book.id === targetId ? { ...book, lastOpenedAt: nowIso } : book
        ),
      };
    }

    case 'IMPORT_DUPLICATE_COPY': {
      if (!state.pendingDuplicate) return state;
      const copyBook: Book = {
        ...state.pendingDuplicate.incomingBook,
        id: generateId('book'),
        addedAt: new Date().toISOString(),
      };
      return {
        ...state,
        books: [copyBook, ...state.books],
        isEmptyMode: false,
        pendingDuplicate: null,
      };
    }

    case 'CANCEL_PENDING_DUPLICATE': {
      return { ...state, pendingDuplicate: null };
    }

    case 'OPEN_BOOK': {
      const exists = state.books.some((b) => b.id === action.bookId);
      if (!exists) return state;
      const nowIso = action.nowIso ?? new Date().toISOString();
      return {
        ...state,
        activeBookId: action.bookId,
        books: state.books.map((book) =>
          book.id === action.bookId ? { ...book, lastOpenedAt: nowIso } : book
        ),
      };
    }

    case 'CLOSE_BOOK': {
      return { ...state, activeBookId: null };
    }

    case 'UPDATE_BOOK': {
      const validShelfIds = new Set(state.shelves.map((s) => s.id));
      return {
        ...state,
        books: state.books.map((book) => {
          if (book.id !== action.bookId) return book;
          const nextTitle =
            action.patch.title !== undefined
              ? action.patch.title.trim() || book.title
              : book.title;
          const nextAuthor =
            action.patch.author !== undefined
              ? action.patch.author.trim() || 'Auteur inconnu'
              : book.author;
          const nextShelfIds =
            action.patch.shelfIds !== undefined
              ? Array.from(new Set(action.patch.shelfIds.filter((id) => validShelfIds.has(id))))
              : book.shelfIds;

          return {
            ...book,
            title: nextTitle,
            author: nextAuthor,
            status: action.patch.status ?? book.status,
            isFavorite: action.patch.isFavorite ?? book.isFavorite,
            shelfIds: nextShelfIds,
          };
        }),
      };
    }

    case 'TOGGLE_FAVORITE': {
      return {
        ...state,
        books: state.books.map((book) =>
          book.id === action.bookId ? { ...book, isFavorite: !book.isFavorite } : book
        ),
      };
    }

    case 'SET_BOOK_STATUS': {
      return {
        ...state,
        books: state.books.map((book) => {
          if (book.id !== action.bookId) return book;
          if (action.status === 'toRead') {
            return {
              ...book,
              status: 'toRead',
              currentPageIndex: 0,
              currentChapterIndex: 0,
              chapterProgressFraction: 0,
            };
          }
          if (action.status === 'finished') {
            return {
              ...book,
              status: 'finished',
              currentPageIndex: Math.max(0, book.pageCount - 1),
              currentChapterIndex: Math.max(0, book.pageCount - 1),
              chapterProgressFraction: 1,
            };
          }
          return { ...book, status: action.status };
        }),
      };
    }

    case 'DELETE_BOOK': {
      return {
        ...state,
        books: state.books.filter((b) => b.id !== action.bookId),
        bookmarks: state.bookmarks.filter((bm) => bm.bookId !== action.bookId),
        readingSessions: state.readingSessions.filter((s) => s.bookId !== action.bookId),
        activeBookId: state.activeBookId === action.bookId ? null : state.activeBookId,
      };
    }

    case 'UPDATE_BOOK_PROGRESS': {
      const nowIso = action.nowIso ?? new Date().toISOString();
      const targetBook = state.books.find((b) => b.id === action.bookId);
      if (!targetBook) return state;

      const updatedBooks = state.books.map((book) => {
        if (book.id !== action.bookId) return book;
        const maxIndex = Math.max(0, book.pageCount - 1);
        const nextPageIndex =
          action.progress.currentPageIndex !== undefined
            ? Math.min(Math.max(Math.floor(action.progress.currentPageIndex), 0), maxIndex)
            : book.currentPageIndex;
        const nextChapterIndex =
          action.progress.currentChapterIndex !== undefined
            ? Math.min(Math.max(Math.floor(action.progress.currentChapterIndex), 0), maxIndex)
            : book.currentChapterIndex;
        const nextChapterFraction =
          action.progress.chapterProgressFraction !== undefined &&
          Number.isFinite(action.progress.chapterProgressFraction)
            ? Math.min(Math.max(action.progress.chapterProgressFraction, 0), 1)
            : book.chapterProgressFraction;

        const candidate: Book = {
          ...book,
          currentPageIndex: book.format === 'pdf' ? nextPageIndex : nextChapterIndex,
          currentChapterIndex: nextChapterIndex,
          chapterProgressFraction: nextChapterFraction,
          lastOpenedAt: nowIso,
        };
        candidate.status = automaticStatus(candidate);
        return candidate;
      });

      const duration = action.progress.sessionDurationSeconds ?? 0;
      const nextSessions =
        Number.isFinite(duration) && duration >= 1
          ? [
              ...state.readingSessions,
              {
                id: generateId('sess'),
                bookId: action.bookId,
                startedAt: nowIso,
                durationSeconds: Math.round(duration),
              },
            ]
          : state.readingSessions;

      return {
        ...state,
        books: updatedBooks,
        readingSessions: nextSessions,
      };
    }

    case 'CREATE_SHELF': {
      const trimmed = action.name.trim();
      if (!trimmed) return state;
      const duplicate = state.shelves.some(
        (s) => s.name.toLocaleLowerCase('fr') === trimmed.toLocaleLowerCase('fr')
      );
      if (duplicate) return state;
      return {
        ...state,
        shelves: [...state.shelves, { id: action.id, name: trimmed }],
      };
    }

    case 'RENAME_SHELF': {
      const trimmed = action.name.trim();
      if (!trimmed) return state;
      return {
        ...state,
        shelves: state.shelves.map((shelf) =>
          shelf.id === action.shelfId ? { ...shelf, name: trimmed } : shelf
        ),
      };
    }

    case 'DELETE_SHELF': {
      return {
        ...state,
        shelves: state.shelves.filter((s) => s.id !== action.shelfId),
        books: state.books.map((book) => ({
          ...book,
          shelfIds: book.shelfIds.filter((id) => id !== action.shelfId),
        })),
      };
    }

    case 'TOGGLE_BOOKMARK': {
      const { input } = action;
      const book = state.books.find((b) => b.id === input.bookId);
      if (!book) return state;

      const existing = state.bookmarks.find((bm) => {
        if (bm.bookId !== input.bookId) return false;
        if (book.format === 'pdf') {
          const targetPage = input.pageIndex ?? book.currentPageIndex;
          return bm.pageIndex === targetPage;
        }
        const targetChapter = input.chapterIndex ?? book.currentChapterIndex;
        const targetFrac = input.progressFraction ?? computeProgressFraction(book);
        return (
          bm.chapterIndex === targetChapter &&
          Math.abs(bm.progressFraction - targetFrac) < 0.02
        );
      });

      if (existing) {
        return {
          ...state,
          bookmarks: state.bookmarks.filter((bm) => bm.id !== existing.id),
        };
      }

      const nowIso = action.nowIso ?? new Date().toISOString();
      const targetPage = book.format === 'pdf' ? (input.pageIndex ?? book.currentPageIndex) : undefined;
      const targetChapter =
        book.format === 'epub' ? (input.chapterIndex ?? book.currentChapterIndex) : undefined;
      const resolvedChapterTitle =
        input.chapterTitle ??
        (book.format === 'epub' && targetChapter !== undefined
          ? book.epubChapters?.[targetChapter]?.title
          : undefined);
      const progressFraction =
        input.progressFraction !== undefined
          ? Math.min(Math.max(input.progressFraction, 0), 1)
          : computeProgressFraction(book);

      const defaultExcerpt =
        book.format === 'pdf'
          ? `Page ${(targetPage ?? 0) + 1} sur ${book.pageCount}`
          : resolvedChapterTitle ?? `Chapitre ${(targetChapter ?? 0) + 1}`;

      const nextBookmark: Bookmark = {
        id: action.id,
        bookId: book.id,
        createdAt: nowIso,
        pageIndex: targetPage,
        chapterIndex: targetChapter,
        chapterTitle: resolvedChapterTitle,
        progressFraction,
        excerpt: input.excerpt?.trim() || defaultExcerpt,
      };

      return {
        ...state,
        bookmarks: [nextBookmark, ...state.bookmarks],
      };
    }

    case 'REMOVE_BOOKMARK': {
      return {
        ...state,
        bookmarks: state.bookmarks.filter((bm) => bm.id !== action.bookmarkId),
      };
    }

    case 'UPDATE_EPUB_SETTINGS': {
      const nextFontSize =
        action.patch.fontSizePoints !== undefined
          ? clampFontSize(action.patch.fontSizePoints)
          : state.epubSettings.fontSizePoints;
      return {
        ...state,
        epubSettings: {
          ...state.epubSettings,
          ...action.patch,
          fontSizePoints: nextFontSize,
        },
      };
    }

    case 'ADJUST_FONT_SIZE': {
      return {
        ...state,
        epubSettings: {
          ...state.epubSettings,
          fontSizePoints: clampFontSize(state.epubSettings.fontSizePoints + action.delta),
        },
      };
    }

    case 'UPDATE_PDF_SETTINGS': {
      return {
        ...state,
        pdfSettings: {
          ...state.pdfSettings,
          ...action.patch,
        },
      };
    }

    case 'SET_BRIGHTNESS': {
      return {
        ...state,
        brightness: clampBrightness(action.value),
      };
    }

    case 'SET_APPEARANCE_MODE': {
      return {
        ...state,
        appearanceMode: action.mode,
      };
    }

    case 'SET_REDUCED_GLASS': {
      return {
        ...state,
        reducedGlass: Boolean(action.enabled),
      };
    }

    case 'TOGGLE_INTERNET_ARCHIVE': {
      return {
        ...state,
        isInternetArchiveEnabled: !state.isInternetArchiveEnabled,
      };
    }

    case 'ADD_WEB_SOURCE': {
      const exists = state.webSources.some(
        (s) => s.baseUrl.toLowerCase() === action.source.baseUrl.toLowerCase()
      );
      if (exists) return state;
      return {
        ...state,
        webSources: [...state.webSources, action.source],
      };
    }

    case 'UPDATE_WEB_SOURCE': {
      return {
        ...state,
        webSources: state.webSources.map((source) =>
          source.id === action.sourceId ? { ...source, ...action.patch } : source
        ),
      };
    }

    case 'DELETE_WEB_SOURCE': {
      return {
        ...state,
        webSources: state.webSources.filter((s) => s.id !== action.sourceId),
      };
    }

    default:
      return state;
  }
}

/**
 * Pure helper to build a `Book` from a local `File` (.epub or .pdf) using the 100% local parsers.
 */
export async function parseLocalFileToBook(file: File): Promise<Book> {
  const lowerName = file.name.trim().toLowerCase();
  const isEpub = lowerName.endsWith('.epub');
  const isPdf = lowerName.endsWith('.pdf');

  if (!isEpub && !isPdf) {
    throw new Error(UNSUPPORTED_FORMAT_ERROR);
  }

  const buffer = await file.arrayBuffer();
  const nowIso = new Date().toISOString();

  if (isEpub) {
    const parsed = await parseLocalEpub(buffer, file.name);
    return {
      id: generateId('epub'),
      title: parsed.title,
      author: parsed.author,
      format: 'epub',
      status: 'toRead',
      isFavorite: false,
      shelfIds: [],
      addedAt: nowIso,
      lastOpenedAt: null,
      pageCount: parsed.pageCount,
      currentPageIndex: 0,
      currentChapterIndex: 0,
      chapterProgressFraction: 0,
      coverDataUrl: parsed.coverDataUrl,
      sha256: parsed.sha256,
      isDemo: false,
      epubChapters: parsed.chapters,
      outline: parsed.outline,
    };
  }

  const parsed = await parseLocalPdf(buffer, file.name);
  return {
    id: generateId('pdf'),
    title: parsed.title,
    author: parsed.author,
    format: 'pdf',
    status: 'toRead',
    isFavorite: false,
    shelfIds: [],
    addedAt: nowIso,
    lastOpenedAt: null,
    pageCount: parsed.pageCount,
    currentPageIndex: 0,
    currentChapterIndex: 0,
    chapterProgressFraction: 0,
    coverDataUrl: parsed.coverDataUrl,
    sha256: parsed.sha256,
    isDemo: false,
    outline: parsed.outline,
    pdfData: buffer,
    pdfPageTexts: parsed.pageTexts,
  };
}

export function buildSimulatedCatalogBook(entryId: string): Book | null {
  const entry = OFFLINE_IA_CATALOG.find((item) => item.id === entryId);
  if (!entry) return null;

  const nowIso = new Date().toISOString();
  return {
    id: generateId('ia-book'),
    title: entry.title,
    author: entry.author,
    format: entry.format,
    status: 'toRead',
    isFavorite: false,
    shelfIds: [],
    addedAt: nowIso,
    lastOpenedAt: null,
    pageCount: entry.pageCount,
    currentPageIndex: 0,
    currentChapterIndex: 0,
    chapterProgressFraction: 0,
    coverDataUrl: entry.coverDataUrl,
    sha256: `offline-catalog-sha256-${entry.id}`,
    isDemo: false,
    epubChapters: entry.epubChapters,
    pdfDemoPages: entry.pdfDemoPages,
    pdfPageTexts: entry.pdfDemoPages?.map(
      (p) => `${p.heading ?? ''} ${p.paragraphs.join(' ')}`.trim()
    ),
    outline: entry.outline,
  };
}

export interface LiseuseStoreContextValue {
  state: LiseuseState;
  activeBook: Book | null;
  toggleEmptyMode: () => void;
  resetDemo: () => void;
  clearError: () => void;
  importLocalFile: (file: File) => Promise<{ ok: boolean; error?: string; isDuplicate?: boolean }>;
  openExistingDuplicate: () => void;
  importDuplicateCopy: () => void;
  cancelPendingDuplicate: () => void;
  openBook: (bookId: string) => void;
  closeBook: () => void;
  updateBook: (bookId: string, patch: BookUpdatePatch) => void;
  toggleFavorite: (bookId: string) => void;
  setBookStatus: (bookId: string, status: ReadingStatus) => void;
  deleteBook: (bookId: string) => void;
  updateBookProgress: (bookId: string, progress: BookProgressUpdate) => void;
  createShelf: (name: string) => string | null;
  renameShelf: (shelfId: string, name: string) => void;
  deleteShelf: (shelfId: string) => void;
  toggleBookmark: (input: ToggleBookmarkInput) => void;
  removeBookmark: (bookmarkId: string) => void;
  bookmarksForBook: (bookId: string) => Bookmark[];
  updateEpubSettings: (patch: Partial<EPUBTypographySettings>) => void;
  increaseFontSize: () => void;
  decreaseFontSize: () => void;
  updatePdfSettings: (patch: Partial<PDFDisplaySettings>) => void;
  setBrightness: (value: number) => void;
  setAppearanceMode: (mode: AppearanceMode) => void;
  toggleAppearanceMode: () => void;
  setReducedGlass: (enabled: boolean) => void;
  toggleInternetArchive: () => void;
  addWebSource: (input: WebSourceInput) => void;
  updateWebSource: (sourceId: string, patch: Partial<Omit<WebSource, 'id'>>) => void;
  deleteWebSource: (sourceId: string) => void;
  addRecommendedSource: (presetId: string) => void;
  importSimulatedBook: (entryId: string) => { ok: boolean; isDuplicate?: boolean };
}

const LiseuseStoreContext = createContext<LiseuseStoreContextValue | null>(null);

export interface LiseuseStoreProviderProps {
  children: React.ReactNode;
  initialState?: LiseuseState;
  disablePersistence?: boolean;
}

export function LiseuseStoreProvider({
  children,
  initialState,
  disablePersistence = false,
}: LiseuseStoreProviderProps): React.ReactElement {
  const [state, dispatch] = useReducer(
    liseuseReducer,
    initialState,
    (provided) => {
      if (provided) return provided;
      if (!disablePersistence) {
        const restored = loadStateFromSession();
        if (restored) return restored;
        const persistedReducedGlass = loadReducedGlassPreference();
        return {
          ...createInitialLiseuseState(),
          reducedGlass: persistedReducedGlass,
        };
      }
      return createInitialLiseuseState();
    }
  );

  useEffect(() => {
    if (!disablePersistence) {
      saveStateToSession(state);
    }
  }, [state, disablePersistence]);

  const toggleEmptyMode = useCallback(() => {
    dispatch({ type: 'TOGGLE_EMPTY_MODE' });
  }, []);

  const resetDemo = useCallback(() => {
    clearSessionPersistence();
    dispatch({ type: 'RESET_DEMO' });
  }, []);

  const clearError = useCallback(() => {
    dispatch({ type: 'SET_ERROR', message: null });
  }, []);

  const importLocalFile = useCallback(
    async (file: File): Promise<{ ok: boolean; error?: string; isDuplicate?: boolean }> => {
      dispatch({ type: 'SET_IMPORTING', isImporting: true });
      dispatch({ type: 'SET_ERROR', message: null });
      try {
        const incomingBook = await parseLocalFileToBook(file);
        const isDuplicate = state.books.some((b) => b.sha256 === incomingBook.sha256);
        dispatch({
          type: 'IMPORT_BOOK_RESOLVED',
          incomingBook,
          fileName: file.name,
        });
        return { ok: true, isDuplicate };
      } catch (err) {
        const message =
          err instanceof Error && err.message
            ? err.message
            : 'Impossible d’importer ce fichier.';
        dispatch({ type: 'SET_IMPORTING', isImporting: false });
        dispatch({ type: 'SET_ERROR', message });
        return { ok: false, error: message };
      }
    },
    [state.books]
  );

  const openExistingDuplicate = useCallback(() => {
    dispatch({ type: 'OPEN_EXISTING_DUPLICATE' });
  }, []);

  const importDuplicateCopy = useCallback(() => {
    dispatch({ type: 'IMPORT_DUPLICATE_COPY' });
  }, []);

  const cancelPendingDuplicate = useCallback(() => {
    dispatch({ type: 'CANCEL_PENDING_DUPLICATE' });
  }, []);

  const openBook = useCallback((bookId: string) => {
    dispatch({ type: 'OPEN_BOOK', bookId });
  }, []);

  const closeBook = useCallback(() => {
    dispatch({ type: 'CLOSE_BOOK' });
  }, []);

  const updateBook = useCallback((bookId: string, patch: BookUpdatePatch) => {
    dispatch({ type: 'UPDATE_BOOK', bookId, patch });
  }, []);

  const toggleFavorite = useCallback((bookId: string) => {
    dispatch({ type: 'TOGGLE_FAVORITE', bookId });
  }, []);

  const setBookStatus = useCallback((bookId: string, status: ReadingStatus) => {
    dispatch({ type: 'SET_BOOK_STATUS', bookId, status });
  }, []);

  const deleteBook = useCallback((bookId: string) => {
    dispatch({ type: 'DELETE_BOOK', bookId });
  }, []);

  const updateBookProgress = useCallback((bookId: string, progress: BookProgressUpdate) => {
    dispatch({ type: 'UPDATE_BOOK_PROGRESS', bookId, progress });
  }, []);

  const createShelf = useCallback((name: string): string | null => {
    const trimmed = name.trim();
    if (!trimmed) return null;
    const id = generateId('shelf');
    dispatch({ type: 'CREATE_SHELF', id, name: trimmed });
    return id;
  }, []);

  const renameShelf = useCallback((shelfId: string, name: string) => {
    dispatch({ type: 'RENAME_SHELF', shelfId, name });
  }, []);

  const deleteShelf = useCallback((shelfId: string) => {
    dispatch({ type: 'DELETE_SHELF', shelfId });
  }, []);

  const toggleBookmark = useCallback((input: ToggleBookmarkInput) => {
    dispatch({ type: 'TOGGLE_BOOKMARK', input, id: generateId('bm') });
  }, []);

  const removeBookmark = useCallback((bookmarkId: string) => {
    dispatch({ type: 'REMOVE_BOOKMARK', bookmarkId });
  }, []);

  const bookmarksForBook = useCallback(
    (bookId: string) => state.bookmarks.filter((bm) => bm.bookId === bookId),
    [state.bookmarks]
  );

  const updateEpubSettings = useCallback((patch: Partial<EPUBTypographySettings>) => {
    dispatch({ type: 'UPDATE_EPUB_SETTINGS', patch });
  }, []);

  const increaseFontSize = useCallback(() => {
    dispatch({ type: 'ADJUST_FONT_SIZE', delta: EPUB_TYPOGRAPHY_LIMITS.buttonDeltaPoints });
  }, []);

  const decreaseFontSize = useCallback(() => {
    dispatch({ type: 'ADJUST_FONT_SIZE', delta: -EPUB_TYPOGRAPHY_LIMITS.buttonDeltaPoints });
  }, []);

  const updatePdfSettings = useCallback((patch: Partial<PDFDisplaySettings>) => {
    dispatch({ type: 'UPDATE_PDF_SETTINGS', patch });
  }, []);

  const setBrightness = useCallback((value: number) => {
    dispatch({ type: 'SET_BRIGHTNESS', value });
  }, []);

  const setAppearanceMode = useCallback((mode: AppearanceMode) => {
    dispatch({ type: 'SET_APPEARANCE_MODE', mode });
  }, []);

  const toggleAppearanceMode = useCallback(() => {
    dispatch({
      type: 'SET_APPEARANCE_MODE',
      mode: state.appearanceMode === 'dark' ? 'light' : 'dark',
    });
  }, [state.appearanceMode]);

  const setReducedGlass = useCallback((enabled: boolean) => {
    dispatch({ type: 'SET_REDUCED_GLASS', enabled });
  }, []);

  const toggleInternetArchive = useCallback(() => {
    dispatch({ type: 'TOGGLE_INTERNET_ARCHIVE' });
  }, []);

  const addWebSource = useCallback((input: WebSourceInput) => {
    const trimmedName = input.name.trim();
    const trimmedUrl = input.baseUrl.trim();
    if (!trimmedName || !trimmedUrl) return;
    dispatch({
      type: 'ADD_WEB_SOURCE',
      source: {
        id: generateId('source'),
        name: trimmedName,
        baseUrl: trimmedUrl,
        allowedHosts: input.allowedHosts.map((h) => h.trim().toLowerCase()).filter(Boolean),
        isEnabled: input.isEnabled ?? true,
      },
    });
  }, []);

  const updateWebSource = useCallback(
    (sourceId: string, patch: Partial<Omit<WebSource, 'id'>>) => {
      dispatch({ type: 'UPDATE_WEB_SOURCE', sourceId, patch });
    },
    []
  );

  const deleteWebSource = useCallback((sourceId: string) => {
    dispatch({ type: 'DELETE_WEB_SOURCE', sourceId });
  }, []);

  const addRecommendedSource = useCallback((presetId: string) => {
    const preset = RECOMMENDED_FRENCH_SOURCES.find((p) => p.id === presetId);
    if (!preset) return;
    dispatch({
      type: 'ADD_WEB_SOURCE',
      source: {
        id: `source-${preset.id}`,
        name: preset.name,
        baseUrl: preset.baseUrl,
        allowedHosts: [...preset.allowedHosts],
        isEnabled: true,
      },
    });
  }, []);

  const importSimulatedBook = useCallback(
    (entryId: string): { ok: boolean; isDuplicate?: boolean } => {
      const book = buildSimulatedCatalogBook(entryId);
      if (!book) return { ok: false };
      const isDuplicate = state.books.some((b) => b.sha256 === book.sha256);
      dispatch({
        type: 'IMPORT_BOOK_RESOLVED',
        incomingBook: book,
        fileName: `${book.title}.${book.format}`,
      });
      return { ok: true, isDuplicate };
    },
    [state.books]
  );

  const activeBook = useMemo(
    () => state.books.find((b) => b.id === state.activeBookId) ?? null,
    [state.books, state.activeBookId]
  );

  const value = useMemo<LiseuseStoreContextValue>(
    () => ({
      state,
      activeBook,
      toggleEmptyMode,
      resetDemo,
      clearError,
      importLocalFile,
      openExistingDuplicate,
      importDuplicateCopy,
      cancelPendingDuplicate,
      openBook,
      closeBook,
      updateBook,
      toggleFavorite,
      setBookStatus,
      deleteBook,
      updateBookProgress,
      createShelf,
      renameShelf,
      deleteShelf,
      toggleBookmark,
      removeBookmark,
      bookmarksForBook,
      updateEpubSettings,
      increaseFontSize,
      decreaseFontSize,
      updatePdfSettings,
      setBrightness,
      setAppearanceMode,
      toggleAppearanceMode,
      setReducedGlass,
      toggleInternetArchive,
      addWebSource,
      updateWebSource,
      deleteWebSource,
      addRecommendedSource,
      importSimulatedBook,
    }),
    [
      state,
      activeBook,
      toggleEmptyMode,
      resetDemo,
      clearError,
      importLocalFile,
      openExistingDuplicate,
      importDuplicateCopy,
      cancelPendingDuplicate,
      openBook,
      closeBook,
      updateBook,
      toggleFavorite,
      setBookStatus,
      deleteBook,
      updateBookProgress,
      createShelf,
      renameShelf,
      deleteShelf,
      toggleBookmark,
      removeBookmark,
      bookmarksForBook,
      updateEpubSettings,
      increaseFontSize,
      decreaseFontSize,
      updatePdfSettings,
      setBrightness,
      setAppearanceMode,
      toggleAppearanceMode,
      setReducedGlass,
      toggleInternetArchive,
      addWebSource,
      updateWebSource,
      deleteWebSource,
      addRecommendedSource,
      importSimulatedBook,
    ]
  );

  return React.createElement(LiseuseStoreContext.Provider, { value }, children);
}

export function useLiseuseStore(): LiseuseStoreContextValue {
  const ctx = useContext(LiseuseStoreContext);
  if (!ctx) {
    throw new Error('useLiseuseStore doit être utilisé dans un LiseuseStoreProvider.');
  }
  return ctx;
}

export function useAppearanceTheme(): LiquidGlassThemeTokens {
  const { state } = useLiseuseStore();
  return LIQUID_GLASS_THEMES[state.appearanceMode];
}

export function useEffectiveReducedGlass(): boolean {
  const { state } = useLiseuseStore();
  const [osReducedTransparency, setOsReducedTransparency] = React.useState(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
      return false;
    }
    return window.matchMedia('(prefers-reduced-transparency: reduce)').matches;
  });

  useEffect(() => {
    if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') {
      return;
    }
    const mq = window.matchMedia('(prefers-reduced-transparency: reduce)');
    const onChange = (event: MediaQueryListEvent) => {
      setOsReducedTransparency(event.matches);
    };
    setOsReducedTransparency(mq.matches);
    if (typeof mq.addEventListener === 'function') {
      mq.addEventListener('change', onChange);
      return () => mq.removeEventListener('change', onChange);
    }
    return undefined;
  }, []);

  return state.reducedGlass || osReducedTransparency;
}
