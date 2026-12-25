import XCTest
@testable import FilmApp

final class CaptureModelsTests: XCTestCase {
    func testEV100Sunny16() {
        let ev = CaptureMath.ev100(aperture: 16.0, exposureDurationSeconds: 1.0 / 125.0, iso: 100.0)
        XCTAssertNotNil(ev)
        XCTAssertEqual(ev!, 14.965784284662087, accuracy: 1e-6)
    }

    func testEV100InvalidInputsReturnNil() {
        XCTAssertNil(CaptureMath.ev100(aperture: 0, exposureDurationSeconds: 0.01, iso: 100))
        XCTAssertNil(CaptureMath.ev100(aperture: 1.8, exposureDurationSeconds: 0, iso: 100))
        XCTAssertNil(CaptureMath.ev100(aperture: 1.8, exposureDurationSeconds: 0.01, iso: -50))
    }

    func testFourCCFormatting() {
        let rggb14: UInt32 = 0x72676734 // 'rgg4'
        XCTAssertEqual(CaptureMath.fourCCString(rggb14), "rgg4")
        XCTAssertEqual(CaptureMath.fourCCString(0x00000001), "0x00000001")
    }

    func testManualBracketNominalAndClamped() {
        let steps = CaptureMath.computeManualBracket(
            baseDurationSeconds: 1.0 / 100.0,
            baseISO: 100.0,
            evOffsets: [-2.0, 0.0, 1.0],
            minDurationSeconds: 1.0 / 10000.0,
            maxDurationSeconds: 1.0,
            minISO: 32.0,
            maxISO: 3200.0
        )
        XCTAssertEqual(steps.count, 3)
        XCTAssertEqual(steps[0].exposureDurationSeconds, 1.0 / 400.0, accuracy: 1e-6)
        XCTAssertEqual(steps[0].iso, 100.0, accuracy: 1e-6)
        XCTAssertFalse(steps[0].clamped)
        XCTAssertEqual(steps[1].exposureDurationSeconds, 1.0 / 100.0, accuracy: 1e-6)
        XCTAssertEqual(steps[2].exposureDurationSeconds, 1.0 / 50.0, accuracy: 1e-6)

        let clamped = CaptureMath.computeManualBracket(
            baseDurationSeconds: 0.5,
            baseISO: 1600.0,
            evOffsets: [3.0],
            minDurationSeconds: 1.0 / 1000.0,
            maxDurationSeconds: 1.0,
            minISO: 50.0,
            maxISO: 3200.0
        )
        XCTAssertEqual(clamped[0].exposureDurationSeconds, 1.0, accuracy: 1e-6)
        XCTAssertEqual(clamped[0].iso, 3200.0, accuracy: 1e-6)
        XCTAssertTrue(clamped[0].clamped)
    }

    func testCaptureFolderNaming() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let name = CaptureMath.makeCaptureFolderName(date: date, camera: .telephoto, mode: .bayerBracket)
        XCTAssertTrue(name.hasSuffix("_telephoto_bayer_bracket"))
    }
}
