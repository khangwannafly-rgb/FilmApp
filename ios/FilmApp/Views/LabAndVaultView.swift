import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =============================================================================
// Phase 4: Lab & Film Roll Vault UI (SPEC Section 8)
// - Submit rewound rolls to Lab (Standard / Push +1,+2 / Pull -1 / Cross-Process)
// - Wait time: Realistic (2h + local notification) or Fast (1 min)
// - View developed rolls: Negative Strip, Contact Sheet, Full Scans (JPEG & 16-bit TIFF),
//   Exposure Notebook (visible ONLY after developing), Save to Photos, Re-develop from RAW
// - Export / Import Full Vault Backup (.zip) to protect rolls across 7-day Sideloadly renewals
// =============================================================================

public struct LabAndVaultView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager

    @State private var rollForLabOrder: FilmRoll? = nil
    @State private var shareItems: [Any]? = nil
    @State private var showingImporter = false
    @State private var bannerMessage: String? = nil
    @State private var nowTick = Date()

    private let tickTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    public init(store: FilmRollStore, lab: LabProcessor, l10n: LanguageManager) {
        self.store = store
        self.lab = lab
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            List {
                if let banner = bannerMessage ?? lab.lastError {
                    Section {
                        Text(banner)
                            .font(.caption.monospaced())
                            .foregroundColor(.orange)
                    }
                }

                if lab.isProcessing {
                    Section("Metal GPU Lab") {
                        ProgressView(value: lab.progressFraction)
                        Text(lab.currentStatus)
                            .font(.caption.monospaced())
                    }
                }

                // Vault Backup / Restore (7-day Free Apple ID Protection)
                Section(l10n.string("vault.backup_section")) {
                    Button {
                        do {
                            let url = try store.exportVaultBackupZip()
                            bannerMessage = "\(l10n.string("captures.backup_ok")): \(url.lastPathComponent)"
                            shareItems = [url]
                        } catch {
                            bannerMessage = error.localizedDescription
                        }
                    } label: {
                        Label(l10n.string("vault.export_all"), systemImage: "externaldrive.badge.plus")
                    }

                    Button {
                        showingImporter = true
                    } label: {
                        Label(l10n.string("vault.import_all"), systemImage: "square.and.arrow.down")
                    }
                }

                // Section 1: Rolls waiting in Lab or ready to send to Lab
                let readyForLab = store.rolls.filter { $0.status == .rewound || $0.status == .developing }
                if !readyForLab.isEmpty {
                    Section(l10n.string("lab.queue_section")) {
                        ForEach(readyForLab) { roll in
                            labQueueRow(roll)
                        }
                    }
                }

                // Section 2: Rolls currently loaded inside cameras (strictly NO preview!)
                let loadedRolls = store.rolls.filter { $0.status == .loaded }
                if !loadedRolls.isEmpty {
                    Section(l10n.string("lab.in_camera_section")) {
                        ForEach(loadedRolls) { roll in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(roll.filmDisplayName) (\(roll.currentFrameIndex)/\(roll.totalExposures))")
                                    .font(.subheadline.bold())
                                Text("\(roll.loadedInBody.rawValue) • \(l10n.string("lab.latent_locked"))")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                // Section 3: Developed Rolls (Vault + Notebook + Negative Strip + Contact Sheet)
                let developed = store.rolls.filter { $0.status == .developed }
                Section(l10n.string("lab.developed_section")) {
                    if developed.isEmpty {
                        Text(l10n.string("lab.no_developed"))
                            .font(.callout)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(developed) { roll in
                            NavigationLink {
                                DevelopedRollDetailView(roll: roll, store: store, lab: lab, l10n: l10n)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(roll.filmDisplayName)
                                            .font(.subheadline.bold())
                                        Spacer()
                                        Text("\(roll.frames.count) exp")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(.orange)
                                    }
                                    Text("\(roll.processMode.label) • \(roll.outputMode.rawValue) • \(roll.loadedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(l10n.string("tab.lab"))
            .onReceive(tickTimer) { date in
                nowTick = date
            }
            .sheet(item: $rollForLabOrder) { roll in
                LabOrderSheet(roll: roll, store: store, l10n: l10n)
            }
            .sheet(isPresented: Binding(get: { shareItems != nil }, set: { if !$0 { shareItems = nil } })) {
                if let items = shareItems { ActivityShareSheet(items: items) }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.zip], allowsMultipleSelection: false) { res in
                if case .success(let urls) = res, let url = urls.first {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let count = try store.importVaultBackupZip(from: url)
                        bannerMessage = "\(l10n.string("captures.restore_ok")) (\(count) files)"
                    } catch {
                        bannerMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func labQueueRow(_ roll: FilmRoll) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(roll.filmDisplayName) (\(roll.frames.count) exp)")
                    .font(.subheadline.bold())
                Spacer()
                Text(roll.status.rawValue.uppercased())
                    .font(.caption2.monospaced().bold())
                    .foregroundColor(.orange)
            }

            if roll.status == .rewound {
                Button(l10n.string("lab.send_to_lab")) {
                    rollForLabOrder = roll
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            } else if roll.status == .developing {
                let remaining = max(0, (roll.readyAt ?? nowTick).timeIntervalSince(nowTick))
                if remaining > 0 {
                    Text(String(format: "%@: %02d:%02d", l10n.string("lab.developing_wait"), Int(remaining) / 60, Int(remaining) % 60))
                        .font(.caption.monospaced())
                        .foregroundColor(.cyan)
                } else {
                    Button(l10n.string("lab.pickup_develop")) {
                        lab.developRollNow(roll: roll, store: store) { res in
                            if case .success(let avgMs) = res {
                                bannerMessage = String(format: "Developed! Avg Metal GPU time: %.1f ms/frame", avgMs)
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(lab.isProcessing)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Lab Order Sheet (Process Mode, Output, B&W Grade, Wait Time)

private struct LabOrderSheet: View {
    let roll: FilmRoll
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var processMode: LabProcessMode = .normal
    @State private var outputMode: LabOutputMode = .print
    @State private var bwGrade: Double = 2.5
    @State private var waitPref: LabWaitPreference = .fast1Min

    private var profile: FilmProfile? { FilmProfileLibrary.shared.profile(for: roll.filmID) }

    var body: some View {
        NavigationStack {
            Form {
                Section(roll.filmDisplayName) {
                    Picker(l10n.string("lab.process_mode"), selection: $processMode) {
                        ForEach(LabProcessMode.allCases) { pm in
                            Text(pm.label).tag(pm)
                        }
                    }

                    if profile?.isSlide != true {
                        Picker(l10n.string("lab.output_mode"), selection: $outputMode) {
                            Text(l10n.string("lab.output_print")).tag(LabOutputMode.print)
                            Text(l10n.string("lab.output_scan_warm")).tag(LabOutputMode.scanWarm)
                            Text(l10n.string("lab.output_scan_cool")).tag(LabOutputMode.scanCool)
                        }
                    } else {
                        Text(l10n.string("lab.slide_no_print"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if profile?.isBW == true {
                        VStack(alignment: .leading) {
                            Text(String(format: "%@: Grade %.1f", l10n.string("lab.bw_grade"), bwGrade))
                                .font(.caption.monospaced())
                            Slider(value: $bwGrade, in: 0.0...5.0, step: 0.5)
                        }
                    }
                }

                Section(l10n.string("lab.wait_time")) {
                    Picker(l10n.string("lab.wait_time"), selection: $waitPref) {
                        Text(l10n.string("lab.wait_fast")).tag(LabWaitPreference.fast1Min)
                        Text(l10n.string("lab.wait_realistic")).tag(LabWaitPreference.realistic2Hours)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Button {
                        store.submitRollToLab(
                            rollID: roll.id,
                            processMode: processMode,
                            outputMode: profile?.isSlide == true ? .scanWarm : outputMode,
                            bwContrastGrade: bwGrade,
                            waitPreference: waitPref
                        )
                        dismiss()
                    } label: {
                        Text(l10n.string("lab.submit_order"))
                            .frame(maxWidth: .infinity)
                            .bold()
                    }
                }
            }
            .navigationTitle(l10n.string("lab.order_title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Developed Roll Detail (Scans, Negative Strip, Contact Sheet, Notebook, Re-Develop)

private struct DevelopedRollDetailView: View {
    let roll: FilmRoll
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager

    @State private var viewTab: Int = 0 // 0: Scans, 1: Negative Strip, 2: Contact Sheet, 3: Notebook
    @State private var shareURLs: [URL]? = nil
    @State private var alertMessage: String? = nil

    private var scansDir: URL { store.scansDirectory(for: roll.id) }

    var body: some View {
        VStack(spacing: 8) {
            Picker("View", selection: $viewTab) {
                Text("Scans").tag(0)
                Text("Negative").tag(1)
                Text("Contact").tag(2)
                Text("Notebook").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            if let msg = alertMessage {
                Text(msg)
                    .font(.caption.monospaced())
                    .foregroundColor(.green)
                    .padding(.horizontal)
            }

            if viewTab == 0 {
                scansGridView
            } else if viewTab == 1 {
                negativeStripView
            } else if viewTab == 2 {
                contactSheetView
            } else {
                notebookView
            }
        }
        .navigationTitle(roll.filmDisplayName)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(l10n.string("lab.redevelop")) {
                    lab.developRollNow(roll: roll, store: store) { res in
                        if case .success(let avg) = res {
                            alertMessage = String(format: "Re-developed from original RAW (avg %.1f ms/frame)", avg)
                        }
                    }
                }
                .disabled(lab.isProcessing)
            }
        }
        .sheet(isPresented: Binding(get: { shareURLs != nil }, set: { if !$0 { shareURLs = nil } })) {
            if let urls = shareURLs { ActivityShareSheet(items: urls) }
        }
    }

    private var scansGridView: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(roll.frames) { frame in
                    if let name = frame.developedJPEGName,
                       let img = UIImage(contentsOfFile: scansDir.appendingPathComponent(name).path) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                            HStack {
                                Text(String(format: "#%02d • %.0fmm f/%.1f • %+.1f EV", frame.frameNumber, frame.focalLengthMM, frame.apertureVirtual, frame.deltaStop))
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button("Photos") {
                                    LabProcessor.saveImageToPhotosLibrary(fileURL: scansDir.appendingPathComponent(name)) { r in
                                        alertMessage = (try? r.get()) != nil ? "Saved JPEG to Photos!" : "Photos save failed"
                                    }
                                }
                                .font(.caption2.bold())
                                Button("JPEG/TIFF16") {
                                    var urls = [scansDir.appendingPathComponent(name)]
                                    if let tif = frame.developedTIFFName {
                                        urls.append(scansDir.appendingPathComponent(tif))
                                    }
                                    shareURLs = urls
                                }
                                .font(.caption2.bold())
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
        }
    }

    private var negativeStripView: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(roll.frames) { frame in
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            ForEach(0..<6, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 2).fill(Color.black).frame(width: 14, height: 10)
                            }
                        }
                        if let negName = frame.developedNegativeName,
                           let img = UIImage(contentsOfFile: scansDir.appendingPathComponent(negName).path) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(height: 180)
                        }
                        Text(String(format: "◀ %02dA  %@", frame.frameNumber, roll.filmDisplayName.uppercased()))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.orange)
                    }
                    .padding(8)
                    .background(Color(red: 0.14, green: 0.08, blue: 0.05))
                }
            }
            .padding()
        }
    }

    private var contactSheetView: some View {
        ScrollView {
            if let sheetName = roll.contactSheetFileName,
               let img = UIImage(contentsOfFile: scansDir.appendingPathComponent(sheetName).path) {
                VStack(spacing: 12) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding()
                    Button(l10n.string("captures.share_folder")) {
                        shareURLs = [scansDir.appendingPathComponent(sheetName)]
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                Text("No contact sheet generated.")
                    .foregroundColor(.secondary)
                    .padding()
            }
        }
    }

    private var notebookView: some View {
        List(roll.frames) { frame in
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "Frame #%02d — %@", frame.frameNumber, frame.capturedAt.formatted(date: .abbreviated, time: .standard)))
                    .font(.caption.monospaced().bold())
                Text(String(format: "Lens %@ (%.0fmm) | f/%.1f | %.4fs | Dial ISO %.0f | EV100 %.2f | ΔStop %+.2f",
                            frame.lensID, frame.focalLengthMM, frame.apertureVirtual, frame.shutterVirtualSeconds,
                            frame.dialISO, frame.ev100Scene, frame.deltaStop))
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
                HStack(spacing: 8) {
                    if frame.flashFired { Text("⚡Flash").font(.caption2).foregroundColor(.yellow) }
                    if frame.isMultipleExposure { Text("ME(\(frame.rawFileNames.count))").font(.caption2).foregroundColor(.purple) }
                    if frame.backOpenedLightLeakEV > 0 { Text("LightLeak \(String(format: "+%.1fEV", frame.backOpenedLightLeakEV))").font(.caption2).foregroundColor(.red) }
                    if frame.lensCapWasOn { Text("CapOn").font(.caption2).foregroundColor(.red) }
                    if let ms = frame.developDurationMs { Text(String(format: "GPU %.0fms", ms)).font(.caption2).foregroundColor(.cyan) }
                }
            }
        }
    }
}
