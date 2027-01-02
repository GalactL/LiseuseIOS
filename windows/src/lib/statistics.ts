import type { Book, BookFormat, ReadingSession } from './types';

export interface BookReadingStatistic {
  bookID: string;
  title: string;
  author: string | null;
  format: BookFormat;
  totalDurationSeconds: number;
  sessionCount: number;
  lastReadAt: string;
}

export interface DailyReadingActivity {
  dayKey: string;
  label: string;
  date: Date;
  durationSeconds: number;
  isToday: boolean;
}

export interface ReadingStatisticsSummary {
  todayDurationSeconds: number;
  thisWeekDurationSeconds: number;
  totalDurationSeconds: number;
  currentStreakDays: number;
  longestStreakDays: number;
  totalSessionCount: number;
  orphanedSessionCount: number;
  orphanedDurationSeconds: number;
  perBookStats: BookReadingStatistic[];
  last7Days: DailyReadingActivity[];
  isEmpty: boolean;
}

function startOfLocalDay(date: Date): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate());
}

function localDayKey(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, '0');
  const d = String(date.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function addDays(date: Date, delta: number): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate() + delta);
}

/**
 * Computes start of Monday-based ISO week in local time (standard French calendar week).
 */
function startOfLocalWeek(date: Date): Date {
  const dayStart = startOfLocalDay(date);
  const dow = dayStart.getDay(); // 0=Sun, 1=Mon, ..., 6=Sat
  const offsetToMonday = dow === 0 ? -6 : 1 - dow;
  return addDays(dayStart, offsetToMonday);
}

function computeCurrentStreak(activeDayKeys: Set<string>, referenceDate: Date): number {
  const today = startOfLocalDay(referenceDate);
  const yesterday = addDays(today, -1);

  let anchor: Date | null = null;
  if (activeDayKeys.has(localDayKey(today))) {
    anchor = today;
  } else if (activeDayKeys.has(localDayKey(yesterday))) {
    anchor = yesterday;
  }

  if (!anchor) {
    return 0;
  }

  let streak = 0;
  let cursor = anchor;
  while (activeDayKeys.has(localDayKey(cursor))) {
    streak += 1;
    cursor = addDays(cursor, -1);
  }
  return streak;
}

function computeLongestStreak(activeDayKeys: Set<string>): number {
  if (activeDayKeys.size === 0) {
    return 0;
  }

  const sortedDates = Array.from(activeDayKeys)
    .sort()
    .map((key) => {
      const [y, m, d] = key.split('-').map(Number);
      return new Date(y, m - 1, d);
    });

  let longest = 1;
  let currentRun = 1;

  for (let i = 1; i < sortedDates.length; i += 1) {
    const expectedNext = addDays(sortedDates[i - 1], 1);
    if (localDayKey(expectedNext) === localDayKey(sortedDates[i])) {
      currentRun += 1;
      if (currentRun > longest) {
        longest = currentRun;
      }
    } else {
      currentRun = 1;
    }
  }

  return longest;
}

const WEEKDAY_SHORT_FR = ['Dim', 'Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam'];

/**
 * Exact TypeScript parity with iOS ReadingStatisticsCalculator.swift:
 * - Sessions with activeDurationSeconds >= 1.0 count toward global totals, weekly totals,
 *   7-day chart, and reading streaks — EVEN when their book has been deleted ("orphaned sessions").
 * - Per-book stats include only books still present in the library catalog.
 */
