import Metal
import simd
import XCTest
@testable import FilmApp

final class FilmAppFullTests: XCTestCase {

    func testAll16BundledFilmProfilesLoadAndValidate() {
        let profiles = FilmProfileLibrary(bundle: .main).profiles
        XCTAssertGreaterThanOrEqual(profiles.count, 43, "Expected all 43 film profiles (37 official datasheet + 6 approved approximate) bundled in FilmApp.app")

        let ids = Set(profiles.map(\.id))
        let expected: Set<String> = [
            "kodak_portra_400", "kodak_gold_200", "kodak_trix_400",
            "kodak_portra_160", "kodak_portra_800", "kodak_ektar_100",
            "kodak_ultramax_400", "fujifilm_400", "cinestill_800t",
            "kodak_ektachrome_e100", "fuji_velvia_50", "fuji_provia_100f",
            "kodak_tmax_100", "kodak_tmax_400", "ilford_hp5_plus", "ilford_delta_3200",
            "kodak_vision3_500t", "kodak_vision3_50d", "kodak_vision3_250d", "kodak_vision3_200t",
            "cinestill_50d", "kodak_kodachrome_64", "kodak_tmax_p3200", "kodak_pro_image_100",
            "fuji_c200", "fuji_superia_xtra_400", "fuji_pro_400h", "fuji_velvia_100",
            "fuji_astia_100f", "fuji_acros_100_ii", "ilford_pan_f_plus_50", "ilford_fp4_plus",
            "ilford_delta_100", "ilford_delta_400", "ilford_xp2_super",
            "foma_fomapan_100", "foma_fomapan_400",
            "kodak_colorplus_200", "cinestill_400d", "agfa_vista_200",
            "harman_phoenix_200", "lomography_cn_400", "lomochrome_purple"
        ]
        XCTAssertTrue(expected.isSubset(of: ids), "Missing film profiles: \(expected.subtracting(ids))")

        // Verify Delta 3200 true ISO 1000 vs DX EI 3200 and CineStill 800T 3200K Tungsten
        if let delta = profiles.first(where: { $0.id == "ilford_delta_3200" }) {
            XCTAssertEqual(delta.iso_true.value, 1000.0, accuracy: 1e-6)
            XCTAssertEqual(delta.dxISO, 3200.0, accuracy: 1e-6)
        }
        if let cs = profiles.first(where: { $0.id == "cinestill_800t" }) {
            XCTAssertEqual(cs.iso_true.value, 500.0, accuracy: 1e-6)
            XCTAssertEqual(cs.dxISO, 800.0, accuracy: 1e-6)
            XCTAssertEqual(cs.color_balance_kelvin.value, 3200.0, accuracy: 1e-6)
            XCTAssertGreaterThan(cs.halation.strength, 0.3)
        }
        // Verify new processes: ECN-2, K-14, B&W C-41
        if let v500 = profiles.first(where: { $0.id == "kodak_vision3_500t" }) {
            XCTAssertTrue(v500.isECN2)
            XCTAssertEqual(v500.processShaderCode, 3)
            XCTAssertLessThan(v500.halation.strength, 0.1)
        }
        if let k64 = profiles.first(where: { $0.id == "kodak_kodachrome_64" }) {
            XCTAssertTrue(k64.isK14)
            XCTAssertTrue(k64.isSlide)
            XCTAssertEqual(k64.processShaderCode, 2)
        }
        if let xp2 = profiles.first(where: { $0.id == "ilford_xp2_super" }) {
            XCTAssertTrue(xp2.isBWC41)
            XCTAssertTrue(xp2.isBW)
            XCTAssertEqual(xp2.process.value, "C-41")
        }
    }

    func testDataDrivenLensLibraryCameraRoutingFreeZoomAndLowMPWarning() {
        let lib = LensLibrary(bundle: .main)
        XCTAssertGreaterThanOrEqual(lib.slrLenses.count, 22, "Expected all 22 data-driven SLR lenses loaded from lenses/*.json")

        // Focal length -> physical camera rule (<26mm ultrawide, 26-76mm wide, 77mm+ tele)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 16), .ultraWide)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 20), .ultraWide)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 26), .wide)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 50), .wide)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 76), .wide)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 77), .telephoto)
        XCTAssertEqual(VirtualLensSpec.physicalCamera(forFocalLength: 135), .telephoto)

        // Variable zoom lens (Canon EF 28-135mm f/3.5-5.6)
        if let efZoom = lib.lens(for: "canon_ef_28_135_f35_56") {
            XCTAssertTrue(efZoom.is_zoom)
            XCTAssertEqual(efZoom.maxAperture(atFocalLength: 28), 3.5, accuracy: 0.05)
            XCTAssertEqual(efZoom.maxAperture(atFocalLength: 135), 5.6, accuracy: 0.05)
            XCTAssertTrue(VirtualLensSpec.isUnder3MP(atFocalLength: 75))   // 75/26 = 2.88x -> 1.30MP < 3MP!
            XCTAssertFalse(VirtualLensSpec.isUnder3MP(atFocalLength: 77))  // Tele 77mm -> 1.0x -> 10.84MP!
            XCTAssertFalse(VirtualLensSpec.isUnder3MP(atFocalLength: 135)) // 135/77 = 1.75x -> 3.53MP >= 3MP!
        } else {
            XCTFail("canon_ef_28_135_f35_56 missing from LensLibrary")
        }
    }

