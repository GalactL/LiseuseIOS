# Specification: Liseuse Windows Desktop App & End-to-End Encrypted VPS Sync

- **Status**: Accepted
- **Date**: 2027-01-01
- **Scope**: Architectural — Windows desktop application, self-hosted VPS sync server, iOS sync client integration, and monorepo CI integration.

## 1. Outcome

Deliver an installable, offline-capable **Windows desktop version of Liseuse** matching the iOS app's **Liquid Glass** & **Editorial** visual identity and feature set (French UI), together with a **self-hosted, zero-knowledge end-to-end encrypted (E2EE) sync service** deployable on the user's personal VPS and integrated into the existing iOS app. Importing or reading a book on either iPhone/iPad or Windows seamlessly syncs the library, book files, reading positions, bookmarks, and statistics across devices.

## 2. In Scope

### A. Windows Desktop Application (`windows/`)
- **Installable & offline-first**: Standalone Windows desktop installer (`.exe`/`.msi`), storing the local library, protected vault, covers, and downloaded PDF/EPUB files locally for full offline reading.
- **Visual identity parity**: French UI reproducing Liseuse's Liquid Glass aesthetic (`Liseuse/Sources/Theme/LiquidGlassTheme.swift`) — Light (`Clair`) / Dark (`Sombre`) modes, 6 canvas palettes (`Ardoise`, `Neutre`, `Papier`, `Azur`, `Sauge`, `Lavande`), Reduced Glass solid mode, floating translucent capsule navigation (`Bibliothèque`, `Sources`, `Statistiques`, `Réglages`) adapted cleanly to desktop window widths, Editorial reader themes (`Papier` `#FAF8F4`, `Sépia` `#F4ECD8`, `Nuit` `#141413`), and warm amber Eye Protection overlay with intensity and schedule.
- **Full V1 feature parity with iOS**:
  - **Bibliothèque**: Import PDF & EPUB via file picker or drag-and-drop; SHA-256 duplicate detection (preserving intentional duplicate import option); custom shelves (`Shelf`), favorites, all 4 reading statuses (`toRead`, `reading`, `paused` / « En pause », `finished` — excluding `paused` from "Continuer la lecture" as on iOS), search, sort/filter, multi-select batch actions, metadata editing, cover thumbnails.
  - **PDF Reader**: Single-page & 2-page spread modes, auto margin cropping, zoom/fit controls, TOC/outline, jump history, chapter/page scrubber, bookmarks, full-text search with match highlighting, reading ETA footer, keyboard & mouse/trackpad navigation.
  - **EPUB Reader**: Sanitized HTML/CSS rendering, Editorial themes, font family (`Serif`, `Sans-serif`, `Lisible`), font size, line spacing (`compact`, `normal`, `relaxed`), 1- or 2-column layout, TOC, jump history, chapter scrubber, bookmarks, full-text search, reading ETA footer, keyboard/mouse navigation.
  - **Sources**: Built-in Internet Archive search/download (respecting the `Réglages` toggle and rejecting DRM), recommended French public-domain presets (BEQ, ELG, Gallica BnF, Wikisource FR, Nos Livres), **Direct HTTPS URL import**, custom user-authorized HTTPS sources, and an **ephemeral, cookie-free domain-locked in-app browser** mirroring iOS `SandboxedWebBrowserView` and `URLSecurityValidator` rules.
  - **Statistiques**: Active reading session tracking (with inactivity pause), daily/weekly/total reading duration, current & longest streak, per-book stats, reflecting merged sessions from all synced devices.
  - **Réglages**: Appearance, Eye Protection, reader defaults, Internet Archive toggle, and **Synchronisation** configuration/status.

### B. Self-Hosted VPS Sync Server (`sync-server/`)
- **Single-user self-hosted deployment**: Packaged for straightforward deployment on a Linux VPS behind **HTTPS** with standard CA-signed TLS certificates (e.g. Docker Compose + reverse-proxy/TLS setup guide), exposing a versioned HTTPS sync API.
- **Zero-knowledge storage**: Stores only opaque authenticated-encrypted blobs (book files, thumbnails), an encrypted vault header/key-check sentinel, and encrypted sync state/change logs. Never receives plaintext book contents, metadata, titles, reading positions, or the Sync Secret Key.
- **Blob reference counting & abuse protection**: Encrypted book/thumbnail blobs are content-addressed (derived from `sha256` + vault key) and deleted from VPS storage only when zero active (non-tombstoned) `Book` records reference them — keeping intentional duplicate copies safe. Server enforces single-user auth token separation from the E2EE key, strict payload size limits, rate limiting, and atomic/idempotent operations.

