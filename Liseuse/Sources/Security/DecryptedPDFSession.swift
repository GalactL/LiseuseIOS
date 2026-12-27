import CoreGraphics
import Foundation
import PDFKit

final class DecryptedPDFSession {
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

    func makeIsolatedCGPDFDocument() -> CGPDFDocument? {
        let data: Data?
        lock.lock()
        if !_isClosed,
           storageMode == .inMemory,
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
    }

    func close() {
        let fileToRemove: URL?

        lock.lock()
        if _isClosed {
            lock.unlock()
            return
        }
        _isClosed = true
        // Release PDFDocument and decrypted bytes before removing any backing ephemeral file so PDFKit drops its handle first.
        _document = nil
        _inMemoryData = nil
        fileToRemove = _ephemeralFileURL
        _ephemeralFileURL = nil
        lock.unlock()

        guard let fileToRemove else {
            return
        }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileToRemove.path) else {
            return
        }

        do {
            try fileManager.removeItem(at: fileToRemove)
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
