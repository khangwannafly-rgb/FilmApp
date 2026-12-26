import AVFoundation
import Combine
import CoreMotion
import Foundation
import simd

// =============================================================================
// Analog Camera Hardware Controller (Shared by SLR 35mm & Point-and-Shoot)
// - Locks exact physical cameras (Wide 26mm / Tele 77mm), NEVER virtual multi-cam
// - Captures Bayer RAW DNG directly into FilmRollStore latent roll folder
// - Measures real gyroscope camera shake (CoreMotion) for slow shutter motion blur
// - Supports physical manual focus lock, flash/red-eye pre-flash, and burst capture
// =============================================================================

public struct AnalogShotParams {
    public let body: CameraBodyType
    public let lensSpec: VirtualLensSpec
    public let actualFocalLengthMM: Double
    public let apertureVirtual: Double
    public let shutterVirtualSeconds: Double
    public let dialISO: Double
    public let filmTrueISO: Double
    public let sceneKelvin: Double
    public let focusDistanceM: Double
    public let useFlash: Bool
    public let redEyePreFlash: Bool
    public let lensCapOn: Bool
    public let multipleExposure: Bool
    public let dateBackStamp: String?
    public let panoramaMask: Bool
    public let opticalFilterID: String?
    public let meteringMode: String?

    public init(
        body: CameraBodyType,
        lensSpec: VirtualLensSpec,
        actualFocalLengthMM: Double? = nil,
        apertureVirtual: Double,
        shutterVirtualSeconds: Double,
        dialISO: Double,
        filmTrueISO: Double,
        sceneKelvin: Double,
        focusDistanceM: Double,
        useFlash: Bool,
        redEyePreFlash: Bool,
        lensCapOn: Bool,
        multipleExposure: Bool,
        dateBackStamp: String?,
        panoramaMask: Bool,
        opticalFilterID: String? = nil,
        meteringMode: String? = nil
    ) {
        self.body = body
        self.lensSpec = lensSpec
        self.actualFocalLengthMM = actualFocalLengthMM ?? lensSpec.focalLengthMM
        self.apertureVirtual = apertureVirtual
        self.shutterVirtualSeconds = shutterVirtualSeconds
        self.dialISO = dialISO
        self.filmTrueISO = filmTrueISO
        self.sceneKelvin = sceneKelvin
        self.focusDistanceM = focusDistanceM
        self.useFlash = useFlash
        self.redEyePreFlash = redEyePreFlash
        self.lensCapOn = lensCapOn
        self.multipleExposure = multipleExposure
        self.dateBackStamp = dateBackStamp
        self.panoramaMask = panoramaMask
        self.opticalFilterID = opticalFilterID
        self.meteringMode = meteringMode
    }
}

private final class RawBurstDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let onFinished: (Result<Data, Error>) -> Void
    private var dngData: Data?
    private var err: Error?
    private var done = false

    init(onFinished: @escaping (Result<Data, Error>) -> Void) {
        self.onFinished = onFinished
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error = error { err = error; return }
        dngData = photo.fileDataRepresentation()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard !done else { return }
        done = true
        if let e = error ?? err {
            onFinished(.failure(e))
        } else if let data = dngData {
            onFinished(.success(data))
        } else {
            onFinished(.failure(NSError(domain: "com.khang.filmapp.analog", code: -1, userInfo: [NSLocalizedDescriptionKey: "No Bayer RAW DNG data returned"])))
        }
    }
}

public struct LiveMeterTelemetry: Equatable {
    public var ev100: Double = 11.0
    public var aperturePhone: Double = 1.5
    public var shutterPhone: Double = 1.0 / 120.0
    public var isoPhone: Double = 64.0
    public var estimatedDistanceM: Double = 2.0
    public var sceneKelvin: Double = 5500.0
}

