use crate::crypto::{
    aead_open, aead_seal, decode_base64_standard_strict, encode_base64_standard,
    generate_random_bytes, sha256_hex, AES_KEY_LEN,
};
use crate::epub::{has_zip_header, parse_epub_summary};
use crate::models::{
    new_uuid, normalize_uuid, Book, BookFormat, Bookmark, LibraryCatalog, LocalPreferences,
    ReadingSession, ReadingStatus, ReadingTheme, Shelf, WebSource,
};
use chrono::Utc;
use hmac::{Hmac, Mac};
use serde::{Deserialize, Serialize};
use sha2::Sha256;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use thiserror::Error;

const CATALOG_AAD: &[u8] = b"liseuse:v1:catalog";
const SYNC_STATE_AAD: &[u8] = b"liseuse:v1:sync-state";
const FINGERPRINT_DOMAIN: &[u8] = b"liseuse:local-vault:v1:fingerprint";
const KEYRING_SERVICE: &str = "com.galactl.liseuse.windows";
const KEYRING_VAULT_KEY_USER: &str = "local-vault-master-key";

type HmacSha256 = Hmac<Sha256>;

#[derive(Debug, Error)]
pub enum VaultError {
    #[error("Clé du coffre local introuvable ou invalide")]
    KeyMismatch,
    #[error("Erreur de trousseau Windows: {0}")]
    Keyring(String),
    #[error("Erreur d'entrée/sortie: {0}")]
    Io(String),
    #[error("Erreur de chiffrement du coffre: {0}")]
    Crypto(String),
    #[error("Erreur de sérialisation: {0}")]
    Serialization(String),
    #[error("Format de fichier non pris en charge (PDF ou EPUB requis)")]
    UnsupportedFormat,
    #[error("Fichier vide ou invalide")]
    InvalidBookFile(String),
    #[error("Livre introuvable: {0}")]
    NotFound(String),
    #[error("Fichier local absent (évincé de cet appareil)")]
    LocalFileEvicted,
    #[error("{0}")]
    InvalidInput(String),
}

pub trait MasterKeyProvider: Send + Sync {
    fn load_key(&self) -> Result<Option<[u8; AES_KEY_LEN]>, VaultError>;
    fn save_key(&self, key: &[u8; AES_KEY_LEN]) -> Result<(), VaultError>;
    fn delete_key(&self) -> Result<(), VaultError>;
}

pub struct WindowsKeyringMasterKeyProvider;

impl MasterKeyProvider for WindowsKeyringMasterKeyProvider {
    fn load_key(&self) -> Result<Option<[u8; AES_KEY_LEN]>, VaultError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_VAULT_KEY_USER)
            .map_err(|e| VaultError::Keyring(e.to_string()))?;
        match entry.get_password() {
            Ok(b64) => {
                let bytes = decode_base64_standard_strict(b64.trim())
                    .map_err(|_| VaultError::KeyMismatch)?;
                let key: [u8; AES_KEY_LEN] =
                    bytes.try_into().map_err(|_| VaultError::KeyMismatch)?;
                Ok(Some(key))
            }
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(e) => Err(VaultError::Keyring(e.to_string())),
        }
    }

    fn save_key(&self, key: &[u8; AES_KEY_LEN]) -> Result<(), VaultError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_VAULT_KEY_USER)
            .map_err(|e| VaultError::Keyring(e.to_string()))?;
        let b64 = encode_base64_standard(key);
        entry
            .set_password(&b64)
            .map_err(|e| VaultError::Keyring(e.to_string()))
    }

    fn delete_key(&self) -> Result<(), VaultError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_VAULT_KEY_USER)
            .map_err(|e| VaultError::Keyring(e.to_string()))?;
        match entry.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(e) => Err(VaultError::Keyring(e.to_string())),
        }
    }
}

#[derive(Default)]
pub struct InMemoryMasterKeyProvider {
    key: Mutex<Option<[u8; AES_KEY_LEN]>>,
}

impl InMemoryMasterKeyProvider {
    pub fn new() -> Self {
        Self {
            key: Mutex::new(None),
        }
    }

    pub fn with_key(key: [u8; AES_KEY_LEN]) -> Self {
        Self {
            key: Mutex::new(Some(key)),
        }
    }
}

impl MasterKeyProvider for InMemoryMasterKeyProvider {
    fn load_key(&self) -> Result<Option<[u8; AES_KEY_LEN]>, VaultError> {
        Ok(*self.key.lock().unwrap())
    }

    fn save_key(&self, key: &[u8; AES_KEY_LEN]) -> Result<(), VaultError> {
        *self.key.lock().unwrap() = Some(*key);
        Ok(())
    }

    fn delete_key(&self) -> Result<(), VaultError> {
        *self.key.lock().unwrap() = None;
        Ok(())
    }
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct VaultMeta {
    schema_version: u32,
    salt_base64: String,
    key_fingerprint_base64: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "outcome", rename_all = "camelCase")]
