import { invoke } from '@tauri-apps/api/core';
import { listen, type UnlistenFn } from '@tauri-apps/api/event';
import { createDemoBridge, type DemoBridgeController, type LiseuseBridge } from './demoBridge';
import type {
  Book,
  EpubSearchMatch,
  ImportBookResult,
  LibraryStateResponse,
  LocalPreferences,
  PairingBundleResponse,
  ParsedEpubPackage,
  SanitizedEpubChapter,
  Shelf,
  SourceDownloadRequestedEvent,
  SyncStatusSummary,
  ToggleBookmarkResponse,
  WebBookDownloadOption,
  WebBookSearchResult,
  WebSource,
  WebSourcesListResponse,
  ReadingSession,
} from './types';

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
}

const tauriBridge: LiseuseBridge = {
  getLibraryState: () => invoke<LibraryStateResponse>('get_library_state', {}),
  importBookFile: (args) => invoke<ImportBookResult>('import_book_file', args),
  importBookBytes: (args) => invoke<ImportBookResult>('import_book_bytes', args),
  confirmDuplicateImport: (args) => invoke<Book>('confirm_duplicate_import', args),
  getBookBytes: (args) => invoke<number[]>('get_book_bytes', args),
  getBookThumbnail: (args) => invoke<string | null>('get_book_thumbnail', args),
  saveBookThumbnail: (args) => invoke<void>('save_book_thumbnail', args),

  parseEpubBook: (args) => invoke<ParsedEpubPackage>('parse_epub_book', args),
  getEpubChapter: (args) => invoke<SanitizedEpubChapter>('get_epub_chapter', args),
  searchEpubBook: (args) => invoke<EpubSearchMatch[]>('search_epub_book', args),

  updateBookMetadata: (args) => invoke<Book>('update_book_metadata', args),
  updateBookLocalOverrides: (args) => invoke<Book>('update_book_local_overrides', args),
  saveReadingProgress: (args) => invoke<Book>('save_reading_progress', args),
  setBookStatus: (args) => invoke<Book>('set_book_status', args),
  toggleFavorite: (args) => invoke<Book>('toggle_favorite', args),
  setBookShelves: (args) => invoke<Book>('set_book_shelves', args),
  createShelf: (args) => invoke<Shelf>('create_shelf', args),
  renameShelf: (args) => invoke<Shelf>('rename_shelf', args),
  deleteShelf: (args) => invoke<void>('delete_shelf', args),
  toggleBookmark: (args) => invoke<ToggleBookmarkResponse>('toggle_bookmark', args),
  deleteBookmark: (args) => invoke<boolean>('delete_bookmark', args),
  recordReadingSession: (args) => invoke<ReadingSession>('record_reading_session', args),

  evictBookFile: (args) => invoke<void>('evict_book_file', args),
  downloadEvictedBook: (args) => invoke<void>('download_evicted_book', args),
  deleteBookEverywhere: (args) => invoke<void>('delete_book_everywhere', args),
  deleteBookLocalOnly: (args) => invoke<void>('delete_book_local_only', args),

  getLocalPrefs: () => invoke<LocalPreferences>('get_local_prefs', {}),
  saveLocalPrefs: (args) => invoke<LocalPreferences>('save_local_prefs', args),

  getWebSources: () => invoke<WebSourcesListResponse>('get_web_sources', {}),
  addWebSource: (args) => invoke<WebSource>('add_web_source', args),
  deleteWebSource: (args) => invoke<boolean>('delete_web_source', args),
  searchInternetArchive: (args) => invoke<WebBookSearchResult[]>('search_internet_archive', args),
  resolveInternetArchiveOptions: (args) =>
    invoke<WebBookDownloadOption[]>('resolve_internet_archive_options', args),
  downloadFromHttpsUrl: (args) => invoke<ImportBookResult>('download_from_https_url', args),
  openSandboxedSourceBrowser: (args) => invoke<void>('open_sandboxed_source_browser', args),

  generateSyncSecretKey: () => invoke<string>('generate_sync_secret_key_cmd', {}),
  getSyncStatus: () => invoke<SyncStatusSummary>('get_sync_status', {}),
  setupSync: (args) => invoke<SyncStatusSummary>('setup_sync', args),
  pairFromUri: (args) => invoke<SyncStatusSummary>('pair_from_uri', args),
  getPairingBundle: () => invoke<PairingBundleResponse>('get_pairing_bundle', {}),
  syncNow: () => invoke<SyncStatusSummary>('sync_now', {}),
  disconnectSync: () => invoke<void>('disconnect_sync', {}),
  resetRemoteVault: (args) => invoke<SyncStatusSummary>('reset_remote_vault', args),
  revertRemoteJump: (args) => invoke<Book>('revert_remote_jump', args),
  resolveReadingConflict: (args) => invoke<Book>('resolve_reading_conflict', args),
};

export const demoBridge: DemoBridgeController = createDemoBridge();

let testingOverrideBridge: LiseuseBridge | null = null;

export function getBridge(): LiseuseBridge {
  if (testingOverrideBridge) {
    return testingOverrideBridge;
  }
  return isTauriRuntime() ? tauriBridge : demoBridge;
}

export function setBridgeForTesting(bridge: LiseuseBridge | null): void {
  testingOverrideBridge = bridge;
}

export async function listenSourceDownloadRequested(
  handler: (event: SourceDownloadRequestedEvent) => void
): Promise<UnlistenFn> {
  if (!isTauriRuntime()) {
    return () => {};
  }
  return listen<SourceDownloadRequestedEvent>('liseuse://source-download-requested', (event) => {
    handler(event.payload);
  });
}

export type { LiseuseBridge };
