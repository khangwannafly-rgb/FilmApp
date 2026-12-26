import SwiftUI

// =============================================================================
// Modern UI Design System & Reusable Camera Components (Mockup B: Tactile Dual-Axis)
// Complies with docs/spec/6-features.md Section 1:
// - Clean, minimal, dark; full-screen viewfinder; translucent panels
// - Large clear tabular numbers; strictly ONE accent color (#F59E0B)
// - Smooth 120Hz interactive spring animations
// - Slim horizontal & vertical gesture dials with detents, sound & haptics
// - Swipeable card carousels for Lens & Film pickers (with original box art)
// =============================================================================

public enum ModernCameraTheme {
    /// Single unified accent color across the entire Modern Camera UI (#F59E0B)
    public static let accent = Color(red: 0.961, green: 0.620, blue: 0.043)
    public static let canvas = Color(red: 0.031, green: 0.031, blue: 0.039)
    public static let elevatedSurface = Color(red: 0.075, green: 0.075, blue: 0.090)
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.62)
    public static let textMuted = Color.white.opacity(0.40)
    public static let borderSubtle = Color.white.opacity(0.14)
    public static let borderStrong = Color.white.opacity(0.22)

    public static func color(hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

public struct ModernGlassModifier: ViewModifier {
    public let cornerRadius: CGFloat
    public let strong: Bool

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(strong ? Color.black.opacity(0.62) : Color.black.opacity(0.40))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(strong ? ModernCameraTheme.borderStrong : ModernCameraTheme.borderSubtle, lineWidth: 1)
            )
    }
}

public extension View {
    func modernGlass(cornerRadius: CGFloat = 18, strong: Bool = false) -> some View {
        modifier(ModernGlassModifier(cornerRadius: cornerRadius, strong: strong))
    }
}

// MARK: - Slim Horizontal Gesture Dial (Aperture / Shutter — 120Hz Detents + Sound + Haptics)

public struct SlimHorizontalGestureDial: View {
    public let label: String
    public let valueText: String
    public let isAccentValue: Bool
    public let itemCount: Int
    @Binding public var selectedIndex: Int
    public let tickSound: MechanicalSoundType
    public var stepPoints: CGFloat = 20
    public var onUserAdjust: (() -> Void)? = nil

    @State private var dragRemainder: CGFloat = 0
    @State private var lastSteppedDelta: Int = 0
    @State private var isDragging: Bool = false

    public init(
        label: String,
        valueText: String,
        isAccentValue: Bool = false,
        itemCount: Int,
        selectedIndex: Binding<Int>,
        tickSound: MechanicalSoundType,
        stepPoints: CGFloat = 20,
        onUserAdjust: (() -> Void)? = nil
    ) {
        self.label = label
        self.valueText = valueText
        self.isAccentValue = isAccentValue
        self.itemCount = max(1, itemCount)
        self._selectedIndex = selectedIndex
        self.tickSound = tickSound
        self.stepPoints = stepPoints
        self.onUserAdjust = onUserAdjust
    }

    public var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(ModernCameraTheme.textMuted)
                Text(valueText)
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(isAccentValue || isDragging ? ModernCameraTheme.accent : ModernCameraTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 72, alignment: .leading)

            GeometryReader { geo in
                let spacing: CGFloat = 12
                let centerOffset = (CGFloat(itemCount - 1) * 0.5 - CGFloat(selectedIndex)) * spacing + dragRemainder * 0.45

                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.42))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isDragging ? ModernCameraTheme.accent.opacity(0.65) : Color.white.opacity(0.10), lineWidth: 1)
                        )

                    // Detent ticks sliding smoothly at 120Hz
                    HStack(spacing: spacing - 2) {
                        ForEach(0..<itemCount, id: \.self) { idx in
                            let isCurrent = idx == selectedIndex
                            let isMajor = idx % 2 == 0
                            Capsule()
                                .fill(isCurrent ? ModernCameraTheme.accent : (isMajor ? Color.white.opacity(0.55) : Color.white.opacity(0.24)))
                                .frame(width: isCurrent ? 2.5 : 1.5, height: isCurrent ? 18 : (isMajor ? 12 : 7))
                        }
                    }
                    .offset(x: centerOffset)
                    .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.86), value: selectedIndex)

                    // Fixed center index needle
                    Capsule()
                        .fill(ModernCameraTheme.accent)
                        .frame(width: 2, height: 24)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if !isDragging { isDragging = true }
                            let total = value.translation.width
                            let currentDelta = Int((-total / stepPoints).rounded(.towardZero))
                            let residual = total + CGFloat(currentDelta) * stepPoints
                            dragRemainder = max(-stepPoints * 0.6, min(stepPoints * 0.6, residual))
                            let diff = currentDelta - lastSteppedDelta
                            if diff != 0 {
                                lastSteppedDelta = currentDelta
                                step(by: diff)
                            }
                        }
                        .onEnded { _ in
                            lastSteppedDelta = 0
                            withAnimation(.interactiveSpring(response: 0.2, dampingFraction: 0.85)) {
                                dragRemainder = 0
                                isDragging = false
                            }
                        }
                )
                .onTapGesture { loc in
                    let delta = loc.x > geo.size.width * 0.5 ? 1 : -1
                    step(by: delta)
                }
            }
            .frame(height: 32)
        }
    }

    private func step(by delta: Int) {
        let clamped = max(0, min(itemCount - 1, selectedIndex + delta))
        guard clamped != selectedIndex else { return }
        selectedIndex = clamped
        MechanicalAudioHaptics.shared.play(tickSound)
        onUserAdjust?()
    }
}

