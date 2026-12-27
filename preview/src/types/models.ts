export type BookFormat = 'epub' | 'pdf';

export type ReadingStatus = 'toRead' | 'reading' | 'finished';

export const READING_STATUS_LABELS: Readonly<Record<ReadingStatus, string>> = {
  toRead: 'À lire',
  reading: 'En cours',
  finished: 'Terminé',
};

export type LibraryStatusFilter = 'all' | 'reading' | 'toRead' | 'finished' | 'favorites';

export const LIBRARY_STATUS_FILTER_LABELS: Readonly<Record<LibraryStatusFilter, string>> = {
  all: 'Tous',
  reading: 'En cours',
  toRead: 'À lire',
  finished: 'Terminé',
  favorites: 'Favoris',
};

export const LIBRARY_STATUS_FILTER_ORDER: readonly LibraryStatusFilter[] = [
  'all',
  'reading',
  'toRead',
  'finished',
  'favorites',
];

export type LibraryDisplayMode = 'grid' | 'list';

export type ReadingThemeId = 'papier' | 'sepia' | 'nuit';

export type EPUBFontFamily = 'serif' | 'sansSerif' | 'readable';

export type EPUBLineSpacing = 'compact' | 'normal' | 'airy';

export type PDFTransitionStyle = 'slide' | 'curl';

export const PDF_TRANSITION_STYLE_LABELS: Readonly<Record<PDFTransitionStyle, string>> = {
  slide: 'Glissement',
  curl: 'Page tournée',
};

export interface ReaderOutlineItem {
  id: string;
  title: string;
  level: number;
  chapterIndex?: number;
  pageIndex?: number;
  href?: string;
}

export interface EPUBChapter {
  id: string;
  title: string;
  href: string;
  htmlContent: string;
  plainText: string;
}

export interface PDFDemoPage {
  pageIndex: number;
  heading?: string;
  paragraphs: string[];
  footer?: string;
}

export interface Book {
  id: string;
  title: string;
  author: string;
  format: BookFormat;
  status: ReadingStatus;
  isFavorite: boolean;
  shelfIds: string[];
  addedAt: string;
  lastOpenedAt: string | null;
  pageCount: number;
  currentPageIndex: number;
  currentChapterIndex: number;
  chapterProgressFraction: number;
  coverDataUrl?: string;
  sha256: string;
  isDemo: boolean;
  epubChapters?: EPUBChapter[];
  outline: ReaderOutlineItem[];
  pdfDemoPages?: PDFDemoPage[];
  pdfData?: ArrayBuffer;
  pdfPageTexts?: string[];
}

export interface Shelf {
  id: string;
  name: string;
}

export interface Bookmark {
  id: string;
  bookId: string;
  createdAt: string;
  pageIndex?: number;
  chapterIndex?: number;
  chapterTitle?: string;
  progressFraction: number;
  excerpt: string;
}

export interface ReadingSession {
  id: string;
  bookId: string;
  startedAt: string;
  durationSeconds: number;
}

export interface WebSource {
  id: string;
  name: string;
  baseUrl: string;
  allowedHosts: string[];
  isEnabled: boolean;
}

export interface RecommendedSourcePreset {
  id: string;
  name: string;
  shortDescription: string;
  baseUrl: string;
  allowedHosts: string[];
}

export interface OfflineCatalogEntry {
  id: string;
  title: string;
  author: string;
  year: number;
  format: BookFormat;
  language: string;
  description: string;
  pageCount: number;
  coverDataUrl?: string;
  epubChapters?: EPUBChapter[];
  pdfDemoPages?: PDFDemoPage[];
  outline: ReaderOutlineItem[];
}

export interface EPUBTypographySettings {
  theme: ReadingThemeId;
  fontFamily: EPUBFontFamily;
  fontSizePoints: number;
  lineSpacing: EPUBLineSpacing;
}

export interface PDFDisplaySettings {
  theme: ReadingThemeId;
  autoCropMargins: boolean;
  transitionStyle: PDFTransitionStyle;
}

export interface LiseusePersistedState {
  books: Array<Omit<Book, 'pdfData'>>;
  shelves: Shelf[];
  bookmarks: Bookmark[];
  readingSessions: ReadingSession[];
  webSources: WebSource[];
  isInternetArchiveEnabled: boolean;
  epubSettings: EPUBTypographySettings;
  pdfSettings: PDFDisplaySettings;
  brightness: number;
  appearanceMode: 'light' | 'dark';
  reducedGlass: boolean;
  isEmptyMode: boolean;
}

export interface PendingDuplicateImport {
  existingBook: Book;
  incomingBook: Book;
  fileName: string;
}

export interface BookReadingStatistic {
  bookId: string;
  title: string;
  author: string;
  format: BookFormat;
  totalDurationSeconds: number;
  sessionCount: number;
  lastReadAt: string;
}

export interface ReadingStatisticsSummary {
  todayDurationSeconds: number;
  thisWeekDurationSeconds: number;
  totalDurationSeconds: number;
  currentStreakDays: number;
  longestStreakDays: number;
  totalSessionCount: number;
  perBookStats: BookReadingStatistic[];
}

