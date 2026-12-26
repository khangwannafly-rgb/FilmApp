import SwiftUI
import UIKit

public struct DiagnosticsView: View {
    @ObservedObject var camera: CameraCaptureManager
    @ObservedObject var logger: AppLogger
    @ObservedObject var l10n: LanguageManager

    @State private var selectedLevel: LogLevel? = nil
    @State private var shareURLs: [URL]? = nil
    @State private var copiedBanner = false
    @State private var showingPhase0Probe = false
    @State private var showingPhase0Captures = false
    @State private var soundEnabled: Bool = MechanicalAudioHaptics.shared.isSoundEnabled
    @State private var hapticsEnabled: Bool = MechanicalAudioHaptics.shared.isHapticsEnabled
    @AppStorage("filmapp_volume_shutter") private var volumeShutterEnabled: Bool = true

    public init(camera: CameraCaptureManager, logger: AppLogger, l10n: LanguageManager) {
        self.camera = camera
        self.logger = logger
        self.l10n = l10n
    }

    private var filteredEntries: [LogEntry] {
        guard let level = selectedLevel else { return logger.entries.reversed() }
        return logger.entries.filter { $0.level == level }.reversed()
    }

    public var body: some View {
        NavigationStack {
            List {
                // App Identity & Language
                Section {
                    Picker(l10n.string("diag.language"), selection: $l10n.current) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    HStack {
                        Text(l10n.string("diag.bundle_id"))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(Bundle.main.bundleIdentifier ?? "com.khang.filmapp")
                            .font(.caption.monospaced())
                    }
                    HStack {
                        Text(l10n.string("diag.files_path"))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("Files → On My iPhone → FilmApp")
                            .font(.caption2.monospaced())
                    }
                    HStack {
                        Text(l10n.string("diag.loaded_films"))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(FilmProfileLibrary.shared.profiles.count) • \(LensLibrary.shared.allLenses.count)L • \(OpticalFilterLibrary.shared.filters.count)F")
                            .font(.caption.monospaced().bold())
                            .foregroundColor(ModernCameraTheme.accent)
                    }
                    Toggle(l10n.string("diag.sound_toggle"), isOn: $soundEnabled)
                        .onChange(of: soundEnabled) { val in
                            MechanicalAudioHaptics.shared.isSoundEnabled = val
                            if val { MechanicalAudioHaptics.shared.play(.apertureClick) }
                        }
                    Toggle(l10n.string("diag.haptics_toggle"), isOn: $hapticsEnabled)
                        .onChange(of: hapticsEnabled) { val in
                            MechanicalAudioHaptics.shared.isHapticsEnabled = val
                            if val { MechanicalAudioHaptics.shared.play(.apertureClick) }
                        }
                    Toggle(l10n.string("slr.toggle_volume_shutter"), isOn: $volumeShutterEnabled)
                }
                .tint(ModernCameraTheme.accent)

                // Phase 0 Raw Capture Probe & DNG Vault Tools
                Section(l10n.string("diag.phase0_tools")) {
                    Button {
                        showingPhase0Probe = true
                    } label: {
                        Label(l10n.string("tab.capture"), systemImage: "camera.metering.center.weighted")
                    }
                    Button {
                        showingPhase0Captures = true
                    } label: {
                        Label(l10n.string("tab.captures"), systemImage: "folder.fill")
                    }
                }

                // Hardware Probe Section
                Section(l10n.string("diag.probe_summary")) {
                    Button {
                        camera.runHardwareProbe()
                    } label: {
                        HStack {
                            if camera.isProbingHardware {
                                ProgressView()
                                Text(l10n.string("diag.probing"))
                            } else {
                                Image(systemName: "cpu")
                                Text(l10n.string("diag.hardware_probe"))
                            }
                        }
                    }
                    .disabled(camera.isProbingHardware || camera.isCapturing)

                    if let report = camera.lastHardwareReport {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(report.deviceModel) • \(report.systemVersion)")
                                .font(.caption.monospaced().bold())
                            Text("MultiCam: \(report.isMultiCamSupported ? "YES" : "NO") | Wide+LiDAR: \(report.wideAndLiDARMultiCamCompatible ? "YES" : "NO")")
                                .font(.caption2.monospaced())
                            Text(report.wideAndLiDARMultiCamNote)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                        ForEach(report.cameras) { cam in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(cam.label)
                                    .font(.caption.bold())
                                Text("avail=\(cam.available) dims=\(cam.activeDimensions ?? "--") maxBracket=\(cam.maxBracketedCapturePhotoCount)")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                                let bayer = cam.rawFormatsWithProRAWOff.filter(\.isBayerRAW).map(\.fourCC).joined(separator: ",")
                                let pro = cam.rawFormatsWithProRAWOn.filter(\.isAppleProRAW).map(\.fourCC).joined(separator: ",")
                                Text("Bayer=[\(bayer)] ProRAW=[\(pro)] Depth=\(cam.isDepthDataDeliverySupported)")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.orange)
                                Text("Direct RAW+Depth: \(cam.rawPlusDepthDirectAttemptResult)")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.cyan)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                // Log Export & Controls
                Section("Logs (\(logger.entries.count))") {
                    HStack(spacing: 12) {
                        Button {
                            exportLogs()
                        } label: {
                            Label(l10n.string("diag.export_log"), systemImage: "square.and.arrow.up")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            UIPasteboard.general.string = logger.exportFullText()
                            copiedBanner = true
                        } label: {
                            Label(l10n.string("diag.copy_log"), systemImage: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)

                        Button(role: .destructive) {
                            logger.clear()
                        } label: {
                            Label(l10n.string("diag.clear_log"), systemImage: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                    }

                    if copiedBanner {
                        Text(l10n.string("diag.copied"))
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    Picker("Level", selection: $selectedLevel) {
                        Text(l10n.string("diag.filter_all")).tag(LogLevel?.none)
                        ForEach(LogLevel.allCases) { level in
                            Text(level.rawValue).tag(LogLevel?.some(level))
                        }
                    }
                    .pickerStyle(.segmented)

                    ForEach(filteredEntries.prefix(250)) { entry in
                        Text(entry.formattedLine)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(color(for: entry.level))
                            .textSelection(.enabled)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
            .navigationTitle(l10n.string("diag.title"))
            .sheet(isPresented: Binding(
                get: { shareURLs != nil },
                set: { if !$0 { shareURLs = nil } }
            )) {
                if let urls = shareURLs {
                    ActivityShareSheet(items: urls)
                }
            }
            .sheet(isPresented: $showingPhase0Probe) {
                CaptureProbeView(camera: camera, l10n: l10n)
            }
            .sheet(isPresented: $showingPhase0Captures) {
                CapturesListView(l10n: l10n)
            }
        }
    }

    private func exportLogs() {
        logger.flushSync()
        var urls: [URL] = []
        if FileManager.default.fileExists(atPath: logger.logFileURL.path) {
            urls.append(logger.logFileURL)
        }
        let probeURL = logger.logsDirectoryURL.appendingPathComponent("device_capabilities.json")
        if FileManager.default.fileExists(atPath: probeURL.path) {
            urls.append(probeURL)
        }
        if !urls.isEmpty {
            shareURLs = urls
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .debug: return .secondary
        case .info: return .primary
        case .warn: return .orange
        case .error: return .red
        }
    }
}
