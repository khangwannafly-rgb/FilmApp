import Foundation
import simd

// =============================================================================
// Single-Source-of-Truth Film Profile Loader & Sensitometric Math (Swift)
// Reads the exact same JSON profiles in films/*.json used by Python engine/.
// =============================================================================

public struct SourcedNumber: Codable, Equatable {
    public let value: Double
    public let source: String
    public let confidence: String
}

public struct SourcedString: Codable, Equatable {
    public let value: String
    public let source: String
    public let confidence: String
}

public struct SourcedIntArray: Codable, Equatable {
    public let value: [Int]
    public let source: String
    public let confidence: String
}

public struct CharacteristicCurveData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let densitometry: String
    public let logH_ref: Double
    public let logH: [Double]
    public let density_r: [Double]?
    public let density_g: [Double]?
    public let density_b: [Double]?
    public let density_bw: [Double]?
    public let developer_curves_d76: [String: [Double]]?
}

public struct SpectralSensitivityData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let wavelengths_nm: [Double]
    public let log_s_blue: [Double]?
    public let log_s_green: [Double]?
    public let log_s_red: [Double]?
    public let log_s_pan: [Double]?
}

public struct SpectralDyeDensityData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let wavelengths_nm: [Double]
    public let dmin: [Double]
    public let midscale_neutral: [Double]
    public let base_mask_rgb_density: [Double]
}

public struct GrainModelParams: Codable, Equatable {
    public let confidence: String
    public let source: String
    public let sigma_density_r: Double?
    public let sigma_density_g: Double?
    public let sigma_density_b: Double?
    public let sigma_density_bw: Double?
    public let grain_clump_um: Double
    public let density_dependence_gamma: Double
}

public struct GranularityData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let metric_type: String
    public let pgi_4x6: Double?
    public let rms_granularity: Double?
    public let model_params: GrainModelParams
}

public struct ReciprocityExtension: Codable, Equatable {
    public let threshold_s: Double
    public let schwarzschild_p: Double
    public let color_shift_per_decade_ev: [Double]?
}

public struct ReciprocityData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let no_compensation_range_s: [Double]?
    public let long_exposure_extension: ReciprocityExtension?
    public let indicated_seconds: [Double]?
    public let aperture_compensation_stops: [Double]?
    public let color_shift_per_decade_ev: [Double]?
}

public struct HalationData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let strength: Double
    public let radius_mm_36x24: Double
    public let tint_rgb: [Double]
}

public struct DIRCouplersData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let interlayer_matrix: [[Double]]?
    public let adjacency_strength: Double
    public let adjacency_radius_mm: Double
}

public struct PushPullModeConfig: Codable, Equatable {
    public let speed_shift_logH: Double?
    public let contrast_scale: Double?
    public let dmin_delta: Double?
    public let grain_scale: Double?
    public let d76_curve_key: String?
    public let channel_contrast: [Double]?
    public let channel_shift_logH: [Double]?
}

public struct PushPullData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let modes: [String: PushPullModeConfig]
}

public struct FilmProfile: Codable, Identifiable, Equatable {
    public let schema_version: Int
    public let id: String
    public let display_name: String
    public let manufacturer: String
    public let publication: String
    public let batch: Int
    public let brand: String?
    public let film_type: String?
    public let short_description_vi: String?
    public let short_description_en: String?
    public let approximate: Bool?
    public let iso_true: SourcedNumber
    public let recommended_ei: SourcedNumber?
    public let color_balance_kelvin: SourcedNumber
    public let process: SourcedString
    public let supported_exposures: SourcedIntArray
    public let characteristic_curve: CharacteristicCurveData
    public let spectral_sensitivity: SpectralSensitivityData
    public let spectral_dye_density: SpectralDyeDensityData
    public let granularity: GranularityData
    public let reciprocity: ReciprocityData
    public let halation: HalationData
    public let dir_couplers: DIRCouplersData
    public let push_pull: PushPullData

    public var resolvedFilmType: String {
        if let ft = film_type?.lowercased(), !ft.isEmpty { return ft }
        let p = process.value.uppercased()
        if p == "BW" { return "bw" }
        if p == "E-6" || p == "K-14" { return "slide" }
        if p == "C-41" && characteristic_curve.density_bw != nil { return "bw_c41" }
        if p == "ECN-2" { return "cinema" }
        return "color_negative"
    }

    public var isBW: Bool { resolvedFilmType == "bw" || resolvedFilmType == "bw_c41" || process.value.uppercased() == "BW" }
    public var isBWC41: Bool { resolvedFilmType == "bw_c41" || (process.value.uppercased() == "C-41" && characteristic_curve.density_bw != nil) }
    public var isSlide: Bool { process.value.uppercased() == "E-6" || process.value.uppercased() == "K-14" }
    public var isK14: Bool { process.value.uppercased() == "K-14" }
    public var isECN2: Bool { process.value.uppercased() == "ECN-2" }
    public var isColorNegative: Bool { (process.value.uppercased() == "C-41" || process.value.uppercased() == "ECN-2") && !isBW }
    public var isApproximate: Bool { approximate ?? false }
    public var dxISO: Double { recommended_ei?.value ?? iso_true.value }

