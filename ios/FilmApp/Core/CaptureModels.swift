import Foundation

public enum CameraChoice: String, CaseIterable, Identifiable, Codable {
    case ultraWide = "ultrawide"
    case wide = "wide"
    case telephoto = "telephoto"
    case lidarWide = "lidar_wide"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .ultraWide: return "0.5x"
        case .wide: return "1x"
        case .telephoto: return "3x"
        case .lidarWide: return "LiDAR"
        }
    }

    public var displayName: String {
        switch self {
        case .ultraWide: return "0.5x Ultra Wide (13mm)"
        case .wide: return "1x Wide (26mm)"
        case .telephoto: return "3x Telephoto (77mm)"
        case .lidarWide: return "LiDAR + Wide"
        }
    }
}

public enum CaptureMode: String, CaseIterable, Identifiable, Codable {
    case bayerSingle = "bayer_raw"
    case bayerBracket = "bayer_bracket"
    case proRAW = "proraw"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bayerSingle: return "Bayer RAW"
        case .bayerBracket: return "Bayer Bracket"
        case .proRAW: return "ProRAW"
        }
    }
}

public struct BracketStepSpec: Equatable, Codable {
    public let evOffset: Double
    public let exposureDurationSeconds: Double
    public let iso: Double
    public let clamped: Bool

    public init(evOffset: Double, exposureDurationSeconds: Double, iso: Double, clamped: Bool) {
        self.evOffset = evOffset
        self.exposureDurationSeconds = exposureDurationSeconds
        self.iso = iso
        self.clamped = clamped
    }
}

public enum CaptureMath {
    public static func ev100(aperture: Double, exposureDurationSeconds: Double, iso: Double) -> Double? {
        guard aperture > 0, exposureDurationSeconds > 0, iso > 0 else { return nil }
        return log2((aperture * aperture) / exposureDurationSeconds) - log2(iso / 100.0)
    }

    public static func fourCCString(_ code: UInt32) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        if bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }) {
            return String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08X", code)
        }
        return String(format: "0x%08X", code)
    }

    public static func computeManualBracket(
        baseDurationSeconds: Double,
        baseISO: Double,
        evOffsets: [Double],
        minDurationSeconds: Double,
        maxDurationSeconds: Double,
        minISO: Double,
        maxISO: Double
    ) -> [BracketStepSpec] {
        let safeMinDur = max(minDurationSeconds, 1e-7)
        let safeMaxDur = max(maxDurationSeconds, safeMinDur)
        let safeMinISO = max(minISO, 1.0)
        let safeMaxISO = max(maxISO, safeMinISO)

        let clampedBaseDur = min(max(baseDurationSeconds, safeMinDur), safeMaxDur)
        let clampedBaseISO = min(max(baseISO, safeMinISO), safeMaxISO)

        return evOffsets.map { ev in
            let factor = pow(2.0, ev)
            let desiredDur = clampedBaseDur * factor
            let actualDur = min(max(desiredDur, safeMinDur), safeMaxDur)
            let remainingFactor = desiredDur / actualDur
            let desiredISO = clampedBaseISO * remainingFactor
            let actualISO = min(max(desiredISO, safeMinISO), safeMaxISO)

            let achievedFactor = (actualDur / clampedBaseDur) * (actualISO / clampedBaseISO)
            let achievedEV = log2(max(achievedFactor, 1e-12))
            let wasClamped = abs(achievedEV - ev) > 0.05

            return BracketStepSpec(
                evOffset: ev,
                exposureDurationSeconds: actualDur,
                iso: actualISO,
                clamped: wasClamped
            )
        }
    }

    public static func makeCaptureFolderName(date: Date, camera: CameraChoice, mode: CaptureMode) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return "\(formatter.string(from: date))_\(camera.rawValue)_\(mode.rawValue)"
    }

    public static func formatShutter(_ seconds: Double) -> String {
        guard seconds > 0 else { return "--" }
        if seconds >= 0.5 {
            return String(format: "%.2fs", seconds)
        }
        let denom = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(denom)s"
    }
}

public struct DepthSampleSummary: Codable, Equatable {
    public let timestampSeconds: Double
    public let width: Int
    public let height: Int
    public let centerMeters: Double?
    public let minMeters: Double?
    public let maxMeters: Double?
    public let validPixelFraction: Double
    public let accuracy: String
    public let quality: String
    public let isFiltered: Bool

    public init(
        timestampSeconds: Double,
        width: Int,
        height: Int,
        centerMeters: Double?,
        minMeters: Double?,
        maxMeters: Double?,
        validPixelFraction: Double,
        accuracy: String,
        quality: String,
        isFiltered: Bool
    ) {
        self.timestampSeconds = timestampSeconds
        self.width = width
        self.height = height
        self.centerMeters = centerMeters
        self.minMeters = minMeters
        self.maxMeters = maxMeters
        self.validPixelFraction = validPixelFraction
        self.accuracy = accuracy
        self.quality = quality
        self.isFiltered = isFiltered
    }
}

