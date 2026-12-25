import Foundation

public struct CapturedSessionItem: Identifiable, Equatable {
    public var id: String { folderURL.lastPathComponent }
    public let folderURL: URL
    public let metadata: CaptureSessionMetadata?
    public let files: [URL]
    public let totalSizeBytes: Int64
    public let modifiedAt: Date
}

public enum StorageError: LocalizedError {
    case invalidZipSignature
    case unsupportedCompression(UInt16)
    case crcMismatch(String)
    case unsafeZipPath(String)
    case archiveTooLarge
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidZipSignature:
            return "Invalid or corrupted ZIP archive header."
        case .unsupportedCompression(let method):
            return "Unsupported ZIP compression method \(method). FilmApp backups use uncompressed ZIP (Store)."
        case .crcMismatch(let name):
            return "CRC-32 checksum mismatch for file: \(name)"
        case .unsafeZipPath(let path):
            return "Rejected unsafe path in ZIP archive: \(path)"
        case .archiveTooLarge:
            return "Backup exceeds standard 32-bit ZIP limit."
        case .ioFailure(let msg):
            return msg
        }
    }
}

public final class StorageManager {
    public static let shared = StorageManager()

    public let documentsURL: URL
    public let capturesURL: URL
    public let backupsURL: URL

    private let fileManager: FileManager

