import SwiftUI
import UIKit

// =============================================================================
// Phase 2 + Smart Single-Screen Cockpit: Mechanical 35mm SLR Camera (SPEC §4)
// Original industrial design — zero copied brand logos or shapes.
// Natural optical viewfinder (NO film color preview), tap-to-spot-meter,
// split-image & microprism with haptic snap, 95% coverage, mirror blackout,
// M/A modes, 5 interchangeable lenses, tactile aperture/shutter/ISO/EC dials,
// DOF preview, swipe advance lever, multiple exposure, 10s timer, Bulb release,
// shutter lock, rotary rewind crank, back latch, and hot-shoe flash (GN24).
// =============================================================================

public enum SLRExposureMode: String, CaseIterable {
    case manual = "M"
    case aperturePriority = "A"
}

private enum FilmProcessFilter: String, CaseIterable, Identifiable {
    case all
    case c41
    case e6
    case bw

    var id: String { rawValue }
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
    @State private var wasInFocus: Bool = false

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

    // Tap-to-meter reticle feedback
    @State private var meterReticlePoint: CGPoint? = nil
    @State private var showMeterReticle: Bool = false

    // Film Advance Lever & Rewind State
    @State private var leverDragProgress: Double = 0.0
    @State private var rewindButtonPressed: Bool = false
    @State private var cameraBackOpen: Bool = false

    // Hot-Shoe Flash State (GN 24m @ ISO 100, 3.5s recycle)
    @State private var flashMounted: Bool = false
    @State private var flashReady: Bool = true
    @State private var flashChargeProgress: Double = 1.0

    // Sheets, Alerts & Toast
    @State private var showingLoadRollSheet: Bool = false
    @State private var showingMechanicalDeckSheet: Bool = false
    @State private var showingBackOpenAlert: Bool = false
    @State private var toastMessage: String? = nil

    private let shutterSpeeds: [(label: String, seconds: Double, isSync: Bool)] = [
        ("B", 0.0, false), ("1", 1.0, false), ("1/2", 0.5, false), ("1/4", 0.25, false),
        ("1/8", 0.125, false), ("1/15", 1.0 / 15.0, false), ("1/30", 1.0 / 30.0, false),
        ("1/60", 1.0 / 60.0, true), ("1/125", 1.0 / 125.0, false), ("1/250", 1.0 / 250.0, false),
        ("1/500", 1.0 / 500.0, false), ("1/1000", 1.0 / 1000.0, false)
    ]

