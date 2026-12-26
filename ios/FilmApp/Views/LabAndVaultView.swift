import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =============================================================================
// Modern Dark Lab & Film Vault 2.0 + Lightbox 2.0 (SPEC Section 8 + v7 Upgrade)
// - Cohesive dark obsidian canvas (#08080A) + .modernGlass cards + #F59E0B accent
// - Clean 3-tab app integration: Self-Test & Diagnostics accessible from top bar
// - Search & filter bar (All / Color / Slide / B&W / Starred) + Roll Title & Notes
// - Starred ★ frame picking on Grid, Contact Sheet & Lightbox + batch Photos save
// - Lightbox 2.0: 120Hz horizontal swipe paging, pinch-to-zoom + drag-to-pan,
//   instant Positive <-> Negative comparison, 5x Optical Grain Loupe, inline Notes
// - Negative Strip Light Table with interactive 5x Optical Loupe
// - Smart Re-Develop from preserved RAW DNGs + Full FilmVault Backup/Restore (.zip)
// =============================================================================

private enum VaultFilterChip: String, CaseIterable, Identifiable {
    case all = "ALL"
    case color = "COLOR"
    case slide = "SLIDE"
    case bw = "BW"
    case starred = "STARRED"

    var id: String { rawValue }
}

public struct LabAndVaultView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager
    private let probeCamera: CameraCaptureManager?
    private let logger: AppLogger

    @State private var rollForLabOrder: FilmRoll? = nil
    @State private var rollForEditMeta: FilmRoll? = nil
    @State private var shareItems: [Any]? = nil
    @State private var showingImporter = false
    @State private var showingSelfTest = false
    @State private var showingDiagnostics = false
    @State private var bannerMessage: String? = nil
    @State private var searchText: String = ""
    @State private var activeFilter: VaultFilterChip = .all

    private let audio = MechanicalAudioHaptics.shared

    public init(
        store: FilmRollStore,
        lab: LabProcessor,
        l10n: LanguageManager,
        probeCamera: CameraCaptureManager? = nil,
        logger: AppLogger = .shared
    ) {
        self.store = store
        self.lab = lab
        self.l10n = l10n
        self.probeCamera = probeCamera
        self.logger = logger
    }

    private var readyForLab: [FilmRoll] {
        store.rolls.filter { $0.status == .rewound || $0.status == .developing }
    }

    private var loadedRolls: [FilmRoll] {
        store.rolls.filter { $0.status == .loaded }
    }

    private var filteredDevelopedRolls: [FilmRoll] {
        let base = store.rolls.filter { $0.status == .developed }
        return base.filter { roll in
            let profile = FilmProfileLibrary.shared.profile(for: roll.filmID)
            let matchesChip: Bool
            switch activeFilter {
            case .all:
                matchesChip = true
            case .color:
                matchesChip = (profile?.isColorNegative ?? true)
            case .slide:
                matchesChip = (profile?.isSlide ?? false)
            case .bw:
                matchesChip = (profile?.isBW ?? false)
            case .starred:
                matchesChip = roll.starredCount > 0
            }
            guard matchesChip else { return false }

            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            if roll.displayTitle.lowercased().contains(q) { return true }
            if roll.filmDisplayName.lowercased().contains(q) { return true }
            if (roll.rollNotes ?? "").lowercased().contains(q) { return true }
            if roll.frames.contains(where: {
                $0.lensID.lowercased().contains(q)
                || ($0.opticalFilterID ?? "").lowercased().contains(q)
                || ($0.frameNote ?? "").lowercased().contains(q)
            }) { return true }
            return false
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let banner = bannerMessage ?? lab.lastError {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(ModernCameraTheme.accent)
                            Text(banner)
                                .font(.caption.monospaced())
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                bannerMessage = nil
                                lab.lastError = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.bold())
                                    .foregroundColor(ModernCameraTheme.textSecondary)
                            }
                        }
                        .padding(12)
                        .modernGlass(cornerRadius: 14, strong: true)
                    }

                    // Active Metal GPU Develop Progress Card
                    if lab.isProcessing {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label("METAL GPU LAB", systemImage: "cpu")
                                    .font(.caption.monospaced().bold())
                                    .foregroundColor(ModernCameraTheme.accent)
                                Spacer()
                                Text(String(format: "%.0f%%", lab.progressFraction * 100))
                                    .font(.caption.monospaced().bold())
                                    .monospacedDigit()
                                    .foregroundColor(.white)
                            }
                            ProgressView(value: lab.progressFraction)
                                .tint(ModernCameraTheme.accent)
                            Text(lab.currentStatus)
                                .font(.caption2.monospaced())
                                .foregroundColor(ModernCameraTheme.textSecondary)
                        }
                        .padding(14)
                        .modernGlass(cornerRadius: 18, strong: true)
                    }

                    // Section 1: Lab Queue (Rewound / Developing)
                    if !readyForLab.isEmpty {
                        sectionHeader(l10n.string("lab.queue_section"), count: readyForLab.count)
                        VStack(spacing: 10) {
                            ForEach(readyForLab) { roll in
                                labQueueCard(roll)
                            }
                        }
                    }

                    // Section 2: Rolls Currently Loaded in Cameras (Latent — strictly NO preview)
                    if !loadedRolls.isEmpty {
                        sectionHeader(l10n.string("lab.in_camera_section"), count: loadedRolls.count)
                        VStack(spacing: 8) {
                            ForEach(loadedRolls) { roll in
                                HStack(spacing: 12) {
                                    canisterStrip(for: roll.filmID)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(roll.displayTitle)
                                            .font(.subheadline.bold())
                                            .foregroundColor(.white)
                                        Text("\(roll.filmDisplayName) • \(roll.currentFrameIndex)/\(roll.totalExposures) • \(roll.loadedInBody.rawValue)")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(ModernCameraTheme.textSecondary)
                                        Text(l10n.string("lab.latent_locked"))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(ModernCameraTheme.textMuted)
                                    }
                                    Spacer()
                                    Image(systemName: "lock.fill")
                                        .font(.caption)
                                        .foregroundColor(ModernCameraTheme.accent.opacity(0.85))
                                }
                                .padding(12)
                                .modernGlass(cornerRadius: 16)
                            }
                        }
                    }

                    // Section 3: Developed Rolls Vault + Search + Filter Chips
                    sectionHeader(l10n.string("lab.developed_section"), count: filteredDevelopedRolls.count)

                    vaultSearchAndFilters

                    if filteredDevelopedRolls.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "film.stack")
                                .font(.title2)
                                .foregroundColor(ModernCameraTheme.textMuted)
                            Text(searchText.isEmpty && activeFilter == .all ? l10n.string("lab.no_developed") : l10n.string("vault.no_matches"))
                                .font(.callout)
                                .foregroundColor(ModernCameraTheme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .modernGlass(cornerRadius: 18)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(filteredDevelopedRolls) { roll in
                                NavigationLink {
                                    DevelopedRollDetailView(rollID: roll.id, store: store, lab: lab, l10n: l10n)
                                } label: {
                                    developedRollCard(roll)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Section 4: Vault Backup & Restore (7-day Free Apple ID Protection)
                    sectionHeader(l10n.string("vault.backup_section"), count: nil)
                    HStack(spacing: 10) {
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
                                .font(.caption.bold())
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(ModernCameraTheme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        Button {
                            showingImporter = true
                        } label: {
                            Label(l10n.string("vault.import_all"), systemImage: "square.and.arrow.down")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .modernGlass(cornerRadius: 14)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(ModernCameraTheme.canvas.ignoresSafeArea())
            .navigationTitle(l10n.string("tab.lab"))
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showingSelfTest = true
                    } label: {
                        Image(systemName: "checkmark.seal")
                            .foregroundColor(ModernCameraTheme.accent)
                    }
                    .accessibilityLabel(l10n.string("tab.selftest"))

                    Button {
                        showingDiagnostics = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundColor(.white)
                    }
                    .accessibilityLabel(l10n.string("tab.diagnostics"))
                }
            }
            .sheet(item: $rollForLabOrder) { roll in
                LabOrderSheet(roll: roll, store: store, l10n: l10n)
            }
            .sheet(item: $rollForEditMeta) { roll in
                EditRollMetadataSheet(roll: roll, store: store, l10n: l10n)
                    .presentationDetents([.medium])
            }
            .sheet(isPresented: $showingSelfTest) {
                CalibrationAndSelfTestView(store: store, l10n: l10n)
            }
            .sheet(isPresented: $showingDiagnostics) {
                DiagnosticsView(camera: probeCamera ?? CameraCaptureManager(), logger: logger, l10n: l10n)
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
        .preferredColorScheme(.dark)
    }

    private func sectionHeader(_ title: String, count: Int?) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(ModernCameraTheme.textSecondary)
            if let c = count {
                Text("\(c)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(ModernCameraTheme.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(ModernCameraTheme.accent.opacity(0.16))
                    .clipShape(Capsule())
            }
            Spacer()
        }
        .padding(.top, 4)
    }

    private var vaultSearchAndFilters: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(ModernCameraTheme.textMuted)
                TextField(l10n.string("vault.search_placeholder"), text: $searchText)
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(ModernCameraTheme.textMuted)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .modernGlass(cornerRadius: 14)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(VaultFilterChip.allCases) { chip in
                        let active = activeFilter == chip
                        Button {
                            audio.play(.apertureClick)
                            activeFilter = chip
                        } label: {
                            Text(labelForChip(chip))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(active ? .black : .white.opacity(0.85))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(active ? ModernCameraTheme.accent : Color.white.opacity(0.08))
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private func labelForChip(_ chip: VaultFilterChip) -> String {
        switch chip {
        case .all: return l10n.string("vault.filter_all")
        case .color: return l10n.string("vault.filter_color")
        case .slide: return l10n.string("vault.filter_slide")
        case .bw: return l10n.string("vault.filter_bw")
        case .starred: return "★ " + l10n.string("vault.filter_starred")
        }
    }

    private func canisterStrip(for filmID: String) -> some View {
        let profile = FilmProfileLibrary.shared.profile(for: filmID)
        let color: Color
        if profile?.isBW == true {
            color = Color.white.opacity(0.65)
        } else if profile?.isSlide == true {
            color = Color(red: 0.25, green: 0.65, blue: 0.95)
        } else if profile?.isECN2 == true {
            color = Color(red: 0.90, green: 0.35, blue: 0.22)
        } else {
            color = ModernCameraTheme.accent
        }
        return RoundedRectangle(cornerRadius: 3)
            .fill(color)
            .frame(width: 4, height: 48)
    }

    @ViewBuilder
    private func developedRollCard(_ roll: FilmRoll) -> some View {
        let scansDir = store.scansDirectory(for: roll.id)
        let firstThumb: UIImage? = roll.frames.first?.developedJPEGName.flatMap {
            MetalFilmEngine.loadCachedThumbnail(at: scansDir.appendingPathComponent($0), maxPixelSize: 220)
        }

        HStack(spacing: 12) {
            canisterStrip(for: roll.filmID)

            if let img = firstThumb {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 68, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 68, height: 50)
                    .overlay(Image(systemName: "film").foregroundColor(ModernCameraTheme.textMuted))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(roll.displayTitle)
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    if roll.starredCount > 0 {
                        Label("\(roll.starredCount)", systemImage: "star.fill")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.accent)
                    }
                    Text("\(roll.frames.count) exp")
                        .font(.caption2.monospaced().bold())
                        .foregroundColor(ModernCameraTheme.textSecondary)
                }

                Text("\(roll.filmDisplayName) • \(roll.processMode.label) • \(roll.outputMode.rawValue)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(ModernCameraTheme.textSecondary)
                    .lineLimit(1)

                if let notes = roll.rollNotes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption2)
                        .foregroundColor(ModernCameraTheme.textMuted)
                        .lineLimit(1)
                } else {
                    Text(roll.loadedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(ModernCameraTheme.textMuted)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption2.bold())
                .foregroundColor(ModernCameraTheme.textMuted)
        }
        .padding(12)
        .modernGlass(cornerRadius: 16)
        .contextMenu {
            Button {
                rollForEditMeta = roll
            } label: {
                Label(l10n.string("vault.edit_roll"), systemImage: "pencil")
            }
        }
    }

    @ViewBuilder
    private func labQueueCard(_ roll: FilmRoll) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                canisterStrip(for: roll.filmID)
                VStack(alignment: .leading, spacing: 2) {
                    Text(roll.displayTitle)
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Text("\(roll.filmDisplayName) • \(roll.frames.count) exp")
                        .font(.caption2.monospaced())
                        .foregroundColor(ModernCameraTheme.textSecondary)
                }
                Spacer()
                Text(roll.status.rawValue.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(ModernCameraTheme.accent.opacity(0.18))
                    .foregroundColor(ModernCameraTheme.accent)
                    .clipShape(Capsule())
            }

            if roll.status == .rewound {
                Button {
                    rollForLabOrder = roll
                } label: {
                    Text(l10n.string("lab.send_to_lab"))
                        .font(.caption.bold())
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(ModernCameraTheme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            } else if roll.status == .developing {
                // Local TimelineView ticks ONLY while a roll is actively developing (0% idle CPU!)
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let remaining = max(0, (roll.readyAt ?? context.date).timeIntervalSince(context.date))
                    if remaining > 0 {
                        HStack(spacing: 8) {
                            Image(systemName: "hourglass")
                                .foregroundColor(ModernCameraTheme.accent)
                            Text(String(format: "%@: %02d:%02d", l10n.string("lab.developing_wait"), Int(remaining) / 60, Int(remaining) % 60))
                                .font(.caption.monospaced().bold())
                                .monospacedDigit()
                                .foregroundColor(ModernCameraTheme.accent)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Button {
                            lab.developRollNow(roll: roll, store: store) { res in
                                if case .success(let avgMs) = res {
                                    bannerMessage = String(format: "Developed! Avg Metal GPU time: %.1f ms/frame", avgMs)
                                }
                            }
                        } label: {
                            Text(l10n.string("lab.pickup_develop"))
                                .font(.caption.bold())
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(ModernCameraTheme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(lab.isProcessing)
                    }
                }
            }
        }
        .padding(14)
        .modernGlass(cornerRadius: 18, strong: true)
    }
}

// MARK: - Edit Roll Title & Notes Sheet

private struct EditRollMetadataSheet: View {
    let roll: FilmRoll
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var titleText: String
    @State private var notesText: String

    init(roll: FilmRoll, store: FilmRollStore, l10n: LanguageManager) {
        self.roll = roll
        self.store = store
        self.l10n = l10n
        _titleText = State(initialValue: roll.customTitle ?? "")
        _notesText = State(initialValue: roll.rollNotes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(l10n.string("vault.roll_title_field")) {
                    TextField(roll.filmDisplayName, text: $titleText)
                }
                Section(l10n.string("vault.roll_notes_field")) {
                    TextField(l10n.string("vault.roll_notes_placeholder"), text: $notesText, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
            .navigationTitle(l10n.string("vault.edit_roll"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.string("vault.save")) {
                        store.updateRollMetadata(rollID: roll.id, customTitle: titleText, notes: notesText)
                        dismiss()
                    }
                    .bold()
                }
            }
        }
    }
}

// MARK: - Edit Per-Frame Note Sheet

private struct EditFrameNoteSheet: View {
    let rollID: String
    let frame: LatentFrame
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var noteText: String

    init(rollID: String, frame: LatentFrame, store: FilmRollStore, l10n: LanguageManager) {
        self.rollID = rollID
        self.frame = frame
        self.store = store
        self.l10n = l10n
        _noteText = State(initialValue: frame.frameNote ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(String(format: "#%02d • %.0fmm f/%.1f", frame.frameNumber, frame.focalLengthMM, frame.apertureVirtual)) {
                    TextField(l10n.string("vault.frame_note_placeholder"), text: $noteText, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
            .navigationTitle(l10n.string("vault.edit_frame_note"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.string("vault.save")) {
                        store.updateFrameNote(rollID: rollID, frameID: frame.id, note: noteText)
                        dismiss()
                    }
                    .bold()
                }
            }
        }
    }
}

// MARK: - Lab Order Sheet (Modern Dark Process Mode, Output, B&W Grade, Wait Time)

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
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
            .navigationTitle(l10n.string("lab.order_title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
            }
        }
    }
}

// MARK: - Smart Re-Develop Options Sheet (Re-develop from Preserved RAW DNGs)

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
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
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

// MARK: - Developed Roll Detail (Dark Modern Grid, ★ Picks, Light-Table Loupe 5x, Contact Sheet, Notebook)

private struct DevelopedRollDetailView: View {
    let rollID: String
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var viewTab: Int = 0 // 0: Scans, 1: Negative Strip, 2: Contact Sheet, 3: Notebook
    @State private var showStarredOnly: Bool = false
    @State private var negLoupeEnabled: Bool = false
    @State private var selectedLightboxIndex: Int? = nil
    @State private var frameForNoteEdit: LatentFrame? = nil
    @State private var showingEditRollMeta: Bool = false
    @State private var showingRedevelopSheet: Bool = false
    @State private var showingDeleteConfirm: Bool = false
    @State private var shareURLs: [URL]? = nil
    @State private var alertMessage: String? = nil

    private let audio = MechanicalAudioHaptics.shared

    private var roll: FilmRoll? { store.rolls.first { $0.id == rollID } }
    private var scansDir: URL { store.scansDirectory(for: rollID) }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        Group {
            if let roll = roll {
                VStack(spacing: 10) {
                    // Roll Summary Header Card (Custom Name, Film Info, Notes, Quick Edit)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(roll.displayTitle)
                                    .font(.headline.bold())
                                    .foregroundColor(.white)
                                Text("\(roll.filmDisplayName) • \(roll.processMode.label) • \(roll.outputMode.rawValue) • \(roll.frames.count) exp")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(ModernCameraTheme.textSecondary)
                            }
                            Spacer()
                            Button {
                                showingEditRollMeta = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.caption.bold())
                                    .foregroundColor(ModernCameraTheme.accent)
                                    .frame(width: 30, height: 30)
                                    .background(Color.white.opacity(0.09))
                                    .clipShape(Circle())
                            }
                        }

                        if let notes = roll.rollNotes, !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundColor(ModernCameraTheme.textSecondary)
                        }
                    }
                    .padding(12)
                    .modernGlass(cornerRadius: 16)
                    .padding(.horizontal, 12)

                    // Segmented View Switcher
                    Picker("View", selection: $viewTab) {
                        Text(l10n.string("lab.tab_scans")).tag(0)
                        Text(l10n.string("lab.tab_negative")).tag(1)
                        Text(l10n.string("lab.tab_contact")).tag(2)
                        Text(l10n.string("lab.tab_notebook")).tag(3)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)

                    if lab.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView(value: lab.progressFraction)
                                .tint(ModernCameraTheme.accent)
                            Text(lab.currentStatus)
                                .font(.caption2.monospaced())
                                .foregroundColor(ModernCameraTheme.textSecondary)
                        }
                        .padding(.horizontal, 12)
                    }

                    if let msg = alertMessage {
                        Text(msg)
                            .font(.caption.monospaced().bold())
                            .foregroundColor(ModernCameraTheme.accent)
                            .padding(.horizontal, 12)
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
                .background(ModernCameraTheme.canvas.ignoresSafeArea())
                .navigationTitle(roll.displayTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button(l10n.string("lab.redevelop")) {
                            showingRedevelopSheet = true
                        }
                        .font(.caption.bold())
                        .disabled(lab.isProcessing)

                        Menu {
                            Button {
                                showingEditRollMeta = true
                            } label: {
                                Label(l10n.string("vault.edit_roll"), systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                showingDeleteConfirm = true
                            } label: {
                                Label(l10n.string("vault.delete_roll"), systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundColor(.white)
                        }
                    }
                }
                .sheet(isPresented: $showingEditRollMeta) {
                    EditRollMetadataSheet(roll: roll, store: store, l10n: l10n)
                        .presentationDetents([.medium])
                }
                .sheet(item: $frameForNoteEdit) { fr in
                    EditFrameNoteSheet(rollID: roll.id, frame: fr, store: store, l10n: l10n)
                        .presentationDetents([.medium])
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
                            rollID: roll.id,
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
                .alert(l10n.string("vault.delete_roll_title"), isPresented: $showingDeleteConfirm) {
                    Button(l10n.string("captures.cancel"), role: .cancel) {}
                    Button(l10n.string("vault.delete_roll"), role: .destructive) {
                        store.deleteRoll(rollID: roll.id)
                        dismiss()
                    }
                } message: {
                    Text(l10n.string("vault.delete_roll_msg"))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func scansGridView(_ roll: FilmRoll) -> some View {
        let indexedFrames: [(Int, LatentFrame)] = roll.frames.enumerated().compactMap { idx, fr in
            if showStarredOnly && !fr.starred { return nil }
            return (idx, fr)
        }

        return VStack(spacing: 8) {
            // Star Filter & Batch Export Bar
            HStack(spacing: 8) {
                Button {
                    audio.play(.apertureClick)
                    showStarredOnly.toggle()
                } label: {
                    Label(
                        showStarredOnly
                            ? "\(l10n.string("vault.only_starred")) (\(roll.starredCount))"
                            : "\(l10n.string("vault.filter_all")) (\(roll.frames.count)) • ★ \(roll.starredCount)",
                        systemImage: showStarredOnly ? "star.fill" : "star"
                    )
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(showStarredOnly ? .black : ModernCameraTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(showStarredOnly ? ModernCameraTheme.accent : Color.white.opacity(0.08))
                    .clipShape(Capsule())
                }

                Spacer()

                if roll.starredCount > 0 {
                    Button {
                        exportStarredFramesToPhotos(roll)
                    } label: {
                        Label(String(format: l10n.string("vault.export_starred_photos"), roll.starredCount), systemImage: "square.and.arrow.down.on.square")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(ModernCameraTheme.accent)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)

            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 10) {
                    ForEach(indexedFrames, id: \.1.id) { idx, frame in
                        if let name = frame.developedJPEGName {
                            let url = scansDir.appendingPathComponent(name)
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack(alignment: .topTrailing) {
                                    Button {
                                        selectedLightboxIndex = idx
                                    } label: {
                                        if let thumb = MetalFilmEngine.loadCachedThumbnail(at: url, maxPixelSize: 640) {
                                            Image(uiImage: thumb)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(height: 126)
                                                .clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        } else {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                                .frame(height: 126)
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        audio.play(.focusSnapTick)
                                        store.toggleFrameStar(rollID: roll.id, frameID: frame.id)
                                    } label: {
                                        Image(systemName: frame.starred ? "star.fill" : "star")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(frame.starred ? ModernCameraTheme.accent : .white.opacity(0.85))
                                            .padding(6)
                                            .background(Color.black.opacity(0.55))
                                            .clipShape(Circle())
                                    }
                                    .padding(6)
                                }

                                HStack(spacing: 4) {
                                    Text(String(format: "#%02d", frame.frameNumber))
                                        .font(.caption2.monospaced().bold())
                                        .foregroundColor(ModernCameraTheme.accent)
                                    Text(String(format: "%.0fmm f/%.1f", frame.focalLengthMM, frame.apertureVirtual))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(ModernCameraTheme.textSecondary)
                                    Spacer()
                                    if let fltID = frame.opticalFilterID, let flt = OpticalFilterLibrary.shared.filter(for: fltID) {
                                        Text(flt.code)
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(ModernCameraTheme.accent.opacity(0.18))
                                            .foregroundColor(ModernCameraTheme.accent)
                                            .clipShape(Capsule())
                                    }
                                    if frame.isMultipleExposure {
                                        Text("ME")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(ModernCameraTheme.accent)
                                    }
                                }
                            }
                            .padding(6)
                            .modernGlass(cornerRadius: 14)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
        }
    }

    private func negativeStripView(_ roll: FilmRoll) -> some View {
        VStack(spacing: 10) {
            HStack {
                Label(l10n.string("vault.light_table_hint"), systemImage: "sun.max.fill")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(ModernCameraTheme.textSecondary)
                Spacer()
                Button {
                    audio.play(.apertureClick)
                    negLoupeEnabled.toggle()
                } label: {
                    Label(l10n.string("vault.loupe_5x"), systemImage: "magnifyingglass.circle.fill")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(negLoupeEnabled ? .black : ModernCameraTheme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(negLoupeEnabled ? ModernCameraTheme.accent : Color.white.opacity(0.08))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)

            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(spacing: 4) {
                    ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, frame in
                        VStack(spacing: 4) {
                            HStack(spacing: 8) {
                                ForEach(0..<6, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.92)).frame(width: 14, height: 10)
                                }
                            }
                            if let negName = frame.developedNegativeName,
                               let img = MetalFilmEngine.loadCachedThumbnail(at: scansDir.appendingPathComponent(negName), maxPixelSize: 900) {
                                LoupeInspectableImageView(
                                    image: img,
                                    loupeActive: negLoupeEnabled,
                                    onTapWithoutLoupe: { selectedLightboxIndex = idx }
                                )
                                .frame(width: 280, height: 186)
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                            }
                            HStack {
                                Text(String(format: "◀ %02dA  %@", frame.frameNumber, roll.filmDisplayName.uppercased()))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(ModernCameraTheme.accent)
                                Spacer()
                                if frame.starred {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundColor(ModernCameraTheme.accent)
                                }
                            }
                            HStack(spacing: 8) {
                                ForEach(0..<6, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.92)).frame(width: 14, height: 10)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color(red: 0.14, green: 0.08, blue: 0.05))
                    }
                }
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(white: 0.95).opacity(0.10))
                )
                .padding(.horizontal, 12)
            }
            Spacer()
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
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 12)

                    // Quick Contact-Sheet ★ Pick Strip
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.string("vault.contact_pick_hint"))
                            .font(.caption2.monospaced())
                            .foregroundColor(ModernCameraTheme.textSecondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, fr in
                                    Button {
                                        audio.play(.focusSnapTick)
                                        store.toggleFrameStar(rollID: roll.id, frameID: fr.id)
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(String(format: "%02d", fr.frameNumber))
                                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            Image(systemName: fr.starred ? "star.fill" : "star")
                                                .font(.system(size: 9))
                                        }
                                        .foregroundColor(fr.starred ? .black : .white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(fr.starred ? ModernCameraTheme.accent : Color.white.opacity(0.10))
                                        .clipShape(Capsule())
                                    }
                                    .simultaneousGesture(LongPressGesture().onEnded { _ in
                                        selectedLightboxIndex = idx
                                    })
                                }
                            }
                        }
                    }
                    .padding(12)
                    .modernGlass(cornerRadius: 14)
                    .padding(.horizontal, 12)

                    HStack(spacing: 10) {
                        Button {
                            LabProcessor.saveImageToPhotosLibrary(fileURL: scansDir.appendingPathComponent(sheetName)) { r in
                                alertMessage = (try? r.get()) != nil ? l10n.string("lab.saved_photos") : l10n.string("lab.save_failed")
                            }
                        } label: {
                            Label("Photos", systemImage: "square.and.arrow.down")
                                .font(.caption.bold())
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(ModernCameraTheme.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        Button {
                            shareURLs = [scansDir.appendingPathComponent(sheetName)]
                        } label: {
                            Label(l10n.string("captures.share_folder"), systemImage: "square.and.arrow.up")
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .modernGlass(cornerRadius: 12)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.bottom, 20)
            } else {
                Text("No contact sheet generated.")
                    .foregroundColor(ModernCameraTheme.textSecondary)
                    .padding()
            }
        }
    }

    private func notebookView(_ roll: FilmRoll) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, frame in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button {
                                selectedLightboxIndex = idx
                            } label: {
                                Text(String(format: "#%02d — %@", frame.frameNumber, frame.capturedAt.formatted(date: .abbreviated, time: .shortened)))
                                    .font(.caption.monospaced().bold())
                                    .foregroundColor(.white)
                            }
                            Spacer()
                            Button {
                                audio.play(.focusSnapTick)
                                store.toggleFrameStar(rollID: roll.id, frameID: frame.id)
                            } label: {
                                Image(systemName: frame.starred ? "star.fill" : "star")
                                    .font(.caption)
                                    .foregroundColor(frame.starred ? ModernCameraTheme.accent : ModernCameraTheme.textMuted)
                            }
                            Button {
                                frameForNoteEdit = frame
                            } label: {
                                Image(systemName: "note.text.badge.plus")
                                    .font(.caption)
                                    .foregroundColor(ModernCameraTheme.accent)
                            }
                        }

                        Text(String(format: "%@ (%.0fmm) • f/%.1f • %.4fs • ISO %.0f • EV %.1f • Δ%+.1f",
                                    frame.lensID, frame.focalLengthMM, frame.apertureVirtual, frame.shutterVirtualSeconds,
                                    frame.dialISO, frame.ev100Scene, frame.deltaStop))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.textSecondary)

                        HStack(spacing: 6) {
                            if let fltID = frame.opticalFilterID, let flt = OpticalFilterLibrary.shared.filter(for: fltID) {
                                notebookTag(flt.code, accent: true)
                            }
                            if let m = frame.meteringMode, !m.isEmpty {
                                notebookTag(m, accent: false)
                            }
                            if frame.flashFired { notebookTag("⚡FLASH", accent: true) }
                            if frame.isMultipleExposure { notebookTag("ME(\(frame.rawFileNames.count))", accent: true) }
                            if frame.backOpenedLightLeakEV > 0 { notebookTag(String(format: "LEAK +%.1fEV", frame.backOpenedLightLeakEV), accent: true) }
                            if frame.lensCapWasOn { notebookTag("CAP ON", accent: true) }
                            if let ms = frame.developDurationMs { notebookTag(String(format: "GPU %.0fms", ms), accent: false) }
                        }

                        if let note = frame.frameNote, !note.isEmpty {
                            Text(note)
                                .font(.caption)
                                .foregroundColor(.white.opacity(0.9))
                                .padding(.top, 2)
                        }
                    }
                    .padding(12)
                    .modernGlass(cornerRadius: 14)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
    }

    private func notebookTag(_ text: String, accent: Bool) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundColor(accent ? ModernCameraTheme.accent : ModernCameraTheme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(accent ? ModernCameraTheme.accent.opacity(0.16) : Color.white.opacity(0.08))
            .clipShape(Capsule())
    }

    private func exportStarredFramesToPhotos(_ roll: FilmRoll) {
        let urls: [URL] = roll.starredFrames.compactMap { fr in
            fr.developedJPEGName.map { scansDir.appendingPathComponent($0) }
        }
        LabProcessor.saveImagesToPhotosLibrary(fileURLs: urls) { res in
            switch res {
            case .success(let count):
                alertMessage = String(format: l10n.string("vault.exported_starred_ok"), count)
            case .failure(let err):
                alertMessage = err.localizedDescription
            }
        }
    }
}

