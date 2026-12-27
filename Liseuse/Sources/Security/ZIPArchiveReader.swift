import Compression
import Foundation
import zlib

struct ZIPArchiveReader: Sendable {
    static let defaultMaxEntries = 4_096
    static let defaultMaxEntryBytes = 25 * 1024 * 1024

    struct Entry: Equatable, Sendable {
        let path: String
        let compressionMethod: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static let eocdSignature: UInt32 = 0x06054b50
    private static let centralDirectorySignature: UInt32 = 0x02014b50
    private static let localFileHeaderSignature: UInt32 = 0x04034b50
    private static let eocdMinimumSize = 22
    private static let maxEOCDScanBytes = 65_557
    private static let centralDirectoryHeaderSize = 46
    private static let localFileHeaderSize = 30
    private static let zip64Sentinel16: UInt16 = 0xFFFF
    private static let zip64Sentinel32: UInt32 = 0xFFFFFFFF

    private let data: Data
    private let maxEntryBytes: Int
    private let entriesByPath: [String: Entry]

    init(
        data: Data,
        maxEntries: Int = defaultMaxEntries,
        maxEntryBytes: Int = defaultMaxEntryBytes
    ) throws {
        guard maxEntries > 0, maxEntryBytes > 0, data.count >= Self.eocdMinimumSize else {
            throw VaultError.invalidEPUBArchive
        }

        let normalizedData = data.startIndex == 0 ? data : Data(data)
        self.data = normalizedData
        self.maxEntryBytes = maxEntryBytes

        let eocdOffset = try Self.locateEOCD(in: normalizedData)

        let diskNumber = try Self.readUInt16LE(from: normalizedData, at: eocdOffset + 4)
        let centralDirDiskNumber = try Self.readUInt16LE(from: normalizedData, at: eocdOffset + 6)
        let entriesOnDisk = try Self.readUInt16LE(from: normalizedData, at: eocdOffset + 8)
        let totalEntries = try Self.readUInt16LE(from: normalizedData, at: eocdOffset + 10)
        let centralDirSize32 = try Self.readUInt32LE(from: normalizedData, at: eocdOffset + 12)
        let centralDirOffset32 = try Self.readUInt32LE(from: normalizedData, at: eocdOffset + 16)

        guard diskNumber != Self.zip64Sentinel16,
              centralDirDiskNumber != Self.zip64Sentinel16,
              entriesOnDisk != Self.zip64Sentinel16,
              totalEntries != Self.zip64Sentinel16,
              centralDirSize32 != Self.zip64Sentinel32,
              centralDirOffset32 != Self.zip64Sentinel32 else {
            throw VaultError.invalidEPUBArchive
        }

        guard diskNumber == 0,
              centralDirDiskNumber == 0,
              entriesOnDisk == totalEntries else {
            throw VaultError.invalidEPUBArchive
        }

        let entryCount = Int(totalEntries)
        guard entryCount <= maxEntries else {
            throw VaultError.invalidEPUBArchive
        }

        let centralDirOffset = Int(centralDirOffset32)
        let centralDirSize = Int(centralDirSize32)
        let centralDirEnd = try Self.safeAdd(centralDirOffset, centralDirSize)
        guard centralDirOffset >= 0, centralDirEnd <= eocdOffset else {
            throw VaultError.invalidEPUBArchive
        }

        var parsedEntries: [String: Entry] = [:]
        parsedEntries.reserveCapacity(entryCount)

        var cursor = centralDirOffset
        for _ in 0..<entryCount {
            let headerEnd = try Self.safeAdd(cursor, Self.centralDirectoryHeaderSize)
            guard headerEnd <= centralDirEnd else {
                throw VaultError.invalidEPUBArchive
            }

            let signature = try Self.readUInt32LE(from: normalizedData, at: cursor)
            guard signature == Self.centralDirectorySignature else {
                throw VaultError.invalidEPUBArchive
            }

            let generalPurposeFlags = try Self.readUInt16LE(from: normalizedData, at: cursor + 8)
            if (generalPurposeFlags & 0x0001) != 0 {
                throw VaultError.invalidEPUBArchive
            }

            let compressionMethod = try Self.readUInt16LE(from: normalizedData, at: cursor + 10)
            let crc32 = try Self.readUInt32LE(from: normalizedData, at: cursor + 16)
            let compressedSize32 = try Self.readUInt32LE(from: normalizedData, at: cursor + 20)
            let uncompressedSize32 = try Self.readUInt32LE(from: normalizedData, at: cursor + 24)
            let fileNameLength = Int(try Self.readUInt16LE(from: normalizedData, at: cursor + 28))
            let extraFieldLength = Int(try Self.readUInt16LE(from: normalizedData, at: cursor + 30))
            let fileCommentLength = Int(try Self.readUInt16LE(from: normalizedData, at: cursor + 32))
            let diskNumberStart = try Self.readUInt16LE(from: normalizedData, at: cursor + 34)
            let localHeaderOffset32 = try Self.readUInt32LE(from: normalizedData, at: cursor + 42)

            guard compressedSize32 != Self.zip64Sentinel32,
                  uncompressedSize32 != Self.zip64Sentinel32,
                  localHeaderOffset32 != Self.zip64Sentinel32,
                  diskNumberStart != Self.zip64Sentinel16,
                  diskNumberStart == 0 else {
                throw VaultError.invalidEPUBArchive
            }

            let nameEnd = try Self.safeAdd(headerEnd, fileNameLength)
            let extraEnd = try Self.safeAdd(nameEnd, extraFieldLength)
            let nextCursor = try Self.safeAdd(extraEnd, fileCommentLength)
            guard nextCursor <= centralDirEnd else {
                throw VaultError.invalidEPUBArchive
            }

            guard fileNameLength > 0 else {
                throw VaultError.invalidEPUBArchive
            }

            guard let rawPath = String(data: normalizedData[headerEnd..<nameEnd], encoding: .utf8) else {
                throw VaultError.invalidEPUBArchive
            }

            try Self.validateRawArchiveEntryPath(rawPath)

            let localHeaderOffset = Int(localHeaderOffset32)
            let compressedSize = Int(compressedSize32)
            let uncompressedSize = Int(uncompressedSize32)
            guard localHeaderOffset >= 0,
                  localHeaderOffset < centralDirOffset,
                  compressedSize >= 0,
                  uncompressedSize >= 0 else {
                throw VaultError.invalidEPUBArchive
            }

            if !rawPath.hasSuffix("/") {
                guard let normalizedPath = Self.normalizeRelativePath(rawPath) else {
                    throw VaultError.invalidEPUBArchive
                }
                guard parsedEntries[normalizedPath] == nil else {
                    throw VaultError.invalidEPUBArchive
                }
                parsedEntries[normalizedPath] = Entry(
                    path: normalizedPath,
                    compressionMethod: compressionMethod,
                    crc32: crc32,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localHeaderOffset
                )
            }

            cursor = nextCursor
        }

        guard cursor == centralDirEnd else {
            throw VaultError.invalidEPUBArchive
        }

        self.entriesByPath = parsedEntries
    }