public final class AnalogCaptureController: NSObject, ObservableObject {
    public let session = AVCaptureSession()

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isShooting: Bool = false
    @Published public private(set) var activePhysicalLens: PhysicalLens = .wide
    @Published public private(set) var isTransitioningSensor: Bool = false
    @Published public private(set) var isExposureLocked: Bool = false
    @Published public private(set) var horizonRollDegrees: Double = 0.0
    @Published public private(set) var telemetry = LiveMeterTelemetry()
    @Published public var lastError: String? = nil

    public var liveEV100: Double { telemetry.ev100 }
    public var liveAperturePhone: Double { telemetry.aperturePhone }
    public var liveShutterPhone: Double { telemetry.shutterPhone }
    public var liveISOPhone: Double { telemetry.isoPhone }
    public var liveEstimatedDistanceM: Double { telemetry.estimatedDistanceM }
    public var liveSceneKelvin: Double { telemetry.sceneKelvin }

    private let sessionQueue = DispatchQueue(label: "com.khang.filmapp.analog.session", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private var currentInput: AVCaptureDeviceInput?
    private var currentDevice: AVCaptureDevice?
    private var isOutputAdded = false
    private var activeLens: PhysicalLens = .wide
    private var activeDelegate: RawBurstDelegate?
    private var telemetryTimer: Timer?
    private var lastTelemetry = LiveMeterTelemetry()

    private let motionManager = CMMotionManager()
    private let horizonMotionManager = CMMotionManager()
    private var horizonQueue = OperationQueue()
    private var lockedEV100: Double? = nil
    private var lockedSceneKelvin: Double? = nil
    private var accumulatedGyro = SIMD2<Float>(0, 0)
    private let gyroLock = NSLock()

    public override init() {
        super.init()
    }

    public func start(physicalLens: PhysicalLens) {
        activeLens = physicalLens
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configureAndRun(physicalLens: physicalLens) }
            }
        } else if status == .authorized {
            configureAndRun(physicalLens: physicalLens)
        }
    }

    public func stop() {
        DispatchQueue.main.async {
            self.telemetryTimer?.invalidate()
            self.telemetryTimer = nil
        }
        stopGyroSampling()
        setHorizonLevelEnabled(false)
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    public func switchPhysicalLens(_ lens: PhysicalLens, previewCropZoom: Double = 1.0) {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            // Avoid jarring AVFoundation session reconfiguration when virtual lenses share the same physical sensor
            if self.activeLens == lens && self.currentDevice != nil && self.session.isRunning {
                DispatchQueue.main.async {
                    if self.activePhysicalLens != lens {
                        self.activePhysicalLens = lens
                    }
                }
                return
            }
            DispatchQueue.main.async {
                self.isTransitioningSensor = true
            }
            self.activeLens = lens
            self.configureAndRunOnSessionQueue(physicalLens: lens, previewCropZoom: previewCropZoom)
        }
    }

    public func meterAtPoint(_ pointOfInterest: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            self.lockedEV100 = nil
            self.lockedSceneKelvin = nil
            DispatchQueue.main.async { self.isExposureLocked = false }
            do {
                try device.lockForConfiguration()
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = pointOfInterest
                }
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Non-fatal
            }
        }
    }

    public func setCenterWeightedMetering() {
        meterAtPoint(CGPoint(x: 0.5, y: 0.5))
    }

    public func setExposureLocked(_ locked: Bool) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else { return }
            if locked {
                self.lockedEV100 = self.lastTelemetry.ev100
                self.lockedSceneKelvin = self.lastTelemetry.sceneKelvin
            } else {
                self.lockedEV100 = nil
                self.lockedSceneKelvin = nil
            }
            do {
                try device.lockForConfiguration()
                if locked, device.isExposureModeSupported(.locked) {
                    device.exposureMode = .locked
                } else if !locked, device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                // Non-fatal
            }
            DispatchQueue.main.async {
                self.isExposureLocked = locked
            }
        }
    }

    public func setHorizonLevelEnabled(_ enabled: Bool) {
        if !enabled {
            if horizonMotionManager.isDeviceMotionActive {
                horizonMotionManager.stopDeviceMotionUpdates()
            }
            DispatchQueue.main.async {
                self.horizonRollDegrees = 0.0
            }
            return
        }
        guard horizonMotionManager.isDeviceMotionAvailable else { return }
        if horizonMotionManager.isDeviceMotionActive { return }
        horizonMotionManager.deviceMotionUpdateInterval = 1.0 / 24.0
        horizonMotionManager.startDeviceMotionUpdates(to: horizonQueue) { [weak self] motion, _ in
            guard let self = self, let g = motion?.gravity else { return }
            // Portrait holding gravity: (0, -1, 0) -> angle around Z axis relative to vertical
            let angleRad = atan2(g.x, -g.y)
            let deg = angleRad * 180.0 / .pi
            // Normalize to [-45..+45] around nearest 90-degree horizon orientation (portrait or landscape)
            var wrapped = deg.truncatingRemainder(dividingBy: 90.0)
            if wrapped > 45.0 { wrapped -= 90.0 }
            if wrapped < -45.0 { wrapped += 90.0 }
            DispatchQueue.main.async {
                if abs(wrapped - self.horizonRollDegrees) >= 0.25 {
                    self.horizonRollDegrees = wrapped
                }
            }
        }
    }

    public func applyManualFocus(distanceMeters: Double, minFocusM: Double) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice, device.isFocusModeSupported(.locked) else { return }
            // Map physical distance [minFocusM .. 15m+] onto AVFoundation lensPosition [0.0 near .. 1.0 infinity]
            let clamped = max(minFocusM, min(20.0, distanceMeters))
            let invNear = 1.0 / max(minFocusM, 0.15)
            let invCur = 1.0 / clamped
            let norm = 1.0 - max(0.0, min(1.0, invCur / invNear))
            do {
                try device.lockForConfiguration()
                device.setFocusModeLocked(lensPosition: Float(norm), completionHandler: nil)
                device.unlockForConfiguration()
            } catch {
                // Non-fatal
            }
        }
    }

    public func triggerAutoFocusLock(at pointOfInterest: CGPoint = CGPoint(x: 0.5, y: 0.5), completion: @escaping (Double) -> Void) {
        sessionQueue.async { [weak self] in
            guard let self = self, let device = self.currentDevice else {
                DispatchQueue.main.async { completion(2.0) }
                return
            }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = pointOfInterest
                }
                if device.isFocusModeSupported(.autoFocus) {
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = pointOfInterest
                }
                if device.isExposureModeSupported(.autoExpose) {
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore
            }
            self.sessionQueue.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self = self, let dev = self.currentDevice else {
                    DispatchQueue.main.async { completion(2.0) }
                    return
                }
                let estDist = self.estimateDistanceMeters(from: dev.lensPosition)
                self.lastTelemetry.estimatedDistanceM = estDist
                DispatchQueue.main.async {
                    self.telemetry.estimatedDistanceM = estDist
                    completion(estDist)
                }
            }
        }
    }

    private func configureAndRun(physicalLens: PhysicalLens, previewCropZoom: Double = 1.0) {
        sessionQueue.async { [weak self] in
            self?.configureAndRunOnSessionQueue(physicalLens: physicalLens, previewCropZoom: previewCropZoom)
        }
    }

    private func configureAndRunOnSessionQueue(physicalLens: PhysicalLens, previewCropZoom: Double = 1.0) {
        guard let device = AVCaptureDevice.default(physicalLens.deviceType, for: .video, position: .back) else {
            DispatchQueue.main.async {
                self.lastError = "Camera \(physicalLens.rawValue) unavailable."
            }
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            try SafeObjC.execute {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if self.isOutputAdded {
                    self.photoOutput.isAppleProRAWEnabled = false
                }
                if let prev = self.currentInput {
                    self.session.removeInput(prev)
                    self.currentInput = nil
                }
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.currentInput = input
                    self.currentDevice = device
                }
                if !self.isOutputAdded && self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                    self.isOutputAdded = true
                }
                self.photoOutput.maxPhotoQualityPrioritization = .balanced
                self.session.commitConfiguration()
            }

            try device.lockForConfiguration()
            // Physical sensor lock: never exceed 1.0x when capturing raw (crop is applied deterministically in Metal!)
            device.videoZoomFactor = 1.0
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()

            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                self.activePhysicalLens = physicalLens
                self.isRunning = self.session.isRunning
                self.startTelemetryTimer()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    self.isTransitioningSensor = false
                }
            }
        } catch {
            AppLogger.shared.error("AnalogCam", "Configure failed: \(error.localizedDescription)")
            DispatchQueue.main.async {
                self.isTransitioningSensor = false
                self.lastError = error.localizedDescription
            }
        }
    }

    private func startTelemetryTimer() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.sessionQueue.async {
                guard let device = self.currentDevice else { return }
                let n = Double(device.lensAperture)
                let t = CMTimeGetSeconds(device.exposureDuration)
                let iso = Double(device.iso)
                let offset = Double(device.exposureTargetOffset)
                let ev = ExposureMath.ev100Scene(aperture: n, exposureDurationSeconds: t, iso: iso, exposureTargetOffset: offset)
                let dist = self.estimateDistanceMeters(from: device.lensPosition)
                // Estimate ambient scene CCT from device's measured chromaticity gains (clamped + ObjC-safe!)
                var cct = 5500.0
                let rawGains = device.deviceWhiteBalanceGains
                let maxGain = max(1.0, device.maxWhiteBalanceGain)
                let safeGains = AVCaptureDevice.WhiteBalanceGains(
                    redGain: min(maxGain, max(1.0, rawGains.redGain)),
                    greenGain: min(maxGain, max(1.0, rawGains.greenGain)),
                    blueGain: min(maxGain, max(1.0, rawGains.blueGain))
                )
                try? SafeObjC.execute {
                    let tempTint = device.temperatureAndTintValues(for: safeGains)
                    if tempTint.temperature.isFinite {
                        cct = max(2400.0, min(9500.0, Double(tempTint.temperature)))
                    }
                }

                let effectiveEV = self.lockedEV100 ?? ev
                let effectiveCCT = self.lockedSceneKelvin ?? cct
                let next = LiveMeterTelemetry(
                    ev100: effectiveEV,
                    aperturePhone: n,
                    shutterPhone: t,
                    isoPhone: iso,
                    estimatedDistanceM: dist,
                    sceneKelvin: effectiveCCT
                )
                let prev = self.lastTelemetry
                let changed = abs(next.ev100 - prev.ev100) > 0.05
                    || abs(next.estimatedDistanceM - prev.estimatedDistanceM) > 0.04
                    || abs(next.sceneKelvin - prev.sceneKelvin) > 65.0
                self.lastTelemetry = next
                if changed {
                    DispatchQueue.main.async {
                        self.telemetry = next
                    }
                }
            }
        }
    }

    private func estimateDistanceMeters(from lensPosition: Float) -> Double {
        let clamped = max(0.02, min(0.99, Double(lensPosition)))
        let dist = 0.28 / max(1.0 - clamped, 0.02)
        return min(15.0, max(0.28, dist))
    }

    // MARK: - Gyroscope Hand-Shake Integration for Slow Shutter Motion Blur

    private func beginGyroSampling() {
        gyroLock.lock()
        accumulatedGyro = .zero
        gyroLock.unlock()
        guard motionManager.isGyroAvailable else { return }
        motionManager.gyroUpdateInterval = 1.0 / 100.0
        motionManager.startGyroUpdates(to: OperationQueue()) { [weak self] data, _ in
            guard let self = self, let rate = data?.rotationRate else { return }
            self.gyroLock.lock()
            self.accumulatedGyro.x += Float(rate.y) * 0.01
            self.accumulatedGyro.y += Float(rate.x) * 0.01
            self.gyroLock.unlock()
        }
    }

    @discardableResult
    private func stopGyroSampling() -> SIMD2<Float> {
        motionManager.stopGyroUpdates()
        gyroLock.lock()
        let v = accumulatedGyro
        gyroLock.unlock()
        return v
    }

    // MARK: - Capture Latent Bayer RAW Exposure onto Active Roll

    public func captureLatentFrame(
        params: AnalogShotParams,
        store: FilmRollStore = .shared,
        completion: @escaping (Result<LatentFrame, Error>) -> Void
    ) {
        guard let roll = store.activeRoll(for: params.body) else {
            completion(.failure(NSError(domain: "com.khang.filmapp.analog", code: -2, userInfo: [NSLocalizedDescriptionKey: "No film roll loaded"])))
            return
        }

        DispatchQueue.main.async { self.isShooting = true; self.lastError = nil }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            defer { DispatchQueue.main.async { self.isShooting = false } }

            // Sample hand shake during slow shutters (>= 1/30s)
            var motionPx = SIMD2<Float>(0, 0)
            if params.shutterVirtualSeconds >= 1.0 / 30.0 {
                self.beginGyroSampling()
                Thread.sleep(forTimeInterval: min(params.shutterVirtualSeconds, 0.35))
                let radDelta = self.stopGyroSampling()
                // Convert angular hand-shake (rad) to pixels on 36mm gate for focal length f
                let pxPerRad = Float(params.lensSpec.focalLengthMM * (2000.0 / 36.0))
                motionPx = SIMD2<Float>(
                    max(-16, min(16, radDelta.x * pxPerRad)),
                    max(-16, min(16, radDelta.y * pxPerRad))
                )
            }

            let rawDir = store.rawDirectory(for: roll.id)
            let frameNum = params.multipleExposure ? max(1, roll.frames.count) : (roll.currentFrameIndex + 1)
            let snap = self.lastTelemetry
            let shotEV = snap.ev100
            let dStop = ExposureMath.deltaStop(
                ev100Scene: shotEV,
                filmISO: params.filmTrueISO,
                virtualAperture: params.apertureVirtual,
                virtualShutterSeconds: params.shutterVirtualSeconds
            )

            // If SLR lens cap was left on -> authentic black/unexposed frame (no DNG exposure!)
            if params.lensCapOn {
                let blankFrame = LatentFrame(
                    id: UUID().uuidString,
                    frameNumber: frameNum,
                    capturedAt: Date(),
                    rawFileNames: [],
                    depthFileName: nil,
                    cameraBody: params.body,
                    lensID: params.lensSpec.id,
                    focalLengthMM: params.actualFocalLengthMM,
                    apertureVirtual: params.apertureVirtual,
                    shutterVirtualSeconds: params.shutterVirtualSeconds,
                    dialISO: params.dialISO,
                    ev100Scene: shotEV,
                    deltaStop: -10.0,
                    sceneKelvin: params.sceneKelvin,
                    focusDistanceM: params.focusDistanceM,
                    measuredDistanceM: snap.estimatedDistanceM,
                    flashFired: false,
                    gyroMotionX: 0,
                    gyroMotionY: 0,
                    lensCapWasOn: true,
                    filmSlipped: roll.leaderSlipped,
                    dateBackStamp: params.dateBackStamp,
                    panoramaMask: params.panoramaMask,
                    backOpenedLightLeakEV: 0.0,
                    opticalFilterID: params.opticalFilterID,
                    meteringMode: params.meteringMode
                )
                DispatchQueue.main.async {
                    store.recordExposure(for: params.body, frame: blankFrame, multipleExposureActive: params.multipleExposure)
                    completion(.success(blankFrame))
                }
                return
            }

            // Red-eye reduction pre-flash pulse via hardware torch
            if params.useFlash && params.redEyePreFlash, let dev = self.currentDevice, dev.hasTorch {
                try? dev.lockForConfiguration()
                try? dev.setTorchModeOn(level: 0.8)
                dev.unlockForConfiguration()
                Thread.sleep(forTimeInterval: 0.14)
                try? dev.lockForConfiguration()
                dev.torchMode = .off
                dev.unlockForConfiguration()
                Thread.sleep(forTimeInterval: 0.10)
            }

            guard let bayerCode = self.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
            }) else {
                let err = NSError(domain: "com.khang.filmapp.analog", code: -3, userInfo: [NSLocalizedDescriptionKey: "Bayer RAW unavailable on \(self.activeLens.rawValue)"])
                DispatchQueue.main.async {
                    self.lastError = err.localizedDescription
                    completion(.failure(err))
                }
                return
            }

            // Capture Bayer RAW frame (plus optional extra burst frames for cropped lenses in future averaging)
            let sem = DispatchSemaphore(value: 0)
            var dngResult: Result<Data, Error> = .failure(NSError(domain: "com.khang.filmapp.analog", code: -4, userInfo: [NSLocalizedDescriptionKey: "RAW capture timeout"]))
            let delegate = RawBurstDelegate { res in
                dngResult = res
                sem.signal()
            }
            self.activeDelegate = delegate

            do {
                try SafeObjC.execute {
                    let settings = AVCapturePhotoSettings(rawPixelFormatType: bayerCode)
                    settings.photoQualityPrioritization = .speed
                    if params.useFlash && self.photoOutput.supportedFlashModes.contains(.on) {
                        settings.flashMode = .on
                    } else {
                        settings.flashMode = .off
                    }
                    self.photoOutput.capturePhoto(with: settings, delegate: delegate)
                }
                _ = sem.wait(timeout: .now() + 12.0)
                self.activeDelegate = nil

                let dngData = try dngResult.get()
                let fileName = String(format: "frame_%02d_%@.dng", frameNum, UUID().uuidString.prefix(6).description)
                try dngData.write(to: rawDir.appendingPathComponent(fileName), options: .atomic)

                // Compute flash fill boost if flash fired (inverse-square falloff with distance)
                var effectiveDelta = dStop
                if params.useFlash {
                    let dist = max(0.5, snap.estimatedDistanceM)
                    let gn = 12.0 * sqrt(params.filmTrueISO / 100.0)
                    let flashEVNeeded = log2((params.apertureVirtual * dist) / max(gn, 1.0)) * -2.0
                    effectiveDelta = max(dStop, min(0.4, flashEVNeeded))
                }

                let frame = LatentFrame(
                    id: UUID().uuidString,
                    frameNumber: frameNum,
                    capturedAt: Date(),
                    rawFileNames: [fileName],
                    depthFileName: nil,
                    cameraBody: params.body,
                    lensID: params.lensSpec.id,
                    focalLengthMM: params.actualFocalLengthMM,
                    apertureVirtual: params.apertureVirtual,
                    shutterVirtualSeconds: params.shutterVirtualSeconds,
                    dialISO: params.dialISO,
                    ev100Scene: shotEV,
                    deltaStop: effectiveDelta,
                    sceneKelvin: params.useFlash ? 5600.0 : snap.sceneKelvin,
                    focusDistanceM: params.focusDistanceM,
                    measuredDistanceM: snap.estimatedDistanceM,
                    flashFired: params.useFlash,
                    gyroMotionX: motionPx.x,
                    gyroMotionY: motionPx.y,
                    lensCapWasOn: false,
                    filmSlipped: roll.leaderSlipped,
                    dateBackStamp: params.dateBackStamp,
                    panoramaMask: params.panoramaMask,
                    backOpenedLightLeakEV: 0.0,
                    opticalFilterID: params.opticalFilterID,
                    meteringMode: params.meteringMode
                )

                DispatchQueue.main.async {
                    store.recordExposure(for: params.body, frame: frame, multipleExposureActive: params.multipleExposure)
                    completion(.success(frame))
                }
            } catch {
                self.activeDelegate = nil
                AppLogger.shared.error("AnalogCam", "Latent capture failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.lastError = error.localizedDescription
                    completion(.failure(error))
                }
            }
        }
    }
}
