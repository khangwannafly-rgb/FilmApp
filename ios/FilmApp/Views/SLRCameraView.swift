import SwiftUI
import UIKit

// =============================================================================
// Phase 2: Mechanical 35mm SLR Camera (SPEC Section 4)
// Original industrial design — zero copied brand logos or shapes.
// Natural optical viewfinder (NO film color preview), split-image & microprism,
// 95% coverage, mirror blackout, M/A modes, 5 interchangeable lenses,
// aperture/shutter/ISO/EC dials, DOF preview, advance lever, multiple exposure,
// 10s timer, Bulb cable release, shutter lock, rotary rewind crank, back latch,
// and hot-shoe flash with GN & recycle time.
// =============================================================================

public enum SLRExposureMode: String, CaseIterable {
    case manual = "M"
    case aperturePriority = "A"
}

public struct SLRCameraView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @StateObject private var cam = AnalogCaptureController()

    // Mechanical SLR Controls State
    @State private var activeLens: VirtualLensSpec = VirtualLensSpec.slrLenses[2] // 50mm f/1.4
    @State private var apertureIndex: Int = 2 // f/2.8
    @State private var shutterIndex: Int = 8  // 1/125s
    @State private var mode: SLRExposureMode = .manual
    @State private var dialISO: Double = 400
    @State private var exposureCompEV: Double = 0.0
    @State private var focusDistanceM: Double = 2.0

    @State private var lensCapOn: Bool = false
    @State private var shutterLocked: Bool = false
    @State private var multipleExposureArmed: Bool = false
    @State private var dofPreviewActive: Bool = false
    @State private var selfTimerArmed: Bool = false
    @State private var selfTimerRemaining: Int = 0
    @State private var bulbActive: Bool = false
    @State private var bulbStartDate: Date? = nil
    @State private var bulbElapsedSeconds: Double = 0.0
    @State private var mirrorBlackout: Bool = false

    // Film Advance Lever & Rewind State
    @State private var leverDragProgress: Double = 0.0
    @State private var rewindButtonPressed: Bool = false
    @State private var lastCrankAngle: Double? = nil
    @State private var cameraBackOpen: Bool = false

    // Hot-Shoe Flash State (GN 24m @ ISO 100, 3.5s recycle)
    @State private var flashMounted: Bool = false
    @State private var flashReady: Bool = true
    @State private var flashChargeProgress: Double = 1.0

    // Sheets & Alerts
    @State private var showingLoadRollSheet: Bool = false
    @State private var showingBackOpenAlert: Bool = false
    @State private var statusBanner: String? = nil

    private let shutterSpeeds: [(label: String, seconds: Double, isSync: Bool)] = [
        ("B", 0.0, false), ("1", 1.0, false), ("1/2", 0.5, false), ("1/4", 0.25, false),
        ("1/8", 0.125, false), ("1/15", 1.0 / 15.0, false), ("1/30", 1.0 / 30.0, false),
        ("1/60", 1.0 / 60.0, true), ("1/125", 1.0 / 125.0, false), ("1/250", 1.0 / 250.0, false),
        ("1/500", 1.0 / 500.0, false), ("1/1000", 1.0 / 1000.0, false)
    ]

    private let isoSteps: [Double] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 6400]
    private let audio = MechanicalAudioHaptics.shared

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    private var activeRoll: FilmRoll? { store.activeRoll(for: .slrManual) }

    private var currentAperture: Double {
        let stops = activeLens.apertureStops
        return stops[min(apertureIndex, stops.count - 1)]
    }

    private var effectiveShutterSeconds: Double {
        if mode == .aperturePriority {
            let metered = ExposureMath.meteredShutterSeconds(
                ev100Scene: cam.liveEV100 - exposureCompEV,
                dialISO: dialISO,
                aperture: currentAperture
            )
            return max(1.0 / 1000.0, min(1.0, metered))
        }
        let s = shutterSpeeds[shutterIndex].seconds
        return s > 0 ? s : max(0.5, bulbElapsedSeconds)
    }

    /// Meter needle deflection in EV stops (0 = match-needle center, + = over, - = under)
    private var meterDeflectionEV: Double {
        let target = ExposureMath.deltaStop(
            ev100Scene: cam.liveEV100 - exposureCompEV,
            filmISO: dialISO,
            virtualAperture: currentAperture,
            virtualShutterSeconds: effectiveShutterSeconds
        )
        return max(-3.0, min(3.0, target))
    }

    private var canFireShutter: Bool {
        guard let roll = activeRoll else { return false }
        guard !cameraBackOpen, !shutterLocked, !cam.isShooting else { return false }
        guard roll.isWound, !roll.isRewound else { return false }
        if !multipleExposureArmed && roll.currentFrameIndex >= roll.totalExposures { return false }
        if flashMounted && !flashReady { return false }
        return true
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    topPlateBar
                    opticalViewfinder
                    focusAndDOFRing
                    exposureDialsRow
                    mechanicalLeversAndShutter
                    flashAndBackControls
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .background(Color(red: 0.08, green: 0.08, blue: 0.09).ignoresSafeArea())
            .navigationTitle("SLR 35mm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingLoadRollSheet = true
                    } label: {
                        Label(activeRoll == nil ? l10n.string("slr.load_film") : activeRoll!.filmDisplayName, systemImage: "film")
                            .font(.caption.bold())
                    }
                }
            }
            .onAppear {
                if let roll = activeRoll {
                    dialISO = closestISOStep(to: roll.dxISO)
                }
                cam.start(physicalLens: activeLens.physicalLens)
            }
            .onChange(of: activeRoll?.id) { _ in
                if let roll = activeRoll {
                    dialISO = closestISOStep(to: roll.dxISO)
                }
            }
            .onDisappear {
                cam.stop()
            }
            .sheet(isPresented: $showingLoadRollSheet) {
                LoadFilmSheet(store: store, bodyType: .slrManual, l10n: l10n)
            }
            .alert(l10n.string("slr.back_warning_title"), isPresented: $showingBackOpenAlert) {
                Button(l10n.string("captures.cancel"), role: .cancel) {}
                Button(l10n.string("slr.open_anyway"), role: .destructive) {
                    audio.play(.backLatchOpen)
                    cameraBackOpen = true
                    let fogged = store.openCameraBackPrematurely(for: .slrManual)
                    statusBanner = "LIGHT LEAK! \(fogged) frames permanently fogged!"
                }
            } message: {
                Text(l10n.string("slr.back_warning_msg"))
            }
        }
    }

    // MARK: - Top Plate (Roll Status, Frame Counter, Lens Bayonet, Cap)

    private var topPlateBar: some View {
        VStack(spacing: 6) {
            HStack {
                // Mechanical Frame Counter Window
                HStack(spacing: 6) {
                    Text(l10n.string("slr.counter"))
                        .font(.caption2)
                        .foregroundColor(.gray)
                    Text(activeRoll.map { "\($0.currentFrameIndex)/\($0.totalExposures)" } ?? "E")
                        .font(.system(.caption, design: .monospaced).bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black)
                        .foregroundColor(.orange)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.5)))
                }

                Spacer()

                // Lens Cap Toggle
                Button {
                    audio.play(.lensCapToggle)
                    lensCapOn.toggle()
                } label: {
                    Label(lensCapOn ? l10n.string("slr.cap_on") : l10n.string("slr.cap_off"), systemImage: lensCapOn ? "circle.fill" : "circle.dashed")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(lensCapOn ? Color.red.opacity(0.8) : Color.white.opacity(0.12))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }

                // Mode M / A
                Picker("Mode", selection: $mode) {
                    ForEach(SLRExposureMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 84)
            }

            // 5 Interchangeable Lenses Selector
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(VirtualLensSpec.slrLenses) { lens in
                        let selected = lens.id == activeLens.id
                        Button {
                            audio.play(.apertureClick)
                            activeLens = lens
                            apertureIndex = min(apertureIndex, lens.apertureStops.count - 1)
                            cam.switchPhysicalLens(lens.physicalLens, previewCropZoom: lens.cropZoomFactor)
                        } label: {
                            Text(lens.displayName)
                                .font(.caption2.monospaced().weight(selected ? .bold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(selected ? Color.orange : Color.white.opacity(0.1))
                                .foregroundColor(selected ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            if let banner = statusBanner ?? cam.lastError {
                Text(banner)
                    .font(.caption2.monospaced())
                    .foregroundColor(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.red.opacity(0.25))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    // MARK: - Optical 95% Viewfinder (Natural Glass + Split-Image + Microprism + Match-Needle)

    private var opticalViewfinder: some View {
        let dofDarkening = dofPreviewActive ? min(0.78, log2(max(1.0, currentAperture / activeLens.maxAperture)) * 0.14) : 0.0
        let focusErr = focusDistanceM - cam.liveEstimatedDistanceM
        let splitShiftPx = max(-14.0, min(14.0, focusErr * 8.0))
        let inFocus = abs(focusErr) < max(0.12, cam.liveEstimatedDistanceM * 0.08)

        return ZStack {
            // Natural live camera preview (ZERO film color filter per SPEC Section 3!)
            CameraPreviewView(session: cam.session)
                .scaleEffect(CGFloat(activeLens.cropZoomFactor))
                .clipped()

            // DOF preview darkening
            if dofDarkening > 0 {
                Color.black.opacity(dofDarkening)
            }

            // Matte ground-glass frame (95% viewfinder coverage bezel)
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color.black.opacity(0.85), lineWidth: 12)

            // Microprism Collar + Split-Image Prism Center
            ZStack {
                Circle()
                    .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: inFocus ? [] : [2, 2]))
                    .foregroundColor(inFocus ? Color.white.opacity(0.55) : Color.white.opacity(0.85))
                    .frame(width: 58, height: 58)

                // Horizontal split line
                Rectangle()
                    .fill(Color.white.opacity(0.75))
                    .frame(width: 34, height: 1)

                // Top & bottom rangefinder alignment ticks shifting horizontally with focus error
                VStack(spacing: 2) {
                    Rectangle()
                        .fill(inFocus ? Color.green : Color.white.opacity(0.9))
                        .frame(width: 2, height: 11)
                        .offset(x: CGFloat(splitShiftPx))
                    Rectangle()
                        .fill(inFocus ? Color.green : Color.white.opacity(0.9))
                        .frame(width: 2, height: 11)
                        .offset(x: CGFloat(-splitShiftPx))
                }
            }

            // Right-edge Match-Needle Light Meter Scale
            HStack {
                Spacer()
                VStack(spacing: 6) {
                    Text("+").font(.caption2.bold()).foregroundColor(meterDeflectionEV > 0.4 ? .red : .white.opacity(0.5))
                    ZStack {
                        Rectangle().fill(Color.white.opacity(0.25)).frame(width: 2, height: 68)
                        Circle().stroke(Color.green, lineWidth: 1.5).frame(width: 10, height: 10)
                        // Moving needle
                        Rectangle()
                            .fill(abs(meterDeflectionEV) <= 0.35 ? Color.green : Color.orange)
                            .frame(width: 14, height: 2.5)
                            .offset(y: CGFloat(-meterDeflectionEV / 3.0 * 32.0))
                    }
                    Text("−").font(.caption2.bold()).foregroundColor(meterDeflectionEV < -0.4 ? .red : .white.opacity(0.5))
                }
                .padding(8)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(.trailing, 16)
            }

            // Bottom Viewfinder Optical Readout (Aperture, Shutter, Meter EV)
            VStack {
                Spacer()
                HStack {
                    Text(String(format: "f/%.1f", currentAperture))
                    Text(mode == .aperturePriority ? "A \(formatShutter(effectiveShutterSeconds))" : shutterSpeeds[shutterIndex].label)
                        .foregroundColor(shutterSpeeds[shutterIndex].isSync ? .orange : .green)
                    Spacer()
                    Text(String(format: "ISO %.0f  EC %+.1f", dialISO, exposureCompEV))
                }
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.green)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }

            // Lens Cap Blackout or Mirror Blackout
            if lensCapOn || mirrorBlackout {
                Color.black
                    .overlay(
                        Group {
                            if lensCapOn {
                                Text(l10n.string("slr.cap_on"))
                                    .font(.caption.monospaced())
                                    .foregroundColor(.gray)
                            }
                        }
                    )
            }

            // Self-timer Countdown LED
            if selfTimerRemaining > 0 {
                Text("\(selfTimerRemaining)s")
                    .font(.system(size: 42, weight: .bold, design: .monospaced))
                    .foregroundColor(.red)
                    .padding(14)
                    .background(Color.black.opacity(0.65))
                    .clipShape(Circle())
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.4), lineWidth: 1))
    }

    // MARK: - Manual Focus Ring & DOF Scale

    private var focusAndDOFRing: some View {
        let f = activeLens.focalLengthMM / 1000.0
        let coc = 0.00003
        let hyperfocal = (f * f) / (currentAperture * coc) + f
        let nearM = (hyperfocal * focusDistanceM) / max(hyperfocal + (focusDistanceM - f), 0.01)
        let farM = focusDistanceM >= hyperfocal ? Double.infinity : (hyperfocal * focusDistanceM) / max(hyperfocal - (focusDistanceM - f), 0.01)

        return VStack(spacing: 4) {
            HStack {
                Text(String(format: "FOCUS %.2fm (est %.2fm)", focusDistanceM, cam.liveEstimatedDistanceM))
                    .font(.caption2.monospaced())
                    .foregroundColor(.white)
                Spacer()
                Text(farM.isInfinite ? String(format: "DOF %.2fm–∞", nearM) : String(format: "DOF %.2f–%.2fm", nearM, farM))
                    .font(.caption2.monospaced())
                    .foregroundColor(.cyan)
                Button {
                    audio.play(.apertureClick)
                    dofPreviewActive.toggle()
                } label: {
                    Text("DOF")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(dofPreviewActive ? Color.cyan : Color.white.opacity(0.15))
                        .foregroundColor(dofPreviewActive ? .black : .white)
                        .clipShape(Capsule())
                }
            }
            Slider(value: $focusDistanceM, in: activeLens.minFocusDistanceM...12.0) { _ in
                cam.applyManualFocus(distanceMeters: focusDistanceM, minFocusM: activeLens.minFocusDistanceM)
            }
            .tint(.orange)
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Mechanical Dials (Aperture, Shutter, ISO, Exposure Comp)

    private var exposureDialsRow: some View {
        VStack(spacing: 8) {
            // Aperture Ring Stops
            HStack {
                Text("f/")
                    .font(.caption.monospaced().bold())
                    .foregroundColor(.orange)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(activeLens.apertureStops.indices, id: \.self) { idx in
                            let stop = activeLens.apertureStops[idx]
                            Button {
                                audio.play(.apertureClick)
                                apertureIndex = idx
                            } label: {
                                Text(stop.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", stop) : String(format: "%.1f", stop))
                                    .font(.caption2.monospaced().bold())
                                    .frame(width: 34, height: 26)
                                    .background(apertureIndex == idx ? Color.orange : Color.black.opacity(0.7))
                                    .foregroundColor(apertureIndex == idx ? .black : .white)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                }
            }

            // Shutter Speed Dial (with 1/60s Sync highlighted!)
            HStack {
                Text("T")
                    .font(.caption.monospaced().bold())
                    .foregroundColor(.orange)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(shutterSpeeds.indices, id: \.self) { idx in
                            let sp = shutterSpeeds[idx]
                            Button {
                                audio.play(.shutterDialDetent)
                                shutterIndex = idx
                                mode = .manual
                            } label: {
                                Text(sp.isSync ? "\(sp.label)⚡" : sp.label)
                                    .font(.caption2.monospaced().bold())
                                    .padding(.horizontal, 7)
                                    .frame(height: 26)
                                    .background(shutterIndex == idx && mode == .manual ? (sp.isSync ? Color.red : Color.white) : Color.black.opacity(0.7))
                                    .foregroundColor(shutterIndex == idx && mode == .manual ? .black : (sp.isSync ? .orange : .white))
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                }
            }

            // ISO Dial (Meter-only!) + Exposure Comp (±2 EV in 1/3 stops)
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Text("ISO")
                        .font(.caption2.monospaced())
                        .foregroundColor(.gray)
                    Button("−") { stepISO(-1) }.buttonStyle(.bordered).tint(.gray)
                    Text(String(format: "%.0f", dialISO))
                        .font(.caption.monospaced().bold())
                        .foregroundColor(.white)
                        .frame(minWidth: 38)
                    Button("+") { stepISO(1) }.buttonStyle(.bordered).tint(.gray)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text("EC")
                        .font(.caption2.monospaced())
                        .foregroundColor(.gray)
                    Button("−") { stepEC(-1.0 / 3.0) }.buttonStyle(.bordered).tint(.gray)
                    Text(String(format: "%+.1f", exposureCompEV))
                        .font(.caption.monospaced().bold())
                        .foregroundColor(.orange)
                        .frame(minWidth: 36)
                    Button("+") { stepEC(1.0 / 3.0) }.buttonStyle(.bordered).tint(.gray)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Film Advance Lever, Two-Stage Shutter, Lock, Timer, Bulb, Multiple Exposure

    private var mechanicalLeversAndShutter: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // Film Advance Lever (Swipe full throw >= 90% required!)
                VStack(alignment: .leading, spacing: 4) {
                    Text(activeRoll?.isWound == true ? l10n.string("slr.wound_ready") : l10n.string("slr.wind_lever"))
                        .font(.caption2.monospaced())
                        .foregroundColor(activeRoll?.isWound == true ? .green : .orange)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.black)
                            Capsule()
                                .fill(activeRoll?.isWound == true ? Color.green.opacity(0.4) : Color.orange)
                                .frame(width: max(36, geo.size.width * CGFloat(activeRoll?.isWound == true ? 1.0 : leverDragProgress)))
                            Text(activeRoll?.isWound == true ? "✓ COCKED" : "SLIDE →")
                                .font(.caption2.monospaced().bold())
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                        }
                        .gesture(
                            DragGesture(minimumDistance: 5)
                                .onChanged { val in
                                    guard activeRoll?.isWound == false else { return }
                                    let p = max(0, min(1, Double(val.translation.width) / max(Double(geo.size.width) - 30.0, 1.0)))
                                    if Int(p * 4) > Int(leverDragProgress * 4) {
                                        audio.play(.apertureClick)
                                    }
                                    leverDragProgress = p
                                }
                                .onEnded { _ in
                                    if leverDragProgress >= 0.85 {
                                        if store.windSLRFilm(for: .slrManual, multipleExposureActive: multipleExposureArmed) {
                                            audio.play(.windLeverRatchet)
                                            statusBanner = nil
                                        }
                                    }
                                    leverDragProgress = 0
                                }
                        )
                    }
                    .frame(height: 36)
                }

                // Mechanical Shutter Release Button (Supports Bulb Cable Release & 10s Self-Timer)
                Button {
                    handleShutterTap()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(shutterLocked ? Color.red : (canFireShutter ? Color.white : Color.gray), lineWidth: 3)
                            .frame(width: 68, height: 68)
                        Circle()
                            .fill(bulbActive ? Color.red : (canFireShutter ? Color.orange : Color.gray.opacity(0.4)))
                            .frame(width: 54, height: 54)
                        Text(bulbActive ? String(format: "%.1fs", bulbElapsedSeconds) : (shutterSpeeds[shutterIndex].label == "B" && mode == .manual ? "BULB" : "SHUTTER"))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.black)
                    }
                }
                .disabled(!canFireShutter && !bulbActive)
            }

            // Secondary Mechanical Controls: Lock, 10s Timer, Multiple Exposure
            HStack(spacing: 8) {
                toggleChip(label: shutterLocked ? "LOCKED" : "UNLOCK", icon: shutterLocked ? "lock.fill" : "lock.open", active: shutterLocked, color: .red) {
                    audio.play(.shutterDialDetent)
                    shutterLocked.toggle()
                }
                toggleChip(label: "10s TIMER", icon: "timer", active: selfTimerArmed, color: .cyan) {
                    audio.play(.shutterDialDetent)
                    selfTimerArmed.toggle()
                }
                toggleChip(label: "ME (MULTI)", icon: "square.stack.3d.down.right", active: multipleExposureArmed, color: .purple) {
                    audio.play(.shutterDialDetent)
                    multipleExposureArmed.toggle()
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Hot-Shoe Flash + Rewind Release / Rotary Crank + Camera Back Latch

    private var flashAndBackControls: some View {
        VStack(spacing: 10) {
            // Hot-shoe Flash Bar
            HStack {
                toggleChip(label: flashMounted ? "FLASH ON (GN24)" : "HOT SHOE OFF", icon: "bolt.fill", active: flashMounted, color: .yellow) {
                    audio.play(.apertureClick)
                    flashMounted.toggle()
                    if flashMounted {
                        // Sync warning if shutter > 1/60s
                        if shutterSpeeds[shutterIndex].seconds < 1.0 / 60.0 && shutterSpeeds[shutterIndex].seconds > 0 {
                            shutterIndex = 7 // snap to 1/60s X-sync
                        }
                    }
                }
                Spacer()
                if flashMounted {
                    Text(flashReady ? "READY ⚡" : String(format: "CHARGING %.0f%%", flashChargeProgress * 100))
                        .font(.caption2.monospaced().bold())
                        .foregroundColor(flashReady ? .green : .orange)
                }
            }

            // Rewind Release + Rotary Crank + Back Latch
            HStack(spacing: 10) {
                Button {
                    audio.play(.shutterDialDetent)
                    rewindButtonPressed.toggle()
                } label: {
                    Text(rewindButtonPressed ? "R-BTN IN" : "R-RELEASE")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(rewindButtonPressed ? Color.orange : Color.white.opacity(0.12))
                        .foregroundColor(rewindButtonPressed ? .black : .white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                // Real Rotary Rewind Crank Gesture
                if let roll = activeRoll {
                    ZStack {
                        Circle()
                            .stroke(rewindButtonPressed ? Color.orange : Color.gray.opacity(0.4), lineWidth: 2)
                            .frame(width: 54, height: 54)
                        Circle()
                            .trim(from: 0, to: CGFloat(roll.rewindProgress))
                            .stroke(Color.green, lineWidth: 4)
                            .frame(width: 54, height: 54)
                            .rotationEffect(.degrees(-90))
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(rewindButtonPressed ? .orange : .gray)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { val in
                                guard rewindButtonPressed, !roll.isRewound else { return }
                                let angle = atan2(val.location.y - 27, val.location.x - 27)
                                if let prev = lastCrankAngle {
                                    var delta = angle - prev
                                    if delta > .pi { delta -= 2 * .pi }
                                    if delta < -.pi { delta += 2 * .pi }
                                    if abs(delta) > 0.15 {
                                        audio.play(.rewindCrankTick)
                                        let done = store.advanceRewind(for: .slrManual, deltaProgress: abs(delta) / (2.0 * .pi * 4.0))
                                        lastCrankAngle = angle
                                        if done {
                                            statusBanner = l10n.string("slr.rewound_done")
                                        }
                                    }
                                } else {
                                    lastCrankAngle = angle
                                }
                            }
                            .onEnded { _ in lastCrankAngle = nil }
                    )
                }

                Spacer()

                // Camera Back Latch
                Button {
                    handleBackLatchTap()
                } label: {
                    Label(cameraBackOpen ? "CLOSE BACK" : "OPEN BACK", systemImage: cameraBackOpen ? "rectangle.portrait.fill" : "rectangle.portrait.slash")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(cameraBackOpen ? Color.green : Color.red.opacity(0.7))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            if let roll = activeRoll, roll.isRewound {
                Button {
                    audio.play(.backLatchOpen)
                    _ = store.unloadRewoundRoll(for: .slrManual)
                    rewindButtonPressed = false
                    statusBanner = l10n.string("slr.unloaded_to_lab")
                } label: {
                    Text(l10n.string("slr.unload_roll"))
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    private func stepISO(_ delta: Int) {
        audio.play(.isoDialDetent)
        let curIdx = isoSteps.firstIndex(of: dialISO) ?? 12
        let next = max(0, min(isoSteps.count - 1, curIdx + delta))
        dialISO = isoSteps[next]
    }

    private func closestISOStep(to target: Double) -> Double {
        isoSteps.min(by: { abs($0 - target) < abs($1 - target) }) ?? 400
    }

    private func stepEC(_ delta: Double) {
        audio.play(.isoDialDetent)
        exposureCompEV = max(-2.0, min(2.0, ((exposureCompEV + delta) * 3.0).rounded() / 3.0))
    }

    private func handleBackLatchTap() {
        if cameraBackOpen {
            audio.play(.backLatchClose)
            cameraBackOpen = false
            return
        }
        if let roll = activeRoll, !roll.isRewound && !roll.frames.isEmpty {
            showingBackOpenAlert = true
        } else {
            audio.play(.backLatchOpen)
            cameraBackOpen = true
        }
    }

    private func handleShutterTap() {
        // Bulb Cable Release toggle (start / stop)
        if mode == .manual && shutterSpeeds[shutterIndex].label == "B" {
            if !bulbActive {
                bulbActive = true
                bulbStartDate = Date()
                bulbElapsedSeconds = 0.0
                audio.play(.slrMirrorShutter)
                mirrorBlackout = true
                Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
                    if !bulbActive {
                        timer.invalidate()
                        return
                    }
                    if let start = bulbStartDate {
                        bulbElapsedSeconds = Date().timeIntervalSince(start)
                    }
                }
            } else {
                bulbActive = false
                let held = max(0.5, bulbElapsedSeconds)
                fireShutterNow(overrideShutterSeconds: held)
            }
            return
        }

        if selfTimerArmed {
            selfTimerArmed = false
            selfTimerRemaining = 10
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
                audio.play(.selfTimerBeep)
                selfTimerRemaining -= 1
                if selfTimerRemaining <= 0 {
                    timer.invalidate()
                    fireShutterNow(overrideShutterSeconds: nil)
                }
            }
        } else {
            fireShutterNow(overrideShutterSeconds: nil)
        }
    }

    private func fireShutterNow(overrideShutterSeconds: Double?) {
        guard let roll = activeRoll else { return }
        audio.play(.slrMirrorShutter)
        mirrorBlackout = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.095) {
            mirrorBlackout = false
        }

        let useFlash = flashMounted && flashReady
        if useFlash {
            triggerFlashRecycle()
        }

        let shotShutter = overrideShutterSeconds ?? effectiveShutterSeconds
        let params = AnalogShotParams(
            body: .slrManual,
            lensSpec: activeLens,
            apertureVirtual: currentAperture,
            shutterVirtualSeconds: shotShutter,
            dialISO: dialISO,
            filmTrueISO: roll.isoTrue,
            sceneKelvin: cam.liveSceneKelvin,
            focusDistanceM: focusDistanceM,
            useFlash: useFlash,
            redEyePreFlash: false,
            lensCapOn: lensCapOn,
            multipleExposure: multipleExposureArmed,
            dateBackStamp: nil,
            panoramaMask: false
        )

        cam.captureLatentFrame(params: params, store: store) { result in
            switch result {
            case .success(let frame):
                multipleExposureArmed = false
                statusBanner = "Frame #\(frame.frameNumber) exposed (stored latent — no preview until developed!)"
            case .failure(let err):
                statusBanner = err.localizedDescription
            }
        }
    }

    private func triggerFlashRecycle() {
        flashReady = false
        flashChargeProgress = 0.0
        audio.play(.flashChargeWhine)
        let start = Date()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            let p = Date().timeIntervalSince(start) / 3.5
            flashChargeProgress = min(1.0, p)
            if p >= 1.0 {
                timer.invalidate()
                flashReady = true
            }
        }
    }

    private func formatShutter(_ t: Double) -> String {
        if t >= 0.5 { return String(format: "%.1fs", t) }
        return "1/\(max(1, Int(round(1.0 / t))))"
    }

    private func toggleChip(label: String, icon: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(active ? color : Color.white.opacity(0.12))
                .foregroundColor(active ? .black : .white)
                .clipShape(Capsule())
        }
    }
}

// MARK: - Shared Roll Loader Sheet (SLR & Point-and-Shoot)

public struct LoadFilmSheet: View {
    @ObservedObject var store: FilmRollStore
    public let bodyType: CameraBodyType
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProfileID: String = "kodak_portra_400"
    @State private var exposures: Int = 36
    @State private var simulateLeaderSlip: Bool = false

    private var profiles: [FilmProfile] { FilmProfileLibrary.shared.profiles }

    public init(store: FilmRollStore, bodyType: CameraBodyType, l10n: LanguageManager) {
        self.store = store
        self.bodyType = bodyType
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(l10n.string("roll.select_stock")) {
                    ForEach(profiles) { profile in
                        Button {
                            selectedProfileID = profile.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.display_name)
                                        .foregroundColor(.primary)
                                        .font(.subheadline.bold())
                                    Text("\(profile.recommended_ei != nil ? "EI \(Int(profile.dxISO)) (ISO \(Int(profile.iso_true.value)))" : "ISO \(Int(profile.iso_true.value))") • \(profile.process.value) • \(Int(profile.color_balance_kelvin.value))K • B\(profile.batch)")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if selectedProfileID == profile.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                    }
                }

                Section(l10n.string("roll.options")) {
                    Picker(l10n.string("roll.exposures"), selection: $exposures) {
                        Text("24 exp").tag(24)
                        Text("36 exp").tag(36)
                    }
                    .pickerStyle(.segmented)

                    if bodyType == .slrManual {
                        Toggle(l10n.string("roll.simulate_slip"), isOn: $simulateLeaderSlip)
                    }
                }

                Section {
                    Button {
                        if let prof = profiles.first(where: { $0.id == selectedProfileID }) ?? profiles.first {
                            MechanicalAudioHaptics.shared.play(bodyType == .slrManual ? .backLatchClose : .pnsMotorAdvance)
                            _ = store.loadNewRoll(profile: prof, exposures: exposures, into: bodyType, simulateLeaderSlip: simulateLeaderSlip)
                            dismiss()
                        }
                    } label: {
                        Text(l10n.string("roll.load_button"))
                            .frame(maxWidth: .infinity)
                            .bold()
                    }
                    .disabled(store.activeRoll(for: bodyType) != nil)
                }
            }
            .navigationTitle(l10n.string("slr.load_film"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.string("captures.cancel")) { dismiss() }
                }
            }
        }
    }
}
