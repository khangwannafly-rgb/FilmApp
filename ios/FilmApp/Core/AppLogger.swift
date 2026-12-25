import Foundation

enum LogLevel: String, CaseIterable {
    case info = "INFO"
    case raw = "RAW"
    case lidar = "LIDAR"
    case warn = "WARN"
    case error = "ERROR"
}

struct LogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let level: LogLevel
    let category: String
    let message: String

    var formattedLine: String {
        let ts = AppLogger.lineDateFormatter.string(from: timestamp)
        return "[\(ts)] [\(level.rawValue)] [\(category)] \(message)"
    }
}

final class AppLogger: ObservableObject {
    static let shared = AppLogger()

    static let lineDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    @Published private(set) var entries: [LogEntry] = []

    let currentLogFileURL: URL
    private let fileQueue = DispatchQueue(label: "com.filmapp.logger.file", qos: .utility)
    private let maxMemoryEntries = 2000

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let logsDir = docs.appendingPathComponent("Logs", isDirectory: true)
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss"
        let filename = "filmapp_\(df.string(from: Date())).log.txt"
        self.currentLogFileURL = logsDir.appendingPathComponent(filename)

        let header = "=== FilmApp Phase 0 Session Log (\(ISO8601DateFormatter().string(from: Date()))) ===\n"
        try? header.write(to: currentLogFileURL, atomically: true, encoding: .utf8)
    }

    func log(_ level: LogLevel, _ category: String, _ message: String) {
        let entry = LogEntry(timestamp: Date(), level: level, category: category, message: message)
        let line = entry.formattedLine + "\n"

        fileQueue.async { [fileURL = currentLogFileURL] in
            if let data = line.data(using: .utf8) {
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                } else {
                    try? data.write(to: fileURL, options: .atomic)
                }
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.entries.append(entry)
            if self.entries.count > self.maxMemoryEntries {
                self.entries.removeFirst(self.entries.count - self.maxMemoryEntries)
            }
        }
    }

    func clearMemory() {
        DispatchQueue.main.async { [weak self] in
            self?.entries.removeAll()
        }
        log(.info, "Log", "Đã xóa hiển thị log (file vẫn lưu trong Files/Logs) / Cleared in-memory view (file kept in Files/Logs)")
    }

    func exportText() -> String {
        entries.map(\.formattedLine).joined(separator: "\n")
    }
}
