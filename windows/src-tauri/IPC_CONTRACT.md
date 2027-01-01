# Liseuse Windows — Tauri v2 IPC Contract

All commands are invoked via `@tauri-apps/api/core`'s `invoke(commandName, args)` with **camelCase** parameter keys (Tauri v2 auto-maps Rust `snake_case` parameter names to JS `camelCase`). All returned JSON objects use exact camelCase field names matching iOS `LibraryModels.swift` and `sync-protocol/schema/v1.json`.

All errors reject the Promise with a human-readable French `string`.

---

## 1. Shared TypeScript Shapes

```ts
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

export interface Book {
  id: string; // lowercase UUID
  title: string;
  author: string | null;
  sha256: string; // 64 lowercase hex
  fileSizeBytes: number;
  format: BookFormat;
  pageCount: number;
  currentPageIndex: number;
  currentChapterIndex: number;
  chapterProgressFraction: number;
  status: ReadingStatus;
  isFavorite: boolean;
  shelfIDs: string[];
  addedAt: string; // YYYY-MM-DDTHH:MM:SS.sssZ
  lastOpenedAt: string | null;
  hasThumbnail: boolean;
  preferredTheme: ReadingTheme | null; // local-only
  autoCropMargins: boolean; // local-only
  prefersReflowMode: boolean; // local-only
  isIntentionalDuplicate: boolean;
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
  bookID: string; // exact iOS key name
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

export interface LocalPreferences {
  appearance: {
    mode: AppAppearanceMode;
    palette: AppBackgroundColorPreset;
    reducedGlass: boolean;
  };
  eyeProtection: {
    enabled: boolean;
    intensity: number; // 0.10 .. 1.00
    schedule: {
      isEnabled: boolean;
      startMinutes: number; // 0 .. 1439
      endMinutes: number;
    };
  };
  readerPreferences: {
    theme: ReadingTheme;
    pageTransition: PageTransitionStyle;
    autoCropMargins: boolean;
    twoPageSpreadOnPadLandscape: boolean;
    fontFamily: ReaderFontFamily;
    fontSizePoints: number;
    lineSpacing: ReaderLineSpacing;
    isInternetArchiveEnabled: boolean;
    twoColumnEpub: boolean;
  };
  evictedBookIDs: string[];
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
```

---

## 2. Commands Reference

### Library & Vault
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `get_library_state` | `{}` | `LibraryStateResponse` | Full library snapshot + local prefs + sync status + conflicts/reverts. |
| `import_book_file` | `{ path: string, suggestedTitle?: string }` | `ImportBookResult` | Reads PDF/EPUB from disk, encrypts into vault, checks SHA-256 duplicate. |
| `import_book_bytes` | `{ bytes: number[], filename?: string, suggestedTitle?: string }` | `ImportBookResult` | Imports PDF/EPUB bytes from file input or drag-and-drop. |
| `confirm_duplicate_import` | `{ sha256: string, suggestedTitle?: string }` | `Book` | Confirms pending duplicate import (`isIntentionalDuplicate = true`). |
| `get_book_bytes` | `{ bookId: string }` | `number[]` | Decrypts book PDF/EPUB bytes for reader (`Uint8Array.from(...)`). |
| `get_book_thumbnail` | `{ bookId: string }` | `string \| null` | Decrypts cover thumbnail as `data:image/...;base64,...` URI. |
| `save_book_thumbnail` | `{ bookId: string, bytes: number[] }` | `void` | Encrypts and saves rendered PDF cover thumbnail into vault & marks sync dirty. |

### EPUB Reader
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `parse_epub_book` | `{ bookId: string }` | `{ title, author, chapters: EpubChapterInfo[], outline: EpubOutlineItem[] }` | Parses OPF metadata, spine chapters, and EPUB 3 NAV / EPUB 2 NCX TOC. |
| `get_epub_chapter` | `{ bookId: string, chapterIndex: number }` | `{ index, title, html, plainText }` | Strictly sanitized HTML (no scripts/handlers/forms/external loads) with inlined local images & CSS. |
| `search_epub_book` | `{ bookId: string, query: string }` | `{ chapterIndex, chapterTitle, excerpt, matchOffset }[]` | Full-text search across all spine chapters. |

### Metadata, Reading Progress, Shelves, Bookmarks & Sessions
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `update_book_metadata` | `{ bookId: string, title: string, author?: string \| null, pageCount?: number \| null }` | `Book` | Updates synced metadata (also allows pdf.js to persist exact `pageCount`). |
| `update_book_local_overrides` | `{ bookId: string, preferredTheme?: ReadingTheme \| null, autoCropMargins?: boolean \| null, prefersReflowMode?: boolean \| null }` | `Book` | Local-only per-book reader overrides (never synced). |
| `save_reading_progress` | `{ bookId: string, currentPageIndex: number, currentChapterIndex: number, chapterProgressFraction: number, status?: ReadingStatus \| null }` | `Book` | Persists reading position & bumps sync `progressRevision`. |
| `set_book_status` | `{ bookId: string, status: ReadingStatus }` | `Book` | Sets `toRead` \| `reading` \| `paused` \| `finished`. |
| `toggle_favorite` | `{ bookId: string }` | `Book` | Toggles favorite star & marks metadata dirty. |
| `set_book_shelves` | `{ bookId: string, shelfIds: string[] }` | `Book` | Replaces assigned shelves. |
| `create_shelf` | `{ name: string }` | `Shelf` | Creates shelf & queues sync. |
| `rename_shelf` | `{ shelfId: string, name: string }` | `Shelf` | Renames shelf & queues sync. |
| `delete_shelf` | `{ shelfId: string }` | `void` | Deletes shelf, strips from books, queues tombstone. |
| `toggle_bookmark` | `{ bookId: string, pageIndex: number, excerpt?: string \| null, chapterProgressFraction?: number \| null, chapterTitle?: string \| null }` | `{ added: Bookmark \| null, removedBookmarkId: string \| null }` | Adds or removes bookmark at current PDF page or EPUB chapter offset. |
| `delete_bookmark` | `{ bookmarkId: string }` | `boolean` | Deletes bookmark & queues tombstone. |
| `record_reading_session` | `{ bookId: string, startedAt: string, endedAt: string, activeDurationSeconds: number }` | `ReadingSession` | Appends immutable reading session (ISO-8601 UTC timestamps). |

