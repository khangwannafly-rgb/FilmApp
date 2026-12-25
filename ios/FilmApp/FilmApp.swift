import SwiftUI

@main
struct FilmAppMain: App {
    @StateObject private var probeCamera = CameraCaptureManager()
    @StateObject private var store = FilmRollStore.shared
    @StateObject private var lab = LabProcessor.shared
    @StateObject private var logger = AppLogger.shared
    @StateObject private var l10n = LanguageManager.shared

    private var labActionableCount: Int {
        store.rolls.filter { roll in
            roll.status == .rewound || (roll.status == .developing && (roll.readyAt ?? .distantFuture) <= Date())
        }.count
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                SLRCameraView(store: store, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.slr"), systemImage: "camera.aperture")
                    }

                PointAndShootView(store: store, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.pns"), systemImage: "camera.viewfinder")
                    }

                LabAndVaultView(store: store, lab: lab, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.lab"), systemImage: "film.stack")
                    }
                    .badge(labActionableCount)

                CalibrationAndSelfTestView(store: store, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.selftest"), systemImage: "checkmark.seal")
                    }

                DiagnosticsView(camera: probeCamera, logger: logger, l10n: l10n)
                    .tabItem {
                        Label(l10n.string("tab.diagnostics"), systemImage: "waveform.path.ecg")
                    }
            }
            .tint(ModernCameraTheme.accent)
            .onAppear {
                let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                let stockCount = FilmProfileLibrary.shared.profiles.count
                logger.info("App", "FilmApp v\(DeviceSystemInfo.appVersionString) launched | model=\(DeviceSystemInfo.hardwareIdentifier) | os=\(DeviceSystemInfo.osVersionString) | films=\(stockCount) | isTestHost=\(isRunningTests)")
            }
        }
    }
}
