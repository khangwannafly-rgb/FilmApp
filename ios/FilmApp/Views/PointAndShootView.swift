import SwiftUI

// =============================================================================
// Phase 3: Compact Point-and-Shoot Cameras (SPEC Section 5)
// Two authentic bodies:
//   (a) 35mm f/2.8 fixed compact
//   (b) Stepped small-aperture zoom (38 / 50 / 80 / 90 mm — skips 60–76mm low-MP gap)
// Features: sliding clamshell lens cover, brightline viewfinder with close-range
// parallax shift, 2-stage half-press AF/AE lock + green focus & orange flash LEDs,
// zone AF + min-focus blur, program line AE, DX-code auto ISO, 5 flash modes,
// motorized auto-load/advance/rewind, 7-segment orange Date Back, self-timer, panorama.
// =============================================================================

public enum PnSFlashMode: String, CaseIterable, Identifiable {
    case auto = "AUTO"
    case redEye = "RED-EYE"
    case fillOn = "ON"
    case off = "OFF"
    case slowSync = "NIGHT"

    public var id: String { rawValue }
}

public enum DateBackFormat: String, CaseIterable, Identifiable {
    case off = "OFF"
    case yyMMdd = "'YY MM DD"
    case ddMMyy = "DD MM 'YY"
    case mmDDyy = "MM DD 'YY"

    public var id: String { rawValue }

    public func format(_ date: Date = Date()) -> String? {
        guard self != .off else { return nil }
        let cal = Calendar.current
        let y = cal.component(.year, from: date) % 100
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        switch self {
        case .off: return nil
        case .yyMMdd: return String(format: "'%02d %02d %02d", y, m, d)
        case .ddMMyy: return String(format: "%02d %02d '%02d", d, m, y)
        case .mmDDyy: return String(format: "%02d %02d '%02d", m, d, y)
        }
    }
}

