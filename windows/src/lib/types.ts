export type BookFormat = 'pdf' | 'epub';
export type ReadingStatus = 'toRead' | 'reading' | 'paused' | 'finished';
export type ReadingTheme = 'papier' | 'sepia' | 'nuit';
export type PageTransitionStyle = 'slide' | 'curl';
export type ReaderFontFamily = 'serif' | 'sansSerif' | 'dyslexic';
export type ReaderLineSpacing = 'compact' | 'normal' | 'relaxed';
export type AppAppearanceMode = 'light' | 'dark';
export type AppBackgroundColorPreset =
  | 'ardoise'
  | 'neutre'
  | 'papier'
  | 'azur'
  | 'sauge'
  | 'lavande';

export type AppSection = 'bibliotheque' | 'sources' | 'statistiques' | 'reglages';
export type LibraryStatusFilter = 'all' | 'favorites' | ReadingStatus;
export type LibrarySortOption = 'recentlyRead' | 'recentlyAdded' | 'title' | 'author';

export interface Book {
  id: string;
  title: string;
  author: string | null;
  sha256: string;
  fileSizeBytes: number;
  format: BookFormat;
  pageCount: number;
  currentPageIndex: number;
  currentChapterIndex: number;
  chapterProgressFraction: number;
  status: ReadingStatus;
  isFavorite: boolean;
  shelfIDs: string[];
  addedAt: string;
  lastOpenedAt: string | null;
  hasThumbnail: boolean;
  preferredTheme: ReadingTheme | null;
  autoCropMargins: boolean;
  prefersReflowMode: boolean;
  isIntentionalDuplicate: boolean;
}

export interface ProgressSnapshot {
  currentPageIndex: number;
  currentChapterIndex: number;
  chapterProgressFraction: number;
  progressPercent: number;
  status: ReadingStatus;
  deviceId: string;
  deviceName: string;
  updatedAt: string;
  revision: number;
}

export interface ProgressConflict {
  bookId: string;
  local: ProgressSnapshot;
  remote: ProgressSnapshot;
}

export interface PendingRevertState {
  bookId: string;
  previousPageIndex: number;
  previousChapterIndex: number;
  previousChapterProgressFraction: number;
  previousStatus: ReadingStatus;
  remoteDeviceName: string;
  appliedRemoteRevision: number;
}

export interface BookView extends Book {
  hasLocalFile: boolean;
  isEvicted: boolean;
  canEvict: boolean;
  conflict: ProgressConflict | null;
  pendingRevert: PendingRevertState | null;
}

export interface Shelf {
  id: string;
  name: string;
  createdAt: string;
  sortOrder: number;
}

export interface Bookmark {
  id: string;
  bookID: string;
  pageIndex: number;
  excerpt: string | null;
  createdAt: string;
  chapterProgressFraction: number | null;
  chapterTitle: string | null;
}

export interface ReadingSession {
  id: string;
  bookID: string;
  startedAt: string;
  endedAt: string;
  activeDurationSeconds: number;
}

export interface WebSource {
  id: string;
  name: string;
  baseURLString: string;
  allowedHosts: string[];
  isEnabled: boolean;
  isBuiltIn: boolean;
  createdAt: string;
}

export interface RecommendedWebSourcePreset {
  id: string;
  name: string;
  shortDescription: string;
  baseURLString: string;
  allowedHosts: string[];
}

export interface WebSourcesListResponse {
  presets: RecommendedWebSourcePreset[];
  customSources: WebSource[];
}

export interface WebBookDownloadOption {
  format: BookFormat;
  url: string;
  fileSizeBytes: number | null;
  fileName: string;
}

export interface WebBookSearchResult {
  id: string;
  sourceID: string;
  title: string;
  author: string | null;
  year: string | null;
  language: string | null;
  downloadOptions: WebBookDownloadOption[];
}

export interface EyeProtectionSchedule {
  isEnabled: boolean;
  startMinutes: number;
  endMinutes: number;
}

export interface EyeProtectionSettings {
  enabled: boolean;
  intensity: number;
  schedule: EyeProtectionSchedule;
}

export interface AppAppearanceSettings {
  mode: AppAppearanceMode;
  palette: AppBackgroundColorPreset;
  reducedGlass: boolean;
}

export interface ReaderPreferences {
  theme: ReadingTheme;
  pageTransition: PageTransitionStyle;
  autoCropMargins: boolean;
  twoPageSpreadOnPadLandscape: boolean;
  fontFamily: ReaderFontFamily;
  fontSizePoints: number;
  lineSpacing: ReaderLineSpacing;
  isInternetArchiveEnabled: boolean;
  twoColumnEpub: boolean;
}

export interface LocalPreferences {
  appearance: AppAppearanceSettings;
  eyeProtection: EyeProtectionSettings;
  readerPreferences: ReaderPreferences;
  evictedBookIDs: string[];
}

export interface SyncStatusSummary {
  isConfigured: boolean;
  serverUrl: string | null;
  deviceId: string;
  deviceName: string;
  vaultId: string | null;
  lastSyncedAt: string | null;
  lastSeq: number;
  pendingChangesCount: number;
  isSyncing: boolean;
  lastError: string | null;
  unresolvedConflictsCount: number;
}

export interface LibraryStateResponse {
  books: BookView[];
  shelves: Shelf[];
  bookmarks: Bookmark[];
  readingSessions: ReadingSession[];
  webSources: WebSource[];
  localPrefs: LocalPreferences;
  syncStatus: SyncStatusSummary;
}

export type ImportBookResult =
  | { outcome: 'imported'; book: Book }
  | { outcome: 'duplicateDetected'; existingBook: Book; sha256: string };

export interface ToggleBookmarkResponse {
  added: Bookmark | null;
  removedBookmarkId: string | null;
}

export interface EpubChapterInfo {
  index: number;
  idRef: string;
  archivePath: string;
  title: string;
}

export interface EpubOutlineItem {
  id: string;
  title: string;
  level: number;
  chapterIndex: number;
  fragment: string | null;
  children: EpubOutlineItem[];
}

export interface ParsedEpubPackage {
  title: string | null;
  author: string | null;
  chapters: EpubChapterInfo[];
  outline: EpubOutlineItem[];
}

export interface SanitizedEpubChapter {
  index: number;
  title: string;
  html: string;
  plainText: string;
}

export interface EpubSearchMatch {
  chapterIndex: number;
  chapterTitle: string;
  excerpt: string;
  matchOffset: number;
}

export interface PairingBundle {
  v: number;
  serverUrl: string;
  accessToken: string;
  syncSecretKey: string;
}

export interface PairingBundleResponse {
  bundle: PairingBundle;
  uri: string;
}

export interface SourceDownloadRequestedEvent {
  url: string;
  allowedHosts: string[];
}

export const DEFAULT_LOCAL_PREFERENCES: LocalPreferences = {
  appearance: {
    mode: 'light',
    palette: 'ardoise',
    reducedGlass: false,
  },
  eyeProtection: {
    enabled: false,
    intensity: 0.45,
    schedule: {
      isEnabled: false,
      startMinutes: 21 * 60,
      endMinutes: 7 * 60,
    },
  },
  readerPreferences: {
    theme: 'papier',
    pageTransition: 'slide',
    autoCropMargins: false,
    twoPageSpreadOnPadLandscape: true,
    fontFamily: 'serif',
    fontSizePoints: 18,
    lineSpacing: 'normal',
    isInternetArchiveEnabled: true,
    twoColumnEpub: false,
  },
  evictedBookIDs: [],
};
