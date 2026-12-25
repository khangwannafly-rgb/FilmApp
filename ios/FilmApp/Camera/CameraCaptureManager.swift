import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UIKit

final class CameraCaptureManager: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var selectedCamera: CameraChoice = .wide
    @Published var selectedMode: CaptureMode = .bayerSingle
    @Published var evBias: Double = -0.5
    @Published var tryEmbeddedDepthWithRAW: Bool = false

    @Published private(set) var authorizationGranted: Bool = false
    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isCapturing: Bool = false
    @Published private(set) var isProbing: Bool = false

    @Published private(set) var statusBanner: String = "Sẵn sàng / Ready"
    @Published private(set) var lastError: String? = nil

    @Published private(set) var activeBayerFormats: [OSType] = []
    @Published private(set) var activeProRAWFormats: [OSType] = []
    @Published private(set) var isProRAWSupportedOnActive: Bool = false
    @Published private(set) var maxBracketCountOnActive: Int = 0
    @Published private(set) var isPhotoDepthSupportedOnActive: Bool = false
    @Published private(set) var isDepthStreamAttached: Bool = false

    @Published private(set) var liveISO: Double = 0
    @Published private(set) var liveShutterSeconds: Double = 0
    @Published private(set) var liveAperture: Double = 0
    @Published private(set) var liveEV100: Double? = nil
    @Published private(set) var liveLensPosition: Double = 0
    @Published private(set) var liveLiDARCenterMeters: Double? = nil
    @Published private(set) var liveLiDARAgeMs: Double? = nil
    @Published private(set) var liveLiDARResolution: String? = nil

    @Published private(set) var savedCaptures: [SavedCaptureItem] = []
    @Published private(set) var lastProbeReports: [CameraCapabilityReport] = []

    private let sessionQueue = DispatchQueue(label: "com.filmapp.capture.session")
    private let depthQueue = DispatchQueue(label: "com.filmapp.capture.depth", qos: .userInteractive)
    private let logger = AppLogger.shared

    private var activeDevice: AVCaptureDevice?
    private var activeInput: AVCaptureDeviceInput?
    private var photoOutput = AVCapturePhotoOutput()
    private var depthOutput: AVCaptureDepthDataOutput?

    private var telemetryTimer: Timer?

    private let depthLock = NSLock()
    private var latestDepthSummary: DepthSampleSummary?
    private var latestDepthFloat32Data: Data?
    private var latestDepthWallTime: CFAbsoluteTime = 0

    private struct ActiveCaptureContext {
        let folderURL: URL
        let requestedRawPixelFormat: OSType
        let isBayerRequest: Bool
        let isProRAWRequest: Bool
        let bracketSteps: [BracketStepSpec]
        var metadata: CaptureSessionMetadata
        var receivedFrameIndex: Int
    }

    private let captureLock = NSLock()
    private var activeCaptures: [Int64: ActiveCaptureContext] = [:]

    override init() {
        super.init()
        logger.log(.info, "Init", "Device: \(Self.hardwareIdentifier()) | OS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        ensureDirectories()
        refreshSavedCaptures()
    }

    var capturesRootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Captures", isDirectory: true)
    }

    private func ensureDirectories() {
        try? FileManager.default.createDirectory(at: capturesRootURL, withIntermediateDirectories: true)
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            DispatchQueue.main.async { self.authorizationGranted = true }
            if !isSessionRunning {
                configureSession(camera: selectedCamera, mode: selectedMode)
            }
            startTelemetryTimer()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self = self else { return }
                DispatchQueue.main.async {
                    self.authorizationGranted = granted
                    if !granted {
                        self.lastError = "Chưa cấp quyền Camera / Camera permission denied"
                        self.logger.log(.error, "Auth", "Camera permission denied by user")
                    }
                }
                if granted {
                    self.configureSession(camera: self.selectedCamera, mode: self.selectedMode)
                    self.startTelemetryTimer()
                }
            }
        default:
            DispatchQueue.main.async {
                self.authorizationGranted = false
                self.lastError = "Quyền Camera bị từ chối. Mở Cài đặt > FilmApp để bật. / Camera denied. Enable in Settings."
            }
            logger.log(.error, "Auth", "Camera authorization status: \(status.rawValue)")
        }
    }

    func stop() {
        stopTelemetryTimer()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
        }
    }

    func selectCamera(_ camera: CameraChoice) {
        DispatchQueue.main.async {
            self.selectedCamera = camera
            self.lastError = nil
        }
        configureSession(camera: camera, mode: selectedMode)
    }

    func selectMode(_ mode: CaptureMode) {
        DispatchQueue.main.async {
            self.selectedMode = mode
            self.lastError = nil
        }
        configureSession(camera: selectedCamera, mode: mode)
    }

    func updateEVBias(_ newBias: Double) {
        DispatchQueue.main.async {
            self.evBias = newBias
        }
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.activeDevice else { return }
            self.applyEVBias(newBias, to: device)
        }
    }

    func focusAndExpose(atNormalizedPoint point: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.activeDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = point
                    device.focusMode = .continuousAutoFocus
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
                self.logger.log(.info, "Focus", String(format: "Tap focus/AE at (%.2f, %.2f)", point.x, point.y))
            } catch {
                self.logger.log(.warn, "Focus", "Failed to lock for tap focus: \(error.localizedDescription)")
            }
        }
    }

    private func applyEVBias(_ bias: Double, to device: AVCaptureDevice) {
        let clamped = min(max(Float(bias), device.minExposureTargetBias), device.maxExposureTargetBias)
        do {
            try device.lockForConfiguration()
            device.setExposureTargetBias(clamped, completionHandler: nil)
            device.unlockForConfiguration()
        } catch {
            logger.log(.warn, "AE", "Cannot set EV bias \(clamped): \(error.localizedDescription)")
        }
    }

    private func deviceType(for choice: CameraChoice) -> AVCaptureDevice.DeviceType {
        switch choice {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        case .telephoto: return .builtInTelephotoCamera
        case .lidarWide: return .builtInLiDARDepthCamera
        }
    }

    private func clearLatestDepth() {
        depthLock.lock()
        latestDepthSummary = nil
        latestDepthFloat32Data = nil
        latestDepthWallTime = 0
        depthLock.unlock()
    }

    private func configureSession(camera: CameraChoice, mode: CaptureMode) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.logger.log(.info, "Session", "Configuring \(camera.displayName) | mode=\(mode.displayName)")
            self.clearLatestDepth()

            let targetType = self.deviceType(for: camera)
            guard let device = AVCaptureDevice.default(targetType, for: .video, position: .back) else {
                let msg = "Không tìm thấy camera \(camera.displayName) trên máy này / Camera unavailable"
                self.logger.log(.error, "Session", msg)
                DispatchQueue.main.async {
                    self.lastError = msg
                    self.statusBanner = msg
                }
                return
            }

            let newInput: AVCaptureDeviceInput
            do {
                newInput = try AVCaptureDeviceInput(device: device)
            } catch {
                let msg = "Lỗi tạo input camera: \(error.localizedDescription)"
                self.logger.log(.error, "Session", msg)
                DispatchQueue.main.async {
                    self.lastError = msg
                    self.statusBanner = msg
                }
                return
            }

            let newPhotoOutput = AVCapturePhotoOutput()
            var attachedDepthOutput: AVCaptureDepthDataOutput? = nil

            self.session.beginConfiguration()
            for input in self.session.inputs {
                self.session.removeInput(input)
            }
            for output in self.session.outputs {
                self.session.removeOutput(output)
            }

            if self.session.canSetSessionPreset(.photo) {
                self.session.sessionPreset = .photo
            }

            guard self.session.canAddInput(newInput) else {
                self.session.commitConfiguration()
                let msg = "Không thể add input cho \(camera.displayName)"
                self.logger.log(.error, "Session", msg)
                DispatchQueue.main.async { self.lastError = msg }
                return
            }
            self.session.addInput(newInput)

            guard self.session.canAddOutput(newPhotoOutput) else {
                self.session.commitConfiguration()
                let msg = "Không thể add AVCapturePhotoOutput cho \(camera.displayName)"
                self.logger.log(.error, "Session", msg)
                DispatchQueue.main.async { self.lastError = msg }
                return
            }
            self.session.addOutput(newPhotoOutput)

            if let bestMaxDim = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
                Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
            }) {
                newPhotoOutput.maxPhotoDimensions = bestMaxDim
            }

            newPhotoOutput.maxPhotoQualityPrioritization = .quality

            let proRAWSupported = newPhotoOutput.isAppleProRAWSupported
            if mode == .proRAW {
                if proRAWSupported {
                    newPhotoOutput.isAppleProRAWEnabled = true
                } else {
                    self.logger.log(.warn, "RAW", "ProRAW not supported on \(camera.displayName)")
                }
            } else {
                newPhotoOutput.isAppleProRAWEnabled = false
            }

            let supportedDepthFormats = device.activeFormat.supportedDepthDataFormats
            if !supportedDepthFormats.isEmpty {
                let preferredDepthFormat = supportedDepthFormats.first(where: {
                    CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
                }) ?? supportedDepthFormats.first(where: {
                    CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
                }) ?? supportedDepthFormats.first

                if let depthFmt = preferredDepthFormat {
                    do {
                        try device.lockForConfiguration()
                        device.activeDepthDataFormat = depthFmt
                        device.unlockForConfiguration()
                        let fcc = CaptureMath.fourCCString(CMFormatDescriptionGetMediaSubType(depthFmt.formatDescription))
                        let dims = CMVideoFormatDescriptionGetDimensions(depthFmt.formatDescription)
                        self.logger.log(.lidar, "DepthFmt", "Selected activeDepthDataFormat \(fcc) \(dims.width)x\(dims.height)")
                    } catch {
                        self.logger.log(.warn, "DepthFmt", "Failed setting activeDepthDataFormat: \(error.localizedDescription)")
                    }
                }
            }

            let photoDepthSupported = newPhotoOutput.isDepthDataDeliverySupported
            if photoDepthSupported {
                do {
                    try ObjCExceptionCatcher.execute {
                        newPhotoOutput.isDepthDataDeliveryEnabled = true
                    }
                    self.logger.log(.lidar, "PhotoDepth", "photoOutput.isDepthDataDeliveryEnabled = true")
                } catch {
                    self.logger.log(.warn, "PhotoDepth", "Cannot enable photoOutput.isDepthDataDeliveryEnabled: \(error.localizedDescription)")
                }
            }

            if !supportedDepthFormats.isEmpty {
                let candidateDepthOutput = AVCaptureDepthDataOutput()
                candidateDepthOutput.isFilteringEnabled = true
                candidateDepthOutput.alwaysDiscardsLateDepthData = true
                if self.session.canAddOutput(candidateDepthOutput) {
                    self.session.addOutput(candidateDepthOutput)
                    candidateDepthOutput.setDelegate(self, callbackQueue: self.depthQueue)
                    if let conn = candidateDepthOutput.connection(with: .depthData) {
                        conn.isEnabled = true
                    }
                    attachedDepthOutput = candidateDepthOutput
                    self.logger.log(.lidar, "DepthOut", "Attached AVCaptureDepthDataOutput alongside AVCapturePhotoOutput")
                } else {
                    self.logger.log(.warn, "DepthOut", "session.canAddOutput(AVCaptureDepthDataOutput) == false alongside PhotoOutput")
                }
            }

            do {
                try ObjCExceptionCatcher.execute {
                    self.session.commitConfiguration()
                }
            } catch {
                self.logger.log(.error, "Session", "commitConfiguration exception: \(error.localizedDescription)")
                DispatchQueue.main.async { self.lastError = error.localizedDescription }
                return
            }

            let needsPostCommitProRAW = (mode == .proRAW && newPhotoOutput.isAppleProRAWSupported && !newPhotoOutput.isAppleProRAWEnabled)
            let needsPostCommitDepth = (newPhotoOutput.isDepthDataDeliverySupported && !newPhotoOutput.isDepthDataDeliveryEnabled)
            if needsPostCommitProRAW || needsPostCommitDepth {
                self.session.beginConfiguration()
                if needsPostCommitProRAW {
                    newPhotoOutput.isAppleProRAWEnabled = true
                }
                if needsPostCommitDepth {
                    _ = try? ObjCExceptionCatcher.execute {
                        newPhotoOutput.isDepthDataDeliveryEnabled = true
                    }
                }
                _ = try? ObjCExceptionCatcher.execute {
                    self.session.commitConfiguration()
                }
            }

            let finalProRAWSupported = newPhotoOutput.isAppleProRAWSupported
            let finalPhotoDepthSupported = newPhotoOutput.isDepthDataDeliverySupported

            self.activeDevice = device
            self.activeInput = newInput
            self.photoOutput = newPhotoOutput
            self.depthOutput = attachedDepthOutput

            if !self.session.isRunning {
                self.session.startRunning()
            }

            self.applyEVBias(self.evBias, to: device)

            let allRawTypes = newPhotoOutput.availableRawPhotoPixelFormatTypes
            let bayerTypes = allRawTypes.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            let proRAWTypes = allRawTypes.filter { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
            let maxBracket = newPhotoOutput.maxBracketedCapturePhotoCount
            let maxDim = newPhotoOutput.maxPhotoDimensions

            self.logger.log(
                .raw,
                "Config",
                "\(camera.displayName) | maxDim=\(maxDim.width)x\(maxDim.height) | Bayer=\(bayerTypes.map(CaptureMath.fourCCString)) | ProRAW=\(proRAWTypes.map(CaptureMath.fourCCString)) (supported=\(finalProRAWSupported)) | maxBracket=\(maxBracket) | photoDepthSupported=\(finalPhotoDepthSupported) | depthStream=\(attachedDepthOutput != nil)"
            )

            DispatchQueue.main.async {
                self.isSessionRunning = self.session.isRunning
                self.activeBayerFormats = bayerTypes
                self.activeProRAWFormats = proRAWTypes
                self.isProRAWSupportedOnActive = finalProRAWSupported
                self.maxBracketCountOnActive = maxBracket
                self.isPhotoDepthSupportedOnActive = finalPhotoDepthSupported
                self.isDepthStreamAttached = (attachedDepthOutput != nil)
                self.statusBanner = "\(camera.shortLabel) | \(mode.displayName) | Bayer:\(bayerTypes.count) ProRAW:\(proRAWTypes.count) LiDAR:\(attachedDepthOutput != nil ? "ON" : "OFF")"
            }
        }
    }

    func captureNow() {
        let mode = selectedMode
        let camera = selectedCamera
        let requestedBias = evBias
        let requestedEmbeddedDepth = tryEmbeddedDepthWithRAW

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.session.isRunning, let device = self.activeDevice else {
                let msg = "Camera chưa chạy / Capture session not running"
                self.logger.log(.error, "Capture", msg)
                DispatchQueue.main.async { self.lastError = msg }
                return
            }

            DispatchQueue.main.async {
                self.isCapturing = true
                self.lastError = nil
                self.statusBanner = "Đang chụp / Capturing..."
            }

            let meterISO = Double(device.iso)
            let meterDuration = device.exposureDuration.seconds
            let aperture = Double(device.lensAperture)
            let meterEV100 = CaptureMath.ev100(aperture: aperture, exposureDurationSeconds: meterDuration, iso: meterISO)
            let lensPos = Double(device.lensPosition)
            let wb = device.deviceWhiteBalanceGains
            let wbArray = [Double(wb.redGain), Double(wb.greenGain), Double(wb.blueGain)]

            let nowWall = CFAbsoluteTimeGetCurrent()
            self.depthLock.lock()
            let snapDepthSummary = self.latestDepthSummary
            let snapDepthData = self.latestDepthFloat32Data
            let snapDepthWall = self.latestDepthWallTime
            self.depthLock.unlock()

            let depthAgeMs: Double? = snapDepthSummary != nil ? (nowWall - snapDepthWall) * 1000.0 : nil

            let folderName = CaptureMath.makeCaptureFolderName(date: Date(), camera: camera, mode: mode)
            let folderURL = self.capturesRootURL.appendingPathComponent(folderName, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            } catch {
                self.finishCaptureWithError("Không thể tạo thư mục lưu: \(error.localizedDescription)")
                return
            }

            var lidarRawFilename: String? = nil
            if let depthSummary = snapDepthSummary, let depthBytes = snapDepthData, let age = depthAgeMs, age < 3000.0 {
                let rawName = "lidar_depth_\(depthSummary.width)x\(depthSummary.height)_float32.bin"
                let rawURL = folderURL.appendingPathComponent(rawName)
                do {
                    try depthBytes.write(to: rawURL, options: .atomic)
                    lidarRawFilename = rawName
                    self.logger.log(.lidar, "Capture", String(format: "Saved live LiDAR snapshot (%dx%d, center=%.3fm, delta=%.0fms)", depthSummary.width, depthSummary.height, depthSummary.centerMeters ?? -1, age))
                } catch {
                    self.logger.log(.warn, "Capture", "Failed writing LiDAR snapshot: \(error.localizedDescription)")
                }
            }

            let allRawTypes = self.photoOutput.availableRawPhotoPixelFormatTypes
            let bayerFormat = allRawTypes.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) })
            let proRAWFormat = allRawTypes.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) })

            var warnings: [String] = []
            let photoSettings: AVCapturePhotoSettings
            let chosenRawFormat: OSType
            var isBayerReq = false
            var isProRAWReq = false
            var bracketSpecs: [BracketStepSpec] = []

            switch mode {
            case .bayerSingle:
                guard let fmt = bayerFormat else {
                    self.finishCaptureWithError("Camera \(camera.displayName) không có Bayer RAW (available: \(allRawTypes.map(CaptureMath.fourCCString))).")
                    return
                }
                chosenRawFormat = fmt
                isBayerReq = true
                let s = AVCapturePhotoSettings(rawPixelFormatType: fmt)
                s.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
                s.photoQualityPrioritization = .speed
                s.flashMode = .off
                photoSettings = s

            case .bayerBracket:
                guard let fmt = bayerFormat else {
                    self.finishCaptureWithError("Camera \(camera.displayName) không có Bayer RAW để bracket.")
                    return
                }
                let maxCount = self.photoOutput.maxBracketedCapturePhotoCount
                guard maxCount >= 2 else {
                    self.finishCaptureWithError("Camera \(camera.displayName) không hỗ trợ bracket (maxBracket=\(maxCount)).")
                    return
                }
                chosenRawFormat = fmt
                isBayerReq = true
                let targetOffsets: [Double] = maxCount >= 3 ? [-2.0, 0.0, 1.0] : [-1.5, 0.0]
                bracketSpecs = CaptureMath.computeManualBracket(
                    baseDurationSeconds: meterDuration,
                    baseISO: meterISO,
                    evOffsets: targetOffsets,
                    minDurationSeconds: device.activeFormat.minExposureDuration.seconds,
                    maxDurationSeconds: device.activeFormat.maxExposureDuration.seconds,
                    minISO: Double(device.activeFormat.minISO),
                    maxISO: Double(device.activeFormat.maxISO)
                )
                let manualSettings: [AVCaptureBracketedStillImageSettings] = bracketSpecs.map { spec in
                    AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                        exposureDuration: CMTimeMakeWithSeconds(spec.exposureDurationSeconds, preferredTimescale: 1_000_000_000),
                        iso: Float(spec.iso)
                    )
                }
                let bs = AVCapturePhotoBracketSettings(
                    rawPixelFormatType: fmt,
                    processedFormat: nil,
                    bracketedSettings: manualSettings
                )
                bs.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
                if self.photoOutput.isLensStabilizationDuringBracketedCaptureSupported {
                    bs.isLensStabilizationEnabled = true
                }
                photoSettings = bs
                self.logger.log(.raw, "Bracket", "Planned \(bracketSpecs.count) Bayer steps: \(bracketSpecs.map { String(format: "%+.1fEV(%@,ISO%.0f)", $0.evOffset, CaptureMath.formatShutter($0.exposureDurationSeconds), $0.iso) }.joined(separator: ", "))")

            case .proRAW:
                guard let fmt = proRAWFormat else {
                    self.finishCaptureWithError("Camera \(camera.displayName) không có ProRAW ở cấu hình hiện tại (supported=\(self.photoOutput.isAppleProRAWSupported)).")
                    return
                }
                chosenRawFormat = fmt
                isProRAWReq = true
                let s = AVCapturePhotoSettings(rawPixelFormatType: fmt)
                s.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
                s.photoQualityPrioritization = self.photoOutput.maxPhotoQualityPrioritization
                s.flashMode = .off
                photoSettings = s
            }

            var embeddedAttemptResult = "not_requested"
            if requestedEmbeddedDepth {
                if self.photoOutput.isDepthDataDeliverySupported && self.photoOutput.isDepthDataDeliveryEnabled {
                    do {
                        try ObjCExceptionCatcher.execute {
                            photoSettings.isDepthDataDeliveryEnabled = true
                        }
                        embeddedAttemptResult = "enabled_on_settings"
                        self.logger.log(.lidar, "EmbeddedDepth", "Set settings.isDepthDataDeliveryEnabled = true for \(mode.displayName)")
                    } catch {
                        embeddedAttemptResult = "rejected_on_settings: \(error.localizedDescription)"
                        warnings.append(embeddedAttemptResult)
                        self.logger.log(.warn, "EmbeddedDepth", embeddedAttemptResult)
                    }
                } else {
                    embeddedAttemptResult = "not_supported_by_photoOutput (supported=\(self.photoOutput.isDepthDataDeliverySupported), enabled=\(self.photoOutput.isDepthDataDeliveryEnabled))"
                    warnings.append(embeddedAttemptResult)
                    self.logger.log(.lidar, "EmbeddedDepth", embeddedAttemptResult)
                }
            }

            let sessionMeta = CaptureSessionMetadata(
                capturedAtISO8601: ISO8601DateFormatter().string(from: Date()),
                deviceModel: Self.hardwareIdentifier(),
                systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                cameraChoice: camera.rawValue,
                deviceLocalizedName: device.localizedName,
                captureMode: mode.rawValue,
                requestedEVBias: requestedBias,
                requestedEmbeddedDepth: requestedEmbeddedDepth,
                embeddedDepthAttemptResult: embeddedAttemptResult,
                meterISO: meterISO,
                meterExposureDurationSeconds: meterDuration,
                aperture: aperture,
                meterEV100: meterEV100,
                lensPosition: lensPos,
                whiteBalanceGains: wbArray,
                lidarStreamSummaryAtShutter: snapDepthSummary,
                lidarTimeDeltaMs: depthAgeMs,
                lidarRawFile: lidarRawFilename,
                frames: [],
                warnings: warnings
            )

            let context = ActiveCaptureContext(
                folderURL: folderURL,
                requestedRawPixelFormat: chosenRawFormat,
                isBayerRequest: isBayerReq,
                isProRAWRequest: isProRAWReq,
                bracketSteps: bracketSpecs,
                metadata: sessionMeta,
                receivedFrameIndex: 0
            )

            self.captureLock.lock()
            self.activeCaptures[photoSettings.uniqueID] = context
            self.captureLock.unlock()

            do {
                try ObjCExceptionCatcher.execute {
                    self.photoOutput.capturePhoto(with: photoSettings, delegate: self)
                }
                self.logger.log(.raw, "Capture", "Fired capturePhoto uniqueID=\(photoSettings.uniqueID) fmt=\(CaptureMath.fourCCString(chosenRawFormat))")
            } catch {
                self.logger.log(.error, "Capture", "capturePhoto threw NSException: \(error.localizedDescription)")

                if photoSettings.isDepthDataDeliveryEnabled {
                    self.logger.log(.lidar, "Fallback", "Retrying capturePhoto with isDepthDataDeliveryEnabled = false")
                    self.captureLock.lock()
                    let fallbackCtx = self.activeCaptures.removeValue(forKey: photoSettings.uniqueID)
                    self.captureLock.unlock()

                    let retrySettings = self.rebuildSettingsWithoutDepth(
                        mode: mode,
                        rawFormat: chosenRawFormat,
                        bracketSpecs: bracketSpecs
                    )
                    if var ctx = fallbackCtx {
                        ctx.metadata.warnings.append("capturePhoto rejected embedded depth+RAW: \(error.localizedDescription); retried without embedded depth")
                        let updatedMeta = CaptureSessionMetadata(
                            capturedAtISO8601: ctx.metadata.capturedAtISO8601,
                            deviceModel: ctx.metadata.deviceModel,
                            systemVersion: ctx.metadata.systemVersion,
                            cameraChoice: ctx.metadata.cameraChoice,
                            deviceLocalizedName: ctx.metadata.deviceLocalizedName,
                            captureMode: ctx.metadata.captureMode,
                            requestedEVBias: ctx.metadata.requestedEVBias,
                            requestedEmbeddedDepth: ctx.metadata.requestedEmbeddedDepth,
                            embeddedDepthAttemptResult: "rejected_at_capturePhoto: \(error.localizedDescription)",
                            meterISO: ctx.metadata.meterISO,
                            meterExposureDurationSeconds: ctx.metadata.meterExposureDurationSeconds,
                            aperture: ctx.metadata.aperture,
                            meterEV100: ctx.metadata.meterEV100,
                            lensPosition: ctx.metadata.lensPosition,
                            whiteBalanceGains: ctx.metadata.whiteBalanceGains,
                            lidarStreamSummaryAtShutter: ctx.metadata.lidarStreamSummaryAtShutter,
                            lidarTimeDeltaMs: ctx.metadata.lidarTimeDeltaMs,
                            lidarRawFile: ctx.metadata.lidarRawFile,
                            frames: [],
                            warnings: ctx.metadata.warnings
                        )
                        let retryCtx = ActiveCaptureContext(
                            folderURL: ctx.folderURL,
                            requestedRawPixelFormat: ctx.requestedRawPixelFormat,
                            isBayerRequest: ctx.isBayerRequest,
                            isProRAWRequest: ctx.isProRAWRequest,
                            bracketSteps: ctx.bracketSteps,
                            metadata: updatedMeta,
                            receivedFrameIndex: 0
                        )
                        self.captureLock.lock()
                        self.activeCaptures[retrySettings.uniqueID] = retryCtx
                        self.captureLock.unlock()

                        do {
                            try ObjCExceptionCatcher.execute {
                                self.photoOutput.capturePhoto(with: retrySettings, delegate: self)
                            }
                            return
                        } catch {
                            self.captureLock.lock()
                            self.activeCaptures.removeValue(forKey: retrySettings.uniqueID)
                            self.captureLock.unlock()
                            self.finishCaptureWithError("Retry thất bại / Retry failed: \(error.localizedDescription)")
                            return
                        }
                    }
                } else {
                    self.captureLock.lock()
                    self.activeCaptures.removeValue(forKey: photoSettings.uniqueID)
                    self.captureLock.unlock()
                }
                self.finishCaptureWithError("Lỗi chụp / Capture exception: \(error.localizedDescription)")
            }
        }
    }

    private func rebuildSettingsWithoutDepth(
        mode: CaptureMode,
        rawFormat: OSType,
        bracketSpecs: [BracketStepSpec]
    ) -> AVCapturePhotoSettings {
        switch mode {
        case .bayerSingle:
            let s = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
            s.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            s.photoQualityPrioritization = .speed
            s.flashMode = .off
            return s
        case .bayerBracket:
            let manualSettings: [AVCaptureBracketedStillImageSettings] = bracketSpecs.map { spec in
                AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                    exposureDuration: CMTimeMakeWithSeconds(spec.exposureDurationSeconds, preferredTimescale: 1_000_000_000),
                    iso: Float(spec.iso)
                )
            }
            let bs = AVCapturePhotoBracketSettings(rawPixelFormatType: rawFormat, processedFormat: nil, bracketedSettings: manualSettings)
            bs.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if photoOutput.isLensStabilizationDuringBracketedCaptureSupported {
                bs.isLensStabilizationEnabled = true
            }
            return bs
        case .proRAW:
            let s = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
            s.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            s.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization
            s.flashMode = .off
            return s
        }
    }

    private func finishCaptureWithError(_ message: String) {
        logger.log(.error, "Capture", message)
        DispatchQueue.main.async {
            self.isCapturing = false
            self.lastError = message
            self.statusBanner = "Lỗi / Error"
        }
    }

    func probeAllCameras() {
        let resumeCamera = selectedCamera
        let resumeMode = selectedMode

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.isProbing = true
                self.lastError = nil
                self.statusBanner = "Đang kiểm tra 4 camera / Probing cameras..."
            }
            self.logger.log(.info, "Probe", "=== Starting Probe All Cameras ===")

            if self.session.isRunning {
                self.session.stopRunning()
            }

            var reports: [CameraCapabilityReport] = []
            for choice in CameraChoice.allCases {
                let report = self.probeSingleCamera(choice)
                reports.append(report)
                self.logger.log(
                    .info,
                    "Probe",
                    "\(choice.displayName): avail=\(report.available) Bayer=\(report.bayerRAWFormats) ProRAW=\(report.proRAWFormats) bracket=\(report.maxBracketedCapturePhotoCount) photoDepth=\(report.isDepthDataDeliverySupported) depthOut=\(report.canAttachDepthDataOutputWithPhotoOutput)"
                )
            }

            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyyMMdd_HHmmss"
            let fileURL = self.capturesRootURL.appendingPathComponent("device_capabilities_\(df.string(from: Date())).json")

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(reports) {
                try? data.write(to: fileURL, options: .atomic)
                self.logger.log(.info, "Probe", "Saved report -> \(fileURL.lastPathComponent)")
            }

            DispatchQueue.main.async {
                self.lastProbeReports = reports
                self.isProbing = false
                self.statusBanner = "Đã probe xong / Probe complete (saved JSON)"
            }
            self.refreshSavedCaptures()
            self.configureSession(camera: resumeCamera, mode: resumeMode)
        }
    }

    private func probeSingleCamera(_ choice: CameraChoice) -> CameraCapabilityReport {
        let targetType = deviceType(for: choice)
        guard let device = AVCaptureDevice.default(targetType, for: .video, position: .back) else {
            return CameraCapabilityReport(
                cameraChoice: choice.rawValue,
                available: false,
                localizedName: nil,
                activeFormatDimensions: nil,
                supportedMaxPhotoDimensions: [],
                minISO: nil,
                maxISO: nil,
                minExposureSeconds: nil,
                maxExposureSeconds: nil,
                lensAperture: nil,
                bayerRAWFormats: [],
                isAppleProRAWSupported: false,
                proRAWFormats: [],
                maxBracketedCapturePhotoCount: 0,
                isDepthDataDeliverySupported: false,
                supportedDepthFormats: [],
                canAttachDepthDataOutputWithPhotoOutput: false,
                notes: ["Device not found on this iPhone"]
            )
        }

        var notes: [String] = []
        let probeSession = AVCaptureSession()
        let probePhoto = AVCapturePhotoOutput()

        probeSession.beginConfiguration()
        if probeSession.canSetSessionPreset(.photo) {
            probeSession.sessionPreset = .photo
        }
        guard let input = try? AVCaptureDeviceInput(device: device),
              probeSession.canAddInput(input),
              probeSession.canAddOutput(probePhoto) else {
            probeSession.commitConfiguration()
            return CameraCapabilityReport(
                cameraChoice: choice.rawValue,
                available: true,
                localizedName: device.localizedName,
                activeFormatDimensions: nil,
                supportedMaxPhotoDimensions: [],
                minISO: Double(device.activeFormat.minISO),
                maxISO: Double(device.activeFormat.maxISO),
                minExposureSeconds: device.activeFormat.minExposureDuration.seconds,
                maxExposureSeconds: device.activeFormat.maxExposureDuration.seconds,
                lensAperture: Double(device.lensAperture),
                bayerRAWFormats: [],
                isAppleProRAWSupported: false,
                proRAWFormats: [],
                maxBracketedCapturePhotoCount: 0,
                isDepthDataDeliverySupported: false,
                supportedDepthFormats: [],
                canAttachDepthDataOutputWithPhotoOutput: false,
                notes: ["Failed to attach input or photoOutput"]
            )
        }

        probeSession.addInput(input)
        probeSession.addOutput(probePhoto)
        if let maxDim = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }) {
            probePhoto.maxPhotoDimensions = maxDim
        }
        probePhoto.isAppleProRAWEnabled = false
        probeSession.commitConfiguration()

        let bayerRaw = probePhoto.availableRawPhotoPixelFormatTypes
            .filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            .map { CaptureMath.fourCCString($0) }

        let proRAWSupported = probePhoto.isAppleProRAWSupported
        var proRAWList: [String] = []
        if proRAWSupported {
            probeSession.beginConfiguration()
            probePhoto.isAppleProRAWEnabled = true
            probeSession.commitConfiguration()
            proRAWList = probePhoto.availableRawPhotoPixelFormatTypes
                .filter { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
                .map { CaptureMath.fourCCString($0) }
        }

        let photoDepthSupported = probePhoto.isDepthDataDeliverySupported
        let depthFormats = device.activeFormat.supportedDepthDataFormats.map { fmt -> String in
            let sub = CaptureMath.fourCCString(CMFormatDescriptionGetMediaSubType(fmt.formatDescription))
            let dims = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
            return "\(sub) \(dims.width)x\(dims.height)"
        }

        var canAttachDepthOut = false
        let probeDepthOut = AVCaptureDepthDataOutput()
        probeSession.beginConfiguration()
        if probeSession.canAddOutput(probeDepthOut) {
            canAttachDepthOut = true
            probeSession.addOutput(probeDepthOut)
            notes.append("AVCaptureDepthDataOutput attached alongside AVCapturePhotoOutput")
        }
        probeSession.commitConfiguration()

        if !bayerRaw.isEmpty && canAttachDepthOut {
            notes.append("Supports Bayer RAW formats AND simultaneous AVCaptureDepthDataOutput attachment")
        } else if bayerRaw.isEmpty && choice == .lidarWide {
            notes.append("builtInLiDARDepthCamera exposes no Bayer RAW formats in .photo preset")
        }

        let activeDims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let maxDimsStrings = device.activeFormat.supportedMaxPhotoDimensions.map { "\($0.width)x\($0.height)" }

        return CameraCapabilityReport(
            cameraChoice: choice.rawValue,
            available: true,
            localizedName: device.localizedName,
            activeFormatDimensions: "\(activeDims.width)x\(activeDims.height)",
            supportedMaxPhotoDimensions: maxDimsStrings,
            minISO: Double(device.activeFormat.minISO),
            maxISO: Double(device.activeFormat.maxISO),
            minExposureSeconds: device.activeFormat.minExposureDuration.seconds,
            maxExposureSeconds: device.activeFormat.maxExposureDuration.seconds,
            lensAperture: Double(device.lensAperture),
            bayerRAWFormats: bayerRaw,
            isAppleProRAWSupported: proRAWSupported,
            proRAWFormats: proRAWList,
            maxBracketedCapturePhotoCount: probePhoto.maxBracketedCapturePhotoCount,
            isDepthDataDeliverySupported: photoDepthSupported,
            supportedDepthFormats: depthFormats,
            canAttachDepthDataOutputWithPhotoOutput: canAttachDepthOut,
            notes: notes
        )
    }

    func refreshSavedCaptures() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let fm = FileManager.default
            guard let urls = try? fm.contentsOfDirectory(
                at: self.capturesRootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                DispatchQueue.main.async { self.savedCaptures = [] }
                return
            }

            var items: [SavedCaptureItem] = []
            for url in urls {
                let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .creationDateKey, .fileSizeKey])
                let isDir = vals?.isDirectory ?? false
                let created = vals?.creationDate ?? Date.distantPast
                var dngCount = 0
                var totalBytes: Int64 = 0
                var summary = ""

                if isDir {
                    if let subFiles = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
                        for f in subFiles {
                            if f.pathExtension.lowercased() == "dng" {
                                dngCount += 1
                            }
                            let sz = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                            totalBytes += Int64(sz)
                        }
                    }
                    let metaURL = url.appendingPathComponent("metadata.json")
                    if let data = try? Data(contentsOf: metaURL),
                       let meta = try? JSONDecoder().decode(CaptureSessionMetadata.self, from: data) {
                        let depthTag = meta.lidarStreamSummaryAtShutter?.centerMeters.map { String(format: "LiDAR %.2fm", $0) } ?? "No LiDAR"
                        summary = "\(meta.cameraChoice) • \(meta.captureMode) • \(dngCount) DNG • \(depthTag)"
                    } else {
                        summary = "\(dngCount) DNG"
                    }
                } else {
                    totalBytes = Int64(vals?.fileSize ?? 0)
                    summary = "JSON report"
                }

                items.append(
                    SavedCaptureItem(
                        id: url.lastPathComponent,
                        url: url,
                        name: url.lastPathComponent,
                        isDirectory: isDir,
                        dngCount: dngCount,
                        totalBytes: totalBytes,
                        createdAt: created,
                        summaryText: summary
                    )
                )
            }

            items.sort { $0.createdAt > $1.createdAt }
            DispatchQueue.main.async {
                self.savedCaptures = items
            }
        }
    }

    func deleteSavedItem(_ item: SavedCaptureItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
            logger.log(.info, "Files", "Deleted \(item.name)")
            refreshSavedCaptures()
        } catch {
            logger.log(.error, "Files", "Delete failed for \(item.name): \(error.localizedDescription)")
        }
    }

    func exportURLs(for item: SavedCaptureItem) -> [URL] {
        if !item.isDirectory {
            return [item.url]
        }
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: item.url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return files.isEmpty ? [item.url] : files.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func startTelemetryTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.telemetryTimer?.invalidate()
            self?.telemetryTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.pollTelemetry()
            }
        }
    }

    private func stopTelemetryTimer() {
        DispatchQueue.main.async { [weak self] in
            self?.telemetryTimer?.invalidate()
            self?.telemetryTimer = nil
        }
    }

    private func pollTelemetry() {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.activeDevice, self.session.isRunning else { return }
            let iso = Double(device.iso)
            let dur = device.exposureDuration.seconds
            let ap = Double(device.lensAperture)
            let ev100 = CaptureMath.ev100(aperture: ap, exposureDurationSeconds: dur, iso: iso)
            let lensPos = Double(device.lensPosition)

            let now = CFAbsoluteTimeGetCurrent()
            self.depthLock.lock()
            let dSummary = self.latestDepthSummary
            let dTime = self.latestDepthWallTime
            self.depthLock.unlock()

            let ageMs = dSummary != nil ? (now - dTime) * 1000.0 : nil

            DispatchQueue.main.async {
                self.liveISO = iso
                self.liveShutterSeconds = dur
                self.liveAperture = ap
                self.liveEV100 = ev100
                self.liveLensPosition = lensPos
                if let d = dSummary, let age = ageMs, age < 2000.0 {
                    self.liveLiDARCenterMeters = d.centerMeters
                    self.liveLiDARAgeMs = age
                    self.liveLiDARResolution = "\(d.width)x\(d.height)"
                } else {
                    self.liveLiDARCenterMeters = nil
                    self.liveLiDARAgeMs = nil
                    self.liveLiDARResolution = nil
                }
            }
        }
    }

    private static func extractDepthStats(from depthData: AVDepthData, timestampSeconds: Double) -> (DepthSampleSummary, Data?) {
        let converted = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let pixelBuffer = converted.depthDataMap
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        var centerVal: Double? = nil
        var minVal: Double = Double.greatestFiniteMagnitude
        var maxVal: Double = 0
        var validCount = 0
        var packedData: Data? = nil

        if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer), width > 0, height > 0 {
            var packedFloats = [Float](repeating: Float.nan, count: width * height)
            let cy = height / 2
            let cx = width / 2

            for y in 0..<height {
                let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
                let dstOffset = y * width
                for x in 0..<width {
                    let v = rowPtr[x]
                    packedFloats[dstOffset + x] = v
                    if v.isFinite && v > 0.01 && v < 50.0 {
                        let dv = Double(v)
                        validCount += 1
                        if dv < minVal { minVal = dv }
                        if dv > maxVal { maxVal = dv }
                        if y == cy && x == cx {
                            centerVal = dv
                        }
                    }
                }
            }
            packedData = packedFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        }

        let total = max(1, width * height)
        let accuracyStr: String
        switch converted.depthDataAccuracy {
        case .absolute: accuracyStr = "absolute"
        case .relative: accuracyStr = "relative"
        @unknown default: accuracyStr = "unknown"
        }

        let qualityStr: String
        switch converted.depthDataQuality {
        case .high: qualityStr = "high"
        case .low: qualityStr = "low"
        @unknown default: qualityStr = "unknown"
        }

        let summary = DepthSampleSummary(
            timestampSeconds: timestampSeconds,
            width: width,
            height: height,
            centerMeters: centerVal,
            minMeters: validCount > 0 ? minVal : nil,
            maxMeters: validCount > 0 ? maxVal : nil,
            validPixelFraction: Double(validCount) / Double(total),
            accuracy: accuracyStr,
            quality: qualityStr,
            isFiltered: converted.isDepthDataFiltered
        )
        return (summary, packedData)
    }

    private static func hardwareIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        let id = mirror.children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(value))))
        }
        return id.isEmpty ? "iPhone" : id
    }
}