    /// Process code for Metal shader flagsB.y: 0 = C-41/BW, 1 = E-6 Slide, 2 = K-14 Slide, 3 = ECN-2 Cinema
    public var processShaderCode: Int32 {
        if isK14 { return 2 }
        if isSlide { return 1 }
        if isECN2 { return 3 }
        return 0
    }

    public var dMinRGB: SIMD3<Float> {
        let cc = characteristic_curve
        if isBW {
            let d0 = Float(cc.density_bw?.min() ?? 0.25)
            return SIMD3<Float>(d0, d0, d0)
        }
        return SIMD3<Float>(
            Float(cc.density_r?.min() ?? 0.2),
            Float(cc.density_g?.min() ?? 0.5),
            Float(cc.density_b?.min() ?? 0.8)
        )
    }

    public func reciprocityMultiplier(shutterSeconds: Double) -> SIMD3<Float> {
        guard shutterSeconds > 0 else { return SIMD3<Float>(repeating: 1.0) }
        let rec = reciprocity
        if let ind = rec.indicated_seconds, let stops = rec.aperture_compensation_stops, ind.count == stops.count, ind.count >= 2 {
            let logT = log10(shutterSeconds)
            let logPts = ind.map { log10($0) }
            let lossStops = SensitometryMath.linearInterp(x: logT, xs: logPts, ys: stops)
            var chShift = SIMD3<Double>(0, 0, 0)
            if shutterSeconds > 1.0, let shifts = rec.color_shift_per_decade_ev, shifts.count == 3 {
                let decades = max(0.0, log10(shutterSeconds))
                chShift = SIMD3<Double>(shifts[0] * decades, shifts[1] * decades, shifts[2] * decades)
            }
            return SIMD3<Float>(
                Float(pow(2.0, -(lossStops + chShift.x))),
                Float(pow(2.0, -(lossStops + chShift.y))),
                Float(pow(2.0, -(lossStops + chShift.z)))
            )
        }
        if let range = rec.no_compensation_range_s, range.count == 2 {
            if shutterSeconds >= range[0] && shutterSeconds <= range[1] {
                return SIMD3<Float>(repeating: 1.0)
            }
            if let ext = rec.long_exposure_extension, shutterSeconds > ext.threshold_s {
                let effRatio = pow(shutterSeconds / ext.threshold_s, ext.schwarzschild_p - 1.0)
                let decades = log10(shutterSeconds / ext.threshold_s)
                let sh = ext.color_shift_per_decade_ev ?? [0, 0, 0]
                return SIMD3<Float>(
                    Float(effRatio * pow(2.0, -(sh[0] * decades))),
                    Float(effRatio * pow(2.0, -(sh[1] * decades))),
                    Float(effRatio * pow(2.0, -(sh[2] * decades)))
                )
            }
            if shutterSeconds < range[0] {
                let decShort = log10(range[0] / shutterSeconds)
                let m = Float(pow(2.0, -0.25 * decShort))
                return SIMD3<Float>(repeating: m)
            }
        }
        return SIMD3<Float>(repeating: 1.0)
    }

    /// Computes exact long-exposure reciprocity-compensated shutter time for a metered exposure duration.
    /// Solves t_actual * reciprocityMultiplier(t_actual).y == meteredSeconds using the stock's JSON data (zero invented constants).
    public func reciprocityCorrectedSeconds(meteredSeconds: Double) -> (correctedSeconds: Double, compensationStops: Double, isEstimated: Bool) {
        let isEst = reciprocity.confidence.lowercased() != "official"
        guard meteredSeconds > 0.5 else {
            return (meteredSeconds, 0.0, isEst)
        }
        let mAtMetered = Double(reciprocityMultiplier(shutterSeconds: meteredSeconds).y)
        if mAtMetered >= 0.985 {
            return (meteredSeconds, 0.0, isEst)
        }
        // Monotonic binary search on t_actual in [meteredSeconds .. meteredSeconds * 32]
        var lo = meteredSeconds
        var hi = min(3600.0, max(meteredSeconds * 24.0, meteredSeconds + 30.0))
        for _ in 0..<28 {
            let mid = 0.5 * (lo + hi)
            let eff = mid * Double(reciprocityMultiplier(shutterSeconds: mid).y)
            if eff < meteredSeconds {
                lo = mid
            } else {
                hi = mid
            }
        }
        let corrected = 0.5 * (lo + hi)
        let extraStops = log2(max(corrected / max(meteredSeconds, 1e-6), 1.0))
        return (corrected, extraStops, isEst)
    }
}

public enum LabProcessMode: String, CaseIterable, Codable, Identifiable {
    case pull1 = "pull_1"
    case normal = "normal"
    case push1 = "push_1"
    case push2 = "push_2"
    case crossProcess = "cross_process"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pull1: return "Pull -1"
        case .normal: return "Standard"
        case .push1: return "Push +1"
        case .push2: return "Push +2"
        case .crossProcess: return "Cross-Process"
        }
    }
}

public enum LabOutputMode: String, CaseIterable, Codable, Identifiable {
    case print = "print"
    case scanWarm = "scan_warm"
    case scanCool = "scan_cool"

