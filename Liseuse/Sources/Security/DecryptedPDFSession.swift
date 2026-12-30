import CoreGraphics
import Darwin
import Foundation
import PDFKit

/// Scoped read-only handle to an isolated `CGPDFDocument` coordinated with
/// `DecryptedPDFSession.close()`. Tracks active borrows so a concurrent `release()`
/// never drops the `CGPDFDocument` or triggers deferred ephemeral cleanup while a
/// borrow is executing.
final class IsolatedCGPDFHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var _document: CGPDFDocument?
    private var _onRelease: (@Sendable () -> Void)?
    private var isReleased = false
    private var activeBorrows = 0

    init(document: CGPDFDocument, onRelease: (@Sendable () -> Void)? = nil) {
        self._document = document
        self._onRelease = onRelease
    }

    /// Executes `body` while holding a scoped borrow on the underlying `CGPDFDocument`.
    /// Returns `nil` once `release()` has been called.
    func withDocument<T>(_ body: (CGPDFDocument) throws -> T) rethrows -> T? {
        let borrowedDocument: CGPDFDocument?
        lock.lock()
        if !isReleased, let doc = _document {
            activeBorrows += 1
            borrowedDocument = doc
        } else {
            borrowedDocument = nil
        }
        lock.unlock()

        guard let borrowedDocument else {
            return nil
        }

        defer {
            var releaseCallback: (@Sendable () -> Void)? = nil
            lock.lock()
            activeBorrows -= 1
            if isReleased && activeBorrows == 0 {
                _document = nil
                releaseCallback = _onRelease
                _onRelease = nil
            }
            lock.unlock()
            releaseCallback?()
        }

        return try body(borrowedDocument)
    }

    func release() {
        var releaseCallback: (@Sendable () -> Void)? = nil
        lock.lock()
        if isReleased {
            lock.unlock()
            return
        }
        isReleased = true
        if activeBorrows == 0 {
            // Drop the CoreGraphics document handle before notifying the session so
            // any deferred ephemeral file removal happens strictly after file access ends.
            _document = nil
            releaseCallback = _onRelease
            _onRelease = nil
        }
        lock.unlock()

        releaseCallback?()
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

    private struct FileDescriptorContext {
        let fd: Int32
        let fileSize: off_t
    }

    internal var activeEphemeralFileURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return _ephemeralFileURL ?? (_activeEphemeralReaders > 0 ? _pendingEphemeralRemovalURL : nil)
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

            guard let cgDocument = Self.makePreadCGPDFDocument(for: fileURL) else {
                releaseEphemeralReader()
                return nil
            }

            return IsolatedCGPDFHandle(document: cgDocument) {
                self.releaseEphemeralReader()
            }
        }
    }

    /// Executes `body` with a scoped isolated read-only `CGPDFDocument`, releasing the handle
    /// deterministically on exit.
    func withIsolatedCGPDFDocument<T>(_ body: (CGPDFDocument) throws -> T) rethrows -> T? {
        guard let handle = acquireIsolatedCGPDFDocument() else {
            return nil
        }
        defer { handle.release() }
        return try handle.withDocument(body)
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
                _activeEphemeralReaders += 1
                fileURL = url
            } else {
                fileURL = nil
            }
            lock.unlock()

            guard let fileURL else {
                return nil
            }
            defer {
                releaseEphemeralReader()
            }
            return Self.makePreadCGPDFDocument(for: fileURL)
        }
    }

    /// Opens `fileURL` via a POSIX read-only file descriptor and backs `CGPDFDocument`
    /// with a `pread(2)` `CGDataProvider`. This stays immune to directory entry unlinks
    /// and avoids `mmap` `SIGBUS` crashes under `.complete` iOS file protection.
    private static func makePreadCGPDFDocument(for fileURL: URL) -> CGPDFDocument? {
        let fd: Int32 = fileURL.withUnsafeFileSystemRepresentation { pathPointer in
            guard let pathPointer else {
                return -1
            }
            return Darwin.open(pathPointer, O_RDONLY | O_CLOEXEC)
        }
        guard fd >= 0 else {
            return nil
        }

        var fileStat = stat()
        guard Darwin.fstat(fd, &fileStat) == 0,
              (UInt32(fileStat.st_mode) & UInt32(S_IFMT)) == UInt32(S_IFREG),
              fileStat.st_size > 0 else {
            _ = Darwin.close(fd)
            return nil
        }
        let fileSize = fileStat.st_size

        let contextPointer = UnsafeMutablePointer<FileDescriptorContext>.allocate(capacity: 1)
        contextPointer.initialize(to: FileDescriptorContext(fd: fd, fileSize: fileSize))

        var callbacks = CGDataProviderDirectCallbacks(
            version: 0,
            getBytePointer: nil,
            releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info, count > 0, position >= 0 else {
                    return 0
                }
                let context = info.assumingMemoryBound(to: FileDescriptorContext.self).pointee
                guard position < context.fileSize else {
                    return 0
                }
                let remaining = context.fileSize - position
                let bytesToRead = Int(min(Int64(count), Int64(remaining)))
                guard bytesToRead > 0 else {
                    return 0
                }

                var totalRead = 0
                while totalRead < bytesToRead {
                    let readResult = Darwin.pread(
                        context.fd,
                        buffer.advanced(by: totalRead),
                        bytesToRead - totalRead,
                        position + off_t(totalRead)
                    )
                    if readResult > 0 {
                        totalRead += readResult
                    } else if readResult == 0 {
                        break
                    } else if errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
                return totalRead
            },
            releaseInfo: { info in
                guard let info else {
                    return
                }
                let pointer = info.assumingMemoryBound(to: FileDescriptorContext.self)
                let descriptor = pointer.pointee.fd
                pointer.deinitialize(count: 1)
                pointer.deallocate()
                _ = Darwin.close(descriptor)
            }
        )

        let provider = withUnsafePointer(to: &callbacks) { callbacksPointer in
            CGDataProvider(
                directInfo: UnsafeMutableRawPointer(contextPointer),
                size: fileSize,
                callbacks: callbacksPointer
            )
        }

        guard let provider else {
            contextPointer.deinitialize(count: 1)
            contextPointer.deallocate()
            _ = Darwin.close(fd)
            return nil
        }

        return CGPDFDocument(provider)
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