    public init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let docs = baseDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.documentsURL = docs
        self.capturesURL = docs.appendingPathComponent("Captures", isDirectory: true)
        self.backupsURL = docs.appendingPathComponent("Backups", isDirectory: true)
        ensureDirectories()
    }

    public func ensureDirectories() {
        try? fileManager.createDirectory(at: capturesURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: backupsURL, withIntermediateDirectories: true)
    }

    public func makeSessionFolder(lens: PhysicalLens, mode: CaptureMode, date: Date = Date()) throws -> URL {
        ensureDirectories()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let folderName = "\(formatter.string(from: date))_\(lens.rawValue)_\(mode.rawValue)"
        let url = capturesURL.appendingPathComponent(folderName, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func saveMetadata(_ metadata: CaptureSessionMetadata, into folderURL: URL) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(metadata)
        let fileURL = folderURL.appendingPathComponent("metadata.json")
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    public func loadSessions() -> [CapturedSessionItem] {
        ensureDirectories()
        guard let subdirs = try? fileManager.contentsOfDirectory(
            at: capturesURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var items: [CapturedSessionItem] = []
        for dir in subdirs {
            let values = try? dir.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { continue }

            let files = (try? fileManager.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            let totalBytes: Int64 = files.reduce(0) { partial, url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return partial + Int64(size)
            }

            let metaURL = dir.appendingPathComponent("metadata.json")
            let metadata: CaptureSessionMetadata?
            if let data = try? Data(contentsOf: metaURL) {
                metadata = try? decoder.decode(CaptureSessionMetadata.self, from: data)
            } else {
                metadata = nil
            }

            let modifiedAt = metadata?.createdAt ?? values?.contentModificationDate ?? Date.distantPast
            items.append(CapturedSessionItem(
                folderURL: dir,
                metadata: metadata,
                files: files.sorted { $0.lastPathComponent < $1.lastPathComponent },
                totalSizeBytes: totalBytes,
                modifiedAt: modifiedAt
            ))
        }

        return items.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    public func deleteSession(at folderURL: URL) throws {
        try fileManager.removeItem(at: folderURL)
    }

    public func deleteAllSessions() throws {
        ensureDirectories()
        let subdirs = try fileManager.contentsOfDirectory(at: capturesURL, includingPropertiesForKeys: nil)
        for item in subdirs {
            try fileManager.removeItem(at: item)
        }
    }

    // MARK: - Backup Export / Import (Standard Store-Mode ZIP, Zero Third-Party Deps)

    public func createBackupZip(date: Date = Date()) throws -> URL {
        ensureDirectories()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let zipName = "FilmApp_Backup_\(formatter.string(from: date)).zip"
        let zipURL = backupsURL.appendingPathComponent(zipName)
        try SimpleZipArchive.createStoreZip(fromDirectory: capturesURL, rootPrefix: "Captures", to: zipURL)
        return zipURL
    }

    public func restoreBackupZip(from zipURL: URL) throws -> Int {
        ensureDirectories()
        return try SimpleZipArchive.extractStoreZip(from: zipURL, toDirectory: documentsURL)
    }
}

// MARK: - Pure Swift Store-Mode PKZIP (Method 0 + IEEE 802.3 CRC-32)

public enum SimpleZipArchive {
    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            return c
        }
    }()

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private struct CentralEntry {
        let nameData: Data
        let crc: UInt32
        let size: UInt32
        let localHeaderOffset: UInt32
    }

    public static func createStoreZip(fromDirectory directoryURL: URL, rootPrefix: String, to destinationURL: URL) throws {
        let fm = FileManager.default
        let enumerator = fm.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        var fileURLs: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            let isReg = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isReg {
                fileURLs.append(url)
            }
        }
        fileURLs.sort { $0.path < $1.path }

        let basePath = directoryURL.standardizedFileURL.path
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        fm.createFile(atPath: destinationURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destinationURL)
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var entries: [CentralEntry] = []

        for fileURL in fileURLs {
            let fullPath = fileURL.standardizedFileURL.path
            let relRaw: String
            if fullPath.hasPrefix(basePath) {
                relRaw = String(fullPath.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else {
                relRaw = fileURL.lastPathComponent
            }
            let zipEntryPath = rootPrefix.isEmpty ? relRaw : "\(rootPrefix)/\(relRaw)"
            let nameData = Data(zipEntryPath.utf8)
            let fileData = try Data(contentsOf: fileURL)

            guard offset <= UInt64(UInt32.max), fileData.count <= Int(UInt32.max) else {
                throw StorageError.archiveTooLarge
            }

            let fileCRC = crc32(fileData)
            let fileSize = UInt32(fileData.count)
            let localOffset = UInt32(offset)

            var header = Data()
            header.appendLE(UInt32(0x04034B50)) // Local file header signature
            header.appendLE(UInt16(20))         // Version needed (2.0)
            header.appendLE(UInt16(0x0800))     // UTF-8 filename flag
            header.appendLE(UInt16(0))          // Compression method: 0 (Store)
            header.appendLE(UInt16(0))          // Mod time
            header.appendLE(UInt16(0x0021))     // Mod date (1980-01-01)
            header.appendLE(fileCRC)
            header.appendLE(fileSize)
            header.appendLE(fileSize)
            header.appendLE(UInt16(nameData.count))
            header.appendLE(UInt16(0))          // Extra field length
            header.append(nameData)

            try handle.write(contentsOf: header)
            try handle.write(contentsOf: fileData)

            offset += UInt64(header.count) + UInt64(fileData.count)
            entries.append(CentralEntry(nameData: nameData, crc: fileCRC, size: fileSize, localHeaderOffset: localOffset))
        }

        guard offset <= UInt64(UInt32.max) else {
            throw StorageError.archiveTooLarge
        }
        let centralDirOffset = UInt32(offset)
        var centralDir = Data()

        for entry in entries {
            centralDir.appendLE(UInt32(0x02014B50)) // Central dir signature
            centralDir.appendLE(UInt16(20))         // Version made by
            centralDir.appendLE(UInt16(20))         // Version needed
            centralDir.appendLE(UInt16(0x0800))     // UTF-8 flag
            centralDir.appendLE(UInt16(0))          // Method: Store
            centralDir.appendLE(UInt16(0))          // Mod time
            centralDir.appendLE(UInt16(0x0021))     // Mod date
            centralDir.appendLE(entry.crc)
            centralDir.appendLE(entry.size)
            centralDir.appendLE(entry.size)
            centralDir.appendLE(UInt16(entry.nameData.count))
            centralDir.appendLE(UInt16(0))          // Extra length
            centralDir.appendLE(UInt16(0))          // Comment length
            centralDir.appendLE(UInt16(0))          // Disk number
            centralDir.appendLE(UInt16(0))          // Internal attrs
            centralDir.appendLE(UInt32(0))          // External attrs
            centralDir.appendLE(entry.localHeaderOffset)
            centralDir.append(entry.nameData)
        }

        try handle.write(contentsOf: centralDir)

        var eocd = Data()
        eocd.appendLE(UInt32(0x06054B50))           // EOCD signature
        eocd.appendLE(UInt16(0))                    // Disk number
        eocd.appendLE(UInt16(0))                    // Start disk
        eocd.appendLE(UInt16(entries.count))        // Entries on disk
        eocd.appendLE(UInt16(entries.count))        // Total entries
        eocd.appendLE(UInt32(centralDir.count))     // Size of central directory
        eocd.appendLE(centralDirOffset)             // Offset of central directory
        eocd.appendLE(UInt16(0))                    // Comment length

        try handle.write(contentsOf: eocd)
    }

    public static func extractStoreZip(from zipURL: URL, toDirectory targetURL: URL) throws -> Int {
        let data = try Data(contentsOf: zipURL)
        let fm = FileManager.default
        try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)

        var cursor = 0
        var extractedCount = 0

        while cursor + 4 <= data.count {
            let signature = data.readLE_UInt32(at: cursor)
            if signature == 0x02014B50 || signature == 0x06054B50 {
                break // Reached central directory or EOCD
            }
            guard signature == 0x04034B50, cursor + 30 <= data.count else {
                throw StorageError.invalidZipSignature
            }

            let method = data.readLE_UInt16(at: cursor + 8)
            guard method == 0 else {
                throw StorageError.unsupportedCompression(method)
            }

            let expectedCRC = data.readLE_UInt32(at: cursor + 14)
            let compSize = Int(data.readLE_UInt32(at: cursor + 18))
            let uncompSize = Int(data.readLE_UInt32(at: cursor + 22))
            let nameLen = Int(data.readLE_UInt16(at: cursor + 26))
            let extraLen = Int(data.readLE_UInt16(at: cursor + 28))

            let nameStart = cursor + 30
            let dataStart = nameStart + nameLen + extraLen
            let dataEnd = dataStart + compSize
            guard compSize == uncompSize, dataEnd <= data.count else {
                throw StorageError.invalidZipSignature
            }

            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            guard let relativePath = String(data: nameData, encoding: .utf8), !relativePath.isEmpty else {
                throw StorageError.invalidZipSignature
            }

            // Zip Slip protection
            let components = relativePath.split(separator: "/")
            if relativePath.hasPrefix("/") || components.contains("..") {
                throw StorageError.unsafeZipPath(relativePath)
            }

            let payload = data.subdata(in: dataStart..<dataEnd)
            let actualCRC = crc32(payload)
            guard actualCRC == expectedCRC else {
                throw StorageError.crcMismatch(relativePath)
            }

            let destURL = targetURL.appendingPathComponent(relativePath)
            let parentDir = destURL.deletingLastPathComponent()
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            try payload.write(to: destURL, options: .atomic)

            extractedCount += 1
            cursor = dataEnd
        }

        return extractedCount
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readLE_UInt16(at offset: Int) -> UInt16 {
        let b0 = UInt16(self[offset])
        let b1 = UInt16(self[offset + 1])
        return b0 | (b1 << 8)
    }

    func readLE_UInt32(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[offset])
        let b1 = UInt32(self[offset + 1])
        let b2 = UInt32(self[offset + 2])
        let b3 = UInt32(self[offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}