// MARK: - Interactive 5x Optical Loupe Image View (Negative Light Table & Lightbox)

private struct LoupeInspectableImageView: View {
    let image: UIImage
    let loupeActive: Bool
    let onTapWithoutLoupe: () -> Void

    @State private var touchPoint: CGPoint? = nil

    var body: some View {
        GeometryReader { geo in
            let fitRect = fittedImageRect(imageSize: image.size, in: geo.size)
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geo.size.width, height: geo.size.height)

                if loupeActive {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    touchPoint = val.location
                                }
                                .onEnded { _ in
                                    touchPoint = nil
                                }
                        )
                } else {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { onTapWithoutLoupe() }
                }

                if loupeActive, let pt = touchPoint, fitRect.width > 1, fitRect.height > 1 {
                    let nx = max(0.0, min(1.0, (pt.x - fitRect.minX) / fitRect.width))
                    let ny = max(0.0, min(1.0, (pt.y - fitRect.minY) / fitRect.height))
                    let mag: CGFloat = 4.8
                    let loupeSize: CGFloat = 132
                    let cx = max(loupeSize * 0.55, min(geo.size.width - loupeSize * 0.55, pt.x))
                    let cy = max(loupeSize * 0.55, pt.y - 84)

                    ZStack {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: fitRect.width * mag, height: fitRect.height * mag)
                            .offset(
                                x: -(nx - 0.5) * fitRect.width * mag,
                                y: -(ny - 0.5) * fitRect.height * mag
                            )
                            .frame(width: loupeSize, height: loupeSize)
                            .clipShape(Circle())

                        Circle()
                            .strokeBorder(ModernCameraTheme.accent, lineWidth: 2.2)
                            .frame(width: loupeSize, height: loupeSize)

                        // Subtle optical loupe crosshair
                        Rectangle().fill(ModernCameraTheme.accent.opacity(0.65)).frame(width: 14, height: 1)
                        Rectangle().fill(ModernCameraTheme.accent.opacity(0.65)).frame(width: 1, height: 14)

                        VStack {
                            Spacer()
                            Text("5×")
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .foregroundColor(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(ModernCameraTheme.accent)
                                .clipShape(Capsule())
                                .padding(.bottom, 6)
                        }
                        .frame(width: loupeSize, height: loupeSize)
                    }
                    .shadow(color: .black.opacity(0.65), radius: 10)
                    .position(x: cx, y: cy)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private func fittedImageRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) * 0.5, y: (container.height - h) * 0.5, width: w, height: h)
    }
}