public struct PointAndShootView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager
    @StateObject private var cam = AnalogCaptureController()

    @State private var selectedBody: CameraBodyType = .pnsFixed35
    @State private var zoomStepIndex: Int = 0 // 0:38, 1:50, 2:80, 3:90
    @State private var lensCoverOpen: Bool = false
    @State private var flashMode: PnSFlashMode = .auto
    @State private var dateBackFormat: DateBackFormat = .yyMMdd
    @State private var panoramaEnabled: Bool = false
    @State private var selfTimerArmed: Bool = false
    @State private var selfTimerRemaining: Int = 0

    // Half-press AF/AE lock state
    @State private var isHalfPressed: Bool = false
    @State private var afLockedDistanceM: Double? = nil
    @State private var afTooCloseWarning: Bool = false
    @State private var flashReady: Bool = true
    @State private var statusBanner: String? = nil
    @State private var showingLoadSheet: Bool = false

    private let audio = MechanicalAudioHaptics.shared

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    private var activeRoll: FilmRoll? { store.activeRoll(for: selectedBody) }

    private var activeLens: VirtualLensSpec {
        if selectedBody == .pnsFixed35 { return VirtualLensSpec.pnsFixed35 }
        return VirtualLensSpec.pnsZoomSteps[zoomStepIndex]
    }

    /// Automatic DX-code ISO (defaults to ISO 100 if no DX canister; reads EI 3200 on Delta 3200, EI 800 on CineStill 800T)
    private var dxISO: Double { activeRoll?.dxISO ?? 100.0 }

    /// Program Line AE: maps scene EV + DX ISO -> authentic compact aperture & shutter speed
    private var programLineExposure: (aperture: Double, shutter: Double, willFireFlash: Bool) {
        let evTarget = cam.liveEV100 + log2(dxISO / 100.0)
        let fMin = activeLens.maxAperture
        let fMax = activeLens.minAperture
        let slowLimit = (flashMode == .slowSync) ? 0.5 : (1.0 / 30.0)
        let fastLimit = 1.0 / 500.0

        // Compact PnS program line keeps lens wide-open in low light, stops down progressively in sun
        var f = fMin
        var t = (f * f) / pow(2.0, evTarget)
        if t < fastLimit {
            t = fastLimit
            f = min(fMax, sqrt(t * pow(2.0, evTarget)))
        } else if t > slowLimit {
            t = slowLimit
        }

        let needFlash: Bool
        switch flashMode {
        case .off: needFlash = false
        case .fillOn, .slowSync: needFlash = true
        case .auto, .redEye: needFlash = (cam.liveEV100 + log2(dxISO / 100.0)) < 9.5
        }
        return (f, t, needFlash)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Body Selector (35mm f/2.8 Fixed vs Stepped Zoom 38/50/80/90mm)
                    Picker("PnS Body", selection: $selectedBody) {
                        Text("35mm f/2.8").tag(CameraBodyType.pnsFixed35)
                        Text("Zoom 38–90mm").tag(CameraBodyType.pnsZoom)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedBody) { _ in
                        audio.play(.pnsMotorAdvance)
                        cam.switchPhysicalLens(activeLens.physicalLens, previewCropZoom: activeLens.cropZoomFactor)
                    }

                    // Clamshell Sliding Lens Cover Switch + LCD Panel
                    clamshellAndLCDHeader

                    // Optical Brightline Viewfinder with Close-Range Parallax Shift
                    pnsOpticalViewfinder

                    // Stepped Zoom Controls (only on Zoom body: 38, 50, 80, 90mm)
                    if selectedBody == .pnsZoom && lensCoverOpen {
                        zoomStepSelector
                    }

                    // Flash, Date Back, Panorama, Self-Timer Row
                    compactControlsPanel

                    // Two-Stage Shutter Release (Stage 1 Lock AF/AE, Stage 2 Shoot!)
                    twoStageShutterBar
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .background(Color(red: 0.11, green: 0.11, blue: 0.13).ignoresSafeArea())
            .navigationTitle("Point & Shoot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingLoadSheet = true
                    } label: {
                        Label(activeRoll == nil ? l10n.string("slr.load_film") : "DX \(Int(dxISO))", systemImage: "film.fill")
                            .font(.caption.bold())
                    }
                }
            }
            .onAppear {
                if lensCoverOpen { cam.start(physicalLens: activeLens.physicalLens) }
            }
            .onDisappear {
                cam.stop()
            }
            .sheet(isPresented: $showingLoadSheet) {
                LoadFilmSheet(store: store, bodyType: selectedBody, l10n: l10n)
            }
        }
    }

    private var clamshellAndLCDHeader: some View {
        VStack(spacing: 8) {
            HStack {
                // Sliding Clamshell Power Cover
                Button {
                    audio.play(lensCoverOpen ? .lensCapToggle : .pnsMotorAdvance)
                    lensCoverOpen.toggle()
                    if lensCoverOpen {
                        cam.start(physicalLens: activeLens.physicalLens)
                    } else {
                        cam.stop()
                    }
                } label: {
                    Label(lensCoverOpen ? l10n.string("pns.cover_open") : l10n.string("pns.cover_closed"), systemImage: lensCoverOpen ? "power.circle.fill" : "power.circle")
                        .font(.caption.monospaced().bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(lensCoverOpen ? Color.green : Color.gray.opacity(0.35))
                        .foregroundColor(lensCoverOpen ? .black : .white)
                        .clipShape(Capsule())
                }

                Spacer()

                // Classic Monochrome Top LCD Segment Display
                HStack(spacing: 10) {
                    Text("DX \(Int(dxISO))")
                    Text(activeRoll.map { String(format: "%02d", $0.currentFrameIndex) } ?? "--")
                        .font(.system(.subheadline, design: .monospaced).bold())
                    Text(flashMode.rawValue)
                    if panoramaEnabled { Text("PANO") }
                }
                .font(.caption2.monospaced().bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(red: 0.62, green: 0.68, blue: 0.56))
                .foregroundColor(.black)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            if let banner = statusBanner ?? cam.lastError {
                Text(banner)
                    .font(.caption2.monospaced())
                    .foregroundColor(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.orange.opacity(0.2))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var pnsOpticalViewfinder: some View {
        // Real parallax offset between offset optical viewfinder window and taking lens at close distance
        let dist = max(0.35, afLockedDistanceM ?? cam.liveEstimatedDistanceM)
        let parallaxShiftPx = CGFloat(min(18.0, 12.0 / dist))
        let prog = programLineExposure

        return ZStack {
            if lensCoverOpen {
                CameraPreviewView(session: cam.session)
                    .scaleEffect(CGFloat(activeLens.cropZoomFactor))
                    .clipped()
            } else {
                Color.black
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "eye.slash.fill").font(.largeTitle).foregroundColor(.gray)
                            Text(l10n.string("pns.slide_to_power"))
                                .font(.caption.monospaced())
                                .foregroundColor(.gray)
                        }
                    )
            }

            if lensCoverOpen {
                // Panorama Mask preview
                if panoramaEnabled {
                    VStack {
                        Color.black.opacity(0.85).frame(height: 52)
                        Spacer()
                        Color.black.opacity(0.85).frame(height: 52)
                    }
                }

                // Brightline Optical Framelines (shifted by close-range parallax!)
                RoundedRectangle(cornerRadius: 2)
                    .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                    .padding(22)
                    .offset(x: parallaxShiftPx, y: parallaxShiftPx * 0.7)

                // Center Zone-AF Brackets
                RoundedRectangle(cornerRadius: 2)
                    .stroke(isHalfPressed ? (afTooCloseWarning ? Color.red : Color.green) : Color.white.opacity(0.8), lineWidth: 1.5)
                    .frame(width: 34, height: 24)

                // Status LEDs (Green AF + Orange Flash Ready/Charging) on right side of eyepiece
                HStack {
                    Spacer()
                    VStack(spacing: 12) {
                        Circle()
                            .fill(isHalfPressed ? (afTooCloseWarning ? Color.red : Color.green) : Color.green.opacity(0.25))
                            .frame(width: 10, height: 10)
                            .shadow(color: isHalfPressed ? .green : .clear, radius: 4)
                        Circle()
                            .fill(prog.willFireFlash ? (flashReady ? Color.orange : Color.orange.opacity(0.3)) : Color.gray.opacity(0.25))
                            .frame(width: 10, height: 10)
                            .shadow(color: (prog.willFireFlash && flashReady) ? .orange : .clear, radius: 4)
                    }
                    .padding(8)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
                    .padding(.trailing, 10)
                }

                // Subtle Date Back preview corner if enabled
                if let stamp = dateBackFormat.format() {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Text(stamp)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(Color.orange.opacity(0.85))
                                .padding(.trailing, 26)
                                .padding(.bottom, panoramaEnabled ? 58 : 26)
                        }
                    }
                }
            }

            if selfTimerRemaining > 0 {
                Text("\(selfTimerRemaining)s")
                    .font(.system(size: 38, weight: .bold, design: .monospaced))
                    .foregroundColor(.red)
                    .padding(12)
                    .background(Color.black.opacity(0.7))
                    .clipShape(Circle())
            }
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.45), lineWidth: 1))
    }

    private var zoomStepSelector: some View {
        HStack(spacing: 8) {
            Text("ZOOM")
                .font(.caption2.monospaced().bold())
                .foregroundColor(.gray)
            ForEach(VirtualLensSpec.pnsZoomSteps.indices, id: \.self) { idx in
                let step = VirtualLensSpec.pnsZoomSteps[idx]
                Button {
                    audio.play(.pnsMotorAdvance)
                    zoomStepIndex = idx
                    cam.switchPhysicalLens(step.physicalLens, previewCropZoom: step.cropZoomFactor)
                } label: {
                    Text("\(Int(step.focalLengthMM))mm")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(zoomStepIndex == idx ? Color.orange : Color.white.opacity(0.12))
                        .foregroundColor(zoomStepIndex == idx ? .black : .white)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var compactControlsPanel: some View {
        VStack(spacing: 8) {
            // Flash Mode Picker
            HStack {
                Image(systemName: "bolt.fill").foregroundColor(.orange)
                Picker("Flash", selection: $flashMode) {
                    ForEach(PnSFlashMode.allCases) { fm in
                        Text(fm.rawValue).tag(fm)
                    }
                }
                .pickerStyle(.segmented)
            }

            // Date Back + Panorama + Self Timer
            HStack(spacing: 8) {
                Menu {
                    ForEach(DateBackFormat.allCases) { fmt in
                        Button(fmt.rawValue) { dateBackFormat = fmt }
                    }
                } label: {
                    Label("DATE: \(dateBackFormat.rawValue)", systemImage: "calendar")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(dateBackFormat == .off ? Color.white.opacity(0.1) : Color.orange.opacity(0.85))
                        .foregroundColor(dateBackFormat == .off ? .white : .black)
                        .clipShape(Capsule())
                }

                Button {
                    audio.play(.apertureClick)
                    panoramaEnabled.toggle()
                } label: {
                    Text("PANORAMA")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(panoramaEnabled ? Color.cyan : Color.white.opacity(0.1))
                        .foregroundColor(panoramaEnabled ? .black : .white)
                        .clipShape(Capsule())
                }

                Button {
                    audio.play(.apertureClick)
                    selfTimerArmed.toggle()
                } label: {
                    Text("10s")
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(selfTimerArmed ? Color.red : Color.white.opacity(0.1))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }

                Spacer()
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var twoStageShutterBar: some View {
        let readyToShoot = lensCoverOpen && activeRoll != nil && activeRoll?.isRewound == false && !cam.isShooting
        return HStack(spacing: 14) {
            // Stage 1: Half-Press AF/AE Lock Button
            Button {
                audio.play(.apertureClick)
                isHalfPressed = true
                cam.triggerAutoFocusLock { distM in
                    afLockedDistanceM = distM
                    afTooCloseWarning = distM < activeLens.minFocusDistanceM
                    statusBanner = afTooCloseWarning
                        ? String(format: "TOO CLOSE (%.2fm < %.2fm) — shot will be blurred!", distM, activeLens.minFocusDistanceM)
                        : String(format: "AF/AE LOCKED %.2fm (f/%.1f)", distM, programLineExposure.aperture)
                }
            } label: {
                VStack(spacing: 2) {
                    Text("STAGE 1")
                        .font(.caption2.monospaced().bold())
                    Text("AF / AE LOCK")
                        .font(.system(size: 10, design: .monospaced))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(isHalfPressed ? Color.green : Color.white.opacity(0.15))
                .foregroundColor(isHalfPressed ? .black : .white)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .disabled(!readyToShoot)

            // Stage 2: Full Press Shutter Release
            Button {
                triggerPnSShutter()
            } label: {
                ZStack {
                    Capsule()
                        .fill(readyToShoot ? Color.orange : Color.gray.opacity(0.35))
                        .frame(height: 54)
                    Text(l10n.string("capture.shutter").uppercased())
                        .font(.headline.monospaced().bold())
                        .foregroundColor(.black)
                }
            }
            .disabled(!readyToShoot)
        }
    }

    private func triggerPnSShutter() {
        if selfTimerArmed {
            selfTimerArmed = false
            selfTimerRemaining = 10
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { timer in
                audio.play(.selfTimerBeep)
                selfTimerRemaining -= 1
                if selfTimerRemaining <= 0 {
                    timer.invalidate()
                    executePnSCapture()
                }
            }
        } else {
            executePnSCapture()
        }
    }

    private func executePnSCapture() {
        guard let roll = activeRoll else { return }
        let prog = programLineExposure
        let focusDist = afLockedDistanceM ?? cam.liveEstimatedDistanceM

        let willFireFlash = prog.willFireFlash && flashReady
        audio.play(.pnsLeafShutter)
        if willFireFlash {
            flashReady = false
            audio.play(.flashChargeWhine)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { flashReady = true }
        }

        let params = AnalogShotParams(
            body: selectedBody,
            lensSpec: activeLens,
            apertureVirtual: prog.aperture,
            shutterVirtualSeconds: prog.shutter,
            dialISO: dxISO,
            filmTrueISO: roll.isoTrue,
            sceneKelvin: cam.liveSceneKelvin,
            focusDistanceM: max(activeLens.minFocusDistanceM, focusDist),
            useFlash: willFireFlash,
            redEyePreFlash: flashMode == .redEye,
            lensCapOn: false,
            multipleExposure: false,
            dateBackStamp: dateBackFormat.format(),
            panoramaMask: panoramaEnabled
        )

        cam.captureLatentFrame(params: params, store: store) { res in
            isHalfPressed = false
            afLockedDistanceM = nil
            switch res {
            case .success(let frame):
                audio.play(.pnsMotorAdvance)
                if let updated = store.activeRoll(for: selectedBody), updated.currentFrameIndex >= updated.totalExposures {
                    // Authentic motorized auto-rewind at end of roll!
                    _ = store.advanceRewind(for: selectedBody, deltaProgress: 1.0)
                    _ = store.unloadRewoundRoll(for: selectedBody)
                    statusBanner = "Roll finished! Motorized auto-rewind completed → ready in Lab."
                } else {
                    statusBanner = "Frame #\(frame.frameNumber) captured & auto-wound."
                }
            case .failure(let err):
                statusBanner = err.localizedDescription
            }
        }
    }
}
