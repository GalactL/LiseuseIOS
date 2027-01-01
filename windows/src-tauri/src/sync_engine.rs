use crate::crypto::{
    aead_open, aead_seal, blob_aad, decode_base64_standard_strict, decode_pairing_uri,
    derive_blob_id, derive_master_key_with_iterations, derive_subkeys, encode_base64_standard,
    encode_pairing_uri, encrypt_sentinel, generate_random_bytes, is_valid_lowercase_hex_64,
    is_valid_lowercase_uuid, record_aad, sha256_hex, validate_access_token, validate_kdf_params,
    validate_sync_server_url, verify_sentinel, CryptoError, PairingBundle, SyncSubkeys,
    KDF_ALGORITHM, KDF_DK_LEN, PRODUCTION_KDF_ITERATIONS, PROTOCOL_VERSION, VAULT_SALT_LEN,
};
use crate::models::{
    iso8601_utc, iso8601_utc_opt, new_uuid, normalize_uuid, tombstone_key, Book,
    BookSyncRecord, Bookmark, BookmarkSyncRecord, EntityType, LibraryCatalog, PendingRevertState,
    ProgressConflict, ProgressSnapshot, ReadingSession, ReadingSessionSyncRecord, ReadingStatus,
    Shelf, ShelfSyncRecord, SyncStatusSummary, TombstoneEntry, TombstoneMap, WebSource,
    WebSourceSyncRecord,
};
use crate::vault::{EncryptedVault, VaultError};
use async_trait::async_trait;
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use thiserror::Error;

const KEYRING_SERVICE: &str = "com.galactl.liseuse.windows";
const KEYRING_SYNC_CREDS_USER: &str = "sync-credentials-v1";
const MAX_CHANGES_PER_BATCH: usize = 200;

#[derive(Debug, Error)]
pub enum SyncError {
    #[error("Synchronisation non configurée")]
    NotConfigured,
    #[error("Clé secrète incorrecte")]
    WrongSecretKey,
    #[error("Erreur cryptographique : {0}")]
    Crypto(#[from] CryptoError),
    #[error("Erreur du coffre local : {0}")]
    Vault(#[from] VaultError),
    #[error("Erreur de trousseau Windows : {0}")]
    Keyring(String),
    #[error("Connexion requise pour télécharger ce livre : {0}")]
    Offline(String),
    #[error("Erreur serveur ({status} {code}) : {message}")]
    Server {
        status: u16,
        code: String,
        message: String,
    },
    #[error("Réponse protocole invalide : {0}")]
    Protocol(String),
    #[error("Livre introuvable : {0}")]
    NotFound(String),
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SyncCredentials {
    pub server_url: String,
    pub access_token: String,
    pub sync_secret_key: String,
}

pub trait SyncCredentialStore: Send + Sync {
    fn load(&self) -> Result<Option<SyncCredentials>, SyncError>;
    fn save(&self, creds: &SyncCredentials) -> Result<(), SyncError>;
    fn clear(&self) -> Result<(), SyncError>;
}

pub struct WindowsKeyringSyncCredentialStore;

impl SyncCredentialStore for WindowsKeyringSyncCredentialStore {
    fn load(&self) -> Result<Option<SyncCredentials>, SyncError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_SYNC_CREDS_USER)
            .map_err(|e| SyncError::Keyring(e.to_string()))?;
        match entry.get_password() {
            Ok(raw) => {
                let creds: SyncCredentials = serde_json::from_str(&raw)
                    .map_err(|e| SyncError::Keyring(e.to_string()))?;
                Ok(Some(creds))
            }
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(e) => Err(SyncError::Keyring(e.to_string())),
        }
    }

    fn save(&self, creds: &SyncCredentials) -> Result<(), SyncError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_SYNC_CREDS_USER)
            .map_err(|e| SyncError::Keyring(e.to_string()))?;
        let raw = serde_json::to_string(creds).map_err(|e| SyncError::Keyring(e.to_string()))?;
        entry
            .set_password(&raw)
            .map_err(|e| SyncError::Keyring(e.to_string()))
    }

    fn clear(&self) -> Result<(), SyncError> {
        let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_SYNC_CREDS_USER)
            .map_err(|e| SyncError::Keyring(e.to_string()))?;
        match entry.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(e) => Err(SyncError::Keyring(e.to_string())),
        }
    }
}

#[derive(Default)]
pub struct InMemorySyncCredentialStore {
    creds: Mutex<Option<SyncCredentials>>,
}

impl InMemorySyncCredentialStore {
    pub fn new() -> Self {
        Self::default()
    }
}

impl SyncCredentialStore for InMemorySyncCredentialStore {
    fn load(&self) -> Result<Option<SyncCredentials>, SyncError> {
        Ok(self.creds.lock().unwrap().clone())
    }

    fn save(&self, creds: &SyncCredentials) -> Result<(), SyncError> {
        *self.creds.lock().unwrap() = Some(creds.clone());
        Ok(())
    }

    fn clear(&self) -> Result<(), SyncError> {
        *self.creds.lock().unwrap() = None;
        Ok(())
    }
}

// ============================================================================
// Wire API DTOs (Protocol v1)
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct KdfParams {
    pub algorithm: String,
    pub iterations: u32,
    pub dk_len: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct VaultPutRequest {
    pub protocol_version: u32,
    pub vault_id: String,
    pub vault_salt_base64: String,
    pub kdf: KdfParams,
    pub sentinel_ciphertext_base64: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct VaultResponse {
    pub protocol_version: u32,
    pub vault_id: String,
    pub vault_salt_base64: String,
    pub kdf: KdfParams,
    pub sentinel_ciphertext_base64: String,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangeUploadItem {
    pub change_id: String,
    pub device_id: String,
    pub entity_type: EntityType,
    pub entity_id: String,
    pub ciphertext_base64: String,
    #[serde(default)]
    pub blob_refs_add: Vec<String>,
    #[serde(default)]
    pub blob_refs_remove: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangesPostRequest {
    pub changes: Vec<ChangeUploadItem>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangeAcceptedItem {
    pub change_id: String,
    pub seq: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangesPostResponse {
    pub accepted: Vec<ChangeAcceptedItem>,
    pub latest_seq: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangeLogItem {
    pub seq: i64,
    pub change_id: String,
    pub device_id: String,
    pub entity_type: EntityType,
    pub entity_id: String,
    pub ciphertext_base64: String,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChangesGetResponse {
    pub changes: Vec<ChangeLogItem>,
    pub latest_seq: i64,
    pub has_more: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct BlobPutResponse {
    pub blob_id: String,
    pub size_bytes: usize,
    pub ciphertext_sha256: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ErrorResponse {
    pub error: String,
    pub message: String,
    #[serde(default)]
    pub missing_blob_ids: Vec<String>,
}

#[derive(Debug, Error)]
pub enum TransportError {
    #[error("HTTP {status} ({code}): {message}")]
    Http {
        status: u16,
        code: String,
        message: String,
        missing_blob_ids: Vec<String>,
    },
    #[error("Erreur réseau : {0}")]
    Network(String),
    #[error("Erreur de sérialisation : {0}")]
    Serialization(String),
    #[error("URL invalide : {0}")]
    InvalidUrl(String),
}

#[async_trait]
pub trait SyncTransport: Send + Sync {
    async fn get_vault(
        &self,
        server_url: &str,
        token: &str,
    ) -> Result<Option<VaultResponse>, TransportError>;

    async fn put_vault(
        &self,
        server_url: &str,
        token: &str,
        req: &VaultPutRequest,
    ) -> Result<VaultResponse, TransportError>;

    async fn delete_vault(&self, server_url: &str, token: &str) -> Result<(), TransportError>;

    async fn get_changes(
        &self,
        server_url: &str,
        token: &str,
        since: i64,
        limit: usize,
    ) -> Result<ChangesGetResponse, TransportError>;

    async fn post_changes(
        &self,
        server_url: &str,
        token: &str,
        req: &ChangesPostRequest,
    ) -> Result<ChangesPostResponse, TransportError>;

    async fn head_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
    ) -> Result<bool, TransportError>;

    async fn put_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
        ciphertext: Vec<u8>,
        ciphertext_sha256: &str,
    ) -> Result<BlobPutResponse, TransportError>;

    async fn get_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
    ) -> Result<Vec<u8>, TransportError>;
}

/// Production HTTPS-only transport enforcing standard CA-signed TLS certificates (via Windows Schannel).
pub struct HttpsSyncTransport {
    client: reqwest::Client,
}

impl HttpsSyncTransport {
    pub fn new() -> Result<Self, TransportError> {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(90))
            .user_agent("Liseuse-Windows-Sync/1.0")
            .build()
            .map_err(|e| TransportError::Network(e.to_string()))?;
        Ok(Self { client })
    }

    fn validated_base(server_url: &str) -> Result<String, TransportError> {
        validate_sync_server_url(server_url).map_err(|e| TransportError::InvalidUrl(e.to_string()))
    }

    async fn parse_error(resp: reqwest::Response) -> TransportError {
        let status = resp.status().as_u16();
        let text = resp.text().await.unwrap_or_default();
        if let Ok(err) = serde_json::from_str::<ErrorResponse>(&text) {
            TransportError::Http {
                status,
                code: err.error,
                message: err.message,
                missing_blob_ids: err.missing_blob_ids,
            }
        } else {
            TransportError::Http {
                status,
                code: "http_error".into(),
                message: if text.is_empty() {
                    format!("HTTP {status}")
                } else {
                    text
                },
                missing_blob_ids: Vec::new(),
            }
        }
    }
}

#[async_trait]
impl SyncTransport for HttpsSyncTransport {
    async fn get_vault(
        &self,
        server_url: &str,
        token: &str,
    ) -> Result<Option<VaultResponse>, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .get(format!("{base}/v1/vault"))
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if resp.status().as_u16() == 404 {
            return Ok(None);
        }
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.json::<VaultResponse>()
            .await
            .map(Some)
            .map_err(|e| TransportError::Serialization(e.to_string()))
    }

    async fn put_vault(
        &self,
        server_url: &str,
        token: &str,
        req: &VaultPutRequest,
    ) -> Result<VaultResponse, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .put(format!("{base}/v1/vault"))
            .bearer_auth(token)
            .json(req)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.json::<VaultResponse>()
            .await
            .map_err(|e| TransportError::Serialization(e.to_string()))
    }

    async fn delete_vault(&self, server_url: &str, token: &str) -> Result<(), TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .delete(format!("{base}/v1/vault"))
            .bearer_auth(token)
            .header("X-Liseuse-Confirm-Reset", "true")
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        Ok(())
    }

    async fn get_changes(
        &self,
        server_url: &str,
        token: &str,
        since: i64,
        limit: usize,
    ) -> Result<ChangesGetResponse, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .get(format!("{base}/v1/changes?since={since}&limit={limit}"))
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.json::<ChangesGetResponse>()
            .await
            .map_err(|e| TransportError::Serialization(e.to_string()))
    }

    async fn post_changes(
        &self,
        server_url: &str,
        token: &str,
        req: &ChangesPostRequest,
    ) -> Result<ChangesPostResponse, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .post(format!("{base}/v1/changes"))
            .bearer_auth(token)
            .json(req)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.json::<ChangesPostResponse>()
            .await
            .map_err(|e| TransportError::Serialization(e.to_string()))
    }

    async fn head_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
    ) -> Result<bool, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .head(format!("{base}/v1/blobs/{blob_id}"))
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if resp.status().as_u16() == 404 {
            return Ok(false);
        }
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        Ok(true)
    }

    async fn put_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
        ciphertext: Vec<u8>,
        ciphertext_sha256: &str,
    ) -> Result<BlobPutResponse, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .put(format!("{base}/v1/blobs/{blob_id}"))
            .bearer_auth(token)
            .header(reqwest::header::CONTENT_TYPE, "application/octet-stream")
            .header("X-Blob-Sha256", ciphertext_sha256)
            .body(ciphertext)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.json::<BlobPutResponse>()
            .await
            .map_err(|e| TransportError::Serialization(e.to_string()))
    }

    async fn get_blob(
        &self,
        server_url: &str,
        token: &str,
        blob_id: &str,
    ) -> Result<Vec<u8>, TransportError> {
        let base = Self::validated_base(server_url)?;
        let resp = self
            .client
            .get(format!("{base}/v1/blobs/{blob_id}"))
            .bearer_auth(token)
            .send()
            .await
            .map_err(|e| TransportError::Network(e.to_string()))?;
        if !resp.status().is_success() {
            return Err(Self::parse_error(resp).await);
        }
        resp.bytes()
            .await
            .map(|b| b.to_vec())
            .map_err(|e| TransportError::Network(e.to_string()))
    }
}