// MARK: - Zoomable & Pannable Single Lightbox Page (120Hz Swipe Compatible!)

private struct ZoomableLightboxPageView: View {
    let image: UIImage
    let loupeActive: Bool
    let onSingleTap: () -> Void

    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if loupeActive {
                    LoupeInspectableImageView(
                        image: image,
                        loupeActive: true,
                        onTapWithoutLoupe: onSingleTap
                    )
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(zoomScale)
                        .offset(panOffset)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    let next = max(1.0, min(5.0, lastZoomScale * value))
                                    zoomScale = next
                                    if next <= 1.01 {
                                        panOffset = .zero
                                        lastPanOffset = .zero
                                    }
                                }
                                .onEnded { _ in
                                    lastZoomScale = zoomScale
                                    if zoomScale <= 1.02 {
                                        withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.85)) {
                                            zoomScale = 1.0
                                            lastZoomScale = 1.0
                                            panOffset = .zero
                                            lastPanOffset = .zero
                                        }
                                    }
                                }
                        )
                        .overlay {
                            // Only attach drag-to-pan when zoomed > 1.02x so TabView(.page) horizontal swipe stays 100% buttery at 1x!
                            if zoomScale > 1.02 {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture()
                                            .onChanged { val in
                                                let maxX = geo.size.width * (zoomScale - 1.0) * 0.5
                                                let maxY = geo.size.height * (zoomScale - 1.0) * 0.5
                                                let nx = max(-maxX, min(maxX, lastPanOffset.width + val.translation.width))
                                                let ny = max(-maxY, min(maxY, lastPanOffset.height + val.translation.height))
                                                panOffset = CGSize(width: nx, height: ny)
                                            }
                                            .onEnded { _ in
                                                lastPanOffset = panOffset
                                            }
                                    )
                            }
                        }
                        .onTapGesture(count: 2) {
                            withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.85)) {
                                if zoomScale > 1.05 {
                                    zoomScale = 1.0
                                    lastZoomScale = 1.0
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                } else {
                                    zoomScale = 2.8
                                    lastZoomScale = 2.8
                                }
                            }
                        }
                        .onTapGesture(count: 1) {
                            onSingleTap()
                        }
                }
            }
        }
    }
}

