import SwiftUI
import UIKit

@main
struct FilmAppMain: App {
    @StateObject private var probeCamera = CameraCaptureManager()
    @StateObject private var store = FilmRollStore.shared
    @StateObject private var lab = LabProcessor.shared
    @StateObject private var logger = AppLogger.shared
    @StateObject private var l10n = LanguageManager.shared

    init() {
        Self.configureModernDarkAppearance()
    }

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

                LabAndVaultView(store: store, lab: lab, l10n: l10n, probeCamera: probeCamera, logger: logger)
                    .tabItem {
                        Label(l10n.string("tab.lab"), systemImage: "film.stack")
                    }
                    .badge(labActionableCount)
            }
            .tint(ModernCameraTheme.accent)
            .preferredColorScheme(.dark)
            .onAppear {
                let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                let stockCount = FilmProfileLibrary.shared.profiles.count
                let lensCount = LensLibrary.shared.allLenses.count
                let filterCount = OpticalFilterLibrary.shared.filters.count
                logger.info("App", "FilmApp v\(DeviceSystemInfo.appVersionString) launched | model=\(DeviceSystemInfo.hardwareIdentifier) | os=\(DeviceSystemInfo.osVersionString) | films=\(stockCount) | lenses=\(lensCount) | filters=\(filterCount) | isTestHost=\(isRunningTests)")
            }
        }
    }

    private static func configureModernDarkAppearance() {
        let accentUI = UIColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)
        let barBg = UIColor(red: 0.043, green: 0.043, blue: 0.055, alpha: 0.94)

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = barBg
        tabAppearance.shadowColor = UIColor.white.withAlphaComponent(0.10)

        let itemNormal = tabAppearance.stackedLayoutAppearance.normal
        itemNormal.iconColor = UIColor.white.withAlphaComponent(0.45)
        itemNormal.titleTextAttributes = [.foregroundColor: UIColor.white.withAlphaComponent(0.45)]

        let itemSelected = tabAppearance.stackedLayoutAppearance.selected
        itemSelected.iconColor = accentUI
        itemSelected.titleTextAttributes = [.foregroundColor: accentUI]

        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance

        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = barBg
        navAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        navAppearance.shadowColor = UIColor.white.withAlphaComponent(0.08)
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
    }
}
