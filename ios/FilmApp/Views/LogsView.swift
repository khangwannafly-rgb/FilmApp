import SwiftUI
import UIKit

struct LogsView: View {
    @ObservedObject private var logger = AppLogger.shared
    @State private var selectedFilter: LogLevel? = nil
    @State private var showingExportPicker = false
    @State private var showingShareSheet = false
    @State private var copiedBanner = false

    private var filteredEntries: [LogEntry] {
        guard let filter = selectedFilter else { return logger.entries }
        return logger.entries.filter { $0.level == filter }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(title: "ALL", level: nil)
                        ForEach(LogLevel.allCases, id: \.self) { level in
                            filterChip(title: level.rawValue, level: level)
                        }
                    }
                    .padding(.horizontal, 12)
                }

                if copiedBanner {
                    Text("Đã copy log / Copied log text")
                        .font(.caption)
                        .foregroundColor(.green)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(filteredEntries) { entry in
                                Text(entry.formattedLine)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(color(for: entry.level))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(entry.id)
                            }
                        }
                        .padding(10)
                    }
                    .background(Color.black)
                    .onChange(of: logger.entries.count) { _ in
                        if let last = filteredEntries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button("Copy") {
                        UIPasteboard.general.string = logger.exportText()
                        copiedBanner = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            copiedBanner = false
                        }
                    }
                    .buttonStyle(.bordered)

                    Button("Lưu vào Tệp / Files") {
                        showingExportPicker = true
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Chia sẻ / Share") {
                        showingShareSheet = true
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.bottom, 8)
            }
            .navigationTitle("In-App Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Clear") {
                        logger.clearMemory()
                    }
                }
            }
            .sheet(isPresented: $showingExportPicker) {
                FilesExportPicker(urls: [logger.currentLogFileURL])
            }
            .sheet(isPresented: $showingShareSheet) {
                ActivityShareSheet(items: [logger.currentLogFileURL])
            }
        }
    }

    private func filterChip(title: String, level: LogLevel?) -> some View {
        let active = selectedFilter == level
        return Button(title) {
            selectedFilter = level
        }
        .font(.caption.monospaced())
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(active ? Color.accentColor : Color.secondary.opacity(0.2))
        .foregroundColor(active ? .white : .primary)
        .cornerRadius(8)
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .info: return .white
        case .raw: return .cyan
        case .lidar: return .green
        case .warn: return .yellow
        case .error: return .red
        }
    }
}