export type BookProgressInput = Pick<
  Book,
  | 'format'
  | 'status'
  | 'pageCount'
  | 'currentPageIndex'
  | 'currentChapterIndex'
  | 'chapterProgressFraction'
>;

/**
 * Mirrors `LibraryStatusTransition.automaticStatus(for:)` in `LibraryFilter.swift`.
 */
export function automaticStatus(book: BookProgressInput): ReadingStatus {
  if (book.format === 'pdf') {
    if (book.pageCount <= 0) {
      return book.status;
    }
    if (book.pageCount === 1) {
      return book.currentPageIndex > 0 ? 'finished' : 'toRead';
    }
    if (book.currentPageIndex >= book.pageCount - 1) {
      return 'finished';
    }
    if (book.currentPageIndex > 0) {
      return 'reading';
    }
    return 'toRead';
  }

  const clampedChapterProgress = Number.isFinite(book.chapterProgressFraction)
    ? Math.min(Math.max(book.chapterProgressFraction, 0), 1)
    : 0;

  let progress: number;
  if (book.pageCount <= 0) {
    progress = clampedChapterProgress;
  } else {
    const clampedChapter = Math.min(Math.max(book.currentChapterIndex, 0), book.pageCount - 1);
    progress = Math.min(1, Math.max(0, (clampedChapter + clampedChapterProgress) / book.pageCount));
  }

  if (progress >= 0.999) {
    return 'finished';
  }
  if (book.currentChapterIndex > 0 || clampedChapterProgress > 0.001) {
    return 'reading';
  }
  return 'toRead';
}

/**
 * Mirrors `Book.progressFraction` in `LibraryModels.swift`.
 */
export function computeProgressFraction(book: BookProgressInput): number {
  if (book.format === 'pdf') {
    if (book.pageCount <= 0) {
      return 0;
    }
    if (book.status === 'finished') {
      return 1;
    }
    if (book.pageCount === 1) {
      return book.currentPageIndex > 0 ? 1 : 0;
    }
    const clamped = Math.min(Math.max(book.currentPageIndex, 0), book.pageCount - 1);
    return clamped / (book.pageCount - 1);
  }

  if (book.status === 'finished') {
    return 1;
  }
  const clampedChapterProgress = Number.isFinite(book.chapterProgressFraction)
    ? Math.min(Math.max(book.chapterProgressFraction, 0), 1)
    : 0;
  if (book.pageCount <= 0) {
    return clampedChapterProgress;
  }
  const clampedChapter = Math.min(Math.max(book.currentChapterIndex, 0), book.pageCount - 1);
  return Math.min(1, Math.max(0, (clampedChapter + clampedChapterProgress) / book.pageCount));
}

export function computeProgressPercentage(book: BookProgressInput): number {
  const fraction = computeProgressFraction(book);
  return Math.min(Math.max(Math.round(fraction * 100), 0), 100);
}

export function matchesStatusFilter(book: Book, filter: LibraryStatusFilter): boolean {
  switch (filter) {
    case 'all':
      return true;
    case 'reading':
      return book.status === 'reading';
    case 'toRead':
      return book.status === 'toRead';
    case 'finished':
      return book.status === 'finished';
    case 'favorites':
      return book.isFavorite;
  }
}

export function filterLibraryBooks(
  books: readonly Book[],
  options: {
    statusFilter?: LibraryStatusFilter;
    shelfId?: string | null;
    searchQuery?: string;
  } = {}
): Book[] {
  const statusFilter = options.statusFilter ?? 'all';
  const shelfId = options.shelfId ?? null;
  const normalizedQuery = (options.searchQuery ?? '').trim().toLocaleLowerCase('fr');

  return books.filter((book) => {
    if (!matchesStatusFilter(book, statusFilter)) {
      return false;
    }
    if (shelfId && !book.shelfIds.includes(shelfId)) {
      return false;
    }
    if (normalizedQuery.length > 0) {
      const haystack = `${book.title} ${book.author}`.toLocaleLowerCase('fr');
      if (!haystack.includes(normalizedQuery)) {
        return false;
      }
    }
    return true;
  });
}

function localDayKey(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function startOfLocalDay(date: Date): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate());
}

function addLocalDays(date: Date, days: number): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days);
}

/**
 * Mirrors `ReadingStatisticsCalculator.summarize` in `ReadingStatisticsCalculator.swift`.
 * Uses a rolling 7-day window for `thisWeekDurationSeconds` so multi-day streaks remain consistent.
 */