    func testSensitometryPCHIPAndFixedWhiteBalanceAndReciprocity() {
        // Monotonicity & endpoint preservation of PCHIP
        let xs = [-3.0, -2.0, -1.0, 0.0, 1.0]
        let ys = [0.20, 0.45, 0.90, 1.50, 2.00]
        let mid = SensitometryMath.evaluatePCHIP(x: -1.0, xs: xs, ys: ys)
        XCTAssertEqual(mid, 0.90, accuracy: 1e-4)

        // Fixed Film White Balance: 3200K scene on 5500K daylight film MUST boost Red vs Blue (never AWB!)
        let (r0, _, r2) = SensitometryMath.fixedFilmWBMatrix(sceneKelvin: 3200.0, filmKelvin: 5500.0)
        let neutral = SIMD3<Float>(0.18, 0.18, 0.18)
        let outR = simd_dot(SIMD3<Float>(r0.x, r0.y, r0.z), neutral)
        let outB = simd_dot(SIMD3<Float>(r2.x, r2.y, r2.z), neutral)
        XCTAssertGreaterThan(outR, outB * 1.35)

        // Identity WB when sceneKelvin == filmKelvin
        let (id0, id1, id2) = SensitometryMath.fixedFilmWBMatrix(sceneKelvin: 5500.0, filmKelvin: 5500.0)
        XCTAssertEqual(id0.x, 1.0, accuracy: 1e-6)
        XCTAssertEqual(id1.y, 1.0, accuracy: 1e-6)
        XCTAssertEqual(id2.z, 1.0, accuracy: 1e-6)
    }

    func testFull36FrameRollLifecyclePersistenceAndLightLeakFogging() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FilmVaultTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        guard let portra = FilmProfileLibrary.shared.profile(for: "kodak_portra_400") else {
            XCTFail("kodak_portra_400 profile missing from bundle")
            return
        }

        // 1. Load 36-exp roll into SLR
        let store1 = FilmRollStore(baseDirectory: tempRoot)
        let roll = store1.loadNewRoll(profile: portra, exposures: 36, into: .slrManual)
        XCTAssertEqual(roll.totalExposures, 36)
        XCTAssertFalse(roll.isWound)

        // 2. Wind & shoot 36 frames, including 1 multiple exposure on frame #10
        for i in 1...36 {
            XCTAssertTrue(store1.windSLRFilm(for: .slrManual, multipleExposureActive: false))
            let frame = LatentFrame(
                id: "f_\(i)",
                frameNumber: i,
                capturedAt: Date(),
                rawFileNames: ["frame_\(i).dng"],
                depthFileName: nil,
                cameraBody: .slrManual,
                lensID: "slr_50_f14",
                focalLengthMM: 50,
                apertureVirtual: 2.8,
                shutterVirtualSeconds: 1.0 / 125.0,
                dialISO: 400,
                ev100Scene: 12.0,
                deltaStop: 0.0,
                sceneKelvin: 5500,
                focusDistanceM: 2.0,
                measuredDistanceM: 2.0,
                flashFired: false,
                gyroMotionX: 0,
                gyroMotionY: 0,
                lensCapWasOn: false,
                filmSlipped: false,
                dateBackStamp: nil,
                panoramaMask: false,
                backOpenedLightLeakEV: 0.0
            )
            store1.recordExposure(for: .slrManual, frame: frame, multipleExposureActive: false)
            if i == 10 {
                XCTAssertTrue(store1.windSLRFilm(for: .slrManual, multipleExposureActive: true))
                var meFrame = frame
                meFrame.rawFileNames = ["frame_10_me.dng"]
                store1.recordExposure(for: .slrManual, frame: meFrame, multipleExposureActive: true)
            }
        }

        // 3. Simulate app termination mid-roll & verify ZERO data loss on reload (SPEC Section 10)
        let store2 = FilmRollStore(baseDirectory: tempRoot)
        let reloaded = try XCTUnwrap(store2.activeRoll(for: .slrManual))
        XCTAssertEqual(reloaded.currentFrameIndex, 36)
        XCTAssertEqual(reloaded.frames.count, 36)
        XCTAssertEqual(reloaded.frames[9].rawFileNames.count, 2) // Frame #10 multiple exposure preserved!

