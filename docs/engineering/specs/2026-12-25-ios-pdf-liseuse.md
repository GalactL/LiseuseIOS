# Spec: Liseuse — iOS Kindle-Style PDF Reader (AltStore Classic)

- **Status**: Accepted (ready for issue tracking / planning; no product code implemented yet)
- **Date**: 2026-12-25
- **Repository**: `https://github.com/GalactL/LiseuseIOS`
- **Tracked Issues**: `#1`..`#7` (`https://github.com/GalactL/LiseuseIOS/issues/1` through `/issues/7`)
- **Target Platform**: iOS 18.0+ (iPhone primary, responsive iPad layout), sideloadable via **AltStore Classic** (single-target app without App Extensions to respect free Apple ID's 3-App-ID limit; unsigned `.ipa` built via GitHub Actions on macOS runner — no local Mac required).
- **UI Language**: French (`fr`) by default.

## 1. Outcome & Product Intent

Deliver **Liseuse**, a sober, minimalist, privacy-first iOS e-reader that transforms PDF documents into a comfortable Kindle-like book reading experience. Users can import local PDFs or fetch PDFs from allowlisted websites (plus direct HTTPS PDF links), organize their personal library, and read with both faithful paginated PDF rendering and a 1-tap text-reflow **Mode Kindle fluide**, while keeping all books and reading data 100% local and encrypted at rest on the device.

## 2. In Scope (v1)

### 2.1 Library & Organization
- **Sober minimalist library** displaying imported books with cover thumbnails (rendered from page 1 and cached inside the encrypted store), title, author (from PDF metadata with filename fallback), reading status, and progress percentage.
- **Resume shortcut**: Prominent sober "Reprendre la lecture" card for the most recently opened book.
- **Status filter**: `Tous`, `En cours`, `À lire`, `Terminé` (auto-transitions `À lire` -> `En cours` once opened past page 1, and -> `Terminé` upon reaching the last page; manual override always available).
- **Collections / Shelves**: Create, rename, delete custom shelves; assign a book to zero or more shelves; toggle `Favoris`.
- **Book management**: Edit local title/author metadata, mark read/unread, permanently delete book (removes encrypted PDF blob, encrypted thumbnail, bookmarks, and book sessions after confirmation).

### 2.2 PDF Acquisition (Local + Web)
- **Local import (AltStore-friendly single target)**:
  - In-app Files picker (`UTType.pdf`).
  - iOS "Ouvrir dans Liseuse" / document-type association via `CFBundleDocumentTypes` (`com.adobe.pdf`) directly on the main app target (avoids a separate Share Extension target so AltStore Classic free Apple IDs do not waste an App ID slot).
  - Duplicate detection via SHA-256 hash (alerts user if identical PDF already exists, offering "Ouvrir l'existant" or "Importer quand même").
  - **Password-protected PDFs (v1)**: Reject `PDFDocument.isLocked == true` cleanly during import validation with a clear French message explaining that password-protected PDFs are not supported in v1.
- **Direct PDF URL import**:
  - Paste any `https://` URL (`http://` rejected with clear French error).
  - Download with timeout and 250 MB safety cap; verify valid `%PDF-` magic bytes, unlocked `PDFDocument`, and parseable page count (> 0) before encrypting and persisting.
- **Allowlisted Web Sources (extensible `WebSourceConnector` architecture)**:
  - **Built-in public-domain test source (v1)**: Native `InternetArchiveConnector` conforming to `WebSourceConnector`, querying Internet Archive's public JSON search & metadata endpoints (`archive.org` / `*.archive.org`, supporting French-language filtering) to provide native French search and 1-tap public-domain PDF download (toggleable/removable in Settings). Used for end-to-end validation with well-known public-domain PDF books (e.g., *Les Misérables*, *Vingt mille lieues sous les mers*, or *Alice's Adventures in Wonderland*).
  - **Recommended French public-domain catalog suggestions (1-tap add in Settings)**:
    - Bibliothèque électronique du Québec (`beq.ebooksgratuits.com`) — curated French PDFs (including small-screen reader layouts with clean selectable text).
    - Ebooks libres et gratuits (`www.ebooksgratuits.com`) — French public-domain classics in clean text PDF.
    - Gallica / BnF (`gallica.bnf.fr`) — Bibliothèque nationale de France public-domain PDFs (also ideal for testing margin crop & scanned editions).
    - Wikisource FR (`fr.wikisource.org` + `ws-export.wmcloud.org`) — collaborative French public-domain library with on-the-fly PDF export.
    - Nos Livres (`noslivres.net`) — federated French public-domain catalog.
  - **User-managed allowlist in Settings**: Add/edit/remove authorized HTTPS websites (`label`, `baseURL`, `allowedHosts`).
  - **Domain-locked in-app source viewer & exact allowlist rules**:
    - Exact + subdomain matching on `allowedHosts` (e.g., `example.org` permits `example.org` and `*.example.org`).
    - Ephemeral `WKWebView` (`WKWebsiteDataStore.nonPersistent()`) blocks top-level and subframe navigations outside `allowedHosts` and rejects any non-HTTPS redirect.
    - Cross-host PDF download redirects outside `allowedHosts` are blocked with a clear French error naming the blocked host so the user can add it to `allowedHosts` if trusted.
    - Detects `.pdf` links / `application/pdf` responses and presents a 1-tap "Importer dans la liseuse" action that downloads, validates, encrypts, and adds the PDF to the library.
  - **Future custom connectors**: Clean `WebSourceConnector` protocol so dedicated site-specific adapters (to be specified later by the user) plug in without touching the reader or library core.