export function summarizeReadingStatistics(
  sessions: readonly ReadingSession[],
  books: readonly Book[],
  referenceDate: Date = new Date()
): ReadingStatisticsSummary {
  const validSessions = sessions.filter(
    (s) => Number.isFinite(s.activeDurationSeconds) && s.activeDurationSeconds >= 1.0
  );

  const todayStart = startOfLocalDay(referenceDate);
  const todayKey = localDayKey(todayStart);

  const buildLast7Days = (durationsByDay: Map<string, number>): DailyReadingActivity[] => {
    const result: DailyReadingActivity[] = [];
    for (let offset = -6; offset <= 0; offset += 1) {
      const d = addDays(todayStart, offset);
      const key = localDayKey(d);
      result.push({
        dayKey: key,
        label: WEEKDAY_SHORT_FR[d.getDay()],
        date: d,
        durationSeconds: durationsByDay.get(key) ?? 0,
        isToday: offset === 0,
      });
    }
    return result;
  };

  if (validSessions.length === 0) {
    return {
      todayDurationSeconds: 0,
      thisWeekDurationSeconds: 0,
      totalDurationSeconds: 0,
      currentStreakDays: 0,
      longestStreakDays: 0,
      totalSessionCount: 0,
      orphanedSessionCount: 0,
      orphanedDurationSeconds: 0,
      perBookStats: [],
      last7Days: buildLast7Days(new Map()),
      isEmpty: true,
    };
  }

  const weekStart = startOfLocalWeek(referenceDate);
  const weekEnd = addDays(weekStart, 7);

  let todayDuration = 0;
  let thisWeekDuration = 0;
  let totalDuration = 0;
  let orphanedSessionCount = 0;
  let orphanedDurationSeconds = 0;
  const activeDayKeys = new Set<string>();
  const durationsByDay = new Map<string, number>();

  const booksByID = new Map<string, Book>();
  for (const book of books) {
    const normalizedId = book.id.toLowerCase();
    if (!booksByID.has(normalizedId)) {
      booksByID.set(normalizedId, book);
    }
  }

  interface BookAccumulator {
    totalDuration: number;
    sessionCount: number;
    lastReadMs: number;
    lastReadIso: string;
  }
  const accumulators = new Map<string, BookAccumulator>();

  for (const session of validSessions) {
    const startedDate = new Date(session.startedAt);
    if (Number.isNaN(startedDate.getTime())) {
      continue;
    }
    const endedDate = new Date(session.endedAt);
    const duration = session.activeDurationSeconds;
    const sessionDayKey = localDayKey(startedDate);

    totalDuration += duration;
    activeDayKeys.add(sessionDayKey);
    durationsByDay.set(sessionDayKey, (durationsByDay.get(sessionDayKey) ?? 0) + duration);

    if (sessionDayKey === todayKey) {
      todayDuration += duration;
    }

    if (startedDate >= weekStart && startedDate < weekEnd) {
      thisWeekDuration += duration;
    }

    const normalizedBookID = session.bookID.toLowerCase();
    const book = booksByID.get(normalizedBookID);
    if (book) {
      const existing = accumulators.get(normalizedBookID) ?? {
        totalDuration: 0,
        sessionCount: 0,
        lastReadMs: -Infinity,
        lastReadIso: session.startedAt,
      };
      existing.totalDuration += duration;
      existing.sessionCount += 1;
      const latestMs = Math.max(
        startedDate.getTime(),
        Number.isNaN(endedDate.getTime()) ? startedDate.getTime() : endedDate.getTime()
      );
      if (latestMs > existing.lastReadMs) {
        existing.lastReadMs = latestMs;
        existing.lastReadIso = new Date(latestMs).toISOString();
      }
      accumulators.set(normalizedBookID, existing);
    } else {
      orphanedSessionCount += 1;
      orphanedDurationSeconds += duration;
    }
  }

  const currentStreakDays = computeCurrentStreak(activeDayKeys, referenceDate);
  const longestStreakDays = computeLongestStreak(activeDayKeys);

  const perBookStats: BookReadingStatistic[] = [];
  for (const [normalizedId, acc] of accumulators.entries()) {
    const book = booksByID.get(normalizedId);
    if (!book) {
      continue;
    }
    perBookStats.push({
      bookID: book.id,
      title: book.title,
      author: book.author,
      format: book.format,
      totalDurationSeconds: acc.totalDuration,
      sessionCount: acc.sessionCount,
      lastReadAt: acc.lastReadIso,
    });
  }

  perBookStats.sort((lhs, rhs) => {
    if (lhs.totalDurationSeconds !== rhs.totalDurationSeconds) {
      return rhs.totalDurationSeconds - lhs.totalDurationSeconds;
    }
    const lhsTime = new Date(lhs.lastReadAt).getTime();
    const rhsTime = new Date(rhs.lastReadAt).getTime();
    if (lhsTime !== rhsTime) {
      return rhsTime - lhsTime;
    }
    const titleCmp = lhs.title.localeCompare(rhs.title, 'fr', { sensitivity: 'base' });
    if (titleCmp !== 0) {
      return titleCmp;
    }
    return lhs.bookID.localeCompare(rhs.bookID);
  });

  return {
    todayDurationSeconds: todayDuration,
    thisWeekDurationSeconds: thisWeekDuration,
    totalDurationSeconds: totalDuration,
    currentStreakDays,
    longestStreakDays,
    totalSessionCount: validSessions.length,
    orphanedSessionCount,
    orphanedDurationSeconds,
    perBookStats,
    last7Days: buildLast7Days(durationsByDay),
    isEmpty: false,
  };
}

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
  if (safeDays === 0) {
    return '0 jour';
  }
  if (safeDays === 1) {
    return '1 jour';
  }
  return `${safeDays} jours`;
}