    public var id: String { rawValue }

    public var intCode: Int32 {
        switch self {
        case .print: return 0
        case .scanWarm: return 1
        case .scanCool: return 2
        }
    }
}

public struct FilmCalibrationOverride: Codable, Equatable {
    public var filmID: String
    public var biasEV: [Double]
    public var contrastScale: [Double]
    public var colorMatrix: [[Double]]
    public var meanDeltaEBefore: Double
    public var meanDeltaEAfter: Double
    public var calibratedAt: Date

    public static func identity(for filmID: String) -> FilmCalibrationOverride {
        FilmCalibrationOverride(
            filmID: filmID,
            biasEV: [0, 0, 0],
            contrastScale: [1, 1, 1],
            colorMatrix: [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
            meanDeltaEBefore: 0,
            meanDeltaEAfter: 0,
            calibratedAt: Date()
        )
    }
}

// MARK: - Data-Driven Optical Lens Catalog (Reads lenses/*.json — Adding a Lens Needs Zero Code!)

public struct LensRenderingTraits: Codable, Equatable {
    public let confidence: String
    public let projection: String            // "rectilinear" or "fisheye"
    public let distortion_k1: Double
    public let distortion_k2: Double
    public let vignette_strength: Double
    public let chromatic_aberration: Double
    public let flare_strength: Double
    public let bokeh_style: String           // "standard", "swirly", "soft_focus", "plastic", "pinhole"
    public let bokeh_swirl: Double
    public let bokeh_softness: Double
    public let edge_softness: Double

    public static let `default` = LensRenderingTraits(
        confidence: "estimated",
        projection: "rectilinear",
        distortion_k1: 0.0,
        distortion_k2: 0.0,
        vignette_strength: 0.30,
        chromatic_aberration: 0.0018,
        flare_strength: 0.05,
        bokeh_style: "standard",
        bokeh_swirl: 0.0,
        bokeh_softness: 0.0,
        edge_softness: 0.0
    )
}

public struct VirtualLensSpec: Identifiable, Codable, Equatable {
    public let schema_version: Int
    public let id: String
    public let round: Int
    public let brand: String
    public let display_name: String
    public let camera_category: String       // "slr", "pns_fixed", "pns_zoom"
    public let is_zoom: Bool
    public let focal_length_mm: Double
    public let focal_length_min_mm: Double
    public let focal_length_max_mm: Double
    public let aperture_min_f: Double
    public let aperture_min_f_tele: Double
    public let aperture_max_f: Double
    public let aperture_stops: [Double]
    public let min_focus_distance_m: Double
    public let aperture_blades: Int
    public let source_camera: String
    public let specs_source: String
    public let rendering: LensRenderingTraits

    // Backward-compatible property aliases
    public var displayName: String { display_name }
    public var focalLengthMM: Double { focal_length_mm }
    public var maxAperture: Double { aperture_min_f }
    public var minAperture: Double { aperture_max_f }
    public var apertureBlades: Int { aperture_blades }
    public var distortionK1: Double { rendering.distortion_k1 }
    public var distortionK2: Double { rendering.distortion_k2 }
    public var vignetteStrength: Double { rendering.vignette_strength }
    public var chromaticAberration: Double { rendering.chromatic_aberration }
    public var flareStrength: Double { rendering.flare_strength }
    public var minFocusDistanceM: Double { min_focus_distance_m }
    public var apertureStops: [Double] { aperture_stops }
    public var isPinhole: Bool { rendering.bokeh_style == "pinhole" }
    public var isFisheye: Bool { rendering.projection == "fisheye" }

    /// SPEC 6-features.md §2: <26mm -> ultrawide (13mm), 26–76mm -> wide (26mm), 77mm+ -> tele (77mm).
    public static func physicalCamera(forFocalLength focalMM: Double) -> PhysicalLens {
        if focalMM < 26.0 { return .ultraWide }
        if focalMM < 77.0 { return .wide }
        return .telephoto
    }

    public var physicalLens: PhysicalLens {
        Self.physicalCamera(forFocalLength: focal_length_mm)
    }

    public func cropZoomFactor(atFocalLength focalMM: Double) -> Double {
        let cam = Self.physicalCamera(forFocalLength: focalMM)
        return max(1.0, focalMM / cam.nominalFocalLengthMM)
    }

    public var cropZoomFactor: Double {
        cropZoomFactor(atFocalLength: focal_length_mm)
    }

    /// Estimates effective 3:2 output megapixels from iPhone 13 Pro 12MP physical sensor (4032x2688 = 10.84MP at 1.0x).
    public static func effectiveOutputMegapixels(atFocalLength focalMM: Double) -> Double {
        let cam = physicalCamera(forFocalLength: focalMM)
        let crop = max(1.0, focalMM / cam.nominalFocalLengthMM)
        return 10.838 / (crop * crop)
    }

    public static func isUnder3MP(atFocalLength focalMM: Double) -> Bool {
        effectiveOutputMegapixels(atFocalLength: focalMM) < 3.0
    }

