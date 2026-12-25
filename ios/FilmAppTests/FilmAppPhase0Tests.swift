import AVFoundation
import XCTest
@testable import FilmApp

final class FilmAppPhase0Tests: XCTestCase {

    func testEV100AndDeltaStopMath() {
        // Sunny 16 rule: f/16, 1/125s, ISO 100 -> EV100 = log2(256 / (1/125)) = log2(32000) ~= 14.96578
        let ev100 = ExposureMath.ev100Scene(aperture: 16.0, exposureDurationSeconds: 1.0 / 125.0, iso: 100.0)
        XCTAssertEqual(ev100, log2(256.0 * 125.0), accuracy: 1e-9)

        // Exact metered exposure on ISO 400 film at f/16 should use 1/500s -> delta_stop == 0
        let deltaZero = ExposureMath.deltaStop(
            ev100Scene: ev100,
            filmISO: 400.0,
            virtualAperture: 16.0,
            virtualShutterSeconds: 1.0 / 500.0
        )
        XCTAssertEqual(deltaZero, 0.0, accuracy: 1e-9)

        // +1 stop overexposure (1/250s instead of 1/500s) -> delta_stop == +1.0
        let deltaOver = ExposureMath.deltaStop(
            ev100Scene: ev100,
            filmISO: 400.0,
            virtualAperture: 16.0,
            virtualShutterSeconds: 1.0 / 250.0
        )
        XCTAssertEqual(deltaOver, 1.0, accuracy: 1e-9)

        // -2 stop underexposure (1/2000s instead of 1/500s) -> delta_stop == -2.0
        let deltaUnder = ExposureMath.deltaStop(
            ev100Scene: ev100,
            filmISO: 400.0,
            virtualAperture: 16.0,
            virtualShutterSeconds: 1.0 / 2000.0
        )
        XCTAssertEqual(deltaUnder, -2.0, accuracy: 1e-9)
    }

    func testDoublingISODialCausesMinusOneStopOnTrueFilm() {
        // SPEC Section 10: "Đẩy núm ISO lên gấp đôi rồi chụp theo máy đo thì ảnh thiếu đúng 1 stop"
        let sceneEV100 = 12.0
        let trueFilmISO = 400.0
        let dialISO = 800.0
        let aperture = 4.0

        let meteredShutter = ExposureMath.meteredShutterSeconds(
            ev100Scene: sceneEV100,
            dialISO: dialISO,
            aperture: aperture
        )
        let actualDeltaStop = ExposureMath.deltaStop(
            ev100Scene: sceneEV100,
            filmISO: trueFilmISO,
            virtualAperture: aperture,
            virtualShutterSeconds: meteredShutter
        )
        XCTAssertEqual(actualDeltaStop, -1.0, accuracy: 1e-9)
    }

    func testFourCCFormatting() {
        let rgg4: OSType = (OSType(UInt8(ascii: "r")) << 24)
            | (OSType(UInt8(ascii: "g")) << 16)
            | (OSType(UInt8(ascii: "g")) << 8)
            | OSType(UInt8(ascii: "4"))
        XCTAssertEqual(FourCCFormatter.string(from: rgg4), "rgg4")
        XCTAssertEqual(FourCCFormatter.string(from: 0x00000001), "0x00000001")
    }

    func testObjCExceptionCatcherConvertsNSExceptionToSwiftError() {
        XCTAssertThrowsError(try SafeObjC.execute {
            NSException(name: .invalidArgumentException, reason: "simulated AVFoundation failure", userInfo: nil).raise()
        }) { error in
            XCTAssertTrue(error.localizedDescription.contains("simulated AVFoundation failure"))
        }
    }

    func testStorageBackupZipRoundTripAndSecurity() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FilmAppTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storage = StorageManager(baseDirectory: tempRoot)
        let sessionDir = try storage.makeSessionFolder(lens: .wide, mode: .bayerRAW, date: Date(timeIntervalSince1970: 1_700_000_000))
        let fakeDNG = Data([0x49, 0x49, 0x2A, 0x00, 0x11, 0x22, 0x33, 0x44])
        try fakeDNG.write(to: sessionDir.appendingPathComponent("frame_bayer_raw.dng"))

        let tel = ExposureTelemetry(
            aperture: 1.5,
            exposureDurationSeconds: 1.0 / 120.0,
            iso: 64.0,
            exposureTargetOffset: 0.0,
            exposureTargetBias: 0.0,
            lensPosition: 0.5
        )
        let meta = CaptureSessionMetadata(
            folderName: sessionDir.lastPathComponent,
            appVersion: "0.1.0 (1)",
            deviceModel: "iPhone14,2",
            systemVersion: "iOS 17",
            requestedLens: .wide,
            actualDeviceType: "AVCaptureDeviceTypeBuiltInWideAngleCamera",
            actualDeviceUniqueID: "unit-test",
            mode: .bayerRAW,
            frames: [
                CapturedFrameRecord(
                    fileName: "frame_bayer_raw.dng",
                    fileSizeBytes: Int64(fakeDNG.count),
                    rawFormatFourCC: "rgg4",
                    isBayerRAW: true,
                    isAppleProRAW: false,
                    width: 4032,
                    height: 3024,
                    requestedEvOffset: 0.0,
                    exposure: tel,
                    embeddedDepthPresent: false
                )
            ],
            depth: nil,
            notes: ["unit test"]
        )
        _ = try storage.saveMetadata(meta, into: sessionDir)

        // Create ZIP backup
        let zipURL = try storage.createBackupZip(date: Date(timeIntervalSince1970: 1_700_000_001))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zipURL.path))

        // Delete captures and verify empty
        try storage.deleteAllSessions()
        XCTAssertTrue(storage.loadSessions().isEmpty)

        // Restore backup and verify full round-trip integrity
        let restoredFiles = try storage.restoreBackupZip(from: zipURL)
        XCTAssertEqual(restoredFiles, 2)

        let loaded = storage.loadSessions()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].metadata?.frames.first?.rawFormatFourCC, "rgg4")
        let restoredDNG = try Data(contentsOf: loaded[0].folderURL.appendingPathComponent("frame_bayer_raw.dng"))
        XCTAssertEqual(restoredDNG, fakeDNG)

        // Flip stored CRC-32 byte (offset 14 in first local header) and confirm CRC-32 verification catches it
        var corrupted = try Data(contentsOf: zipURL)
        XCTAssertGreaterThan(corrupted.count, 30)
        corrupted[14] ^= 0xFF
        let corruptURL = tempRoot.appendingPathComponent("corrupt.zip")
        try corrupted.write(to: corruptURL)
        XCTAssertThrowsError(try storage.restoreBackupZip(from: corruptURL))
    }

    func testAppLoggerPersistenceAndClear() {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("FilmAppLogTest_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let logger = AppLogger(baseDirectory: tempRoot)
        logger.info("TestCat", "Hello Phase 0")
        logger.error("TestCat", "Simulated Error")
        logger.flushSync()

        let exported = logger.exportFullText()
        XCTAssertTrue(exported.contains("[INFO] [TestCat] Hello Phase 0"))
        XCTAssertTrue(exported.contains("[ERROR] [TestCat] Simulated Error"))

        logger.clear()
        let afterClear = logger.exportFullText()
        XCTAssertTrue(afterClear.isEmpty)
    }
}