### 2.3 Kindle-Like Dual-Mode Reading Experience
- **Auto-hiding sober HUD & gestures**:
  - Tap left 25% = previous page; tap right 25% = next page; tap center 50% = toggle minimal top/bottom HUD (title, progress scrubber, `Page X / N`, `%`, pages restantes, bookmark toggle, TOC/search, display settings, mode toggle).
  - Horizontal swipe or book-style page-curl transition (configurable in reader settings).
  - Vertical drag along left edge smoothly adjusts screen brightness with a subtle transient indicator.
- **Mode 1 — Faithful Page Mode (default)**:
  - Native `PDFKit` single-page book feel (optional 2-page spread on landscape iPad).
  - Pinch-to-zoom and double-tap zoom (pan while zoomed; page-turn gestures resume cleanly when zoomed back to fit).
  - **Auto-crop white margins**: Toggleable whitespace detection cropping outer PDF margins so text fills the iPhone screen comfortably.
  - **Reading themes**: `Papier` (warm light `#FAF8F4`), `Sépia` (warm amber `#F4ECD8`), `Nuit` (dark `#141413` with eye-friendly softened color-inverted PDF rendering).
- **Mode 2 — Kindle Reflow Mode (`Mode Kindle fluide`)**:
  - 1-tap toggle extracting text per PDF page and rendering reflowed, paginated book screens tailored to the viewport (preserving tap-left/right/center navigation).
  - Adjustable typography: font size, sober font family (Serif / Sans-serif / Dyslexie), line spacing, and `Papier` / `Sépia` / `Nuit` theme.
  - Synchronizes source PDF page index when switching between Faithful and Reflow modes.
  - **Scanned / image-only PDF handling**: When a PDF (or current page) has no extractable text layer, display a clear French banner explaining the page is an image scan with a 1-tap button back to Faithful Page Mode.

### 2.4 Quality-of-Life Features
- **Auto-resume**: Reopening any book restores exact last page, reading mode, and margin-crop state.
- **Bookmarks**: 1-tap bookmark toggle on current page; per-book bookmarks list with page preview and jump-to-page.
- **Table of Contents (`Sommaire`)**: Hierarchical PDF outline navigation when embedded; clean French empty state when absent.
- **Full-Text Search**: In-book keyword search across all pages with snippet preview, page number, and tap-to-jump (temporarily highlights matched term).
- **Reading Statistics (100% local)**: Active local reading timer (pauses on app background or >2 min inactivity), daily reading duration, consecutive-day reading streak, and per-book time spent.

### 2.5 Security, Privacy & Encryption
- **100% Local & Private**: Zero analytics, zero telemetry, zero ads, zero cloud accounts, zero third-party SDKs. Network calls happen strictly on explicit user action (web source search/browsing or pasted HTTPS PDF download).
- **Encryption at Rest (iOS 18.0+ compatible, zero third-party deps)**:
  - 256-bit master key generated via `CryptoKit` and stored exclusively in iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, non-syncable).
  - Imported PDFs, rendered page-1 cover thumbnails, and the local library catalog/metadata store (books, shelves, bookmarks, stats) are encrypted on disk with `CryptoKit` AES-GCM using atomic writes (deliberately retained over `SwiftData`, which lacks app-level AES-GCM encryption).
  - App vault directories enforce `URLFileProtection.complete` and `isExcludedFromBackup = true` so private data never leaks to iCloud/iTunes backups.
  - Decryption lifecycle: PDFs <= 50 MB load directly into memory (`PDFDocument(data:)`); larger PDFs use a strictly protected ephemeral scratch file (`FileProtection.complete`) deleted immediately on book close and purged on app launch/termination. No plaintext PDF persists on disk.
  - Key-mismatch resilience (e.g., fresh AltStore reinstall): surface a clean recovery prompt rather than crashing if an unreadable vault file is encountered.