pub enum ImportBookResult {
    Imported {
        book: Book,
    },
    DuplicateDetected {
        existing_book: Book,
        sha256: String,
    },
}

pub struct EncryptedVault {
    root_dir: PathBuf,
    master_key: [u8; AES_KEY_LEN],
    io_lock: Mutex<()>,
}

impl EncryptedVault {
    pub fn default_root_dir() -> PathBuf {
        dirs::data_local_dir()
            .unwrap_or_else(std::env::temp_dir)
            .join("Liseuse")
            .join("Vault")
    }

    pub fn open(
        root_dir: PathBuf,
        key_provider: Arc<dyn MasterKeyProvider>,
    ) -> Result<Self, VaultError> {
        fs::create_dir_all(root_dir.join("pdfs")).map_err(|e| VaultError::Io(e.to_string()))?;
        fs::create_dir_all(root_dir.join("epubs")).map_err(|e| VaultError::Io(e.to_string()))?;
        fs::create_dir_all(root_dir.join("thumbnails"))
            .map_err(|e| VaultError::Io(e.to_string()))?;

        let meta_path = root_dir.join("vault-meta.json");
        let master_key = if meta_path.exists() {
            let raw = fs::read_to_string(&meta_path).map_err(|e| VaultError::Io(e.to_string()))?;
            let meta: VaultMeta =
                serde_json::from_str(&raw).map_err(|e| VaultError::Serialization(e.to_string()))?;
            let salt = decode_base64_standard_strict(&meta.salt_base64)
                .map_err(|_| VaultError::KeyMismatch)?;
            let expected_fp = decode_base64_standard_strict(&meta.key_fingerprint_base64)
                .map_err(|_| VaultError::KeyMismatch)?;
            let key = key_provider.load_key()?.ok_or(VaultError::KeyMismatch)?;
            let actual_fp = compute_key_fingerprint(&key, &salt);
            if actual_fp.as_slice() != expected_fp.as_slice() {
                return Err(VaultError::KeyMismatch);
            }
            key
        } else {
            let key = match key_provider.load_key()? {
                Some(existing) => existing,
                None => {
                    let generated = generate_random_bytes::<AES_KEY_LEN>();
                    key_provider.save_key(&generated)?;
                    generated
                }
            };
            let salt = generate_random_bytes::<32>();
            let fp = compute_key_fingerprint(&key, &salt);
            let meta = VaultMeta {
                schema_version: 1,
                salt_base64: encode_base64_standard(&salt),
                key_fingerprint_base64: encode_base64_standard(&fp),
            };
            let bytes =
                serde_json::to_vec_pretty(&meta).map_err(|e| VaultError::Serialization(e.to_string()))?;
            write_atomic(&meta_path, &bytes)?;
            key
        };

        Ok(Self {
            root_dir,
            master_key,
            io_lock: Mutex::new(()),
        })
    }

    pub fn root_dir(&self) -> &Path {
        &self.root_dir
    }

    fn catalog_path(&self) -> PathBuf {
        self.root_dir.join("catalog.enc")
    }

    fn sync_state_path(&self) -> PathBuf {
        self.root_dir.join("sync-state.enc")
    }

    fn local_prefs_path(&self) -> PathBuf {
        self.root_dir.join("local-prefs.json")
    }

    fn book_file_path(&self, book_id: &str, format: BookFormat) -> PathBuf {
        let dir = match format {
            BookFormat::Pdf => "pdfs",
            BookFormat::Epub => "epubs",
        };
        self.root_dir
            .join(dir)
            .join(format!("{}.enc", book_id.to_ascii_lowercase()))
    }

    fn thumbnail_path(&self, book_id: &str) -> PathBuf {
        self.root_dir
            .join("thumbnails")
            .join(format!("{}.enc", book_id.to_ascii_lowercase()))
    }

    fn book_aad(book_id: &str, format: BookFormat) -> Vec<u8> {
        let kind = match format {
            BookFormat::Pdf => "pdf",
            BookFormat::Epub => "epub",
        };
        format!("liseuse:v1:{kind}:{}", book_id.to_ascii_lowercase()).into_bytes()
    }

    fn thumbnail_aad(book_id: &str) -> Vec<u8> {
        format!("liseuse:v1:thumbnail:{}", book_id.to_ascii_lowercase()).into_bytes()
    }

