import type {
  Book,
  BookView,
  LibrarySortOption,
  LibraryStatusFilter,
  ReadingStatus,
} from './types';

export const OFFLINE_EVICTED_MESSAGE =
  "Ce livre n'est pas téléchargé sur cet appareil — connecte-toi à internet pour le récupérer.";

export function computeBookProgressFraction(book: Book): number {
  if (book.status === 'finished') {
    return 1;
  }
  if (book.format === 'pdf') {
    if (book.pageCount <= 0) {
      return 0;
    }
    if (book.pageCount === 1) {
      return book.currentPageIndex > 0 ? 1 : 0;
    }
    const clamped = Math.min(Math.max(book.currentPageIndex, 0), book.pageCount - 1);
    return clamped / (book.pageCount - 1);
  }
  const frac = Number.isFinite(book.chapterProgressFraction)
    ? Math.min(Math.max(book.chapterProgressFraction, 0), 1)
    : 0;
  if (book.pageCount <= 0) {
    return frac;
  }
  const ch = Math.min(Math.max(book.currentChapterIndex, 0), book.pageCount - 1);
  return Math.min(Math.max((ch + frac) / book.pageCount, 0), 1);
}

export function computeBookProgressPercent(book: Book): number {
  return Math.min(Math.max(Math.round(computeBookProgressFraction(book) * 100), 0), 100);
}

/**
 * Exact parity with iOS LibraryStore.computeContinueReadingBook:
 * 1. Prefer books with status === 'reading', sorted by (lastOpenedAt ?? addedAt) descending.
 * 2. Otherwise, opened books whose status is neither 'paused' nor 'finished'.
 */
export function computeContinueReadingBook<T extends Book>(books: readonly T[]): T | null {
  const activeReading = books
    .filter((b) => b.status === 'reading')
    .sort((lhs, rhs) => {
      const lhsDate = new Date(lhs.lastOpenedAt ?? lhs.addedAt).getTime();
      const rhsDate = new Date(rhs.lastOpenedAt ?? rhs.addedAt).getTime();
      if (lhsDate !== rhsDate) {
        return rhsDate - lhsDate;
      }
      return lhs.title.localeCompare(rhs.title, 'fr', { sensitivity: 'base' });
    });

  if (activeReading.length > 0) {
    return activeReading[0];
  }

  const fallback = books
    .filter((b) => b.lastOpenedAt !== null && b.status !== 'paused' && b.status !== 'finished')
    .sort((lhs, rhs) => {
      const lhsDate = lhs.lastOpenedAt ? new Date(lhs.lastOpenedAt).getTime() : 0;
      const rhsDate = rhs.lastOpenedAt ? new Date(rhs.lastOpenedAt).getTime() : 0;
      if (lhsDate !== rhsDate) {
        return rhsDate - lhsDate;
      }
      const lhsAdded = new Date(lhs.addedAt).getTime();
      const rhsAdded = new Date(rhs.addedAt).getTime();
      if (lhsAdded !== rhsAdded) {
        return rhsAdded - lhsAdded;
      }
      return lhs.title.localeCompare(rhs.title, 'fr', { sensitivity: 'base' });
    });

  return fallback[0] ?? null;
}

export function filterAndSortBooks(
  books: readonly BookView[],
  options: {
    query: string;
    statusFilter: LibraryStatusFilter;
    shelfId: string | null;
    sortOption: LibrarySortOption;
  }
): BookView[] {
  const normalizedQuery = options.query.trim().toLowerCase();

  const filtered = books.filter((book) => {
    if (options.shelfId && !book.shelfIDs.includes(options.shelfId)) {
      return false;
    }
    if (options.statusFilter === 'favorites' && !book.isFavorite) {
      return false;
    }
    if (
      options.statusFilter !== 'all' &&
      options.statusFilter !== 'favorites' &&
      book.status !== options.statusFilter
    ) {
      return false;
    }
    if (normalizedQuery) {
      const titleMatch = book.title.toLowerCase().includes(normalizedQuery);
      const authorMatch = (book.author ?? '').toLowerCase().includes(normalizedQuery);
      if (!titleMatch && !authorMatch) {
        return false;
      }
    }
    return true;
  });

  return filtered.sort((a, b) => {
    switch (options.sortOption) {
      case 'recentlyRead': {
        const aTime = new Date(a.lastOpenedAt ?? a.addedAt).getTime();
        const bTime = new Date(b.lastOpenedAt ?? b.addedAt).getTime();
        if (aTime !== bTime) {
          return bTime - aTime;
        }
        return a.title.localeCompare(b.title, 'fr', { sensitivity: 'base' });
      }
      case 'recentlyAdded': {
        const aTime = new Date(a.addedAt).getTime();
        const bTime = new Date(b.addedAt).getTime();
        if (aTime !== bTime) {
          return bTime - aTime;
        }
        return a.title.localeCompare(b.title, 'fr', { sensitivity: 'base' });
      }
      case 'title':
        return a.title.localeCompare(b.title, 'fr', { sensitivity: 'base' });
      case 'author': {
        const aAuthor = a.author ?? 'zzz';
        const bAuthor = b.author ?? 'zzz';
        const cmp = aAuthor.localeCompare(bAuthor, 'fr', { sensitivity: 'base' });
        return cmp !== 0 ? cmp : a.title.localeCompare(b.title, 'fr', { sensitivity: 'base' });
      }
    }
  });
}

export function statusLabelFr(status: ReadingStatus): string {
  switch (status) {
    case 'toRead':
      return 'À lire';
    case 'reading':
      return 'En cours';
    case 'paused':
      return 'En pause';
    case 'finished':
      return 'Terminé';
  }
}

export function formatFileSizeFr(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 o';
  }
  if (bytes < 1024) {
    return `${Math.round(bytes)} o`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1).replace('.', ',')} Ko`;
  }
  return `${(bytes / (1024 * 1024)).toFixed(1).replace('.', ',')} Mo`;
}

export function formatTimestampFr(iso: string | null | undefined): string {
  if (!iso) {
    return 'Jamais';
  }
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) {
    return 'Date inconnue';
  }
  return new Intl.DateTimeFormat('fr-FR', {
    day: '2-digit',
    month: 'short',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  }).format(date);
}
