import AVFoundation
import SwiftUI
import UIKit

public struct CaptureProbeView: View {
    @ObservedObject var camera: CameraCaptureManager
    @ObservedObject var l10n: LanguageManager

    public init(camera: CameraCaptureManager, l10n: LanguageManager) {
        self.camera = camera
        self.l10n = l10n
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if camera.authorizationStatus == .authorized {
                    mainCameraLayout
                } else {
                    permissionPromptView
                }
            }
            .navigationTitle(l10n.string("app.phase0_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        camera.startSession()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(l10n.string("capture.retry_session"))
                    .disabled(camera.isCapturing)
                }
            }
            .onAppear {
                let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                if !isRunningTests {
                    camera.requestPermissionsAndStart()
                }
            }
            .onDisappear {
                camera.stopSession()
            }
        }
    }

    private var permissionPromptView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(l10n.string("camera.permission_denied"))
                .multilineTextAlignment(.center)
                .foregroundColor(.white)
                .padding(.horizontal)
            Button(l10n.string("camera.open_settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    private var mainCameraLayout: some View {
        VStack(spacing: 10) {
            // Live Telemetry Strip
            telemetryHeader
                .padding(.horizontal, 12)
                .padding(.top, 4)

            // Live Natural Optical Viewfinder (No film color preview per SPEC Section 3)
            ZStack {
                CameraPreviewView(session: camera.session)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.white.opacity(0.25), lineWidth: 1)
                    )

                // Subtle center reticle (useful for LiDAR center distance check)
                Circle()
                    .stroke(Color.yellow.opacity(0.65), lineWidth: 1)
                    .frame(width: 24, height: 24)

                // Status / Busy overlay
                if camera.isCapturing {
                    VStack(spacing: 8) {
                        ProgressView()
                            .tint(.white)
                        Text(camera.statusMessage.isEmpty ? l10n.string("capture.busy") : camera.statusMessage)
                            .font(.caption.monospaced())
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(.horizontal, 12)

            // Error / Saved Banners
            if let error = camera.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(l10n.string("capture.error_dismiss")) {
                        camera.errorMessage = nil
                    }
                    .font(.caption.bold())
                    .foregroundColor(.yellow)
                }
                .padding(8)
                .background(Color.red.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
            } else if let saved = camera.lastSavedSummary {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("\(l10n.string("capture.last_saved")): \(saved)")
                        .font(.caption2.monospaced())
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(Color.green.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
            }

            // Capture Mode Selector
            Picker("Mode", selection: Binding(
                get: { camera.selectedMode },
                set: { camera.selectMode($0) }
            )) {
                ForEach(CaptureMode.allCases) { mode in
                    Text(l10n.string(mode.localizationKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .disabled(camera.isCapturing)

            if camera.selectedMode == .hdrCompare {
                Text(l10n.string("capture.hdr_hint"))
                    .font(.caption2)
                    .foregroundColor(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            } else if camera.selectedMode == .lidarRAWProbe {
                Text(l10n.string("capture.lidar_hint"))
                    .font(.caption2)
                    .foregroundColor(.cyan)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }

            // Physical Lens Selector
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PhysicalLens.allCases) { lens in
                        let isSelected = camera.selectedLens == lens
                        Button {
                            camera.selectLens(lens)
                        } label: {
                            Text(l10n.string(lens.localizationKey))
                                .font(.caption.weight(isSelected ? .bold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSelected ? Color.orange : Color.white.opacity(0.14))
                                .foregroundColor(isSelected ? .black : .white)
                                .clipShape(Capsule())
                        }
                        .disabled(camera.isCapturing || (camera.selectedMode == .lidarRAWProbe && lens != .lidarWide) || (camera.selectedMode == .hdrCompare && lens == .lidarWide))
                    }
                }
                .padding(.horizontal, 12)
            }

            // Shutter Button
            Button {
                let impact = UIImpactFeedbackGenerator(style: .medium)
                impact.impactOccurred()
                camera.triggerCapture()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 4)
                        .frame(width: 72, height: 72)
                    Circle()
                        .fill(camera.isCapturing ? Color.gray : Color.white)
                        .frame(width: 58, height: 58)
                }
            }
            .disabled(camera.isCapturing || !camera.isSessionRunning)
            .padding(.bottom, 10)
            .accessibilityLabel(l10n.string("capture.shutter"))
        }
    }

    private var telemetryHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if let tel = camera.liveTelemetry {
                    Text(String(format: "f/%.1f  %@  ISO %.0f  EV100 %.2f",
                                tel.aperture,
                                tel.formattedShutter,
                                tel.iso,
                                tel.ev100Scene))
                        .font(.caption.monospaced())
                        .foregroundColor(.white)
                } else {
                    Text("f/--  --  ISO --  EV100 --")
                        .font(.caption.monospaced())
                        .foregroundColor(.gray)
                }
                Spacer()
                if let depthM = camera.liveCenterDepthMeters {
                    Text(String(format: "LiDAR %.2fm", depthM))
                        .font(.caption.monospaced().bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.25))
                        .foregroundColor(.cyan)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            HStack(spacing: 10) {
                Text("Bayer: \(camera.availableBayerSummary)")
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
                Text("ProRAW: \(camera.availableProRAWSummary)")
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
    }
}
