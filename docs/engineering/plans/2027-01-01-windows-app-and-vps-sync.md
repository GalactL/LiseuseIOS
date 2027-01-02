# Implementation Plan: Liseuse Windows Desktop App & E2EE VPS Sync

- **Source spec**: `docs/engineering/specs/2027-01-01-windows-app-and-vps-sync.md`
- **Base ref**: `origin/main` (`fbbed0c`) -> integration branch `feat/windows-app-and-vps-sync`
- **Stacks**: Shared protocol (`sync-protocol/`), VPS server (`sync-server/`: Node 24 TypeScript + `node:sqlite` + Docker/Caddy), Windows app (`windows/`: Tauri v2 Rust backend + React 19/TypeScript/Vite + `pdfjs-dist`), iOS sync (`Liseuse/`: Swift 5.9 native Apple frameworks only).

## Review Focus

- **Wrong-key & tampered-ciphertext safety**: Wrong Sync Secret Key or altered AEAD ciphertext/AAD must fail on sentinel/record decryption without mutating or corrupting any local vault state.
- **Evicted book vs background auto-download loop**: Local `evictedBookIDs` must persist across restarts and prevent background sync from re-downloading evicted files, while opening offline displays a French offline notice and opening online re-downloads cleanly.
- **Offline divergence & "Revenir" persistence**: Concurrent offline reads must trigger the conflict banner (with device name, position, status, timestamp); non-conflicting remote jumps (forward or backward) auto-apply with a "Revenir" undo that bumps revision and persists back on click.
- **Intentional duplicates & stats preservation on delete**: `Supprimer partout` must preserve historical `ReadingSession` rows (totals/streaks) and only delete a VPS blob when zero active non-tombstoned books reference its `blobId`.
- **iOS ATS & zero-dep CI compliance**: `Liseuse/Resources/Info.plist` must keep `NSAppTransportSecurity` strictly `{NSAllowsArbitraryLoads: false}` while adding `NSCameraUsageDescription`, use zero third-party Swift packages, and pass `.github/workflows/ios-altstore.yml` path filtering without regressing AltStore publishing.

## Initial ready frontier

- `T1` (Shared sync protocol, schemas, and golden cross-platform crypto test vectors)

## Tasks

### T1 — Shared Sync Protocol & Golden Crypto Vectors
- **Owned paths**: `sync-protocol/**`, `docs/engineering/specs/2027-01-01-windows-app-and-vps-sync.md`
- **Dependencies**: none (`ready_when`: immediately)
- **Deliverables**:
  - `sync-protocol/PROTOCOL.md`: Versioned v1 wire protocol (`/v1/health`, `/v1/vault`, `/v1/changes`, `/v1/blobs/:blobId`), PBKDF2-HMAC-SHA256 (600,000 iter) -> HKDF-SHA256 subkeys (`sentinelKey`, `recordKey`, `blobKey`, `blobIdKey`), AES-256-GCM combined envelope + AADs, `liseuse-sync://pair?v=1&payload=...` QR bundle, entity schemas (`BookSyncRecord`, `ShelfSyncRecord`, `BookmarkSyncRecord`, `ReadingSessionSyncRecord`, `WebSourceSyncRecord`), deterministic merge/conflict/eviction/blob-refcount rules.
  - `sync-protocol/schema/v1.json`: JSON Schema for protocol payloads & QR bundle.
  - `sync-protocol/test-vectors/crypto-v1.json` + `sync-protocol/scripts/verify-vectors.mjs`: Deterministic golden vectors verified by `node sync-protocol/scripts/verify-vectors.mjs`.
- **Route**: Gemini `gemini-4-neon-high` (deep); independent read-only review `gemini-4-carbon-high`.