export function computeReadingStatistics(
  sessions: readonly ReadingSession[],
  books: readonly Book[],
  referenceDate: Date = new Date()
): ReadingStatisticsSummary {
  const validSessions = sessions.filter(
    (s) => Number.isFinite(s.durationSeconds) && s.durationSeconds >= 1
  );

  if (validSessions.length === 0) {
    return {
      todayDurationSeconds: 0,
      thisWeekDurationSeconds: 0,
      totalDurationSeconds: 0,
      currentStreakDays: 0,
      longestStreakDays: 0,
      totalSessionCount: 0,
      perBookStats: [],
    };
  }

  const todayStart = startOfLocalDay(referenceDate);
  const todayKey = localDayKey(todayStart);
  const weekWindowStart = addLocalDays(todayStart, -6).getTime();
  const tomorrowStart = addLocalDays(todayStart, 1).getTime();

  const booksById = new Map<string, Book>();
  for (const book of books) {
    booksById.set(book.id, book);
  }

  let todayDurationSeconds = 0;
  let thisWeekDurationSeconds = 0;
  let totalDurationSeconds = 0;
  const activeDayDates = new Map<string, Date>();
  const bookAccumulators = new Map<
    string,
    { totalDurationSeconds: number; sessionCount: number; lastReadAt: string }
  >();

  for (const session of validSessions) {
    const startedDate = new Date(session.startedAt);
    if (Number.isNaN(startedDate.getTime())) {
      continue;
    }

    const duration = session.durationSeconds;
    totalDurationSeconds += duration;

    const sessionDay = startOfLocalDay(startedDate);
    const dayKey = localDayKey(sessionDay);
    activeDayDates.set(dayKey, sessionDay);

    if (dayKey === todayKey) {
      todayDurationSeconds += duration;
    }
    if (startedDate.getTime() >= weekWindowStart && startedDate.getTime() < tomorrowStart) {
      thisWeekDurationSeconds += duration;
    }

    if (booksById.has(session.bookId)) {
      const existing = bookAccumulators.get(session.bookId);
      if (existing) {
        existing.totalDurationSeconds += duration;
        existing.sessionCount += 1;
        if (session.startedAt > existing.lastReadAt) {
          existing.lastReadAt = session.startedAt;
        }
      } else {
        bookAccumulators.set(session.bookId, {
          totalDurationSeconds: duration,
          sessionCount: 1,
          lastReadAt: session.startedAt,
        });
      }
    }
  }

  // Current streak (anchored on today or yesterday)
  const yesterdayKey = localDayKey(addLocalDays(todayStart, -1));
  let currentStreakDays = 0;
  let cursorDate: Date | null = activeDayDates.has(todayKey)
    ? todayStart
    : activeDayDates.has(yesterdayKey)
      ? addLocalDays(todayStart, -1)
      : null;

  while (cursorDate && activeDayDates.has(localDayKey(cursorDate))) {
    currentStreakDays += 1;
    cursorDate = addLocalDays(cursorDate, -1);
  }

  // Longest streak
  const sortedDays = Array.from(activeDayDates.values()).sort(
    (a, b) => a.getTime() - b.getTime()
  );
  let longestStreakDays = sortedDays.length > 0 ? 1 : 0;
  let currentRun = 1;
  for (let i = 1; i < sortedDays.length; i += 1) {
    const expectedNext = localDayKey(addLocalDays(sortedDays[i - 1], 1));
    if (localDayKey(sortedDays[i]) === expectedNext) {
      currentRun += 1;
      if (currentRun > longestStreakDays) {
        longestStreakDays = currentRun;
      }
    } else {
      currentRun = 1;
    }
  }

  const perBookStats: BookReadingStatistic[] = [];
  for (const [bookId, acc] of bookAccumulators.entries()) {
    const book = booksById.get(bookId);
    if (!book) continue;
    perBookStats.push({
      bookId: book.id,
      title: book.title,
      author: book.author,
      format: book.format,
      totalDurationSeconds: acc.totalDurationSeconds,
      sessionCount: acc.sessionCount,
      lastReadAt: acc.lastReadAt,
    });
  }

  perBookStats.sort((a, b) => {
    if (a.totalDurationSeconds !== b.totalDurationSeconds) {
      return b.totalDurationSeconds - a.totalDurationSeconds;
    }
    if (a.lastReadAt !== b.lastReadAt) {
      return b.lastReadAt.localeCompare(a.lastReadAt);
    }
    return a.title.localeCompare(b.title, 'fr');
  });

  return {
    todayDurationSeconds,
    thisWeekDurationSeconds,
    totalDurationSeconds,
    currentStreakDays,
    longestStreakDays,
    totalSessionCount: validSessions.length,
    perBookStats,
  };
}

/**
 * Mirrors `ReadingDurationFormatter.format` in `ReadingStatisticsCalculator.swift`.
 */
export function formatReadingDuration(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '0 min';
  }
  if (seconds < 60) {
    return '< 1 min';
  }
  const totalMinutes = Math.max(1, Math.round(seconds / 60));
  if (totalMinutes < 60) {
    return `${totalMinutes} min`;
  }
  const hours = Math.floor(totalMinutes / 60);
  const remainingMinutes = totalMinutes % 60;
  if (remainingMinutes === 0) {
    return `${hours} h`;
  }
  return `${hours} h ${String(remainingMinutes).padStart(2, '0')}`;
}

export function formatStreakDays(days: number): string {
  const safeDays = Math.max(0, Math.floor(days));
  if (safeDays === 0) return '0 jour';
  if (safeDays === 1) return '1 jour';
  return `${safeDays} jours`;
}
