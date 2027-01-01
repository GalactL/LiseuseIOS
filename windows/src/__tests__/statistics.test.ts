import { describe, expect, it } from 'vitest';
import {
  formatReadingDuration,
  formatStreakDays,
  summarizeReadingStatistics,
} from '../lib/statistics';
import { estimateEPUBReadingETA, estimatePDFReadingETA } from '../lib/eta';
import { ActiveReadingSessionTracker } from '../lib/sessionTracker';
import type { Book, ReadingSession } from '../lib/types';

function makeBook(id: string, title: string, format: 'pdf' | 'epub' = 'epub'): Book {
  return {
    id,
    title,
    author: 'Auteur',
    sha256: 'a'.repeat(64),
    fileSizeBytes: 100_000,
    format,
    pageCount: 10,
    currentPageIndex: 3,
    currentChapterIndex: 1,
    chapterProgressFraction: 0.5,
    status: 'reading',
    isFavorite: false,
    shelfIDs: [],
    addedAt: '2027-01-01T10:00:00.000Z',
    lastOpenedAt: '2027-01-01T12:00:00.000Z',
    hasThumbnail: false,
    preferredTheme: null,
    autoCropMargins: false,
    prefersReflowMode: false,
    isIntentionalDuplicate: false,
  };
}

function makeLocalSession(
  id: string,
  bookID: string,
  refDate: Date,
  daysOffset: number,
  durationSeconds: number
): ReadingSession {
  const start = new Date(
    refDate.getFullYear(),
    refDate.getMonth(),
    refDate.getDate() + daysOffset,
    10,
    0,
    0
  );
  const end = new Date(start.getTime() + durationSeconds * 1000);
  return {
    id,
    bookID,
    startedAt: start.toISOString(),
    endedAt: end.toISOString(),
    activeDurationSeconds: durationSeconds,
  };
}

describe('ReadingStatisticsCalculator parity', () => {
  it('computes today, week, total durations, streaks, and counts orphaned sessions in totals & streaks while hiding them from perBookStats', () => {
    // Wednesday 2027-01-06 15:00 local
    const ref = new Date(2027, 0, 6, 15, 0, 0);
    const activeBook = makeBook('book-active', 'Les Misérables');
    const deletedBookId = 'book-deleted-everywhere';

    const sessions: ReadingSession[] = [
      // Today (Wed): active book 1800s (30m)
      makeLocalSession('s1', activeBook.id, ref, 0, 1800),
      // Yesterday (Tue): DELETED book 1200s (20m) — bridges streak!
      makeLocalSession('s2', deletedBookId, ref, -1, 1200),
      // Mon (2 days ago): active book 600s (10m)
      makeLocalSession('s3', activeBook.id, ref, -2, 600),
      // Gap on Sun (-3), then a longer 4-day historical streak (-4, -5, -6, -7)
      makeLocalSession('s4', deletedBookId, ref, -4, 900),
      makeLocalSession('s5', activeBook.id, ref, -5, 900),
      makeLocalSession('s6', activeBook.id, ref, -6, 900),
      makeLocalSession('s7', deletedBookId, ref, -7, 900),
      // Sub-second noise session ignored
      makeLocalSession('s-noise', activeBook.id, ref, 0, 0.4),
    ];

    const summary = summarizeReadingStatistics(sessions, [activeBook], ref);

    expect(summary.isEmpty).toBe(false);
    expect(summary.todayDurationSeconds).toBe(1800);
    // Mon + Tue + Wed = 600 + 1200 + 1800 = 3600 (includes deleted book's Tuesday session!)
    expect(summary.thisWeekDurationSeconds).toBe(3600);
    expect(summary.totalDurationSeconds).toBe(1800 + 1200 + 600 + 900 * 4);
    expect(summary.totalSessionCount).toBe(7);

    // Current streak is 3 days (Wed, Tue via deleted book, Mon)
    expect(summary.currentStreakDays).toBe(3);
    // Longest streak is 4 days (-4..-7)
    expect(summary.longestStreakDays).toBe(4);

    // Orphaned sessions are tracked for totals, NEVER shown in perBookStats
    expect(summary.orphanedSessionCount).toBe(3);
    expect(summary.orphanedDurationSeconds).toBe(1200 + 900 + 900);
    expect(summary.perBookStats).toHaveLength(1);
    expect(summary.perBookStats[0].bookID).toBe(activeBook.id);
    expect(summary.perBookStats[0].totalDurationSeconds).toBe(1800 + 600 + 900 + 900);
    expect(summary.perBookStats[0].sessionCount).toBe(4);
  });

  it('formats durations and streaks in French', () => {
    expect(formatReadingDuration(0)).toBe('0 min');
    expect(formatReadingDuration(35)).toBe('< 1 min');
    expect(formatReadingDuration(600)).toBe('10 min');
    expect(formatReadingDuration(3600)).toBe('1 h');
    expect(formatReadingDuration(3900)).toBe('1 h 05');

    expect(formatStreakDays(0)).toBe('0 jour');
    expect(formatStreakDays(1)).toBe('1 jour');
    expect(formatStreakDays(5)).toBe('5 jours');
  });
});

describe('ReadingETA & ActiveReadingSessionTracker', () => {
  it('estimates EPUB and PDF remaining reading time', () => {
    const book = makeBook('b1', 'Test', 'epub');
    const epubEta = estimateEPUBReadingETA({
      chapterWordCounts: [1100, 2200],
      currentChapterIndex: 0,
      chapterProgressFraction: 0.5,
      recentSessions: [],
      book,
    });
    // 550 words left in ch 0 @ 220 wpm = 150s; total left = 2750 words = 750s
    expect(epubEta.chapterRemainingSeconds).toBeCloseTo(150, 2);
    expect(epubEta.bookRemainingSeconds).toBeCloseTo(750, 2);

    const pdfEta = estimatePDFReadingETA({
      currentPageIndex: 1,
      pageCount: 10,
      sortedChapterPageIndices: [0, 4, 8],
      recentSessions: [],
      book: makeBook('b2', 'PDF', 'pdf'),
    });
    // Next chapter at page 4 -> 3 pages * 90s = 270s; book remaining = 8 pages * 90s = 720s
    expect(pdfEta.chapterRemainingSeconds).toBeCloseTo(270, 2);
    expect(pdfEta.bookRemainingSeconds).toBeCloseTo(720, 2);
  });

  it('auto-pauses reading session after 120s of inactivity and flushes cleanly', () => {
    let fakeNow = 1_700_000_000_000;
    const tracker = new ActiveReadingSessionTracker('b1', {
      inactivityTimeoutMs: 120_000,
      nowFn: () => fakeNow,
    });

    fakeNow += 45_000;
    tracker.recordActivity();
    expect(tracker.isPaused()).toBe(false);

    // 200s pass with no activity -> caps active increment at 120s and pauses
    fakeNow += 200_000;
    tracker.tick();
    expect(tracker.isPaused()).toBe(true);

    const flushed = tracker.flush();
    expect(flushed).not.toBeNull();
    expect(flushed?.activeDurationSeconds).toBe(165);
  });
});
