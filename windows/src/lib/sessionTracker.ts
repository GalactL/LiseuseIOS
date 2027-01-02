export interface CompletedSessionPayload {
  bookId: string;
  startedAt: string;
  endedAt: string;
  activeDurationSeconds: number;
}

const DEFAULT_INACTIVITY_TIMEOUT_MS = 120_000; // 120s auto-pause

/**
 * Tracks active reading duration for an open book with automatic 120-second
 * inactivity pause and clean flush on reader close or visibility hidden.
 */
export class ActiveReadingSessionTracker {
  private readonly bookId: string;
  private readonly inactivityTimeoutMs: number;
  private readonly nowFn: () => number;

  private sessionStartedMs: number | null = null;
  private lastTickMs: number | null = null;
  private lastActivityMs: number;
  private accumulatedActiveMs = 0;
  private paused = false;

  constructor(
    bookId: string,
    options?: {
      inactivityTimeoutMs?: number;
      nowFn?: () => number;
    }
  ) {
    this.bookId = bookId;
    this.inactivityTimeoutMs = options?.inactivityTimeoutMs ?? DEFAULT_INACTIVITY_TIMEOUT_MS;
    this.nowFn = options?.nowFn ?? (() => Date.now());
    const now = this.nowFn();
    this.sessionStartedMs = now;
    this.lastTickMs = now;
    this.lastActivityMs = now;
  }

  public recordActivity(): void {
    const now = this.nowFn();
    this.tick(now);
    this.lastActivityMs = now;
    if (this.paused) {
      this.paused = false;
      this.lastTickMs = now;
      if (this.sessionStartedMs === null) {
        this.sessionStartedMs = now;
      }
    }
  }

  public pause(): void {
    this.tick(this.nowFn());
    this.paused = true;
    this.lastTickMs = null;
  }

  public resume(): void {
    const now = this.nowFn();
    this.paused = false;
    this.lastActivityMs = now;
    this.lastTickMs = now;
    if (this.sessionStartedMs === null) {
      this.sessionStartedMs = now;
    }
  }

  public tick(nowInput?: number): void {
    const now = nowInput ?? this.nowFn();
    if (this.paused || this.lastTickMs === null) {
      return;
    }

    const inactiveFor = now - this.lastActivityMs;
    if (inactiveFor >= this.inactivityTimeoutMs) {
      const activeUntil = Math.min(now, this.lastActivityMs + this.inactivityTimeoutMs);
      if (activeUntil > this.lastTickMs) {
        this.accumulatedActiveMs += activeUntil - this.lastTickMs;
      }
      this.paused = true;
      this.lastTickMs = null;
      return;
    }

    const delta = Math.max(0, now - this.lastTickMs);
    this.accumulatedActiveMs += delta;
    this.lastTickMs = now;
  }

  public isPaused(): boolean {
    return this.paused;
  }

  public getActiveSeconds(): number {
    this.tick();
    return this.accumulatedActiveMs / 1000;
  }

  public flush(): CompletedSessionPayload | null {
    const now = this.nowFn();
    this.tick(now);
    const activeSeconds = Math.floor(this.accumulatedActiveMs / 1000);
    const startedMs = this.sessionStartedMs;

    this.accumulatedActiveMs = 0;
    this.sessionStartedMs = this.paused ? null : now;
    this.lastTickMs = this.paused ? null : now;

    if (startedMs === null || activeSeconds < 1) {
      return null;
    }

    return {
      bookId: this.bookId,
      startedAt: new Date(startedMs).toISOString(),
      endedAt: new Date(Math.max(now, startedMs + activeSeconds * 1000)).toISOString(),
      activeDurationSeconds: activeSeconds,
    };
  }
}