    pub fn load_catalog(&self) -> Result<LibraryCatalog, VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        self.load_catalog_unlocked()
    }

    fn load_catalog_unlocked(&self) -> Result<LibraryCatalog, VaultError> {
        let path = self.catalog_path();
        if !path.exists() {
            return Ok(LibraryCatalog::default());
        }
        let sealed = fs::read(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        let plaintext = aead_open(&self.master_key, &sealed, CATALOG_AAD)
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        serde_json::from_slice(&plaintext).map_err(|e| VaultError::Serialization(e.to_string()))
    }

    pub fn save_catalog(&self, catalog: &LibraryCatalog) -> Result<(), VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        self.save_catalog_unlocked(catalog)
    }

    fn save_catalog_unlocked(&self, catalog: &LibraryCatalog) -> Result<(), VaultError> {
        let json =
            serde_json::to_vec(catalog).map_err(|e| VaultError::Serialization(e.to_string()))?;
        let sealed = aead_seal(&self.master_key, &json, CATALOG_AAD)
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&self.catalog_path(), &sealed)
    }

    pub fn load_local_prefs(&self) -> Result<LocalPreferences, VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        self.load_local_prefs_unlocked()
    }

    fn load_local_prefs_unlocked(&self) -> Result<LocalPreferences, VaultError> {
        let path = self.local_prefs_path();
        if !path.exists() {
            return Ok(LocalPreferences::default());
        }
        let raw = fs::read_to_string(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        serde_json::from_str(&raw).map_err(|e| VaultError::Serialization(e.to_string()))
    }

    pub fn save_local_prefs(&self, prefs: &LocalPreferences) -> Result<(), VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        self.save_local_prefs_unlocked(prefs)
    }

    /// Atomically updates UI/reader/eye-protection preferences while preserving
    /// the on-disk `evicted_book_ids` set under `self.io_lock`.
    pub fn save_ui_local_prefs(
        &self,
        prefs: &LocalPreferences,
    ) -> Result<LocalPreferences, VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        let existing = self.load_local_prefs_unlocked()?;
        let merged = LocalPreferences {
            appearance: prefs.appearance.clone(),
            eye_protection: prefs.eye_protection.clone(),
            reader_preferences: prefs.reader_preferences.clone(),
            evicted_book_ids: existing.evicted_book_ids,
        };
        self.save_local_prefs_unlocked(&merged)?;
        Ok(merged)
    }

    fn save_local_prefs_unlocked(&self, prefs: &LocalPreferences) -> Result<(), VaultError> {
        let bytes =
            serde_json::to_vec_pretty(prefs).map_err(|e| VaultError::Serialization(e.to_string()))?;
        write_atomic(&self.local_prefs_path(), &bytes)
    }

    pub fn load_sync_state_bytes(&self) -> Result<Option<Vec<u8>>, VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        let path = self.sync_state_path();
        if !path.exists() {
            return Ok(None);
        }
        let sealed = fs::read(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        let plain = aead_open(&self.master_key, &sealed, SYNC_STATE_AAD)
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        Ok(Some(plain))
    }

    pub fn save_sync_state_bytes(&self, plaintext: &[u8]) -> Result<(), VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        let sealed = aead_seal(&self.master_key, plaintext, SYNC_STATE_AAD)
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&self.sync_state_path(), &sealed)
    }

    pub fn clear_sync_state(&self) -> Result<(), VaultError> {
        let _guard = self.io_lock.lock().unwrap();
        let path = self.sync_state_path();
        if path.exists() {
            fs::remove_file(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        }
        Ok(())
    }

    pub fn has_local_book_file(&self, book_id: &str, format: BookFormat) -> bool {
        self.book_file_path(book_id, format).exists()
    }

    pub fn is_book_evicted(&self, book_id: &str) -> Result<bool, VaultError> {
        let prefs = self.load_local_prefs()?;
        Ok(prefs.evicted_book_ids.contains(&book_id.to_ascii_lowercase()))
    }

    pub fn import_book_bytes(
        &self,
        data: &[u8],
        filename_hint: Option<&str>,
        suggested_title: Option<&str>,
        allow_duplicate: bool,
    ) -> Result<ImportBookResult, VaultError> {
        if data.is_empty() {
            return Err(VaultError::InvalidBookFile("fichier vide".into()));
        }

        let format = detect_book_format(data, filename_hint)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;

        let (sha, title, author, page_count, cover_bytes) = match format {
            BookFormat::Pdf => {
                if !has_pdf_header(data) {
                    return Err(VaultError::InvalidBookFile("en-tête PDF manquant".into()));
                }
                let sha = sha256_hex(data);
                let estimated_pages = estimate_pdf_page_count(data);
                let resolved_title = resolve_title(None, suggested_title, filename_hint);
                (sha, resolved_title, None, estimated_pages, None)
            }
            BookFormat::Epub => {
                let summary = parse_epub_summary(data)
                    .map_err(|e| VaultError::InvalidBookFile(e.to_string()))?;
                let resolved_title =
                    resolve_title(summary.title.as_deref(), suggested_title, filename_hint);
                (
                    summary.sha256,
                    resolved_title,
                    summary.author,
                    summary.chapter_count,
                    summary.cover_image_bytes,
                )
            }
        };

        let existing = catalog
            .books
            .iter()
            .find(|b| b.sha256.eq_ignore_ascii_case(&sha))
            .cloned();

        if let Some(existing_book) = existing.as_ref() {
            if !allow_duplicate {
                return Ok(ImportBookResult::DuplicateDetected {
                    existing_book: existing_book.clone(),
                    sha256: sha,
                });
            }
        }

        let book_id = new_uuid();
        let book_path = self.book_file_path(&book_id, format);
        let thumb_path = self.thumbnail_path(&book_id);

        let sealed_book = aead_seal(&self.master_key, data, &Self::book_aad(&book_id, format))
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&book_path, &sealed_book)?;

        let mut has_thumbnail = false;
        if let Some(cover) = cover_bytes {
            let sealed_thumb =
                aead_seal(&self.master_key, &cover, &Self::thumbnail_aad(&book_id))
                    .map_err(|e| VaultError::Crypto(e.to_string()))?;
            if write_atomic(&thumb_path, &sealed_thumb).is_ok() {
                has_thumbnail = true;
            }
        }

        let book = Book {
            id: book_id.clone(),
            title,
            author,
            sha256: sha,
            file_size_bytes: data.len() as i64,
            format,
            page_count,
            current_page_index: 0,
            current_chapter_index: 0,
            chapter_progress_fraction: 0.0,
            status: ReadingStatus::ToRead,
            is_favorite: false,
            shelf_ids: Vec::new(),
            added_at: Utc::now(),
            last_opened_at: None,
            has_thumbnail,
            preferred_theme: None,
            auto_crop_margins: false,
            prefers_reflow_mode: false,
            is_intentional_duplicate: allow_duplicate && existing.is_some(),
        };

        catalog.books.push(book.clone());
        if let Err(e) = self.save_catalog_unlocked(&catalog) {
            let _ = fs::remove_file(&book_path);
            let _ = fs::remove_file(&thumb_path);
            return Err(e);
        }

        Ok(ImportBookResult::Imported { book })
    }

    pub fn load_book_bytes(&self, book_id: &str) -> Result<Vec<u8>, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;

        let path = self.book_file_path(&id, book.format);
        if !path.exists() {
            return Err(VaultError::LocalFileEvicted);
        }
        let sealed = fs::read(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        aead_open(&self.master_key, &sealed, &Self::book_aad(&id, book.format))
            .map_err(|e| VaultError::Crypto(e.to_string()))
    }

    pub fn store_book_bytes(
        &self,
        book_id: &str,
        format: BookFormat,
        plaintext: &[u8],
    ) -> Result<(), VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let sealed = aead_seal(&self.master_key, plaintext, &Self::book_aad(&id, format))
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&self.book_file_path(&id, format), &sealed)
    }

    pub fn save_thumbnail(&self, book_id: &str, image_bytes: &[u8]) -> Result<(), VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let sealed = aead_seal(&self.master_key, image_bytes, &Self::thumbnail_aad(&id))
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&self.thumbnail_path(&id), &sealed)?;

        let mut catalog = self.load_catalog_unlocked()?;
        if let Some(book) = catalog.books.iter_mut().find(|b| b.id == id) {
            if !book.has_thumbnail {
                book.has_thumbnail = true;
                self.save_catalog_unlocked(&catalog)?;
            }
        }
        Ok(())
    }

    pub fn load_thumbnail(&self, book_id: &str) -> Result<Option<Vec<u8>>, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let path = self.thumbnail_path(&id);
        if !path.exists() {
            return Ok(None);
        }
        let sealed = fs::read(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        let plain = aead_open(&self.master_key, &sealed, &Self::thumbnail_aad(&id))
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        Ok(Some(plain))
    }

    /// **Libérer l'espace sur cet appareil**:
    /// Deletes the encrypted book `.enc` file only; keeps catalog entry + local thumbnail;
    /// adds `book_id` to persistent `evictedBookIDs`.
    pub fn evict_book_file(&self, book_id: &str) -> Result<(), VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;

        let path = self.book_file_path(&id, book.format);
        if path.exists() {
            fs::remove_file(&path).map_err(|e| VaultError::Io(e.to_string()))?;
        }

        let mut prefs = self.load_local_prefs_unlocked()?;
        prefs.evicted_book_ids.insert(id);
        self.save_local_prefs_unlocked(&prefs)
    }

    /// Restores an evicted book's plaintext bytes to the encrypted vault and clears `evictedBookIDs`.
    pub fn restore_evicted_book_file(
        &self,
        book_id: &str,
        format: BookFormat,
        plaintext: &[u8],
    ) -> Result<(), VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let sealed = aead_seal(&self.master_key, plaintext, &Self::book_aad(&id, format))
            .map_err(|e| VaultError::Crypto(e.to_string()))?;
        write_atomic(&self.book_file_path(&id, format), &sealed)?;

        let mut prefs = self.load_local_prefs_unlocked()?;
        prefs.evicted_book_ids.remove(&id);
        self.save_local_prefs_unlocked(&prefs)
    }

    /// **Supprimer partout** (and local deletion):
    /// Removes local `.enc` book file + thumbnail, clears `evictedBookIDs`, removes book + bookmarks,
    /// and **PRESERVES** all `ReadingSession` rows so reading time and streaks remain accurate!
    pub fn delete_book_preserving_sessions(&self, book_id: &str) -> Result<Option<Book>, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;

        let removed = catalog
            .books
            .iter()
            .position(|b| b.id == id)
            .map(|idx| catalog.books.remove(idx));

        catalog.bookmarks.retain(|bm| bm.book_id != id);
        // NOTE: catalog.reading_sessions is intentionally preserved!
        self.save_catalog_unlocked(&catalog)?;

        for fmt in [BookFormat::Pdf, BookFormat::Epub] {
            let p = self.book_file_path(&id, fmt);
            if p.exists() {
                let _ = fs::remove_file(p);
            }
        }
        let tp = self.thumbnail_path(&id);
        if tp.exists() {
            let _ = fs::remove_file(tp);
        }

        let mut prefs = self.load_local_prefs_unlocked()?;
        if prefs.evicted_book_ids.remove(&id) {
            self.save_local_prefs_unlocked(&prefs)?;
        }

        Ok(removed)
    }

    pub fn update_book_metadata(
        &self,
        book_id: &str,
        title: String,
        author: Option<String>,
        page_count: Option<i32>,
    ) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;

        let trimmed_title = title.trim();
        if !trimmed_title.is_empty() {
            book.title = trimmed_title.to_string();
        }
        book.author = author.and_then(|a| {
            let t = a.trim().to_string();
            if t.is_empty() { None } else { Some(t) }
        });
        if let Some(pc) = page_count {
            if pc > 0 {
                book.page_count = pc;
            }
        }
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn update_book_local_reader_overrides(
        &self,
        book_id: &str,
        preferred_theme: Option<ReadingTheme>,
        auto_crop_margins: Option<bool>,
        prefers_reflow_mode: Option<bool>,
    ) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;

        book.preferred_theme = preferred_theme;
        if let Some(crop) = auto_crop_margins {
            book.auto_crop_margins = crop;
        }
        if let Some(reflow) = prefers_reflow_mode {
            book.prefers_reflow_mode = reflow;
        }
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn save_reading_progress(
        &self,
        book_id: &str,
        current_page_index: i32,
        current_chapter_index: i32,
        chapter_progress_fraction: f64,
        status: Option<ReadingStatus>,
    ) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;

        book.current_page_index = current_page_index.max(0);
        book.current_chapter_index = current_chapter_index.max(0);
        book.chapter_progress_fraction = if chapter_progress_fraction.is_finite() {
            chapter_progress_fraction.clamp(0.0, 1.0)
        } else {
            0.0
        };
        if let Some(s) = status {
            book.status = s;
        } else if book.status == ReadingStatus::ToRead
            && (book.current_page_index > 0
                || book.current_chapter_index > 0
                || book.chapter_progress_fraction > 0.0)
        {
            book.status = ReadingStatus::Reading;
        }
        book.last_opened_at = Some(Utc::now());
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn set_book_status(
        &self,
        book_id: &str,
        status: ReadingStatus,
    ) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;
        book.status = status;
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn toggle_favorite(&self, book_id: &str) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;
        book.is_favorite = !book.is_favorite;
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn set_book_shelves(
        &self,
        book_id: &str,
        shelf_ids: Vec<String>,
    ) -> Result<Book, VaultError> {
        let id = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let valid_shelves: HashSet<String> =
            catalog.shelves.iter().map(|s| s.id.clone()).collect();
        let mut seen = HashSet::new();
        let mut filtered = Vec::new();
        for sid in shelf_ids {
            if let Ok(norm) = normalize_uuid(&sid) {
                if valid_shelves.contains(&norm) && seen.insert(norm.clone()) {
                    filtered.push(norm);
                }
            }
        }
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;
        book.shelf_ids = filtered;
        let updated = book.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn create_shelf(&self, name: &str) -> Result<Shelf, VaultError> {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err(VaultError::InvalidInput(
                "Le nom de l'étagère ne peut pas être vide".into(),
            ));
        }
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let next_order = catalog
            .shelves
            .iter()
            .map(|s| s.sort_order)
            .max()
            .unwrap_or(-1)
            + 1;
        let shelf = Shelf {
            id: new_uuid(),
            name: trimmed.to_string(),
            created_at: Utc::now(),
            sort_order: next_order,
        };
        catalog.shelves.push(shelf.clone());
        self.save_catalog_unlocked(&catalog)?;
        Ok(shelf)
    }

    pub fn rename_shelf(&self, shelf_id: &str, name: &str) -> Result<Shelf, VaultError> {
        let trimmed = name.trim();
        if trimmed.is_empty() {
            return Err(VaultError::InvalidInput(
                "Le nom de l'étagère ne peut pas être vide".into(),
            ));
        }
        let id = normalize_uuid(shelf_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let shelf = catalog
            .shelves
            .iter_mut()
            .find(|s| s.id == id)
            .ok_or_else(|| VaultError::NotFound(id.clone()))?;
        shelf.name = trimmed.to_string();
        let updated = shelf.clone();
        self.save_catalog_unlocked(&catalog)?;
        Ok(updated)
    }

    pub fn delete_shelf(&self, shelf_id: &str) -> Result<(), VaultError> {
        let id = normalize_uuid(shelf_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        catalog.shelves.retain(|s| s.id != id);
        for book in &mut catalog.books {
            book.shelf_ids.retain(|sid| sid != &id);
        }
        self.save_catalog_unlocked(&catalog)
    }

    pub fn toggle_bookmark(
        &self,
        book_id: &str,
        page_index: i32,
        excerpt: Option<String>,
        chapter_progress_fraction: Option<f64>,
        chapter_title: Option<String>,
    ) -> Result<(Option<Bookmark>, Option<String>), VaultError> {
        let bid = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;

        if let Some(pos) = catalog.bookmarks.iter().position(|bm| {
            bm.book_id == bid
                && bm.page_index == page_index
                && match (bm.chapter_progress_fraction, chapter_progress_fraction) {
                    (Some(a), Some(b)) => (a - b).abs() < 0.02,
                    (None, None) => true,
                    _ => false,
                }
        }) {
            let removed = catalog.bookmarks.remove(pos);
            self.save_catalog_unlocked(&catalog)?;
            return Ok((None, Some(removed.id)));
        }

        let bm = Bookmark {
            id: new_uuid(),
            book_id: bid,
            page_index: page_index.max(0),
            excerpt,
            created_at: Utc::now(),
            chapter_progress_fraction: chapter_progress_fraction.map(|f| f.clamp(0.0, 1.0)),
            chapter_title,
        };
        catalog.bookmarks.push(bm.clone());
        self.save_catalog_unlocked(&catalog)?;
        Ok((Some(bm), None))
    }

    pub fn delete_bookmark(&self, bookmark_id: &str) -> Result<bool, VaultError> {
        let id = normalize_uuid(bookmark_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let before = catalog.bookmarks.len();
        catalog.bookmarks.retain(|bm| bm.id != id);
        let removed = catalog.bookmarks.len() != before;
        if removed {
            self.save_catalog_unlocked(&catalog)?;
        }
        Ok(removed)
    }

    pub fn record_reading_session(
        &self,
        book_id: &str,
        started_at: chrono::DateTime<Utc>,
        ended_at: chrono::DateTime<Utc>,
        active_duration_seconds: f64,
    ) -> Result<ReadingSession, VaultError> {
        let bid = normalize_uuid(book_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let session = ReadingSession {
            id: new_uuid(),
            book_id: bid,
            started_at,
            ended_at,
            active_duration_seconds: active_duration_seconds.max(0.0),
        };
        catalog.reading_sessions.push(session.clone());
        self.save_catalog_unlocked(&catalog)?;
        Ok(session)
    }

    pub fn add_web_source(&self, source: WebSource) -> Result<WebSource, VaultError> {
        if source.name.trim().is_empty() {
            return Err(VaultError::InvalidInput(
                "Le nom de la source web ne peut pas être vide".into(),
            ));
        }
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        if let Some(existing) = catalog.web_sources.iter_mut().find(|w| w.id == source.id) {
            *existing = source.clone();
        } else {
            catalog.web_sources.push(source.clone());
        }
        self.save_catalog_unlocked(&catalog)?;
        Ok(source)
    }

    pub fn delete_web_source(&self, source_id: &str) -> Result<bool, VaultError> {
        let id = normalize_uuid(source_id).map_err(VaultError::NotFound)?;
        let _guard = self.io_lock.lock().unwrap();
        let mut catalog = self.load_catalog_unlocked()?;
        let before = catalog.web_sources.len();
        catalog.web_sources.retain(|w| w.id != id);
        let removed = catalog.web_sources.len() != before;
        if removed {
            self.save_catalog_unlocked(&catalog)?;
        }
        Ok(removed)
    }
}

fn compute_key_fingerprint(key: &[u8; AES_KEY_LEN], salt: &[u8]) -> [u8; 32] {
    let mut mac = HmacSha256::new_from_slice(key).expect("HMAC key");
    mac.update(salt);
    mac.update(FINGERPRINT_DOMAIN);
    mac.finalize().into_bytes().into()
}

fn write_atomic(dest: &Path, data: &[u8]) -> Result<(), VaultError> {
    let parent = dest
        .parent()
        .ok_or_else(|| VaultError::Io("chemin parent invalide".into()))?;
    fs::create_dir_all(parent).map_err(|e| VaultError::Io(e.to_string()))?;
    let tmp_name = format!(
        ".{}.{}.tmp",
        dest.file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("vault"),
        new_uuid()
    );
    let tmp_path = parent.join(tmp_name);
    fs::write(&tmp_path, data).map_err(|e| VaultError::Io(e.to_string()))?;
    if let Err(err) = fs::rename(&tmp_path, dest) {
        if dest.exists() {
            let _ = fs::remove_file(dest);
            fs::rename(&tmp_path, dest).map_err(|e| {
                let _ = fs::remove_file(&tmp_path);
                VaultError::Io(format!("{err}; {e}"))
            })?;
        } else {
            let _ = fs::remove_file(&tmp_path);
            return Err(VaultError::Io(err.to_string()));
        }
    }
    Ok(())
}

pub fn has_pdf_header(data: &[u8]) -> bool {
    let window = &data[..data.len().min(1024)];
    window.windows(5).any(|w| w == b"%PDF-")
}

fn detect_book_format(data: &[u8], filename_hint: Option<&str>) -> Result<BookFormat, VaultError> {
    if has_pdf_header(data) {
        return Ok(BookFormat::Pdf);
    }
    if has_zip_header(data) {
        return Ok(BookFormat::Epub);
    }
    if let Some(name) = filename_hint {
        let lower = name.to_ascii_lowercase();
        if lower.ends_with(".pdf") {
            return Ok(BookFormat::Pdf);
        }
        if lower.ends_with(".epub") {
            return Ok(BookFormat::Epub);
        }
    }
    Err(VaultError::UnsupportedFormat)
}

fn resolve_title(
    embedded: Option<&str>,
    suggested: Option<&str>,
    filename_hint: Option<&str>,
) -> String {
    for candidate in [embedded, suggested] {
        if let Some(s) = candidate {
            let t = s.trim();
            if !t.is_empty() {
                return t.to_string();
            }
        }
    }
    if let Some(fname) = filename_hint {
        let stem = Path::new(fname)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or(fname)
            .trim();
        if !stem.is_empty() {
            return stem.to_string();
        }
    }
    "Document sans titre".to_string()
}

fn estimate_pdf_page_count(data: &[u8]) -> i32 {
    // Fast lightweight scan for `/Type /Page` (not `/Type /Pages`) before pdf.js opens the PDF.
    let mut count = 0i32;
    let needle = b"/Type";
    let mut i = 0;
    while i + needle.len() < data.len() {
        if &data[i..i + needle.len()] == needle {
            let mut j = i + needle.len();
            while j < data.len() && data[j].is_ascii_whitespace() {
                j += 1;
            }
            if data[j..].starts_with(b"/Page") {
                let after = data.get(j + 5).copied();
                if !matches!(after, Some(b's') | Some(b'S') | Some(b'L') | Some(b'M')) {
                    count += 1;
                }
            }
            i = j;
        } else {
            i += 1;
        }
    }
    count.max(1)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    fn sample_pdf() -> Vec<u8> {
        b"%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n3 0 obj << /Type /Page >> endobj\n%%EOF\n".to_vec()
    }

    #[test]
    fn vault_aead_roundtrip_and_duplicate_detection() {
        let dir = TempDir::new().unwrap();
        let kp = Arc::new(InMemoryMasterKeyProvider::new());
        let vault = EncryptedVault::open(dir.path().to_path_buf(), kp.clone()).unwrap();

        let pdf = sample_pdf();
        let res = vault
            .import_book_bytes(&pdf, Some("roman.pdf"), Some("Mon Roman"), false)
            .unwrap();
        let book = match res {
            ImportBookResult::Imported { book } => book,
            _ => panic!("expected Imported"),
        };

        assert_eq!(book.title, "Mon Roman");
        assert!(vault.has_local_book_file(&book.id, BookFormat::Pdf));
        assert_eq!(vault.load_book_bytes(&book.id).unwrap(), pdf);

        // On-disk ciphertext must not contain plaintext %PDF-
        let raw_enc = fs::read(dir.path().join("pdfs").join(format!("{}.enc", book.id))).unwrap();
        assert!(!raw_enc.windows(5).any(|w| w == b"%PDF-"));

        // Duplicate rejected unless allow_duplicate = true
        let dup = vault
            .import_book_bytes(&pdf, Some("roman2.pdf"), None, false)
            .unwrap();
        assert!(matches!(dup, ImportBookResult::DuplicateDetected { .. }));

        let forced = vault
            .import_book_bytes(&pdf, Some("roman2.pdf"), Some("Copie"), true)
            .unwrap();
        match forced {
            ImportBookResult::Imported { book: copy } => {
                assert!(copy.is_intentional_duplicate);
                assert_ne!(copy.id, book.id);
            }
            _ => panic!("expected intentional duplicate import"),
        }

        // Re-opening vault with wrong key fails cleanly
        let wrong_kp = Arc::new(InMemoryMasterKeyProvider::with_key([0xAA; 32]));
        assert!(matches!(
            EncryptedVault::open(dir.path().to_path_buf(), wrong_kp),
            Err(VaultError::KeyMismatch)
        ));
    }

    #[test]
    fn eviction_preserves_thumbnail_and_evicted_ids_and_delete_preserves_sessions() {
        let dir = TempDir::new().unwrap();
        let kp = Arc::new(InMemoryMasterKeyProvider::new());
        let vault = EncryptedVault::open(dir.path().to_path_buf(), kp).unwrap();

        let pdf = sample_pdf();
        let book = match vault
            .import_book_bytes(&pdf, Some("essai.pdf"), Some("Essai"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!("expected Imported"),
        };

        let thumb_bytes = b"\x89PNG\r\n\x1a\nFAKE_THUMB".to_vec();
        vault.save_thumbnail(&book.id, &thumb_bytes).unwrap();
        vault
            .toggle_bookmark(&book.id, 1, Some("extrait".into()), None, None)
            .unwrap();
        let session = vault
            .record_reading_session(&book.id, Utc::now(), Utc::now(), 420.0)
            .unwrap();

        // Evict local file ("Libérer l'espace sur cet appareil")
        vault.evict_book_file(&book.id).unwrap();
        assert!(!vault.has_local_book_file(&book.id, BookFormat::Pdf));
        assert!(matches!(
            vault.load_book_bytes(&book.id),
            Err(VaultError::LocalFileEvicted)
        ));
        // Catalog entry + thumbnail + evictedBookIDs preserved!
        assert!(vault.is_book_evicted(&book.id).unwrap());
        assert_eq!(
            vault.load_thumbnail(&book.id).unwrap().as_deref(),
            Some(thumb_bytes.as_slice())
        );
        assert_eq!(vault.load_catalog().unwrap().books.len(), 1);

        // Restore evicted file clears evictedBookIDs
        vault
            .restore_evicted_book_file(&book.id, BookFormat::Pdf, &pdf)
            .unwrap();
        assert!(!vault.is_book_evicted(&book.id).unwrap());
        assert_eq!(vault.load_book_bytes(&book.id).unwrap(), pdf);

        // Delete preserving sessions ("Supprimer partout")
        vault.delete_book_preserving_sessions(&book.id).unwrap();
        let cat = vault.load_catalog().unwrap();
        assert!(cat.books.is_empty());
        assert!(cat.bookmarks.is_empty());
        assert_eq!(cat.reading_sessions.len(), 1);
        assert_eq!(cat.reading_sessions[0].id, session.id);
        assert_eq!(cat.reading_sessions[0].active_duration_seconds, 420.0);
        assert!(!vault.has_local_book_file(&book.id, BookFormat::Pdf));
        assert!(vault.load_thumbnail(&book.id).unwrap().is_none());
    }

    #[test]
    fn save_ui_local_prefs_preserves_evicted_book_ids_and_shelves_reject_blank_names() {
        let dir = TempDir::new().unwrap();
        let kp = Arc::new(InMemoryMasterKeyProvider::new());
        let vault = EncryptedVault::open(dir.path().to_path_buf(), kp).unwrap();

        let pdf = sample_pdf();
        let book = match vault
            .import_book_bytes(&pdf, Some("keep.pdf"), Some("Évincé"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!("expected Imported"),
        };

        vault.evict_book_file(&book.id).unwrap();
        assert!(vault.is_book_evicted(&book.id).unwrap());

        // Simulate UI saving updated appearance/theme with an empty/stale evictedBookIDs set
        let mut stale_ui_prefs = LocalPreferences::default();
        stale_ui_prefs.appearance.mode = crate::models::AppAppearanceMode::Dark;
        stale_ui_prefs.eye_protection.enabled = true;
        stale_ui_prefs.reader_preferences.font_size_points = 22.0;
        assert!(stale_ui_prefs.evicted_book_ids.is_empty());

        let saved = vault.save_ui_local_prefs(&stale_ui_prefs).unwrap();
        assert!(saved.evicted_book_ids.contains(&book.id));
        assert_eq!(saved.appearance.mode, crate::models::AppAppearanceMode::Dark);
        assert!(saved.eye_protection.enabled);

        let reloaded = vault.load_local_prefs().unwrap();
        assert!(reloaded.evicted_book_ids.contains(&book.id));
        assert_eq!(reloaded.reader_preferences.font_size_points, 22.0);

        // Blank/whitespace shelf names must be rejected
        assert!(matches!(
            vault.create_shelf(""),
            Err(VaultError::InvalidInput(_))
        ));
        assert!(matches!(
            vault.create_shelf("   \t\n  "),
            Err(VaultError::InvalidInput(_))
        ));

        let shelf = vault.create_shelf("  Romans  ").unwrap();
        assert_eq!(shelf.name, "Romans");
        assert!(matches!(
            vault.rename_shelf(&shelf.id, "   "),
            Err(VaultError::InvalidInput(_))
        ));
        let renamed = vault.rename_shelf(&shelf.id, "  Classiques ").unwrap();
        assert_eq!(renamed.name, "Classiques");
    }
}
