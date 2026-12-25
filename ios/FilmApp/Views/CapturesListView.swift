import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct ActivityShareSheet: UIViewControllerRepresentable {
    public let items: [Any]

    public init(items: [Any]) {
        self.items = items
    }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public struct CapturesListView: View {
    @ObservedObject var l10n: LanguageManager

    @State private var sessions: [CapturedSessionItem] = []
    @State private var shareItems: [Any]? = nil
    @State private var showingImporter = false
    @State private var showingDeleteAllAlert = false
    @State private var statusBanner: String? = nil
    @State private var errorBanner: String? = nil

    private let storage = StorageManager.shared
    private let logger = AppLogger.shared

    public init(l10n: LanguageManager) {
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            List {
                if let status = statusBanner {
                    Section {
                        Text(status)
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                }
                if let err = errorBanner {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button {
                        exportBackup()
                    } label: {
                        Label(l10n.string("captures.export_backup"), systemImage: "archivebox.fill")
                    }
                    Button {
                        showingImporter = true
                    } label: {
                        Label(l10n.string("captures.import_backup"), systemImage: "square.and.arrow.down")
                    }
                }

                if sessions.isEmpty {
                    Section {
                        Text(l10n.string("captures.empty"))
                            .font(.callout)
                            .foregroundColor(.secondary)
                            .padding(.vertical, 20)
                    }
                } else {
                    Section {
                        ForEach(sessions) { item in
                            NavigationLink {
                                CaptureDetailView(item: item, l10n: l10n)
                            } label: {
                                sessionRow(item)
                            }
                        }
                        .onDelete(perform: deleteRows)
                    }
                }
            }
            .navigationTitle(l10n.string("captures.title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                if !sessions.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(role: .destructive) {
                            showingDeleteAllAlert = true
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            .onAppear {
                refresh()
            }
            .sheet(isPresented: Binding(
                get: { shareItems != nil },
                set: { if !$0 { shareItems = nil } }
            )) {
                if let items = shareItems {
                    ActivityShareSheet(items: items)
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.zip],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .alert(l10n.string("captures.delete_confirm_title"), isPresented: $showingDeleteAllAlert) {
                Button(l10n.string("captures.cancel"), role: .cancel) {}
                Button(l10n.string("captures.delete"), role: .destructive) {
                    do {
                        try storage.deleteAllSessions()
                        logger.info("Storage", "Deleted all capture sessions")
                        refresh()
                    } catch {
                        errorBanner = error.localizedDescription
                    }
                }
            } message: {
                Text(l10n.string("captures.delete_confirm_msg"))
            }
        }
    }

    private func sessionRow(_ item: CapturedSessionItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.folderURL.lastPathComponent)
                    .font(.caption.monospaced().bold())
                    .lineLimit(1)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: item.totalSizeBytes, countStyle: .file))
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                if let meta = item.metadata {
                    Text(meta.mode.rawValue)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.2))
                        .clipShape(Capsule())
                    Text("\(item.files.count) \(l10n.string("captures.files_count"))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if let depth = meta.depth, depth.strategy != .none && depth.strategy != .unavailable {
                        Text(l10n.string("captures.depth_yes"))
                            .font(.caption2)
                            .foregroundColor(.cyan)
                    }
                } else {
                    Text("\(item.files.count) \(l10n.string("captures.files_count"))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func refresh() {
        sessions = storage.loadSessions()
    }

    private func deleteRows(at offsets: IndexSet) {
        for idx in offsets {
            let item = sessions[idx]
            do {
                try storage.deleteSession(at: item.folderURL)
                logger.info("Storage", "Deleted capture folder \(item.folderURL.lastPathComponent)")
            } catch {
                errorBanner = error.localizedDescription
            }
        }
        refresh()
    }

    private func exportBackup() {
        errorBanner = nil
        statusBanner = nil
        do {
            let zipURL = try storage.createBackupZip()
            logger.info("Backup", "Created backup archive \(zipURL.lastPathComponent)")
            statusBanner = "\(l10n.string("captures.backup_ok")): \(zipURL.lastPathComponent)"
            shareItems = [zipURL]
        } catch {
            logger.error("Backup", "Export failed: \(error.localizedDescription)")
            errorBanner = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        errorBanner = nil
        statusBanner = nil
        switch result {
        case .failure(let error):
            errorBanner = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let count = try storage.restoreBackupZip(from: url)
                logger.info("Backup", "Restored \(count) files from \(url.lastPathComponent)")
                statusBanner = "\(l10n.string("captures.restore_ok")) (\(count) \(l10n.string("captures.files_count")))"
                refresh()
            } catch {
                logger.error("Backup", "Import failed: \(error.localizedDescription)")
                errorBanner = error.localizedDescription
            }
        }
    }
}

private struct CaptureDetailView: View {
    let item: CapturedSessionItem
    @ObservedObject var l10n: LanguageManager
    @State private var shareURLs: [URL]? = nil

    var body: some View {
        List {
            if let meta = item.metadata {
                Section("Session") {
                    detailRow("Device", meta.deviceModel)
                    detailRow("OS", meta.systemVersion)
                    detailRow("Requested Lens", meta.requestedLens.rawValue)
                    detailRow("Actual Device", meta.actualDeviceType)
                    detailRow("Mode", meta.mode.rawValue)
                }

                if let depth = meta.depth {
                    Section("LiDAR Depth") {
                        detailRow("Strategy", depth.strategy.rawValue)
                        detailRow("Dimensions", "\(depth.width)x\(depth.height) (\(depth.pixelFormatFourCC))")
                        if let c = depth.centerDistanceMeters {
                            detailRow(l10n.string("capture.depth_meters"), String(format: "%.3f m", c))
                        }
                        if let minD = depth.minDistanceMeters, let maxD = depth.maxDistanceMeters {
                            detailRow("Range", String(format: "%.2f m – %.2f m", minD, maxD))
                        }
                        if let lat = depth.handoffLatencyMs {
                            detailRow("Handoff Latency", String(format: "%.1f ms", lat))
                        }
                    }
                }

                Section("Frames (\(meta.frames.count))") {
                    ForEach(meta.frames) { frame in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(frame.fileName)
                                .font(.caption.monospaced().bold())
                            Text("\(frame.width)x\(frame.height) • \(frame.rawFormatFourCC) • Bayer=\(frame.isBayerRAW) ProRAW=\(frame.isAppleProRAW)")
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                            Text(String(format: "f/%.1f • %@ • ISO %.0f • EV100 %.2f • reqEV %+.1f",
                                        frame.exposure.aperture,
                                        frame.exposure.formattedShutter,
                                        frame.exposure.iso,
                                        frame.exposure.ev100Scene,
                                        frame.requestedEvOffset))
                                .font(.caption2.monospaced())
                                .foregroundColor(.orange)
                        }
                    }
                }

                if !meta.notes.isEmpty {
                    Section("Notes") {
                        ForEach(meta.notes, id: \.self) { note in
                            Text(note)
                                .font(.caption2.monospaced())
                        }
                    }
                }
            }

            Section("Files (\(item.files.count))") {
                ForEach(item.files, id: \.self) { fileURL in
                    HStack {
                        Text(fileURL.lastPathComponent)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                        Spacer()
                        Button(l10n.string("captures.share_folder")) {
                            shareURLs = [fileURL]
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .navigationTitle(item.folderURL.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(l10n.string("captures.share_folder")) {
                    shareURLs = item.files
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { shareURLs != nil },
            set: { if !$0 { shareURLs = nil } }
        )) {
            if let urls = shareURLs {
                ActivityShareSheet(items: urls)
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
        }
    }
}
