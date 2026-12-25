import AVFoundation
import Foundation

// MARK: - Physical Cameras & Modes

public enum PhysicalLens: String, CaseIterable, Codable, Identifiable {
    case ultraWide = "ultrawide_13mm"
    case wide = "wide_26mm"
    case telephoto = "tele_77mm"
    case lidarWide = "lidar_wide_26mm"

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .ultraWide: return "camera.lens.ultrawide"
        case .wide: return "camera.lens.wide"
        case .telephoto: return "camera.lens.tele"
        case .lidarWide: return "camera.lens.lidar_wide"
        }
    }

    public var nominalFocalLengthMM: Double {
        switch self {
        case .ultraWide: return 13.0
        case .wide, .lidarWide: return 26.0
        case .telephoto: return 77.0
        }
    }

    public var nominalAperture: Double {
        switch self {
        case .ultraWide: return 1.8
        case .wide, .lidarWide: return 1.5
        case .telephoto: return 2.8
        }
    }

    public var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        case .telephoto: return .builtInTelephotoCamera
        case .lidarWide: return .builtInLiDARDepthCamera
        }
    }

    public var isPhysicalSingleCamera: Bool {
        self != .lidarWide
    }
}

public enum CaptureMode: String, CaseIterable, Codable, Identifiable {
    case bayerRAW = "bayer_raw"
    case lidarRAWProbe = "lidar_raw_probe"
    case proRAW = "proraw"
    case hdrCompare = "hdr_compare"

    public var id: String { rawValue }

    public var localizationKey: String {
        switch self {
        case .bayerRAW: return "mode.bayer_raw"
        case .lidarRAWProbe: return "mode.lidar_raw"
        case .proRAW: return "mode.proraw"
        case .hdrCompare: return "mode.hdr_compare"
        }
    }
}

public enum DepthCaptureStrategy: String, Codable {
    case none
    case directEmbeddedWithRAW = "direct_embedded_with_raw"
    case sequentialHandoffLiDARToWideBayer = "sequential_handoff_lidar_to_wide_bayer"
    case unavailable = "unavailable"
}

// MARK: - FourCC & Exposure Math (SPEC Section 7)

public enum FourCCFormatter {
    public static func string(from code: OSType) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF)
        ]
        let isPrintable = bytes.allSatisfy { $0 >= 32 && $0 <= 126 }
        if isPrintable, let text = String(bytes: bytes, encoding: .ascii) {
            return text
        }
        return String(format: "0x%08X", code)
    }
}

public enum ExposureMath {
    /// SPEC Section 7:
    /// EV100_canh = log2(N_dt^2 / t_dt) - log2(ISO_dt / 100)
    /// If the current frame has a non-zero exposureTargetOffset (stops above/below meter target),
    /// subtracting it yields the true metered scene EV100 (optional; pass 0 for raw frame EV100).
    public static func ev100Scene(
        aperture: Double,
        exposureDurationSeconds: Double,
        iso: Double,
        exposureTargetOffset: Double = 0.0
    ) -> Double {
        guard aperture > 0, exposureDurationSeconds > 0, iso > 0 else { return 0.0 }
        let rawEV100 = log2((aperture * aperture) / exposureDurationSeconds) - log2(iso / 100.0)
        return rawEV100 - exposureTargetOffset
    }

    /// SPEC Section 7:
    /// delta_stop = EV100_canh + log2(ISO_phim / 100) - log2(N^2 / t)
    /// delta_stop > 0 means overexposure.
    public static func deltaStop(
        ev100Scene: Double,
        filmISO: Double,
        virtualAperture: Double,
        virtualShutterSeconds: Double
    ) -> Double {
        guard filmISO > 0, virtualAperture > 0, virtualShutterSeconds > 0 else { return 0.0 }
        return ev100Scene + log2(filmISO / 100.0) - log2((virtualAperture * virtualAperture) / virtualShutterSeconds)
    }

    /// Returns metered shutter speed (seconds) recommended by the camera's light meter for a given dial ISO and aperture.
    /// SPEC Section 7 & 10: dial ISO affects only the light meter; doubling dial ISO halves shutter time -> -1 stop on true film.
    public static func meteredShutterSeconds(
        ev100Scene: Double,
        dialISO: Double,
        aperture: Double
    ) -> Double {
        guard dialISO > 0, aperture > 0 else { return 1.0 / 60.0 }
        let targetEV = ev100Scene + log2(dialISO / 100.0)
        return (aperture * aperture) / pow(2.0, targetEV)
    }
}

// MARK: - Telemetry & Capture Metadata

public struct ExposureTelemetry: Codable, Equatable {
    public let aperture: Double
    public let exposureDurationSeconds: Double
    public let iso: Double
    public let exposureTargetOffset: Double
    public let exposureTargetBias: Double
    public let lensPosition: Double
    public let ev100Scene: Double

    public init(
        aperture: Double,
        exposureDurationSeconds: Double,
        iso: Double,
        exposureTargetOffset: Double,
        exposureTargetBias: Double,
        lensPosition: Double
    ) {
        self.aperture = aperture
        self.exposureDurationSeconds = exposureDurationSeconds
        self.iso = iso
        self.exposureTargetOffset = exposureTargetOffset
        self.exposureTargetBias = exposureTargetBias
        self.lensPosition = lensPosition
        self.ev100Scene = ExposureMath.ev100Scene(
            aperture: aperture,
            exposureDurationSeconds: exposureDurationSeconds,
            iso: iso,
            exposureTargetOffset: exposureTargetOffset
        )
    }

