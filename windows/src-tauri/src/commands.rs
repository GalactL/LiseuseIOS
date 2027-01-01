use crate::crypto::generate_sync_secret_key;
use crate::epub::{
    load_sanitized_chapter, parse_epub_package, search_epub, EpubSearchMatch, ParsedEpubPackage,
    SanitizedEpubChapter,
};
use crate::models::{
    new_uuid, parse_iso8601_utc, Book, Bookmark, EntityType, LocalPreferences, PendingRevertState,
    ProgressConflict, ReadingSession, ReadingStatus, ReadingTheme, Shelf, SyncStatusSummary,
    WebSource,
};
use crate::sync_engine::{
    ConflictResolutionChoice, PairingBundleResponse, SyncEngine,
};
use crate::vault::{EncryptedVault, ImportBookResult};
use crate::web_sources::{
    download_book_from_https_url, is_likely_book_download_url, recommended_french_sources,
    InternetArchiveConnector, RecommendedWebSourcePreset, WebBookDownloadOption,
    WebBookSearchResult, WebSourceURLValidator,
};
use base64::{engine::general_purpose::STANDARD as BASE64_STANDARD, Engine as _};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter, State, WebviewUrl, WebviewWindowBuilder};

pub struct PendingDuplicateEntry {
    pub bytes: Vec<u8>,
    pub filename_hint: Option<String>,
    pub suggested_title: Option<String>,
}