extension CameraCaptureManager: AVCaptureDepthDataOutputDelegate {
    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput,
        didOutput depthData: AVDepthData,
        timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        let (summary, rawBytes) = Self.extractDepthStats(from: depthData, timestampSeconds: timestamp.seconds)
        let now = CFAbsoluteTimeGetCurrent()
        depthLock.lock()
        latestDepthSummary = summary
        latestDepthFloat32Data = rawBytes
        latestDepthWallTime = now
        depthLock.unlock()
    }
}

extension CameraCaptureManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let uid = photo.resolvedSettings.uniqueID

        if let error = error {
            logger.log(.error, "Photo", "didFinishProcessingPhoto error (uid=\(uid)): \(error.localizedDescription)")
            captureLock.lock()
            activeCaptures[uid]?.metadata.warnings.append("Photo error: \(error.localizedDescription)")
            captureLock.unlock()
            return
        }

        guard let dngData = photo.fileDataRepresentation() else {
            logger.log(.error, "Photo", "fileDataRepresentation() returned nil (uid=\(uid))")
            captureLock.lock()
            activeCaptures[uid]?.metadata.warnings.append("fileDataRepresentation() was nil")
            captureLock.unlock()
            return
        }

        captureLock.lock()
        guard var ctx = activeCaptures[uid] else {
            captureLock.unlock()
            logger.log(.warn, "Photo", "Missing ActiveCaptureContext for uid=\(uid)")
            return
        }
        let frameIndex = ctx.receivedFrameIndex
        ctx.receivedFrameIndex += 1
        activeCaptures[uid] = ctx
        captureLock.unlock()

        let ext = photo.isRawPhoto ? "dng" : "jpg"
        let frameName: String
        var requestedBracketEV: Double? = nil
        if !ctx.bracketSteps.isEmpty {
            if frameIndex < ctx.bracketSteps.count {
                requestedBracketEV = ctx.bracketSteps[frameIndex].evOffset
            }
            let evTag = requestedBracketEV.map { String(format: "%+.1fEV", $0).replacingOccurrences(of: "+", with: "p").replacingOccurrences(of: "-", with: "m") } ?? "b\(frameIndex)"
            frameName = String(format: "frame_%02d_%@.%@", frameIndex, evTag, ext)
        } else {
            frameName = "frame_00.\(ext)"
        }

        let fileURL = ctx.folderURL.appendingPathComponent(frameName)
        do {
            try dngData.write(to: fileURL, options: .atomic)
        } catch {
            logger.log(.error, "Photo", "Failed writing \(frameName): \(error.localizedDescription)")
            return
        }

        var actualISO: Double? = nil
        var actualDur: Double? = nil
        var actualAperture: Double? = ctx.metadata.aperture

        if let manual = photo.bracketSettings as? AVCaptureManualExposureBracketedStillImageSettings {
            actualISO = Double(manual.iso)
            actualDur = manual.exposureDuration.seconds
        }

        if let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if let t = exif[kCGImagePropertyExifExposureTime as String] as? Double {
                actualDur = t
            }
            if let isos = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let firstISO = isos.first {
                actualISO = firstISO.doubleValue
            }
            if let fnum = exif[kCGImagePropertyExifFNumber as String] as? Double {
                actualAperture = fnum
            }
        }

        let frameEV100: Double? = {
            guard let ap = actualAperture, let dur = actualDur, let iso = actualISO else { return nil }
            return CaptureMath.ev100(aperture: ap, exposureDurationSeconds: dur, iso: iso)
        }()

        var embeddedDepthSummary: DepthSampleSummary? = nil
        if let embeddedDepth = photo.depthData {
            let (summary, rawBytes) = Self.extractDepthStats(from: embeddedDepth, timestampSeconds: photo.timestamp.seconds)
            embeddedDepthSummary = summary
            if let bytes = rawBytes {
                let dURL = ctx.folderURL.appendingPathComponent("frame_\(frameIndex)_embedded_depth_\(summary.width)x\(summary.height)_float32.bin")
                try? bytes.write(to: dURL, options: .atomic)
            }
            logger.log(.lidar, "Photo", "Embedded photo.depthData RECEIVED! \(summary.width)x\(summary.height) center=\(summary.centerMeters ?? -1)m")
        }

        let dims = photo.isRawPhoto ? photo.resolvedSettings.rawPhotoDimensions : photo.resolvedSettings.photoDimensions
        let dimsStr = "\(dims.width)x\(dims.height)"

        let frameMeta = CapturedFrameMetadata(
            filename: frameName,
            isRawPhoto: photo.isRawPhoto,
            isBayerRAW: ctx.isBayerRequest && photo.isRawPhoto,
            isAppleProRAW: ctx.isProRAWRequest && photo.isRawPhoto,
            pixelFormatFourCC: CaptureMath.fourCCString(ctx.requestedRawPixelFormat),
            pixelFormatCode: ctx.requestedRawPixelFormat,
            fileSizeBytes: dngData.count,
            bracketIndex: ctx.bracketSteps.isEmpty ? nil : frameIndex,
            requestedBracketEV: requestedBracketEV,
            actualISO: actualISO,
            actualExposureDurationSeconds: actualDur,
            aperture: actualAperture,
            ev100: frameEV100,
            embeddedDepthPresent: embeddedDepthSummary != nil,
            embeddedDepthSummary: embeddedDepthSummary,
            dngDimensions: dimsStr
        )

        captureLock.lock()
        activeCaptures[uid]?.metadata.frames.append(frameMeta)
        captureLock.unlock()

        let mb = Double(dngData.count) / (1024.0 * 1024.0)
        logger.log(
            .raw,
            "Saved",
            String(format: "%@ (%.2f MB, %@, raw=%@, fmt=%@, embeddedDepth=%@)", frameName, mb, dimsStr, photo.isRawPhoto ? "yes" : "no", frameMeta.pixelFormatFourCC, embeddedDepthSummary != nil ? "YES" : "no")
        )
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let uid = resolvedSettings.uniqueID
        captureLock.lock()
        let context = activeCaptures.removeValue(forKey: uid)
        captureLock.unlock()

        if let error = error {
            logger.log(.error, "Capture", "didFinishCaptureFor error: \(error.localizedDescription)")
        }

        if let ctx = context {
            let metaURL = ctx.folderURL.appendingPathComponent("metadata.json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(ctx.metadata) {
                try? data.write(to: metaURL, options: .atomic)
            }

            let count = ctx.metadata.frames.count
            let totalMB = Double(ctx.metadata.frames.reduce(0) { $0 + $1.fileSizeBytes }) / (1024.0 * 1024.0)
            let doneMsg = String(format: "Đã lưu %d DNG (%.1f MB) -> Files/FilmApp/Captures/%@", count, totalMB, ctx.folderURL.lastPathComponent)
            logger.log(.info, "Done", doneMsg)

            DispatchQueue.main.async {
                self.isCapturing = false
                self.statusBanner = String(format: "Lưu xong %d file (%.1f MB)", count, totalMB)
                if let err = error {
                    self.lastError = err.localizedDescription
                }
            }
            refreshSavedCaptures()
        } else {
            DispatchQueue.main.async {
                self.isCapturing = false
            }
        }
    }
}
