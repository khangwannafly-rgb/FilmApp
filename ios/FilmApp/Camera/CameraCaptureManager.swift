import AVFoundation
import Combine
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import UIKit

// MARK: - Internal Depth Buffer Snapshot

private struct DepthBufferSnapshot {
    let width: Int
    let height: Int
    let pixelFormatFourCC: String
    let float32Data: Data
    let previewPNGData: Data?
    let centerMeters: Double?
    let minMeters: Double?
    let maxMeters: Double?
    let capturedMediaTime: CFTimeInterval
}

// MARK: - Single Photo Capture Delegate Box

private final class PhotoCaptureOperation: NSObject, AVCapturePhotoCaptureDelegate {
    struct PhotoPayload {
        let dngData: Data
        let width: Int
        let height: Int
        let rawFormatFourCC: String
        let isBayerRAW: Bool
        let isAppleProRAW: Bool
        let depthData: AVDepthData?
        let requestedEvOffset: Double
        let captureMediaTime: CFTimeInterval
    }

    private let expectedCount: Int
    private let requestedEvOffsets: [Double]
    private let rawFormatCode: OSType
    private let isBayerRAW: Bool
    private let isAppleProRAW: Bool
    private var payloads: [PhotoPayload] = []
    private var firstError: Error?
    private let onComplete: (Result<[PhotoPayload], Error>) -> Void
    private var didComplete = false

    init(
        expectedCount: Int,
        requestedEvOffsets: [Double],
        rawFormatCode: OSType,
        isBayerRAW: Bool,
        isAppleProRAW: Bool,
        onComplete: @escaping (Result<[PhotoPayload], Error>) -> Void
    ) {
        self.expectedCount = expectedCount
        self.requestedEvOffsets = requestedEvOffsets
        self.rawFormatCode = rawFormatCode
        self.isBayerRAW = isBayerRAW
        self.isAppleProRAW = isAppleProRAW
        self.onComplete = onComplete
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error = error {
            if firstError == nil { firstError = error }
            return
        }
        guard let dngData = photo.fileDataRepresentation() else {
            if firstError == nil {
                firstError = NSError(
                    domain: "com.khang.filmapp.capture",
                    code: -10,
                    userInfo: [NSLocalizedDescriptionKey: "AVCapturePhoto.fileDataRepresentation() returned nil"]
                )
            }
            return
        }

        let dims = photo.resolvedSettings.photoDimensions
        let idx = payloads.count
        let evOffset = idx < requestedEvOffsets.count ? requestedEvOffsets[idx] : 0.0
        payloads.append(PhotoPayload(
            dngData: dngData,
            width: Int(dims.width),
            height: Int(dims.height),
            rawFormatFourCC: FourCCFormatter.string(from: rawFormatCode),
            isBayerRAW: isBayerRAW,
            isAppleProRAW: isAppleProRAW,
            depthData: photo.depthData,
            requestedEvOffset: evOffset,
            captureMediaTime: CACurrentMediaTime()
        ))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard !didComplete else { return }
        didComplete = true
        if let error = error ?? firstError {
            onComplete(.failure(error))
            return
        }
        if payloads.isEmpty {
            onComplete(.failure(NSError(
                domain: "com.khang.filmapp.capture",
                code: -11,
                userInfo: [NSLocalizedDescriptionKey: "Capture finished with 0 photos delivered (expected \(expectedCount))"]
            )))
            return
        }
        onComplete(.success(payloads))
    }
}

// MARK: - CameraCaptureManager

public final class CameraCaptureManager: NSObject, ObservableObject {
    public let session = AVCaptureSession()

    @Published public private(set) var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published public var selectedLens: PhysicalLens = .wide
    @Published public var selectedMode: CaptureMode = .bayerRAW
    @Published public private(set) var isSessionRunning: Bool = false
    @Published public private(set) var isCapturing: Bool = false
    @Published public private(set) var isProbingHardware: Bool = false
    @Published public private(set) var statusMessage: String = ""
    @Published public var errorMessage: String? = nil
    @Published public private(set) var liveTelemetry: ExposureTelemetry? = nil
    @Published public private(set) var liveCenterDepthMeters: Double? = nil
    @Published public private(set) var lastSavedSummary: String? = nil
    @Published public private(set) var availableBayerSummary: String = "--"
    @Published public private(set) var availableProRAWSummary: String = "--"
    @Published public private(set) var isDepthSupportedOnCurrentLens: Bool = false
    @Published public private(set) var lastHardwareReport: HardwareProbeReport? = nil

    private let sessionQueue = DispatchQueue(label: "com.khang.filmapp.session.queue", qos: .userInitiated)
    private let depthQueue = DispatchQueue(label: "com.khang.filmapp.depth.queue", qos: .userInitiated)

    private var currentInput: AVCaptureDeviceInput?
    private var currentDevice: AVCaptureDevice?
    private let photoOutput = AVCapturePhotoOutput()
    private var depthDataOutput: AVCaptureDepthDataOutput?
    private var isPhotoOutputAdded = false

    private var activePhotoOperation: PhotoCaptureOperation?
    private let depthLock = NSLock()
    private var latestDepthSnapshot: DepthBufferSnapshot?
    private var telemetryTimer: Timer?

    private let logger: AppLogger
    private let storage: StorageManager

    public init(logger: AppLogger = .shared, storage: StorageManager = .shared) {
        self.logger = logger
        self.storage = storage
        super.init()
    }

    // MARK: - Lifecycle & Permissions

    public func requestPermissionsAndStart() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        DispatchQueue.main.async {
            self.authorizationStatus = status
        }

