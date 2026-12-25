import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

// 1. EV100 Sunny 16 check
let ev = CaptureMath.ev100(aperture: 16.0, exposureDurationSeconds: 1.0 / 125.0, iso: 100.0)
expect(ev != nil && abs(ev! - 14.965784284662087) < 1e-6, "Sunny 16 EV100 mismatch")
expect(CaptureMath.ev100(aperture: 0, exposureDurationSeconds: 0.01, iso: 100) == nil, "Zero aperture should return nil")
expect(CaptureMath.ev100(aperture: 1.8, exposureDurationSeconds: -0.01, iso: 100) == nil, "Negative shutter should return nil")

// 2. FourCC formatting
expect(CaptureMath.fourCCString(0x72676734) == "rgg4", "rgg4 FourCC mismatch")
expect(CaptureMath.fourCCString(0x00000001) == "0x00000001", "Non-printable FourCC hex fallback mismatch")

// 3. Manual bracket calculation & clamping
let steps = CaptureMath.computeManualBracket(
    baseDurationSeconds: 1.0 / 100.0,
    baseISO: 100.0,
    evOffsets: [-2.0, 0.0, 1.0],
    minDurationSeconds: 1.0 / 10000.0,
    maxDurationSeconds: 1.0,
    minISO: 32.0,
    maxISO: 3200.0
)
expect(steps.count == 3, "Expected 3 bracket steps")
expect(abs(steps[0].exposureDurationSeconds - 1.0 / 400.0) < 1e-6 && !steps[0].clamped, "Step -2 EV mismatch")
expect(abs(steps[1].exposureDurationSeconds - 1.0 / 100.0) < 1e-6 && !steps[1].clamped, "Step 0 EV mismatch")
expect(abs(steps[2].exposureDurationSeconds - 1.0 / 50.0) < 1e-6 && !steps[2].clamped, "Step +1 EV mismatch")

let clamped = CaptureMath.computeManualBracket(
    baseDurationSeconds: 0.5,
    baseISO: 1600.0,
    evOffsets: [3.0],
    minDurationSeconds: 1.0 / 1000.0,
    maxDurationSeconds: 1.0,
    minISO: 50.0,
    maxISO: 3200.0
)
expect(clamped[0].clamped && abs(clamped[0].exposureDurationSeconds - 1.0) < 1e-6 && abs(clamped[0].iso - 3200.0) < 1e-6, "Clamped bracket mismatch")

// 4. Folder naming & shutter formatting
let folder = CaptureMath.makeCaptureFolderName(date: Date(timeIntervalSince1970: 1_700_000_000), camera: .wide, mode: .bayerSingle)
expect(folder.hasSuffix("_wide_bayer_raw"), "Folder suffix mismatch: \(folder)")
expect(CaptureMath.formatShutter(1.0 / 250.0) == "1/250s", "Shutter 1/250s formatting mismatch")
expect(CaptureMath.formatShutter(0.5) == "0.50s", "Shutter 0.50s formatting mismatch")

// 5. Metadata JSON round-trip
let frame = CapturedFrameMetadata(
    filename: "frame_00.dng",
    isRawPhoto: true,
    isBayerRAW: true,
    isAppleProRAW: false,
    pixelFormatFourCC: "rgg4",
    pixelFormatCode: 0x72676734,
    fileSizeBytes: 12_345_678,
    bracketIndex: nil,
    requestedBracketEV: nil,
    actualISO: 100,
    actualExposureDurationSeconds: 0.01,
    aperture: 1.5,
    ev100: CaptureMath.ev100(aperture: 1.5, exposureDurationSeconds: 0.01, iso: 100),
    embeddedDepthPresent: false,
    embeddedDepthSummary: nil,
    dngDimensions: "4032x3024"
)
let sessionMeta = CaptureSessionMetadata(
    capturedAtISO8601: "2026-12-25T10:00:00Z",
    deviceModel: "iPhone14,2",
    systemVersion: "Version 18.0",
    cameraChoice: "wide",
    deviceLocalizedName: "Back Wide Camera",
    captureMode: "bayer_raw",
    requestedEVBias: -0.5,
    requestedEmbeddedDepth: false,
    embeddedDepthAttemptResult: "not_requested",
    meterISO: 100,
    meterExposureDurationSeconds: 0.01,
    aperture: 1.5,
    meterEV100: 7.813781,
    lensPosition: 0.5,
    whiteBalanceGains: [1.5, 1.0, 1.8],
    lidarStreamSummaryAtShutter: nil,
    lidarTimeDeltaMs: nil,
    lidarRawFile: nil,
    frames: [frame],
    warnings: []
)
let encoded = try JSONEncoder().encode(sessionMeta)
let decoded = try JSONDecoder().decode(CaptureSessionMetadata.self, from: encoded)
expect(decoded.frames.count == 1 && decoded.frames[0].pixelFormatFourCC == "rgg4", "Metadata JSON roundtrip mismatch")

print("ALL PURE-SWIFT CORE TESTS PASSED (5/5)")
