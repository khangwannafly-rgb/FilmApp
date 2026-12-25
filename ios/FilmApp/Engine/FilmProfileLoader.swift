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

    public var isBW: Bool { process.value.uppercased() == "BW" }
    public var isSlide: Bool { process.value.uppercased() == "E-6" }
    public var isColorNegative: Bool { process.value.uppercased() == "C-41" }
    public var dxISO: Double { recommended_ei?.value ?? iso_true.value }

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

// MARK: - Optical Lens Catalog (Matches SPEC Sections 4 & 5 and Python engine/optics.py)

public struct VirtualLensSpec: Identifiable, Codable, Equatable {
    public let id: String
    public let displayName: String
    public let focalLengthMM: Double
    public let maxAperture: Double
    public let minAperture: Double
    public let apertureBlades: Int
    public let distortionK1: Double
    public let vignetteStrength: Double
    public let flareStrength: Double
    public let minFocusDistanceM: Double
    public let physicalLens: PhysicalLens
    public let cropZoomFactor: Double
    public let burstMergeCount: Int
    public let apertureStops: [Double]

    public static let slrLenses: [VirtualLensSpec] = [
        VirtualLensSpec(id: "slr_28_f28", displayName: "28mm f/2.8", focalLengthMM: 28, maxAperture: 2.8, minAperture: 22, apertureBlades: 6, distortionK1: -0.028, vignetteStrength: 0.38, flareStrength: 0.06, minFocusDistanceM: 0.30, physicalLens: .wide, cropZoomFactor: 28.0 / 26.0, burstMergeCount: 1, apertureStops: [2.8, 4, 5.6, 8, 11, 16, 22]),
        VirtualLensSpec(id: "slr_35_f20", displayName: "35mm f/2", focalLengthMM: 35, maxAperture: 2.0, minAperture: 22, apertureBlades: 7, distortionK1: -0.015, vignetteStrength: 0.32, flareStrength: 0.05, minFocusDistanceM: 0.30, physicalLens: .wide, cropZoomFactor: 35.0 / 26.0, burstMergeCount: 3, apertureStops: [2.0, 2.8, 4, 5.6, 8, 11, 16, 22]),
        VirtualLensSpec(id: "slr_50_f14", displayName: "50mm f/1.4", focalLengthMM: 50, maxAperture: 1.4, minAperture: 22, apertureBlades: 7, distortionK1: -0.008, vignetteStrength: 0.28, flareStrength: 0.07, minFocusDistanceM: 0.45, physicalLens: .wide, cropZoomFactor: 50.0 / 26.0, burstMergeCount: 3, apertureStops: [1.4, 2.0, 2.8, 4, 5.6, 8, 11, 16, 22]),
        VirtualLensSpec(id: "slr_85_f18", displayName: "85mm f/1.8", focalLengthMM: 85, maxAperture: 1.8, minAperture: 22, apertureBlades: 8, distortionK1: 0.006, vignetteStrength: 0.24, flareStrength: 0.04, minFocusDistanceM: 0.85, physicalLens: .telephoto, cropZoomFactor: 85.0 / 77.0, burstMergeCount: 1, apertureStops: [1.8, 2.8, 4, 5.6, 8, 11, 16, 22]),
        VirtualLensSpec(id: "slr_135_f28", displayName: "135mm f/2.8", focalLengthMM: 135, maxAperture: 2.8, minAperture: 22, apertureBlades: 9, distortionK1: 0.010, vignetteStrength: 0.22, flareStrength: 0.04, minFocusDistanceM: 1.30, physicalLens: .telephoto, cropZoomFactor: 135.0 / 77.0, burstMergeCount: 3, apertureStops: [2.8, 4, 5.6, 8, 11, 16, 22])
    ]

    public static let pnsFixed35 = VirtualLensSpec(
        id: "pns_35_f28", displayName: "35mm f/2.8", focalLengthMM: 35, maxAperture: 2.8, minAperture: 16, apertureBlades: 5, distortionK1: -0.022, vignetteStrength: 0.42, flareStrength: 0.08, minFocusDistanceM: 0.45, physicalLens: .wide, cropZoomFactor: 35.0 / 26.0, burstMergeCount: 2, apertureStops: [2.8, 4, 5.6, 8, 11, 16]
    )