// MARK: - Full-Screen Lightbox 2.0 (120Hz Swipe, Zoom+Pan, Positive<->Negative, 5x Loupe, ★ Star, Notes, TIFF16)

private struct FrameLightboxView: View {
    let rollID: String
    @ObservedObject var store: FilmRollStore
    @ObservedObject var lab: LabProcessor
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int
    @State private var showHUD: Bool = true
    @State private var showNegative: Bool = false
    @State private var loupeActive: Bool = false
    @State private var isExportingTIFF: Bool = false
    @State private var statusMessage: String? = nil
    @State private var shareURLs: [URL]? = nil
    @State private var showingNoteEditor: Bool = false

    private let audio = MechanicalAudioHaptics.shared

    init(rollID: String, initialIndex: Int, store: FilmRollStore, lab: LabProcessor, l10n: LanguageManager) {
        self.rollID = rollID
        self.store = store
        self.lab = lab
        self.l10n = l10n
        let count = store.rolls.first(where: { $0.id == rollID })?.frames.count ?? 1
        _currentIndex = State(initialValue: max(0, min(initialIndex, max(0, count - 1))))
    }

    private var roll: FilmRoll? { store.rolls.first { $0.id == rollID } }
    private var scansDir: URL { store.scansDirectory(for: rollID) }

