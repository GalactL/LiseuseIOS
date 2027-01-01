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
use std::io::Read;
use std::path::{Component, Path, Prefix};
use std::sync::{Arc, Mutex};
use tauri::{
    webview::NewWindowResponse, AppHandle, Emitter, Manager, State, WebviewUrl,
    WebviewWindowBuilder,
};

pub const MAX_IMPORT_BYTES: u64 = 250 * 1024 * 1024;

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
    pub can_evict: bool,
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
            let can_evict = has_local_file
                && !is_evicted
                && state.sync_engine.can_evict_book_in_state(
                    &sync_state,
                    sync_status.is_configured,
                    &book.id,
                );
            let conflict = sync_state.conflicts.get(&book.id).cloned();
            let pending_revert = sync_state.pending_reverts.get(&book.id).cloned();
            BookView {
                book,
                has_local_file,
                is_evicted,
                can_evict,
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

pub fn validate_local_import_path(raw_path: &str) -> Result<&Path, String> {
    let trimmed = raw_path.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return Err("Chemin de fichier invalide".into());
    }
    // Reject UNC network shares and Win32/NT device namespace paths before any filesystem syscall
    // (prevents SMB NTLMv2 credential leaks and device-path reads).
    if trimmed.starts_with("\\\\")
        || trimmed.starts_with("//")
        || trimmed.starts_with("\\??\\")
    {
        return Err(
            "Les chemins réseau (UNC) et les périphériques système ne sont pas autorisés".into(),
        );
    }
    let path = Path::new(trimmed);
    if let Some(Component::Prefix(prefix_comp)) = path.components().next() {
        match prefix_comp.kind() {
            Prefix::UNC(..)
            | Prefix::VerbatimUNC(..)
            | Prefix::DeviceNS(..)
            | Prefix::Verbatim(..)
            | Prefix::VerbatimDisk(..) => {
                return Err(
                    "Les chemins réseau (UNC) et les périphériques système ne sont pas autorisés"
                        .into(),
                );
            }
            Prefix::Disk(_) => {}
        }
    }
    Ok(path)
}

pub fn read_local_import_file_bounded(raw_path: &str, max_bytes: u64) -> Result<Vec<u8>, String> {
    let path = validate_local_import_path(raw_path)?;
    let meta = std::fs::metadata(path)
        .map_err(|e| format!("Impossible d'accéder au fichier '{raw_path}': {e}"))?;
    if !meta.is_file() {
        return Err("Le chemin sélectionné n'est pas un fichier standard".into());
    }
    if meta.len() == 0 {
        return Err("Le fichier sélectionné est vide".into());
    }
    if meta.len() > max_bytes {
        return Err(
            "Le fichier dépasse la taille maximale autorisée (250 Mo)".into(),
        );
    }
    let file = std::fs::File::open(path)
        .map_err(|e| format!("Impossible d'ouvrir le fichier '{raw_path}': {e}"))?;
    let mut bytes = Vec::with_capacity((meta.len() as usize).min(4 * 1024 * 1024));
    let mut limited = file.take(max_bytes.saturating_add(1));
    limited
        .read_to_end(&mut bytes)
        .map_err(|e| format!("Impossible de lire le fichier '{raw_path}': {e}"))?;
    if (bytes.len() as u64) > max_bytes {
        return Err(
            "Le fichier dépasse la taille maximale autorisée (250 Mo)".into(),
        );
    }
    Ok(bytes)
}