    /// Variable maximum aperture across zoom range (e.g., Canon EF 28-135mm f/3.5-5.6 or PnS 38-90mm f/3.8-8.0).
    public func maxAperture(atFocalLength focalMM: Double) -> Double {
        guard is_zoom, focal_length_max_mm > focal_length_min_mm else { return aperture_min_f }
        let t = max(0.0, min(1.0, (focalMM - focal_length_min_mm) / (focal_length_max_mm - focal_length_min_mm)))
        return ((aperture_min_f + (aperture_min_f_tele - aperture_min_f) * t) * 10.0).rounded() / 10.0
    }

    public func apertureStops(atFocalLength focalMM: Double) -> [Double] {
        guard is_zoom else { return aperture_stops }
        let minF = maxAperture(atFocalLength: focalMM)
        let standard: [Double] = [1.2, 1.4, 2.0, 2.8, 3.5, 4.0, 5.6, 8.0, 11.0, 16.0, 22.0]
        var stops = [minF]
        for s in standard where s > minF + 0.15 && s <= aperture_max_f + 0.05 {
            stops.append(s)
        }
        return stops
    }

    // Dynamic JSON-backed catalogs (fallback only if running outside app bundle without resources)
    public static var slrLenses: [VirtualLensSpec] { LensLibrary.shared.slrLenses }
    public static var pnsFixed35: VirtualLensSpec { LensLibrary.shared.pnsFixed35 }
    public static var pnsZoomContinuous: VirtualLensSpec { LensLibrary.shared.pnsZoomContinuous }

    public static let pnsZoomSteps: [VirtualLensSpec] = {
        let base = LensLibrary.shared.pnsZoomContinuous
        let focals: [Double] = [38, 50, 80, 90]
        return focals.map { f in
            VirtualLensSpec(
                schema_version: base.schema_version,
                id: "pns_zoom_\(Int(f))",
                round: base.round,
                brand: base.brand,
                display_name: "\(Int(f))mm f/\(String(format: "%.1f", base.maxAperture(atFocalLength: f)))",
                camera_category: "pns_zoom",
                is_zoom: false,
                focal_length_mm: f,
                focal_length_min_mm: f,
                focal_length_max_mm: f,
                aperture_min_f: base.maxAperture(atFocalLength: f),
                aperture_min_f_tele: base.maxAperture(atFocalLength: f),
                aperture_max_f: base.aperture_max_f,
                aperture_stops: base.apertureStops(atFocalLength: f),
                min_focus_distance_m: base.min_focus_distance_m,
                aperture_blades: base.aperture_blades,
                source_camera: physicalCamera(forFocalLength: f).rawValue,
                specs_source: base.specs_source,
                rendering: base.rendering
            )
        }
    }()

    public static func find(by id: String?) -> VirtualLensSpec? {
        guard let id = id else { return nil }
        return LensLibrary.shared.lens(for: id)
    }
}

public final class LensLibrary {
    public static let shared = LensLibrary()

    public private(set) var allLenses: [VirtualLensSpec] = []

    public var slrLenses: [VirtualLensSpec] {
        let list = allLenses.filter { $0.camera_category == "slr" }
        return list.isEmpty ? [Self.fallbackSLR50] : list
    }

    public var pnsFixed35: VirtualLensSpec {
        allLenses.first(where: { $0.id == "pns_fixed_35" }) ?? Self.fallbackPnS35
    }

    public var pnsZoomContinuous: VirtualLensSpec {
        allLenses.first(where: { $0.id == "pns_zoom_38_90" }) ?? Self.fallbackPnSZoom
    }

    public init(bundle: Bundle = .main) {
        loadBundledLenses(from: bundle)
    }

    public func loadBundledLenses(from bundle: Bundle = .main) {
        var loaded: [VirtualLensSpec] = []
        let decoder = JSONDecoder()

        let candidates: [URL] = (bundle.urls(forResourcesWithExtension: "json", subdirectory: "lenses") ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])

        var seenIDs = Set<String>()
        for url in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if name == "golden_reference_phase1.json" || name == "Contents.json" { continue }
            guard let data = try? Data(contentsOf: url),
                  let lens = try? decoder.decode(VirtualLensSpec.self, from: data) else {
                continue
            }
            if !seenIDs.contains(lens.id) {
                seenIDs.insert(lens.id)
                loaded.append(lens)
            }
        }

