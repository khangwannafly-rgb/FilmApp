import SwiftUI

// =============================================================================
// Modern UI (Mockup B — Tactile Dual-Axis): Compact Point-and-Shoot Cameras
// Complies with docs/spec/6-features.md §1 & docs/SPEC.md §5:
// - Full-screen optical brightline viewfinder with close-range parallax shift
// - Full-screen interactive sliding clamshell lens cover when powered off
// - Right-edge vertical SlimGestureDial for Zoom (38 / 50 / 80 / 90mm — ready for
//   continuous 38–90mm free zoom in the Free Zoom step!)
// - Translucent glass panels, large clear numbers, ONE accent color (#F59E0B)
// - Swipeable FilmCarouselOverlay, 2-stage AF/AE Lock, DX auto ISO, 5 flash modes,
//   motorized auto-advance & auto-rewind, Date Back, Panorama, 10s self-timer.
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
    @State private var pnsZoomFocalMM: Double = 38.0 // Continuous 38..90mm Free Zoom!
    @State private var pinchStartFocal: Double? = nil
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
    @State private var showingFilmCarousel: Bool = false
    @State private var isViewVisible: Bool = false
    @AppStorage("filmapp_volume_shutter") private var volumeShutterEnabled: Bool = true

    private let audio = MechanicalAudioHaptics.shared

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    private var activeRoll: FilmRoll? { store.activeRoll(for: selectedBody) }

    private var activeLens: VirtualLensSpec {
        if selectedBody == .pnsFixed35 { return VirtualLensSpec.pnsFixed35 }
        return VirtualLensSpec.pnsZoomContinuous
    }

    private var effectiveFocalMM: Double {
        selectedBody == .pnsFixed35 ? activeLens.focal_length_mm : pnsZoomFocalMM
    }

    /// Preview crop scale matched strictly to the ACTUALLY running physical camera (zero FOV jump across 77mm!)
    private var livePreviewCropScale: CGFloat {
        let baseFocal = cam.activePhysicalLens.nominalFocalLengthMM
        return CGFloat(max(1.0, min(4.0, effectiveFocalMM / max(baseFocal, 1.0))))
    }

    private var isLowResolutionUnder3MP: Bool {
        VirtualLensSpec.isUnder3MP(atFocalLength: effectiveFocalMM)
    }

    private var pnsZoomIndexBinding: Binding<Int> {
        Binding<Int>(
            get: { max(0, min(52, Int(round(pnsZoomFocalMM)) - 38)) },
            set: { newIdx in applyPnSZoom(38.0 + Double(newIdx)) }
        )
    }

    /// Automatic DX-code ISO (defaults to ISO 100 if no DX canister)
    private var dxISO: Double { activeRoll?.dxISO ?? 100.0 }

    /// Program Line AE: maps scene EV + DX ISO -> authentic compact aperture & shutter speed
    private var programLineExposure: (aperture: Double, shutter: Double, willFireFlash: Bool) {
        let evTarget = cam.liveEV100 + log2(dxISO / 100.0)
        let fMin = activeLens.maxAperture(atFocalLength: effectiveFocalMM)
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
        ZStack {
            // LAYER 0: Full-Screen Brightline Viewfinder OR Interactive Sliding Clamshell Cover
            fullScreenPnSViewfinder

            // LAYER 1: Subtle Top & Bottom Gradient Scrims
            VStack(spacing: 0) {
                LinearGradient(colors: [Color.black.opacity(0.68), Color.clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 118)
                Spacer()
                LinearGradient(colors: [Color.clear, Color.black.opacity(0.84)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 220)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // LAYER 2: Right-Edge Slim Vertical Continuous Free-Zoom Dial (38–90mm)
            if selectedBody == .pnsZoom && lensCoverOpen && !showingFilmCarousel {
                HStack {
                    Spacer()
                    SlimVerticalGestureDial(
                        axisLabel: l10n.string("ui.zoom_short"),
                        readoutText: "\(Int(round(pnsZoomFocalMM)))mm",
                        isAccentActive: true,
                        itemCount: 53,
                        selectedIndex: pnsZoomIndexBinding,
                        tickSound: .apertureClick,
                        stepPoints: 6
                    )
                    .frame(height: 210)
                    .padding(.trailing, 10)
                    .padding(.bottom, 54)
                }
            }

            // LAYER 3: Top Minimal HUD + Smart Pill + Bottom Controls
            VStack(spacing: 0) {
                topMinimalHUD
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                pnsSmartPill
                    .padding(.top, 8)

                Spacer()

                if !showingFilmCarousel {
                    bottomCompactDeck
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }

            // LAYER 4: Swipeable Film Carousel Overlay
            if showingFilmCarousel {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                            showingFilmCarousel = false
                        }
                    }

                VStack {
                    Spacer()
                    FilmCarouselOverlay(
                        store: store,
                        bodyType: selectedBody,
                        l10n: l10n,
                        onClose: {
                            withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                                showingFilmCarousel = false
                            }
                        }
                    )
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }

            // Hardware Volume Button Shutter (when clamshell lens cover is open & film loaded)
            HardwareVolumeShutterListener(
                isEnabled: isViewVisible && volumeShutterEnabled && lensCoverOpen && !showingFilmCarousel,
                onTrigger: {
                    if let roll = activeRoll, roll.isWound, !roll.isRewound, roll.currentFrameIndex < roll.totalExposures, !cam.isShooting {
                        triggerPnSShutter()
                    }
                }
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            isViewVisible = true
            if lensCoverOpen { cam.start(physicalLens: activeLens.physicalLens) }
        }
        .onDisappear {
            isViewVisible = false
            cam.stop()
        }
    }

    // MARK: - Layer 0: Full-Screen Brightline Viewfinder & Interactive Clamshell Door

    private var fullScreenPnSViewfinder: some View {
        let dist = max(0.35, afLockedDistanceM ?? cam.liveEstimatedDistanceM)
        let parallaxShiftPx = CGFloat(min(18.0, 12.0 / dist))
        let prog = programLineExposure

        return GeometryReader { geo in
            ZStack {
                if lensCoverOpen {
                    CameraPreviewView(session: cam.session, videoGravity: .resizeAspectFill)
                        .scaleEffect(livePreviewCropScale)
                        .blur(radius: cam.isTransitioningSensor ? 6 : 0)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .animation(.easeOut(duration: 0.14), value: cam.isTransitioningSensor)

                    // Tap to AF/AE lock + 2-finger Pinch Free Zoom (38–90mm continuous)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            MagnificationGesture()
                                .onChanged { scale in
                                    guard selectedBody == .pnsZoom, !showingFilmCarousel else { return }
                                    if pinchStartFocal == nil { pinchStartFocal = pnsZoomFocalMM }
                                    applyPnSZoom((pinchStartFocal ?? pnsZoomFocalMM) * Double(scale))
                                }
                                .onEnded { _ in
                                    pinchStartFocal = nil
                                }
                        )
                        .onTapGesture { location in
                            guard !showingFilmCarousel else { return }
                            let nx = max(0.1, min(0.9, location.x / max(geo.size.width, 1)))
                            let ny = max(0.1, min(0.9, location.y / max(geo.size.height, 1)))
                            performHalfPressAF(at: CGPoint(x: nx, y: ny))
                        }

                    // Panorama Mask Bars
                    if panoramaEnabled {
                        VStack {
                            Color.black.opacity(0.86).frame(height: geo.size.height * 0.26)
                            Spacer()
                            Color.black.opacity(0.86).frame(height: geo.size.height * 0.26)
                        }
                        .allowsHitTesting(false)
                    }

                    // Close-Range Parallax Brightline Optical Framelines
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.white.opacity(0.75), lineWidth: 1.4)
                        .padding(.horizontal, 26)
                        .padding(.top, 105)
                        .padding(.bottom, 185)
                        .offset(x: parallaxShiftPx, y: parallaxShiftPx * 0.65)
                        .allowsHitTesting(false)

                    // Center Zone-AF Brackets
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(isHalfPressed ? ModernCameraTheme.accent : Color.white.opacity(0.75), lineWidth: isHalfPressed ? 2 : 1.4)
                        .frame(width: 40, height: 28)
                        .offset(y: -36)
                        .allowsHitTesting(false)

                    // Left-Edge Eyepiece LEDs (AF Lock & Flash Ready — Single Accent + Crisp White)
                    HStack {
                        VStack(spacing: 12) {
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(isHalfPressed ? (afTooCloseWarning ? Color.white : ModernCameraTheme.accent) : Color.white.opacity(0.22))
                                    .frame(width: 9, height: 9)
                                    .shadow(color: isHalfPressed ? ModernCameraTheme.accent : .clear, radius: 4)
                                Text("AF")
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundColor(ModernCameraTheme.textMuted)
                            }
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(prog.willFireFlash ? (flashReady ? ModernCameraTheme.accent : ModernCameraTheme.accent.opacity(0.32)) : Color.white.opacity(0.18))
                                    .frame(width: 9, height: 9)
                                    .shadow(color: (prog.willFireFlash && flashReady) ? ModernCameraTheme.accent : .clear, radius: 4)
                                Text("⚡")
                                    .font(.system(size: 8))
                                    .foregroundColor(ModernCameraTheme.textMuted)
                            }
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 7)
                        .modernGlass(cornerRadius: 16)
                        .padding(.leading, 12)
                        .padding(.bottom, 54)
                        Spacer()
                    }
                    .allowsHitTesting(false)

                    // Subtle Quartz Date Back Imprint Preview
                    if let stamp = dateBackFormat.format() {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(stamp)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundColor(ModernCameraTheme.accent.opacity(0.9))
                                    .padding(.trailing, 32)
                                    .padding(.bottom, panoramaEnabled ? geo.size.height * 0.28 : 194)
                            }
                        }
                        .allowsHitTesting(false)
                    }
                } else {
                    // Full-Screen Interactive Sliding Clamshell Lens Barrier
                    ZStack {
                        LinearGradient(
                            colors: [Color(white: 0.11), Color(white: 0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        VStack(spacing: 14) {
                            HStack(spacing: 7) {
                                ForEach(0..<5, id: \.self) { _ in
                                    Capsule()
                                        .fill(Color.white.opacity(0.10))
                                        .frame(width: 4, height: 64)
                                }
                            }
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 40))
                                .foregroundColor(ModernCameraTheme.accent)
                            Text(l10n.string("pns.swipe_cover_hint"))
                                .font(.caption.monospaced().bold())
                                .foregroundColor(.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 40)
                        }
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
                                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.82)) {
                                    coverDragOffset = 0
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
        HStack(spacing: 8) {
            // Frame Counter & DX ISO
            HStack(spacing: 8) {
                Text(activeRoll.map { String(format: "%02d", $0.currentFrameIndex) } ?? "--")
                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text(activeRoll?.filmDisplayName ?? "NO FILM")
                        .font(.caption2.bold())
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text("DX \(Int(dxISO)) • \(Int(round(effectiveFocalMM)))mm")
                        .font(.system(size: 10, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(ModernCameraTheme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .modernGlass(cornerRadius: 16)

            Spacer()

            // Compact 35mm / Zoom Body Switcher
            HStack(spacing: 2) {
                bodyTogglePill("35mm", target: .pnsFixed35)
                bodyTogglePill("Zoom", target: .pnsZoom)
            }
            .padding(2)
            .modernGlass(cornerRadius: 15)

            // Power / Clamshell Cover Button
            Button {
                toggleLensCover(open: !lensCoverOpen)
            } label: {
                Image(systemName: lensCoverOpen ? "power.circle.fill" : "power.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(lensCoverOpen ? ModernCameraTheme.accent : ModernCameraTheme.textSecondary)
                    .frame(width: 34, height: 32)
                    .modernGlass(cornerRadius: 15)
            }
        }
    }

    private func bodyTogglePill(_ title: String, target: CameraBodyType) -> some View {
        let active = selectedBody == target
        return Button {
            guard selectedBody != target else { return }
            audio.play(.pnsMotorAdvance)
            selectedBody = target
            isHalfPressed = false
            afLockedDistanceM = nil
            if lensCoverOpen {
                let targetCam = VirtualLensSpec.physicalCamera(forFocalLength: effectiveFocalMM)
                cam.switchPhysicalLens(targetCam, previewCropZoom: activeLens.cropZoomFactor(atFocalLength: effectiveFocalMM))
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(active ? ModernCameraTheme.accent : Color.clear)
                .foregroundColor(active ? .black : .white.opacity(0.75))
                .clipShape(Capsule())
        }
    }

    @ViewBuilder
    private var pnsSmartPill: some View {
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
        } else if lensCoverOpen && activeRoll == nil {
            Button {
                withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                    showingFilmCarousel = true
                }
            } label: {
                Label(l10n.string("pns.hint_no_film"), systemImage: "film.fill")
                    .font(.caption2.monospaced().bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(ModernCameraTheme.accent)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        } else if lensCoverOpen && isLowResolutionUnder3MP {
            Label(String(format: "%@ (%.1fMP)", l10n.string("ui.low_res_warning"), VirtualLensSpec.effectiveOutputMegapixels(atFocalLength: effectiveFocalMM)), systemImage: "exclamationmark.triangle.fill")
                .font(.caption2.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .modernGlass(cornerRadius: 16)
        }
    }

    // MARK: - Bottom Translucent Compact Deck

    private var bottomCompactDeck: some View {
        let readyToShoot = lensCoverOpen && activeRoll != nil && activeRoll?.isRewound == false && !cam.isShooting
        let prog = programLineExposure

        return VStack(spacing: 10) {
            // Single Translucent Feature Bar (Flash Cycler, Date Back, PANO, 10s Timer + Program AE Readout)
            HStack(spacing: 7) {
                Button {
                    audio.play(.apertureClick)
                    flashMode = flashMode.next()
                } label: {
                    Label(flashMode.rawValue, systemImage: flashMode.iconName)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(flashMode == .off ? Color.white.opacity(0.08) : ModernCameraTheme.accent)
                        .foregroundColor(flashMode == .off ? .white : .black)
                        .clipShape(Capsule())
                }

                Menu {
                    ForEach(DateBackFormat.allCases) { fmt in
                        Button(fmt.rawValue) {
                            audio.play(.apertureClick)
                            dateBackFormat = fmt
                        }
                    }
                } label: {
                    Label(dateBackFormat == .off ? "DATE" : "DATE ✓", systemImage: "calendar")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(dateBackFormat == .off ? Color.white.opacity(0.08) : Color.white.opacity(0.22))
                        .foregroundColor(dateBackFormat == .off ? .white.opacity(0.75) : ModernCameraTheme.accent)
                        .clipShape(Capsule())
                }

                Button {
                    audio.play(.apertureClick)
                    panoramaEnabled.toggle()
                } label: {
                    Text("PANO")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(panoramaEnabled ? ModernCameraTheme.accent : Color.white.opacity(0.08))
                        .foregroundColor(panoramaEnabled ? .black : .white.opacity(0.75))
                        .clipShape(Capsule())
                }

                Button {
                    audio.play(.apertureClick)
                    selfTimerArmed.toggle()
                } label: {
                    Text("10s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(selfTimerArmed ? ModernCameraTheme.accent : Color.white.opacity(0.08))
                        .foregroundColor(selfTimerArmed ? .black : .white.opacity(0.75))
                        .clipShape(Capsule())
                }

                Spacer(minLength: 2)

                Text(String(format: "f/%.1f", prog.aperture))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(ModernCameraTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .modernGlass(cornerRadius: 18)

            // Floating Thumb Dock: Stage 1 AF/AE Lock | Minimal Circular Shutter | Film Carousel Card
            HStack(spacing: 12) {
                // Stage 1: Half-Press AF/AE Lock
                Button {
                    performHalfPressAF(at: CGPoint(x: 0.5, y: 0.5))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isHalfPressed ? (afTooCloseWarning ? "TOO CLOSE" : "AF LOCKED") : "STAGE 1")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(isHalfPressed ? .black : ModernCameraTheme.textMuted)
                        Text(isHalfPressed
                             ? String(format: "%.1fm • f/%.1f", afLockedDistanceM ?? cam.liveEstimatedDistanceM, prog.aperture)
                             : "AF / AE")
                            .font(.caption.monospaced().bold())
                            .monospacedDigit()
                            .foregroundColor(isHalfPressed ? .black : .white)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: 102, minHeight: 52, alignment: .leading)
                    .background(isHalfPressed ? ModernCameraTheme.accent : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .modifier(ConditionalGlass(active: !isHalfPressed))
                }
                .disabled(!readyToShoot)

                Spacer(minLength: 4)

                // Stage 2: Full-Press Minimal Circular Shutter
                Button {
                    triggerPnSShutter()
                } label: {
                    ZStack {
                        Circle()
                            .stroke(readyToShoot ? Color.white : Color.white.opacity(0.30), lineWidth: 2.5)
                            .frame(width: 68, height: 68)
                        Circle()
                            .fill(readyToShoot ? ModernCameraTheme.accent : Color.white.opacity(0.18))
                            .frame(width: 56, height: 56)
                    }
                }
                .disabled(!readyToShoot)

                Spacer(minLength: 4)

                // Film Carousel Card
                Button {
                    audio.play(.apertureClick)
                    withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
                        showingFilmCarousel = true
                    }
                } label: {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(l10n.string("ui.film_short"))
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.textMuted)
                        Text(activeRoll == nil ? l10n.string("ui.no_film_short") : "DX \(Int(dxISO))")
                            .font(.caption.monospaced().bold())
                            .foregroundColor(ModernCameraTheme.accent)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: 102, minHeight: 52, alignment: .trailing)
                    .modernGlass(cornerRadius: 16)
                }
            }
        }
    }

    // MARK: - Actions

    private func applyPnSZoom(_ rawFocal: Double) {
        let clamped = max(38.0, min(90.0, rawFocal)).rounded()
        guard abs(clamped - pnsZoomFocalMM) >= 0.5 else { return }
        pnsZoomFocalMM = clamped
        let desiredCam = VirtualLensSpec.physicalCamera(forFocalLength: clamped)
        if desiredCam != cam.activePhysicalLens {
            cam.switchPhysicalLens(desiredCam, previewCropZoom: activeLens.cropZoomFactor(atFocalLength: clamped))
        }
    }

    private func toggleLensCover(open: Bool) {
        audio.play(open ? .pnsMotorAdvance : .lensCapToggle)
        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.85)) {
            lensCoverOpen = open
        }
        if open {
            cam.start(physicalLens: VirtualLensSpec.physicalCamera(forFocalLength: effectiveFocalMM))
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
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
            actualFocalLengthMM: effectiveFocalMM,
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

private struct ConditionalGlass: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active {
            content.modernGlass(cornerRadius: 16)
        } else {
            content
        }
    }
}