public struct CapturedFrameMetadata: Codable {
    public let filename: String
    public let isRawPhoto: Bool
    public let isBayerRAW: Bool
    public let isAppleProRAW: Bool
    public let pixelFormatFourCC: String
    public let pixelFormatCode: UInt32
    public let fileSizeBytes: Int
    public let bracketIndex: Int?
    public let requestedBracketEV: Double?
    public let actualISO: Double?
    public let actualExposureDurationSeconds: Double?
    public let aperture: Double?
    public let ev100: Double?
    public let embeddedDepthPresent: Bool
    public let embeddedDepthSummary: DepthSampleSummary?
    public let dngDimensions: String?

    public init(
        filename: String,
        isRawPhoto: Bool,
        isBayerRAW: Bool,
        isAppleProRAW: Bool,
        pixelFormatFourCC: String,
        pixelFormatCode: UInt32,
        fileSizeBytes: Int,
        bracketIndex: Int?,
        requestedBracketEV: Double?,
        actualISO: Double?,
        actualExposureDurationSeconds: Double?,
        aperture: Double?,
        ev100: Double?,
        embeddedDepthPresent: Bool,
        embeddedDepthSummary: DepthSampleSummary?,
        dngDimensions: String?
    ) {
        self.filename = filename
        self.isRawPhoto = isRawPhoto
        self.isBayerRAW = isBayerRAW
        self.isAppleProRAW = isAppleProRAW
        self.pixelFormatFourCC = pixelFormatFourCC
        self.pixelFormatCode = pixelFormatCode
        self.fileSizeBytes = fileSizeBytes
        self.bracketIndex = bracketIndex
        self.requestedBracketEV = requestedBracketEV
        self.actualISO = actualISO
        self.actualExposureDurationSeconds = actualExposureDurationSeconds
        self.aperture = aperture
        self.ev100 = ev100
        self.embeddedDepthPresent = embeddedDepthPresent
        self.embeddedDepthSummary = embeddedDepthSummary
        self.dngDimensions = dngDimensions
    }
}

public struct CaptureSessionMetadata: Codable {
    public let capturedAtISO8601: String
    public let deviceModel: String
    public let systemVersion: String
    public let cameraChoice: String
    public let deviceLocalizedName: String
    public let captureMode: String
    public let requestedEVBias: Double
    public let requestedEmbeddedDepth: Bool
    public let embeddedDepthAttemptResult: String
    public let meterISO: Double
    public let meterExposureDurationSeconds: Double
    public let aperture: Double
    public let meterEV100: Double?
    public let lensPosition: Double
    public let whiteBalanceGains: [Double]
    public let lidarStreamSummaryAtShutter: DepthSampleSummary?
    public let lidarTimeDeltaMs: Double?
    public let lidarRawFile: String?
    public var frames: [CapturedFrameMetadata]
    public var warnings: [String]

    public init(
        capturedAtISO8601: String,
        deviceModel: String,
        systemVersion: String,
        cameraChoice: String,
        deviceLocalizedName: String,
        captureMode: String,
        requestedEVBias: Double,
        requestedEmbeddedDepth: Bool,
        embeddedDepthAttemptResult: String,
        meterISO: Double,
        meterExposureDurationSeconds: Double,
        aperture: Double,
        meterEV100: Double?,
        lensPosition: Double,
        whiteBalanceGains: [Double],
        lidarStreamSummaryAtShutter: DepthSampleSummary?,
        lidarTimeDeltaMs: Double?,
        lidarRawFile: String?,
        frames: [CapturedFrameMetadata],
        warnings: [String]
    ) {
        self.capturedAtISO8601 = capturedAtISO8601
        self.deviceModel = deviceModel
        self.systemVersion = systemVersion
        self.cameraChoice = cameraChoice
        self.deviceLocalizedName = deviceLocalizedName
        self.captureMode = captureMode
        self.requestedEVBias = requestedEVBias
        self.requestedEmbeddedDepth = requestedEmbeddedDepth
        self.embeddedDepthAttemptResult = embeddedDepthAttemptResult
        self.meterISO = meterISO
        self.meterExposureDurationSeconds = meterExposureDurationSeconds
        self.aperture = aperture
        self.meterEV100 = meterEV100
        self.lensPosition = lensPosition
        self.whiteBalanceGains = whiteBalanceGains
        self.lidarStreamSummaryAtShutter = lidarStreamSummaryAtShutter
        self.lidarTimeDeltaMs = lidarTimeDeltaMs
        self.lidarRawFile = lidarRawFile
        self.frames = frames
        self.warnings = warnings
    }
}

public struct CameraCapabilityReport: Codable, Identifiable {
    public var id: String { cameraChoice }
    public let cameraChoice: String
    public let available: Bool
    public let localizedName: String?
    public let activeFormatDimensions: String?
    public let supportedMaxPhotoDimensions: [String]
    public let minISO: Double?
    public let maxISO: Double?
    public let minExposureSeconds: Double?
    public let maxExposureSeconds: Double?
    public let lensAperture: Double?
    public let bayerRAWFormats: [String]
    public let isAppleProRAWSupported: Bool
    public let proRAWFormats: [String]
    public let maxBracketedCapturePhotoCount: Int
    public let isDepthDataDeliverySupported: Bool
    public let supportedDepthFormats: [String]
    public let canAttachDepthDataOutputWithPhotoOutput: Bool
    public let notes: [String]
}

public struct SavedCaptureItem: Identifiable {
    public let id: String
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let dngCount: Int
    public let totalBytes: Int64
    public let createdAt: Date
    public let summaryText: String
}
