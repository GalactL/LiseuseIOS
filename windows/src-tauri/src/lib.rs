pub mod commands;
pub mod crypto;
pub mod epub;
pub mod models;
pub mod sync_engine;
pub mod vault;
pub mod web_sources;

use commands::AppState;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use sync_engine::{HttpsSyncTransport, SyncEngine, WindowsKeyringSyncCredentialStore};
use vault::{EncryptedVault, WindowsKeyringMasterKeyProvider};

pub fn build_app_state() -> Result<AppState, String> {
    let vault_root = EncryptedVault::default_root_dir();
    let key_provider = Arc::new(WindowsKeyringMasterKeyProvider);
    let vault = Arc::new(
        EncryptedVault::open(vault_root, key_provider)
            .map_err(|e| format!("Échec d'ouverture du coffre local : {e}"))?,
    );
    let creds_store = Arc::new(WindowsKeyringSyncCredentialStore);
    let transport = Arc::new(
        HttpsSyncTransport::new()
            .map_err(|e| format!("Échec d'initialisation du client HTTPS : {e}"))?,
    );
    let sync_engine = Arc::new(SyncEngine::new(vault.clone(), creds_store, transport));
    Ok(AppState {
        vault,
        sync_engine,
        pending_duplicates: Mutex::new(HashMap::new()),
    })
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let app_state = build_app_state().expect("Impossible d'initialiser Liseuse");

    tauri::Builder::default()
        .manage(app_state)
        .invoke_handler(tauri::generate_handler![
            commands::get_library_state,
            commands::import_book_file,
            commands::import_book_bytes,
            commands::confirm_duplicate_import,
            commands::get_book_bytes,
            commands::get_book_thumbnail,
            commands::save_book_thumbnail,
            commands::parse_epub_book,
            commands::get_epub_chapter,
            commands::search_epub_book,
            commands::update_book_metadata,
            commands::update_book_local_overrides,
            commands::save_reading_progress,
            commands::set_book_status,
            commands::toggle_favorite,
            commands::set_book_shelves,
            commands::create_shelf,
            commands::rename_shelf,
            commands::delete_shelf,
            commands::toggle_bookmark,
            commands::delete_bookmark,
            commands::record_reading_session,
            commands::evict_book_file,
            commands::download_evicted_book,
            commands::delete_book_everywhere,
            commands::delete_book_local_only,
            commands::get_local_prefs,
            commands::save_local_prefs,
            commands::get_web_sources,
            commands::add_web_source,
            commands::delete_web_source,
            commands::search_internet_archive,
            commands::resolve_internet_archive_options,
            commands::download_from_https_url,
            commands::open_sandboxed_source_browser,
            commands::generate_sync_secret_key_cmd,
            commands::get_sync_status,
            commands::setup_sync,
            commands::pair_from_uri,
            commands::get_pairing_bundle,
            commands::sync_now,
            commands::disconnect_sync,
            commands::reset_remote_vault,
            commands::revert_remote_jump,
            commands::resolve_reading_conflict,
        ])
        .run(tauri::generate_context!())
        .expect("Erreur lors de l'exécution de l'application Liseuse");
}
