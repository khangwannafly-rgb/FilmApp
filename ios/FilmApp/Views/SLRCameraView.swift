import SwiftUI
import UIKit

// =============================================================================
// Modern UI (Mockup B — Tactile Dual-Axis): Mechanical 35mm SLR Camera
// Complies with docs/spec/6-features.md §1 & docs/SPEC.md §4:
// - Full-screen natural optical viewfinder (NEVER shows film color look!)
// - Translucent glass panels, large clear numbers, ONE accent color (#F59E0B)
// - Right-edge vertical slim gesture dial (Focus with helicoid steps & snap haptic)
// - Bottom parallel slim gesture dials (Aperture & Shutter) — zero tab switching
// - Swipeable card carousels for Lens & Film pickers
// - Preserves 100% mechanical SLR rules: M/A, split-image + microprism, match-needle,
//   DOF preview, lens cap, wind lever, Bulb, 10s timer, ME, lock, flash GN24,
//   R-release + rotary rewind crank, camera back latch with permanent light leak.
// =============================================================================

public enum SLRExposureMode: String, CaseIterable {
    case manual = "M"
    case aperturePriority = "A"
}

private enum SLROverlayMode {
    case none
    case lensCarousel
    case filmCarousel
    case filterCarousel
}

private enum SLRMeteringMode: String, CaseIterable {
    case centerWeighted = "CW"
    case spot = "SPOT"
}

private enum SLRRightAxisMode {
    case focus
    case zoom
}