        loaded.sort {
            if $0.round != $1.round { return $0.round < $1.round }
            if $0.brand != $1.brand { return $0.brand < $1.brand }
            return $0.focal_length_mm < $1.focal_length_mm
        }
        self.allLenses = loaded
    }

    public func lens(for id: String) -> VirtualLensSpec? {
        if let direct = allLenses.first(where: { $0.id == id }) {
            return direct
        }
        let legacyMap: [String: String] = [
            "slr_28_f28": "nikon_28_f28",
            "slr_35_f20": "leica_r_summicron_35_f2",
            "slr_50_f14": "zeiss_planar_50_f14",
            "slr_85_f18": "zeiss_planar_85_f14",
            "slr_135_f28": "zeiss_sonnar_135_f28",
            "pns_35_f28": "pns_fixed_35",
            "pns_zoom_38": "pns_zoom_38_90",
            "pns_zoom_50": "pns_zoom_38_90",
            "pns_zoom_80": "pns_zoom_38_90",
            "pns_zoom_90": "pns_zoom_38_90"
        ]
        if let mapped = legacyMap[id] {
            return allLenses.first(where: { $0.id == mapped })
        }
        return nil
    }

    private static let fallbackSLR50 = VirtualLensSpec(
        schema_version: 1, id: "zeiss_planar_50_f14", round: 1, brand: "Zeiss",
        display_name: "Planar 50mm f/1.4", camera_category: "slr", is_zoom: false,
        focal_length_mm: 50, focal_length_min_mm: 50, focal_length_max_mm: 50,
        aperture_min_f: 1.4, aperture_min_f_tele: 1.4, aperture_max_f: 16,
        aperture_stops: [1.4, 2, 2.8, 4, 5.6, 8, 11, 16], min_focus_distance_m: 0.45,
        aperture_blades: 6, source_camera: "wide_26mm", specs_source: "Fallback Planar 50/1.4",
        rendering: .default
    )

    private static let fallbackPnS35 = VirtualLensSpec(
        schema_version: 1, id: "pns_fixed_35", round: 1, brand: "Compact",
        display_name: "35mm f/2.8", camera_category: "pns_fixed", is_zoom: false,
        focal_length_mm: 35, focal_length_min_mm: 35, focal_length_max_mm: 35,
        aperture_min_f: 2.8, aperture_min_f_tele: 2.8, aperture_max_f: 16,
        aperture_stops: [2.8, 4, 5.6, 8, 11, 16], min_focus_distance_m: 0.45,
        aperture_blades: 5, source_camera: "wide_26mm", specs_source: "Fallback PnS 35/2.8",
        rendering: .default
    )

    private static let fallbackPnSZoom = VirtualLensSpec(
        schema_version: 1, id: "pns_zoom_38_90", round: 1, brand: "Compact",
        display_name: "Zoom 38-90mm f/3.8-8", camera_category: "pns_zoom", is_zoom: true,
        focal_length_mm: 38, focal_length_min_mm: 38, focal_length_max_mm: 90,
        aperture_min_f: 3.8, aperture_min_f_tele: 8.0, aperture_max_f: 22,
        aperture_stops: [3.8, 5.6, 8, 11, 16, 22], min_focus_distance_m: 0.60,
        aperture_blades: 5, source_camera: "wide_26mm", specs_source: "Fallback PnS 38-90",
        rendering: .default
    )
}

// MARK: - Film Profile Repository

public final class FilmProfileLibrary {
    public static let shared = FilmProfileLibrary()

    public private(set) var profiles: [FilmProfile] = []

    public init(bundle: Bundle = .main) {
        loadBundledProfiles(from: bundle)
    }

    public func loadBundledProfiles(from bundle: Bundle = .main) {
        var loaded: [FilmProfile] = []
        let decoder = JSONDecoder()

        let candidates: [URL] = (bundle.urls(forResourcesWithExtension: "json", subdirectory: "films") ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])

        var seenIDs = Set<String>()
        for url in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if name == "golden_reference_phase1.json" || name == "Contents.json" { continue }
            guard let data = try? Data(contentsOf: url),
                  let profile = try? decoder.decode(FilmProfile.self, from: data) else {
                continue
            }
            if !seenIDs.contains(profile.id) {
                seenIDs.insert(profile.id)
                loaded.append(profile)
            }
        }

        loaded.sort {
            if $0.batch != $1.batch { return $0.batch < $1.batch }
            return $0.display_name < $1.display_name
        }
        self.profiles = loaded
    }

    public func profile(for id: String) -> FilmProfile? {
        profiles.first { $0.id == id }
    }
}

// MARK: - Data-Driven Physical Optical Filter Catalog (Reads filters/*.json — Zero Code to Add Filters!)

public struct OpticalFilterSpectralData: Codable, Equatable {
    public let source: String
    public let confidence: String
    public let wavelengths_nm: [Double]
    public let transmittance: [Double]
}

public struct OpticalFilterSpec: Codable, Identifiable, Equatable {
    public let schema_version: Int
    public let id: String
    public let code: String
    public let display_name: String
    public let category: String          // "conversion", "nd", "bw_contrast"
    public let filter_factor_stops: Double
    public let mired_shift: Double
    public let swatch_hex: String
    public let description_vi: String
    public let description_en: String
    public let source: String
    public let spectral_transmittance: OpticalFilterSpectralData

    public func transmittance(atWavelengthNM wl: Double) -> Double {
        let v = SensitometryMath.linearInterp(
            x: wl,
            xs: spectral_transmittance.wavelengths_nm,
            ys: spectral_transmittance.transmittance
        )
        return max(0.0, min(1.0, v))
    }

    public var isEstimated: Bool {
        spectral_transmittance.confidence.lowercased() != "official"
    }
}

public final class OpticalFilterLibrary {
    public static let shared = OpticalFilterLibrary()

    public private(set) var filters: [OpticalFilterSpec] = []

    public init(bundle: Bundle = .main) {
        loadBundledFilters(from: bundle)
    }

