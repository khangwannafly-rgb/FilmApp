import SwiftUI

// =============================================================================
// Phase 3 + Smart Single-Screen Pocket Cockpit: Point-and-Shoot Cameras (SPEC §5)
// Two authentic bodies:
//   (a) 35mm f/2.8 fixed compact
//   (b) Stepped small-aperture zoom (38 / 50 / 80 / 90 mm — skips 60–76mm low-MP gap)
// Features: interactive sliding clamshell lens cover, brightline viewfinder with
// close-range parallax shift, tap-to-AF/AE-lock + 2-stage half-press shutter with
// green focus & orange flash LEDs, DX-code auto ISO, 5 flash modes, motorized
// auto-advance/rewind, 7-segment orange Date Back, self-timer, panorama.
// =============================================================================

public enum PnSFlashMode: String, CaseIterable, Identifiable {
    case auto = "AUTO"
    case redEye = "RED-EYE"
    case fillOn = "ON"
    case off = "OFF"
    case slowSync = "NIGHT"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .auto: return "bolt.badge.a.fill"
        case .redEye: return "eye.circle.fill"
        case .fillOn: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        case .slowSync: return "moon.stars.fill"
        }
    }

    public func next() -> PnSFlashMode {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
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
    @State private var coverDragOffset: CGFloat = 0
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
    @State private var toastMessage: String? = nil
    @State private var showingLoadSheet: Bool = false

    private let audio = MechanicalAudioHaptics.shared
    private let brassAccent = Color(red: 0.96, green: 0.62, blue: 0.14)
    private let chassisBg = Color(red: 0.09, green: 0.09, blue: 0.11)
    private let panelBg = Color(red: 0.15, green: 0.15, blue: 0.18)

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
        VStack(spacing: 10) {
            bodyAndFilmHeader
            retroTopLCDPanel
            pnsOpticalViewfinder
            if selectedBody == .pnsZoom && lensCoverOpen {
                zoomStepSelector
            }
            compactOneTapFeatureBar
            Spacer(minLength: 4)
            twoStageShutterDeck
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(chassisBg.ignoresSafeArea())
        .preferredColorScheme(.dark)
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

    // MARK: - 1. Body Selector + DX Film Cartridge Pill

    private var bodyAndFilmHeader: some View {
        HStack(spacing: 8) {
            Picker("PnS Body", selection: $selectedBody) {
                Text("35mm f/2.8").tag(CameraBodyType.pnsFixed35)
                Text("Zoom 38–90").tag(CameraBodyType.pnsZoom)
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedBody) { _ in
                audio.play(.pnsMotorAdvance)
                isHalfPressed = false
                afLockedDistanceM = nil
                if lensCoverOpen {
                    cam.switchPhysicalLens(activeLens.physicalLens, previewCropZoom: activeLens.cropZoomFactor)
                }
            }

            Button {
                showingLoadSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "film.fill")
                        .font(.caption2)
                    Text(activeRoll == nil ? l10n.string("slr.load_film") : "DX \(Int(dxISO))")
                        .font(.caption.monospaced().bold())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(activeRoll == nil ? brassAccent : panelBg)
                .foregroundColor(activeRoll == nil ? .black : .white)
                .clipShape(Capsule())
            }
        }
    }

    // MARK: - 2. Authentic Retro Monochrome Top LCD Panel

    private var retroTopLCDPanel: some View {
        HStack(spacing: 10) {
            // Retro LCD screen
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(activeRoll?.filmDisplayName.uppercased() ?? "NO FILM")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text("DX \(Int(dxISO))")
                        Text(flashMode.rawValue)
                        if panoramaEnabled { Text("PANO") }
                        if selfTimerArmed { Text("10s") }
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                }

                Spacer()

                Text(activeRoll.map { String(format: "%02d/%02d", $0.currentFrameIndex, $0.totalExposures) } ?? "--")
                    .font(.system(size: 16, weight: .black, design: .monospaced))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(red: 0.60, green: 0.67, blue: 0.54))
            .foregroundColor(.black)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(0.6), lineWidth: 1.5))

            // Clamshell Power Switch Pill
            Button {
                toggleLensCover(open: !lensCoverOpen)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: lensCoverOpen ? "power.circle.fill" : "power.circle")
                        .font(.callout)
                    Text(lensCoverOpen ? l10n.string("pns.close_cover") : "ON")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
                .frame(width: 56, height: 42)
                .background(lensCoverOpen ? Color.green.opacity(0.85) : Color.white.opacity(0.14))
                .foregroundColor(lensCoverOpen ? .black : .white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - 3. Brightline Viewfinder with Parallax + Interactive Sliding Clamshell Door

    private var pnsOpticalViewfinder: some View {
        let dist = max(0.35, afLockedDistanceM ?? cam.liveEstimatedDistanceM)
        let parallaxShiftPx = CGFloat(min(18.0, 12.0 / dist))
        let prog = programLineExposure

        return GeometryReader { geo in
            ZStack {
                if lensCoverOpen {
                    CameraPreviewView(session: cam.session)
                        .scaleEffect(CGFloat(activeLens.cropZoomFactor))
                        .clipped()

                    // Tap directly on viewfinder to lock Zone AF/AE
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            let nx = max(0.1, min(0.9, location.x / max(geo.size.width, 1)))
                            let ny = max(0.1, min(0.9, location.y / max(geo.size.height, 1)))
                            performHalfPressAF(at: CGPoint(x: nx, y: ny))
                        }

                    // Panorama Mask preview
                    if panoramaEnabled {
                        VStack {
                            Color.black.opacity(0.86).frame(height: geo.size.height * 0.22)
                            Spacer()
                            Color.black.opacity(0.86).frame(height: geo.size.height * 0.22)
                        }
                        .allowsHitTesting(false)
                    }

                    // Brightline Optical Framelines (close-range parallax shift!)
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                        .padding(20)
                        .offset(x: parallaxShiftPx, y: parallaxShiftPx * 0.7)
                        .allowsHitTesting(false)

                    // Center Zone-AF Brackets
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(isHalfPressed ? (afTooCloseWarning ? Color.red : Color.green) : Color.white.opacity(0.8), lineWidth: 1.6)
                        .frame(width: 34, height: 24)
                        .allowsHitTesting(false)

                    // Eyepiece Status LEDs (Green AF + Orange Flash)
                    HStack {
                        Spacer()
                        VStack(spacing: 12) {
                            Circle()
                                .fill(isHalfPressed ? (afTooCloseWarning ? Color.red : Color.green) : Color.green.opacity(0.25))
                                .frame(width: 10, height: 10)
                                .shadow(color: isHalfPressed ? (afTooCloseWarning ? .red : .green) : .clear, radius: 4)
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
                    .allowsHitTesting(false)

                    // Subtle Date Back preview stamp
                    if let stamp = dateBackFormat.format() {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(stamp)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color.orange.opacity(0.9))
                                    .padding(.trailing, 24)
                                    .padding(.bottom, panoramaEnabled ? geo.size.height * 0.24 : 22)
                            }
                        }
                        .allowsHitTesting(false)
                    }

                    // Contextual smart pill / Toast
                    VStack {
                        pnsSmartPill
                            .padding(.top, 10)
                        Spacer()
                    }
                } else {
                    // Interactive Sliding Clamshell Lens Barrier
                    ZStack {
                        LinearGradient(
                            colors: [Color(white: 0.14), Color(white: 0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color.white.opacity(0.08))
                                    .frame(width: 4, height: 90)
                            }
                            Spacer()
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.largeTitle)
                                    .foregroundColor(brassAccent)
                                Text(l10n.string("pns.swipe_cover_hint"))
                                    .font(.caption.monospaced().bold())
                                    .foregroundColor(.white.opacity(0.85))
                                    .multilineTextAlignment(.center)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 20)
                    }
                    .offset(x: coverDragOffset)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        toggleLensCover(open: true)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onChanged { val in
                                coverDragOffset = max(0, val.translation.width)
                            }
                            .onEnded { val in
                                if val.translation.width > 70 {
                                    toggleLensCover(open: true)
                                }
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                    coverDragOffset = 0
                                }
                            }
                    )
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
        }
        .aspectRatio(3.0 / 2.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    @ViewBuilder
    private var pnsSmartPill: some View {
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
                .background(Color.black.opacity(0.75))
                .foregroundColor(afTooCloseWarning ? .red : brassAccent)
                .clipShape(Capsule())
        } else if activeRoll == nil {
            Button {
                showingLoadSheet = true
            } label: {
                Label(l10n.string("pns.hint_no_film"), systemImage: "film.fill")
                    .font(.caption2.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(brassAccent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - 4. Stepped Zoom Bar (38 / 50 / 80 / 90 mm)

    private var zoomStepSelector: some View {
        HStack(spacing: 6) {
            ForEach(VirtualLensSpec.pnsZoomSteps.indices, id: \.self) { idx in
                let step = VirtualLensSpec.pnsZoomSteps[idx]
                let selected = zoomStepIndex == idx
                Button {
                    audio.play(.pnsMotorAdvance)
                    zoomStepIndex = idx
                    cam.switchPhysicalLens(step.physicalLens, previewCropZoom: step.cropZoomFactor)
                } label: {
                    VStack(spacing: 1) {
                        Text("\(Int(step.focalLengthMM))mm")
                            .font(.caption.monospaced().bold())
                        Text(String(format: "f/%.1f", step.maxAperture))
                            .font(.system(size: 9, design: .monospaced))
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(selected ? brassAccent : panelBg)
                    .foregroundColor(selected ? .black : .white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    // MARK: - 5. Compact 1-Tap Feature Strip (Flash Cycler, Date Back, Panorama, 10s Timer)

    private var compactOneTapFeatureBar: some View {
        HStack(spacing: 8) {
            // 1-Tap Flash Mode Cycler
            Button {
                audio.play(.apertureClick)
                flashMode = flashMode.next()
            } label: {
                Label(flashMode.rawValue, systemImage: flashMode.iconName)
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(flashMode == .off ? panelBg : brassAccent)
                    .foregroundColor(flashMode == .off ? .white : .black)
                    .clipShape(Capsule())
            }

            // Date Back Format Menu
            Menu {
                ForEach(DateBackFormat.allCases) { fmt in
                    Button(fmt.rawValue) {
                        audio.play(.apertureClick)
                        dateBackFormat = fmt
                    }
                }
            } label: {
                Label(dateBackFormat == .off ? "DATE OFF" : "DATE", systemImage: "calendar")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(dateBackFormat == .off ? panelBg : Color.orange.opacity(0.85))
                    .foregroundColor(dateBackFormat == .off ? .white : .black)
                    .clipShape(Capsule())
            }

            Spacer(minLength: 2)

            // Panorama Mask Toggle
            Button {
                audio.play(.apertureClick)
                panoramaEnabled.toggle()
            } label: {
                Text("PANO")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(panoramaEnabled ? Color.cyan : panelBg)
                    .foregroundColor(panoramaEnabled ? .black : .white)
                    .clipShape(Capsule())
            }

            // 10s Self-Timer Toggle
            Button {
                audio.play(.apertureClick)
                selfTimerArmed.toggle()
            } label: {
                Label("10s", systemImage: "timer")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(selfTimerArmed ? Color.red : panelBg)
                    .foregroundColor(.white)
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - 6. Pinned Bottom Two-Stage Shutter Deck

    private var twoStageShutterDeck: some View {
        let readyToShoot = lensCoverOpen && activeRoll != nil && activeRoll?.isRewound == false && !cam.isShooting
        let prog = programLineExposure

        return HStack(spacing: 12) {
            // Stage 1: Half-Press AF/AE Lock Button
            Button {
                performHalfPressAF(at: CGPoint(x: 0.5, y: 0.5))
            } label: {
                VStack(spacing: 2) {
                    Text(isHalfPressed ? (afTooCloseWarning ? "TOO CLOSE" : "AF LOCKED") : "HALF-PRESS")
                        .font(.caption2.monospaced().bold())
                    Text(isHalfPressed
                         ? String(format: "%.1fm • f/%.1f", afLockedDistanceM ?? cam.liveEstimatedDistanceM, prog.aperture)
                         : "AF / AE LOCK")
                        .font(.system(size: 10, design: .monospaced))
                }
                .frame(minWidth: 112, minHeight: 54)
                .padding(.horizontal, 10)
                .background(isHalfPressed ? (afTooCloseWarning ? Color.red : Color.green) : panelBg)
                .foregroundColor(isHalfPressed ? .black : .white)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.15), lineWidth: 1))
            }
            .disabled(!readyToShoot)

            // Stage 2: Full-Press Shutter Release
            Button {
                triggerPnSShutter()
            } label: {
                ZStack {
                    Capsule()
                        .fill(readyToShoot ? brassAccent : Color.gray.opacity(0.28))
                        .frame(height: 54)
                    Text(l10n.string("capture.shutter").uppercased())
                        .font(.headline.monospaced().bold())
                        .foregroundColor(.black)
                }
            }
            .disabled(!readyToShoot)
        }
    }

    // MARK: - Actions

    private func toggleLensCover(open: Bool) {
        audio.play(open ? .pnsMotorAdvance : .lensCapToggle)
        withAnimation(.easeInOut(duration: 0.22)) {
            lensCoverOpen = open
        }
        if open {
            cam.start(physicalLens: activeLens.physicalLens)
        } else {
            isHalfPressed = false
            afLockedDistanceM = nil
            cam.stop()
        }
    }

    private func performHalfPressAF(at point: CGPoint) {
        audio.play(.apertureClick)
        isHalfPressed = true
        cam.triggerAutoFocusLock(at: point) { distM in
            afLockedDistanceM = distM
            afTooCloseWarning = distM < activeLens.minFocusDistanceM
            if afTooCloseWarning {
                showToast(String(format: "TOO CLOSE (%.2fm < %.2fm)", distM, activeLens.minFocusDistanceM))
            } else {
                audio.play(.focusSnapTick)
                showToast(String(format: "AF %.2fm • f/%.1f", distM, programLineExposure.aperture))
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if toastMessage == text {
                toastMessage = nil
            }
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
            afTooCloseWarning = false
            switch res {
            case .success(let frame):
                audio.play(.pnsMotorAdvance)
                if let updated = store.activeRoll(for: selectedBody), updated.currentFrameIndex >= updated.totalExposures {
                    _ = store.advanceRewind(for: selectedBody, deltaProgress: 1.0)
                    _ = store.unloadRewoundRoll(for: selectedBody)
                    showToast("Auto-rewind ✓ → Lab")
                } else {
                    showToast("#\(frame.frameNumber) ✓")
                }
            case .failure(let err):
                showToast(err.localizedDescription)
            }
        }
    }
}
