import type { Book, ReadingSession } from './types';

export type ReaderFooterDisplayMode =
  | 'chapterTimeRemaining'
  | 'bookTimeRemaining'
  | 'progress'
  | 'hidden';

export interface ReadingETAEstimate {
  chapterRemainingSeconds: number | null;
  bookRemainingSeconds: number | null;
  effectiveWordsPerMinute: number | null;
  effectiveSecondsPerPage: number | null;
}

const DEFAULT_EPUB_WPM = 220.0;
const MIN_EPUB_WPM = 90.0;
const MAX_EPUB_WPM = 600.0;
const DEFAULT_PDF_SPP = 90.0;
const MIN_PDF_SPP = 15.0;
const MAX_PDF_SPP = 420.0;
const MIN_VALID_SESSION_DURATION = 30.0;
const MIN_OBSERVED_DURATION = 120.0;
const FULL_CONFIDENCE_DURATION = 900.0;
const MIN_OBSERVED_EPUB_WORDS = 150.0;
const MIN_OBSERVED_PDF_PAGES = 2;

export function nextReaderFooterMode(current: ReaderFooterDisplayMode): ReaderFooterDisplayMode {
  switch (current) {
    case 'chapterTimeRemaining':
      return 'bookTimeRemaining';
    case 'bookTimeRemaining':
      return 'progress';
    case 'progress':
      return 'hidden';
    case 'hidden':
      return 'chapterTimeRemaining';
  }
}

export function formatRemainingDuration(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) {
    return '< 1 min';
  }
  if (seconds < 60) {
    return '< 1 min';
  }
  const totalMinutes = Math.round(seconds / 60);
  if (totalMinutes < 60) {
    return `~${Math.max(1, totalMinutes)} min`;
  }
  const hours = Math.floor(totalMinutes / 60);
  const remMinutes = totalMinutes % 60;
  if (remMinutes === 0) {
    return `~${hours} h`;
  }
  return `~${hours} h ${String(remMinutes).padStart(2, '0')}`;
}

export function wordCountInPlainText(text: string): number {
  const trimmed = text.trim();
  if (!trimmed) {
    return 0;
  }
  return trimmed.split(/\s+/).length;
}

function clampProgress(value: number): number {
  if (!Number.isFinite(value)) {
    return 0;
  }
  return Math.min(Math.max(value, 0), 1);
}

function totalValidDurationForBook(sessions: readonly ReadingSession[], bookId: string): number {
  const target = bookId.toLowerCase();
  let sum = 0;
  for (const s of sessions) {
    if (
      s.bookID.toLowerCase() === target &&
      Number.isFinite(s.activeDurationSeconds) &&
      s.activeDurationSeconds >= MIN_VALID_SESSION_DURATION
    ) {
      sum += s.activeDurationSeconds;
    }
  }
  return sum;
}

export function estimateEPUBReadingETA(params: {
  chapterWordCounts: readonly number[];
  currentChapterIndex: number;
  chapterProgressFraction: number;
  recentSessions: readonly ReadingSession[];
  book: Book;
}): ReadingETAEstimate {
  const { chapterWordCounts, currentChapterIndex, chapterProgressFraction, recentSessions, book } =
    params;
  const chapterCount = chapterWordCounts.length;
  const totalBookWords = chapterWordCounts.reduce((acc, c) => acc + Math.max(0, c), 0);

  if (chapterCount === 0 || totalBookWords === 0) {
    return {
      chapterRemainingSeconds: null,
      bookRemainingSeconds: null,
      effectiveWordsPerMinute: DEFAULT_EPUB_WPM,
      effectiveSecondsPerPage: null,
    };
  }

  const clampedChapter = Math.min(Math.max(currentChapterIndex, 0), chapterCount - 1);
  const clampedFraction = clampProgress(chapterProgressFraction);

  let wordsReadBefore = 0;
  for (let i = 0; i < clampedChapter; i += 1) {
    wordsReadBefore += Math.max(0, chapterWordCounts[i]);
  }
  const currentChapterWords = Math.max(0, chapterWordCounts[clampedChapter]);
  let remainingSubsequent = 0;
  for (let i = clampedChapter + 1; i < chapterCount; i += 1) {
    remainingSubsequent += Math.max(0, chapterWordCounts[i]);
  }

  const totalWordsRead = wordsReadBefore + currentChapterWords * clampedFraction;
  const validDurationSeconds = totalValidDurationForBook(recentSessions, book.id);

  let effectiveWPM = DEFAULT_EPUB_WPM;
  if (validDurationSeconds >= MIN_OBSERVED_DURATION && totalWordsRead >= MIN_OBSERVED_EPUB_WORDS) {
    const observedWPM = totalWordsRead / (validDurationSeconds / 60);
    if (Number.isFinite(observedWPM) && observedWPM >= MIN_EPUB_WPM && observedWPM <= MAX_EPUB_WPM) {
      const weight = Math.min(1, validDurationSeconds / FULL_CONFIDENCE_DURATION);
      effectiveWPM = DEFAULT_EPUB_WPM * (1 - weight) + observedWPM * weight;
    }
  }

  const remainingChapterWords = Math.max(0, currentChapterWords * (1 - clampedFraction));
  const remainingBookWords = remainingChapterWords + remainingSubsequent;

  return {
    chapterRemainingSeconds: (remainingChapterWords / effectiveWPM) * 60,
    bookRemainingSeconds: (remainingBookWords / effectiveWPM) * 60,
    effectiveWordsPerMinute: effectiveWPM,
    effectiveSecondsPerPage: null,
  };
}

