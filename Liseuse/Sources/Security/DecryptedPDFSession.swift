import CoreGraphics
import Foundation
import PDFKit

/// Scoped read-only handle to an isolated `CGPDFDocument` coordinated with
/// `DecryptedPDFSession.close()`. Always releases the `CGPDFDocument` before
/// allowing any deferred ephemeral temp file unlink to proceed.
final class IsolatedCGPDFHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var _document: CGPDFDocument?
    private let onRelease: (() -> Void)?
    private var isReleased = false

    var document: CGPDFDocument? {
        lock.lock()
        defer { lock.unlock() }
        return isReleased ? nil : _document
    }

    init(document: CGPDFDocument, onRelease: (() -> Void)? = nil) {
        self._document = document
        self.onRelease = onRelease
    }

    func release() {
        let callback: (() -> Void)?
        lock.lock()
        if isReleased {
            lock.unlock()
            return
        }
        isReleased = true
        // Drop the CoreGraphics document handle before notifying the session so
        // any deferred ephemeral file removal happens strictly after file access ends.
        _document = nil
        callback = onRelease
        lock.unlock()

        callback?()
    }

    deinit {
        release()
    }
}

final class DecryptedPDFSession: @unchecked Sendable {
    enum StorageMode: Equatable, Sendable {
        case inMemory
        case ephemeralFile
    }

    let bookID: UUID
    let storageMode: StorageMode

    private let lock = NSLock()
    private var _document: PDFDocument?
    private var _inMemoryData: Data?
    private var _ephemeralFileURL: URL?
    private var _isClosed = false
    private var _activeEphemeralReaders: Int = 0
    private var _pendingEphemeralRemovalURL: URL?

    var document: PDFDocument? {
        lock.lock()
        defer { lock.unlock() }
        return _isClosed ? nil : _document
    }

    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isClosed
    }

    internal var activeEphemeralFileURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return _isClosed ? nil : _ephemeralFileURL
    }

    internal var activeEphemeralReaderCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _activeEphemeralReaders
    }

    init(
        bookID: UUID,
        document: PDFDocument,
        storageMode: StorageMode,
        ephemeralFileURL: URL? = nil,
        inMemoryData: Data? = nil
    ) {
        self.bookID = bookID
        self.storageMode = storageMode
        self._document = document
        self._ephemeralFileURL = ephemeralFileURL
        self._inMemoryData = (storageMode == .inMemory) ? inMemoryData : nil
    }

    /// Acquires a read-only isolated `CGPDFDocument` handle safe to use off `@MainActor`.
    /// For `.ephemeralFile` sessions, coordinates with `close()` so the backing temp file
    /// is never unlinked while an active isolated reader holds the handle.
    func acquireIsolatedCGPDFDocument() -> IsolatedCGPDFHandle? {
        switch storageMode {
        case .inMemory:
            let data: Data?
            lock.lock()
            if !_isClosed, let storedData = _inMemoryData, !storedData.isEmpty {
                data = storedData
            } else {
                data = nil
            }
            lock.unlock()

            guard let data,
                  let provider = CGDataProvider(data: data as CFData),
                  let cgDocument = CGPDFDocument(provider) else {
                return nil
            }
            return IsolatedCGPDFHandle(document: cgDocument)

        case .ephemeralFile:
            let fileURL: URL?
            lock.lock()
            if !_isClosed, let url = _ephemeralFileURL {
                _activeEphemeralReaders += 1
                fileURL = url
            } else {
                fileURL = nil
            }
            lock.unlock()

            guard let fileURL else {
                return nil
            }

            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let cgDocument = CGPDFDocument(fileURL as CFURL) else {
                releaseEphemeralReader()
                return nil
            }

            return IsolatedCGPDFHandle(document: cgDocument) { [weak self] in
                self?.releaseEphemeralReader()
            }
        }
    }

    /// Executes `body` with a scoped isolated read-only `CGPDFDocument`, releasing the handle
    /// deterministically on exit.
    func withIsolatedCGPDFDocument<T>(_ body: (CGPDFDocument) -> T) -> T? {
        guard let handle = acquireIsolatedCGPDFDocument() else {
            return nil
        }
        defer { handle.release() }
        guard let document = handle.document else {
            return nil
        }
        return body(document)
    }

    /// Returns an isolated read-only `CGPDFDocument` for both `.inMemory` and `.ephemeralFile`
    /// sessions while the session is open, or `nil` once closed.
    func makeIsolatedCGPDFDocument() -> CGPDFDocument? {
        switch storageMode {
        case .inMemory:
            let data: Data?
            lock.lock()
            if !_isClosed,
               let storedData = _inMemoryData,
               !storedData.isEmpty {
                data = storedData
            } else {
                data = nil
            }
            lock.unlock()

            guard let data,
                  let provider = CGDataProvider(data: data as CFData) else {
                return nil
            }
            return CGPDFDocument(provider)

        case .ephemeralFile:
            let fileURL: URL?
            lock.lock()
            if !_isClosed, let url = _ephemeralFileURL {
                fileURL = url
            } else {
                fileURL = nil
            }
            lock.unlock()

            guard let fileURL,
                  FileManager.default.fileExists(atPath: fileURL.path) else {
                return nil
            }
            return CGPDFDocument(fileURL as CFURL)
        }
    }

    func close() {
        let immediateFileToRemove: URL?

        lock.lock()
        if _isClosed {
            lock.unlock()
            return
        }
        _isClosed = true
        // Release PDFDocument and decrypted bytes before removing any backing ephemeral file so PDFKit drops its handle first.
        _document = nil
        _inMemoryData = nil
        let ephemeralURL = _ephemeralFileURL
        _ephemeralFileURL = nil

        if _activeEphemeralReaders > 0 {
            _pendingEphemeralRemovalURL = ephemeralURL
            immediateFileToRemove = nil
        } else {
            immediateFileToRemove = ephemeralURL
        }
        lock.unlock()

        if let immediateFileToRemove {
            Self.removeEphemeralFileIfExists(at: immediateFileToRemove)
        }
    }

    private func releaseEphemeralReader() {
        let deferredFileToRemove: URL?

        lock.lock()
        if _activeEphemeralReaders > 0 {
            _activeEphemeralReaders -= 1
        }
        if _isClosed && _activeEphemeralReaders == 0 {
            deferredFileToRemove = _pendingEphemeralRemovalURL
            _pendingEphemeralRemovalURL = nil
        } else {
            deferredFileToRemove = nil
        }
        lock.unlock()

        if let deferredFileToRemove {
            Self.removeEphemeralFileIfExists(at: deferredFileToRemove)
        }
    }

    private static func removeEphemeralFileIfExists(at fileURL: URL) {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return
        }

        do {
            try fileManager.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            VaultLogger.warning("Failed to remove ephemeral decrypted PDF file on session close")
        }
    }

    deinit {
        close()
    }
}
