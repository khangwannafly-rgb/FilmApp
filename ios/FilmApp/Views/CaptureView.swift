import SwiftUI

struct CaptureView: View {
    @ObservedObject var manager: CameraCaptureManager

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 10) {
                    ZStack(alignment: .topLeading) {
                        CameraPreviewView(session: manager.session) { pt in
                            manager.focusAndExpose(atNormalizedPoint: pt)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        telemetryOverlay
                            .padding(8)
                    }
                    .frame(maxHeight: .infinity)

                    if let err = manager.lastError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.white)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.85))
                            .cornerRadius(8)
                    }

                    Text(manager.statusBanner)
                        .font(.caption.monospaced())
                        .foregroundColor(.yellow)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    controlsPanel
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .navigationTitle("Phase 0 RAW Test")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(manager.isProbing ? "Probing..." : "Probe All") {
                        manager.probeAllCameras()
                    }
                    .disabled(manager.isProbing || manager.isCapturing)
                }
            }
        }
        .onAppear {
            manager.start()
        }
    }

    private var telemetryOverlay: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(String(format: "ISO %.0f", manager.liveISO))
                Text(CaptureMath.formatShutter(manager.liveShutterSeconds))
                Text(String(format: "f/%.1f", manager.liveAperture))
                if let ev100 = manager.liveEV100 {
                    Text(String(format: "EV100 %.2f", ev100))
                }
            }
            HStack(spacing: 8) {
                Text(String(format: "LensPos %.3f", manager.liveLensPosition))
                if let d = manager.liveLiDARCenterMeters {
                    Text(String(format: "LiDAR %.2fm (%@)", d, manager.liveLiDARResolution ?? ""))
                        .foregroundColor(.green)
                } else {
                    Text("LiDAR: --")
                        .foregroundColor(.gray)
                }
            }
            Text("Bayer: \(manager.activeBayerFormats.map(CaptureMath.fourCCString).joined(separator: ",")) | MaxBracket: \(manager.maxBracketCountOnActive) | PhotoDepth: \(manager.isPhotoDepthSupportedOnActive ? "YES" : "NO")")
                .foregroundColor(.cyan)
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundColor(.white)
        .padding(6)
        .background(Color.black.opacity(0.65))
        .cornerRadius(8)
    }

    private var controlsPanel: some View {
        VStack(spacing: 8) {
            Picker("Camera", selection: Binding(
                get: { manager.selectedCamera },
                set: { manager.selectCamera($0) }
            )) {
                ForEach(CameraChoice.allCases) { cam in
                    Text(cam.shortLabel).tag(cam)
                }
            }
            .pickerStyle(.segmented)
            .disabled(manager.isCapturing || manager.isProbing)

            Picker("Mode", selection: Binding(
                get: { manager.selectedMode },
                set: { manager.selectMode($0) }
            )) {
                ForEach(CaptureMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(manager.isCapturing || manager.isProbing)

            HStack {
                Text(String(format: "EV Bias: %+.1f", manager.evBias))
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
                    .frame(width: 96, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { manager.evBias },
                        set: { manager.updateEVBias($0) }
                    ),
                    in: -2.0...1.0,
                    step: 0.5
                )
            }

            Toggle(isOn: $manager.tryEmbeddedDepthWithRAW) {
                Text("Thử Depth nhúng với RAW / Try embedded depth + RAW")
                    .font(.caption)
                    .foregroundColor(.white)
            }
            .tint(.orange)

            Button {
                manager.captureNow()
            } label: {
                HStack {
                    if manager.isCapturing {
                        ProgressView()
                            .tint(.black)
                    }
                    Text(manager.isCapturing ? "Đang chụp / Capturing..." : "CHỤP \(manager.selectedMode.displayName.uppercased())")
                        .font(.headline)
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(captureButtonEnabled ? Color.white : Color.gray)
                .cornerRadius(12)
            }
            .disabled(!captureButtonEnabled)
        }
        .padding(10)
        .background(Color(white: 0.12))
        .cornerRadius(12)
    }

    private var captureButtonEnabled: Bool {
        guard manager.authorizationGranted && manager.isSessionRunning && !manager.isCapturing && !manager.isProbing else {
            return false
        }
        switch manager.selectedMode {
        case .bayerSingle:
            return !manager.activeBayerFormats.isEmpty
        case .bayerBracket:
            return !manager.activeBayerFormats.isEmpty && manager.maxBracketCountOnActive >= 2
        case .proRAW:
            return !manager.activeProRAWFormats.isEmpty
        }
    }
}