    private var currentFrame: LatentFrame? {
        guard let r = roll, r.frames.indices.contains(currentIndex) else { return nil }
        return r.frames[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let roll = roll {
                TabView(selection: $currentIndex) {
                    ForEach(Array(roll.frames.enumerated()), id: \.element.id) { idx, fr in
                        let fileName = showNegative ? (fr.developedNegativeName ?? fr.developedJPEGName) : fr.developedJPEGName
                        if let name = fileName {
                            let url = scansDir.appendingPathComponent(name)
                            if let uiImg = MetalFilmEngine.loadCachedThumbnail(at: url, maxPixelSize: 2400) ?? UIImage(contentsOfFile: url.path) {
                                ZoomableLightboxPageView(
                                    image: uiImg,
                                    loupeActive: loupeActive,
                                    onSingleTap: {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            showHUD.toggle()
                                        }
                                    }
                                )
                                .tag(idx)
                            }
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: currentIndex) { _ in
                    statusMessage = nil
                }
            }

            if showHUD, let roll = roll, let frame = currentFrame {
                VStack {
                    // Top Translucent Glass Bar: Frame Info, Positive<->Negative, 5x Loupe, ★ Star, Close
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(String(format: "#%02d / %02d", frame.frameNumber, roll.frames.count))
                                .font(.caption.monospaced().bold())
                                .monospacedDigit()
                                .foregroundColor(.white)
                            Text(showNegative ? l10n.string("vault.negative_mode") : roll.displayTitle)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(showNegative ? ModernCameraTheme.accent : ModernCameraTheme.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        // Positive <-> Negative Compare Toggle
                        Button {
                            audio.play(.apertureClick)
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showNegative.toggle()
                            }
                        } label: {
                            Text(showNegative ? "NEG" : "POS")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(showNegative ? .black : .white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(showNegative ? ModernCameraTheme.accent : Color.white.opacity(0.14))
                                .clipShape(Capsule())
                        }

                        // 5x Loupe Magnifier Toggle
                        Button {
                            audio.play(.apertureClick)
                            loupeActive.toggle()
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(loupeActive ? .black : .white)
                                .frame(width: 30, height: 30)
                                .background(loupeActive ? ModernCameraTheme.accent : Color.white.opacity(0.14))
                                .clipShape(Circle())
                        }

                        // Star ★ Pick Toggle
                        Button {
                            audio.play(.focusSnapTick)
                            store.toggleFrameStar(rollID: roll.id, frameID: frame.id)
                        } label: {
                            Image(systemName: frame.starred ? "star.fill" : "star")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(frame.starred ? ModernCameraTheme.accent : .white)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Circle())
                        }

                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Circle())
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .modernGlass(cornerRadius: 18, strong: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)

                    if let status = statusMessage {
                        Text(status)
                            .font(.caption.monospaced().bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .modernGlass(cornerRadius: 14, strong: true)
                            .foregroundColor(ModernCameraTheme.accent)
                            .padding(.top, 4)
                    }

                    Spacer()

                    // Bottom EXIF HUD + Note + Export Actions
                    VStack(spacing: 10) {
                        VStack(spacing: 4) {
                            let filterBadge = frame.opticalFilterID
                                .flatMap { OpticalFilterLibrary.shared.filter(for: $0)?.code }
                                .map { " • \($0)" } ?? ""
                            let meterBadge = frame.meteringMode.map { " • \($0)" } ?? ""
                            Text(String(format: "%.0fmm • f/%.1f • %@ • ISO %.0f • %+.1f EV%@%@",
                                        frame.focalLengthMM,
                                        frame.apertureVirtual,
                                        formatShutter(frame.shutterVirtualSeconds),
                                        frame.dialISO,
                                        frame.deltaStop,
                                        filterBadge,
                                        meterBadge))
                                .font(.caption2.monospaced().bold())
                                .monospacedDigit()
                                .foregroundColor(ModernCameraTheme.accent)

                            if let note = frame.frameNote, !note.isEmpty {
                                Text(note)
                                    .font(.caption2)
                                    .foregroundColor(.white.opacity(0.88))
                                    .lineLimit(2)
                            } else {
                                Text(loupeActive ? l10n.string("vault.loupe_drag_hint") : l10n.string("lab.tap_zoom_hint"))
                                    .font(.system(size: 10))
                                    .foregroundColor(ModernCameraTheme.textSecondary)
                            }
                        }

                        // Action Row: Note | Photos | Share JPEG | On-Demand 16-bit TIFF
                        HStack(spacing: 8) {
                            Button {
                                showingNoteEditor = true
                            } label: {
                                Image(systemName: "note.text")
                                    .font(.caption.bold())
                                    .frame(width: 40, height: 36)
                                    .background(Color.white.opacity(0.14))
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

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
                                        .frame(height: 36)
                                        .background(Color.white.opacity(0.14))
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }

                                Button {
                                    shareURLs = [jpgURL]
                                } label: {
                                    Label("JPEG", systemImage: "square.and.arrow.up")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 36)
                                        .background(Color.white.opacity(0.14))
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }

                            Button {
                                exportTIFF16(roll: roll, frame: frame)
                            } label: {
                                HStack(spacing: 4) {
                                    if isExportingTIFF {
                                        ProgressView().tint(.black)
                                    } else {
                                        Image(systemName: "doc.richtext")
                                    }
                                    Text(isExportingTIFF ? l10n.string("lab.generating_tiff16") : "TIFF 16")
                                        .lineLimit(1)
                                }
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(ModernCameraTheme.accent)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .disabled(isExportingTIFF)
                        }
                    }
                    .padding(14)
                    .modernGlass(cornerRadius: 20, strong: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingNoteEditor) {
            if let roll = roll, let frame = currentFrame {
                EditFrameNoteSheet(rollID: roll.id, frame: frame, store: store, l10n: l10n)
                    .presentationDetents([.medium])
            }
        }
        .sheet(isPresented: Binding(get: { shareURLs != nil }, set: { if !$0 { shareURLs = nil } })) {
            if let urls = shareURLs { ActivityShareSheet(items: urls) }
        }
    }

    private func exportTIFF16(roll: FilmRoll, frame: LatentFrame) {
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