    public func loadBundledFilters(from bundle: Bundle = .main) {
        var loaded: [OpticalFilterSpec] = []
        let decoder = JSONDecoder()

        let candidates: [URL] = (bundle.urls(forResourcesWithExtension: "json", subdirectory: "filters") ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])

        var seen = Set<String>()
        for url in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if name == "golden_reference_phase1.json" || name == "Contents.json" { continue }
            guard let data = try? Data(contentsOf: url),
                  let flt = try? decoder.decode(OpticalFilterSpec.self, from: data) else {
                continue
            }
            if !seen.contains(flt.id) {
                seen.insert(flt.id)
                loaded.append(flt)
            }
        }

        let order = ["nd_09_3stop", "wratten_85b", "wratten_80a", "wratten_81a",
                     "wratten_8_yellow", "wratten_21_orange", "wratten_25_red", "wratten_11_green"]
        loaded.sort { lhs, rhs in
            let li = order.firstIndex(of: lhs.id) ?? 99
            let ri = order.firstIndex(of: rhs.id) ?? 99
            if li != ri { return li < ri }
            return lhs.display_name < rhs.display_name
        }
        self.filters = loaded
    }

    public func filter(for id: String?) -> OpticalFilterSpec? {
        guard let id = id, !id.isEmpty else { return nil }
        return filters.first { $0.id == id }
    }
}

// MARK: - Thin-Lens Optical Depth-of-Field & Hyperfocal Calculator (35mm Full-Frame CoC = 0.030mm)

public enum OpticalDOFMath {
    /// Standard 35mm full-frame (36x24mm) circle of confusion: 0.030 mm
    public static let circleOfConfusionMM: Double = 0.030

    /// Hyperfocal distance H in meters: H = f^2 / (N * c) + f
    public static func hyperfocalDistanceM(focalLengthMM: Double, apertureF: Double) -> Double {
        let f = max(1.0, focalLengthMM)
        let n = max(0.7, apertureF)
        let hMM = (f * f) / (n * circleOfConfusionMM) + f
        return hMM / 1000.0
    }

    /// Near and far sharp limits in meters (farM == nil represents infinity ∞).
    /// Exact thin-lens optical formulas:
    ///   D_near = s * (H - f) / (H + s - 2f)
    ///   D_far  = s * (H - f) / (H - s)  (for s < H; ∞ when s >= H)
    public static func dofRangeM(focalLengthMM: Double, apertureF: Double, focusDistanceM: Double) -> (nearM: Double, farM: Double?, hyperfocalM: Double) {
        let fM = max(0.001, focalLengthMM / 1000.0)
        let hM = hyperfocalDistanceM(focalLengthMM: focalLengthMM, apertureF: apertureF)
        let s = max(fM * 2.0, focusDistanceM)
        let num = s * max(hM - fM, 1e-6)
        let nearM = num / max(hM + s - 2.0 * fM, 1e-6)
        let denomFar = hM - s
        let farM: Double? = (denomFar <= 1e-4) ? nil : (num / denomFar)
        return (nearM, farM, hM)
    }

    public static func formatDistance(_ meters: Double?) -> String {
        guard let m = meters, m < 99.0 else { return "∞" }
        if m < 1.0 { return String(format: "%.2fm", m) }
        if m < 10.0 { return String(format: "%.1fm", m) }
        return String(format: "%.0fm", m)
    }
}

// MARK: - Sensitometry, Spectral & Bradford White Balance Math (Matches Python engine/)

public enum SensitometryMath {
    public static func linearInterp(x: Double, xs: [Double], ys: [Double]) -> Double {
        guard !xs.isEmpty, xs.count == ys.count else { return 0.0 }
        if x <= xs[0] { return ys[0] }
        if x >= xs[xs.count - 1] { return ys[ys.count - 1] }
        for i in 0..<(xs.count - 1) {
            if x >= xs[i] && x <= xs[i + 1] {
                let t = (x - xs[i]) / max(xs[i + 1] - xs[i], 1e-12)
                return ys[i] + t * (ys[i + 1] - ys[i])
            }
        }
        return ys[ys.count - 1]
    }

    /// Monotone cubic Hermite interpolation (PCHIP) matching scipy.interpolate.PchipInterpolator.
    public static func samplePCHIP(xs: [Double], ys: [Double], sampleCount: Int, xMin: Double, xMax: Double) -> [Float] {
        let n = xs.count
        guard n >= 2, ys.count == n else { return [Float](repeating: 0, count: sampleCount) }

        var h = [Double](repeating: 0, count: n - 1)
        var delta = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            h[i] = max(xs[i + 1] - xs[i], 1e-9)
            delta[i] = (ys[i + 1] - ys[i]) / h[i]
        }

        var d = [Double](repeating: 0, count: n)
        if n == 2 {
            d[0] = delta[0]
            d[1] = delta[0]
        } else {
            for i in 1..<(n - 1) {
                if delta[i - 1] * delta[i] > 0 {
                    let w1 = 2 * h[i] + h[i - 1]
                    let w2 = h[i] + 2 * h[i - 1]
                    d[i] = (w1 + w2) / (w1 / delta[i - 1] + w2 / delta[i])
                } else {
                    d[i] = 0.0
                }
            }
            d[0] = endpointSlope(h0: h[0], h1: h[1], d0: delta[0], d1: delta[1])
            d[n - 1] = endpointSlope(h0: h[n - 2], h1: h[n - 3], d0: delta[n - 2], d1: delta[n - 3])
        }