### T2 — Self-Hosted VPS Sync Server
- **Owned paths**: `sync-server/**`
- **Dependencies**: `T1` (`ready_when`: `T1` integrated)
- **Deliverables**:
  - Node 24 TypeScript server (`node:http`, `node:sqlite`, `node:crypto`), constant-time Bearer token auth, configurable payload limits & per-IP rate limiting.
  - Endpoints: `GET /v1/health`, `GET/PUT/DELETE /v1/vault`, `GET/POST /v1/changes` (atomic batch, idempotent `changeId`, server-side `blobRefs` ref-counting), `HEAD/PUT/GET /v1/blobs/:blobId` (streamed encrypted binary, SHA-256 integrity, auto-GC when ref count hits 0).
  - Deployment files: `Dockerfile`, `docker-compose.yml` (with Caddy automatic HTTPS), `Caddyfile.example`, `.env.example`, French `README.md`.
  - Verification: `pnpm --dir sync-server test` (auth, rate limits, sentinel, idempotency, blob ref-count GC, zero-plaintext disk audit, golden vector verification) + `pnpm --dir sync-server build`.
- **Route**: Gemini `gemini-4-neon-high` (deep); independent read-only review `gemini-4-carbon-high`.

### T3 — Windows Desktop Core Backend (Tauri v2 Rust Vault, Crypto, Sync & Sources)
- **Owned paths**: `windows/src-tauri/**`, `windows/package.json`, `windows/pnpm-lock.yaml`, `windows/tsconfig.json`, `windows/tsconfig.node.json`, `windows/vite.config.ts`, `windows/index.html`, `windows/vitest.config.ts`
- **Dependencies**: `T1` (`ready_when`: `T1` integrated)
- **Deliverables**:
  - Tauri v2 + Vite/React/TypeScript workspace scaffold with Windows NSIS/MSI bundling config (`tauri.conf.json`, French app metadata, app icon).
  - Rust core modules: `crypto.rs` (exact match to `sync-protocol/test-vectors/crypto-v1.json`), `vault.rs` (AES-256-GCM local vault + Windows DPAPI/Credential Manager master key + `evictedBookIDs` persistence + `delete_book_preserving_sessions`), `models.rs` (full parity with iOS `LibraryCatalog`, all 4 statuses incl. `paused`), `epub.rs` (ZIP/OPF/TOC/HTML sanitizer), `sync_engine.rs` (HTTPS-only client, sentinel check, auto-download skipping evicted, conflict/fast-forward/backward/Revenir state, QR pairing encode/decode), `web_sources.rs` (Internet Archive API, French presets, Direct HTTPS URL validator/downloader, ephemeral domain-locked Tauri `WebviewWindow` browser), `commands.rs` (typed Tauri IPC commands).
  - Verification: `cargo test --manifest-path windows/src-tauri/Cargo.toml` (including golden vector test, merge/conflict/eviction tests, EPUB sanitizer & URL validator tests) + `cargo check`.
- **Route**: Gemini `gemini-4-neon-high` (deep); independent read-only review `gemini-4-carbon-high`.

### T4 — Windows Desktop Frontend UI (Liquid Glass, Readers, Sources, Stats, Settings & Sync)
- **Owned paths**: `windows/src/**`
- **Dependencies**: `T3` (`ready_when`: `T3` integrated)
- **Deliverables**:
  - Liquid Glass CSS/theme system reproducing exact iOS palettes (`Ardoise`, `Neutre`, `Papier`, `Azur`, `Sauge`, `Lavande` Light/Dark), Reduced Glass mode, Editorial themes (`Papier`, `Sépia`, `Nuit`), `#FFB847` Eye Protection overlay + schedule, floating capsule 4-tab bar adapted cleanly to desktop & narrow widths.
  - Complete 4 tabs: `Bibliothèque` (drag-and-drop & picker import, duplicate prompt, shelves, favorites, 4 statuses incl. `paused`, search/sort/filter, batch actions, metadata edit, cloud eviction badge, 2-option delete dialog), `Sources` (Internet Archive respecting toggle, French presets, Direct HTTPS URL import, ephemeral in-app browser launcher), `Statistiques` (active session tracker with 120s inactivity pause, streaks, daily/weekly/total, per-book stats), `Réglages` (appearance, Eye Protection, per-device reader prefs, Sync setup/status/QR display & paste/reset).
  - Full `PDFReader` (`pdfjs-dist`: single/2-page spread, auto margin crop, zoom, TOC, jump history, scrubber, bookmarks, full-text search highlight, ETA, keyboard/mouse) and `EPUBReader` (sanitized HTML, themes, Serif/Sans-serif/Lisible fonts, size 13-32pt, spacing, 1/2 columns, TOC, jump history, scrubber, bookmarks, search, ETA), plus non-blocking **"Revenir"** toast & **Conflict Choice Banner**.
  - Browser-previewable demo/mock bridge fallback (`windows/src/lib/bridge.ts`) so Playwright & `vitest` can also verify all UI surfaces in headless browser alongside Tauri IPC!
  - Verification: `pnpm --dir windows test` (`vitest`) + `pnpm --dir windows build` + live Playwright screenshot verification across Light/Dark/tabs/readers/Eye Protection/Conflict banner.
