import Combine
import Foundation
import OSLog

/// Swift-visible wrapper around ObjCExceptionCatcher so both FilmApp and FilmAppTests can safely catch NSException.
public enum SafeObjC {
    public static func execute(_ block: () -> Void) throws {
        try ObjCExceptionCatcher.execute(block)
    }
}

public enum LogLevel: String, CaseIterable, Codable, Identifiable {
    case debug = "DEBUG"
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"

    public var id: String { rawValue }
}

public struct LogEntry: Identifiable, Codable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let category: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: LogLevel, category: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }

    public var formattedLine: String {
        let iso = Self.isoFormatter.string(from: timestamp)
        return "[\(iso)] [\(level.rawValue)] [\(category)] \(message)"
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

public final class AppLogger: ObservableObject {
    public static let shared = AppLogger()

    @Published public private(set) var entries: [LogEntry] = []

    private let ioQueue = DispatchQueue(label: "com.khang.filmapp.logger.io", qos: .utility)
    private let osLogger = Logger(subsystem: "com.khang.filmapp", category: "FilmApp")
    private let maxInMemoryEntries: Int
    public let logsDirectoryURL: URL
    public let logFileURL: URL

    public init(baseDirectory: URL? = nil, maxInMemoryEntries: Int = 2000) {
        self.maxInMemoryEntries = maxInMemoryEntries
        let docs = baseDirectory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.logsDirectoryURL = docs.appendingPathComponent("Logs", isDirectory: true)
        self.logFileURL = logsDirectoryURL.appendingPathComponent("filmapp.log")
        try? FileManager.default.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)
    }

    public func log(_ level: LogLevel, category: String, _ message: String) {
        let entry = LogEntry(level: level, category: category, message: message)
        let line = entry.formattedLine

        switch level {
        case .debug:
            osLogger.debug("\(line, privacy: .public)")
        case .info:
            osLogger.info("\(line, privacy: .public)")
        case .warn:
            osLogger.warning("\(line, privacy: .public)")
        case .error:
            osLogger.error("\(line, privacy: .public)")
        }

        ioQueue.async { [logFileURL, logsDirectoryURL] in
            do {
                try FileManager.default.createDirectory(at: logsDirectoryURL, withIntermediateDirectories: true)
                let data = Data((line + "\n").utf8)
                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    let handle = try FileHandle(forWritingTo: logFileURL)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: logFileURL, options: .atomic)
                }
            } catch {
                // Intentionally ignore recursive log write failures
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.entries.append(entry)
            if self.entries.count > self.maxInMemoryEntries {
                self.entries.removeFirst(self.entries.count - self.maxInMemoryEntries)
            }
        }
    }

    public func debug(_ category: String, _ message: String) { log(.debug, category: category, message) }
    public func info(_ category: String, _ message: String) { log(.info, category: category, message) }
    public func warn(_ category: String, _ message: String) { log(.warn, category: category, message) }
    public func error(_ category: String, _ message: String) { log(.error, category: category, message) }

    public func flushSync() {
        ioQueue.sync {}
    }

    public func exportFullText() -> String {
        flushSync()
        if let fileText = try? String(contentsOf: logFileURL, encoding: .utf8), !fileText.isEmpty {
            return fileText
        }
        return entries.map(\.formattedLine).joined(separator: "\n")
    }

    public func clear() {
        ioQueue.sync {
            try? Data().write(to: logFileURL, options: .atomic)
        }
        DispatchQueue.main.async { [weak self] in
            self?.entries.removeAll()
        }
    }
}