        switch status {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.authorizationStatus = granted ? .authorized : .denied
                    if granted {
                        self?.startSession()
                    } else {
                        self?.logger.warn("Camera", "Camera permission denied by user")
                    }
                }
            }
        default:
            logger.warn("Camera", "Camera authorization status: \(status.rawValue)")
        }
    }

    public func startSession() {
        let lens = selectedLens
        let mode = selectedMode
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.configureSessionSync(
                lens: lens,
                enableProRAW: mode == .proRAW,
                enableDepthStream: lens == .lidarWide || mode == .lidarRAWProbe
            )
            if !self.session.isRunning {
                self.session.startRunning()
            }
            let running = self.session.isRunning
            DispatchQueue.main.async {
                self.isSessionRunning = running
                self.startTelemetryTimer()
            }
        }
    }

    public func stopSession() {
        DispatchQueue.main.async {
            self.telemetryTimer?.invalidate()
            self.telemetryTimer = nil
        }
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

    public func selectLens(_ lens: PhysicalLens) {
        DispatchQueue.main.async {
            self.selectedLens = lens
            self.errorMessage = nil
        }
        let mode = selectedMode
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.configureSessionSync(
                lens: lens,
                enableProRAW: mode == .proRAW,
                enableDepthStream: lens == .lidarWide || mode == .lidarRAWProbe
            )
        }
    }

    public func selectMode(_ mode: CaptureMode) {
        let currentLens = selectedLens
        let effectiveLens: PhysicalLens
        if mode == .lidarRAWProbe {
            effectiveLens = .lidarWide
        } else if mode == .hdrCompare && currentLens == .lidarWide {
            effectiveLens = .wide
        } else {
            effectiveLens = currentLens
        }

        DispatchQueue.main.async {
            self.selectedMode = mode
            self.selectedLens = effectiveLens
            self.errorMessage = nil
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.configureSessionSync(
                lens: effectiveLens,
                enableProRAW: mode == .proRAW,
                enableDepthStream: effectiveLens == .lidarWide || mode == .lidarRAWProbe
            )
        }
    }

    // MARK: - Hardware Probe Trigger

    public func runHardwareProbe() {
        DispatchQueue.main.async {
            self.isProbingHardware = true
            self.errorMessage = nil
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            let wasRunning = self.session.isRunning
            if wasRunning {
                self.session.stopRunning()
            }

            let probe = CameraHardwareProbe(logger: self.logger)
            let report = probe.runProbe()

            if wasRunning {
                self.session.startRunning()
            }

            DispatchQueue.main.async {
                self.lastHardwareReport = report
                self.isProbingHardware = false
                self.isSessionRunning = self.session.isRunning
            }
        }
    }

    // MARK: - Session Configuration (sessionQueue only)

    @discardableResult
    private func configureSessionSync(lens: PhysicalLens, enableProRAW: Bool, enableDepthStream: Bool) -> Bool {
        guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back) else {
            let msg = "Camera device \(lens.deviceType.rawValue) not available on this hardware."
            logger.error("Camera", msg)
            publishError(msg)
            return false
        }

        clearLatestDepth()

        do {
            let newInput = try AVCaptureDeviceInput(device: device)

            try SafeObjC.execute {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo

                // Reset flags cleanly before swapping input
                if self.isPhotoOutputAdded {
                    self.photoOutput.isAppleProRAWEnabled = false
                    self.photoOutput.isDepthDataDeliveryEnabled = false
                }

                if let existingDepth = self.depthDataOutput {
                    self.session.removeOutput(existingDepth)
                    self.depthDataOutput = nil
                }

                if let existingInput = self.currentInput {
                    self.session.removeInput(existingInput)
                    self.currentInput = nil
                }

                if self.session.canAddInput(newInput) {
                    self.session.addInput(newInput)
                    self.currentInput = newInput
                    self.currentDevice = device
                }

                if !self.isPhotoOutputAdded, self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                    self.isPhotoOutputAdded = true
                }

                // Configure max photo quality prioritization safely
                self.photoOutput.maxPhotoQualityPrioritization = .balanced

                if enableProRAW && self.photoOutput.isAppleProRAWSupported {
                    self.photoOutput.isAppleProRAWEnabled = true
                } else {
                    self.photoOutput.isAppleProRAWEnabled = false
                }

                if enableDepthStream && self.photoOutput.isDepthDataDeliverySupported {
                    self.photoOutput.isDepthDataDeliveryEnabled = true
                }

                // Attach AVCaptureDepthDataOutput for live LiDAR distance + fallback snapshot
                if enableDepthStream && !device.activeFormat.supportedDepthDataFormats.isEmpty {
                    let depthOut = AVCaptureDepthDataOutput()
                    depthOut.isFilteringEnabled = true
                    depthOut.alwaysDiscardsLateDepthData = true
                    if self.session.canAddOutput(depthOut) {
                        self.session.addOutput(depthOut)
                        if let conn = depthOut.connection(with: .depthData) {
                            conn.isEnabled = true
                        }
                        depthOut.setDelegate(self, callbackQueue: self.depthQueue)
                        self.depthDataOutput = depthOut
                    }
                }

                self.session.commitConfiguration()
            }

            // Lock physical zoom to 1.0x and pick best depth data format if applicable
            try device.lockForConfiguration()
            if device.videoZoomFactor != 1.0 {
                device.videoZoomFactor = 1.0
            }
            if enableDepthStream {
                let preferredDepth = pickBestDepthFormat(from: device.activeFormat.supportedDepthDataFormats)
                if let preferredDepth = preferredDepth {
                    device.activeDepthDataFormat = preferredDepth
                }
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()

            // Summarize available RAW pixel formats for UI & logs
            let allRaw = photoOutput.availableRawPhotoPixelFormatTypes
            let bayerCodes = allRaw.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            let proCodes = allRaw.filter { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }
            let bayerStr = bayerCodes.isEmpty ? "None" : bayerCodes.map { FourCCFormatter.string(from: $0) }.joined(separator: ", ")
            let proStr = proCodes.isEmpty ? (photoOutput.isAppleProRAWSupported ? "Supported (toggle)" : "None") : proCodes.map { FourCCFormatter.string(from: $0) }.joined(separator: ", ")
            let depthSupported = photoOutput.isDepthDataDeliverySupported

            logger.info(
                "Camera",
                "Configured \(lens.rawValue) (\(device.deviceType.rawValue)) | ProRAW=\(photoOutput.isAppleProRAWEnabled) | DepthOut=\(depthDataOutput != nil) | Bayer=[\(bayerStr)] | ProRAWFmt=[\(proStr)]"
            )

            DispatchQueue.main.async {
                self.availableBayerSummary = bayerStr
                self.availableProRAWSummary = proStr
                self.isDepthSupportedOnCurrentLens = depthSupported
                if !enableDepthStream {
                    self.liveCenterDepthMeters = nil
                }
            }
            return true
        } catch {
            let msg = "Failed configuring \(lens.rawValue): \(error.localizedDescription)"
            logger.error("Camera", msg)
            publishError(msg)
            return false
        }
    }

    private func pickBestDepthFormat(from formats: [AVCaptureDevice.Format]) -> AVCaptureDevice.Format? {
        let depth32 = formats.filter {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
        }
        let depth16 = formats.filter {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
        }
        let candidates = !depth32.isEmpty ? depth32 : (!depth16.isEmpty ? depth16 : formats)
        return candidates.max { a, b in
            let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
            let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
            return (Int(da.width) * Int(da.height)) < (Int(db.width) * Int(db.height))
        }
    }

    // MARK: - Live Telemetry Timer

    private func startTelemetryTimer() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.sessionQueue.async {
                guard let device = self.currentDevice else { return }
                let telemetry = self.readTelemetry(from: device)
                let centerDepth = self.getLatestDepth()?.centerMeters
                DispatchQueue.main.async {
                    self.liveTelemetry = telemetry
                    self.liveCenterDepthMeters = centerDepth
                }
            }
        }
    }

    private func readTelemetry(from device: AVCaptureDevice) -> ExposureTelemetry {
        ExposureTelemetry(
            aperture: Double(device.lensAperture),
            exposureDurationSeconds: CMTimeGetSeconds(device.exposureDuration),
            iso: Double(device.iso),
            exposureTargetOffset: Double(device.exposureTargetOffset),
            exposureTargetBias: Double(device.exposureTargetBias),
            lensPosition: Double(device.lensPosition)
        )
    }

    // MARK: - Main Capture Dispatch

    public func triggerCapture() {
        guard !isCapturing else { return }
        let mode = selectedMode
        let lens = selectedLens

        DispatchQueue.main.async {
            self.isCapturing = true
            self.errorMessage = nil
            self.statusMessage = "Capturing (\(mode.rawValue))..."
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                DispatchQueue.main.async {
                    self.isCapturing = false
                    self.statusMessage = ""
                }
            }

            switch mode {
            case .bayerRAW:
                self.captureSingleRAW(lens: lens, useProRAW: false)
            case .proRAW:
                self.captureSingleRAW(lens: lens, useProRAW: true)
            case .lidarRAWProbe:
                self.captureLiDARPlusRAWProbe()
            case .hdrCompare:
                let physicalLens: PhysicalLens = (lens == .lidarWide) ? .wide : lens
                self.captureHDRComparison(lens: physicalLens)
            }
        }
    }

    // MARK: - Mode 1 & 3: Single Bayer RAW or Single ProRAW

    private func captureSingleRAW(lens: PhysicalLens, useProRAW: Bool) {
        let mode: CaptureMode = useProRAW ? .proRAW : .bayerRAW
        guard configureSessionSync(lens: lens, enableProRAW: useProRAW, enableDepthStream: false) else {
            return
        }
        if !session.isRunning { session.startRunning() }
        Thread.sleep(forTimeInterval: 0.15)

        guard let device = currentDevice else {
            publishError("No active capture device.")
            return
        }

        let rawCode: OSType?
        if useProRAW {
            rawCode = photoOutput.availableRawPhotoPixelFormatTypes.first {
                AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }
        } else {
            rawCode = photoOutput.availableRawPhotoPixelFormatTypes.first {
                AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
            }
        }

        guard let chosenFormat = rawCode else {
            let all = photoOutput.availableRawPhotoPixelFormatTypes.map { FourCCFormatter.string(from: $0) }.joined(separator: ", ")
            let msg = useProRAW
                ? "Apple ProRAW format unavailable on \(lens.rawValue). Available RAW: [\(all)]"
                : "Bayer RAW format unavailable on \(lens.rawValue). Available RAW: [\(all)]"
            logger.error("Capture", msg)
            publishError(msg)
            return
        }

        let telemetryBefore = readTelemetry(from: device)
        let result = performSyncSingleCapture(
            rawPixelFormat: chosenFormat,
            isBayerRAW: !useProRAW,
            isAppleProRAW: useProRAW,
            requestDepth: false,
            evOffset: 0.0
        )

        switch result {
        case .failure(let error):
            let msg = "Capture failed (\(mode.rawValue)): \(error.localizedDescription)"
            logger.error("Capture", msg)
            publishError(msg)
        case .success(let payload):
            do {
                let folder = try storage.makeSessionFolder(lens: lens, mode: mode)
                let fileName = useProRAW ? "frame_proraw.dng" : "frame_bayer_raw.dng"
                let fileURL = folder.appendingPathComponent(fileName)
                try payload.dngData.write(to: fileURL, options: .atomic)

                let frameRecord = CapturedFrameRecord(
                    fileName: fileName,
                    fileSizeBytes: Int64(payload.dngData.count),
                    rawFormatFourCC: payload.rawFormatFourCC,
                    isBayerRAW: payload.isBayerRAW,
                    isAppleProRAW: payload.isAppleProRAW,
                    width: payload.width,
                    height: payload.height,
                    requestedEvOffset: 0.0,
                    exposure: telemetryBefore,
                    embeddedDepthPresent: payload.depthData != nil
                )

                let meta = CaptureSessionMetadata(
                    folderName: folder.lastPathComponent,
                    appVersion: DeviceSystemInfo.appVersionString,
                    deviceModel: DeviceSystemInfo.hardwareIdentifier,
                    systemVersion: DeviceSystemInfo.osVersionString,
                    requestedLens: lens,
                    actualDeviceType: device.deviceType.rawValue,
                    actualDeviceUniqueID: device.uniqueID,
                    mode: mode,
                    frames: [frameRecord],
                    depth: nil,
                    notes: ["Physical zoom locked at 1.0x", "FourCC=\(payload.rawFormatFourCC)"]
                )
                _ = try storage.saveMetadata(meta, into: folder)
                let mb = Double(payload.dngData.count) / (1024.0 * 1024.0)
                let summary = "\(folder.lastPathComponent) (\(String(format: "%.1f", mb)) MB, \(payload.width)x\(payload.height), \(payload.rawFormatFourCC))"
                logger.info("Capture", "Saved \(summary)")
                publishSaved(summary)
            } catch {
                let msg = "Failed saving DNG: \(error.localizedDescription)"
                logger.error("Capture", msg)
                publishError(msg)
            }
        }
    }

    // MARK: - Mode 2: LiDAR + Bayer RAW Probe (Strategy A Direct -> Strategy B Sequential Handoff)

    private func captureLiDARPlusRAWProbe() {
        var notes: [String] = []
        logger.info("LiDARProbe", "Starting LiDAR + Bayer RAW experiment")

        guard configureSessionSync(lens: .lidarWide, enableProRAW: false, enableDepthStream: true) else {
            return
        }
        if !session.isRunning { session.startRunning() }

        // Check Strategy A: Does builtInLiDARDepthCamera directly expose a Bayer RAW format + Depth?
        let directBayer = photoOutput.availableRawPhotoPixelFormatTypes.first {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
        }

        if let bayerCode = directBayer, photoOutput.isDepthDataDeliverySupported, let device = currentDevice {
            notes.append("Strategy A available: builtInLiDARDepthCamera exposed Bayer RAW \(FourCCFormatter.string(from: bayerCode))")
            logger.info("LiDARProbe", notes.last!)
            let telemetry = readTelemetry(from: device)
            let directResult = performSyncSingleCapture(
                rawPixelFormat: bayerCode,
                isBayerRAW: true,
                isAppleProRAW: false,
                requestDepth: true,
                evOffset: 0.0
            )

            switch directResult {
            case .success(let payload):
                let depthSnap = payload.depthData.flatMap { Self.extractDepthSnapshot(from: $0, mediaTime: payload.captureMediaTime) }
                if let snap = depthSnap {
                    notes.append("Strategy A SUCCEEDED: simultaneous Bayer RAW + AVDepthData in single shot!")
                    saveLiDARSession(
                        lens: .lidarWide,
                        device: device,
                        payload: payload,
                        telemetry: telemetry,
                        depthSnapshot: snap,
                        strategy: .directEmbeddedWithRAW,
                        handoffLatencyMs: 0.0,
                        notes: notes
                    )
                    return
                } else {
                    notes.append("Strategy A delivered Bayer RAW without photo.depthData; falling back to Strategy B")
                    logger.warn("LiDARProbe", notes.last!)
                }
            case .failure(let error):
                notes.append("Strategy A rejected by AVFoundation: \(error.localizedDescription). Falling back to Strategy B.")
                logger.warn("LiDARProbe", notes.last!)
            }
        } else {
            let all = photoOutput.availableRawPhotoPixelFormatTypes.map { FourCCFormatter.string(from: $0) }.joined(separator: ",")
            notes.append("Strategy A unavailable: builtInLiDARDepthCamera rawFormats=[\(all)], depthSupported=\(photoOutput.isDepthDataDeliverySupported)")
            logger.info("LiDARProbe", notes.last!)
        }

        // Strategy B: Grab fresh LiDAR depth frame -> fast handoff to builtInWideAngleCamera -> Bayer RAW
        DispatchQueue.main.async { self.statusMessage = "Capturing LiDAR depth frame..." }
        let depthSnap = waitForDepthSnapshot(timeoutSeconds: 1.5)
        if let snap = depthSnap {
            notes.append("Strategy B captured LiDAR depth \(snap.width)x\(snap.height), center=\(snap.centerMeters.map { String(format: "%.3fm", $0) } ?? "nil")")
            logger.info("LiDARProbe", notes.last!)
        } else {
            notes.append("Strategy B WARNING: timed out waiting for live LiDAR AVCaptureDepthDataOutput frame")
            logger.warn("LiDARProbe", notes.last!)
        }

        DispatchQueue.main.async { self.statusMessage = "Handoff to Wide 26mm Bayer RAW..." }
        guard configureSessionSync(lens: .wide, enableProRAW: false, enableDepthStream: false) else {
            return
        }
        if !session.isRunning { session.startRunning() }
        // Brief settle so auto-exposure and sensor pipeline are ready
        Thread.sleep(forTimeInterval: 0.15)

        guard let wideDevice = currentDevice,
              let bayerCode = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) else {
            publishError("Strategy B failed: Wide camera Bayer RAW format unavailable.")
            return
        }

        let wideTelemetry = readTelemetry(from: wideDevice)
        let rawResult = performSyncSingleCapture(
            rawPixelFormat: bayerCode,
            isBayerRAW: true,
            isAppleProRAW: false,
            requestDepth: false,
            evOffset: 0.0
        )

        // Restore LiDAR preview since user is in lidarRAWProbe mode
        _ = configureSessionSync(lens: .lidarWide, enableProRAW: false, enableDepthStream: true)

        switch rawResult {
        case .failure(let error):
            let msg = "Strategy B Wide Bayer RAW failed: \(error.localizedDescription)"
            logger.error("LiDARProbe", msg)
            publishError(msg)
        case .success(let payload):
            let latencyMs: Double? = depthSnap.map { (payload.captureMediaTime - $0.capturedMediaTime) * 1000.0 }
            if let latencyMs = latencyMs {
                notes.append(String(format: "Strategy B handoff latency (depth -> RAW): %.1f ms", latencyMs))
                logger.info("LiDARProbe", notes.last!)
            }
            saveLiDARSession(
                lens: .lidarWide,
                device: wideDevice,
                payload: payload,
                telemetry: wideTelemetry,
                depthSnapshot: depthSnap,
                strategy: depthSnap != nil ? .sequentialHandoffLiDARToWideBayer : .unavailable,
                handoffLatencyMs: latencyMs,
                notes: notes
            )
        }
    }

    private func saveLiDARSession(
        lens: PhysicalLens,
        device: AVCaptureDevice,
        payload: PhotoCaptureOperation.PhotoPayload,
        telemetry: ExposureTelemetry,
        depthSnapshot: DepthBufferSnapshot?,
        strategy: DepthCaptureStrategy,
        handoffLatencyMs: Double?,
        notes: [String]
    ) {
        do {
            let folder = try storage.makeSessionFolder(lens: lens, mode: .lidarRAWProbe)
            let rawFileName = "frame_bayer_raw.dng"
            try payload.dngData.write(to: folder.appendingPathComponent(rawFileName), options: .atomic)

            var depthMeta: DepthMetadata? = nil
            if let snap = depthSnapshot {
                let binName = "lidar_depth_float32_\(snap.width)x\(snap.height).depth.bin"
                try snap.float32Data.write(to: folder.appendingPathComponent(binName), options: .atomic)

                var pngName: String? = nil
                if let pngData = snap.previewPNGData {
                    let name = "lidar_depth_preview.png"
                    try pngData.write(to: folder.appendingPathComponent(name), options: .atomic)
                    pngName = name
                }

                depthMeta = DepthMetadata(
                    strategy: strategy,
                    width: snap.width,
                    height: snap.height,
                    pixelFormatFourCC: snap.pixelFormatFourCC,
                    centerDistanceMeters: snap.centerMeters,
                    minDistanceMeters: snap.minMeters,
                    maxDistanceMeters: snap.maxMeters,
                    handoffLatencyMs: handoffLatencyMs,
                    rawDepthFileName: binName,
                    previewImageFileName: pngName,
                    notes: notes.joined(separator: " | ")
                )
            } else {
                depthMeta = DepthMetadata(
                    strategy: .unavailable,
                    width: 0,
                    height: 0,
                    pixelFormatFourCC: "none",
                    centerDistanceMeters: nil,
                    minDistanceMeters: nil,
                    maxDistanceMeters: nil,
                    handoffLatencyMs: nil,
                    rawDepthFileName: nil,
                    previewImageFileName: nil,
                    notes: notes.joined(separator: " | ")
                )
            }

            let frameRecord = CapturedFrameRecord(
                fileName: rawFileName,
                fileSizeBytes: Int64(payload.dngData.count),
                rawFormatFourCC: payload.rawFormatFourCC,
                isBayerRAW: payload.isBayerRAW,
                isAppleProRAW: payload.isAppleProRAW,
                width: payload.width,
                height: payload.height,
                requestedEvOffset: 0.0,
                exposure: telemetry,
                embeddedDepthPresent: payload.depthData != nil
            )

            let meta = CaptureSessionMetadata(
                folderName: folder.lastPathComponent,
                appVersion: DeviceSystemInfo.appVersionString,
                deviceModel: DeviceSystemInfo.hardwareIdentifier,
                systemVersion: DeviceSystemInfo.osVersionString,
                requestedLens: lens,
                actualDeviceType: device.deviceType.rawValue,
                actualDeviceUniqueID: device.uniqueID,
                mode: .lidarRAWProbe,
                frames: [frameRecord],
                depth: depthMeta,
                notes: notes
            )
            _ = try storage.saveMetadata(meta, into: folder)

            let centerStr = depthSnapshot?.centerMeters.map { String(format: "%.2fm", $0) } ?? "N/A"
            let summary = "\(folder.lastPathComponent) | \(strategy.rawValue) | center=\(centerStr)"
            logger.info("LiDARProbe", "Saved \(summary)")
            publishSaved(summary)
        } catch {
            let msg = "Failed saving LiDAR probe session: \(error.localizedDescription)"
            logger.error("LiDARProbe", msg)
            publishError(msg)
        }
    }

    // MARK: - Mode 4: HDR Compare (Apple ProRAW vs 3-Shot Bracket Bayer RAW)

    private func captureHDRComparison(lens: PhysicalLens) {
        var notes: [String] = ["HDR Compare: 1x Apple ProRAW + 3x Bracket Bayer RAW (-2.0, 0.0, +2.0 EV)"]
        var frameRecords: [CapturedFrameRecord] = []

        do {
            let folder = try storage.makeSessionFolder(lens: lens, mode: .hdrCompare)

            // Part 1: Apple ProRAW
            DispatchQueue.main.async { self.statusMessage = "1/2: Capturing Apple ProRAW..." }
            if configureSessionSync(lens: lens, enableProRAW: true, enableDepthStream: false) {
                if !session.isRunning { session.startRunning() }
                Thread.sleep(forTimeInterval: 0.35)

                if let device = currentDevice,
                   let proCode = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) {
                    let proTelemetry = readTelemetry(from: device)
                    let proRes = performSyncSingleCapture(
                        rawPixelFormat: proCode,
                        isBayerRAW: false,
                        isAppleProRAW: true,
                        requestDepth: false,
                        evOffset: 0.0
                    )
                    switch proRes {
                    case .success(let payload):
                        let name = "01_proraw_0.0ev.dng"
                        try payload.dngData.write(to: folder.appendingPathComponent(name), options: .atomic)
                        frameRecords.append(CapturedFrameRecord(
                            fileName: name,
                            fileSizeBytes: Int64(payload.dngData.count),
                            rawFormatFourCC: payload.rawFormatFourCC,
                            isBayerRAW: false,
                            isAppleProRAW: true,
                            width: payload.width,
                            height: payload.height,
                            requestedEvOffset: 0.0,
                            exposure: proTelemetry,
                            embeddedDepthPresent: false
                        ))
                        notes.append("ProRAW captured: \(payload.dngData.count) bytes, FourCC=\(payload.rawFormatFourCC)")
                    case .failure(let error):
                        notes.append("ProRAW capture failed: \(error.localizedDescription)")
                        logger.warn("HDRCompare", notes.last!)
                    }
                } else {
                    notes.append("Apple ProRAW not available on \(lens.rawValue)")
                    logger.warn("HDRCompare", notes.last!)
                }
            }

            // Part 2: 3-Shot Bracket Bayer RAW (-2.0, 0.0, +2.0 EV)
            DispatchQueue.main.async { self.statusMessage = "2/2: Capturing 3x Bracket Bayer RAW..." }
            guard configureSessionSync(lens: lens, enableProRAW: false, enableDepthStream: false) else {
                return
            }
            if !session.isRunning { session.startRunning() }
            Thread.sleep(forTimeInterval: 0.35)

            guard let device = currentDevice,
                  let bayerCode = photoOutput.availableRawPhotoPixelFormatTypes.first(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) else {
                publishError("Bayer RAW unavailable on \(lens.rawValue) for HDR compare.")
                return
            }

            let baseTelemetry = readTelemetry(from: device)
            let evOffsets: [Double] = [-2.0, 0.0, 2.0]
            let exposurePairs = computeClampedBracketExposures(device: device, baseTelemetry: baseTelemetry, evOffsets: evOffsets)
            let maxHardwareBracket = photoOutput.maxBracketedCapturePhotoCount
            notes.append("Hardware maxBracketedCapturePhotoCount=\(maxHardwareBracket)")

            var bracketSucceeded = false
            if maxHardwareBracket >= evOffsets.count {
                let manualSettings: [AVCaptureBracketedStillImageSettings] = exposurePairs.map { pair in
                    AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                        exposureDuration: pair.duration,
                        iso: pair.iso
                    )
                }

                let hwResult = performSyncBracketCapture(
                    rawPixelFormat: bayerCode,
                    bracketedSettings: manualSettings,
                    evOffsets: evOffsets
                )
                switch hwResult {
                case .success(let payloads):
                    bracketSucceeded = true
                    notes.append("Hardware AVCapturePhotoBracketSettings succeeded (\(payloads.count) Bayer RAW frames)")
                    for (idx, payload) in payloads.enumerated() {
                        let pair = idx < exposurePairs.count ? exposurePairs[idx] : exposurePairs[0]
                        let ev = idx < evOffsets.count ? evOffsets[idx] : 0.0
                        let evTag = ev >= 0 ? String(format: "+%.1fev", ev) : String(format: "%.1fev", ev)
                        let name = String(format: "02_bayer_bracket_%d_%@.dng", idx + 1, evTag)
                        try payload.dngData.write(to: folder.appendingPathComponent(name), options: .atomic)
                        let frameTel = ExposureTelemetry(
                            aperture: baseTelemetry.aperture,
                            exposureDurationSeconds: CMTimeGetSeconds(pair.duration),
                            iso: Double(pair.iso),
                            exposureTargetOffset: ev,
                            exposureTargetBias: 0.0,
                            lensPosition: baseTelemetry.lensPosition
                        )
                        frameRecords.append(CapturedFrameRecord(
                            fileName: name,
                            fileSizeBytes: Int64(payload.dngData.count),
                            rawFormatFourCC: payload.rawFormatFourCC,
                            isBayerRAW: true,
                            isAppleProRAW: false,
                            width: payload.width,
                            height: payload.height,
                            requestedEvOffset: ev,
                            exposure: frameTel,
                            embeddedDepthPresent: false
                        ))
                    }
                case .failure(let error):
                    notes.append("Hardware bracket rejected (\(error.localizedDescription)); falling back to sequential manual Bayer RAW")
                    logger.warn("HDRCompare", notes.last!)
                }
            }

            if !bracketSucceeded {
                for (idx, pair) in exposurePairs.enumerated() {
                    let ev = evOffsets[idx]
                    setCustomExposureSync(device: device, duration: pair.duration, iso: pair.iso)
                    Thread.sleep(forTimeInterval: 0.08)
                    let actualTel = readTelemetry(from: device)
                    let res = performSyncSingleCapture(
                        rawPixelFormat: bayerCode,
                        isBayerRAW: true,
                        isAppleProRAW: false,
                        requestDepth: false,
                        evOffset: ev
                    )
                    switch res {
                    case .success(let payload):
                        let evTag = ev >= 0 ? String(format: "+%.1fev", ev) : String(format: "%.1fev", ev)
                        let name = String(format: "02_bayer_seq_%d_%@.dng", idx + 1, evTag)
                        try payload.dngData.write(to: folder.appendingPathComponent(name), options: .atomic)
                        frameRecords.append(CapturedFrameRecord(
                            fileName: name,
                            fileSizeBytes: Int64(payload.dngData.count),
                            rawFormatFourCC: payload.rawFormatFourCC,
                            isBayerRAW: true,
                            isAppleProRAW: false,
                            width: payload.width,
                            height: payload.height,
                            requestedEvOffset: ev,
                            exposure: actualTel,
                            embeddedDepthPresent: false
                        ))
                    case .failure(let error):
                        notes.append("Sequential Bayer frame \(idx + 1) failed: \(error.localizedDescription)")
                        logger.error("HDRCompare", notes.last!)
                    }
                }
                restoreContinuousAutoExposure(device: device)
            }

            let meta = CaptureSessionMetadata(
                folderName: folder.lastPathComponent,
                appVersion: DeviceSystemInfo.appVersionString,
                deviceModel: DeviceSystemInfo.hardwareIdentifier,
                systemVersion: DeviceSystemInfo.osVersionString,
                requestedLens: lens,
                actualDeviceType: device.deviceType.rawValue,
                actualDeviceUniqueID: device.uniqueID,
                mode: .hdrCompare,
                frames: frameRecords,
                depth: nil,
                notes: notes
            )
            _ = try storage.saveMetadata(meta, into: folder)

            let summary = "\(folder.lastPathComponent) (\(frameRecords.count) DNGs: ProRAW + Bayer Bracket)"
            logger.info("HDRCompare", "Saved \(summary)")
            publishSaved(summary)
        } catch {
            let msg = "HDR Compare failed: \(error.localizedDescription)"
            logger.error("HDRCompare", msg)
            publishError(msg)
        }
    }

    private func computeClampedBracketExposures(
        device: AVCaptureDevice,
        baseTelemetry: ExposureTelemetry,
        evOffsets: [Double]
    ) -> [(duration: CMTime, iso: Float)] {
        let minDur = CMTimeGetSeconds(device.activeFormat.minExposureDuration)
        let maxDur = min(CMTimeGetSeconds(device.activeFormat.maxExposureDuration), 0.5)
        let minISO = device.activeFormat.minISO
        let maxISO = device.activeFormat.maxISO

        let baseDur = max(minDur, min(maxDur, baseTelemetry.exposureDurationSeconds))
        let baseISO = max(minISO, min(maxISO, Float(baseTelemetry.iso)))

        return evOffsets.map { ev in
            let factor = pow(2.0, ev) // +2 EV => 4x light (longer shutter or higher ISO)
            var targetDur = baseDur * factor
            var targetISO = baseISO

            if targetDur < minDur {
                let ratio = targetDur / minDur
                targetDur = minDur
                targetISO = max(minISO, min(maxISO, Float(Double(baseISO) * ratio)))
            } else if targetDur > maxDur {
                let ratio = targetDur / maxDur
                targetDur = maxDur
                targetISO = max(minISO, min(maxISO, Float(Double(baseISO) * ratio)))
            }

            let cmDur = CMTimeMakeWithSeconds(targetDur, preferredTimescale: 1_000_000_000)
            return (cmDur, targetISO)
        }
    }

    private func setCustomExposureSync(device: AVCaptureDevice, duration: CMTime, iso: Float) {
        let sem = DispatchSemaphore(value: 0)
        do {
            try device.lockForConfiguration()
            device.setExposureModeCustom(duration: duration, iso: iso) { _ in
                sem.signal()
            }
            device.unlockForConfiguration()
            _ = sem.wait(timeout: .now() + 2.0)
        } catch {
            logger.warn("Camera", "setExposureModeCustom failed: \(error.localizedDescription)")
        }
    }

    private func restoreContinuousAutoExposure(device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        } catch {
            logger.warn("Camera", "Failed restoring continuous AE: \(error.localizedDescription)")
        }
    }

    // MARK: - Low-Level Synchronous Photo Capture Wrappers (sessionQueue only)

    private func performSyncSingleCapture(
        rawPixelFormat: OSType,
        isBayerRAW: Bool,
        isAppleProRAW: Bool,
        requestDepth: Bool,
        evOffset: Double
    ) -> Result<PhotoCaptureOperation.PhotoPayload, Error> {
        let sem = DispatchSemaphore(value: 0)
        var capturedResult: Result<[PhotoCaptureOperation.PhotoPayload], Error> = .failure(
            NSError(domain: "com.khang.filmapp.capture", code: -99, userInfo: [NSLocalizedDescriptionKey: "Capture timed out"])
        )

        let op = PhotoCaptureOperation(
            expectedCount: 1,
            requestedEvOffsets: [evOffset],
            rawFormatCode: rawPixelFormat,
            isBayerRAW: isBayerRAW,
            isAppleProRAW: isAppleProRAW
        ) { result in
            capturedResult = result
            sem.signal()
        }
        self.activePhotoOperation = op

        do {
            try SafeObjC.execute {
                let settings = AVCapturePhotoSettings(rawPixelFormatType: rawPixelFormat)
                settings.flashMode = .off
                // Bayer RAW should use .speed; ProRAW uses .balanced (clamped to photoOutput.maxPhotoQualityPrioritization)
                settings.photoQualityPrioritization = isAppleProRAW ? .balanced : .speed
                if requestDepth && self.photoOutput.isDepthDataDeliverySupported {
                    settings.isDepthDataDeliveryEnabled = true
                    settings.embedsDepthDataInPhoto = true
                }
                self.photoOutput.capturePhoto(with: settings, delegate: op)
            }
        } catch {
            self.activePhotoOperation = nil
            return .failure(error)
        }

        let waitRes = sem.wait(timeout: .now() + 15.0)
        self.activePhotoOperation = nil
        if waitRes == .timedOut {
            return .failure(NSError(domain: "com.khang.filmapp.capture", code: -100, userInfo: [NSLocalizedDescriptionKey: "Photo capture timed out after 15s"]))
        }

        return capturedResult.flatMap { list in
            if let first = list.first {
                return .success(first)
            }
            return .failure(NSError(domain: "com.khang.filmapp.capture", code: -101, userInfo: [NSLocalizedDescriptionKey: "Empty photo payload"]))
        }
    }

    private func performSyncBracketCapture(
        rawPixelFormat: OSType,
        bracketedSettings: [AVCaptureBracketedStillImageSettings],
        evOffsets: [Double]
    ) -> Result<[PhotoCaptureOperation.PhotoPayload], Error> {
        let sem = DispatchSemaphore(value: 0)
        var capturedResult: Result<[PhotoCaptureOperation.PhotoPayload], Error> = .failure(
            NSError(domain: "com.khang.filmapp.capture", code: -99, userInfo: [NSLocalizedDescriptionKey: "Bracket capture timed out"])
        )

        let op = PhotoCaptureOperation(
            expectedCount: bracketedSettings.count,
            requestedEvOffsets: evOffsets,
            rawFormatCode: rawPixelFormat,
            isBayerRAW: true,
            isAppleProRAW: false
        ) { result in
            capturedResult = result
            sem.signal()
        }
        self.activePhotoOperation = op

        do {
            try SafeObjC.execute {
                let settings = AVCapturePhotoBracketSettings(
                    rawPixelFormatType: rawPixelFormat,
                    processedFormat: nil,
                    bracketedSettings: bracketedSettings
                )
                settings.isLensStabilizationEnabled = self.photoOutput.isLensStabilizationDuringBracketedCaptureSupported
                settings.photoQualityPrioritization = .speed
                self.photoOutput.capturePhoto(with: settings, delegate: op)
            }
        } catch {
            self.activePhotoOperation = nil
            return .failure(error)
        }

        let waitRes = sem.wait(timeout: .now() + 20.0)
        self.activePhotoOperation = nil
        if waitRes == .timedOut {
            return .failure(NSError(domain: "com.khang.filmapp.capture", code: -102, userInfo: [NSLocalizedDescriptionKey: "Bracket capture timed out after 20s"]))
        }
        return capturedResult
    }

    // MARK: - Depth Helpers

    private func clearLatestDepth() {
        depthLock.lock()
        latestDepthSnapshot = nil
        depthLock.unlock()
    }

    private func setLatestDepth(_ snap: DepthBufferSnapshot) {
        depthLock.lock()
        latestDepthSnapshot = snap
        depthLock.unlock()
    }

    private func getLatestDepth() -> DepthBufferSnapshot? {
        depthLock.lock()
        let copy = latestDepthSnapshot
        depthLock.unlock()
        return copy
    }

    private func waitForDepthSnapshot(timeoutSeconds: TimeInterval) -> DepthBufferSnapshot? {
        let deadline = CACurrentMediaTime() + timeoutSeconds
        while CACurrentMediaTime() < deadline {
            if let snap = getLatestDepth() {
                return snap
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return getLatestDepth()
    }

    private static func extractDepthSnapshot(from depthData: AVDepthData, mediaTime: CFTimeInterval) -> DepthBufferSnapshot? {
        let converted: AVDepthData
        if depthData.depthDataType != kCVPixelFormatType_DepthFloat32 {
            converted = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        } else {
            converted = depthData
        }

        let pixelBuffer = converted.depthDataMap
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)

        var packedFloats = [Float](repeating: 0, count: width * height)
        var minVal: Float = .greatestFiniteMagnitude
        var maxVal: Float = 0

        for y in 0..<height {
            let rowPtr = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float.self)
            for x in 0..<width {
                let d = rowPtr[x]
                packedFloats[y * width + x] = d
                if d.isFinite && d > 0.05 && d < 20.0 {
                    if d < minVal { minVal = d }
                    if d > maxVal { maxVal = d }
                }
            }
        }

        // Compute median center distance over 5x5 patch
        let cx = width / 2
        let cy = height / 2
        var centerSamples: [Float] = []
        for dy in -2...2 {
            for dx in -2...2 {
                let px = max(0, min(width - 1, cx + dx))
                let py = max(0, min(height - 1, cy + dy))
                let v = packedFloats[py * width + px]
                if v.isFinite && v > 0.05 && v < 20.0 {
                    centerSamples.append(v)
                }
            }
        }
        centerSamples.sort()
        let centerMeters: Double? = centerSamples.isEmpty ? nil : Double(centerSamples[centerSamples.count / 2])
        let minMeters: Double? = minVal.isFinite && minVal < .greatestFiniteMagnitude ? Double(minVal) : nil
        let maxMeters: Double? = maxVal > 0 ? Double(maxVal) : nil

        let floatData = packedFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        let previewPNG = renderDepthPreviewPNG(floats: packedFloats, width: width, height: height)

        return DepthBufferSnapshot(
            width: width,
            height: height,
            pixelFormatFourCC: FourCCFormatter.string(from: converted.depthDataType),
            float32Data: floatData,
            previewPNGData: previewPNG,
            centerMeters: centerMeters,
            minMeters: minMeters,
            maxMeters: maxMeters,
            capturedMediaTime: mediaTime
        )
    }

    private static func renderDepthPreviewPNG(floats: [Float], width: Int, height: Int) -> Data? {
        // Near (0.2m) = bright white (255), Far (5.0m+) = dark (0)
        var pixels = [UInt8](repeating: 0, count: width * height)
        let nearM: Float = 0.2
        let farM: Float = 5.0
        for i in 0..<floats.count {
            let v = floats[i]
            if v.isFinite && v > 0 {
                let norm = 1.0 - max(0.0, min(1.0, (v - nearM) / (farM - nearM)))
                pixels[i] = UInt8(norm * 255.0)
            } else {
                pixels[i] = 0
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: width,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: 0),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cgImage).pngData()
    }

    // MARK: - UI Publish Helpers

    private func publishError(_ message: String) {
        DispatchQueue.main.async {
            self.errorMessage = message
        }
    }

    private func publishSaved(_ summary: String) {
        DispatchQueue.main.async {
            self.lastSavedSummary = summary
        }
    }
}

// MARK: - AVCaptureDepthDataOutputDelegate

extension CameraCaptureManager: AVCaptureDepthDataOutputDelegate {
    public func depthDataOutput(
        _ output: AVCaptureDepthDataOutput,
        didOutput depthData: AVDepthData,
        timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        if let snap = Self.extractDepthSnapshot(from: depthData, mediaTime: CACurrentMediaTime()) {
            setLatestDepth(snap)
        }
    }
}