    private let isoSteps: [Double] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 6400]
    private let audio = MechanicalAudioHaptics.shared

    private let brassAccent = Color(red: 0.96, green: 0.62, blue: 0.14)
    private let chassisBg = Color(red: 0.06, green: 0.06, blue: 0.07)
    private let panelBg = Color(red: 0.12, green: 0.12, blue: 0.14)

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    private var activeRoll: FilmRoll? { store.activeRoll(for: .slrManual) }

    private var activeProfile: FilmProfile? {
        guard let id = activeRoll?.filmID else { return nil }
        return FilmProfileLibrary.shared.profile(for: id)
    }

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

    private var rollNeedsRewind: Bool {
        guard let roll = activeRoll else { return false }
        return !roll.isRewound && !multipleExposureArmed && roll.currentFrameIndex >= roll.totalExposures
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
        VStack(spacing: 8) {
            topPlateHeader
            opticalViewfinder
            focusAndLensStrip
            primaryExposureDials
            quickMechanicalControlsStrip
            Spacer(minLength: 2)
            bottomThumbDeck
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(chassisBg.ignoresSafeArea())
        .preferredColorScheme(.dark)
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
        .sheet(isPresented: $showingMechanicalDeckSheet) {
            SLRMechanicalDeckSheet(
                store: store,
                l10n: l10n,
                activeLens: $activeLens,
                apertureIndex: $apertureIndex,
                shutterIndex: $shutterIndex,
                dialISO: $dialISO,
                exposureCompEV: $exposureCompEV,
                flashMounted: $flashMounted,
                flashReady: $flashReady,
                flashChargeProgress: $flashChargeProgress,
                rewindButtonPressed: $rewindButtonPressed,
                cameraBackOpen: $cameraBackOpen,
                isoSteps: isoSteps,
                shutterSpeeds: shutterSpeeds,
                onSelectLens: { lens in
                    audio.play(.apertureClick)
                    activeLens = lens
                    apertureIndex = min(apertureIndex, lens.apertureStops.count - 1)
                    focusDistanceM = max(focusDistanceM, lens.minFocusDistanceM)
                    cam.switchPhysicalLens(lens.physicalLens, previewCropZoom: lens.cropZoomFactor)
                },
                onBackLatchTap: handleBackLatchTap,
                onLoadNewRollTap: {
                    showingMechanicalDeckSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        showingLoadRollSheet = true
                    }
                },
                onToast: showToast
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert(l10n.string("slr.back_warning_title"), isPresented: $showingBackOpenAlert) {
            Button(l10n.string("captures.cancel"), role: .cancel) {}
            Button(l10n.string("slr.open_anyway"), role: .destructive) {
                audio.play(.backLatchOpen)
                cameraBackOpen = true
                let fogged = store.openCameraBackPrematurely(for: .slrManual)
                showToast("LIGHT LEAK! \(fogged) frames fogged!")
            }
        } message: {
            Text(l10n.string("slr.back_warning_msg"))
        }
    }

    // MARK: - 1. Compact Top Plate Header (Roll Status, Counter, Lens Cap, M/A)

    private var topPlateHeader: some View {
        HStack(spacing: 8) {
            // Film Canister & Frame Counter Pill
            Button {
                if activeRoll == nil {
                    showingLoadRollSheet = true
                } else {
                    showingMechanicalDeckSheet = true
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(canisterColor(for: activeProfile))
                        .frame(width: 9, height: 9)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeRoll?.filmDisplayName ?? l10n.string("slr.load_film"))
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        if let roll = activeRoll {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.15))
                                    Capsule()
                                        .fill(rollNeedsRewind ? Color.red : brassAccent)
                                        .frame(width: g.size.width * CGFloat(min(1.0, Double(roll.currentFrameIndex) / Double(max(1, roll.totalExposures)))))
                                }
                            }
                            .frame(width: 82, height: 3)
                        }
                    }

                    Text(activeRoll.map { "\($0.currentFrameIndex)/\($0.totalExposures)" } ?? "E")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black)
                        .foregroundColor(rollNeedsRewind ? .red : brassAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(panelBg)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(activeRoll == nil ? brassAccent.opacity(0.75) : Color.white.opacity(0.12), lineWidth: 1))
            }

            Spacer(minLength: 4)

            // Lens Cap Quick Toggle
            Button {
                audio.play(.lensCapToggle)
                lensCapOn.toggle()
            } label: {
                Image(systemName: lensCapOn ? "circle.fill" : "circle.dashed")
                    .font(.caption.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(lensCapOn ? Color.red : panelBg)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
            .accessibilityLabel(lensCapOn ? l10n.string("slr.cap_on") : l10n.string("slr.cap_off"))

            // Compact M / A Mode Switch
            HStack(spacing: 2) {
                ForEach(SLRExposureMode.allCases, id: \.self) { m in
                    Button {
                        audio.play(.shutterDialDetent)
                        mode = m
                    } label: {
                        Text(m.rawValue)
                            .font(.caption.monospaced().bold())
                            .frame(width: 28, height: 26)
                            .background(mode == m ? brassAccent : Color.clear)
                            .foregroundColor(mode == m ? .black : .gray)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(2)
            .background(panelBg)
            .clipShape(Capsule())
        }
    }

    // MARK: - 2. Natural 95% Optical Viewfinder + Tap-to-Spot-Meter + Smart Guidance

    private var opticalViewfinder: some View {
        let dofDarkening = dofPreviewActive ? min(0.78, log2(max(1.0, currentAperture / activeLens.maxAperture)) * 0.14) : 0.0
        let focusErr = focusDistanceM - cam.liveEstimatedDistanceM
        let splitShiftPx = max(-14.0, min(14.0, focusErr * 8.0))
        let inFocus = abs(focusErr) < max(0.12, cam.liveEstimatedDistanceM * 0.08)

        return GeometryReader { geo in
            ZStack {
                // Natural live camera preview (ZERO film color preview per SPEC Section 3!)
                CameraPreviewView(session: cam.session)
                    .scaleEffect(CGFloat(activeLens.cropZoomFactor))
                    .clipped()

                // Tap-to-spot-meter layer
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { val in
                                guard !lensCapOn else { return }
                                let pt = val.location
                                let nx = max(0.05, min(0.95, pt.x / max(geo.size.width, 1)))
                                let ny = max(0.05, min(0.95, pt.y / max(geo.size.height, 1)))
                                cam.meterAtPoint(CGPoint(x: nx, y: ny))
                                audio.play(.focusSnapTick)
                                meterReticlePoint = pt
                                withAnimation(.easeOut(duration: 0.15)) { showMeterReticle = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                                    withAnimation(.easeIn(duration: 0.25)) { showMeterReticle = false }
                                }
                            }
                    )

                // DOF preview darkening
                if dofDarkening > 0 {
                    Color.black.opacity(dofDarkening)
                        .allowsHitTesting(false)
                }

                // Matte ground-glass bezel (95% viewfinder coverage)
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.black.opacity(0.85), lineWidth: 10)
                    .allowsHitTesting(false)

                // Spot-meter tap reticle
                if showMeterReticle, let pt = meterReticlePoint {
                    Circle()
                        .stroke(brassAccent, lineWidth: 1.5)
                        .frame(width: 34, height: 34)
                        .position(pt)
                        .allowsHitTesting(false)
                }

                // Microprism Collar + Split-Image Rangefinder Prism
                ZStack {
                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.8, dash: inFocus ? [] : [2, 2]))
                        .foregroundColor(inFocus ? Color.green.opacity(0.8) : Color.white.opacity(0.8))
                        .frame(width: 54, height: 54)

                    Rectangle()
                        .fill(Color.white.opacity(0.7))
                        .frame(width: 32, height: 1)

                    VStack(spacing: 2) {
                        Rectangle()
                            .fill(inFocus ? Color.green : Color.white.opacity(0.9))
                            .frame(width: 2, height: 10)
                            .offset(x: CGFloat(splitShiftPx))
                        Rectangle()
                            .fill(inFocus ? Color.green : Color.white.opacity(0.9))
                            .frame(width: 2, height: 10)
                            .offset(x: CGFloat(-splitShiftPx))
                    }
                }
                .allowsHitTesting(false)

                // Right-edge Match-Needle Optical Light Meter
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text("+").font(.system(size: 10, weight: .bold)).foregroundColor(meterDeflectionEV > 0.4 ? .red : .white.opacity(0.5))
                        ZStack {
                            Rectangle().fill(Color.white.opacity(0.25)).frame(width: 2, height: 64)
                            Circle().stroke(Color.green, lineWidth: 1.5).frame(width: 10, height: 10)
                            Rectangle()
                                .fill(abs(meterDeflectionEV) <= 0.35 ? Color.green : brassAccent)
                                .frame(width: 14, height: 2.5)
                                .offset(y: CGFloat(-meterDeflectionEV / 3.0 * 30.0))
                        }
                        Text("−").font(.system(size: 10, weight: .bold)).foregroundColor(meterDeflectionEV < -0.4 ? .red : .white.opacity(0.5))
                        Text(abs(meterDeflectionEV) <= 0.25 ? "OK" : String(format: "%+.1f", meterDeflectionEV))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(abs(meterDeflectionEV) <= 0.35 ? .green : brassAccent)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .background(Color.black.opacity(0.48))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(.trailing, 14)
                }
                .allowsHitTesting(false)

                // Top Contextual Smart Guidance / Toast Pill
                VStack {
                    contextualSmartPill
                        .padding(.top, 12)
                    Spacer()
                }

                // Bottom Viewfinder LED Readout Bar
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Text("\(Int(activeLens.focalLengthMM))mm")
                            .foregroundColor(.white.opacity(0.75))
                        Text(String(format: "f/%.1f", currentAperture))
                        Text(mode == .aperturePriority ? "A \(formatShutter(effectiveShutterSeconds))" : shutterSpeeds[shutterIndex].label)
                            .foregroundColor(shutterSpeeds[shutterIndex].isSync && mode == .manual ? brassAccent : .green)
                        Spacer()
                        Text(String(format: "ISO %.0f  EC %+.1f", dialISO, exposureCompEV))
                    }
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.green)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.5))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .allowsHitTesting(false)

                // Lens Cap Blackout or Mirror Blackout
                if lensCapOn || mirrorBlackout {
                    Color.black
                        .overlay(
                            Group {
                                if lensCapOn {
                                    Button {
                                        audio.play(.lensCapToggle)
                                        lensCapOn = false
                                    } label: {
                                        Label(l10n.string("slr.hint_cap_on"), systemImage: "circle.dashed")
                                            .font(.caption.monospaced().bold())
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.white.opacity(0.15))
                                            .foregroundColor(.white)
                                            .clipShape(Capsule())
                                    }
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
                        .background(Color.black.opacity(0.68))
                        .clipShape(Circle())
                }
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    @ViewBuilder
    private var contextualSmartPill: some View {
        if let err = cam.lastError {
            Text(err)
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.red.opacity(0.85))
                .foregroundColor(.white)
                .clipShape(Capsule())
        } else if let toast = toastMessage {
            Text(toast)
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.78))
                .foregroundColor(brassAccent)
                .clipShape(Capsule())
        } else if activeRoll == nil {
            Button {
                showingLoadRollSheet = true
            } label: {
                Label(l10n.string("slr.hint_no_film"), systemImage: "film.fill")
                    .font(.caption2.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(brassAccent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if cameraBackOpen {
            Button {
                handleBackLatchTap()
            } label: {
                Label(l10n.string("slr.hint_back_open"), systemImage: "rectangle.portrait.fill")
                    .font(.caption2.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.green)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if let roll = activeRoll, roll.isRewound {
            Button {
                audio.play(.backLatchOpen)
                _ = store.unloadRewoundRoll(for: .slrManual)
                rewindButtonPressed = false
                showToast(l10n.string("slr.unloaded_to_lab"))
            } label: {
                Label(l10n.string("slr.unload_roll"), systemImage: "tray.and.arrow.up.fill")
                    .font(.caption2.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.green)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if rollNeedsRewind {
            Button {
                showingMechanicalDeckSheet = true
            } label: {
                Label(l10n.string("slr.hint_roll_full"), systemImage: "arrow.counterclockwise.circle.fill")
                    .font(.caption2.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
        } else if let roll = activeRoll, !roll.isWound {
            Label(l10n.string("slr.hint_wind_lever"), systemImage: "hand.draw.fill")
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.68))
                .foregroundColor(brassAccent)
                .clipShape(Capsule())
        }
    }

    // MARK: - 3. Tactile Manual Focus Ring + Live DOF + Bayonet Lens Quick Menu

    private var focusAndLensStrip: some View {
        let f = activeLens.focalLengthMM / 1000.0
        let coc = 0.00003
        let hyperfocal = (f * f) / (currentAperture * coc) + f
        let nearM = (hyperfocal * focusDistanceM) / max(hyperfocal + (focusDistanceM - f), 0.01)
        let farM = focusDistanceM >= hyperfocal ? Double.infinity : (hyperfocal * focusDistanceM) / max(hyperfocal - (focusDistanceM - f), 0.01)
        let inFocus = abs(focusDistanceM - cam.liveEstimatedDistanceM) < max(0.12, cam.liveEstimatedDistanceM * 0.08)

        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                // Instant 5-Lens Bayonet Picker Menu (0ms switch when sharing physical sensor!)
                Menu {
                    ForEach(VirtualLensSpec.slrLenses) { lens in
                        Button {
                            audio.play(.apertureClick)
                            activeLens = lens
                            apertureIndex = min(apertureIndex, lens.apertureStops.count - 1)
                            focusDistanceM = max(focusDistanceM, lens.minFocusDistanceM)
                            cam.switchPhysicalLens(lens.physicalLens, previewCropZoom: lens.cropZoomFactor)
                        } label: {
                            Label(lens.displayName, systemImage: lens.id == activeLens.id ? "checkmark" : "camera.aperture")
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(activeLens.displayName)
                            .font(.caption2.monospaced().bold())
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(brassAccent.opacity(0.2))
                    .foregroundColor(brassAccent)
                    .clipShape(Capsule())
                }

                Circle()
                    .fill(inFocus ? Color.green : Color.gray.opacity(0.5))
                    .frame(width: 6, height: 6)

                Text(String(format: "%.2fm", focusDistanceM))
                    .font(.caption2.monospaced().bold())
                    .foregroundColor(inFocus ? .green : .white)

                Spacer()

                Text(farM.isInfinite ? String(format: "DOF %.1fm–∞", nearM) : String(format: "DOF %.1f–%.1fm", nearM, farM))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.cyan)

                Button {
                    audio.play(.apertureClick)
                    dofPreviewActive.toggle()
                } label: {
                    Text("DOF")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(dofPreviewActive ? Color.cyan : Color.white.opacity(0.14))
                        .foregroundColor(dofPreviewActive ? .black : .white)
                        .clipShape(Capsule())
                }
            }

            Slider(value: $focusDistanceM, in: activeLens.minFocusDistanceM...12.0)
                .tint(inFocus ? .green : brassAccent)
                .onChange(of: focusDistanceM) { newVal in
                    cam.applyManualFocus(distanceMeters: newVal, minFocusM: activeLens.minFocusDistanceM)
                    let nowInFocus = abs(newVal - cam.liveEstimatedDistanceM) < max(0.12, cam.liveEstimatedDistanceM * 0.08)
                    if nowInFocus && !wasInFocus {
                        audio.play(.focusSnapTick)
                    }
                    wasInFocus = nowInFocus
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(panelBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 4. Primary Tactile Dials (Aperture & Shutter — Always 1-Tap Visible)

    private var primaryExposureDials: some View {
        VStack(spacing: 6) {
            // Aperture Ring
            HStack(spacing: 6) {
                Text("f/")
                    .font(.caption2.monospaced().bold())
                    .foregroundColor(brassAccent)
                    .frame(width: 18, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(activeLens.apertureStops.indices, id: \.self) { idx in
                            let stop = activeLens.apertureStops[idx]
                            let selected = apertureIndex == idx
                            Button {
                                audio.play(.apertureClick)
                                apertureIndex = idx
                            } label: {
                                Text(stop.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", stop) : String(format: "%.1f", stop))
                                    .font(.caption2.monospaced().bold())
                                    .frame(minWidth: 34, minHeight: 26)
                                    .background(selected ? brassAccent : Color.black.opacity(0.65))
                                    .foregroundColor(selected ? .black : .white)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }

            // Shutter Speed Dial (1/60s Flash Sync highlighted)
            HStack(spacing: 6) {
                Text("T")
                    .font(.caption2.monospaced().bold())
                    .foregroundColor(mode == .aperturePriority ? .cyan : brassAccent)
                    .frame(width: 18, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(shutterSpeeds.indices, id: \.self) { idx in
                            let sp = shutterSpeeds[idx]
                            let selected = shutterIndex == idx && mode == .manual
                            Button {
                                audio.play(.shutterDialDetent)
                                shutterIndex = idx
                                mode = .manual
                            } label: {
                                Text(sp.isSync ? "\(sp.label)⚡" : sp.label)
                                    .font(.caption2.monospaced().bold())
                                    .padding(.horizontal, 7)
                                    .frame(minHeight: 26)
                                    .background(selected ? (sp.isSync ? Color.red : Color.white) : Color.black.opacity(0.65))
                                    .foregroundColor(selected ? .black : (sp.isSync ? brassAccent : (mode == .aperturePriority ? .gray : .white)))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(panelBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 5. Compact Secondary Mechanical Controls Strip (1-Tap Chips)

    private var quickMechanicalControlsStrip: some View {
        HStack(spacing: 6) {
            // ISO & EC quick badge -> opens precision Deck sheet
            Button {
                showingMechanicalDeckSheet = true
            } label: {
                HStack(spacing: 4) {
                    Text("ISO \(Int(dialISO))")
                    Text("•")
                    Text(String(format: "%+.1f", exposureCompEV))
                        .foregroundColor(exposureCompEV == 0 ? .gray : brassAccent)
                }
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(panelBg)
                .foregroundColor(.white)
                .clipShape(Capsule())
            }

            Spacer(minLength: 2)

            compactIconToggle(icon: "bolt.fill", label: flashMounted ? (flashReady ? "GN24" : "\(Int(flashChargeProgress * 100))%") : nil, active: flashMounted, color: .yellow) {
                audio.play(.apertureClick)
                flashMounted.toggle()
                if flashMounted && shutterSpeeds[shutterIndex].seconds < 1.0 / 60.0 && shutterSpeeds[shutterIndex].seconds > 0 {
                    shutterIndex = 7 // snap to 1/60s X-sync
                }
            }

            compactIconToggle(icon: "timer", label: selfTimerArmed ? "10s" : nil, active: selfTimerArmed, color: .cyan) {
                audio.play(.shutterDialDetent)
                selfTimerArmed.toggle()
            }

            compactIconToggle(icon: "square.stack.3d.down.right", label: multipleExposureArmed ? "ME" : nil, active: multipleExposureArmed, color: .purple) {
                audio.play(.shutterDialDetent)
                multipleExposureArmed.toggle()
            }

            compactIconToggle(icon: shutterLocked ? "lock.fill" : "lock.open", label: nil, active: shutterLocked, color: .red) {
                audio.play(.shutterDialDetent)
                shutterLocked.toggle()
            }
        }
    }

    // MARK: - 6. Pinned Bottom Ergonomic Thumb Deck (Advance Lever | Shutter | Deck/Rewind)

    private var bottomThumbDeck: some View {
        HStack(spacing: 12) {
            // Left: Swipe Film Advance Lever (or 1-tap Rewind Deck when roll hits 36/36)
            if rollNeedsRewind {
                Button {
                    showingMechanicalDeckSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.counterclockwise")
                        Text(l10n.string("slr.rewind_btn").uppercased())
                    }
                    .font(.caption.monospaced().bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Color.red.opacity(0.85))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
            } else {
                GeometryReader { geo in
                    let wound = activeRoll?.isWound == true
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black)
                            .overlay(Capsule().stroke(wound ? Color.green.opacity(0.5) : brassAccent.opacity(0.6), lineWidth: 1))
                        Capsule()
                            .fill(wound ? Color.green.opacity(0.32) : brassAccent)
                            .frame(width: max(40, geo.size.width * CGFloat(wound ? 1.0 : leverDragProgress)))
                        Text(wound ? "✓ COCKED" : "WIND →")
                            .font(.caption.monospaced().bold())
                            .foregroundColor(wound ? .green : .white)
                            .frame(maxWidth: .infinity)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 5)
                            .onChanged { val in
                                guard activeRoll?.isWound == false else { return }
                                let p = max(0, min(1, Double(val.translation.width) / max(Double(geo.size.width) - 34.0, 1.0)))
                                if Int(p * 4) > Int(leverDragProgress * 4) {
                                    audio.play(.apertureClick)
                                }
                                leverDragProgress = p
                            }
                            .onEnded { _ in
                                if leverDragProgress >= 0.82 {
                                    if store.windSLRFilm(for: .slrManual, multipleExposureActive: multipleExposureArmed) {
                                        audio.play(.windLeverRatchet)
                                    }
                                }
                                leverDragProgress = 0
                            }
                    )
                }
                .frame(height: 48)
            }

            // Center: Large Mechanical Shutter Release
            Button {
                handleShutterTap()
            } label: {
                ZStack {
                    Circle()
                        .stroke(shutterLocked ? Color.red : (canFireShutter ? Color.white : Color.gray.opacity(0.5)), lineWidth: 3)
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(bulbActive ? Color.red : (canFireShutter ? brassAccent : Color.gray.opacity(0.28)))
                        .frame(width: 54, height: 54)
                    Text(bulbActive ? String(format: "%.1fs", bulbElapsedSeconds) : (shutterSpeeds[shutterIndex].label == "B" && mode == .manual ? "BULB" : "●"))
                        .font(.system(size: bulbActive ? 11 : 13, weight: .bold, design: .monospaced))
                        .foregroundColor(.black)
                }
            }
            .disabled(!canFireShutter && !bulbActive)

            // Right: Mechanical Deck, Back Latch & Rewind Crank Sheet Button
            Button {
                showingMechanicalDeckSheet = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: cameraBackOpen ? "rectangle.portrait.slash.fill" : "dial.medium.fill")
                        .font(.title3)
                    Text(l10n.string("slr.back_deck_btn"))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .frame(width: 64, height: 48)
                .background(cameraBackOpen ? Color.red.opacity(0.8) : panelBg)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.15), lineWidth: 1))
            }
        }
    }

    // MARK: - Actions

    private func showToast(_ text: String) {
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }

    private func closestISOStep(to target: Double) -> Double {
        isoSteps.min(by: { abs($0 - target) < abs($1 - target) }) ?? 400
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
                showToast("#\(frame.frameNumber) ✓")
            case .failure(let err):
                showToast(err.localizedDescription)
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

    private func compactIconToggle(icon: String, label: String?, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.bold())
                if let label = label {
                    Text(label)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(active ? color : panelBg)
            .foregroundColor(active ? .black : .white.opacity(0.85))
            .clipShape(Capsule())
        }
    }
}

// MARK: - SLR Mechanical Deck, Lenses, ISO/EC, Flash & Rewind Crank Sheet

private struct SLRMechanicalDeckSheet: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @Binding var activeLens: VirtualLensSpec
    @Binding var apertureIndex: Int
    @Binding var shutterIndex: Int
    @Binding var dialISO: Double
    @Binding var exposureCompEV: Double
    @Binding var flashMounted: Bool
    @Binding var flashReady: Bool
    @Binding var flashChargeProgress: Double
    @Binding var rewindButtonPressed: Bool
    @Binding var cameraBackOpen: Bool

    let isoSteps: [Double]
    let shutterSpeeds: [(label: String, seconds: Double, isSync: Bool)]
    let onSelectLens: (VirtualLensSpec) -> Void
    let onBackLatchTap: () -> Void
    let onLoadNewRollTap: () -> Void
    let onToast: (String) -> Void

    @State private var lastCrankAngle: Double? = nil
    @Environment(\.dismiss) private var dismiss
    private let audio = MechanicalAudioHaptics.shared

    private var activeRoll: FilmRoll? { store.activeRoll(for: .slrManual) }

    var body: some View {
        NavigationStack {
            List {
                // 1. Rewind Crank & Camera Back (top priority when shooting/unloading!)
                Section(l10n.string("slr.section_rewind")) {
                    if let roll = activeRoll {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("\(roll.filmDisplayName) • \(roll.currentFrameIndex)/\(roll.totalExposures)")
                                    .font(.subheadline.bold())
                                Spacer()
                                Text(String(format: "%.0f%%", roll.rewindProgress * 100))
                                    .font(.caption.monospaced().bold())
                                    .foregroundColor(roll.isRewound ? .green : .orange)
                            }

                            Text(l10n.string("slr.rewind_hint"))
                                .font(.caption2)
                                .foregroundColor(.secondary)

                            HStack(spacing: 14) {
                                Button {
                                    audio.play(.shutterDialDetent)
                                    rewindButtonPressed.toggle()
                                } label: {
                                    Text(rewindButtonPressed ? "R-BTN IN" : "R-RELEASE")
                                        .font(.caption2.monospaced().bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 9)
                                        .background(rewindButtonPressed ? Color.orange : Color.gray.opacity(0.25))
                                        .foregroundColor(rewindButtonPressed ? .black : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)

                                // Real Rotary Rewind Crank
                                ZStack {
                                    Circle()
                                        .stroke(rewindButtonPressed ? Color.orange : Color.gray.opacity(0.4), lineWidth: 2.5)
                                        .frame(width: 60, height: 60)
                                    Circle()
                                        .trim(from: 0, to: CGFloat(roll.rewindProgress))
                                        .stroke(Color.green, lineWidth: 4.5)
                                        .frame(width: 60, height: 60)
                                        .rotationEffect(.degrees(-90))
                                    Image(systemName: "arrow.clockwise")
                                        .font(.title3.bold())
                                        .foregroundColor(rewindButtonPressed ? .orange : .gray)
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 2)
                                        .onChanged { val in
                                            guard rewindButtonPressed, !roll.isRewound else { return }
                                            let angle = atan2(val.location.y - 30, val.location.x - 30)
                                            if let prev = lastCrankAngle {
                                                var delta = angle - prev
                                                if delta > .pi { delta -= 2 * .pi }
                                                if delta < -.pi { delta += 2 * .pi }
                                                if abs(delta) > 0.15 {
                                                    audio.play(.rewindCrankTick)
                                                    let done = store.advanceRewind(for: .slrManual, deltaProgress: abs(delta) / (2.0 * .pi * 4.0))
                                                    lastCrankAngle = angle
                                                    if done {
                                                        onToast(l10n.string("slr.rewound_done"))
                                                    }
                                                }
                                            } else {
                                                lastCrankAngle = angle
                                            }
                                        }
                                        .onEnded { _ in lastCrankAngle = nil }
                                )

                                Spacer()

                                Button {
                                    onBackLatchTap()
                                } label: {
                                    Label(cameraBackOpen ? "CLOSE BACK" : "OPEN BACK", systemImage: cameraBackOpen ? "rectangle.portrait.fill" : "rectangle.portrait.slash")
                                        .font(.caption2.monospaced().bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 9)
                                        .background(cameraBackOpen ? Color.green : Color.red.opacity(0.85))
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }

                            if roll.isRewound {
                                Button {
                                    audio.play(.backLatchOpen)
                                    _ = store.unloadRewoundRoll(for: .slrManual)
                                    rewindButtonPressed = false
                                    onToast(l10n.string("slr.unloaded_to_lab"))
                                    dismiss()
                                } label: {
                                    Text(l10n.string("slr.unload_roll"))
                                        .font(.subheadline.bold())
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        Button {
                            onLoadNewRollTap()
                        } label: {
                            Label(l10n.string("slr.load_film"), systemImage: "film.fill")
                                .font(.subheadline.bold())
                        }
                    }
                }

                // 2. Precision Meter ISO Dial & Exposure Compensation
                Section(l10n.string("slr.section_meter_dials")) {
                    HStack {
                        Text("ISO")
                            .font(.subheadline.monospaced().bold())
                        Spacer()
                        Button("−") { stepISO(-1) }.buttonStyle(.bordered)
                        Text(String(format: "%.0f", dialISO))
                            .font(.subheadline.monospaced().bold())
                            .frame(minWidth: 46)
                        Button("+") { stepISO(1) }.buttonStyle(.bordered)
                        if let roll = activeRoll {
                            Button(l10n.string("slr.sync_dx")) {
                                audio.play(.isoDialDetent)
                                dialISO = isoSteps.min(by: { abs($0 - roll.dxISO) < abs($1 - roll.dxISO) }) ?? 400
                            }
                            .font(.caption2.bold())
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                        }
                    }

                    HStack {
                        Text("EC")
                            .font(.subheadline.monospaced().bold())
                        Spacer()
                        Button("−") { stepEC(-1.0 / 3.0) }.buttonStyle(.bordered)
                        Text(String(format: "%+.1f EV", exposureCompEV))
                            .font(.subheadline.monospaced().bold())
                            .foregroundColor(.orange)
                            .frame(minWidth: 64)
                        Button("+") { stepEC(1.0 / 3.0) }.buttonStyle(.bordered)
                    }
                }

                // 3. 5 Interchangeable Bayonet Lenses
                Section(l10n.string("slr.section_lens")) {
                    ForEach(VirtualLensSpec.slrLenses) { lens in
                        Button {
                            onSelectLens(lens)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(lens.displayName)
                                        .font(.subheadline.bold())
                                        .foregroundColor(.primary)
                                    Text(String(format: "Min %.2fm • Sensor: %@ (%.2fx)", lens.minFocusDistanceM, lens.physicalLens.rawValue, lens.cropZoomFactor))
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if lens.id == activeLens.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.orange)
                                }
                            }
                        }
                    }
                }

                // 4. Hot-Shoe Flash GN24
                Section(l10n.string("slr.section_flash")) {
                    Toggle("Hot-Shoe Flash (GN24 • Sync 1/60s)", isOn: Binding(
                        get: { flashMounted },
                        set: { val in
                            audio.play(.apertureClick)
                            flashMounted = val
                            if val && shutterSpeeds[shutterIndex].seconds < 1.0 / 60.0 && shutterSpeeds[shutterIndex].seconds > 0 {
                                shutterIndex = 7
                            }
                        }
                    ))
                    if flashMounted {
                        HStack {
                            Text(flashReady ? "READY ⚡" : String(format: "CHARGING %.0f%%", flashChargeProgress * 100))
                                .font(.caption.monospaced().bold())
                                .foregroundColor(flashReady ? .green : .orange)
                            Spacer()
                            ProgressView(value: flashChargeProgress)
                                .frame(width: 120)
                                .tint(flashReady ? .green : .orange)
                        }
                    }
                }
            }
            .navigationTitle(l10n.string("slr.deck_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(l10n.string("capture.error_dismiss")) { dismiss() }
                }
            }
        }
    }

    private func stepISO(_ delta: Int) {
        audio.play(.isoDialDetent)
        let curIdx = isoSteps.firstIndex(of: dialISO) ?? 12
        let next = max(0, min(isoSteps.count - 1, curIdx + delta))
        dialISO = isoSteps[next]
    }

    private func stepEC(_ delta: Double) {
        audio.play(.isoDialDetent)
        exposureCompEV = max(-2.0, min(2.0, ((exposureCompEV + delta) * 3.0).rounded() / 3.0))
    }
}

// MARK: - Shared Smart Roll Loader Sheet (Filterable 16 Stocks with Canister Badges)

private func canisterColor(for profile: FilmProfile?) -> Color {
    guard let p = profile else { return Color.gray }
    if p.isSlide { return Color.cyan }
    if p.isBW { return Color(white: 0.78) }
    if p.color_balance_kelvin.value < 4000 { return Color(red: 0.95, green: 0.35, blue: 0.32) }
    if p.id.contains("fuji") { return Color.green }
    return Color(red: 0.96, green: 0.68, blue: 0.16)
}

public struct LoadFilmSheet: View {
    @ObservedObject var store: FilmRollStore
    public let bodyType: CameraBodyType
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    @State private var filter: FilmProcessFilter = .all
    @State private var selectedProfileID: String = "kodak_portra_400"
    @State private var exposures: Int = 36
    @State private var simulateLeaderSlip: Bool = false

    private var allProfiles: [FilmProfile] { FilmProfileLibrary.shared.profiles }

    private var filteredProfiles: [FilmProfile] {
        switch filter {
        case .all: return allProfiles
        case .c41: return allProfiles.filter { !$0.isBW && !$0.isSlide }
        case .e6: return allProfiles.filter { $0.isSlide }
        case .bw: return allProfiles.filter { $0.isBW }
        }
    }

    private var hasActiveRoll: Bool { store.activeRoll(for: bodyType) != nil }

    public init(store: FilmRollStore, bodyType: CameraBodyType, l10n: LanguageManager) {
        self.store = store
        self.bodyType = bodyType
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            Form {
                if hasActiveRoll {
                    Section {
                        Label(l10n.string("roll.already_loaded"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }

                Section {
                    Picker("Filter", selection: $filter) {
                        Text("\(l10n.string("roll.filter_all")) (\(allProfiles.count))").tag(FilmProcessFilter.all)
                        Text("C-41").tag(FilmProcessFilter.c41)
                        Text("E-6").tag(FilmProcessFilter.e6)
                        Text("B&W").tag(FilmProcessFilter.bw)
                    }
                    .pickerStyle(.segmented)
                }

                Section(l10n.string("roll.select_stock")) {
                    ForEach(filteredProfiles) { profile in
                        Button {
                            MechanicalAudioHaptics.shared.play(.apertureClick)
                            selectedProfileID = profile.id
                        } label: {
                            HStack(spacing: 10) {
                                // Color-coded 35mm Canister Badge
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(canisterColor(for: profile))
                                    .frame(width: 24, height: 32)
                                    .overlay(
                                        Text("\(Int(profile.dxISO))")
                                            .font(.system(size: 8, weight: .black, design: .monospaced))
                                            .foregroundColor(.black)
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.display_name)
                                        .foregroundColor(.primary)
                                        .font(.subheadline.bold())
                                    Text("\(profile.recommended_ei != nil ? "EI \(Int(profile.dxISO)) (ISO \(Int(profile.iso_true.value)))" : "ISO \(Int(profile.iso_true.value))") • \(profile.process.value) • \(Int(profile.color_balance_kelvin.value))K")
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
                        if let prof = allProfiles.first(where: { $0.id == selectedProfileID }) ?? allProfiles.first {
                            MechanicalAudioHaptics.shared.play(bodyType == .slrManual ? .backLatchClose : .pnsMotorAdvance)
                            _ = store.loadNewRoll(profile: prof, exposures: exposures, into: bodyType, simulateLeaderSlip: simulateLeaderSlip)
                            dismiss()
                        }
                    } label: {
                        Text(l10n.string("roll.load_button"))
                            .frame(maxWidth: .infinity)
                            .bold()
                    }
                    .disabled(hasActiveRoll)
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