        // 4. Opening back BEFORE rewind must permanently fog last 4 frames
        let fogged = store2.openCameraBackPrematurely(for: .slrManual)
        XCTAssertEqual(fogged, 4)
        XCTAssertGreaterThan(store2.activeRoll(for: .slrManual)?.frames.last?.backOpenedLightLeakEV ?? 0.0, 4.0)

        // 5. Rewind & unload & submit to Lab
        XCTAssertTrue(store2.advanceRewind(for: .slrManual, deltaProgress: 1.0))
        let unloaded = try XCTUnwrap(store2.unloadRewoundRoll(for: .slrManual))
        XCTAssertEqual(unloaded.status, .rewound)
        XCTAssertNil(store2.activeRoll(for: .slrManual))

        store2.submitRollToLab(rollID: unloaded.id, processMode: .push1, outputMode: .scanWarm, bwContrastGrade: 2.5, waitPreference: .fast1Min)
        XCTAssertEqual(store2.rolls.first?.status, .developing)
    }

    func testColorCheckerCIEDE2000AndCalibratorReducesError() {
        // Identical sRGB -> exact 0.0 Delta E 2000
        let gray = SIMD3<Double>(0.5, 0.5, 0.5)
        XCTAssertEqual(ColorScienceMath.ciede2000(gray, gray), 0.0, accuracy: 1e-6)

        // Distinct colors -> large Delta E
        let red = SIMD3<Double>(0.85, 0.15, 0.15)
        let green = SIMD3<Double>(0.15, 0.75, 0.20)
        XCTAssertGreaterThan(ColorScienceMath.ciede2000(red, green), 40.0)

        // Fit synthetic warm-shifted scan back toward predicted patches
        var predicted: [SIMD3<Double>] = []
        var targets: [SIMD3<Double>] = []
        for i in 0..<24 {
            let r = Double((i * 37) % 100) / 110.0 + 0.05
            let g = Double((i * 53) % 100) / 110.0 + 0.05
            let b = Double((i * 71) % 100) / 110.0 + 0.05
            predicted.append(SIMD3<Double>(r, g, b))
            targets.append(SIMD3<Double>(min(0.98, r * 1.12), g, max(0.02, b * 0.88)))
        }
        let fit = ColorCheckerCalibrator.fit(filmID: "kodak_portra_400", predictedSRGB: predicted, targetScanSRGB: targets)
        XCTAssertGreaterThan(fit.meanDeltaEBefore, 3.0)
        XCTAssertLessThan(fit.meanDeltaEAfter, fit.meanDeltaEBefore * 0.35)
    }

    func testTIFF16EncoderProducesValidLittleEndianHeader() {
        let w = 4, h = 3
        let rgba = [Float](repeating: 0.5, count: w * h * 4)
        let tiff = MetalFilmEngine.encodeTIFF16RGB(rgbaFloats: rgba, width: w, height: h)
        XCTAssertEqual(Array(tiff.prefix(4)), [0x49, 0x49, 0x2A, 0x00]) // "II*\0"
        XCTAssertGreaterThan(tiff.count, w * h * 3 * 2)
    }

    func testMetalGoldenSelfTestIfGPUAvailable() throws {
        guard let engine = MetalFilmEngine.shared else {
            throw XCTSkip("Metal GPU unavailable in this headless Simulator environment; run on Apple Silicon Simulator or iPhone 13 Pro.")
        }
        let report = try engine.runGoldenSelfTest()
        XCTAssertEqual(report.totalCases, 45)
        XCTAssertTrue(report.allPassed, "Metal vs Python Golden Self-Test failed: \(report.passedCases)/\(report.totalCases), maxD=\(report.maxDensityError), maxSRGB=\(report.maxSRGBError)")
    }

    func testDataDrivenOpticalFiltersAndSpectralConversion() throws {
        let flib = OpticalFilterLibrary(bundle: .main)
        XCTAssertGreaterThanOrEqual(flib.filters.count, 8, "Expected >=8 physical optical filters bundled in filters/")

        let nd = try XCTUnwrap(flib.filter(for: "nd_09_3stop"))
        XCTAssertEqual(nd.filter_factor_stops, 3.0, accuracy: 1e-6)
        XCTAssertFalse(nd.isEstimated)

        let f85b = try XCTUnwrap(flib.filter(for: "wratten_85b"))
        let f25r = try XCTUnwrap(flib.filter(for: "wratten_25_red"))
        let v500t = try XCTUnwrap(FilmProfileLibrary.shared.profile(for: "kodak_vision3_500t"))
        let trix = try XCTUnwrap(FilmProfileLibrary.shared.profile(for: "kodak_trix_400"))

        // 85B on 500T must attenuate Blue emulsion much more than Red emulsion
        let (r85, _, b85) = SensitometryMath.spectralExposureMatrix(for: v500t, opticalFilter: f85b, compensateScalarFactor: false)
        let redSum = r85.x + r85.y + r85.z
        let blueSum = b85.x + b85.y + b85.z
        XCTAssertGreaterThan(redSum, blueSum * 2.0)

        // #25 Red on Tri-X B&W must weight Red >> Blue
        let (panRow, _, _) = SensitometryMath.spectralExposureMatrix(for: trix, opticalFilter: f25r, compensateScalarFactor: true)
        XCTAssertGreaterThan(panRow.x, panRow.z * 8.0)
    }

    func testOpticalDOFHyperfocalAndReciprocityInversion() throws {
        // 50mm f/8 on 35mm CoC 0.030mm -> H = 2500 / (8 * 0.030) + 50 = 10466.7mm ~ 10.47m
        let h = OpticalDOFMath.hyperfocalDistanceM(focalLengthMM: 50, apertureF: 8.0)
        XCTAssertEqual(h, 10.467, accuracy: 0.05)

        let rangeClose = OpticalDOFMath.dofRangeM(focalLengthMM: 50, apertureF: 8.0, focusDistanceM: 3.0)
        XCTAssertLessThan(rangeClose.nearM, 3.0)
        XCTAssertGreaterThan(rangeClose.farM ?? 0, 3.0)

        let rangeHyp = OpticalDOFMath.dofRangeM(focalLengthMM: 50, apertureF: 8.0, focusDistanceM: h)
        XCTAssertNil(rangeHyp.farM, "Focusing at hyperfocal distance must extend DOF to infinity")

        let trix = try XCTUnwrap(FilmProfileLibrary.shared.profile(for: "kodak_trix_400"))
        let rec = trix.reciprocityCorrectedSeconds(meteredSeconds: 4.0)
        XCTAssertGreaterThan(rec.correctedSeconds, 4.0)
        XCTAssertGreaterThan(rec.compensationStops, 0.2)
    }

    func testVaultMetadataStarredFramesAndNotesPersistence() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FilmVaultMetaTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let portra = try XCTUnwrap(FilmProfileLibrary.shared.profile(for: "kodak_portra_400"))
        let store1 = FilmRollStore(baseDirectory: tempRoot)
        let roll = store1.loadNewRoll(profile: portra, exposures: 24, into: .slrManual)
        XCTAssertTrue(store1.windSLRFilm(for: .slrManual, multipleExposureActive: false))
        let frame = LatentFrame(
            id: "f_meta_1",
            frameNumber: 1,
            capturedAt: Date(),
            rawFileNames: ["f1.dng"],
            depthFileName: nil,
            cameraBody: .slrManual,
            lensID: "zeiss_planar_50_f14",
            focalLengthMM: 50,
            apertureVirtual: 2.0,
            shutterVirtualSeconds: 1.0 / 250.0,
            dialISO: 400,
            ev100Scene: 12.0,
            deltaStop: 0.0,
            sceneKelvin: 5500,
            focusDistanceM: 2.0,
            measuredDistanceM: 2.0,
            flashFired: false,
            gyroMotionX: 0,
            gyroMotionY: 0,
            lensCapWasOn: false,
            filmSlipped: false,
            dateBackStamp: nil,
            panoramaMask: false,
            backOpenedLightLeakEV: 0.0,
            opticalFilterID: "wratten_85b",
            meteringMode: "AE-L"
        )
        store1.recordExposure(for: .slrManual, frame: frame, multipleExposureActive: false)
        store1.updateRollMetadata(rollID: roll.id, customTitle: "Da Lat Morning", notes: "Misty pine hills")
        store1.toggleFrameStar(rollID: roll.id, frameID: frame.id)
        store1.updateFrameNote(rollID: roll.id, frameID: frame.id, note: "Shot with 85B filter")

        let store2 = FilmRollStore(baseDirectory: tempRoot)
        let reloaded = try XCTUnwrap(store2.rolls.first(where: { $0.id == roll.id }))
        XCTAssertEqual(reloaded.displayTitle, "Da Lat Morning")
        XCTAssertEqual(reloaded.rollNotes, "Misty pine hills")
        XCTAssertEqual(reloaded.starredCount, 1)
        XCTAssertEqual(reloaded.frames.first?.opticalFilterID, "wratten_85b")
        XCTAssertEqual(reloaded.frames.first?.meteringMode, "AE-L")
        XCTAssertEqual(reloaded.frames.first?.frameNote, "Shot with 85B filter")
    }
}

private final class FilmAppMainBundleProbe {}