// MARK: - Slim Vertical Gesture Dial (Right-Edge Focus / Zoom — Mockup B Dual-Axis)

public struct SlimVerticalGestureDial: View {
    public let axisLabel: String
    public let readoutText: String
    public let isAccentActive: Bool
    public let itemCount: Int
    @Binding public var selectedIndex: Int
    public let tickSound: MechanicalSoundType
    public var stepPoints: CGFloat = 14
    public var onAxisTap: (() -> Void)? = nil
    public var onIndexChanged: ((Int) -> Void)? = nil

    @State private var dragRemainder: CGFloat = 0
    @State private var lastSteppedDelta: Int = 0
    @State private var isDragging: Bool = false

    public init(
        axisLabel: String,
        readoutText: String,
        isAccentActive: Bool = false,
        itemCount: Int,
        selectedIndex: Binding<Int>,
        tickSound: MechanicalSoundType,
        stepPoints: CGFloat = 14,
        onAxisTap: (() -> Void)? = nil,
        onIndexChanged: ((Int) -> Void)? = nil
    ) {
        self.axisLabel = axisLabel
        self.readoutText = readoutText
        self.isAccentActive = isAccentActive
        self.itemCount = max(1, itemCount)
        self._selectedIndex = selectedIndex
        self.tickSound = tickSound
        self.stepPoints = stepPoints
        self.onAxisTap = onAxisTap
        self.onIndexChanged = onIndexChanged
    }

