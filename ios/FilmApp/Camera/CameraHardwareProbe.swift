import AVFoundation
import CoreMedia
import Foundation

public enum DeviceSystemInfo {
    public static var hardwareIdentifier: String {
        var sysinfo = utsname()
        uname(&sysinfo)
        return withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(validatingUTF8: $0) ?? "Unknown"
            }
        }
    }

    public static var osVersionString: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    public static var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}

public final class CameraHardwareProbe {
    private let logger: AppLogger

    public init(logger: AppLogger = .shared) {
        self.logger = logger
    }

    /// Runs a comprehensive non-destructive hardware capability probe across all physical cameras + LiDAR.
    /// Caller should pause the live AVCaptureSession before calling this on a background queue.
    public func runProbe() -> HardwareProbeReport {
        logger.info("Probe", "Starting hardware camera probe on \(DeviceSystemInfo.hardwareIdentifier) / \(DeviceSystemInfo.osVersionString)")

        let lensesToProbe: [(String, AVCaptureDevice.DeviceType)] = [
            ("Ultra-Wide 13mm (.builtInUltraWideCamera)", .builtInUltraWideCamera),
            ("Wide 26mm (.builtInWideAngleCamera)", .builtInWideAngleCamera),
            ("Telephoto 77mm (.builtInTelephotoCamera)", .builtInTelephotoCamera),
            ("Wide + LiDAR (.builtInLiDARDepthCamera)", .builtInLiDARDepthCamera)
        ]

        var cameraInfos: [CameraHardwareInfo] = []
        for (label, deviceType) in lensesToProbe {
            let info = probeSingleCamera(label: label, deviceType: deviceType)
            cameraInfos.append(info)
        }

        let multiCamSupported = AVCaptureMultiCamSession.isMultiCamSupported
        let (multiCompat, multiNote) = probeWidePlusLiDARMultiCam(isMultiCamSupported: multiCamSupported)

        let report = HardwareProbeReport(
            timestamp: Date(),
            deviceModel: DeviceSystemInfo.hardwareIdentifier,
            systemVersion: DeviceSystemInfo.osVersionString,
            isMultiCamSupported: multiCamSupported,
            wideAndLiDARMultiCamCompatible: multiCompat,
            wideAndLiDARMultiCamNote: multiNote,
            cameras: cameraInfos
        )

        saveReport(report)
        logSummary(report)
        return report
    }

    private func probeSingleCamera(label: String, deviceType: AVCaptureDevice.DeviceType) -> CameraHardwareInfo {
        guard let device = AVCaptureDevice.default(deviceType, for: .video, position: .back) else {
            return CameraHardwareInfo(
                label: label,
                deviceTypeRaw: deviceType.rawValue,
                available: false,
                localizedName: nil,
                lensAperture: nil,
                minISO: nil,
                maxISO: nil,
                minExposureSeconds: nil,
                maxExposureSeconds: nil,
                activeDimensions: nil,
                isAppleProRAWSupported: false,
                isDepthDataDeliverySupported: false,
                supportedDepthFormatsCount: 0,
                maxBracketedCapturePhotoCount: 0,
                rawFormatsWithProRAWOff: [],
                rawFormatsWithProRAWOn: [],
                rawPlusDepthDirectAttemptResult: "Device unavailable",
                errorMessage: "AVCaptureDevice.default returned nil"
            )
        }

        let session = AVCaptureSession()
        let photoOutput = AVCapturePhotoOutput()

        var probeError: String? = nil
        var rawOff: [RawFormatDescriptor] = []
        var rawOn: [RawFormatDescriptor] = []
        var proRAWSupported = false
        var depthSupported = false
        var maxBracket = 0
        var directAttempt = "Not attempted"

        do {
            let input = try AVCaptureDeviceInput(device: device)
            try SafeObjC.execute {
                session.beginConfiguration()
                session.sessionPreset = .photo
                if session.canAddInput(input) {
                    session.addInput(input)
                }
                if session.canAddOutput(photoOutput) {
                    session.addOutput(photoOutput)
                }
                session.commitConfiguration()
            }

            proRAWSupported = photoOutput.isAppleProRAWSupported
            depthSupported = photoOutput.isDepthDataDeliverySupported
            maxBracket = photoOutput.maxBracketedCapturePhotoCount

            rawOff = describeRawFormats(photoOutput.availableRawPhotoPixelFormatTypes)

            if proRAWSupported {
                try SafeObjC.execute {
                    session.beginConfiguration()
                    photoOutput.isAppleProRAWEnabled = true
                    session.commitConfiguration()
                }
                rawOn = describeRawFormats(photoOutput.availableRawPhotoPixelFormatTypes)
                try SafeObjC.execute {
                    session.beginConfiguration()
                    photoOutput.isAppleProRAWEnabled = false
                    session.commitConfiguration()
                }
            }

            // Test direct RAW + Depth settings validation without blocking shutter
            if depthSupported {
                let firstBayer = rawOff.first(where: { $0.isBayerRAW })
                let firstProRAW = rawOn.first(where: { $0.isAppleProRAW })

                if let bayer = firstBayer {
                    do {
                        try SafeObjC.execute {
                            session.beginConfiguration()
                            photoOutput.isDepthDataDeliveryEnabled = true
                            session.commitConfiguration()
                            let settings = AVCapturePhotoSettings(rawPixelFormatType: bayer.code)
                            settings.isDepthDataDeliveryEnabled = true
                            settings.embedsDepthDataInPhoto = true
                        }
                        directAttempt = "Bayer RAW (\(bayer.fourCC)) + Depth settings accepted"
                    } catch {
                        directAttempt = "Bayer RAW (\(bayer.fourCC)) + Depth rejected: \(error.localizedDescription)"
                    }
                } else if let pro = firstProRAW {
                    do {
                        try SafeObjC.execute {
                            session.beginConfiguration()
                            photoOutput.isAppleProRAWEnabled = true
                            photoOutput.isDepthDataDeliveryEnabled = true
                            session.commitConfiguration()
                            let settings = AVCapturePhotoSettings(rawPixelFormatType: pro.code)
                            settings.isDepthDataDeliveryEnabled = true
                            settings.embedsDepthDataInPhoto = true
                        }
                        directAttempt = "No Bayer RAW; ProRAW (\(pro.fourCC)) + Depth settings accepted"
                    } catch {
                        directAttempt = "No Bayer RAW; ProRAW (\(pro.fourCC)) + Depth rejected: \(error.localizedDescription)"
                    }
                } else {
                    directAttempt = "Depth supported, but availableRawPhotoPixelFormatTypes is EMPTY (neither Bayer nor ProRAW)"
                }
            } else {
                directAttempt = "isDepthDataDeliverySupported == false"
            }
        } catch {
            probeError = error.localizedDescription
        }

        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let dimsString = "\(dims.width)x\(dims.height)"

        return CameraHardwareInfo(
            label: label,
            deviceTypeRaw: deviceType.rawValue,
            available: true,
            localizedName: device.localizedName,
            lensAperture: Double(device.lensAperture),
            minISO: Double(device.activeFormat.minISO),
            maxISO: Double(device.activeFormat.maxISO),
            minExposureSeconds: CMTimeGetSeconds(device.activeFormat.minExposureDuration),
            maxExposureSeconds: CMTimeGetSeconds(device.activeFormat.maxExposureDuration),
            activeDimensions: dimsString,
            isAppleProRAWSupported: proRAWSupported,
            isDepthDataDeliverySupported: depthSupported,
            supportedDepthFormatsCount: device.activeFormat.supportedDepthDataFormats.count,
            maxBracketedCapturePhotoCount: maxBracket,
            rawFormatsWithProRAWOff: rawOff,
            rawFormatsWithProRAWOn: rawOn,
            rawPlusDepthDirectAttemptResult: directAttempt,
            errorMessage: probeError
        )
    }

