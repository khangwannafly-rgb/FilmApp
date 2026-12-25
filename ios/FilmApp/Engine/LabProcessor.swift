import Combine
import CoreGraphics
import Foundation
import Metal
import Photos
import simd
import UIKit

// =============================================================================
// Phase 4: Lab Film Processor (Metal GPU Batch Developer, Contact Sheet,
// Negative Strip, 16-bit TIFF, JPEG & Photos Library Export)
// =============================================================================

public final class LabProcessor: ObservableObject {
    public static let shared = LabProcessor()

    @Published public private(set) var isProcessing: Bool = false
    @Published public private(set) var progressFraction: Double = 0.0
    @Published public private(set) var currentStatus: String = ""
    @Published public var lastError: String? = nil

    private let workQueue = DispatchQueue(label: "com.khang.filmapp.lab.processor", qos: .userInitiated)

    private init() {}

    public func developRollNow(
        roll: FilmRoll,
        store: FilmRollStore = .shared,
        library: FilmProfileLibrary = .shared,
        completion: @escaping (Result<Double, Error>) -> Void
    ) {
        guard let engine = MetalFilmEngine.shared else {
            let err = MetalEngineError.metalUnavailable
            DispatchQueue.main.async { self.lastError = err.localizedDescription }
            completion(.failure(err))
            return
        }
        guard let profile = library.profile(for: roll.filmID) else {
            let err = NSError(domain: "com.khang.filmapp.lab", code: -1, userInfo: [NSLocalizedDescriptionKey: "Film profile \(roll.filmID) not found"])
            DispatchQueue.main.async { self.lastError = err.localizedDescription }
            completion(.failure(err))
            return
        }

        DispatchQueue.main.async {
            self.isProcessing = true
            self.progressFraction = 0.0
            self.lastError = nil
            self.currentStatus = "Preparing \(roll.filmDisplayName)..."
        }

        workQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.currentStatus = ""
                }
            }

            let rawDir = store.rawDirectory(for: roll.id)
            let scansDir = store.scansDirectory(for: roll.id)
            let calOverride = store.calibrations[roll.filmID]

            var updatedFrames = roll.frames
            var thumbImages: [(Int, UIImage)] = []
            var totalMs: Double = 0.0

            do {
                for idx in updatedFrames.indices {
                    let frame = updatedFrames[idx]
                    DispatchQueue.main.async {
                        self.progressFraction = Double(idx) / Double(max(updatedFrames.count, 1))
                        self.currentStatus = "Developing frame \(idx + 1)/\(updatedFrames.count)..."
                    }

                    let lensSpec = VirtualLensSpec.find(by: frame.lensID)
                    var req = MetalDevelopRequest(profile: profile)
                    req.sceneKelvin = frame.sceneKelvin
                    req.deltaStops = frame.deltaStop
                    req.shutterVirtualSeconds = frame.shutterVirtualSeconds
                    req.apertureVirtual = frame.apertureVirtual
                    req.focusDistanceM = frame.focusDistanceM
                    req.lensSpec = lensSpec
                    req.enableOptics = !frame.lensCapWasOn
                    req.enableHalation = true
                    req.enableGrain = true
                    req.grainSeed = UInt32(truncatingIfNeeded: frame.id.hashValue & 0x7FFF_FFFF)
                    req.processMode = roll.processMode
                    req.outputMode = roll.outputMode
                    req.bwContrastGrade = roll.bwContrastGrade
                    req.backOpenedLightLeakEV = frame.backOpenedLightLeakEV
                    req.gyroMotionPx = SIMD2<Float>(frame.gyroMotionX, frame.gyroMotionY)
                    req.dateBackStamp = frame.dateBackStamp
                    req.panoramaMask = frame.panoramaMask
                    req.calibration = calOverride

                    let inTex: MTLTexture
                    var extraTex: MTLTexture? = nil

                    if frame.lensCapWasOn || frame.rawFileNames.isEmpty {
                        // Authentic black unexposed frame (lens cap left on!)
                        let blackRGBA = [Float](repeating: 0.0, count: 600 * 400 * 4)
                        inTex = try engine.makeLinearFloatTexture(width: 600, height: 400, rgbaFloats: blackRGBA)
                    } else {
                        let firstURL = rawDir.appendingPathComponent(frame.rawFileNames[0])
                        let crop = lensSpec?.cropZoomFactor ?? 1.0
                        inTex = try engine.loadLinearTextureFromDNG(url: firstURL, cropZoomFactor: crop, maxDimension: 3000)
                        if frame.rawFileNames.count > 1 {
                            let secondURL = rawDir.appendingPathComponent(frame.rawFileNames[1])
                            extraTex = try? engine.loadLinearTextureFromDNG(url: secondURL, cropZoomFactor: crop, maxDimension: 3000)
                        }
                    }

                    // 1. Develop positive print / scan (JPEG + 16-bit TIFF)
                    let posOut = try engine.developTexture(
                        inputTexture: inTex,
                        extraTexture: extraTex,
                        request: req,
                        tileSize: 512,
                        exportJPEG: true,
                        exportTIFF16: true
                    )
                    totalMs += posOut.elapsedMilliseconds

                    let jpgName = String(format: "frame_%02d_scan.jpg", frame.frameNumber)
                    let tifName = String(format: "frame_%02d_scan16.tiff", frame.frameNumber)
                    if let jpg = posOut.jpegData {
                        try jpg.write(to: scansDir.appendingPathComponent(jpgName), options: .atomic)
                        if let uiImg = UIImage(data: jpg) {
                            thumbImages.append((frame.frameNumber, uiImg))
                        }
                    }
                    if let tif = posOut.tiff16Data {
                        try tif.write(to: scansDir.appendingPathComponent(tifName), options: .atomic)
                    }

                    // 2. Render Negative Strip view (downsampled fast pass)
                    var negReq = req
                    negReq.renderNegativeStrip = true
                    negReq.enableGrain = false
                    negReq.dateBackStamp = nil
                    let negOut = try engine.developTexture(
                        inputTexture: inTex,
                        extraTexture: extraTex,
                        request: negReq,
                        tileSize: 512,
                        exportJPEG: true,
                        exportTIFF16: false
                    )
                    let negName = String(format: "frame_%02d_negative.jpg", frame.frameNumber)
                    if let negJpg = negOut.jpegData {
                        try negJpg.write(to: scansDir.appendingPathComponent(negName), options: .atomic)
                    }

                    updatedFrames[idx].developedJPEGName = jpgName
                    updatedFrames[idx].developedTIFFName = tifName
                    updatedFrames[idx].developedNegativeName = negName
                    updatedFrames[idx].developDurationMs = posOut.elapsedMilliseconds
                }

                // 3. Render authentic darkroom Contact Sheet (6 columns x N rows)
                var contactName: String? = nil
                if let sheetData = Self.renderContactSheet(roll: roll, frames: thumbImages) {
                    let name = "contact_sheet.jpg"
                    try sheetData.write(to: scansDir.appendingPathComponent(name), options: .atomic)
                    contactName = name
                }

                let avgMs = updatedFrames.isEmpty ? 0.0 : (totalMs / Double(updatedFrames.count))
                DispatchQueue.main.async {
                    self.progressFraction = 1.0
                    store.markRollDeveloped(rollID: roll.id, updatedFrames: updatedFrames, contactSheetFileName: contactName)
                    AppLogger.shared.info("Lab", "Developed \(roll.id): \(updatedFrames.count) frames, avg \(String(format: "%.1f", avgMs)) ms/frame on GPU")
                    completion(.success(avgMs))
                }
            } catch {
                AppLogger.shared.error("Lab", "Develop failed: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.lastError = error.localizedDescription
                    completion(.failure(error))
                }
            }
        }
    }

    public static func renderContactSheet(roll: FilmRoll, frames: [(Int, UIImage)]) -> Data? {
        guard !frames.isEmpty else { return nil }
        let cols = 6
        let rows = max(1, (frames.count + cols - 1) / cols)
        let cellW: CGFloat = 300
        let cellH: CGFloat = 200
        let pad: CGFloat = 28
        let headerH: CGFloat = 90
        let sheetW = CGFloat(cols) * (cellW + pad) + pad
        let sheetH = headerH + CGFloat(rows) * (cellH + pad + 26) + pad

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: sheetW, height: sheetH))
        let img = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 28, weight: .bold),
                .foregroundColor: UIColor.systemOrange
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular),
                .foregroundColor: UIColor.lightGray
            ]
            let header = "\(roll.filmDisplayName.uppercased())  •  ISO \(Int(roll.isoTrue))  •  \(roll.processMode.label.uppercased())"
            (header as NSString).draw(at: CGPoint(x: pad, y: 20), withAttributes: titleAttrs)
            let sub = "ROLL \(roll.id)  |  \(frames.count) FRAMES  |  OUTPUT: \(roll.outputMode.rawValue.uppercased())"
            (sub as NSString).draw(at: CGPoint(x: pad, y: 56), withAttributes: subAttrs)

            let numAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 14, weight: .bold),
                .foregroundColor: UIColor.systemYellow
            ]
            for (i, pair) in frames.enumerated() {
                let c = i % cols
                let r = i / cols
                let x = pad + CGFloat(c) * (cellW + pad)
                let y = headerH + CGFloat(r) * (cellH + pad + 26)
                let frameRect = CGRect(x: x, y: y, width: cellW, height: cellH)
                pair.1.draw(in: frameRect)
                UIColor(white: 0.25, alpha: 1).setStroke()
                ctx.stroke(frameRect)
                let label = String(format: "%02dA", pair.0)
                (label as NSString).draw(at: CGPoint(x: x + 4, y: y + cellH + 5), withAttributes: numAttrs)
            }
        }
        return img.jpegData(compressionQuality: 0.92)
    }

    public static func saveImageToPhotosLibrary(fileURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "com.khang.filmapp.photos", code: -1, userInfo: [NSLocalizedDescriptionKey: "Photo Library write permission denied."])))
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: fileURL, options: nil)
            }) { ok, err in
                DispatchQueue.main.async {
                    if ok {
                        completion(.success(()))
                    } else {
                        completion(.failure(err ?? NSError(domain: "com.khang.filmapp.photos", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed saving photo."])))
                    }
                }
            }
        }
    }
}