    func containsEntry(named path: String) -> Bool {
        guard let normalized = Self.normalizeRelativePath(path) else {
            return false
        }
        return entriesByPath[normalized] != nil
    }

    func extractEntry(named path: String, maxBytes: Int? = nil) throws -> Data {
        guard let normalized = Self.normalizeRelativePath(path),
              let entry = entriesByPath[normalized] else {
            throw VaultError.invalidEPUBArchive
        }

        let effectiveMaxBytes: Int
        if let maxBytes {
            guard maxBytes >= 0 else {
                throw VaultError.invalidEPUBArchive
            }
            effectiveMaxBytes = min(maxEntryBytes, maxBytes)
        } else {
            effectiveMaxBytes = maxEntryBytes
        }

        guard entry.uncompressedSize <= effectiveMaxBytes else {
            throw VaultError.invalidEPUBArchive
        }

        let localHeaderEnd = try Self.safeAdd(entry.localHeaderOffset, Self.localFileHeaderSize)
        guard localHeaderEnd <= data.count else {
            throw VaultError.invalidEPUBArchive
        }

        let localSignature = try Self.readUInt32LE(from: data, at: entry.localHeaderOffset)
        guard localSignature == Self.localFileHeaderSignature else {
            throw VaultError.invalidEPUBArchive
        }

        let localNameLength = Int(try Self.readUInt16LE(from: data, at: entry.localHeaderOffset + 26))
        let localExtraLength = Int(try Self.readUInt16LE(from: data, at: entry.localHeaderOffset + 28))
        let payloadStart = try Self.safeAdd(
            try Self.safeAdd(localHeaderEnd, localNameLength),
            localExtraLength
        )
        let payloadEnd = try Self.safeAdd(payloadStart, entry.compressedSize)
        guard payloadEnd <= data.count else {
            throw VaultError.invalidEPUBArchive
        }

        let payload = data[payloadStart..<payloadEnd]
        let decoded: Data

        switch entry.compressionMethod {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else {
                throw VaultError.invalidEPUBArchive
            }
            decoded = Data(payload)

        case 8:
            if entry.uncompressedSize == 0 {
                decoded = Data()
            } else {
                guard entry.compressedSize > 0 else {
                    throw VaultError.invalidEPUBArchive
                }
                let destinationCapacity = try Self.safeAdd(entry.uncompressedSize, 1)
                var output = Data(count: destinationCapacity)
                let decodedCount: Int = output.withUnsafeMutableBytes { dstRawBuffer in
                    guard let dstBase = dstRawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                        return 0
                    }
                    return payload.withUnsafeBytes { srcRawBuffer in
                        guard let srcBase = srcRawBuffer.bindMemory(to: UInt8.self).baseAddress else {
                            return 0
                        }
                        return compression_decode_buffer(
                            dstBase,
                            destinationCapacity,
                            srcBase,
                            payload.count,
                            nil,
                            COMPRESSION_ZLIB
                        )
                    }
                }
                guard decodedCount == entry.uncompressedSize else {
                    throw VaultError.invalidEPUBArchive
                }
                output.count = decodedCount
                decoded = output
            }

        default:
            throw VaultError.invalidEPUBArchive
        }

