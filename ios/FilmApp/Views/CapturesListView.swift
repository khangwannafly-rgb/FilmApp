import SwiftUI
import UIKit

struct FilesExportPicker: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: urls, asCopy: true)
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct CapturesListView: View {
    @ObservedObject var manager: CameraCaptureManager

    @State private var exportURLs: [URL] = []
    @State private var showingFilesExporter = false
    @State private var showingShareSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Mọi file DNG & JSON tự động lưu vào ứng dụng Tệp (Files) > Trên iPhone của tôi > FilmApp > Captures. Bạn cũng có thể bấm nút bên dưới để xuất trực tiếp.\nAll DNG & JSON files are automatically visible in Files > On My iPhone > FilmApp > Captures.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if manager.savedCaptures.isEmpty {
                    Text("Chưa có ảnh chụp nào / No captures yet")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(manager.savedCaptures) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.name)
                                .font(.caption.monospaced().bold())
                            Text("\(item.summaryText) • \(formatBytes(item.totalBytes))")
                                .font(.caption2)
                                .foregroundColor(.secondary)

                            HStack(spacing: 12) {
                                Button("Lưu vào Tệp / Files") {
                                    exportURLs = manager.exportURLs(for: item)
                                    showingFilesExporter = true
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Chia sẻ / Share") {
                                    exportURLs = manager.exportURLs(for: item)
                                    showingShareSheet = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Spacer()

                                Button(role: .destructive) {
                                    manager.deleteSavedItem(item)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Files / Captures")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Làm mới") {
                        manager.refreshSavedCaptures()
                    }
                }
            }
            .sheet(isPresented: $showingFilesExporter) {
                if !exportURLs.isEmpty {
                    FilesExportPicker(urls: exportURLs)
                }
            }
            .sheet(isPresented: $showingShareSheet) {
                if !exportURLs.isEmpty {
                    ActivityShareSheet(items: exportURLs)
                }
            }
        }
        .onAppear {
            manager.refreshSavedCaptures()
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024.0 * 1024.0)
        if mb >= 1.0 {
            return String(format: "%.2f MB", mb)
        }
        return String(format: "%.1f KB", Double(bytes) / 1024.0)
    }
}