    public var formattedShutter: String {
        guard exposureDurationSeconds > 0 else { return "--" }
        if exposureDurationSeconds >= 0.5 {
            return String(format: "%.2fs", exposureDurationSeconds)
        }
        let denom = max(1, Int(round(1.0 / exposureDurationSeconds)))
        return "1/\(denom)s"
    }
}

public struct DepthMetadata: Codable, Equatable {
    public let strategy: DepthCaptureStrategy
    public let width: Int
    public let height: Int
    public let pixelFormatFourCC: String
    public let centerDistanceMeters: Double?
    public let minDistanceMeters: Double?
    public let maxDistanceMeters: Double?
    public let handoffLatencyMs: Double?
    public let rawDepthFileName: String?
    public let previewImageFileName: String?
    public let notes: String?

    public init(
        strategy: DepthCaptureStrategy,
        width: Int,
        height: Int,
        pixelFormatFourCC: String,
        centerDistanceMeters: Double?,
        minDistanceMeters: Double?,
        maxDistanceMeters: Double?,
        handoffLatencyMs: Double?,
        rawDepthFileName: String?,
        previewImageFileName: String?,
        notes: String?
    ) {
        self.strategy = strategy
        self.width = width
        self.height = height
        self.pixelFormatFourCC = pixelFormatFourCC
        self.centerDistanceMeters = centerDistanceMeters
        self.minDistanceMeters = minDistanceMeters
        self.maxDistanceMeters = maxDistanceMeters
        self.handoffLatencyMs = handoffLatencyMs
        self.rawDepthFileName = rawDepthFileName
        self.previewImageFileName = previewImageFileName
        self.notes = notes
    }
}

public struct CapturedFrameRecord: Codable, Equatable, Identifiable {
    public let id: String
    public let fileName: String
    public let fileSizeBytes: Int64
    public let rawFormatFourCC: String
    public let isBayerRAW: Bool
    public let isAppleProRAW: Bool
    public let width: Int
    public let height: Int
    public let requestedEvOffset: Double
    public let exposure: ExposureTelemetry
    public let embeddedDepthPresent: Bool

    public init(
        id: String = UUID().uuidString,
        fileName: String,
        fileSizeBytes: Int64,
        rawFormatFourCC: String,
        isBayerRAW: Bool,
        isAppleProRAW: Bool,
        width: Int,
        height: Int,
        requestedEvOffset: Double,
        exposure: ExposureTelemetry,
        embeddedDepthPresent: Bool
    ) {
        self.id = id
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.rawFormatFourCC = rawFormatFourCC
        self.isBayerRAW = isBayerRAW
        self.isAppleProRAW = isAppleProRAW
        self.width = width
        self.height = height
        self.requestedEvOffset = requestedEvOffset
        self.exposure = exposure
        self.embeddedDepthPresent = embeddedDepthPresent
    }
}

public struct CaptureSessionMetadata: Codable, Equatable, Identifiable {
    public let id: String
    public let folderName: String
    public let createdAt: Date
    public let appVersion: String
    public let deviceModel: String
    public let systemVersion: String
    public let requestedLens: PhysicalLens
    public let actualDeviceType: String
    public let actualDeviceUniqueID: String
    public let mode: CaptureMode
    public let frames: [CapturedFrameRecord]
    public let depth: DepthMetadata?
    public let notes: [String]

    public init(
        id: String = UUID().uuidString,
        folderName: String,
        createdAt: Date = Date(),
        appVersion: String,
        deviceModel: String,
        systemVersion: String,
        requestedLens: PhysicalLens,
        actualDeviceType: String,
        actualDeviceUniqueID: String,
        mode: CaptureMode,
        frames: [CapturedFrameRecord],
        depth: DepthMetadata?,
        notes: [String]
    ) {
        self.id = id
        self.folderName = folderName
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.deviceModel = deviceModel
        self.systemVersion = systemVersion
        self.requestedLens = requestedLens
        self.actualDeviceType = actualDeviceType
        self.actualDeviceUniqueID = actualDeviceUniqueID
        self.mode = mode
        self.frames = frames
        self.depth = depth
        self.notes = notes
    }
}

// MARK: - Hardware Probe Models

public struct RawFormatDescriptor: Codable, Equatable {
    public let code: UInt32
    public let fourCC: String
    public let isBayerRAW: Bool
    public let isAppleProRAW: Bool
}

public struct CameraHardwareInfo: Codable, Equatable, Identifiable {
    public var id: String { deviceTypeRaw }
    public let label: String
    public let deviceTypeRaw: String
    public let available: Bool
    public let localizedName: String?
    public let lensAperture: Double?
    public let minISO: Double?
    public let maxISO: Double?
    public let minExposureSeconds: Double?
    public let maxExposureSeconds: Double?
    public let activeDimensions: String?
    public let isAppleProRAWSupported: Bool
    public let isDepthDataDeliverySupported: Bool
    public let supportedDepthFormatsCount: Int
    public let maxBracketedCapturePhotoCount: Int
    public let rawFormatsWithProRAWOff: [RawFormatDescriptor]
    public let rawFormatsWithProRAWOn: [RawFormatDescriptor]
    public let rawPlusDepthDirectAttemptResult: String
    public let errorMessage: String?
}

public struct HardwareProbeReport: Codable, Equatable {
    public let timestamp: Date
    public let deviceModel: String
    public let systemVersion: String
    public let isMultiCamSupported: Bool
    public let wideAndLiDARMultiCamCompatible: Bool
    public let wideAndLiDARMultiCamNote: String
    public let cameras: [CameraHardwareInfo]
}