    public var body: some View {
        VStack(spacing: 6) {
            if let onAxisTap = onAxisTap {
                Button {
                    MechanicalAudioHaptics.shared.play(.apertureClick)
                    onAxisTap()
                } label: {
                    Text(axisLabel)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(ModernCameraTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .modernGlass(cornerRadius: 12)
                }
            } else {
                Text(axisLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(ModernCameraTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .modernGlass(cornerRadius: 12)
            }

            GeometryReader { _ in
                let spacing: CGFloat = 10
                let centerOffset = (CGFloat(itemCount - 1) * 0.5 - CGFloat(selectedIndex)) * spacing + dragRemainder * 0.45

                ZStack {
                    VStack(spacing: spacing - 2) {
                        ForEach(0..<itemCount, id: \.self) { idx in
                            let isCurrent = idx == selectedIndex
                            let isMajor = idx % 3 == 0
                            Capsule()
                                .fill(isCurrent ? ModernCameraTheme.accent : (isMajor ? Color.white.opacity(0.55) : Color.white.opacity(0.24)))
                                .frame(width: isCurrent ? 22 : (isMajor ? 14 : 8), height: isCurrent ? 2.5 : 1.5)
                        }
                    }
                    .offset(y: centerOffset)
                    .animation(.interactiveSpring(response: 0.16, dampingFraction: 0.86), value: selectedIndex)

                    // Center horizontal indicator needle
                    Capsule()
                        .fill(ModernCameraTheme.accent)
                        .frame(width: 30, height: 2)

                    // Crisp bottom readout chip
                    VStack {
                        Spacer()
                        Text(readoutText)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(isAccentActive || isDragging ? ModernCameraTheme.accent : ModernCameraTheme.textPrimary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.70))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(.bottom, 6)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modernGlass(cornerRadius: 16)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isDragging ? ModernCameraTheme.accent.opacity(0.7) : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if !isDragging { isDragging = true }
                            let total = value.translation.height
                            let currentDelta = Int((-total / stepPoints).rounded(.towardZero))
                            let residual = total + CGFloat(currentDelta) * stepPoints
                            dragRemainder = max(-stepPoints * 0.6, min(stepPoints * 0.6, residual))
                            let diff = currentDelta - lastSteppedDelta
                            if diff != 0 {
                                lastSteppedDelta = currentDelta
                                step(by: diff)
                            }
                        }
                        .onEnded { _ in
                            lastSteppedDelta = 0
                            withAnimation(.interactiveSpring(response: 0.2, dampingFraction: 0.85)) {
                                dragRemainder = 0
                                isDragging = false
                            }
                        }
                )
            }
            .frame(width: 48)
        }
    }

    private func step(by delta: Int) {
        let clamped = max(0, min(itemCount - 1, selectedIndex + delta))
        guard clamped != selectedIndex else { return }
        selectedIndex = clamped
        MechanicalAudioHaptics.shared.play(tickSound)
        onIndexChanged?(clamped)
    }
}

// MARK: - Swipeable Lens Card Carousel Overlay (Grouped by Brand + Release/Twist Mount Animation)

public struct LensCarouselOverlay: View {
    public let lenses: [VirtualLensSpec]
    public let activeLensID: String
    @ObservedObject public var l10n: LanguageManager
    public let onSelect: (VirtualLensSpec) -> Void
    public let onClose: () -> Void

    @State private var selectedBrand: String = "ALL"
    @State private var mountReleased: Bool = false
    @State private var mountRotationDeg: Double = 0

    private var brands: [String] {
        let preferredOrder = ["Nikon", "Canon", "Zeiss", "Leica R", "Pentax", "Minolta", "Olympus", "Soviet", "Toys"]
        var unique: [String] = []
        for b in preferredOrder where lenses.contains(where: { $0.brand == b }) {
            unique.append(b)
        }
        for l in lenses where !unique.contains(l.brand) {
            unique.append(l.brand)
        }
        return ["ALL"] + unique
    }

    private var filteredLenses: [VirtualLensSpec] {
        if selectedBrand == "ALL" { return lenses }
        return lenses.filter { $0.brand == selectedBrand }
    }

    public init(
        lenses: [VirtualLensSpec],
        activeLensID: String,
        l10n: LanguageManager,
        onSelect: @escaping (VirtualLensSpec) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.lenses = lenses
        self.activeLensID = activeLensID
        self.l10n = l10n
        self.onSelect = onSelect
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(l10n.string("ui.lens_carousel_title")) (\(filteredLenses.count))")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Text(l10n.string("ui.lens_film_safe_hint"))
                        .font(.caption2)
                        .foregroundColor(ModernCameraTheme.textSecondary)
                }
                Spacer()

                // Physical Bayonet Release Button (press release -> twist off -> mount!)
                Button {
                    MechanicalAudioHaptics.shared.play(.lensReleaseClick)
                    withAnimation(.interactiveSpring(response: 0.25, dampingFraction: 0.78)) {
                        mountReleased.toggle()
                        mountRotationDeg = mountReleased ? -65.0 : 0.0
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "camera.aperture")
                            .rotationEffect(.degrees(mountRotationDeg))
                        Text(mountReleased ? l10n.string("ui.lens_unlocked") : l10n.string("ui.lens_release"))
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(mountReleased ? ModernCameraTheme.accent : Color.white.opacity(0.12))
                    .foregroundColor(mountReleased ? .black : .white)
                    .clipShape(Capsule())
                }

                Button(l10n.string("capture.error_dismiss")) {
                    onClose()
                }
                .font(.caption.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
            }

            // Scrollable Brand Group Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(brands, id: \.self) { brand in
                        let active = selectedBrand == brand
                        Button {
                            MechanicalAudioHaptics.shared.play(.apertureClick)
                            selectedBrand = brand
                        } label: {
                            Text(brand == "ALL" ? l10n.string("roll.filter_all") : brand)
                                .font(.caption2.monospaced().bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? ModernCameraTheme.accent : Color.white.opacity(0.10))
                                .foregroundColor(active ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            // Swipeable Horizontal Lens Cards
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(filteredLenses) { lens in
                        let isMounted = lens.id == activeLensID
                        let under3MP = !lens.is_zoom && VirtualLensSpec.isUnder3MP(atFocalLength: lens.focal_length_mm)
                        Button {
                            performBayonetMount(lens)
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(lens.brand.uppercased())
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(isMounted ? ModernCameraTheme.accent : ModernCameraTheme.textSecondary)
                                    Spacer()
                                    if lens.is_zoom {
                                        Text("ZOOM")
                                            .font(.system(size: 9, weight: .black, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(ModernCameraTheme.accent.opacity(0.25))
                                            .foregroundColor(ModernCameraTheme.accent)
                                            .clipShape(Capsule())
                                    } else {
                                        Text(lens.apertureBlades > 0 ? "\(lens.apertureBlades) \(l10n.string("ui.blades"))" : "PINHOLE")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(ModernCameraTheme.textMuted)
                                    }
                                }

                                Text(lens.display_name)
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text(sensorShortName(lens.physicalLens))
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundColor(ModernCameraTheme.textSecondary)
                                    if under3MP {
                                        Text(String(format: "⚠ %.1fMP", VirtualLensSpec.effectiveOutputMegapixels(atFocalLength: lens.focal_length_mm)))
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(ModernCameraTheme.accent)
                                    }
                                }

                                Text(String(format: "Min %.2fm • %@ • %@", lens.minFocusDistanceM, lens.rendering.bokeh_style, lens.rendering.confidence))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundColor(ModernCameraTheme.textMuted)
                                    .lineLimit(1)

                                HStack {
                                    Text(isMounted ? l10n.string("ui.lens_mounted") : l10n.string("ui.lens_mount_action"))
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(isMounted ? ModernCameraTheme.accent : Color.white.opacity(0.12))
                                        .foregroundColor(isMounted ? .black : .white)
                                        .clipShape(Capsule())
                                    Spacer()
                                }
                            }
                            .padding(13)
                            .frame(width: 214, alignment: .leading)
                            .background(Color.white.opacity(isMounted ? 0.12 : 0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(isMounted ? ModernCameraTheme.accent : Color.white.opacity(0.14), lineWidth: isMounted ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .modernGlass(cornerRadius: 26, strong: true)
    }

    private func performBayonetMount(_ lens: VirtualLensSpec) {
        if !mountReleased {
            MechanicalAudioHaptics.shared.play(.lensReleaseClick)
            withAnimation(.interactiveSpring(response: 0.16, dampingFraction: 0.8)) {
                mountReleased = true
                mountRotationDeg = -65.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                MechanicalAudioHaptics.shared.play(.lensTwistMount)
                withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.78)) {
                    mountRotationDeg = 0.0
                    mountReleased = false
                }
                onSelect(lens)
            }
        } else {
            MechanicalAudioHaptics.shared.play(.lensTwistMount)
            withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.78)) {
                mountRotationDeg = 0.0
                mountReleased = false
            }
            onSelect(lens)
        }
    }

    private func sensorShortName(_ cam: PhysicalLens) -> String {
        switch cam {
        case .ultraWide: return "UW 13mm RAW"
        case .telephoto: return "TELE 77mm RAW"
        case .wide, .lidarWide: return "WIDE 26mm RAW"
        }
    }
}

// MARK: - Original Minimalist Geometric Box Art (Zero Copied Brand Logos!)

private struct FilmOriginalBoxArt: View {
    let profile: FilmProfile

    private var palette: (Color, Color) {
        if profile.isSlide {
            return (Color(red: 0.16, green: 0.42, blue: 0.48), Color(red: 0.08, green: 0.20, blue: 0.26))
        }
        if profile.isBW {
            return (Color(white: 0.34), Color(white: 0.14))
        }
        if profile.color_balance_kelvin.value < 4000 {
            return (Color(red: 0.24, green: 0.34, blue: 0.48), Color(red: 0.14, green: 0.15, blue: 0.24))
        }
        if profile.id.contains("fuji") {
            return (Color(red: 0.16, green: 0.44, blue: 0.28), Color(red: 0.08, green: 0.22, blue: 0.15))
        }
        return (Color(red: 0.62, green: 0.42, blue: 0.12), Color(red: 0.28, green: 0.17, blue: 0.07))
    }

    var body: some View {
        let cols = palette
        ZStack {
            LinearGradient(colors: [cols.0, cols.1], startPoint: .topLeading, endPoint: .bottomTrailing)

            // Original geometric film perforation stripe motif
            VStack {
                HStack(spacing: 6) {
                    ForEach(0..<8, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Color.black.opacity(0.32))
                            .frame(width: 10, height: 5)
                    }
                }
                .padding(.top, 5)
                Spacer()
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.process.value.uppercased())
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.88))
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Text("\(Int(profile.color_balance_kelvin.value))K")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Text("\(Int(profile.dxISO))")
                    .font(.system(size: 28, weight: .black, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .frame(height: 68)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Swipeable Film Card Carousel Overlay (Brand / Type / ISO Filters + Original Box Art)

public struct FilmCarouselOverlay: View {
    @ObservedObject public var store: FilmRollStore
    public let bodyType: CameraBodyType
    @ObservedObject public var l10n: LanguageManager
    public let onClose: () -> Void
    public var onOpenRewindDeck: (() -> Void)? = nil

    @State private var brandFilter: String = "ALL"
    @State private var typeFilter: String = "ALL"
    @State private var isoFilter: String = "ALL"
    @State private var selectedProfileID: String = "kodak_portra_400"
    @State private var exposures: Int = 36
    @State private var simulateLeaderSlip: Bool = false

    private var allProfiles: [FilmProfile] { FilmProfileLibrary.shared.profiles }
    private var hasActiveRoll: Bool { store.activeRoll(for: bodyType) != nil }

    private var brandOptions: [String] {
        var set: [String] = []
        for p in allProfiles {
            let b = shortBrand(for: p)
            if !set.contains(b) { set.append(b) }
        }
        return ["ALL"] + set.sorted()
    }

    private var filteredProfiles: [FilmProfile] {
        allProfiles.filter { p in
            let okBrand = (brandFilter == "ALL") || (shortBrand(for: p) == brandFilter)
            let okType: Bool
            switch typeFilter {
            case "C-41": okType = p.process.value.uppercased() == "C-41" && !p.isBW
            case "ECN-2": okType = p.isECN2
            case "E-6": okType = p.process.value.uppercased() == "E-6"
            case "K-14": okType = p.isK14
            case "B&W": okType = p.isBW && !p.isBWC41
            case "B&W C-41": okType = p.isBWC41
            default: okType = true
            }
            let iso = p.dxISO
            let okISO: Bool
            switch isoFilter {
            case "≤100": okISO = iso <= 100
            case "200": okISO = iso > 100 && iso <= 250
            case "400": okISO = iso > 250 && iso <= 450
            case "800+": okISO = iso > 450
            default: okISO = true
            }
            return okBrand && okType && okISO
        }
    }

    public init(
        store: FilmRollStore,
        bodyType: CameraBodyType,
        l10n: LanguageManager,
        onClose: @escaping () -> Void,
        onOpenRewindDeck: (() -> Void)? = nil
    ) {
        self.store = store
        self.bodyType = bodyType
        self.l10n = l10n
        self.onClose = onClose
        self.onOpenRewindDeck = onOpenRewindDeck
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(l10n.string("ui.film_carousel_title"))
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                Text("\(filteredProfiles.count)/\(allProfiles.count)")
                    .font(.caption2.monospaced())
                    .foregroundColor(ModernCameraTheme.textSecondary)
                Button(l10n.string("capture.error_dismiss")) {
                    onClose()
                }
                .font(.caption.monospaced().bold())
                .foregroundColor(ModernCameraTheme.accent)
            }

            if hasActiveRoll {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.caption2)
                        .foregroundColor(ModernCameraTheme.accent)
                    Text(l10n.string("roll.already_loaded"))
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.85))
                    Spacer()
                    if let openDeck = onOpenRewindDeck {
                        Button(l10n.string("slr.rewind_btn")) {
                            onClose()
                            openDeck()
                        }
                        .font(.caption2.monospaced().bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(ModernCameraTheme.accent)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                    }
                }
                .padding(8)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Combined Compact Filters: Brand · Type · ISO
            HStack(spacing: 6) {
                filterMenu(title: brandFilter == "ALL" ? l10n.string("ui.filter_brand") : brandFilter, options: brandOptions, selection: $brandFilter)
                filterMenu(title: typeFilter == "ALL" ? l10n.string("ui.filter_type") : typeFilter, options: ["ALL", "C-41", "ECN-2", "E-6", "K-14", "B&W", "B&W C-41"], selection: $typeFilter)
                filterMenu(title: isoFilter == "ALL" ? "ISO" : "ISO \(isoFilter)", options: ["ALL", "≤100", "200", "400", "800+"], selection: $isoFilter)
                Spacer()
                // 24 / 36 exp quick selector
                HStack(spacing: 2) {
                    ForEach([24, 36], id: \.self) { exp in
                        Button {
                            MechanicalAudioHaptics.shared.play(.apertureClick)
                            exposures = exp
                        } label: {
                            Text("\(exp)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(exposures == exp ? ModernCameraTheme.accent : Color.clear)
                                .foregroundColor(exposures == exp ? .black : .white.opacity(0.7))
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.10))
                .clipShape(Capsule())
            }

            // Swipeable Horizontal Film Cards
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(filteredProfiles) { profile in
                        let selected = selectedProfileID == profile.id
                        Button {
                            MechanicalAudioHaptics.shared.play(.apertureClick)
                            selectedProfileID = profile.id
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                FilmOriginalBoxArt(profile: profile)

                                HStack(spacing: 4) {
                                    Text(profile.display_name)
                                        .font(.caption.bold())
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    if profile.isApproximate {
                                        Text("APPROX")
                                            .font(.system(size: 8, weight: .black, design: .monospaced))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(ModernCameraTheme.accent.opacity(0.28))
                                            .foregroundColor(ModernCameraTheme.accent)
                                            .clipShape(Capsule())
                                    }
                                }

                                Text(shortDescription(for: profile))
                                    .font(.system(size: 10))
                                    .foregroundColor(ModernCameraTheme.textSecondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)

                                HStack {
                                    Text(profile.recommended_ei != nil ? "EI \(Int(profile.dxISO)) (ISO \(Int(profile.iso_true.value)))" : "ISO \(Int(profile.iso_true.value))")
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundColor(ModernCameraTheme.accent)
                                    Spacer()
                                    Text("24 / 36")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(ModernCameraTheme.textMuted)
                                }
                            }
                            .padding(10)
                            .frame(width: 188, alignment: .leading)
                            .background(Color.white.opacity(selected ? 0.13 : 0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(selected ? ModernCameraTheme.accent : Color.white.opacity(0.14), lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }

            // Bottom Action Row: Leader slip option (SLR) + Load Roll Button
            HStack(spacing: 10) {
                if bodyType == .slrManual {
                    Button {
                        MechanicalAudioHaptics.shared.play(.apertureClick)
                        simulateLeaderSlip.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: simulateLeaderSlip ? "checkmark.circle.fill" : "circle")
                            Text(l10n.string("ui.slip_short"))
                        }
                        .font(.caption2.monospaced())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(simulateLeaderSlip ? ModernCameraTheme.accent : ModernCameraTheme.textSecondary)
                        .clipShape(Capsule())
                    }
                }

                Button {
                    let target = filteredProfiles.first(where: { $0.id == selectedProfileID }) ?? filteredProfiles.first ?? allProfiles.first
                    if let prof = target {
                        MechanicalAudioHaptics.shared.play(bodyType == .slrManual ? .backLatchClose : .pnsMotorAdvance)
                        _ = store.loadNewRoll(profile: prof, exposures: exposures, into: bodyType, simulateLeaderSlip: simulateLeaderSlip)
                        onClose()
                    }
                } label: {
                    Text(l10n.string("roll.load_button"))
                        .font(.caption.monospaced().bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(hasActiveRoll ? Color.white.opacity(0.14) : ModernCameraTheme.accent)
                        .foregroundColor(hasActiveRoll ? ModernCameraTheme.textMuted : .black)
                        .clipShape(Capsule())
                }
                .disabled(hasActiveRoll)
            }
        }
        .padding(16)
        .modernGlass(cornerRadius: 26, strong: true)
    }

    private func filterMenu(title: String, options: [String], selection: Binding<String>) -> some View {
        Menu {
            ForEach(options, id: \.self) { opt in
                Button {
                    MechanicalAudioHaptics.shared.play(.apertureClick)
                    selection.wrappedValue = opt
                } label: {
                    if selection.wrappedValue == opt {
                        Label(opt == "ALL" ? l10n.string("roll.filter_all") : opt, systemImage: "checkmark")
                    } else {
                        Text(opt == "ALL" ? l10n.string("roll.filter_all") : opt)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 8))
            }
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(selection.wrappedValue == "ALL" ? Color.white.opacity(0.10) : ModernCameraTheme.accent)
            .foregroundColor(selection.wrappedValue == "ALL" ? .white : .black)
            .clipShape(Capsule())
        }
    }

    private func shortBrand(for profile: FilmProfile) -> String {
        if let b = profile.brand, !b.isEmpty { return b }
        let m = profile.manufacturer.lowercased()
        if m.contains("kodak") { return "Kodak" }
        if m.contains("fuji") { return "Fujifilm" }
        if m.contains("ilford") || m.contains("harman") { return "Ilford" }
        if m.contains("cinestill") { return "CineStill" }
        if m.contains("foma") { return "Foma" }
        return profile.manufacturer
    }

    private func shortDescription(for profile: FilmProfile) -> String {
        let vi = l10n.current == .vietnamese
        if vi, let d = profile.short_description_vi, !d.isEmpty { return d }
        if !vi, let d = profile.short_description_en, !d.isEmpty { return d }
        if profile.isK14 {
            return vi ? "Slide K-14 cổ điển, sắc nét cao và màu sắc huyền thoại." : "Archival K-14 reversal slide with iconic sharpness & rich dyes."
        }
        if profile.isECN2 {
            return vi ? "Phim điện ảnh ECN-2 dải sáng rộng, có lớp remjet chống halation." : "ECN-2 cinema negative with huge dynamic range & remjet."
        }
        if profile.isBWC41 {
            return vi ? "Đen trắng chromogenic tráng C-41, hạt mịn mượt, dải sáng rộng." : "Chromogenic B&W in C-41 chemistry, smooth fine grain."
        }
        if profile.isSlide {
            return vi ? "Phim dương bản E-6, tương phản cao, cháy sáng sớm." : "E-6 reversal slide, rich contrast, tight highlights."
        }
        if profile.isBW {
            if profile.dxISO >= 1600 {
                return vi ? "Đen trắng tốc độ cao cho thiếu sáng, hạt rõ." : "High-speed low-light B&W with crisp silver grain."
            }
            return vi ? "Đen trắng hạt bạc cổ điển, dải xám sâu." : "Classic silver-halide B&W with deep tonal latitude."
        }
        if profile.color_balance_kelvin.value < 4000 {
            return vi ? "Cân bằng đèn dây tóc 3200K, vòng halation đỏ mạnh." : "3200K tungsten balanced, pronounced red halation."
        }
        if profile.iso_true.value <= 160 {
            return vi ? "Hạt cực mịn, màu sạch chi tiết cao cho ánh sáng ban ngày." : "Ultra-fine grain, vivid daylight detail & latitude."
        }
        return vi ? "Âm bản màu C-41 đa dụng, giữ chi tiết vùng sáng tốt." : "Versatile C-41 color negative with wide highlight roll-off."
    }
}

// MARK: - Focusing Screen Composition Grid & Electronic Horizon Spirit Level

public enum ViewfinderGridStyle: String, CaseIterable, Identifiable {
    case off = "OFF"
    case thirds = "3x3"
    case crosshair = "CROSS"
    case golden = "PHI"

    public var id: String { rawValue }

    public func next() -> ViewfinderGridStyle {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

public struct OpticalCompositionGridOverlay: View {
    public let style: ViewfinderGridStyle

    public init(style: ViewfinderGridStyle) {
        self.style = style
    }

    public var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                switch style {
                case .off:
                    break
                case .thirds:
                    for i in 1...2 {
                        let x = w * CGFloat(i) / 3.0
                        let y = h * CGFloat(i) / 3.0
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: h))
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: w, y: y))
                    }
                case .golden:
                    let ratios: [CGFloat] = [0.382, 0.618]
                    for r in ratios {
                        path.move(to: CGPoint(x: w * r, y: 0))
                        path.addLine(to: CGPoint(x: w * r, y: h))
                        path.move(to: CGPoint(x: 0, y: h * r))
                        path.addLine(to: CGPoint(x: w, y: h * r))
                    }
                case .crosshair:
                    path.move(to: CGPoint(x: w * 0.5, y: 0))
                    path.addLine(to: CGPoint(x: w * 0.5, y: h))
                    path.move(to: CGPoint(x: 0, y: h * 0.5))
                    path.addLine(to: CGPoint(x: w, y: h * 0.5))
                }
            }
            .stroke(Color.white.opacity(0.22), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}

public struct ElectronicHorizonOverlay: View {
    public let rollDegrees: Double

    public init(rollDegrees: Double) {
        self.rollDegrees = rollDegrees
    }

    private var isLevel: Bool { abs(rollDegrees) <= 1.2 }

    public var body: some View {
        ZStack {
            // Fixed horizontal reference ticks on left & right
            HStack(spacing: 112) {
                Rectangle()
                    .fill(isLevel ? ModernCameraTheme.accent : Color.white.opacity(0.45))
                    .frame(width: 14, height: 1.4)
                Rectangle()
                    .fill(isLevel ? ModernCameraTheme.accent : Color.white.opacity(0.45))
                    .frame(width: 14, height: 1.4)
            }

            // Rotating horizon hairline
            HStack(spacing: 66) {
                Rectangle()
                    .fill(isLevel ? ModernCameraTheme.accent : Color.white.opacity(0.85))
                    .frame(width: 24, height: isLevel ? 2.0 : 1.3)
                Rectangle()
                    .fill(isLevel ? ModernCameraTheme.accent : Color.white.opacity(0.85))
                    .frame(width: 24, height: isLevel ? 2.0 : 1.3)
            }
            .rotationEffect(.degrees(-rollDegrees))
            .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.85), value: rollDegrees)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Swipeable Screw-In Optical Filter Carousel Overlay (33-Band Spectral Physics)

public struct OpticalFilterCarouselOverlay: View {
    public let filters: [OpticalFilterSpec]
    public let activeFilterID: String?
    @ObservedObject public var l10n: LanguageManager
    public let onSelect: (OpticalFilterSpec?) -> Void
    public let onClose: () -> Void

    @State private var selectedCategory: String = "ALL"
    private let audio = MechanicalAudioHaptics.shared

    public init(
        filters: [OpticalFilterSpec],
        activeFilterID: String?,
        l10n: LanguageManager,
        onSelect: @escaping (OpticalFilterSpec?) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.filters = filters
        self.activeFilterID = activeFilterID
        self.l10n = l10n
        self.onSelect = onSelect
        self.onClose = onClose
    }

    private var filteredItems: [OpticalFilterSpec] {
        switch selectedCategory {
        case "CONV": return filters.filter { $0.category == "conversion" || $0.category == "nd" }
        case "BW": return filters.filter { $0.category == "bw_contrast" }
        default: return filters
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.string("filter.picker_title"))
                        .font(.caption.monospaced().bold())
                        .foregroundColor(.white)
                    Text(l10n.string("filter.picker_subtitle"))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(ModernCameraTheme.textSecondary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Circle())
                }
            }

            HStack(spacing: 6) {
                categoryChip(id: "ALL", label: l10n.string("filter.cat_all"))
                categoryChip(id: "CONV", label: l10n.string("filter.cat_color_nd"))
                categoryChip(id: "BW", label: l10n.string("filter.cat_bw"))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    // Card 0: No Filter (Bare Glass)
                    noFilterCard

                    ForEach(filteredItems) { flt in
                        filterCard(flt)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .modernGlass(cornerRadius: 24, strong: true)
    }

    private func categoryChip(id: String, label: String) -> some View {
        let active = selectedCategory == id
        return Button {
            audio.play(.apertureClick)
            selectedCategory = id
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? ModernCameraTheme.accent : Color.white.opacity(0.10))
                .clipShape(Capsule())
        }
    }

    private var noFilterCard: some View {
        let isSelected = activeFilterID == nil
        return Button {
            audio.play(.filterThreadScrew)
            onSelect(nil)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.45), lineWidth: 2.5)
                            .frame(width: 34, height: 34)
                        Image(systemName: "circle.slash")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                    }
                    Spacer()
                    Text("0 EV")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(ModernCameraTheme.textSecondary)
                }
                Text(l10n.string("filter.none_title"))
                    .font(.caption.bold())
                    .foregroundColor(.white)
                Text(l10n.string("filter.none_desc"))
                    .font(.system(size: 10))
                    .foregroundColor(ModernCameraTheme.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 158, height: 150, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? ModernCameraTheme.accent.opacity(0.16) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? ModernCameraTheme.accent : ModernCameraTheme.borderSubtle, lineWidth: isSelected ? 1.6 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func filterCard(_ flt: OpticalFilterSpec) -> some View {
        let isSelected = activeFilterID == flt.id
        let ringColor = ModernCameraTheme.color(hex: flt.swatch_hex)
        let desc = (l10n.current == .vietnamese) ? flt.description_vi : flt.description_en

        return Button {
            audio.play(.filterThreadScrew)
            onSelect(flt)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    ZStack {
                        Circle()
                            .fill(ringColor.opacity(0.35))
                            .frame(width: 34, height: 34)
                        Circle()
                            .stroke(ringColor, lineWidth: 2.5)
                            .frame(width: 34, height: 34)
                        Text(flt.code)
                            .font(.system(size: 8.5, weight: .black, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "-%.1f EV", flt.filter_factor_stops))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(ModernCameraTheme.accent)
                        if flt.isEstimated {
                            Text("EST")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.14))
                                .foregroundColor(ModernCameraTheme.textSecondary)
                                .clipShape(Capsule())
                        }
                    }
                }

                Text(flt.display_name)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(desc)
                    .font(.system(size: 10))
                    .foregroundColor(ModernCameraTheme.textSecondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(width: 174, height: 150, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? ModernCameraTheme.accent.opacity(0.16) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isSelected ? ModernCameraTheme.accent : ModernCameraTheme.borderSubtle, lineWidth: isSelected ? 1.6 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}