public struct SLRCameraView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @StateObject private var cam = AnalogCaptureController()

    // Mechanical SLR Controls State (Data-driven from LensLibrary!)
    @State private var activeLens: VirtualLensSpec = LensLibrary.shared.lens(for: "zeiss_planar_50_f14") ?? VirtualLensSpec.slrLenses[0]
    @State private var currentFocalMM: Double = 50.0
    @State private var zoomPinchStartFocal: Double? = nil
    @State private var rightAxisMode: SLRRightAxisMode = .focus
    @State private var apertureIndex: Int = 2 // f/2.8
    @State private var shutterIndex: Int = 8  // 1/125s
    @State private var focusStepIndex: Int = 11 // ~2.0m
    @State private var mode: SLRExposureMode = .manual
    @State private var dialISO: Double = 400
    @State private var exposureCompEV: Double = 0.0
    @State private var wasInFocus: Bool = false
    @State private var lensMountAnimating: Bool = false

    // Physical Screw-In Optical Filter & Optical Viewfinder Aids
    @State private var activeFilter: OpticalFilterSpec? = nil
    @State private var meteringMode: SLRMeteringMode = .centerWeighted
    @State private var gridStyle: ViewfinderGridStyle = .off
    @State private var horizonLevelEnabled: Bool = false
    @State private var wasHorizonLevel: Bool = false
    @State private var showDOFScale: Bool = true
    @State private var isViewVisible: Bool = false
    @State private var bulbTargetNotified: Bool = false
    @AppStorage("filmapp_volume_shutter") private var volumeShutterEnabled: Bool = true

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

    // Tap-to-spot-meter reticle feedback
    @State private var meterReticlePoint: CGPoint? = nil
    @State private var showMeterReticle: Bool = false

    // Film Advance Lever & Rewind State
    @State private var leverDragOffset: CGFloat = 0
    @State private var rewindButtonPressed: Bool = false
    @State private var cameraBackOpen: Bool = false

    // Hot-Shoe Flash State (GN 24m @ ISO 100, 3.5s recycle)
    @State private var flashMounted: Bool = false
    @State private var flashReady: Bool = true
    @State private var flashChargeProgress: Double = 1.0

    // Modern Overlays, Deck Sheet, Alerts & Toast
    @State private var activeOverlay: SLROverlayMode = .none
    @State private var showingMechanicalDeckSheet: Bool = false
    @State private var showingBackOpenAlert: Bool = false
    @State private var toastMessage: String? = nil

    private let shutterSpeeds: [(label: String, seconds: Double, isSync: Bool)] = [
        ("B", 0.0, false), ("1\"", 1.0, false), ("1/2", 0.5, false), ("1/4", 0.25, false),
        ("1/8", 0.125, false), ("1/15", 1.0 / 15.0, false), ("1/30", 1.0 / 30.0, false),
        ("1/60", 1.0 / 60.0, true), ("1/125", 1.0 / 125.0, false), ("1/250", 1.0 / 250.0, false),
        ("1/500", 1.0 / 500.0, false), ("1/1000", 1.0 / 1000.0, false)
    ]

    private let isoSteps: [Double] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 6400]
    private let focusStopCount: Int = 24
    private let audio = MechanicalAudioHaptics.shared

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    private var activeRoll: FilmRoll? { store.activeRoll(for: .slrManual) }
    private var activeFilmProfile: FilmProfile? {
        activeRoll.flatMap { FilmProfileLibrary.shared.profile(for: $0.filmID) }
    }

    /// True TTL scene EV after optical filter attenuation (filter factor)
    private var ttlEV100: Double {
        cam.liveEV100 - (activeFilter?.filter_factor_stops ?? 0.0)
    }

    private var dofInfo: (nearM: Double, farM: Double?, hyperfocalM: Double) {
        OpticalDOFMath.dofRangeM(
            focalLengthMM: effectiveFocalMM,
            apertureF: currentAperture,
            focusDistanceM: focusDistanceM
        )
    }

    private var longExposureReciprocity: (metered: Double, corrected: Double, extraStops: Double, isEstimated: Bool)? {
        guard let profile = activeFilmProfile else { return nil }
        let isBulb = (mode == .manual && shutterSpeeds[shutterIndex].label == "B")
        let metered = ExposureMath.meteredShutterSeconds(
            ev100Scene: ttlEV100 - exposureCompEV,
            dialISO: dialISO,
            aperture: currentAperture
        )
        let refTime = isBulb ? max(1.0, metered) : effectiveShutterSeconds
        guard isBulb || refTime >= 1.0 || metered >= 1.0 else { return nil }
        let targetMeter = isBulb ? max(1.0, min(600.0, metered)) : max(1.0, min(600.0, refTime))
        let res = profile.reciprocityCorrectedSeconds(meteredSeconds: targetMeter)
        guard isBulb || res.compensationStops >= 0.08 else { return nil }
        return (targetMeter, res.correctedSeconds, res.compensationStops, res.isEstimated)
    }

    private var effectiveFocalMM: Double {
        activeLens.is_zoom ? currentFocalMM : activeLens.focal_length_mm
    }

    private var activeApertureStops: [Double] {
        activeLens.apertureStops(atFocalLength: effectiveFocalMM)
    }

    private var currentAperture: Double {
        let stops = activeApertureStops
        return stops[min(apertureIndex, max(0, stops.count - 1))]
    }

    /// Preview crop scale matched strictly to the ACTUALLY running physical camera (eliminates 77mm FOV jump!)
    private var livePreviewCropScale: CGFloat {
        let baseFocal = cam.activePhysicalLens.nominalFocalLengthMM
        return CGFloat(max(1.0, min(6.0, effectiveFocalMM / max(baseFocal, 1.0))))
    }

    private var effectiveOutputMP: Double {
        VirtualLensSpec.effectiveOutputMegapixels(atFocalLength: effectiveFocalMM)
    }

    private var isLowResolutionUnder3MP: Bool {
        VirtualLensSpec.isUnder3MP(atFocalLength: effectiveFocalMM)
    }

    private var zoomIndexBinding: Binding<Int> {
        Binding<Int>(
            get: {
                let minF = Int(round(activeLens.focal_length_min_mm))
                let maxF = Int(round(activeLens.focal_length_max_mm))
                return max(0, min(maxF - minF, Int(round(currentFocalMM)) - minF))
            },
            set: { newIdx in
                let minF = activeLens.focal_length_min_mm
                let maxF = activeLens.focal_length_max_mm
                applyZoomFocalLength(min(maxF, max(minF, minF + Double(newIdx))))
            }
        )
    }

    /// Logarithmic helicoid focus distance curve matching authentic 35mm SLR focus throws
    private var focusDistanceM: Double {
        if activeLens.isPinhole { return 5.0 }
        let minD = activeLens.minFocusDistanceM
        let maxD = 15.0
        let t = Double(max(0, min(focusStopCount - 1, focusStepIndex))) / Double(focusStopCount - 1)
        return minD * pow(maxD / minD, t)
    }

    private var focusReadoutText: String {
        if activeLens.isPinhole || focusStepIndex >= focusStopCount - 1 { return "∞" }
        let d = focusDistanceM
        return d < 1.0 ? String(format: "%.2fm", d) : String(format: "%.1fm", d)
    }

    private var isInFocus: Bool {
        abs(focusDistanceM - cam.liveEstimatedDistanceM) < max(0.14, cam.liveEstimatedDistanceM * 0.09)
    }

    private var effectiveShutterSeconds: Double {
        if mode == .aperturePriority {
            let metered = ExposureMath.meteredShutterSeconds(
                ev100Scene: ttlEV100 - exposureCompEV,
                dialISO: dialISO,
                aperture: currentAperture
            )
            return max(1.0 / 1000.0, min(1.0, metered))
        }
        let s = shutterSpeeds[shutterIndex].seconds
        return s > 0 ? s : max(0.5, bulbElapsedSeconds)
    }

    private var meterDeflectionEV: Double {
        let target = ExposureMath.deltaStop(
            ev100Scene: ttlEV100 - exposureCompEV,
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
        ZStack {
            // LAYER 0: Full-Screen Natural Optical Viewfinder (NEVER applies film look!)
            fullScreenOpticalViewfinder

            // LAYER 1: Subtle Top & Bottom Gradient Scrims for High Legibility
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(0.68), Color.clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 120)
                Spacer()
                LinearGradient(colors: [Color.clear, Color.black.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 250)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // LAYER 2: Left-Edge Slim Optical Match-Needle Meter
            HStack {
                leftVerticalExposureMeter
                    .padding(.leading, 12)
                Spacer()
            }
            .allowsHitTesting(false)

            // LAYER 3: Right-Edge Slim Vertical Gesture Dial (Focus / Free Zoom — Mockup B Dual-Axis!)
            if activeOverlay == .none {
                HStack {
                    Spacer()
                    if activeLens.is_zoom && rightAxisMode == .zoom {
                        let zCount = max(2, Int(round(activeLens.focal_length_max_mm - activeLens.focal_length_min_mm)) + 1)
                        SlimVerticalGestureDial(
                            axisLabel: l10n.string("ui.zoom_short"),
                            readoutText: "\(Int(round(effectiveFocalMM)))mm",
                            isAccentActive: true,
                            itemCount: zCount,
                            selectedIndex: zoomIndexBinding,
                            tickSound: .apertureClick,
                            stepPoints: 5,
                            onAxisTap: { rightAxisMode = .focus }
                        )
                        .frame(height: 230)
                        .padding(.trailing, 10)
                        .padding(.bottom, 64)
                    } else {
                        SlimVerticalGestureDial(
                            axisLabel: l10n.string("ui.focus_short"),
                            readoutText: focusReadoutText,
                            isAccentActive: isInFocus,
                            itemCount: focusStopCount,
                            selectedIndex: $focusStepIndex,
                            tickSound: .apertureClick,
                            stepPoints: 12,
                            onAxisTap: activeLens.is_zoom ? { rightAxisMode = .zoom } : nil,
                            onIndexChanged: { _ in
                                guard !activeLens.isPinhole else { return }
                                cam.applyManualFocus(distanceMeters: focusDistanceM, minFocusM: activeLens.minFocusDistanceM)
                                let nowInFocus = isInFocus
                                if nowInFocus && !wasInFocus {
                                    audio.play(.focusSnapTick)
                                }
                                wasInFocus = nowInFocus
                            }
                        )
                        .frame(height: 230)
                        .padding(.trailing, 10)
                        .padding(.bottom, 64)
                    }
                }
            }

            // LAYER 4: Top Minimal Glass HUD + Optical Strip + Smart Pill + Bottom Dual-Axis Controls
            VStack(spacing: 0) {
                topMinimalHUD
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                opticalUtilityStrip
                    .padding(.horizontal, 14)
                    .padding(.top, 6)

                contextualSmartPill
                    .padding(.top, 6)

                Spacer()

                if activeOverlay == .none {
                    if showDOFScale && !activeLens.isPinhole {
                        dofAndReciprocityRow
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                    } else if longExposureReciprocity != nil {
                        dofAndReciprocityRow
                            .padding(.horizontal, 14)
                            .padding(.bottom, 6)
                    }

                    bottomDualAxisDeck
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }

            // Hardware Volume Button Shutter Listener (active only while SLR camera is visible & no modal open)
            HardwareVolumeShutterListener(
                isEnabled: isViewVisible && volumeShutterEnabled && activeOverlay == .none && !showingMechanicalDeckSheet,
                onTrigger: {
                    if canFireShutter || bulbActive {
                        handleShutterTap()
                    }
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)

            // LAYER 5: Swipeable Lens / Film Card Carousel Overlay
            if activeOverlay != .none {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                            activeOverlay = .none
                        }
                    }

                VStack {
                    Spacer()
                    if activeOverlay == .lensCarousel {
                        LensCarouselOverlay(
                            lenses: VirtualLensSpec.slrLenses,
                            activeLensID: activeLens.id,
                            l10n: l10n,
                            onSelect: { lens in
                                selectLens(lens)
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                    activeOverlay = .none
                                }
                            },
                            onClose: {
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                    activeOverlay = .none
                                }
                            }
                        )
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if activeOverlay == .filmCarousel {
                        FilmCarouselOverlay(
                            store: store,
                            bodyType: .slrManual,
                            l10n: l10n,
                            onClose: {
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                    activeOverlay = .none
                                }
                            },
                            onOpenRewindDeck: {
                                showingMechanicalDeckSheet = true
                            }
                        )
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if activeOverlay == .filterCarousel {
                        OpticalFilterCarouselOverlay(
                            filters: OpticalFilterLibrary.shared.filters,
                            activeFilterID: activeFilter?.id,
                            l10n: l10n,
                            onSelect: { flt in
                                activeFilter = flt
                                if let flt = flt {
                                    showToast("\(flt.code) • -\(String(format: "%.1f", flt.filter_factor_stops)) EV")
                                } else {
                                    showToast(l10n.string("filter.removed_toast"))
                                }
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                    activeOverlay = .none
                                }
                            },
                            onClose: {
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                    activeOverlay = .none
                                }
                            }
                        )
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            isViewVisible = true
            if let roll = activeRoll {
                dialISO = closestISOStep(to: roll.dxISO)
            }
            cam.start(physicalLens: activeLens.physicalLens)
            if horizonLevelEnabled {
                cam.setHorizonLevelEnabled(true)
            }
        }
        .onChange(of: activeRoll?.id) { _ in
            if let roll = activeRoll {
                dialISO = closestISOStep(to: roll.dxISO)
            }
        }
        .onChange(of: horizonLevelEnabled) { enabled in
            cam.setHorizonLevelEnabled(enabled)
        }
        .onChange(of: cam.horizonRollDegrees) { deg in
            guard horizonLevelEnabled else { return }
            let nowLevel = abs(deg) <= 1.2
            if nowLevel && !wasHorizonLevel {
                audio.play(.horizonLevelSnap)
            }
            wasHorizonLevel = nowLevel
        }
        .onDisappear {
            isViewVisible = false
            cam.stop()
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
                shutterLocked: $shutterLocked,
                selfTimerArmed: $selfTimerArmed,
                multipleExposureArmed: $multipleExposureArmed,
                dofPreviewActive: $dofPreviewActive,
                lensCapOn: $lensCapOn,
                rewindButtonPressed: $rewindButtonPressed,
                cameraBackOpen: $cameraBackOpen,
                showDOFScale: $showDOFScale,
                horizonLevelEnabled: $horizonLevelEnabled,
                gridStyle: $gridStyle,
                volumeShutterEnabled: $volumeShutterEnabled,
                isoSteps: isoSteps,
                shutterSpeeds: shutterSpeeds,
                onSelectLens: selectLens,
                onBackLatchTap: handleBackLatchTap,
                onLoadNewRollTap: {
                    showingMechanicalDeckSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                            activeOverlay = .filmCarousel
                        }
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
                showToast("LIGHT LEAK • \(fogged) exp")
            }
        } message: {
            Text(l10n.string("slr.back_warning_msg"))
        }
    }

    // MARK: - Layer 0: Full-Screen Natural Optical Viewfinder

    private var fullScreenOpticalViewfinder: some View {
        let dofDarkening = dofPreviewActive ? min(0.76, log2(max(1.0, currentAperture / activeLens.maxAperture)) * 0.14) : 0.0
        let focusErr = focusDistanceM - cam.liveEstimatedDistanceM
        let splitShiftPx = max(-14.0, min(14.0, focusErr * 8.0))
        let sharp = isInFocus

        return GeometryReader { geo in
            ZStack {
                CameraPreviewView(session: cam.session, videoGravity: .resizeAspectFill)
                    .scaleEffect(livePreviewCropScale)
                    .blur(radius: cam.isTransitioningSensor ? 6 : 0)
                    .opacity(lensMountAnimating ? 0.35 : 1.0)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .animation(.easeOut(duration: 0.14), value: cam.isTransitioningSensor)

                // Tap-to-spot-meter + 2-finger Pinch Free Zoom (on zoom lenses)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                guard activeLens.is_zoom, activeOverlay == .none else { return }
                                if zoomPinchStartFocal == nil { zoomPinchStartFocal = currentFocalMM }
                                let target = (zoomPinchStartFocal ?? currentFocalMM) * Double(scale)
                                applyZoomFocalLength(target)
                            }
                            .onEnded { _ in
                                zoomPinchStartFocal = nil
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { val in
                                guard !lensCapOn, activeOverlay == .none, abs(val.translation.width) < 6, abs(val.translation.height) < 6 else { return }
                                let pt = val.location
                                let nx = max(0.05, min(0.95, pt.x / max(geo.size.width, 1)))
                                let ny = max(0.05, min(0.95, pt.y / max(geo.size.height, 1)))
                                meteringMode = .spot
                                cam.meterAtPoint(CGPoint(x: nx, y: ny))
                                audio.play(.focusSnapTick)
                                meterReticlePoint = pt
                                withAnimation(.easeOut(duration: 0.14)) { showMeterReticle = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                                    withAnimation(.easeIn(duration: 0.22)) { showMeterReticle = false }
                                }
                            }
                    )

                if dofDarkening > 0 {
                    Color.black.opacity(dofDarkening)
                        .allowsHitTesting(false)
                }

                // Subtle 3:2 optical framing lines + optional focusing screen grid
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    if gridStyle != .off {
                        OpticalCompositionGridOverlay(style: gridStyle)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .padding(.horizontal, 18)
                .padding(.top, 96)
                .padding(.bottom, 185)
                .allowsHitTesting(false)

                // Electronic Spirit Level (CoreMotion Horizon Hairline)
                if horizonLevelEnabled {
                    ElectronicHorizonOverlay(rollDegrees: cam.horizonRollDegrees)
                        .offset(y: -48)
                }

                // Tap spot-meter reticle (single accent color)
                if showMeterReticle, let pt = meterReticlePoint {
                    Circle()
                        .stroke(ModernCameraTheme.accent, lineWidth: 1.5)
                        .frame(width: 38, height: 38)
                        .position(pt)
                        .allowsHitTesting(false)
                }

                // Optical Split-Image Prism & Microprism Collar
                ZStack {
                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.6, dash: sharp ? [] : [2, 2.5]))
                        .foregroundColor(sharp ? ModernCameraTheme.accent : Color.white.opacity(0.75))
                        .frame(width: 58, height: 58)

                    Rectangle()
                        .fill(Color.white.opacity(0.65))
                        .frame(width: 36, height: 1)

                    VStack(spacing: 2) {
                        Rectangle()
                            .fill(sharp ? ModernCameraTheme.accent : Color.white.opacity(0.92))
                            .frame(width: 2, height: 11)
                            .offset(x: CGFloat(splitShiftPx))
                        Rectangle()
                            .fill(sharp ? ModernCameraTheme.accent : Color.white.opacity(0.92))
                            .frame(width: 2, height: 11)
                            .offset(x: CGFloat(-splitShiftPx))
                    }
                }
                .offset(y: -48)
                .allowsHitTesting(false)

                // Lens Cap or Mirror Blackout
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
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .modernGlass(cornerRadius: 20, strong: true)
                                            .foregroundColor(ModernCameraTheme.accent)
                                    }
                                }
                            }
                        )
                }

                if selfTimerRemaining > 0 {
                    Text("\(selfTimerRemaining)")
                        .font(.system(size: 56, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(ModernCameraTheme.accent)
                        .padding(24)
                        .modernGlass(cornerRadius: 48, strong: true)
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Minimal Translucent HUD

    private var topMinimalHUD: some View {
        HStack(alignment: .center, spacing: 10) {
            // Large Clear Exposure Counter + Film Info
            Button {
                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                    activeOverlay = activeRoll == nil ? .filmCarousel : .none
                }
                if activeRoll != nil {
                    showingMechanicalDeckSheet = true
                }
            } label: {
                HStack(spacing: 8) {
                    Text(activeRoll.map { String(format: "%02d", $0.currentFrameIndex) } ?? "E")
                        .font(.system(size: 24, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(rollNeedsRewind ? ModernCameraTheme.accent : .white)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeRoll?.filmDisplayName ?? l10n.string("ui.no_film_short"))
                            .font(.caption.bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(activeRoll.map { "ISO \(Int(dialISO)) • \($0.currentFrameIndex)/\($0.totalExposures)" } ?? "35mm SLR")
                            .font(.system(size: 10, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(ModernCameraTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16)
            }

            Spacer()

            // Quick Mode M / A + Live EV Readout + DOF / Deck Indicator
            HStack(spacing: 6) {
                Button {
                    audio.play(.shutterDialDetent)
                    mode = (mode == .manual) ? .aperturePriority : .manual
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundColor(ModernCameraTheme.accent)
                        .frame(width: 30, height: 30)
                        .modernGlass(cornerRadius: 15)
                }

                // Live EV deviation readout
                Text(abs(meterDeflectionEV) <= 0.25 ? "EV 0.0" : String(format: "EV %+.1f", meterDeflectionEV))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(abs(meterDeflectionEV) <= 0.35 ? ModernCameraTheme.accent : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .modernGlass(cornerRadius: 15)

                // Mechanical Deck & Accessories Button (Flash / Timer / ME / Lock / Rewind / Back)
                Button {
                    showingMechanicalDeckSheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: cameraBackOpen ? "rectangle.portrait.slash.fill" : "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(hasSecondaryModeActive ? ModernCameraTheme.accent : .white)
                            .frame(width: 34, height: 30)
                            .modernGlass(cornerRadius: 15)

                        if hasSecondaryModeActive {
                            Circle()
                                .fill(ModernCameraTheme.accent)
                                .frame(width: 6, height: 6)
                                .offset(x: -2, y: 2)
                        }
                    }
                }
            }
        }
    }

    private var hasSecondaryModeActive: Bool {
        flashMounted || selfTimerArmed || multipleExposureArmed || shutterLocked || dofPreviewActive || lensCapOn || cameraBackOpen || activeFilter != nil || cam.isExposureLocked
    }

    // MARK: - Slim Optical Utility Strip (Filter | Metering / AE-L | Grid | Horizon Level)

    private var opticalUtilityStrip: some View {
        HStack(spacing: 6) {
            // Screw-in Optical Filter Button
            Button {
                audio.play(.apertureClick)
                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                    activeOverlay = (activeOverlay == .filterCarousel) ? .none : .filterCarousel
                }
            } label: {
                HStack(spacing: 5) {
                    if let flt = activeFilter {
                        Circle()
                            .fill(ModernCameraTheme.color(hex: flt.swatch_hex))
                            .frame(width: 8, height: 8)
                        Text(flt.code)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.accent)
                    } else {
                        Image(systemName: "camera.filters")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                        Text(l10n.string("filter.short_label"))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .modernGlass(cornerRadius: 12)
            }

            // Metering Mode toggle (Center-Weighted <-> Spot)
            Button {
                audio.play(.apertureClick)
                if meteringMode == .spot {
                    meteringMode = .centerWeighted
                    cam.setCenterWeightedMetering()
                    showToast(l10n.string("slr.meter_cw"))
                } else {
                    meteringMode = .spot
                    showToast(l10n.string("slr.meter_spot_hint"))
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: meteringMode == .spot ? "scope" : "camera.metering.center.weighted")
                        .font(.system(size: 10, weight: .semibold))
                    Text(meteringMode.rawValue)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundColor(meteringMode == .spot ? ModernCameraTheme.accent : .white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .modernGlass(cornerRadius: 12)
            }

            // AE-L Exposure Lock Button
            Button {
                audio.play(.shutterDialDetent)
                let next = !cam.isExposureLocked
                cam.setExposureLocked(next)
                showToast(next ? l10n.string("slr.ael_locked") : l10n.string("slr.ael_unlocked"))
            } label: {
                Text("AE-L")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(cam.isExposureLocked ? .black : .white.opacity(0.85))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(cam.isExposureLocked ? ModernCameraTheme.accent : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(cam.isExposureLocked ? ModernCameraTheme.accent : ModernCameraTheme.borderSubtle, lineWidth: 1)
                    )
                    .background(
                        Group {
                            if !cam.isExposureLocked {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .overlay(Color.black.opacity(0.4).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)))
                            }
                        }
                    )
            }

            Spacer()

            // Focusing Screen Composition Grid Cycle
            Button {
                audio.play(.apertureClick)
                gridStyle = gridStyle.next()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "grid")
                        .font(.system(size: 10, weight: .semibold))
                    if gridStyle != .off {
                        Text(gridStyle.rawValue)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    }
                }
                .foregroundColor(gridStyle != .off ? ModernCameraTheme.accent : .white.opacity(0.8))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .modernGlass(cornerRadius: 12)
            }

            // Electronic Spirit Level Toggle
            Button {
                audio.play(.apertureClick)
                horizonLevelEnabled.toggle()
            } label: {
                Image(systemName: "level")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(horizonLevelEnabled ? ModernCameraTheme.accent : .white.opacity(0.8))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .modernGlass(cornerRadius: 12)
            }
        }
    }

    // MARK: - Live DOF / Hyperfocal & Reciprocity Guidance Strip

    private var dofAndReciprocityRow: some View {
        HStack(spacing: 8) {
            if showDOFScale && !activeLens.isPinhole {
                let d = dofInfo
                HStack(spacing: 6) {
                    Text("DOF \(OpticalDOFMath.formatDistance(d.nearM))–\(OpticalDOFMath.formatDistance(d.farM))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(.white.opacity(0.9))
                    Text("• H \(OpticalDOFMath.formatDistance(d.hyperfocalM))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(ModernCameraTheme.textSecondary)
                    Button {
                        snapFocusToHyperfocal()
                    } label: {
                        Text("HYP")
                            .font(.system(size: 9, weight: .black, design: .monospaced))
                            .foregroundColor(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(ModernCameraTheme.accent)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .modernGlass(cornerRadius: 12)
            }

            Spacer(minLength: 4)

            if let rec = longExposureReciprocity {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 9.5, weight: .bold))
                    Text(String(format: "%.1fs→%.1fs (+%.1fEV)", rec.metered, rec.corrected, rec.extraStops))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                    if rec.isEstimated {
                        Text("EST")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .opacity(0.75)
                    }
                }
                .foregroundColor(ModernCameraTheme.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .modernGlass(cornerRadius: 12, strong: true)
            }
        }
    }

    // MARK: - Left Slim Vertical Optical Meter

    private var leftVerticalExposureMeter: some View {
        let clampedNorm = max(-1.0, min(1.0, meterDeflectionEV / 2.5))
        return VStack(spacing: 6) {
            Text("+")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(meterDeflectionEV > 0.35 ? ModernCameraTheme.accent : ModernCameraTheme.textMuted)
            ZStack {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 2.5, height: 92)
                Rectangle()
                    .fill(Color.white.opacity(0.7))
                    .frame(width: 10, height: 1.5)
                Circle()
                    .fill(ModernCameraTheme.accent)
                    .frame(width: 9, height: 9)
                    .offset(y: CGFloat(-clampedNorm * 40.0))
                    .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.85), value: clampedNorm)
            }
            Text("−")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(meterDeflectionEV < -0.35 ? ModernCameraTheme.accent : ModernCameraTheme.textMuted)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 7)
        .modernGlass(cornerRadius: 16)
        .padding(.bottom, 64)
    }

    // MARK: - Contextual Smart Guidance / Toast Pill

    @ViewBuilder
    private var contextualSmartPill: some View {
        if let err = cam.lastError {
            Text(err)
                .font(.caption2.monospaced().bold())
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16, strong: true)
        } else if let toast = toastMessage {
            Text(toast)
                .font(.caption2.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16, strong: true)
        } else if activeRoll == nil {
            Button {
                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                    activeOverlay = .filmCarousel
                }
            } label: {
                Label(l10n.string("slr.hint_no_film"), systemImage: "film.fill")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(ModernCameraTheme.accent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if cameraBackOpen {
            Button {
                handleBackLatchTap()
            } label: {
                Label(l10n.string("slr.hint_back_open"), systemImage: "rectangle.portrait.fill")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(ModernCameraTheme.accent)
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
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(ModernCameraTheme.accent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if rollNeedsRewind {
            Button {
                showingMechanicalDeckSheet = true
            } label: {
                Label(l10n.string("slr.hint_roll_full"), systemImage: "arrow.counterclockwise.circle.fill")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(ModernCameraTheme.accent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if let roll = activeRoll, !roll.isWound {
            Label(l10n.string("slr.hint_wind_lever"), systemImage: "arrow.clockwise")
                .font(.caption2.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16)
        } else if isLowResolutionUnder3MP {
            Label(String(format: "%@ (%.1fMP)", l10n.string("ui.low_res_warning"), effectiveOutputMP), systemImage: "exclamationmark.triangle.fill")
                .font(.caption2.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16)
        }
    }

    // MARK: - Bottom Dual-Axis Translucent Deck (Aperture + Shutter Dials + Floating Thumb Dock)

    private var bottomDualAxisDeck: some View {
        let apertureText = currentAperture.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "f/%.0f", currentAperture)
            : String(format: "f/%.1f", currentAperture)
        let shutterText = (mode == .aperturePriority)
            ? "A \(formatShutter(effectiveShutterSeconds))"
            : (shutterSpeeds[shutterIndex].isSync ? "\(shutterSpeeds[shutterIndex].label)⚡" : shutterSpeeds[shutterIndex].label)

        return VStack(spacing: 10) {
            // Dual Slim Horizontal Gesture Dials (always ready — zero tab switching!)
            VStack(spacing: 7) {
                SlimHorizontalGestureDial(
                    label: l10n.string("ui.aperture_short"),
                    valueText: apertureText,
                    isAccentValue: true,
                    itemCount: activeApertureStops.count,
                    selectedIndex: $apertureIndex,
                    tickSound: .apertureClick,
                    stepPoints: 22
                )

                SlimHorizontalGestureDial(
                    label: l10n.string("ui.shutter_short"),
                    valueText: shutterText,
                    isAccentValue: shutterSpeeds[shutterIndex].isSync && mode == .manual,
                    itemCount: shutterSpeeds.count,
                    selectedIndex: $shutterIndex,
                    tickSound: .shutterDialDetent,
                    stepPoints: 20,
                    onUserAdjust: {
                        if mode != .manual { mode = .manual }
                    }
                )
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .modernGlass(cornerRadius: 20)

            // Floating Thumb Dock: Lens Card | Advance + Shutter | Film Card
            HStack(spacing: 10) {
                // Left: Lens Carousel Trigger Card
                Button {
                    audio.play(.apertureClick)
                    withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                        activeOverlay = .lensCarousel
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activeLens.brand.uppercased())
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.textMuted)
                        Text(activeLens.is_zoom ? "\(Int(round(effectiveFocalMM)))mm" : activeLens.displayName)
                            .font(.caption.monospaced().bold())
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: 94, minHeight: 52, alignment: .leading)
                    .modernGlass(cornerRadius: 16)
                }

                Spacer(minLength: 4)

                // Center: Tactile Advance Lever (Swipe or Tap) + Minimal Circular Shutter
                HStack(spacing: 10) {
                    if rollNeedsRewind {
                        Button {
                            showingMechanicalDeckSheet = true
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.black)
                                .frame(width: 46, height: 46)
                                .background(ModernCameraTheme.accent)
                                .clipShape(Circle())
                        }
                    } else {
                        let wound = activeRoll?.isWound == true
                        ZStack {
                            Circle()
                                .fill(Color.clear)
                                .frame(width: 46, height: 46)
                                .modernGlass(cornerRadius: 23)
                                .overlay(
                                    Circle()
                                        .strokeBorder(wound ? ModernCameraTheme.accent.opacity(0.6) : ModernCameraTheme.accent, lineWidth: 1.5)
                                )
                            Image(systemName: wound ? "checkmark" : "arrow.clockwise")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(wound ? .white : ModernCameraTheme.accent)
                                .rotationEffect(.degrees(Double(leverDragOffset) * 2.5))
                        }
                        .onTapGesture {
                            guard activeRoll?.isWound == false else { return }
                            if store.windSLRFilm(for: .slrManual, multipleExposureActive: multipleExposureArmed) {
                                audio.play(.windLeverRatchet)
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { val in
                                    guard activeRoll?.isWound == false else { return }
                                    leverDragOffset = max(0, min(60, val.translation.width))
                                }
                                .onEnded { val in
                                    if val.translation.width >= 32, activeRoll?.isWound == false {
                                        if store.windSLRFilm(for: .slrManual, multipleExposureActive: multipleExposureArmed) {
                                            audio.play(.windLeverRatchet)
                                        }
                                    }
                                    withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.8)) {
                                        leverDragOffset = 0
                                    }
                                }
                        )
                    }

                    // Minimalist Single-Accent Shutter Button
                    Button {
                        handleShutterTap()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(shutterLocked ? Color.white.opacity(0.25) : (canFireShutter ? Color.white : Color.white.opacity(0.35)), lineWidth: 2.5)
                                .frame(width: 68, height: 68)
                            Circle()
                                .fill(bulbActive ? Color.white : (canFireShutter ? ModernCameraTheme.accent : Color.white.opacity(0.18)))
                                .frame(width: 56, height: 56)
                            if bulbActive {
                                Text(String(format: "%.1fs", bulbElapsedSeconds))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundColor(.black)
                            } else if shutterLocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption.bold())
                                    .foregroundColor(.white.opacity(0.75))
                            } else if shutterSpeeds[shutterIndex].label == "B" && mode == .manual {
                                Text("B")
                                    .font(.system(size: 16, weight: .black, design: .monospaced))
                                    .foregroundColor(.black)
                            }
                        }
                    }
                    .disabled(!canFireShutter && !bulbActive)
                }

                Spacer(minLength: 4)

                // Right: Film Carousel Trigger Card
                Button {
                    audio.play(.apertureClick)
                    withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                        activeOverlay = .filmCarousel
                    }
                } label: {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(l10n.string("ui.film_short"))
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.textMuted)
                        Text(activeRoll?.filmDisplayName ?? l10n.string("ui.no_film_short"))
                            .font(.caption.monospaced().bold())
                            .foregroundColor(ModernCameraTheme.accent)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: 94, minHeight: 52, alignment: .trailing)
                    .modernGlass(cornerRadius: 16)
                }
            }
        }
    }

    // MARK: - Actions

    private func selectLens(_ lens: VirtualLensSpec) {
        withAnimation(.easeInOut(duration: 0.14)) { lensMountAnimating = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.easeOut(duration: 0.18)) { lensMountAnimating = false }
        }
        activeLens = lens
        currentFocalMM = lens.focal_length_mm
        rightAxisMode = lens.is_zoom ? .zoom : .focus
        let stops = lens.apertureStops(atFocalLength: currentFocalMM)
        apertureIndex = min(apertureIndex, max(0, stops.count - 1))
        let targetCam = VirtualLensSpec.physicalCamera(forFocalLength: currentFocalMM)
        cam.switchPhysicalLens(targetCam, previewCropZoom: lens.cropZoomFactor(atFocalLength: currentFocalMM))
    }

    private func applyZoomFocalLength(_ rawFocal: Double) {
        let clamped = max(activeLens.focal_length_min_mm, min(activeLens.focal_length_max_mm, rawFocal))
        let rounded = clamped.rounded()
        guard abs(rounded - currentFocalMM) >= 0.5 else { return }
        currentFocalMM = rounded
        let stops = activeLens.apertureStops(atFocalLength: rounded)
        apertureIndex = min(apertureIndex, max(0, stops.count - 1))
        let desiredCam = VirtualLensSpec.physicalCamera(forFocalLength: rounded)
        if desiredCam != cam.activePhysicalLens {
            cam.switchPhysicalLens(desiredCam, previewCropZoom: activeLens.cropZoomFactor(atFocalLength: rounded))
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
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

    private func snapFocusToHyperfocal() {
        let hM = dofInfo.hyperfocalM
        let minD = activeLens.minFocusDistanceM
        let maxD = 15.0
        let clamped = max(minD, min(maxD, hM))
        let t = log(clamped / minD) / max(log(maxD / minD), 1e-6)
        let idx = max(0, min(focusStopCount - 1, Int(round(t * Double(focusStopCount - 1)))))
        focusStepIndex = idx
        cam.applyManualFocus(distanceMeters: focusDistanceM, minFocusM: minD)
        audio.play(.focusSnapTick)
        showToast("HYP • \(OpticalDOFMath.formatDistance(focusDistanceM))")
    }

    private func handleShutterTap() {
        if mode == .manual && shutterSpeeds[shutterIndex].label == "B" {
            if !bulbActive {
                bulbActive = true
                bulbTargetNotified = false
                bulbStartDate = Date()
                bulbElapsedSeconds = 0.0
                let targetRecip = longExposureReciprocity?.corrected
                audio.play(.slrMirrorShutter)
                mirrorBlackout = true
                Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
                    if !bulbActive {
                        timer.invalidate()
                        return
                    }
                    if let start = bulbStartDate {
                        bulbElapsedSeconds = Date().timeIntervalSince(start)
                        if let tgt = targetRecip, !bulbTargetNotified, bulbElapsedSeconds >= tgt {
                            bulbTargetNotified = true
                            audio.play(.selfTimerBeep)
                        }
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
        let meterTag = cam.isExposureLocked ? "AE-L" : meteringMode.rawValue
        let params = AnalogShotParams(
            body: .slrManual,
            lensSpec: activeLens,
            actualFocalLengthMM: effectiveFocalMM,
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
            panoramaMask: false,
            opticalFilterID: activeFilter?.id,
            meteringMode: meterTag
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
}

// MARK: - SLR Mechanical Deck Sheet (Rewind Crank, Back Latch, ISO/EC, Switches, Flash GN24)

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
    @Binding var shutterLocked: Bool
    @Binding var selfTimerArmed: Bool
    @Binding var multipleExposureArmed: Bool
    @Binding var dofPreviewActive: Bool
    @Binding var lensCapOn: Bool
    @Binding var rewindButtonPressed: Bool
    @Binding var cameraBackOpen: Bool
    @Binding var showDOFScale: Bool
    @Binding var horizonLevelEnabled: Bool
    @Binding var gridStyle: ViewfinderGridStyle
    @Binding var volumeShutterEnabled: Bool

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
                // 1. Rewind Crank & Camera Back
                Section(l10n.string("slr.section_rewind")) {
                    if let roll = activeRoll {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("\(roll.filmDisplayName) • \(roll.currentFrameIndex)/\(roll.totalExposures)")
                                    .font(.subheadline.bold())
                                Spacer()
                                Text(String(format: "%.0f%%", roll.rewindProgress * 100))
                                    .font(.caption.monospaced().bold())
                                    .foregroundColor(ModernCameraTheme.accent)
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
                                        .background(rewindButtonPressed ? ModernCameraTheme.accent : Color.gray.opacity(0.25))
                                        .foregroundColor(rewindButtonPressed ? .black : .primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)

                                ZStack {
                                    Circle()
                                        .stroke(rewindButtonPressed ? ModernCameraTheme.accent : Color.gray.opacity(0.4), lineWidth: 2.5)
                                        .frame(width: 60, height: 60)
                                    Circle()
                                        .trim(from: 0, to: CGFloat(roll.rewindProgress))
                                        .stroke(ModernCameraTheme.accent, lineWidth: 4.5)
                                        .frame(width: 60, height: 60)
                                        .rotationEffect(.degrees(-90))
                                    Image(systemName: "arrow.clockwise")
                                        .font(.title3.bold())
                                        .foregroundColor(rewindButtonPressed ? ModernCameraTheme.accent : .gray)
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
                                        .background(cameraBackOpen ? ModernCameraTheme.accent : Color.white.opacity(0.16))
                                        .foregroundColor(cameraBackOpen ? .black : .white)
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
                                .tint(ModernCameraTheme.accent)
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
                            .monospacedDigit()
                            .frame(minWidth: 46)
                        Button("+") { stepISO(1) }.buttonStyle(.bordered)
                        if let roll = activeRoll {
                            Button(l10n.string("slr.sync_dx")) {
                                audio.play(.isoDialDetent)
                                dialISO = isoSteps.min(by: { abs($0 - roll.dxISO) < abs($1 - roll.dxISO) }) ?? 400
                            }
                            .font(.caption2.bold())
                            .buttonStyle(.borderedProminent)
                            .tint(ModernCameraTheme.accent)
                        }
                    }

                    HStack {
                        Text("EC")
                            .font(.subheadline.monospaced().bold())
                        Spacer()
                        Button("−") { stepEC(-1.0 / 3.0) }.buttonStyle(.bordered)
                        Text(String(format: "%+.1f EV", exposureCompEV))
                            .font(.subheadline.monospaced().bold())
                            .monospacedDigit()
                            .foregroundColor(ModernCameraTheme.accent)
                            .frame(minWidth: 64)
                        Button("+") { stepEC(1.0 / 3.0) }.buttonStyle(.bordered)
                    }
                }

                // 3. Mechanical Switches (DOF, Lens Cap, 10s Timer, Multiple Exposure, Shutter Lock)
                Section(l10n.string("ui.section_camera_switches")) {
                    Toggle(l10n.string("ui.dof_preview"), isOn: $dofPreviewActive)
                    Toggle(l10n.string("slr.cap_on"), isOn: $lensCapOn)
                    Toggle("10s Self-Timer", isOn: $selfTimerArmed)
                    Toggle("ME (Multiple Exposure)", isOn: $multipleExposureArmed)
                    Toggle("Shutter Lock", isOn: $shutterLocked)
                }
                .tint(ModernCameraTheme.accent)

                // 3b. Optical Viewfinder & Ergonomic Aids
                Section(l10n.string("slr.section_viewfinder_aids")) {
                    Toggle(l10n.string("slr.toggle_dof_scale"), isOn: $showDOFScale)
                    Toggle(l10n.string("slr.toggle_horizon"), isOn: $horizonLevelEnabled)
                    Picker(l10n.string("slr.grid_style"), selection: $gridStyle) {
                        ForEach(ViewfinderGridStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    Toggle(l10n.string("slr.toggle_volume_shutter"), isOn: $volumeShutterEnabled)
                }
                .tint(ModernCameraTheme.accent)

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
                    .tint(ModernCameraTheme.accent)
                    if flashMounted {
                        HStack {
                            Text(flashReady ? "READY ⚡" : String(format: "CHARGING %.0f%%", flashChargeProgress * 100))
                                .font(.caption.monospaced().bold())
                                .foregroundColor(ModernCameraTheme.accent)
                            Spacer()
                            ProgressView(value: flashChargeProgress)
                                .frame(width: 120)
                                .tint(ModernCameraTheme.accent)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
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

// MARK: - Compatibility Wrapper for LoadFilmSheet

public struct LoadFilmSheet: View {
    @ObservedObject var store: FilmRollStore
    public let bodyType: CameraBodyType
    @ObservedObject var l10n: LanguageManager
    @Environment(\.dismiss) private var dismiss

    public init(store: FilmRollStore, bodyType: CameraBodyType, l10n: LanguageManager) {
        self.store = store
        self.bodyType = bodyType
        self.l10n = l10n
    }

    public var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            FilmCarouselOverlay(store: store, bodyType: bodyType, l10n: l10n) {
                dismiss()
            }
            .padding()
        }
        .preferredColorScheme(.dark)
    }
}
