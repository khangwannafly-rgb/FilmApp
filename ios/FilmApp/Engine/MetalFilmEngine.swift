import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Metal
import QuartzCore
import simd
import UIKit

// =============================================================================
// Tiled Metal Film Engine (FP16/FP32 Linear GPU Pipeline + Self-Test + 16-bit TIFF)
// =============================================================================

/// Exact 16-byte-aligned mirror of FilmUniforms in FilmPipelineShaders.metal.
struct FilmUniformsGPU {
    var wbRow0 = SIMD4<Float>(1, 0, 0, 0)
    var wbRow1 = SIMD4<Float>(0, 1, 0, 0)
    var wbRow2 = SIMD4<Float>(0, 0, 1, 0)

    var opticsA = SIMD4<Float>(0, 0, 0, 50)
    var opticsB = SIMD4<Float>(2.8, 2.0, 0, 0)
    var flagsA = SIMD4<Int32>(0, 0, 1, 1)

    var exposureAndLeak = SIMD4<Float>(1, 1, 1, 0)
    var extraExposureGain = SIMD4<Float>(1, 1, 1, 0)

    var halationParams = SIMD4<Float>(1, 0.28, 0.05, 0)

    var specRow0 = SIMD4<Float>(1, 0, 0, 0)
    var specRow1 = SIMD4<Float>(0, 1, 0, 0)
    var specRow2 = SIMD4<Float>(0, 0, 1, 0)

    var curveBounds = SIMD4<Float>(-1.44, -3.3, 0.7, 0)
    var flagsB = SIMD4<Int32>(0, 0, 0, 1024)

    var dirRow0 = SIMD4<Float>(1, 0, 0, 0)
    var dirRow1 = SIMD4<Float>(0, 1, 0, 0)
    var dirRow2 = SIMD4<Float>(0, 0, 1, 0)

    var dRefRGB = SIMD4<Float>(0.85, 1.35, 1.75, 0)
    var dMinRGB = SIMD4<Float>(0.2, 0.5, 0.8, 0)

    var grainSigmaAndNorm = SIMD4<Float>(0.015, 0.016, 0.019, 1.0)
    var grainAndOutputParams = SIMD4<Float>(0.5, 0.45, 2.5, 0.0)

    var seedsAndFullSize = SIMD4<UInt32>(42, 59, 1000, 667)
    var tileOffset = SIMD4<UInt32>(0, 0, 0, 0)

    var calBiasEV = SIMD4<Float>(0, 0, 0, 0)
    var calContrast = SIMD4<Float>(1, 1, 1, 0)
    var calRow0 = SIMD4<Float>(1, 0, 0, 0)
    var calRow1 = SIMD4<Float>(0, 1, 0, 0)
    var calRow2 = SIMD4<Float>(0, 0, 1, 0)

    var opticsC = SIMD4<Float>(0, 0, 0, 0)
    var opticsD = SIMD4<Float>(0, 0, 0, 7)
}

struct BlurParamsGPU {
    var params = SIMD4<Float>(0, 0, 0, 0)
}

public struct MetalDevelopRequest {
    public var profile: FilmProfile
    public var sceneKelvin: Double = 5500.0
    public var deltaStops: Double = 0.0
    public var shutterVirtualSeconds: Double = 1.0 / 125.0
    public var apertureVirtual: Double = 2.8
    public var focusDistanceM: Double = 2.0
    public var focalLengthOverrideMM: Double? = nil
    public var lensSpec: VirtualLensSpec? = nil
    public var opticalFilter: OpticalFilterSpec? = nil
    public var enableOptics: Bool = true
    public var enableHalation: Bool = true
    public var enableGrain: Bool = true
    public var grainSeed: UInt32 = 42
    public var processMode: LabProcessMode = .normal
    public var outputMode: LabOutputMode = .print
    public var renderNegativeStrip: Bool = false
    public var bwContrastGrade: Double = 2.5
    public var printExposureBias: Double = 0.0
    public var backOpenedLightLeakEV: Double = 0.0
    public var gyroMotionPx: SIMD2<Float> = .zero
    public var underexposureKStops: Double = 0.0
    public var dateBackStamp: String? = nil
    public var panoramaMask: Bool = false
    public var calibration: FilmCalibrationOverride? = nil

    public init(profile: FilmProfile) {
        self.profile = profile
    }
}

public struct MetalDevelopOutput {
    public let width: Int
    public let height: Int
    public let srgbFloatRGBA: [Float]
    public let elapsedMilliseconds: Double
    public let jpegData: Data?
    public let tiff16Data: Data?
}

public struct SelfTestCaseResult: Identifiable {
    public let id = UUID()
    public let filmID: String
    public let outputMode: String
    public let deltaStops: Double
    public let maxDensityError: Float
    public let maxSRGBError: Float
    public let meanSRGBError: Float
    public let passed: Bool
}

public struct SelfTestReport {
    public let timestamp: Date
    public let gpuName: String
    public let totalCases: Int
    public let passedCases: Int
    public let maxDensityError: Float
    public let maxSRGBError: Float
    public let elapsedMs: Double
    public let results: [SelfTestCaseResult]

    public var allPassed: Bool { totalCases > 0 && passedCases == totalCases }
}

public enum MetalEngineError: LocalizedError {
    case metalUnavailable
    case shaderMissing(String)
    case rawDecodeFailed(String)
    case textureCreationFailed

    public var errorDescription: String? {
        switch self {
        case .metalUnavailable: return "Metal GPU device is unavailable."
        case .shaderMissing(let name): return "Failed loading Metal kernel function '\(name)'."
        case .rawDecodeFailed(let msg): return "RAW DNG linear decode failed: \(msg)"
        case .textureCreationFailed: return "Failed allocating Metal texture."
        }
    }
}

public final class MetalFilmEngine {
    public static let shared: MetalFilmEngine? = try? MetalFilmEngine()

    public let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext

    private let pipe234: MTLComputePipelineState
    private let pipeHalExtract: MTLComputePipelineState
    private let pipeBlur: MTLComputePipelineState
    private let pipe56: MTLComputePipelineState
    private let pipeNoise: MTLComputePipelineState
    private let pipe78: MTLComputePipelineState