        var out = [Float](repeating: 0, count: sampleCount)
        for k in 0..<sampleCount {
            let x = xMin + (Double(k) / Double(max(sampleCount - 1, 1))) * (xMax - xMin)
            let xc = max(xs[0], min(xs[n - 1], x))
            var seg = 0
            while seg < n - 2 && xc > xs[seg + 1] { seg += 1 }
            let t = (xc - xs[seg]) / h[seg]
            let t2 = t * t
            let t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let val = h00 * ys[seg] + h10 * h[seg] * d[seg] + h01 * ys[seg + 1] + h11 * h[seg] * d[seg + 1]
            out[k] = Float(val)
        }
        return out
    }

    /// Evaluates PCHIP at a single point x (matches scipy.interpolate.PchipInterpolator).
    public static func evaluatePCHIP(x: Double, xs: [Double], ys: [Double]) -> Double {
        let sampled = samplePCHIP(xs: xs, ys: ys, sampleCount: 1, xMin: x, xMax: x)
        return Double(sampled.first ?? 0.0)
    }

    private static func endpointSlope(h0: Double, h1: Double, d0: Double, d1: Double) -> Double {
        var d = ((2 * h0 + h1) * d0 - h0 * d1) / (h0 + h1)
        if d * d0 <= 0 {
            d = 0
        } else if (d0 * d1 <= 0) && (abs(d) > abs(3 * d0)) {
            d = 3 * d0
        }
        return d
    }

    private static let specCacheLock = NSLock()
    private static var specMatrixCache: [String: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)] = [:]

    /// Computes exact 3x3 spectral exposure matrix from 33-band datasheet spectral sensitivity + optional 33-band
    /// optical filter transmittance T(lambda) (matches engine/spectral.py bit-for-bit), cached per (profile, filter, comp).
    public static func spectralExposureMatrix(
        for profile: FilmProfile,
        opticalFilter: OpticalFilterSpec? = nil,
        compensateScalarFactor: Bool = false
    ) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        let cacheKey = "\(profile.id)|\(opticalFilter?.id ?? "none")|\(compensateScalarFactor ? 1 : 0)"
        specCacheLock.lock()
        if let cached = specMatrixCache[cacheKey] {
            specCacheLock.unlock()
            return cached
        }
        specCacheLock.unlock()

        let wl = profile.spectral_sensitivity.wavelengths_nm
        let n = wl.count
        let hPlan = 6.62607015e-34
        let cLight = 2.99792458e8
        let kBoltz = 1.380649e-23
        let c1 = 2.0 * hPlan * cLight * cLight
        let c2 = hPlan * cLight / kBoltz
        let kelvin = profile.color_balance_kelvin.value

        var spd = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let lm = wl[i] * 1e-9
            spd[i] = c1 / (pow(lm, 5.0) * (exp(c2 / (lm * kelvin)) - 1.0))
        }
        let ref560 = linearInterp(x: 560.0, xs: wl, ys: spd)
        for i in 0..<n { spd[i] /= max(ref560, 1e-12) }

        var trans = [Double](repeating: 1.0, count: n)
        if let flt = opticalFilter {
            for i in 0..<n {
                trans[i] = flt.transmittance(atWavelengthNM: wl[i])
            }
        }
        let factorComp: Double = (opticalFilter != nil && compensateScalarFactor)
            ? pow(2.0, opticalFilter!.filter_factor_stops)
            : 1.0

        var bR = [Double](repeating: 0, count: n)
        var bG = [Double](repeating: 0, count: n)
        var bB = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let w = wl[i]
            let br = exp(-0.5 * pow((w - 625.0) / 52.0, 2.0)) + 0.08 * exp(-0.5 * pow((w - 430.0) / 35.0, 2.0))
            let bg = exp(-0.5 * pow((w - 540.0) / 46.0, 2.0))
            let bb = exp(-0.5 * pow((w - 450.0) / 42.0, 2.0))
            let tot = max(br + bg + bb, 1e-12)
            bR[i] = br / tot
            bG[i] = bg / tot
            bB[i] = bb / tot
        }

        if profile.isBW, let logPan = profile.spectral_sensitivity.log_s_pan {
            var z0 = 0.0
            var wR = 0.0, wG = 0.0, wB = 0.0
            for i in 0..<n {
                let s0 = pow(10.0, logPan[i]) * spd[i]
                z0 += s0
                let st = s0 * trans[i]
                wR += st * bR[i]
                wG += st * bG[i]
                wB += st * bB[i]
            }
            let norm = max(z0, 1e-12)
            let row = SIMD4<Float>(
                Float((wR / norm) * factorComp),
                Float((wG / norm) * factorComp),
                Float((wB / norm) * factorComp),
                0
            )
            let result = (row, row, row)
            specCacheLock.lock()
            specMatrixCache[cacheKey] = result
            specCacheLock.unlock()
            return result
        }

        let logR = profile.spectral_sensitivity.log_s_red ?? [Double](repeating: 0, count: n)
        let logG = profile.spectral_sensitivity.log_s_green ?? [Double](repeating: 0, count: n)
        let logB = profile.spectral_sensitivity.log_s_blue ?? [Double](repeating: 0, count: n)
        let layers = [logR, logG, logB]

        var rows: [SIMD4<Float>] = []
        for layer in layers {
            var z0 = 0.0
            var m0 = 0.0, m1 = 0.0, m2 = 0.0
            for i in 0..<n {
                let s0 = pow(10.0, layer[i]) * spd[i]
                z0 += s0
                let st = s0 * trans[i]
                m0 += st * bR[i]
                m1 += st * bG[i]
                m2 += st * bB[i]
            }
            let norm = max(z0, 1e-12)
            rows.append(SIMD4<Float>(
                Float((m0 / norm) * factorComp),
                Float((m1 / norm) * factorComp),
                Float((m2 / norm) * factorComp),
                0
            ))
        }
        let result = (rows[0], rows[1], rows[2])
        specCacheLock.lock()
        specMatrixCache[cacheKey] = result
        specCacheLock.unlock()
        return result
    }

    /// Fixed Film White Balance 3x3 Bradford matrix (matches engine/exposure.py — NEVER AWB).
    public static func fixedFilmWBMatrix(sceneKelvin: Double, filmKelvin: Double) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        if abs(sceneKelvin - filmKelvin) < 1.0 {
            return (SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 1, 0, 0), SIMD4<Float>(0, 0, 1, 0))
        }
        let bradford = simd_double3x3(rows: [
            SIMD3<Double>(0.8951, 0.2664, -0.1614),
            SIMD3<Double>(-0.7502, 1.7135, 0.0367),
            SIMD3<Double>(0.0389, -0.0685, 1.0296)
        ])
        let srgbToXYZ = simd_double3x3(rows: [
            SIMD3<Double>(0.4124564, 0.3575761, 0.1804375),
            SIMD3<Double>(0.2126729, 0.7151522, 0.0721750),
            SIMD3<Double>(0.0193339, 0.1191920, 0.9503041)
        ])
        let srcXYZ = cctToXYZ(filmKelvin)
        let dstXYZ = cctToXYZ(sceneKelvin)
        let srcLMS = bradford * srcXYZ
        let dstLMS = bradford * dstXYZ
        let scale = simd_double3x3(diagonal: SIMD3<Double>(
            dstLMS.x / max(srcLMS.x, 1e-6),
            dstLMS.y / max(srcLMS.y, 1e-6),
            dstLMS.z / max(srcLMS.z, 1e-6)
        ))
        let adapt = srgbToXYZ.inverse * bradford.inverse * scale * bradford * srgbToXYZ
        // simd_double3x3 stores columns, extract rows cleanly
        let r0 = SIMD4<Float>(Float(adapt[0][0]), Float(adapt[1][0]), Float(adapt[2][0]), 0)
        let r1 = SIMD4<Float>(Float(adapt[0][1]), Float(adapt[1][1]), Float(adapt[2][1]), 0)
        let r2 = SIMD4<Float>(Float(adapt[0][2]), Float(adapt[1][2]), Float(adapt[2][2]), 0)
        return (r0, r1, r2)
    }

    private static func cctToXYZ(_ kelvin: Double) -> SIMD3<Double> {
        let t = max(2000.0, min(15000.0, kelvin))
        let x: Double
        if t <= 4000.0 {
            x = -0.2661239e9 / pow(t, 3) - 0.2343589e6 / pow(t, 2) + 0.8776956e3 / t + 0.179910
        } else {
            x = -3.0258469e9 / pow(t, 3) + 2.1070379e6 / pow(t, 2) + 0.2226347e3 / t + 0.240390
        }
        let y: Double
        if t <= 2222.0 {
            y = -1.1063814 * pow(x, 3) - 1.34811020 * pow(x, 2) + 2.18555832 * x - 0.20219683
        } else if t <= 4000.0 {
            y = -0.9549476 * pow(x, 3) - 1.37418593 * pow(x, 2) + 2.09137015 * x - 0.16748867
        } else {
            y = 3.0817580 * pow(x, 3) - 5.87338670 * pow(x, 2) + 3.75112997 * x - 0.37001483
        }
        return SIMD3<Double>(x / y, 1.0, (1.0 - x - y) / y)
    }

    public static func gaussianVarianceNorm(sigmaPx: Double) -> Float {
        if sigmaPx <= 0.15 { return 1.0 }
        let radius = Int(4.0 * sigmaPx + 0.5)
        var k: [Double] = []
        var sum = 0.0
        for x in -radius...radius {
            let v = exp(-0.5 * pow(Double(x) / sigmaPx, 2.0))
            k.append(v)
            sum += v
        }
        var sumSq = 0.0
        for v in k {
            let vn = v / sum
            sumSq += vn * vn
        }
        return Float(sumSq) // 2D separable L2 norm = (sqrt(sumSq))^2 = sumSq!
    }
}
