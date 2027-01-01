use chrono::{DateTime, SecondsFormat, Utc};
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::collections::{BTreeMap, BTreeSet};
use uuid::Uuid;

pub fn new_uuid() -> String {
    Uuid::new_v4().to_string().to_ascii_lowercase()
}

pub fn normalize_uuid(raw: &str) -> Result<String, String> {
    let parsed = Uuid::parse_str(raw.trim()).map_err(|e| format!("UUID invalide: {e}"))?;
    Ok(parsed.to_string().to_ascii_lowercase())
}

pub fn format_iso8601_utc(dt: &DateTime<Utc>) -> String {
    dt.to_rfc3339_opts(SecondsFormat::Millis, true)
}

pub fn parse_iso8601_utc(raw: &str) -> Result<DateTime<Utc>, String> {
    DateTime::parse_from_rfc3339(raw.trim())
        .map(|dt| dt.with_timezone(&Utc))
        .map_err(|e| format!("Horodatage ISO-8601 invalide '{raw}': {e}"))
}

pub mod iso8601_utc {
    use super::*;

    pub fn serialize<S>(dt: &DateTime<Utc>, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        serializer.serialize_str(&format_iso8601_utc(dt))
    }

    pub fn deserialize<'de, D>(deserializer: D) -> Result<DateTime<Utc>, D::Error>
    where
        D: Deserializer<'de>,
    {
        let raw = String::deserialize(deserializer)?;
        parse_iso8601_utc(&raw).map_err(serde::de::Error::custom)
    }
}

pub mod iso8601_utc_opt {
    use super::*;

    pub fn serialize<S>(dt: &Option<DateTime<Utc>>, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        match dt {
            Some(v) => serializer.serialize_some(&format_iso8601_utc(v)),
            None => serializer.serialize_none(),
        }
    }