    private struct CachedCurveBuffers {
        let bufR: MTLBuffer
        let bufG: MTLBuffer
        let bufB: MTLBuffer
        let logHMin: Double
        let logHMax: Double
        let dRef: SIMD3<Float>
    }
    private var curveBufferCache: [String: CachedCurveBuffers] = [:]
    private let cacheLock = NSLock()
    private static let thumbnailCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    public init() throws {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = dev.makeDefaultLibrary() else {
            throw MetalEngineError.metalUnavailable
        }
        self.device = dev
        self.commandQueue = queue
        self.ciContext = CIContext(mtlDevice: dev, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        ])

        func makePipe(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else {
                throw MetalEngineError.shaderMissing(name)
            }
            return try dev.makeComputePipelineState(function: fn)
        }

        self.pipe234 = try makePipe("stage234_wb_optics_exposure")
        self.pipeHalExtract = try makePipe("stage5_halation_extract")
        self.pipeBlur = try makePipe("separable_gaussian_blur")
        self.pipe56 = try makePipe("stage56_halation_spectral_emulsion")
        self.pipeNoise = try makePipe("stage7_grain_white_noise")
        self.pipe78 = try makePipe("stage78_grain_and_output")
    }

    // MARK: - Stage 1: Linear Bayer RAW DNG Decode via CIRAWFilter (Zero Computational Boost)

    public func loadLinearTextureFromDNG(
        url: URL,
        underexposureKStops: Double = 0.0,
        cropZoomFactor: Double = 1.0,
        maxDimension: Int = 4032
    ) throws -> MTLTexture {
        guard let rawFilter = CIRAWFilter(imageURL: url) else {
            throw MetalEngineError.rawDecodeFailed("CIRAWFilter returned nil for \(url.lastPathComponent)")
        }
        // Strictly linear, disable Apple tone boost, sharpening, and denoising (SPEC Section 7)
        rawFilter.boostAmount = 0.0
        rawFilter.boostShadowAmount = 0.0
        rawFilter.luminanceNoiseReductionAmount = 0.0
        rawFilter.colorNoiseReductionAmount = 0.0
        rawFilter.sharpnessAmount = 0.0
        rawFilter.isGamutMappingEnabled = false
        rawFilter.exposure = Float(underexposureKStops)

        guard var ciImage = rawFilter.outputImage else {
            throw MetalEngineError.rawDecodeFailed("CIRAWFilter.outputImage returned nil")
        }

        // Optical center crop for interchangeable lenses (e.g. 35mm/50mm from 26mm Wide, 85mm/135mm from 77mm Tele)
        if cropZoomFactor > 1.01 {
            let ext = ciImage.extent
            let newW = ext.width / CGFloat(cropZoomFactor)
            let newH = ext.height / CGFloat(cropZoomFactor)
            let cropRect = CGRect(
                x: ext.midX - newW * 0.5,
                y: ext.midY - newH * 0.5,
                width: newW,
                height: newH
            ).integral
            ciImage = ciImage.cropped(to: cropRect)
                .transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))
        }

        // Normalize to 3:2 (36x24mm) aspect ratio frame
        let ext = ciImage.extent
        let targetAspect: CGFloat = 3.0 / 2.0
        let currentAspect = ext.width / max(ext.height, 1)
        if abs(currentAspect - targetAspect) > 0.03 {
            let cropW = currentAspect > targetAspect ? ext.height * targetAspect : ext.width
            let cropH = currentAspect > targetAspect ? ext.height : ext.width / targetAspect
            let rect32 = CGRect(x: ext.midX - cropW * 0.5, y: ext.midY - cropH * 0.5, width: cropW, height: cropH).integral
            ciImage = ciImage.cropped(to: rect32)
                .transformed(by: CGAffineTransform(translationX: -rect32.origin.x, y: -rect32.origin.y))
        }

        // Cap dimension if requested (e.g., fast contact-sheet thumbnail)
        let curExt = ciImage.extent
        let maxSide = max(curExt.width, curExt.height)
        if maxSide > CGFloat(maxDimension) {
            let s = CGFloat(maxDimension) / maxSide
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: s, y: s))
        }

        let finalRect = ciImage.extent.integral
        let w = max(1, Int(finalRect.width))
        let h = max(1, Int(finalRect.height))
        let tex = try makeTexture(width: w, height: h, pixelFormat: .rgba16Float, usage: [.shaderRead, .shaderWrite])

        let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        ciContext.render(
            ciImage,
            to: tex,
            commandBuffer: nil,
            bounds: finalRect,
            colorSpace: colorSpace
        )
        return tex
    }

    public func makeLinearFloatTexture(width: Int, height: Int, rgbaFloats: [Float]) throws -> MTLTexture {
        let tex = try makeTexture(width: width, height: height, pixelFormat: .rgba32Float, usage: [.shaderRead, .shaderWrite])
        rgbaFloats.withUnsafeBytes { rawBuf in
            tex.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: rawBuf.baseAddress!,
                bytesPerRow: width * 4 * MemoryLayout<Float>.stride
            )
        }
        return tex
    }

    // MARK: - Tiled Full-Frame GPU Develop (Optimized 1024px FP16 Tiles + Texture Reuse + Cached LUTs)

    private func cachedCurveBuffers(profile: FilmProfile, processMode: LabProcessMode) -> CachedCurveBuffers {
        let key = "\(profile.id)_\(processMode.rawValue)"
        cacheLock.lock()
        if let existing = curveBufferCache[key] {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        let (curveR, curveG, curveB, logHMin, logHMax, dRef) = buildCurveLUTs(
            profile: profile,
            processMode: processMode,
            lutSize: 1024
        )
        let entry = CachedCurveBuffers(
            bufR: device.makeBuffer(bytes: curveR, length: curveR.count * MemoryLayout<Float>.stride, options: .storageModeShared)!,
            bufG: device.makeBuffer(bytes: curveG, length: curveG.count * MemoryLayout<Float>.stride, options: .storageModeShared)!,
            bufB: device.makeBuffer(bytes: curveB, length: curveB.count * MemoryLayout<Float>.stride, options: .storageModeShared)!,
            logHMin: logHMin,
            logHMax: logHMax,
            dRef: dRef
        )
        cacheLock.lock()
        curveBufferCache[key] = entry
        cacheLock.unlock()
        return entry
    }

    public func developTexture(
        inputTexture: MTLTexture,
        extraTexture: MTLTexture? = nil,
        request: MetalDevelopRequest,
        tileSize: Int = 1024,
        exportJPEG: Bool = true,
        exportTIFF16: Bool = false
    ) throws -> MetalDevelopOutput {
        let t0 = CACurrentMediaTime()
        let fullW = inputTexture.width
        let fullH = inputTexture.height
        let curves = cachedCurveBuffers(profile: request.profile, processMode: request.processMode)

        let baseUniforms = buildUniforms(
            request: request,
            fullW: fullW,
            fullH: fullH,
            logHMin: curves.logHMin,
            logHMax: curves.logHMax,
            dRef: curves.dRef,
            hasExtra: extraTexture != nil
        )

        let pxPerMM = Double(fullW) / 36.0
        let halSigmaPx = Float(max(0.5, request.profile.halation.radius_mm_36x24 * pxPerMM))
        let halRadiusPx = request.enableHalation ? min(24, Int(round(halSigmaPx * 2.5))) : 0
        let grainSigmaPx = baseUniforms.grainAndOutputParams.x
        let grainRadiusPx = (request.enableGrain && grainSigmaPx > 0.15) ? min(10, Int(round(grainSigmaPx * 3.0))) : 0
        let halo = max(halRadiusPx, grainRadiusPx)

        var outputRGBA = [Float](repeating: 0, count: fullW * fullH * 4)
        let dummyExtra = extraTexture ?? inputTexture

        // Reuse scratch tile textures per (padW, padH) to avoid allocating hundreds of MTLTextures per roll
        var scratchPool: [String: MTLTexture] = [:]
        func pooledTex(_ tag: String, w: Int, h: Int, format: MTLPixelFormat) throws -> MTLTexture {
            let key = "\(tag)_\(w)x\(h)"
            if let existing = scratchPool[key] { return existing }
            let created = try makeTexture(width: w, height: h, pixelFormat: format, usage: [.shaderRead, .shaderWrite])
            scratchPool[key] = created
            return created
        }

        var tilePixels = [Float]()

        // Process in bounded 1024x1024 FP16/FP32 tiles (~32MB peak RAM on iPhone 13 Pro)
        for tileY in stride(from: 0, to: fullH, by: tileSize) {
            for tileX in stride(from: 0, to: fullW, by: tileSize) {
                let validW = min(tileSize, fullW - tileX)
                let validH = min(tileSize, fullH - tileY)

                let padX0 = max(0, tileX - halo)
                let padY0 = max(0, tileY - halo)
                let padX1 = min(fullW, tileX + validW + halo)
                let padY1 = min(fullH, tileY + validH + halo)
                let padW = padX1 - padX0
                let padH = padY1 - padY0

                var u = baseUniforms
                u.tileOffset = SIMD4<UInt32>(UInt32(padX0), UInt32(padY0), 0, 0)

                // Linear FP16 intermediate textures cut GPU memory bandwidth in half on Apple Silicon A15!
                let exposedTex = try pooledTex("exp", w: padW, h: padH, format: .rgba16Float)
                let densityTex = try pooledTex("den", w: padW, h: padH, format: .rgba16Float)
                let outTileTex = try pooledTex("out", w: padW, h: padH, format: .rgba32Float)

                let halA = (request.enableHalation && halRadiusPx > 0) ? try pooledTex("halA", w: padW, h: padH, format: .rgba16Float) : exposedTex
                let halB = (request.enableHalation && halRadiusPx > 0) ? try pooledTex("halB", w: padW, h: padH, format: .rgba16Float) : exposedTex
                let noiseA = request.enableGrain ? try pooledTex("nA", w: padW, h: padH, format: .rgba16Float) : densityTex
                let noiseB = (request.enableGrain && grainRadiusPx > 0) ? try pooledTex("nB", w: padW, h: padH, format: .rgba16Float) : densityTex

                guard let cmd = commandQueue.makeCommandBuffer() else {
                    throw MetalEngineError.textureCreationFailed
                }

                // Stage 2, 3, 4
                dispatch(pipe234, cmd: cmd, w: padW, h: padH) { enc in
                    enc.setTexture(inputTexture, index: 0)
                    enc.setTexture(dummyExtra, index: 1)
                    enc.setTexture(exposedTex, index: 2)
                    enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
                }

                // Stage 5: Halation extract + separable blur
                if request.enableHalation && halRadiusPx > 0 {
                    dispatch(pipeHalExtract, cmd: cmd, w: padW, h: padH) { enc in
                        enc.setTexture(exposedTex, index: 0)
                        enc.setTexture(halA, index: 1)
                    }
                    var bpH = BlurParamsGPU(params: SIMD4<Float>(halSigmaPx, Float(halRadiusPx), 1, 0))
                    var bpV = BlurParamsGPU(params: SIMD4<Float>(halSigmaPx, Float(halRadiusPx), 0, 0))
                    dispatch(pipeBlur, cmd: cmd, w: padW, h: padH) { enc in
                        enc.setTexture(halA, index: 0)
                        enc.setTexture(halB, index: 1)
                        enc.setBytes(&bpH, length: MemoryLayout<BlurParamsGPU>.stride, index: 0)
                    }
                    dispatch(pipeBlur, cmd: cmd, w: padW, h: padH) { enc in
                        enc.setTexture(halB, index: 0)
                        enc.setTexture(halA, index: 1)
                        enc.setBytes(&bpV, length: MemoryLayout<BlurParamsGPU>.stride, index: 0)
                    }
                }

                // Stage 5 apply + Stage 6 spectral / H&D / DIR
                dispatch(pipe56, cmd: cmd, w: padW, h: padH) { enc in
                    enc.setTexture(exposedTex, index: 0)
                    enc.setTexture(halA, index: 1)
                    enc.setTexture(densityTex, index: 2)
                    enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
                    enc.setBuffer(curves.bufR, offset: 0, index: 1)
                    enc.setBuffer(curves.bufG, offset: 0, index: 2)
                    enc.setBuffer(curves.bufB, offset: 0, index: 3)
                }

                // Stage 7: White noise + 36x24mm physical clump Gaussian filter
                if request.enableGrain {
                    dispatch(pipeNoise, cmd: cmd, w: padW, h: padH) { enc in
                        enc.setTexture(noiseA, index: 0)
                        enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
                    }
                    if grainRadiusPx > 0 {
                        var gpH = BlurParamsGPU(params: SIMD4<Float>(grainSigmaPx, Float(grainRadiusPx), 1, 0))
                        var gpV = BlurParamsGPU(params: SIMD4<Float>(grainSigmaPx, Float(grainRadiusPx), 0, 0))
                        dispatch(pipeBlur, cmd: cmd, w: padW, h: padH) { enc in
                            enc.setTexture(noiseA, index: 0)
                            enc.setTexture(noiseB, index: 1)
                            enc.setBytes(&gpH, length: MemoryLayout<BlurParamsGPU>.stride, index: 0)
                        }
                        dispatch(pipeBlur, cmd: cmd, w: padW, h: padH) { enc in
                            enc.setTexture(noiseB, index: 0)
                            enc.setTexture(noiseA, index: 1)
                            enc.setBytes(&gpV, length: MemoryLayout<BlurParamsGPU>.stride, index: 0)
                        }
                    }
                }

                // Stage 7 apply + Stage 8 print / scan / slide
                dispatch(pipe78, cmd: cmd, w: padW, h: padH) { enc in
                    enc.setTexture(densityTex, index: 0)
                    enc.setTexture(noiseA, index: 1)
                    enc.setTexture(outTileTex, index: 2)
                    enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
                }

                cmd.commit()
                cmd.waitUntilCompleted()

                // Copy interior (non-halo) tile pixels via fast raw pointer memcpy
                let innerX = tileX - padX0
                let innerY = tileY - padY0
                let neededFloats = validW * validH * 4
                if tilePixels.count < neededFloats {
                    tilePixels = [Float](repeating: 0, count: neededFloats)
                }
                outTileTex.getBytes(
                    &tilePixels,
                    bytesPerRow: validW * 4 * MemoryLayout<Float>.stride,
                    from: MTLRegionMake2D(innerX, innerY, validW, validH),
                    mipmapLevel: 0
                )
                let rowFloats = validW * 4
                outputRGBA.withUnsafeMutableBufferPointer { dstBuf in
                    tilePixels.withUnsafeBufferPointer { srcBuf in
                        guard let dstBase = dstBuf.baseAddress, let srcBase = srcBuf.baseAddress else { return }
                        for row in 0..<validH {
                            let srcPtr = srcBase.advanced(by: row * rowFloats)
                            let dstPtr = dstBase.advanced(by: ((tileY + row) * fullW + tileX) * 4)
                            dstPtr.update(from: srcPtr, count: rowFloats)
                        }
                    }
                }
            }
        }

        // Optional PnS Panorama mask (crops/bars top & bottom 13x36mm ratio) & 7-segment orange Date Back imprint!
        if request.panoramaMask {
            applyPanoramaMask(rgba: &outputRGBA, width: fullW, height: fullH)
        }
        if let stamp = request.dateBackStamp, !stamp.isEmpty {
            applySevenSegmentDateBack(rgba: &outputRGBA, width: fullW, height: fullH, text: stamp)
        }

        let elapsedMs = (CACurrentMediaTime() - t0) * 1000.0
        let jpegData = exportJPEG ? Self.encodeJPEG(rgbaFloats: outputRGBA, width: fullW, height: fullH) : nil
        let tiff16Data = exportTIFF16 ? Self.encodeTIFF16RGB(rgbaFloats: outputRGBA, width: fullW, height: fullH) : nil

        return MetalDevelopOutput(
            width: fullW,
            height: fullH,
            srgbFloatRGBA: outputRGBA,
            elapsedMilliseconds: elapsedMs,
            jpegData: jpegData,
            tiff16Data: tiff16Data
        )
    }

    // MARK: - Metal vs Python Golden Reference Self-Test (SPEC Section 10)

    private struct GoldenPatch: Codable {
        let name: String
        let input_linear_rgb: [Float]
        let expected_density_rgb: [Float]
        let expected_srgb: [Float]
    }
    private struct GoldenCase: Codable {
        let film_id: String
        let output_mode: String
        let delta_stops: Double
        let patches: [GoldenPatch]
    }
    private struct GoldenFile: Codable {
        let cases: [GoldenCase]
    }

    public func runGoldenSelfTest(bundle: Bundle = .main, library: FilmProfileLibrary = .shared) throws -> SelfTestReport {
        let t0 = CACurrentMediaTime()
        guard let url = bundle.url(forResource: "golden_reference_phase1", withExtension: "json", subdirectory: "tests")
            ?? bundle.url(forResource: "golden_reference_phase1", withExtension: "json") else {
            throw MetalEngineError.rawDecodeFailed("golden_reference_phase1.json not found in app bundle")
        }
        let golden = try JSONDecoder().decode(GoldenFile.self, from: Data(contentsOf: url))

        var caseResults: [SelfTestCaseResult] = []
        var globalMaxD: Float = 0
        var globalMaxS: Float = 0

        for gc in golden.cases {
            guard let profile = library.profile(for: gc.film_id) else { continue }
            let n = gc.patches.count
            var inRGBA = [Float](repeating: 1.0, count: n * 4)
            for i in 0..<n {
                inRGBA[i * 4 + 0] = gc.patches[i].input_linear_rgb[0]
                inRGBA[i * 4 + 1] = gc.patches[i].input_linear_rgb[1]
                inRGBA[i * 4 + 2] = gc.patches[i].input_linear_rgb[2]
                inRGBA[i * 4 + 3] = 1.0
            }

            let inTex = try makeLinearFloatTexture(width: n, height: 1, rgbaFloats: inRGBA)
            let outMode = LabOutputMode(rawValue: gc.output_mode) ?? .print

            var req = MetalDevelopRequest(profile: profile)
            req.deltaStops = gc.delta_stops
            req.enableOptics = false
            req.enableHalation = false
            req.enableGrain = false
            req.outputMode = outMode

            let (curveR, curveG, curveB, logHMin, logHMax, dRef) = buildCurveLUTs(profile: profile, processMode: .normal, lutSize: 1024)
            let bufR = device.makeBuffer(bytes: curveR, length: curveR.count * MemoryLayout<Float>.stride, options: .storageModeShared)!
            let bufG = device.makeBuffer(bytes: curveG, length: curveG.count * MemoryLayout<Float>.stride, options: .storageModeShared)!
            let bufB = device.makeBuffer(bytes: curveB, length: curveB.count * MemoryLayout<Float>.stride, options: .storageModeShared)!

            var u = buildUniforms(request: req, fullW: n, fullH: 1, logHMin: logHMin, logHMax: logHMax, dRef: dRef, hasExtra: false)
            let exposedTex = try makeTexture(width: n, height: 1, pixelFormat: .rgba32Float, usage: [.shaderRead, .shaderWrite])
            let densityTex = try makeTexture(width: n, height: 1, pixelFormat: .rgba32Float, usage: [.shaderRead, .shaderWrite])
            let outTex = try makeTexture(width: n, height: 1, pixelFormat: .rgba32Float, usage: [.shaderRead, .shaderWrite])

            guard let cmd = commandQueue.makeCommandBuffer() else { throw MetalEngineError.textureCreationFailed }
            dispatch(pipe234, cmd: cmd, w: n, h: 1) { enc in
                enc.setTexture(inTex, index: 0)
                enc.setTexture(inTex, index: 1)
                enc.setTexture(exposedTex, index: 2)
                enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
            }
            dispatch(pipe56, cmd: cmd, w: n, h: 1) { enc in
                enc.setTexture(exposedTex, index: 0)
                enc.setTexture(exposedTex, index: 1)
                enc.setTexture(densityTex, index: 2)
                enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
                enc.setBuffer(bufR, offset: 0, index: 1)
                enc.setBuffer(bufG, offset: 0, index: 2)
                enc.setBuffer(bufB, offset: 0, index: 3)
            }
            dispatch(pipe78, cmd: cmd, w: n, h: 1) { enc in
                enc.setTexture(densityTex, index: 0)
                enc.setTexture(densityTex, index: 1)
                enc.setTexture(outTex, index: 2)
                enc.setBytes(&u, length: MemoryLayout<FilmUniformsGPU>.stride, index: 0)
            }
            cmd.commit()
            cmd.waitUntilCompleted()

            var gpuDensity = [Float](repeating: 0, count: n * 4)
            var gpuSRGB = [Float](repeating: 0, count: n * 4)
            densityTex.getBytes(&gpuDensity, bytesPerRow: n * 16, from: MTLRegionMake2D(0, 0, n, 1), mipmapLevel: 0)
            outTex.getBytes(&gpuSRGB, bytesPerRow: n * 16, from: MTLRegionMake2D(0, 0, n, 1), mipmapLevel: 0)

            var maxD: Float = 0
            var maxS: Float = 0
            var sumS: Float = 0
            for i in 0..<n {
                for c in 0..<3 {
                    let dd = abs(gpuDensity[i * 4 + c] - gc.patches[i].expected_density_rgb[c])
                    let ds = abs(gpuSRGB[i * 4 + c] - gc.patches[i].expected_srgb[c])
                    maxD = max(maxD, dd)
                    maxS = max(maxS, ds)
                    sumS += ds
                }
            }
            globalMaxD = max(globalMaxD, maxD)
            globalMaxS = max(globalMaxS, maxS)
            let meanS = sumS / Float(n * 3)
            let passed = (maxD < 0.015) && (maxS < 0.015)
            caseResults.append(SelfTestCaseResult(
                filmID: gc.film_id,
                outputMode: gc.output_mode,
                deltaStops: gc.delta_stops,
                maxDensityError: maxD,
                maxSRGBError: maxS,
                meanSRGBError: meanS,
                passed: passed
            ))
        }

        let elapsed = (CACurrentMediaTime() - t0) * 1000.0
        return SelfTestReport(
            timestamp: Date(),
            gpuName: device.name,
            totalCases: caseResults.count,
            passedCases: caseResults.filter(\.passed).count,
            maxDensityError: globalMaxD,
            maxSRGBError: globalMaxS,
            elapsedMs: elapsed,
            results: caseResults
        )
    }

    // MARK: - Internal Helpers (Uniforms, Curves, Dispatch, Image Encoders, Date Back)

    private func buildCurveLUTs(
        profile: FilmProfile,
        processMode: LabProcessMode,
        lutSize: Int
    ) -> ([Float], [Float], [Float], Double, Double, SIMD3<Float>) {
        let cc = profile.characteristic_curve
        let modeCfg = profile.push_pull.modes[processMode.rawValue] ?? profile.push_pull.modes["normal"]
        let baseLogH = cc.logH
        let logHMin = baseLogH.first ?? -3.3
        let logHMax = baseLogH.last ?? 0.7

        if profile.isBW {
            let devKey = modeCfg?.d76_curve_key ?? "normal"
            let rawCurve: [Double]
            if devKey != "normal", let d76 = cc.developer_curves_d76?[devKey] {
                rawCurve = d76
            } else {
                let baseY = cc.density_bw ?? [Double](repeating: 0.3, count: baseLogH.count)
                let d0 = baseY.min() ?? 0.25
                let cs = modeCfg?.contrast_scale ?? 1.0
                let dm = modeCfg?.dmin_delta ?? 0.0
                rawCurve = baseY.map { d0 + dm + ($0 - d0) * cs }
            }
            let lut = SensitometryMath.samplePCHIP(xs: baseLogH, ys: rawCurve, sampleCount: lutSize, xMin: logHMin, xMax: logHMax)
            let refBase = cc.density_bw ?? rawCurve
            let dRefVal = Float(SensitometryMath.evaluatePCHIP(x: cc.logH_ref, xs: baseLogH, ys: refBase))
            return (lut, lut, lut, logHMin, logHMax, SIMD3<Float>(repeating: dRefVal))
        }

        let speedShift = modeCfg?.speed_shift_logH ?? 0.0
        let contrastScale = modeCfg?.contrast_scale ?? 1.0
        let dminDelta = modeCfg?.dmin_delta ?? 0.0
        let chContrasts = modeCfg?.channel_contrast ?? [contrastScale, contrastScale, contrastScale]
        let chShifts = modeCfg?.channel_shift_logH ?? [speedShift, speedShift, speedShift]

        let rawR = cc.density_r ?? [Double](repeating: 0.5, count: baseLogH.count)
        let rawG = cc.density_g ?? rawR
        let rawB = cc.density_b ?? rawR
        let channels = [rawR, rawG, rawB]
        var luts: [[Float]] = []

        for c in 0..<3 {
            let yMin = channels[c].min() ?? 0.2
            let yMod = channels[c].map { yMin + dminDelta + ($0 - yMin) * chContrasts[c] }
            let xMod = baseLogH.map { $0 + chShifts[c] }
            luts.append(SensitometryMath.samplePCHIP(xs: xMod, ys: yMod, sampleCount: lutSize, xMin: logHMin, xMax: logHMax))
        }

        let dRef = SIMD3<Float>(
            Float(SensitometryMath.evaluatePCHIP(x: cc.logH_ref, xs: baseLogH, ys: rawR)),
            Float(SensitometryMath.evaluatePCHIP(x: cc.logH_ref, xs: baseLogH, ys: rawG)),
            Float(SensitometryMath.evaluatePCHIP(x: cc.logH_ref, xs: baseLogH, ys: rawB))
        )
        return (luts[0], luts[1], luts[2], logHMin, logHMax, dRef)
    }

    private func buildUniforms(
        request: MetalDevelopRequest,
        fullW: Int,
        fullH: Int,
        logHMin: Double,
        logHMax: Double,
        dRef: SIMD3<Float>,
        hasExtra: Bool
    ) -> FilmUniformsGPU {
        var u = FilmUniformsGPU()
        let p = request.profile

        let (wb0, wb1, wb2) = SensitometryMath.fixedFilmWBMatrix(sceneKelvin: request.sceneKelvin, filmKelvin: p.color_balance_kelvin.value)
        u.wbRow0 = wb0; u.wbRow1 = wb1; u.wbRow2 = wb2

        if let lens = request.lensSpec, request.enableOptics {
            let effFocal = request.focalLengthOverrideMM ?? lens.focalLengthMM
            let minF = lens.maxAperture(atFocalLength: effFocal)
            let effF = max(minF, request.apertureVirtual)
            let openFactor = max(0.0, min(1.0, pow(minF / effF, 1.5)))
            let effVig = lens.vignetteStrength * (0.35 + 0.65 * openFactor)
            let effCA = lens.chromaticAberration * (0.4 + 0.6 * openFactor)
            let effFlare = lens.flareStrength * (0.5 + 0.5 * openFactor)
            let effSwirl = lens.rendering.bokeh_swirl * openFactor
            let effSoft = lens.rendering.bokeh_softness * (0.4 + 0.6 * openFactor)
            u.opticsA = SIMD4<Float>(Float(lens.distortionK1), Float(effVig), Float(effFlare), Float(effFocal))
            u.opticsB = SIMD4<Float>(Float(effF), Float(request.focusDistanceM), request.gyroMotionPx.x, request.gyroMotionPx.y)
            u.opticsC = SIMD4<Float>(Float(lens.distortionK2), Float(effCA), Float(effSwirl), Float(effSoft))
            u.opticsD = SIMD4<Float>(Float(lens.rendering.edge_softness), lens.isFisheye ? 1.0 : 0.0, lens.isPinhole ? 1.0 : 0.0, Float(lens.apertureBlades))
        }
        u.flagsA = SIMD4<Int32>(
            request.enableOptics ? 1 : 0,
            hasExtra ? 1 : 0,
            request.enableHalation ? 1 : 0,
            request.enableGrain ? 1 : 0
        )

        let filterStops = request.opticalFilter?.filter_factor_stops ?? 0.0
        let rec = p.reciprocityMultiplier(shutterSeconds: request.shutterVirtualSeconds)
        let gain = Float(pow(2.0, request.deltaStops - filterStops)) * rec
        u.exposureAndLeak = SIMD4<Float>(gain.x, gain.y, gain.z, Float(request.backOpenedLightLeakEV))
        u.extraExposureGain = SIMD4<Float>(gain.x, gain.y, gain.z, 0)

        let ht = p.halation.tint_rgb
        u.halationParams = SIMD4<Float>(Float(ht[0]), Float(ht[1]), Float(ht[2]), Float(p.halation.strength))

        let (sp0, sp1, sp2) = SensitometryMath.spectralExposureMatrix(
            for: p,
            opticalFilter: request.opticalFilter,
            compensateScalarFactor: request.opticalFilter != nil
        )
        u.specRow0 = sp0; u.specRow1 = sp1; u.specRow2 = sp2
        u.curveBounds = SIMD4<Float>(Float(p.characteristic_curve.logH_ref), Float(logHMin), Float(logHMax), Float(p.dir_couplers.adjacency_strength))
        u.flagsB = SIMD4<Int32>(
            p.isBW ? 1 : 0,
            p.processShaderCode,
            request.renderNegativeStrip ? 3 : request.outputMode.intCode,
            1024
        )

        if let dm = p.dir_couplers.interlayer_matrix, dm.count == 3 {
            u.dirRow0 = SIMD4<Float>(Float(dm[0][0]), Float(dm[0][1]), Float(dm[0][2]), 0)
            u.dirRow1 = SIMD4<Float>(Float(dm[1][0]), Float(dm[1][1]), Float(dm[1][2]), 0)
            u.dirRow2 = SIMD4<Float>(Float(dm[2][0]), Float(dm[2][1]), Float(dm[2][2]), 0)
        }

        u.dRefRGB = SIMD4<Float>(dRef.x, dRef.y, dRef.z, 0)
        let dMin = p.dMinRGB
        u.dMinRGB = SIMD4<Float>(dMin.x, dMin.y, dMin.z, 0)

        let mp = p.granularity.model_params
        let grainScale = p.push_pull.modes[request.processMode.rawValue]?.grain_scale ?? 1.0
        let clumpUm = mp.grain_clump_um * (0.9 + 0.1 * grainScale)
        let pxPerMM = Double(fullW) / 36.0
        let grainSigmaPx = (clumpUm / 1000.0) * pxPerMM * 0.5
        let varNorm = SensitometryMath.gaussianVarianceNorm(sigmaPx: grainSigmaPx)

        if p.isBW {
            let s = Float((mp.sigma_density_bw ?? 0.03) * grainScale)
            u.grainSigmaAndNorm = SIMD4<Float>(s, s, s, varNorm)
        } else {
            u.grainSigmaAndNorm = SIMD4<Float>(
                Float((mp.sigma_density_r ?? 0.016) * grainScale),
                Float((mp.sigma_density_g ?? 0.018) * grainScale),
                Float((mp.sigma_density_b ?? 0.022) * grainScale),
                varNorm
            )
        }
        u.grainAndOutputParams = SIMD4<Float>(
            Float(grainSigmaPx),
            Float(mp.density_dependence_gamma),
            Float(request.bwContrastGrade),
            Float(request.printExposureBias)
        )
        u.seedsAndFullSize = SIMD4<UInt32>(request.grainSeed, request.grainSeed &+ 17, UInt32(fullW), UInt32(fullH))

        let cal = request.calibration ?? FilmCalibrationOverride.identity(for: p.id)
        u.calBiasEV = SIMD4<Float>(Float(cal.biasEV[0]), Float(cal.biasEV[1]), Float(cal.biasEV[2]), 0)
        u.calContrast = SIMD4<Float>(Float(cal.contrastScale[0]), Float(cal.contrastScale[1]), Float(cal.contrastScale[2]), 0)
        u.calRow0 = SIMD4<Float>(Float(cal.colorMatrix[0][0]), Float(cal.colorMatrix[0][1]), Float(cal.colorMatrix[0][2]), 0)
        u.calRow1 = SIMD4<Float>(Float(cal.colorMatrix[1][0]), Float(cal.colorMatrix[1][1]), Float(cal.colorMatrix[1][2]), 0)
        u.calRow2 = SIMD4<Float>(Float(cal.colorMatrix[2][0]), Float(cal.colorMatrix[2][1]), Float(cal.colorMatrix[2][2]), 0)
        return u
    }

    private func makeTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat, usage: MTLTextureUsage) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        desc.usage = usage
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw MetalEngineError.textureCreationFailed
        }
        return tex
    }

    private func dispatch(_ pipe: MTLComputePipelineState, cmd: MTLCommandBuffer, w: Int, h: Int, encode: (MTLComputeCommandEncoder) -> Void) {
        guard let enc = cmd.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(pipe)
        encode(enc)
        let tgW = min(16, pipe.threadExecutionWidth)
        let tgH = max(1, min(16, pipe.maxTotalThreadsPerThreadgroup / tgW))
        let threadsPerGroup = MTLSize(width: tgW, height: tgH, depth: 1)
        let groups = MTLSize(width: (w + tgW - 1) / tgW, height: (h + tgH - 1) / tgH, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: threadsPerGroup)
        enc.endEncoding()
    }

    // MARK: - Panorama Crop Mask & Orange 7-Segment Date Back (SPEC Section 5)

    private func applyPanoramaMask(rgba: inout [Float], width: Int, height: Int) {
        // Real 35mm PnS panorama masks 36x24mm down to 36x13mm (black top & bottom bars)
        let activeH = Int(round(Double(width) * (13.0 / 36.0)))
        let bar = max(0, (height - activeH) / 2)
        for y in 0..<bar {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                rgba[idx] = 0; rgba[idx + 1] = 0; rgba[idx + 2] = 0
                let by = (height - 1 - y)
                let bIdx = (by * width + x) * 4
                rgba[bIdx] = 0; rgba[bIdx + 1] = 0; rgba[bIdx + 2] = 0
            }
        }
    }

    private func applySevenSegmentDateBack(rgba: inout [Float], width: Int, height: Int, text: String) {
        // Real glowing orange LED 7-segment imprint burned into lower-right corner of emulsion
        let segMap: [Character: UInt8] = [
            "0": 0b0111111, "1": 0b0000110, "2": 0b1011011, "3": 0b1001111, "4": 0b1100110,
            "5": 0b1101101, "6": 0b1111101, "7": 0b0000111, "8": 0b1111111, "9": 0b1101111
        ]
        let digitH = max(16, height / 24)
        let digitW = max(10, Int(Double(digitH) * 0.55))
        let thick = max(2, digitH / 9)
        let spacing = max(4, digitW / 3)
        let totalW = text.count * (digitW + spacing)
        let startX = max(10, width - totalW - width / 18)
        let startY = max(10, height - digitH - height / 14)

        func drawRect(_ rx: Int, _ ry: Int, _ rw: Int, _ rh: Int) {
            for dy in -1...(rh) {
                for dx in -1...(rw) {
                    let px = rx + dx
                    let py = ry + dy
                    guard px >= 0 && px < width && py >= 0 && py < height else { continue }
                    let isCore = dx >= 0 && dx < rw && dy >= 0 && dy < rh
                    let strength: Float = isCore ? 0.92 : 0.45
                    let idx = (py * width + px) * 4
                    // Glowing quartz date-back orange-amber LED burned onto negative
                    rgba[idx + 0] = min(1.0, rgba[idx + 0] + strength * 1.00)
                    rgba[idx + 1] = min(1.0, rgba[idx + 1] + strength * 0.42)
                    rgba[idx + 2] = min(1.0, rgba[idx + 2] + strength * 0.08)
                }
            }
        }

        for (i, ch) in text.enumerated() {
            let ox = startX + i * (digitW + spacing)
            if ch == "'" || ch == "." || ch == "-" || ch == "/" || ch == " " {
                if ch == "'" { drawRect(ox + digitW / 2, startY, thick, thick * 2) }
                if ch == "." { drawRect(ox + digitW / 2, startY + digitH - thick, thick, thick) }
                if ch == "-" { drawRect(ox + 2, startY + digitH / 2, digitW - 4, thick) }
                continue
            }
            guard let mask = segMap[ch] else { continue }
            let halfH = digitH / 2
            if (mask & 0b0000001) != 0 { drawRect(ox + thick, startY, digitW - 2 * thick, thick) } // A top
            if (mask & 0b0000010) != 0 { drawRect(ox + digitW - thick, startY + thick, thick, halfH - thick) } // B top-right
            if (mask & 0b0000100) != 0 { drawRect(ox + digitW - thick, startY + halfH, thick, halfH - thick) } // C bot-right
            if (mask & 0b0001000) != 0 { drawRect(ox + thick, startY + digitH - thick, digitW - 2 * thick, thick) } // D bot
            if (mask & 0b0010000) != 0 { drawRect(ox, startY + halfH, thick, halfH - thick) } // E bot-left
            if (mask & 0b0100000) != 0 { drawRect(ox, startY + thick, thick, halfH - thick) } // F top-left
            if (mask & 0b1000000) != 0 { drawRect(ox + thick, startY + halfH - thick / 2, digitW - 2 * thick, thick) } // G mid
        }
    }

    // MARK: - Fast ImageIO Thumbnail Cache & High-Speed Image Encoders (8-bit JPEG & 16-bit RGB TIFF)

    public static func loadCachedThumbnail(at url: URL, maxPixelSize: Int = 640) -> UIImage? {
        let key = "\(url.path)#\(maxPixelSize)" as NSString
        if let hit = thumbnailCache.object(forKey: key) {
            return hit
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = UIImage(cgImage: cg)
        thumbnailCache.setObject(img, forKey: key, cost: cg.bytesPerRow * cg.height)
        return img
    }

    public static func invalidateThumbnailCache() {
        thumbnailCache.removeAllObjects()
    }

    public static func makeUIImage(rgbaFloats: [Float], width: Int, height: Int) -> UIImage? {
        let pixelCount = width * height
        var bytes = Data(count: pixelCount * 4)
        bytes.withUnsafeMutableBytes { dstRaw in
            rgbaFloats.withUnsafeBufferPointer { srcBuf in
                guard let dst = dstRaw.bindMemory(to: UInt8.self).baseAddress,
                      let src = srcBuf.baseAddress else { return }
                var sIdx = 0
                var dIdx = 0
                for _ in 0..<pixelCount {
                    let r = src[sIdx]
                    let g = src[sIdx + 1]
                    let b = src[sIdx + 2]
                    dst[dIdx]     = UInt8(r <= 0 ? 0 : (r >= 1 ? 255 : Int(r * 255.0 + 0.5)))
                    dst[dIdx + 1] = UInt8(g <= 0 ? 0 : (g >= 1 ? 255 : Int(g * 255.0 + 0.5)))
                    dst[dIdx + 2] = UInt8(b <= 0 ? 0 : (b >= 1 ? 255 : Int(b * 255.0 + 0.5)))
                    dst[dIdx + 3] = 255
                    sIdx += 4
                    dIdx += 4
                }
            }
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let provider = CGDataProvider(data: bytes as CFData),
              let cg = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    public static func encodeJPEG(rgbaFloats: [Float], width: Int, height: Int, quality: CGFloat = 0.94) -> Data? {
        makeUIImage(rgbaFloats: rgbaFloats, width: width, height: height)?.jpegData(compressionQuality: quality)
    }

    /// Writes a standard uncompressed 16-bit/channel RGB TIFF using single-allocation unsafe buffer packing (~30x faster).
    public static func encodeTIFF16RGB(rgbaFloats: [Float], width: Int, height: Int) -> Data {
        let pixelCount = width * height
        let pixelByteCount = pixelCount * 3 * 2
        let ifdOffset: UInt32 = 8
        let numTags: UInt16 = 12
        let ifdSize: UInt32 = 2 + UInt32(numTags) * 12 + 4
        let bpsOffset: UInt32 = ifdOffset + ifdSize
        let xresOffset: UInt32 = bpsOffset + 6
        let yresOffset: UInt32 = xresOffset + 8
        let pixelOffset: UInt32 = yresOffset + 8

        var out = Data(capacity: Int(pixelOffset) + pixelByteCount)
        func putU16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) } }
        func putU32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { out.append(contentsOf: $0) } }
        func putTag(_ code: UInt16, _ typ: UInt16, _ count: UInt32, _ val: UInt32) {
            putU16(code); putU16(typ); putU32(count); putU32(val)
        }

        out.append(contentsOf: [0x49, 0x49]) // Little-endian "II"
        putU16(42)
        putU32(ifdOffset)
        putU16(numTags)
        putTag(256, 4, 1, UInt32(width))
        putTag(257, 4, 1, UInt32(height))
        putTag(258, 3, 3, bpsOffset)
        putTag(259, 3, 1, 1)
        putTag(262, 3, 1, 2)
        putTag(273, 4, 1, pixelOffset)
        putTag(277, 3, 1, 3)
        putTag(278, 4, 1, UInt32(height))
        putTag(279, 4, 1, UInt32(pixelByteCount))
        putTag(282, 5, 1, xresOffset)
        putTag(283, 5, 1, yresOffset)
        putTag(296, 3, 1, 2)
        putU32(0)

        putU16(16); putU16(16); putU16(16)
        putU32(300); putU32(1)
        putU32(300); putU32(1)

        var pixelWords = [UInt16](repeating: 0, count: pixelCount * 3)
        pixelWords.withUnsafeMutableBufferPointer { dstBuf in
            rgbaFloats.withUnsafeBufferPointer { srcBuf in
                guard let dst = dstBuf.baseAddress,
                      let src = srcBuf.baseAddress else { return }
                var sIdx = 0
                var dIdx = 0
                for _ in 0..<pixelCount {
                    let r = src[sIdx]
                    let g = src[sIdx + 1]
                    let b = src[sIdx + 2]
                    dst[dIdx]     = UInt16(r <= 0 ? 0 : (r >= 1 ? 65535 : Int(r * 65535.0 + 0.5))).littleEndian
                    dst[dIdx + 1] = UInt16(g <= 0 ? 0 : (g >= 1 ? 65535 : Int(g * 65535.0 + 0.5))).littleEndian
                    dst[dIdx + 2] = UInt16(b <= 0 ? 0 : (b >= 1 ? 65535 : Int(b * 65535.0 + 0.5))).littleEndian
                    sIdx += 4
                    dIdx += 3
                }
            }
        }
        pixelWords.withUnsafeBytes { rawBuf in
            out.append(contentsOf: rawBuf)
        }
        return out
    }
}