### 2.6 Build & Distribution for AltStore Classic
- Native Swift / SwiftUI iOS 18.0+ app defined declaratively via **XcodeGen (`project.yml`)** (no manual Xcode `.xcodeproj` drift, editable from Windows).
- GitHub Actions macOS workflow that generates the Xcode project, runs `xcodebuild test` (iOS Simulator unit tests), builds an **unsigned `.ipa`** (`CODE_SIGNING_ALLOWED=NO`), and uploads it as a downloadable artifact ready for AltStore Classic.
- Concise French installation guide (`docs/INSTALL-ALTSTORE.md`) explaining how to install and refresh the `.ipa` via AltStore Classic from Windows or iPhone.

## 3. Out of Scope (v1 Non-Goals)
- Text highlights and free-form annotations / notes.
- Mandatory Face ID / Touch ID / passcode lock on app launch.
- Non-PDF formats (EPUB, CBZ, CBR, MOBI, AZW3).
- Cloud sync, user accounts, or multi-device synchronization.
- Custom connectors for user-private websites (deferred until the user supplies their target sites after v1).
- Password-protected / locked PDF files (`PDFDocument.isLocked == true`, cleanly rejected with a clear French message in v1).
- OCR on scanned image-only PDFs.

## 4. Assumptions & Engineering Defaults (Reversible)
- **ASSUMED (`ios-min-version`)**: iOS 18.0+ (retains `CryptoKit` AES-GCM + Keychain atomic local catalog over `SwiftData`, which lacks app-level AES-GCM encryption, while unlocking modern SwiftUI APIs such as `@Observable`, `.tabViewStyle(.sidebarAdaptable)`, `.scrollTargetBehavior(.paging)`, and `.navigationTransition(.zoom)`).
- **ASSUMED (`single-target-altstore`)**: Single app target without Share Extension to conserve AltStore Classic's 3-App-ID limit.
- **ASSUMED (`max-download-size`)**: 250 MB safety cap on web PDF downloads.
- **ASSUMED (`inactivity-timeout`)**: Reading timer pauses after 2 minutes of inactivity or app backgrounding.
- **ASSUMED (`decrypt-threshold`)**: In-memory decryption up to 50 MB; ephemeral `FileProtection.complete` scratch file above 50 MB, immediately purged on close/launch.
- **ASSUMED (`sober-palette`)**: Warm editorial palette (`#FAF8F4` paper, `#F4ECD8` sepia, `#141413` night, `#1C1B18` ink, muted stone accents).

## 5. Acceptance Scenarios

1. **AltStore Build Pipeline**: GitHub Actions macOS workflow compiles the SwiftUI app via XcodeGen, passes unit tests, and outputs an unsigned `.ipa` installable via AltStore Classic without a Mac.
2. **Encrypted Local Vault**: Imported PDF, cover thumbnail, and library metadata are AES-GCM encrypted on disk (no plaintext `%PDF-` file remains after closing the book; backups excluded).
3. **Local Import & Library**: User imports a local PDF (via Files or "Ouvrir dans Liseuse"), sees page-1 cover and status `À lire`, organizes it into a custom shelf and favorites, and duplicate re-import warns cleanly.
4. **Kindle Faithful Reader**: Tap left/right turns pages, center tap toggles sober HUD, pinch/double-tap zooms, auto-crop removes white margins, `Papier`/`Sépia`/`Nuit` themes work comfortably, left-edge vertical drag adjusts brightness, and reopening resumes the exact page.
5. **Kindle Reflow Mode**: 1-tap switch reflows text PDF cleanly with adjustable font size/family/spacing and keeps approximate page sync; scanned image-only PDF displays a clear French notice with 1-tap return to Faithful mode.
6. **Quality of Life**: Bookmarks, hierarchical PDF Table of Contents, in-book full-text search with jump & temporary highlight, and local reading duration/streak persist across relaunches.
7. **Secure Web Sources & Public-Domain Test**: Direct HTTPS PDF link validates `%PDF-` and rejects `http://` or non-PDF files; built-in Internet Archive source searches and downloads a known public-domain PDF book end-to-end; user-added allowlisted site opens in a domain-locked ephemeral viewer that blocks external redirects and imports tapped PDFs in 1 tap.