    pub fn deserialize<'de, D>(deserializer: D) -> Result<Option<DateTime<Utc>>, D::Error>
    where
        D: Deserializer<'de>,
    {
        let opt = Option::<String>::deserialize(deserializer)?;
        match opt {
            Some(raw) => parse_iso8601_utc(&raw)
                .map(Some)
                .map_err(serde::de::Error::custom),
            None => Ok(None),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum BookFormat {
    Pdf,
    Epub,
}

impl BookFormat {
    pub fn file_extension(&self) -> &'static str {
        match self {
            Self::Pdf => "pdf",
            Self::Epub => "epub",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ReadingStatus {
    ToRead,
    Reading,
    Paused,
    Finished,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ReadingTheme {
    Papier,
    Sepia,
    Nuit,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PageTransitionStyle {
    Slide,
    Curl,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ReaderFontFamily {
    Serif,
    SansSerif,
    Dyslexic,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ReaderLineSpacing {
    Compact,
    Normal,
    Relaxed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AppAppearanceMode {
    Light,
    Dark,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AppBackgroundColorPreset {
    Ardoise,
    Neutre,
    Papier,
    Azur,
    Sauge,
    Lavande,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppAppearanceSettings {
    pub mode: AppAppearanceMode,
    pub palette: AppBackgroundColorPreset,
    pub reduced_glass: bool,
}

impl Default for AppAppearanceSettings {
    fn default() -> Self {
        Self {
            mode: AppAppearanceMode::Light,
            palette: AppBackgroundColorPreset::Ardoise,
            reduced_glass: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EyeProtectionSchedule {
    pub is_enabled: bool,
    pub start_minutes: i32,
    pub end_minutes: i32,
}

impl Default for EyeProtectionSchedule {
    fn default() -> Self {
        Self {
            is_enabled: false,
            start_minutes: 21 * 60,
            end_minutes: 7 * 60,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EyeProtectionSettings {
    pub enabled: bool,
    pub intensity: f64,
    pub schedule: EyeProtectionSchedule,
}

impl Default for EyeProtectionSettings {
    fn default() -> Self {
        Self {
            enabled: false,
            intensity: 0.45,
            schedule: EyeProtectionSchedule::default(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderPreferences {
    pub theme: ReadingTheme,
    pub page_transition: PageTransitionStyle,
    pub auto_crop_margins: bool,
    pub two_page_spread_on_pad_landscape: bool,
    pub font_family: ReaderFontFamily,
    pub font_size_points: f64,
    pub line_spacing: ReaderLineSpacing,
    #[serde(default = "default_true")]
    pub is_internet_archive_enabled: bool,
    #[serde(default)]
    pub two_column_epub: bool,
}

fn default_true() -> bool {
    true
}

impl Default for ReaderPreferences {
    fn default() -> Self {
        Self {
            theme: ReadingTheme::Papier,
            page_transition: PageTransitionStyle::Slide,
            auto_crop_margins: false,
            two_page_spread_on_pad_landscape: true,
            font_family: ReaderFontFamily::Serif,
            font_size_points: 18.0,
            line_spacing: ReaderLineSpacing::Normal,
            is_internet_archive_enabled: true,
            two_column_epub: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalPreferences {
    #[serde(default)]
    pub appearance: AppAppearanceSettings,
    #[serde(default)]
    pub eye_protection: EyeProtectionSettings,
    #[serde(default)]
    pub reader_preferences: ReaderPreferences,
    #[serde(default, rename = "evictedBookIDs")]
    pub evicted_book_ids: BTreeSet<String>,
}

impl Default for LocalPreferences {
    fn default() -> Self {
        Self {
            appearance: AppAppearanceSettings::default(),
            eye_protection: EyeProtectionSettings::default(),
            reader_preferences: ReaderPreferences::default(),
            evicted_book_ids: BTreeSet::new(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Book {
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub author: Option<String>,
    pub sha256: String,
    pub file_size_bytes: i64,
    pub format: BookFormat,
    pub page_count: i32,
    pub current_page_index: i32,
    #[serde(default)]
    pub current_chapter_index: i32,
    #[serde(default)]
    pub chapter_progress_fraction: f64,
    pub status: ReadingStatus,
    pub is_favorite: bool,
    #[serde(default, rename = "shelfIDs")]
    pub shelf_ids: Vec<String>,
    #[serde(with = "iso8601_utc")]
    pub added_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub last_opened_at: Option<DateTime<Utc>>,
    pub has_thumbnail: bool,
    // Strictly local-only reader overrides (never synced)
    #[serde(default)]
    pub preferred_theme: Option<ReadingTheme>,
    #[serde(default)]
    pub auto_crop_margins: bool,
    #[serde(default)]
    pub prefers_reflow_mode: bool,
    // Sync metadata flag
    #[serde(default)]
    pub is_intentional_duplicate: bool,
}

impl Book {
    pub fn progress_fraction(&self) -> f64 {
        match self.format {
            BookFormat::Pdf => {
                if self.page_count <= 0 {
                    return 0.0;
                }
                if self.status == ReadingStatus::Finished {
                    return 1.0;
                }
                if self.page_count == 1 {
                    return if self.current_page_index > 0 { 1.0 } else { 0.0 };
                }
                let clamped = self.current_page_index.clamp(0, self.page_count - 1);
                (clamped as f64) / ((self.page_count - 1) as f64)
            }
            BookFormat::Epub => {
                if self.status == ReadingStatus::Finished {
                    return 1.0;
                }
                let frac = if self.chapter_progress_fraction.is_finite() {
                    self.chapter_progress_fraction.clamp(0.0, 1.0)
                } else {
                    0.0
                };
                if self.page_count <= 0 {
                    return frac;
                }
                let ch = self.current_chapter_index.clamp(0, self.page_count - 1);
                (((ch as f64) + frac) / (self.page_count as f64)).clamp(0.0, 1.0)
            }
        }
    }

    pub fn progress_percent(&self) -> i32 {
        (self.progress_fraction() * 100.0).round().clamp(0.0, 100.0) as i32
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Shelf {
    pub id: String,
    pub name: String,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
    pub sort_order: i32,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Bookmark {
    pub id: String,
    #[serde(rename = "bookID")]
    pub book_id: String,
    pub page_index: i32,
    #[serde(default)]
    pub excerpt: Option<String>,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
    #[serde(default)]
    pub chapter_progress_fraction: Option<f64>,
    #[serde(default)]
    pub chapter_title: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReadingSession {
    pub id: String,
    #[serde(rename = "bookID")]
    pub book_id: String,
    #[serde(with = "iso8601_utc")]
    pub started_at: DateTime<Utc>,
    #[serde(with = "iso8601_utc")]
    pub ended_at: DateTime<Utc>,
    pub active_duration_seconds: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WebSource {
    pub id: String,
    pub name: String,
    #[serde(rename = "baseURLString")]
    pub base_url_string: String,
    #[serde(default)]
    pub allowed_hosts: Vec<String>,
    pub is_enabled: bool,
    pub is_built_in: bool,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryCatalog {
    pub schema_version: u32,
    #[serde(default)]
    pub books: Vec<Book>,
    #[serde(default)]
    pub shelves: Vec<Shelf>,
    #[serde(default)]
    pub bookmarks: Vec<Bookmark>,
    #[serde(default)]
    pub reading_sessions: Vec<ReadingSession>,
    #[serde(default)]
    pub web_sources: Vec<WebSource>,
    #[serde(default)]
    pub reader_preferences: ReaderPreferences,
}

impl Default for LibraryCatalog {
    fn default() -> Self {
        Self {
            schema_version: 1,
            books: Vec::new(),
            shelves: Vec::new(),
            bookmarks: Vec::new(),
            reading_sessions: Vec::new(),
            web_sources: Vec::new(),
            reader_preferences: ReaderPreferences::default(),
        }
    }
}

// ============================================================================
// Sync Protocol v1 Wire & State Models (exact schema/v1.json parity)
// ============================================================================

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EntityType {
    Book,
    Shelf,
    Bookmark,
    ReadingSession,
    WebSource,
}

impl EntityType {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Book => "book",
            Self::Shelf => "shelf",
            Self::Bookmark => "bookmark",
            Self::ReadingSession => "reading_session",
            Self::WebSource => "web_source",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookSyncRecord {
    pub schema_version: u32,
    pub id: String,
    pub title: String,
    #[serde(default)]
    pub author: Option<String>,
    pub sha256: String,
    pub file_size_bytes: i64,
    pub format: BookFormat,
    pub page_count: i32,
    pub current_page_index: i32,
    pub current_chapter_index: i32,
    pub chapter_progress_fraction: f64,
    pub status: ReadingStatus,
    pub is_favorite: bool,
    #[serde(rename = "shelfIDs")]
    pub shelf_ids: Vec<String>,
    #[serde(with = "iso8601_utc")]
    pub added_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub last_opened_at: Option<DateTime<Utc>>,
    pub has_thumbnail: bool,
    pub blob_id: String,
    #[serde(default)]
    pub thumbnail_blob_id: Option<String>,
    pub is_intentional_duplicate: bool,
    pub progress_revision: i64,
    pub progress_base_revision: i64,
    #[serde(with = "iso8601_utc")]
    pub progress_updated_at: DateTime<Utc>,
    pub progress_device_id: String,
    pub progress_device_name: String,
    #[serde(with = "iso8601_utc")]
    pub metadata_updated_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub deleted_at: Option<DateTime<Utc>>,
    #[serde(default)]
    pub merged_into_book_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShelfSyncRecord {
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
    pub sort_order: i32,
    #[serde(with = "iso8601_utc")]
    pub updated_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub deleted_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BookmarkSyncRecord {
    pub schema_version: u32,
    pub id: String,
    #[serde(rename = "bookID")]
    pub book_id: String,
    pub page_index: i32,
    #[serde(default)]
    pub excerpt: Option<String>,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
    #[serde(default)]
    pub chapter_progress_fraction: Option<f64>,
    #[serde(default)]
    pub chapter_title: Option<String>,
    #[serde(with = "iso8601_utc")]
    pub updated_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub deleted_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReadingSessionSyncRecord {
    pub schema_version: u32,
    pub id: String,
    #[serde(rename = "bookID")]
    pub book_id: String,
    #[serde(with = "iso8601_utc")]
    pub started_at: DateTime<Utc>,
    #[serde(with = "iso8601_utc")]
    pub ended_at: DateTime<Utc>,
    pub active_duration_seconds: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WebSourceSyncRecord {
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    #[serde(rename = "baseURLString")]
    pub base_url_string: String,
    pub allowed_hosts: Vec<String>,
    pub is_enabled: bool,
    pub is_built_in: bool,
    #[serde(with = "iso8601_utc")]
    pub created_at: DateTime<Utc>,
    #[serde(with = "iso8601_utc")]
    pub updated_at: DateTime<Utc>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub deleted_at: Option<DateTime<Utc>>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressSnapshot {
    pub current_page_index: i32,
    pub current_chapter_index: i32,
    pub chapter_progress_fraction: f64,
    pub progress_percent: i32,
    pub status: ReadingStatus,
    pub device_id: String,
    pub device_name: String,
    #[serde(with = "iso8601_utc")]
    pub updated_at: DateTime<Utc>,
    pub revision: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProgressConflict {
    pub book_id: String,
    pub local: ProgressSnapshot,
    pub remote: ProgressSnapshot,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingRevertState {
    pub book_id: String,
    pub previous_page_index: i32,
    pub previous_chapter_index: i32,
    pub previous_chapter_progress_fraction: f64,
    pub previous_status: ReadingStatus,
    pub remote_device_name: String,
    pub applied_remote_revision: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TombstoneEntry {
    pub entity_type: EntityType,
    pub entity_id: String,
    #[serde(with = "iso8601_utc")]
    pub deleted_at: DateTime<Utc>,
    pub change_id: String,
    #[serde(default)]
    pub merged_into_book_id: Option<String>,
}

pub type TombstoneMap = BTreeMap<String, TombstoneEntry>;

pub fn tombstone_key(entity_type: EntityType, entity_id: &str) -> String {
    format!("{}:{}", entity_type.as_str(), entity_id.to_ascii_lowercase())
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SyncStatusSummary {
    pub is_configured: bool,
    pub server_url: Option<String>,
    pub device_id: String,
    pub device_name: String,
    pub vault_id: Option<String>,
    #[serde(default, with = "iso8601_utc_opt")]
    pub last_synced_at: Option<DateTime<Utc>>,
    pub last_seq: i64,
    pub pending_changes_count: usize,
    pub is_syncing: bool,
    pub last_error: Option<String>,
    pub unresolved_conflicts_count: usize,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dual_iso8601_parsing_and_canonical_millis_serialization() {
        let with_ms = parse_iso8601_utc("2027-01-01T12:30:45.123Z").unwrap();
        let without_ms = parse_iso8601_utc("2027-01-01T12:30:45Z").unwrap();
        let with_offset = parse_iso8601_utc("2027-01-01T13:30:45+01:00").unwrap();
        assert_eq!(format_iso8601_utc(&with_ms), "2027-01-01T12:30:45.123Z");
        assert_eq!(format_iso8601_utc(&without_ms), "2027-01-01T12:30:45.000Z");
        assert_eq!(without_ms, with_offset);
    }

    #[test]
    fn optional_nullable_fields_deserialize_omitted_and_null_identically() {
        let omitted = r#"{
            "schemaVersion": 1,
            "id": "22222222-3333-4444-8555-666666666666",
            "title": "Les Misérables",
            "sha256": "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16",
            "fileSizeBytes": 43,
            "format": "pdf",
            "pageCount": 1200,
            "currentPageIndex": 42,
            "currentChapterIndex": 0,
            "chapterProgressFraction": 0,
            "status": "reading",
            "isFavorite": true,
            "shelfIDs": [],
            "addedAt": "2027-01-01T10:00:00Z",
            "hasThumbnail": false,
            "blobId": "651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418",
            "isIntentionalDuplicate": false,
            "progressRevision": 1,
            "progressBaseRevision": 0,
            "progressUpdatedAt": "2027-01-01T10:00:00.000Z",
            "progressDeviceId": "99999999-8888-4777-8666-555555555555",
            "progressDeviceName": "Windows",
            "metadataUpdatedAt": "2027-01-01T10:00:00Z"
        }"#;
        let explicit_null = r#"{
            "schemaVersion": 1,
            "id": "22222222-3333-4444-8555-666666666666",
            "title": "Les Misérables",
            "author": null,
            "sha256": "97844b79c35c5d46ab25c5444f66c7ff41bf20762151f857b454e2636f5f1c16",
            "fileSizeBytes": 43,
            "format": "pdf",
            "pageCount": 1200,
            "currentPageIndex": 42,
            "currentChapterIndex": 0,
            "chapterProgressFraction": 0,
            "status": "reading",
            "isFavorite": true,
            "shelfIDs": [],
            "addedAt": "2027-01-01T10:00:00.000Z",
            "lastOpenedAt": null,
            "hasThumbnail": false,
            "blobId": "651209a1053bb683c39ac28cf5576a7a58d24bba79548e75bc996e88ebc59418",
            "thumbnailBlobId": null,
            "isIntentionalDuplicate": false,
            "progressRevision": 1,
            "progressBaseRevision": 0,
            "progressUpdatedAt": "2027-01-01T10:00:00.000Z",
            "progressDeviceId": "99999999-8888-4777-8666-555555555555",
            "progressDeviceName": "Windows",
            "metadataUpdatedAt": "2027-01-01T10:00:00.000Z",
            "deletedAt": null,
            "mergedIntoBookId": null
        }"#;

        let a: BookSyncRecord = serde_json::from_str(omitted).unwrap();
        let b: BookSyncRecord = serde_json::from_str(explicit_null).unwrap();
        assert_eq!(a, b);
        let reencoded = serde_json::to_string(&a).unwrap();
        assert!(reencoded.contains("2027-01-01T10:00:00.000Z"));
    }
}