- **Route**: Gemini `gemini-4-neon-high` (deep); independent read-only review `gemini-4-carbon-high`.

### T5 — iOS Sync Integration & XCTests
- **Owned paths**: `Liseuse/**`, `LiseuseTests/**`
- **Dependencies**: `T1` (`ready_when`: `T1` integrated)
- **Deliverables**:
  - `Liseuse/Sources/Sync/`: `SyncCrypto.swift` (PBKDF2 via `CommonCrypto`, HKDF/AES-GCM/HMAC via `CryptoKit` matching golden vectors), `SyncModels.swift`, `SyncKeyStore.swift`, `SyncHTTPClient.swift` (dedicated HTTPS-only validator), `SyncMergeEngine.swift`, `SyncStore.swift`, `SyncSettingsView.swift`, `SyncQRScannerView.swift` (`AVFoundation` scan + `CoreImage` QR display).
  - `Liseuse/Resources/Info.plist`: add `NSCameraUsageDescription` (French); keep `NSAppTransportSecurity` strictly `{NSAllowsArbitraryLoads: false}`.
  - Minimal targeted edits in `EncryptedVault.swift` (`deleteBookPreservingSessions`, `evictBookFile`, `hasLocalBookFile`, `restoreEvictedBookFile`), `LibraryStore.swift`, `LiseuseApp.swift`, `RootShellView.swift`, `SettingsView.swift`, `LibraryView.swift`, `PDFReaderView.swift`, `EPUBReaderView.swift` (cloud badge, offline notice, 2-option delete, "Revenir" toast, conflict banner).
  - `LiseuseTests/SyncCryptoAndMergeTests.swift`: comprehensive XCTests covering golden vectors, merge/dedup/conflict/Revenir/eviction/delete-preserving-sessions/HTTPS validator.
  - Verification: Swift syntax/API audit, golden vector parity verification, `Info.plist` ATS compliance script check, zero third-party dependency check (`project.yml`).
- **Route**: Gemini `gemini-4-neon-high` (deep); independent read-only review `gemini-4-carbon-high`.

### T6 — Cross-System E2E Sync Harness & GitHub Actions Workflows
- **Owned paths**: `.github/workflows/**`, `sync-protocol/e2e/**`
- **Dependencies**: `T2`, `T4`, `T5` (`ready_when`: `T2`, `T4`, `T5` integrated)
- **Deliverables**:
  - Real end-to-end sync verification harness (`sync-protocol/e2e/run-e2e.mjs`) starting live `sync-server` and driving two real encrypted client instances (plus Rust sync-core test binary) through all 6 spec acceptance scenarios + zero-plaintext VPS disk audit!
  - Updated `.github/workflows/ios-altstore.yml` with path filters preserving AltStore publishing and all compliance checks.
  - New `.github/workflows/windows-build.yml` (Windows CI tests + `.exe`/`.msi` build) and `.github/workflows/sync-server.yml` (server tests + build + Docker build check).
  - Verification: `node sync-protocol/e2e/run-e2e.mjs` + YAML & workflow path-filter validation.
- **Route**: Gemini `gemini-4-neon-medium` (standard); independent review `gemini-4-neon-high`.