// ============================================================================
// Persistent Local Sync State
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookSyncTracker {
    pub progress_revision: i64,
    pub progress_base_revision: i64,
    pub last_synced_progress_revision: i64,
    pub has_local_unsynced_progress: bool,
    #[serde(with = "iso8601_utc")]
    pub progress_updated_at: DateTime<Utc>,
    pub progress_device_id: String,
    pub progress_device_name: String,
    #[serde(with = "iso8601_utc")]
    pub metadata_updated_at: DateTime<Utc>,
    pub last_metadata_change_id: String,
    #[serde(default)]
    pub remote_blob_id: Option<String>,
    #[serde(default)]
    pub remote_thumbnail_blob_id: Option<String>,
    #[serde(default)]
    pub has_confirmed_remote_blob: bool,
    pub dirty_metadata: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EntityLwwMeta {
    #[serde(with = "iso8601_utc")]
    pub updated_at: DateTime<Utc>,
    pub last_change_id: String,
    pub dirty: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingTombstonePush {
    pub entity_type: EntityType,
    pub entity_id: String,
    #[serde(with = "iso8601_utc")]
    pub deleted_at: DateTime<Utc>,
    #[serde(default)]
    pub merged_into_book_id: Option<String>,
    /// Book snapshot for building a valid tombstoned BookSyncRecord.
    #[serde(default)]
    pub deleted_book: Option<Book>,
    #[serde(default)]
    pub deleted_book_blob_id: Option<String>,
    #[serde(default)]
    pub deleted_book_thumbnail_blob_id: Option<String>,
    #[serde(default)]
    pub deleted_shelf: Option<Shelf>,
    #[serde(default)]
    pub deleted_bookmark: Option<Bookmark>,
    #[serde(default)]
    pub deleted_web_source: Option<WebSource>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncState {
    pub device_id: String,
    pub device_name: String,
    pub vault_id: Option<String>,
    pub vault_salt_base64: Option<String>,
    pub kdf_iterations: u32,
    pub last_seq: i64,
    #[serde(default, with = "iso8601_utc_opt")]
    pub last_synced_at: Option<DateTime<Utc>>,
    pub last_error: Option<String>,
    #[serde(default)]
    pub pushed_change_ids: BTreeSet<String>,
    #[serde(default)]
    pub book_trackers: BTreeMap<String, BookSyncTracker>,
    #[serde(default)]
    pub entity_meta: BTreeMap<String, EntityLwwMeta>,
    #[serde(default)]
    pub synced_session_ids: BTreeSet<String>,
    #[serde(default)]
    pub dirty_session_ids: BTreeSet<String>,
    #[serde(default)]
    pub tombstones: TombstoneMap,
    #[serde(default)]
    pub pending_tombstones: Vec<PendingTombstonePush>,
    #[serde(default)]
    pub conflicts: BTreeMap<String, ProgressConflict>,
    #[serde(default)]
    pub pending_reverts: BTreeMap<String, PendingRevertState>,
}

impl SyncState {
    pub fn new_default() -> Self {
        let hostname = std::env::var("COMPUTERNAME")
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| "PC Windows".to_string());
        Self {
            device_id: new_uuid(),
            device_name: hostname,
            vault_id: None,
            vault_salt_base64: None,
            kdf_iterations: PRODUCTION_KDF_ITERATIONS,
            last_seq: 0,
            last_synced_at: None,
            last_error: None,
            pushed_change_ids: BTreeSet::new(),
            book_trackers: BTreeMap::new(),
            entity_meta: BTreeMap::new(),
            synced_session_ids: BTreeSet::new(),
            dirty_session_ids: BTreeSet::new(),
            tombstones: TombstoneMap::new(),
            pending_tombstones: Vec::new(),
            conflicts: BTreeMap::new(),
            pending_reverts: BTreeMap::new(),
        }
    }

    fn count_pending(&self) -> usize {
        let dirty_books = self
            .book_trackers
            .values()
            .filter(|t| t.dirty_metadata || t.has_local_unsynced_progress)
            .count();
        let dirty_entities = self.entity_meta.values().filter(|m| m.dirty).count();
        dirty_books + dirty_entities + self.dirty_session_ids.len() + self.pending_tombstones.len()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PairingBundleResponse {
    pub bundle: PairingBundle,
    pub uri: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ConflictResolutionChoice {
    Local,
    Remote,
}

pub struct SyncEngine {
    vault: Arc<EncryptedVault>,
    creds_store: Arc<dyn SyncCredentialStore>,
    transport: Arc<dyn SyncTransport>,
    sync_lock: tokio::sync::Mutex<()>,
    is_syncing: Arc<std::sync::atomic::AtomicBool>,
    /// Production defaults to `600_000` with strict bounds validation. Tests can set fast iterations.
    kdf_iterations_override: Option<u32>,
}

impl SyncEngine {
    pub fn new(
        vault: Arc<EncryptedVault>,
        creds_store: Arc<dyn SyncCredentialStore>,
        transport: Arc<dyn SyncTransport>,
    ) -> Self {
        Self {
            vault,
            creds_store,
            transport,
            sync_lock: tokio::sync::Mutex::new(()),
            is_syncing: Arc::new(std::sync::atomic::AtomicBool::new(false)),
            kdf_iterations_override: None,
        }
    }

    #[cfg(test)]
    pub fn with_fast_test_kdf(mut self, iterations: u32) -> Self {
        self.kdf_iterations_override = Some(iterations);
        self
    }

    pub fn load_state(&self) -> Result<SyncState, SyncError> {
        match self.vault.load_sync_state_bytes()? {
            Some(bytes) => serde_json::from_slice(&bytes)
                .map_err(|e| SyncError::Protocol(format!("sync-state corrompu: {e}"))),
            None => Ok(SyncState::new_default()),
        }
    }

    pub fn save_state(&self, state: &SyncState) -> Result<(), SyncError> {
        let bytes =
            serde_json::to_vec(state).map_err(|e| SyncError::Protocol(e.to_string()))?;
        self.vault.save_sync_state_bytes(&bytes)?;
        Ok(())
    }

    pub fn get_status(&self) -> Result<SyncStatusSummary, SyncError> {
        let creds = self.creds_store.load()?;
        let state = self.load_state()?;
        Ok(SyncStatusSummary {
            is_configured: creds.is_some() && state.vault_id.is_some(),
            server_url: creds.map(|c| c.server_url),
            device_id: state.device_id.clone(),
            device_name: state.device_name.clone(),
            vault_id: state.vault_id.clone(),
            last_synced_at: state.last_synced_at,
            last_seq: state.last_seq,
            pending_changes_count: state.count_pending(),
            is_syncing: self
                .is_syncing
                .load(std::sync::atomic::Ordering::SeqCst),
            last_error: state.last_error,
            unresolved_conflicts_count: state.conflicts.len(),
        })
    }

    pub fn get_conflicts(&self) -> Result<Vec<ProgressConflict>, SyncError> {
        let state = self.load_state()?;
        Ok(state.conflicts.values().cloned().collect())
    }

    pub fn get_pending_reverts(&self) -> Result<Vec<PendingRevertState>, SyncError> {
        let state = self.load_state()?;
        Ok(state.pending_reverts.values().cloned().collect())
    }

    pub fn can_evict_book_in_state(
        &self,
        state: &SyncState,
        is_configured: bool,
        book_id: &str,
    ) -> bool {
        if !is_configured || state.vault_id.is_none() {
            return false;
        }
        let id = book_id.to_ascii_lowercase();
        state
            .book_trackers
            .get(&id)
            .map(|t| t.has_confirmed_remote_blob)
            .unwrap_or(false)
    }

    pub fn can_evict_book(&self, book_id: &str) -> Result<bool, SyncError> {
        let id = normalize_uuid(book_id).map_err(SyncError::NotFound)?;
        let creds = self.creds_store.load()?;
        let state = self.load_state()?;
        let is_configured = creds.is_some() && state.vault_id.is_some();
        Ok(self.can_evict_book_in_state(&state, is_configured, &id))
    }

    pub fn get_pairing_bundle(&self) -> Result<PairingBundleResponse, SyncError> {
        let creds = self.creds_store.load()?.ok_or(SyncError::NotConfigured)?;
        let bundle = PairingBundle {
            v: PROTOCOL_VERSION,
            server_url: creds.server_url,
            access_token: creds.access_token,
            sync_secret_key: creds.sync_secret_key,
        };
        let uri = encode_pairing_uri(&bundle)?;
        Ok(PairingBundleResponse { bundle, uri })
    }

    // ------------------------------------------------------------------------
    // Local mutation hooks (called by Tauri commands after mutating vault)
    // ------------------------------------------------------------------------

    pub fn mark_book_imported_or_metadata_changed(&self, book: &Book) -> Result<(), SyncError> {
        let mut state = self.load_state()?;
        let now = Utc::now();
        let device_id = state.device_id.clone();
        let device_name = state.device_name.clone();
        let entry = state
            .book_trackers
            .entry(book.id.clone())
            .or_insert_with(|| BookSyncTracker {
                progress_revision: 0,
                progress_base_revision: 0,
                last_synced_progress_revision: 0,
                has_local_unsynced_progress: false,
                progress_updated_at: now,
                progress_device_id: device_id,
                progress_device_name: device_name,
                metadata_updated_at: now,
                last_metadata_change_id: String::new(),
                remote_blob_id: None,
                remote_thumbnail_blob_id: None,
                has_confirmed_remote_blob: false,
                dirty_metadata: true,
            });
        entry.metadata_updated_at = now;
        entry.dirty_metadata = true;
        self.save_state(&state)
    }

    pub fn mark_book_progress_changed(&self, book: &Book) -> Result<(), SyncError> {
        let mut state = self.load_state()?;
        let now = Utc::now();
        let device_id = state.device_id.clone();
        let device_name = state.device_name.clone();
        let tracker = state
            .book_trackers
            .entry(book.id.clone())
            .or_insert_with(|| BookSyncTracker {
                progress_revision: 0,
                progress_base_revision: 0,
                last_synced_progress_revision: 0,
                has_local_unsynced_progress: false,
                progress_updated_at: now,
                progress_device_id: device_id.clone(),
                progress_device_name: device_name.clone(),
                metadata_updated_at: book.added_at,
                last_metadata_change_id: String::new(),
                remote_blob_id: None,
                remote_thumbnail_blob_id: None,
                has_confirmed_remote_blob: false,
                dirty_metadata: true,
            });

        // Anchor progressBaseRevision at lastSyncedProgressRevision on first unsynced edit
        if !tracker.has_local_unsynced_progress {
            tracker.progress_base_revision = tracker.last_synced_progress_revision;
        }
        tracker.progress_revision = tracker.progress_revision.max(tracker.last_synced_progress_revision) + 1;
        tracker.has_local_unsynced_progress = true;
        tracker.progress_updated_at = now;
        tracker.progress_device_id = device_id;
        tracker.progress_device_name = device_name;

        // Manual reading edit clears stale pending revert toast
        state.pending_reverts.remove(&book.id);
        self.save_state(&state)
    }

    pub fn mark_book_deleted_everywhere(
        &self,
        deleted_book: Book,
        deleted_bookmarks: Vec<Bookmark>,
    ) -> Result<(), SyncError> {
        let mut state = self.load_state()?;
        let now = Utc::now();
        let tracker = state.book_trackers.remove(&deleted_book.id);
        state.conflicts.remove(&deleted_book.id);
        state.pending_reverts.remove(&deleted_book.id);

        let tkey = tombstone_key(EntityType::Book, &deleted_book.id);
        state.tombstones.insert(
            tkey,
            TombstoneEntry {
                entity_type: EntityType::Book,
                entity_id: deleted_book.id.clone(),
                deleted_at: now,
                change_id: new_uuid(),
                merged_into_book_id: None,
            },
        );

        state.pending_tombstones.push(PendingTombstonePush {
            entity_type: EntityType::Book,
            entity_id: deleted_book.id.clone(),
            deleted_at: now,
            merged_into_book_id: None,
            deleted_book: Some(deleted_book),
            deleted_book_blob_id: tracker.as_ref().and_then(|t| t.remote_blob_id.clone()),
            deleted_book_thumbnail_blob_id: tracker
                .as_ref()
                .and_then(|t| t.remote_thumbnail_blob_id.clone()),
            deleted_shelf: None,
            deleted_bookmark: None,
            deleted_web_source: None,
        });

        for bm in deleted_bookmarks {
            let bm_key = tombstone_key(EntityType::Bookmark, &bm.id);
            state.tombstones.insert(
                bm_key,
                TombstoneEntry {
                    entity_type: EntityType::Bookmark,
                    entity_id: bm.id.clone(),
                    deleted_at: now,
                    change_id: new_uuid(),
                    merged_into_book_id: None,
                },
            );
            state.pending_tombstones.push(PendingTombstonePush {
                entity_type: EntityType::Bookmark,
                entity_id: bm.id.clone(),
                deleted_at: now,
                merged_into_book_id: None,
                deleted_book: None,
                deleted_book_blob_id: None,
                deleted_book_thumbnail_blob_id: None,
                deleted_shelf: None,
                deleted_bookmark: Some(bm),
                deleted_web_source: None,
            });
        }

        self.save_state(&state)
    }

    pub fn mark_entity_dirty(&self, entity_type: EntityType, entity_id: &str) -> Result<(), SyncError> {
        let id = normalize_uuid(entity_id).map_err(SyncError::NotFound)?;
        let mut state = self.load_state()?;
        let now = Utc::now();
        if entity_type == EntityType::ReadingSession {
            state.dirty_session_ids.insert(id);
        } else {
            let key = tombstone_key(entity_type, &id);
            state.entity_meta.insert(
                key,
                EntityLwwMeta {
                    updated_at: now,
                    last_change_id: String::new(),
                    dirty: true,
                },
            );
        }
        self.save_state(&state)
    }

    pub fn mark_shelf_deleted(&self, shelf: Shelf) -> Result<(), SyncError> {
        let mut state = self.load_state()?;
        let now = Utc::now();
        let key = tombstone_key(EntityType::Shelf, &shelf.id);
        state.entity_meta.remove(&key);
        state.tombstones.insert(
            key,
            TombstoneEntry {
                entity_type: EntityType::Shelf,
                entity_id: shelf.id.clone(),
                deleted_at: now,
                change_id: new_uuid(),
                merged_into_book_id: None,
            },
        );
        state.pending_tombstones.push(PendingTombstonePush {
            entity_type: EntityType::Shelf,
            entity_id: shelf.id.clone(),
            deleted_at: now,
            merged_into_book_id: None,
            deleted_book: None,
            deleted_book_blob_id: None,
            deleted_book_thumbnail_blob_id: None,
            deleted_shelf: Some(shelf),
            deleted_bookmark: None,
            deleted_web_source: None,
        });
        self.save_state(&state)
    }

    pub fn mark_bookmark_deleted(&self, bookmark: Bookmark) -> Result<(), SyncError> {
        let mut state = self.load_state()?;
        let now = Utc::now();
        let key = tombstone_key(EntityType::Bookmark, &bookmark.id);
        state.entity_meta.remove(&key);
        state.tombstones.insert(
            key,
            TombstoneEntry {
                entity_type: EntityType::Bookmark,
                entity_id: bookmark.id.clone(),
                deleted_at: now,
                change_id: new_uuid(),
                merged_into_book_id: None,
            },
        );
        state.pending_tombstones.push(PendingTombstonePush {
            entity_type: EntityType::Bookmark,
            entity_id: bookmark.id.clone(),
            deleted_at: now,
            merged_into_book_id: None,
            deleted_book: None,
            deleted_book_blob_id: None,
            deleted_book_thumbnail_blob_id: None,
            deleted_shelf: None,
            deleted_bookmark: Some(bookmark),
            deleted_web_source: None,
        });
        self.save_state(&state)
    }

    pub fn mark_web_source_deleted(&self, source: WebSource) -> Result<(), SyncError> {
        if source.is_built_in {
            return Ok(());
        }
        let mut state = self.load_state()?;
        let now = Utc::now();
        let key = tombstone_key(EntityType::WebSource, &source.id);
        state.entity_meta.remove(&key);
        state.tombstones.insert(
            key,
            TombstoneEntry {
                entity_type: EntityType::WebSource,
                entity_id: source.id.clone(),
                deleted_at: now,
                change_id: new_uuid(),
                merged_into_book_id: None,
            },
        );
        state.pending_tombstones.push(PendingTombstonePush {
            entity_type: EntityType::WebSource,
            entity_id: source.id.clone(),
            deleted_at: now,
            merged_into_book_id: None,
            deleted_book: None,
            deleted_book_blob_id: None,
            deleted_book_thumbnail_blob_id: None,
            deleted_shelf: None,
            deleted_bookmark: None,
            deleted_web_source: Some(source),
        });
        self.save_state(&state)
    }

    // ------------------------------------------------------------------------
    // Setup, Pairing, Disconnect & Reset
    // ------------------------------------------------------------------------

    fn derive_subkeys_for_vault(
        &self,
        sync_secret_key: &str,
        vault_salt: &[u8],
        iterations: u32,
    ) -> Result<SyncSubkeys, SyncError> {
        let master = if self.kdf_iterations_override.is_some() {
            derive_master_key_with_iterations(sync_secret_key, vault_salt, iterations)?
        } else {
            validate_kdf_params(KDF_ALGORITHM, iterations, KDF_DK_LEN)?;
            derive_master_key_with_iterations(sync_secret_key, vault_salt, iterations)?
        };
        Ok(derive_subkeys(&master, vault_salt)?)
    }

    fn validate_remote_vault_header(&self, header: &VaultResponse) -> Result<Vec<u8>, SyncError> {
        if header.protocol_version != PROTOCOL_VERSION {
            return Err(SyncError::Protocol(format!(
                "protocolVersion {} non supportée",
                header.protocol_version
            )));
        }
        if !is_valid_lowercase_uuid(&header.vault_id) {
            return Err(SyncError::Protocol("vaultId invalide".into()));
        }
        if self.kdf_iterations_override.is_none() {
            validate_kdf_params(&header.kdf.algorithm, header.kdf.iterations, header.kdf.dk_len)?;
        } else if header.kdf.algorithm != KDF_ALGORITHM || header.kdf.dk_len != KDF_DK_LEN {
            return Err(SyncError::Protocol("paramètres KDF invalides".into()));
        }
        let salt = decode_base64_standard_strict(&header.vault_salt_base64)?;
        if salt.len() != VAULT_SALT_LEN {
            return Err(SyncError::Protocol("vaultSaltBase64 doit faire 32 octets".into()));
        }
        let sent_bytes = decode_base64_standard_strict(&header.sentinel_ciphertext_base64)?;
        if sent_bytes.len() < 28 {
            return Err(SyncError::Protocol("sentinelCiphertextBase64 trop court".into()));
        }
        Ok(salt)
    }

    pub async fn setup_sync(
        &self,
        server_url: &str,
        access_token: &str,
        sync_secret_key: &str,
        device_name: Option<String>,
    ) -> Result<SyncStatusSummary, SyncError> {
        let normalized_url = validate_sync_server_url(server_url)?;
        validate_access_token(access_token)?;
        let iterations_for_init = self
            .kdf_iterations_override
            .unwrap_or(PRODUCTION_KDF_ITERATIONS);

        // Probe remote vault BEFORE touching any local vault / credentials / sync state!
        let remote_vault = self
            .transport
            .get_vault(&normalized_url, access_token)
            .await
            .map_err(map_transport_err)?;

        let (vault_id, vault_salt_b64, kdf_iterations) = match remote_vault {
            Some(header) => {
                // Validate header BEFORE PBKDF2
                let salt = self.validate_remote_vault_header(&header)?;
                let subkeys = self.derive_subkeys_for_vault(
                    sync_secret_key,
                    &salt,
                    header.kdf.iterations,
                )?;
                // Wrong-key sentinel check — aborts with ZERO local mutation on failure!
                verify_sentinel(&subkeys.sentinel_key, &header.sentinel_ciphertext_base64)
                    .map_err(|_| SyncError::WrongSecretKey)?;
                (header.vault_id, header.vault_salt_base64, header.kdf.iterations)
            }
            None => {
                // First device: initialize remote vault with encrypted sentinel
                let salt = generate_random_bytes::<VAULT_SALT_LEN>();
                let salt_b64 = encode_base64_standard(&salt);
                let subkeys =
                    self.derive_subkeys_for_vault(sync_secret_key, &salt, iterations_for_init)?;
                let sentinel_b64 = encrypt_sentinel(&subkeys.sentinel_key)?;
                let new_vault_id = new_uuid();
                let put_req = VaultPutRequest {
                    protocol_version: PROTOCOL_VERSION,
                    vault_id: new_vault_id.clone(),
                    vault_salt_base64: salt_b64.clone(),
                    kdf: KdfParams {
                        algorithm: KDF_ALGORITHM.to_string(),
                        iterations: iterations_for_init,
                        dk_len: KDF_DK_LEN,
                    },
                    sentinel_ciphertext_base64: sentinel_b64,
                };
                let created = self
                    .transport
                    .put_vault(&normalized_url, access_token, &put_req)
                    .await
                    .map_err(map_transport_err)?;
                (created.vault_id, created.vault_salt_base64, created.kdf.iterations)
            }
        };

        // Sentinel verified or remote vault created -> safe to persist credentials & mark existing local items for non-destructive merge
        let creds = SyncCredentials {
            server_url: normalized_url,
            access_token: access_token.to_string(),
            sync_secret_key: sync_secret_key.to_string(),
        };
        self.creds_store.save(&creds)?;

        let mut state = self.load_state().unwrap_or_else(|_| SyncState::new_default());
        if let Some(dn) = device_name {
            let trimmed = dn.trim();
            if !trimmed.is_empty() {
                state.device_name = trimmed.to_string();
            }
        }
        let vault_changed = state.vault_id.as_deref() != Some(vault_id.as_str());
        state.vault_id = Some(vault_id);
        state.vault_salt_base64 = Some(vault_salt_b64);
        state.kdf_iterations = kdf_iterations;
        state.last_error = None;
        if vault_changed {
            state.last_seq = 0;
            state.pushed_change_ids.clear();
            state.synced_session_ids.clear();
            state.tombstones.clear();
            state.pending_tombstones.clear();
            state.conflicts.clear();
            state.pending_reverts.clear();
            for meta in state.entity_meta.values_mut() {
                meta.dirty = true;
                meta.last_change_id.clear();
            }
            for tracker in state.book_trackers.values_mut() {
                tracker.dirty_metadata = true;
                tracker.has_confirmed_remote_blob = false;
                tracker.remote_blob_id = None;
                tracker.remote_thumbnail_blob_id = None;
                tracker.last_synced_progress_revision = 0;
                tracker.progress_base_revision = 0;
                tracker.last_metadata_change_id.clear();
            }
        }

        // Non-destructive migration of pre-existing local items
        let catalog = self.vault.load_catalog()?;
        let now = Utc::now();
        for book in &catalog.books {
            let tracker = state
                .book_trackers
                .entry(book.id.clone())
                .or_insert_with(|| BookSyncTracker {
                    progress_revision: if has_nontrivial_progress(book) { 1 } else { 0 },
                    progress_base_revision: 0,
                    last_synced_progress_revision: 0,
                    has_local_unsynced_progress: has_nontrivial_progress(book),
                    progress_updated_at: book.last_opened_at.unwrap_or(book.added_at),
                    progress_device_id: state.device_id.clone(),
                    progress_device_name: state.device_name.clone(),
                    metadata_updated_at: book.added_at,
                    last_metadata_change_id: String::new(),
                    remote_blob_id: None,
                    remote_thumbnail_blob_id: None,
                    has_confirmed_remote_blob: false,
                    dirty_metadata: true,
                });
            tracker.dirty_metadata = true;
            if vault_changed && has_nontrivial_progress(book) {
                tracker.has_local_unsynced_progress = true;
                tracker.progress_revision = tracker.progress_revision.max(1);
            }
        }
        for shelf in &catalog.shelves {
            let key = tombstone_key(EntityType::Shelf, &shelf.id);
            let entry = state.entity_meta.entry(key).or_insert(EntityLwwMeta {
                updated_at: shelf.created_at,
                last_change_id: String::new(),
                dirty: true,
            });
            if vault_changed {
                entry.dirty = true;
            }
        }
        for bm in &catalog.bookmarks {
            let key = tombstone_key(EntityType::Bookmark, &bm.id);
            let entry = state.entity_meta.entry(key).or_insert(EntityLwwMeta {
                updated_at: bm.created_at,
                last_change_id: String::new(),
                dirty: true,
            });
            if vault_changed {
                entry.dirty = true;
            }
        }
        for session in &catalog.reading_sessions {
            if !state.synced_session_ids.contains(&session.id) {
                state.dirty_session_ids.insert(session.id.clone());
            }
        }
        for ws in &catalog.web_sources {
            if !ws.is_built_in {
                let key = tombstone_key(EntityType::WebSource, &ws.id);
                let entry = state.entity_meta.entry(key).or_insert(EntityLwwMeta {
                    updated_at: now,
                    last_change_id: String::new(),
                    dirty: true,
                });
                if vault_changed {
                    entry.dirty = true;
                }
            }
        }

        self.save_state(&state)?;
        self.sync_now().await
    }

    pub async fn pair_from_uri(
        &self,
        uri: &str,
        device_name: Option<String>,
    ) -> Result<SyncStatusSummary, SyncError> {
        let bundle = decode_pairing_uri(uri)?;
        self.setup_sync(
            &bundle.server_url,
            &bundle.access_token,
            &bundle.sync_secret_key,
            device_name,
        )
        .await
    }

    pub fn disconnect_sync(&self) -> Result<(), SyncError> {
        self.creds_store.clear()?;
        self.vault.clear_sync_state()?;
        Ok(())
    }

    pub async fn reset_remote_vault(
        &self,
        new_sync_secret_key: Option<String>,
    ) -> Result<SyncStatusSummary, SyncError> {
        let _guard = self.sync_lock.lock().await;
        let mut creds = self.creds_store.load()?.ok_or(SyncError::NotConfigured)?;
        self.transport
            .delete_vault(&creds.server_url, &creds.access_token)
            .await
            .map_err(map_transport_err)?;

        if let Some(new_key) = new_sync_secret_key {
            creds.sync_secret_key = new_key;
        }
        // Clear old remote vault tracking while keeping all local books/shelves/bookmarks/sessions intact
        let old_state = self.load_state().unwrap_or_else(|_| SyncState::new_default());
        let mut fresh_state = SyncState::new_default();
        fresh_state.device_id = old_state.device_id;
        fresh_state.device_name = old_state.device_name;
        self.save_state(&fresh_state)?;
        drop(_guard);

        self.setup_sync(
            &creds.server_url,
            &creds.access_token,
            &creds.sync_secret_key,
            Some(fresh_state.device_name),
        )
        .await
    }

    // ------------------------------------------------------------------------
    // Core Sync Cycle (Pull -> Merge -> Push with 409 retry -> Auto-Download)
    // ------------------------------------------------------------------------

    pub async fn sync_now(&self) -> Result<SyncStatusSummary, SyncError> {
        let _guard = self.sync_lock.lock().await;
        self.is_syncing
            .store(true, std::sync::atomic::Ordering::SeqCst);
        let result = self.sync_now_locked().await;
        self.is_syncing
            .store(false, std::sync::atomic::Ordering::SeqCst);

        match result {
            Ok(()) => self.get_status(),
            Err(err) => {
                if let Ok(mut state) = self.load_state() {
                    state.last_error = Some(err.to_string());
                    let _ = self.save_state(&state);
                }
                Err(err)
            }
        }
    }

    async fn sync_now_locked(&self) -> Result<(), SyncError> {
        let creds = self.creds_store.load()?.ok_or(SyncError::NotConfigured)?;
        let mut state = self.load_state()?;
        let salt_b64 = state
            .vault_salt_base64
            .clone()
            .ok_or(SyncError::NotConfigured)?;
        let salt = decode_base64_standard_strict(&salt_b64)?;
        let subkeys =
            self.derive_subkeys_for_vault(&creds.sync_secret_key, &salt, state.kdf_iterations)?;
        let mut catalog = self.vault.load_catalog()?;

        // ====================================================================
        // PHASE 1: Pull ALL pages until hasMore == false BEFORE deduplicating or pushing!
        // ====================================================================
        loop {
            let prev_seq = state.last_seq;
            let page = self
                .transport
                .get_changes(&creds.server_url, &creds.access_token, state.last_seq, 200)
                .await
                .map_err(map_transport_err)?;

            for item in page.changes {
                if item.seq > state.last_seq {
                    state.last_seq = item.seq;
                }
                // Echo filtering strictly via persisted pushedChangeIds (NEVER outer deviceId)
                if state.pushed_change_ids.contains(&item.change_id) {
                    continue;
                }
                self.apply_remote_change_item(&item, &subkeys, &mut catalog, &mut state)?;
            }

            if !page.has_more {
                break;
            }

            // Guard against non-advancing hasMore == true responses (prevents infinite pull loop)
            if state.last_seq <= prev_seq {
                return Err(SyncError::Protocol(
                    "Réponse serveur incohérente : hasMore=true sans progression de seq".into(),
                ));
            }
        }

        // Deferred §6.1 same-sha256 canonical deduplication AFTER all remote tombstones & updates
        // in the change log have been applied!
        self.reconcile_same_sha256_duplicates(&mut catalog, &mut state)?;

        // Persist pulled & reconciled state before pushing so no remote progress is lost if push fails
        self.vault.save_catalog(&catalog)?;
        self.save_state(&state)?;

        // ====================================================================
        // PHASE 2: Build & Push local changes (with blob pre-upload & 409 retry)
        // ====================================================================
        self.push_pending_changes(&creds, &subkeys, &catalog, &mut state)
            .await?;

        // ====================================================================
        // PHASE 3: Background Auto-Download (§6.5, skipping evictedBookIDs)
        // ====================================================================
        let local_prefs = self.vault.load_local_prefs()?;
        for book in &catalog.books {
            if !self.vault.has_local_book_file(&book.id, book.format)
                && !local_prefs.evicted_book_ids.contains(&book.id)
            {
                let expected_blob_id = state
                    .book_trackers
                    .get(&book.id)
                    .and_then(|t| t.remote_blob_id.clone())
                    .unwrap_or_else(|| {
                        derive_blob_id(&subkeys.blob_id_key, "book", &book.sha256)
                            .unwrap_or_default()
                    });
                if is_valid_lowercase_hex_64(&expected_blob_id) {
                    if let Ok(ciphertext) = self
                        .transport
                        .get_blob(&creds.server_url, &creds.access_token, &expected_blob_id)
                        .await
                    {
                        let aad = blob_aad(&expected_blob_id);
                        let plaintext = aead_open(&subkeys.blob_key, &ciphertext, aad.as_bytes())?;
                        // Mandatory SHA-256 verification after decryption!
                        if sha256_hex(&plaintext) != book.sha256.to_ascii_lowercase() {
                            return Err(SyncError::Protocol(format!(
                                "SHA-256 du livre {} non conforme après déchiffrement",
                                book.id
                            )));
                        }
                        self.vault
                            .store_book_bytes(&book.id, book.format, &plaintext)?;
                    }
                }
            }

            if book.has_thumbnail && self.vault.load_thumbnail(&book.id)?.is_none() {
                if let Some(thumb_blob_id) = state
                    .book_trackers
                    .get(&book.id)
                    .and_then(|t| t.remote_thumbnail_blob_id.clone())
                {
                    if is_valid_lowercase_hex_64(&thumb_blob_id) {
                        if let Ok(ciphertext) = self
                            .transport
                            .get_blob(&creds.server_url, &creds.access_token, &thumb_blob_id)
                            .await
                        {
                            let aad = blob_aad(&thumb_blob_id);
                            if let Ok(plaintext) =
                                aead_open(&subkeys.blob_key, &ciphertext, aad.as_bytes())
                            {
                                let _ = self.vault.save_thumbnail(&book.id, &plaintext);
                            }
                        }
                    }
                }
            }
        }

        state.last_synced_at = Some(Utc::now());
        state.last_error = None;
        self.save_state(&state)?;
        Ok(())
    }

    fn apply_remote_change_item(
        &self,
        item: &ChangeLogItem,
        subkeys: &SyncSubkeys,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) -> Result<(), SyncError> {
        if !is_valid_lowercase_uuid(&item.entity_id) || !is_valid_lowercase_uuid(&item.change_id) {
            return Err(SyncError::Protocol("UUID d'enveloppe non canonique".into()));
        }

        let aad = record_aad(item.entity_type.as_str(), &item.entity_id, &item.change_id);
        let combined = decode_base64_standard_strict(&item.ciphertext_base64)?;
        let plaintext = aead_open(&subkeys.record_key, &combined, aad.as_bytes())?;

        match item.entity_type {
            EntityType::Book => {
                let record: BookSyncRecord = serde_json::from_slice(&plaintext)
                    .map_err(|e| SyncError::Protocol(format!("BookSyncRecord invalide: {e}")))?;
                if record.id != item.entity_id {
                    return Err(SyncError::Protocol(
                        "Incohérence record.id != envelope.entityId".into(),
                    ));
                }
                self.apply_remote_book(record, &item.change_id, catalog, state)?;
            }
            EntityType::Shelf => {
                let record: ShelfSyncRecord = serde_json::from_slice(&plaintext)
                    .map_err(|e| SyncError::Protocol(format!("ShelfSyncRecord invalide: {e}")))?;
                if record.id != item.entity_id {
                    return Err(SyncError::Protocol(
                        "Incohérence shelf record.id != envelope.entityId".into(),
                    ));
                }
                self.apply_remote_shelf(record, &item.change_id, catalog, state);
            }
            EntityType::Bookmark => {
                let record: BookmarkSyncRecord = serde_json::from_slice(&plaintext)
                    .map_err(|e| SyncError::Protocol(format!("BookmarkSyncRecord invalide: {e}")))?;
                if record.id != item.entity_id {
                    return Err(SyncError::Protocol(
                        "Incohérence bookmark record.id != envelope.entityId".into(),
                    ));
                }
                self.apply_remote_bookmark(record, &item.change_id, catalog, state);
            }
            EntityType::ReadingSession => {
                let record: ReadingSessionSyncRecord = serde_json::from_slice(&plaintext)
                    .map_err(|e| {
                        SyncError::Protocol(format!("ReadingSessionSyncRecord invalide: {e}"))
                    })?;
                if record.id != item.entity_id {
                    return Err(SyncError::Protocol(
                        "Incohérence session record.id != envelope.entityId".into(),
                    ));
                }
                self.apply_remote_session(record, catalog, state);
            }
            EntityType::WebSource => {
                let record: WebSourceSyncRecord = serde_json::from_slice(&plaintext)
                    .map_err(|e| {
                        SyncError::Protocol(format!("WebSourceSyncRecord invalide: {e}"))
                    })?;
                if record.id != item.entity_id {
                    return Err(SyncError::Protocol(
                        "Incohérence web_source record.id != envelope.entityId".into(),
                    ));
                }
                self.apply_remote_web_source(record, &item.change_id, catalog, state);
            }
        }
        Ok(())
    }

    fn apply_remote_book(
        &self,
        record: BookSyncRecord,
        change_id: &str,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) -> Result<(), SyncError> {
        let tkey = tombstone_key(EntityType::Book, &record.id);

        // Terminal tombstone handling (§6.4 + §6.1 merge remapping)
        if let Some(deleted_at) = record.deleted_at {
            state.tombstones.insert(
                tkey,
                TombstoneEntry {
                    entity_type: EntityType::Book,
                    entity_id: record.id.clone(),
                    deleted_at,
                    change_id: change_id.to_string(),
                    merged_into_book_id: record.merged_into_book_id.clone(),
                },
            );
            state.book_trackers.remove(&record.id);
            state.conflicts.remove(&record.id);
            state.pending_reverts.remove(&record.id);
            state
                .pending_tombstones
                .retain(|p| !(p.entity_type == EntityType::Book && p.entity_id == record.id));

            // If tombstoned by offline same-sha256 merge, remap local ReadingSessions & unsynced Bookmarks!
            if let Some(winner_id) = record.merged_into_book_id.as_deref() {
                if is_valid_lowercase_uuid(winner_id) {
                    // Preserve local encrypted book/thumbnail on winner if winner does not yet have it
                    if let Some(winner_fmt) = catalog
                        .books
                        .iter()
                        .find(|b| b.id == winner_id)
                        .map(|b| b.format)
                    {
                        if !self.vault.has_local_book_file(winner_id, winner_fmt)
                            && self.vault.has_local_book_file(&record.id, record.format)
                        {
                            if let Ok(bytes) = self.vault.load_book_bytes(&record.id) {
                                let _ = self.vault.store_book_bytes(winner_id, winner_fmt, &bytes);
                            }
                        }
                        if self.vault.load_thumbnail(winner_id).ok().flatten().is_none() {
                            if let Ok(Some(thumb)) = self.vault.load_thumbnail(&record.id) {
                                let _ = self.vault.save_thumbnail(winner_id, &thumb);
                            }
                        }
                    }
                    for session in &mut catalog.reading_sessions {
                        if session.book_id == record.id {
                            session.book_id = winner_id.to_string();
                        }
                    }
                    for bm in &mut catalog.bookmarks {
                        if bm.book_id == record.id {
                            bm.book_id = winner_id.to_string();
                        }
                    }
                }
            } else {
                // Normal "Supprimer partout": drop bookmarks for deleted book, PRESERVE ReadingSessions!
                catalog.bookmarks.retain(|bm| bm.book_id != record.id);
            }

            catalog.books.retain(|b| b.id != record.id);
            let _ = self.vault.delete_book_preserving_sessions(&record.id);
            return Ok(());
        }

        // Persistent tombstone anti-resurrection check (§6.4)
        if state.tombstones.contains_key(&tkey) {
            return Ok(());
        }

        // Case A: Book already exists locally with same ID
        if let Some(local_idx) = catalog.books.iter().position(|b| b.id == record.id) {
            let local_book = &mut catalog.books[local_idx];
            let device_id = state.device_id.clone();
            let device_name = state.device_name.clone();
            let tracker = state
                .book_trackers
                .entry(record.id.clone())
                .or_insert_with(|| BookSyncTracker {
                    progress_revision: 0,
                    progress_base_revision: 0,
                    last_synced_progress_revision: 0,
                    has_local_unsynced_progress: false,
                    progress_updated_at: local_book.last_opened_at.unwrap_or(local_book.added_at),
                    progress_device_id: device_id.clone(),
                    progress_device_name: device_name.clone(),
                    metadata_updated_at: local_book.added_at,
                    last_metadata_change_id: String::new(),
                    remote_blob_id: Some(record.blob_id.clone()),
                    remote_thumbnail_blob_id: record.thumbnail_blob_id.clone(),
                    has_confirmed_remote_blob: true,
                    dirty_metadata: false,
                });

            tracker.remote_blob_id = Some(record.blob_id.clone());
            tracker.has_confirmed_remote_blob = true;
            if record.thumbnail_blob_id.is_some() {
                tracker.remote_thumbnail_blob_id = record.thumbnail_blob_id.clone();
            }

            // Metadata LWW (§6.4) — NEVER overwrites local-only preferredTheme/autoCropMargins/prefersReflowMode
            let incoming_meta_wins = record.metadata_updated_at > tracker.metadata_updated_at
                || (record.metadata_updated_at == tracker.metadata_updated_at
                    && change_id > tracker.last_metadata_change_id.as_str());
            if incoming_meta_wins {
                local_book.title = record.title.clone();
                local_book.author = record.author.clone();
                local_book.is_favorite = record.is_favorite;
                local_book.shelf_ids = record.shelf_ids.clone();
                local_book.has_thumbnail = local_book.has_thumbnail || record.has_thumbnail;
                if record.page_count > 0 {
                    local_book.page_count = record.page_count;
                }
                if let Some(remote_opened) = record.last_opened_at {
                    local_book.last_opened_at = match local_book.last_opened_at {
                        Some(lo) if lo > remote_opened => Some(lo),
                        _ => Some(remote_opened),
                    };
                }
                tracker.metadata_updated_at = record.metadata_updated_at;
                tracker.last_metadata_change_id = change_id.to_string();
                tracker.dirty_metadata = false;
            }

            // Progress resolution (§6.2 & §6.3)
            let progress_differs = !progress_equals(local_book, &record);

            // Check if an existing ProgressConflict is causally superseded by R
            if let Some(existing_conflict) = state.conflicts.get(&record.id) {
                let max_conflict_rev = existing_conflict
                    .local
                    .revision
                    .max(existing_conflict.remote.revision);
                if record.progress_base_revision >= max_conflict_rev
                    && record.progress_revision > max_conflict_rev
                {
                    state.conflicts.remove(&record.id);
                    apply_remote_progress_with_revert(
                        local_book,
                        tracker,
                        &record,
                        &mut state.pending_reverts,
                        progress_differs,
                    );
                    return Ok(());
                }
            }

            // §6.2 Causal descent check (applies for forward jumps, backward jumps & status changes)
            let is_causal_descent = !tracker.has_local_unsynced_progress
                && record.progress_base_revision >= tracker.progress_revision
                && record.progress_revision > tracker.progress_revision;

            if is_causal_descent {
                apply_remote_progress_with_revert(
                    local_book,
                    tracker,
                    &record,
                    &mut state.pending_reverts,
                    progress_differs,
                );
                return Ok(());
            }

            // §6.3 True offline divergence check (pre-push & post-push concurrent races)
            if record.progress_device_id != state.device_id {
                let pre_push_divergence = tracker.has_local_unsynced_progress
                    && (record.progress_revision > tracker.last_synced_progress_revision
                        || (record.progress_revision == tracker.last_synced_progress_revision
                            && progress_differs));

                let post_push_race = !tracker.has_local_unsynced_progress
                    && ((record.progress_base_revision < tracker.progress_revision
                        && (record.progress_revision >= tracker.progress_revision
                            || record.progress_revision > tracker.progress_base_revision))
                        || (record.progress_revision == tracker.progress_revision
                            && progress_differs));

                if pre_push_divergence || post_push_race {
                    if !progress_differs {
                        // Both devices converged on identical spot & status: converge silently
                        tracker.progress_revision =
                            tracker.progress_revision.max(record.progress_revision);
                        tracker.progress_base_revision =
                            tracker.progress_base_revision.max(record.progress_base_revision);
                        tracker.last_synced_progress_revision = tracker
                            .last_synced_progress_revision
                            .max(record.progress_revision);
                    } else {
                        // True conflict: preserve local position, store persistent ProgressConflict
                        let conflict = ProgressConflict {
                            book_id: local_book.id.clone(),
                            local: snapshot_from_local(local_book, tracker),
                            remote: snapshot_from_remote(&record),
                        };
                        state.conflicts.insert(local_book.id.clone(), conflict);
                    }
                }
            }

            return Ok(());
        }

        // Case B: Brand-new remote book (same-sha256 §6.1 dedup is intentionally deferred
        // until AFTER Phase 1 pull completes so all remote tombstones remove merged losers first!)
        let new_book = book_from_sync_record(&record);
        state.book_trackers.insert(
            new_book.id.clone(),
            BookSyncTracker {
                progress_revision: record.progress_revision,
                progress_base_revision: record.progress_base_revision,
                last_synced_progress_revision: record.progress_revision,
                has_local_unsynced_progress: false,
                progress_updated_at: record.progress_updated_at,
                progress_device_id: record.progress_device_id,
                progress_device_name: record.progress_device_name,
                metadata_updated_at: record.metadata_updated_at,
                last_metadata_change_id: change_id.to_string(),
                remote_blob_id: Some(record.blob_id),
                remote_thumbnail_blob_id: record.thumbnail_blob_id,
                has_confirmed_remote_blob: true,
                dirty_metadata: false,
            },
        );
        catalog.books.push(new_book);
        Ok(())
    }

    /// Post-pull §6.1 offline same-`sha256` canonical Book.id deduplication pass.
    /// Runs ONLY after Phase 1 reaches `hasMore == false`, ensuring already-tombstoned losers
    /// in the change log have been removed before dedup inspects active books.
    fn reconcile_same_sha256_duplicates(
        &self,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) -> Result<(), SyncError> {
        let mut by_sha: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for book in &catalog.books {
            if !book.is_intentional_duplicate {
                by_sha
                    .entry(book.sha256.to_ascii_lowercase())
                    .or_default()
                    .push(book.id.clone());
            }
        }

        for (_sha, mut ids) in by_sha {
            if ids.len() < 2 {
                continue;
            }
            // Canonical winner W: earliest addedAt (UTC millis), tie-break smaller lowercase UUID
            ids.sort_by(|a, b| {
                let ba = catalog.books.iter().find(|x| x.id == *a);
                let bb = catalog.books.iter().find(|x| x.id == *b);
                let ka = ba.map(|x| (x.added_at.timestamp_millis(), x.id.as_str()));
                let kb = bb.map(|x| (x.added_at.timestamp_millis(), x.id.as_str()));
                ka.cmp(&kb)
            });

            let winner_id = ids[0].clone();
            for loser_id in ids.into_iter().skip(1) {
                self.merge_canonical_duplicate_pair(&winner_id, &loser_id, catalog, state)?;
            }
        }

        Ok(())
    }

    fn merge_canonical_duplicate_pair(
        &self,
        winner_id: &str,
        loser_id: &str,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) -> Result<(), SyncError> {
        let Some(loser_idx) = catalog.books.iter().position(|b| b.id == loser_id) else {
            return Ok(());
        };
        let loser_book = catalog.books.remove(loser_idx);
        let loser_tracker = state.book_trackers.remove(loser_id);
        state.conflicts.remove(loser_id);
        state.pending_reverts.remove(loser_id);

        let Some(winner_idx) = catalog.books.iter().position(|b| b.id == winner_id) else {
            catalog.books.push(loser_book);
            return Ok(());
        };
        let mut winner = catalog.books[winner_idx].clone();
        let winner_tracker = state.book_trackers.get(winner_id).cloned();
        let now = Utc::now();

        // Preserve local-only reader overrides from whichever copy has them
        if winner.preferred_theme.is_none() {
            winner.preferred_theme = loser_book.preferred_theme;
        }
        winner.auto_crop_margins = winner.auto_crop_margins || loser_book.auto_crop_margins;
        winner.prefers_reflow_mode = winner.prefers_reflow_mode || loser_book.prefers_reflow_mode;

        // Move encrypted local file & thumbnail from loser -> winner if winner does not have them yet
        if !self.vault.has_local_book_file(&winner.id, winner.format)
            && self.vault.has_local_book_file(&loser_book.id, loser_book.format)
        {
            if let Ok(bytes) = self.vault.load_book_bytes(&loser_book.id) {
                let _ = self.vault.store_book_bytes(&winner.id, winner.format, &bytes);
            }
        }
        if self.vault.load_thumbnail(&winner.id).ok().flatten().is_none() {
            if let Ok(Some(thumb)) = self.vault.load_thumbnail(&loser_book.id) {
                let _ = self.vault.save_thumbnail(&winner.id, &thumb);
                winner.has_thumbnail = true;
            }
        }
        let _ = self.vault.delete_book_preserving_sessions(&loser_book.id);

        // Merge shelfIDs (deduplicated union), isFavorite (OR), lastOpenedAt (latest)
        let mut shelf_seen = HashSet::new();
        let mut merged_shelves = Vec::new();
        for sid in winner.shelf_ids.iter().chain(loser_book.shelf_ids.iter()) {
            if shelf_seen.insert(sid.clone()) {
                merged_shelves.push(sid.clone());
            }
        }
        winner.shelf_ids = merged_shelves;
        winner.is_favorite = winner.is_favorite || loser_book.is_favorite;
        winner.last_opened_at = match (winner.last_opened_at, loser_book.last_opened_at) {
            (Some(a), Some(b)) => Some(a.max(b)),
            (Some(a), None) => Some(a),
            (None, Some(b)) => Some(b),
            (None, None) => None,
        };
        winner.has_thumbnail = winner.has_thumbnail || loser_book.has_thumbnail;

        // Metadata from newer metadataUpdatedAt (tie-break: winner W)
        let w_meta_ts = winner_tracker
            .as_ref()
            .map(|t| t.metadata_updated_at)
            .unwrap_or(winner.added_at);
        let l_meta_ts = loser_tracker
            .as_ref()
            .map(|t| t.metadata_updated_at)
            .unwrap_or(loser_book.added_at);
        if l_meta_ts > w_meta_ts {
            winner.title = loser_book.title.clone();
            winner.author = loser_book.author.clone();
            if loser_book.page_count > 0 {
                winner.page_count = loser_book.page_count;
            }
        }

        // Progress merge
        let w_nt = has_nontrivial_progress(&winner);
        let l_nt = has_nontrivial_progress(&loser_book);
        let w_rev = winner_tracker
            .as_ref()
            .map(|t| t.progress_revision)
            .unwrap_or(if w_nt { 1 } else { 0 });
        let l_rev = loser_tracker
            .as_ref()
            .map(|t| t.progress_revision)
            .unwrap_or(if l_nt { 1 } else { 0 });
        let max_rev = w_rev.max(l_rev);
        let mut winner_progress_rev = max_rev;

        if w_nt && l_nt && !book_progress_equals(&winner, &loser_book) {
            let w_snap = ProgressSnapshot {
                current_page_index: winner.current_page_index,
                current_chapter_index: winner.current_chapter_index,
                chapter_progress_fraction: winner.chapter_progress_fraction,
                progress_percent: winner.progress_percent(),
                status: winner.status,
                device_id: winner_tracker
                    .as_ref()
                    .map(|t| t.progress_device_id.clone())
                    .unwrap_or_else(|| state.device_id.clone()),
                device_name: winner_tracker
                    .as_ref()
                    .map(|t| t.progress_device_name.clone())
                    .unwrap_or_else(|| state.device_name.clone()),
                updated_at: winner_tracker
                    .as_ref()
                    .map(|t| t.progress_updated_at)
                    .unwrap_or(now),
                revision: w_rev,
            };
            let l_snap = ProgressSnapshot {
                current_page_index: loser_book.current_page_index,
                current_chapter_index: loser_book.current_chapter_index,
                chapter_progress_fraction: loser_book.chapter_progress_fraction,
                progress_percent: loser_book.progress_percent(),
                status: loser_book.status,
                device_id: loser_tracker
                    .as_ref()
                    .map(|t| t.progress_device_id.clone())
                    .unwrap_or_else(|| state.device_id.clone()),
                device_name: loser_tracker
                    .as_ref()
                    .map(|t| t.progress_device_name.clone())
                    .unwrap_or_else(|| state.device_name.clone()),
                updated_at: loser_tracker
                    .as_ref()
                    .map(|t| t.progress_updated_at)
                    .unwrap_or(now),
                revision: l_rev,
            };
            let loser_is_local = loser_tracker
                .as_ref()
                .map(|t| t.progress_device_id == state.device_id)
                .unwrap_or(false)
                && !winner_tracker
                    .as_ref()
                    .map(|t| t.progress_device_id == state.device_id)
                    .unwrap_or(false);

            let (local_snap, remote_snap) = if loser_is_local {
                // Keep local reading position on winner while conflict is pending
                winner.current_page_index = loser_book.current_page_index;
                winner.current_chapter_index = loser_book.current_chapter_index;
                winner.chapter_progress_fraction = loser_book.chapter_progress_fraction;
                winner.status = loser_book.status;
                (l_snap, w_snap)
            } else {
                (w_snap, l_snap)
            };
            state.conflicts.insert(
                winner.id.clone(),
                ProgressConflict {
                    book_id: winner.id.clone(),
                    local: local_snap,
                    remote: remote_snap,
                },
            );
        } else if l_nt && !w_nt {
            winner.current_page_index = loser_book.current_page_index;
            winner.current_chapter_index = loser_book.current_chapter_index;
            winner.chapter_progress_fraction = loser_book.chapter_progress_fraction;
            winner.status = loser_book.status;
            winner_progress_rev = l_rev.max(1);
        } else if w_nt && !l_nt {
            winner_progress_rev = w_rev.max(1);
        }

        // Remap all Bookmarks & ReadingSessions from loser_id -> winner.id and mark dirty for push!
        for bm in &mut catalog.bookmarks {
            if bm.book_id == loser_book.id {
                bm.book_id = winner.id.clone();
                let key = tombstone_key(EntityType::Bookmark, &bm.id);
                state.entity_meta.insert(
                    key,
                    EntityLwwMeta {
                        updated_at: now,
                        last_change_id: String::new(),
                        dirty: true,
                    },
                );
            }
        }
        for session in &mut catalog.reading_sessions {
            if session.book_id == loser_book.id {
                session.book_id = winner.id.clone();
                state.dirty_session_ids.insert(session.id.clone());
            }
        }

        let merged_blob_id = winner_tracker
            .as_ref()
            .and_then(|t| t.remote_blob_id.clone())
            .or_else(|| loser_tracker.as_ref().and_then(|t| t.remote_blob_id.clone()));
        let merged_thumb_id = winner_tracker
            .as_ref()
            .and_then(|t| t.remote_thumbnail_blob_id.clone())
            .or_else(|| {
                loser_tracker
                    .as_ref()
                    .and_then(|t| t.remote_thumbnail_blob_id.clone())
            });
        let merged_confirmed = winner_tracker
            .as_ref()
            .map(|t| t.has_confirmed_remote_blob)
            .unwrap_or(false)
            || loser_tracker
                .as_ref()
                .map(|t| t.has_confirmed_remote_blob)
                .unwrap_or(false);

        // Update winner in catalog & mark dirty so winner is emitted FIRST with blobRefsAdd
        catalog.books[winner_idx] = winner.clone();
        state.book_trackers.insert(
            winner.id.clone(),
            BookSyncTracker {
                progress_revision: winner_progress_rev,
                progress_base_revision: max_rev,
                last_synced_progress_revision: max_rev,
                has_local_unsynced_progress: false,
                progress_updated_at: now,
                progress_device_id: state.device_id.clone(),
                progress_device_name: state.device_name.clone(),
                metadata_updated_at: now.max(w_meta_ts).max(l_meta_ts),
                last_metadata_change_id: winner_tracker
                    .as_ref()
                    .map(|t| t.last_metadata_change_id.clone())
                    .unwrap_or_default(),
                remote_blob_id: merged_blob_id.clone(),
                remote_thumbnail_blob_id: merged_thumb_id.clone(),
                has_confirmed_remote_blob: merged_confirmed,
                dirty_metadata: true,
            },
        );

        // Tombstone loser with mergedIntoBookId = winner.id (emitted AFTER winner in same batch!)
        let loser_tkey = tombstone_key(EntityType::Book, &loser_book.id);
        state.tombstones.insert(
            loser_tkey,
            TombstoneEntry {
                entity_type: EntityType::Book,
                entity_id: loser_book.id.clone(),
                deleted_at: now,
                change_id: new_uuid(),
                merged_into_book_id: Some(winner.id.clone()),
            },
        );
        state
            .pending_tombstones
            .retain(|p| !(p.entity_type == EntityType::Book && p.entity_id == loser_book.id));
        state.pending_tombstones.push(PendingTombstonePush {
            entity_type: EntityType::Book,
            entity_id: loser_book.id.clone(),
            deleted_at: now,
            merged_into_book_id: Some(winner.id),
            deleted_book: Some(loser_book),
            deleted_book_blob_id: loser_tracker
                .as_ref()
                .and_then(|t| t.remote_blob_id.clone())
                .or(merged_blob_id),
            deleted_book_thumbnail_blob_id: loser_tracker
                .as_ref()
                .and_then(|t| t.remote_thumbnail_blob_id.clone()),
            deleted_shelf: None,
            deleted_bookmark: None,
            deleted_web_source: None,
        });

        Ok(())
    }

    fn apply_remote_shelf(
        &self,
        record: ShelfSyncRecord,
        change_id: &str,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) {
        let key = tombstone_key(EntityType::Shelf, &record.id);
        if let Some(t) = state.tombstones.get(&key) {
            let incoming_ts = record.deleted_at.unwrap_or(record.updated_at);
            if incoming_ts < t.deleted_at
                || (incoming_ts == t.deleted_at && change_id <= t.change_id.as_str())
            {
                return;
            }
        }
        if let Some(deleted_at) = record.deleted_at {
            state.tombstones.insert(
                key.clone(),
                TombstoneEntry {
                    entity_type: EntityType::Shelf,
                    entity_id: record.id.clone(),
                    deleted_at,
                    change_id: change_id.to_string(),
                    merged_into_book_id: None,
                },
            );
            state.entity_meta.remove(&key);
            state
                .pending_tombstones
                .retain(|p| !(p.entity_type == EntityType::Shelf && p.entity_id == record.id));
            catalog.shelves.retain(|s| s.id != record.id);
            for book in &mut catalog.books {
                book.shelf_ids.retain(|sid| sid != &record.id);
            }
            return;
        }
        if let Some(meta) = state.entity_meta.get(&key) {
            if record.updated_at < meta.updated_at
                || (record.updated_at == meta.updated_at
                    && change_id <= meta.last_change_id.as_str())
            {
                return;
            }
        }
        let shelf = Shelf {
            id: record.id.clone(),
            name: record.name,
            created_at: record.created_at,
            sort_order: record.sort_order,
        };
        if let Some(existing) = catalog.shelves.iter_mut().find(|s| s.id == shelf.id) {
            *existing = shelf;
        } else {
            catalog.shelves.push(shelf);
        }
        state.entity_meta.insert(
            key,
            EntityLwwMeta {
                updated_at: record.updated_at,
                last_change_id: change_id.to_string(),
                dirty: false,
            },
        );
    }

    fn apply_remote_bookmark(
        &self,
        record: BookmarkSyncRecord,
        change_id: &str,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) {
        let key = tombstone_key(EntityType::Bookmark, &record.id);
        if let Some(t) = state.tombstones.get(&key) {
            let incoming_ts = record.deleted_at.unwrap_or(record.updated_at);
            if incoming_ts < t.deleted_at
                || (incoming_ts == t.deleted_at && change_id <= t.change_id.as_str())
            {
                return;
            }
        }
        if let Some(deleted_at) = record.deleted_at {
            state.tombstones.insert(
                key.clone(),
                TombstoneEntry {
                    entity_type: EntityType::Bookmark,
                    entity_id: record.id.clone(),
                    deleted_at,
                    change_id: change_id.to_string(),
                    merged_into_book_id: None,
                },
            );
            state.entity_meta.remove(&key);
            state
                .pending_tombstones
                .retain(|p| !(p.entity_type == EntityType::Bookmark && p.entity_id == record.id));
            catalog.bookmarks.retain(|b| b.id != record.id);
            return;
        }
        // Remap bookmark if its target book was merged into a canonical winner
        let mut target_book_id = record.book_id.clone();
        let book_tkey = tombstone_key(EntityType::Book, &target_book_id);
        if let Some(book_tomb) = state.tombstones.get(&book_tkey) {
            if let Some(winner) = &book_tomb.merged_into_book_id {
                target_book_id = winner.clone();
            } else {
                // Book was permanently deleted; do not resurrect orphan bookmark
                return;
            }
        }

        if let Some(meta) = state.entity_meta.get(&key) {
            if record.updated_at < meta.updated_at
                || (record.updated_at == meta.updated_at
                    && change_id <= meta.last_change_id.as_str())
            {
                return;
            }
        }
        let bm = Bookmark {
            id: record.id.clone(),
            book_id: target_book_id,
            page_index: record.page_index,
            excerpt: record.excerpt,
            created_at: record.created_at,
            chapter_progress_fraction: record.chapter_progress_fraction,
            chapter_title: record.chapter_title,
        };
        if let Some(existing) = catalog.bookmarks.iter_mut().find(|b| b.id == bm.id) {
            *existing = bm;
        } else {
            catalog.bookmarks.push(bm);
        }
        state.entity_meta.insert(
            key,
            EntityLwwMeta {
                updated_at: record.updated_at,
                last_change_id: change_id.to_string(),
                dirty: false,
            },
        );
    }

    fn apply_remote_session(
        &self,
        record: ReadingSessionSyncRecord,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) {
        // Resolve mergedIntoBookId if target book was already merged
        let mut resolved_book_id = record.book_id.clone();
        let book_tkey = tombstone_key(EntityType::Book, &resolved_book_id);
        if let Some(book_tomb) = state.tombstones.get(&book_tkey) {
            if let Some(winner) = &book_tomb.merged_into_book_id {
                resolved_book_id = winner.clone();
            }
        }

        if let Some(existing) = catalog.reading_sessions.iter_mut().find(|s| s.id == record.id) {
            // Immutable timing fields; ONLY bookID may update on canonical merge remapping
            if existing.book_id != resolved_book_id {
                existing.book_id = resolved_book_id;
            }
        } else {
            catalog.reading_sessions.push(ReadingSession {
                id: record.id.clone(),
                book_id: resolved_book_id,
                started_at: record.started_at,
                ended_at: record.ended_at,
                active_duration_seconds: record.active_duration_seconds,
            });
        }
        state.synced_session_ids.insert(record.id);
    }

    fn apply_remote_web_source(
        &self,
        record: WebSourceSyncRecord,
        change_id: &str,
        catalog: &mut LibraryCatalog,
        state: &mut SyncState,
    ) {
        if record.is_built_in {
            return;
        }
        let key = tombstone_key(EntityType::WebSource, &record.id);
        if let Some(t) = state.tombstones.get(&key) {
            let incoming_ts = record.deleted_at.unwrap_or(record.updated_at);
            if incoming_ts < t.deleted_at
                || (incoming_ts == t.deleted_at && change_id <= t.change_id.as_str())
            {
                return;
            }
        }
        if let Some(deleted_at) = record.deleted_at {
            state.tombstones.insert(
                key.clone(),
                TombstoneEntry {
                    entity_type: EntityType::WebSource,
                    entity_id: record.id.clone(),
                    deleted_at,
                    change_id: change_id.to_string(),
                    merged_into_book_id: None,
                },
            );
            state.entity_meta.remove(&key);
            state
                .pending_tombstones
                .retain(|p| !(p.entity_type == EntityType::WebSource && p.entity_id == record.id));
            catalog.web_sources.retain(|w| w.id != record.id);
            return;
        }
        if let Some(meta) = state.entity_meta.get(&key) {
            if record.updated_at < meta.updated_at
                || (record.updated_at == meta.updated_at
                    && change_id <= meta.last_change_id.as_str())
            {
                return;
            }
        }
        let ws = WebSource {
            id: record.id.clone(),
            name: record.name,
            base_url_string: record.base_url_string,
            allowed_hosts: record.allowed_hosts,
            is_enabled: record.is_enabled,
            is_built_in: false,
            created_at: record.created_at,
        };
        if let Some(existing) = catalog.web_sources.iter_mut().find(|w| w.id == ws.id) {
            *existing = ws;
        } else {
            catalog.web_sources.push(ws);
        }
        state.entity_meta.insert(
            key,
            EntityLwwMeta {
                updated_at: record.updated_at,
                last_change_id: change_id.to_string(),
                dirty: false,
            },
        );
    }

    async fn push_pending_changes(
        &self,
        creds: &SyncCredentials,
        subkeys: &SyncSubkeys,
        catalog: &LibraryCatalog,
        state: &mut SyncState,
    ) -> Result<(), SyncError> {
        enum UploadItemMeta {
            Book {
                book_id: String,
                pushed_rev: i64,
                blob_id: String,
                thumb_blob_id: Option<String>,
                change_id: String,
            },
            Entity {
                key: String,
                change_id: String,
            },
            Session {
                session_id: String,
            },
            Tombstone {
                entity_type: EntityType,
                entity_id: String,
            },
        }

        // Map blobId -> plaintext bytes for upload and 409 missing_blob retries
        let mut blob_plaintexts: HashMap<String, Vec<u8>> = HashMap::new();
        let mut upload_entries: Vec<(ChangeUploadItem, UploadItemMeta)> = Vec::new();

        // 1. Dirty active books FIRST (guarantees §6.1 winner W with blobRefsAdd precedes loser L!)
        for book in &catalog.books {
            let Some(tracker) = state.book_trackers.get(&book.id) else {
                continue;
            };
            if !tracker.dirty_metadata && !tracker.has_local_unsynced_progress {
                continue;
            }

            let blob_id = derive_blob_id(&subkeys.blob_id_key, "book", &book.sha256)?;
            let mut blob_refs_add = Vec::new();
            if self.vault.has_local_book_file(&book.id, book.format) {
                let plain = self.vault.load_book_bytes(&book.id)?;
                blob_plaintexts.insert(blob_id.clone(), plain);
            }
            blob_refs_add.push(blob_id.clone());

            let mut thumbnail_blob_id = tracker.remote_thumbnail_blob_id.clone();
            if let Ok(Some(thumb_bytes)) = self.vault.load_thumbnail(&book.id) {
                let thumb_sha = sha256_hex(&thumb_bytes);
                let tid = derive_blob_id(&subkeys.blob_id_key, "thumbnail", &thumb_sha)?;
                blob_plaintexts.insert(tid.clone(), thumb_bytes);
                blob_refs_add.push(tid.clone());
                thumbnail_blob_id = Some(tid);
            } else if let Some(existing_tid) = &thumbnail_blob_id {
                blob_refs_add.push(existing_tid.clone());
            }

            let change_id = new_uuid();
            let rec = BookSyncRecord {
                schema_version: 1,
                id: book.id.clone(),
                title: book.title.clone(),
                author: book.author.clone(),
                sha256: book.sha256.to_ascii_lowercase(),
                file_size_bytes: book.file_size_bytes,
                format: book.format,
                page_count: book.page_count,
                current_page_index: book.current_page_index,
                current_chapter_index: book.current_chapter_index,
                chapter_progress_fraction: book.chapter_progress_fraction,
                status: book.status,
                is_favorite: book.is_favorite,
                shelf_ids: book.shelf_ids.clone(),
                added_at: book.added_at,
                last_opened_at: book.last_opened_at,
                has_thumbnail: book.has_thumbnail || thumbnail_blob_id.is_some(),
                blob_id: blob_id.clone(),
                thumbnail_blob_id: thumbnail_blob_id.clone(),
                is_intentional_duplicate: book.is_intentional_duplicate,
                progress_revision: tracker.progress_revision,
                progress_base_revision: tracker.progress_base_revision,
                progress_updated_at: tracker.progress_updated_at,
                progress_device_id: tracker.progress_device_id.clone(),
                progress_device_name: tracker.progress_device_name.clone(),
                metadata_updated_at: tracker.metadata_updated_at,
                deleted_at: None,
                merged_into_book_id: None,
            };
            let ct = encrypt_record(subkeys, EntityType::Book, &book.id, &change_id, &rec)?;
            upload_entries.push((
                ChangeUploadItem {
                    change_id: change_id.clone(),
                    device_id: state.device_id.clone(),
                    entity_type: EntityType::Book,
                    entity_id: book.id.clone(),
                    ciphertext_base64: ct,
                    blob_refs_add,
                    blob_refs_remove: Vec::new(),
                },
                UploadItemMeta::Book {
                    book_id: book.id.clone(),
                    pushed_rev: tracker.progress_revision,
                    blob_id,
                    thumb_blob_id: thumbnail_blob_id,
                    change_id,
                },
            ));
        }

        // 2. Dirty shelves
        for shelf in &catalog.shelves {
            let key = tombstone_key(EntityType::Shelf, &shelf.id);
            let Some(meta) = state.entity_meta.get(&key) else {
                continue;
            };
            if !meta.dirty {
                continue;
            }
            let change_id = new_uuid();
            let rec = ShelfSyncRecord {
                schema_version: 1,
                id: shelf.id.clone(),
                name: shelf.name.clone(),
                created_at: shelf.created_at,
                sort_order: shelf.sort_order,
                updated_at: meta.updated_at,
                deleted_at: None,
            };
            let ct = encrypt_record(subkeys, EntityType::Shelf, &shelf.id, &change_id, &rec)?;
            upload_entries.push((
                ChangeUploadItem {
                    change_id: change_id.clone(),
                    device_id: state.device_id.clone(),
                    entity_type: EntityType::Shelf,
                    entity_id: shelf.id.clone(),
                    ciphertext_base64: ct,
                    blob_refs_add: Vec::new(),
                    blob_refs_remove: Vec::new(),
                },
                UploadItemMeta::Entity { key, change_id },
            ));
        }

        // 3. Dirty bookmarks
        for bm in &catalog.bookmarks {
            let key = tombstone_key(EntityType::Bookmark, &bm.id);
            let Some(meta) = state.entity_meta.get(&key) else {
                continue;
            };
            if !meta.dirty {
                continue;
            }
            let change_id = new_uuid();
            let rec = BookmarkSyncRecord {
                schema_version: 1,
                id: bm.id.clone(),
                book_id: bm.book_id.clone(),
                page_index: bm.page_index,
                excerpt: bm.excerpt.clone(),
                created_at: bm.created_at,
                chapter_progress_fraction: bm.chapter_progress_fraction,
                chapter_title: bm.chapter_title.clone(),
                updated_at: meta.updated_at,
                deleted_at: None,
            };
            let ct = encrypt_record(subkeys, EntityType::Bookmark, &bm.id, &change_id, &rec)?;
            upload_entries.push((
                ChangeUploadItem {
                    change_id: change_id.clone(),
                    device_id: state.device_id.clone(),
                    entity_type: EntityType::Bookmark,
                    entity_id: bm.id.clone(),
                    ciphertext_base64: ct,
                    blob_refs_add: Vec::new(),
                    blob_refs_remove: Vec::new(),
                },
                UploadItemMeta::Entity { key, change_id },
            ));
        }

        // 4. Dirty / unsynced reading sessions (including remapped sessions from §6.1 merge)
        for session in &catalog.reading_sessions {
            if !state.dirty_session_ids.contains(&session.id)
                && state.synced_session_ids.contains(&session.id)
            {
                continue;
            }
            let change_id = new_uuid();
            let rec = ReadingSessionSyncRecord {
                schema_version: 1,
                id: session.id.clone(),
                book_id: session.book_id.clone(),
                started_at: session.started_at,
                ended_at: session.ended_at,
                active_duration_seconds: session.active_duration_seconds,
            };
            let ct = encrypt_record(
                subkeys,
                EntityType::ReadingSession,
                &session.id,
                &change_id,
                &rec,
            )?;
            upload_entries.push((
                ChangeUploadItem {
                    change_id,
                    device_id: state.device_id.clone(),
                    entity_type: EntityType::ReadingSession,
                    entity_id: session.id.clone(),
                    ciphertext_base64: ct,
                    blob_refs_add: Vec::new(),
                    blob_refs_remove: Vec::new(),
                },
                UploadItemMeta::Session {
                    session_id: session.id.clone(),
                },
            ));
        }

        // 5. Dirty custom web sources (isBuiltIn == false only)
        for ws in &catalog.web_sources {
            if ws.is_built_in {
                continue;
            }
            let key = tombstone_key(EntityType::WebSource, &ws.id);
            let Some(meta) = state.entity_meta.get(&key) else {
                continue;
            };
            if !meta.dirty {
                continue;
            }
            let change_id = new_uuid();
            let rec = WebSourceSyncRecord {
                schema_version: 1,
                id: ws.id.clone(),
                name: ws.name.clone(),
                base_url_string: ws.base_url_string.clone(),
                allowed_hosts: ws.allowed_hosts.clone(),
                is_enabled: ws.is_enabled,
                is_built_in: false,
                created_at: ws.created_at,
                updated_at: meta.updated_at,
                deleted_at: None,
            };
            let ct = encrypt_record(subkeys, EntityType::WebSource, &ws.id, &change_id, &rec)?;
            upload_entries.push((
                ChangeUploadItem {
                    change_id: change_id.clone(),
                    device_id: state.device_id.clone(),
                    entity_type: EntityType::WebSource,
                    entity_id: ws.id.clone(),
                    ciphertext_base64: ct,
                    blob_refs_add: Vec::new(),
                    blob_refs_remove: Vec::new(),
                },
                UploadItemMeta::Entity { key, change_id },
            ));
        }

        // 6. Pending tombstones LAST (so §6.1 loser L with blobRefsRemove runs AFTER winner W!)
        for pending in &state.pending_tombstones {
            let change_id = new_uuid();
            match pending.entity_type {
                EntityType::Book => {
                    if let Some(book) = &pending.deleted_book {
                        let blob_id = pending
                            .deleted_book_blob_id
                            .clone()
                            .unwrap_or_else(|| {
                                derive_blob_id(&subkeys.blob_id_key, "book", &book.sha256)
                                    .unwrap_or_default()
                            });
                        let mut refs_remove = Vec::new();
                        if is_valid_lowercase_hex_64(&blob_id) {
                            refs_remove.push(blob_id.clone());
                        }
                        if let Some(tid) = &pending.deleted_book_thumbnail_blob_id {
                            if is_valid_lowercase_hex_64(tid) {
                                refs_remove.push(tid.clone());
                            }
                        }
                        let rec = BookSyncRecord {
                            schema_version: 1,
                            id: book.id.clone(),
                            title: book.title.clone(),
                            author: book.author.clone(),
                            sha256: book.sha256.to_ascii_lowercase(),
                            file_size_bytes: book.file_size_bytes,
                            format: book.format,
                            page_count: book.page_count,
                            current_page_index: book.current_page_index,
                            current_chapter_index: book.current_chapter_index,
                            chapter_progress_fraction: book.chapter_progress_fraction,
                            status: book.status,
                            is_favorite: book.is_favorite,
                            shelf_ids: book.shelf_ids.clone(),
                            added_at: book.added_at,
                            last_opened_at: book.last_opened_at,
                            has_thumbnail: book.has_thumbnail,
                            blob_id,
                            thumbnail_blob_id: pending.deleted_book_thumbnail_blob_id.clone(),
                            is_intentional_duplicate: book.is_intentional_duplicate,
                            progress_revision: 0,
                            progress_base_revision: 0,
                            progress_updated_at: pending.deleted_at,
                            progress_device_id: state.device_id.clone(),
                            progress_device_name: state.device_name.clone(),
                            metadata_updated_at: pending.deleted_at,
                            deleted_at: Some(pending.deleted_at),
                            merged_into_book_id: pending.merged_into_book_id.clone(),
                        };
                        let ct =
                            encrypt_record(subkeys, EntityType::Book, &book.id, &change_id, &rec)?;
                        upload_entries.push((
                            ChangeUploadItem {
                                change_id,
                                device_id: state.device_id.clone(),
                                entity_type: EntityType::Book,
                                entity_id: book.id.clone(),
                                ciphertext_base64: ct,
                                blob_refs_add: Vec::new(),
                                blob_refs_remove: refs_remove,
                            },
                            UploadItemMeta::Tombstone {
                                entity_type: EntityType::Book,
                                entity_id: book.id.clone(),
                            },
                        ));
                    }
                }
                EntityType::Shelf => {
                    if let Some(shelf) = &pending.deleted_shelf {
                        let rec = ShelfSyncRecord {
                            schema_version: 1,
                            id: shelf.id.clone(),
                            name: shelf.name.clone(),
                            created_at: shelf.created_at,
                            sort_order: shelf.sort_order,
                            updated_at: pending.deleted_at,
                            deleted_at: Some(pending.deleted_at),
                        };
                        let ct = encrypt_record(
                            subkeys,
                            EntityType::Shelf,
                            &shelf.id,
                            &change_id,
                            &rec,
                        )?;
                        upload_entries.push((
                            ChangeUploadItem {
                                change_id,
                                device_id: state.device_id.clone(),
                                entity_type: EntityType::Shelf,
                                entity_id: shelf.id.clone(),
                                ciphertext_base64: ct,
                                blob_refs_add: Vec::new(),
                                blob_refs_remove: Vec::new(),
                            },
                            UploadItemMeta::Tombstone {
                                entity_type: EntityType::Shelf,
                                entity_id: shelf.id.clone(),
                            },
                        ));
                    }
                }
                EntityType::Bookmark => {
                    if let Some(bm) = &pending.deleted_bookmark {
                        let rec = BookmarkSyncRecord {
                            schema_version: 1,
                            id: bm.id.clone(),
                            book_id: bm.book_id.clone(),
                            page_index: bm.page_index,
                            excerpt: bm.excerpt.clone(),
                            created_at: bm.created_at,
                            chapter_progress_fraction: bm.chapter_progress_fraction,
                            chapter_title: bm.chapter_title.clone(),
                            updated_at: pending.deleted_at,
                            deleted_at: Some(pending.deleted_at),
                        };
                        let ct = encrypt_record(
                            subkeys,
                            EntityType::Bookmark,
                            &bm.id,
                            &change_id,
                            &rec,
                        )?;
                        upload_entries.push((
                            ChangeUploadItem {
                                change_id,
                                device_id: state.device_id.clone(),
                                entity_type: EntityType::Bookmark,
                                entity_id: bm.id.clone(),
                                ciphertext_base64: ct,
                                blob_refs_add: Vec::new(),
                                blob_refs_remove: Vec::new(),
                            },
                            UploadItemMeta::Tombstone {
                                entity_type: EntityType::Bookmark,
                                entity_id: bm.id.clone(),
                            },
                        ));
                    }
                }
                EntityType::WebSource => {
                    if let Some(ws) = &pending.deleted_web_source {
                        let rec = WebSourceSyncRecord {
                            schema_version: 1,
                            id: ws.id.clone(),
                            name: ws.name.clone(),
                            base_url_string: ws.base_url_string.clone(),
                            allowed_hosts: ws.allowed_hosts.clone(),
                            is_enabled: ws.is_enabled,
                            is_built_in: false,
                            created_at: ws.created_at,
                            updated_at: pending.deleted_at,
                            deleted_at: Some(pending.deleted_at),
                        };
                        let ct = encrypt_record(
                            subkeys,
                            EntityType::WebSource,
                            &ws.id,
                            &change_id,
                            &rec,
                        )?;
                        upload_entries.push((
                            ChangeUploadItem {
                                change_id,
                                device_id: state.device_id.clone(),
                                entity_type: EntityType::WebSource,
                                entity_id: ws.id.clone(),
                                ciphertext_base64: ct,
                                blob_refs_add: Vec::new(),
                                blob_refs_remove: Vec::new(),
                            },
                            UploadItemMeta::Tombstone {
                                entity_type: EntityType::WebSource,
                                entity_id: ws.id.clone(),
                            },
                        ));
                    }
                }
                EntityType::ReadingSession => {}
            }
        }

        if upload_entries.is_empty() {
            return Ok(());
        }

        // Pre-upload referenced blobs (HEAD -> PUT if 404)
        let mut checked_blobs = HashSet::new();
        for (item, _) in &upload_entries {
            for blob_id in &item.blob_refs_add {
                if !checked_blobs.insert(blob_id.clone()) {
                    continue;
                }
                let exists = self
                    .transport
                    .head_blob(&creds.server_url, &creds.access_token, blob_id)
                    .await
                    .map_err(map_transport_err)?;
                if !exists {
                    if let Some(plaintext) = blob_plaintexts.get(blob_id) {
                        self.upload_encrypted_blob(creds, subkeys, blob_id, plaintext)
                            .await?;
                    }
                }
            }
        }

        // Push in chunks of MAX_CHANGES_PER_BATCH with mandatory 409 missing_blob upload-and-retry,
        // persisting pushed_change_ids and cleared dirty flags immediately after EACH accepted chunk!
        for chunk in upload_entries.chunks(MAX_CHANGES_PER_BATCH) {
            let req = ChangesPostRequest {
                changes: chunk.iter().map(|(item, _)| item.clone()).collect(),
            };
            let mut attempts = 0;
            let resp = loop {
                attempts += 1;
                match self
                    .transport
                    .post_changes(&creds.server_url, &creds.access_token, &req)
                    .await
                {
                    Ok(ok) => break ok,
                    Err(TransportError::Http {
                        status: 409,
                        code,
                        missing_blob_ids,
                        ..
                    }) if code == "missing_blob" && !missing_blob_ids.is_empty() && attempts <= 3 => {
                        for missing_id in missing_blob_ids {
                            let plaintext = blob_plaintexts.get(&missing_id).ok_or_else(|| {
                                SyncError::Protocol(format!(
                                    "Blob manquant introuvable localement pour réessai: {missing_id}"
                                ))
                            })?;
                            self.upload_encrypted_blob(creds, subkeys, &missing_id, plaintext)
                                .await?;
                        }
                        // Retry POST /v1/changes with the exact same changeIds
                        continue;
                    }
                    Err(err) => return Err(map_transport_err(err)),
                }
            };

            for acc in resp.accepted {
                state.pushed_change_ids.insert(acc.change_id);
            }

            // Clear dirty flags & confirm remote blobs for THIS accepted chunk immediately
            for (_, meta) in chunk {
                match meta {
                    UploadItemMeta::Book {
                        book_id,
                        pushed_rev,
                        blob_id,
                        thumb_blob_id,
                        change_id,
                    } => {
                        if let Some(tracker) = state.book_trackers.get_mut(book_id) {
                            tracker.dirty_metadata = false;
                            tracker.has_local_unsynced_progress = false;
                            tracker.last_synced_progress_revision =
                                tracker.last_synced_progress_revision.max(*pushed_rev);
                            tracker.progress_base_revision = tracker.last_synced_progress_revision;
                            tracker.remote_blob_id = Some(blob_id.clone());
                            tracker.has_confirmed_remote_blob = true;
                            tracker.last_metadata_change_id = change_id.clone();
                            if thumb_blob_id.is_some() {
                                tracker.remote_thumbnail_blob_id = thumb_blob_id.clone();
                            }
                        }
                    }
                    UploadItemMeta::Entity { key, change_id } => {
                        if let Some(em) = state.entity_meta.get_mut(key) {
                            em.dirty = false;
                            em.last_change_id = change_id.clone();
                        }
                    }
                    UploadItemMeta::Session { session_id } => {
                        state.dirty_session_ids.remove(session_id);
                        state.synced_session_ids.insert(session_id.clone());
                    }
                    UploadItemMeta::Tombstone {
                        entity_type,
                        entity_id,
                    } => {
                        state.pending_tombstones.retain(|p| {
                            !(p.entity_type == *entity_type && p.entity_id == *entity_id)
                        });
                    }
                }
            }

            // Persist immediately after each accepted 200-item chunk so partial progress is never lost
            self.save_state(state)?;
        }

        Ok(())
    }

    async fn upload_encrypted_blob(
        &self,
        creds: &SyncCredentials,
        subkeys: &SyncSubkeys,
        blob_id: &str,
        plaintext: &[u8],
    ) -> Result<(), SyncError> {
        let aad = blob_aad(blob_id);
        let ciphertext = aead_seal(&subkeys.blob_key, plaintext, aad.as_bytes())?;
        let ct_sha = sha256_hex(&ciphertext);
        self.transport
            .put_blob(
                &creds.server_url,
                &creds.access_token,
                blob_id,
                ciphertext,
                &ct_sha,
            )
            .await
            .map_err(map_transport_err)?;
        Ok(())
    }

    // ------------------------------------------------------------------------
    // On-Demand Evicted Book Download (§6.5)
    // ------------------------------------------------------------------------

    pub async fn download_evicted_book(&self, book_id: &str) -> Result<(), SyncError> {
        let id = normalize_uuid(book_id).map_err(SyncError::NotFound)?;
        let creds = self.creds_store.load()?.ok_or(SyncError::NotConfigured)?;
        let state = self.load_state()?;
        let salt_b64 = state
            .vault_salt_base64
            .as_deref()
            .ok_or(SyncError::NotConfigured)?;
        let salt = decode_base64_standard_strict(salt_b64)?;
        let subkeys =
            self.derive_subkeys_for_vault(&creds.sync_secret_key, &salt, state.kdf_iterations)?;

        let catalog = self.vault.load_catalog()?;
        let book = catalog
            .books
            .iter()
            .find(|b| b.id == id)
            .ok_or_else(|| SyncError::NotFound(id.clone()))?;

        let blob_id = state
            .book_trackers
            .get(&id)
            .and_then(|t| t.remote_blob_id.clone())
            .unwrap_or(derive_blob_id(&subkeys.blob_id_key, "book", &book.sha256)?);

        let ciphertext = self
            .transport
            .get_blob(&creds.server_url, &creds.access_token, &blob_id)
            .await
            .map_err(|e| SyncError::Offline(e.to_string()))?;

        let aad = blob_aad(&blob_id);
        let plaintext = aead_open(&subkeys.blob_key, &ciphertext, aad.as_bytes())?;
        if sha256_hex(&plaintext) != book.sha256.to_ascii_lowercase() {
            return Err(SyncError::Protocol(
                "Intégrité SHA-256 invalide après téléchargement".into(),
            ));
        }

        self.vault
            .restore_evicted_book_file(&id, book.format, &plaintext)?;
        Ok(())
    }

    // ------------------------------------------------------------------------
    // "Revenir" Action (§6.2) & Conflict Resolution (§6.3)
    // ------------------------------------------------------------------------

    pub async fn revert_remote_jump(&self, book_id: &str) -> Result<Book, SyncError> {
        let id = normalize_uuid(book_id).map_err(SyncError::NotFound)?;
        let mut state = self.load_state()?;
        let pending = state
            .pending_reverts
            .remove(&id)
            .ok_or_else(|| SyncError::NotFound("Aucun retour disponible pour ce livre".into()))?;

        let mut catalog = self.vault.load_catalog()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| SyncError::NotFound(id.clone()))?;

        book.current_page_index = pending.previous_page_index;
        book.current_chapter_index = pending.previous_chapter_index;
        book.chapter_progress_fraction = pending.previous_chapter_progress_fraction;
        book.status = pending.previous_status;
        let updated_book = book.clone();

        let now = Utc::now();
        let device_id = state.device_id.clone();
        let device_name = state.device_name.clone();
        let tracker = state
            .book_trackers
            .entry(id.clone())
            .or_insert_with(|| BookSyncTracker {
                progress_revision: pending.applied_remote_revision,
                progress_base_revision: pending.applied_remote_revision,
                last_synced_progress_revision: pending.applied_remote_revision,
                has_local_unsynced_progress: false,
                progress_updated_at: now,
                progress_device_id: device_id.clone(),
                progress_device_name: device_name.clone(),
                metadata_updated_at: now,
                last_metadata_change_id: String::new(),
                remote_blob_id: None,
                remote_thumbnail_blob_id: None,
                has_confirmed_remote_blob: false,
                dirty_metadata: false,
            });

        let base = tracker
            .progress_revision
            .max(pending.applied_remote_revision);
        tracker.progress_base_revision = base;
        tracker.progress_revision = base + 1;
        tracker.progress_updated_at = now;
        tracker.progress_device_id = device_id;
        tracker.progress_device_name = device_name;
        tracker.has_local_unsynced_progress = true;

        self.vault.save_catalog(&catalog)?;
        self.save_state(&state)?;

        if self.creds_store.load()?.is_some() {
            let _ = self.sync_now().await;
        }
        Ok(updated_book)
    }

    pub async fn resolve_reading_conflict(
        &self,
        book_id: &str,
        choice: ConflictResolutionChoice,
    ) -> Result<Book, SyncError> {
        let id = normalize_uuid(book_id).map_err(SyncError::NotFound)?;
        let mut state = self.load_state()?;
        let conflict = state
            .conflicts
            .remove(&id)
            .ok_or_else(|| SyncError::NotFound("Aucun conflit ouvert pour ce livre".into()))?;

        let chosen = match choice {
            ConflictResolutionChoice::Local => &conflict.local,
            ConflictResolutionChoice::Remote => &conflict.remote,
        };

        let mut catalog = self.vault.load_catalog()?;
        let book = catalog
            .books
            .iter_mut()
            .find(|b| b.id == id)
            .ok_or_else(|| SyncError::NotFound(id.clone()))?;

        book.current_page_index = chosen.current_page_index;
        book.current_chapter_index = chosen.current_chapter_index;
        book.chapter_progress_fraction = chosen.chapter_progress_fraction;
        book.status = chosen.status;
        let updated_book = book.clone();

        let now = Utc::now();
        let max_rev = conflict.local.revision.max(conflict.remote.revision);
        let device_id = state.device_id.clone();
        let device_name = state.device_name.clone();
        let tracker = state
            .book_trackers
            .entry(id.clone())
            .or_insert_with(|| BookSyncTracker {
                progress_revision: max_rev,
                progress_base_revision: max_rev,
                last_synced_progress_revision: max_rev,
                has_local_unsynced_progress: false,
                progress_updated_at: now,
                progress_device_id: device_id.clone(),
                progress_device_name: device_name.clone(),
                metadata_updated_at: now,
                last_metadata_change_id: String::new(),
                remote_blob_id: None,
                remote_thumbnail_blob_id: None,
                has_confirmed_remote_blob: false,
                dirty_metadata: false,
            });

        tracker.progress_base_revision = max_rev;
        tracker.progress_revision = max_rev + 1;
        tracker.progress_updated_at = now;
        tracker.progress_device_id = device_id;
        tracker.progress_device_name = device_name;
        tracker.has_local_unsynced_progress = true;

        self.vault.save_catalog(&catalog)?;
        self.save_state(&state)?;

        if self.creds_store.load()?.is_some() {
            let _ = self.sync_now().await;
        }
        Ok(updated_book)
    }
}

// ============================================================================
// Pure Helpers
// ============================================================================

fn map_transport_err(err: TransportError) -> SyncError {
    match err {
        TransportError::Http {
            status,
            code,
            message,
            ..
        } => SyncError::Server {
            status,
            code,
            message,
        },
        TransportError::Network(m) => SyncError::Offline(m),
        TransportError::Serialization(m) => SyncError::Protocol(m),
        TransportError::InvalidUrl(m) => SyncError::Crypto(CryptoError::InvalidServerUrl(m)),
    }
}

fn encrypt_record<T: Serialize>(
    subkeys: &SyncSubkeys,
    entity_type: EntityType,
    entity_id: &str,
    change_id: &str,
    record: &T,
) -> Result<String, SyncError> {
    let plaintext = serde_json::to_vec(record).map_err(|e| SyncError::Protocol(e.to_string()))?;
    let aad = record_aad(entity_type.as_str(), entity_id, change_id);
    let combined = aead_seal(&subkeys.record_key, &plaintext, aad.as_bytes())?;
    Ok(encode_base64_standard(&combined))
}

fn progress_equals(local: &Book, remote: &BookSyncRecord) -> bool {
    local.current_page_index == remote.current_page_index
        && local.current_chapter_index == remote.current_chapter_index
        && (local.chapter_progress_fraction - remote.chapter_progress_fraction).abs() < 1e-4
        && local.status == remote.status
}

fn book_progress_equals(a: &Book, b: &Book) -> bool {
    a.current_page_index == b.current_page_index
        && a.current_chapter_index == b.current_chapter_index
        && (a.chapter_progress_fraction - b.chapter_progress_fraction).abs() < 1e-4
        && a.status == b.status
}

fn has_nontrivial_progress(book: &Book) -> bool {
    book.current_page_index > 0
        || book.current_chapter_index > 0
        || book.chapter_progress_fraction > 0.0
        || book.status != ReadingStatus::ToRead
}

fn apply_remote_progress_with_revert(
    local_book: &mut Book,
    tracker: &mut BookSyncTracker,
    record: &BookSyncRecord,
    pending_reverts: &mut BTreeMap<String, PendingRevertState>,
    progress_differs: bool,
) {
    if progress_differs {
        pending_reverts.insert(
            local_book.id.clone(),
            PendingRevertState {
                book_id: local_book.id.clone(),
                previous_page_index: local_book.current_page_index,
                previous_chapter_index: local_book.current_chapter_index,
                previous_chapter_progress_fraction: local_book.chapter_progress_fraction,
                previous_status: local_book.status,
                remote_device_name: record.progress_device_name.clone(),
                applied_remote_revision: record.progress_revision,
            },
        );
    }
    local_book.current_page_index = record.current_page_index;
    local_book.current_chapter_index = record.current_chapter_index;
    local_book.chapter_progress_fraction = record.chapter_progress_fraction;
    local_book.status = record.status;
    tracker.progress_revision = record.progress_revision;
    tracker.progress_base_revision = record.progress_base_revision;
    tracker.last_synced_progress_revision = record.progress_revision;
    tracker.has_local_unsynced_progress = false;
    tracker.progress_updated_at = record.progress_updated_at;
    tracker.progress_device_id = record.progress_device_id.clone();
    tracker.progress_device_name = record.progress_device_name.clone();
}

fn snapshot_from_local(book: &Book, tracker: &BookSyncTracker) -> ProgressSnapshot {
    ProgressSnapshot {
        current_page_index: book.current_page_index,
        current_chapter_index: book.current_chapter_index,
        chapter_progress_fraction: book.chapter_progress_fraction,
        progress_percent: book.progress_percent(),
        status: book.status,
        device_id: tracker.progress_device_id.clone(),
        device_name: tracker.progress_device_name.clone(),
        updated_at: tracker.progress_updated_at,
        revision: tracker.progress_revision,
    }
}

fn snapshot_from_remote(rec: &BookSyncRecord) -> ProgressSnapshot {
    let temp_book = book_from_sync_record(rec);
    ProgressSnapshot {
        current_page_index: rec.current_page_index,
        current_chapter_index: rec.current_chapter_index,
        chapter_progress_fraction: rec.chapter_progress_fraction,
        progress_percent: temp_book.progress_percent(),
        status: rec.status,
        device_id: rec.progress_device_id.clone(),
        device_name: rec.progress_device_name.clone(),
        updated_at: rec.progress_updated_at,
        revision: rec.progress_revision,
    }
}

fn book_from_sync_record(rec: &BookSyncRecord) -> Book {
    Book {
        id: rec.id.clone(),
        title: rec.title.clone(),
        author: rec.author.clone(),
        sha256: rec.sha256.to_ascii_lowercase(),
        file_size_bytes: rec.file_size_bytes,
        format: rec.format,
        page_count: rec.page_count,
        current_page_index: rec.current_page_index,
        current_chapter_index: rec.current_chapter_index,
        chapter_progress_fraction: rec.chapter_progress_fraction,
        status: rec.status,
        is_favorite: rec.is_favorite,
        shelf_ids: rec.shelf_ids.clone(),
        added_at: rec.added_at,
        last_opened_at: rec.last_opened_at,
        has_thumbnail: rec.has_thumbnail,
        preferred_theme: None,
        auto_crop_margins: false,
        prefers_reflow_mode: false,
        is_intentional_duplicate: rec.is_intentional_duplicate,
    }
}

// ============================================================================
// Comprehensive Unit & Integration Tests (Protocol v1 §6.1 - §6.5 + 409 retry)
// ============================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::BookFormat;
    use crate::vault::{ImportBookResult, InMemoryMasterKeyProvider};
    use tempfile::TempDir;

    #[derive(Default)]
    struct MockServerInner {
        vault: Option<VaultResponse>,
        changes: Vec<ChangeLogItem>,
        change_seq_by_id: HashMap<String, i64>,
        blobs: HashMap<String, Vec<u8>>,
        blob_refs: HashSet<(String, String)>,
        /// Simulates a server-side GC race: next POST fails with 409 missing_blob even after HEAD
        force_missing_blob_once: bool,
        /// Simulates a broken server returning hasMore=true without advancing seq
        force_stalled_has_more: bool,
        /// Simulates failure on the Nth post_changes call (1-indexed)
        fail_post_on_call: Option<usize>,
        post_calls: usize,
        blob_put_calls: usize,
    }

    #[derive(Clone, Default)]
    struct MockSyncTransport {
        inner: Arc<Mutex<MockServerInner>>,
    }

    impl MockSyncTransport {
        fn new() -> Self {
            Self::default()
        }

        fn blob_count(&self) -> usize {
            self.inner.lock().unwrap().blobs.len()
        }

        fn has_blob(&self, blob_id: &str) -> bool {
            self.inner.lock().unwrap().blobs.contains_key(blob_id)
        }

        fn force_missing_blob_once(&self) {
            self.inner.lock().unwrap().force_missing_blob_once = true;
        }

        fn set_stalled_has_more(&self, stalled: bool) {
            self.inner.lock().unwrap().force_stalled_has_more = stalled;
        }

        fn set_fail_post_on_call(&self, call_num: Option<usize>) {
            self.inner.lock().unwrap().fail_post_on_call = call_num;
        }

        fn change_count(&self) -> usize {
            self.inner.lock().unwrap().changes.len()
        }

        fn post_calls(&self) -> usize {
            self.inner.lock().unwrap().post_calls
        }
    }

    #[async_trait]
    impl SyncTransport for MockSyncTransport {
        async fn get_vault(
            &self,
            _server_url: &str,
            _token: &str,
        ) -> Result<Option<VaultResponse>, TransportError> {
            Ok(self.inner.lock().unwrap().vault.clone())
        }

        async fn put_vault(
            &self,
            _server_url: &str,
            _token: &str,
            req: &VaultPutRequest,
        ) -> Result<VaultResponse, TransportError> {
            let mut inner = self.inner.lock().unwrap();
            if inner.vault.is_some() {
                return Err(TransportError::Http {
                    status: 409,
                    code: "vault_already_initialized".into(),
                    message: "already initialized".into(),
                    missing_blob_ids: Vec::new(),
                });
            }
            let resp = VaultResponse {
                protocol_version: req.protocol_version,
                vault_id: req.vault_id.clone(),
                vault_salt_base64: req.vault_salt_base64.clone(),
                kdf: req.kdf.clone(),
                sentinel_ciphertext_base64: req.sentinel_ciphertext_base64.clone(),
                created_at: Utc::now(),
            };
            inner.vault = Some(resp.clone());
            Ok(resp)
        }

        async fn delete_vault(&self, _server_url: &str, _token: &str) -> Result<(), TransportError> {
            let mut inner = self.inner.lock().unwrap();
            inner.vault = None;
            inner.changes.clear();
            inner.change_seq_by_id.clear();
            inner.blobs.clear();
            inner.blob_refs.clear();
            Ok(())
        }

        async fn get_changes(
            &self,
            _server_url: &str,
            _token: &str,
            since: i64,
            limit: usize,
        ) -> Result<ChangesGetResponse, TransportError> {
            let inner = self.inner.lock().unwrap();
            if inner.vault.is_none() {
                return Err(TransportError::Http {
                    status: 409,
                    code: "vault_not_initialized".into(),
                    message: "not initialized".into(),
                    missing_blob_ids: Vec::new(),
                });
            }
            if inner.force_stalled_has_more {
                let latest_seq = inner.changes.last().map(|c| c.seq).unwrap_or(0);
                return Ok(ChangesGetResponse {
                    changes: Vec::new(),
                    latest_seq,
                    has_more: true,
                });
            }
            let matching: Vec<ChangeLogItem> = inner
                .changes
                .iter()
                .filter(|c| c.seq > since)
                .cloned()
                .collect();
            let has_more = matching.len() > limit;
            let page: Vec<ChangeLogItem> = matching.into_iter().take(limit).collect();
            let latest_seq = inner.changes.last().map(|c| c.seq).unwrap_or(0);
            Ok(ChangesGetResponse {
                changes: page,
                latest_seq,
                has_more,
            })
        }

        async fn post_changes(
            &self,
            _server_url: &str,
            _token: &str,
            req: &ChangesPostRequest,
        ) -> Result<ChangesPostResponse, TransportError> {
            let mut inner = self.inner.lock().unwrap();
            inner.post_calls += 1;
            if inner.fail_post_on_call == Some(inner.post_calls) {
                inner.fail_post_on_call = None;
                return Err(TransportError::Http {
                    status: 500,
                    code: "internal_error".into(),
                    message: "simulated chunk 2 failure".into(),
                    missing_blob_ids: Vec::new(),
                });
            }
            if inner.vault.is_none() {
                return Err(TransportError::Http {
                    status: 409,
                    code: "vault_not_initialized".into(),
                    message: "not initialized".into(),
                    missing_blob_ids: Vec::new(),
                });
            }

            // Simulate transient GC deletion before commit
            if inner.force_missing_blob_once {
                let referenced: Vec<String> = req
                    .changes
                    .iter()
                    .flat_map(|c| c.blob_refs_add.iter().cloned())
                    .collect();
                if !referenced.is_empty() {
                    inner.force_missing_blob_once = false;
                    for b in &referenced {
                        inner.blobs.remove(b);
                    }
                    return Err(TransportError::Http {
                        status: 409,
                        code: "missing_blob".into(),
                        message: "Missing blob".into(),
                        missing_blob_ids: referenced,
                    });
                }
            }

            // Mandatory blobRefsAdd existence check
            let mut missing = Vec::new();
            for c in &req.changes {
                if inner.change_seq_by_id.contains_key(&c.change_id) {
                    continue;
                }
                for b in &c.blob_refs_add {
                    if !inner.blobs.contains_key(b) && !missing.contains(b) {
                        missing.push(b.clone());
                    }
                }
            }
            if !missing.is_empty() {
                return Err(TransportError::Http {
                    status: 409,
                    code: "missing_blob".into(),
                    message: "Missing blob".into(),
                    missing_blob_ids: missing,
                });
            }

            let mut accepted = Vec::new();
            let mut touched_removed = HashSet::new();
            for c in &req.changes {
                if let Some(&existing_seq) = inner.change_seq_by_id.get(&c.change_id) {
                    accepted.push(ChangeAcceptedItem {
                        change_id: c.change_id.clone(),
                        seq: existing_seq,
                    });
                    continue;
                }
                let seq = (inner.changes.len() as i64) + 1;
                inner.change_seq_by_id.insert(c.change_id.clone(), seq);
                inner.changes.push(ChangeLogItem {
                    seq,
                    change_id: c.change_id.clone(),
                    device_id: c.device_id.clone(),
                    entity_type: c.entity_type,
                    entity_id: c.entity_id.clone(),
                    ciphertext_base64: c.ciphertext_base64.clone(),
                    created_at: Utc::now(),
                });
                for b in &c.blob_refs_add {
                    inner.blob_refs.insert((c.entity_id.clone(), b.clone()));
                }
                for b in &c.blob_refs_remove {
                    inner.blob_refs.remove(&(c.entity_id.clone(), b.clone()));
                    touched_removed.insert(b.clone());
                }
                accepted.push(ChangeAcceptedItem {
                    change_id: c.change_id.clone(),
                    seq,
                });
            }

            // GC zero-ref blobs
            for b in touched_removed {
                let ref_count = inner.blob_refs.iter().filter(|(_, bid)| bid == &b).count();
                if ref_count == 0 {
                    inner.blobs.remove(&b);
                }
            }

            let latest_seq = inner.changes.last().map(|c| c.seq).unwrap_or(0);
            Ok(ChangesPostResponse {
                accepted,
                latest_seq,
            })
        }

        async fn head_blob(
            &self,
            _server_url: &str,
            _token: &str,
            blob_id: &str,
        ) -> Result<bool, TransportError> {
            Ok(self.inner.lock().unwrap().blobs.contains_key(blob_id))
        }

        async fn put_blob(
            &self,
            _server_url: &str,
            _token: &str,
            blob_id: &str,
            ciphertext: Vec<u8>,
            ciphertext_sha256: &str,
        ) -> Result<BlobPutResponse, TransportError> {
            let actual = sha256_hex(&ciphertext);
            assert_eq!(actual, ciphertext_sha256);
            let mut inner = self.inner.lock().unwrap();
            inner.blob_put_calls += 1;
            let len = ciphertext.len();
            inner.blobs.insert(blob_id.to_string(), ciphertext);
            Ok(BlobPutResponse {
                blob_id: blob_id.to_string(),
                size_bytes: len,
                ciphertext_sha256: actual,
            })
        }

        async fn get_blob(
            &self,
            _server_url: &str,
            _token: &str,
            blob_id: &str,
        ) -> Result<Vec<u8>, TransportError> {
            self.inner
                .lock()
                .unwrap()
                .blobs
                .get(blob_id)
                .cloned()
                .ok_or_else(|| TransportError::Http {
                    status: 404,
                    code: "not_found".into(),
                    message: "blob not found".into(),
                    missing_blob_ids: Vec::new(),
                })
        }
    }

    fn sample_pdf(tag: &str) -> Vec<u8> {
        format!(
            "%PDF-1.4\n%{tag}\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Count 100 >> endobj\n3 0 obj << /Type /Page >> endobj\n%%EOF\n"
        )
        .into_bytes()
    }

    fn make_device(transport: MockSyncTransport) -> (TempDir, Arc<EncryptedVault>, SyncEngine) {
        let dir = TempDir::new().unwrap();
        let kp = Arc::new(InMemoryMasterKeyProvider::new());
        let vault = Arc::new(EncryptedVault::open(dir.path().to_path_buf(), kp).unwrap());
        let creds = Arc::new(InMemorySyncCredentialStore::new());
        let engine = SyncEngine::new(vault.clone(), creds, Arc::new(transport))
            .with_fast_test_kdf(1_000);
        (dir, vault, engine)
    }

    #[tokio::test]
    async fn first_time_init_and_wrong_key_sentinel_rejection_zero_local_mutation() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let pdf = sample_pdf("BookA");
        let b1 = match v1
            .import_book_bytes(&pdf, Some("a.pdf"), Some("Livre A"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };

        // Device 1 initializes remote vault & pushes Book A
        e1.setup_sync(
            "https://sync.example.com",
            "tok_abc",
            "secret-key-alpha",
            Some("PC Bureau".into()),
        )
        .await
        .unwrap();
        assert_eq!(transport.blob_count(), 1);

        // Device 2 already has a local book; attempts pairing with WRONG secret key
        let local_pdf = sample_pdf("LocalOnly");
        let local_book = match v2
            .import_book_bytes(&local_pdf, Some("local.pdf"), Some("Local"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };

        let err = e2
            .setup_sync(
                "https://sync.example.com",
                "tok_abc",
                "WRONG-SECRET-KEY",
                Some("Portable".into()),
            )
            .await
            .unwrap_err();
        assert!(matches!(err, SyncError::WrongSecretKey));

        // Zero local mutation on device 2!
        assert!(!e2.get_status().unwrap().is_configured);
        let cat2 = v2.load_catalog().unwrap();
        assert_eq!(cat2.books.len(), 1);
        assert_eq!(cat2.books[0].id, local_book.id);

        // Now pair Device 2 with the CORRECT key -> non-destructive merge!
        e2.setup_sync(
            "https://sync.example.com",
            "tok_abc",
            "secret-key-alpha",
            Some("Portable".into()),
        )
        .await
        .unwrap();
        let cat2_after = v2.load_catalog().unwrap();
        assert_eq!(cat2_after.books.len(), 2);
        assert!(v2.has_local_book_file(&b1.id, BookFormat::Pdf));
        assert_eq!(v2.load_book_bytes(&b1.id).unwrap(), pdf);
    }

    #[tokio::test]
    async fn offline_same_sha256_canonical_merge_remaps_bookmarks_and_sessions() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let shared_pdf = sample_pdf("SharedClassic");
        let b1 = match v1
            .import_book_bytes(&shared_pdf, Some("classic.pdf"), Some("Classique"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        // Ensure b1 has strictly earlier addedAt so b1 is canonical winner W
        let mut cat1 = v1.load_catalog().unwrap();
        cat1.books[0].added_at = Utc::now() - chrono::Duration::hours(2);
        v1.save_catalog(&cat1).unwrap();

        // Device 2 imports the exact same PDF independently while offline (different Book.id!)
        let b2 = match v2
            .import_book_bytes(&shared_pdf, Some("classic.pdf"), Some("Classique"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        assert_ne!(b1.id, b2.id);

        let (bm2, _) = v2
            .toggle_bookmark(&b2.id, 7, Some("Citation".into()), None, None)
            .unwrap();
        let bm2 = bm2.unwrap();
        let sess2 = v2
            .record_reading_session(&b2.id, Utc::now(), Utc::now(), 600.0)
            .unwrap();

        // Device 1 pushes first
        e1.setup_sync(
            "https://sync.example.com",
            "tok_merge",
            "merge-secret",
            Some("Device 1".into()),
        )
        .await
        .unwrap();

        // Device 2 links & merges offline same-sha256 books
        e2.setup_sync(
            "https://sync.example.com",
            "tok_merge",
            "merge-secret",
            Some("Device 2".into()),
        )
        .await
        .unwrap();

        let cat2 = v2.load_catalog().unwrap();
        assert_eq!(cat2.books.len(), 1);
        assert_eq!(cat2.books[0].id, b1.id);
        assert_eq!(cat2.bookmarks.len(), 1);
        assert_eq!(cat2.bookmarks[0].id, bm2.id);
        assert_eq!(cat2.bookmarks[0].book_id, b1.id);
        assert_eq!(cat2.reading_sessions.len(), 1);
        assert_eq!(cat2.reading_sessions[0].id, sess2.id);
        assert_eq!(cat2.reading_sessions[0].book_id, b1.id);

        // Blob ref count MUST remain >= 1 (winner emitted before loser tombstone!)
        assert_eq!(transport.blob_count(), 1);

        // Device 1 pulls merged session & bookmark cleanly mapped to b1.id
        e1.sync_now().await.unwrap();
        let cat1_after = v1.load_catalog().unwrap();
        assert_eq!(cat1_after.books.len(), 1);
        assert_eq!(cat1_after.reading_sessions.len(), 1);
        assert_eq!(cat1_after.reading_sessions[0].book_id, b1.id);
        assert_eq!(cat1_after.bookmarks.len(), 1);
        assert_eq!(cat1_after.bookmarks[0].book_id, b1.id);
    }

    #[tokio::test]
    async fn causal_descent_forward_and_backward_jump_and_revenir_persistence() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let pdf = sample_pdf("ProgressBook");
        let b1 = match v1
            .import_book_bytes(&pdf, Some("p.pdf"), Some("Roman"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        v1.update_book_metadata(&b1.id, "Roman".into(), None, Some(200))
            .unwrap();

        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("iPhone".into()))
            .await
            .unwrap();
        e2.setup_sync("https://sync.example.com", "tok", "sec", Some("Windows".into()))
            .await
            .unwrap();

        // Device 1 reads forward to page 120
        let updated = v1
            .save_reading_progress(&b1.id, 120, 0, 0.0, Some(ReadingStatus::Reading))
            .unwrap();
        e1.mark_book_progress_changed(&updated).unwrap();
        e1.sync_now().await.unwrap();

        // Device 2 pulls -> jumps directly to 120 + saves PendingRevertState
        e2.sync_now().await.unwrap();
        let b2 = v2.load_catalog().unwrap().books[0].clone();
        assert_eq!(b2.current_page_index, 120);
        let reverts = e2.get_pending_reverts().unwrap();
        assert_eq!(reverts.len(), 1);
        assert_eq!(reverts[0].previous_page_index, 0);
        assert_eq!(reverts[0].remote_device_name, "iPhone");

        // Intentional backward jump on Device 1 (page 120 -> page 10)
        let back = v1
            .save_reading_progress(&b1.id, 10, 0, 0.0, Some(ReadingStatus::Reading))
            .unwrap();
        e1.mark_book_progress_changed(&back).unwrap();
        e1.sync_now().await.unwrap();

        // Device 2 pulls backward jump -> applies page 10 + PendingRevertState from 120
        e2.sync_now().await.unwrap();
        let b2_back = v2.load_catalog().unwrap().books[0].clone();
        assert_eq!(b2_back.current_page_index, 10);
        let reverts2 = e2.get_pending_reverts().unwrap();
        assert_eq!(reverts2[0].previous_page_index, 120);

        // User clicks "Revenir" on Device 2 -> restores 120, bumps revision = max + 1, pushes!
        let reverted = e2.revert_remote_jump(&b1.id).await.unwrap();
        assert_eq!(reverted.current_page_index, 120);
        assert!(e2.get_pending_reverts().unwrap().is_empty());

        // Device 1 pulls -> adopts reverted position 120 via causal descent!
        e1.sync_now().await.unwrap();
        assert_eq!(v1.load_catalog().unwrap().books[0].current_page_index, 120);
    }

    #[tokio::test]
    async fn pre_push_and_post_push_offline_divergence_conflict_and_resolution() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let pdf = sample_pdf("ConflictBook");
        let b = match v1
            .import_book_bytes(&pdf, Some("c.pdf"), Some("Conflit"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        v1.update_book_metadata(&b.id, "Conflit".into(), None, Some(100))
            .unwrap();

        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("iPhone".into()))
            .await
            .unwrap();
        e2.setup_sync("https://sync.example.com", "tok", "sec", Some("Windows".into()))
            .await
            .unwrap();

        // Sync both at page 20
        let at20 = v1
            .save_reading_progress(&b.id, 20, 0, 0.0, Some(ReadingStatus::Reading))
            .unwrap();
        e1.mark_book_progress_changed(&at20).unwrap();
        e1.sync_now().await.unwrap();
        e2.sync_now().await.unwrap();

        // Both go offline from page 20:
        // Device 1 reads to page 45 (reading) and pushes first
        let d1_45 = v1
            .save_reading_progress(&b.id, 45, 0, 0.0, Some(ReadingStatus::Reading))
            .unwrap();
        e1.mark_book_progress_changed(&d1_45).unwrap();
        e1.sync_now().await.unwrap();

        // Device 2 reads offline to page 99 (finished) -> PRE-PUSH divergence when pulling!
        let d2_fin = v2
            .save_reading_progress(&b.id, 99, 0, 0.0, Some(ReadingStatus::Finished))
            .unwrap();
        e2.mark_book_progress_changed(&d2_fin).unwrap();
        e2.sync_now().await.unwrap();

        // Device 2 detects conflict without overwriting its local position (99, Finished)
        let conflicts2 = e2.get_conflicts().unwrap();
        assert_eq!(conflicts2.len(), 1);
        assert_eq!(conflicts2[0].local.current_page_index, 99);
        assert_eq!(conflicts2[0].local.status, ReadingStatus::Finished);
        assert_eq!(conflicts2[0].remote.current_page_index, 45);
        assert_eq!(conflicts2[0].remote.status, ReadingStatus::Reading);

        // Meanwhile, Device 1 pulls Device 2's pushed change -> POST-PUSH concurrent race detected!
        e1.sync_now().await.unwrap();
        let conflicts1 = e1.get_conflicts().unwrap();
        assert_eq!(conflicts1.len(), 1);
        assert_eq!(conflicts1[0].local.current_page_index, 45);
        assert_eq!(conflicts1[0].remote.current_page_index, 99);

        // User resolves conflict on Device 2 choosing Remote (page 45, Reading)
        let resolved = e2
            .resolve_reading_conflict(&b.id, ConflictResolutionChoice::Remote)
            .await
            .unwrap();
        assert_eq!(resolved.current_page_index, 45);
        assert_eq!(resolved.status, ReadingStatus::Reading);
        assert!(e2.get_conflicts().unwrap().is_empty());

        // Device 1 pulls resolution -> conflict causally superseded & both devices converge!
        e1.sync_now().await.unwrap();
        assert!(e1.get_conflicts().unwrap().is_empty());
        let b1_final = v1.load_catalog().unwrap().books[0].clone();
        assert_eq!(b1_final.current_page_index, 45);
        assert_eq!(b1_final.status, ReadingStatus::Reading);
    }

    #[tokio::test]
    async fn tombstone_prevents_resurrection_eviction_skips_download_and_409_missing_blob_retries() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let pdf = sample_pdf("EvictAndRetry");
        let b = match v1
            .import_book_bytes(&pdf, Some("evict.pdf"), Some("Éviction"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        let sess = v1
            .record_reading_session(&b.id, Utc::now(), Utc::now(), 900.0)
            .unwrap();

        // Force server to return 409 missing_blob once on first POST /v1/changes -> engine must upload & retry!
        transport.force_missing_blob_once();
        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("PC 1".into()))
            .await
            .unwrap();
        assert_eq!(transport.blob_count(), 1);
        assert!(transport.inner.lock().unwrap().post_calls >= 2);
        assert!(transport.inner.lock().unwrap().blob_put_calls >= 2);

        // Device 2 syncs & downloads book
        e2.setup_sync("https://sync.example.com", "tok", "sec", Some("PC 2".into()))
            .await
            .unwrap();
        assert!(v2.has_local_book_file(&b.id, BookFormat::Pdf));

        // Device 2 evicts book ("Libérer l'espace sur cet appareil")
        v2.evict_book_file(&b.id).unwrap();
        assert!(!v2.has_local_book_file(&b.id, BookFormat::Pdf));
        assert!(v2.is_book_evicted(&b.id).unwrap());

        // Next sync MUST skip background download for evicted book!
        e2.sync_now().await.unwrap();
        assert!(!v2.has_local_book_file(&b.id, BookFormat::Pdf));

        // On-demand download restores book and clears evictedBookIDs
        e2.download_evicted_book(&b.id).await.unwrap();
        assert!(v2.has_local_book_file(&b.id, BookFormat::Pdf));
        assert!(!v2.is_book_evicted(&b.id).unwrap());

        // Device 1 deletes everywhere ("Supprimer partout") -> preserves sessions, drops VPS blob!
        let removed_book = v1.delete_book_preserving_sessions(&b.id).unwrap().unwrap();
        e1.mark_book_deleted_everywhere(removed_book, vec![])
            .unwrap();
        e1.sync_now().await.unwrap();
        assert_eq!(transport.blob_count(), 0);

        // Device 2 pulls tombstone -> book gone, ReadingSession preserved, tombstone retained
        e2.sync_now().await.unwrap();
        let cat2 = v2.load_catalog().unwrap();
        assert!(cat2.books.is_empty());
        assert_eq!(cat2.reading_sessions.len(), 1);
        assert_eq!(cat2.reading_sessions[0].id, sess.id);

        // Delayed out-of-order BookSyncRecord for the deleted book ID MUST NOT resurrect it!
        let mut state2 = e2.load_state().unwrap();
        let mut cat2_mut = v2.load_catalog().unwrap();
        let stale_rec = BookSyncRecord {
            schema_version: 1,
            id: b.id.clone(),
            title: "Zombie".into(),
            author: None,
            sha256: b.sha256.clone(),
            file_size_bytes: b.file_size_bytes,
            format: BookFormat::Pdf,
            page_count: 1,
            current_page_index: 0,
            current_chapter_index: 0,
            chapter_progress_fraction: 0.0,
            status: ReadingStatus::ToRead,
            is_favorite: false,
            shelf_ids: vec![],
            added_at: b.added_at,
            last_opened_at: None,
            has_thumbnail: false,
            blob_id: "0".repeat(64),
            thumbnail_blob_id: None,
            is_intentional_duplicate: false,
            progress_revision: 99,
            progress_base_revision: 98,
            progress_updated_at: Utc::now(),
            progress_device_id: new_uuid(),
            progress_device_name: "OldDevice".into(),
            metadata_updated_at: Utc::now(),
            deleted_at: None,
            merged_into_book_id: None,
        };
        e2.apply_remote_book(stale_rec, &new_uuid(), &mut cat2_mut, &mut state2)
            .unwrap();
        assert!(cat2_mut.books.is_empty());
    }

    #[tokio::test]
    async fn envelope_entity_id_mismatch_rejected_and_local_overrides_preserved() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());

        let pdf = sample_pdf("SecurityCheck");
        let b = match v1
            .import_book_bytes(&pdf, Some("sec.pdf"), Some("Origine"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        // Set strictly local-only reader overrides
        v1.update_book_local_reader_overrides(
            &b.id,
            Some(crate::models::ReadingTheme::Nuit),
            true.into(),
            true.into(),
        )
        .unwrap();

        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("PC".into()))
            .await
            .unwrap();

        let state = e1.load_state().unwrap();
        let salt = decode_base64_standard_strict(state.vault_salt_base64.as_deref().unwrap()).unwrap();
        let subkeys = e1.derive_subkeys_for_vault("sec", &salt, state.kdf_iterations).unwrap();

        // Craft a malicious ChangeLogItem where outer entityId != inner record.id
        let outer_entity_id = new_uuid();
        let change_id = new_uuid();
        let rec = BookSyncRecord {
            schema_version: 1,
            id: b.id.clone(), // differs from outer_entity_id!
            title: "Tampered".into(),
            author: None,
            sha256: b.sha256.clone(),
            file_size_bytes: b.file_size_bytes,
            format: BookFormat::Pdf,
            page_count: 1,
            current_page_index: 0,
            current_chapter_index: 0,
            chapter_progress_fraction: 0.0,
            status: ReadingStatus::ToRead,
            is_favorite: false,
            shelf_ids: vec![],
            added_at: b.added_at,
            last_opened_at: None,
            has_thumbnail: false,
            blob_id: derive_blob_id(&subkeys.blob_id_key, "book", &b.sha256).unwrap(),
            thumbnail_blob_id: None,
            is_intentional_duplicate: false,
            progress_revision: 1,
            progress_base_revision: 0,
            progress_updated_at: Utc::now(),
            progress_device_id: new_uuid(),
            progress_device_name: "Evil".into(),
            metadata_updated_at: Utc::now() + chrono::Duration::seconds(60),
            deleted_at: None,
            merged_into_book_id: None,
        };
        let ct = encrypt_record(&subkeys, EntityType::Book, &outer_entity_id, &change_id, &rec).unwrap();
        let bad_item = ChangeLogItem {
            seq: 99,
            change_id,
            device_id: new_uuid(),
            entity_type: EntityType::Book,
            entity_id: outer_entity_id,
            ciphertext_base64: ct,
            created_at: Utc::now(),
        };

        let mut cat = v1.load_catalog().unwrap();
        let mut st = e1.load_state().unwrap();
        assert!(e1.apply_remote_change_item(&bad_item, &subkeys, &mut cat, &mut st).is_err());
        assert_eq!(cat.books[0].title, "Origine");

        // Now apply a valid metadata update with matching entityId -> title updates, local overrides preserved!
        let valid_cid = new_uuid();
        let valid_rec = BookSyncRecord {
            title: "Titre Synchronisé".into(),
            ..rec
        };
        let valid_ct = encrypt_record(&subkeys, EntityType::Book, &b.id, &valid_cid, &valid_rec).unwrap();
        // Deliberately use outer device_id == local device_id (not in pushedChangeIds) to prove we never skip by deviceId!
        let valid_item = ChangeLogItem {
            seq: 100,
            change_id: valid_cid,
            device_id: st.device_id.clone(),
            entity_type: EntityType::Book,
            entity_id: b.id.clone(),
            ciphertext_base64: valid_ct,
            created_at: Utc::now(),
        };
        e1.apply_remote_change_item(&valid_item, &subkeys, &mut cat, &mut st)
            .unwrap();
        assert_eq!(cat.books[0].title, "Titre Synchronisé");
        assert_eq!(cat.books[0].preferred_theme, Some(crate::models::ReadingTheme::Nuit));
        assert!(cat.books[0].auto_crop_margins);
        assert!(cat.books[0].prefers_reflow_mode);
    }

    #[tokio::test]
    async fn newly_paired_device_replaying_sha256_merge_retains_later_metadata_edits_without_stale_push() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());
        let (_d3, v3, e3) = make_device(transport.clone());

        let shared_pdf = sample_pdf("LesMiserablesReplay");

        // Device A imports Book L (later addedAt) and pushes (seq=1)
        let book_l = match v1
            .import_book_bytes(&shared_pdf, Some("l.pdf"), Some("Titre Brouillon L"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        let mut cat1 = v1.load_catalog().unwrap();
        cat1.books[0].added_at = Utc::now() - chrono::Duration::hours(2);
        v1.save_catalog(&cat1).unwrap();
        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("Device A".into()))
            .await
            .unwrap();
        assert_eq!(transport.change_count(), 1);

        // Device B has earlier offline copy W (canonical winner W) and pairs -> pushes W (seq=2) + L tombstone (seq=3)
        let book_w = match v2
            .import_book_bytes(&shared_pdf, Some("w.pdf"), Some("Titre Initial W"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        assert_ne!(book_l.id, book_w.id);
        let mut cat2 = v2.load_catalog().unwrap();
        cat2.books[0].added_at = Utc::now() - chrono::Duration::hours(4);
        v2.save_catalog(&cat2).unwrap();

        e2.setup_sync("https://sync.example.com", "tok", "sec", Some("Device B".into()))
            .await
            .unwrap();
        assert_eq!(transport.change_count(), 3);

        // Device B edits W's metadata (seq=4) strictly after seq=2
        tokio::time::sleep(Duration::from_millis(20)).await;
        let updated_w = v2
            .update_book_metadata(
                &book_w.id,
                "Les Misérables — Édition Définitive".into(),
                Some("Victor Hugo".into()),
                Some(1200),
            )
            .unwrap();
        let fav_w = v2.toggle_favorite(&updated_w.id).unwrap();
        e2.mark_book_imported_or_metadata_changed(&fav_w).unwrap();
        e2.sync_now().await.unwrap();
        assert_eq!(transport.change_count(), 4);

        // Wait briefly so Device C's Utc::now() is strictly GREATER than seq=4's metadataUpdatedAt
        // (proving Device C does NOT stamp Utc::now() mid-pull at seq=2 and drop seq=4!)
        tokio::time::sleep(Duration::from_millis(30)).await;

        let posts_before_c = transport.post_calls();

        // Newly paired Device C replays seq=1..4 from seq=0
        e3.setup_sync("https://sync.example.com", "tok", "sec", Some("Device C".into()))
            .await
            .unwrap();

        // Device C MUST retain seq=4 metadata and push NOTHING back to VPS!
        let cat3 = v3.load_catalog().unwrap();
        assert_eq!(cat3.books.len(), 1);
        assert_eq!(cat3.books[0].id, book_w.id);
        assert_eq!(cat3.books[0].title, "Les Misérables — Édition Définitive");
        assert_eq!(cat3.books[0].author.as_deref(), Some("Victor Hugo"));
        assert!(cat3.books[0].is_favorite);

        let st3 = e3.load_state().unwrap();
        assert!(st3.pending_tombstones.is_empty());
        assert!(!st3.book_trackers.get(&book_w.id).unwrap().dirty_metadata);
        assert!(e3.can_evict_book(&book_w.id).unwrap());

        assert_eq!(transport.change_count(), 4);
        assert_eq!(transport.post_calls(), posts_before_c);
    }

    #[tokio::test]
    async fn pull_stalled_has_more_fails_closed_and_chunk_persistence_survives_chunk2_error() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());

        e1.setup_sync("https://sync.example.com", "tok", "sec", Some("PC".into()))
            .await
            .unwrap();

        // 1. Non-advancing hasMore=true must error cleanly instead of looping forever
        transport.set_stalled_has_more(true);
        let err = e1.sync_now().await.unwrap_err();
        assert!(matches!(err, SyncError::Protocol(_)));
        transport.set_stalled_has_more(false);

        // 2. Create 205 dirty shelves (> 1 chunk of 200), fail chunk 2 -> chunk 1 state MUST persist!
        for i in 0..205 {
            let s = v1.create_shelf(&format!("Étagère {i}")).unwrap();
            e1.mark_entity_dirty(EntityType::Shelf, &s.id).unwrap();
        }
        let next_post_num = transport.post_calls() + 2; // chunk 1 succeeds, chunk 2 fails
        transport.set_fail_post_on_call(Some(next_post_num));

        assert!(e1.sync_now().await.is_err());

        // Chunk 1 (200 items) MUST already be persisted in pushed_change_ids and marked clean!
        let st_after_partial = e1.load_state().unwrap();
        assert_eq!(st_after_partial.pushed_change_ids.len(), 200);
        let remaining_dirty = st_after_partial
            .entity_meta
            .values()
            .filter(|m| m.dirty)
            .count();
        assert_eq!(remaining_dirty, 5);

        // Retrying sync_now pushes ONLY the remaining 5 items
        e1.sync_now().await.unwrap();
        let st_final = e1.load_state().unwrap();
        assert_eq!(st_final.pushed_change_ids.len(), 205);
        assert_eq!(
            st_final.entity_meta.values().filter(|m| m.dirty).count(),
            0
        );
    }

    #[tokio::test]
    async fn vault_changed_resets_tombstones_and_reuploads_existing_entities() {
        let transport = MockSyncTransport::new();
        let (_d1, v1, e1) = make_device(transport.clone());
        let (_d2, v2, e2) = make_device(transport.clone());

        let pdf = sample_pdf("VaultSwitchBook");
        let book = match v1
            .import_book_bytes(&pdf, Some("v.pdf"), Some("Survivant"), false)
            .unwrap()
        {
            ImportBookResult::Imported { book } => book,
            _ => panic!(),
        };
        let keep_shelf = v1.create_shelf("Romans").unwrap();
        let del_shelf = v1.create_shelf("Temporaire").unwrap();
        e1.mark_entity_dirty(EntityType::Shelf, &keep_shelf.id).unwrap();
        e1.mark_entity_dirty(EntityType::Shelf, &del_shelf.id).unwrap();

        // Sync to Vault 1, then delete del_shelf (creating a tombstone in Vault 1 state)
        e1.setup_sync("https://sync.example.com", "tok", "sec1", Some("PC 1".into()))
            .await
            .unwrap();
        assert!(e1.can_evict_book(&book.id).unwrap());

        v1.delete_shelf(&del_shelf.id).unwrap();
        e1.mark_shelf_deleted(del_shelf).unwrap();
        e1.sync_now().await.unwrap();
        assert!(!e1.load_state().unwrap().tombstones.is_empty());

        // Wipe remote vault on server and initialize a brand-new Vault 2
        transport.delete_vault("https://sync.example.com", "tok").await.unwrap();
        e1.setup_sync("https://sync.example.com", "tok", "sec2", Some("PC 1".into()))
            .await
            .unwrap();

        // Stale tombstones cleared and surviving shelf + book re-uploaded cleanly to Vault 2!
        assert!(e1.load_state().unwrap().tombstones.is_empty());
        e2.setup_sync("https://sync.example.com", "tok", "sec2", Some("PC 2".into()))
            .await
            .unwrap();
        let cat2 = v2.load_catalog().unwrap();
        assert_eq!(cat2.books.len(), 1);
        assert_eq!(cat2.books[0].id, book.id);
        assert_eq!(cat2.shelves.len(), 1);
        assert_eq!(cat2.shelves[0].id, keep_shelf.id);
        assert_eq!(cat2.shelves[0].name, "Romans");
    }
}