    public static let pnsZoomSteps: [VirtualLensSpec] = [
        VirtualLensSpec(id: "pns_zoom_38", displayName: "38mm f/3.8", focalLengthMM: 38, maxAperture: 3.8, minAperture: 16, apertureBlades: 5, distortionK1: -0.032, vignetteStrength: 0.45, flareStrength: 0.09, minFocusDistanceM: 0.60, physicalLens: .wide, cropZoomFactor: 38.0 / 26.0, burstMergeCount: 2, apertureStops: [3.8, 5.6, 8, 11, 16]),
        VirtualLensSpec(id: "pns_zoom_50", displayName: "50mm f/5.0", focalLengthMM: 50, maxAperture: 5.0, minAperture: 16, apertureBlades: 5, distortionK1: -0.010, vignetteStrength: 0.38, flareStrength: 0.08, minFocusDistanceM: 0.65, physicalLens: .wide, cropZoomFactor: 50.0 / 26.0, burstMergeCount: 3, apertureStops: [5.0, 8, 11, 16]),
        VirtualLensSpec(id: "pns_zoom_80", displayName: "80mm f/7.2", focalLengthMM: 80, maxAperture: 7.2, minAperture: 22, apertureBlades: 5, distortionK1: 0.014, vignetteStrength: 0.34, flareStrength: 0.08, minFocusDistanceM: 0.85, physicalLens: .telephoto, cropZoomFactor: 80.0 / 77.0, burstMergeCount: 1, apertureStops: [7.2, 11, 16, 22]),
        VirtualLensSpec(id: "pns_zoom_90", displayName: "90mm f/8.0", focalLengthMM: 90, maxAperture: 8.0, minAperture: 22, apertureBlades: 5, distortionK1: 0.018, vignetteStrength: 0.36, flareStrength: 0.09, minFocusDistanceM: 0.90, physicalLens: .telephoto, cropZoomFactor: 90.0 / 77.0, burstMergeCount: 2, apertureStops: [8.0, 11, 16, 22])
    ]

    public static func find(by id: String?) -> VirtualLensSpec? {
        guard let id = id else { return nil }
        let all = slrLenses + [pnsFixed35] + pnsZoomSteps
        return all.first { $0.id == id }
    }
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

    /// Computes exact 3x3 spectral exposure matrix from 33-band datasheet spectral sensitivity (matches engine/spectral.py), cached per profile ID.
    public static func spectralExposureMatrix(for profile: FilmProfile) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) {
        specCacheLock.lock()
        if let cached = specMatrixCache[profile.id] {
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
            var wR = 0.0, wG = 0.0, wB = 0.0
            for i in 0..<n {
                let s = pow(10.0, logPan[i]) * spd[i]
                wR += s * bR[i]
                wG += s * bG[i]
                wB += s * bB[i]
            }
            let sum = max(wR + wG + wB, 1e-12)
            let row = SIMD4<Float>(Float(wR / sum), Float(wG / sum), Float(wB / sum), 0)
            let result = (row, row, row)
            specCacheLock.lock()
            specMatrixCache[profile.id] = result
            specCacheLock.unlock()
            return result
        }

        let logR = profile.spectral_sensitivity.log_s_red ?? [Double](repeating: 0, count: n)
        let logG = profile.spectral_sensitivity.log_s_green ?? [Double](repeating: 0, count: n)
        let logB = profile.spectral_sensitivity.log_s_blue ?? [Double](repeating: 0, count: n)
        let layers = [logR, logG, logB]

        var rows: [SIMD4<Float>] = []
        for layer in layers {
            var m0 = 0.0, m1 = 0.0, m2 = 0.0
            for i in 0..<n {
                let s = pow(10.0, layer[i]) * spd[i]
                m0 += s * bR[i]
                m1 += s * bG[i]
                m2 += s * bB[i]
            }
            let rSum = max(m0 + m1 + m2, 1e-12)
            rows.append(SIMD4<Float>(Float(m0 / rSum), Float(m1 / rSum), Float(m2 / rSum), 0))
        }
        let result = (rows[0], rows[1], rows[2])
        specCacheLock.lock()
        specMatrixCache[profile.id] = result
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