#[tauri::command]
pub fn import_book_file(
    state: State<'_, AppState>,
    path: String,
    suggested_title: Option<String>,
) -> Result<ImportBookResult, String> {
    let bytes = read_local_import_file_bounded(&path, MAX_IMPORT_BYTES)?;
    let filename = Path::new(path.trim())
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

pub fn evict_book_file_checked(state: &AppState, book_id: &str) -> Result<(), String> {
    let can_evict = state.sync_engine.can_evict_book(book_id).map_err(err_str)?;
    if !can_evict {
        return Err(
            "Impossible de libérer l'espace : ce livre n'a pas encore été synchronisé sur votre serveur. Synchronisez d'abord votre bibliothèque."
                .into(),
        );
    }
    // Strictly local-only: emits NO sync change
    state.vault.evict_book_file(book_id).map_err(err_str)
}

#[tauri::command]
pub fn evict_book_file(state: State<'_, AppState>, book_id: String) -> Result<(), String> {
    evict_book_file_checked(&state, &book_id)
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
    // Atomically preserve eviction-managed evictedBookIDs under EncryptedVault::io_lock
    state.vault.save_ui_local_prefs(&prefs).map_err(err_str)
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

pub fn build_validated_web_source(
    name: String,
    base_url_string: String,
    allowed_hosts: Vec<String>,
) -> Result<WebSource, String> {
    let trimmed_name = name.trim();
    if trimmed_name.is_empty() {
        return Err("Le nom de la source web ne peut pas être vide".into());
    }

    let parsed = WebSourceURLValidator::validate_web_source_base_url(&base_url_string, None)
        .map_err(err_str)?;
    let mut hosts = Vec::new();
    for h in allowed_hosts {
        hosts.extend(WebSourceURLValidator::parse_allowed_hosts_input(&h));
    }
    if hosts.is_empty() {
        if let Some(h) = parsed.host_str() {
            hosts.push(WebSourceURLValidator::normalize_host(h));
        }
    }
    // Verify base URL matches its own allowed hosts and schema/v1.json constraints
    WebSourceURLValidator::validate_web_source_base_url(parsed.as_str(), Some(&hosts))
        .map_err(err_str)?;

    Ok(WebSource {
        id: new_uuid(),
        name: trimmed_name.to_string(),
        base_url_string: parsed.to_string(),
        allowed_hosts: hosts,
        is_enabled: true,
        is_built_in: false,
        created_at: Utc::now(),
    })
}

#[tauri::command]
pub fn add_web_source(
    state: State<'_, AppState>,
    name: String,
    base_url_string: String,
    allowed_hosts: Vec<String>,
) -> Result<WebSource, String> {
    let source = build_validated_web_source(name, base_url_string, allowed_hosts)?;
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
    let allowed_for_popup = allowed_hosts.clone();
    let app_for_popup = app.clone();
    let label_for_popup = label.clone();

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
        .on_new_window(move |new_url, _features| {
            // Deny ALL unguarded popups so target="_blank" / window.open can NEVER escape
            // incognito(true) + allowedHosts. Allowed-host book links trigger download;
            // allowed-host pages navigate in-place within the same sandboxed window.
            if let Ok(validated) = WebSourceURLValidator::validate_https_url(
                new_url.as_str(),
                Some(&allowed_for_popup),
            ) {
                if is_likely_book_download_url(&validated) {
                    let _ = app_for_popup.emit(
                        "liseuse://source-download-requested",
                        SourceDownloadRequestedEvent {
                            url: validated.to_string(),
                            allowed_hosts: allowed_for_popup.clone(),
                        },
                    );
                } else if let Some(win) = app_for_popup.get_webview_window(&label_for_popup) {
                    let _ = win.navigate(validated);
                }
            }
            NewWindowResponse::Deny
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::{AppAppearanceMode, BookFormat};
    use crate::sync_engine::{
        BlobPutResponse, ChangeAcceptedItem, ChangeLogItem, ChangesGetResponse, ChangesPostRequest,
        ChangesPostResponse, InMemorySyncCredentialStore, SyncTransport, TransportError,
        VaultPutRequest, VaultResponse,
    };
    use crate::vault::InMemoryMasterKeyProvider;
    use async_trait::async_trait;
    use std::collections::HashSet;
    use tempfile::TempDir;

    #[derive(Default)]
    struct TestServerState {
        vault: Option<VaultResponse>,
        changes: Vec<ChangeLogItem>,
        blobs: HashMap<String, Vec<u8>>,
        seen_changes: HashSet<String>,
    }

    #[derive(Clone, Default)]
    struct TestTransport(Arc<Mutex<TestServerState>>);

    #[async_trait]
    impl SyncTransport for TestTransport {
        async fn get_vault(&self, _: &str, _: &str) -> Result<Option<VaultResponse>, TransportError> {
            Ok(self.0.lock().unwrap().vault.clone())
        }

        async fn put_vault(
            &self,
            _: &str,
            _: &str,
            req: &VaultPutRequest,
        ) -> Result<VaultResponse, TransportError> {
            let resp = VaultResponse {
                protocol_version: req.protocol_version,
                vault_id: req.vault_id.clone(),
                vault_salt_base64: req.vault_salt_base64.clone(),
                kdf: req.kdf.clone(),
                sentinel_ciphertext_base64: req.sentinel_ciphertext_base64.clone(),
                created_at: Utc::now(),
            };
            self.0.lock().unwrap().vault = Some(resp.clone());
            Ok(resp)
        }

        async fn delete_vault(&self, _: &str, _: &str) -> Result<(), TransportError> {
            let mut g = self.0.lock().unwrap();
            g.vault = None;
            g.changes.clear();
            g.blobs.clear();
            g.seen_changes.clear();
            Ok(())
        }

        async fn get_changes(
            &self,
            _: &str,
            _: &str,
            since: i64,
            limit: usize,
        ) -> Result<ChangesGetResponse, TransportError> {
            let g = self.0.lock().unwrap();
            let matching: Vec<_> = g
                .changes
                .iter()
                .filter(|c| c.seq > since)
                .cloned()
                .collect();
            let has_more = matching.len() > limit;
            let page = matching.into_iter().take(limit).collect();
            let latest_seq = g.changes.last().map(|c| c.seq).unwrap_or(0);
            Ok(ChangesGetResponse {
                changes: page,
                latest_seq,
                has_more,
            })
        }

        async fn post_changes(
            &self,
            _: &str,
            _: &str,
            req: &ChangesPostRequest,
        ) -> Result<ChangesPostResponse, TransportError> {
            let mut g = self.0.lock().unwrap();
            let mut accepted = Vec::new();
            for c in &req.changes {
                if g.seen_changes.insert(c.change_id.clone()) {
                    let seq = (g.changes.len() as i64) + 1;
                    g.changes.push(ChangeLogItem {
                        seq,
                        change_id: c.change_id.clone(),
                        device_id: c.device_id.clone(),
                        entity_type: c.entity_type,
                        entity_id: c.entity_id.clone(),
                        ciphertext_base64: c.ciphertext_base64.clone(),
                        created_at: Utc::now(),
                    });
                    accepted.push(ChangeAcceptedItem {
                        change_id: c.change_id.clone(),
                        seq,
                    });
                }
            }
            let latest_seq = g.changes.last().map(|c| c.seq).unwrap_or(0);
            Ok(ChangesPostResponse {
                accepted,
                latest_seq,
            })
        }

        async fn head_blob(&self, _: &str, _: &str, blob_id: &str) -> Result<bool, TransportError> {
            Ok(self.0.lock().unwrap().blobs.contains_key(blob_id))
        }

        async fn put_blob(
            &self,
            _: &str,
            _: &str,
            blob_id: &str,
            ciphertext: Vec<u8>,
            ciphertext_sha256: &str,
        ) -> Result<BlobPutResponse, TransportError> {
            let len = ciphertext.len();
            self.0
                .lock()
                .unwrap()
                .blobs
                .insert(blob_id.to_string(), ciphertext);
            Ok(BlobPutResponse {
                blob_id: blob_id.to_string(),
                size_bytes: len,
                ciphertext_sha256: ciphertext_sha256.to_string(),
            })
        }

        async fn get_blob(&self, _: &str, _: &str, blob_id: &str) -> Result<Vec<u8>, TransportError> {
            self.0
                .lock()
                .unwrap()
                .blobs
                .get(blob_id)
                .cloned()
                .ok_or_else(|| TransportError::Network("not found".into()))
        }
    }

    fn make_app_state(transport: TestTransport) -> (TempDir, AppState) {
        let dir = TempDir::new().unwrap();
        let kp = Arc::new(InMemoryMasterKeyProvider::new());
        let vault = Arc::new(EncryptedVault::open(dir.path().to_path_buf(), kp).unwrap());
        let creds = Arc::new(InMemorySyncCredentialStore::new());
        let sync_engine = Arc::new(
            SyncEngine::new(vault.clone(), creds, Arc::new(transport)).with_fast_test_kdf(1_000),
        );
        let state = AppState {
            vault,
            sync_engine,
            pending_duplicates: Mutex::new(HashMap::new()),
        };
        (dir, state)
    }

    #[test]
    fn unc_and_device_paths_and_oversize_files_are_rejected_before_read() {
        let bad_paths = [
            r"\\attacker.example\share\book.pdf",
            "//attacker.example/share/book.pdf",
            r"\\?\C:\Windows\System32\drivers\etc\hosts",
            r"\\.\PhysicalDrive0",
            r"\??\C:\book.pdf",
            "",
            "   ",
        ];
        for p in bad_paths {
            assert!(
                validate_local_import_path(p).is_err(),
                "expected path to be rejected: {p}"
            );
        }

        let dir = TempDir::new().unwrap();
        // Directory rejected
        assert!(read_local_import_file_bounded(dir.path().to_str().unwrap(), 1024).is_err());

        // Oversize file rejected before full allocation
        let big_file = dir.path().join("big.pdf");
        std::fs::write(&big_file, vec![b'A'; 2048]).unwrap();
        assert!(read_local_import_file_bounded(big_file.to_str().unwrap(), 1024).is_err());

        // Normal file within limit succeeds
        let ok_file = dir.path().join("ok.pdf");
        std::fs::write(&ok_file, b"%PDF-1.4\n%%EOF\n").unwrap();
        let bytes = read_local_import_file_bounded(ok_file.to_str().unwrap(), 1024).unwrap();
        assert!(bytes.starts_with(b"%PDF-1.4"));
    }

    #[test]
    fn add_web_source_rejects_fragments_blank_names_and_bad_lengths() {
        // Blank/whitespace name rejected
        assert!(build_validated_web_source(
            "   ".into(),
            "https://gallica.bnf.fr".into(),
            vec!["gallica.bnf.fr".into()]
        )
        .is_err());

        // '#' fragment rejected
        assert!(build_validated_web_source(
            "Gallica".into(),
            "https://gallica.bnf.fr/#top".into(),
            vec!["gallica.bnf.fr".into()]
        )
        .is_err());

        // URL > 2048 rejected
        let long_url = format!("https://gallica.bnf.fr/{}", "x".repeat(2040));
        assert!(build_validated_web_source(
            "Gallica".into(),
            long_url,
            vec!["gallica.bnf.fr".into()]
        )
        .is_err());

        // Valid custom source accepted and trimmed
        let ws = build_validated_web_source(
            "  Gallica Perso  ".into(),
            "https://gallica.bnf.fr/catalogue?q=hugo".into(),
            vec!["gallica.bnf.fr".into()],
        )
        .unwrap();
        assert_eq!(ws.name, "Gallica Perso");
        assert!(!ws.base_url_string.contains('#'));
    }

    #[tokio::test]
    async fn unsynced_book_eviction_guard_and_save_local_prefs_evicted_ids_preservation() {
        let transport = TestTransport::default();
        let (_dir, state) = make_app_state(transport);

        let pdf = b"%PDF-1.4\n1 0 obj << /Type /Page >> endobj\n%%EOF\n".to_vec();
        let book = match import_book_internal(&state, pdf, Some("roman.pdf".into()), Some("Roman".into()), false).unwrap() {
            ImportBookResult::Imported { book } => book,
            _ => panic!("expected Imported"),
        };

        // Before sync is configured/pushed -> canEvict is false and evict_book_file MUST fail!
        assert!(!state.sync_engine.can_evict_book(&book.id).unwrap());
        let err = evict_book_file_checked(&state, &book.id).unwrap_err();
        assert!(err.contains("synchronisé"));
        assert!(state.vault.has_local_book_file(&book.id, BookFormat::Pdf));

        // Configure sync & push -> remote blob is now confirmed -> canEvict becomes true!
        state
            .sync_engine
            .setup_sync("https://sync.example.com", "tok", "sec", Some("PC".into()))
            .await
            .unwrap();
        assert!(state.sync_engine.can_evict_book(&book.id).unwrap());

        // Eviction now succeeds!
        evict_book_file_checked(&state, &book.id).unwrap();
        assert!(!state.vault.has_local_book_file(&book.id, BookFormat::Pdf));
        assert!(state.vault.is_book_evicted(&book.id).unwrap());

        // Saving UI local preferences with empty evictedBookIDs MUST preserve evictedBookIDs!
        let mut ui_prefs = LocalPreferences::default();
        ui_prefs.appearance.mode = AppAppearanceMode::Dark;
        let saved = state.vault.save_ui_local_prefs(&ui_prefs).unwrap();
        assert!(saved.evicted_book_ids.contains(&book.id));
        assert!(state.vault.is_book_evicted(&book.id).unwrap());
    }
}