### Eviction & Deletion
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `evict_book_file` | `{ bookId: string }` | `void` | **Libérer l'espace sur cet appareil**: requires `canEvict === true` (book encrypted blob confirmed synced on VPS); removes `.enc` file, keeps catalog + thumbnail, adds to `evictedBookIDs`. |
| `download_evicted_book` | `{ bookId: string }` | `void` | Downloads evicted book on demand from VPS, verifies SHA-256, clears `evictedBookIDs`. |
| `delete_book_everywhere` | `{ bookId: string }` | `void` | **Supprimer partout**: deletes local files + bookmarks, **preserves `ReadingSession`s**, pushes tombstone + `blobRefsRemove`. |
| `delete_book_local_only` | `{ bookId: string }` | `void` | Local-only delete (when sync is not configured); preserves `ReadingSession`s. |

### Local Preferences (Strictly Local-Only)
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `get_local_prefs` | `{}` | `LocalPreferences` | Loads `local-prefs.json`. |
| `save_local_prefs` | `{ prefs: LocalPreferences }` | `LocalPreferences` | Saves `local-prefs.json` (never synced). |

### Web Sources & Internet Archive
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `get_web_sources` | `{}` | `{ presets: RecommendedWebSourcePreset[], customSources: WebSource[] }` | Returns 5 built-in French presets + user-added custom HTTPS sources. |
| `add_web_source` | `{ name: string, baseUrlString: string, allowedHosts: string[] }` | `WebSource` | Validates HTTPS + public IP + allowedHosts, saves & syncs custom source. |
| `delete_web_source` | `{ sourceId: string }` | `boolean` | Deletes custom source & queues tombstone. |
| `search_internet_archive` | `{ query: string, frenchOnly: boolean, rows?: number }` | `WebBookSearchResult[]` | Searches Internet Archive texts over HTTPS. |
| `resolve_internet_archive_options` | `{ identifier: string }` | `WebBookDownloadOption[]` | Resolves best DRM-free EPUB & PDF download options. |
| `download_from_https_url` | `{ url: string, allowedHosts?: string[], suggestedTitle?: string }` | `ImportBookResult` | Secure SSRF-hardened HTTPS download + magic-byte check + vault import. |
| `open_sandboxed_source_browser` | `{ sourceId: string, url?: string }` | `void` | Opens ephemeral (`incognito`) WebviewWindow locked to `allowedHosts`. Emits event `liseuse://source-download-requested` (`{ url, allowedHosts }`) when a `.pdf`/`.epub` link is clicked. |

### Sync & Pairing
| Command | Arguments | Returns | Notes |
| --- | --- | --- | --- |
| `generate_sync_secret_key_cmd` | `{}` | `string` | Generates a 32-byte CSPRNG base64url Sync Secret Key. |
| `get_sync_status` | `{}` | `SyncStatusSummary` | Current sync configuration, cursor, pending count, conflict count. |
| `setup_sync` | `{ serverUrl: string, accessToken: string, syncSecretKey: string, deviceName?: string }` | `SyncStatusSummary` | Initializes or pairs with VPS, verifies sentinel (zero mutation on wrong key), merges & syncs. |
| `pair_from_uri` | `{ uri: string, deviceName?: string }` | `SyncStatusSummary` | Parses `liseuse-sync://pair?v=1&payload=...` and calls `setup_sync`. |
| `get_pairing_bundle` | `{}` | `{ bundle: { v, serverUrl, accessToken, syncSecretKey }, uri: string }` | Returns pairing bundle & URI for QR code display (behind user confirmation). |
| `sync_now` | `{}` | `SyncStatusSummary` | Runs pull -> merge -> push (with 409 retry) -> background auto-download cycle. |
| `disconnect_sync` | `{}` | `void` | Clears sync credentials & sync state; keeps all local books intact. |
| `reset_remote_vault` | `{ newSyncSecretKey?: string }` | `SyncStatusSummary` | Sends `DELETE /v1/vault` (`X-Liseuse-Confirm-Reset: true`), re-initializes vault & re-uploads library. |
| `revert_remote_jump` | `{ bookId: string }` | `Book` | **"Revenir"** action: restores previous position/status, bumps `progressRevision = max + 1`, pushes. |
| `resolve_reading_conflict` | `{ bookId: string, choice: 'local' \| 'remote' }` | `Book` | Resolves concurrent offline divergence, sets `progressBaseRevision = max`, `progressRevision = max + 1`, pushes. |