    private func probeWidePlusLiDARMultiCam(isMultiCamSupported: Bool) -> (Bool, String) {
        guard isMultiCamSupported else {
            return (false, "AVCaptureMultiCamSession.isMultiCamSupported == false")
        }
        guard let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let lidar = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back) else {
            return (false, "Wide or LiDAR device unavailable")
        }

        let multiSession = AVCaptureMultiCamSession()
        do {
            let wideInput = try AVCaptureDeviceInput(device: wide)
            let lidarInput = try AVCaptureDeviceInput(device: lidar)
            var canBoth = false
            var reason = ""
            try SafeObjC.execute {
                multiSession.beginConfiguration()
                let addedWide = multiSession.canAddInput(wideInput)
                if addedWide { multiSession.addInput(wideInput) }
                let addedLiDAR = multiSession.canAddInput(lidarInput)
                if addedLiDAR { multiSession.addInput(lidarInput) }
                multiSession.commitConfiguration()
                canBoth = addedWide && addedLiDAR
                reason = "canAdd(wide)=\(addedWide), canAdd(lidar)=\(addedLiDAR), hardwareCost=\(String(format: "%.2f", multiSession.hardwareCost))"
            }
            return (canBoth, reason)
        } catch {
            return (false, "Exception/Error: \(error.localizedDescription)")
        }
    }

    private func describeRawFormats(_ formats: [OSType]) -> [RawFormatDescriptor] {
        formats.map { code in
            RawFormatDescriptor(
                code: code,
                fourCC: FourCCFormatter.string(from: code),
                isBayerRAW: AVCapturePhotoOutput.isBayerRAWPixelFormat(code),
                isAppleProRAW: AVCapturePhotoOutput.isAppleProRAWPixelFormat(code)
            )
        }
    }

    private func saveReport(_ report: HardwareProbeReport) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report) {
            let url = logger.logsDirectoryURL.appendingPathComponent("device_capabilities.json")
            try? data.write(to: url, options: .atomic)
            logger.info("Probe", "Saved device_capabilities.json to \(url.lastPathComponent)")
        }
    }

    private func logSummary(_ report: HardwareProbeReport) {
        logger.info("Probe", "MultiCam supported=\(report.isMultiCamSupported) | Wide+LiDAR MultiCam=\(report.wideAndLiDARMultiCamCompatible) (\(report.wideAndLiDARMultiCamNote))")
        for cam in report.cameras {
            let bayerList = cam.rawFormatsWithProRAWOff.filter(\.isBayerRAW).map(\.fourCC).joined(separator: ",")
            let proList = cam.rawFormatsWithProRAWOn.filter(\.isAppleProRAW).map(\.fourCC).joined(separator: ",")
            logger.info(
                "Probe",
                "\(cam.label) | avail=\(cam.available) dims=\(cam.activeDimensions ?? "--") f/\(cam.lensAperture.map { String(format: "%.1f", $0) } ?? "--") | Bayer=[\(bayerList)] ProRAW=[\(proList)] | Depth=\(cam.isDepthDataDeliverySupported) (fmt:\(cam.supportedDepthFormatsCount)) | MaxBracket=\(cam.maxBracketedCapturePhotoCount) | DirectRaw+Depth: \(cam.rawPlusDepthDirectAttemptResult)"
            )
        }
    }
}
