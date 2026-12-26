import CryptoKit
import Foundation
import PDFKit
import UIKit

struct ValidatedPDF: Equatable, Sendable {
    let sha256: String
    let pageCount: Int
    let title: String?
    let author: String?
    let fileSizeBytes: Int64
}

enum PDFValidator {
    private static let pdfHeaderBytes: [UInt8] = [0x25, 0x50, 0x44, 0x46, 0x2D]

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func hasValidPDFHeader(_ data: Data) -> Bool {
        guard data.count >= pdfHeaderBytes.count else {
            return false
        }
        return data.prefix(pdfHeaderBytes.count).elementsEqual(pdfHeaderBytes)
    }

    static func validate(_ data: Data) throws -> ValidatedPDF {
        guard !data.isEmpty else {
            throw VaultError.emptyData
        }

        guard hasValidPDFHeader(data) else {
            throw VaultError.invalidPDFHeader
        }

        guard let document = PDFDocument(data: data) else {
            throw VaultError.corruptedPDF
        }

        if document.isLocked {
            throw VaultError.passwordProtectedPDF
        }

        guard document.pageCount > 0 else {
            throw VaultError.emptyPDFPages
        }

        let attributes = document.documentAttributes
        let title = metadataString(for: .titleAttribute, in: attributes)
        let author = metadataString(for: .authorAttribute, in: attributes)

        return ValidatedPDF(
            sha256: sha256Hex(of: data),
            pageCount: document.pageCount,
            title: title,
            author: author,
            fileSizeBytes: Int64(data.count)
        )
    }

    static func renderThumbnail(from data: Data, maxDimension: CGFloat = 360) -> Data? {
        guard maxDimension > 0,
              !data.isEmpty,
              hasValidPDFHeader(data),
              let document = PDFDocument(data: data),
              !document.isLocked,
              document.pageCount > 0,
              let firstPage = document.page(at: 0) else {
            return nil
        }

        let mediaBounds = firstPage.bounds(for: .mediaBox)
        let effectiveSize: CGSize
        if abs(firstPage.rotation) % 180 == 90 {
            effectiveSize = CGSize(width: mediaBounds.height, height: mediaBounds.width)
        } else {
            effectiveSize = mediaBounds.size
        }

        let targetSize = thumbnailSize(for: effectiveSize, maxDimension: maxDimension)
        let image = firstPage.thumbnail(of: targetSize, for: .mediaBox)
        return image.jpegData(compressionQuality: 0.82) ?? image.pngData()
    }

    private static func metadataString(
        for key: PDFDocumentAttribute,
        in attributes: [AnyHashable: Any]?
    ) -> String? {
        guard let attributes else {
            return nil
        }
        let rawValue = attributes[key] ?? attributes[key.rawValue]
        guard let text = rawValue as? String else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func thumbnailSize(for pageSize: CGSize, maxDimension: CGFloat) -> CGSize {
        let clampedMax = max(1, maxDimension)
        guard pageSize.width > 0, pageSize.height > 0 else {
            return CGSize(width: clampedMax, height: clampedMax)
        }

        let longestSide = max(pageSize.width, pageSize.height)
        let scale = clampedMax / longestSide
        let width = max(1, (pageSize.width * scale).rounded())
        let height = max(1, (pageSize.height * scale).rounded())
        return CGSize(width: width, height: height)
    }
}