export function estimatePDFReadingETA(params: {
  currentPageIndex: number;
  pageCount: number;
  sortedChapterPageIndices?: readonly number[];
  recentSessions: readonly ReadingSession[];
  book: Book;
}): ReadingETAEstimate {
  const { currentPageIndex, pageCount, sortedChapterPageIndices = [], recentSessions, book } =
    params;

  if (pageCount <= 0) {
    return {
      chapterRemainingSeconds: null,
      bookRemainingSeconds: null,
      effectiveWordsPerMinute: null,
      effectiveSecondsPerPage: DEFAULT_PDF_SPP,
    };
  }

  const clampedPage = Math.min(Math.max(currentPageIndex, 0), pageCount - 1);
  const validDurationSeconds = totalValidDurationForBook(recentSessions, book.id);

  let effectiveSPP = DEFAULT_PDF_SPP;
  if (validDurationSeconds >= MIN_OBSERVED_DURATION && clampedPage >= MIN_OBSERVED_PDF_PAGES) {
    const observedSPP = validDurationSeconds / clampedPage;
    if (Number.isFinite(observedSPP) && observedSPP >= MIN_PDF_SPP && observedSPP <= MAX_PDF_SPP) {
      const weight = Math.min(1, validDurationSeconds / FULL_CONFIDENCE_DURATION);
      effectiveSPP = DEFAULT_PDF_SPP * (1 - weight) + observedSPP * weight;
    }
  }

  const bookRemainingPages = Math.max(0, pageCount - 1 - clampedPage);
  const bookRemainingSeconds = bookRemainingPages * effectiveSPP;

  let chapterRemainingSeconds: number | null = null;
  if (sortedChapterPageIndices.length >= 2) {
    const nextChapterPage =
      sortedChapterPageIndices.find((p) => p > clampedPage) ?? pageCount - 1;
    chapterRemainingSeconds = Math.max(0, nextChapterPage - clampedPage) * effectiveSPP;
  }

  return {
    chapterRemainingSeconds,
    bookRemainingSeconds,
    effectiveWordsPerMinute: null,
    effectiveSecondsPerPage: effectiveSPP,
  };
}

export function formatFooterLabel(
  mode: ReaderFooterDisplayMode,
  eta: ReadingETAEstimate,
  progressPercent: number
): string | null {
  switch (mode) {
    case 'hidden':
      return null;
    case 'chapterTimeRemaining':
      if (eta.chapterRemainingSeconds != null) {
        return `${formatRemainingDuration(eta.chapterRemainingSeconds)} dans le chapitre`;
      }
      if (eta.bookRemainingSeconds != null) {
        return `${formatRemainingDuration(eta.bookRemainingSeconds)} dans le livre`;
      }
      return `${progressPercent} %`;
    case 'bookTimeRemaining':
      if (eta.bookRemainingSeconds != null) {
        return `${formatRemainingDuration(eta.bookRemainingSeconds)} dans le livre`;
      }
      return `${progressPercent} %`;
    case 'progress':
      return `${progressPercent} % lu`;
  }
}
