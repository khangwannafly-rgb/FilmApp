import SwiftUI
import UIKit
import UniformTypeIdentifiers

// =============================================================================
// Phase 2 & Phase 5 Acceptance Tools:
// 1. On-Device Metal vs Python Reference Self-Test Screen (SPEC Section 10)
// 2. ColorChecker Calibration Mode (Phone RAW + Real Film Scan -> Fit -> ΔE2000)
// =============================================================================

public struct CalibrationAndSelfTestView: View {
    @ObservedObject var store: FilmRollStore
    @ObservedObject var l10n: LanguageManager

    // Self-Test state
    @State private var isRunningSelfTest = false
    @State private var selfTestReport: SelfTestReport? = nil
    @State private var selfTestError: String? = nil

    // ColorChecker Calibration state
    @State private var selectedFilmID: String = "kodak_portra_400"
    @State private var rawURL: URL? = nil
    @State private var scanURL: URL? = nil
    @State private var pickingRaw = false
    @State private var pickingScan = false
    @State private var isFitting = false
    @State private var calResult: FilmCalibrationOverride? = nil
    @State private var calError: String? = nil

    public init(store: FilmRollStore, l10n: LanguageManager) {
        self.store = store
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            List {
                // SECTION 1: Metal vs Python Reference Self-Test
                Section(l10n.string("selftest.section")) {
                    Button {
                        runMetalSelfTest()
                    } label: {
                        HStack {
                            if isRunningSelfTest {
                                ProgressView()
                                Text(l10n.string("selftest.running"))
                            } else {
                                Image(systemName: "checkmark.seal.fill")
                                Text(l10n.string("selftest.run_button"))
                            }
                        }
                    }
                    .disabled(isRunningSelfTest)

                    if let err = selfTestError {
                        Text(err).font(.caption).foregroundColor(.red)
                    }

                    if let rep = selfTestReport {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(rep.allPassed ? "PASS (\(rep.passedCases)/\(rep.totalCases))" : "FAIL (\(rep.passedCases)/\(rep.totalCases))")
                                    .font(.headline.monospaced())
                                    .foregroundColor(rep.allPassed ? .green : .red)
                                Spacer()
                                Text(String(format: "%.1f ms", rep.elapsedMs))
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                            }
                            Text("GPU: \(rep.gpuName)")
                                .font(.caption2.monospaced())
                            Text(String(format: "Max Density Err: %.5f | Max sRGB Err: %.5f", rep.maxDensityError, rep.maxSRGBError))
                                .font(.caption2.monospaced())
                                .foregroundColor(.cyan)
                        }
                        ForEach(rep.results.prefix(12)) { item in
                            HStack {
                                Text("\(item.filmID) \(item.outputMode) \(String(format: "%+.0fEV", item.deltaStops))")
                                    .font(.system(size: 10, design: .monospaced))
                                Spacer()
                                Text(String(format: "ΔD=%.4f ΔRGB=%.4f", item.maxDensityError, item.maxSRGBError))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(item.passed ? .green : .red)
                            }
                        }
                    }
                }

