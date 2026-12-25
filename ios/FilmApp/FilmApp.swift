import SwiftUI

@main
struct FilmAppMain: App {
    @StateObject private var camera = CameraCaptureManager()
    @StateObject private var logger = AppLogger.shared
    @StateObject private var l10n = LanguageManager.shared

    var body: some Scene {
        WindowGroup {
            TabView {
                CaptureProbeView(camera: camera, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.capture"), systemImage: "camera.aperture")
                    }

                CapturesListView(l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.captures"), systemImage: "folder.fill")
                    }

                DiagnosticsView(camera: camera, logger: logger, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.diagnostics"), systemImage: "waveform.path.ecg")
                    }
            }
            .onAppear {
                let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                logger.info("App", "FilmApp Phase 0 launched | model=\(DeviceSystemInfo.hardwareIdentifier) | os=\(DeviceSystemInfo.osVersionString) | version=\(DeviceSystemInfo.appVersionString) | isTestHost=\(isRunningTests)")
                if !isRunningTests {
                    camera.requestPermissionsAndStart()
                }
            }
        }
    }
}
