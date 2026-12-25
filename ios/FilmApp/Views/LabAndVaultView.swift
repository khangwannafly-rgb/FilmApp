import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =============================================================================
// Phase 4 + Smart Vault Upgrade: Lab & Film Roll Vault UI (SPEC Section 8)
// - Zero-idle-CPU TimelineView countdown (only active while a roll is developing)
// - 2-column ImageIO hardware-cached thumbnail grid (120fps scrolling, tiny RAM)
// - Full-screen pinch-to-zoom Lightbox with toggleable EXIF HUD & on-demand
//   lossless 16-bit TIFF rendering directly from preserved original RAW DNGs
// - Smart Re-Develop sheet allowing Push/Pull/Cross, Print/Scan & B&W Grade changes
// - Full FilmVault Backup / Restore (.zip) for 7-day free Apple ID renewal safety
// =============================================================================

public struct LabAndVaultView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager

    @State private var rollForLabOrder: FilmRoll? = nil
    @State private var shareItems: [Any]? = nil
    @State private var showingImporter = false
    @State private var bannerMessage: String? = nil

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
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: lab.progressFraction)
                                .tint(.orange)
                            Text(lab.currentStatus)
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                        }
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

                // Section 2: Developed Rolls (Vault + Lightbox + Negative Strip + Contact Sheet + Notebook)
                let developed = store.rolls.filter { $0.status == .developed }
                Section(l10n.string("lab.developed_section")) {
                    if developed.isEmpty {
                        Text(l10n.string("lab.no_developed"))
                            .font(.callout)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(developed) { roll in
                            NavigationLink {
                                DevelopedRollDetailView(rollID: roll.id, store: store, lab: lab, l10n: l10n)
                            } label: {
                                developedRollRow(roll)
                            }
                        }
                    }
                }

                // Section 3: Rolls currently loaded inside cameras (strictly NO preview!)
                let loadedRolls = store.rolls.filter { $0.status == .loaded }
                if !loadedRolls.isEmpty {
                    Section(l10n.string("lab.in_camera_section")) {
                        ForEach(loadedRolls) { roll in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(roll.filmDisplayName) (\(roll.currentFrameIndex)/\(roll.totalExposures))")
                                        .font(.subheadline.bold())
                                    Text("\(roll.loadedInBody.rawValue) • \(l10n.string("lab.latent_locked"))")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundColor(.orange.opacity(0.8))
                            }
                        }
                    }
                }

                // Section 4: Vault Backup / Restore (7-day Free Apple ID Protection)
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
            }
            .navigationTitle(l10n.string("tab.lab"))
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
                        MetalFilmEngine.invalidateThumbnailCache()
                        bannerMessage = "\(l10n.string("captures.restore_ok")) (\(count) files)"
                    } catch {
                        bannerMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func developedRollRow(_ roll: FilmRoll) -> some View {
        let scansDir = store.scansDirectory(for: roll.id)
        let firstThumb: UIImage? = roll.frames.first?.developedJPEGName.flatMap {
            MetalFilmEngine.loadCachedThumbnail(at: scansDir.appendingPathComponent($0), maxPixelSize: 160)
        }

        HStack(spacing: 12) {
            if let img = firstThumb {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 54, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.gray.opacity(0.2))
                    .frame(width: 54, height: 40)
                    .overlay(Image(systemName: "film").foregroundColor(.gray))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(roll.filmDisplayName)
                        .font(.subheadline.bold())
                    Spacer()
                    Text("\(roll.frames.count) exp")
                        .font(.caption2.monospaced().bold())
                        .foregroundColor(.orange)
                }
                Text("\(roll.processMode.label) • \(roll.outputMode.rawValue) • \(roll.loadedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func labQueueRow(_ roll: FilmRoll) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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
                // Local TimelineView ticks ONLY while a roll is actively developing (0% idle CPU!)
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let remaining = max(0, (roll.readyAt ?? context.date).timeIntervalSince(context.date))
                    if remaining > 0 {
                        HStack {
                            Image(systemName: "hourglass")
                                .foregroundColor(.cyan)
                            Text(String(format: "%@: %02d:%02d", l10n.string("lab.developing_wait"), Int(remaining) / 60, Int(remaining) % 60))
                                .font(.caption.monospaced().bold())
                                .foregroundColor(.cyan)
                        }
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

// MARK: - Smart Re-Develop Options Sheet (Re-develop from Preserved RAW DNGs with New Process/Output/Grade)

private struct RedevelopOptionsSheet: View {
    let roll: FilmRoll
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager
    let onCompleted: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var processMode: LabProcessMode
    @State private var outputMode: LabOutputMode
    @State private var bwGrade: Double

    private var profile: FilmProfile? { FilmProfileLibrary.shared.profile(for: roll.filmID) }

    init(roll: FilmRoll, store: FilmRollStore, lab: LabProcessor, l10n: LanguageManager, onCompleted: @escaping (Double) -> Void) {
        self.roll = roll
        self.store = store
        self.lab = lab
        self.l10n = l10n
        self.onCompleted = onCompleted
        _processMode = State(initialValue: roll.processMode)
        _outputMode = State(initialValue: roll.outputMode)
        _bwGrade = State(initialValue: roll.bwContrastGrade)
    }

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

                Section {
                    Button {
                        let resolvedOutput: LabOutputMode = (profile?.isSlide == true) ? .scanWarm : outputMode
                        let updatedRoll = store.updateRollLabSettings(
                            rollID: roll.id,
                            processMode: processMode,
                            outputMode: resolvedOutput,
                            bwContrastGrade: bwGrade
                        ) ?? roll
                        dismiss()
                        lab.developRollNow(roll: updatedRoll, store: store) { res in
                            if case .success(let avgMs) = res {
                                onCompleted(avgMs)
                            }
                        }
                    } label: {
                        Text(l10n.string("lab.redevelop_run"))
                            .frame(maxWidth: .infinity)
                            .bold()
                    }
                    .disabled(lab.isProcessing)
                }
            }
            .navigationTitle(l10n.string("lab.redevelop_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Developed Roll Detail (Fast 2-Col Grid, Lightbox, Negative Strip, Contact Sheet, Notebook)

private struct DevelopedRollDetailView: View {
    let rollID: String
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager

    @State private var viewTab: Int = 0 // 0: Scans, 1: Negative Strip, 2: Contact Sheet, 3: Notebook
    @State private var selectedLightboxIndex: Int? = nil
    @State private var showingRedevelopSheet: Bool = false
    @State private var shareURLs: [URL]? = nil
    @State private var alertMessage: String? = nil

    private var roll: FilmRoll? { store.rolls.first { $0.id == rollID } }
    private var scansDir: URL { store.scansDirectory(for: rollID) }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        Group {
            if let roll = roll {
                VStack(spacing: 8) {
                    Picker("View", selection: $viewTab) {
                        Text(l10n.string("lab.tab_scans")).tag(0)
                        Text(l10n.string("lab.tab_negative")).tag(1)
                        Text(l10n.string("lab.tab_contact")).tag(2)
                        Text(l10n.string("lab.tab_notebook")).tag(3)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)

                    if lab.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView(value: lab.progressFraction)
                                .tint(.orange)
                            Text(lab.currentStatus)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                        .padding(.horizontal)
                    }

                    if let msg = alertMessage {
                        Text(msg)
                            .font(.caption.monospaced())
                            .foregroundColor(.green)
                            .padding(.horizontal)
                    }

                    if viewTab == 0 {
                        scansGridView(roll)
                    } else if viewTab == 1 {
                        negativeStripView(roll)
                    } else if viewTab == 2 {
                        contactSheetView(roll)
                    } else {
                        notebookView(roll)
                    }
                }
                .navigationTitle(roll.filmDisplayName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(l10n.string("lab.redevelop")) {
                            showingRedevelopSheet = true
                        }
                        .disabled(lab.isProcessing)
                    }
                }
                .sheet(isPresented: $showingRedevelopSheet) {
                    RedevelopOptionsSheet(roll: roll, store: store, lab: lab, l10n: l10n) { avgMs in
                        alertMessage = String(format: "Re-developed from RAW (avg %.1f ms/frame)", avgMs)
                    }
                    .presentationDetents([.medium])
                }
                .fullScreenCover(isPresented: Binding(
                    get: { selectedLightboxIndex != nil },
                    set: { if !$0 { selectedLightboxIndex = nil } }
                )) {
                    if let idx = selectedLightboxIndex {
                        FrameLightboxView(
                            roll: roll,
                            initialIndex: idx,
                            store: store,
                            lab: lab,
                            l10n: l10n
                        )
                    }
                }
                .sheet(isPresented: Binding(get: { shareURLs != nil }, set: { if !$0 { shareURLs = nil } })) {
                    if let urls = shareURLs { ActivityShareSheet(items: urls) }
                }
            }
        }
    }

    private func scansGridView(_ roll: FilmRoll) -> some View {
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 10) {
                ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, frame in
                    if let name = frame.developedJPEGName {
                        let url = scansDir.appendingPathComponent(name)
                        Button {
                            selectedLightboxIndex = idx
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                if let thumb = MetalFilmEngine.loadCachedThumbnail(at: url, maxPixelSize: 640) {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(height: 126)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                } else {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.gray.opacity(0.2))
                                        .frame(height: 126)
                                }

                                HStack {
                                    Text(String(format: "#%02d", frame.frameNumber))
                                        .font(.caption2.monospaced().bold())
                                        .foregroundColor(.orange)
                                    Text(String(format: "%.0fmm f/%.1f", frame.focalLengthMM, frame.apertureVirtual))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    if frame.isMultipleExposure {
                                        Text("ME")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(.purple)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 16)
        }
    }

    private func negativeStripView(_ roll: FilmRoll) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            LazyHStack(spacing: 4) {
                ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, frame in
                    Button {
                        selectedLightboxIndex = idx
                    } label: {
                        VStack(spacing: 4) {
                            HStack(spacing: 8) {
                                ForEach(0..<6, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 2).fill(Color.black).frame(width: 14, height: 10)
                                }
                            }
                            if let negName = frame.developedNegativeName,
                               let img = MetalFilmEngine.loadCachedThumbnail(at: scansDir.appendingPathComponent(negName), maxPixelSize: 480) {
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
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
    }

    private func contactSheetView(_ roll: FilmRoll) -> some View {
        ScrollView {
            if let sheetName = roll.contactSheetFileName,
               let img = MetalFilmEngine.loadCachedThumbnail(at: scansDir.appendingPathComponent(sheetName), maxPixelSize: 1600) {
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

    private func notebookView(_ roll: FilmRoll) -> some View {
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

// MARK: - Full-Screen Zoomable Lightbox (Pinch-to-Zoom, EXIF HUD, Photos Save, On-Demand 16-bit TIFF)

private struct FrameLightboxView: View {
    let roll: FilmRoll
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var showHUD: Bool = true
    @State private var isExportingTIFF: Bool = false
    @State private var statusMessage: String? = nil
    @State private var shareURLs: [URL]? = nil

    init(roll: FilmRoll, initialIndex: Int, store: FilmRollStore, lab: LabProcessor, l10n: LanguageManager) {
        self.roll = roll
        self.store = store
        self.lab = lab
        self.l10n = l10n
        _currentIndex = State(initialValue: max(0, min(initialIndex, max(0, roll.frames.count - 1))))
    }

    private var frame: LatentFrame? {
        guard roll.frames.indices.contains(currentIndex) else { return nil }
        return roll.frames[currentIndex]
    }

    private var scansDir: URL { store.scansDirectory(for: roll.id) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let frame = frame, let jpgName = frame.developedJPEGName {
                let jpgURL = scansDir.appendingPathComponent(jpgName)
                if let uiImg = MetalFilmEngine.loadCachedThumbnail(at: jpgURL, maxPixelSize: 2400) ?? UIImage(contentsOfFile: jpgURL.path) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoomScale)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    zoomScale = max(1.0, min(5.0, lastZoomScale * value))
                                }
                                .onEnded { _ in
                                    lastZoomScale = zoomScale
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if zoomScale > 1.05 {
                                    zoomScale = 1.0
                                    lastZoomScale = 1.0
                                } else {
                                    zoomScale = 2.5
                                    lastZoomScale = 2.5
                                }
                            }
                        }
                        .onTapGesture(count: 1) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showHUD.toggle()
                            }
                        }
                }
            }

            if showHUD, let frame = frame {
                VStack {
                    // Top Bar: Frame index, Prev/Next, Close
                    HStack {
                        Text(String(format: "%@  #%02d/%02d", roll.filmDisplayName, frame.frameNumber, roll.frames.count))
                            .font(.caption.monospaced().bold())
                            .foregroundColor(.white)
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                    .padding()
                    .background(Color.black.opacity(0.65))

                    if let status = statusMessage {
                        Text(status)
                            .font(.caption.monospaced().bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.8))
                            .foregroundColor(.green)
                            .clipShape(Capsule())
                            .padding(.top, 4)
                    }

                    Spacer()

                    // Bottom EXIF HUD + Prev/Next + Export Actions
                    VStack(spacing: 10) {
                        HStack {
                            Button {
                                stepFrame(-1)
                            } label: {
                                Image(systemName: "chevron.left.circle.fill")
                                    .font(.title2)
                                    .foregroundColor(currentIndex > 0 ? .white : .gray.opacity(0.4))
                            }
                            .disabled(currentIndex <= 0)

                            Spacer()

                            VStack(spacing: 3) {
                                Text(String(format: "%.0fmm • f/%.1f • %@ • ISO %.0f • %+.1f EV",
                                            frame.focalLengthMM,
                                            frame.apertureVirtual,
                                            formatShutter(frame.shutterVirtualSeconds),
                                            frame.dialISO,
                                            frame.deltaStop))
                                    .font(.caption2.monospaced().bold())
                                    .foregroundColor(.orange)
                                Text(l10n.string("lab.tap_zoom_hint"))
                                    .font(.system(size: 10))
                                    .foregroundColor(.gray)
                            }

                            Spacer()

                            Button {
                                stepFrame(1)
                            } label: {
                                Image(systemName: "chevron.right.circle.fill")
                                    .font(.title2)
                                    .foregroundColor(currentIndex < roll.frames.count - 1 ? .white : .gray.opacity(0.4))
                            }
                            .disabled(currentIndex >= roll.frames.count - 1)
                        }

                        // Action Buttons: Save Photos | Share JPEG | On-Demand 16-bit TIFF
                        HStack(spacing: 10) {
                            if let jpgName = frame.developedJPEGName {
                                let jpgURL = scansDir.appendingPathComponent(jpgName)
                                Button {
                                    LabProcessor.saveImageToPhotosLibrary(fileURL: jpgURL) { r in
                                        statusMessage = (try? r.get()) != nil ? l10n.string("lab.saved_photos") : l10n.string("lab.save_failed")
                                    }
                                } label: {
                                    Label("Photos", systemImage: "square.and.arrow.down")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(Color.white.opacity(0.16))
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }

                                Button {
                                    shareURLs = [jpgURL]
                                } label: {
                                    Label("JPEG", systemImage: "square.and.arrow.up")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(Color.white.opacity(0.16))
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }

                            Button {
                                exportTIFF16(frame: frame)
                            } label: {
                                HStack(spacing: 5) {
                                    if isExportingTIFF {
                                        ProgressView().tint(.black)
                                    } else {
                                        Image(systemName: "doc.richtext")
                                    }
                                    Text(isExportingTIFF ? l10n.string("lab.generating_tiff16") : "TIFF 16-bit")
                                        .lineLimit(1)
                                }
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(Color.orange)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .disabled(isExportingTIFF)
                        }
                    }
                    .padding()
                    .background(Color.black.opacity(0.75))
                }
            }
        }
        .sheet(isPresented: Binding(get: { shareURLs != nil }, set: { if !$0 { shareURLs = nil } })) {
            if let urls = shareURLs { ActivityShareSheet(items: urls) }
        }
    }

    private func stepFrame(_ delta: Int) {
        let next = max(0, min(roll.frames.count - 1, currentIndex + delta))
        if next != currentIndex {
            currentIndex = next
            zoomScale = 1.0
            lastZoomScale = 1.0
            statusMessage = nil
        }
    }

    private func exportTIFF16(frame: LatentFrame) {
        isExportingTIFF = true
        statusMessage = l10n.string("lab.generating_tiff16")
        lab.exportTIFF16OnDemand(roll: roll, frame: frame, store: store) { res in
            isExportingTIFF = false
            switch res {
            case .success(let url):
                statusMessage = "TIFF 16-bit ✓ (\(url.lastPathComponent))"
                shareURLs = [url]
            case .failure(let err):
                statusMessage = err.localizedDescription
            }
        }
    }

    private func formatShutter(_ t: Double) -> String {
        if t >= 0.5 { return String(format: "%.1fs", t) }
        return "1/\(max(1, Int(round(1.0 / t))))"
    }
}