### C. Cross-Device Sync & iOS Integration (`Liseuse/`)
- **iOS integration**: Adds an optional **Synchronisation** section in iOS `Réglages` using strictly native Apple frameworks (`CryptoKit`, `CommonCrypto`, `URLSession`, `Security`, `AVFoundation` for QR scanning with `NSCameraUsageDescription` added to `Liseuse/Resources/Info.plist`) — maintaining zero third-party Swift dependencies and strict HTTPS (`NSAllowsArbitraryLoads = false`).
- **Synced data**:
  - Book files (PDF/EPUB) & cover thumbnails.
  - Full `Book` identity & metadata: `id` (UUID), `title`, `author`, `sha256`, `fileSizeBytes`, `format`, `pageCount`, `status` (`toRead`/`reading`/`paused`/`finished`), `isFavorite`, `shelfIDs`, `addedAt`, `lastOpenedAt`, `hasThumbnail`.
  - Reading progress: PDF `currentPageIndex`; EPUB `currentChapterIndex` + `chapterProgressFraction`.
  - `Shelf` records, `Bookmark` records, custom `WebSource` entries, and `ReadingSession` records.
- **Local-only data (never synced)**: All per-device display & comfort preferences (`AppAppearanceMode`, canvas palette, Reduced Glass, Eye Protection settings, `ReaderPreferences` such as theme/font/size/spacing/columns/spread/transitions/Internet Archive toggle, per-book local overrides `preferredTheme`/`autoCropMargins`/`prefersReflowMode`), plus local `evictedBookIDs`.
- **Device pairing, key check & non-empty merge**:
  - First device configures the HTTPS server URL + server access token and generates (or enters) a high-entropy **Sync Secret Key / Recovery Passphrase** stored securely locally (iOS Keychain / Windows Credential Manager), writing an encrypted key-check sentinel to the VPS.
  - Additional devices link by entering credentials manually or via a versioned pairing QR payload (`{version, serverUrl, accessToken, syncSecretKey}` — displayable on either device behind user confirmation; scannable on iOS via camera and pasteable/scannable on Windows).
  - Wrong-key check: Linking decrypts the remote key-check sentinel first; decryption failure rejects pairing cleanly ("Clé secrète incorrecte") without touching local data.
  - Linking a device that already has local books/shelves performs a **non-destructive merge** (never wipes local data): books imported independently offline with identical `sha256` (non-intentional-duplicate) merge onto the earliest `addedAt` canonical `Book.id` with `Bookmark.bookID` and `ReadingSession.bookID` remapped automatically.
  - Key rotation in V1 is handled by explicit remote vault reset from one device (re-uploading under the new key) + re-linking other devices; in-place live key rotation is out of scope.