                // SECTION 2: ColorChecker Calibration Mode (ΔE2000 Before & After)
                Section(l10n.string("cal.section")) {
                    Picker(l10n.string("cal.film_stock"), selection: $selectedFilmID) {
                        ForEach(FilmProfileLibrary.shared.profiles) { p in
                            Text(p.display_name).tag(p.id)
                        }
                    }

                    Button {
                        pickingRaw = true
                    } label: {
                        Label(rawURL?.lastPathComponent ?? l10n.string("cal.pick_raw"), systemImage: "camera.filters")
                    }

                    Button {
                        pickingScan = true
                    } label: {
                        Label(scanURL?.lastPathComponent ?? l10n.string("cal.pick_scan"), systemImage: "photo.on.rectangle")
                    }

                    Button {
                        runColorCheckerFit()
                    } label: {
                        HStack {
                            if isFitting { ProgressView() }
                            Text(l10n.string("cal.run_fit")).bold()
                        }
                    }
                    .disabled(rawURL == nil || scanURL == nil || isFitting)

                    if let err = calError {
                        Text(err).font(.caption).foregroundColor(.red)
                    }

                    if let res = calResult ?? store.calibrations[selectedFilmID] {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: "Mean ΔE2000 BEFORE: %.2f  →  AFTER: %.2f", res.meanDeltaEBefore, res.meanDeltaEAfter))
                                .font(.caption.monospaced().bold())
                                .foregroundColor(.green)
                            Text(String(format: "Bias EV: [%.2f, %.2f, %.2f] | Contrast: [%.2f, %.2f, %.2f]",
                                        res.biasEV[0], res.biasEV[1], res.biasEV[2],
                                        res.contrastScale[0], res.contrastScale[1], res.contrastScale[2]))
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ModernCameraTheme.canvas)
            .preferredColorScheme(.dark)
            .tint(ModernCameraTheme.accent)
            .navigationTitle(l10n.string("selftest.title"))
            .fileImporter(isPresented: $pickingRaw, allowedContentTypes: [.data, .image], allowsMultipleSelection: false) { r in
                if case .success(let urls) = r { rawURL = urls.first }
            }
            .fileImporter(isPresented: $pickingScan, allowedContentTypes: [.image], allowsMultipleSelection: false) { r in
                if case .success(let urls) = r { scanURL = urls.first }
            }
        }
    }

    private func runMetalSelfTest() {
        isRunningSelfTest = true
        selfTestError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                guard let engine = MetalFilmEngine.shared else { throw MetalEngineError.metalUnavailable }
                let report = try engine.runGoldenSelfTest()
                AppLogger.shared.info("SelfTest", "Metal vs Python Golden Self-Test: \(report.passedCases)/\(report.totalCases) passed (maxD=\(report.maxDensityError), maxSRGB=\(report.maxSRGBError))")
                DispatchQueue.main.async {
                    self.selfTestReport = report
                    self.isRunningSelfTest = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.selfTestError = error.localizedDescription
                    self.isRunningSelfTest = false
                }
            }
        }
    }

    private func runColorCheckerFit() {
        guard let rURL = rawURL, let sURL = scanURL,
              let profile = FilmProfileLibrary.shared.profile(for: selectedFilmID) else { return }
        isFitting = true
        calError = nil

        DispatchQueue.global(qos: .userInitiated).async {
            let rAccess = rURL.startAccessingSecurityScopedResource()
            let sAccess = sURL.startAccessingSecurityScopedResource()
            defer {
                if rAccess { rURL.stopAccessingSecurityScopedResource() }
                if sAccess { sURL.stopAccessingSecurityScopedResource() }
            }
            do {
                guard let engine = MetalFilmEngine.shared else { throw MetalEngineError.metalUnavailable }
                let rawTex = try engine.loadLinearTextureFromDNG(url: rURL, maxDimension: 1024)
                var req = MetalDevelopRequest(profile: profile)
                req.enableOptics = false
                req.enableGrain = false
                req.enableHalation = false
                req.outputMode = .scanWarm
                let developed = try engine.developTexture(inputTexture: rawTex, request: req, exportJPEG: false, exportTIFF16: false)

                guard let predImg = MetalFilmEngine.makeUIImage(rgbaFloats: developed.srgbFloatRGBA, width: developed.width, height: developed.height),
                      let scanData = try? Data(contentsOf: sURL),
                      let scanImg = UIImage(data: scanData),
                      let predPatches = ColorCheckerCalibrator.sample24Patches(from: predImg),
                      let scanPatches = ColorCheckerCalibrator.sample24Patches(from: scanImg) else {
                    throw MetalEngineError.rawDecodeFailed("Could not sample 24 ColorChecker patches from input images.")
                }

                let fitted = ColorCheckerCalibrator.fit(filmID: profile.id, predictedSRGB: predPatches, targetScanSRGB: scanPatches)
                AppLogger.shared.info("Calibration", "Fitted \(profile.id): ΔE2000 \(fitted.meanDeltaEBefore) -> \(fitted.meanDeltaEAfter)")
                DispatchQueue.main.async {
                    store.saveCalibration(fitted)
                    self.calResult = fitted
                    self.isFitting = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.calError = error.localizedDescription
                    self.isFitting = false
                }
            }
        }
    }
}