pub struct AppState {
    pub vault: Arc<EncryptedVault>,
    pub sync_engine: Arc<SyncEngine>,
    pub pending_duplicates: Mutex<HashMap<String, PendingDuplicateEntry>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookView {
    #[serde(flatten)]
    pub book: Book,
    pub has_local_file: bool,
    pub is_evicted: bool,
    pub conflict: Option<ProgressConflict>,
    pub pending_revert: Option<PendingRevertState>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryStateResponse {
    pub books: Vec<BookView>,
    pub shelves: Vec<Shelf>,
    pub bookmarks: Vec<Bookmark>,
    pub reading_sessions: Vec<ReadingSession>,
    pub web_sources: Vec<WebSource>,
    pub local_prefs: LocalPreferences,
    pub sync_status: SyncStatusSummary,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WebSourcesListResponse {
    pub presets: Vec<RecommendedWebSourcePreset>,
    pub custom_sources: Vec<WebSource>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ToggleBookmarkResponse {
    pub added: Option<Bookmark>,
    pub removed_bookmark_id: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct SourceDownloadRequestedEvent {
    url: String,
    allowed_hosts: Vec<String>,
}

fn err_str(e: impl std::fmt::Display) -> String {
    e.to_string()
}

// ============================================================================
// Library & Vault Commands
// ============================================================================

#[tauri::command]
pub fn get_library_state(state: State<'_, AppState>) -> Result<LibraryStateResponse, String> {
    let catalog = state.vault.load_catalog().map_err(err_str)?;
    let local_prefs = state.vault.load_local_prefs().map_err(err_str)?;
    let sync_status = state.sync_engine.get_status().map_err(err_str)?;
    let sync_state = state.sync_engine.load_state().map_err(err_str)?;

    let books = catalog
        .books
        .into_iter()
        .map(|book| {
            let has_local_file = state.vault.has_local_book_file(&book.id, book.format);
            let is_evicted = local_prefs.evicted_book_ids.contains(&book.id);
            let conflict = sync_state.conflicts.get(&book.id).cloned();
            let pending_revert = sync_state.pending_reverts.get(&book.id).cloned();
            BookView {
                book,
                has_local_file,
                is_evicted,
                conflict,
                pending_revert,
            }
        })
        .collect();

    Ok(LibraryStateResponse {
        books,
        shelves: catalog.shelves,
        bookmarks: catalog.bookmarks,
        reading_sessions: catalog.reading_sessions,
        web_sources: catalog.web_sources,
        local_prefs,
        sync_status,
    })
}

#[tauri::command]
pub fn import_book_file(
    state: State<'_, AppState>,
    path: String,
    suggested_title: Option<String>,
) -> Result<ImportBookResult, String> {
    let bytes = std::fs::read(&path)
        .map_err(|e| format!("Impossible de lire le fichier '{path}': {e}"))?;
    let filename = Path::new(&path)
        .file_name()
        .and_then(|s| s.to_str())
        .map(|s| s.to_string());
    import_book_internal(&state, bytes, filename, suggested_title, false)
}

#[tauri::command]
pub fn import_book_bytes(
    state: State<'_, AppState>,
    bytes: Vec<u8>,
    filename: Option<String>,
    suggested_title: Option<String>,
) -> Result<ImportBookResult, String> {
    import_book_internal(&state, bytes, filename, suggested_title, false)
}

#[tauri::command]
pub fn confirm_duplicate_import(
    state: State<'_, AppState>,
    sha256: String,
    suggested_title: Option<String>,
) -> Result<Book, String> {
    let key = sha256.trim().to_ascii_lowercase();
    let entry = state
        .pending_duplicates
        .lock()
        .unwrap()
        .remove(&key)
        .ok_or_else(|| "Aucun import en attente pour ce doublon".to_string())?;

    let title_override = suggested_title.or(entry.suggested_title);
    match import_book_internal(&state, entry.bytes, entry.filename_hint, title_override, true)? {
        ImportBookResult::Imported { book } => Ok(book),
        ImportBookResult::DuplicateDetected { .. } => {
            Err("Erreur interne lors de la confirmation du doublon".into())
        }
    }
}

fn import_book_internal(
    state: &AppState,
    bytes: Vec<u8>,
    filename: Option<String>,
    suggested_title: Option<String>,
    allow_duplicate: bool,
) -> Result<ImportBookResult, String> {
    let result = state
        .vault
        .import_book_bytes(
            &bytes,
            filename.as_deref(),
            suggested_title.as_deref(),
            allow_duplicate,
        )
        .map_err(err_str)?;

    match &result {
        ImportBookResult::Imported { book } => {
            let _ = state.sync_engine.mark_book_imported_or_metadata_changed(book);
        }
        ImportBookResult::DuplicateDetected { sha256, .. } => {
            state.pending_duplicates.lock().unwrap().insert(
                sha256.to_ascii_lowercase(),
                PendingDuplicateEntry {
                    bytes,
                    filename_hint: filename,
                    suggested_title,
                },
            );
        }
    }

    Ok(result)
}

#[tauri::command]
pub fn get_book_bytes(state: State<'_, AppState>, book_id: String) -> Result<Vec<u8>, String> {
    state.vault.load_book_bytes(&book_id).map_err(err_str)
}

#[tauri::command]
pub fn get_book_thumbnail(
    state: State<'_, AppState>,
    book_id: String,
) -> Result<Option<String>, String> {
    let bytes = state.vault.load_thumbnail(&book_id).map_err(err_str)?;
    Ok(bytes.map(|b| {
        let mime = if b.starts_with(&[0xFF, 0xD8, 0xFF]) {
            "image/jpeg"
        } else if b.starts_with(b"RIFF") {
            "image/webp"
        } else {
            "image/png"
        };
        format!("data:{mime};base64,{}", BASE64_STANDARD.encode(&b))
    }))
}

#[tauri::command]
pub fn save_book_thumbnail(
    state: State<'_, AppState>,
    book_id: String,
    bytes: Vec<u8>,
) -> Result<(), String> {
    state
        .vault
        .save_thumbnail(&book_id, &bytes)
        .map_err(err_str)?;
    let catalog = state.vault.load_catalog().map_err(err_str)?;
    if let Some(book) = catalog
        .books
        .iter()
        .find(|b| b.id.eq_ignore_ascii_case(&book_id))
    {
        let _ = state.sync_engine.mark_book_imported_or_metadata_changed(book);
    }
    Ok(())
}

// ============================================================================
// EPUB Reader Commands
// ============================================================================

#[tauri::command]
pub fn parse_epub_book(
    state: State<'_, AppState>,
    book_id: String,
) -> Result<ParsedEpubPackage, String> {
    let bytes = state.vault.load_book_bytes(&book_id).map_err(err_str)?;
    parse_epub_package(&bytes).map_err(err_str)
}

#[tauri::command]
pub fn get_epub_chapter(
    state: State<'_, AppState>,
    book_id: String,
    chapter_index: usize,
) -> Result<SanitizedEpubChapter, String> {
    let bytes = state.vault.load_book_bytes(&book_id).map_err(err_str)?;
    load_sanitized_chapter(&bytes, chapter_index).map_err(err_str)
}

#[tauri::command]
pub fn search_epub_book(
    state: State<'_, AppState>,
    book_id: String,
    query: String,
) -> Result<Vec<EpubSearchMatch>, String> {
    let bytes = state.vault.load_book_bytes(&book_id).map_err(err_str)?;
    search_epub(&bytes, &query).map_err(err_str)
}

// ============================================================================
// Metadata, Progress, Shelves, Bookmarks & Sessions Commands
// ============================================================================

#[tauri::command]
pub fn update_book_metadata(
    state: State<'_, AppState>,
    book_id: String,
    title: String,
    author: Option<String>,
    page_count: Option<i32>,
) -> Result<Book, String> {
    let updated = state
        .vault
        .update_book_metadata(&book_id, title, author, page_count)
        .map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_book_imported_or_metadata_changed(&updated);
    Ok(updated)
}

#[tauri::command]
pub fn update_book_local_overrides(
    state: State<'_, AppState>,
    book_id: String,
    preferred_theme: Option<ReadingTheme>,
    auto_crop_margins: Option<bool>,
    prefers_reflow_mode: Option<bool>,
) -> Result<Book, String> {
    // Strictly local-only: NEVER marks sync dirty!
    state
        .vault
        .update_book_local_reader_overrides(
            &book_id,
            preferred_theme,
            auto_crop_margins,
            prefers_reflow_mode,
        )
        .map_err(err_str)
}

#[tauri::command]
pub fn save_reading_progress(
    state: State<'_, AppState>,
    book_id: String,
    current_page_index: i32,
    current_chapter_index: i32,
    chapter_progress_fraction: f64,
    status: Option<ReadingStatus>,
) -> Result<Book, String> {
    let updated = state
        .vault
        .save_reading_progress(
            &book_id,
            current_page_index,
            current_chapter_index,
            chapter_progress_fraction,
            status,
        )
        .map_err(err_str)?;
    let _ = state.sync_engine.mark_book_progress_changed(&updated);
    Ok(updated)
}

#[tauri::command]
pub fn set_book_status(
    state: State<'_, AppState>,
    book_id: String,
    status: ReadingStatus,
) -> Result<Book, String> {
    let updated = state
        .vault
        .set_book_status(&book_id, status)
        .map_err(err_str)?;
    let _ = state.sync_engine.mark_book_progress_changed(&updated);
    Ok(updated)
}

#[tauri::command]
pub fn toggle_favorite(state: State<'_, AppState>, book_id: String) -> Result<Book, String> {
    let updated = state.vault.toggle_favorite(&book_id).map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_book_imported_or_metadata_changed(&updated);
    Ok(updated)
}

#[tauri::command]
pub fn set_book_shelves(
    state: State<'_, AppState>,
    book_id: String,
    shelf_ids: Vec<String>,
) -> Result<Book, String> {
    let updated = state
        .vault
        .set_book_shelves(&book_id, shelf_ids)
        .map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_book_imported_or_metadata_changed(&updated);
    Ok(updated)
}

#[tauri::command]
pub fn create_shelf(state: State<'_, AppState>, name: String) -> Result<Shelf, String> {
    let shelf = state.vault.create_shelf(&name).map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_entity_dirty(EntityType::Shelf, &shelf.id);
    Ok(shelf)
}

#[tauri::command]
pub fn rename_shelf(
    state: State<'_, AppState>,
    shelf_id: String,
    name: String,
) -> Result<Shelf, String> {
    let shelf = state
        .vault
        .rename_shelf(&shelf_id, &name)
        .map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_entity_dirty(EntityType::Shelf, &shelf.id);
    Ok(shelf)
}

#[tauri::command]
pub fn delete_shelf(state: State<'_, AppState>, shelf_id: String) -> Result<(), String> {
    let catalog = state.vault.load_catalog().map_err(err_str)?;
    let existing = catalog
        .shelves
        .into_iter()
        .find(|s| s.id.eq_ignore_ascii_case(&shelf_id));
    state.vault.delete_shelf(&shelf_id).map_err(err_str)?;
    if let Some(shelf) = existing {
        let _ = state.sync_engine.mark_shelf_deleted(shelf);
    }
    Ok(())
}

#[tauri::command]
pub fn toggle_bookmark(
    state: State<'_, AppState>,
    book_id: String,
    page_index: i32,
    excerpt: Option<String>,
    chapter_progress_fraction: Option<f64>,
    chapter_title: Option<String>,
) -> Result<ToggleBookmarkResponse, String> {
    let before = state.vault.load_catalog().map_err(err_str)?.bookmarks;
    let (added, removed_id) = state
        .vault
        .toggle_bookmark(
            &book_id,
            page_index,
            excerpt,
            chapter_progress_fraction,
            chapter_title,
        )
        .map_err(err_str)?;

    if let Some(ref bm) = added {
        let _ = state
            .sync_engine
            .mark_entity_dirty(EntityType::Bookmark, &bm.id);
    }
    if let Some(ref rid) = removed_id {
        if let Some(old_bm) = before.into_iter().find(|b| &b.id == rid) {
            let _ = state.sync_engine.mark_bookmark_deleted(old_bm);
        }
    }

    Ok(ToggleBookmarkResponse {
        added,
        removed_bookmark_id: removed_id,
    })
}

#[tauri::command]
pub fn delete_bookmark(state: State<'_, AppState>, bookmark_id: String) -> Result<bool, String> {
    let existing = state
        .vault
        .load_catalog()
        .map_err(err_str)?
        .bookmarks
        .into_iter()
        .find(|b| b.id.eq_ignore_ascii_case(&bookmark_id));
    let removed = state.vault.delete_bookmark(&bookmark_id).map_err(err_str)?;
    if removed {
        if let Some(bm) = existing {
            let _ = state.sync_engine.mark_bookmark_deleted(bm);
        }
    }
    Ok(removed)
}

#[tauri::command]
pub fn record_reading_session(
    state: State<'_, AppState>,
    book_id: String,
    started_at: String,
    ended_at: String,
    active_duration_seconds: f64,
) -> Result<ReadingSession, String> {
    let start = parse_iso8601_utc(&started_at)?;
    let end = parse_iso8601_utc(&ended_at)?;
    let session = state
        .vault
        .record_reading_session(&book_id, start, end, active_duration_seconds)
        .map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_entity_dirty(EntityType::ReadingSession, &session.id);
    Ok(session)
}

// ============================================================================
// Eviction & Deletion Commands
// ============================================================================

#[tauri::command]
pub fn evict_book_file(state: State<'_, AppState>, book_id: String) -> Result<(), String> {
    // Strictly local-only: emits NO sync change
    state.vault.evict_book_file(&book_id).map_err(err_str)
}

#[tauri::command]
pub async fn download_evicted_book(
    state: State<'_, AppState>,
    book_id: String,
) -> Result<(), String> {
    state
        .sync_engine
        .download_evicted_book(&book_id)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn delete_book_everywhere(
    state: State<'_, AppState>,
    book_id: String,
) -> Result<(), String> {
    let catalog = state.vault.load_catalog().map_err(err_str)?;
    let related_bookmarks: Vec<Bookmark> = catalog
        .bookmarks
        .into_iter()
        .filter(|bm| bm.book_id.eq_ignore_ascii_case(&book_id))
        .collect();

    if let Some(removed_book) = state
        .vault
        .delete_book_preserving_sessions(&book_id)
        .map_err(err_str)?
    {
        state
            .sync_engine
            .mark_book_deleted_everywhere(removed_book, related_bookmarks)
            .map_err(err_str)?;
        if state
            .sync_engine
            .get_status()
            .map(|s| s.is_configured)
            .unwrap_or(false)
        {
            let _ = state.sync_engine.sync_now().await;
        }
    }
    Ok(())
}

#[tauri::command]
pub fn delete_book_local_only(state: State<'_, AppState>, book_id: String) -> Result<(), String> {
    state
        .vault
        .delete_book_preserving_sessions(&book_id)
        .map_err(err_str)?;
    Ok(())
}

// ============================================================================
// Local Preferences Commands (Strictly Local-Only, Never Synced)
// ============================================================================

#[tauri::command]
pub fn get_local_prefs(state: State<'_, AppState>) -> Result<LocalPreferences, String> {
    state.vault.load_local_prefs().map_err(err_str)
}

#[tauri::command]
pub fn save_local_prefs(
    state: State<'_, AppState>,
    prefs: LocalPreferences,
) -> Result<LocalPreferences, String> {
    // Preserve server-managed evictedBookIDs if not intentionally cleared
    state.vault.save_local_prefs(&prefs).map_err(err_str)?;
    Ok(prefs)
}

// ============================================================================
// Web Sources, Internet Archive & Sandboxed Browser Commands
// ============================================================================

#[tauri::command]
pub fn get_web_sources(state: State<'_, AppState>) -> Result<WebSourcesListResponse, String> {
    let catalog = state.vault.load_catalog().map_err(err_str)?;
    Ok(WebSourcesListResponse {
        presets: recommended_french_sources(),
        custom_sources: catalog.web_sources,
    })
}

#[tauri::command]
pub fn add_web_source(
    state: State<'_, AppState>,
    name: String,
    base_url_string: String,
    allowed_hosts: Vec<String>,
) -> Result<WebSource, String> {
    let parsed = WebSourceURLValidator::validate_https_url(&base_url_string, None).map_err(err_str)?;
    let mut hosts = Vec::new();
    for h in allowed_hosts {
        hosts.extend(WebSourceURLValidator::parse_allowed_hosts_input(&h));
    }
    if hosts.is_empty() {
        if let Some(h) = parsed.host_str() {
            hosts.push(WebSourceURLValidator::normalize_host(h));
        }
    }
    // Verify base URL matches its own allowed hosts
    WebSourceURLValidator::validate_https_url(parsed.as_str(), Some(&hosts)).map_err(err_str)?;

    let source = WebSource {
        id: new_uuid(),
        name: name.trim().to_string(),
        base_url_string: parsed.to_string(),
        allowed_hosts: hosts,
        is_enabled: true,
        is_built_in: false,
        created_at: Utc::now(),
    };
    let saved = state.vault.add_web_source(source).map_err(err_str)?;
    let _ = state
        .sync_engine
        .mark_entity_dirty(EntityType::WebSource, &saved.id);
    Ok(saved)
}

#[tauri::command]
pub fn delete_web_source(state: State<'_, AppState>, source_id: String) -> Result<bool, String> {
    let existing = state
        .vault
        .load_catalog()
        .map_err(err_str)?
        .web_sources
        .into_iter()
        .find(|w| w.id.eq_ignore_ascii_case(&source_id));
    let removed = state.vault.delete_web_source(&source_id).map_err(err_str)?;
    if removed {
        if let Some(ws) = existing {
            let _ = state.sync_engine.mark_web_source_deleted(ws);
        }
    }
    Ok(removed)
}

#[tauri::command]
pub async fn search_internet_archive(
    query: String,
    french_only: bool,
    rows: Option<usize>,
) -> Result<Vec<WebBookSearchResult>, String> {
    InternetArchiveConnector::search(&query, french_only, rows.unwrap_or(20))
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn resolve_internet_archive_options(
    identifier: String,
) -> Result<Vec<WebBookDownloadOption>, String> {
    InternetArchiveConnector::resolve_download_options(&identifier)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn download_from_https_url(
    state: State<'_, AppState>,
    url: String,
    allowed_hosts: Option<Vec<String>>,
    suggested_title: Option<String>,
) -> Result<ImportBookResult, String> {
    let (bytes, _format, filename) =
        download_book_from_https_url(&url, allowed_hosts.as_deref())
            .await
            .map_err(err_str)?;
    import_book_internal(&state, bytes, Some(filename), suggested_title, false)
}

#[tauri::command]
pub fn open_sandboxed_source_browser(
    app: AppHandle,
    state: State<'_, AppState>,
    source_id: String,
    url: Option<String>,
) -> Result<(), String> {
    let presets = recommended_french_sources();
    let catalog = state.vault.load_catalog().map_err(err_str)?;

    let (title, default_url, allowed_hosts) = if let Some(preset) =
        presets.into_iter().find(|p| p.id == source_id)
    {
        (preset.name, preset.base_url_string, preset.allowed_hosts)
    } else if let Some(custom) = catalog
        .web_sources
        .into_iter()
        .find(|w| w.id.eq_ignore_ascii_case(&source_id))
    {
        (custom.name, custom.base_url_string, custom.allowed_hosts)
    } else {
        return Err(format!("Source web introuvable: {source_id}"));
    };

    let target_str = url
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(&default_url);

    let validated_start =
        WebSourceURLValidator::validate_https_url(target_str, Some(&allowed_hosts))
            .map_err(err_str)?;

    let label = format!("source-browser-{}", new_uuid().replace('-', ""));
    let allowed_for_nav = allowed_hosts.clone();
    let app_for_nav = app.clone();

    WebviewWindowBuilder::new(&app, label, WebviewUrl::External(validated_start))
        .title(format!("Liseuse — {title} (Navigation isolée)"))
        .inner_size(1040.0, 760.0)
        .incognito(true)
        .on_navigation(move |nav_url| {
            // Strictly enforce HTTPS + public IP + allowedHosts on every navigation
            if WebSourceURLValidator::validate_https_url(nav_url.as_str(), Some(&allowed_for_nav))
                .is_err()
            {
                return false;
            }
            // Intercept direct PDF / EPUB downloads and hand off to main app for vault import
            if is_likely_book_download_url(nav_url) {
                let _ = app_for_nav.emit(
                    "liseuse://source-download-requested",
                    SourceDownloadRequestedEvent {
                        url: nav_url.to_string(),
                        allowed_hosts: allowed_for_nav.clone(),
                    },
                );
                return false;
            }
            true
        })
        .build()
        .map_err(|e| format!("Impossible d'ouvrir le navigateur isolé : {e}"))?;

    Ok(())
}

// ============================================================================
// Sync Commands
// ============================================================================

#[tauri::command]
pub fn generate_sync_secret_key_cmd() -> String {
    generate_sync_secret_key()
}

#[tauri::command]
pub fn get_sync_status(state: State<'_, AppState>) -> Result<SyncStatusSummary, String> {
    state.sync_engine.get_status().map_err(err_str)
}

#[tauri::command]
pub async fn setup_sync(
    state: State<'_, AppState>,
    server_url: String,
    access_token: String,
    sync_secret_key: String,
    device_name: Option<String>,
) -> Result<SyncStatusSummary, String> {
    state
        .sync_engine
        .setup_sync(&server_url, &access_token, &sync_secret_key, device_name)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn pair_from_uri(
    state: State<'_, AppState>,
    uri: String,
    device_name: Option<String>,
) -> Result<SyncStatusSummary, String> {
    state
        .sync_engine
        .pair_from_uri(&uri, device_name)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub fn get_pairing_bundle(state: State<'_, AppState>) -> Result<PairingBundleResponse, String> {
    state.sync_engine.get_pairing_bundle().map_err(err_str)
}

#[tauri::command]
pub async fn sync_now(state: State<'_, AppState>) -> Result<SyncStatusSummary, String> {
    state.sync_engine.sync_now().await.map_err(err_str)
}

#[tauri::command]
pub fn disconnect_sync(state: State<'_, AppState>) -> Result<(), String> {
    state.sync_engine.disconnect_sync().map_err(err_str)
}

#[tauri::command]
pub async fn reset_remote_vault(
    state: State<'_, AppState>,
    new_sync_secret_key: Option<String>,
) -> Result<SyncStatusSummary, String> {
    state
        .sync_engine
        .reset_remote_vault(new_sync_secret_key)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn revert_remote_jump(
    state: State<'_, AppState>,
    book_id: String,
) -> Result<Book, String> {
    state
        .sync_engine
        .revert_remote_jump(&book_id)
        .await
        .map_err(err_str)
}

#[tauri::command]
pub async fn resolve_reading_conflict(
    state: State<'_, AppState>,
    book_id: String,
    choice: ConflictResolutionChoice,
) -> Result<Book, String> {
    state
        .sync_engine
        .resolve_reading_conflict(&book_id, choice)
        .await
        .map_err(err_str)
}