- **Background download & per-device eviction lifecycle**:
  - Sync triggers automatically on launch, foreground resume, after library/bookmark/session edits, on reader close (and periodically while reading when online), plus manual "Synchroniser maintenant".
  - Newly discovered remote books auto-download in the background unless listed in the device's local `evictedBookIDs`.
  - Both iOS and Windows support local eviction (**Libérer l'espace sur cet appareil**): removes the local encrypted book file (`.enc`) while retaining the catalog entry + local thumbnail and marking the book in `evictedBookIDs` with a cloud/download badge. Opening an evicted book online downloads it on demand and clears `evictedBookIDs`; opening it offline shows a clear French message explaining an internet connection is required. Deleting an already-evicted book offers only **Supprimer partout**.
- **Reading position resume & conflict resolution**:
  - Each progress mutation tracks `(position, status, updatedAt, deviceId, baseRevision)`.
  - **Non-conflicting remote update (forward or intentional backward jump)**: If the remote revision changed while this device recorded no un-synced local reading edits since the last synced revision, opening the book jumps directly to the remote position and shows a brief, non-blocking toast with **"Revenir"**. Clicking **"Revenir"** restores the prior local position and persists it as a new local revision so sync propagates it rather than jumping back on next open.
  - **True offline divergence**: If *both* devices recorded un-synced reading progress on the same book while offline, opening the book presents a choice banner comparing both entries `(deviceName, position/%, status, timestamp)` and applies the user's chosen position + status consistently across devices.
- **Deletion semantics & reading stats history**:
  - When sync is active and a local file is present, deleting a book offers:
    1. **Supprimer partout** — removes local file, records a book tombstone (propagated to other devices), decrements/cleans up unreferenced VPS blob, and **preserves historical `ReadingSession` records** so cumulative reading time and streaks remain accurate (deleted books no longer appear in active library or per-book stats, matching `ReadingStatisticsCalculator` handling of orphaned sessions).
    2. **Libérer l'espace sur cet appareil** — local eviction only (see above).

### D. Repository & GitHub Actions Integration
- **Monorepo on `main`**: All components live on `main` in separated top-level directories — existing iOS app (`Liseuse/`, `LiseuseTests/`, `LiseuseUITests/`, `project.yml`) unchanged at root, Windows client under `windows/`, VPS sync server under `sync-server/`, and shared versioned sync contract/schema under a dedicated shared folder (e.g. `sync-protocol/`). Development uses normal short-lived feature branches/PRs merged into `main`.
- **Path-filtered CI**:
  - Update `.github/workflows/ios-altstore.yml` with path filters so Windows-only or server-only changes do not trigger macOS Xcode/AltStore builds, while preserving the existing `altstore` branch feed and IPA release flow untouched when iOS or shared sync contract files change.
  - Add dedicated GitHub Actions workflows for `windows/` (tests + Windows installer `.exe`/`.msi` build artifact/release) and `sync-server/` (tests + container image/package check).

## 3. Out of Scope / Non-Goals

- Multi-user accounts, shared libraries, or server-side web reader.
- Persistent user highlights, freehand annotations, or notes.
- macOS, Linux, or Android clients; iCloud/CloudKit or third-party cloud sync.
- DRM book decryption or bypass; self-signed TLS bypass; in-place live E2EE key rotation.
- Mobile-only hardware features on Windows: orientation lock, touch left-edge brightness swipe, and Apple's native `UIReferenceLibraryViewController` offline dictionary.

## 4. Material Constraints & Invariants

1. **Zero data loss on existing iOS vaults**: Enabling sync migrates pre-existing local books, shelves, bookmarks, and sessions without breaking `LiseuseVault`; disabling sync leaves all downloaded local books intact.
2. **Offline-first resilience**: Reading, importing, bookmarking, and session tracking work 100% offline on both platforms; server outages never block local reading or corrupt vaults.
3. **End-to-end cryptographic integrity**: AEAD (AES-256-GCM) with unique nonces and strict separation between server auth credentials and content encryption keys; tampered or wrong-key ciphertext is rejected cleanly.
4. **HTTPS-only sync transport**: Dedicated sync URL validator requires `https://` with standard CA-signed TLS certificates (does not apply `WebSources`'s public-IP restriction so split-DNS / user-hosted HTTPS domains work cleanly, while rejecting plaintext `http://`).
5. **Versioned cross-platform contract**: iOS, Windows, and the VPS server share one explicitly versioned sync protocol and encrypted payload schema.
6. **Non-regression of iOS AltStore workflow**: Existing iOS unit tests, XcodeGen project generation, and AltStore IPA publishing continue to pass cleanly.

## 5. Concrete Acceptance Scenarios

1. **First-time setup & migration (iOS → VPS → Windows)**:
   - Existing iOS vault (PDF + EPUB, shelves, `paused` & `reading` books, bookmarks, reading sessions) enables Sync on HTTPS VPS, saves Sync Secret Key, and syncs.
   - Windows app links via VPS URL + Sync Secret Key (or QR payload), auto-downloads all books, matches covers/shelves/statuses/bookmarks/stats, and raw VPS storage contains only unreadable ciphertext.
2. **Non-conflicting cross-device resume & "Revenir"**:
   - Reading on iPhone to Chapter 4 (50%) and closing updates remote; opening on Windows jumps directly to Chapter 4 (~50%) with a brief toast. Clicking "Revenir" restores the previous position and persists it back to sync. Intentional backward jump (e.g. page 120 → page 10 on iPhone) also propagates cleanly.
3. **Offline concurrent divergence**:
   - Both devices go offline from PDF page 20; iPhone reads to page 45 (`reading`) and Windows finishes the book (`finished`). Reconnecting & opening displays both entries with device name, status, and timestamp; choosing one converges both devices.
4. **Eviction vs Delete everywhere**:
   - **Libérer l'espace sur cet appareil** removes the local file, keeps cover + cloud badge, does not re-download automatically on next sync, warns cleanly if opened offline, and re-downloads on demand when online.
   - **Supprimer partout** removes the book from both devices and deletes its unreferenced VPS blob while preserving total reading duration and streaks.
5. **Wrong key & offline resilience**:
   - Linking with an incorrect Sync Secret Key fails cleanly via the sentinel check without modifying local data.
   - With VPS offline, importing/reading/bookmarking works normally locally and syncs automatically once VPS returns.
6. **Per-device comfort isolation**:
   - Dark mode + 2-column EPUB + 22 pt font + Eye Protection on Windows remains completely independent from Papier + 1-column + 16 pt font on iPhone across syncs.
7. **GitHub Actions isolation**:
   - A commit touching only `windows/` runs Windows CI and skips macOS AltStore IPA build; a commit touching `Liseuse/` runs iOS tests & AltStore build.

## 6. Delegated Implementation Choices (for `/plan`)

- Windows desktop framework, local encrypted storage implementation, and `.exe`/`.msi` packaging pipeline.
- VPS sync server runtime, database/blob storage engine, and chunked/resumable upload protocol for large PDFs.
- Exact KDF parameters and subkey derivation compatible with iOS native crypto (zero third-party Swift deps).
- Detailed task breakdown and phased milestone ordering across `sync-protocol/`, `sync-server/`, `Liseuse/`, and `windows/`.