        let computedCRC = Self.crc32(of: decoded)
        guard computedCRC == entry.crc32 else {
            throw VaultError.invalidEPUBArchive
        }

        return decoded
    }

    internal static func crc32(of data: Data) -> UInt32 {
        guard !data.isEmpty else {
            return 0
        }
        return data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: Bytef.self).baseAddress else {
                return 0
            }
            var crc: uLong = zlib.crc32(0, nil, 0)
            var offset = 0
            let totalCount = rawBuffer.count
            let maxChunkSize = Int(uInt.max)

            while offset < totalCount {
                let chunkLength = min(totalCount - offset, maxChunkSize)
                crc = zlib.crc32(crc, base.advanced(by: offset), uInt(chunkLength))
                offset += chunkLength
            }
            return UInt32(truncatingIfNeeded: crc)
        }
    }

    internal static func normalizeRelativePath(_ path: String) -> String? {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.contains("\\"),
              !path.contains("\0") else {
            return nil
        }

        var stack: [Substring] = []
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." {
                continue
            }
            if component == ".." {
                guard !stack.isEmpty else {
                    return nil
                }
                stack.removeLast()
            } else {
                stack.append(component)
            }
        }

        guard !stack.isEmpty else {
            return nil
        }
        return stack.joined(separator: "/")
    }

    // MARK: - Private Helpers

    private static func validateRawArchiveEntryPath(_ rawPath: String) throws {
        guard !rawPath.isEmpty,
              !rawPath.hasPrefix("/"),
              !rawPath.contains("\\"),
              !rawPath.contains("\0") else {
            throw VaultError.invalidEPUBArchive
        }

        for component in rawPath.split(separator: "/", omittingEmptySubsequences: false) {
            if component == ".." {
                throw VaultError.invalidEPUBArchive
            }
        }
    }

    private static func locateEOCD(in data: Data) throws -> Int {
        let scanWindow = min(data.count, maxEOCDScanBytes)
        let minOffset = data.count - scanWindow
        let maxOffset = data.count - eocdMinimumSize

        var offset = maxOffset
        while offset >= minOffset {
            let signature = try readUInt32LE(from: data, at: offset)
            if signature == eocdSignature {
                let commentLength = Int(try readUInt16LE(from: data, at: offset + 20))
                let expectedEnd = try safeAdd(try safeAdd(offset, eocdMinimumSize), commentLength)
                if expectedEnd == data.count {
                    return offset
                }
            }
            if offset == minOffset {
                break
            }
            offset -= 1
        }

        throw VaultError.invalidEPUBArchive
    }

    private static func readUInt16LE(from data: Data, at offset: Int) throws -> UInt16 {
        guard offset >= 0, data.count >= 2, offset <= data.count - 2 else {
            throw VaultError.invalidEPUBArchive
        }
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1]) << 8
        return b0 | b1
    }

    private static func readUInt32LE(from data: Data, at offset: Int) throws -> UInt32 {
        guard offset >= 0, data.count >= 4, offset <= data.count - 4 else {
            throw VaultError.invalidEPUBArchive
        }
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func safeAdd(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else {
            throw VaultError.invalidEPUBArchive
        }
        return sum
    }
}
